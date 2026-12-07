`timescale 1ns/1ps
// Fast BW/RBW message decoder, bit-exact with the reference msg_decode().
//
// Per block: t = centered(C2 - D) (RBW: (1-i)t, scale + 1), lattice = bddbwn(t),
// undo BW layers, delabel, message bits -> KEY words KW_M...
//
// BDD: breadth-first over one vector of N = 64 (bw32: 16) complex values.  A call
// at depth d works on all 2^d problems of size N>>d at once:
//   call(d) = call(d+1) on IN (Y), ZPHASE, call(d+1) on Z (scale+1), COMBINE.
// Depth DMAX (problem size 2 complex, n = 4) is a fused pipelined unit (F4).
// Each call returns per-problem squared errors e = |y - t|^2; the combine uses
//   dist(out1) = eY1 + eZ1/2, dist(out2) = eY2 + eZ2/2,
// so no distance passes are needed.  Errors (25 bits) travel in bits [120:96] of
// every 128-bit vector word; bits [95:0] hold two complex values (24-bit re, im).
//
// Vector storage: CT scratch, 4 bank groups of 4 banks, one 8-complex block per
// address (word k of a block in bank k of the group); slot s of a group spans
// addresses base + 8s .. base + 8s + 7.
//   G0 banks 2-5 (base 192): X_0, X_2, X_4, Z_{DMAX-1} (slot 3)
//   G1 banks 6-9 (base 192): T (slot 0), W_2, W_4, Z_d (slot 4+d)
//   G2 banks 10-13 (base 192): W_1, W_3, W_5, Z_d (slot 4+d)
//   G3 banks 14,15,0,1 (base 214): X_1, X_3, X_5
// X_d / W_d = result of the Y / Z child at depth d.  A phase reads at most two
// vectors and writes one, always in three different groups.
module scl_bwd #(
    parameter int F4P = 1      // F4 problems (n=4) per cycle: 1 or 2
) (
    input  wire          clk,
    input  wire          rst_n,
    input  wire          start,
    input  wire [2:0]    lvl,
    output wire          busy,
    output reg           k_en,
    output reg           k_we,
    output reg  [11:0]   k_addr,
    output reg  [127:0]  k_wdata,
    input  wire [127:0]  k_rdata,
    output reg  [15:0]   c_en,
    output reg  [15:0]   c_we,
    output reg  [127:0]  c_addr,
    output reg  [2047:0] c_wdata,
    input  wire [2047:0] c_rdata
);
  localparam [11:0] KW_D = scl_pkg::KW_D;
  localparam [11:0] KW_M = scl_pkg::KW_M;
  localparam [1:0] G0 = 2'd0, G1 = 2'd1, G2 = 2'd2, G3 = 2'd3;
  localparam [1:0] PT_F4 = 2'd0, PT_ZP = 2'd1, PT_CB = 2'd2, PT_UN = 2'd3;
  localparam [2:0] S_IDLE = 3'd0, S_LOAD = 3'd1, S_ISS = 3'd2, S_DRN = 3'd3, S_DEL = 3'd4, S_FLUSH = 3'd5;
  localparam [2:0] K_NONE = 3'd0, K_F4 = 3'd1, K_ZP = 3'd2, K_CB = 3'd3, K_PF = 3'd4, K_UN = 3'd5, K_DEL = 3'd6;

  // ---------------------------------------------------------------- helpers
  function automatic [3:0] bank_of(input [1:0] g, input [1:0] k);
    case (g)
      2'd0: bank_of = 4'd2 + {2'd0, k};
      2'd1: bank_of = 4'd6 + {2'd0, k};
      2'd2: bank_of = 4'd10 + {2'd0, k};
      default: bank_of = k[1] ? {3'b000, k[0]} : {3'b111, k[0]};
    endcase
  endfunction
  function automatic [1:0] grp_of(input [3:0] b);
    if (b >= 4'd2 && b <= 4'd5) grp_of = G0;
    else if (b >= 4'd6 && b <= 4'd9) grp_of = G1;
    else if (b >= 4'd10 && b <= 4'd13) grp_of = G2;
    else grp_of = G3;
  endfunction
  function automatic [1:0] lane_of(input [3:0] b);
    if (b >= 4'd2 && b <= 4'd13) lane_of = b[1:0] - 2'd2;
    else lane_of = {~b[3], b[0]};
  endfunction
  function automatic [7:0] gaddr(input [1:0] g, input [5:0] off);
    gaddr = ((g == G3) ? 8'd214 : 8'd192) + {2'd0, off};
  endfunction
  function automatic [1:0] xgrp(input [2:0] d); xgrp = d[0] ? G3 : G0; endfunction
  function automatic [1:0] wgrp(input [2:0] d); wgrp = d[0] ? G2 : G1; endfunction
  // complex j (0..7) of a 4-word block
  function automatic [47:0] lane(input [511:0] w, input [2:0] j);
    lane = w[128 * j[2:1] + 48 * j[0] +: 48];
  endfunction
  function automatic [24:0] errf(input [511:0] w, input [1:0] k);
    errf = w[128 * k + 96 +: 25];
  endfunction
  // decision: {use1, err}; use1 = 2eY1+eZ1 < 2eY2+eZ2, err = min/2
  function automatic [25:0] decide(input [24:0] ey1, input [24:0] ey2, input [24:0] ez1, input [24:0] ez2);
    reg [26:0] d1, d2; reg [27:0] df; reg u; begin
      d1 = {1'b0, ey1, 1'b0} + {2'd0, ez1};
      d2 = {1'b0, ey2, 1'b0} + {2'd0, ez2};
      df = {2'd0, ey1, 1'b0} + {3'd0, ez1} - {2'd0, ey2, 1'b0} - {3'd0, ez2};
      u = df[27];
      decide = {u, u ? d1[25:1] : d2[25:1]};
    end
  endfunction
  function automatic [25:0] sq14(input [13:0] r);
    reg signed [27:0] p; begin p = $signed(r) * $signed(r); sq14 = p[25:0]; end
  endfunction
  function automatic [3:0] popc6(input [5:0] v);
    popc6 = {3'd0, v[0]} + {3'd0, v[1]} + {3'd0, v[2]} + {3'd0, v[3]} + {3'd0, v[4]} + {3'd0, v[5]};
  endfunction

  // ---------------------------------------------------------------- level
  reg  [2:0] lv;
  reg  [1:0] blk;
  wire       bw32 = (lv == 3'd0);
  wire       rbw  = (lv == 3'd2) || (lv == 3'd4);
  wire [2:0] tau  = rbw ? 3'd4 : 3'd3;
  wire [4:0] nbar = (lv == 3'd0) ? 5'd8 : (lv == 3'd1 || lv == 3'd2) ? 5'd11 : 5'd16;
  wire [1:0] subm = (lv == 3'd1 || lv == 3'd2) ? 2'd1 : 2'd2;
  wire [2:0] dmax = bw32 ? 3'd3 : 3'd5;
  wire [3:0] nb   = bw32 ? 4'd2 : 4'd8;      // blocks per vector
  wire [6:0] ncx  = bw32 ? 7'd16 : 7'd64;    // complex per vector
  wire [1:0] lnb  = bw32 ? 2'd1 : 2'd3;      // log2(nb)

  // ---------------------------------------------------------------- state
  reg  [2:0] st;
  assign busy = (st != S_IDLE);
  // recursion stack
  reg  [4:0] zside;                 // depth d is running its Z child
  reg  [1:0] igs [0:5];             // IN vector of depth d: group, slot
  reg  [2:0] iss [0:5];
  // pass descriptor
  reg  [1:0] pt;
  reg  [2:0] pdep;
  reg  [1:0] ga, gb, wg, wg2;
  reg  [2:0] sa, sb, sw;
  reg        w2en;
  reg  [2:0] qx, qb;                // in-block lane xor / block xor
  reg  [3:0] sc;                    // F4 scale
  reg  [2:0] npf, np;
  reg  [1:0] bpl;
  reg  [5:0] ilen;
  reg  [2:0] ul;
  reg  [5:0] ic;
  reg  [2:0] dc;
  reg        pu [0:3];
  reg [24:0] pe [0:3];

  // ---------------------------------------------------------------- loader regs
  reg  [6:0] lg;                    // coefficient index within block
  reg  [4:0] lp, lk;
  reg [127:0] dd0, dd1; reg [11:0] da0, da1; reg dv0, dv1; reg dpend; reg [11:0] dpa;
  reg [127:0] cw0, cw1; reg c0v, c1v, cpend, ctgt; reg [4:0] cwa; reg [6:0] cpos;
  reg [23:0] lre;
  reg [47:0] lw0;
  reg        lq_v; reg [4:0] lq_w; reg [95:0] lq_d;   // registered T word write
  // delabel / message
  reg  [6:0] dj;
  reg [127:0] mbuf; reg [6:0] mcnt; reg [1:0] mwa;
  reg        mw_pend; reg [127:0] mw_data; reg [1:0] mw_addr;

  // ---------------------------------------------------------------- issue
  reg  [3:0] ra_en, rb_en;
  reg  [5:0] ra_off [0:3];
  reg  [5:0] rb_off [0:3];
  reg  [2:0] i_kind; reg [2:0] i_blk; reg [1:0] i_h; reg [1:0] i_P; reg i_tk; reg [5:0] i_j;
  integer k;
  always @(*) begin : issue
    reg [2:0] b; reg [1:0] P; reg h; reg tk; reg [4:0] bx;
    ra_en = 4'd0; rb_en = 4'd0;
    for (k = 0; k < 4; k = k + 1) begin ra_off[k] = 6'd0; rb_off[k] = 6'd0; end
    i_kind = K_NONE; i_blk = 3'd0; i_h = 2'd0; i_P = 2'd0; i_tk = 1'b0; i_j = 6'd0;
    b = 3'd0; P = 2'd0; h = 1'b0; tk = 1'b0; bx = 5'd0;
    if (st == S_ISS) begin
      case (pt)
        PT_F4: begin
          if (F4P == 2) begin
            b = ic[3:1]; i_h = {1'b0, ic[0]};
            ra_en = ic[0] ? 4'b1100 : 4'b0011;
          end else begin
            b = ic[4:2]; i_h = ic[1:0];
            ra_en = 4'd1 << ic[1:0];
          end
          for (k = 0; k < 4; k = k + 1) ra_off[k] = {sa, b};
          i_kind = K_F4; i_blk = b;
        end
        PT_ZP: begin
          b = ic[2:0];
          ra_en = 4'hf; rb_en = 4'hf;
          for (k = 0; k < 4; k = k + 1) begin ra_off[k] = {sa, b ^ qb}; rb_off[k] = {sb, b}; end
          i_kind = K_ZP; i_blk = b;
        end
        PT_CB: begin
          if (ic < {3'd0, npf}) begin
            if (ic < {3'd0, np}) begin
              P = ic[1:0];
              b = {1'b0, P} << bpl;
              ra_en = 4'b0011; rb_en = 4'b0011;
              ra_off[0] = {sa, b}; ra_off[1] = {sa, b + qb};
              rb_off[0] = {sb, b}; rb_off[1] = {sb, b + qb};
              i_kind = K_PF; i_P = P;
            end
          end else begin
            bx = ic[4:0] - {2'd0, npf}; b = bx[2:0];
            if (npf == 3'd0) begin
              ra_en = 4'hf; rb_en = 4'hf;
              for (k = 0; k < 4; k = k + 1) begin ra_off[k] = {sa, b}; rb_off[k] = {sb, b}; end
              i_kind = K_CB; i_blk = b;
            end else begin
              P = b[2:0] >> bpl;
              h = ((b & qb) != 3'd0);
              tk = pu[P] ? !h : h;
              ra_en = 4'hf; rb_en = tk ? 4'h0 : 4'hf;
              for (k = 0; k < 4; k = k + 1) begin
                ra_off[k] = {sa, tk ? b : (b ^ qb)}; rb_off[k] = {sb, b ^ qb};
              end
              i_kind = K_CB; i_blk = b; i_P = P; i_tk = tk;
            end
          end
        end
        default: begin   // PT_UN
          b = ic[2:0];
          ra_en = 4'hf; rb_en = 4'hf;
          for (k = 0; k < 4; k = k + 1) begin ra_off[k] = {sa, b}; rb_off[k] = {sb, b ^ qb}; end
          i_kind = K_UN; i_blk = b;
        end
      endcase
    end else if (st == S_DEL && dj < ncx) begin
      ra_en = 4'd1 << dj[2:1];
      ra_off[dj[2:1]] = {3'd0, dj[5:3]};
      i_kind = K_DEL; i_j = dj[5:0];
    end
  end

  // data-cycle metadata
  reg  [2:0] m1_kind; reg [2:0] m1_blk; reg [1:0] m1_h; reg [1:0] m1_P; reg m1_tk; reg [5:0] m1_j;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) m1_kind <= K_NONE;
    else m1_kind <= i_kind;
  end
  always @(posedge clk) begin
    m1_blk <= i_blk; m1_h <= i_h; m1_P <= i_P; m1_tk <= i_tk; m1_j <= i_j;
  end
  // read-data stage: the bank-selected CT read words and the issue metadata are registered once
  // more (m2) before the datapath uses them; drains are one cycle longer
  reg  [2:0] m2_kind; reg [2:0] m2_blk; reg [1:0] m2_h; reg [1:0] m2_P; reg m2_tk; reg [5:0] m2_j;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) m2_kind <= K_NONE;
    else m2_kind <= m1_kind;
  end
  always @(posedge clk) begin
    m2_blk <= m1_blk; m2_h <= m1_h; m2_P <= m1_P; m2_tk <= m1_tk; m2_j <= m1_j;
  end

  // read data of both ports (4 words each)
  reg [511:0] rdA_c, rdB_c;
  always @(*) begin
    for (k = 0; k < 4; k = k + 1) begin
      rdA_c[128 * k +: 128] = c_rdata[128 * bank_of(ga, k[1:0]) +: 128];
      rdB_c[128 * k +: 128] = c_rdata[128 * bank_of(gb, k[1:0]) +: 128];
    end
  end
  reg [511:0] rdA, rdB;
  always @(posedge clk) begin rdA <= rdA_c; rdB <= rdB_c; end

  // ---------------------------------------------------------------- ZP / CB / UN / PF stage
  // pass-descriptor terms of this stage, registered (the descriptor is set at least one cycle
  // before the pass's first data cycle and held through its last): per-lane one-hot sources
  // of the A/B operands, lane masks and phase flags
  reg [7:0] s_asel [0:7];
  reg [7:0] s_bsel [0:7];
  reg [7:0] s_jz;                   // (j & qx) == 0
  reg [1:0] s_pt; reg s_q4, s_q2, s_qxnz, s_qbnz; reg [2:0] s_qb;
  always @(posedge clk) begin : s0
    reg [2:0] pa, pb, jj;
    pa = (pt == PT_ZP || pt == PT_CB) ? qx : 3'd0;
    pb = (pt == PT_CB || pt == PT_UN) ? qx : 3'd0;
    for (k = 0; k < 8; k = k + 1) begin
      jj = k[2:0];
      s_asel[k] <= 8'd1 << (jj ^ pa);
      s_bsel[k] <= 8'd1 << (jj ^ pb);
      s_jz[k]   <= ((jj & qx) == 3'd0);
    end
    s_pt <= pt; s_q4 <= (qx == 3'd4); s_q2 <= (qx == 3'd2); s_qxnz <= (qx != 3'd0);
    s_qbnz <= (qb != 3'd0); s_qb <= qb;
  end
  function automatic [47:0] lane_oh(input [511:0] w, input [7:0] oh);
    integer i; begin
      lane_oh = 48'd0;
      for (i = 0; i < 8; i = i + 1) lane_oh = lane_oh | (w[128 * (i / 2) + 48 * (i % 2) +: 48] & {48{oh[i]}});
    end
  endfunction
  reg [127:0] owd [0:3];
  reg         v2; reg [2:0] v2_blk;
  reg [127:0] s1w [0:3];
  reg [25:0]  dec0, dec1;
  always @(*) begin : s1
    reg [2:0] j; reg [47:0] aj, ap, bp; reg [25:0] pr, pi, qr, qi, zr, zi;
    reg [23:0] hr, hi, cr, ci; reg sel, ty, u; reg [24:0] ek; reg [383:0] o;
    dec0 = decide(errf(rdA, 2'd0), errf(rdA, s_q4 ? 2'd2 : 2'd1),
                  errf(rdB, 2'd0), errf(rdB, s_q4 ? 2'd2 : 2'd1));
    dec1 = decide(errf(rdA, 2'd2), errf(rdA, 2'd3), errf(rdB, 2'd2), errf(rdB, 2'd3));
    for (k = 0; k < 8; k = k + 1) begin
      j = k[2:0];
      aj = lane(rdA, j);
      ap = lane_oh(rdA, s_asel[k]);
      bp = lane_oh(rdB, s_bsel[k]);
      pr = {{2{ap[23]}}, ap[23:0]}; pi = {{2{ap[47]}}, ap[47:24]};
      qr = {{2{bp[23]}}, bp[23:0]}; qi = {{2{bp[47]}}, bp[47:24]};
      zr = pr + pi - qr - qi;     // (1-i)(P - Q)
      zi = pi - pr - qi + qr;
      hr = {bp[23], bp[23:1]};
      hi = {bp[47], bp[47:25]};
      cr = ap[23:0] + hr - hi;
      ci = ap[47:24] + hr + hi;
      u = (s_q2 && j[2]) ? dec1[25] : dec0[25];
      ty = s_qxnz ? (s_jz[k] == u) : m2_tk;
      sel = s_qbnz ? ((m2_blk & s_qb) != 3'd0) : !s_jz[k];
      case (s_pt)
        PT_ZP:   o[48 * k +: 48] = {zi[23:0], zr[23:0]};
        PT_CB:   o[48 * k +: 48] = ty ? aj : {ci, cr};
        default: o[48 * k +: 48] = sel ? {zi[24:1], zr[24:1]} : aj;
      endcase
    end
    for (k = 0; k < 4; k = k + 1) begin
      if (s_pt != PT_CB) ek = 25'd0;
      else if (!s_qxnz) ek = pe[m2_P];
      else if (s_q2 && k >= 2) ek = dec1[24:0];
      else ek = dec0[24:0];
      s1w[k] = {7'd0, ek, o[96 * k + 48 +: 48], o[96 * k +: 48]};
    end
  end
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) v2 <= 1'b0;
    else v2 <= (m2_kind == K_ZP) || (m2_kind == K_CB) || (m2_kind == K_UN);
  end
  always @(posedge clk) begin
    v2_blk <= m2_blk;
    for (k = 0; k < 4; k = k + 1) owd[k] <= s1w[k];
    if (m2_kind == K_PF) begin pu[m2_P] <= dec0[25]; pe[m2_P] <= dec0[24:0]; end
  end

  // ---------------------------------------------------------------- F4 unit (F4P problems per cycle)
  // problem = one 128-bit word (t0, t1), scale s:
  //  S1: u = t + 2^(s-1)                      (y = u & ~(2^s-1), residual from u bits)
  //  S2: y, v = (1-i)(t_other - y) + 2^s      (z = v & ~(2^(s+1)-1)), y residual magnitudes
  //  S3: eY, eZ = sums of squared residuals, candidates y + phi(z/2)
  //  S4: select by 2eY1+eZ1 < 2eY2+eZ2, error = min/2       S5: write
  // residual r = t - R_s(t) as {neg, a} with |r| = a + neg, so r^2 = a^2 + neg(2a+1).
  function automatic [12:0] resid(input [23:0] u, input [23:0] h, input [11:0] lm);
    reg neg; begin neg = ((u & h) == 24'd0); resid = {neg, (u[11:0] & lm) ^ (neg ? lm : 12'd0)}; end
  endfunction
  function automatic [25:0] sumsq(input [12:0] x, input [12:0] y);
    reg [25:0] acc; integer i; begin
      acc = ({13'd0, x[11:0], 1'b1} & {26{x[12]}}) + ({13'd0, y[11:0], 1'b1} & {26{y[12]}});
      for (i = 0; i < 12; i = i + 1) begin
        acc = acc + (((({14'd0, x[11:0]} >> (i + 1)) << (2 * i + 2)) | (26'd1 << (2 * i))) & {26{x[i]}});
        acc = acc + (((({14'd0, y[11:0]} >> (i + 1)) << (2 * i + 2)) | (26'd1 << (2 * i))) & {26{y[i]}});
      end
      sumsq = acc;
    end
  endfunction
  // scale constants, registered: sc is set with the pass descriptor, at least one cycle before
  // the pass's first F4 data cycle, and held until its last F4 item has left stage C
  reg  [23:0] hs, ms, hs1, ms1;
  reg  [11:0] lm, lm1;
  always @(posedge clk) begin : scl
    reg [23:0] h, m;
    h = 24'd1 << (sc - 4'd1);
    m = ~((24'd1 << sc) - 24'd1);
    hs <= h; ms <= m; hs1 <= {h[22:0], 1'b0}; ms1 <= {m[22:0], 1'b0};
    lm <= h[11:0] - 12'd1; lm1 <= {h[10:0], 1'b0} - 12'd1;
  end
  reg         f1v, f2v, f3v, f4v;
  reg  [2:0]  f1b, f2b, f3b, f4b;
  reg  [1:0]  f1h, f2h, f3h, f4h;
  wire [121 * F4P - 1:0] f4w;
  genvar gp;
  generate for (gp = 0; gp < F4P; gp = gp + 1) begin : g_f4
    reg [23:0] a_t0r, a_t0i, a_t1r, a_t1i, a_u0r, a_u0i, a_u1r, a_u1i;
    reg [23:0] b_y1r, b_y1i, b_y2r, b_y2i, b_v1r, b_v1i, b_v2r, b_v2i;
    reg [12:0] b_p1r, b_p1i, b_p2r, b_p2i;
    reg [23:0] c_y1r, c_y1i, c_y2r, c_y2i, c_c1r, c_c1i, c_c2r, c_c2i;
    reg [25:0] c_e1, c_e2, c_f1, c_f2;
    reg [120:0] d_w;
    wire [127:0] w = (F4P == 2) ? rdA[128 * (2 * m2_h[0] + gp) +: 128] : rdA[128 * m2_h +: 128];
    wire [23:0] y1r = a_u0r & ms, y1i = a_u0i & ms, y2r = a_u1r & ms, y2i = a_u1i & ms;
    wire [23:0] z1r = b_v1r & ms1, z1i = b_v1i & ms1, z2r = b_v2r & ms1, z2i = b_v2i & ms1;
    wire [23:0] h1r = {z1r[23], z1r[23:1]}, h1i = {z1i[23], z1i[23:1]};
    wire [23:0] h2r = {z2r[23], z2r[23:1]}, h2i = {z2i[23], z2i[23:1]};
    wire [26:0] D1 = {c_e1, 1'b0} + {1'b0, c_f1};
    wire [26:0] D2 = {c_e2, 1'b0} + {1'b0, c_f2};
    wire [27:0] Dd = {1'b0, c_e1, 1'b0} + {2'd0, c_f1} - {1'b0, c_e2, 1'b0} - {2'd0, c_f2};
    always @(posedge clk) begin
      a_t0r <= w[23:0]; a_t0i <= w[47:24]; a_t1r <= w[71:48]; a_t1i <= w[95:72];
      a_u0r <= w[23:0] + hs; a_u0i <= w[47:24] + hs; a_u1r <= w[71:48] + hs; a_u1i <= w[95:72] + hs;
      b_y1r <= y1r; b_y1i <= y1i; b_y2r <= y2r; b_y2i <= y2i;
      b_v1r <= a_t1r - y1r + a_t1i - y1i + hs1;
      b_v1i <= a_t1i - y1i - a_t1r + y1r + hs1;
      b_v2r <= a_t0r - y2r + a_t0i - y2i + hs1;
      b_v2i <= a_t0i - y2i - a_t0r + y2r + hs1;
      b_p1r <= resid(a_u0r, hs, lm); b_p1i <= resid(a_u0i, hs, lm);
      b_p2r <= resid(a_u1r, hs, lm); b_p2i <= resid(a_u1i, hs, lm);
      c_y1r <= b_y1r; c_y1i <= b_y1i; c_y2r <= b_y2r; c_y2i <= b_y2i;
      c_c1r <= b_y1r + h1r - h1i; c_c1i <= b_y1i + h1r + h1i;
      c_c2r <= b_y2r + h2r - h2i; c_c2i <= b_y2i + h2r + h2i;
      c_e1 <= sumsq(b_p1r, b_p1i); c_e2 <= sumsq(b_p2r, b_p2i);
      c_f1 <= sumsq(resid(b_v1r, hs1, lm1), resid(b_v1i, hs1, lm1));
      c_f2 <= sumsq(resid(b_v2r, hs1, lm1), resid(b_v2i, hs1, lm1));
      d_w <= Dd[27] ? {D1[25:1], c_c1i, c_c1r, c_y1i, c_y1r} : {D2[25:1], c_y2i, c_y2r, c_c2i, c_c2r};
    end
    assign f4w[121 * gp +: 121] = d_w;
  end endgenerate
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin f1v <= 1'b0; f2v <= 1'b0; f3v <= 1'b0; f4v <= 1'b0; end
    else begin f1v <= (m2_kind == K_F4); f2v <= f1v; f3v <= f2v; f4v <= f3v; end
  end
  always @(posedge clk) begin
    f1b <= m2_blk; f2b <= f1b; f3b <= f2b; f4b <= f3b;
    f1h <= m2_h;   f2h <= f1h; f3h <= f2h; f4h <= f3h;
  end

  // ---------------------------------------------------------------- loader datapath
  // D word of coefficient (lp, lk): KW_D + 2*lp + (lk >= 8), kept with lp/lk
  reg  [11:0] dneed;
  wire [11:0] dnext = dneed + ((nbar == 5'd8) ? 12'd2 : 12'd1);
  wire        dhit0 = dv0 && (da0 == dneed);
  wire        dhit1 = dv1 && (da1 == dneed);
  wire        dnx_ok = (dv0 && da0 == dnext) || (dv1 && da1 == dnext);
  wire [127:0] dword = dhit0 ? dd0 : dd1;
  wire [9:0]  dfield = dword[16 * lk[2:0] +: 10];
  wire [255:0] cwin = {cw1, cw0};
  wire [9:0]  cfield = cwin[cpos +: 10];
  wire [7:0]  cpos10 = {1'b0, cpos} + 8'd10;
  wire        c_need1 = (cpos10 > 8'd128);
  wire        c_shift = (cpos10 >= 8'd128);
  wire        c2ok = c0v && (!c_need1 || c1v) && !(c_shift && cpend);
  wire        ld_ok = (st == S_LOAD) && (dhit0 || dhit1) && c2ok;
  wire [9:0]  mv = cfield - dfield;
  wire [23:0] cen = {{14{mv[9]}}, mv};
  wire [23:0] t_re = rbw ? lre + cen : lre;
  wire [23:0] t_im = rbw ? cen - lre : cen;
  wire        ld_wr = ld_ok && (lg[1:0] == 2'd3);
  wire        ld_last = ld_ok && (lg == (bw32 ? 7'd31 : 7'd127));
  wire        d_rd = (st == S_LOAD) && !dpend && !mw_pend && (!(dhit0 || dhit1) || !dnx_ok);
  wire [11:0] d_rda = (dhit0 || dhit1) ? dnext : dneed;
  wire        c_rd = (st == S_LOAD) && !cpend && (!c0v || !c1v) && !(ld_ok && c_shift);
  wire        c_rdt = c0v;                      // target word: 0 -> cw0, 1 -> cw1
  wire [4:0]  c_rda = c0v ? cwa + 5'd1 : cwa;

  // ---------------------------------------------------------------- delabel datapath
  wire [47:0] dl_v = lane(rdA, m2_j[2:0]);
  wire [3:0]  dl_cb = {tau, 1'b0} - popc6(m2_j) - {3'd0, rbw};
  wire [3:0]  dl_rb = (dl_cb + 4'd1) >> 1;
  wire [3:0]  dl_ib = dl_cb - dl_rb;
  wire [10:0] dl_re = dl_v[10:0] + 11'd64;
  wire [10:0] dl_im = dl_v[34:24] + 11'd64;
  wire [3:0]  dl_imsk = ~(4'hf << dl_ib);
  wire [3:0]  dl_rmsk = ~(4'hf << dl_rb);
  wire [3:0]  dl_ir = dl_im[10:7] & dl_imsk;
  wire [3:0]  dl_rr = (dl_re[10:7] - (dl_im[10:7] & ~dl_imsk)) & dl_rmsk;
  wire [7:0]  dl_chunk = ({4'd0, dl_ir} << dl_rb) | {4'd0, dl_rr};
  wire [135:0] dl_tmp = {8'd0, mbuf} | ({128'd0, dl_chunk} << mcnt);
  wire [7:0]  dl_ncnt = {1'b0, mcnt} + {4'd0, dl_cb};

  // ---------------------------------------------------------------- next-pass logic
  reg  [4:0] n_zside;
  reg  [1:0] n_igs [0:5];
  reg  [2:0] n_iss [0:5];
  reg        n_del;
  reg  [1:0] n_pt; reg [2:0] n_dep; reg [2:0] n_ul;
  reg  [1:0] d_ga, d_gb, d_wg, d_wg2; reg [2:0] d_sa, d_sb, d_sw; reg d_w2;
  reg  [2:0] d_qx, d_qb; reg [3:0] d_sc; reg [2:0] d_npf, d_np; reg [1:0] d_bpl; reg [5:0] d_ilen;
  wire       from_load = (st == S_LOAD);
  integer dd;
  always @(*) begin : nextpass
    reg dodesc; reg [2:0] dfrom; reg [1:0] ding; reg [2:0] dins; reg [2:0] p; reg c;
    reg [6:0] q; reg [5:0] stv; reg [4:0] zm;
    n_zside = zside;
    for (dd = 0; dd < 6; dd = dd + 1) begin n_igs[dd] = igs[dd]; n_iss[dd] = iss[dd]; end
    n_del = 1'b0; n_pt = pt; n_dep = pdep; n_ul = ul;
    dodesc = 1'b0; dfrom = 3'd0; ding = G1; dins = 3'd0; p = 3'd0; c = 1'b0;
    if (from_load) begin
      dodesc = 1'b1;
    end else begin
      case (pt)
        PT_ZP: begin dodesc = 1'b1; dfrom = pdep + 3'd1; ding = wg; dins = sw; end
        PT_UN: begin
          if (ul + 3'd1 == (bw32 ? 3'd4 : 3'd6)) n_del = 1'b1;
          else n_ul = ul + 3'd1;
        end
        default: begin   // F4 or CB finished at depth pdep
          if (pt == PT_CB && pdep == 3'd0) begin
            n_pt = PT_UN; n_ul = 3'd0;
          end else begin
            p = pdep - 3'd1;
            n_dep = p;
            if (!zside[p]) begin n_zside[p] = 1'b1; n_pt = PT_ZP; end
            else n_pt = PT_CB;
          end
        end
      endcase
    end
    if (dodesc) begin
      for (dd = 0; dd < 6; dd = dd + 1) begin
        if (dd >= dfrom) begin
          n_igs[dd] = ding; n_iss[dd] = dins;
          if (dd < 5) n_zside[dd] = 1'b0;
        end
      end
      n_pt = PT_F4; n_dep = dmax;
    end
    // descriptor of the next pass
    d_ga = G0; d_gb = G0; d_wg = G0; d_wg2 = G1; d_sa = 3'd0; d_sb = 3'd0; d_sw = 3'd0; d_w2 = 1'b0;
    d_qx = 3'd0; d_qb = 3'd0; d_sc = 4'd7; d_npf = 3'd0; d_np = 3'd1; d_bpl = 2'd1; d_ilen = {2'd0, nb};
    p = n_dep;
    q = ncx >> (p + 3'd1);
    zm = n_zside & (bw32 ? 5'b00111 : 5'b11111);
    stv = ncx[6:1] >> n_ul;
    case (n_pt)
      PT_F4: begin
        d_ga = n_igs[dmax]; d_sa = n_iss[dmax];
        c = n_zside[dmax - 3'd1];
        d_wg = c ? wgrp(dmax) : xgrp(dmax);
        d_sw = c ? 3'd1 + (dmax >> 1) : (dmax >> 1);
        d_sc = 4'd7 + {1'b0, popc6({1'b0, zm})};
        d_ilen = (F4P == 2) ? {1'b0, nb, 1'b0} : {nb, 2'b00};
      end
      PT_ZP: begin
        d_ga = n_igs[p]; d_sa = n_iss[p];
        d_gb = xgrp(p + 3'd1); d_sb = (p + 3'd1) >> 1;
        d_wg = (p == dmax - 3'd1) ? G0 : (n_igs[p] == G1 ? G2 : G1);
        d_sw = (p == dmax - 3'd1) ? 3'd3 : 3'd4 + p;
        d_qx = (q < 7'd8) ? q[2:0] : 3'd0;
        d_qb = (q >= 7'd8) ? q[5:3] : 3'd0;
      end
      PT_CB: begin
        d_ga = xgrp(p + 3'd1); d_sa = (p + 3'd1) >> 1;
        d_gb = wgrp(p + 3'd1); d_sb = 3'd1 + ((p + 3'd1) >> 1);
        c = (p == 3'd0) ? 1'b0 : n_zside[p - 3'd1];
        d_wg = c ? wgrp(p) : xgrp(p);
        d_sw = c ? 3'd1 + (p >> 1) : (p >> 1);
        d_w2 = (p == 3'd0);
        d_qx = (q < 7'd8) ? q[2:0] : 3'd0;
        d_qb = (q >= 7'd8) ? q[5:3] : 3'd0;
        d_np = 3'd1 << p;
        if (q >= 7'd8) begin
          d_npf = (p >= 3'd2) ? 3'd5 : 3'd3;     // PF decisions reach pu/pe two cycles after their read issues
          d_bpl = lnb - p[1:0];
          d_ilen = {2'd0, nb} + {3'd0, d_npf};
        end
      end
      default: begin   // PT_UN layer n_ul, stride stv
        d_ga = n_ul[0] ? G2 : G0; d_gb = n_ul[0] ? G3 : G1;
        d_wg = n_ul[0] ? G0 : G2; d_wg2 = n_ul[0] ? G1 : G3; d_w2 = 1'b1;
        d_qx = (stv < 6'd8) ? stv[2:0] : 3'd0;
        d_qb = (stv >= 6'd8) ? stv[5:3] : 3'd0;
      end
    endcase
    if (n_del) begin d_ga = G0; d_sa = 3'd0; end
  end

  // ---------------------------------------------------------------- write port + bank mapping
  reg        wr_en, wr2; reg [3:0] wmask; reg [1:0] wgp, wgp2; reg [5:0] woff;
  reg [127:0] wword [0:3];
  always @(*) begin
    wr_en = 1'b0; wr2 = 1'b0; wmask = 4'd0; wgp = G0; wgp2 = G0; woff = 6'd0;
    for (k = 0; k < 4; k = k + 1) wword[k] = owd[k];
    if (lq_v) begin
      wr_en = 1'b1; wmask = 4'd1 << lq_w[1:0]; wgp = G1; woff = {3'd0, lq_w[4:2]};
      for (k = 0; k < 4; k = k + 1) wword[k] = {32'd0, lq_d};
    end else if (f4v) begin
      wr_en = 1'b1; wgp = wg; woff = {sw, f4b};
      if (F4P == 2) begin
        wmask = f4h[0] ? 4'b1100 : 4'b0011;
        for (k = 0; k < 4; k = k + 1) wword[k] = {7'd0, f4w[121 * (k & (F4P - 1)) +: 121]};
      end else begin
        wmask = 4'd1 << f4h;
        for (k = 0; k < 4; k = k + 1) wword[k] = {7'd0, f4w[120:0]};
      end
    end else if (v2) begin
      wr_en = 1'b1; wmask = 4'hf; wgp = wg; wr2 = w2en; wgp2 = wg2; woff = {sw, v2_blk};
    end
  end

  integer bi;
  always @(*) begin : banks
    reg [1:0] g, l;
    c_en = 16'd0; c_we = 16'd0; c_addr = 128'd0; c_wdata = 2048'd0;
    for (bi = 0; bi < 16; bi = bi + 1) begin
      g = grp_of(bi[3:0]); l = lane_of(bi[3:0]);
      c_wdata[128 * bi +: 128] = wword[l];
      if (wr_en && wmask[l] && (g == wgp || (wr2 && g == wgp2))) begin
        c_en[bi] = 1'b1; c_we[bi] = 1'b1; c_addr[8 * bi +: 8] = gaddr(g, woff);
      end else if (ra_en[l] && g == ga) begin
        c_en[bi] = 1'b1; c_addr[8 * bi +: 8] = gaddr(g, ra_off[l]);
      end else if (rb_en[l] && g == gb) begin
        c_en[bi] = 1'b1; c_addr[8 * bi +: 8] = gaddr(g, rb_off[l]);
      end else if (bi == 0 && c_rd) begin
        c_en[bi] = 1'b1; c_addr[8 * bi +: 8] = 8'd192 + {3'd0, c_rda};
      end
    end
  end
  // synopsys translate_off
  always @(posedge clk) begin : conflict_check
    integer n, b2; reg [1:0] g, l;
    for (b2 = 0; b2 < 16; b2 = b2 + 1) begin
      g = grp_of(b2[3:0]); l = lane_of(b2[3:0]); n = 0;
      if (wr_en && wmask[l] && (g == wgp || (wr2 && g == wgp2))) n = n + 1;
      if (wr_en && (lq_v + f4v + v2 > 1)) $display("%t scl_bwd: write port conflict", $time);
      if (ra_en[l] && g == ga) n = n + 1;
      if (rb_en[l] && g == gb) n = n + 1;
      if (b2 == 0 && c_rd) n = n + 1;
      if (n > 1) $display("%t scl_bwd: bank %0d access conflict (st %0d pt %0d)", $time, b2, st, pt);
    end
  end
  // synopsys translate_on

  // KEY port
  always @(*) begin
    k_en = 1'b0; k_we = 1'b0; k_addr = 12'd0; k_wdata = mw_data;
    if (mw_pend) begin
      k_en = 1'b1; k_we = 1'b1; k_addr = KW_M + {10'd0, mw_addr};
    end else if (d_rd) begin
      k_en = 1'b1; k_addr = d_rda;
    end
  end

  // ---------------------------------------------------------------- sequential control
  wire pass_done = (st == S_DRN) && (dc == ((pt == PT_F4) ? 3'd5 : 3'd2));
  wire del_ovf = (m2_kind == K_DEL) && (dl_ncnt >= 8'd128);
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st <= S_IDLE; lv <= 3'd0; blk <= 2'd0; zside <= 5'd0; pt <= PT_F4; pdep <= 3'd0;
      ic <= 6'd0; dc <= 3'd0; ul <= 3'd0; dpend <= 1'b0; cpend <= 1'b0; dv0 <= 1'b0; dv1 <= 1'b0;
      c0v <= 1'b0; c1v <= 1'b0; mw_pend <= 1'b0; mcnt <= 7'd0; mwa <= 2'd0; dj <= 7'd0; lq_v <= 1'b0;
      lg <= 7'd0; lp <= 5'd0; lk <= 5'd0; dneed <= KW_D; cwa <= 5'd0; cpos <= 7'd0;
    end else begin
      lq_v <= ld_wr;
      dpend <= d_rd;
      if (dpend) begin
        if (dhit0) dv1 <= 1'b1;
        else dv0 <= 1'b1;
      end
      cpend <= c_rd;
      if (cpend) begin
        if (ctgt) c1v <= 1'b1;
        else c0v <= 1'b1;
      end
      mw_pend <= del_ovf || (st == S_FLUSH && !mw_pend && mcnt != 7'd0);
      if (m2_kind == K_DEL) begin
        mcnt <= dl_ncnt[6:0];
        if (del_ovf) mwa <= mwa + 2'd1;
      end
      case (st)
        S_IDLE: if (start) begin
          lv <= lvl; blk <= 2'd0; st <= S_LOAD;
          lg <= 7'd0; lp <= 5'd0; lk <= 5'd0; dneed <= KW_D; dv0 <= 1'b0; dv1 <= 1'b0;
          c0v <= 1'b0; c1v <= 1'b0; cwa <= 5'd0; cpos <= 7'd0;
          mcnt <= 7'd0; mwa <= 2'd0;
        end
        S_LOAD: begin
          if (ld_ok) begin
            if (c_shift) begin c0v <= c1v; c1v <= 1'b0; cwa <= cwa + 5'd1; end
            cpos <= cpos10[6:0];
            if (lk + 5'd1 == nbar) begin lk <= 5'd0; lp <= lp + 5'd1; dneed <= KW_D + {6'd0, lp + 5'd1, 1'b0}; end
            else begin lk <= lk + 5'd1; dneed <= KW_D + {6'd0, lp, 1'b0} + {11'd0, (lk + 5'd1 >= 5'd8)}; end
            lg <= lg + 7'd1;
          end
          if (ld_last) begin st <= S_ISS; ic <= 6'd0; end
        end
        S_ISS: begin
          ic <= ic + 6'd1;
          if (ic == ilen - 6'd1) begin st <= S_DRN; dc <= 3'd0; end
        end
        S_DRN: begin
          dc <= dc + 3'd1;
          if (pass_done) begin
            if (n_del) begin st <= S_DEL; dj <= 7'd0; end
            else begin st <= S_ISS; ic <= 6'd0; end
          end
        end
        S_DEL: begin
          if (dj != ncx + 7'd1) dj <= dj + 7'd1;   // one more cycle: the last delabel word is consumed a cycle after its read data registers
          else if (blk + 2'd1 == subm) st <= S_FLUSH;
          else begin
            blk <= blk + 2'd1; st <= S_LOAD;
            lg <= 7'd0; lk <= 5'd0; dv0 <= 1'b0; dv1 <= 1'b0; c0v <= 1'b0; c1v <= 1'b0;
            lp <= bw32 ? 5'd4 : 5'd8;
            dneed <= KW_D + (bw32 ? 12'd8 : 12'd16);
            cwa <= bw32 ? 5'd2 : 5'd10;
            cpos <= bw32 ? 7'd64 : 7'd0;
          end
        end
        S_FLUSH: begin
          if (!mw_pend) begin
            if (mcnt != 7'd0) mcnt <= 7'd0;
            else st <= S_IDLE;
          end
        end
        default: st <= S_IDLE;
      endcase
      if (ld_last || pass_done) begin
        zside <= n_zside; pt <= n_pt; pdep <= n_dep; ul <= n_ul;
      end
    end
  end

  // datapath registers (no reset)
  always @(posedge clk) begin
    if (d_rd) dpa <= d_rda;
    if (dpend) begin
      if (dhit0) begin dd1 <= k_rdata; da1 <= dpa; end
      else begin dd0 <= k_rdata; da0 <= dpa; end
    end
    if (c_rd) ctgt <= c_rdt;
    if (cpend) begin
      if (ctgt) cw1 <= c_rdata[127:0];
      else cw0 <= c_rdata[127:0];
    end
    if (ld_ok) begin
      if (c_shift) cw0 <= cw1;
      if (ld_wr) begin lq_d <= {t_im, t_re, lw0}; lq_w <= lg[6:2]; end
      if (!lg[0]) lre <= cen;
      else if (!lg[1]) lw0 <= {t_im, t_re};
    end
    if (st == S_IDLE) mbuf <= 128'd0;
    else if (m2_kind == K_DEL) mbuf <= del_ovf ? {120'd0, dl_tmp[135:128]} : dl_tmp[127:0];
    if (del_ovf) begin mw_data <= dl_tmp[127:0]; mw_addr <= mwa; end
    else if (st == S_FLUSH && !mw_pend && mcnt != 7'd0) begin mw_data <= mbuf; mw_addr <= mwa; end
    if (ld_last || pass_done) begin
      for (dd = 0; dd < 6; dd = dd + 1) begin igs[dd] <= n_igs[dd]; iss[dd] <= n_iss[dd]; end
      ga <= d_ga; gb <= d_gb; wg <= d_wg; wg2 <= d_wg2; sa <= d_sa; sb <= d_sb; sw <= d_sw;
      w2en <= d_w2; qx <= d_qx; qb <= d_qb; sc <= d_sc; npf <= d_npf; np <= d_np; bpl <= d_bpl;
      ilen <= d_ilen;
    end
  end
endmodule
