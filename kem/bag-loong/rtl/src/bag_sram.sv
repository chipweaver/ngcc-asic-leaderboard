// Synchronous single-port memory with physical write lane enables.
// CACTI-derived BLSRAM leaf timing/area is linked in synthesis and STA.
module bag_sram #(parameter AW=12, DW=128, BW=8)(
 input wire clk,input wire en,input wire we,input wire [AW-1:0] addr,
 input wire [DW-1:0] wdata,input wire [DW/BW-1:0] wmask,
 output wire [DW-1:0] rdata);
`ifdef SYNTHESIS
 generate
 if(AW==7&&DW==128)begin:g128x128
 BLSRAM_128X128 macro(.clk(clk),.en(en),.we(we),.addr(addr),.wdata(wdata),.wmask(wmask),.rdata(rdata));
 end else if(AW==12&&DW==128)begin:g4096x128
 BLSRAM_4096X128 macro(.clk(clk),.en(en),.we(we),.addr(addr),.wdata(wdata),.wmask(wmask),.rdata(rdata));
 end else if(AW==11&&DW==128)begin:g2048x128
 BLSRAM_2048X128 macro(.clk(clk),.en(en),.we(we),.addr(addr),.wdata(wdata),.wmask(wmask),.rdata(rdata));
 end else if(AW==9&&DW==128)begin:g512x128
 BLSRAM_512X128 macro(.clk(clk),.en(en),.we(we),.addr(addr),.wdata(wdata),.wmask(wmask),.rdata(rdata));
 end else if(AW==9&&DW==16)begin:g512x16
 BLSRAM_512X16 macro(.clk(clk),.en(en),.we(we),.addr(addr),.wdata(wdata),.wmask(wmask),.rdata(rdata));
 end else if(AW==8&&DW==128)begin:g256x128
 BLSRAM_256X128 macro(.clk(clk),.en(en),.we(we),.addr(addr),.wdata(wdata),.wmask(wmask),.rdata(rdata));
 end else if(AW==15&&DW==8)begin:g32768x8
 BLSRAM_32768X8 macro(.clk(clk),.en(en),.we(we),.addr(addr),.wdata(wdata),.wmask(wmask),.rdata(rdata));
 end
 endgenerate
`else
 reg[DW-1:0] mem[0:(1<<AW)-1];reg[DW-1:0] read_q;
 assign rdata=read_q;
 integer i;
 always@(posedge clk)if(en)begin
  if(we)begin for(i=0;i<DW/BW;i=i+1)if(wmask[i])mem[addr][i*BW+:BW]<=wdata[i*BW+:BW];end
  else read_q<=mem[addr];
 end
`endif
endmodule
