// One PAU arithmetic lane: operand register -> 16x10 multiplier -> Montgomery reduction -> add/sub.
//   op stage  : m (int16), c (int16), w (11-bit unsigned, < 1538), ct
//   stage 1   : p = m * w; registers ph = p >>> 16 and the Montgomery factor u = (int16)(p * QINV)
//   stage 2   : t = ph - ((u*q) >>> 16);  ct ? (x = c + t, y = c - t) : (x = c, y = t)   (int16 wraparound)
// All stages advance only when adv = 1 (global stall). Result registers update only for valid ops.
module pau_lane (
  input  logic               clk,
  input  logic               rst_n,
  input  logic               adv,
  input  logic               star,
  input  logic               ld_v,      // load operand register (op issued next cycle)
  input  logic signed [15:0] ld_m,
  input  logic signed [15:0] ld_c,
  input  logic        [10:0] ld_w,
  input  logic               ld_ct,
  output logic signed [15:0] x,
  output logic signed [15:0] y
);
  import pau_pkg::*;
  logic               op_v, s1_v;
  logic signed [15:0] op_m, op_c, s1_c;
  logic        [10:0] op_w;
  logic               op_ct, s1_ct;
  logic signed [27:0] p;   // |p| < 2^15 * 1538 < 2^26
  logic signed [10:0] s1_ph;
  logic signed [15:0] s1_u;
  logic signed [15:0] t;

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin op_v <= 1'b0; s1_v <= 1'b0; end
    else if (adv) begin op_v <= ld_v; s1_v <= op_v; end

  assign p = op_m * $signed({1'b0, op_w});

  always_ff @(posedge clk) if (adv) begin
    if (ld_v) begin op_m <= ld_m; op_c <= ld_c; op_w <= ld_w; op_ct <= ld_ct; end
    if (op_v) begin
      s1_ph <= p[26:16];
      s1_u  <= mr_u(p[15:0], star);
      s1_c  <= op_c; s1_ct <= op_ct;
    end
  end

  // t = ph - uqh with uqh = (u*q) >>> 16; the butterfly sums are formed as 3-operand additions
  logic signed [26:0] uq;
  logic signed [15:0] uqh, ph16, ysel_c, ya_op, yb_op;
  assign uq   = {{11{s1_u[15]}}, s1_u} + ({{11{s1_u[15]}}, s1_u} <<< 8) + (star ? ({{11{s1_u[15]}}, s1_u} <<< 9) : 27'sd0);
  assign uqh  = {{5{uq[26]}}, uq[26:16]};
  assign ph16 = {{5{s1_ph[10]}}, s1_ph};
  assign t    = ph16 - uqh;

  // y = ct ? c - t : t  as one 3-operand sum with conditional inversion:
  //   ct: c + ~ph + uqh + 1 = c - ph + uqh ;  !ct: 0 + ph + ~uqh + 1 = ph - uqh
  assign ysel_c = s1_ct ? s1_c : 16'sd0;
  assign ya_op  = s1_ct ? ~ph16 : ph16;
  assign yb_op  = s1_ct ? uqh : ~uqh;

  always_ff @(posedge clk) if (adv && s1_v) begin
    x <= s1_ct ? (s1_c + ph16 - uqh) : s1_c;
    y <= ysel_c + ya_op + yb_op + 16'sd1;
  end
endmodule
