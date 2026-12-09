module amoeba_poly_worker4(
 input clk,rst_n,
 input host_en,host_we,host_quad,input [8:0] host_addr,input [15:0] host_wdata,input [63:0] host_qwdata,output [15:0] host_rdata,output [63:0] host_qrdata,
 input ab_valid,ab_select,input [2:0] ab_index,input [11:0] ab_data,
 input bf_start,input [2:0] bf_op,bf_count,input [8:0] bf_a0,bf_a1,bf_a2,input [11:0] bf_z,bf_zz,bf_omega,
 input mul_start,input [3:0] mul_k,input [11:0] mul_root,
 input [2:0] result_index,output [11:0] result_data,
 output complete,output [9:0] root_request);

amoeba_poly_worker_compact impl(.clk(clk),.rst_n(rst_n),.host_en(host_en),.host_we(host_we),.host_quad(host_quad),.host_addr(host_addr),.host_wdata(host_wdata),.host_qwdata(host_qwdata),.host_rdata(host_rdata),.host_qrdata(host_qrdata),.ab_valid(ab_valid),.ab_select(ab_select),.ab_index(ab_index),.ab_data(ab_data),.bf_start(bf_start),.bf_op(bf_op),.bf_count(bf_count),.bf_a0(bf_a0),.bf_a1(bf_a1),.bf_a2(bf_a2),.bf_z(bf_z),.bf_zz(bf_zz),.bf_omega(bf_omega),.mul_start(mul_start),.mul_k(mul_k),.mul_root(mul_root),.result_index(result_index),.result_data(result_data),.complete(complete),.root_request(root_request));
endmodule
