// SRAM macro sram_1rw_1024x64: single port, 1024 words x 64 bits, bit write mask.
// Behavioural model for simulation only; synthesis treats this module as a black-box macro
// (CACTI 90 nm area/timing). Read data appears the cycle after en&!we and holds until the next read.
module sram_1rw_1024x64 (
  input  logic          clk,
  input  logic          en,
  input  logic          we,
  input  logic [63:0]  wmask,
  input  logic [9:0]   addr,
  input  logic [63:0]  wdata,
  output logic [63:0]  rdata
);
`ifndef SYNTHESIS
  logic [63:0] mem [0:1023];
  always_ff @(posedge clk) begin
    if (en) begin
      if (we) mem[addr] <= (mem[addr] & ~wmask) | (wdata & wmask);
      else    rdata <= mem[addr];
    end
  end
`endif
endmodule
