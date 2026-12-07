// fft_bfly: one int16 complex butterfly of the PolarLAC FFT screen, bit-exact to
//   t   = ci16_mul_tw(O, tw)            (3-mult complex multiply, rsh32(.,8), int16 wrap)
//   E'  = E + t ;  O' = E - t           (int16 wrap)
// The twiddle is given as a folded ROM entry W = (wr, wi), 0 <= wr,wi <= 256, plus `rot`:
//   rot = 0 : tw = W ;  rot = 1 : tw = i*W = (-wi, wr)
// Exactness: the C 3-mult product never overflows int32 (|tw| <= 256, |O| <= 2^15), so it equals the
// exact complex product; rsh32 is round-half-away-from-zero (odd function), hence
// rsh(i*P) = i*rsh(P) component-wise and the rotation can be applied after rounding.
// Rounded value r = x[23:8] + c8 with c8 = x[7] & (|x[6:0] | ~sign(x)); r is folded into the final
// add as a carry-in: E + r = E + H + c8 ; E - r = E + ~H + ~c8.
//
// Pipeline: inputs are registers (stage S2 inputs). S2: the two real sums of products are each one
// DW02_prod_sum tree (single carry-propagate adder) -> internal regs hold x[23:8] and the 3 flag bits
// for c8. S3 (combinational outputs): c8, rot swap, final add with carry-in.
// The 4-real-multiplication form is used: in this library the 3-mult form (pre-adds, 11x17 product,
// 3-input post-add) synthesized larger; results are identical.
module fft_bfly (
  input  logic               clk,
  input  logic signed [15:0] er, ei, orr, oi,
  input  logic        [8:0]  wr, wi,
  input  logic               rot,
  output logic        [15:0] ar, ai,   // E + t
  output logic        [15:0] br, bi    // E - t
);
  logic signed [9:0]  swr, swi, nwi;
  logic        [25:0] pr, pi;          // exact W*O (|x| < 2^24), two's complement
  assign swr = $signed({1'b0, wr});
  assign swi = $signed({1'b0, wi});
  assign nwi = -swi;
`ifdef SYNTHESIS
  DW02_prod_sum #(.A_width(10), .B_width(16), .num_inputs(2), .SUM_width(26)) u_pr (
    .A({swr, nwi}), .B({orr, oi}), .TC(1'b1), .SUM(pr));
  DW02_prod_sum #(.A_width(10), .B_width(16), .num_inputs(2), .SUM_width(26)) u_pi (
    .A({swr, swi}), .B({oi, orr}), .TC(1'b1), .SUM(pi));
`else
  logic signed [25:0] spr, spi;
  assign spr = swr * orr + nwi * oi;
  assign spi = swr * oi + swi * orr;
  assign pr = spr;
  assign pi = spi;
`endif

  // S2 -> S3 register: rounded-down value x[23:8] and {x[7], |x[6:0], sign}
  logic [15:0] hr, hi, q_er, q_ei;
  logic [2:0]  fr, fi;
  logic        q_rot;
  always_ff @(posedge clk) begin
    hr <= pr[23:8];
    hi <= pi[23:8];
    fr <= {pr[7], |pr[6:0], pr[25]};
    fi <= {pi[7], |pi[6:0], pi[25]};
    q_rot <= rot;
    q_er  <= er;
    q_ei  <= ei;
  end

  // S3: c8 = x[7] & (|x[6:0] | ~sign);  rot=0: t = (rr, ri) ; rot=1: t = (-ri, rr)
  logic        cr, ci, ca, cb;
  logic [15:0] qa, qb;
  assign cr = fr[2] & (fr[1] | ~fr[0]);
  assign ci = fi[2] & (fi[1] | ~fi[0]);
  assign qa = q_rot ? hi : hr;          // magnitude added/subtracted to E.re
  assign ca = q_rot ? ci : cr;
  assign qb = q_rot ? hr : hi;          // added/subtracted to E.im
  assign cb = q_rot ? cr : ci;

  logic [15:0] re_p, re_m;
  assign re_p = q_er + qa + {15'd0, ca};
  assign re_m = q_er + ~qa + {15'd0, ~ca};
  assign ar = q_rot ? re_m : re_p;
  assign br = q_rot ? re_p : re_m;
  assign ai = q_ei + qb + {15'd0, cb};
  assign bi = q_ei + ~qb + {15'd0, ~cb};
endmodule
