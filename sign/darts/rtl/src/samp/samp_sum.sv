// samp_sum: multi-operand adder (sum of NI words of W bits, modulo 2^W). Synthesis maps it to the
// DesignWare carry-save tree adder DW02_sum (one CSA tree + one carry-propagate adder); simulation
// uses the equivalent behavioral sum.
module samp_sum #(parameter int NI = 4, parameter int W = 16) (
  input  logic [NI*W-1:0] in,
  output logic [W-1:0]    sum
);
`ifdef SYNTHESIS
  DW02_sum #(.num_inputs(NI), .input_width(W)) u_sum (.INPUT(in), .SUM(sum));
`else
  always_comb begin
    sum = '0;
    for (int i = 0; i < NI; i++) sum = sum + in[i*W +: W];
  end
`endif
endmodule

// samp_mac: t = c + d * x (mod 2^W) as one carry-save sum of the WD partial-product rows and c.
module samp_mac #(parameter int WD = 4, parameter int WX = 8, parameter int W = 16) (
  input  logic [WD-1:0] d,
  input  logic [WX-1:0] x,
  input  logic [W-1:0]  c,
  output logic [W-1:0]  t
);
  logic [(WD+1)*W-1:0] rows;
  always_comb begin
    rows[W-1:0] = c;
    for (int i = 0; i < WD; i++) rows[(i+1)*W +: W] = d[i] ? (W'(x) << i) : '0;
  end
  samp_sum #(.NI(WD + 1), .W(W)) u_s (.in(rows), .sum(t));
endmodule
