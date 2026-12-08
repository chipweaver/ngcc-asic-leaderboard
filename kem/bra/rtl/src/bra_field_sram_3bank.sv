// Logical addresses 0..1535, three physical 512x128 1r1w SRAMs.
// Read/write collisions return old data.
module bra_field_sram_3bank (
 input wire clk,re,input wire [10:0] ra,output wire [127:0] rd,
 input wire we,input wire [10:0] wa,input wire [127:0] wd,input wire [15:0] wm
);
 wire [127:0] bank_rd[0:2];
 reg [1:0] read_bank;
 always @(posedge clk)if(re)read_bank<=ra[10:9];
 genvar b;
 generate for(b=0;b<3;b=b+1)begin: banks
  bra_sram_1r1w #(.WIDTH(128),.AW(9)) macro (
   .clk(clk),.re(re && ra[10:9]==b),.ra(ra[8:0]),.rd(bank_rd[b]),
   .we(we && wa[10:9]==b),.wa(wa[8:0]),.wd(wd),.wm(wm)
  );
 end endgenerate
 assign rd=read_bank<3?bank_rd[read_bank]:128'b0;
endmodule
