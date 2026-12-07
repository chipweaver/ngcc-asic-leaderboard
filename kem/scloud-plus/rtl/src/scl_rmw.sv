`timescale 1ns/1ps
// Packed-10 read-modify-write datapath for one set of NB CT banks (the caller
// time-shares it between banks 0..NB-1 and NB..2NB-1, which run one cycle apart).
// For bank word w (phase ph = w mod 5, head width h = 2*ph bits) of a row whose
// coefficients are packed 10 bits each from bit 0:
//   head  bits [0,h)          : high part of a coefficient started in word w-1
//   full  bits h+10t, t=0..11 : complete coefficients
//   tail  bits [h+120,128)    : low (8-h) bits of a coefficient continued in w+1
// new C = C + sum_r s[p][r] * A_r (+ E1_p)   (mod 2^10 per coefficient), r = 0..NR-1, with the
// tail's signed carry passed to the next word's head through cin/cout (per bank).
// Four stages: the A-side inputs (a/sp/neg/e1/e1_en/ph) presented in cycle t are registered, the
// ternary signs already combined with neg; four quarter sums of the terms, each with the count of
// its own negated terms, are formed in t+1 and registered; in t+2 they are added, aligned to the C word's bit positions and registered; in
// t+3 the C word (c/cin) is added field by field in place (one 128-bit add with the carries cut
// at each field's top bit) and the tail carry is formed (cn/cout). The word phase is held as one-hot copies per lane and per bank so
// no shift select drives more than one lane or bank.
module scl_rmw #(parameter NR = 32, NB = 6) (
    input  wire              clk,
    input  wire [128*NR-1:0] a,        // lane r word at [128r +: 128]              (cycle t)
    input  wire [2*NR*NB-1:0] sp,      // bank p: NR ternary values at [2NR*p +: 2NR] (cycle t)
    input  wire              neg,      // subtract (Decaps)                          (cycle t)
    input  wire [128*NB-1:0] e1,       // bank p: packed10 image of E1 for this word (cycle t)
    input  wire              e1_en,    // add (neg: subtract) the E1 image            (cycle t)
    input  wire [2:0]        ph,       // word phase 0..4                            (cycle t)
    input  wire [128*NB-1:0] c,        // bank p word at [128p +: 128]               (cycle t+3)
    input  wire [7*NB-1:0]   cin,      // bank p carry-in (signed 7-bit)             (cycle t+3)
    output wire [128*NB-1:0] cn,       // new words                                  (cycle t+3)
    output wire [7*NB-1:0]   cout
);
  function automatic [1:0] eff(input [1:0] s, input ng);
    eff = ng ? ((s == 2'b01) ? 2'b11 : (s == 2'b11) ? 2'b01 : 2'b00) : s;
  endfunction
  function automatic [9:0] tinv(input [1:0] e, input [9:0] v);
    tinv = (e == 2'b01) ? v : (e == 2'b11) ? ~v : 10'd0;
  endfunction
  function automatic [15:0] tinv16(input [1:0] e, input [7:0] v);
    tinv16 = (e == 2'b01) ? {8'd0, v} : (e == 2'b11) ? ~{8'd0, v} : 16'd0;
  endfunction
  function automatic [4:0] onehot(input [2:0] p);
    onehot = 5'd1 << p;
  endfunction
  // x >> 2*ph for a one-hot phase
  function automatic [127:0] rsh(input [127:0] x, input [4:0] o);
    rsh = ({128{o[0]}} & x) | ({128{o[1]}} & (x >> 2)) | ({128{o[2]}} & (x >> 4)) |
          ({128{o[3]}} & (x >> 6)) | ({128{o[4]}} & (x >> 8));
  endfunction
  function automatic [127:0] lsh(input [127:0] x, input [4:0] o);
    lsh = ({128{o[0]}} & x) | ({128{o[1]}} & (x << 2)) | ({128{o[2]}} & (x << 4)) |
          ({128{o[3]}} & (x << 6)) | ({128{o[4]}} & (x << 8));
  endfunction
  // tail mask: low (8 - 2*ph) bits
  function automatic [7:0] tmask(input [4:0] o);
    tmask = ({8{o[0]}} & 8'hff) | ({8{o[1]}} & 8'h3f) | ({8{o[2]}} & 8'h0f) | ({8{o[3]}} & 8'h03);
  endfunction
  // top bit of every field (head [0,h), full h+10t.., tail [h+120,128)) for a one-hot phase
  function automatic [127:0] msbm(input [4:0] o);
    integer i, h;
    reg [127:0] m;
    begin
      msbm = 128'd0;
      for (i = 0; i < 5; i = i + 1) begin
        h = 2 * i;
        m = 128'd0;
        if (h > 0) m[h-1] = 1'b1;
        for (integer t = 0; t < 12; t = t + 1) m[h + 10*t + 9] = 1'b1;
        if (h < 8) m[127] = 1'b1;
        if (o[i]) msbm = msbm | m;
      end
    end
  endfunction
  // head mask: low 2*ph bits
  function automatic [7:0] hmask8(input [4:0] o);
    hmask8 = ({8{o[1]}} & 8'h03) | ({8{o[2]}} & 8'h0f) | ({8{o[3]}} & 8'h3f) | ({8{o[4]}} & 8'hff);
  endfunction

  // ---------------- input registers (cycle t -> t+1) ----------------
  // the phase copies are kept apart in synthesis: register merging is disabled for ohr_q
  reg  [128*NR-1:0] a_q;
  reg  [2*NR*NB-1:0] sp_q;               // effective signs (neg applied)
  reg  [1:0]        ee_q;                 // effective sign of the E1 term
  reg               neg_q, e1en_q;
  reg  [128*NB-1:0] e1_q;
  reg  [4:0]        ohr_qa [0:NR-1];     // phase per lane (stage A)
  reg  [4:0]        ohr_qe [0:NB-1];     // phase per bank (stage A, E1 image)
  integer r;
  always @(posedge clk) begin
    a_q <= a; neg_q <= neg; e1_q <= e1; e1en_q <= e1_en;
    for (r = 0; r < NR*NB; r = r + 1) sp_q[2*r +: 2] <= eff(sp[2*r +: 2], neg);
    ee_q <= eff(e1_en ? 2'b01 : 2'b00, neg);
    for (r = 0; r < NR; r = r + 1) ohr_qa[r] <= onehot(ph);
    for (r = 0; r < NB; r = r + 1) ohr_qe[r] <= onehot(ph);
  end

  // ---------------- stage A (cycle t+1) ----------------
  reg  [127:0] as [0:NR-1];
  reg  [7:0]   atm [0:NR-1];
  always @(*)
    for (r = 0; r < NR; r = r + 1) begin
      as[r]  = rsh(a_q[128*r +: 128], ohr_qa[r]);
      atm[r] = tmask(ohr_qa[r]);
    end

  genvar p;
  generate
    for (p = 0; p < NB; p = p + 1) begin : g_bank
      wire [2*NR-1:0] s = sp_q[2*NR*p +: 2*NR];
      reg  [1:0]   e [0:NR-1];
      reg  [1:0]   ee;
      reg  [6:0]   nneg;
      wire [127:0] e1w = e1_q[128*p +: 128];
      wire [127:0] e1s = rsh(e1w, ohr_qe[p]);
      wire [7:0]   etm = tmask(ohr_qe[p]);
      localparam NQ = NR / 4;
      reg  [119:0] fx [0:3]; reg [9:0] hx [0:3]; reg [15:0] tx [0:3];
      reg  [119:0] fx_q [0:3]; reg [9:0] hx_q [0:3]; reg [15:0] tx_q [0:3];
      reg  [9:0] ha_q; reg [15:0] ta_q;
      reg  [4:0]   ohr_qh, ohr_qb;           // phase of this bank (stage A2, stage B)
      integer t, q, k;
      reg  [3:0]   nq [0:3];                 // negated terms per quarter (quarter 0 includes E1)
      always @(*) begin
        for (q = 0; q < NR; q = q + 1) e[q] = s[2*q +: 2];
        ee = ee_q;
        for (k = 0; k < 4; k = k + 1) begin
          nq[k] = (k == 0) ? {3'd0, (ee == 2'b11)} : 4'd0;
          for (q = NQ*k; q < NQ*(k+1); q = q + 1) nq[k] = nq[k] + {3'd0, (e[q] == 2'b11)};
        end
        for (k = 0; k < 4; k = k + 1) begin
          for (t = 0; t < 12; t = t + 1) begin
            fx[k][10*t +: 10] = {6'd0, nq[k]} + ((k == 0) ? tinv(ee, e1s[10*t +: 10]) : 10'd0);
            for (q = NQ*k; q < NQ*(k+1); q = q + 1) fx[k][10*t +: 10] = fx[k][10*t +: 10] + tinv(e[q], as[q][10*t +: 10]);
          end
          hx[k] = {6'd0, nq[k]} + ((k == 0) ? tinv(ee, e1w[9:0]) : 10'd0);
          for (q = NQ*k; q < NQ*(k+1); q = q + 1) hx[k] = hx[k] + tinv(e[q], a_q[128*q +: 10]);
          tx[k] = {12'd0, nq[k]} + ((k == 0) ? tinv16(ee, e1s[127:120] & etm) : 16'd0);
          for (q = NQ*k; q < NQ*(k+1); q = q + 1) tx[k] = tx[k] + tinv16(e[q], as[q][127:120] & atm[q]);
        end
      end
      always @(posedge clk) begin
        for (k = 0; k < 4; k = k + 1) begin fx_q[k] <= fx[k]; hx_q[k] <= hx[k]; tx_q[k] <= tx[k]; end
        ohr_qh <= ohr_qe[p];
      end
      // ---------------- stage A2 (cycle t+2) ----------------
      reg  [119:0] fs; reg [15:0] ts;
      reg  [127:0] y_q;                      // term sums at the C word's bit positions (no head)
      always @(*) begin
        for (t = 0; t < 12; t = t + 1)
          fs[10*t +: 10] = fx_q[0][10*t +: 10] + fx_q[1][10*t +: 10] + fx_q[2][10*t +: 10] + fx_q[3][10*t +: 10];
        ts = tx_q[0] + tx_q[1] + tx_q[2] + tx_q[3];
      end
      always @(posedge clk) begin
        y_q  <= lsh({ts[7:0] & tmask(ohr_qh), fs}, ohr_qh);
        ha_q <= hx_q[0] + hx_q[1] + hx_q[2] + hx_q[3];
        ta_q <= ts;
        ohr_qb <= ohr_qh;
      end

      // ---------------- stage B (cycle t+3) ----------------
      wire [127:0] cw  = c[128*p +: 128];
      wire [127:0] hm  = msbm(ohr_qb);
      wire [127:0] hmask = {120'd0, hmask8(ohr_qb)};
      wire [9:0]   hy  = ha_q + {{3{cin[7*p+6]}}, cin[7*p +: 7]};
      wire [127:0] y   = y_q | ({118'd0, hy} & hmask);
      // tail carry: tail bits of c and the tail sum, shifted down by (8 - 2*ph)
      wire [7:0]   ctl = rsh(cw, ohr_qb) >> 120;
      wire [7:0]   tmq = tmask(ohr_qb);
      wire signed [15:0] tsum = $signed({8'd0, ctl & tmq}) + $signed(ta_q);
      wire [6:0]   co  = ({7{ohr_qb[0]}} & tsum[14:8]) | ({7{ohr_qb[1]}} & tsum[12:6]) |
                         ({7{ohr_qb[2]}} & tsum[10:4]) | ({7{ohr_qb[3]}} & tsum[8:2]);
      assign cn[128*p +: 128] = ((cw & ~hm) + (y & ~hm)) ^ ((cw ^ y) & hm);
      assign cout[7*p +: 7] = co;
    end
  endgenerate
endmodule
