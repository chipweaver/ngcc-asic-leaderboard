// Stable physical macro names. Functional arrays are simulation-only.
// Implement these two macro types with the same synchronous 1rw semantics.
`ifndef SYNTHESIS
module bike_sram_256x512_1rw(
 input wire clk,cs,we,
 input wire [7:0] addr,
 input wire [511:0] d,
 output reg [511:0] q
);
 reg [511:0] mem[0:255];
 always @(posedge clk) if(cs) begin
   if(we) mem[addr]<=d;
   else q<=mem[addr];
 end
endmodule

module bike_sram_1024x32_1rw(
 input wire clk,cs,we,
 input wire [9:0] addr,
 input wire [31:0] d,
 output reg [31:0] q
);
 reg [31:0] mem[0:1023];
 always @(posedge clk) if(cs) begin
   if(we) mem[addr]<=d;
   else q<=mem[addr];
 end
endmodule
`endif

module bike_sram_vectors(
 input wire clk,rst_n,req,we,
 input wire [3:0] bank,
 input wire [7:0] addr,
 input wire [1023:0] wdata,
 output reg rvalid,
 output wire [1023:0] rdata
);
 wire [1023:0] bank_q[0:11];
 reg [3:0] read_bank;
 genvar g;
 generate for(g=0;g<12;g=g+1) begin:g_bank
   wire select_bank=rst_n && req && bank==g;
   bike_sram_256x512_1rw u_lo(.clk(clk),.cs(select_bank),.we(we),.addr(addr),.d(wdata[511:0]),.q(bank_q[g][511:0]));
   bike_sram_256x512_1rw u_hi(.clk(clk),.cs(select_bank),.we(we),.addr(addr),.d(wdata[1023:512]),.q(bank_q[g][1023:512]));
 end endgenerate
 always @(posedge clk or negedge rst_n) begin
   if(!rst_n) begin rvalid<=0;read_bank<=0;end
   else begin
     rvalid<=req&&!we&&(bank<12);
     if(req&&!we) read_bank<=bank;
   end
 end
 assign rdata=bank_q[read_bank];
endmodule
