// One synchronous read OR write logical port. 144-bit field words are striped
// into separate128-bit and16-bit physical macros, avoiding a256-bit macro with
//112 unused bits. Both physical ports always receive the same command/address.
module bag_sram_sp #(
 parameter integer WIDTH=144,
 parameter integer DEPTH=227,
 parameter integer AW=8,
 parameter integer MASK_W=1
)(
 input wire clk,en,we,input wire [AW-1:0] addr,
 input wire [WIDTH-1:0] wdata,input wire [MASK_W-1:0] wmask,
 output wire [WIDTH-1:0] rdata
);
 generate if(WIDTH==144 && MASK_W==1) begin: split_field
  bag_sram_leaf #(.WIDTH(128),.DEPTH(DEPTH),.AW(AW),.MASK_W(1)) low_bits(
   .clk(clk),.en(en),.we(we),.addr(addr),.wdata(wdata[127:0]),.wmask(wmask),.rdata(rdata[127:0]));
  bag_sram_leaf #(.WIDTH(16),.DEPTH(DEPTH),.AW(AW),.MASK_W(1)) high_bits(
   .clk(clk),.en(en),.we(we),.addr(addr),.wdata(wdata[143:128]),.wmask(wmask),.rdata(rdata[143:128]));
 end else begin: plain_word
  bag_sram_leaf #(.WIDTH(WIDTH),.DEPTH(DEPTH),.AW(AW),.MASK_W(MASK_W)) bits(
   .clk(clk),.en(en),.we(we),.addr(addr),.wdata(wdata),.wmask(wmask),.rdata(rdata));
 end endgenerate
endmodule
// Geometry-specific timing models and CACTI area must be linked/count each leaf.
// Array exists only in functional simulation. No reset on SRAM data.
(* black_box = "true" *)
module bag_sram_leaf #(
 parameter integer WIDTH=144,parameter integer DEPTH=227,
 parameter integer AW=8,parameter integer MASK_W=1
)(input wire clk,en,we,input wire [AW-1:0] addr,
 input wire [WIDTH-1:0] wdata,input wire [MASK_W-1:0] wmask,
 output reg [WIDTH-1:0] rdata);
`ifndef SYNTHESIS
 reg [WIDTH-1:0] data[0:DEPTH-1];integer m;
 always @(posedge clk) if(en)begin
  if(we)begin
   for(m=0;m<MASK_W;m=m+1)if(wmask[m])
    data[addr][m*(WIDTH/MASK_W)+:(WIDTH/MASK_W)]<=wdata[m*(WIDTH/MASK_W)+:(WIDTH/MASK_W)];
  end else rdata<=data[addr];
 end
`endif
endmodule
