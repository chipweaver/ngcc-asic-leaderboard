// Star CRT digit extractor: x (< 2^48) -> 5 base-769 digits d_j = floor(x / 769^j) mod 769, j = 0..4.
// Reproduces the reference Star poly_decompress for ANY 48-bit field (and for the 39-bit tail field,
// whose 4 digits are d0..d3 of the same expansion). One group per cycle, fixed latency LAT = 8
// (input register, then 7 arithmetic stages).
//
// Algorithm (quotient estimates are within 1 of the true value and corrected by one compare step;
// verified on 4e8 random / boundary / near-multiple inputs against % and /):
//   A = floor(x / 769^2), B = x mod 769^2  : A_est = (x[47:16] * 951956509) >> 33 (truncated CSD, +-1)
//   C = floor(A / 769^2), E = A mod 769^2  : C_est = (A[28:10] * 1815) >> 20
//   d1 = floor(B / 769),  d0 = B mod 769   : est = (B[19:4] * 2727) >> 17
//   d3 = floor(E / 769),  d2 = E mod 769   : same
//   d4 = C mod 769 (C <= 907)
module codec_crt_unpack (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        in_valid,
  input  logic [47:0] in_x,
  input  logic        in_tag,     // carried alongside (last-group marker)
  output logic        out_valid,
  output logic        out_tag,
  output logic [49:0] out_d       // digit j at [10j+9:10j]
);
  localparam logic [47:0] D2 = 48'd591361;   // 769^2

  // ---------------- stage 1: A estimate (carry-save) ----------------
  // A_est = (x[47:16] * 951956509) >> 33, computed as a CSD shift-add sum whose partial products are
  // truncated below bit 20 (exact result is within A-1..A+1; corrected two-sided in stage 2).
  // 951956509 = 2^30 - 2^27 + 2^24 - 2^22 - 2^17 - 2^14 - 2^12 + 2^10 + 2^5 - 2^2 + 2^0.
  // Stage 1a: 12-row carry-save tree (negative rows as ~row, +6 constant row); stage 1b: final add.
  logic        vi, ti;
  logic [47:0] xi;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) vi <= 1'b0; else vi <= in_valid;
  always_ff @(posedge clk) begin
    ti <= in_tag;
    xi <= in_x;
  end

  logic        v0, t0;
  logic [47:0] x0;
  logic [44:0] cs_s, cs_c;
  logic [31:0] xh;
  assign xh = xi[47:16];
  function automatic logic [44:0] tr(input logic [31:0] v, input int sh);
    logic [63:0] w;
    w = {32'd0, v} << sh;
    return {3'b000, w[61:20]};
  endfunction
  function automatic logic [89:0] csa(input logic [44:0] a, input logic [44:0] b, input logic [44:0] c);
    logic [44:0] sm, cy;
    sm = a ^ b ^ c;
    cy = ((a & b) | (a & c) | (b & c)) << 1;
    return {cy, sm};
  endfunction
  logic [44:0] r [12];
  logic [89:0] l1a, l1b, l1c, l1d, l2a, l2b, l3a, l3b, l4a, l5a;
  always_comb begin
    r[0]  =  tr(xh, 0);  r[1]  = ~tr(xh, 2);  r[2]  =  tr(xh, 5);  r[3]  =  tr(xh, 10);
    r[4]  = ~tr(xh, 12); r[5]  = ~tr(xh, 14); r[6]  = ~tr(xh, 17); r[7]  = ~tr(xh, 22);
    r[8]  =  tr(xh, 24); r[9]  = ~tr(xh, 27); r[10] =  tr(xh, 30); r[11] = 45'd6;
    l1a = csa(r[0], r[1], r[2]);
    l1b = csa(r[3], r[4], r[5]);
    l1c = csa(r[6], r[7], r[8]);
    l1d = csa(r[9], r[10], r[11]);
    l2a = csa(l1a[44:0], l1a[89:45], l1b[44:0]);
    l2b = csa(l1b[89:45], l1c[44:0], l1c[89:45]);
    l3a = csa(l2a[44:0], l2a[89:45], l2b[44:0]);
    l3b = csa(l2b[89:45], l1d[44:0], l1d[89:45]);
    l4a = csa(l3a[44:0], l3a[89:45], l3b[44:0]);
    l5a = csa(l4a[44:0], l4a[89:45], l3b[89:45]);
  end
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) v0 <= 1'b0; else v0 <= vi;
  always_ff @(posedge clk) begin
    t0   <= ti;
    x0   <= xi;
    cs_s <= l5a[44:0];
    cs_c <= l5a[89:45];
  end

  logic        v1, t1;
  logic [47:0] x1;
  logic signed [30:0] ae1;
  logic [44:0] s1sum;
  assign s1sum = cs_s + cs_c;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) v1 <= 1'b0; else v1 <= v0;
  always_ff @(posedge clk) begin
    t1  <= t0;
    x1  <= x0;
    ae1 <= s1sum[43:13];
  end

  // ---------------- stage 2: A, B ----------------
  logic        v2, t2;
  logic [28:0] a2;
  logic [19:0] b2;
  logic signed [21:0] b0;
  logic [21:0] b0p, b0m;
  assign b0  = $signed(x1[21:0] - 22'(ae1 * 31'sd591361));   // true value in [-D2, 2*D2)
  assign b0p = b0 + 22'd591361;
  assign b0m = b0 - 22'd591361;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) v2 <= 1'b0; else v2 <= v1;
  always_ff @(posedge clk) begin
    t2 <= t1;
    if (b0 < 0)                     begin a2 <= 29'(ae1 - 31'sd1); b2 <= b0p[19:0]; end
    else if (b0 >= 22'sd591361)     begin a2 <= 29'(ae1 + 31'sd1); b2 <= b0m[19:0]; end
    else                            begin a2 <= 29'(ae1);          b2 <= b0[19:0];  end
  end

  // ---------------- stage 3: estimates for C and d1 ----------------
  logic        v3, t3;
  logic [28:0] a3;
  logic [19:0] b3;
  logic [9:0]  ce3, q13;
  logic [29:0] prodc;
  logic [27:0] prodb;
  assign prodc = a2[28:10] * 11'd1815;
  assign prodb = b2[19:4] * 12'd2727;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) v3 <= 1'b0; else v3 <= v2;
  always_ff @(posedge clk) begin
    t3  <= t2;
    a3  <= a2;
    b3  <= b2;
    ce3 <= prodc[29:20];
    q13 <= prodb[26:17];
  end

  // ---------------- stage 4: C, E, d0, d1 ----------------
  logic        v4, t4;
  logic [9:0]  c4, d04, d14;
  logic [19:0] e4;
  logic [20:0] e0, e0m;
  logic [10:0] r0, r0m;
  assign e0  = a3[20:0] - 21'(ce3 * 20'd591361);
  assign e0m = e0 - 21'd591361;
  assign r0  = b3[10:0] - 11'(q13 * 10'd769);
  assign r0m = r0 - 11'd769;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) v4 <= 1'b0; else v4 <= v3;
  always_ff @(posedge clk) begin
    t4 <= t3;
    if (e0 >= 21'd591361) begin c4 <= ce3 + 10'd1; e4 <= e0m[19:0]; end
    else                  begin c4 <= ce3;         e4 <= e0[19:0];  end
    if (r0 >= 11'd769) begin d14 <= q13 + 10'd1; d04 <= r0m[9:0]; end
    else               begin d14 <= q13;         d04 <= r0[9:0];  end
  end

  // ---------------- stage 5: estimate d3 ----------------
  logic        v5, t5;
  logic [9:0]  c5, d05, d15, q35;
  logic [19:0] e5;
  logic [27:0] prode;
  assign prode = e4[19:4] * 12'd2727;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) v5 <= 1'b0; else v5 <= v4;
  always_ff @(posedge clk) begin
    t5  <= t4;
    c5  <= c4;
    e5  <= e4;
    d05 <= d04;
    d15 <= d14;
    q35 <= prode[26:17];
  end

  // ---------------- stage 6: d2, d3, d4 ----------------
  logic [10:0] r2, r2m;
  logic [9:0]  d2n, d3n, d4n;
  assign r2  = e5[10:0] - 11'(q35 * 10'd769);
  assign r2m = r2 - 11'd769;
  assign d3n = (r2 >= 11'd769) ? q35 + 10'd1 : q35;
  assign d2n = (r2 >= 11'd769) ? r2m[9:0] : r2[9:0];
  assign d4n = (c5 >= 10'd769) ? c5 - 10'd769 : c5;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) out_valid <= 1'b0; else out_valid <= v5;
  always_ff @(posedge clk) begin
    out_tag <= t5;
    out_d   <= {d4n, d3n, d2n, d15, d05};
  end
endmodule
