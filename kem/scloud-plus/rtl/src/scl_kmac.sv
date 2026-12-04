`timescale 1ns/1ps
// Row MAC for KeyGen (B = A*S + E) and Decaps C1*S.
// NR lanes of packed-10 row data are buffered bit-wise; each step consumes 8 coefficients
// (80 bits) of every lane and accumulates
//    acc[r][k] += sum_u S[k][j+u] * A_r[j+u]   (mod 2^10),  k = 0..NK-1
// The S slices (16 bits = 8 ternary values per k) are presented by the caller in the cycle
// the step is issued (s_req / s_j identify it); the sums are added one cycle later.
module scl_kmac #(parameter NR = 32, NK = 11) (
    input  wire              clk,
    input  wire              rst_n,
    input  wire              clr,          // clear buffers, accumulators, step counter
    input  wire              acc_clr,      // clear accumulators and step counter
    input  wire              w_valid,
    input  wire [128*NR-1:0] w_data,
    input  wire              w_half,       // only low 64 bits of each lane word valid
    output wire              w_ready,
    input  wire              step_en,      // caller allows a step (S slices valid)
    output wire              s_req,        // a step is issued this cycle
    output reg  [11:0]       s_j,          // coefficient index of the issued step
    input  wire [16*NK-1:0]  s_slice,      // k at [16k +: 16], valid with s_req
    input  wire [NK-1:0]     s_kmask,      // valid k
    output wire              stepping,     // a step has been issued and not yet accumulated
    output wire [10*NK*NR-1:0] acc_flat    // acc[r][k] at [10*(NK*r+k) +: 10]
);
  // 256-bit row buffers: a word is accepted while at most 128 bits are held, so a step can be
  // issued every cycle while words arrive
  reg  [255:0] bb [0:NR-1];
  reg  [8:0]   bn;
  assign w_ready = (bn <= 9'd128);
  wire load  = w_valid && w_ready;
  wire [8:0] lbits = w_half ? 9'd64 : 9'd128;
  wire issue = step_en && (bn >= 9'd80);
  assign s_req = issue;
  reg          st1;
  reg  [79:0]  win [0:NR-1];
  // the S slices feed every row: one registered copy per 8 rows keeps the fanout local
  // (the copies are kept apart in synthesis: register merging is disabled for s_qr)
  localparam NQ = (NR + 7) / 8;
  reg  [16*NK-1:0] s_qr [0:NQ-1];
  reg  [NK-1:0] km_q;
  assign stepping = st1;
  reg  [9:0]   acc [0:NR-1][0:NK-1];

  function automatic [9:0] tinv(input [1:0] s, input [9:0] v);
    tinv = (s == 2'b01) ? v : (s == 2'b11) ? ~v : 10'd0;
  endfunction

  integer r, k, u;
  // lane buffers (no reset: contents beyond the level bn are masked; bn restarts on clr/reset)
  // buffer levels move by +64, +128 or -80 bits, so they are multiples of 16
  always @(posedge clk) begin
    for (r = 0; r < NR; r = r + 1) begin : bu
      reg [255:0] t; reg [8:0] n;
      t = bb[r]; n = bn;
      if (issue) begin t = t >> 80; n = n - 9'd80; end
      t = t & ~({256{1'b1}} << {n[8:4], 4'd0});
      if (load) t = t | ({128'd0, w_data[128*r +: 128]} << {n[8:4], 4'd0});
      bb[r] <= t;
    end
  end
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      bn <= 9'd0; st1 <= 1'b0; s_j <= 12'd0;
    end else if (clr) begin
      bn <= 9'd0; st1 <= 1'b0; s_j <= 12'd0;
    end else begin
      bn <= bn - (issue ? 9'd80 : 9'd0) + (load ? lbits : 9'd0);
      st1 <= issue;
      if (acc_clr) s_j <= 12'd0;
      else if (issue) s_j <= s_j + 12'd8;
    end
  end
  always @(posedge clk) begin
    if (issue) begin
      for (r = 0; r < NQ; r = r + 1) s_qr[r] <= s_slice;
      km_q <= s_kmask;
      for (r = 0; r < NR; r = r + 1) win[r] <= bb[r][79:0];
    end
  end
  always @(posedge clk) begin
    if (clr || acc_clr) begin
      for (r = 0; r < NR; r = r + 1) for (k = 0; k < NK; k = k + 1) acc[r][k] <= 10'd0;
    end else if (st1) begin
      for (r = 0; r < NR; r = r + 1)
        for (k = 0; k < NK; k = k + 1) begin : mk
          reg [9:0] sum; reg [3:0] nn;
          sum = acc[r][k]; nn = 4'd0;
          for (u = 0; u < 8; u = u + 1) begin
            sum = sum + tinv(s_qr[r/8][16*k + 2*u +: 2], win[r][10*u +: 10]);
            nn = nn + {3'd0, (s_qr[r/8][16*k + 2*u +: 2] == 2'b11)};
          end
          if (km_q[k]) acc[r][k] <= sum + {6'd0, nn};
        end
    end
  end
  genvar gr, gk;
  generate
    for (gr = 0; gr < NR; gr = gr + 1) for (gk = 0; gk < NK; gk = gk + 1) begin : g_o
      assign acc_flat[10*(NK*gr + gk) +: 10] = acc[gr][gk];
    end
  endgenerate
endmodule
