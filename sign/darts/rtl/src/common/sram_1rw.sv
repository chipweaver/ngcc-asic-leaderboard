// Single-port SRAM wrapper.
// Macro contract (all sizes): one access per cycle when CE=1; WE=1 writes D under the bit mask M
// (1 = write the bit); WE=0 reads A and Q shows the word from the next cycle on. Q HOLDS its value
// through idle cycles (CE=0) and through write cycles (no write-through) until the next read; the
// RTL relies on this.
// Simulation: behavioral array with exactly this behavior. Synthesis (`define SYNTHESIS): one black-box
// hard macro per size, cell SRAM1RW_D<DEPTH>_W<WIDTH> with pins CLK CE WE A D M Q (timing/area from
// the CACTI 90 nm characterization supplied to synthesis).
module sram_1rw #(parameter int DEPTH = 512, parameter int WIDTH = 64) (
  input  logic                     clk,
  input  logic                     ce,
  input  logic                     we,
  input  logic [$clog2(DEPTH)-1:0] addr,
  input  logic [WIDTH-1:0]         wdata,
  input  logic [WIDTH-1:0]         wmask,   // 1 = write this bit
  output logic [WIDTH-1:0]         rdata
);
`ifndef SYNTHESIS
  logic [WIDTH-1:0] mem [0:DEPTH-1];
  always_ff @(posedge clk) begin
    if (ce) begin
      if (we) mem[addr] <= (mem[addr] & ~wmask) | (wdata & wmask);
      else    rdata     <= mem[addr];
    end
  end
`else
  if (DEPTH == 32 && WIDTH == 128) begin : g_m
    SRAM1RW_D32_W128 u_macro (.CLK(clk), .CE(ce), .WE(we), .A(addr), .D(wdata), .M(wmask), .Q(rdata));
  end
  else if (DEPTH == 64 && WIDTH == 32) begin : g_m
    SRAM1RW_D64_W32 u_macro (.CLK(clk), .CE(ce), .WE(we), .A(addr), .D(wdata), .M(wmask), .Q(rdata));
  end
  else if (DEPTH == 64 && WIDTH == 128) begin : g_m
    SRAM1RW_D64_W128 u_macro (.CLK(clk), .CE(ce), .WE(we), .A(addr), .D(wdata), .M(wmask), .Q(rdata));
  end
  else if (DEPTH == 128 && WIDTH == 8) begin : g_m
    SRAM1RW_D128_W8 u_macro (.CLK(clk), .CE(ce), .WE(we), .A(addr), .D(wdata), .M(wmask), .Q(rdata));
  end
  else if (DEPTH == 128 && WIDTH == 64) begin : g_m
    SRAM1RW_D128_W64 u_macro (.CLK(clk), .CE(ce), .WE(we), .A(addr), .D(wdata), .M(wmask), .Q(rdata));
  end
  else if (DEPTH == 128 && WIDTH == 128) begin : g_m
    SRAM1RW_D128_W128 u_macro (.CLK(clk), .CE(ce), .WE(we), .A(addr), .D(wdata), .M(wmask), .Q(rdata));
  end
  else if (DEPTH == 256 && WIDTH == 32) begin : g_m
    SRAM1RW_D256_W32 u_macro (.CLK(clk), .CE(ce), .WE(we), .A(addr), .D(wdata), .M(wmask), .Q(rdata));
  end
  else if (DEPTH == 512 && WIDTH == 32) begin : g_m
    SRAM1RW_D512_W32 u_macro (.CLK(clk), .CE(ce), .WE(we), .A(addr), .D(wdata), .M(wmask), .Q(rdata));
  end
  else if (DEPTH == 512 && WIDTH == 64) begin : g_m
    SRAM1RW_D512_W64 u_macro (.CLK(clk), .CE(ce), .WE(we), .A(addr), .D(wdata), .M(wmask), .Q(rdata));
  end
  else if (DEPTH == 1024 && WIDTH == 64) begin : g_m
    SRAM1RW_D1024_W64 u_macro (.CLK(clk), .CE(ce), .WE(we), .A(addr), .D(wdata), .M(wmask), .Q(rdata));
  end
  else begin : g_m
    sram_macro #(.DEPTH(DEPTH), .WIDTH(WIDTH)) u_macro (
      .clk(clk), .ce(ce), .we(we), .addr(addr), .wdata(wdata), .wmask(wmask), .rdata(rdata));
  end
`endif
endmodule
