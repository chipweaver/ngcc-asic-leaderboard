// gauss_lane: sample_gauss_sigma76 (sampler.c) datapath, one 17-byte candidate per cycle.
// Free-running pipeline (no enables); only the valid bits are control state (cleared by flush).
//   S0 (input, registered by the caller) -> S1 CDT + partial squares -> S2 exact sqr V, r
//   -> H1 exp_in + Horner steps 0..2 -> H2 steps 3,4 -> H3 step 5 -> H4 step 6 + window compare -> D.
// Decision: lo = rej_even < l7 - E (certain accept), hi = rej_even >= l7 + E (certain reject);
// neither = fallback to the exact approx_exp (gauss_exact). l7 is the tapered low-precision Horner
// |approx_exp(e) - l7| < E for every reachable exp_in e <= 2^46 + 2^39.
// Byte k of the candidate is c_bytes[8k+7 -: 8] (k = 0..16, stream order).
module gauss_lane (
  input  logic         clk,
  input  logic         rst_n,
  input  logic         flush,        // clears every valid bit at the next edge
  input  logic         c_valid,      // S0
  input  logic [135:0] c_bytes,      // S0
  output logic         d_valid,      // D stage
  output logic         d_lo,         // certainly accepted by the approx_exp test
  output logic         d_hi,         // certainly rejected by the approx_exp test
  output logic [62:0]  d_r,          // r (rounded sample magnitude)
  output logic [81:0]  d_v,          // sqr = limb1*2^48 + limb0 (82 bits)
  output logic [6:0]   d_x,          // CDT sample x
  output logic [47:0]  d_rej         // rand_rej
);
  // ---------------- S1: CDT and partial products ----------------
  localparam logic [16*64-1:0] CDT = {
    16'd65534,16'd65533,16'd65531,16'd65529,16'd65527,16'd65523,16'd65519,16'd65514,
    16'd65508,16'd65500,16'd65490,16'd65478,16'd65463,16'd65444,16'd65422,16'd65394,
    16'd65361,16'd65321,16'd65273,16'd65216,16'd65148,16'd65066,16'd64970,16'd64857,
    16'd64724,16'd64569,16'd64388,16'd64178,16'd63936,16'd63657,16'd63337,16'd62972,
    16'd62556,16'd62085,16'd61554,16'd60956,16'd60287,16'd59541,16'd58712,16'd57794,
    16'd56781,16'd55670,16'd54454,16'd53128,16'd51690,16'd50135,16'd48460,16'd46663,
    16'd44742,16'd42698,16'd40531,16'd38241,16'd35833,16'd33309,16'd30674,16'd27934,
    16'd25096,16'd22168,16'd19159,16'd16079,16'd12938,16'd9748,16'd6520,16'd3266};
  logic [15:0] g16;
  logic [47:0] yl0, rej0;
  logic [23:0] yh0;
  logic [6:0]  xc;
  logic [63:0] tc;      // tc[i] = CDT[i] < g16: thermometer code (CDT increasing)
  always_comb begin
    g16  = c_bytes[15:0];
    rej0 = c_bytes[63:16];
    yl0  = c_bytes[111:64];
    yh0  = c_bytes[135:112];
    for (int i = 0; i < 64; i++) tc[i] = CDT[16*i +: 16] < g16;
    // x = number of ones = position of the 1->0 edge (sample_gauss16)
    xc = tc[63] ? 7'd64 : 7'd0;
    for (int i = 1; i < 64; i++) if (tc[i-1] & ~tc[i]) xc = xc | 7'(i);
  end
  logic        v1;
  logic [6:0]  x1;
  logic [63:0] p_ll1;   // al^2
  logic [47:0] p_lh1;   // al*ah
  logic [31:0] p_hh1;   // ah^2
  logic [71:0] p_hl1;   // h*L
  logic [47:0] p_h21;   // h^2
  logic [47:0] yl1, rej1;
  logic [23:0] yh1;
  logic [12:0] p_xx1;   // x^2 (x <= 64)
  always_ff @(posedge clk) begin
    x1    <= xc;
    p_xx1 <= 13'(xc) * 13'(xc);
    p_ll1 <= yl0[31:0] * yl0[31:0];
    p_lh1 <= yl0[31:0] * yl0[47:32];
    p_hh1 <= yl0[47:32] * yl0[47:32];
    p_hl1 <= yh0 * yl0;
    p_h21 <= yh0 * yh0;
    yl1   <= yl0;
    yh1   <= yh0;
    rej1  <= rej0;
  end
  // ---------------- S2: sqr = floor((y^2 - c*2^64) / 2^76) (sq48 dropped carry c) --------
  // y = H*2^48 + L, H = x*2^24 + h. With al = L[31:0], ah = L[47:32]:
  // y^2 - c*2^64 = low64 + (alah[63:31] + ah^2) 2^64 + (hL + xL 2^24) 2^49 + (h^2 + 2xh 2^24 + x^2 2^48) 2^96
  // low64 = (al^2 + (alah[30:0] << 33)) mod 2^64 (fixpoint_square / sq48 quirk).
  logic [63:0]  low64;
  logic [108:0] sum2;   // (y^2 - c*2^64) bits [157:49]; bits below 49 come from low64 alone
  logic [62:0]  r2c;
  logic [63:0]  vr;
  always_comb begin
    low64 = p_ll1 + {p_lh1[30:0], 33'd0};
    vr    = {x1, yh1, yl1[47:15]};
    r2c   = 63'((65'(vr) + 65'd1) >> 1);
  end
  // operands of sum2 (bit 0 = weight 2^49): x*L*2^73 and x*h*2^121 as 7 partial-product rows each
  logic [22*109-1:0] ops2;
  always_comb begin
    ops2[0*109 +: 109] = 109'(low64[63:49]);
    ops2[1*109 +: 109] = 109'(p_lh1[47:31]) << 15;
    ops2[2*109 +: 109] = 109'(p_hh1) << 15;
    ops2[3*109 +: 109] = 109'(p_hl1);
    ops2[4*109 +: 109] = 109'(p_h21) << 47;
    ops2[5*109 +: 109] = 109'(p_xx1) << 95;
    for (int i = 0; i < 7; i++) begin
      ops2[(6+i)*109 +: 109]  = x1[i] ? (109'(yl1) << (24 + i)) : '0;
      ops2[(13+i)*109 +: 109] = x1[i] ? (109'(yh1) << (72 + i)) : '0;
    end
    ops2[20*109 +: 109] = '0;
    ops2[21*109 +: 109] = '0;
  end
  samp_sum #(.NI(20), .W(109)) u_sq (.in(ops2[20*109-1:0]), .sum(sum2));
  logic        v2;
  logic [81:0] V2;
  logic [62:0] r2;
  logic [6:0]  x2;
  logic [47:0] rej2;
  logic [7:0]  xq2;
  always_ff @(posedge clk) begin
    xq2  <= p_xx1[7:0];
    V2   <= sum2[108:27];
    r2   <= r2c;
    x2   <= x1;
    rej2 <= rej1;
  end
  // ---------------- H1: exp_in, Horner steps 0..2 (offset form) ----------
  // exp_in = ((V[75:28] - x^2 << 40) mod 2^48 + 1) >> 1  (<= 2^46 + 2^39)
  logic [47:0] dd;
  logic [46:0] e1;
  logic        d1;
  logic [4:0]  X1;  logic [6:0]  X2;
  logic [7:0]  t2;  logic [1:0]  d2;
  logic [12:0] t3;  logic [4:0]  d3;
  logic [18:0] c3;  logic [25:0] c4;
  always_comb begin
    dd  = {V2[75:68] - xq2, V2[67:28]};
    e1  = 47'((49'(dd) + 49'd1) >> 1);
    X1  = e1[46:42];  X2 = e1[46:40];
    // step 0: z1 = e[46] ? 10 : 11 ; d1 = z1 - 10
    d1  = ~e1[46];
    // step 1: d2 = (z1*X1 + 48) >> 6, z1 = 10 + d1               (sum < 2^8)
    t2  = 8'(X1) * 8'd10 + (d1 ? 8'(X1) : 8'd0) + 8'd48;
    d2  = t2[7:6];
    // step 2: d3 = (z2*X2 + 4436) >> 8, z2 = -69 + d2             (sum in [0, 2^13))
    t3  = 13'd4436 - 13'(X2) * 13'd69 + 13'(d2) * 13'(X2);
    d3  = t3[12:8];
    // constant parts of steps 3, 4 (depend on e only)
    c3  = 19'(e1[46:36]) * 19'd324 + 19'd683;
    c4  = 26'd10608639 - 26'(e1[46:34]) * 26'd2731;
  end
  logic        v3;
  logic [4:0]  hd3;
  logic [18:0] hc3;
  logic [25:0] hc4;
  logic [17:0] hx3;     // e[46:29]
  logic [81:0] V3;
  logic [62:0] r3;
  logic [6:0]  x3;
  logic [47:0] rej3;
  always_ff @(posedge clk) begin
    hd3  <= d3;  hc3 <= c3;  hc4 <= c4;
    hx3  <= e1[46:29];
    V3   <= V2;  r3 <= r2;  x3 <= x2;  rej3 <= rej2;
  end
  // ---------------- H2: steps 3, 4 ----------------
  // step 3: d4 = (z3*X3 + 683) >> 11,      z3 = 324 + d3,   X3 = e[46:36]  (sum in [0, 2^19))
  // step 4: d5 = (z4*X4 + 10608639) >> 13, z4 = -2731 + d4, X4 = e[46:34]  (sum in [0, 2^24))
  logic [10:0] x3w;  logic [12:0] x4w;
  logic [18:0] t4;  logic [7:0]  d4;
  logic [25:0] t5;  logic [10:0] d5;
  logic [27:0] c5;
  always_comb begin
    x3w = hx3[17:7];
    x4w = hx3[17:5];
    d4  = t4[18:11];
    d5  = t5[23:13];
    c5  = 28'(hx3[17:3]) * 28'd15089;
  end
  samp_mac #(.WD(5), .WX(11), .W(19)) u_s3 (.d(hd3), .x(x3w), .c(hc3), .t(t4));
  samp_mac #(.WD(8), .WX(13), .W(26)) u_s4 (.d(d4),  .x(x4w), .c(hc4), .t(t5));
  logic        v4;
  logic [10:0] hd5;
  logic [27:0] hc5;
  logic [17:0] hx4;
  logic [81:0] V4;
  logic [62:0] r4;
  logic [6:0]  x4;
  logic [47:0] rej4;
  always_ff @(posedge clk) begin
    hd5 <= d5;  hc5 <= c5;  hx4 <= hx3;
    V4  <= V3;  r4 <= r3;  x4 <= x3;  rej4 <= rej3;
  end
  // ---------------- H3: step 5, window constants ----------------
  // step 5: d6 = (z5*X5) >> 14, z5 = 15089 + d5, X5 = e[46:32]           (sum in [0, 2^28))
  // l7 = z6*X6*2^12 + C7, z6 = -131072 + d6, X6 = e[46:29]:
  // lo: rej_even <  l7 - E  <=>  ((rej_even - (C7-E)) >>> 12) + X6*2^17 <  d6*X6
  // hi: rej_even >= l7 + E  <=>  ((rej_even - (C7+E)) >>> 12) + X6*2^17 >= d6*X6
  localparam logic signed [49:0] C7ME = 50'sd281471941768879;
  localparam logic signed [49:0] C7PE = 50'sd281478011652425;
  logic [14:0] x5w;
  logic [27:0] t6;  logic [13:0] d6;
  logic signed [49:0] rem, rep;
  logic signed [38:0] ql, qh;
  samp_mac #(.WD(11), .WX(15), .W(28)) u_s5 (.d(hd5), .x(x5w), .c(hc5), .t(t6));
  always_comb begin
    x5w = hx4[17:3];
    d6  = t6[27:14];
    rem = $signed({2'b0, rej4[47:1], 1'b0}) - C7ME;
    rep = $signed({2'b0, rej4[47:1], 1'b0}) - C7PE;
    ql  = 39'(rem >>> 12) + $signed({4'd0, hx4, 17'd0});
    qh  = 39'(rep >>> 12) + $signed({4'd0, hx4, 17'd0});
  end
  logic        v5;
  logic [13:0] hd6;
  logic [17:0] hx5;
  logic signed [38:0] ql5, qh5;
  logic [81:0] V5;
  logic [62:0] r5;
  logic [6:0]  x5;
  logic [47:0] rej5;
  always_ff @(posedge clk) begin
    hd6 <= d6;  hx5 <= hx4;  ql5 <= ql;  qh5 <= qh;
    V5  <= V4;  r5 <= r4;  x5 <= x4;  rej5 <= rej4;
  end
  // ---------------- H4: step 6 and the decision window ----------------
  logic [31:0] pm6;
  logic signed [38:0] pm;
  samp_mac #(.WD(14), .WX(18), .W(32)) u_s6 (.d(hd6), .x(hx5), .c(32'd0), .t(pm6));
  always_comb pm = $signed({7'd0, pm6});
  always_ff @(posedge clk) begin
    d_lo <= ql5 < pm;  d_hi <= qh5 >= pm;
    d_v  <= V5;   d_r  <= r5;  d_x <= x5;  d_rej <= rej5;
  end
  // ---------------- valid bits ----------------
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) {v1, v2, v3, v4, v5, d_valid} <= '0;
    else if (flush) {v1, v2, v3, v4, v5, d_valid} <= '0;
    else {v1, v2, v3, v4, v5, d_valid} <= {c_valid, v1, v2, v3, v4, v5};
  end
endmodule
