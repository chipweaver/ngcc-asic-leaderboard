// PAU: NTT / INTT / base-multiplication unit for PolarLAC.
//
// Datapath: 16 lanes (int16 x 10-bit multiplier + Montgomery reduction + add/sub), shared by the
// NTT/INTT butterflies and the base multiplication. Two ping-pong working buffers (BUF0/BUF1),
// each 2 banks x 32 x 256 bit (16 coefficients per word; word W lives in bank parity(W) at W>>1).
// NTT/INTT are computed in place in natural order (bit-exact int16 reference arithmetic); one
// "group" = 32 coefficients = 16 butterflies per cycle.
//
// Phases (pc = cycle counter inside the phase, everything freezes while the output stream stalls):
//   P1  NTT_CAND : layer 0 by lookup table (ternary input) + layer 1 on lanes, CAND -> BUF0
//   P2  NTT_CT   : layer 0 on lanes, CT bytes -> BUF0 (CT port limited: 1 group / 2 cycles)
//   P3  one layer BUF[cur] -> BUF[~cur] (NTT CT layer s or INTT GS layer s')
//   P4  last 2 (N=1024) or 3 NTT layers fused on 32-coefficient groups -> POLY via pw (8 coef/cycle)
//   P5  first 2 (N=1024) or 3 INTT layers fused on groups, POLY (8 coef/cycle) -> BUF0
//   P67 INTT last layer + fn[127] scaling: lower half streamed directly, upper half via BUF[~cur]
//   P8  BMUL (Karatsuba products on lane pairs, zeta multiplication on lanes, canonical output)
module pau
  import pau_pkg::*;
(
  input  logic         clk,
  input  logic         rst_n,
  // command
  input  logic         cmd_valid,
  output logic         cmd_ready,
  input  logic [1:0]   cmd_op,
  input  logic [2:0]   cmd_set,
  input  logic [2:0]   cmd_src,
  input  logic [2:0]   cmd_dst,
  input  logic         cmd_ct_poly,
  input  logic         cmd_x_from_a,
  input  logic [2:0]   cmd_x0_sel,
  input  logic [2:0]   cmd_x1_sel,
  input  logic [2:0]   cmd_y0_slot,
  input  logic [2:0]   cmd_y1_slot,
  input  logic         cmd_e_en,
  input  logic [2:0]   cmd_e_slot,
  input  logic         cmd_dst_stream,
  output logic         done,
  output logic         busy,
  // output stream
  output logic         os_valid,
  input  logic         os_ready,
  output logic [127:0] os_data,
  output logic         os_last,
  // POLY read ports
  output logic         pr0_en,
  output logic [2:0]   pr0_sel,
  output logic [6:0]   pr0_addr,
  input  logic [127:0] pr0_rdata,
  output logic         pr1_en,
  output logic [2:0]   pr1_sel,
  output logic [6:0]   pr1_addr,
  input  logic [127:0] pr1_rdata,
  output logic         pr2_en,
  output logic [2:0]   pr2_sel,
  output logic [6:0]   pr2_addr,
  input  logic [127:0] pr2_rdata,
  // POLY write port
  output logic         pw_en,
  output logic [2:0]   pw_sel,
  output logic [6:0]   pw_addr,
  output logic [127:0] pw_wdata,
  // A read ports
  output logic         ar0_en,
  output logic [1:0]   ar0_sel,
  output logic [6:0]   ar0_addr,
  input  logic [79:0]  ar0_rdata,
  output logic         ar1_en,
  output logic [1:0]   ar1_sel,
  output logic [6:0]   ar1_addr,
  input  logic [79:0]  ar1_rdata,
  // CAND read port
  output logic         cr_en,
  output logic [2:0]   cr_sel,
  output logic [4:0]   cr_addr,
  input  logic [63:0]  cr_rdata,
  // CT pair read port
  output logic         ctr_en,
  output logic [7:0]   ctr_addr,
  input  logic [127:0] ctr_rdata
);

  // ------------------------------------------------------------------------------------------
  // constants / encodings
  // ------------------------------------------------------------------------------------------
  localparam logic [1:0] OP_NTTC = 2'd0, OP_NTTT = 2'd1, OP_INTT = 2'd2, OP_BMUL = 2'd3;
  localparam logic [2:0] PH_IDLE = 3'd0, PH_P1 = 3'd1, PH_P2 = 3'd2, PH_P3 = 3'd3,
                         PH_P4 = 3'd4, PH_P5 = 3'd5, PH_P67 = 3'd6, PH_P8 = 3'd7;
  // lane modes
  localparam logic [1:0] MD_CT = 2'd0, MD_GS = 2'd1, MD_MS = 2'd2;
  // operand source vectors
  localparam logic [2:0] SV_RD = 3'd0, SV_RD1 = 3'd1, SV_P1 = 3'd2, SV_CT = 3'd3, SV_P5 = 3'd4, SV_GV = 3'd5;
  // twiddle index kinds
  localparam logic [1:0] KT_NTT = 2'd0, KT_INTT = 2'd1, KT_CONST = 2'd2;

  typedef logic signed [15:0] coef_t;

  // event helper: pc == o + g*2^tl for some g < n  ->  {hit, g}
  function automatic logic [7:0] ev(input logic [10:0] pcv, input logic [10:0] o, input int tl,
                                    input logic [7:0] n);
    logic [10:0] df;
    logic [10:0] g;
    logic        hit;
    df  = pcv - o;
    g   = df >> tl;
    hit = (pcv >= o) && ((df & 11'((1 << tl) - 1)) == 11'd0) && (g < {3'd0, n});
    ev  = {hit, g[6:0]};
  endfunction

  // lane i of a butterfly with half-distance 2^k (k = 4 - dc): top input position in the group
  function automatic int lo_of(input int i, input int k);
    lo_of = ((i >> k) << (k + 1)) | (i & ((1 << k) - 1));
  endfunction
  // output position p of a group <- lane li, x (p[k] = 0) or y (p[k] = 1)
  function automatic int li_of(input int p, input int k);
    li_of = ((p >> (k + 1)) << k) | (p & ((1 << k) - 1));
  endfunction

  // insert a zero bit at position k
  function automatic logic [6:0] ins0(input logic [6:0] g, input logic [2:0] k);
    logic [6:0] msk;
    msk  = (7'd1 << k) - 7'd1;
    ins0 = ((g & ~msk) << 1) | (g & msk);
  endfunction

  // ------------------------------------------------------------------------------------------
  // command / state registers
  // ------------------------------------------------------------------------------------------
  logic [2:0]  ph;
  logic [10:0] pc;
  logic [2:0]  lay;
  logic        cur;
  logic [1:0]  c_op;
  logic        star;
  logic [3:0]  lgn;          // log2 N
  logic [1:0]  ds;           // 0: d=2, 1: d=4, 2: d=8
  logic [2:0]  c_src, c_dst, c_x0, c_x1, c_y0, c_y1, c_es;
  logic        c_ctp, c_xa, c_een, c_dstr;
  logic [2:0]  bcp;          // BMUL cycle-in-period
  logic [7:0]  bkw;          // BMUL period counter

  logic stall, adv;
  logic os_v_c, os_last_c;
  assign stall = os_v_c & ~os_ready;
  assign adv   = ~stall;

  // per-set sizes, latched at command accept
  logic [7:0] NG, NB, NW;    // groups (N/32), CAND blocks (N/128), words (N/8)
  logic [2:0] nLf;           // fused layers in P4/P5
  logic [2:0] s_last;        // last NTT layer done by P3
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin NG <= 8'd8; NB <= 8'd2; NW <= 8'd32; nLf <= 3'd3; s_last <= 3'd3; end
    else if (ph == PH_IDLE && cmd_valid) begin
      NG     <= (cmd_set <= 3'd1) ? 8'd8  : (cmd_set == 3'd2) ? 8'd16 : 8'd32;
      NB     <= (cmd_set <= 3'd1) ? 8'd2  : (cmd_set == 3'd2) ? 8'd4  : 8'd8;
      NW     <= (cmd_set <= 3'd1) ? 8'd32 : (cmd_set == 3'd2) ? 8'd64 : 8'd128;
      nLf    <= (cmd_set >= 3'd3) ? 3'd2 : 3'd3;
      s_last <= (cmd_set >= 3'd3) ? 3'd4 : 3'd3;
    end

  // BMUL period and constants
  logic [2:0] bP;
  assign bP = (ds == 2'd2) ? 3'd5 : (ds == 2'd1) ? 3'd3 : 3'd2;
  logic [2:0] bcz;           // zeta slot in the period
  assign bcz = (ds == 2'd2) ? 3'd4 : (ds == 2'd1) ? 3'd1 : 3'd0;
  logic [1:0] bKB, blag;
  assign bKB  = (ds == 2'd2) ? 2'd1 : (ds == 2'd1) ? 2'd2 : 2'd3;
  assign blag = (ds == 2'd2) ? 2'd1 : (ds == 2'd1) ? 2'd2 : 2'd3;

  // phase length
  logic [10:0] plen;
  always_comb begin
    case (ph)
      PH_P1:   plen = {NB, 2'b00} + 11'd8;
      PH_P2:   plen = {2'b0, NG, 1'b0} + 11'd4;
      PH_P3:   plen = {3'b0, NG} + 11'd5;
      PH_P4:   plen = {1'b0, NG, 2'b00} + 11'd3 + 11'(3 * nLf);
      PH_P5:   plen = {1'b0, NG, 2'b00} + 11'd1 + 11'(3 * nLf);
      PH_P67:  plen = {1'b0, NG, 2'b00} + 11'd10;
      PH_P8:   plen = 11'(bP) * ({3'b0, NW} + 11'(bKB)) + 11'd11;
      default: plen = 11'd1;
    endcase
  end
  logic plast;
  assign plast = (pc == plen - 11'd1);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ph <= PH_IDLE; pc <= '0; lay <= '0; cur <= 1'b0; done <= 1'b0;
      c_op <= '0; star <= 1'b0; lgn <= 4'd8; ds <= '0;
      c_src <= '0; c_dst <= '0; c_x0 <= '0; c_x1 <= '0; c_y0 <= '0; c_y1 <= '0; c_es <= '0;
      c_ctp <= 1'b0; c_xa <= 1'b0; c_een <= 1'b0; c_dstr <= 1'b0;
      bcp <= '0; bkw <= '0;
    end else begin
      done <= 1'b0;
      if (ph == PH_IDLE) begin
        if (cmd_valid) begin
          c_op <= cmd_op; star <= (cmd_set == 3'd4);
          lgn  <= (cmd_set <= 3'd1) ? 4'd8 : (cmd_set == 3'd2) ? 4'd9 : 4'd10;
          ds   <= (cmd_set <= 3'd1) ? 2'd0 : (cmd_set == 3'd2) ? 2'd1 : 2'd2;
          c_src <= cmd_src; c_dst <= cmd_dst; c_x0 <= cmd_x0_sel; c_x1 <= cmd_x1_sel;
          c_y0 <= cmd_y0_slot; c_y1 <= cmd_y1_slot; c_es <= cmd_e_slot;
          c_ctp <= cmd_ct_poly; c_xa <= cmd_x_from_a; c_een <= cmd_e_en; c_dstr <= cmd_dst_stream;
          pc <= '0; cur <= 1'b0; bcp <= '0; bkw <= '0;
          case (cmd_op)
            OP_NTTC: ph <= PH_P1;
            OP_NTTT: ph <= PH_P2;
            OP_INTT: ph <= PH_P5;
            default: ph <= PH_P8;
          endcase
        end
      end else if (adv) begin
        // BMUL counters
        if (bcp == bP - 3'd1) begin bcp <= '0; bkw <= bkw + 8'd1; end
        else bcp <= bcp + 3'd1;
        if (!plast) pc <= pc + 11'd1;
        else begin
          pc <= '0;
          case (ph)
            PH_P1: begin ph <= PH_P3; lay <= 3'd2; end
            PH_P2: begin ph <= PH_P3; lay <= 3'd1; end
            PH_P5: begin ph <= PH_P3; lay <= nLf; end
            PH_P3: begin
              cur <= ~cur;
              if (c_op == OP_INTT) begin
                if (lay == 3'd5) ph <= PH_P67; else lay <= lay + 3'd1;
              end else begin
                if (lay == s_last) ph <= PH_P4; else lay <= lay + 3'd1;
              end
            end
            default: begin ph <= PH_IDLE; done <= 1'b1; end
          endcase
        end
      end
    end
  end
  assign cmd_ready = (ph == PH_IDLE);
  assign busy      = (ph != PH_IDLE);

  // ------------------------------------------------------------------------------------------
  // working buffers
  // ------------------------------------------------------------------------------------------
  logic         bk_en   [2][2];
  logic         bk_we   [2][2];
  logic [4:0]   bk_addr [2][2];
  logic [255:0] bk_wd   [2][2];
  logic [255:0] bk_rd   [2][2];
  for (genvar b = 0; b < 2; b++) begin : g_buf
    for (genvar k = 0; k < 2; k++) begin : g_bank
      pau_bank u_bank (.clk(clk), .en(bk_en[b][k] & adv), .we(bk_we[b][k]), .addr(bk_addr[b][k]),
                       .wdata(bk_wd[b][k]), .rdata(bk_rd[b][k]));
    end
  end

  // ------------------------------------------------------------------------------------------
  // lanes
  // ------------------------------------------------------------------------------------------
  coef_t      lx [16];
  coef_t      ly [16];
  logic       ld_v  [16];
  coef_t      ld_m  [16];
  coef_t      ld_c  [16];
  logic [10:0] ld_w [16];
  logic       ld_ct [16];
  for (genvar i = 0; i < 16; i++) begin : g_lane
    pau_lane u_lane (.clk(clk), .rst_n(rst_n), .adv(adv), .star(star),
                     .ld_v(ld_v[i]), .ld_m(ld_m[i]), .ld_c(ld_c[i]), .ld_w(ld_w[i]), .ld_ct(ld_ct[i]),
                     .x(lx[i]), .y(ly[i]));
  end

  // shadow of the lane pipeline for the butterfly distance code (GVout mapping)
  logic       sh_opv, sh_s1v;
  logic [1:0] sh_dc0, sh_dc1, sh_dc2;
  logic       opl_v;
  logic [1:0] opl_dc;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin sh_opv <= 1'b0; sh_s1v <= 1'b0; sh_dc0 <= '0; sh_dc1 <= '0; sh_dc2 <= '0; end
    else if (adv) begin
      sh_opv <= opl_v; sh_s1v <= sh_opv;
      if (opl_v) sh_dc0 <= opl_dc;
      if (sh_opv) sh_dc1 <= sh_dc0;
      if (sh_s1v) sh_dc2 <= sh_dc1;
    end

  // lane results as a 32-coefficient group vector
  coef_t gv [32];
  // (case on the distance code with constant indices: 4:1 selection per coefficient)
  always_comb begin
    for (int p = 0; p < 32; p++) begin
      case (sh_dc2)
        2'd0:    gv[p] = ((p >> 4) & 1) ? ly[li_of(p, 4)] : lx[li_of(p, 4)];
        2'd1:    gv[p] = ((p >> 3) & 1) ? ly[li_of(p, 3)] : lx[li_of(p, 3)];
        2'd2:    gv[p] = ((p >> 2) & 1) ? ly[li_of(p, 2)] : lx[li_of(p, 2)];
        default: gv[p] = ((p >> 1) & 1) ? ly[li_of(p, 1)] : lx[li_of(p, 1)];
      endcase
    end
  end

  // ------------------------------------------------------------------------------------------
  // staging register G (512 bit)
  // ------------------------------------------------------------------------------------------
  logic [511:0] G;

  // ------------------------------------------------------------------------------------------
  // NTT / INTT phase decode
  // ------------------------------------------------------------------------------------------
  // Decode outputs with suffix _d are computed one cycle ahead (event offsets - 1) and registered;
  // the registered copies (no suffix) are valid in the cycle of the event.
  logic [2:0] opl_src, opl_src_d;
  logic       opl_un, opl_un_d;          // unary map (lane i <- sv[i], a = 0)
  logic [1:0] opl_mode, opl_mode_d;
  logic [1:0] opl_kt_d;
  logic [2:0] opl_s_d;
  logic [6:0] opl_kc_d;
  logic       opl_inv_d;
  logic [5:0] opl_w_d;                   // first word of the group (t = 16*W + lo)
  logic       opl_buf, opl_par, opl_buf_d, opl_par_d;
  logic [7:0] opl_g, opl_g_d;            // P1: {b, h}
  logic       opl_v_d;
  logic [1:0] opl_dc_d;
  // G load controls
  logic       gl_p1, gl_ct, gl_p5, gl_gv, gl_ly;
  logic       gl_p1_d, gl_ct_d, gl_p5_d, gl_gv_d, gl_ly_d;
  logic [3:0] gl_idx, gl_idx_d;
  // pw from G (NTT)
  logic       npw_en_d;
  logic [6:0] npw_addr_d;
  logic [1:0] npw_q_d;
  // stream
  logic       nos_v_d, nos_last_d;
  logic       nos_q_d;
  // bank requests: group/single read (this cycle) or write (registered)
  logic       brd_v, brd_buf, brd_single, brd_p, bwr_v, bwr_buf, bwr_single;
  logic       bwr_v_d, bwr_buf_d, bwr_single_d;
  logic [5:0] brd_w, brd_w2, bwr_w, bwr_w2, bwr_w_d, bwr_w2_d;
  logic       bwr_gvhi, bwr_gvhi_d;      // single write uses gv[16..31]

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      opl_v <= 1'b0; gl_p1 <= 1'b0; gl_ct <= 1'b0; gl_p5 <= 1'b0; gl_gv <= 1'b0; gl_ly <= 1'b0; bwr_v <= 1'b0;
    end else if (adv) begin
      opl_v <= opl_v_d; gl_p1 <= gl_p1_d; gl_ct <= gl_ct_d; gl_p5 <= gl_p5_d; gl_gv <= gl_gv_d; gl_ly <= gl_ly_d;
      bwr_v <= bwr_v_d;
    end
  always_ff @(posedge clk) if (adv) begin
    opl_src <= opl_src_d; opl_un <= opl_un_d; opl_mode <= opl_mode_d; opl_buf <= opl_buf_d;
    opl_par <= opl_par_d; opl_g <= opl_g_d; opl_dc <= opl_dc_d; gl_idx <= gl_idx_d;
    bwr_buf <= bwr_buf_d; bwr_single <= bwr_single_d; bwr_w <= bwr_w_d; bwr_w2 <= bwr_w2_d; bwr_gvhi <= bwr_gvhi_d;
  end

  logic       ntt_cr_en, ntt_ctr_en, ntt_pr0_en;
  logic [4:0] ntt_cr_addr;
  logic [7:0] ntt_ctr_addr;
  logic [6:0] ntt_pr0_addr;

  // layer geometry for P3
  logic [3:0] p3_dl;           // log2 of the butterfly distance in coefficients
  assign p3_dl = (c_op == OP_INTT) ? (lgn - 4'd7 + {1'b0, lay}) : (lgn - 4'd1 - {1'b0, lay});

  always_comb begin
    logic [7:0] e, e2;
    logic [6:0] g, wv;
    logic [2:0] s;
    logic [3:0] dl;
    opl_v_d = 1'b0; opl_src_d = SV_RD; opl_un_d = 1'b0; opl_mode_d = MD_CT; opl_kt_d = KT_NTT; opl_s_d = '0;
    opl_kc_d = '0; opl_inv_d = 1'b0; opl_w_d = '0; opl_buf_d = 1'b0; opl_par_d = 1'b0; opl_dc_d = 2'd0; opl_g_d = '0;
    gl_p1_d = 1'b0; gl_ct_d = 1'b0; gl_p5_d = 1'b0; gl_gv_d = 1'b0; gl_ly_d = 1'b0; gl_idx_d = '0;
    npw_en_d = 1'b0; npw_addr_d = '0; npw_q_d = '0;
    nos_v_d = 1'b0; nos_last_d = 1'b0; nos_q_d = 1'b0;
    brd_v = 1'b0; brd_buf = 1'b0; brd_single = 1'b0; brd_w = '0; brd_w2 = '0; brd_p = 1'b0;
    bwr_v_d = 1'b0; bwr_buf_d = 1'b0; bwr_single_d = 1'b0; bwr_w_d = '0; bwr_w2_d = '0; bwr_gvhi_d = 1'b0;
    ntt_cr_en = 1'b0; ntt_cr_addr = '0; ntt_ctr_en = 1'b0; ntt_ctr_addr = '0;
    ntt_pr0_en = 1'b0; ntt_pr0_addr = '0;
    case (ph)
      // ---------------- P1: CAND -> L0 (LUT) + L1 (lanes) -> BUF0
      PH_P1: begin
        e = ev(pc, 11'd0, 0, {NB[5:0], 2'b00});
        if (e[7]) begin
          ntt_cr_en = 1'b1;
          ntt_cr_addr = 5'(e[6:2] + e[1:0] * NB[4:0]);
        end
        e = ev(pc, 11'd0, 0, {NB[5:0], 2'b00});
        if (e[7]) begin gl_p1_d = 1'b1; gl_idx_d = {1'b0, e[2], e[1:0]}; end
        e = ev(pc, 11'd4, 0, {NB[5:0], 2'b00});
        if (e[7]) begin
          opl_v_d = 1'b1; opl_src_d = SV_P1; opl_g_d = e; opl_dc_d = 2'd0; opl_mode_d = MD_CT;
          opl_kt_d = KT_CONST; opl_kc_d = e[0] ? 7'd3 : 7'd2;
        end
        e = ev(pc, 11'd7, 0, {NB[5:0], 2'b00});
        if (e[7]) begin
          bwr_v_d = 1'b1; bwr_buf_d = 1'b0;
          // W = pairsel*N/32 + 2b + half ; W' = W + N/64
          bwr_w_d  = 6'((e[0] ? NG : 8'd0) + {e[6:2], 1'b0} + e[1]);
          bwr_w2_d = 6'(bwr_w_d + (NG >> 1));
        end
      end
      // ---------------- P2: CT bytes -> L0 (lanes) -> BUF0
      PH_P2: begin
        e = ev(pc, 11'd0, 1, NG);
        if (e[7]) begin ntt_ctr_en = 1'b1; ntt_ctr_addr = (c_ctp ? {NG[6:0], 1'b0} : 8'd0) + e[6:0]; gl_ct_d = 1'b1; end
        e = ev(pc, 11'd1, 1, NG);
        if (e[7]) begin
          ntt_ctr_en = 1'b1; ntt_ctr_addr = (c_ctp ? {NG[6:0], 1'b0} : 8'd0) + NG + e[6:0];
        end
        e = ev(pc, 11'd1, 1, NG);
        if (e[7]) begin
          opl_v_d = 1'b1; opl_src_d = SV_CT; opl_dc_d = 2'd0; opl_mode_d = MD_CT; opl_kt_d = KT_CONST; opl_kc_d = 7'd1;
        end
        e = ev(pc, 11'd4, 1, NG);
        if (e[7]) begin bwr_v_d = 1'b1; bwr_buf_d = 1'b0; bwr_w_d = e[5:0]; bwr_w2_d = 6'(e[6:0] + NG); end
      end
      // ---------------- P3: one layer BUF[cur] -> BUF[~cur]
      PH_P3: begin
        dl = p3_dl;
        e = ev(pc, 11'd0, 0, NG);
        e2 = ev(pc, 11'd1, 0, NG);
        // read
        g = e[6:0];
        if (dl >= 4'd4) begin wv = ins0(g, 3'(dl - 4'd4)); end else wv = {g[5:0], 1'b0};
        if (e[7]) begin
          brd_v = 1'b1; brd_buf = cur; brd_w = wv[5:0]; brd_p = ^g[5:0];
          brd_w2 = (dl >= 4'd4) ? 6'(wv | (7'd1 << (dl - 4'd4))) : 6'(wv | 7'd1);
        end
        // operand load
        g = e2[6:0];
        if (dl >= 4'd4) begin wv = ins0(g, 3'(dl - 4'd4)); end else wv = {g[5:0], 1'b0};
        if (e2[7]) begin
          opl_v_d = 1'b1; opl_src_d = SV_RD; opl_buf_d = cur; opl_par_d = ^wv[5:0]; opl_w_d = wv[5:0];
          opl_dc_d = (dl >= 4'd4) ? 2'd0 : 2'(4'd4 - dl);
          opl_mode_d = (c_op == OP_INTT) ? MD_GS : MD_CT;
          opl_kt_d   = (c_op == OP_INTT) ? KT_INTT : KT_NTT;
          opl_inv_d  = (c_op == OP_INTT);
          opl_s_d    = lay;
        end
        // write
        e = ev(pc, 11'd4, 0, NG);
        g = e[6:0];
        if (dl >= 4'd4) begin wv = ins0(g, 3'(dl - 4'd4)); end else wv = {g[5:0], 1'b0};
        if (e[7]) begin
          bwr_v_d = 1'b1; bwr_buf_d = ~cur; bwr_w_d = wv[5:0];
          bwr_w2_d = (dl >= 4'd4) ? 6'(wv + (7'd1 << (dl - 4'd4))) : 6'(wv + 7'd1);
        end
      end
      // ---------------- P4: fused last NTT layers -> POLY
      PH_P4: begin
        e = ev(pc, 11'd0, 2, NG);
        if (e[7]) begin brd_v = 1'b1; brd_buf = cur; brd_w = {e[4:0], 1'b0}; brd_w2 = {e[4:0], 1'b1}; brd_p = ^e[4:0]; end
        for (int l = 0; l < 3; l++) begin
          e = ev(pc, 11'(1 + 3 * l), 2, NG);
          if (e[7] && (3'(l) < nLf)) begin
            s = s_last + 3'd1 + 3'(l);
            dl = lgn - 4'd1 - {1'b0, s};
            opl_v_d = 1'b1; opl_src_d = (l == 0) ? SV_RD : SV_GV; opl_buf_d = cur; opl_par_d = ^e[4:0];
            opl_w_d = {e[4:0], 1'b0}; opl_dc_d = 2'(4'd4 - dl); opl_mode_d = MD_CT; opl_kt_d = KT_NTT; opl_s_d = s;
          end
        end
        e = ev(pc, 11'd1 + 11'(3 * nLf), 2, NG);
        if (e[7]) gl_gv_d = 1'b1;
        e = ev(pc, 11'd2 + 11'(3 * nLf), 0, {NG[5:0], 2'b00});
        if (e[7]) begin npw_en_d = 1'b1; npw_addr_d = e[6:0]; npw_q_d = e[1:0]; end
      end
      // ---------------- P5: POLY -> fused first INTT layers -> BUF0
      PH_P5: begin
        e = ev(pc, 11'd0, 0, {NG[5:0], 2'b00});
        if (e[7]) begin ntt_pr0_en = 1'b1; ntt_pr0_addr = e[6:0]; end
        e = ev(pc, 11'd0, 0, {NG[5:0], 2'b00});
        if (e[7] && (e[1:0] != 2'd3)) begin gl_p5_d = 1'b1; gl_idx_d = {2'b0, e[1:0]}; end
        for (int l = 0; l < 3; l++) begin
          e = ev(pc, 11'(3 + 3 * l), 2, NG);
          if (e[7] && (3'(l) < nLf)) begin
            dl = lgn - 4'd7 + 4'(l);
            opl_v_d = 1'b1; opl_src_d = (l == 0) ? SV_P5 : SV_GV; opl_w_d = {e[4:0], 1'b0};
            opl_dc_d = 2'(4'd4 - dl); opl_mode_d = MD_GS; opl_kt_d = KT_INTT; opl_inv_d = 1'b1; opl_s_d = 3'(l);
          end
        end
        e = ev(pc, 11'd3 + 11'(3 * nLf), 2, NG);
        if (e[7]) begin bwr_v_d = 1'b1; bwr_buf_d = 1'b0; bwr_w_d = {e[4:0], 1'b0}; bwr_w2_d = {e[4:0], 1'b1}; end
      end
      // ---------------- P67: INTT last layer + scaling, streamed
      PH_P67: begin
        // P6 (groups W = g, W' = g + NG)
        e = ev(pc, 11'd0, 1, NG);
        if (e[7]) begin brd_v = 1'b1; brd_buf = cur; brd_w = e[5:0]; brd_w2 = 6'(e[6:0] | NG); brd_p = ^e[5:0]; end
        e = ev(pc, 11'd1, 1, NG);
        if (e[7]) begin
          opl_v_d = 1'b1; opl_src_d = SV_RD; opl_buf_d = cur; opl_par_d = ^e[5:0]; opl_w_d = e[5:0]; opl_dc_d = 2'd0;
          opl_mode_d = MD_GS; opl_kt_d = KT_CONST; opl_kc_d = 7'd126; opl_inv_d = 1'b1;
        end
        e = ev(pc, 11'd4, 1, NG);
        if (e[7]) begin
          bwr_v_d = 1'b1; bwr_buf_d = ~cur; bwr_single_d = 1'b1; bwr_gvhi_d = 1'b1; bwr_w_d = 6'(e[6:0] + NG);
          opl_v_d = 1'b1; opl_src_d = SV_GV; opl_un_d = 1'b1; opl_dc_d = 2'd0; opl_mode_d = MD_MS;
          opl_kt_d = KT_CONST; opl_kc_d = 7'd127; opl_inv_d = 1'b1;
        end
        e = ev(pc, 11'd7, 1, NG);
        if (e[7]) gl_ly_d = 1'b1;
        e = ev(pc, 11'd8, 0, {NG[6:0], 1'b0});
        if (e[7]) begin nos_v_d = 1'b1; nos_q_d = e[0]; end
        // P7 (words g + NG of BUF[~cur]), offset 2NG+3
        e = ev(pc, {2'b0, NG, 1'b0} + 11'd4, 1, NG);
        if (e[7]) begin brd_v = 1'b1; brd_buf = ~cur; brd_single = 1'b1; brd_w = 6'(e[6:0] | NG); brd_p = ~^e[5:0]; end
        e = ev(pc, {2'b0, NG, 1'b0} + 11'd5, 1, NG);
        if (e[7]) begin
          wv = 7'(e[6:0] + NG);
          opl_v_d = 1'b1; opl_src_d = SV_RD1; opl_buf_d = ~cur; opl_par_d = ^wv[5:0]; opl_un_d = 1'b1; opl_dc_d = 2'd0;
          opl_mode_d = MD_MS; opl_kt_d = KT_CONST; opl_kc_d = 7'd127; opl_inv_d = 1'b1;
        end
        e = ev(pc, {2'b0, NG, 1'b0} + 11'd8, 1, NG);
        if (e[7]) gl_ly_d = 1'b1;
        e = ev(pc, {2'b0, NG, 1'b0} + 11'd9, 0, {NG[6:0], 1'b0});
        if (e[7]) begin nos_v_d = 1'b1; nos_q_d = e[0]; nos_last_d = (e[6:0] == 7'({NG[6:0], 1'b0} - 8'd1)); end
      end
      default: ;
    endcase
  end

  // bank read data registered once (data of a read at cycle t is used at t + 2)
  logic         rbuf_d;
  logic [255:0] bkr [2];
  always_ff @(posedge clk) if (adv) begin
    rbuf_d <= brd_buf;
    for (int k = 0; k < 2; k++) bkr[k] <= bk_rd[rbuf_d][k];
  end

  // bank port drive
  always_comb begin
    for (int b = 0; b < 2; b++)
      for (int k = 0; k < 2; k++) begin
        bk_en[b][k] = 1'b0; bk_we[b][k] = 1'b0; bk_addr[b][k] = '0;
        // write data shared by both buffers: the bank of word W gets the low (or single) half
        for (int i = 0; i < 16; i++)
          bk_wd[b][k][16*i +: 16] = ((k == int'(^bwr_w)) && !bwr_gvhi) ? gv[i] : gv[16 + i];
      end
    if (brd_v) begin
      bk_en[brd_buf][brd_p] = 1'b1; bk_addr[brd_buf][brd_p] = brd_w[5:1];
      if (!brd_single) begin bk_en[brd_buf][~brd_p] = 1'b1; bk_addr[brd_buf][~brd_p] = brd_w2[5:1]; end
    end
    if (bwr_v) begin
      bk_en[bwr_buf][^bwr_w] = 1'b1; bk_we[bwr_buf][^bwr_w] = 1'b1; bk_addr[bwr_buf][^bwr_w] = bwr_w[5:1];
      if (!bwr_single) begin
        bk_en[bwr_buf][^bwr_w2] = 1'b1; bk_we[bwr_buf][^bwr_w2] = 1'b1; bk_addr[bwr_buf][^bwr_w2] = bwr_w2[5:1];
      end
    end
  end

  // ------------------------------------------------------------------------------------------
  // operand source vector (NTT path)
  // ------------------------------------------------------------------------------------------
  coef_t sv [32];
  always_comb begin
    logic [255:0] blo, bhi;
    logic [255:0] gs;
    int j;
    blo = bkr[opl_par];
    bhi = bkr[~opl_par];
    gs  = opl_g[2] ? G[511:256] : G[255:0];
    for (int i = 0; i < 32; i++) sv[i] = '0;
    case (opl_src)
      SV_RD: for (int i = 0; i < 16; i++) begin sv[i] = blo[16*i +: 16]; sv[16+i] = bhi[16*i +: 16]; end
      SV_RD1: for (int i = 0; i < 16; i++) sv[i] = blo[16*i +: 16];
      SV_P1: for (int i = 0; i < 16; i++) begin
        // opl_g = {b, h}: h[0] = pair select, h[1] = half
        logic [1:0] c0, c1, c2, c3;
        c0 = opl_g[1] ? gs[0*64 + 2*(16 + i) +: 2] : gs[0*64 + 2*i +: 2];
        c1 = opl_g[1] ? gs[1*64 + 2*(16 + i) +: 2] : gs[1*64 + 2*i +: 2];
        c2 = opl_g[1] ? gs[2*64 + 2*(16 + i) +: 2] : gs[2*64 + 2*i +: 2];
        c3 = opl_g[1] ? gs[3*64 + 2*(16 + i) +: 2] : gs[3*64 + 2*i +: 2];
        sv[i]      = p1_lut({star, opl_g[0], c2, c0});
        sv[16 + i] = p1_lut({star, opl_g[0], c3, c1});
      end
      SV_CT: for (int i = 0; i < 16; i++) begin
        sv[i] = {8'd0, G[8*i +: 8]}; sv[16+i] = {8'd0, ctr_rdata[8*i +: 8]};
      end
      SV_P5: begin
        for (int i = 0; i < 24; i++) sv[i] = G[16*i +: 16];
        for (int i = 0; i < 8; i++)  sv[24+i] = pr0_rdata[16*i +: 16];
      end
      SV_GV: for (int i = 0; i < 32; i++) sv[i] = gv[i];
      default: ;
    endcase
  end

  // ------------------------------------------------------------------------------------------
  // twiddle ROM (8 banks) and per-lane twiddle index
  // ------------------------------------------------------------------------------------------
  // The table row and the per-lane bank are selected one cycle ahead and registered.
  logic [6:0]      lk_d [16];     // per-lane table index (NTT, next cycle)
  logic [2:0]      lsel_d [16], lsel [16];
  logic            tw_inv_d, tw_inv;
  logic [3:0]      tw_row_d, tw_row;
  logic [7:0][9:0] tw;
  pau_tw_rom u_rom (.tbl({star, tw_inv}), .row(tw_row), .tw(tw));

  // BMUL side (declared here, driven below)
  logic            bm_mode;
  logic [6:0]      bm_lk_d [16];
  assign bm_mode = (ph == PH_P8);

  always_comb begin
    for (int i = 0; i < 16; i++) begin
      logic [4:0] lo;
      logic [9:0] t;
      case (opl_dc_d)
        2'd0:    lo = 5'(lo_of(i, 4));
        2'd1:    lo = 5'(lo_of(i, 3));
        2'd2:    lo = 5'(lo_of(i, 2));
        default: lo = 5'(lo_of(i, 1));
      endcase
      t = {opl_w_d, 4'b0} | 10'(lo);
      case (opl_kt_d)
        // fields are bit-disjoint (t = 16W | lo, t >> sh < 2^s): the additions of the reference are ORs
        KT_NTT:  lk_d[i] = 7'((8'd1 << opl_s_d) | (t >> (lgn - {1'b0, opl_s_d})));
        KT_INTT: lk_d[i] = 7'((8'd128 - (8'd1 << (3'd7 - opl_s_d))) | (t >> (lgn - 4'd6 + {1'b0, opl_s_d})));
        default: lk_d[i] = opl_kc_d;
      endcase
      lsel_d[i] = bm_mode ? bm_lk_d[i][2:0] : lk_d[i][2:0];
    end
    tw_inv_d = bm_mode ? 1'b0 : opl_inv_d;
    tw_row_d = bm_mode ? bm_lk_d[14][6:3] : lk_d[14][6:3];
  end
  always_ff @(posedge clk) if (adv) begin
    tw_inv <= tw_inv_d; tw_row <= tw_row_d;
    for (int i = 0; i < 16; i++) lsel[i] <= lsel_d[i];
  end

  // ------------------------------------------------------------------------------------------
  // NTT-path lane operands
  // ------------------------------------------------------------------------------------------
  // butterfly inputs a (top) and b (bottom) of lane i
  coef_t      n_a [16], n_b [16];
  logic [10:0] n_w [16];
  always_comb begin
    for (int i = 0; i < 16; i++) begin
      if (opl_un) begin n_a[i] = '0; n_b[i] = sv[i]; end
      else
        case (opl_dc)
          2'd0:    begin n_a[i] = sv[lo_of(i, 4)]; n_b[i] = sv[lo_of(i, 4) + 16]; end
          2'd1:    begin n_a[i] = sv[lo_of(i, 3)]; n_b[i] = sv[lo_of(i, 3) + 8];  end
          2'd2:    begin n_a[i] = sv[lo_of(i, 2)]; n_b[i] = sv[lo_of(i, 2) + 4];  end
          default: begin n_a[i] = sv[lo_of(i, 1)]; n_b[i] = sv[lo_of(i, 1) + 2];  end
        endcase
      n_w[i] = {1'b0, tw[lsel[i]]};
    end
  end

  // ------------------------------------------------------------------------------------------
  // BMUL (P8)
  // ------------------------------------------------------------------------------------------
  // event helper on (bcp, bkw): word k with P*(k+KB) + o == now  ->  {hit, k}.  KB = 1/2/3 (d8/d4/d2):
  // every event of word 0 happens at cycle >= 1 of the phase, so all events can be decoded one cycle ahead.
  function automatic logic [8:0] bev(input logic [1:0] dsv, input int o, input logic [2:0] cpv,
                                     input logic [7:0] kwv, input logic [7:0] nw);
    int pp, kb, om, ofs;
    logic signed [9:0] k;
    pp  = (dsv == 2'd2) ? 5 : (dsv == 2'd1) ? 3 : 2;
    kb  = (dsv == 2'd2) ? 1 : (dsv == 2'd1) ? 2 : 3;
    om  = ((o % pp) + pp) % pp;
    ofs = (o - om) / pp;
    k   = $signed({2'b0, kwv}) - 10'(kb) - 10'(ofs);
    bev = {(int'(cpv) == om) && (k >= 0) && (k < $signed({2'b0, nw})), k[7:0]};
  endfunction

  function automatic logic [8:0] bevd(input logic [1:0] dsv, input int o2, input int o4, input int o8,
                                      input logic [2:0] cpv, input logic [7:0] kwv, input logic [7:0] nw);
    case (dsv)
      2'd2:    bevd = bev(2'd2, o8, cpv, kwv, nw);
      2'd1:    bevd = bev(2'd1, o4, cpv, kwv, nw);
      default: bevd = bev(2'd0, o2, cpv, kwv, nw);
    endcase
  endfunction

  // unguarded variant (slot hit regardless of k range); all modulo operands are constants
  function automatic int cmod(input int o, input int pp);
    cmod = ((o % pp) + pp) % pp;
  endfunction
  function automatic logic bhit(input logic [1:0] dsv, input int o2, input int o4, input int o8,
                                input logic [2:0] cpv);
    case (dsv)
      2'd2:    bhit = (cpv == 3'(cmod(o8, 5)));
      2'd1:    bhit = (cpv == 3'(cmod(o4, 3)));
      default: bhit = (cpv == 3'(cmod(o2, 2)));
    endcase
  endfunction

  // operand registers
  coef_t      by0 [8], by1 [8], be [8];
  logic [9:0] bx0 [8], bx1 [8];
  coef_t      bx1s [8];
  // results file (lane-pair sums), V (low part + E) and H (high part) of finished words
  logic signed [12:0] rs [5][8];   // lane-pair sums, |rs| <= 2*1151
  logic signed [17:0] v1 [8], v2 [8];
  coef_t              bh [8];
  logic signed [17:0] sm [8];     // V +- Z
  logic signed [14:0] hf [4];     // half word after the first modular fold

  // next state and the state two cycles ahead
  logic [2:0] bcn, bcn2;
  logic [7:0] bkn, bkn2;
  assign bcn  = (bcp == bP - 3'd1) ? 3'd0 : bcp + 3'd1;
  assign bkn  = (bcp == bP - 3'd1) ? bkw + 8'd1 : bkw;
  assign bcn2 = (bcn == bP - 3'd1) ? 3'd0 : bcn + 3'd1;
  assign bkn2 = (bcn == bP - 3'd1) ? bkn + 8'd1 : bkn;
  logic signed [9:0] bkp2, bkz2;   // product word / zeta word of the operands loaded next cycle
  assign bkp2 = $signed({2'b0, bkn2}) - $signed({8'b0, bKB});
  assign bkz2 = bkp2 - $signed({8'b0, blag});

  // registered decode (computed from the next state; valid in the cycle of the event)
  logic [8:0] ev_rx1, ev_rxy, ev_cxy, ev_re;
  logic       hit_be, hit_f, hit_s, hit_c1, hit_c2, hit_c3;
  logic       bkp_ok, bkz_ok;           // product / zeta operands loaded this cycle are valid
  logic [9:0] soh;                       // one-hot slot of the operands loaded this cycle
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      ev_rx1 <= '0; ev_rxy <= '0; ev_cxy <= '0; ev_re <= '0;
      hit_be <= 1'b0; hit_f <= 1'b0; hit_s <= 1'b0; hit_c1 <= 1'b0; hit_c2 <= 1'b0; hit_c3 <= 1'b0;
      bkp_ok <= 1'b0; bkz_ok <= 1'b0; soh <= '0;
    end else if (adv) begin
      if (bm_mode) begin
        ev_rx1 <= bevd(ds, -4, -4, -4, bcn, bkn, NW);
        ev_rxy <= bevd(ds, -3, -3, -3, bcn, bkn, NW);
        ev_cxy <= bevd(ds, -2, -2, -2, bcn, bkn, NW);
        ev_re  <= bevd(ds, 2, 1, 3, bcn, bkn, NW);
        hit_be <= bhit(ds, 3, 2, 4, bcn);
        hit_f  <= bhit(ds, 4, 5, 7, bcn);
        hit_s  <= bhit(ds, 8, 9, 11, bcn);
        hit_c1 <= bhit(ds, 9, 10, 12, bcn);
        hit_c2 <= bhit(ds, 10, 11, 13, bcn);
        hit_c3 <= bhit(ds, 11, 12, 14, bcn);
        bkp_ok <= (bkp2 >= 0) && (bkp2 < $signed({2'b0, NW}));
        bkz_ok <= (bkz2 >= 0) && (bkz2 < $signed({2'b0, NW})) && (bcn2 == bcz);
        soh    <= (ds == 2'd2) ? (10'd1 << bcn2) : (ds == 2'd1) ? (10'd32 << bcn2) : (10'd256 << bcn2);
      end else begin
        ev_rx1 <= '0; ev_rxy <= '0; ev_cxy <= '0; ev_re <= '0;
        hit_be <= 1'b0; hit_f <= 1'b0; hit_s <= 1'b0; hit_c1 <= 1'b0; hit_c2 <= 1'b0; hit_c3 <= 1'b0;
        bkp_ok <= 1'b0; bkz_ok <= 1'b0; soh <= '0;
      end
    end

  // zeta twiddle selection (registered with the NTT twiddle selection)
  always_comb
    for (int l = 0; l < 16; l++) begin
      logic [3:0] zl;
      logic [6:0] iz;
      case (ds)
        2'd2:    begin zl = bm_zlane(2, l); iz = bkz2[7:1]; end
        2'd1:    begin zl = bm_zlane(1, l); iz = bkz2[6:0]; end
        default: begin zl = bm_zlane(0, l); iz = 7'({bkz2[5:0], 1'b0} + zl[2]); end
      endcase
      bm_lk_d[l] = 7'd64 + iz;
    end

  // external read port drive
  always_comb begin
    pr0_en = 1'b0; pr0_sel = c_y0; pr0_addr = '0;
    pr1_en = 1'b0; pr1_sel = c_y1; pr1_addr = '0;
    pr2_en = 1'b0; pr2_sel = c_x0; pr2_addr = '0;
    ar0_en = 1'b0; ar0_sel = c_x0[1:0]; ar0_addr = '0;
    ar1_en = 1'b0; ar1_sel = c_x1[1:0]; ar1_addr = '0;
    cr_en  = ntt_cr_en & adv;  cr_sel = c_src; cr_addr = ntt_cr_addr;
    ctr_en = ntt_ctr_en & adv; ctr_addr = ntt_ctr_addr;
    if (bm_mode) begin
      if (ev_rxy[8]) begin
        pr0_en = 1'b1; pr0_sel = c_y0; pr0_addr = ev_rxy[6:0];
        pr1_en = 1'b1; pr1_sel = c_y1; pr1_addr = ev_rxy[6:0];
        if (c_xa) begin
          ar0_en = 1'b1; ar0_addr = ev_rxy[6:0];
          ar1_en = 1'b1; ar1_addr = ev_rxy[6:0];
        end else begin
          pr2_en = 1'b1; pr2_sel = c_x0; pr2_addr = ev_rxy[6:0];
        end
      end
      if (ev_rx1[8] && !c_xa) begin pr0_en = 1'b1; pr0_sel = c_x1; pr0_addr = ev_rx1[6:0]; end
      if (ev_re[8] && c_een)  begin pr1_en = 1'b1; pr1_sel = c_es; pr1_addr = ev_re[6:0]; end
    end else begin
      pr0_en = ntt_pr0_en; pr0_sel = c_src; pr0_addr = ntt_pr0_addr;
    end
    pr0_en = pr0_en & adv; pr1_en = pr1_en & adv; pr2_en = pr2_en & adv;
    ar0_en = ar0_en & adv; ar1_en = ar1_en & adv;
  end

  // operand capture (A values are canonical by definition: non-Star < 256, Star < 769)
  always_ff @(posedge clk) if (adv && bm_mode) begin
    if (ev_rxy[8] && !c_xa)
      for (int i = 0; i < 8; i++) bx1s[i] <= pr0_rdata[16*i +: 16];
    if (ev_cxy[8])
      for (int i = 0; i < 8; i++) begin
        by0[i] <= pr0_rdata[16*i +: 16];
        by1[i] <= pr1_rdata[16*i +: 16];
        bx0[i] <= c_xa ? ar0_rdata[10*i +: 10] : xcanon(pr2_rdata[16*i +: 16], star);
        bx1[i] <= c_xa ? ar1_rdata[10*i +: 10] : xcanon(bx1s[i], star);
      end
    if (hit_be)
      for (int i = 0; i < 8; i++) be[i] <= c_een ? coef_t'(pr1_rdata[16*i +: 16]) : 16'sd0;
  end

  // slot operands: AND-OR selection over the one-hot slot (soh bit = ds code * slots + c)
  function automatic bslot_t sl_of(input int j, input int m);
    if (j < 5)      sl_of = bm_slot(2, j, m);
    else if (j < 8) sl_of = bm_slot(1, j - 5, m);
    else            sl_of = bm_slot(0, j - 8, m);
  endfunction

  logic       b_v [16], b_z [16];
  coef_t      b_ya [16], b_yb [16], b_zh [16];
  logic [10:0] b_w [16];
  always_comb begin
    for (int l = 0; l < 16; l++) begin
      bslot_t sl;
      coef_t ya, yb, zh;
      logic [9:0] xa, xb;
      logic is_c, is_s, is_z, zv;
      logic [3:0] z2, z4, z8;
      ya = '0; yb = '0; xa = '0; xb = '0; is_c = 1'b0; is_s = 1'b0; is_z = 1'b0;
      for (int j = 0; j < 10; j++) begin
        sl = sl_of(j, l / 2);
        if (sl.typ == 2'd1 || sl.typ == 2'd2) begin
          ya = ya | ({16{soh[j]}} & ((l % 2 == 0) ? by0[sl.i] : by1[sl.i]));
          xa = xa | ({10{soh[j]}} & ((l % 2 == 0) ? bx0[sl.i] : bx1[sl.i]));
        end
        if (sl.typ == 2'd2) begin
          yb = yb | ({16{soh[j]}} & ((l % 2 == 0) ? by0[sl.j] : by1[sl.j]));
          xb = xb | ({10{soh[j]}} & ((l % 2 == 0) ? bx0[sl.j] : bx1[sl.j]));
        end
        if (sl.typ == 2'd1) is_c = is_c | soh[j];
        if (sl.typ == 2'd2) is_s = is_s | soh[j];
        if (sl.typ == 2'd3) is_z = is_z | soh[j];
      end
      z8 = bm_zlane(2, l); z4 = bm_zlane(1, l); z2 = bm_zlane(0, l);
      case (ds)
        2'd2:    begin zv = z8[3]; zh = bh[z8[2:0]]; end
        2'd1:    begin zv = z4[3]; zh = bh[z4[2:0]]; end
        default: begin zv = z2[3]; zh = bh[z2[2:0]]; end
      endcase
      b_v[l] = ((is_c | is_s) & bkp_ok) | (is_z & zv & bkz_ok);
      b_ya[l] = ya;
      b_yb[l] = is_s ? yb : '0;
      b_zh[l] = zh;
      b_z[l]  = is_z;
      b_w[l] = is_s ? ({1'b0, xa} + {1'b0, xb}) : {1'b0, (is_c ? xa : tw[lsel[l]])};
    end
  end

  // lane operand mux with one shared pre-adder pair per lane:
  //   NTT CT: m = b, c = a;  GS: m = a - b, c = a + b;  MS: m = b (a = 0), c = 0
  //   BMUL: m = ya + yb (S slot) / ya (C slot, yb = 0) / zh (zeta slot)
  always_comb begin
    for (int i = 0; i < 16; i++) begin
      coef_t pp, qq, ss, dd;
      pp = bm_mode ? b_ya[i] : n_a[i];
      qq = bm_mode ? b_yb[i] : n_b[i];
      ss = pp + qq;
      dd = pp - qq;
      if (bm_mode) begin
        ld_v[i] = b_v[i]; ld_m[i] = b_z[i] ? b_zh[i] : ss; ld_c[i] = '0; ld_w[i] = b_w[i]; ld_ct[i] = 1'b0;
      end else begin
        ld_v[i]  = opl_v;
        ld_m[i]  = (opl_mode == MD_GS) ? dd : n_b[i];
        ld_c[i]  = (opl_mode == MD_CT) ? n_a[i] : (opl_mode == MD_GS) ? ss : '0;
        ld_w[i]  = n_w[i];
        ld_ct[i] = (opl_mode == MD_CT);
      end
    end
  end

  // results file: products issued two cycles ago -> rs[c][m]
  logic [2:0] bcp_d1, bcp_d2;
  always_ff @(posedge clk) if (adv) begin
    bcp_d1 <= bcp; bcp_d2 <= bcp_d1;
  end
  always_ff @(posedge clk) if (adv && bm_mode) begin
    for (int m = 0; m < 8; m++) rs[bcp_d2][m] <= 13'(ly[2*m]) + 13'(ly[2*m+1]);
  end

  // ------------------------------------------------------------------------------------------
  // F computation. The C products (rs[0]) of a word are stable for >= 2 cycles before the F capture,
  // so their contribution Cp (all-pairs Karatsuba corrections) is formed and registered one cycle early:
  //   d8: F[k] = sum_{i<j, i+j=k} S_ij + Cp[k],  Cp[k] = 2*[k even]*C_{k/2} - sum_{i in range(k)} C_i
  //       (range(k) = max(0,k-7)..min(7,k)); F[k] += E_k for k < 8
  //   d4: per block b (coefs 4b..4b+3), F[7b+k] = sum S_ij + Cp[7b+k] (+ E for k < 4)
  //   d2: per block b, F = (C_{2b}, S - C_{2b} - C_{2b+1}, C_{2b+1}) (+ E), formed directly
  // ------------------------------------------------------------------------------------------
  // Every correction sum is a difference of two prefix sums p[a] - p[b-1] of the C terms (p[-1] = 0):
  //   d8: k < 8: p[k];  k >= 8: p[7] - p[k-8]
  //   d4 block 0 (index k):  k < 4: p[k];  k >= 4: p[3] - p[k-4]
  //   d4 block 1 (index 7+k): k < 4: p[4+k] - p[3];  k >= 4: p[7] - p[k]
  // so both degrees share the prefix adders; Cp = 2*C_half - (p[a] - p[b]).
  function automatic int cp_a(input int d8, input int ix);
    int b, k;
    if (d8 != 0) return (ix < 8) ? ix : 7;
    b = ix / 7; k = ix % 7;
    if (b == 0) return (k < 4) ? k : 3;
    return (k < 4) ? 4 + k : 7;
  endfunction
  function automatic int cp_b(input int d8, input int ix);   // -1: none
    int b, k;
    if (d8 != 0) return (ix < 8) ? -1 : ix - 8;
    b = ix / 7; k = ix % 7;
    if (b == 0) return (k < 4) ? -1 : k - 4;
    return (k < 4) ? 3 : k;
  endfunction
  function automatic int cp_h(input int d8, input int ix);   // index of C_half, -1: none
    int b, k;
    if (d8 != 0) return (ix % 2 == 0) ? ix / 2 : -1;
    b = ix / 7; k = ix % 7;
    return (k % 2 == 0 && ix < 14) ? 4 * b + k / 2 : -1;
  endfunction

  // Two register stages (prefix sums pq, then cpq): rs[0] of a word is written >= 3 cycles before its
  // F capture (d8: 5, d4: 3) and is stable until then, so pq and cpq hold that word's values at F.
  logic signed [15:0] cp_d [15], cpq [15], pq [8];
  always_ff @(posedge clk) if (adv && bm_mode) begin
    logic signed [15:0] c [8];
    logic signed [15:0] p [8];
    for (int n = 0; n < 8; n++) c[n] = rs[0][n];
    p[0] = c[0];
    p[1] = c[0] + c[1];
    p[3] = p[1] + (c[2] + c[3]);
    p[2] = p[1] + c[2];
    p[5] = p[3] + (c[4] + c[5]);
    p[4] = p[3] + c[4];
    p[6] = p[5] + c[6];
    p[7] = p[3] + ((c[4] + c[5]) + (c[6] + c[7]));
    for (int n = 0; n < 8; n++) pq[n] <= p[n];
  end
  always_comb begin
    logic signed [15:0] c [8];
    logic signed [15:0] p [8];
    logic d8;
    d8 = (ds == 2'd2);
    for (int n = 0; n < 8; n++) begin c[n] = rs[0][n]; p[n] = pq[n]; end
    for (int k = 0; k < 15; k++) begin
      logic signed [15:0] pa, pb, ch;
      pa = d8 ? p[cp_a(1, k)] : ((k < 14) ? p[cp_a(0, k)] : 16'sd0);
      pb = d8 ? ((cp_b(1, k) < 0) ? 16'sd0 : p[cp_b(1, k) < 0 ? 0 : cp_b(1, k)])
              : ((k < 14 && cp_b(0, k) >= 0) ? p[cp_b(0, k) < 0 ? 0 : cp_b(0, k)] : 16'sd0);
      ch = d8 ? ((cp_h(1, k) < 0) ? 16'sd0 : c[cp_h(1, k) < 0 ? 0 : cp_h(1, k)])
              : ((k < 14 && cp_h(0, k) >= 0) ? c[cp_h(0, k) < 0 ? 0 : cp_h(0, k)] : 16'sd0);
      cp_d[k] = (ch <<< 1) - pa + pb;
    end
  end
  always_ff @(posedge clk) if (adv && bm_mode) for (int k = 0; k < 15; k++) cpq[k] <= cp_d[k];

  logic signed [17:0] fv [8];
  coef_t              fh [8];
  always_comb begin
    logic signed [17:0] f [15];
    logic signed [17:0] c6, c7;
    bslot_t sl;
    for (int k = 0; k < 15; k++) f[k] = '0;
    for (int n = 0; n < 8; n++) begin fv[n] = '0; fh[n] = '0; end
    case (ds)
      2'd2: begin
        for (int k = 0; k < 15; k++) begin
          logic signed [17:0] acc;
          acc = cpq[k];
          for (int cc = 1; cc < 5; cc++)
            for (int m = 0; m < 8; m++) begin
              sl = bm_slot(2, cc, m);
              if (sl.typ == 2'd2 && int'(sl.i) + int'(sl.j) == k) acc = acc + rs[cc][m];
            end
          if (k < 8) acc = acc + be[k];
          f[k] = acc;
        end
        for (int n = 0; n < 8; n++) begin
          fv[n] = f[n];
          fh[n] = (n < 7) ? coef_t'(f[n + 8]) : '0;
        end
      end
      2'd1: begin
        for (int k = 0; k < 14; k++) f[k] = cpq[k];
        for (int cc = 1; cc < 3; cc++)
          for (int m = 0; m < 8; m++) begin
            sl = bm_slot(1, cc, m);
            if (sl.typ == 2'd2) begin
              int ix;
              ix = (sl.i / 4) * 7 + (sl.i % 4) + (sl.j % 4);
              f[ix] = f[ix] + rs[cc][m];
            end
          end
        for (int n = 0; n < 8; n++) begin
          fv[n] = f[(n/4)*7 + (n%4)] + be[n];
          fh[n] = ((n%4) < 3) ? coef_t'(f[(n/4)*7 + (n%4) + 4]) : '0;
        end
      end
      default: begin
        for (int b = 0; b < 4; b++) begin
          logic signed [17:0] ca, cb, sv2;
          ca  = (b < 3) ? rs[0][2*b]     : rs[1][0];
          cb  = (b < 3) ? rs[0][2*b + 1] : rs[1][1];
          sv2 = rs[1][2 + b];
          fv[2*b]     = ca + be[2*b];
          fv[2*b + 1] = sv2 - ca - cb + be[2*b + 1];
          fh[2*b]     = coef_t'(cb);
          fh[2*b + 1] = '0;
        end
      end
    endcase
  end

  logic [7:0] bk_s;
  assign bk_s = bkw - 8'(bKB) - ((ds == 2'd2) ? 8'd2 : (ds == 2'd1) ? 8'd3 : 8'd4);
  // S-stage value: V +- zeta product (selection in combinational logic)
  logic signed [17:0] sm_n [8];
  always_comb begin
    for (int n = 0; n < 8; n++) begin
      logic signed [17:0] vv;
      coef_t z;
      logic has, neg;
      vv  = (ds == 2'd2) ? v1[n] : v2[n];
      case (ds)
        2'd2:    begin z = ly[bm_nlane(2, n)]; has = (n < 7);      neg = bk_s[0]; end
        2'd1:    begin z = ly[bm_nlane(1, n)]; has = (n % 4) < 3;  neg = (n >= 4); end
        default: begin z = ly[bm_nlane(0, n)]; has = (n % 2) == 0; neg = (n % 4) >= 2; end
      endcase
      sm_n[n] = has ? (neg ? vv - z : vv + z) : vv;
    end
  end

  // F capture, S (add zeta products + first modular fold), C (canonical) stages
  always_ff @(posedge clk) if (adv && bm_mode) begin
    if (hit_f)
      for (int n = 0; n < 8; n++) begin
        v2[n] <= v1[n];
        v1[n] <= fv[n];
        bh[n] <= fh[n];
      end
    if (hit_s) for (int n = 0; n < 8; n++) sm[n] <= sm_n[n];
    // canonical reduction 4 coefficients per cycle: fold1 (c1: low half, c2: high half), fold2 (c2, c3)
    // (with P = 2 the c1 and c3 steps of consecutive words share a cycle; hf is read before it is written)
    if (hit_c1) for (int j = 0; j < 4; j++) hf[j] <= fold1(sm[j], star);
    if (hit_c2) for (int j = 0; j < 4; j++) hf[j] <= fold1(sm[4 + j], star);
  end

  // G register
  always_ff @(posedge clk) if (adv) begin
    if (gl_p1) for (int q = 0; q < 8; q++) if (gl_idx[2:0] == 3'(q)) G[64*q +: 64] <= cr_rdata;
    if (gl_ct) G[127:0] <= ctr_rdata;
    if (gl_p5) for (int q = 0; q < 3; q++) if (gl_idx[1:0] == 2'(q)) G[128*q +: 128] <= pr0_rdata;
    if (gl_gv) for (int i = 0; i < 32; i++) G[16*i +: 16] <= gv[i];
    if (gl_ly) for (int i = 0; i < 16; i++) G[16*i +: 16] <= ly[i];
    if (bm_mode && hit_c2) for (int j = 0; j < 4; j++) G[16*j +: 16] <= {6'd0, fold2(hf[j], star)};
    if (bm_mode && hit_c3) for (int j = 0; j < 4; j++) G[64 + 16*j +: 16] <= {6'd0, fold2(hf[j], star)};
  end

  // POLY write and output stream: decoded one cycle ahead and registered
  logic [8:0] ev_wd;
  logic       pw_en_d, os_v_d, os_last_d;
  logic [6:0] pw_addr_d;
  logic [1:0] pw_q_d, pw_q;
  logic       os_q_d, os_q;
  logic       pw_v;
  logic [6:0] pw_a;
  always_comb begin
    ev_wd = bevd(ds, 11, 12, 14, bcp, bkw, NW);
    pw_en_d = 1'b0; pw_addr_d = '0; pw_q_d = '0; os_v_d = 1'b0; os_q_d = 1'b0; os_last_d = 1'b0;
    if (bm_mode) begin
      if (ev_wd[8]) begin
        if (c_dstr) begin os_v_d = 1'b1; os_last_d = (ev_wd[7:0] == NW - 8'd1); end
        else begin pw_en_d = 1'b1; pw_addr_d = ev_wd[6:0]; end
      end
    end else begin
      if (npw_en_d) begin pw_en_d = 1'b1; pw_addr_d = npw_addr_d; pw_q_d = npw_q_d; end
      if (nos_v_d) begin os_v_d = 1'b1; os_q_d = nos_q_d; os_last_d = nos_last_d; end
    end
  end
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin os_v_c <= 1'b0; pw_v <= 1'b0; end
    else if (adv) begin os_v_c <= os_v_d; pw_v <= pw_en_d; end
  always_ff @(posedge clk) if (adv) begin
    os_last_c <= os_last_d; os_q <= os_q_d; pw_a <= pw_addr_d; pw_q <= pw_q_d;
  end
  assign pw_en    = pw_v & adv;
  assign pw_sel   = c_dst;
  assign pw_addr  = pw_a;
  assign pw_wdata = G[128*pw_q +: 128];
  assign os_valid = os_v_c;
  assign os_data  = G[128*os_q +: 128];
  assign os_last  = os_last_c;

endmodule
