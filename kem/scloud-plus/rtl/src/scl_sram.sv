`timescale 1ns/1ps
// Single-port SRAM wrappers.  The macros SRAM1RW<depth>x128 are black boxes in synthesis
// (CACTI-derived liberty models); the behavioural models below are compiled only for
// simulation.  hwe selects the 64-bit halves written when we is set.

// KEY memory: 2560 words = 2048x128 (words 0..2047) + 512x128 (words 2048..2559)
module scl_sram_key (
    input  wire         clk,
    input  wire         en,
    input  wire         we,
    input  wire [1:0]   hwe,
    input  wire [11:0]  addr,
    input  wire [127:0] wdata,
    output wire [127:0] rdata
);
  wire hi = addr[11];
  reg  hi_q;
  wire [127:0] q0, q1;
  always @(posedge clk) if (en && !we) hi_q <= hi;
  SRAM1RW2048x128 u_lo (.CLK(clk), .CE(en && !hi), .WE(we), .HWE(hwe), .A(addr[10:0]), .D(wdata), .Q(q0));
  SRAM1RW512x128  u_hi (.CLK(clk), .CE(en && hi),  .WE(we), .HWE(hwe), .A(addr[8:0]),  .D(wdata), .Q(q1));
  assign rdata = hi_q ? q1 : q0;
endmodule

// CT bank: 256 words (banks 0..11) or 128 words (banks 12..15, addr[6:0])
module scl_sram_ct (
    input  wire         clk,
    input  wire         en,
    input  wire         we,
    input  wire [1:0]   hwe,
    input  wire [7:0]   addr,
    input  wire [127:0] wdata,
    output wire [127:0] rdata
);
  SRAM1RW256x128 u_mem (.CLK(clk), .CE(en), .WE(we), .HWE(hwe), .A(addr), .D(wdata), .Q(rdata));
endmodule

module scl_sram_cts (
    input  wire         clk,
    input  wire         en,
    input  wire         we,
    input  wire [1:0]   hwe,
    input  wire [7:0]   addr,
    input  wire [127:0] wdata,
    output wire [127:0] rdata
);
  SRAM1RW128x128 u_mem (.CLK(clk), .CE(en), .WE(we), .HWE(hwe), .A(addr[6:0]), .D(wdata), .Q(rdata));
endmodule

`ifndef SYNTHESIS
module SRAM1RW2048x128 (input CLK, input CE, input WE, input [1:0] HWE, input [10:0] A, input [127:0] D, output reg [127:0] Q);
  reg [127:0] mem [0:2047];
  always @(posedge CLK) if (CE) begin
    if (WE) begin
      if (HWE[0]) mem[A][63:0]   <= D[63:0];
      if (HWE[1]) mem[A][127:64] <= D[127:64];
    end else Q <= mem[A];
  end
endmodule
module SRAM1RW512x128 (input CLK, input CE, input WE, input [1:0] HWE, input [8:0] A, input [127:0] D, output reg [127:0] Q);
  reg [127:0] mem [0:511];
  always @(posedge CLK) if (CE) begin
    if (WE) begin
      if (HWE[0]) mem[A][63:0]   <= D[63:0];
      if (HWE[1]) mem[A][127:64] <= D[127:64];
    end else Q <= mem[A];
  end
endmodule
module SRAM1RW256x128 (input CLK, input CE, input WE, input [1:0] HWE, input [7:0] A, input [127:0] D, output reg [127:0] Q);
  reg [127:0] mem [0:255];
  always @(posedge CLK) if (CE) begin
    if (WE) begin
      if (HWE[0]) mem[A][63:0]   <= D[63:0];
      if (HWE[1]) mem[A][127:64] <= D[127:64];
    end else Q <= mem[A];
  end
endmodule
module SRAM1RW128x128 (input CLK, input CE, input WE, input [1:0] HWE, input [6:0] A, input [127:0] D, output reg [127:0] Q);
  reg [127:0] mem [0:127];
  always @(posedge CLK) if (CE) begin
    if (WE) begin
      if (HWE[0]) mem[A][63:0]   <= D[63:0];
      if (HWE[1]) mem[A][127:64] <= D[127:64];
    end else Q <= mem[A];
  end
endmodule
`endif
