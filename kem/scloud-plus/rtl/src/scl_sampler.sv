`timescale 1ns/1ps
// Scloud+ noise sampler on a continuous XOF byte stream (64- or 128-bit words, LSB first).
//   bd2 : 2-bit fields  p -> p[1] - p[0]
//   bd4 : 4-bit fields  n -> (n[1:0]==0) - (n[3:2]==0)
//   bd6 : 3-bit fields  c -> accept if c < 6, bit = (c == 0)
//   bd12: 4-bit fields  c -> accept if c < 12, bit = (c == 0)
//   rejection modes: coefficient = bit_a - bit_b of consecutive accepted bits.
// Coefficients leave as 2-bit two's complement (00 = 0, 01 = +1, 11 = -1): up to 64 per
// cycle in bd2, 32 in bd4 and 16 in bd6/bd12, never more than o_lim.  'count' coefficients form
// one job; with 'cont' a new job keeps the bit state of the previous one.
module scl_sampler (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         start,
    input  wire         cont,
    input  wire [3:0]   bd,
    input  wire [16:0]  count,
    output wire         busy,
    input  wire         x_valid,
    input  wire [127:0] x_data,
    input  wire         x_two,     // 1: 128 bits valid, 0: low 64 bits
    output wire         x_ready,
    output wire         o_valid,
    output wire [6:0]   o_cnt,     // 1..64
    output wire [127:0] o_coef,    // coef i in [2i+1:2i]
    input  wire [6:0]   o_lim,     // writer limit (1..64); simulation cross-check only
    input  wire         o_ready,
    input  wire [11:0]  rowlen,    // the writer's row length and 10-bit mode of the job started with 'start'
    input  wire         ten
);
  reg  [255:0] ib;
  reg  [8:0]   ibn;
  reg  [127:0] ab;
  reg  [6:0]   abn;
  reg  [16:0]  left;
  reg          run;
  reg  [3:0]   md;
  assign busy = run;
  wire rej = (md == 4'd6) || (md == 4'd12);

  // ---------- direct modes: up to 64 coefficients from the low bits ----------
  reg [127:0] dco;
  integer i;
  always @(*) begin
    dco = 128'd0;
    for (i = 0; i < 64; i = i + 1) begin
      if (md == 4'd2) begin
        case (ib[2*i +: 2])
          2'b01: dco[2*i +: 2] = 2'b11;
          2'b10: dco[2*i +: 2] = 2'b01;
          default: dco[2*i +: 2] = 2'b00;
        endcase
      end else if (i < 32) begin
        case ({(ib[4*i +: 2] == 2'b00), (ib[4*i+2 +: 2] == 2'b00)})
          2'b10: dco[2*i +: 2] = 2'b01;
          2'b01: dco[2*i +: 2] = 2'b11;
          default: dco[2*i +: 2] = 2'b00;
        endcase
      end
    end
  end

  // ---------- rejection: 32 candidates -> compacted accepted bits (two stages) ----------
  // stage 1 (r_step): candidate flags are registered; stage 2: the registered flags are
  // compacted by a log-depth network (prefix reject counts, shifts by 1, 2, 4, 8, 16) and
  // appended to the accepted-bit buffer.
  reg [31:0] c_acc, c_bit; reg [3:0] cand;
  always @(*) begin
    for (i = 0; i < 32; i = i + 1) begin
      cand = (md == 4'd6) ? {1'b0, ib[3*i +: 3]} : ib[4*i +: 4];
      c_acc[i] = (md == 4'd6) ? (cand < 4'd6) : (cand < 4'd12);
      c_bit[i] = (cand == 4'd0);
    end
  end
  reg  [31:0] p_acc, p_bit; reg pend;      // stage 1: candidate flags
  reg  [31:0] q_b; reg [5:0] q_n; reg pend2; // stage 2: compacted bits and count
  reg  [5:0]  pc [0:5][0:31];      // inclusive prefix reject counts, level by level
  reg  [31:0] cv [0:5]; reg [31:0] cb [0:5]; reg [5:0] cd [0:5][0:31];
  reg  [31:0] accb; reg [5:0] accn;
  integer l, j;
  always @(*) begin
    for (j = 0; j < 32; j = j + 1) pc[0][j] = {5'd0, !p_acc[j]};
    for (l = 0; l < 5; l = l + 1)
      for (j = 0; j < 32; j = j + 1)
        pc[l+1][j] = (j >= (1 << l)) ? pc[l][j] + pc[l][j - (1 << l)] : pc[l][j];
    for (j = 0; j < 32; j = j + 1) begin
      cv[0][j] = p_acc[j]; cb[0][j] = p_bit[j];
      cd[0][j] = pc[5][j] - {5'd0, !p_acc[j]};           // rejects before j
    end
    for (l = 0; l < 5; l = l + 1)
      for (j = 0; j < 32; j = j + 1) begin
        if ((j + (1 << l) < 32) && cv[l][j + (1 << l)] && cd[l][j + (1 << l)][l]) begin
          cv[l+1][j] = 1'b1; cb[l+1][j] = cb[l][j + (1 << l)]; cd[l+1][j] = cd[l][j + (1 << l)];
        end else if (cv[l][j] && !cd[l][j][l]) begin
          cv[l+1][j] = 1'b1; cb[l+1][j] = cb[l][j]; cd[l+1][j] = cd[l][j];
        end else begin
          cv[l+1][j] = 1'b0; cb[l+1][j] = 1'b0; cd[l+1][j] = 6'd0;
        end
      end
    accb = cb[5] & cv[5];
    accn = 6'd32 - pc[5][31];
  end

  // ---------- output ----------
  wire [6:0]  mx   = rej ? 7'd16 : (md == 4'd2) ? 7'd64 : 7'd32;

  // lmx = min(left, mx), registered with left
  function automatic [6:0] mxf(input [3:0] m);
    mxf = ((m == 4'd6) || (m == 4'd12)) ? 7'd16 : (m == 4'd2) ? 7'd64 : 7'd32;
  endfunction
  function automatic [6:0] lmxf(input [16:0] l, input [6:0] x);
    lmxf = (l < {10'd0, x}) ? l[6:0] : x;
  endfunction
  reg  [6:0]  lmx;
  // cap = min(left, mx, writer limit) is held in a register: the sampler tracks the writer's row
  // remainder itself (the writer limit is min(row left, 12 or 64)), so the next cap is formed from
  // this cycle's count and the writer limit is not on the buffer-shift path
  function automatic [6:0] limf(input [11:0] rl, input tn);
    reg [6:0] lm; begin lm = tn ? 7'd12 : 7'd64; limf = (rl < {5'd0, lm}) ? rl[6:0] : lm; end
  endfunction
  function automatic [6:0] min7(input [6:0] a, input [6:0] b); min7 = (a < b) ? a : b; endfunction
  reg  [11:0] rl_left, rl_len; reg ten_q; reg [6:0] capq;
  wire [6:0]  cap  = capq;
  wire [8:0]  need = rej ? ((md == 4'd6) ? 9'd96 : 9'd128) : ((md == 4'd2) ? 9'd64 : 9'd128);
  wire [8:0]  dneed = (md == 4'd2) ? {1'd0, cap, 1'b0} : {cap, 2'b00};
  wire        d_ok = !rej && (ibn >= dneed) && (cap != 7'd0);
  wire [6:0]  pairs = {1'b0, abn[6:1]};
  wire [6:0]  r_cnt = (pairs >= cap) ? cap : pairs;
  reg  [127:0] rco;
  always @(*) begin
    rco = 128'd0;
    for (i = 0; i < 16; i = i + 1) begin
      case ({ab[2*i], ab[2*i+1]})
        2'b10: rco[2*i +: 2] = 2'b01;
        2'b01: rco[2*i +: 2] = 2'b11;
        default: rco[2*i +: 2] = 2'b00;
      endcase
    end
  end
  assign o_valid = run && (rej ? (r_cnt != 7'd0) : d_ok);
  assign o_cnt   = rej ? r_cnt : cap;
  assign o_coef  = rej ? rco : dco;
  wire take = o_valid && o_ready;

  // judged on the current levels so neither depends on this cycle's output handshake
  // ab (128 bits) receives at most three more 32-bit groups (pend2, pend, this step) before
  // this decision's group lands, so 96 bits of headroom keep it from overflowing
  wire r_step = run && rej && (ibn >= need) && ({1'b0, abn} + (pend ? 8'd32 : 8'd0) + (pend2 ? 8'd32 : 8'd0) <= 8'd96);
  wire [8:0] ib_use = rej ? (r_step ? need : 9'd0) : (take ? dneed : 9'd0);
  wire [8:0] ibn_after = ibn - ib_use;
  assign x_ready = run && (ibn_after <= 9'd128);
  wire [8:0] xin = x_two ? 9'd128 : 9'd64;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      run <= 1'b0; ibn <= 9'd0; abn <= 7'd0; left <= 17'd0; lmx <= 7'd0; pend <= 1'b0; pend2 <= 1'b0;
    end else begin
      if (start && !run) begin
        run <= 1'b1; md <= bd; left <= count; lmx <= lmxf(count, mxf(bd));
        rl_len <= rowlen; rl_left <= rowlen; ten_q <= ten;
        capq <= min7(lmxf(count, mxf(bd)), limf(rowlen, ten));
        if (!cont) begin ibn <= 9'd0; abn <= 7'd0; pend <= 1'b0; pend2 <= 1'b0; end
      end else if (run || pend || pend2) begin : step
        reg [255:0] nb; reg [127:0] na; reg [6:0] nan;
        nb = (ib >> ib_use) & ~({256{1'b1}} << ibn_after);
        if (x_valid && x_ready)
          nb = nb | ({128'd0, x_two ? x_data : {64'd0, x_data[63:0]}} << ibn_after);
        ib  <= nb;
        ibn <= ibn_after + ((x_valid && x_ready) ? xin : 9'd0);
        na = ab; nan = abn;
        if (rej && take) begin na = na >> {r_cnt[5:0], 1'b0}; nan = nan - {r_cnt[5:0], 1'b0}; end
        na = na & ~({128{1'b1}} << nan);
        if (pend2) begin na = na | ({96'd0, q_b} << nan); nan = nan + {1'b0, q_n}; end
        ab <= na; abn <= nan;
        pend2 <= pend; q_b <= accb; q_n <= accn;
        pend <= r_step;
        if (r_step) begin p_acc <= c_acc; p_bit <= c_bit; end
        if (take) begin : tk
          reg [11:0] rl_n;
          rl_n = (rl_left == {5'd0, o_cnt}) ? rl_len : rl_left - {5'd0, o_cnt};
          rl_left <= rl_n;
          capq <= min7(lmxf(left - {10'd0, o_cnt}, mx), limf(rl_n, ten_q));
          left <= left - {10'd0, o_cnt}; lmx <= lmxf(left - {10'd0, o_cnt}, mx);
          if (left == {10'd0, o_cnt}) run <= 1'b0;
        end
      end
    end
  end
`ifndef SYNTHESIS
  // cross-check on every accepted output: the applied cap equals min(left, mode cap, writer limit),
  // the reference formed combinationally from this cycle's left and mode cap (not from the registered
  // cap state) and the writer's own limit o_lim = min(row coefficients left, 12 or 64)
  integer cap_err = 0;
  integer cap_chk = 0;
  always @(posedge clk) if (rst_n && take) begin
    cap_chk = cap_chk + 1;
    if (capq != min7(lmxf(left, mx), o_lim)) begin
      cap_err = cap_err + 1;
      $display("SAMPLER_CAP_MISMATCH t=%0t capq=%0d left=%0d mx=%0d o_lim=%0d", $time, capq, left, mx, o_lim);
    end
  end
`endif
endmodule
