// One physically shared six-lane bank. Scalar square/inverse requests are
// routed only to lane0. Actual ring and decoder high-lane callers issue op0.
// The public KEM command/parameter/input range is unchanged by this internal
// structural specialization.
module bag_gf_bank(
 input wire clk,rst_n,input wire [1:0] param,
 input wire [5:0] req_valid,output wire [5:0] req_ready,
 input wire [11:0] op,input wire [785:0] a,b,
 output wire [5:0] rsp_valid,input wire [5:0] rsp_ready,
 output wire [785:0] result
);
bag_gf_unit full_core(.clk(clk),.rst_n(rst_n),.req_valid(req_valid[0]),.req_ready(req_ready[0]),
 .param(param),.op(op[1:0]),.a(a[130:0]),.b(b[130:0]),
 .rsp_valid(rsp_valid[0]),.rsp_ready(rsp_ready[0]),.result(result[130:0]));
genvar j;
generate for(j=1;j<6;j=j+1)begin:lanes
 bag_gf_mul core(.clk(clk),.rst_n(rst_n),.req_valid(req_valid[j]),.req_ready(req_ready[j]),
  .param(param),.a(a[131*j+:131]),.b(b[131*j+:131]),
  .rsp_valid(rsp_valid[j]),.rsp_ready(rsp_ready[j]),.result(result[131*j+:131]));
end endgenerate
endmodule
