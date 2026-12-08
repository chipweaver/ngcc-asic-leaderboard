// One physical pool, shared by mutually exclusive decoder/ring/front-end phases.
// Operands accepted at edge t are visible to sequential consumers at edge t+3.
module bra_gf_pool #(parameter LANES=17)(
 input wire clk,rst_n,input wire [1:0] level,
 input wire [LANES*127-1:0] a,b,
 output wire [LANES*127-1:0] z
);
 genvar g;
 generate for(g=0;g<LANES;g=g+1)begin: lanes
  bra_gf_mul mul(.clk(clk),.rst_n(rst_n),.mode(level),
   .a(a[g*127+:127]),.b(b[g*127+:127]),.z(z[g*127+:127]));
 end endgenerate
endmodule
