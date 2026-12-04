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
// Three stages: the A-side inputs (a/sp/neg/e1/e1_en/ph) presented in cycle t are registered;
// the term sums are formed in t+1 and registered; in t+2 the C word (c/cin) is aligned, added
// and realigned (cn/cout). The word phase is held as one-hot copies per lane and per bank so
// no shift select drives more than one lane or bank.
module scl_rmw #(parameter NR = 32, NB = 6) (
    input  wire              clk,
    input  wire [128*NR-1:0] a,        // lane r word at [128r +: 128]              (cycle t)
    input  wire [2*NR*NB-1:0] sp,      // bank p: NR ternary values at [2NR*p +: 2NR] (cycle t)
    input  wire              neg,      // subtract (Decaps)                          (cycle t)
    input  wire [128*NB-1:0] e1,       // bank p: packed10 image of E1 for this word (cycle t)
    input  wire              e1_en,    // add (neg: subtract) the E1 image            (cycle t)
    input  wire [2:0]        ph,       // word phase 0..4                            (cycle t)
    input  wire [128*NB-1:0] c,        // bank p word at [128p +: 128]               (cycle t+2)
    input  wire [7*NB-1:0]   cin,      // bank p carry-in (signed 7-bit)             (cycle t+2)
    output wire [128*NB-1:0] cn,       // new words                                  (cycle t+2)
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
  // head mask: low 2*ph bits
  function automatic [7:0] hmask8(input [4:0] o);
    hmask8 = ({8{o[1]}} & 8'h03) | ({8{o[2]}} & 8'h0f) | ({8{o[3]}} & 8'h3f) | ({8{o[4]}} & 8'hff);
  endfunction

  // ---------------- input registers (cycle t -> t+1) ----------------
  // the phase copies are kept apart in synthesis: register merging is disabled for ohr_q
  reg  [128*NR-1:0] a_q;
  reg  [2*NR*NB-1:0] sp_q;
  reg               neg_q, e1en_q;
  reg  [128*NB-1:0] e1_q;
  reg  [4:0]        ohr_qa [0:NR-1];     // phase per lane (stage A)
  reg  [4:0]        ohr_qe [0:NB-1];     // phase per bank (stage A, E1 image)
  integer r;
  always @(posedge clk) begin
    a_q <= a; sp_q <= sp; neg_q <= neg; e1_q <= e1; e1en_q <= e1_en;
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
      reg  [119:0] fa; reg [9:0] ha; reg [15:0] ta;
      reg  [119:0] fa_q; reg [9:0] ha_q; reg [15:0] ta_q;
      reg  [4:0]   ohr_qb;                 // phase of this bank (stage B)
      integer t, q;
      always @(*) begin
        nneg = 7'd0;
        for (q = 0; q < NR; q = q + 1) begin
          e[q] = eff(s[2*q +: 2], neg_q);
          nneg = nneg + {6'd0, (e[q] == 2'b11)};
        end
        ee = eff(e1en_q ? 2'b01 : 2'b00, neg_q);
        nneg = nneg + {6'd0, (ee == 2'b11)};
        for (t = 0; t < 12; t = t + 1) begin
          fa[10*t +: 10] = {3'd0, nneg} + tinv(ee, e1s[10*t +: 10]);
          for (q = 0; q < NR; q = q + 1) fa[10*t +: 10] = fa[10*t +: 10] + tinv(e[q], as[q][10*t +: 10]);
        end
        ha = {3'd0, nneg} + tinv(ee, e1w[9:0]);
        for (q = 0; q < NR; q = q + 1) ha = ha + tinv(e[q], a_q[128*q +: 10]);
        ta = {9'd0, nneg} + tinv16(ee, e1s[127:120] & etm);
        for (q = 0; q < NR; q = q + 1) ta = ta + tinv16(e[q], as[q][127:120] & atm[q]);
      end
      always @(posedge clk) begin
        fa_q <= fa; ha_q <= ha; ta_q <= ta;
        ohr_qb <= ohr_qe[p];
      end

      // ---------------- stage B (cycle t+2) ----------------
      wire [127:0] cw  = c[128*p +: 128];
      wire [127:0] csh = rsh(cw, ohr_qb);
      wire [7:0]   tmq = tmask(ohr_qb);
      reg  [127:0] full_n;
      reg  [9:0]   hd;
      reg  signed [15:0] tsum;
      reg  [6:0]   co;
      always @(*) begin
        full_n = 128'd0;
        for (t = 0; t < 12; t = t + 1) full_n[10*t +: 10] = csh[10*t +: 10] + fa_q[10*t +: 10];
        hd   = cw[9:0] + ha_q + {{3{cin[7*p+6]}}, cin[7*p +: 7]};
        tsum = $signed({8'd0, csh[127:120] & tmq}) + $signed(ta_q);
        // carry = tsum >>> (8 - 2*ph); none for phase 4 (no tail)
        co   = ({7{ohr_qb[0]}} & tsum[14:8]) | ({7{ohr_qb[1]}} & tsum[12:6]) |
               ({7{ohr_qb[2]}} & tsum[10:4]) | ({7{ohr_qb[3]}} & tsum[8:2]);
        full_n[127:120] = tsum[7:0] & tmq;
      end
      // head bits [0, 2*ph) come from hd
      wire [127:0] hmask = {120'd0, hmask8(ohr_qb)};
      assign cn[128*p +: 128] = lsh(full_n, ohr_qb) | ({118'd0, hd} & hmask);
      assign cout[7*p +: 7] = co;
    end
  endgenerate
endmodule
