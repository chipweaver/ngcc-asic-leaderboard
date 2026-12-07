// Polar encoder word: x_word[a] = T32( XOR_{b superset of a} u_word[b] ), T32(v)[k] = XOR_{l superset of k} v[l].
// sum stage (combinational from the placed message) and T32 stage (on the registered sum).
module codec_encsum (
  input  logic [1023:0] u,
  input  logic [4:0]    a,
  output logic [31:0]   s
);
  always_comb begin
    s = '0;
    for (int b = 0; b < 32; b++)
      if ((5'(b) & a) == a) s = s ^ u[32*b +: 32];
  end
endmodule

module codec_t32 (
  input  logic [31:0] v,
  output logic [31:0] t
);
  always_comb begin
    t = v;
    for (int l = 0; l < 5; l++)
      for (int k = 0; k < 32; k++)
        if (((k >> l) & 1) == 0) t[k] = t[k] ^ t[k + (1 << l)];
  end
endmodule
