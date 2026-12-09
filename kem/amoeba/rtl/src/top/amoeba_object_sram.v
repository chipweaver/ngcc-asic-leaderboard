// Synchronous one-RW wrapper: its output register is mapped as ordinary logic.
// The physical array is the only blackbox, bound to CACTI-derived timing/area.
module amoeba_object_sram_16384x8(input clk,input en,input we,input [13:0] addr,input [7:0] wdata,output reg [7:0] rdata);
wire [7:0] array_data;
amoeba_object_array_16384x8 u_array(.clk(clk),.en(en),.we(we),.addr(addr),.wdata(wdata),.rdata(array_data));
always @(posedge clk) if(en && !we) rdata<=array_data;
endmodule
`ifndef SYNTHESIS
module amoeba_object_array_16384x8(input clk,input en,input we,input [13:0] addr,input [7:0] wdata,output [7:0] rdata);
reg [7:0] mem [0:16383];
always @(posedge clk) if(en && we) mem[addr]<=wdata;
assign rdata=mem[addr];
endmodule
`endif
