// rans_enc: byte-exact hardware version of shuttle_rans_encode (reference rans.c) followed by the
// pack_sig finalisation of the rANS region (memmove to the region start, zero padding, rlen).
//
// Symbol stream: encode order, i.e. flat index t = T-1 .. 0 with T = nq0 + nqs + nh:
//   h[nh-1]..h[0] (HINT table), qs[nqs-1]..qs[0] (QS table), q0[nq0-1]..q0[0] (Q0 table).
// Symbol t is coded on state x[t & 1] (ENC_RUN parity rules; nq0, nqs, nh are all even).
//
// Pipeline (one symbol per cycle, the two interleaved states alternate):
//   I : input register
//   L : slot = sym - LO, alphabet check, slot -> (freq, cdf), freq -> (rcp, rsh)
//   A : guard (pos < 12), renormalisation (k = 0..2 bytes, emitted backward), Phi = (x*rcp) >> 32
//   B : q = floor(x_r / f) = Phi >> (rsh + 8k)  (f = 1: q = x_r), x' = {q, cdf + x_r - q*f}
// A state's step therefore spans two cycles (A then B) and the other state uses A meanwhile.
// The multiply uses the pre-renormalisation x: floor(x/f) = Phi >> rsh is exact for every
// x < 2^31 (Granlund-Montgomery bound, checked by the table generator), and
// floor(floor(x/f) / 2^8k) = floor((x >> 8k) / f).
//
// Memory: object memory 1, 64-bit words, little-endian byte lanes.  The rANS region starts at
// byte CSB+2, i.e. word CSB/8 lane 2.  Region byte j lives at "u" = j + 2 relative to word CSB/8.
// Port protocol: mem_req/mem_we/mem_addr/mem_wdata/mem_wmask are held until mem_gnt; read data
// is sampled from mem_rdata in the cycle after the granted read.
module rans_enc
  import shuttle_pkg::*;
  import rans_tab_pkg::*;
(
  input  logic        clk,
  input  logic        rst_n,
  input  logic [1:0]  lvl,         // sampled at start
  input  logic        start,       // pulse: begin a new encode (aborts a run in progress)
  // symbol stream in encode order
  input  logic        sym_valid,
  output logic        sym_ready,
  input  logic [15:0] sym_data,    // two's complement symbol value
  // object memory 1 port
  output logic        mem_req,
  output logic        mem_we,
  output logic [9:0]  mem_addr,
  output logic [63:0] mem_wdata,
  output logic [7:0]  mem_wmask,   // byte enables (write only)
  input  logic        mem_gnt,
  input  logic [63:0] mem_rdata,
  // status
  output logic        busy,
  output logic        done,        // one-cycle pulse at the end of a run
  output logic        fail,        // with/after done: encode failed (alphabet or overflow)
  output logic [10:0] rlen         // with/after done (fail = 0): rANS byte count
);

  localparam logic [30:0] RANS_L = 31'd8388608;  // 2^23

  typedef enum logic [2:0] {S_IDLE, S_RUN, S_FLUSH, S_FLUSHW, S_MOVE, S_DRAIN} st_t;
  st_t st;

  // ---------------------------------------------------------------- per-level constants
  logic [1:0]  lv;
  logic [12:0] c_T;       // total symbols
  logic [12:0] c_n;       // nq0
  logic [12:0] c_n4;      // nq0 + nqs
  logic [10:0] c_R;       // R_reserved
  logic [9:0]  c_base;    // word address of CSB/8
  always_comb begin
    case (lv)
      2'd0:    begin c_n = 13'd256;  c_T = 13'd1792; c_R = 11'd509;  c_base = 10'd4;  end
      2'd1:    begin c_n = 13'd512;  c_T = 13'd3072; c_R = 11'd879;  c_base = 10'd8;  end
      default: begin c_n = 13'd1024; c_T = 13'd6144; c_R = 11'd1927; c_base = 10'd16; end
    endcase
    c_n4 = {c_n[10:0], 2'b00};
  end

  // ---------------------------------------------------------------- state
  logic [12:0] in_rem;           // symbols still to accept
  logic        i_v, l_v, b_v;
  logic        fail_q;
  logic [30:0] x0, x1;
  logic [10:0] pos;              // backward write cursor (region byte index)
  logic [10:0] rlen_q;

  // stage I
  logic [15:0] i_sym;
  logic [1:0]  i_tbl;
  logic        i_s, i_last;
  // stage L
  logic        l_bad, l_one, l_s, l_last;
  logic [9:0]  l_f, l_cdf;
  logic [31:0] l_rcp;
  logic [3:0]  l_rsh;
  // stage B
  logic        b_s, b_last, b_one;
  logic [30:0] b_phi;
  logic [4:0]  b_sh;
  logic [20:0] b_xr;
  logic [9:0]  b_f, b_cx;

  // byte packer + write queue
  logic [63:0] acc_d;
  logic [7:0]  acc_m;
  logic [1:0]  wf_cnt;
  logic [9:0]  wf_a [2];
  logic [63:0] wf_d [2];
  logic [7:0]  wf_m [2];

  // flush / move
  logic [1:0]  fl_cnt;
  logic [8:0]  mv_rd;           // next source word (u-word index)
  logic [7:0]  mv_m;            // next destination word
  logic        mv_out;          // read granted last cycle
  logic [1:0]  q_cnt;
  logic [63:0] q_w [3];

  // ---------------------------------------------------------------- stage control
  logic a_go;       // stage L symbol leaves this cycle (to B or to failure)
  logic flush_go;   // flush emits two bytes this cycle
  logic a_fail;
  logic run;
  assign run  = (st == S_RUN);
  assign a_go = run & l_v & (wf_cnt != 2'd2);
  assign flush_go = (st == S_FLUSH) & (wf_cnt != 2'd2);

  logic l_take, i_take, in_take;
  assign l_take    = ~l_v | a_go;
  assign i_take    = ~i_v | l_take;
  assign sym_ready = ((st == S_RUN) & i_take & (in_rem != 13'd0)) |
                     ((st == S_DRAIN) & (in_rem != 13'd0));
  assign in_take   = sym_valid & sym_ready;

  // input index / table / state
  logic [12:0] in_t;
  logic [1:0]  in_tbl;
  assign in_t   = in_rem - 13'd1;
  assign in_tbl = (in_t >= c_n4) ? TB_HINT : (in_t >= c_n) ? TB_QS : TB_Q0;

  // ---------------------------------------------------------------- stage L lookup
  logic [15:0] lk_slot;
  logic [7:0]  lk_lo;
  logic        lk_bad;
  logic [19:0] lk_fc;
  logic [35:0] lk_rr;
  always_comb begin
    lk_lo   = rt_lo(lv, i_tbl);
    lk_slot = i_sym - {{8{lk_lo[7]}}, lk_lo};
    lk_bad  = lk_slot[15] | (lk_slot[14:0] >= {7'd0, rt_n(lv, i_tbl)});
    lk_fc   = rt_enc(lv, i_tbl, lk_slot[6:0]);
    lk_rr   = rt_rcp(lk_fc[19:10]);
  end

  // ---------------------------------------------------------------- stage A
  logic [30:0] xa;
  logic        ge1, ge2;
  logic [1:0]  ka;
  logic [62:0] pa;
  logic [20:0] xra;
  assign xa  = l_s ? x1 : x0;
  assign ge1 = ({1'b0, xa[30:21]} >= {1'b0, l_f});      // x >= f * 2^21
  assign ge2 = ({8'd0, xa[30:29]} >= l_f);               // x >= f * 2^29
  assign ka  = ge2 ? 2'd2 : ge1 ? 2'd1 : 2'd0;
  assign pa  = 63'(xa) * 63'(l_rcp);
  always_comb begin
    case (ka)
      2'd0:    xra = xa[20:0];
      2'd1:    xra = xa[28:8];
      default: xra = {6'd0, xa[30:16]};
    endcase
  end
  assign a_fail = a_go & (l_bad | (pos < 11'd12));

  // ---------------------------------------------------------------- stage B
  logic [30:0] qsh;
  logic [20:0] qb;
  logic [9:0]  lowb;
  logic [30:0] xb;
  assign qsh  = b_phi >> b_sh;
  assign qb   = b_one ? b_xr : qsh[20:0];
  assign lowb = b_cx - 10'(qb[9:0] * b_f);
  assign xb   = {qb, lowb};

  // ---------------------------------------------------------------- byte emission
  logic [1:0]  em_n;
  logic [7:0]  em_b1, em_b2;
  always_comb begin
    em_n  = 2'd0;
    em_b1 = xa[7:0];
    em_b2 = xa[15:8];
    if (flush_go) begin
      em_n = 2'd2;
      case (fl_cnt)
        2'd0:    begin em_b1 = x0[7:0];       em_b2 = x0[15:8];        end
        2'd1:    begin em_b1 = x0[23:16];     em_b2 = {1'b0, x0[30:24]}; end
        2'd2:    begin em_b1 = x1[7:0];       em_b2 = x1[15:8];        end
        default: begin em_b1 = x1[23:16];     em_b2 = {1'b0, x1[30:24]}; end
      endcase
    end else if (a_go & ~a_fail) begin
      em_n = ka;
    end
  end

  // packer: byte 1 -> region j = pos-1 (u = pos+1), byte 2 -> j = pos-2 (u = pos)
  logic [2:0]  ln1, ln2;
  logic [63:0] acc1_d, acc2_d, accn_d, push_d;
  logic [7:0]  acc1_m, acc2_m, accn_m, push_m;
  logic        push1, push2, push_v;
  logic [10:0] u1, u2;
  logic [9:0]  push_a;
  always_comb begin
    u1     = pos + 11'd1;
    u2     = pos + 11'd2;
    ln1    = u1[2:0];
    ln2    = pos[2:0];
    acc1_d = acc_d;
    acc1_m = acc_m;
    if (em_n != 2'd0) begin
      acc1_d[8*ln1 +: 8] = em_b1;
      acc1_m[ln1]        = 1'b1;
    end
    push1  = (em_n != 2'd0) & (ln1 == 3'd0);
    acc2_d = push1 ? 64'd0 : acc1_d;
    acc2_m = push1 ? 8'd0 : acc1_m;
    if (em_n == 2'd2) begin
      acc2_d[8*ln2 +: 8] = em_b2;
      acc2_m[ln2]        = 1'b1;
    end
    push2  = (em_n == 2'd2) & (ln2 == 3'd0);
    accn_d = push2 ? 64'd0 : acc2_d;
    accn_m = push2 ? 8'd0 : acc2_m;
    push_v = push1 | push2;
    push_d = push1 ? acc1_d : acc2_d;
    push_m = push1 ? acc1_m : acc2_m;
    push_a = c_base + (push1 ? 10'(u1[10:3]) : 10'(pos[10:3]));
    // final partial word after the flush (last byte written at u = pos + 2)
    if (st == S_FLUSHW) begin
      push_v = (acc_m != 8'd0) & (wf_cnt != 2'd2);
      push_d = acc_d;
      push_m = acc_m;
      push_a = c_base + 10'(u2[10:3]);
    end
  end

  // ---------------------------------------------------------------- memmove
  logic [8:0]  mv_last;     // u-word index of the last region byte (u = R + 1)
  logic [7:0]  mv_o;
  logic [2:0]  mv_p;
  logic        mv_wr_rdy, mv_rd_ok, mv_zero_push;
  logic [127:0] mv_cat;
  logic [63:0] mv_fun, mv_wd;
  logic [7:0]  mv_wm;
  logic [11:0] rl2, rr2;
  assign mv_last = 9'((c_R + 11'd1) >> 3);
  assign mv_o    = pos[10:3];
  assign mv_p    = pos[2:0];
  assign mv_wr_rdy    = (q_cnt >= 2'd2);
  assign mv_rd_ok     = (mv_rd <= mv_last) & ({1'b0, q_cnt} + {2'd0, mv_out} < 3'd3);
  assign mv_zero_push = (st == S_MOVE) & (mv_rd > mv_last) & ~mv_out & (q_cnt != 2'd3);
  assign mv_cat  = {q_w[1], q_w[0]};
  assign mv_fun  = 64'(mv_cat >> {mv_p, 3'b000});
  assign rl2     = {1'b0, rlen_q} + 12'd2;
  assign rr2     = {1'b0, c_R} + 12'd2;
  always_comb begin
    for (int i = 0; i < 8; i++) begin
      logic [11:0] u;
      u = {1'b0, mv_m, 3'(i)};
      mv_wm[i] = (u < rr2);
      if (u == 12'd0)       mv_wd[8*i +: 8] = rlen_q[7:0];
      else if (u == 12'd1)  mv_wd[8*i +: 8] = {5'd0, rlen_q[10:8]};
      else if (u < rl2)     mv_wd[8*i +: 8] = mv_fun[8*i +: 8];
      else                  mv_wd[8*i +: 8] = 8'd0;
    end
  end

  // ---------------------------------------------------------------- memory port
  logic mv_req_w, mv_req_r;
  assign mv_req_w = (st == S_MOVE) & mv_wr_rdy;
  assign mv_req_r = (st == S_MOVE) & ~mv_wr_rdy & mv_rd_ok;
  always_comb begin
    mem_req   = 1'b0;
    mem_we    = 1'b0;
    mem_addr  = wf_a[0];
    mem_wdata = wf_d[0];
    mem_wmask = wf_m[0];
    if (st == S_MOVE) begin
      mem_req   = mv_req_w | mv_req_r;
      mem_we    = mv_req_w;
      mem_addr  = c_base + 10'(mv_req_w ? mv_m : mv_rd);
      mem_wdata = mv_wd;
      mem_wmask = mv_req_w ? mv_wm : 8'd0;
    end else begin
      mem_req   = (wf_cnt != 2'd0);
      mem_we    = 1'b1;
    end
  end
  logic wf_pop;
  assign wf_pop = (st != S_MOVE) & (wf_cnt != 2'd0) & mem_gnt;

  // ---------------------------------------------------------------- sequential: control
  logic last_b;     // the t = 0 symbol completes in B this cycle
  assign last_b = b_v & b_last;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st     <= S_IDLE;
      lv     <= 2'd0;
      in_rem <= '0;
      i_v    <= 1'b0;
      l_v    <= 1'b0;
      b_v    <= 1'b0;
      fail_q <= 1'b0;
      x0     <= RANS_L;
      x1     <= RANS_L;
      pos    <= '0;
      rlen_q <= '0;
      acc_m  <= '0;
      wf_cnt <= '0;
      fl_cnt <= '0;
      mv_rd  <= '0;
      mv_m   <= '0;
      mv_out <= 1'b0;
      q_cnt  <= '0;
      done   <= 1'b0;
    end else begin
      done <= 1'b0;
      if (start) begin
        st     <= S_RUN;
        lv     <= lvl;
        in_rem <= (lvl == 2'd0) ? 13'd1792 : (lvl == 2'd1) ? 13'd3072 : 13'd6144;
        i_v    <= 1'b0;
        l_v    <= 1'b0;
        b_v    <= 1'b0;
        fail_q <= 1'b0;
        x0     <= RANS_L;
        x1     <= RANS_L;
        pos    <= (lvl == 2'd0) ? 11'd509 : (lvl == 2'd1) ? 11'd879 : 11'd1927;
        acc_m  <= '0;
        wf_cnt <= '0;
        fl_cnt <= '0;
        mv_out <= 1'b0;
        q_cnt  <= '0;
      end else begin
        // write queue occupancy
        wf_cnt <= wf_cnt + {1'b0, push_v & (st != S_MOVE)} - {1'b0, wf_pop};
        if (push_v & (st != S_MOVE)) begin
          acc_m <= (st == S_FLUSHW) ? 8'd0 : accn_m;
        end else if (st == S_RUN || st == S_FLUSH) begin
          acc_m <= accn_m;
        end
        pos <= pos - {9'd0, em_n};

        if (in_take) in_rem <= in_rem - 13'd1;

        case (st)
          S_RUN: begin
            if (i_take) i_v <= in_take;
            if (l_take) l_v <= i_v;
            b_v <= a_go & ~a_fail;
            if (b_v) begin
              if (b_s) x1 <= xb;
              else     x0 <= xb;
            end
            if (a_fail) begin
              fail_q <= 1'b1;
              st     <= S_DRAIN;
              i_v    <= 1'b0;
              l_v    <= 1'b0;
              b_v    <= 1'b0;
            end else if (last_b) begin
              st     <= S_FLUSH;
              fl_cnt <= 2'd0;
              if (pos < 11'd8) begin
                fail_q <= 1'b1;
                st     <= S_DRAIN;
              end
            end
          end
          S_FLUSH: begin
            if (flush_go) begin
              fl_cnt <= fl_cnt + 2'd1;
              if (fl_cnt == 2'd3) st <= S_FLUSHW;
            end
          end
          S_FLUSHW: begin
            // the partial word is pushed in the first FLUSHW cycle; wait for the queue to drain
            if (acc_m == 8'd0 && wf_cnt == 2'd0) begin
              st     <= S_MOVE;
              rlen_q <= c_R - pos;
              mv_rd  <= {1'b0, pos[10:3]};
              mv_m   <= 8'd0;
              mv_out <= 1'b0;
              q_cnt  <= 2'd0;
            end
          end
          S_MOVE: begin
            mv_out <= mv_req_r & mem_gnt;
            if (mv_req_r & mem_gnt) mv_rd <= mv_rd + 9'd1;
            if (mv_zero_push)       mv_rd <= mv_rd + 9'd1;
            q_cnt <= q_cnt + {1'b0, mv_out | mv_zero_push} - {1'b0, mv_req_w & mem_gnt};
            if (mv_req_w & mem_gnt) begin
              mv_m <= mv_m + 8'd1;
              if ({1'b0, mv_m} == mv_last) begin
                st   <= S_IDLE;
                done <= 1'b1;
              end
            end
          end
          S_DRAIN: begin
            if (in_rem == 13'd0 && wf_cnt == 2'd0 && !(in_take)) begin
              st   <= S_IDLE;
              done <= 1'b1;
            end
          end
          default: ;
        endcase
      end
    end
  end

  // ---------------------------------------------------------------- sequential: datapath
  always_ff @(posedge clk) begin
    // stage I
    if (run & i_take & in_take) begin
      i_sym  <= sym_data;
      i_tbl  <= in_tbl;
      i_s    <= in_t[0];
      i_last <= (in_t == 13'd0);
    end
    // stage L
    if (run & l_take & i_v) begin
      l_bad  <= lk_bad;
      l_f    <= lk_fc[19:10];
      l_cdf  <= lk_fc[9:0];
      l_one  <= (lk_fc[19:10] == 10'd1);
      l_rcp  <= lk_rr[31:0];
      l_rsh  <= lk_rr[35:32];
      l_s    <= i_s;
      l_last <= i_last;
    end
    // stage B
    if (a_go) begin
      b_s    <= l_s;
      b_last <= l_last;
      b_one  <= l_one;
      b_phi  <= pa[62:32];         // (x*rcp) >> 32 (x < 2^31, rcp < 2^32)
      b_sh   <= 5'(l_rsh) + {ka, 3'b000};
      b_xr   <= xra;
      b_f    <= l_f;
      b_cx   <= l_cdf + xra[9:0];
    end
    // packer data
    if (push_v & (st == S_FLUSHW)) acc_d <= 64'd0;
    else if (st == S_RUN || st == S_FLUSH) acc_d <= accn_d;
    else if (start) acc_d <= 64'd0;
    // write queue (two entries, entry 0 is the head)
    if (st != S_MOVE) begin
      if (wf_pop) begin
        wf_a[0] <= wf_a[1];
        wf_d[0] <= wf_d[1];
        wf_m[0] <= wf_m[1];
      end
      if (push_v) begin
        if (wf_cnt == 2'd0 || (wf_cnt == 2'd1 && wf_pop)) begin
          wf_a[0] <= push_a;
          wf_d[0] <= push_d;
          wf_m[0] <= push_m;
        end else begin
          wf_a[1] <= push_a;
          wf_d[1] <= push_d;
          wf_m[1] <= push_m;
        end
      end
    end
    // move queue (three entries, entry 0 = S[m+o])
    if (st == S_MOVE) begin
      logic        pop_q, push_q;
      logic [63:0] nw;
      logic [1:0]  wi;
      pop_q  = mv_req_w & mem_gnt;
      push_q = mv_out | mv_zero_push;
      nw     = mv_out ? mem_rdata : 64'd0;
      if (pop_q) begin
        q_w[0] <= q_w[1];
        q_w[1] <= q_w[2];
      end
      wi = q_cnt - {1'b0, pop_q};
      if (push_q) q_w[wi] <= nw;
    end
  end

  assign busy = (st != S_IDLE);
  assign fail = fail_q;
  assign rlen = rlen_q;

endmodule
