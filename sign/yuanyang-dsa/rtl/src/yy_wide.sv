`timescale 1ns/1ps
// Wide datapath of the vector unit: sixteen elements per beat, processed by 16/K element datapaths
// in K consecutive cycles (yy_wide); yy_wide_core is the datapath for NE elements per cycle.
//
// W op, per element:
//   X   = CRT(r1, r2) centered (src = 0) or center1(r1) (src = 1)
//   y   = scale ? RNE(X / 2^43) : X
//   out = [neg] (base + y), base = 0 | {ihi, ilo} (in_mode 1) | center1(ilo) << 11 (2) | -ilo (3)
//   outputs: out as low/high words, ENC1(out), ENC2(out)          (core latency 8 cycles)
module yy_wide_core #(parameter integer NE = 16) (
    input  wire         clk,
    input  wire         rst_n,
    input  wire [1:0]   set,
    input  wire         in_vld,
    input  wire         in_src,
    input  wire         in_scale,
    input  wire [1:0]   in_mode,
    input  wire         in_neg,
    input  wire [NE*32-1:0] in_r1,
    input  wire [NE*32-1:0] in_r2,
    input  wire [NE*32-1:0] in_ilo,
    input  wire [NE*32-1:0] in_ihi,
    output wire         out_vld,
    output wire [NE*32-1:0] out_lo,
    output wire [NE*32-1:0] out_hi,
    output wire [NE*32-1:0] out_e1,
    output wire [NE*32-1:0] out_e2
);
  localparam [30:0] Q1 = 31'd2147352577;
  // the parameter-set select is static during an operation; local copy
  reg [1:0] set_q;
  always @(posedge clk) set_q <= set;
  wire set2048 = (set_q == 2'd2);
  wire [30:0] q2    = set2048 ? 31'd2147389441 : 31'd2147473409;
  wire [30:0] q1inv = set2048 ? 31'd715854732  : 31'd2111093327;
  wire [61:0] mhalf = set2048 ? 62'd2305601124976969728 : 62'd2305691279427562496;
  wire [62:0] mfull = set2048 ? 63'd4611202249953939457 : 63'd4611382558855124993;

  // residue encoder: fold the 64-bit magnitude three times at 2^31, one conditional subtraction, negate
  function automatic [50:0] f1(input [63:0] mag, input [16:0] cf);
    begin f1 = {20'd0, mag[30:0]} + mag[63:31] * cf; end
  endfunction
  function automatic [37:0] f2(input [50:0] m1, input [16:0] cf);
    begin f2 = {7'd0, m1[30:0]} + m1[50:31] * cf; end
  endfunction
  function automatic [30:0] f3(input [37:0] m2, input [16:0] cf, input [30:0] q, input sgn);
    reg [31:0] m3; reg [32:0] d; reg [30:0] r;
    begin
      m3 = {1'b0, m2[30:0]} + m2[37:31] * cf;
      d = {1'b0, m3} - {2'd0, q};
      r = d[32] ? m3[30:0] : d[30:0];
      f3 = (sgn && r != 31'd0) ? (q - r) : r;
    end
  endfunction
  wire [16:0] cf1 = 17'd131071;
  wire [16:0] cf2 = (set_q == 2'd1) ? 17'd10239 : 17'd94207;

  // ------------------------------------------------------------------ control pipeline
  reg [8:1] vld_q;
  reg       src_q [1:5];
  reg       scale_q [1:5];
  reg [1:0] mode_q [1:5];
  reg       neg_q [1:5];
  integer s;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) vld_q <= 8'd0;
    else vld_q <= {vld_q[7:1], in_vld};
  end
  always @(posedge clk) begin
    src_q[1] <= in_src; scale_q[1] <= in_scale; mode_q[1] <= in_mode; neg_q[1] <= in_neg;
    for (s = 2; s <= 5; s = s + 1) begin
      src_q[s] <= src_q[s-1]; scale_q[s] <= scale_q[s-1]; mode_q[s] <= mode_q[s-1]; neg_q[s] <= neg_q[s-1];
    end
  end
  assign out_vld = vld_q[8];

  genvar i;
  generate
    for (i = 0; i < NE; i = i + 1) begin : g_el
      // stage 1: input registers
      reg [30:0] r1_1, r2_1;
      reg [31:0] lo_1, hi_1;
      always @(posedge clk) if (in_vld) begin
        r1_1 <= in_r1[32*i +: 31]; r2_1 <= in_r2[32*i +: 31]; lo_1 <= in_ilo[32*i +: 32]; hi_1 <= in_ihi[32*i +: 32];
      end
      // stages 2..4: t = (r2 - r1) * Q1^-1 mod Q2 (registered at stage 4)
      wire [31:0] dsub = {1'b0, r2_1} - {1'b0, r1_1};
      wire [30:0] diff = dsub[31] ? (dsub[30:0] + q2) : dsub[30:0];
      wire [30:0] t;
      yy_modmul #(.LANE(1)) u_mul (.clk(clk), .set2048(set2048), .a(diff), .b(q1inv), .p(t));
      reg [30:0] r1_2, r1_3, r1_4;
      reg [31:0] lo_2, lo_3, lo_4, lo_5, hi_2, hi_3, hi_4, hi_5;
      always @(posedge clk) begin
        r1_2 <= r1_1; r1_3 <= r1_2; r1_4 <= r1_3;
        lo_2 <= lo_1; lo_3 <= lo_2; lo_4 <= lo_3; lo_5 <= lo_4; hi_2 <= hi_1; hi_3 <= hi_2; hi_4 <= hi_3; hi_5 <= hi_4;
      end
      // stage 4 -> 5: x = r1 + Q1 * t, centered
      wire [61:0] q1t = {t, 31'd0} - {14'd0, t, 17'd0} + {31'd0, t};
      wire [62:0] xfull = {1'b0, q1t} + {32'd0, r1_4};
      wire        xneg = (xfull > {1'b0, mhalf});
      wire [62:0] xmag_crt = xneg ? (mfull - xfull) : xfull;
      wire        c1neg = (r1_4 > 31'd1073676288);
      wire [30:0] c1mag = c1neg ? (Q1 - r1_4) : r1_4;
      reg         xs_4;                 // sign and magnitude of X
      reg  [61:0] xm_4;
      always @(posedge clk) begin
        xs_4 <= src_q[4] ? c1neg : xneg;
        xm_4 <= src_q[4] ? {31'd0, c1mag} : xmag_crt[61:0];
      end
      // stage 5 -> 6: y, base, out
      wire [18:0] rq = xm_4[61:43];
      wire        rup = (xm_4[42:0] > 43'h40000000000) | ((xm_4[42:0] == 43'h40000000000) & rq[0]);
      wire [19:0] rmag = {1'b0, rq} + {19'd0, rup};
      wire [63:0] ymag = scale_q[5] ? {44'd0, rmag} : {2'd0, xm_4};
      wire [63:0] y = xs_4 ? (~ymag + 64'd1) : ymag;
      wire        lneg = (lo_5[30:0] > 31'd1073676288);
      wire [30:0] lmag = lneg ? (Q1 - lo_5[30:0]) : lo_5[30:0];
      wire [63:0] lc = lneg ? (~{33'd0, lmag} + 64'd1) : {33'd0, lmag};     // center1(ilo)
      reg  [63:0] base;
      always @* begin
        case (mode_q[5])
          2'd1: base = {hi_5, lo_5};
          2'd2: base = {lc[52:0], 11'd0};
          2'd3: base = ~{32'd0, lo_5} + 64'd1;
          default: base = 64'd0;
        endcase
      end
      wire [63:0] sum = base + y;
      reg  [63:0] out_5, out_6, out_7;
      always @(posedge clk) begin
        out_5 <= neg_q[5] ? (~sum + 64'd1) : sum;
        out_6 <= out_5; out_7 <= out_6;
      end
      // stages 7..8: residue encoders
      wire        osg = out_5[63];
      wire [63:0] omag = osg ? (~out_5 + 64'd1) : out_5;
      reg  [37:0] e1m_6, e2m_6;
      reg         osg_6;
      always @(posedge clk) begin
        e1m_6 <= f2(f1(omag, cf1), cf1);
        e2m_6 <= f2(f1(omag, cf2), cf2);
        osg_6 <= osg;
      end
      reg [30:0] e1_7, e2_7;
      always @(posedge clk) begin
        e1_7 <= f3(e1m_6, cf1, Q1, osg_6);
        e2_7 <= f3(e2m_6, cf2, q2, osg_6);
      end
      assign out_lo[32*i +: 32] = out_7[31:0];
      assign out_hi[32*i +: 32] = out_7[63:32];
      assign out_e1[32*i +: 32] = {1'b0, e1_7};
      assign out_e2[32*i +: 32] = {1'b0, e2_7};
    end
  endgenerate
endmodule

// Sixteen elements per beat on 16/K element datapaths. A beat (in_vld) is followed by at least K - 1
// idle cycles; its outputs appear together 8 cycles later for K = 1 and K + 8 cycles later otherwise.
// K is 1, 2 or 4.
module yy_wide #(parameter integer K = 2) (
    input  wire         clk,
    input  wire         rst_n,
    input  wire [1:0]   set,
    input  wire         in_vld,
    input  wire         in_src,
    input  wire         in_scale,
    input  wire [1:0]   in_mode,
    input  wire         in_neg,
    input  wire [511:0] in_r1,       // two words: {word 2n+1, word 2n}
    input  wire [511:0] in_r2,
    input  wire [511:0] in_ilo,
    input  wire [511:0] in_ihi,
    output wire         out_vld,
    output wire [511:0] out_lo,
    output wire [511:0] out_hi,
    output wire [511:0] out_e1,
    output wire [511:0] out_e2
);
  localparam integer NE = 16 / K;
  localparam integer GW = NE * 32;
  generate
    if (K == 1) begin : g_k1
      yy_wide_core #(.NE(16)) u_core (.clk(clk), .rst_n(rst_n), .set(set), .in_vld(in_vld),
        .in_src(in_src), .in_scale(in_scale), .in_mode(in_mode), .in_neg(in_neg),
        .in_r1(in_r1), .in_r2(in_r2), .in_ilo(in_ilo), .in_ihi(in_ihi),
        .out_vld(out_vld), .out_lo(out_lo), .out_hi(out_hi), .out_e1(out_e1), .out_e2(out_e2));
    end else begin : g_ser
      reg [511:0] h_r1, h_r2, h_ilo, h_ihi;
      reg         h_src, h_scale, h_neg;
      reg [1:0]   h_mode;
      reg         act;
      reg [1:0]   ph, oph;
      always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin act <= 1'b0; ph <= 2'd0; end
        else if (in_vld) begin act <= 1'b1; ph <= 2'd0; end
        else if (act) begin
          if (ph == K - 1) act <= 1'b0;
          ph <= ph + 2'd1;
        end
      end
      always @(posedge clk) if (in_vld) begin
        h_r1 <= in_r1; h_r2 <= in_r2; h_ilo <= in_ilo; h_ihi <= in_ihi;
        h_src <= in_src; h_scale <= in_scale;
        h_neg <= in_neg; h_mode <= in_mode;
      end
      wire          c_vld;
      wire [GW-1:0] c_lo, c_hi, c_e1, c_e2;
      yy_wide_core #(.NE(NE)) u_core (.clk(clk), .rst_n(rst_n), .set(set), .in_vld(act),
        .in_src(h_src),
        .in_scale(h_scale), .in_mode(h_mode), .in_neg(h_neg),
        .in_r1(h_r1[GW*ph +: GW]), .in_r2(h_r2[GW*ph +: GW]), .in_ilo(h_ilo[GW*ph +: GW]), .in_ihi(h_ihi[GW*ph +: GW]),
        .out_vld(c_vld), .out_lo(c_lo), .out_hi(c_hi), .out_e1(c_e1), .out_e2(c_e2));
      // the first K - 1 groups of a beat are kept; the last one completes the beat
      reg [511-GW:0] a_lo, a_hi, a_e1, a_e2;
      always @(posedge clk or negedge rst_n) begin
        if (!rst_n) oph <= 2'd0;
        else if (c_vld) oph <= (oph == K - 1) ? 2'd0 : (oph + 2'd1);
      end
      always @(posedge clk) if (c_vld && oph != K - 1) begin
        a_lo[GW*oph +: GW] <= c_lo; a_hi[GW*oph +: GW] <= c_hi; a_e1[GW*oph +: GW] <= c_e1; a_e2[GW*oph +: GW] <= c_e2;
      end
      assign out_vld = c_vld & (oph == K - 1);
      assign out_lo = {c_lo, a_lo}; assign out_hi = {c_hi, a_hi}; assign out_e1 = {c_e1, a_e1}; assign out_e2 = {c_e2, a_e2};
    end
  endgenerate
endmodule
