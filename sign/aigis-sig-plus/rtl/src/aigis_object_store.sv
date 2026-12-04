// One physical 8192x32 1r1w SRAM. Read and write are independently accepted
// on each rising edge. Read data is the OLD word for a same-address collision.
// The integration scheduler avoids collisions; this behavior is also modeled.
`ifdef SYNTHESIS
(* black_box *)
module aigis_object_sram_1r1w(
 input wire clk,input wire rd_en,input wire[12:0]rd_addr,output wire[31:0]rd_data,
 input wire wr_en,input wire[12:0]wr_addr,input wire[31:0]wr_data
);
endmodule
`else
module aigis_object_sram_1r1w(
 input wire clk,input wire rd_en,input wire[12:0]rd_addr,output reg[31:0]rd_data,
 input wire wr_en,input wire[12:0]wr_addr,input wire[31:0]wr_data
);
 reg[31:0]words[0:8191];
 always @(posedge clk)begin
  if(rd_en)rd_data<=words[rd_addr];
  if(wr_en)words[wr_addr]<=wr_data;
 end
endmodule
`endif
module aigis_object_store(
 input wire clk,input wire rst_n,
 input wire rd_en,input wire[12:0]rd_addr,output reg rd_valid,output wire[31:0]rd_data,
 input wire wr_en,input wire[12:0]wr_addr,input wire[31:0]wr_data
);
 aigis_object_sram_1r1w u_sram(.clk(clk),.rd_en(rd_en&&rst_n),.rd_addr(rd_addr),.rd_data(rd_data),
  .wr_en(wr_en&&rst_n),.wr_addr(wr_addr),.wr_data(wr_data));
 always @(posedge clk or negedge rst_n)if(!rst_n)rd_valid<=0;else rd_valid<=rd_en;
endmodule
