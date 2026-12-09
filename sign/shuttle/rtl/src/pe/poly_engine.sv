// poly_engine: 16-butterfly multi-prime NTT / INTT / pointwise-MAC engine with its own PRAM.
//
// PRAM: 4 banks x 4 lane-groups of sram_1rw_128x64 = 512 rows x 16 coefficients x 16 bit.
//   Global row g (9 bit) lives in bank {g[k], ^g} (k = 1 at n = 1024, else 0) at in-bank address g[8:2].
//   Buffer b of an n-point command covers rows b*R .. b*R+R-1 (R = n/16).
//   Every access pair differs in one row-address bit, so its two rows are in different banks.
//   Butterfly pairs of a stage are issued alternately by bank class; issue stalls one cycle when a
//   read bank is written in the next cycle (read->write distance 7 is odd).  Every write passes a
//   4-entry age-ordered write buffer that retires into a bank whenever that bank is not read
//   (a bank is never read and written in one cycle).  PWMAC keeps its fixed slot schedule.
// Pipeline (all commands share it):
//   AR (registered SRAM read address) -> SR (SRAM data out) -> R1 (registered SRAM data)
//   -> R2 (pre: GS add/sub/x2, LOAD pre-reduction, operand/twiddle select)
//   -> R3 (16x16 product) -> R3B, R4 (Montgomery reduction, 8 bits per stage)
//   -> R5 (post add/sub, write data) -> write.
// NTT/INTT ops are interlocked against pending writes (RAW, incl. the write buffer), so any stage order is safe.
// Command interface and encodings: see pe_pkg (OP_*) and the port comments below.
module poly_engine
  import pe_pkg::*;
(
  input  logic         clk,
  input  logic         rst_n,
  // ---------------- command (accepted when cmd_valid & cmd_ready) ----------------
  input  logic         cmd_valid,
  output logic         cmd_ready,
  input  logic [3:0]   cmd_op,        // OP_* (pe_pkg)
  input  logic [1:0]   cmd_nsel,      // n: 0 = 256, 1 = 512, 2 = 1024 (same code as lvl)
  input  logic [1:0]   cmd_pa,        // prime of buffer A: 0 = 15361, 1 = 61441, 2 = 59393
  input  logic [1:0]   cmd_pb,        // prime of buffer B (NTT2/INTT2)
  input  logic [4:0]   cmd_bufa,      // NTT/INTT/LOAD/STORE/READ buffer; PWMAC operand a
  input  logic [4:0]   cmd_bufb,      // NTT2/INTT2 second buffer; PWMAC operand b
  input  logic [4:0]   cmd_bufd,      // PWMAC destination
  input  logic         cmd_a_ast,     // PWMAC: a from astore rows cmd_ast_base..+R-1
  input  logic         cmd_acc,       // PWMAC: accumulate into dst
  input  logic         cmd_neg,       // PWMAC: subtract the product
  input  logic         cmd_rev,       // PWMAC: use b[n-1-k]; requires bufd != bufb (in-place reversed PWMAC unsupported)
  input  logic [8:0]   cmd_ast_base,  // PWMAC: astore row of a[0]
  input  logic [9:0]   cmd_idx,       // READ: coefficient index k
  output logic         done,          // 1-cycle pulse after a command completes (not READ)
  // ---------------- stream in (LOAD): 16 signed 24-bit values, coefficient c in [24c+23:24c]
  input  logic         in_valid,
  output logic         in_ready,
  input  logic [383:0] in_data,
  // ---------------- stream out (STORE / STORE_REV): 16 canonical coefficients
  output logic         out_valid,
  input  logic         out_ready,
  output logic [255:0] out_data,
  output logic         out_last,
  // ---------------- READ result (in order, 3 cycles after acceptance)
  output logic         rd_valid,
  output logic [15:0]  rd_data,
  // ---------------- astore row read port (fixed latency 1, never stalled)
  output logic         ast_ren,
  output logic [8:0]   ast_raddr,
  input  logic [255:0] ast_rdata
);

  localparam logic [2:0] FK_LD = 3'd5;   // LOAD row (injected at R1)

  localparam logic [2:0] S_IDLE = 3'd0;
  localparam logic [2:0] S_BF   = 3'd1;
  localparam logic [2:0] S_PW   = 3'd2;
  localparam logic [2:0] S_LD   = 3'd3;
  localparam logic [2:0] S_ST   = 3'd4;

  // ------------------------------------------------------------------------------------------
  // helpers
  // ------------------------------------------------------------------------------------------
  function automatic logic [255:0] f_rev16(logic [255:0] r);
    for (int c = 0; c < 16; c++) f_rev16[16*c +: 16] = r[16*(15-c) +: 16];
  endfunction

  // in-row stage with len 2^l: row position of the top operand of butterfly b (b<8 per row)
  function automatic int f_ipos(int b, int l);
    int m;
    m = b & 7;
    return ((m >> l) << (l + 1)) | (m & ((1 << l) - 1));
  endfunction

  // in-row stage: butterfly feeding output position q of row x
  function automatic int f_obeta(int x, int q, int l);
    int blk, w;
    blk = q >> (l + 1);
    w   = q & ((2 << l) - 1);
    return 8 * x + (blk << l) + (w & ((1 << l) - 1));
  endfunction

  function automatic bit f_otop(int q, int l);
    return (q & ((2 << l) - 1)) < (1 << l);
  endfunction

  // ------------------------------------------------------------------------------------------
  // command latch
  // ------------------------------------------------------------------------------------------
  logic [2:0] st_q;
  logic [3:0] c_op;
  logic [1:0] c_nsel, c_pa, c_pb;
  logic [4:0] c_bufa, c_bufb, c_bufd;
  logic       c_a_ast, c_acc, c_neg, c_rev, c_inv, c_dual;
  logic [8:0] c_ast_base;

  logic [2:0] logr;          // log2(R) = 4, 5, 6
  logic [5:0] rm1;           // R - 1
  logic [4:0] hrm1;          // R/2 - 1
  assign logr = {1'b0, c_nsel} + 3'd4;
  always_comb begin
    case (c_nsel)
      2'd0:    rm1 = 6'd15;
      2'd1:    rm1 = 6'd31;
      default: rm1 = 6'd63;
    endcase
  end
  assign hrm1 = rm1[5:1];

  function automatic logic [8:0] f_base(logic [4:0] buff, logic [2:0] lr);
    return {buff, 4'd0} << (lr - 3'd4);
  endfunction

  logic busy_pipe;
  logic accept, rd_accept;
  assign cmd_ready = (st_q == S_IDLE) && !busy_pipe;
  assign accept    = cmd_valid && cmd_ready;
  assign rd_accept = accept && (cmd_op == OP_READ);

  // ------------------------------------------------------------------------------------------
  // sequencer state
  // ------------------------------------------------------------------------------------------
  logic [3:0] bf_s;          // stage
  logic       bf_b;          // 0: buffer A, 1: buffer B
  logic [4:0] bf_c;          // pair index
  logic [5:0] pw_j;          // PWMAC group (2 output rows)
  logic [1:0] pw_ph;         // slot within group
  logic [5:0] ctr;           // LOAD / STORE row counter

  ftag_t nop;                // next op from the sequencer
  logic  nop_v;
  logic  seq_last;           // nop is the last op of the command (sequencer -> IDLE)
  logic  il_stall;           // RAW interlock (NTT/INTT)
  logic  fstall;             // STORE output back-pressure (freezes AR/SR/R1)
  logic  issue;

  ftag_t ar_q, sr_q, r1_q;   // front tags
  btag_t r2_q, r3_q, r3b_q, r4_q, r5_q;

  // ===== single-port banked PRAM with write buffer =====
  logic       ksel_q;                 // bank-function bit k: 0 at n = 256/512, 1 at n = 1024
  function automatic logic [1:0] f_bk(logic [8:0] r, logic k);
    return {(k ? r[1] : r[0]), ^r};
  endfunction
  logic       turn_q;                 // preferred class of the current candidate
  logic       cur_q;                  // class of the current candidate (bf_b, bf_c)
  logic [3:0] cm_q [2];               // per-class index inside its buffer
  logic       cb_q [2];               // per-class buffer (dual)
  logic       cd_q [2];               // class exhausted in this stage
  logic       pstall;                 // BF read/write bank conflict
  logic       wb_hit;                 // BF read row pending in the write buffer / R5
  logic [3:0] wmask4;                 // banks written in the next cycle (R4 -> R5)

  // ---------------- next-op generation ----------------
  logic [3:0] logn;
  logic       rowst;
  logic [2:0] e_sh, l_sh;
  logic [5:0] i_row;
  logic [6:0] k_row;
  logic [8:0] base_bf, lo_bf;
  logic [1:0] pc_bf;
  logic [7:0] tb;
  logic [6:0] tw_rel;
  logic [3:0] tw_offv;
  logic [8:0] base_a, base_b, base_d;
  logic [5:0] yr;
  logic       pw_cfg3;
  logic [5:0] pw_lastgrp;

  always_comb begin
    logn   = {1'b0, logr} + 4'd4;
    base_a = f_base(c_bufa, logr);
    base_b = f_base(c_bufb, logr);
    base_d = f_base(c_bufd, logr);

    // ---- butterfly op ----
    if (!c_inv) begin
      rowst = (bf_s < {1'b0, logr});
      e_sh  = logr - 3'd1 - bf_s[2:0];
      l_sh  = logn[2:0] - 3'd1 - bf_s[2:0];
    end else begin
      rowst = (bf_s >= 4'd4);
      e_sh  = bf_s[2:0] - 3'd4;
      l_sh  = bf_s[2:0];
    end
    pc_bf   = bf_b ? c_pb : c_pa;
    base_bf = bf_b ? base_b : base_a;
    i_row   = (({1'b0, bf_c} >> e_sh) << (e_sh + 3'd1)) | ({1'b0, bf_c} & ((6'd1 << e_sh) - 6'd1));
    case (pc_bf)
      2'd2:    tb = 8'd0;
      2'd1:    tb = (logr == 3'd6) ? 8'd64 : 8'd128;
      default: tb = 8'd160;
    endcase
    if (rowst) begin
      lo_bf = base_bf | {3'd0, i_row};
      if (!c_inv) k_row = (7'd1 << (logr - 3'd1 - e_sh)) + ({2'd0, bf_c} >> e_sh);
      else        k_row = (7'd1 << (logr - e_sh)) - 7'd1 - ({2'd0, bf_c} >> e_sh);
      tw_rel  = {4'd0, k_row[6:4]};
      tw_offv = k_row[3:0];
    end else begin
      lo_bf = base_bf | {3'd0, bf_c, 1'b0};
      k_row = '0;
      if (!c_inv) begin
        tw_rel  = (7'd1 << (logr - 3'd1 - l_sh)) + ({2'd0, bf_c} >> l_sh);
        tw_offv = 4'(({2'd0, bf_c} << (3'd4 - l_sh)));
      end else begin
        tw_rel  = (7'd1 << (logr - l_sh)) - 7'd1 - ({2'd0, bf_c} >> l_sh);
        tw_offv = ~4'(({2'd0, bf_c} << (3'd4 - l_sh)));
      end
    end

    // ---- PWMAC slot ----
    pw_cfg3    = !c_a_ast && c_acc;
    // with accumulation the D rows of group j are read in group j+1 (trailing group R/2)
    pw_lastgrp = c_acc ? {1'b0, hrm1} + 6'd1 : {1'b0, hrm1};
    yr         = c_rev ? (rm1 - 6'd1 - {pw_j[4:0], 1'b0}) : {pw_j[4:0], 1'b0};

    nop      = '0;
    nop_v    = 1'b0;
    seq_last = 1'b0;
    case (st_q)
      S_BF: begin
        nop_v       = 1'b1;
        nop.v       = 1'b1;
        nop.kind    = FK_BF;
        nop.lo_v    = 1'b1;
        nop.hi_v    = 1'b1;
        nop.lo_row  = lo_bf;
        nop.hi_row  = rowst ? (lo_bf | (9'd1 << e_sh)) : (lo_bf | 9'd1);
        nop.pc      = pc_bf;
        nop.inv     = c_inv;
        nop.dbl     = c_inv && (bf_s < (4'd12 - {1'b0, logr}));
        nop.perm    = rowst ? 3'd0 : (l_sh + 3'd1);
        nop.tw_row  = tb + {1'b0, tw_rel};
        nop.tw_off  = tw_offv;
        nop.tw_sh   = rowst ? 3'd4 : l_sh;
        seq_last    = (bf_s == logn - 4'd1) && cd_q[!cur_q] && (cm_q[cur_q] == hrm1[4:1]) && (!c_dual || cb_q[cur_q]);
        nop.last    = seq_last;
      end
      S_PW: begin
        nop_v    = 1'b1;
        nop.v    = 1'b1;
        nop.kind = FK_PW;
        nop.pc   = c_pa;
        nop.grp  = pw_j;
        seq_last = (pw_j == pw_lastgrp) && (pw_ph == (pw_cfg3 ? 2'd2 : 2'd1));
        if (!c_a_ast) begin
          case (pw_ph)
            2'd0: if (pw_j <= {1'b0, hrm1}) begin
              nop.slot = SL_X; nop.lo_v = 1'b1; nop.hi_v = 1'b1;
              nop.lo_row = base_a | {3'd0, pw_j[4:0], 1'b0};
            end
            2'd1: if (pw_j <= {1'b0, hrm1}) begin
              nop.slot = SL_Y; nop.lo_v = 1'b1; nop.hi_v = 1'b1;
              nop.lo_row = base_b | {3'd0, yr};
              nop.last = (pw_j == {1'b0, hrm1});
            end
            default: if (pw_j != 6'd0) begin
              nop.slot = SL_D; nop.lo_v = 1'b1; nop.hi_v = 1'b1;
              nop.lo_row = base_d | {3'd0, pw_j[4:0] - 5'd1, 1'b0};
            end
          endcase
        end else begin
          nop.ast_v   = (pw_j <= {1'b0, hrm1});
          nop.ast_row = c_ast_base + {2'd0, pw_j[4:0], 1'b0} + {8'd0, pw_ph[0]};
          if (pw_ph == 2'd0) begin
            if (pw_j <= {1'b0, hrm1}) begin
              nop.slot = SL_Y; nop.lo_v = 1'b1; nop.hi_v = 1'b1;
              nop.lo_row = base_b | {3'd0, yr};
              nop.last = (pw_j == {1'b0, hrm1});
            end
          end else if (c_acc && (pw_j != 6'd0)) begin
            nop.slot = SL_D; nop.lo_v = 1'b1; nop.hi_v = 1'b1;
            nop.lo_row = base_d | {3'd0, pw_j[4:0] - 5'd1, 1'b0};
          end
        end
        nop.hi_row = nop.lo_row | 9'd1;
      end
      S_ST: begin
        nop_v      = 1'b1;
        nop.v      = 1'b1;
        nop.kind   = FK_ST;
        nop.lo_v   = 1'b1;
        nop.lo_row = base_a | {3'd0, (c_rev ? (rm1 - ctr) : ctr)};
        seq_last   = (ctr == rm1);
        nop.last   = seq_last;
      end
      default: ;
    endcase
  end

  // ---------------- RAW interlock for butterfly ops ----------------
  function automatic logic f_hit_f(ftag_t t, logic [8:0] a, logic [8:0] b);
    return t.v && (t.kind == FK_BF) &&
           ((t.lo_row == a) || (t.lo_row == b) || (t.hi_row == a) || (t.hi_row == b));
  endfunction
  function automatic logic f_hit_b(btag_t t, logic [8:0] a, logic [8:0] b);
    return t.v && ((t.lo_v && ((t.lo_row == a) || (t.lo_row == b))) ||
                   (t.hi_v && ((t.hi_row == a) || (t.hi_row == b))));
  endfunction

  assign il_stall = (st_q == S_BF) &&
                    (f_hit_f(ar_q, nop.lo_row, nop.hi_row) || f_hit_f(sr_q, nop.lo_row, nop.hi_row) ||
                     f_hit_f(r1_q, nop.lo_row, nop.hi_row) || f_hit_b(r2_q, nop.lo_row, nop.hi_row) ||
                     f_hit_b(r3_q, nop.lo_row, nop.hi_row) || f_hit_b(r3b_q, nop.lo_row, nop.hi_row) ||
                     f_hit_b(r4_q, nop.lo_row, nop.hi_row));

  assign fstall = r1_q.v && (r1_q.kind == FK_ST) && !out_ready;
  always_comb begin
    wmask4 = 4'd0;
    if (r4_q.v && r4_q.lo_v) wmask4 = wmask4 | (4'd1 << f_bk(r4_q.lo_row, ksel_q));
    if (r4_q.v && r4_q.hi_v) wmask4 = wmask4 | (4'd1 << f_bk(r4_q.hi_row, ksel_q));
  end
  assign pstall = (st_q == S_BF) && (wmask4[f_bk(nop.lo_row, ksel_q)] || wmask4[f_bk(nop.hi_row, ksel_q)]);
  assign issue  = nop_v && !il_stall && !fstall && !pstall && !wb_hit;

  // ---------------- LOAD beat ----------------
  logic ld_beat;
  assign in_ready = (st_q == S_LD) && !ar_q.v && !sr_q.v;
  assign ld_beat  = in_valid && in_ready;

  // ---------------- class -> pair index of the current stage ----------------
  logic       pmode, j1, tpar;
  assign pmode = ((rowst ? e_sh : 3'd0) == {2'd0, ksel_q});
  assign j1    = !pmode && ksel_q && rowst && (e_sh > 3'd1);
  assign tpar  = ^base_a ^ ^base_b;
  function automatic logic [4:0] f_cmap(logic cls, logic [3:0] m, logic b, logic pm, logic jj, logic tp);
    if (pm)      return {m, ^m ^ cls ^ (b & tp)};
    else if (jj) return {m[3:1], cls, m[0]};
    else         return {m, cls};
  endfunction
  // next candidate after an issue of class cur_q
  logic [3:0] n_m [2];
  logic       n_b [2], n_d [2], n_cls, n_stage;
  always_comb begin
    for (int i = 0; i < 2; i++) begin n_m[i] = cm_q[i]; n_b[i] = cb_q[i]; n_d[i] = cd_q[i]; end
    if (cm_q[cur_q] == hrm1[4:1]) begin
      n_m[cur_q] = '0;
      if (c_dual && !cb_q[cur_q]) n_b[cur_q] = 1'b1;
      else n_d[cur_q] = 1'b1;
    end else n_m[cur_q] = cm_q[cur_q] + 4'd1;
    n_cls   = !n_d[!turn_q] ? !turn_q : turn_q;
    n_stage = n_d[0] && n_d[1];
  end

  // ---------------- sequencer / command FSM ----------------
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st_q <= S_IDLE;
      c_op <= '0; c_nsel <= '0; c_pa <= '0; c_pb <= '0;
      c_bufa <= '0; c_bufb <= '0; c_bufd <= '0;
      c_a_ast <= 1'b0; c_acc <= 1'b0; c_neg <= 1'b0; c_rev <= 1'b0; c_inv <= 1'b0; c_dual <= 1'b0;
      c_ast_base <= '0;
      bf_s <= '0; bf_b <= 1'b0; bf_c <= '0; pw_j <= '0; pw_ph <= '0; ctr <= '0;
      ksel_q <= 1'b0; turn_q <= 1'b0; cur_q <= 1'b0;
      for (int i = 0; i < 2; i++) begin cm_q[i] <= '0; cb_q[i] <= 1'b0; cd_q[i] <= 1'b0; end
    end else begin
      if (accept) ksel_q <= (cmd_nsel == 2'd2);
      if (accept && !rd_accept) begin
        c_op       <= cmd_op;
        c_nsel     <= cmd_nsel;
        c_pa       <= cmd_pa;
        c_pb       <= cmd_pb;
        c_bufa     <= cmd_bufa;
        c_bufb     <= cmd_bufb;
        c_bufd     <= cmd_bufd;
        c_a_ast    <= cmd_a_ast;
        c_acc      <= cmd_acc;
        c_neg      <= cmd_neg;
        c_rev      <= (cmd_op == OP_STORE_REV) || ((cmd_op == OP_PWMAC) && cmd_rev);
        c_inv      <= (cmd_op == OP_INTT) || (cmd_op == OP_INTT2);
        c_dual     <= (cmd_op == OP_NTT2) || (cmd_op == OP_INTT2);
        c_ast_base <= cmd_ast_base;
        bf_s <= '0; bf_b <= 1'b0; bf_c <= '0; pw_j <= '0; pw_ph <= '0; ctr <= '0;
        turn_q <= 1'b0; cur_q <= 1'b0;
        for (int i = 0; i < 2; i++) begin cm_q[i] <= '0; cb_q[i] <= 1'b0; cd_q[i] <= 1'b0; end
        case (cmd_op)
          OP_NTT, OP_INTT, OP_NTT2, OP_INTT2: st_q <= S_BF;
          OP_LOAD:                            st_q <= S_LD;
          OP_STORE, OP_STORE_REV:             st_q <= S_ST;
          OP_PWMAC:                           st_q <= S_PW;
          default:                            st_q <= S_IDLE;
        endcase
      end else begin
        case (st_q)
          S_BF: if (issue) begin
            if (seq_last) st_q <= S_IDLE;
            if (n_stage) begin
              bf_s <= bf_s + 4'd1; bf_b <= 1'b0; bf_c <= '0; turn_q <= 1'b0; cur_q <= 1'b0;
              for (int i = 0; i < 2; i++) begin cm_q[i] <= '0; cb_q[i] <= 1'b0; cd_q[i] <= 1'b0; end
            end else begin
              for (int i = 0; i < 2; i++) begin cm_q[i] <= n_m[i]; cb_q[i] <= n_b[i]; cd_q[i] <= n_d[i]; end
              turn_q <= !turn_q;
              cur_q  <= n_cls;
              bf_b   <= n_b[n_cls];
              bf_c   <= f_cmap(n_cls, n_m[n_cls], n_b[n_cls], pmode, j1, tpar);
            end
          end
          S_PW: if (issue) begin
            if (seq_last) st_q <= S_IDLE;
            if (pw_ph == (pw_cfg3 ? 2'd2 : 2'd1)) begin
              pw_ph <= '0;
              pw_j  <= pw_j + 6'd1;
            end else pw_ph <= pw_ph + 2'd1;
          end
          S_ST: if (issue) begin
            if (seq_last) st_q <= S_IDLE;
            ctr <= ctr + 6'd1;
          end
          S_LD: if (ld_beat) begin
            if (ctr == rm1) st_q <= S_IDLE;
            ctr <= ctr + 6'd1;
          end
          default: ;
        endcase
      end
    end
  end

  // ------------------------------------------------------------------------------------------
  // front pipeline: AR -> SR -> R1
  // ------------------------------------------------------------------------------------------
  ftag_t rd_op, ld_op;
  always_comb begin
    rd_op        = '0;
    rd_op.v      = 1'b1;
    rd_op.kind   = FK_RD;
    rd_op.lo_v   = 1'b1;
    rd_op.lo_row = f_base(cmd_bufa, {1'b0, cmd_nsel} + 3'd4) | {3'd0, cmd_idx[9:4]};
    rd_op.lane   = cmd_idx[3:0];
    ld_op        = '0;
    ld_op.v      = 1'b1;
    ld_op.kind   = FK_LD;
    ld_op.lo_v   = 1'b1;
    ld_op.lo_row = base_a | {3'd0, ctr};
    ld_op.pc     = c_pa;
    ld_op.last   = (ctr == rm1);
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ar_q <= '0;
      sr_q <= '0;
      r1_q <= '0;
    end else if (!fstall) begin
      ar_q <= issue ? nop : (rd_accept ? rd_op : '0);
      sr_q <= ar_q;
      r1_q <= ld_beat ? ld_op : sr_q;
    end
  end

  // ---------------- PRAM (4 banks x 4 lane groups of sram_1rw_128x64 + 4-entry write buffer) ----------------
  localparam int NB = 4;
  // read bank ids, computed at issue and carried next to ar_q / sr_q
  logic [1:0] ar_lob_q, ar_hib_q, sr_lob_q, sr_hib_q;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ar_lob_q <= '0; ar_hib_q <= '0; sr_lob_q <= '0; sr_hib_q <= '0;
    end else if (!fstall) begin
      ar_lob_q <= issue ? f_bk(nop.lo_row, ksel_q) : f_bk(rd_op.lo_row, (cmd_nsel == 2'd2));
      ar_hib_q <= f_bk(nop.hi_row, ksel_q);
      sr_lob_q <= ar_lob_q;
      sr_hib_q <= ar_hib_q;
    end
  end
  logic [3:0] rd_b;
  always_comb begin
    rd_b = '0;
    if (ar_q.v && !fstall && ar_q.lo_v) rd_b[ar_lob_q] = 1'b1;
    if (ar_q.v && !fstall && ar_q.hi_v) rd_b[ar_hib_q] = 1'b1;
  end
  // write candidates in age order: buffer 0..NB-1 (oldest first), then R5 lo, R5 hi
  logic [255:0] wd_lo_q, wd_hi_q;
  logic [1:0]   r5_lob_q, r5_hib_q;
  logic         bv [NB]; logic [1:0] bb [NB]; logic [8:0] brow [NB]; logic [255:0] bd [NB];
  logic         cv [NB+2]; logic [1:0] cb [NB+2]; logic [8:0] crow [NB+2]; logic [255:0] cdat [NB+2];
  always_comb begin
    for (int i = 0; i < NB; i++) begin cv[i] = bv[i]; cb[i] = bb[i]; crow[i] = brow[i]; cdat[i] = bd[i]; end
    cv[NB]   = r5_q.v && r5_q.lo_v; cb[NB]   = r5_lob_q; crow[NB]   = r5_q.lo_row; cdat[NB]   = wd_lo_q;
    cv[NB+1] = r5_q.v && r5_q.hi_v; cb[NB+1] = r5_hib_q; crow[NB+1] = r5_q.hi_row; cdat[NB+1] = wd_hi_q;
  end
  logic [NB+1:0] ret;
  logic [NB+1:0] wsel [4];
  always_comb begin
    ret = '0;
    for (int b = 0; b < 4; b++) begin
      logic found; found = 1'b0; wsel[b] = '0;
      for (int i = 0; i < NB + 2; i++)
        if (cv[i] && cb[i] == 2'(b) && !found && !rd_b[b]) begin wsel[b][i] = 1'b1; found = 1'b1; end
      ret = ret | wsel[b];
    end
  end
  logic [255:0] rdata [4];
  for (genvar b = 0; b < 4; b++) begin : g_bank
    logic en, we; logic [6:0] a; logic [255:0] wd;
    always_comb begin
      we = |wsel[b];
      a = '0; wd = '0;
      for (int i = 0; i < NB + 2; i++) if (wsel[b][i]) begin a = a | crow[i][8:2]; wd = wd | cdat[i]; end
      if (!we) a = (ar_q.lo_v && ar_lob_q == 2'(b)) ? ar_q.lo_row[8:2] : ar_q.hi_row[8:2];
      en = we || rd_b[b];
    end
    for (genvar g = 0; g < 4; g++) begin : g_grp
      sram_1rw_128x64 u_ram (.clk(clk), .en(en), .we(we), .wmask({64{1'b1}}), .addr(a),
                             .wdata(wd[64*g +: 64]), .rdata(rdata[b][64*g +: 64]));
    end
  end
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      for (int i = 0; i < NB; i++) begin bv[i] <= 1'b0; bb[i] <= '0; brow[i] <= '0; end
    end else begin
      int k; k = 0;
      for (int i = 0; i < NB; i++) bv[i] <= 1'b0;
      for (int i = 0; i < NB + 2; i++)
        if (cv[i] && !ret[i]) begin
          if (k < NB) begin bv[k] <= 1'b1; bb[k] <= cb[i]; brow[k] <= crow[i]; end
          k = k + 1;
        end
    end
  end
  always_ff @(posedge clk) begin
    int k; k = 0;
    for (int i = 0; i < NB + 2; i++)
      if (cv[i] && !ret[i]) begin
        if (k < NB) bd[k] <= cdat[i];
        k = k + 1;
      end
  end
`ifndef SYNTHESIS
  // simulation-only: in-place reversed PWMAC (rev with bufd == bufb) is not supported (it would read rows
  // still pending in the write buffer); the microcode never issues it.
  always @(posedge clk)
    if (rst_n && accept && (cmd_op == OP_PWMAC) && cmd_rev && (cmd_bufd == cmd_bufb))
      $error("poly_engine: unsupported PWMAC rev with bufd == bufb (%0d)", cmd_bufd);
  // simulation-only checks/statistics: write-buffer overflow is an error (depth 4 is exhaustive
  // over all microcode PWMAC variants; butterfly writes never wait)
  int r3_ovf_cnt, r3_maxocc, r3_pstall, r3_wbhit;
  initial begin r3_ovf_cnt = 0; r3_maxocc = 0; r3_pstall = 0; r3_wbhit = 0; end
  always @(posedge clk) begin
    int k; k = 0;
    for (int i = 0; i < NB + 2; i++) if (cv[i] && !ret[i]) k++;
    if (rst_n && k > NB) begin r3_ovf_cnt++; $error("poly_engine: PRAM write buffer overflow (%0d pending)", k); end
    if (k > r3_maxocc) r3_maxocc = k;
    if (nop_v && !il_stall && !fstall && pstall) r3_pstall++;
    if (nop_v && !il_stall && !fstall && !pstall && wb_hit) r3_wbhit++;
  end
  final $display("PE-C1 SUMMARY wbuf_overflow %0d wbuf_maxocc %0d bf_bank_stalls %0d bf_wbuf_raw_stalls %0d", r3_ovf_cnt, r3_maxocc, r3_pstall, r3_wbhit);
`endif
  // BF RAW against rows pending in the (registered) buffer.  R5 butterfly writes always retire in their cycle:
  // pstall keeps the banks read in that cycle disjoint from the R5 banks, and the buffer is empty at command start.
  always_comb begin
    wb_hit = 1'b0;
    if (st_q == S_BF)
      for (int i = 0; i < NB; i++)
        if (bv[i] && ((brow[i] == nop.lo_row) || (brow[i] == nop.hi_row))) wb_hit = 1'b1;
  end
  assign ast_ren   = ar_q.v && ar_q.ast_v && !fstall;
  assign ast_raddr = ar_q.ast_row;

  // ---------------- R1 / staging data registers ----------------
  logic [511:0] r1_d, r1_dq;           // {hi row, lo row}; LOAD: 16 x 25-bit lanes
  logic [255:0] r1_lo, r1_hi;
  logic [255:0] s0_q, s1_q, dslo_q, dshi_q;   // s1_q also holds the astore row (a from astore)
  always_comb begin
    if (ld_beat) begin
      r1_d = '0;
      for (int c = 0; c < 16; c++)
        r1_d[25*c +: 25] = {{1{in_data[24*c+23]}}, in_data[24*c +: 24]} + {1'b0, f_off(c_pa)};
    end else begin
      r1_d = {rdata[sr_hib_q], rdata[sr_lob_q]};
    end
  end

  always_ff @(posedge clk) begin
    if (!fstall) r1_dq <= r1_d;
  end
  assign r1_lo = r1_dq[255:0];
  assign r1_hi = r1_dq[511:256];


  // ---------------- R1 stage: decode ----------------
  logic r1_bf, r1_x, r1_y, r1_dd, r1_ld;
  assign r1_bf = r1_q.v && (r1_q.kind == FK_BF);
  assign r1_ld = r1_q.v && (r1_q.kind == FK_LD);
  assign r1_x  = r1_q.v && (r1_q.kind == FK_PW) && (r1_q.slot == SL_X);
  assign r1_y  = r1_q.v && (r1_q.kind == FK_PW) && (r1_q.slot == SL_Y);
  assign r1_dd = r1_q.v && (r1_q.kind == FK_PW) && (r1_q.slot == SL_D);

  logic       c1_pend, c1_last;
  logic [5:0] c1_grp;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      c1_pend <= 1'b0;
      c1_last <= 1'b0;
      c1_grp  <= '0;
    end else begin
      c1_pend <= r1_y;
      c1_last <= r1_y && r1_q.last;
      c1_grp  <= r1_q.grp;
    end
  end

  always_ff @(posedge clk) begin
    // X rows (a in PRAM) or the astore row of a (a from astore: no X slots, s1_q is free)
    if (r1_x) begin
      s0_q <= r1_lo;
      s1_q <= r1_hi;
    end else begin
      if (r1_y)                    s0_q <= c_rev ? r1_lo : r1_hi;
      if (sr_q.v && sr_q.ast_v)    s1_q <= ast_rdata;
    end
    if (r1_dd) begin
      dslo_q <= r1_lo;
      dshi_q <= r1_hi;
    end
  end

  // ---------------- R1 stage: operands ----------------
  logic [255:0] tw_rowdata, tw_x [5];
  pe_twiddle_rom u_rom (.row(r1_q.tw_row), .data(tw_rowdata));

  // entry for butterfly b is tw_off ^ (b >> tw_sh): XOR-permute the ROM row by tw_off
  // (4 conditional pair-swap stages), then lane b takes entry b >> tw_sh.
  always_comb begin
    tw_x[0] = tw_rowdata;
    for (int k = 0; k < 4; k++)
      for (int e = 0; e < 16; e++)
        tw_x[k+1][16*e +: 16] = r1_q.tw_off[k] ? tw_x[k][16*(e ^ (1 << k)) +: 16] : tw_x[k][16*e +: 16];
  end

  logic [255:0] xrow, yrow, yrow_r;
  logic [15:0]  ln_a  [16];
  logic [15:0]  ln_b  [16];
  logic [15:0]  ln_tw [16];
  logic [24:0]  ln_ld [16];
  logic [1:0]   pre_mode;

  always_comb begin
    if (c1_pend) begin
      xrow = s1_q;
      yrow = s0_q;
    end else begin
      xrow = c_a_ast ? s1_q : s0_q;
      yrow = c_rev ? r1_hi : r1_lo;
    end
    yrow_r = c_rev ? f_rev16(yrow) : yrow;

    pre_mode = r1_bf ? (r1_q.inv ? M_GS : M_CT) : (r1_ld ? M_LD : M_PW);

    for (int b = 0; b < 16; b++) begin
      ln_ld[b] = r1_dq[25*b +: 25];
      case (r1_q.perm)
        3'd1: begin
          ln_a[b] = r1_dq[16*(16*(b/8) + f_ipos(b, 0))     +: 16];
          ln_b[b] = r1_dq[16*(16*(b/8) + f_ipos(b, 0) + 1) +: 16];
        end
        3'd2: begin
          ln_a[b] = r1_dq[16*(16*(b/8) + f_ipos(b, 1))     +: 16];
          ln_b[b] = r1_dq[16*(16*(b/8) + f_ipos(b, 1) + 2) +: 16];
        end
        3'd3: begin
          ln_a[b] = r1_dq[16*(16*(b/8) + f_ipos(b, 2))     +: 16];
          ln_b[b] = r1_dq[16*(16*(b/8) + f_ipos(b, 2) + 4) +: 16];
        end
        3'd4: begin
          ln_a[b] = r1_dq[16*(16*(b/8) + f_ipos(b, 3))     +: 16];
          ln_b[b] = r1_dq[16*(16*(b/8) + f_ipos(b, 3) + 8) +: 16];
        end
        default: begin
          ln_a[b] = r1_lo[16*b +: 16];
          ln_b[b] = r1_hi[16*b +: 16];
        end
      endcase
      if (!r1_bf) begin
        ln_b[b]  = xrow[16*b +: 16];
        ln_tw[b] = yrow_r[16*b +: 16];
      end else begin
        case (r1_q.tw_sh)
          3'd0:    ln_tw[b] = tw_x[4][16*b +: 16];
          3'd1:    ln_tw[b] = tw_x[4][16*(b >> 1) +: 16];
          3'd2:    ln_tw[b] = tw_x[4][16*(b >> 2) +: 16];
          3'd3:    ln_tw[b] = tw_x[4][16*(b >> 3) +: 16];
          default: ln_tw[b] = tw_x[4][15:0];
        endcase
      end
    end
  end

  // ---------------- R2 tag ----------------
  btag_t r2_d;
  always_comb begin
    r2_d = '0;
    if (r1_bf) begin
      r2_d.v      = 1'b1;
      r2_d.mode   = r1_q.inv ? M_GS : M_CT;
      r2_d.pc     = r1_q.pc;
      r2_d.perm   = r1_q.perm;
      r2_d.lo_v   = 1'b1;
      r2_d.hi_v   = 1'b1;
      r2_d.lo_row = r1_q.lo_row;
      r2_d.hi_row = r1_q.hi_row;
      r2_d.last   = r1_q.last;
    end else if (r1_ld) begin
      r2_d.v      = 1'b1;
      r2_d.mode   = M_LD;
      r2_d.pc     = r1_q.pc;
      r2_d.lo_v   = 1'b1;
      r2_d.lo_row = r1_q.lo_row;
      r2_d.last   = r1_q.last;
    end else if (r1_y || c1_pend) begin
      r2_d.v      = 1'b1;
      r2_d.mode   = M_PW;
      r2_d.pc     = c_pa;
      r2_d.neg    = c_neg;
      r2_d.lo_v   = 1'b1;
      if (c1_pend) begin
        r2_d.dsrc   = c_acc ? DS_DSHI : DS_ZERO;
        r2_d.lo_row = base_d | {3'd0, c1_grp[4:0], 1'b1};
        r2_d.last   = c1_last;
      end else begin
        r2_d.dsrc   = !c_acc ? DS_ZERO : (c_a_ast ? DS_DSLO : DS_R1LO);
        r2_d.lo_row = base_d | {3'd0, r1_q.grp[4:0], 1'b0};
      end
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      r2_q <= '0;
      r3_q <= '0;
      r3b_q <= '0;
      r4_q <= '0;
      r5_q <= '0;
    end else begin
      r2_q <= r2_d;
      r3_q <= r2_q;
      r3b_q <= r3_q;
      r4_q <= r3b_q;
      r5_q <= r4_q;
    end
  end

  // ---------------- lanes ----------------
  logic [15:0] top [16];
  logic [15:0] bot [16];
  logic [255:0] dsel;
  always_comb begin
    case (r4_q.dsrc)
      DS_R1LO: dsel = r1_lo;
      DS_DSLO: dsel = dslo_q;
      DS_DSHI: dsel = dshi_q;
      default: dsel = '0;
    endcase
  end

  for (genvar b = 0; b < 16; b++) begin : g_lane
    pe_lane u_lane (
      .clk       (clk),
      .pre_mode  (pre_mode),
      .pre_dbl   (r1_q.dbl),
      .pre_pc    (r1_bf || r1_ld ? r1_q.pc : c_pa),
      .in_a      (ln_a[b]),
      .in_b      (ln_b[b]),
      .in_tw     (ln_tw[b]),
      .in_ld     (ln_ld[b]),
      .redc1_pc  (r3_q.pc),
      .redc2_pc  (r3b_q.pc),
      .post_mode (r4_q.mode),
      .post_pc   (r4_q.pc),
      .post_neg  (r4_q.neg),
      .post_d    (dsel[16*b +: 16]),
      .top       (top[b]),
      .bot       (bot[b])
    );
  end

  // ---------------- output permutation -> R5 (bank ordered) ----------------
  logic [255:0] o_lo, o_hi;
  logic [15:0]  ov;
  always_comb begin
    for (int x = 0; x < 2; x++) begin
      for (int q = 0; q < 16; q++) begin
        case (r4_q.perm)
          3'd1:    ov = f_otop(q, 0) ? top[f_obeta(x, q, 0)] : bot[f_obeta(x, q, 0)];
          3'd2:    ov = f_otop(q, 1) ? top[f_obeta(x, q, 1)] : bot[f_obeta(x, q, 1)];
          3'd3:    ov = f_otop(q, 2) ? top[f_obeta(x, q, 2)] : bot[f_obeta(x, q, 2)];
          3'd4:    ov = f_otop(q, 3) ? top[f_obeta(x, q, 3)] : bot[f_obeta(x, q, 3)];
          default: ov = (x == 0) ? top[q] : bot[q];
        endcase
        if (x == 0) o_lo[16*q +: 16] = ov;
        else        o_hi[16*q +: 16] = ov;
      end
    end
  end

  always_ff @(posedge clk) begin
    wd_lo_q  <= o_lo;
    wd_hi_q  <= o_hi;
    r5_lob_q <= f_bk(r4_q.lo_row, ksel_q);
    r5_hib_q <= f_bk(r4_q.hi_row, ksel_q);
  end

  // ---------------- STORE / READ outputs ----------------
  assign out_valid = r1_q.v && (r1_q.kind == FK_ST);
  assign out_data  = c_rev ? f_rev16(r1_lo) : r1_lo;
  assign out_last  = r1_q.last;

  logic [15:0] rd_lane;
  always_comb begin
    rd_lane = '0;
    for (int c = 0; c < 16; c++) if (r1_q.lane == c[3:0]) rd_lane = r1_lo[16*c +: 16];
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rd_valid <= 1'b0;
      done     <= 1'b0;
    end else begin
      rd_valid <= r1_q.v && (r1_q.kind == FK_RD) && !fstall;
      done     <= (r5_q.v && r5_q.last) || (out_valid && out_ready && out_last);
    end
  end
  always_ff @(posedge clk) begin
    if (r1_q.v && (r1_q.kind == FK_RD)) rd_data <= rd_lane;
  end

  // ---------------- busy ----------------
  assign busy_pipe = (ar_q.v && (ar_q.kind != FK_RD)) || (sr_q.v && (sr_q.kind != FK_RD)) ||
                     (r1_q.v && (r1_q.kind != FK_RD)) || c1_pend ||
                     r2_q.v || r3_q.v || r3b_q.v || r4_q.v || r5_q.v || bv[0];

endmodule
