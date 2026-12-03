`timescale 1ns/1ps
// Fixed-point multiplier of the sampler unit: (a * b) >> sh with round-to-nearest-even, low 64 bits.
//   sgn = 1: sign-magnitude product of two's-complement operands (fpr_mul / fpr_q62_mul of the reference)
//   sgn = 0: unsigned operands
//   sh: 0 -> 24, 1 -> 43, 2 -> 62, 3 -> 63
// Three register stages: operand magnitudes, product, rounded result.
module yy_fxmul (
    input  wire        clk,
    input  wire [63:0] a,
    input  wire [63:0] b,
    input  wire        sgn,
    input  wire [1:0]  sh,
    output reg  [63:0] p,
    output wire [127:0] pr,      // product of the magnitudes, two cycles after the operands
    output wire        pr_neg    // its sign (sgn = 1)
);
  reg  [63:0]  am_q, bm_q;
  reg          neg_q, neg2_q;
  reg  [1:0]   sh_q, sh2_q;
  reg  [127:0] pr_q;
  always @(posedge clk) begin
    am_q  <= (sgn & a[63]) ? (~a + 64'd1) : a;
    bm_q  <= (sgn & b[63]) ? (~b + 64'd1) : b;
    neg_q <= sgn & (a[63] ^ b[63]);
    sh_q  <= sh;
    pr_q  <= am_q * bm_q;
    neg2_q <= neg_q;
    sh2_q <= sh_q;
  end
  assign pr = pr_q;
  assign pr_neg = neg2_q;
  reg [63:0] z;
  reg        guard, sticky;
  always @* begin
    case (sh2_q)
      2'd0: begin z = pr_q[87:24];  guard = pr_q[23]; sticky = |pr_q[22:0]; end
      2'd1: begin z = pr_q[106:43]; guard = pr_q[42]; sticky = |pr_q[41:0]; end
      2'd2: begin z = pr_q[125:62]; guard = pr_q[61]; sticky = |pr_q[60:0]; end
      default: begin z = pr_q[126:63]; guard = pr_q[62]; sticky = |pr_q[61:0]; end
    endcase
  end
  wire [63:0] zr = z + {63'd0, guard & (sticky | z[0])};
  always @(posedge clk) p <= neg2_q ? (~zr + 64'd1) : zr;
endmodule

// Per-coefficient fixed-point chain of the ring sampler (ring_samp of the reference):
//   center = fpr_mul(num, q_scaled_inv) + add                                       (step 1)
//   theta  = clamp01(1 + (cos(center) - 1) * theta_den), cos by the degree-12 polynomial in center^2   (steps 2..9)
//   acc    = q62_mul(acc, theta)                                                     (step 10)
// Four shared multipliers carry two steps each (first steps on even cycles, second steps three cycles
// later), so one coefficient is accepted every second cycle. The center leaves after step 1.
// Multipliers 0 and 1 are also reachable through the external op ports while the chain is idle.
module yy_stheta (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [1:0]  set,
    input  wire        clr,          // start of an op: acc = 1, phase reset (chain must be empty)
    // coefficient input (accepted when in_rdy)
    input  wire        in_vld,
    output wire        in_rdy,
    input  wire        hold,         // do not accept coefficients (multiplier 0 is wanted elsewhere)
    input  wire [63:0] in_num,
    input  wire [63:0] in_add,
    // center output (three cycles after acceptance)
    output wire        c_vld,
    output wire [63:0] c_center,
    // accumulated product
    output wire        idle,         // no coefficient in the chain
    output wire [63:0] acc,
    // external ops on multipliers 0 and 1 (results three cycles later on x0_p / x1_p)
    input  wire        x0_vld,
    input  wire [63:0] x0_a,
    input  wire [63:0] x0_b,
    input  wire        x0_sgn,
    input  wire [1:0]  x0_sh,
    output wire [63:0] x0_p,
    input  wire        x1_vld,
    input  wire [63:0] x1_a,
    input  wire [63:0] x1_b,
    input  wire        x1_sgn,
    output wire [63:0] x1_p,
    // raw 128-bit products of multipliers 0 and 1 (two cycles after the operands) for the dot product
    output wire [127:0] x0_pr,
    output wire        x0_neg,
    output wire [127:0] x1_pr,
    output wire        x1_neg
);
`include "yy_stab.svh"
  localparam [63:0] Q62 = 64'h4000000000000000;
  reg phase;                               // 0: a first step may enter
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) phase <= 1'b0;
    else phase <= clr ? 1'b0 : ~phase;
  end
  assign in_rdy = ~phase & ~hold;
  wire acc_in = in_vld & in_rdy;

  // valid pipeline: v[k] = a coefficient was accepted k cycles ago (steps start at k = 0, 3, 6, ... 27)
  reg [29:1] v;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) v <= 29'd0;
    else v <= clr ? 29'd0 : {v[28:1], acc_in};
  end
  assign idle = ~(|v);

  // x = center^2 travels with the coefficient from step 3 (cycle 6) to step 8 (cycle 21)
  reg [63:0] add_q [1:3];
  wire [63:0] m0_p, m1_p, m2_p, m3_p;
  reg  [63:0] x_q [7:21];
  integer k;
  always @(posedge clk) begin
    add_q[1] <= in_add; add_q[2] <= add_q[1]; add_q[3] <= add_q[2];
    x_q[7] <= m0_p;
    for (k = 8; k <= 21; k = k + 1) x_q[k] <= x_q[k-1];
  end
  wire [63:0] center = m0_p + add_q[3];              // valid at cycle 3
  assign c_vld = v[3];
  assign c_center = center;

  // multiplier 0: step 1 at cycle 0 (num * q_scaled_inv, signed, >> 43), step 2 at cycle 3 (center^2, unsigned, >> 24)
  wire        m0_s2 = v[3];
  wire [63:0] m0_a = m0_s2 ? center : (acc_in ? in_num : x0_a);
  wire [63:0] m0_b = m0_s2 ? center : (acc_in ? ST_QSINV : x0_b);
  wire        m0_sgn = m0_s2 ? 1'b0 : (acc_in ? 1'b1 : x0_sgn);
  wire [1:0]  m0_sh = m0_s2 ? 2'd0 : (acc_in ? 2'd1 : x0_sh);
  yy_fxmul u_m0 (.clk(clk), .a(m0_a), .b(m0_b), .sgn(m0_sgn), .sh(m0_sh), .p(m0_p), .pr(x0_pr), .pr_neg(x0_neg));
  assign x0_p = m0_p;
  // multiplier 1: step 3 at cycle 6 (x * C6), step 4 at cycle 9 (x * y5); y = C[u-1] + product
  wire [63:0] y5 = st_cosc(3'd5) + m1_p;             // valid at cycle 9
  wire [63:0] y4 = st_cosc(3'd4) + m1_p;             // valid at cycle 12
  wire [63:0] m1_a = v[6] ? m0_p : (v[9] ? x_q[9] : x1_a);
  wire [63:0] m1_b = v[6] ? st_cosc(3'd6) : (v[9] ? y5 : x1_b);
  yy_fxmul u_m1 (.clk(clk), .a(m1_a), .b(m1_b), .sgn(v[6] | v[9] | x1_sgn), .sh((v[6] | v[9]) ? 2'd2 : 2'd1), .p(m1_p),
                 .pr(x1_pr), .pr_neg(x1_neg));
  assign x1_p = m1_p;
  // multiplier 2: step 5 at cycle 12 (x * y4), step 6 at cycle 15 (x * y3)
  wire [63:0] y3 = st_cosc(3'd3) + m2_p;             // valid at cycle 15
  wire [63:0] y2 = st_cosc(3'd2) + m2_p;             // valid at cycle 18
  yy_fxmul u_m2 (.clk(clk), .a(v[12] ? x_q[12] : x_q[15]), .b(v[12] ? y4 : y3), .sgn(1'b1), .sh(2'd2), .p(m2_p), .pr(), .pr_neg());
  // multiplier 3: step 7 at cycle 18 (x * y2), step 8 at cycle 21 (x * y1)
  wire [63:0] y1 = st_cosc(3'd1) + m3_p;             // valid at cycle 21
  yy_fxmul u_m3 (.clk(clk), .a(v[18] ? x_q[18] : x_q[21]), .b(v[18] ? y2 : y1), .sgn(1'b1), .sh(2'd2), .p(m3_p), .pr(), .pr_neg());
  // step 9 at cycle 24: (cos - 1) * theta_den; cos - 1 is the product of step 8 because C0 = 1
  wire [63:0] m5_p;
  yy_fxmul u_m5 (.clk(clk), .a(m3_p), .b(ST_THETADEN), .sgn(1'b1), .sh(2'd2), .p(m5_p), .pr(), .pr_neg());
  wire [63:0] dsum = Q62 + m5_p;                      // valid at cycle 27
  wire [63:0] theta = (dsum[63] | (dsum == 64'd0)) ? 64'd0 : ((dsum > Q62) ? Q62 : dsum);
  // step 10: acc = RNE(acc * theta >> 62); operands are in [0, 2^62]. Product at cycle 28, acc at cycle 29.
  reg [125:0] ap_q;
  reg [62:0]  acc_q;
  wire [63:0] az = {1'b0, ap_q[125:62]} + {63'd0, ap_q[61] & ((|ap_q[60:0]) | ap_q[62])};
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) acc_q <= 63'h4000000000000000;
    else if (clr) acc_q <= 63'h4000000000000000;
    else if (v[28]) acc_q <= az[62:0];
  end
  always @(posedge clk) if (v[27]) ap_q <= acc_q * theta[62:0];
  assign acc = {1'b0, acc_q};
endmodule

// Scalar sequencer of the sampler unit, on the shared multiplier 0 (three-cycle ops):
//   exact acceptance threshold of a centered trial (berexp of the reference) followed by the byte-wise
//   comparison; the zero-centered sampler's exact threshold comes from its table;
//   D1:  accept with probability delta' * delta'';
//   D2:  accept with probability expm(weight * inv_2sigma^2) * weak_inv_C.
// Draws read 64 random bits with the reference's block rule (skip the tail when fewer than ten bytes
// are left in the block).
module yy_sscal (
    input  wire         clk,
    input  wire         rst_n,
    input  wire [1:0]   set,
    // exact threshold of the trial held by the caller
    input  wire         go_thr,
    input  wire         thr_zero,
    input  wire         thr_small,
    input  wire [42:0]  thr_r,
    input  wire [5:0]   thr_z0,
    input  wire         thr_bit,
    input  wire [7:0]   thr_b0,
    input  wire         thr_ack,
    output reg          thr_done,      // level until thr_ack
    output reg          thr_acc,
    output reg  [3:0]   thr_nb,        // acceptance bytes consumed (the first one included)
    // draws
    input  wire         go_d1,
    input  wire [63:0]  acc_a,
    input  wire [63:0]  acc_b,
    input  wire         go_d2,
    input  wire [63:0]  weight,
    output reg          draw_done,     // pulse
    output reg          draw_flag,
    // multiplier 0
    output wire         m0_hold,
    output reg          m_vld,
    output reg  [63:0]  m_a,
    output reg  [63:0]  m_b,
    output reg          m_sgn,
    output reg  [1:0]   m_sh,
    input  wire [63:0]  m_p,
    // random stream head
    input  wire [127:0] win,
    input  wire [6:0]   cnt,
    input  wire [9:0]   sptr,
    output reg  [4:0]   take
);
`include "yy_stab.svh"
  localparam [4:0] S_IDLE = 5'd0, S_HOLD = 5'd1, S_T0 = 5'd2, S_T1 = 5'd3, S_T2 = 5'd4, S_T3 = 5'd5, S_EXP = 5'd6,
                   S_Z = 5'd7, S_BCMP = 5'd8, S_TDONE = 5'd9, S_D1 = 5'd10, S_D2A = 5'd11, S_D2B = 5'd12, S_D2C = 5'd13,
                   S_DRA = 5'd14, S_DRB = 5'd15, S_TZ = 5'd16;
  localparam [1:0] J_THR = 2'd0, J_D1 = 2'd1, J_D2 = 2'd2;
  reg  [4:0]  st;
  reg  [1:0]  job;
  reg  [2:0]  w;                       // phase of the running multiplier op / hold counter
  reg  [3:0]  u;                       // polynomial step
  reg  [63:0] ra, rx, ry, rz;          // work registers
  reg  [6:0]  rs;
  reg  [63:0] thr;                     // draw threshold
  assign m0_hold = (st != S_IDLE);
  wire [63:0] kk = thr_small ? ST_K_SMALL : ST_K_LARGE;
  wire [43:0] tb = thr_bit ? (44'h80000000000 - {1'b0, thr_r}) : {1'b0, thr_r};
  wire [63:0] dd = {15'd0, thr_z0, 43'd0} + {20'd0, tb};
  wire [11:0] z0sq = thr_z0 * thr_z0;
  function automatic [63:0] toq63(input [63:0] v);
    begin toq63 = (v[63] | (v == 64'd0)) ? 64'd0 : ((|v[62:43]) ? 64'h8000000000000000 : {v[43:0], 20'd0}); end
  endfunction
  wire [56:0] sln = rs * ST_LN2C;
  wire [63:0] r2 = rx - {14'd0, sln[56:7]};
  wire [63:0] ysh = {ry[62:0], 1'b0} - 64'd1;
  wire [5:0]  sw = rs[6] ? 6'd63 : rs[5:0];
  // byte-wise comparison of the stream against the threshold rz: first byte b0, then the stream head
  wire [63:0] cb = {thr_b0, win[7:0], win[15:8], win[23:16], win[31:24], win[39:32], win[47:40], win[55:48]};
  reg  [3:0]  c_nb;
  reg         c_acc;
  integer i;
  reg found;
  always @* begin
    c_nb = 4'd8; c_acc = 1'b0; found = 1'b0;
    for (i = 7; i >= 0; i = i - 1)
      if (!found && cb[8*i +: 8] != rz[8*i +: 8]) begin
        found = 1'b1; c_nb = 4'd8 - i[3:0]; c_acc = (cb[8*i +: 8] < rz[8*i +: 8]);
      end
  end
  wire [63:0] prob_thr = (m_p[63] | (m_p == 64'd0)) ? 64'd0 : ((m_p >= 64'h4000000000000000) ? 64'h4000000000000000 : m_p);
  wire [63:0] u64 = win[63:0];
  wire        skip = (sptr >= 10'd1015);
  wire [4:0]  skip_n = 5'd16 - {1'b0, sptr[3:0]};

  always @* begin
    m_vld = 1'b0; m_a = 64'd0; m_b = 64'd0; m_sgn = 1'b0; m_sh = 2'd1; take = 5'd0;
    if (w == 3'd0) begin
      case (st)
        S_T0:  begin m_vld = 1'b1; m_a = dd; m_b = dd; end
        S_T1:  begin m_vld = 1'b1; m_a = ra - {9'd0, z0sq, 43'd0}; m_b = kk; end
        S_T2:  begin m_vld = 1'b1; m_a = rx; m_b = ST_INVLOG2; end
        S_EXP: begin m_vld = 1'b1; m_a = rz; m_b = ry; m_sh = 2'd3; end
        S_D1:  begin m_vld = 1'b1; m_a = acc_a; m_b = acc_b; m_sgn = 1'b1; m_sh = 2'd2; end
        S_D2A: begin m_vld = 1'b1; m_a = weight; m_b = ST_KSIG; m_sgn = 1'b1; end
        S_D2C: begin m_vld = 1'b1; m_a = {1'b0, ry[63:1]} + {63'd0, ry[0]}; m_b = ST_WEAKC; m_sgn = 1'b1; m_sh = 2'd2; end
        default: ;
      endcase
    end
    if (st == S_DRA && skip && ({2'd0, skip_n} <= cnt)) take = skip_n;
    if (st == S_DRB && cnt >= 7'd8) take = 5'd8;
  end

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st <= S_IDLE; job <= J_THR; w <= 3'd0; u <= 4'd0; thr_done <= 1'b0; thr_acc <= 1'b0; thr_nb <= 4'd0;
      draw_done <= 1'b0; draw_flag <= 1'b0;
    end else begin
      draw_done <= 1'b0;
      if (thr_ack) thr_done <= 1'b0;
      case (st)
        S_IDLE: begin
          w <= 3'd0;
          if (go_thr) begin job <= J_THR; st <= thr_zero ? S_Z : S_HOLD; end
          else if (go_d1) begin job <= J_D1; st <= S_HOLD; end
          else if (go_d2) begin job <= J_D2; st <= S_HOLD; end
        end
        S_HOLD: begin               // let the chain's ops on multiplier 0 drain
          w <= w + 3'd1;
          if (w == 3'd4) begin w <= 3'd0; st <= (job == J_THR) ? S_T0 : (job == J_D1) ? S_D1 : S_D2A; end
        end
        S_Z, S_TZ: st <= S_BCMP;
        S_T0, S_T1, S_T2, S_EXP, S_D1, S_D2A, S_D2C: begin
          w <= (w == 3'd3) ? 3'd0 : (w + 3'd1);
          if (w == 3'd3) begin
            case (st)
              S_T0: st <= S_T1;
              S_T1: st <= S_T2;
              S_T2: st <= S_T3;
              S_EXP: begin
                if (u == 4'd12) st <= (job == J_THR) ? S_TZ : S_D2C;
                u <= u + 4'd1;
              end
              S_D2A: st <= S_D2B;
              default: st <= S_DRA;      // S_D1, S_D2C: probability ready
            endcase
          end
        end
        S_T3, S_D2B: begin u <= 4'd1; st <= S_EXP; end
        S_BCMP: if (cnt >= 7'd7) begin thr_done <= 1'b1; thr_acc <= c_acc; thr_nb <= c_nb; st <= S_TDONE; end
        S_TDONE: if (thr_ack) st <= S_IDLE;
        S_DRA: if (!skip || ({2'd0, skip_n} <= cnt)) st <= S_DRB;
        S_DRB: if (cnt >= 7'd8) begin draw_done <= 1'b1; draw_flag <= ({2'd0, u64[63:2]} < thr); st <= S_IDLE; end
        default: st <= S_IDLE;
      endcase
    end
  end
  always @(posedge clk) begin
    if (w == 3'd3) begin
      case (st)
        S_T0: ra <= m_p;
        S_T1: rx <= m_p;                                   // x'
        S_T2: rs <= (|m_p[63:50]) ? 7'd127 : m_p[49:43];    // s = trunc(x' / ln 2)
        S_EXP: ry <= st_expc(u) - m_p;
        S_D1: thr <= prob_thr;
        S_D2A: rx <= m_p >> ST_EXTRA;
        S_D2C: thr <= prob_thr;
        default: ;
      endcase
    end
    if (st == S_T3) begin rz <= toq63(r2); ry <= st_expc(4'd0); end
    if (st == S_D2B) begin rz <= toq63(rx); ry <= st_expc(4'd0); end
    if (st == S_Z) rz <= st_lzb(set, thr_z0);
    if (st == S_TZ) rz <= ysh >> sw;                       // ((expm << 1) - 1) >> min(s, 63)
  end
endmodule
