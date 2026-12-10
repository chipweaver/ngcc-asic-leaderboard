// Shared helpers of the finish units (chal_sampler, fp_unit, fin_unit).
// mode: 0 = DARTS128, 1 = DARTS256, 2 = DARTS512.
package fin_pkg;

  // q
  function automatic logic [17:0] f_q(input logic [1:0] m);
    return (m == 2'd2) ? 18'd260609 : 18'd130817;
  endfunction
  // Q/2 (integer division, the rounding constant of poly_compress)
  function automatic logic [17:0] f_qh(input logic [1:0] m);
    return (m == 2'd2) ? 18'd130304 : 18'd65408;
  endfunction
  // HALF_Q = (Q+1)/2
  function automatic logic [17:0] f_halfq(input logic [1:0] m);
    return (m == 2'd2) ? 18'd130305 : 18'd65409;
  endfunction
  // D = 9 only for DARTS256
  function automatic logic f_d9(input logic [1:0] m);
    return (m == 2'd1);
  endfunction

  // x mod q (= reference freeze()) for signed x in [-2q, 3q).
  function automatic logic [17:0] f_freeze(input logic signed [19:0] x, input logic [1:0] m);
    logic signed [21:0] q, cm2, cm1, c1, c2;
    logic signed [21:0] r;
    q   = $signed({4'd0, f_q(m)});
    cm2 = x + 2 * q;
    cm1 = x + q;
    c1  = x - q;
    c2  = x - 2 * q;
    if (!c2[21])       r = c2;
    else if (!c1[21])  r = c1;
    else if (!x[19])   r = 22'(x);
    else if (!cm1[21]) r = cm1;
    else               r = cm2;
    return r[17:0];
  endfunction

  // fin_unit polynomial order (pool index: y1/z1[0..L-1] = 0..L-1, y2/z2[0..K-1] = L..L+K-1):
  // z1 and z2 interleaved, each family descending (encoders consume in reverse order), z1 first.
  //   DARTS128 (K=1, L=2): 1, 2, 0        DARTS256/512 (K=2, L=3): 2, 4, 1, 3, 0
  // entry i at [3i+2:3i]
  function automatic logic [17:0] f_pseq(input logic [1:0] m);
    return (m == 2'd0) ? {9'd0, 3'd0, 3'd2, 3'd1} : {3'd0, 3'd0, 3'd3, 3'd1, 3'd4, 3'd2};
  endfunction

  // uint64 rejection constants of sign.c: (uint64_t)B1SQ*LN*LN, BSQ*LN*LN, (uint64_t)B0SQ*LN*LN
  function automatic logic [63:0] f_k1(input logic [1:0] m);
    return (m == 2'd0) ? 64'h0022de96a0000000 : (m == 2'd1) ? 64'h0154ab80c0000000 : 64'h1482e04d40000000;
  endfunction
  function automatic logic [63:0] f_kb(input logic [1:0] m);
    return (m == 2'd0) ? 64'h0022e78970000000 : (m == 2'd1) ? 64'h0154e31160000000 : 64'h148374dad0000000;
  endfunction
  function automatic logic [63:0] f_k0(input logic [1:0] m);
    return (m == 2'd0) ? 64'h0020bb5060000000 : (m == 2'd1) ? 64'h0143e89a00000000 : 64'h1415a3a4f0000000;
  endfunction

endpackage
