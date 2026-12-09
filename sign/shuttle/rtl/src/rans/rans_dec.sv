// rans_dec: the rANS part of unpack_sig (reference packing.c / rans.c) in hardware.
//
// Reads rlen and the rANS region from object memory 1 (region at byte CSB+2 = word CSB/8,
// lane 2; region byte j at "u" = j + 2 relative to word CSB/8), and accepts exactly when the
// reference accepts:
//   rlen <= R, zero padding in [rlen, R), rlen >= 8, initial states in [L, 256L),
//   no overrun (a byte is needed while bp >= rlen), bp == rlen at the end, both terminal
//   states == L, and the re-encode guard of the reference re-encoding (see below).
// The reference re-encodes the decoded symbols and compares bytes.  For a stream the decoder
// accepts, re-encoding reproduces it byte for byte (every encoder step inverts the decoder step),
// so the only extra rejection is the encoder's guard `pos < 12` before a step.  The encoder's
// pos is non-increasing, so the guard binds at its last step, symbol t = 0, which is the FIRST
// decoder step:  pos_0 = R - (rlen - 8 - e0), e0 = bytes pulled by decode step t = 0.
//   reject  <=>  R - (rlen - 8 - e0) < 12  <=>  rlen - e0 > R - 4.
// (The encoder's flush check pos == 0 needs rlen > R, already rejected.)
//
// Symbols leave in decode order t = 0 .. T-1 (Q0, QS, HINT) with their flat index; symbol t uses
// state x[t & 1].  Two-stage per-state step, the two states interleaved (1 symbol / cycle):
//   A : val = x mod 1024 -> (slot, freq, cdf);   B : y = freq*(x >> 10) + val - cdf, renorm.
// On reject the run stops at once (done with accept = 0; symbols already delivered are void).
// Memory port: mem_req/mem_addr held until mem_gnt; mem_rdata sampled the cycle after the grant.
module rans_dec
  import shuttle_pkg::*;
  import rans_tab_pkg::*;
(
  input  logic        clk,
  input  logic        rst_n,
  input  logic [1:0]  lvl,          // sampled at start
  input  logic        start,        // pulse: begin decoding (aborts a run in progress)
  // object memory 1 read port
  output logic        mem_req,
  output logic [9:0]  mem_addr,
  input  logic        mem_gnt,
  input  logic [63:0] mem_rdata,
  // decoded symbols (decode order)
  output logic        out_valid,
  input  logic        out_ready,
  output logic [7:0]  out_sym,      // two's complement symbol value
  output logic [12:0] out_idx,      // flat index t (q0: t, qs: t - n, hint: t - 4n)
  // status
  output logic        busy,
  output logic        done,         // one-cycle pulse
  output logic        accept        // with/after done
);

  localparam logic [30:0] RANS_L = 31'd8388608;  // 2^23

  typedef enum logic [2:0] {D_IDLE, D_HDR, D_INIT, D_RUN, D_FIN, D_WAIT} st_t;
  st_t st;

  // ---------------------------------------------------------------- per-level constants
  logic [1:0]  lv;
  logic [12:0] c_T, c_n, c_n4;
  logic [10:0] c_R;
  logic [9:0]  c_base;
  logic [7:0]  c_last;     // last region word (u = R + 1)
  always_comb begin
    case (lv)
      2'd0:    begin c_n = 13'd256;  c_T = 13'd1792; c_R = 11'd509;  c_base = 10'd4;  end
      2'd1:    begin c_n = 13'd512;  c_T = 13'd3072; c_R = 11'd879;  c_base = 10'd8;  end
      default: begin c_n = 13'd1024; c_T = 13'd6144; c_R = 11'd1927; c_base = 10'd16; end
    endcase
    c_n4   = {c_n[10:0], 2'b00};
    c_last = 8'((c_R + 11'd1) >> 3);
  end

  // ---------------------------------------------------------------- state
  logic        rej;                 // rejection seen (sticky until start)
  logic        acc_q;
  logic [10:0] rlen_q;
  logic        rlen_known;
  logic [7:0]  dlast;               // last data word = (rlen + 1) >> 3
  // read engine
  logic [7:0]  rd_idx, rd_out_idx, cap_idx;
  logic        rd_out, cap_v;
  logic [63:0] cap_w;
  logic [7:0]  wpushed;             // data words pushed so far
  // word queue (entry 0 = word holding byte u = ub)
  logic [2:0]  wq_cnt;
  logic [63:0] wq [4];
  logic [10:0] ub;                  // u of the next byte to pull (= bp + 2)
  logic [10:0] rem;                 // rlen - bp
  // states / pipeline
  logic [30:0] x0, x1;
  logic [12:0] ta;                  // next index to issue into stage A
  logic        b_v, b_s, b_first, b_last;
  logic [9:0]  b_f, b_d;
  logic [20:0] b_xh;
  logic [7:0]  b_sym;
  logic [12:0] b_idx;
  // output FIFO
  logic [2:0]  of_cnt;
  logic [1:0]  of_wp, of_rp;
  logic [20:0] of_d [4];

  // ---------------------------------------------------------------- read engine
  logic rd_issue, cap_push, cap_rej, all_read;
  logic [2:0] inflight;
  assign inflight = {2'd0, rd_out} + {2'd0, cap_v};
  assign rd_issue = (st != D_IDLE) & ~rej & (rd_idx <= c_last) &
                    ((rd_idx == 8'd0) | rlen_known) &
                    ({1'b0, wq_cnt} + {1'b0, inflight} < 4'd4);
  assign mem_req  = rd_issue;
  assign mem_addr = c_base + {2'd0, rd_idx};
  assign all_read = (rd_idx > c_last) & ~rd_out & ~cap_v;

  // capture stage: padding check, header, data push
  logic [15:0] cap_rl;
  logic [11:0] cap_rl2, rr2;
  logic        cap_pad_bad, cap_data;
  always_comb begin
    cap_rl  = (cap_idx == 8'd0) ? cap_w[15:0] : {5'd0, rlen_q};
    cap_rl2 = cap_rl[11:0] + 12'd2;
    rr2     = {1'b0, c_R} + 12'd2;
    cap_pad_bad = 1'b0;
    for (int i = 0; i < 8; i++) begin
      logic [11:0] u;
      u = {1'b0, cap_idx, 3'(i)};
      if (u >= 12'd2 && u >= cap_rl2 && u < rr2 && cap_w[8*i +: 8] != 8'd0) cap_pad_bad = 1'b1;
    end
    cap_data = ({1'b0, cap_idx, 3'b000} < cap_rl2);
    cap_rej  = 1'b0;
    if (cap_v) begin
      if (cap_idx == 8'd0 && (cap_w[15:0] > {5'd0, c_R} || cap_w[15:0] < 16'd8)) cap_rej = 1'b1;
      if (cap_pad_bad) cap_rej = 1'b1;
    end
  end
  assign cap_push = cap_v & cap_data & ~cap_rej;

  // ---------------------------------------------------------------- stage A
  logic [12:0] ta_n;
  logic [1:0]  ta_tbl;
  logic        a_fire, b_fire;
  logic [30:0] xa;
  logic [26:0] lk;
  logic [7:0]  lk_lo;
  assign ta_tbl = (ta >= c_n4) ? TB_HINT : (ta >= c_n) ? TB_QS : TB_Q0;
  assign xa     = ta[0] ? x1 : x0;
  assign lk     = rt_dec(lv, ta_tbl, xa[9:0]);
  assign lk_lo  = rt_lo(lv, ta_tbl);
  assign a_fire = (st == D_RUN) & ~rej & (ta != c_T) & (~b_v | b_fire) &
                  ({1'b0, of_cnt} + {3'd0, b_v} < 4'd4);

  // ---------------------------------------------------------------- stage B
  logic        bytes_ok, data_all;
  logic [7:0]  by0, by1;
  logic [30:0] y, xb;
  logic [1:0]  kb;
  logic        b_over, b_guard;
  logic [3:0]  lane_n;
  logic        b_pop;
  assign data_all = rlen_known & (wpushed > dlast);
  assign bytes_ok = (wq_cnt >= 3'd2) | ((wq_cnt == 3'd1) & (ub[2:0] != 3'd7)) | data_all;
  always_comb begin
    by0 = wq[0][8*ub[2:0] +: 8];
    by1 = (ub[2:0] == 3'd7) ? wq[1][7:0] : wq[0][8*(ub[2:0]+3'd1) +: 8];
  end
  assign y  = b_f * b_xh + b_d;   // 31-bit context: y < 2^31
  assign kb = (y[30:15] == 16'd0) ? 2'd2 : (y[30:23] == 8'd0) ? 2'd1 : 2'd0;
  always_comb begin
    case (kb)
      2'd0:    xb = y;
      2'd1:    xb = {y[22:0], by0};
      default: xb = {y[14:0], by0, by1};
    endcase
  end
  assign b_fire  = b_v & bytes_ok & ~rej;
  assign b_over  = ({9'd0, kb} > rem);
  // guard of the reference re-encode: rlen - e0 > R - 4
  assign b_guard = b_first & ({1'b0, rlen_q} + 12'd4 > {1'b0, c_R} + {10'd0, kb});
  assign lane_n  = {1'b0, ub[2:0]} + {2'd0, kb};
  assign b_pop   = b_fire & lane_n[3];

  // init (initial states, big-endian: x1 = bytes 0..3, x0 = bytes 4..7)
  logic [31:0] ix1, ix0;
  logic        init_go, init_bad;
  assign ix1 = {wq[0][23:16], wq[0][31:24], wq[0][39:32], wq[0][47:40]};
  assign ix0 = {wq[0][55:48], wq[0][63:56], wq[1][7:0],  wq[1][15:8]};
  assign init_go  = (st == D_INIT) & ~rej & (wq_cnt >= 3'd2);
  assign init_bad = ix1[31] | (ix1[30:23] == 8'd0) | ix0[31] | (ix0[30:23] == 8'd0);

  // word queue pop/push
  logic wq_pop;
  assign wq_pop = init_go | b_pop;

  // output FIFO
  logic of_push, of_pop;
  assign of_push   = b_fire & ~b_over & ~b_guard;
  assign out_valid = (of_cnt != 3'd0) & ~rej;
  assign of_pop    = out_valid & out_ready;
  assign out_sym   = of_d[of_rp][20:13];
  assign out_idx   = of_d[of_rp][12:0];

  // ---------------------------------------------------------------- control
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st         <= D_IDLE;
      lv         <= 2'd0;
      rej        <= 1'b0;
      acc_q      <= 1'b0;
      rlen_q     <= '0;
      rlen_known <= 1'b0;
      dlast      <= '0;
      rd_idx     <= '0;
      rd_out_idx <= '0;
      rd_out     <= 1'b0;
      cap_v      <= 1'b0;
      cap_idx    <= '0;
      wpushed    <= '0;
      wq_cnt     <= '0;
      ub         <= '0;
      rem        <= '0;
      x0         <= RANS_L;
      x1         <= RANS_L;
      ta         <= '0;
      b_v        <= 1'b0;
      of_cnt     <= '0;
      of_wp      <= '0;
      of_rp      <= '0;
      done       <= 1'b0;
    end else begin
      done <= 1'b0;
      if (start) begin
        st         <= D_HDR;
        lv         <= lvl;
        rej        <= 1'b0;
        acc_q      <= 1'b0;
        rlen_known <= 1'b0;
        rd_idx     <= '0;
        rd_out     <= 1'b0;
        cap_v      <= 1'b0;
        wpushed    <= '0;
        wq_cnt     <= '0;
        ta         <= '0;
        b_v        <= 1'b0;
        of_cnt     <= '0;
        of_wp      <= '0;
        of_rp      <= '0;
      end else if (st != D_IDLE) begin
        // read engine
        rd_out <= rd_issue & mem_gnt;
        if (rd_issue & mem_gnt) begin
          rd_idx     <= rd_idx + 8'd1;
          rd_out_idx <= rd_idx;
        end
        cap_v   <= rd_out;
        cap_idx <= rd_out_idx;
        if (cap_v && cap_idx == 8'd0) begin
          rlen_q     <= cap_w[10:0];
          rlen_known <= 1'b1;
          dlast      <= 8'((cap_w[10:0] + 11'd1) >> 3);
        end
        if (cap_push) wpushed <= wpushed + 8'd1;
        wq_cnt <= wq_cnt + {2'd0, cap_push} - {2'd0, wq_pop};

        // output FIFO
        if (of_push) of_wp <= of_wp + 2'd1;
        if (of_pop)  of_rp <= of_rp + 2'd1;
        of_cnt <= of_cnt + {2'd0, of_push} - {2'd0, of_pop};

        // pipeline
        if (a_fire) ta <= ta + 13'd1;
        if (a_fire)      b_v <= 1'b1;
        else if (b_fire) b_v <= 1'b0;
        if (b_fire) begin
          if (b_s) x1 <= xb;
          else     x0 <= xb;
          ub  <= ub + {9'd0, kb};
          rem <= rem - {9'd0, kb};
        end
        if (init_go) begin
          x1  <= ix1[30:0];
          x0  <= ix0[30:0];
          ub  <= 11'd10;
          rem <= rlen_q - 11'd8;
        end

        // rejection sources
        if (cap_rej || (init_go && init_bad) || (b_fire && (b_over || b_guard))) rej <= 1'b1;

        case (st)
          D_HDR:  if (rlen_known) st <= D_INIT;
          D_INIT: if (init_go) st <= D_RUN;
          D_RUN:  if (b_fire && b_last) st <= D_FIN;
          D_FIN: begin
            if (rem != 11'd0 || x0 != RANS_L || x1 != RANS_L) rej <= 1'b1;
            st <= D_WAIT;
          end
          default: ;
        endcase
        // completion
        if (rej || cap_rej || (init_go && init_bad) || (b_fire && (b_over || b_guard))) begin
          st    <= D_IDLE;
          done  <= 1'b1;
          acc_q <= 1'b0;
          of_cnt <= '0;
        end else if (st == D_WAIT && all_read && of_cnt == 3'd0) begin
          st    <= D_IDLE;
          done  <= 1'b1;
          acc_q <= 1'b1;
        end
      end
    end
  end

  // ---------------------------------------------------------------- datapath registers
  always_ff @(posedge clk) begin
    if (rd_out) cap_w <= mem_rdata;
    // word queue: shift on pop, push behind the remaining entries
    begin
      logic [2:0] wi;
      if (wq_pop) begin
        wq[0] <= wq[1];
        wq[1] <= wq[2];
        wq[2] <= wq[3];
      end
      wi = wq_cnt - {2'd0, wq_pop};
      if (cap_push) wq[wi[1:0]] <= cap_w;
    end
    if (a_fire) begin
      b_s     <= ta[0];
      b_first <= (ta == 13'd0);
      b_last  <= (ta == c_T - 13'd1);
      b_f     <= lk[19:10];
      b_d     <= xa[9:0] - lk[9:0];
      b_xh    <= xa[30:10];
      b_sym   <= lk_lo + {1'b0, lk[26:20]};
      b_idx   <= ta;
    end
    if (of_push) of_d[of_wp] <= {b_sym, b_idx};
  end

  assign busy   = (st != D_IDLE);
  assign accept = acc_q;

endmodule
