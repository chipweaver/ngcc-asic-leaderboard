// 8 KiB single-port SRAM object bank with a128-byte registered tail.
// Tail flip-flops and their mux/write logic are counted as ordinary logic area.
module bag_kem_object_mem (
 input wire clk,input wire en,we,input wire [10:0] addr,
 input wire [63:0] wdata,input wire [7:0] wmask,output wire [63:0] rdata
);
 wire [63:0] main_data;reg [63:0] tail_data;
 reg [63:0] tail_words[0:15];reg tail_selected,valid_selected;
 integer lane;
 always @(posedge clk)begin
  if(en && !we)begin tail_selected<=addr[10];valid_selected<=addr<1040;end
  if(en && addr[10] && addr<1040)begin
   if(we)begin
    for(lane=0;lane<8;lane=lane+1)
     if(wmask[lane])tail_words[addr[3:0]][8*lane+:8]<=wdata[8*lane+:8];
   end else tail_data<=tail_words[addr[3:0]];
  end
 end
 bag_sram_sp #(.WIDTH(64),.DEPTH(1024),.AW(10),.MASK_W(8)) main_bank(
  .clk(clk),.en(en && !addr[10]),.we(we),.addr(addr[9:0]),.wdata(wdata),.wmask(wmask),.rdata(main_data));
 assign rdata=valid_selected?(tail_selected?tail_data:main_data):64'b0;
endmodule
