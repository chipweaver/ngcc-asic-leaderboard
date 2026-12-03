`timescale 1ns/1ps
// Hash unit: HASHMH (seed = SM3(m || h), h decoded from the packed key object and optionally stored as
// ENC1(centerlift(h))) and XOF (challenge = KDF-SM3(salt || seed || counter) with rejection mod q).
//
// HASHMH runs three threads:
//   store stream   extractor 1 -> digit decoder -> FIFO 1 -> ENC1 word -> auxiliary write (h_done)
//   hash stream    extractor 2 -> digit decoder -> FIFO 2 -> one coefficient (two bytes) per cycle into
//                  the block buffer after the message
//   chain          block buffer hb -> core 0, 33 cycles per block; the digest goes to the seed register
// Both streams read the packed h themselves (the store stream does not wait for the message), share the
// decoder pipeline and may only issue a block when its FIFO has a place for it, so the pipeline never
// stalls. The input object port serves the message reader and the two extractors (one request register);
// message words go straight into the block buffer.
//
// XOF: the first block is compressed once on core 0 when it does not contain the counter. A walker
// visits the cores in turn: it takes the finished digest of a core into the drain register and starts
// the core with the next counter, so digests are consumed in counter order. The drain reduces eight
// 16-bit words per cycle (accept, mod q, compaction) and packs eight values per pool word.
//
// seed: digest byte j in bits [8j +: 8].  salt: byte j in bits [8j +: 8].
module yy_hunit #(parameter integer NSM3 = 7) (
    input  wire         clk,
    input  wire         rst_n,
    input  wire [1:0]   set,
    // command
    input  wire         start,
    input  wire [63:0]  ins,
    output wire         busy,
    input  wire [31:0]  mlen,
    input  wire [575:0] salt,
    output wire [255:0] seed,
    output wire         bad,
    output wire         h_done,
    // input object port
    output wire         in_req,
    output wire [29:0]  in_addr,
    input  wire         in_gnt,
    input  wire [127:0] in_data,
    // auxiliary port
    output wire         ax_req,
    output wire         ax_we,
    output wire [5:0]   ax_bank,
    output wire [7:0]   ax_adr,
    output wire [255:0] ax_wd,
    input  wire         ax_gnt,
    input  wire [255:0] ax_rd
);
`include "yy_ucode.svh"
  localparam integer WIW = (NSM3 > 1) ? $clog2(NSM3) : 1;
  localparam [255:0] SM3_IV = 256'h7380166f4914b2b9172442d7da8a0600a96f30bc163138aae38dee4db0fb0e4e;
  localparam [2:0] HS_IDLE = 3'd0, HS_MSG = 3'd1, HS_H = 3'd2, HS_PAD = 3'd3, HS_LEN = 3'd4, HS_FIN = 3'd5, HS_XGO = 3'd6;
  localparam [2:0] XS_IDLE = 3'd0, XS_F1 = 3'd1, XS_F2 = 3'd2, XS_RUN = 3'd3, XS_END = 3'd4;

  wire [4:0] opc      = ins[63:59];
  wire       st_hash  = start & (opc == OP_HASHMH);
  wire       st_xof   = start & (opc == OP_XOF);
  wire       xgo;                    // HASHMH with its XOF flag: the XOF starts in the cycle after the seed is captured

  reg         busy_r, bad_r, h_done_r;
  reg  [1:0]  set_r;
  reg         verify, slot_en, xauto;
  reg  [5:0]  slot, xslot;
  reg  [2:0]  hs, xs;
  assign xgo = (hs == HS_XGO);
  reg  [255:0] seedw;                 // {V0, ..., V7}
  assign busy = busy_r;
  assign bad = bad_r;
  assign h_done = h_done_r;
  genvar gi;
  generate
    for (gi = 0; gi < 32; gi = gi + 1) begin : g_seed
      assign seed[8*gi +: 8] = seedw[255 - 8*gi -: 8];
    end
  endgenerate

  wire        set0   = (set_r == 2'd0);
  wire [12:0] q      = (set_r == 2'd0) ? 13'd2689 : (set_r == 2'd1) ? 13'd4481 : 13'd7681;
  wire [7:0]  nwm1   = (set_r == 2'd0) ? 8'd63 : (set_r == 2'd1) ? 8'd127 : 8'd255;     // pool words - 1

  // ------------------------------------------------------------------ SM3 cores
  wire [NSM3-1:0]     c_rdy;
  wire [256*NSM3-1:0] c_vout;
  reg  [NSM3-1:0]     c_load, c_chain;
  wire                c_clr;
  wire [255:0]        c_vin;
  wire [511:0]        xblk;           // block buffer, counter inserted
  wire [511:0]        b2blk = {496'd0, 16'h01F0};      // second block of set 512: length of 62 bytes
  reg  [NSM3-1:0]     ph2ld;
  wire                any_ph2 = |ph2ld;
  wire [511:0]        cblk = any_ph2 ? b2blk : xblk;
  generate
    for (gi = 0; gi < NSM3; gi = gi + 1) begin : g_core
      yy_sm3 u_sm3 (.clk(clk), .rst_n(rst_n), .clr(c_clr), .load(c_load[gi]), .chain(c_chain[gi]), .vin(c_vin),
                    .blk(cblk), .rdy(c_rdy[gi]), .vout(c_vout[256*gi +: 256]));
    end
  endgenerate

  // ------------------------------------------------------------------ input object port
  reg         in_req_r, dv;
  reg  [1:0]  in_own, dv_own, in_reg;
  reg  [27:0] in_widx;
  wire        in_free = ~in_req_r | in_gnt;
  wire        m_want, x1_want, x2_want;
  wire [27:0] m_idx;
  wire [8:0]  x1_idx, x2_idx;
  wire        sel_m = in_free & m_want;
  wire        sel_2 = in_free & ~m_want & x2_want;
  wire        sel_1 = in_free & ~m_want & ~x2_want & x1_want;
  wire        take_m = dv & (dv_own == 2'd0);
  wire        take_1 = dv & (dv_own == 2'd1);
  wire        take_2 = dv & (dv_own == 2'd2);
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      in_req_r <= 1'b0; dv <= 1'b0; in_own <= 2'd0; dv_own <= 2'd0; in_reg <= 2'd0; in_widx <= 28'd0;
    end else if (start) begin
      in_req_r <= 1'b0; dv <= 1'b0;
    end else begin
      dv <= in_req_r & in_gnt;
      dv_own <= in_own;
      if (in_free) begin
        in_req_r <= m_want | x1_want | x2_want;
        in_own   <= m_want ? 2'd0 : x2_want ? 2'd2 : 2'd1;
        in_reg   <= m_want ? 2'd0 : verify ? 2'd1 : 2'd2;
        in_widx  <= m_want ? m_idx : x2_want ? {19'd0, x2_idx} : {19'd0, x1_idx};
      end
    end
  end
  assign in_req  = in_req_r;
  assign in_addr = {in_reg, in_widx};

  // ------------------------------------------------------------------ h streams and decoder
  wire        x1_bv, x2_bv, x1_pbad, x2_pbad;
  wire [51:0] x1_bx, x2_bx;
  reg  [2:0]  c1, c2;                 // blocks issued and not yet written (stream 1) / hashed (stream 2)
  wire        c1_dec;
  wire        iss2 = x2_bv & (c2 != 3'd4);
  wire        iss1 = x1_bv & (c1 != 3'd4) & ~iss2;
  yy_hext #(.PREF(1)) u_x1 (.clk(clk), .rst_n(rst_n), .go(st_hash), .set(set), .set_r(set_r), .verify_i(ins[F_HASHMH_VERIFY_L]),
                .w_want(x1_want), .w_idx(x1_idx), .w_sel(sel_1), .w_take(take_1), .in_data(in_data),
                .b_v(x1_bv), .b_x(x1_bx), .b_take(iss1), .pbad(x1_pbad));
  yy_hext #(.PREF(0)) u_x2 (.clk(clk), .rst_n(rst_n), .go(st_hash), .set(set), .set_r(set_r), .verify_i(ins[F_HASHMH_VERIFY_L]),
                .w_want(x2_want), .w_idx(x2_idx), .w_sel(sel_2), .w_take(take_2), .in_data(in_data),
                .b_v(x2_bv), .b_x(x2_bx), .b_take(iss2), .pbad(x2_pbad));
  wire        dq_v, dq_t;
  wire [51:0] dq_d;
  yy_hdec u_dec (.clk(clk), .rst_n(rst_n), .clr(start), .set(set_r), .i_v(iss1 | iss2), .i_t(iss2),
                 .i_x(iss2 ? x2_bx : x1_bx), .o_v(dq_v), .o_t(dq_t), .o_d(dq_d));
  wire [2:0]  f1_cnt, f2_cnt;
  wire [51:0] f1_e0, f1_e1, f2_e0, f2_e1;
  wire        s1_pop, f2_pop;
  yy_hfifo #(.DEPTH(2)) u_f1 (.clk(clk), .rst_n(rst_n), .clr(start), .push(dq_v & ~dq_t), .din(dq_d), .pop({s1_pop, 1'b0}),
                 .cnt(f1_cnt), .e0(f1_e0), .e1(f1_e1));
  yy_hfifo #(.DEPTH(4)) u_f2 (.clk(clk), .rst_n(rst_n), .clr(start), .push(dq_v & dq_t), .din(dq_d), .pop({1'b0, f2_pop}),
                 .cnt(f2_cnt), .e0(f2_e0), .e1(f2_e1));
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin c1 <= 3'd0; c2 <= 3'd0; end
    else if (start) begin c1 <= 3'd0; c2 <= 3'd0; end
    else begin
      c1 <= c1 + {2'd0, iss1} - {1'b0, c1_dec, 1'b0};
      c2 <= c2 + {2'd0, iss2} - {2'd0, f2_pop};
    end
  end

  // ------------------------------------------------------------------ store stream: ENC1(centerlift(h))
  wire        ax_ready;
  reg  [7:0]  s1w;
  reg         s1_fin;
  assign s1_pop = f1_cnt[2:1] != 2'd0 && ax_ready && !s1_fin;
  wire [103:0] s1_h = {f1_e1, f1_e0};
  wire [30:0] encq = 31'd2147352577 - {18'd0, q};
  reg  [255:0] s1_word;
  integer k1, k2, k3, k4;
  always @* begin
    for (k1 = 0; k1 < 8; k1 = k1 + 1)
      s1_word[32*k1 +: 32] = (s1_h[13*k1 +: 13] > {1'b0, q[12:1]}) ? {1'b0, encq + {18'd0, s1_h[13*k1 +: 13]}}
                                                                 : {19'd0, s1_h[13*k1 +: 13]};
  end

  // ------------------------------------------------------------------ message reader
  reg          m_pend;
  reg  [28:0]  mq_left;               // message words still to request
  reg  [27:0]  mq_idx;
  reg  [31:0]  mrem;                  // message bytes not yet in the block buffer
  reg          hfull;
  assign m_want = (hs == HS_MSG) & ~m_pend & (mq_left != 29'd0) & ~hfull;
  assign m_idx  = mq_idx;
  wire [32:0]  mlen_up = {1'b0, mlen} + 33'd15;

  // ------------------------------------------------------------------ block buffer and chain control
  reg  [511:0] hb;                    // byte j in bits [8j +: 8]
  reg  [6:0]   hcnt;                  // bytes in hb
  reg          first_blk, final_blk, fin_l, carry_v;
  reg  [7:0]   carry;
  reg  [1:0]   hk;
  reg  [11:0]  hleft;                 // coefficients still to hash
  wire         hmode   = (hs != HS_IDLE);
  wire         launch0 = hmode & hfull & c_rdy[0] & ~fin_l;
  wire         m_last  = (mrem <= 32'd16);
  wire [4:0]   m_n     = m_last ? mrem[4:0] : 5'd16;
  wire         m_put   = take_m;
  wire [12:0]  hc      = f2_e0[13*hk +: 13];
  wire         h_step  = (hs == HS_H) & (hleft != 12'd0) & (f2_cnt != 3'd0) & ~hfull;
  assign f2_pop = h_step & (hk == 2'd3);
  wire         pad_step = (hs == HS_PAD) & ~hfull;
  wire         pad_len  = pad_step & (hcnt <= 7'd55);
  wire         len_step = ((hs == HS_LEN) & ~hfull) | pad_len;
  wire [32:0]  tot     = {1'b0, mlen} + {20'd0, 13'd1024 << set_r};      // bytes hashed
  wire [39:0]  totbits = {4'd0, tot, 3'd0};
  reg  [15:0]  mmask;
  always @* begin
    for (k2 = 0; k2 < 16; k2 = k2 + 1) mmask[k2] = (k2 < m_n);
  end

  // XOF block templates
  reg  [511:0] xt1, xt2;
  wire [255:0] seed_b = seed;
  always @* begin
    xt1 = 512'd0; xt2 = 512'd0;
    case (set)
      2'd0: begin xt1[207:0] = salt[207:0]; xt1[463:208] = seed_b; xt1[503:496] = 8'h80; end
      2'd1: begin
        xt1[335:0] = salt[335:0]; xt1[511:336] = seed_b[175:0];
        xt2[79:0] = seed_b[255:176]; xt2[119:112] = 8'h80; xt2[503:496] = 8'h02; xt2[511:504] = 8'h70;
      end
      default: begin
        xt1 = salt[511:0];
        xt2[63:0] = salt[575:512]; xt2[319:64] = seed_b; xt2[359:352] = 8'h80; xt2[503:496] = 8'h03; xt2[511:504] = 8'h60;
      end
    endcase
  end

  integer j1, j2;
  always @(posedge clk) begin
    if (st_hash) hb <= 512'd0;
    else if (st_xof | xgo) hb <= xt1;
    else if (xs == XS_F1) hb <= xt2;
    else if (launch0) hb <= {504'd0, carry_v ? carry : 8'd0};
    else begin
      for (j1 = 0; j1 < 64; j1 = j1 + 1) begin
        if (m_put && hcnt[5:4] == (j1 / 16)) hb[8*j1 +: 8] <= mmask[j1 % 16] ? in_data[8*(j1 % 16) +: 8] : 8'd0;
        if (h_step && hcnt == j1) hb[8*j1 +: 8] <= hc[7:0];
        if (h_step && j1 > 0 && hcnt == j1 - 1) hb[8*j1 +: 8] <= {3'd0, hc[12:8]};
        if (pad_step && hcnt == j1) hb[8*j1 +: 8] <= 8'h80;
      end
      if (len_step) begin
        hb[511:504] <= totbits[7:0];   hb[503:496] <= totbits[15:8];  hb[495:488] <= totbits[23:16];
        hb[487:480] <= totbits[31:24]; hb[479:472] <= totbits[39:32];
      end
    end
    if (h_step && hcnt == 7'd63) carry <= {3'd0, hc[12:8]};
  end

  // ------------------------------------------------------------------ XOF walker and drain control
  reg  [NSM3-1:0] c_act, c_ph2;
  reg  [WIW-1:0]  wi;
  reg  [31:0]     ctr;
  reg  [255:0]    mid, dg;
  reg             dg_v, dg_h, a_v, b_v, cc_v;
  reg  [2:0]      ow_n;
  reg  [3:0]      cc_n;
  reg  [7:0]      xw;
  wire            xrun    = (xs == XS_RUN);
  wire [4:0]      xtot    = {2'd0, ow_n} + {1'b0, cc_n};
  wire            x_full  = cc_v & (xtot >= 5'd8);
  wire            dr_en   = ~(x_full & ~ax_ready);
  wire            x_ld    = xrun & x_full & ax_ready;
  wire            x_stop  = x_ld & (xw == nwm1);
  wire            dg_free = ~dg_v | (dg_h & dr_en);
  wire [NSM3-1:0] res_rdy = c_act & c_rdy & (set0 ? c_ph2 : {NSM3{1'b1}});
  wire            w_cap   = xrun & ~any_ph2 & c_act[wi] & res_rdy[wi] & dg_free;
  wire            w_start = xrun & ~any_ph2 & (~c_act[wi] | w_cap);
  always @* begin
    ph2ld = (xrun && set0) ? (c_act & ~c_ph2 & c_rdy) : {NSM3{1'b0}};
    c_load = ph2ld; c_chain = ph2ld;
    if (w_start) c_load[wi] = 1'b1;
    if (launch0 || xs == XS_F1) c_load[0] = 1'b1;
    if (launch0 && !first_blk) c_chain[0] = 1'b1;
  end
  assign c_clr = start | xgo | x_stop;
  assign c_vin = (xrun && !set0) ? mid : SM3_IV;
  // counter position in the block: byte 58 (set 512), 10 (1024), 40 (2048)
  wire [511:0] hb_be;
  generate
    for (gi = 0; gi < 64; gi = gi + 1) begin : g_be
      assign hb_be[511 - 8*gi -: 8] = hb[8*gi +: 8];
    end
  endgenerate
  wire [511:0] ctr_ins = (set_r == 2'd0) ? ({480'd0, ctr} << 16) : (set_r == 2'd1) ? ({480'd0, ctr} << 400) : ({480'd0, ctr} << 160);
  assign xblk = xrun ? (hb_be | ctr_ins) : hb_be;

  // ------------------------------------------------------------------ auxiliary write register
  reg          ax_req_r;
  reg  [5:0]   ax_bank_r;
  reg  [7:0]   ax_adr_r;
  reg  [255:0] ax_wd_r;
  assign ax_ready = ~ax_req_r | ax_gnt;
  wire         s1_ld = s1_pop & slot_en;
  assign c1_dec = slot_en ? (hmode & ax_req_r & ax_gnt) : s1_pop;
  wire [103:0] x_word;
  wire [7:0]   ax_w = x_ld ? xw : s1w;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin ax_req_r <= 1'b0; ax_bank_r <= 6'd0; ax_adr_r <= 8'd0; end
    else if (start) ax_req_r <= 1'b0;
    else if (s1_ld | x_ld) begin
      ax_req_r <= 1'b1;
      ax_bank_r <= {slot[5:1], (^ax_w) ^ slot[0]};
      ax_adr_r <= {slot[0], ax_w[7:1]};
    end else if (ax_gnt) ax_req_r <= 1'b0;
  end
  always @(posedge clk) begin
    if (s1_ld) ax_wd_r <= s1_word;
    else if (x_ld) begin
      for (j2 = 0; j2 < 8; j2 = j2 + 1) ax_wd_r[32*j2 +: 32] <= {19'd0, x_word[13*j2 +: 13]};
    end
  end
  assign ax_req  = ax_req_r;
  assign ax_we   = 1'b1;
  assign ax_bank = ax_bank_r;
  assign ax_adr  = ax_adr_r;
  assign ax_wd   = ax_wd_r;

  // ------------------------------------------------------------------ control state
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      busy_r <= 1'b0; bad_r <= 1'b0; h_done_r <= 1'b0; set_r <= 2'd0; verify <= 1'b0; slot_en <= 1'b0; slot <= 6'd0;
      xauto <= 1'b0; xslot <= 6'd0;
      hs <= HS_IDLE; xs <= XS_IDLE;
      s1w <= 8'd0; s1_fin <= 1'b0;
      m_pend <= 1'b0; mq_left <= 29'd0; mq_idx <= 28'd0; mrem <= 32'd0;
      hcnt <= 7'd0; hfull <= 1'b0; first_blk <= 1'b0; final_blk <= 1'b0; fin_l <= 1'b0; carry_v <= 1'b0;
      hk <= 2'd0; hleft <= 12'd0;
      c_act <= {NSM3{1'b0}}; c_ph2 <= {NSM3{1'b0}}; wi <= {WIW{1'b0}}; ctr <= 32'd0;
      dg_v <= 1'b0; dg_h <= 1'b0; a_v <= 1'b0; b_v <= 1'b0; cc_v <= 1'b0; ow_n <= 3'd0; xw <= 8'd0;
    end else if (st_hash) begin
      busy_r <= 1'b1; bad_r <= 1'b0; h_done_r <= 1'b0; set_r <= set;
      verify <= ins[F_HASHMH_VERIFY_L]; slot_en <= ins[F_HASHMH_SLOT_EN_L]; slot <= ins[F_HASHMH_SLOT_L +: F_HASHMH_SLOT_W];
      xauto <= ins[F_HASHMH_XOF_L]; xslot <= ins[F_HASHMH_CSLOT_L +: F_HASHMH_CSLOT_W];
      hs <= HS_MSG; xs <= XS_IDLE;
      s1w <= 8'd0; s1_fin <= 1'b0;
      m_pend <= 1'b0; mq_left <= mlen_up[32:4]; mq_idx <= 28'd0; mrem <= mlen;
      hcnt <= 7'd0; hfull <= 1'b0; first_blk <= 1'b1; final_blk <= 1'b0; fin_l <= 1'b0; carry_v <= 1'b0;
      hk <= 2'd0; hleft <= 12'd512 << set;
    end else if (st_xof | xgo) begin
      busy_r <= 1'b1; set_r <= set; slot <= xgo ? xslot : ins[F_XOF_CSLOT_L +: F_XOF_CSLOT_W];
      hs <= HS_IDLE; xs <= (set == 2'd0) ? XS_RUN : XS_F1;
      c_act <= {NSM3{1'b0}}; c_ph2 <= {NSM3{1'b0}}; wi <= {WIW{1'b0}}; ctr <= 32'd1;
      dg_v <= 1'b0; dg_h <= 1'b0; a_v <= 1'b0; b_v <= 1'b0; cc_v <= 1'b0; ow_n <= 3'd0; xw <= 8'd0;
    end else begin
      // ---- store stream
      if (x1_pbad & verify & hmode) bad_r <= 1'b1;
      if (s1_pop) begin
        s1w <= s1w + 8'd1;
        if (s1w == nwm1) s1_fin <= 1'b1;
      end
      if (s1_fin & ax_ready & hmode) h_done_r <= 1'b1;
      // ---- message reader
      if (sel_m) begin m_pend <= 1'b1; mq_left <= mq_left - 29'd1; mq_idx <= mq_idx + 28'd1; end
      if (m_put) begin m_pend <= 1'b0; mrem <= mrem - {27'd0, m_n}; end
      // ---- block buffer
      if (launch0) begin
        hfull <= 1'b0; hcnt <= {6'd0, carry_v}; carry_v <= 1'b0; first_blk <= 1'b0;
        if (final_blk) fin_l <= 1'b1;
      end else begin
        if (m_put) begin
          hcnt <= hcnt + {2'd0, m_n};
          if (hcnt[5:4] == 2'd3 && m_n == 5'd16) hfull <= 1'b1;
        end
        if (h_step) begin
          hk <= hk + 2'd1; hleft <= hleft - 12'd1;
          if (hcnt == 7'd63) begin hcnt <= 7'd64; hfull <= 1'b1; carry_v <= 1'b1; end
          else begin hcnt <= hcnt + 7'd2; if (hcnt == 7'd62) hfull <= 1'b1; end
        end
        if (pad_step) hfull <= 1'b1;
        if (len_step) begin hfull <= 1'b1; final_blk <= 1'b1; end
      end
      case (hs)
        HS_MSG: if (mrem == 32'd0) hs <= HS_H;
        HS_H:   if (hleft == 12'd0) hs <= HS_PAD;
        HS_PAD: if (pad_step) hs <= pad_len ? HS_FIN : HS_LEN;
        HS_LEN: if (len_step) hs <= HS_FIN;
        HS_FIN: if (fin_l & c_rdy[0] & h_done_r) begin
          if (xauto) hs <= HS_XGO;
          else begin hs <= HS_IDLE; busy_r <= 1'b0; end
        end
        default: ;
      endcase
      // ---- XOF
      case (xs)
        XS_F1: xs <= XS_F2;
        XS_F2: if (c_rdy[0]) xs <= XS_RUN;
        XS_RUN: begin
          c_ph2 <= c_ph2 | ph2ld;
          if (w_start) begin
            c_act[wi] <= 1'b1; c_ph2[wi] <= 1'b0; ctr <= ctr + 32'd1;
            wi <= (wi == NSM3 - 1) ? {WIW{1'b0}} : (wi + 1'b1);
          end
          if (w_cap) begin dg_v <= 1'b1; dg_h <= 1'b0; end
          else if (dr_en & dg_v) begin
            if (dg_h) dg_v <= 1'b0;
            else dg_h <= 1'b1;
          end
          if (dr_en) begin
            a_v <= dg_v; b_v <= a_v; cc_v <= b_v;
            if (cc_v) ow_n <= xtot[2:0];
          end
          if (x_ld) xw <= xw + 8'd1;
          if (x_stop) begin
            xs <= XS_END; c_act <= {NSM3{1'b0}};
            dg_v <= 1'b0; a_v <= 1'b0; b_v <= 1'b0; cc_v <= 1'b0;
          end
        end
        XS_END: if (ax_ready) begin xs <= XS_IDLE; busy_r <= 1'b0; end
        default: ;
      endcase
    end
  end

  // digest and mid-state capture
  always @(posedge clk) begin
    if (hs == HS_FIN && fin_l && c_rdy[0]) seedw <= c_vout[255:0];
    if (xs == XS_F2 && c_rdy[0]) mid <= c_vout[255:0];
    if (w_cap) dg <= c_vout[256*wi +: 256];
    else if (dr_en & dg_v) dg <= {dg[127:0], 128'd0};
  end

  // ------------------------------------------------------------------ XOF drain: eight words per cycle
  // v mod q: (v[15:12] * 4096) mod q from a table plus v[11:0] is below q + 4096 < 3q (first stage); two
  // restoring steps with 2q and q (second stage).
  wire [15:0] xbound = (set_r == 2'd0) ? 16'd64536 : (set_r == 2'd1) ? 16'd62734 : 16'd61448;
  wire [7:0]  b_acc;
  wire [103:0] b_r;
  // (a * 4096) mod q
  function [12:0] modq_hi;
    input [1:0] s;
    input [3:0] a;
    begin
      case (s)
        2'd0: case (a)
          4'd0: modq_hi = 13'd0;
          4'd1: modq_hi = 13'd1407;
          4'd2: modq_hi = 13'd125;
          4'd3: modq_hi = 13'd1532;
          4'd4: modq_hi = 13'd250;
          4'd5: modq_hi = 13'd1657;
          4'd6: modq_hi = 13'd375;
          4'd7: modq_hi = 13'd1782;
          4'd8: modq_hi = 13'd500;
          4'd9: modq_hi = 13'd1907;
          4'd10: modq_hi = 13'd625;
          4'd11: modq_hi = 13'd2032;
          4'd12: modq_hi = 13'd750;
          4'd13: modq_hi = 13'd2157;
          4'd14: modq_hi = 13'd875;
          default: modq_hi = 13'd2282;
        endcase
        2'd1: case (a)
          4'd0: modq_hi = 13'd0;
          4'd1: modq_hi = 13'd4096;
          4'd2: modq_hi = 13'd3711;
          4'd3: modq_hi = 13'd3326;
          4'd4: modq_hi = 13'd2941;
          4'd5: modq_hi = 13'd2556;
          4'd6: modq_hi = 13'd2171;
          4'd7: modq_hi = 13'd1786;
          4'd8: modq_hi = 13'd1401;
          4'd9: modq_hi = 13'd1016;
          4'd10: modq_hi = 13'd631;
          4'd11: modq_hi = 13'd246;
          4'd12: modq_hi = 13'd4342;
          4'd13: modq_hi = 13'd3957;
          4'd14: modq_hi = 13'd3572;
          default: modq_hi = 13'd3187;
        endcase
        default: case (a)
          4'd0: modq_hi = 13'd0;
          4'd1: modq_hi = 13'd4096;
          4'd2: modq_hi = 13'd511;
          4'd3: modq_hi = 13'd4607;
          4'd4: modq_hi = 13'd1022;
          4'd5: modq_hi = 13'd5118;
          4'd6: modq_hi = 13'd1533;
          4'd7: modq_hi = 13'd5629;
          4'd8: modq_hi = 13'd2044;
          4'd9: modq_hi = 13'd6140;
          4'd10: modq_hi = 13'd2555;
          4'd11: modq_hi = 13'd6651;
          4'd12: modq_hi = 13'd3066;
          4'd13: modq_hi = 13'd7162;
          4'd14: modq_hi = 13'd3577;
          default: modq_hi = 13'd7673;
        endcase
      endcase
    end
  endfunction
  generate
    for (gi = 0; gi < 8; gi = gi + 1) begin : g_dr
      wire [15:0] v  = dg[255 - 16*gi -: 16];
      wire [13:0] t  = {1'b0, modq_hi(set_r, v[15:12])} + {2'd0, v[11:0]};
      reg  [13:0] a_r;
      reg         a_acc, br_acc;
      reg  [12:0] br_r;
      wire [14:0] s2 = {1'b0, a_r} - {1'b0, q, 1'b0};
      wire [13:0] v2 = s2[14] ? a_r : s2[13:0];
      wire [14:0] s1 = {1'b0, v2} - {2'd0, q};
      wire [13:0] v1 = s1[14] ? v2 : s1[13:0];
      always @(posedge clk) begin
        if (dr_en) begin
          a_r <= t; a_acc <= (v < xbound);
          br_r <= v1[12:0]; br_acc <= a_acc;
        end
      end
      assign b_acc[gi] = br_acc;
      assign b_r[13*gi +: 13] = br_r;
    end
  endgenerate
  // left-pack the accepted values
  reg  [103:0] pk_d, cc_p;
  reg  [3:0]   pk_n;
  integer      pn;
  always @* begin
    pk_d = 104'd0; pn = 0;
    for (k3 = 0; k3 < 8; k3 = k3 + 1) begin
      if (b_acc[k3]) begin
        pk_d[13*pn +: 13] = b_r[13*k3 +: 13];
        pn = pn + 1;
      end
    end
    pk_n = pn[3:0];
  end
  // append to the pending values; a full word goes to the auxiliary register
  reg  [90:0]  ow;
  reg  [194:0] cmb;
  always @* begin
    cmb = 195'd0;
    for (k4 = 0; k4 < 15; k4 = k4 + 1) begin
      if (k4 < ow_n) cmb[13*k4 +: 13] = ow[13*k4 +: 13];
      else if (k4 - ow_n < 8) cmb[13*k4 +: 13] = cc_p[13*(k4 - ow_n) +: 13];
    end
  end
  assign x_word = cmb[103:0];
  always @(posedge clk) begin
    if (dr_en) begin
      cc_p <= pk_d; cc_n <= pk_n;
      if (cc_v) ow <= x_full ? cmb[194:104] : cmb[90:0];
    end
  end
endmodule

// Bit-stream extractor of the packed h: delivers D/4 blocks of pk_bits bits.
// Words enter sr and go to the accumulator 32 bits per cycle (the 16 bits of the q prefix are skipped in
// Verify); a block can be taken and the next chunk appended in the same cycle. PREF = 1 keeps the next
// word ready in nw; PREF = 0 requests a word when sr is empty and loads it from the port.
module yy_hext #(parameter integer PREF = 1) (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         go,
    input  wire [1:0]   set,
    input  wire [1:0]   set_r,
    input  wire         verify_i,
    output wire         w_want,
    output wire [8:0]   w_idx,
    input  wire         w_sel,
    input  wire         w_take,
    input  wire [127:0] in_data,
    output wire         b_v,
    output wire [51:0]  b_x,
    input  wire         b_take,
    output wire         pbad
);
  reg          act, nw_v, pend, first, vfy, pbad_r;
  reg  [8:0]   widx, nwords;
  reg  [9:0]   bleft;
  reg  [3:0]   srn;                   // 16-bit units left in sr
  reg  [6:0]   fill;
  reg  [127:0] nw, sr;
  reg  [82:0]  acc;
  wire [6:0]   bb   = (set_r == 2'd0) ? 7'd46 : (set_r == 2'd1) ? 7'd49 : 7'd52;
  wire [15:0]  qv   = (set_r == 2'd0) ? 16'd2689 : (set_r == 2'd1) ? 16'd4481 : 16'd7681;
  wire [51:0]  bmsk = (set_r == 2'd0) ? {6'd0, {46{1'b1}}} : (set_r == 2'd1) ? {3'd0, {49{1'b1}}} : {52{1'b1}};
  wire         full = (fill >= bb);
  wire [6:0]   feff = b_take ? (fill - bb) : fill;
  wire         ins  = (srn != 4'd0) & (feff < bb);
  wire [3:0]   srn_a = ins ? ((srn == 4'd1) ? 4'd0 : (srn - 4'd2)) : srn;
  wire         ld   = (PREF != 0) ? (nw_v & (srn_a == 4'd0)) : w_take;
  wire [127:0] wsrc = (PREF != 0) ? nw : in_data;
  wire [82:0]  acc_s = (set_r == 2'd0) ? {46'd0, acc[82:46]} : (set_r == 2'd1) ? {49'd0, acc[82:49]} : {52'd0, acc[82:52]};
  wire [82:0]  chunk = {51'd0, sr[31:0]} << feff;
  assign w_want = act & ~pend & (widx != nwords) & ((PREF != 0) ? ~nw_v : (srn == 4'd0));
  assign w_idx  = widx;
  assign b_v    = full & (bleft != 10'd0);
  assign b_x    = acc[51:0] & bmsk;
  assign pbad   = pbad_r;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      act <= 1'b0; nw_v <= 1'b0; pend <= 1'b0; first <= 1'b0; vfy <= 1'b0; pbad_r <= 1'b0;
      widx <= 9'd0; nwords <= 9'd0; bleft <= 10'd0; srn <= 4'd0; fill <= 7'd0;
    end else if (go) begin
      act <= 1'b1; nw_v <= 1'b0; pend <= 1'b0; first <= 1'b1; vfy <= verify_i; pbad_r <= 1'b0;
      widx <= 9'd0; nwords <= ((set == 2'd0) ? 9'd46 : (set == 2'd1) ? 9'd98 : 9'd208) + {8'd0, verify_i};
      bleft <= 10'd128 << set; srn <= 4'd0; fill <= 7'd0;
    end else if (act) begin
      if (w_sel) begin pend <= 1'b1; widx <= widx + 9'd1; end
      if (w_take) begin nw_v <= (PREF != 0); pend <= 1'b0; end
      if (ld) begin
        nw_v <= 1'b0; first <= 1'b0; srn <= (first & vfy) ? 4'd7 : 4'd8;
        if (first & vfy & (wsrc[15:0] != qv)) pbad_r <= 1'b1;
      end else srn <= srn_a;
      fill <= feff + (ins ? ((srn == 4'd1) ? 7'd16 : 7'd32) : 7'd0);
      if (b_take) begin
        bleft <= bleft - 10'd1;
        if (bleft == 10'd1) act <= 1'b0;
      end
    end
  end
  always @(posedge clk) begin
    if (w_take && PREF != 0) nw <= in_data;
    if (ld) sr <= (first & vfy) ? {16'd0, wsrc[127:16]} : wsrc;
    else if (ins) sr <= {32'd0, sr[127:32]};
    if (go) acc <= 83'd0;
    else acc <= (b_take ? acc_s : acc) | (ins ? chunk : 83'd0);
  end
endmodule

// Digit decoder: x < 2^pk_bits -> four base-q digits; o_d = {x mod q, ..., (x div q^3) mod q}
// (h[4i+3] in bits [51:39], h[4i] in bits [12:0]). Six register stages, one block per cycle; o_d is the
// logic of the last correction.
//
// Each digit: quotient estimate e = ((x >> s) * R) >> f with R = floor(2^(s+f) / M), M = q^3, q^2, q,
// then the exact remainder x - e*M and one correction. Checked exhaustively for every x >> s
// (16 bits): 0 <= floor(x / M) - e <= 1 for all x below 2^pk_bits, q^3 and q^2 respectively.
// The leading digit is below 2q and is reduced mod q like the reference does.
module yy_hdec (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        clr,
    input  wire [1:0]  set,
    input  wire        i_v,
    input  wire        i_t,
    input  wire [51:0] i_x,
    output wire        o_v,
    output wire        o_t,
    output wire [51:0] o_d
);
  wire [12:0] q  = (set == 2'd0) ? 13'd2689 : (set == 2'd1) ? 13'd4481 : 13'd7681;
  wire [25:0] q2 = (set == 2'd0) ? 26'd7230721 : (set == 2'd1) ? 26'd20079361 : 26'd58997761;
  wire [38:0] q3 = (set == 2'd0) ? 39'd19443408769 : (set == 2'd1) ? 39'd89975616641 : 39'd453161802241;
  wire [15:0] ra = (set == 2'd0) ? 16'd57906 : (set == 2'd1) ? 16'd50053 : 16'd39752;
  wire [15:0] rb = (set == 2'd0) ? 16'd38015 : (set == 2'd1) ? 16'd54758 : 16'd37272;
  wire [15:0] rc = (set == 2'd0) ? 16'd49913 : (set == 2'd1) ? 16'd59905 : 16'd34947;

  reg  [5:0]  v, t;
  reg  [51:0] x1;
  reg  [13:0] e3, e3b;
  reg  [40:0] r3;
  reg  [38:0] y3;
  reg  [13:0] d3;
  reg  [12:0] e2, e2b, d3w, d3x, d3y, d2, d2x, e1, e1b;
  reg  [27:0] r2;
  reg  [25:0] y2;
  reg  [14:0] r1;

  // stage 1: estimate of x div q^3 (f = 20, 19, 18)
  wire [15:0] ha = (set == 2'd0) ? i_x[45:30] : (set == 2'd1) ? i_x[48:33] : i_x[51:36];
  wire [31:0] pa = ha * ra;
  wire [13:0] ea = (set == 2'd0) ? {2'd0, pa[31:20]} : (set == 2'd1) ? {1'b0, pa[31:19]} : pa[31:18];
  // stage 2: remainder modulo 2^41
  wire [40:0] r3n = x1[40:0] - e3 * q3;
  // stage 3: correction, estimate of the next digit (f = 19, 19, 18)
  wire        c3  = (r3 >= {2'd0, q3});
  wire [40:0] r3c = r3 - {2'd0, q3};
  wire [38:0] y3n = c3 ? r3c[38:0] : r3[38:0];
  wire [15:0] hb  = (set == 2'd0) ? y3n[34:19] : (set == 2'd1) ? y3n[36:21] : y3n[38:23];
  wire [31:0] pb  = hb * rb;
  wire [12:0] eb  = (set == 2'd2) ? pb[30:18] : pb[31:19];
  // stage 4: remainder modulo 2^28, leading digit mod q
  wire [27:0] r2n = y3[27:0] - e2 * q2;
  wire [13:0] d3m = d3 - {1'b0, q};
  // stage 5: correction, estimate of the next digit (f = 20, 19, 18)
  wire        c2  = (r2 >= {2'd0, q2});
  wire [27:0] r2c = r2 - {2'd0, q2};
  wire [25:0] y2n = c2 ? r2c[25:0] : r2[25:0];
  wire [15:0] hc  = (set == 2'd0) ? y2n[22:7] : (set == 2'd1) ? y2n[24:9] : y2n[25:10];
  wire [31:0] pc  = hc * rc;
  wire [12:0] ec  = (set == 2'd0) ? {1'b0, pc[31:20]} : (set == 2'd1) ? pc[31:19] : pc[30:18];
  // stage 6: remainder modulo 2^15
  wire [14:0] r1n = y2[14:0] - e1 * q;
  // output: last correction
  wire        c1  = (r1 >= {2'd0, q});
  wire [14:0] r1c = r1 - {2'd0, q};

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) v <= 6'd0;
    else if (clr) v <= 6'd0;
    else v <= {v[4:0], i_v};
  end
  always @(posedge clk) begin
    t <= {t[4:0], i_t};
    x1 <= i_x; e3 <= ea;
    r3 <= r3n; e3b <= e3;
    y3 <= y3n; d3 <= e3b + {13'd0, c3}; e2 <= eb;
    r2 <= r2n; e2b <= e2; d3w <= (d3 >= {1'b0, q}) ? d3m[12:0] : d3[12:0];
    y2 <= y2n; d2 <= e2b + {12'd0, c2}; e1 <= ec; d3x <= d3w;
    r1 <= r1n; e1b <= e1; d2x <= d2; d3y <= d3x;
  end
  assign o_v = v[5];
  assign o_t = t[5];
  assign o_d = {c1 ? r1c[12:0] : r1[12:0], e1b + {12'd0, c1}, d2x, d3y};
endmodule

// FIFO of decoded blocks; pop removes 0, 1 or 2 entries from the head.
module yy_hfifo #(parameter integer DEPTH = 4) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        clr,
    input  wire        push,
    input  wire [51:0] din,
    input  wire [1:0]  pop,
    output wire [2:0]  cnt,
    output wire [51:0] e0,
    output wire [51:0] e1
);
  reg  [51:0] m [0:DEPTH-1];
  reg  [2:0]  n;
  wire [2:0]  nk = n - {1'b0, pop};
  assign cnt = n;
  assign e0 = m[0];
  assign e1 = m[1];
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) n <= 3'd0;
    else if (clr) n <= 3'd0;
    else n <= nk + {2'd0, push};
  end
  genvar gi;
  generate
    for (gi = 0; gi < DEPTH; gi = gi + 1) begin : g_m
      always @(posedge clk) begin
        if (push && nk == gi) m[gi] <= din;
        else if (pop[0] && gi + 1 < DEPTH) m[gi] <= m[(gi + 1 < DEPTH) ? gi + 1 : gi];
        else if (pop[1] && gi + 2 < DEPTH) m[gi] <= m[(gi + 2 < DEPTH) ? gi + 2 : gi];
      end
    end
  endgenerate
endmodule
