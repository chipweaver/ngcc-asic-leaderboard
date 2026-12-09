// Single-RW SRAM wrappers with explicit mapped synchronous read registers.
module amoeba_poly_sram_4096x16(input clk,en,we,input [11:0] addr,input [15:0] wdata,output reg [15:0] rdata);
wire [15:0] array_data;
amoeba_poly_array_4096x16 array(.clk(clk),.en(en),.we(we),.addr(addr),.wdata(wdata),.rdata(array_data));
always @(posedge clk) if(en && !we) rdata<=array_data;
endmodule
`ifndef SYNTHESIS
module amoeba_poly_array_4096x16(input clk,en,we,input [11:0] addr,input [15:0] wdata,output [15:0] rdata);
reg [15:0] mem [0:4095];
assign rdata=mem[addr];
always @(posedge clk) if(en && we) mem[addr]<=wdata;
endmodule
`endif
module amoeba_poly_sram_128x16(input clk,en,we,input [6:0] addr,input [15:0] wdata,output reg [15:0] rdata);
wire [15:0] array_data;
amoeba_poly_array_128x16 array(.clk(clk),.en(en),.we(we),.addr(addr),.wdata(wdata),.rdata(array_data));
always @(posedge clk) if(en && !we) rdata<=array_data;
endmodule
`ifndef SYNTHESIS
module amoeba_poly_array_128x16(input clk,en,we,input [6:0] addr,input [15:0] wdata,output [15:0] rdata);
reg [15:0] mem [0:127];
assign rdata=mem[addr];
always @(posedge clk) if(en && we) mem[addr]<=wdata;
endmodule
`endif
