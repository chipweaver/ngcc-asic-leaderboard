`timescale 1ns/1ps
// Verify norm check on the output beats of the last inverse pass (VFOLD).
// Per element (hs from the lane, c from the challenge slot, sixteen per beat):
//   s2 = centerlift((c + (center1(hs) mod q)) mod q); norm += s2^2
// After the last beat: vf_bad = (norm + s1_norm > bound), with s1_norm the sum of squares of the
// decoded signature (codec). vf_done is a pulse in the cycle vf_bad becomes valid.
//
// center1(hs) is hs or hs - Q1, so (c + center1(hs)) mod q is the residue of
//   sum over the five 4-bit digits d_k = hs[11+4k +: 4] of (d_k << (11 + 4k)) mod q
//   + hs[10:0] + c + (hs > Q1/2 ? q - Q1 mod q : 0),
// a sum below 8q that three conditional subtractions reduce (digit tables: yy_vfin_tab.svh). The hs
// terms are summed in the first stage; c, which comes straight from the pool, is registered there and
// added in the second.
// A beat is accumulated 6 cycles after it enters; vf_done comes 7 cycles after the last beat.
module yy_vfin (
    input  wire         clk,
    input  wire         rst_n,
    input  wire [1:0]   set,
    input  wire         in_vld,
    input  wire         in_first,
    input  wire         in_last,
    input  wire [511:0] in_hs,       // sixteen 32-bit elements (residues modulo Q1 in bits [30:0])
    input  wire [511:0] in_c,        // sixteen 32-bit elements (values below q in bits [12:0])
    input  wire [38:0]  s1_norm,
    output reg          vf_done,
    output reg          vf_bad
);
`include "yy_vfin_tab.svh"
  localparam integer NE = 16;
  reg [1:0] set_q;
  always @(posedge clk) set_q <= set;
  wire [12:0] qs    = (set_q == 2'd0) ? 13'd2689 : (set_q == 2'd1) ? 13'd4481 : 13'd7681;
  wire [12:0] nq1   = (set_q == 2'd0) ? 13'd2153 : (set_q == 2'd1) ? 13'd876 : 13'd1550;    // q - Q1 mod q
  wire [25:0] bound = (set_q == 2'd0) ? 26'd5461569 : (set_q == 2'd1) ? 26'd18636489 : 26'd58384881;

  reg [6:1] vld_q, first_q, last_q;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin vld_q <= 6'd0; first_q <= 6'd0; last_q <= 6'd0; end
    else begin
      vld_q <= {vld_q[5:1], in_vld};
      first_q <= {first_q[5:1], in_vld & in_first};
      last_q <= {last_q[5:1], in_vld & in_last};
    end
  end

  wire [NE*24-1:0] term;             // s2^2 per element (stage 4 registers)
  genvar i;
  generate
    for (i = 0; i < NE; i = i + 1) begin : g_el
      wire [30:0] hs   = in_hs[32*i +: 31];
      wire        hneg = (hs > 31'd1073676288);
      wire [15:0] hsum = {3'd0, vf_t4(set_q, hs[30:27])} + {3'd0, vf_t3(set_q, hs[26:23])} + {3'd0, vf_t2(set_q, hs[22:19])} +
                         {3'd0, vf_t1(set_q, hs[18:15])} + {3'd0, vf_t0(set_q, hs[14:11])} +
                         {5'd0, hs[10:0]} + (hneg ? {3'd0, nq1} : 16'd0);
      reg  [15:0] h_1;
      reg  [12:0] c_1;
      always @(posedge clk) begin h_1 <= hsum; c_1 <= in_c[32*i +: 13]; end
      wire [15:0] s_1 = h_1 + {3'd0, c_1};
      wire [15:0] r4 = (s_1 >= {1'b0, qs, 2'b00}) ? (s_1 - {1'b0, qs, 2'b00}) : s_1;
      wire [15:0] r2 = (r4 >= {2'b00, qs, 1'b0}) ? (r4 - {2'b00, qs, 1'b0}) : r4;
      reg  [13:0] r_2;                 // below 2q
      always @(posedge clk) r_2 <= r2[13:0];
      wire [13:0] r1 = (r_2 >= {1'b0, qs}) ? (r_2 - {1'b0, qs}) : r_2;
      wire [12:0] s2mag = (r1[12:0] > {1'b0, qs[12:1]}) ? (qs - r1[12:0]) : r1[12:0];
      reg  [11:0] s2_3;
      always @(posedge clk) s2_3 <= s2mag[11:0];
      reg  [23:0] sq_4;
      always @(posedge clk) sq_4 <= s2_3 * s2_3;
      assign term[24*i +: 24] = sq_4;
    end
  endgenerate

  reg  [27:0] sum;
  integer e;
  always @* begin
    sum = 28'd0;
    for (e = 0; e < NE; e = e + 1) sum = sum + {4'd0, term[24*e +: 24]};
  end
  reg  [27:0] sum_5;
  always @(posedge clk) sum_5 <= sum;
  reg  [34:0] norm_q;
  wire [39:0] total = {5'd0, norm_q} + {1'b0, s1_norm};
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin norm_q <= 35'd0; vf_done <= 1'b0; vf_bad <= 1'b0; end
    else begin
      vf_done <= 1'b0;
      if (vld_q[5]) norm_q <= (first_q[5] ? 35'd0 : norm_q) + {7'd0, sum_5};
      if (vld_q[6] & last_q[6]) begin vf_done <= 1'b1; vf_bad <= (total > {14'd0, bound}); end
    end
  end
endmodule
