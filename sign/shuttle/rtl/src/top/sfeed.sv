// sfeed: Sign rANS symbol feeder (encode order) with the per-coefficient post-processing.
//  H  : hint polys i = EM-1..0, coefficients n-1..0:
//       z2 = compress_e(z~_{1+ELL+i}), comY = 2t'_i + q*par0 (row 0), h = MakeHint(comY, z2),
//       z2' = UseHint(h, comY - 2 z2, c0) with c0 = LSB(z_0 - c) (row 0), norm += z2'^2, symbol h.
//  QS : z_j, j = ELL..1: z = compress_s(z~_j), symbol z >> BS, norm += z^2, z written back.
//  Q0 : z_0 = compress_1(y_0 + alpha_1 c'), symbol z >> 2, norm += z^2, z written back.
//  The written-back z rows hold only the low 7 bits of z (bits 15:7 = 0): their only reader is
//  fpack, which packs the low BS (<= 7) / 2 bits.
// ystore: z~_i in slot i (ZT sink), t'_i in slot KVEC+i, y_0 in slot 0 (bit 15 = parity of y'_0).
// c' at coefficient k: bitmap bit k, sign fneg[rank(k)], walked downwards from TAU-1.
//
// One coefficient per cycle through a single compress MAC:
//  - compress_1 is translation-equivariant by alpha_1 (compress_1(y + alpha_1 c) = y'_0 + c, checked
//    over the whole y_0 range), so c0 = LSB(z_0 - c) = LSB(y'_0) = par0: the H phase needs only the
//    16 parity bits of the y_0 row, not a second compression.
//  - UseHint(MakeHint(w, z2), wt) bucket = highbits(w).
//  - compress = ((A v + B) >>> s)[15:0] with re-derived 15-bit A (exact over the input range).
// Rows are double buffered (n_* fetched while c_* is consumed; the hand-over happens in the cycle
// the last coefficient of a row is consumed). Pipeline: S0 lane select -> S1 MAC, comY -> S2 shift,
// wt, highbits(comY), z write-back row -> S3 hint/z2'/symbol -> output; norm on the side.
module sfeed
  import shuttle_pkg::*;
  import shuttle_arith_pkg::*;
  import top_pkg::*;
(
  input  logic          clk,
  input  logic          rst_n,
  input  logic [1:0]    lvl,
  input  logic          go,
  output logic          busy,
  input  logic [15:0]   zt_done,
  input  logic [1023:0] cbits,
  input  logic [127:0]  fneg,
  output logic [39:0]   norm,
  output logic [3:0]    zw_done,         // compressed z_j rows all written back
  output logic [6:0]    z0_cnt,          // z_0 rows written back (descending from R-1)
  // ystore client
  output logic          ys_req,
  output logic          ys_we,
  output logic [8:0]    ys_addr,
  output logic [255:0]  ys_wdata,
  input  logic          ys_gnt,
  input  logic          ys_rvalid,
  input  logic [255:0]  ys_rdata,
  // rans_enc symbols
  output logic          sym_valid,
  input  logic          sym_ready,
  output logic [15:0]   sym_data
);
  function automatic logic [8:0] sbase(input logic [3:0] s, input logic [1:0] l);
    case (l)
      2'd0:    return {1'b0, s, 4'd0};
      2'd1:    return {s, 5'd0};
      default: return {s[2:0], 6'd0};
    endcase
  endfunction

  localparam logic [1:0] PH_H = 2'd0, PH_S = 2'd1, PH_0 = 2'd2, PH_E = 2'd3;
  logic [6:0] rm1;
  assign rm1 = 7'(f_rows(lvl) - 1);

  typedef struct packed {
    logic [1:0] ph;
    logic [1:0] pi;     // H: poly i; S: poly j
    logic [6:0] r;
  } tag_t;

  // sequence advance (descending)
  function automatic tag_t nxt(input tag_t t, input logic [6:0] rmax);
    tag_t o;
    o = t;
    if (t.r != 7'd0) o.r = t.r - 7'd1;
    else begin
      o.r = rmax;
      case (t.ph)
        PH_H: if (t.pi != 2'd0) o.pi = t.pi - 2'd1; else begin o.ph = PH_S; o.pi = 2'(ELL); end
        PH_S: if (t.pi != 2'd1) o.pi = t.pi - 2'd1; else begin o.ph = PH_0; o.pi = 2'd0; end
        default: o.ph = PH_E;
      endcase
    end
    return o;
  endfunction

  function automatic logic [3:0] slot_a(input tag_t t);
    case (t.ph)
      PH_H:    return 4'(1 + ELL) + {2'd0, t.pi};
      PH_S:    return {2'd0, t.pi};
      default: return 4'd0;
    endcase
  endfunction

  // ---------------- per-level constants ----------------
  logic [16:0] q17, q2;
  logic [15:0] hq;              // (q-1)/2
  logic [6:0]  hh;
  logic        lg11;            // log2(alpha_h) = 11
  assign q17  = 17'(f_q(lvl));
  assign q2   = 17'(2 * f_q(lvl));
  assign hq   = 16'((f_q(lvl) - 1) / 2);
  assign hh   = 7'(f_hh(lvl));
  assign lg11 = (lvl == 2'd2);

  // compress_coef(v) == ((A v + B) >>> s)[15:0] exactly (A, B, s re-derived from the reference
  // constants and checked exhaustively over the 16-bit input range, +-(2^14 + alpha_1) for blk 0).
  // H: blk 2 (alpha_e), S: blk 1 (alpha_s), Q0: blk 0 (alpha_1). Shift code 0:16 1:17 2:20 3:22.
  function automatic logic [14:0] c_rcp(input logic [1:0] l, input logic [1:0] ph);
    case (l)
      2'd0:    return (ph == PH_0) ? 15'd11651 : 15'd13107;
      2'd1:    return (ph == PH_0) ? 15'd7767  : 15'd13107;
      default: return (ph == PH_0) ? 15'd29127 : 15'd21845;
    endcase
  endfunction
  function automatic logic [21:0] c_bias(input logic [1:0] l, input logic [1:0] ph);
    case (l)
      2'd0:    return (ph == PH_H) ? 22'd32767 : (ph == PH_S) ? 22'd72089 : 22'd526857;
      2'd1:    return (ph == PH_0) ? 22'd524202 : 22'd32767;
      default: return (ph == PH_0) ? 22'd2098984 : 22'd32767;
    endcase
  endfunction
  function automatic logic [1:0] c_sh(input logic [1:0] l, input logic [1:0] ph);
    case (l)
      2'd0:    return (ph == PH_H) ? 2'd0 : (ph == PH_S) ? 2'd1 : 2'd2;
      2'd1:    return (ph == PH_0) ? 2'd2 : 2'd0;
      default: return (ph == PH_0) ? 2'd3 : 2'd0;
    endcase
  endfunction

  // highbits_reduced(x), x in [0, 2q)
  function automatic logic [6:0] hbits(input logic [16:0] x, input logic l11, input logic [6:0] hhv);
    logic [17:0] s;
    logic [7:0]  b;
    s = {1'b0, x} + (l11 ? 18'd1024 : 18'd512);
    b = l11 ? {1'b0, s[17:11]} : s[17:10];
    if (b >= {1'b0, hhv}) b = b - {1'b0, hhv};
    return b[6:0];
  endfunction

  // ---------------- fetch ----------------
  logic         act;
  tag_t         ft;                 // tag being fetched
  logic         fdone;              // all rows fetched
  logic [1:0]   fq;                 // reads issued for ft
  logic [1:0]   fr;                 // reads returned
  logic         n_v;
  tag_t         n_t;
  logic [255:0] n_a, n_b;
  logic [15:0]  n_p;
  logic [1:0]   nreads;
  assign nreads = (ft.ph == PH_H) ? ((ft.pi == 2'd0) ? 2'd3 : 2'd2) : 2'd1;
  logic fready;                     // poly data present for ft
  assign fready = (ft.ph == PH_0) ? zt_done[1] : zt_done[slot_a(ft)];

  // write-back
  logic         wb_p;
  logic [8:0]   wb_a;
  logic         wb_last, wb_q0;
  logic [1:0]   wb_j;
  logic [111:0] zrow;               // low 7 bits of z (only the low BS / 2 bits are packed by fpack)

  tag_t ft_nx;
  assign ft_nx = nxt(ft, rm1);
  logic f_req;
  assign f_req = act && !fdone && !n_v && fready && (fq != nreads);
  always_comb begin
    ys_req   = wb_p || f_req;
    ys_we    = wb_p;
    for (int m = 0; m < 16; m++) ys_wdata[16*m +: 16] = {9'd0, zrow[7*m +: 7]};
    if (wb_p) ys_addr = wb_a;
    else begin
      case (fq)
        2'd0:    ys_addr = sbase(slot_a(ft), lvl) + {2'd0, ft.r};
        2'd1:    ys_addr = sbase(4'(f_kvec(lvl)) + {2'd0, ft.pi}, lvl) + {2'd0, ft.r};
        default: ys_addr = sbase(4'd0, lvl) + {2'd0, ft.r};
      endcase
    end
  end

  // ---------------- pipeline ----------------
  logic         c_v;
  tag_t         c_t;
  logic [255:0] c_a, c_b;
  logic [15:0]  c_p, c_cb;
  logic [3:0]   k;
  logic [6:0]   kp;                 // c' rank pointer
  logic         en;                 // pipeline enable

  // S1
  logic               s1_v;
  logic [1:0]         s1_ph;
  logic               s1_h0;        // H phase, poly 0 (comY uses par0)
  logic signed [15:0] s1_x;         // MAC operand
  logic [15:0]        s1_tp;
  logic               s1_par;
  logic [3:0]         s1_k;
  tag_t               s1_t;
  // S2
  logic               s2_v;
  logic [1:0]         s2_ph;
  logic [15:0]        s2_m;         // MAC bits [31:16]
  logic [1:0]         s2_sh;
  logic [16:0]        s2_cy;
  logic               s2_c0;
  logic [3:0]         s2_k;
  tag_t               s2_t;
  // S3
  logic               s3_v;
  logic [1:0]         s3_ph;
  logic signed [15:0] s3_z;
  logic [16:0]        s3_wt;
  logic [6:0]         s3_hcy;
  logic               s3_c0;
  // output
  logic               o_v;
  logic [15:0]        o_sym;
  logic signed [16:0] o_q;
  logic               o_new;
  logic [33:0]        sq;
  logic               sq_v;

  // S2 z value and row write-back
  logic signed [15:0] s2_z;
  always_comb begin
    case (s2_sh)
      2'd0:    s2_z = s2_m;
      2'd1:    s2_z = {s2_m[15], s2_m[15:1]};
      2'd2:    s2_z = {{4{s2_m[15]}}, s2_m[15:4]};
      default: s2_z = {{6{s2_m[15]}}, s2_m[15:6]};
    endcase
  end
  logic s2_wb;                      // S2 holds a z value for the write-back row
  assign s2_wb = s2_v && (s2_ph != PH_H);

  assign en = !(o_v && !sym_ready) && !(wb_p && !ys_gnt && s2_wb);

  logic s0_fire, s0_last;
  assign s0_fire = en && c_v;
  assign s0_last = s0_fire && (k == 4'd0);

  // S0 operands
  logic [15:0] a16, b16;
  logic        cb, nb, need_rank;
  assign a16 = c_a[16*k +: 16];
  assign b16 = c_b[16*k +: 16];
  assign cb  = c_cb[k];
  assign nb  = fneg[kp];
  assign need_rank = (c_t.ph == PH_0);     // H0 needs no c' (c0 = par0)
  logic signed [15:0] x0;
  always_comb begin
    logic signed [15:0] y0;
    y0 = 16'($signed(a16[14:0]));
    if (c_t.ph == PH_0) begin
      if (cb) x0 = nb ? y0 - 16'(f_alpha1(lvl)) : y0 + 16'(f_alpha1(lvl));
      else    x0 = y0;
    end else x0 = $signed(a16);
  end

  // S1: MAC and comY
  logic signed [31:0] mac;
  logic [16:0]        cy1;
  assign mac = s1_x * $signed({1'b0, c_rcp(lvl, s1_ph)}) + $signed({10'd0, c_bias(lvl, s1_ph)});
  assign cy1 = comy_from_tp(s1_tp, s1_h0 && s1_par, lvl);

  // S2: wt = mod_2q(comY - 2 z2), highbits(comY)
  logic [16:0] wt2;
  logic [6:0]  hcy2;
  always_comb begin
    logic signed [18:0] d;
    d = $signed({2'b0, s2_cy}) - $signed({s2_z, 1'b0});
    if (d < 0) d = d + $signed({2'b0, q2});
    else if (d >= $signed({2'b0, q2})) d = d - $signed({2'b0, q2});
    wt2  = d[16:0];
    hcy2 = hbits(s2_cy, lg11, hh);
  end

  // S3: hint, z2' and the symbol
  logic [15:0]        sym3;
  logic signed [16:0] q3;
  always_comb begin
    logic [6:0]         hwt;
    logic signed [7:0]  hd;
    logic signed [19:0] ev;
    logic signed [18:0] rr;
    hwt = hbits(s3_wt, lg11, hh);
    hd  = $signed({1'b0, s3_hcy}) - $signed({1'b0, hwt});
    if (hd < 0) hd = hd + $signed({1'b0, hh});
    // even = alpha_h * cyh + c0 - wt in (-2q, 2q); r = even >> 1 in (-q, q)
    ev = (lg11 ? $signed({2'b0, s3_hcy, 11'd0}) : $signed({3'b0, s3_hcy, 10'd0}))
         + $signed({19'd0, s3_c0}) - $signed({3'b0, s3_wt});
    rr = 19'(ev >>> 1);
    if (rr > $signed({3'b0, hq})) rr = rr - $signed({2'b0, q17});
    else if (rr < -$signed({3'b0, hq})) rr = rr + $signed({2'b0, q17});
    case (s3_ph)
      PH_H:    begin sym3 = {9'd0, hd[6:0]}; q3 = 17'(rr); end
      PH_S:    begin sym3 = 16'(s3_z >>> f_rans_bs(lvl)); q3 = 17'(s3_z); end
      default: begin sym3 = 16'(s3_z >>> 2); q3 = 17'(s3_z); end
    endcase
  end

  logic [14:0]  nsym;     // symbols emitted
  logic [14:0]  tsym;
  assign tsym = 15'((f_em(lvl) + ELL + 1) * f_n(lvl));

  assign sym_valid = o_v;
  assign sym_data  = o_sym;

  // ---------------- control ----------------
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      act <= 1'b0; fdone <= 1'b0; fq <= '0; fr <= '0; n_v <= 1'b0; c_v <= 1'b0; k <= '0; kp <= '0;
      s1_v <= 1'b0; s2_v <= 1'b0; s3_v <= 1'b0; o_v <= 1'b0; o_new <= 1'b0; sq_v <= 1'b0;
      wb_p <= 1'b0; nsym <= '0; norm <= '0;
      ft <= '0; zw_done <= '0; wb_last <= 1'b0; wb_j <= '0; wb_q0 <= 1'b0; z0_cnt <= '0;
    end else if (go) begin
      act <= 1'b1; fdone <= 1'b0; fq <= '0; fr <= '0; n_v <= 1'b0; c_v <= 1'b0; k <= 4'd15;
      kp <= 7'(f_tau(lvl) - 1);
      s1_v <= 1'b0; s2_v <= 1'b0; s3_v <= 1'b0; o_v <= 1'b0; o_new <= 1'b0; sq_v <= 1'b0;
      wb_p <= 1'b0; nsym <= '0; norm <= '0;
      zw_done <= '0; z0_cnt <= '0;
      ft <= '{ph: PH_H, pi: 2'(f_em(lvl) - 1), r: 7'(f_rows(lvl) - 1)};
    end else if (act) begin
      // ---- fetch ----
      if (f_req && !wb_p && ys_gnt) fq <= fq + 2'd1;
      if (ys_rvalid) begin
        if (fr + 2'd1 == nreads) begin
          n_v <= 1'b1; n_t <= ft; fr <= '0; fq <= '0;
          ft  <= ft_nx;
          if (ft_nx.ph == PH_E) fdone <= 1'b1;
        end else fr <= fr + 2'd1;
      end
      if (wb_p && ys_gnt) begin
        wb_p <= 1'b0;
        if (wb_last) zw_done[wb_j] <= 1'b1;
        if (wb_q0) z0_cnt <= z0_cnt + 7'd1;
      end
      // ---- current row ----
      if (s0_fire) begin
        if (need_rank && cb) kp <= kp - 7'd1;
        k <= k - 4'd1;
        if (k == 4'd0) c_v <= 1'b0;
      end
      if (n_v && (!c_v || s0_last)) begin
        c_v <= 1'b1; c_t <= n_t; n_v <= 1'b0; k <= 4'd15;
        // a fresh descending c' walk starts at the top row of Q0
        if (n_t.r == rm1 && n_t.ph == PH_0)
          kp <= 7'(f_tau(lvl) - 1);
      end
      // ---- pipeline ----
      if (en) begin
        s1_v <= c_v;
        s2_v <= s1_v;
        s3_v <= s2_v;
        o_v  <= s3_v;
        if (s2_wb && (s2_k == 4'd0)) begin
          wb_p    <= 1'b1;
          wb_last <= (s2_t.r == 7'd0);
          wb_q0   <= (s2_ph == PH_0);
          wb_j    <= (s2_ph == PH_S) ? s2_t.pi : 2'd0;
          wb_a    <= sbase((s2_ph == PH_S) ? {2'd0, s2_t.pi} : 4'd0, lvl) + {2'd0, s2_t.r};
        end
      end else if (o_v && sym_ready) begin
        o_v <= 1'b0;
      end
      o_new <= en && s3_v;
      sq_v  <= o_new;
      if (sq_v) norm <= norm + 40'(sq);
      if (o_v && sym_ready) nsym <= nsym + 15'd1;
      if (nsym == tsym && !wb_p && !o_v) act <= 1'b0;
    end
  end

  // ---------------- datapath registers ----------------
  always_ff @(posedge clk) begin
    if (ys_rvalid) begin
      case (fr)
        2'd0: n_a <= ys_rdata;
        2'd1: n_b <= ys_rdata;
        default: for (int m = 0; m < 16; m++) n_p[m] <= ys_rdata[16*m + 15];
      endcase
    end
    if (n_v && (!c_v || s0_last)) begin
      c_a  <= n_a; c_b <= n_b; c_p <= n_p;
      c_cb <= cbits[{n_t.r[5:0], 4'd0} +: 16];
    end
    if (en) begin
      if (c_v) begin
        s1_ph <= c_t.ph; s1_h0 <= (c_t.ph == PH_H) && (c_t.pi == 2'd0);
        s1_x <= x0; s1_tp <= b16; s1_par <= c_p[k]; s1_k <= k; s1_t <= c_t;
      end
      if (s1_v) begin
        s2_ph <= s1_ph; s2_m <= mac[31:16]; s2_sh <= c_sh(lvl, s1_ph); s2_cy <= cy1;
        s2_c0 <= s1_h0 && s1_par; s2_k <= s1_k; s2_t <= s1_t;
      end
      if (s2_v) begin
        s3_ph <= s2_ph; s3_z <= s2_z; s3_wt <= wt2; s3_hcy <= hcy2; s3_c0 <= s2_c0;
      end
      if (s2_wb) zrow <= {zrow[104:0], s2_z[6:0]};
      if (s3_v) begin o_sym <= sym3; o_q <= q3; end
    end
    if (o_new) sq <= 34'(o_q * o_q);
  end

  assign busy = act;
endmodule
