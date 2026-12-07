// polar_pe: sign-magnitude f/g processing element (exact int64 reference semantics).
//   f(a,b)   = sign(a)sign(b)min(|a|,|b|)    -> s = sa^sb, m = min(ma,mb)   (m = 0 covers sign(0) = 0)
//   g(u,a,b) = (1-2u)a + b                  -> magnitude add / subtract with sign selection
// Magnitudes are < 2^63 for every reachable value (|llr_table| * N < 2^63 for all sets), so no wrap occurs.
module polar_pe (
  input  logic        g,      // 1 = g, 0 = f
  input  logic        u,      // partial-sum bit for g
  input  logic        sa,
  input  logic [62:0] ma,
  input  logic        sb,
  input  logic [62:0] mb,
  output logic        so,
  output logic [62:0] mo
);
  logic        sa2;
  logic [63:0] dba;      // mb - ma with borrow in bit 63
  logic [62:0] dab;      // ma - mb
  logic [62:0] sum;
  logic        b_lt_a;
  assign sa2    = sa ^ (g & u);
  assign dba    = {1'b0, mb} - {1'b0, ma};
  assign dab    = ma - mb;
  assign sum    = ma + mb;
  assign b_lt_a = dba[63];
  always_comb begin
    if (!g) begin
      so = sa ^ sb;
      mo = b_lt_a ? mb : ma;
    end else if (sa2 == sb) begin
      so = sb;
      mo = sum;
    end else if (!b_lt_a) begin
      so = sb;
      mo = dba[62:0];
    end else begin
      so = sa2;
      mo = dab;
    end
  end
endmodule
