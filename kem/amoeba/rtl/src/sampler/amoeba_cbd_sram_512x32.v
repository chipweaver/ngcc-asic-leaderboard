// Synchronous one-RW wrapper: its output register is mapped as ordinary logic.
// The physical array is the only blackbox, bound to CACTI-derived timing/area.
module amoeba_cbd_sram_512x32(input clk,input en,input we,input [8:0] addr,input [31:0] wdata,output reg [31:0] rdata);
wire [31:0] array_data;
amoeba_cbd_array_512x32 u_array(.clk(clk),.en(en),.we(we),.addr(addr),.wdata(wdata),.rdata(array_data));
always @(posedge clk) if(en && !we) rdata<=array_data;
endmodule
`ifndef SYNTHESIS
module amoeba_cbd_array_512x32(input clk,input en,input we,input [8:0] addr,input [31:0] wdata,output [31:0] rdata);
reg [31:0] mem [0:511];
always @(posedge clk) if(en && we) mem[addr]<=wdata;
assign rdata=mem[addr];
endmodule
`endif
