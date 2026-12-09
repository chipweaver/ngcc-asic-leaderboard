// irs_crt: CRT of (r1 mod p1, r2 mod p2) -> signed integer x, p1 = 59393, p2 = 61441.
//   x = r1 + p1 * ((r2 - r1) * p1^{-1} mod p2), centered into (-p1p2/2, p1p2/2].
// Constants: p1^{-1} = 30 (mod p2); 2^16 = 2^12 - 1 (mod p2); p1 = 2^16 - 2^13 + 2^11 + 1.
// Throughput 1 value / cycle, fixed latency LAT = 5 cycles (in_valid -> out_valid).
// r1 must be in [0,p1), r2 in [0,p2) (canonical poly_engine STORE/READ output).
// in_tag is carried along unchanged (sideband, e.g. coefficient index).
module irs_crt #(
  parameter int TW = 1
) (
  input  logic                clk,
  input  logic                rst_n,
  input  logic                in_valid,
  input  logic [15:0]         in_r1,
  input  logic [15:0]         in_r2,
  input  logic [TW-1:0]       in_tag,
  output logic                out_valid,
  output logic signed [31:0]  out_x,
  output logic [TW-1:0]       out_tag
);
  localparam logic [16:0] P2      = 17'd61441;
  localparam logic [32:0] P1P2    = 33'd3649165313;
  localparam logic [32:0] HALF    = 33'd1824582656;   // floor(p1 p2 / 2)

  // ---------------- stage 0: input register ----------------
  logic          v0;
  logic [15:0]   r1_0, r2_0;
  logic [TW-1:0] tag0;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) v0 <= 1'b0; else v0 <= in_valid;
  always_ff @(posedge clk) begin
    r1_0 <= in_r1; r2_0 <= in_r2; tag0 <= in_tag;
  end

  // ---------------- stage 1: d = (r2 - r1) mod p2 ; t = 30 d ----------------
  logic signed [17:0] dd;
  logic [16:0]        d;
  logic [20:0]        t30;
  always_comb begin
    dd  = $signed({2'b00, r2_0}) - $signed({2'b00, r1_0});
    d   = dd[17] ? (dd[16:0] + P2) : dd[16:0];
    t30 = ({4'b0, d} << 5) - ({4'b0, d} << 1);      // 30 d < 2^21
  end
  logic          v1;
  logic [20:0]   t1;
  logic [15:0]   r1_1;
  logic [TW-1:0] tag1;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) v1 <= 1'b0; else v1 <= v0;
  always_ff @(posedge clk) begin
    t1 <= t30; r1_1 <= r1_0; tag1 <= tag0;
  end

  // ---------------- stage 2: h = t mod p2 ----------------
  // t = H 2^16 + L == L + 4096 H - H  (tp in [-28, 180224) ), then one of 4 candidates.
  logic signed [19:0] tp, c1, c2, c3;
  logic [15:0]        h;
  always_comb begin
    tp = $signed({4'b0, t1[15:0]}) + $signed({3'b0, t1[20:16], 12'b0}) - $signed({15'b0, t1[20:16]});
    c1 = tp - $signed({3'b0, P2});
    c2 = tp - $signed({2'b0, P2, 1'b0});
    c3 = tp + $signed({3'b0, P2});
    if (tp[19])        h = c3[15:0];
    else if (c1[19])   h = tp[15:0];
    else if (c2[19])   h = c1[15:0];
    else               h = c2[15:0];
  end
  logic          v2;
  logic [15:0]   h2, r1_2;
  logic [TW-1:0] tag2;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) v2 <= 1'b0; else v2 <= v1;
  always_ff @(posedge clk) begin
    h2 <= h; r1_2 <= r1_1; tag2 <= tag1;
  end

  // ---------------- stage 3: x = r1 + p1 h ----------------
  logic [32:0] x3;
  always_comb
    x3 = {17'b0, r1_2} + ({17'b0, h2} << 16) - ({17'b0, h2} << 13) + ({17'b0, h2} << 11) + {17'b0, h2};
  logic          v3;
  logic [32:0]   x3r;
  logic [TW-1:0] tag3;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) v3 <= 1'b0; else v3 <= v2;
  always_ff @(posedge clk) begin
    x3r <= x3; tag3 <= tag2;
  end

  // ---------------- stage 4: centering ----------------
  logic [32:0] xm;
  logic [31:0] xc;
  always_comb begin
    xm = x3r - P1P2;
    xc = (x3r > HALF) ? xm[31:0] : x3r[31:0];
  end
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) out_valid <= 1'b0; else out_valid <= v3;
  always_ff @(posedge clk) begin
    out_x <= xc; out_tag <= tag3;
  end
endmodule
