`timescale 1ns/1ps
// Program storage of the KeyGen control core: constant lookup tables (yy_romtab.sv, generated from the
// program images) behind a registered address. Same port behaviour as a synchronous ROM:
// the word addressed at a clock edge with ce = 1 is on rdata until the next such edge.
// TAB: 0 code words 0..8191, 1 code words 8192..9215 (1024 words), 2 data image (8192 words).

module yy_rom_bank #(parameter integer TAB = 0) (
    input  wire                     clk,
    input  wire                     ce,
    input  wire [$clog2((TAB == 1) ? 1024 : 8192)-1:0] addr,
    output wire [63:0]              rdata
);
  localparam integer DEPTH = (TAB == 1) ? 1024 : 8192;
  reg [$clog2(DEPTH)-1:0] a_q;
  always @(posedge clk) if (ce) a_q <= addr;
  generate
    if (TAB == 0) begin : g_c0
      yy_romtab_c0 u_tab (.a(a_q), .d(rdata));
    end else if (TAB == 1) begin : g_c1
      yy_romtab_c1 u_tab (.a(a_q), .d(rdata));
    end else begin : g_d0
      yy_romtab_d0 u_tab (.a(a_q), .d(rdata));
    end
  endgenerate
endmodule
