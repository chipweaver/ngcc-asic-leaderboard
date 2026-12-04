// Fixed Top-private range candidate; no generic parameter/default is changed.
// Public a/b stay signed32. On active transactions this private Top contract
// requires b==sign_extend(b[25:0]); out-of-contract inputs retain the existing
// B_BITS26 truncation semantics and need NOT equal the generic32 operation.
module aigis_poly_mont_lane_top_private_B26_trial_v1(
 input wire clk,rst_n,in_valid,input wire signed[31:0]a,b,
 output wire out_valid,output wire signed[31:0]result
);
 aigis_poly_mont_lane_validity_only_reset_trial_v1 #(.B_BITS(26)) u_lane(
  .clk(clk),.rst_n(rst_n),.in_valid(in_valid),.a(a),.b(b),
  .out_valid(out_valid),.result(result));
endmodule
