module amoeba_poly_engine #(parameter WORKERS=4)(
 input clk,rst_n,input cmd_valid,output cmd_ready,input [2:0] cmd_op,input [3:0] cmd_k,
 input [2:0] cmd_src0,cmd_src1,cmd_dst,input [11:0] cmd_len,
 output busy,output done,
 input coef_valid,output coef_ready,input coef_write,input [13:0] coef_addr,input [15:0] coef_wdata,
 output coef_rvalid,output [15:0] coef_rdata);

amoeba_poly_engine4 #(.WORKERS(WORKERS)) impl(.clk(clk),.rst_n(rst_n),.cmd_valid(cmd_valid),.cmd_ready(cmd_ready),.cmd_op(cmd_op),.cmd_k(cmd_k),.cmd_src0(cmd_src0),.cmd_src1(cmd_src1),.cmd_dst(cmd_dst),.cmd_len(cmd_len),.busy(busy),.done(done),.coef_valid(coef_valid),.coef_ready(coef_ready),.coef_write(coef_write),.coef_addr(coef_addr),.coef_wdata(coef_wdata),.coef_rvalid(coef_rvalid),.coef_rdata(coef_rdata));
endmodule
