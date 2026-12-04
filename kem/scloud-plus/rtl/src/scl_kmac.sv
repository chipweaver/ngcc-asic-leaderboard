`timescale 1ns/1ps
// Row MAC for KeyGen (B = A*S + E) and Decaps C1*S.
// NR lanes of packed-10 row data are buffered bit-wise; each step consumes 6 coefficients
// (60 bits) of every lane and accumulates
//    acc[r][k] += sum_u S[k][j+u] * A_r[j+u]   (mod 2^10),  k = 0..NK-1
// The S slices (12 bits = 6 ternary values per k) are presented by the caller in the cycle
// the step is issued (s_req / s_j identify it); the sums are added one cycle later.
// The last step of a row (s_last) takes the n mod 6 remaining coefficients; the caller zeroes
// the S values beyond them.
// Buffer alignment: the row buffers are loaded and shifted in 16-bit units; the step window
// starts at a residual offset ro in {0, 4, 8, 12} bits. A normal step advances 60 bits
// (shift 48 with ro + 12, or shift 64 with ro - 4). Every row is a multiple of 64 bits, so the
// last step of a row ends 16-bit aligned: it shifts by last_sh (32 when n mod 6 = 2, 48 when
// n mod 6 = 4) and leaves ro = 0.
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
    input  wire              s_last,       // the step issued this cycle is the row's last
    input  wire              last48,       // last step shift: 1 = 48 bits, 0 = 32 bits
    output wire              s_req,        // a step is issued this cycle
    output reg  [11:0]       s_j,          // coefficient index of the issued step
    input  wire [12*NK-1:0]  s_slice,      // k at [12k +: 12], valid with s_req
    input  wire [NK-1:0]     s_kmask,      // valid k
    output wire              stepping,     // a step has been issued and not yet accumulated
    output wire [10*NK*NR-1:0] acc_flat    // acc[r][k] at [10*(NK*r+k) +: 10]
);
  // 256-bit row buffers: a word is accepted while at most 128 bits are held, so a step can be
  // issued every cycle while words arrive
  reg  [255:0] bb [0:NR-1];
  reg  [8:0]   bn;                 // buffered bits, multiple of 16
  reg  [3:0]   ro;                 // window offset in bits: 0, 4, 8, 12
  assign w_ready = (bn <= 9'd128);
  wire load  = w_valid && w_ready;
  wire [8:0] lbits = w_half ? 9'd64 : 9'd128;
  // bits the step needs from bit 0 of the buffer: ro + 60 (normal) or the last shift
  wire [8:0] need  = s_last ? (last48 ? 9'd48 : 9'd32) : ((ro <= 4'd4) ? 9'd64 : 9'd80);
  wire issue = step_en && (bn >= need);
  assign s_req = issue;
  // buffer shift of an issued step, in 16-bit units: 0, 2, 3 or 4
  wire [2:0] shu = !issue ? 3'd0 : s_last ? (last48 ? 3'd3 : 3'd2) : (ro == 4'd0) ? 3'd3 : 3'd4;
  wire [3:0] ro_n = !issue ? ro : s_last ? 4'd0 : (ro == 4'd0) ? 4'd12 : ro - 4'd4;
  reg          st1;
  reg  [59:0]  win [0:NR-1];
  // the S slices feed every row: one registered copy per 8 rows keeps the fanout local
  // (the copies are kept apart in synthesis: register merging is disabled for s_qr)
  localparam NQ = (NR + 7) / 8;
  reg  [12*NK-1:0] s_qr [0:NQ-1];
  reg  [NK-1:0] km_q;
  assign stepping = st1;
  reg  [9:0]   acc [0:NR-1][0:NK-1];
  // window offset one-hot copies, one per 8 lanes (kept apart like s_qr)
  reg  [3:0]   ro_qr [0:NQ-1];

  function automatic [9:0] tinv(input [1:0] s, input [9:0] v);
    tinv = (s == 2'b01) ? v : (s == 2'b11) ? ~v : 10'd0;
  endfunction
  function automatic [59:0] wsel(input [71:0] x, input [3:0] oh);
    wsel = ({60{oh[0]}} & x[59:0]) | ({60{oh[1]}} & x[63:4]) | ({60{oh[2]}} & x[67:8]) |
           ({60{oh[3]}} & x[71:12]);
  endfunction

  integer r, k, u;
  // lane buffers (no reset: contents beyond the level bn are masked; bn restarts on clr/reset)
  always @(posedge clk) begin
    for (r = 0; r < NR; r = r + 1) begin : bu
      reg [255:0] t; reg [8:0] n;
      t = bb[r]; n = bn;
      case (shu)
        3'd2: t = t >> 32;
        3'd3: t = t >> 48;
        3'd4: t = t >> 64;
        default: ;
      endcase
      n = n - {2'd0, shu, 4'd0};
      t = t & ~({256{1'b1}} << {n[8:4], 4'd0});
      if (load) t = t | ({128'd0, w_data[128*r +: 128]} << {n[8:4], 4'd0});
      bb[r] <= t;
    end
  end
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      bn <= 9'd0; ro <= 4'd0; st1 <= 1'b0; s_j <= 12'd0;
    end else if (clr) begin
      bn <= 9'd0; ro <= 4'd0; st1 <= 1'b0; s_j <= 12'd0;
    end else begin
      bn <= bn - {2'd0, shu, 4'd0} + (load ? lbits : 9'd0);
      ro <= ro_n;
      st1 <= issue;
      if (acc_clr) s_j <= 12'd0;
      else if (issue) s_j <= s_j + 12'd6;
    end
  end
  always @(posedge clk) begin
    for (r = 0; r < NQ; r = r + 1) ro_qr[r] <= {ro_n == 4'd12, ro_n == 4'd8, ro_n == 4'd4, ro_n == 4'd0};
    if (issue) begin
      for (r = 0; r < NQ; r = r + 1) s_qr[r] <= s_slice;
      km_q <= s_kmask;
      for (r = 0; r < NR; r = r + 1) win[r] <= wsel(bb[r][71:0], ro_qr[r/8]);
    end
  end
  always @(posedge clk) begin
    if (clr || acc_clr) begin
      for (r = 0; r < NR; r = r + 1) for (k = 0; k < NK; k = k + 1) acc[r][k] <= 10'd0;
    end else if (st1) begin
      for (r = 0; r < NR; r = r + 1)
        for (k = 0; k < NK; k = k + 1) begin : mk
          reg [9:0] sum; reg [2:0] nn;
          sum = acc[r][k]; nn = 3'd0;
          for (u = 0; u < 6; u = u + 1) begin
            sum = sum + tinv(s_qr[r/8][12*k + 2*u +: 2], win[r][10*u +: 10]);
            nn = nn + {2'd0, (s_qr[r/8][12*k + 2*u +: 2] == 2'b11)};
          end
          if (km_q[k]) acc[r][k] <= sum + {7'd0, nn};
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
