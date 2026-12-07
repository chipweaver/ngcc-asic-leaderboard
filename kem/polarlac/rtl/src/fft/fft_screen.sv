// fft_screen: PolarLAC FFT spectral screening engine (bit-exact fft_within_bound_int16).
// Summary:
//  * input: ternary candidate, 16 coeff/beat, stored raw in a 2-slot input buffer (sram 32x128:
//    row {slot,g} holds beat g of each quarter q in bits [32q+31:32q]) -> load of candidate k+1
//    overlaps compute of candidate k.
//  * data index idx in [0,M), M=N/2. Level n=2 is exact: v(idx) = (256 a[idx], 256 a[idx+M]); it is
//    formed on the fly by the first butterfly level (n=4). Then levels b = m-1 .. 0 (n = N/2^b,
//    partner distance 2^b, in-place index mapping), 4 butterflies/cycle, M/8 cycles per level.
//  * working storage: ping-pong sides 0/1, each 4 banks sram_1rw 64x64 (2 complex words / row):
//    bank = {idx[1], ^idx[m-1:2]}, row = idx[m-1:3], lane = idx[0]  -> every group of 8 words
//    (4 butterflies) touches each bank of a side exactly once (one read, later one write).
//  * pipeline: S0 issue (SRAM read) | S1 route -> operand regs, twiddle ROM | S2 multiply+round |
//    S3 add -> SRAM write (or |X|^2 pre-stage) | S4 magnitude test.  3 idle issue cycles between
//    levels (1RW: next level's reads must follow previous level's last write).
module fft_screen #(
  parameter bit EXT_MEM = 1'b0      // 1: working-memory banks are external (shared with polar_dec in polarlac_top)
) (
  input  logic        clk, rst_n,
  // external working-memory banks (bank b = side*4 + k), used when EXT_MEM = 1
  output logic [7:0]       xm_en,
  output logic [7:0]       xm_we,
  output logic [7:0][5:0]  xm_addr,
  output logic [7:0][63:0] xm_wdata,
  input  logic [7:0][63:0] xm_rdata,
  input  logic        abort,        // sync 1-cycle pulse: drop load + computation, no res_valid, idle next cycle
  input  logic        start,
  input  logic [2:0]  set,
  output logic        start_ready,
  input  logic        cin_valid,
  output logic        cin_ready,
  input  logic [31:0] cin_data,
  output logic        res_valid,
  output logic        res_accept
);
  // ------------------------------------------------------------------ set decode
  // nsel: 0 -> N=256 (m=7), 1 -> N=512 (m=8), 2 -> N=1024 (m=9);  m = log2(M) = log2(N/2)
  function automatic logic [1:0] nsel_of(input logic [2:0] s);
    case (s)
      3'd0, 3'd1: nsel_of = 2'd0;
      3'd2:       nsel_of = 2'd1;
      default:    nsel_of = 2'd2;
    endcase
  endfunction
  function automatic logic [12:0] bound_of(input logic [2:0] s);
    case (s)
      3'd0:    bound_of = 13'd576;
      3'd1:    bound_of = 13'd900;
      3'd2:    bound_of = 13'd1296;
      3'd3:    bound_of = 13'd1849;
      default: bound_of = 13'd4096;
    endcase
  endfunction

  // ------------------------------------------------------------------ input buffer / load
  logic        ld_active, ld_slot;
  logic [5:0]  ld_cnt;
  logic [1:0]  ld_nsel;
  logic [1:0]  slot_full;
  logic [2:0]  slot_set [2];
  logic        ib_rd;              // compute reads the input buffer this cycle
  logic        beat;

  assign start_ready = ~abort & ~ld_active & ~slot_full[ld_slot];
  assign cin_ready   = ~abort & ld_active & ~ib_rd;
  assign beat        = cin_valid & cin_ready;

  logic [5:0] ld_last;
  always_comb begin
    case (ld_nsel)
      2'd0:    ld_last = 6'd15;
      2'd1:    ld_last = 6'd31;
      default: ld_last = 6'd63;
    endcase
  end

  // beat j -> quarter q = j >> (m-5), g = j mod 2^(m-5)
  logic [1:0] ld_q;
  logic [3:0] ld_g;
  always_comb begin
    case (ld_nsel)
      2'd0:    begin ld_q = ld_cnt[3:2]; ld_g = {2'd0, ld_cnt[1:0]}; end
      2'd1:    begin ld_q = ld_cnt[4:3]; ld_g = {1'd0, ld_cnt[2:0]}; end
      default: begin ld_q = ld_cnt[5:4]; ld_g = ld_cnt[3:0];         end
    endcase
  end

  // compute-side state (declared early)
  logic        run, cp_slot, wside;
  logic [1:0]  cp_nsel;
  logic [12:0] cp_bound;
  logic [3:0]  lvl;                // current level b
  logic [5:0]  grp;                // group counter c
  logic [1:0]  gap;
  logic        issue;

  logic        ib_en, ib_we;
  logic [4:0]  ib_addr;
  logic [127:0] ib_wdata, ib_wmask, ib_rdata;
  logic [3:0]  m_cur;              // m of the candidate being computed
  assign m_cur = 4'd7 + {2'd0, cp_nsel};
  logic first_lvl;
  assign first_lvl = (lvl == m_cur - 4'd1);
  assign ib_rd   = issue & first_lvl & (grp[1:0] == 2'd0);
  assign ib_en   = ib_rd | beat;
  assign ib_we   = ~ib_rd;
  assign ib_addr = ib_rd ? {cp_slot, grp[5:2]} : {ld_slot, ld_g};
  assign ib_wdata = {4{cin_data}};
  assign ib_wmask = {{32{ld_q == 2'd3}}, {32{ld_q == 2'd2}}, {32{ld_q == 2'd1}}, {32{ld_q == 2'd0}}};

  sram_1rw #(.DEPTH(32), .WIDTH(128)) u_ibuf (
    .clk(clk), .en(ib_en), .we(ib_we), .addr(ib_addr), .wdata(ib_wdata), .wmask(ib_wmask), .rdata(ib_rdata));

  logic first_done;   // first level of the computing candidate fully issued -> its slot is free

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ld_active <= 1'b0; ld_slot <= 1'b0; ld_cnt <= '0; ld_nsel <= '0;
      slot_full <= '0; slot_set[0] <= '0; slot_set[1] <= '0;
    end else if (abort) begin
      ld_active <= 1'b0; ld_slot <= 1'b0; ld_cnt <= '0; slot_full <= '0;
    end else begin
      if (start && start_ready) begin
        ld_active <= 1'b1; ld_cnt <= '0;
        ld_nsel <= nsel_of(set);
        slot_set[ld_slot] <= set;
      end
      if (beat) begin
        ld_cnt <= ld_cnt + 6'd1;
        if (ld_cnt == ld_last) begin
          ld_active <= 1'b0;
          ld_slot   <= ~ld_slot;
        end
      end
      // slot_full: set by load completion, cleared when the first level of that slot is issued
      for (int s = 0; s < 2; s++) begin
        if (beat && ld_cnt == ld_last && ld_slot == s[0]) slot_full[s] <= 1'b1;
        else if (first_done && cp_slot == s[0])           slot_full[s] <= 1'b0;
      end
    end
  end

  // ------------------------------------------------------------------ compute sequencer (S0)
  logic [5:0] g_last;
  always_comb begin
    case (cp_nsel)
      2'd0:    g_last = 6'd15;
      2'd1:    g_last = 6'd31;
      default: g_last = 6'd63;
    endcase
  end
  logic lvl_end, cand_end, nxt_ok;
  assign issue    = run & (gap == 2'd0);
  assign lvl_end  = issue & (grp == g_last);
  assign cand_end = lvl_end & (lvl == 4'd0);
  assign first_done = lvl_end & first_lvl;
  logic   cp_slot_n;
  assign cp_slot_n = cand_end ? ~cp_slot : cp_slot;
  // a candidate may start when its slot is full (also right after the previous one ends)
  assign nxt_ok = slot_full[cp_slot_n] & ~(first_done & cp_slot_n == cp_slot);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      run <= 1'b0; cp_slot <= 1'b0; cp_nsel <= '0; cp_bound <= 13'd4096; lvl <= '0; grp <= '0; gap <= '0; wside <= 1'b0;
    end else if (abort) begin
      run <= 1'b0; cp_slot <= 1'b0; grp <= '0; gap <= '0;
    end else begin
      cp_slot <= cp_slot_n;
      if (!run || cand_end) begin
        if (nxt_ok) begin
          run     <= 1'b1;
          cp_nsel <= nsel_of(slot_set[cp_slot_n]);
          cp_bound <= bound_of(slot_set[cp_slot_n]);
          lvl     <= 4'd6 + {2'd0, nsel_of(slot_set[cp_slot_n])};
          grp     <= '0;
          gap     <= '0;
          wside   <= 1'b0;
        end else begin
          run <= 1'b0;
        end
      end else if (gap != 2'd0) begin
        gap <= gap - 2'd1;
      end else begin
        grp <= grp + 6'd1;
        if (lvl_end) begin
          grp   <= '0;
          lvl   <= lvl - 4'd1;
          gap   <= 2'd3;
          wside <= ~wside;
        end
      end
    end
  end

  // ---- S0 address / twiddle-index generation for (lvl, grp)
  // b >= 3 : base idx = insert0(c, at bit b-2) << 2 ; addrE = insert0(c>>1, b-3), addrO = addrE | 1<<(b-3)
  // b <= 2 : base idx = c << 3 ; addrE = addrO = c
  logic [5:0] aE, aO;
  logic       P0;
  logic [9:0] tw_i;                 // twiddle table index (class A / B)
  logic [7:0] rom_a;
  logic [1:0] cls;                  // 0: b>=2 (incl. first), 1: b==1, 2: b==0
  logic [3:0] u_sel, u_rot;         // per unit: ROM Y select, rotate by i
  logic [9:0] Mv;
  assign Mv = 10'd128 << cp_nsel;

  always_comb begin
    logic [5:0] ch, lo_mask;
    logic [3:0] p;
    aE = grp; aO = grp;
    if (lvl >= 4'd3) begin
      p       = lvl - 4'd3;
      ch      = {1'b0, grp[5:1]};
      lo_mask = (6'd1 << p) - 6'd1;
      aE      = ((ch & ~lo_mask) << 1) | (ch & lo_mask);
      aO      = aE | (6'd1 << p);
    end
    P0 = ^grp;
    cls = (lvl >= 4'd2) ? 2'd0 : (lvl == 4'd1 ? 2'd1 : 2'd2);
    tw_i = '0; rom_a = '0; u_sel = '0; u_rot = '0;
    case (cls)
      2'd0: begin
        tw_i  = (Mv >> lvl) + ({4'd0, grp} >> (lvl - 4'd2));
        rom_a = tw_i[9:2];
        u_sel = {4{tw_i[1]}};
        u_rot = {4{tw_i[0]}};
      end
      2'd1: begin
        tw_i  = (Mv >> 1) + {3'd0, grp, 1'b0};
        rom_a = tw_i[9:2];
        u_sel = {4{tw_i[1]}};
        u_rot = 4'b1100;
      end
      default: begin
        rom_a = Mv[9:2] + {2'd0, grp};
        u_sel = 4'b1100;
        u_rot = 4'b1010;
      end
    endcase
  end

  // ------------------------------------------------------------------ pipeline control regs
  typedef struct packed {
    logic       first;
    logic       last;        // level b == 0 (no write, magnitude test)
    logic       lgrp;        // last group of the candidate
    logic [1:0] cls;
    logic       P0;
    logic [5:0] aE, aO;
    logic       wside;
  } ctl_t;
  ctl_t c0, c1, c2, c3;
  logic c0v, c1v, c2v, c3v;
  logic [1:0] p1_jj;
  logic [7:0] p1_rom_a;
  logic [3:0] p1_sel, p1_rot;
  logic [2:0] p1_esel [4], p1_osel [4];   // per unit operand source {bank[1:0], lane}
  logic [2:0] esel [4], osel [4];
  always_comb
    for (int u = 0; u < 4; u++)
      case (cls)
        2'd0: begin  // u = {i1,i0}: E in bank {i1,P0}, O in bank {i1,~P0}, lane i0
          esel[u] = {u[1],  P0, u[0]};
          osel[u] = {u[1], ~P0, u[0]};
        end
        2'd1: begin  // u = {i2,i0}: E bank {0, P0^i2}, O bank {1, P0^i2}, lane i0
          esel[u] = {1'b0, P0 ^ u[1], u[0]};
          osel[u] = {1'b1, P0 ^ u[1], u[0]};
        end
        default: begin // u = {i2,i1}: bank {i1, P0^i2}, E lane 0, O lane 1
          esel[u] = {u[0], P0 ^ u[1], 1'b0};
          osel[u] = {u[0], P0 ^ u[1], 1'b1};
        end
      endcase

  assign c0v = issue;
  assign c0  = '{first: first_lvl, last: (lvl == 4'd0), lgrp: cand_end, cls: cls, P0: P0,
                 aE: aE, aO: aO, wside: wside};

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      c1v <= 1'b0; c2v <= 1'b0; c3v <= 1'b0;
    end else if (abort) begin   // squash in-flight groups: no further SRAM writes / magnitude tests
      c1v <= 1'b0; c2v <= 1'b0; c3v <= 1'b0;
    end else begin
      c1v <= c0v; c2v <= c1v; c3v <= c2v;
    end
  end
  always_ff @(posedge clk) begin
    c1 <= c0; c2 <= c1; c3 <= c2;
    p1_jj    <= grp[1:0];
    p1_rom_a <= rom_a;
    p1_sel   <= u_sel;
    p1_rot   <= u_rot;
    p1_esel  <= esel;
    p1_osel  <= osel;
  end

  // ------------------------------------------------------------------ working memory
  // bank k = {i1, P}; word = {im[15:0], re[15:0]}; lane0 = bits[31:0], lane1 = bits[63:32]
  logic        wm_en   [2][4];
  logic        wm_we   [2][4];
  logic [5:0]  wm_addr [2][4];
  logic [63:0] wm_wdata[2][4];
  logic [63:0] wm_rdata[2][4];
  logic [63:0] wdat [4];           // S3 write data per bank
  logic        rd_now, wr_now;
  assign rd_now = issue & ~first_lvl;
  assign wr_now = c3v & ~c3.last;

  genvar gs, gk;
  generate
    for (gs = 0; gs < 2; gs++) begin : g_side
      for (gk = 0; gk < 4; gk++) begin : g_bank
        localparam bit KP = (gk % 2) == 1;
        localparam bit SD = gs == 1;
        logic rd, wr;
        assign rd = rd_now & (wside != SD);          // read side = ~wside
        assign wr = wr_now & (c3.wside == SD);
        assign wm_en[gs][gk]    = rd | wr;
        assign wm_we[gs][gk]    = wr;
        assign wm_addr[gs][gk]  = wr ? ((KP == c3.P0) ? c3.aE : c3.aO)
                                     : ((KP == P0)    ? aE    : aO);
        assign wm_wdata[gs][gk] = wdat[gk];
        assign xm_en[gs*4+gk]    = wm_en[gs][gk];
        assign xm_we[gs*4+gk]    = wm_we[gs][gk];
        assign xm_addr[gs*4+gk]  = wm_addr[gs][gk];
        assign xm_wdata[gs*4+gk] = wm_wdata[gs][gk];
        if (EXT_MEM) begin : g_ext
          assign wm_rdata[gs][gk] = xm_rdata[gs*4+gk];
        end else begin : g_int
          sram_1rw #(.DEPTH(64), .WIDTH(64)) u_ram (
            .clk(clk), .en(wm_en[gs][gk]), .we(wm_we[gs][gk]), .addr(wm_addr[gs][gk]),
            .wdata(wm_wdata[gs][gk]), .wmask({64{1'b1}}), .rdata(wm_rdata[gs][gk]));
        end
`ifndef SYNTHESIS
        always @(posedge clk) if (rst_n && rd && wr) $error("fft_screen: SRAM port conflict side %0d bank %0d", gs, gk);
`endif
      end
    end
  endgenerate

  // ------------------------------------------------------------------ S1: routing + twiddle
  logic        rside1;             // side read in S1 = ~wside of that group
  assign rside1 = ~c1.wside;
  logic [31:0] w [4][2];           // [bank][lane] words of the read side
  always_comb
    for (int k = 0; k < 4; k++) begin
      w[k][0] = rside1 ? wm_rdata[1][k][31:0]  : wm_rdata[0][k][31:0];
      w[k][1] = rside1 ? wm_rdata[1][k][63:32] : wm_rdata[0][k][63:32];
    end

  function automatic logic [15:0] tern(input logic [1:0] code);
    tern = code[0] ? (code[1] ? 16'hFF00 : 16'h0100) : 16'h0000;
  endfunction

  logic [31:0] opE [4], opO [4];   // {im, re}
  always_comb
    for (int u = 0; u < 4; u++) begin
      logic [4:0] ci;
      ci = {1'b0, p1_jj, 2'b00} + u[4:0];          // coefficient index within beat: 4*jj + u
      if (c1.first) begin
        opE[u] = {tern(ib_rdata[64 + 2*ci +: 2]), tern(ib_rdata[0  + 2*ci +: 2])};
        opO[u] = {tern(ib_rdata[96 + 2*ci +: 2]), tern(ib_rdata[32 + 2*ci +: 2])};
      end else begin
        opE[u] = w[p1_esel[u][2:1]][p1_esel[u][0]];
        opO[u] = w[p1_osel[u][2:1]][p1_osel[u][0]];
      end
    end

  logic [8:0] xr, xi, yr, yi;
  fft_tw_rom u_rom (.a(p1_rom_a), .xr(xr), .xi(xi), .yr(yr), .yi(yi));

  logic [15:0] r_er [4], r_ei [4], r_or [4], r_oi [4];
  logic [8:0]  r_wr [4], r_wi [4];
  logic        r_rot [4];
  always_ff @(posedge clk)
    for (int u = 0; u < 4; u++) begin
      r_er[u] <= opE[u][15:0]; r_ei[u] <= opE[u][31:16];
      r_or[u] <= opO[u][15:0]; r_oi[u] <= opO[u][31:16];
      r_wr[u] <= p1_sel[u] ? yr : xr;
      r_wi[u] <= p1_sel[u] ? yi : xi;
      r_rot[u] <= p1_rot[u];
    end

  // ------------------------------------------------------------------ S2/S3: butterflies
  logic [15:0] o_ar [4], o_ai [4], o_br [4], o_bi [4];
  generate
    for (genvar u = 0; u < 4; u++) begin : g_bf
      fft_bfly u_bf (
        .clk(clk), .er(r_er[u]), .ei(r_ei[u]), .orr(r_or[u]), .oi(r_oi[u]),
        .wr(r_wr[u]), .wi(r_wi[u]), .rot(r_rot[u]),
        .ar(o_ar[u]), .ai(o_ai[u]), .br(o_br[u]), .bi(o_bi[u]));
    end
  endgenerate

  // ---- S3 write routing (inverse of the S1 read routing; class C never writes)
  always_comb
    for (int k = 0; k < 4; k++)
      for (int l = 0; l < 2; l++) begin
        int u;
        logic isE;
        if (c3.cls == 2'd1) begin      // bank {i1,P}: unit {P^P0, lane}, E if i1==0
          u   = 2 * (k[0] ^ c3.P0) + l;
          isE = ~k[1];
        end else begin                 // bank {i1,P}: unit {i1, lane}, E if P==P0
          u   = 2 * k[1] + l;
          isE = (k[0] == c3.P0);
        end
        wdat[k][32*l +: 32] = isE ? {o_ai[u], o_ar[u]} : {o_bi[u], o_br[u]};
      end

  // ------------------------------------------------------------------ S3/S4: |X|^2 test (last level)
  // r = rsh32(v, 8) for int16 v: r = v[15:8] + (v[7] & (|v[6:0] | ~v[15])), 9-bit signed in [-128,128]
  function automatic logic [8:0] rsh8(input logic [15:0] v);
    rsh8 = {v[15], v[15:8]} + {8'd0, v[7] & ((|v[6:0]) | ~v[15])};
  endfunction
  logic [8:0] mr [16];             // re,im pairs: [2j] re, [2j+1] im of output j (8 outputs)
  logic       m_v, m_lgrp;
  logic [12:0] bound_q;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      m_v <= 1'b0; m_lgrp <= 1'b0;
    end else if (abort) begin
      m_v <= 1'b0; m_lgrp <= 1'b0;
    end else begin
      m_v    <= c3v & c3.last;
      m_lgrp <= c3v & c3.last & c3.lgrp;
    end
  end
  always_ff @(posedge clk)
    for (int u = 0; u < 4; u++) begin
      mr[4*u+0] <= rsh8(o_ar[u]); mr[4*u+1] <= rsh8(o_ai[u]);
      mr[4*u+2] <= rsh8(o_br[u]); mr[4*u+3] <= rsh8(o_bi[u]);
    end
  // bound of the candidate whose last level is running (latched at its first last-level issue)
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) bound_q <= 13'd4096;
    else if (issue && lvl == 4'd0 && grp == 6'd0) bound_q <= cp_bound;

  logic [7:0] rej_j;
  generate
    for (genvar j = 0; j < 8; j++) begin : g_mag
      fft_magchk u_mag (.re(mr[2*j]), .im(mr[2*j+1]), .bound(bound_q), .rej(rej_j[j]));
    end
  endgenerate
  logic rej_now;
  assign rej_now = |rej_j;

  logic rej_acc;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rej_acc <= 1'b0; res_valid <= 1'b0; res_accept <= 1'b0;
    end else if (abort) begin
      rej_acc <= 1'b0; res_valid <= 1'b0;
    end else begin
      res_valid <= 1'b0;
      if (m_v) begin
        if (m_lgrp) begin
          res_valid  <= 1'b1;
          res_accept <= ~(rej_acc | rej_now);
          rej_acc    <= 1'b0;
        end else begin
          rej_acc <= rej_acc | rej_now;
        end
      end
    end
  end
endmodule
