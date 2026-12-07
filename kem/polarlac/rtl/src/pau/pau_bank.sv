// One PAU working-buffer bank: 32 words x 256 bits (16 int16 coefficients), built from 4 x sram_1rw 32x64.
module pau_bank (
  input  logic         clk,
  input  logic         en,
  input  logic         we,
  input  logic [4:0]   addr,
  input  logic [255:0] wdata,
  output logic [255:0] rdata
);
  for (genvar k = 0; k < 4; k++) begin : g_m
    sram_1rw #(.DEPTH(32), .WIDTH(64)) u_ram (
      .clk(clk), .en(en), .we(we), .addr(addr),
      .wdata(wdata[64*k +: 64]), .wmask({64{1'b1}}), .rdata(rdata[64*k +: 64]));
  end
endmodule
