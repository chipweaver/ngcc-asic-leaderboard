// Physical memory boundary. No reset port: contents remain invalid until written.
// Four 1r1w banks, each 1024x128 (field) or 2048x64 (bytes). Byte masks are
// actual SRAM lane-write pins, not read/modify/write or imaginary extra ports.
module bra_sram_1r1w #(parameter WIDTH=128, AW=11, LANES=WIDTH/8)
(input clk,input re,input [AW-1:0] ra,output reg [WIDTH-1:0] rd,
 input we,input [AW-1:0] wa,input [WIDTH-1:0] wd,input [LANES-1:0] wm);
`ifdef SYNTHESIS
`include "bra_sram_physical.svh"
`else
 reg [WIDTH-1:0] mem[0:(1<<AW)-1];
 integer j;
 always @(posedge clk) begin
   if(re) rd<=mem[ra];
   if(we) for(j=0;j<LANES;j=j+1) if(wm[j]) mem[wa][j*8+:8]<=wd[j*8+:8];
 end
`endif
endmodule
module bra_banked_sram #(parameter WIDTH=128, AW=13, BANKS=4, BW=2, LANES=WIDTH/8)
(input clk,input re,input [AW-1:0] ra,output [WIDTH-1:0] rd,
 input we,input [AW-1:0] wa,input [WIDTH-1:0] wd,input [LANES-1:0] wm);
 wire [WIDTH-1:0] bank_rd[0:BANKS-1];reg [BW-1:0] rbank;
 always @(posedge clk) if(re) rbank<=ra[BW-1:0];
 genvar b;
 generate for(b=0;b<BANKS;b=b+1) begin: banks
 bra_sram_1r1w #(.WIDTH(WIDTH),.AW(AW-BW),.LANES(LANES)) macro
 (.clk(clk),.re(re && ra[BW-1:0]==b),.ra(ra[AW-1:BW]),.rd(bank_rd[b]),
  .we(we && wa[BW-1:0]==b),.wa(wa[AW-1:BW]),.wd(wd),.wm(wm));
 end endgenerate
 assign rd=bank_rd[rbank];
endmodule
