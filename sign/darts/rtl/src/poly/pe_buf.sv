// One poly_engine polynomial buffer: 64 words x 16 coefficients x 18 bit (= 1024 coefficients),
// word w holds coefficients 16w..16w+15, slot s at bits [18s+17:18s].
// Physical: sram_1rw 64x128 (bits 127:0) + 64x128 (bits 255:128) + 64x32 (bits 287:256), common
// ce/we/addr (one access per cycle). hm = half-word write enables: hm[0] slots 0..7 (bits 143:0),
// hm[1] slots 8..15 (bits 287:144). rdata valid the cycle after a read access.
module pe_buf (
  input  logic         clk,
  input  logic         ce,
  input  logic         we,
  input  logic [5:0]   addr,
  input  logic [287:0] wdata,
  input  logic [1:0]   hm,
  output logic [287:0] rdata
);
  logic [287:0] wmask;
  assign wmask = {{144{hm[1]}}, {144{hm[0]}}};
  sram_1rw #(.DEPTH(64), .WIDTH(128)) u_m0 (.clk(clk), .ce(ce), .we(we), .addr(addr),
    .wdata(wdata[127:0]),   .wmask(wmask[127:0]),   .rdata(rdata[127:0]));
  sram_1rw #(.DEPTH(64), .WIDTH(128)) u_m1 (.clk(clk), .ce(ce), .we(we), .addr(addr),
    .wdata(wdata[255:128]), .wmask(wmask[255:128]), .rdata(rdata[255:128]));
  sram_1rw #(.DEPTH(64), .WIDTH(32))  u_m2 (.clk(clk), .ce(ce), .we(we), .addr(addr),
    .wdata(wdata[287:256]), .wmask(wmask[287:256]), .rdata(rdata[287:256]));
endmodule
