// Generic single-port (1RW) synchronous SRAM wrapper.
// Behavioral model for simulation; in synthesis each instance maps to a black-box macro
// whose area comes from CACTI (depth x width) and whose timing is modeled from CACTI access time.
// Read: en=1, we=0 at edge t -> rdata valid after edge t (holds until next read).
// Write: en=1, we=1 at edge t -> mem[addr] <= wdata (bit-masked by wmask).
module sram_1rw #(
  parameter int DEPTH = 64,
  parameter int WIDTH = 64,
  parameter int AW    = (DEPTH > 1) ? $clog2(DEPTH) : 1
) (
  input  logic             clk,
  input  logic             en,
  input  logic             we,
  input  logic [AW-1:0]    addr,
  input  logic [WIDTH-1:0] wdata,
  input  logic [WIDTH-1:0] wmask,   // 1 = write this bit
  output logic [WIDTH-1:0] rdata
);
`ifdef SYNTHESIS
  // Synthesis view: one black-box macro cell per physical shape (sram-manifest.json `macro`); its area and timing
  // models come from CACTI. A shape without a macro fails at link (sram1rw_unsupported_shape).
  generate
    if (DEPTH == 32 && WIDTH == 64) begin : g_m
      sram1rw_32x64 u_macro (.clk(clk), .en(en), .we(we), .addr(addr), .wdata(wdata), .wmask(wmask), .rdata(rdata));
    end
    else if (DEPTH == 32 && WIDTH == 128) begin : g_m
      sram1rw_32x128 u_macro (.clk(clk), .en(en), .we(we), .addr(addr), .wdata(wdata), .wmask(wmask), .rdata(rdata));
    end
    else if (DEPTH == 64 && WIDTH == 32) begin : g_m
      sram1rw_64x32 u_macro (.clk(clk), .en(en), .we(we), .addr(addr), .wdata(wdata), .wmask(wmask), .rdata(rdata));
    end
    else if (DEPTH == 64 && WIDTH == 64) begin : g_m
      sram1rw_64x64 u_macro (.clk(clk), .en(en), .we(we), .addr(addr), .wdata(wdata), .wmask(wmask), .rdata(rdata));
    end
    else if (DEPTH == 128 && WIDTH == 16) begin : g_m
      sram1rw_128x16 u_macro (.clk(clk), .en(en), .we(we), .addr(addr), .wdata(wdata), .wmask(wmask), .rdata(rdata));
    end
    else if (DEPTH == 128 && WIDTH == 64) begin : g_m
      sram1rw_128x64 u_macro (.clk(clk), .en(en), .we(we), .addr(addr), .wdata(wdata), .wmask(wmask), .rdata(rdata));
    end
    else if (DEPTH == 128 && WIDTH == 128) begin : g_m
      sram1rw_128x128 u_macro (.clk(clk), .en(en), .we(we), .addr(addr), .wdata(wdata), .wmask(wmask), .rdata(rdata));
    end
    else if (DEPTH == 256 && WIDTH == 64) begin : g_m
      sram1rw_256x64 u_macro (.clk(clk), .en(en), .we(we), .addr(addr), .wdata(wdata), .wmask(wmask), .rdata(rdata));
    end
    else begin : g_m
      sram1rw_unsupported_shape u_macro (.clk(clk), .en(en), .we(we), .addr(addr), .wdata(wdata), .wmask(wmask), .rdata(rdata));
    end
  endgenerate
`else
  // +SRAM_LIST prints every instance's shape (source of the SRAM manifest)
  initial if ($test$plusargs("SRAM_LIST")) $display("SRAM_INST %m DEPTH=%0d WIDTH=%0d", DEPTH, WIDTH);
  logic [WIDTH-1:0] mem [0:DEPTH-1];
  always_ff @(posedge clk) begin
    if (en) begin
      if (we) mem[addr] <= (mem[addr] & ~wmask) | (wdata & wmask);
      else    rdata <= mem[addr];
    end
  end
`endif
endmodule
