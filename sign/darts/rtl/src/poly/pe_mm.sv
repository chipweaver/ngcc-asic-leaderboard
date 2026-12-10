// One modular-multiplier lane of poly_engine.
// m = x * y * 2^-32 mod q  (exactly the reference fqmul / montgomery_reduce, mod q), result in [0,q).
// Requires x, y < 2^18. Dual modulus: q2=0 -> q=130817, q2=1 -> q=260609. Both satisfy q = 1 mod 2^8,
// so Montgomery reduction is done as four 8-bit digit steps without a multiplier:
//   l = p mod 256, m = -l mod 256, p' = (p + m*q)/256 = (p>>8) + (l!=0) + m*(q-1)/256
//   (q-1)/256 = 511 = 2^9-1 (q1) or 1018 = 2^10-2^2-2^1 (q2).
// Pipeline: x/y/byp registered by the caller-side 'ld' (OP stage), then
//   M1: product, M2: digit steps 1-2, M3: digit steps 3-4 + conditional subtract.
// Outputs m / byp valid 4 cycles after the OP-stage load (no enables, no reset: datapath).
module pe_mm (
  input  logic        clk,
  input  logic        q2,        // static during an op
  input  logic [17:0] x_in,
  input  logic [17:0] y_in,
  input  logic [17:0] b_in,      // bypass value carried alongside the product
  output logic [17:0] m,
  output logic [17:0] byp
);
  logic [17:0] x_r, y_r, b_r, b1, b2;
  logic [35:0] p1;
  logic [21:0] p2;
  logic        q2_1, q2_2;

  function automatic logic [28:0] dstep36(input logic [35:0] p, input logic s);
    logic [7:0] l, mm; logic [28:0] k;
    l  = p[7:0]; mm = 8'd0 - l;
    k  = s ? ({19'd0, mm, 2'b00} << 8) - ({21'd0, mm} << 2) - ({21'd0, mm} << 1)  // m*1018
           : ({21'd0, mm} << 9) - {21'd0, mm};                                     // m*511
    return {1'b0, p[35:8]} + k + (l != 8'd0);
  endfunction
  function automatic logic [21:0] dstep29(input logic [28:0] p, input logic s);
    logic [7:0] l, mm; logic [21:0] k;
    l  = p[7:0]; mm = 8'd0 - l;
    k  = s ? ({14'd0, mm} << 10) - ({14'd0, mm} << 2) - ({14'd0, mm} << 1)
           : ({14'd0, mm} << 9) - {14'd0, mm};
    return {1'b0, p[28:8]} + k + (l != 8'd0);
  endfunction
  function automatic logic [18:0] dstep22(input logic [21:0] p, input logic s);
    logic [7:0] l, mm; logic [18:0] k;
    l  = p[7:0]; mm = 8'd0 - l;
    k  = s ? ({11'd0, mm} << 10) - ({11'd0, mm} << 2) - ({11'd0, mm} << 1)
           : ({11'd0, mm} << 9) - {11'd0, mm};
    return {5'd0, p[21:8]} + k + (l != 8'd0);
  endfunction
  function automatic logic [18:0] dstep19(input logic [18:0] p, input logic s);
    logic [7:0] l, mm; logic [18:0] k;
    l  = p[7:0]; mm = 8'd0 - l;
    k  = s ? ({11'd0, mm} << 10) - ({11'd0, mm} << 2) - ({11'd0, mm} << 1)
           : ({11'd0, mm} << 9) - {11'd0, mm};
    return {8'd0, p[18:8]} + k + (l != 8'd0);
  endfunction

  logic [28:0] s1;
  logic [18:0] s3, s4, s4q;
  always_comb begin
    s1  = dstep36(p1, q2_1);
    s3  = dstep22(p2, q2_2);
    s4  = dstep19(s3, q2_2);
    s4q = s4 - (q2_2 ? 19'd260609 : 19'd130817);
  end

  always_ff @(posedge clk) begin
    x_r <= x_in; y_r <= y_in; b_r <= b_in;          // OP stage
    p1 <= x_r * y_r; b1 <= b_r; q2_1 <= q2;          // M1
    p2 <= dstep29(s1, q2_1); b2 <= b1; q2_2 <= q2_1; // M2
    m  <= s4q[18] ? s4[17:0] : s4q[17:0];            // M3
    byp <= b2;
  end
endmodule
