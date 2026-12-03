`timescale 1ns/1ps
// Banked SRAM pool: NPAIR pairs of two 256 x 256 single-port banks.
// NPAIR is 16 .. 32: the processor port addresses banks 0 .. 31, pair indices are 5 bits.
//
// Vector stream ports address a whole pair per cycle (one word in each bank):
//   read  port i: rp_en, rp_pair, rp_adr0 (bank 2p), rp_adr1 (bank 2p+1) -> rp_d0, rp_d1 in the next cycle
//   write port j: wp_en0 / wp_en1 (per bank), wp_pair, wp_adr0, wp_adr1, wp_d0, wp_d1
// The auxiliary port (sampler, loader, hash unit, codec) addresses one bank per cycle and is granted
// when no vector port uses that bank in the same cycle; its read data comes in the next cycle.
// The processor port owns the pool while cpu_mode is set (KeyGen).
// The generator of the microprogram guarantees that vector ports of one cycle address different pairs.
module yy_pool #(
    parameter integer NPAIR = 19,
    parameter integer NR = 6,
    parameter integer NW = 4
) (
    input  wire               clk,
    input  wire               rst_n,
    // vector read ports
    input  wire [NR-1:0]      rp_en,
    input  wire [NR*5-1:0]    rp_pair,
    input  wire [NR*8-1:0]    rp_adr0,
    input  wire [NR*8-1:0]    rp_adr1,
    output wire [NR*256-1:0]  rp_d0,
    output wire [NR*256-1:0]  rp_d1,
    // vector write ports
    input  wire [NW-1:0]      wp_en0,
    input  wire [NW-1:0]      wp_en1,
    input  wire [NW*5-1:0]    wp_pair,
    input  wire [NW*8-1:0]    wp_adr0,
    input  wire [NW*8-1:0]    wp_adr1,
    input  wire [NW*256-1:0]  wp_d0,
    input  wire [NW*256-1:0]  wp_d1,
    // auxiliary port
    input  wire               ax_req,
    input  wire               ax_we,
    input  wire [5:0]         ax_bank,
    input  wire [7:0]         ax_adr,
    input  wire [255:0]       ax_wd,
    output wire               ax_gnt,
    output wire [255:0]       ax_rd,
    // processor port
    input  wire               cpu_mode,
    input  wire               cp_en,
    input  wire               cp_we,
    input  wire [5:0]         cp_bank,
    input  wire [7:0]         cp_adr,
    input  wire [31:0]        cp_be,
    input  wire [255:0]       cp_wd,
    output wire [255:0]       cp_rd
);
  localparam integer NB = 2 * NPAIR;
  wire [255:0] q [0:NB-1];
  wire [NB-1:0] v_busy;                     // bank used by a vector port this cycle

  genvar p, b, i;
  generate
    for (p = 0; p < NPAIR; p = p + 1) begin : g_pair
      for (b = 0; b < 2; b = b + 1) begin : g_bank
        // vector port selection (at most one port per pair and cycle)
        reg         v_ce, v_we;
        reg [7:0]   v_adr;
        reg [255:0] v_wd;
        integer k;
        always @* begin
          v_ce = 1'b0; v_we = 1'b0; v_adr = 8'd0; v_wd = 256'd0;
          for (k = 0; k < NR; k = k + 1)
            if (rp_en[k] && rp_pair[5*k +: 5] == p) begin
              v_ce = 1'b1;
              v_adr = v_adr | (b ? rp_adr1[8*k +: 8] : rp_adr0[8*k +: 8]);
            end
          for (k = 0; k < NW; k = k + 1)
            if ((b ? wp_en1[k] : wp_en0[k]) && wp_pair[5*k +: 5] == p) begin
              v_ce = 1'b1; v_we = 1'b1;
              v_adr = v_adr | (b ? wp_adr1[8*k +: 8] : wp_adr0[8*k +: 8]);
              v_wd = v_wd | (b ? wp_d1[256*k +: 256] : wp_d0[256*k +: 256]);
            end
        end
        assign v_busy[2*p+b] = v_ce;
        wire ax_hit = ax_req & (ax_bank == 2*p+b) & ~v_ce;
        wire cp_hit = cpu_mode & cp_en & (cp_bank == 2*p+b);
        wire         ce  = cpu_mode ? cp_hit : (v_ce | ax_hit);
        wire         we  = cpu_mode ? cp_we : (v_ce ? v_we : ax_we);
        wire [7:0]   adr = cpu_mode ? cp_adr : (v_ce ? v_adr : ax_adr);
        wire [255:0] wd  = cpu_mode ? cp_wd : (v_ce ? v_wd : ax_wd);
        wire [31:0]  be  = cpu_mode ? cp_be : 32'hFFFFFFFF;
        yy_pool_bank u_bank (.clk(clk), .ce(ce), .we(we), .be(be), .addr(adr), .wdata(wd), .rdata(q[2*p+b]));
      end
    end
  endgenerate
  assign ax_gnt = ax_req & ~cpu_mode & ~v_busy[ax_bank];

  // read data selection (pair index registered with the request)
  reg [NR*5-1:0] rp_pair_q;
  reg [5:0]      ax_bank_q, cp_bank_q;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin rp_pair_q <= {NR*5{1'b0}}; ax_bank_q <= 6'd0; cp_bank_q <= 6'd0; end
    else begin
      rp_pair_q <= rp_pair;
      if (ax_gnt) ax_bank_q <= ax_bank;
      if (cp_en) cp_bank_q <= cp_bank;
    end
  end
  generate
    for (i = 0; i < NR; i = i + 1) begin : g_rd
      wire [4:0] ps = rp_pair_q[5*i +: 5];
      assign rp_d0[256*i +: 256] = q[{ps, 1'b0}];
      assign rp_d1[256*i +: 256] = q[{ps, 1'b1}];
    end
  endgenerate
  assign ax_rd = q[ax_bank_q];
  assign cp_rd = q[cp_bank_q];
endmodule

// One pool bank: 256 words of 256 bits, single port, byte write enables.
module yy_pool_bank (
    input  wire         clk,
    input  wire         ce,
    input  wire         we,
    input  wire [31:0]  be,
    input  wire [7:0]   addr,
    input  wire [255:0] wdata,
    output wire [255:0] rdata
);
  SRAM1RW256x256 u_mem (.CLK(clk), .CE(ce), .WE(we), .BWE(be), .A(addr), .D(wdata), .Q(rdata));
endmodule

`ifndef SYNTHESIS
module SRAM1RW256x256 (input CLK, input CE, input WE, input [31:0] BWE, input [7:0] A, input [255:0] D,
                       output reg [255:0] Q);
  reg [255:0] mem [0:255];
  integer i;
  always @(posedge CLK) if (CE) begin
    if (WE) begin
      for (i = 0; i < 32; i = i + 1) if (BWE[i]) mem[A][8*i +: 8] <= D[8*i +: 8];
    end else Q <= mem[A];
  end
endmodule
`endif
