// SM3 (GB/T 32905) helper functions shared by sm3_core and xof_farm.
// Additions are written as explicit carry-save rows followed by ONE carry-propagate adder per
// sum (DC `compile` does not build CSA trees on its own: it chains DW01_add instances).
package sm3_fn_pkg;

  localparam logic [255:0] SM3_IV = 256'h7380166f_4914b2b9_172442d7_da8a0600_a96f30bc_163138aa_e38dee4d_b0fb0e4e;

  function automatic logic [31:0] rol(input logic [31:0] x, input int n);
    int m;
    m = n % 32;
    return (m == 0) ? x : ((x << m) | (x >> (32 - m)));
  endfunction

  function automatic logic [31:0] p0(input logic [31:0] x); return x ^ rol(x, 9) ^ rol(x, 17); endfunction
  function automatic logic [31:0] p1(input logic [31:0] x); return x ^ rol(x, 15) ^ rol(x, 23); endfunction

  // T_j <<< (j mod 32)
  function automatic logic [31:0] tjrot(input int j);
    return rol((j < 16) ? 32'h79cc4519 : 32'h7a879d8a, j % 32);
  endfunction

  // message expansion: W[j] from W[j-16], W[j-13], W[j-9], W[j-6], W[j-3]
  function automatic logic [31:0] wexp(input logic [31:0] w16, input logic [31:0] w13,
                                       input logic [31:0] w9, input logic [31:0] w6,
                                       input logic [31:0] w3);
    return p1(w16 ^ w9 ^ rol(w3, 15)) ^ rol(w13, 7) ^ w6;
  endfunction

  // 3:2 carry-save row (mod 2^32): x + y + z == s + c
  function automatic logic [63:0] csa(input logic [31:0] x, input logic [31:0] y, input logic [31:0] z);
    logic [31:0] s, m;
    s = x ^ y ^ z;
    m = (x & y) | (x & z) | (y & z);
    return {s, m[30:0], 1'b0};
  endfunction

  // One SM3 round. s = {A,B,C,D,E,F,G,H} (A at [255:224]); w = W_j; wp = W'_j = W_j ^ W_{j+4};
  // tjr = T_j <<< j; sel = (j >= 16).
  function automatic logic [255:0] sm3_round(input logic [255:0] s, input logic [31:0] w,
                                             input logic [31:0] wp, input logic [31:0] tjr,
                                             input logic sel);
    logic [31:0] a, b, c, d, e, f, g, h, a12, ss1, ss2, ff, gg, tt1, tt2;
    logic [63:0] r0, r1, r2, r3, r4;
    {a, b, c, d, e, f, g, h} = s;
    a12 = rol(a, 12);
    r0  = csa(a12, e, tjr);
    ss1 = rol(r0[63:32] + r0[31:0], 7);
    ss2 = ss1 ^ a12;
    ff  = sel ? ((a & b) | (a & c) | (b & c)) : (a ^ b ^ c);
    gg  = sel ? ((e & f) | (~e & g)) : (e ^ f ^ g);
    // early (register-only) rows first, the late ss1/ss2 enters the last row
    r1  = csa(ff, d, wp);
    r2  = csa(r1[63:32], r1[31:0], ss2);
    tt1 = r2[63:32] + r2[31:0];
    r3  = csa(gg, h, w);
    r4  = csa(r3[63:32], r3[31:0], ss1);
    tt2 = r4[63:32] + r4[31:0];
    return {tt1, a, rol(b, 9), c, p0(tt2), e, rol(f, 19), g};
  endfunction

  // ---- XOF tail block: W0 = start, W1 = ct, W2 = 0x80000000, W3..W14 = 0, W15 = 576 ----
  // Words that do not depend on (start, ct): 2..15, 18, 21, 24, 27 (all others >= 16 do).
  function automatic bit tailw_const(input int idx);
    return (idx >= 2 && idx <= 15) || idx == 18 || idx == 21 || idx == 24 || idx == 27;
  endfunction
  // value of W_idx for start = ct = 0 (exact for the constant words)
  function automatic logic [31:0] tailw_val(input int idx);
    logic [31:0] w [0:67];
    for (int k = 0; k < 16; k++) w[k] = 32'd0;
    w[2] = 32'h80000000; w[15] = 32'd576;
    for (int k = 16; k < 68; k++) w[k] = wexp(w[k-16], w[k-13], w[k-9], w[k-6], w[k-3]);
    return (idx < 68) ? w[idx] : 32'd0;
  endfunction

endpackage
