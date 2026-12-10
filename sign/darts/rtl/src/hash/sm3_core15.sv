// SM3 compression core, 3 rounds per 2 cycles (1.5 rounds/cycle).  Same ports and protocol as
// sm3_core; latency start (cycle t) -> done pulse in t+44 (sm3_core: t+65).
//   An SM3 round needs two carry-propagate additions in series (SS1, then TT1/TT2), and the next
//   round's SS1 needs the resolved TT1 (rotation) and P0(TT2).  Two full rounds per cycle (4 CPAs)
//   do not fit 6.0 ns; this core runs 3 CPAs per cycle, alternating
//     phase 0: round r complete; SS1 of round r+1 and the carry-save rows of its TT1/TT2
//              (all operands except the final CPA), registered in r2q/r4q;
//     phase 1: the two CPAs of round r+1 (from r2q/r4q), then round r+2 complete.
//   43 cycles (22 phase-0 + 21 phase-1 = 22 + 42 = 64 rounds).  In the last cycle (phase 0,
//   round 63) the half round r+1 = 64 is computed and discarded.
//   Message window: w[0] = W of the head round rc; phase 0 shifts by 1, phase 1 by 2 (two
//   expansions, both from the 16-word window).  T_j<<<j and (j >= 16) for rounds rc, rc+1 are
//   precomputed one cycle ahead into t0/t1, s0/s1.
// Timing: the core meets 6.0 ns only with compile_ultra (module level: 32.2 kGE, WNS 0.00);
// `compile -map_effort medium/high` leave -0.48 / -0.22 ns.  The synthesis flow compiles it as a
// separate block.
module sm3_core15
  import sm3_fn_pkg::*;
(
  input  logic         clk,
  input  logic         rst_n,
  input  logic         abort,
  input  logic         start,
  input  logic [255:0] cv_in,    // word k (A..H) at [255-32k -: 32]
  input  logic [511:0] blk_in,   // message byte i at [511-8i -: 8]
  output logic         busy,
  output logic         done,
  output logic [255:0] cv_out
);
  // datapath (no reset)
  logic [255:0] st, cv;
  logic [63:0]  r2q, r4q;        // carry-save TT1 / TT2 of the half-done round (phase 0 -> 1)
  logic [31:0]  w [0:15];
  logic [31:0]  t0, t1;          // T_j <<< j of rounds rc, rc+1
  logic         s0, s1;          // rc >= 16, rc+1 >= 16
  // control
  logic [5:0]   cnt;             // iteration 0..42
  logic [6:0]   rc;              // head round index
  logic         ph;              // phase

  wire load = start & ~busy;

  function automatic logic [31:0] ss1f(input logic [31:0] a, input logic [31:0] e,
                                       input logic [31:0] tjr);
    logic [63:0] r0;
    r0 = csa(rol(a, 12), e, tjr);
    return rol(r0[63:32] + r0[31:0], 7);
  endfunction

  // T_j <<< j for a run-time round index
  function automatic logic [31:0] tjrot_v(input logic [6:0] j);
    logic [31:0] t;
    t = (j < 7'd16) ? 32'h79cc4519 : 32'h7a879d8a;
    return (t << j[4:0]) | (t >> (6'd32 - {1'b0, j[4:0]}));
  endfunction

  logic [255:0] nst;
  logic [63:0]  nr2, nr4;
  logic [31:0]  wn0, wn1;
  always_comb begin
    logic [31:0] a, b, c, d, e, f, g, h, ss1, ss2, ff, gg, tt1, tt2;
    logic [63:0] r1, r3;
    logic [255:0] mid;
    nr2 = 64'd0; nr4 = 64'd0;
    if (!ph) begin
      nst = sm3_round(st, w[0], w[0] ^ w[4], t0, s0);           // round rc
      {a, b, c, d, e, f, g, h} = nst;                            // first half of round rc+1
      ss1 = ss1f(a, e, t1);
      ss2 = ss1 ^ rol(a, 12);
      ff  = s1 ? ((a & b) | (a & c) | (b & c)) : (a ^ b ^ c);
      gg  = s1 ? ((e & f) | (~e & g)) : (e ^ f ^ g);
      r1  = csa(ff, d, w[1] ^ w[5]);
      nr2 = csa(r1[63:32], r1[31:0], ss2);
      r3  = csa(gg, h, w[1]);
      nr4 = csa(r3[63:32], r3[31:0], ss1);
    end else begin
      {a, b, c, d, e, f, g, h} = st;                             // second half of round rc
      tt1 = r2q[63:32] + r2q[31:0];
      tt2 = r4q[63:32] + r4q[31:0];
      mid = {tt1, a, rol(b, 9), c, p0(tt2), e, rol(f, 19), g};
      nst = sm3_round(mid, w[1], w[1] ^ w[5], t1, s1);          // round rc+1
    end
    wn0 = wexp(w[0], w[3], w[7], w[10], w[13]);
    wn1 = wexp(w[1], w[4], w[8], w[11], w[14]);
  end

  logic [6:0] rc_n;
  always_comb rc_n = load ? 7'd0 : (ph ? rc + 7'd2 : rc + 7'd1);

  always_ff @(posedge clk) begin
    if (load) begin
      st <= cv_in;
      cv <= cv_in;
    end else if (busy) begin
      st  <= nst;
      r2q <= nr2;
      r4q <= nr4;
    end
    // window and constants advance freely when idle (only meaningful while busy)
    if (load) begin
      for (int k = 0; k < 16; k++) w[k] <= blk_in[511-32*k -: 32];
    end else if (!ph) begin
      for (int k = 0; k < 15; k++) w[k] <= w[k+1];
      w[15] <= wn0;
    end else begin
      for (int k = 0; k < 14; k++) w[k] <= w[k+2];
      w[14] <= wn0;
      w[15] <= wn1;
    end
    t0 <= tjrot_v(rc_n);
    t1 <= tjrot_v(rc_n + 7'd1);
    s0 <= (rc_n >= 7'd16);
    s1 <= (rc_n + 7'd1 >= 7'd16);
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      busy <= 1'b0; done <= 1'b0; cnt <= 6'd0; ph <= 1'b0; rc <= 7'd0;
    end else if (abort) begin
      busy <= 1'b0; done <= 1'b0; cnt <= 6'd0; ph <= 1'b0; rc <= 7'd0;
    end else begin
      done <= 1'b0;
      if (load) begin
        busy <= 1'b1; cnt <= 6'd0; ph <= 1'b0; rc <= 7'd0;
      end else if (busy) begin
        cnt <= cnt + 6'd1;
        ph  <= ~ph;
        rc  <= rc_n;
        if (cnt == 6'd42) begin busy <= 1'b0; done <= 1'b1; end
      end
    end
  end

  assign cv_out = st ^ cv;
endmodule
