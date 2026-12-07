// CODEC / tail unit of the PolarLAC accelerator.
//
// Jobs (cmd_op): 0 PKC, 1 PKD, 2 UOUT, 3 VOUT, 4 HATM, 5 ENCM, 6 UIN.  Sets: 0 Light,1 128,2 256,3 512,4 Star.
// Memory access style: PK / CT read data is registered before any codec logic. The byte-stream
// reader prefetches: it issues word addresses ahead of the consumer and registers the returned words into a
// 2-entry buffer (1 word/cycle sustained); the consumer stalls while the buffer is empty. The CT compare path
// registers the CT read data and compares one cycle later.  Writes come from registers (codec_wr output stage /
// pw registers).
module codec (
  input  logic          clk,
  input  logic          rst_n,
  // command
  input  logic          cmd_valid,
  output logic          cmd_ready,
  input  logic [2:0]    cmd_op,
  input  logic [2:0]    cmd_set,
  input  logic          cmd_k,         // polynomial index (PKC, PKD, UOUT, UIN)
  input  logic          cmd_wr_seed,   // PKC: also write pk_seed_i to PK bytes [0, PK_SEED_LEN)
  input  logic [2:0]    cmd_dst,       // PKD, UIN: POLY slot
  input  logic [2:0]    cmd_cslot,     // UOUT (non-Star), VOUT: CAND slot holding e1_k / e2
  input  logic          cmd_cmp,       // UOUT, VOUT: compare with CT instead of writing
  output logic          busy,
  output logic          done,
  output logic          ovf,           // PKC non-Star: selector overflow (poly_compress == -1); valid at done
  output logic          ev_kg_overflow,// 1-cycle strobe together with done of a PKC with ovf
  output logic          mismatch,      // sticky OR of compare differences
  input  logic          cmp_clear,
  input  logic [511:0]  pk_seed_i,
  input  logic [511:0]  m_i,
  // input coefficient stream (PAU INTT / BMUL dst_stream)
  input  logic          is_valid,
  output logic          is_ready,
  input  logic [127:0]  is_data,
  // hatm stream to the polar decoder
  output logic          ho_valid,
  input  logic          ho_ready,
  output logic [79:0]   ho_data,
  // PK memory (512 x 64)
  output logic          pk_en,
  output logic          pk_we,
  output logic [8:0]    pk_addr,
  output logic [63:0]   pk_wdata,
  output logic [63:0]   pk_wmask,
  input  logic [63:0]   pk_rdata,
  // CT memory (pair view, 256 x 128)
  output logic          ct_en,
  output logic          ct_we,
  output logic [7:0]    ct_addr,
  output logic [127:0]  ct_wdata,
  output logic [127:0]  ct_wmask,
  input  logic [127:0]  ct_rdata,
  // POLY write
  output logic          pw_en,
  output logic [2:0]    pw_sel,
  output logic [6:0]    pw_addr,
  output logic [127:0]  pw_wdata,
  // CAND read
  output logic          cr_en,
  output logic [2:0]    cr_sel,
  output logic [4:0]    cr_addr,
  input  logic [63:0]   cr_rdata
);

  // ======================================================================================
  // Command / configuration
  // ======================================================================================
  localparam logic [2:0] OP_PKC = 3'd0, OP_PKD = 3'd1, OP_UOUT = 3'd2, OP_VOUT = 3'd3,
                         OP_HATM = 3'd4, OP_ENCM = 3'd5, OP_UIN = 3'd6;

  typedef enum logic [3:0] {
    S_IDLE, S_SETUP, S_SEED, S_SELP0, S_SELP1, S_SELRD, S_RDP0, S_RDP1, S_CPRIME,
    S_RUN, S_FIN, S_DRAIN
  } st_t;
  st_t st_q;

  logic [2:0] op_q, set_q, dst_q, cslot_q;
  logic       k_q, wrs_q, cmp_q;

  logic cmd_fire;
  assign cmd_ready = (st_q == S_IDLE);
  assign cmd_fire  = cmd_valid && cmd_ready;
  assign busy      = (st_q != S_IDLE);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      op_q <= '0; set_q <= '0; dst_q <= '0; cslot_q <= '0; k_q <= 1'b0; wrs_q <= 1'b0; cmp_q <= 1'b0;
    end else if (cmd_fire) begin
      op_q <= cmd_op; set_q <= cmd_set; dst_q <= cmd_dst; cslot_q <= cmd_cslot;
      k_q <= cmd_k; wrs_q <= cmd_wr_seed; cmp_q <= cmd_cmp;
    end
  end

  // per-set constants
  logic        star, light, sel16;
  logic [6:0]  nbl;        // N/8 - 1
  logic [4:0]  nwl;        // N/32 - 1 (codeword words)
  logic [3:0]  seedw;      // PK_SEED_LEN / 8
  logic [11:0] pkseed, pkpoly, nbytes, c1off;
  logic [9:0]  qv;         // q
  logic [9:0]  ratio;
  // decoded set flags registered at command accept (high fanout into the lanes)
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n)        begin star <= 1'b0; light <= 1'b0; sel16 <= 1'b0; end
    else if (cmd_fire) begin
      star  <= (cmd_set == 3'd4);
      light <= (cmd_set == 3'd0);
      sel16 <= (cmd_set == 3'd2) || (cmd_set == 3'd3);
    end
  always_comb begin
    case (set_q)
      3'd0, 3'd1: begin nbl = 7'd31;  nwl = 5'd7;  seedw = 4'd2; pkseed = 12'd16; pkpoly = 12'd257;  nbytes = 12'd256;  c1off = 12'd512;  end
      3'd2:       begin nbl = 7'd63;  nwl = 5'd15; seedw = 4'd4; pkseed = 12'd32; pkpoly = 12'd514;  nbytes = 12'd512;  c1off = 12'd1024; end
      3'd3:       begin nbl = 7'd127; nwl = 5'd31; seedw = 4'd8; pkseed = 12'd64; pkpoly = 12'd1026; nbytes = 12'd1024; c1off = 12'd2048; end
      default:    begin nbl = 7'd127; nwl = 5'd31; seedw = 4'd8; pkseed = 12'd64; pkpoly = 12'd1229; nbytes = 12'd1024; c1off = 12'd2458; end
    endcase
    qv    = star ? 10'd769 : 10'd257;
    ratio = star ? 10'd385 : 10'd129;
  end

  logic [11:0] pk_base, sel_base, ct_ubase, ct_kcrt;
  assign pk_base  = pkseed + (k_q ? pkpoly : 12'd0);
  assign sel_base = pk_base + nbytes;
  assign ct_kcrt  = k_q ? 12'd1229 : 12'd0;
  assign ct_ubase = star ? ct_kcrt : (k_q ? nbytes : 12'd0);

  // ======================================================================================
  // Main FSM signals (declared early, driven below)
  // ======================================================================================
  logic [6:0] bt_q;          // beat / word counter
  logic       in_done_q;     // all input beats (or source words) consumed
  logic [3:0] sd_q;          // seed word counter / selector word counter
  logic       accept;        // is beat accepted this cycle
  logic       drain_idle;    // nothing pending in any pipeline stage
  logic       run_end;       // RUN phase finished (go to DRAIN / FIN)
  logic       op_rd_ct, op_reader;
  assign op_reader = (op_q == OP_PKD) || (op_q == OP_HATM) || (op_q == OP_UIN);
  assign op_rd_ct  = (op_q == OP_HATM) || (op_q == OP_UIN);

  logic pack_star, unpack_star;  // Star CRT pack (PKC, UOUT) / unpack (PKD, UIN)
  assign pack_star   = star && ((op_q == OP_PKC) || (op_q == OP_UOUT));
  assign unpack_star = (star && (op_q == OP_PKD)) || (op_q == OP_UIN);

  // ======================================================================================
  // Codeword / selector SRAM (64 x 32): words 0..31 = polar codeword (bit 32w+j = code_m[32w+j]),
  // words 32..39 = Light PKD selector bytes (32 B).
  // ======================================================================================
  logic        cm_en, cm_we;
  logic [5:0]  cm_addr;
  logic [31:0] cm_wdata, cm_rdata;
  sram_1rw #(.DEPTH(64), .WIDTH(32)) u_cwm (
    .clk(clk), .en(cm_en), .we(cm_we), .addr(cm_addr), .wdata(cm_wdata), .wmask(32'hFFFF_FFFF), .rdata(cm_rdata)
  );

  // ======================================================================================
  // Byte-stream reader (PK words or CT pair halves), 16-byte window {cur, prev}
  // Prefetch: fetch pointer rf_wa_q runs ahead; a word read at cycle t (address rf_addr) is on the port at t+1 and
  // is registered into the buffer rb_q at the end of t+1 (the read-data register stage). cur = buffer head.
  // Credit: words in the buffer + the read in flight <= 2. The credit counts a pop of this cycle only when the pop
  // does not depend on the input stream (all reader uses except HATM, whose consumption is <= 1/2 word per cycle),
  // so the PK/CT enables never depend on is_valid.
  // ======================================================================================
  logic [2:0]  rd_p_q;
  logic [63:0] rd_prev_q, rd_cur;
  logic [127:0] rd_win, rd_sh;
  logic [63:0] rd_field;
  logic        rd_load, rd_take, rd_fadv, rd_adv;
  logic [11:0] rd_base;
  logic [3:0]  rd_nb;
  logic        rd_fen;         // fetch allowed (reader op, reader state)
  logic        rd_ok;          // buffer head (cur) valid
  logic        rd_pcred;       // stream-independent pop of this cycle (credit)
  logic [8:0]  rf_wa_q, rf_addr;
  logic        rf_issue, rf_v1_q, rf_h1_q;
  logic [63:0] rb_q [2];
  logic [1:0]  rb_n_q;
  logic        rb_rp_q, rb_wp_q, rd_push;
  logic [63:0] rd_ret;

  assign rd_ok    = (rb_n_q != 2'd0);
  assign rd_cur   = rb_q[rb_rp_q];
  assign rd_ret   = op_rd_ct ? (rf_h1_q ? ct_rdata[127:64] : ct_rdata[63:0]) : pk_rdata;
  assign rd_push  = rf_v1_q && !rd_load;
  assign rf_addr  = rd_load ? rd_base[11:3] : rf_wa_q;
  assign rf_issue = rd_fen && (rd_load || (({1'b0, rb_n_q} + {2'd0, rf_v1_q} - {2'd0, rd_pcred}) < 3'd2));
  assign rd_win   = {rd_cur, rd_prev_q};
  assign rd_sh    = rd_win >> {rd_p_q, 3'b000};
  assign rd_field = rd_sh[63:0];
  logic [3:0] rd_pn;
  assign rd_pn  = {1'b0, rd_p_q} + rd_nb;
  assign rd_adv = rd_fadv || (rd_take && rd_pn[3]);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rd_p_q <= '0; rf_wa_q <= '0; rf_v1_q <= 1'b0; rb_n_q <= '0; rb_rp_q <= 1'b0; rb_wp_q <= 1'b0;
    end else begin
      if (rd_load)      rd_p_q <= rd_base[2:0];
      else if (rd_take) rd_p_q <= rd_pn[2:0];
      rf_v1_q <= rf_issue;
      if (rf_issue) rf_wa_q <= rf_addr + 9'd1;
      if (rd_load) begin
        rb_n_q <= '0; rb_rp_q <= 1'b0; rb_wp_q <= 1'b0;
      end else begin
        rb_n_q <= rb_n_q + {1'b0, rd_push} - {1'b0, rd_adv};
        if (rd_adv)  rb_rp_q <= ~rb_rp_q;
        if (rd_push) rb_wp_q <= ~rb_wp_q;
      end
    end
  end
  always_ff @(posedge clk) begin
    rf_h1_q <= rf_addr[0];
    if (rd_push) rb_q[rb_wp_q] <= rd_ret;
    if (rd_adv)  rd_prev_q <= rd_cur;
  end

  // ======================================================================================
  // Per-lane input decode
  // ======================================================================================
  logic signed [15:0] isl [8];
  logic signed [1:0]  el  [8];
  always_comb
    for (int j = 0; j < 8; j++) begin
      isl[j] = is_data[16*j +: 16];
      el[j]  = cr_rdata[16*bt_q[1:0] + 2*j +: 2];       // CAND: 00 0, 01 +1, 11 -1 (2-bit signed)
    end

  // ======================================================================================
  // PKC non-Star: zero-selector compress (selector bits / overflow at accept time)
  // ======================================================================================
  logic [7:0]  zl, zb;
  logic [3:0]  zpre [8];
  logic [3:0]  zpc;
  logic [15:0] sel_q, sel_n;
  logic [4:0]  selcnt_q;
  logic        ovf_q, ovf_n;
  always_comb begin
    for (int j = 0; j < 8; j++) zl[j] = (isl[j][7:0] == 8'h00);
    zpre[0] = 4'd0;
    for (int j = 1; j < 8; j++) zpre[j] = zpre[j-1] + {3'd0, zl[j-1]};
    zpc = zpre[7] + {3'd0, zl[7]};
    // compact the selector bits (bit 8 of the zero-low lanes) in lane order
    zb = '0;
    for (int j = 0; j < 8; j++)
      if (zl[j]) zb[zpre[j][2:0]] = isl[j][8];
    sel_n = sel_q | (16'(zb) << selcnt_q);
    ovf_n = ovf_q || (({1'b0, selcnt_q} + {2'd0, zpc}) > (sel16 ? 6'd16 : 6'd8));
    if (!sel16) sel_n[15:8] = 8'd0;
  end

  // ======================================================================================
  // S0: registered input beat (UOUT, VOUT, HATM)
  // ======================================================================================
  logic         s0_v, s0_last;
  logic [127:0] s0_is;
  logic [79:0]  s0_t;           // Star: T769 fold-table values of the input beat
  logic [79:0]  t769;
  logic [15:0]  s0_e;
  logic [7:0]   s0_cw;
  logic [79:0]  s0_hv;          // HATM: poly_decompress_c2 values
  logic         s1_v, s1_last;
  logic [63:0]  s1_a;
  logic [3:0]   s1_nb;

  // poly_decompress_c2 of the c2 codes at the reader position: v = (code*q + 2^(d-1)) >> d
  logic [79:0] hv;
  always_comb
    for (int j = 0; j < 8; j++) begin
      logic [3:0] cd;
      logic [9:0] vv;
      cd = light ? {1'b0, rd_field[3*j +: 3]} : rd_field[4*j +: 4];
      case ({star, light, cd})
        6'b01_0000: vv = 10'd0;   6'b01_0001: vv = 10'd32;  6'b01_0010: vv = 10'd64;  6'b01_0011: vv = 10'd96;
        6'b01_0100: vv = 10'd129; 6'b01_0101: vv = 10'd161; 6'b01_0110: vv = 10'd193; 6'b01_0111: vv = 10'd225;
        6'b10_0000: vv = 10'd0;   6'b10_0001: vv = 10'd48;  6'b10_0010: vv = 10'd96;  6'b10_0011: vv = 10'd144;
        6'b10_0100: vv = 10'd192; 6'b10_0101: vv = 10'd240; 6'b10_0110: vv = 10'd288; 6'b10_0111: vv = 10'd336;
        6'b10_1000: vv = 10'd385; 6'b10_1001: vv = 10'd433; 6'b10_1010: vv = 10'd481; 6'b10_1011: vv = 10'd529;
        6'b10_1100: vv = 10'd577; 6'b10_1101: vv = 10'd625; 6'b10_1110: vv = 10'd673; 6'b10_1111: vv = 10'd721;
        default:    vv = {cd, 4'b0000} + ((cd >= 4'd8) ? 10'd1 : 10'd0);   // q=257, d=4: 0,16,..,112,129,..,241
      endcase
      hv[10*j +: 10] = vv;
    end

  logic adv, s0_go, s0_can, s0_load, ho_can;
  logic sb_v, sb_last;
  logic [103:0] sb_f;           // 8 x 13-bit codec_lmod fields
  logic [79:0] sb_hv;
  assign ho_can  = !ho_valid || ho_ready;
  assign adv     = !sb_v || (op_q != OP_HATM) || ho_can;   // S0 -> SB -> S1/ho advance together
  assign s0_go   = s0_v && adv;
  assign s0_can  = !s0_v || adv;
  assign s0_load = accept && (op_q != OP_PKC) && !pack_star;

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) s0_v <= 1'b0;
    else        s0_v <= s0_load || (s0_v && !adv);
  always_ff @(posedge clk)
    if (s0_load) begin
      s0_is   <= is_data;
      s0_t    <= t769;
      s0_last <= (bt_q == nbl);
      for (int j = 0; j < 8; j++) s0_e[2*j +: 2] <= (op_q == OP_HATM) ? 2'b00 : el[j];
      s0_cw   <= cm_rdata[8*bt_q[1:0] +: 8];
      s0_hv   <= hv;
    end

  for (genvar j = 0; j < 8; j++) begin : g_t769
    codec_t769 u_t769 (.h({is_data[16*j + 15], is_data[16*j + 10 +: 6]}), .t(t769[10*j +: 10]));
  end

  // ---- stage A (S0 -> SB): residue + e (+ RATIO*cw), or HATM pre-field ----
  logic [103:0] lmf;
  for (genvar j = 0; j < 8; j++) begin : g_lmod
    codec_lmod u_lmod (.star(star), .hatm(op_q == OP_HATM), .cwr((op_q == OP_VOUT) && s0_cw[j]),
                       .x(s0_is[16*j +: 16]), .t769(s0_t[10*j +: 10]), .e(s0_e[2*j +: 2]), .f(lmf[13*j +: 13]));
  end
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) sb_v <= 1'b0;
    else if (adv) sb_v <= s0_v;
  always_ff @(posedge clk)
    if (adv && s0_v) begin
      sb_f    <= lmf;
      sb_hv   <= s0_hv;
      sb_last <= s0_last;
    end

  // ---- stage B (SB -> S1 / ho_data) ----
  logic sb_go;
  assign sb_go = sb_v && adv;
  logic [63:0]  ubytes;
  logic [79:0]  hatm;
  logic [31:0] vfield, vfield_d4;
  logic [23:0] vfield_d3;
  for (genvar j = 0; j < 8; j++) begin : g_lane
    logic [3:0] code;
    logic [9:0] m;
    codec_lcorr u_lc (.star(star), .f(sb_f[13*j +: 13]), .m(m));
    assign ubytes[8*j +: 8] = m[7:0];
    codec_lane u_lane (.star(star), .f(star ? {2'b00, m} : sb_f[13*j +: 12]), .v(sb_hv[10*j +: 10]),
                       .hatm(hatm[10*j +: 10]));
    codec_vcode u_vc (.star(star), .light(light), .v(m), .code(code));
    assign vfield_d3[3*j +: 3] = code[2:0];
    assign vfield_d4[4*j +: 4] = code;
  end
  assign vfield = light ? {8'd0, vfield_d3} : vfield_d4;

  // ---- HATM output register ----
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) ho_valid <= 1'b0;
    else if (sb_go && op_q == OP_HATM) ho_valid <= 1'b1;
    else if (ho_ready)                 ho_valid <= 1'b0;
  end
  always_ff @(posedge clk) if (sb_go && op_q == OP_HATM) ho_data <= hatm;

  // ---- S1: byte field to the writer (PKC low bytes / selector, UOUT bytes, VOUT c2 field) ----
  logic pkc_sel_push, pkc_acc;
  assign pkc_sel_push = (st_q == S_FIN);
  assign pkc_acc      = accept && (op_q == OP_PKC) && !star;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) s1_v <= 1'b0;
    else        s1_v <= (sb_go && op_q != OP_HATM) || pkc_acc || pkc_sel_push;
  always_ff @(posedge clk) begin
    if (pkc_sel_push) begin
      s1_a    <= {48'd0, sel_q};
      s1_nb   <= sel16 ? 4'd2 : 4'd1;
      s1_last <= 1'b1;
    end else if (pkc_acc) begin
      s1_last <= 1'b0;
      s1_nb   <= 4'd8;
      for (int j = 0; j < 8; j++) s1_a[8*j +: 8] <= isl[j][7:0];
    end else if (sb_go) begin
      s1_last <= sb_last;
      if (op_q == OP_UOUT) begin s1_a <= ubytes; s1_nb <= 4'd8; end
      else begin s1_a <= {32'd0, vfield}; s1_nb <= light ? 4'd3 : 4'd4; end
    end
  end


  // ======================================================================================
  // Star CRT pack: 2-beat window (16 coefs) -> 5-coef groups -> 48-bit values -> res words
  // ======================================================================================
  logic [79:0]  pa_q, pb_q;       // beat registers (8 x 10-bit coefficients, canonical input)
  logic [79:0]  is10;
  always_comb for (int j = 0; j < 8; j++) is10[10*j +: 10] = is_data[16*j +: 10];
  logic         pa_v, pb_v;
  logic [2:0]   go_q;             // group offset in {pb, pa}
  logic [7:0]   g_idx_q;          // groups taken
  logic         g_take, g_tail, g_pop;
  logic [3:0]   go_sum;
  logic [159:0] gwin;
  logic [159:0] gsh;
  logic [9:0]   gc [5];
  assign go_sum = {1'b0, go_q} + 4'd5;
  assign g_tail = in_done_q && pa_v && !pb_v && (g_idx_q == 8'd204);
  assign g_take = pack_star && (st_q == S_RUN) &&
                  (g_tail || (pa_v && (g_idx_q != 8'd204) && (go_q <= 3'd3 || pb_v)));
  assign g_pop  = g_take && go_sum[3];
  assign gwin   = {pb_q, pa_q};
  assign gsh    = gwin >> (8'(go_q) * 8'd10);
  always_comb for (int k = 0; k < 5; k++) gc[k] = gsh[10*k +: 10];

  logic g_acc;
  assign g_acc = accept && pack_star;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin pa_v <= 1'b0; pb_v <= 1'b0; go_q <= '0; end
    else if (st_q == S_SETUP) begin pa_v <= 1'b0; pb_v <= 1'b0; go_q <= '0; end
    else begin
      if (g_take) go_q <= go_sum[2:0];
      // pop then push
      if (g_pop) begin
        pa_v <= pb_v || (g_acc && pb_v) || (g_acc && !pb_v);
        pb_v <= g_acc && pb_v;
      end else if (g_acc) begin
        if (!pa_v) pa_v <= 1'b1; else pb_v <= 1'b1;
      end
    end
  end
  always_ff @(posedge clk) begin
    if (g_pop) begin
      if (pb_v) pa_q <= pb_q; else if (g_acc) pa_q <= is10;
      if (g_acc && pb_v) pb_q <= is10;
    end else if (g_acc) begin
      if (!pa_v) pa_q <= is10; else pb_q <= is10;
    end
  end

  // Horner stages
  logic        g0_v, g0_last, h1_v, h1_last, h2_v, h2_last;
  logic [9:0]  g0c [5];
  logic [29:0] h1_lo;
  logic [19:0] h1_hi;
  logic [47:0] h2_tmp;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin g0_v <= 1'b0; h1_v <= 1'b0; h2_v <= 1'b0; end
    else begin g0_v <= g_take; h1_v <= g0_v; h2_v <= h1_v; end
  end
  always_ff @(posedge clk) begin
    g0_last <= g_tail;
    for (int k = 0; k < 5; k++) g0c[k] <= (g_tail && k == 4) ? 10'd0 : gc[k];
    h1_last <= g0_last;
    h1_lo   <= 30'(g0c[0]) + 30'(g0c[1]) * 30'd769 + 30'(g0c[2]) * 30'd591361;
    h1_hi   <= 20'(g0c[3]) + 20'(g0c[4]) * 20'd769;
    h2_last <= h1_last;
    h2_tmp  <= 48'(h1_lo) + 48'(h1_hi) * 48'd454756609;
  end

  // res-word assembler
  logic [47:0] at_q [4];
  logic [1:0]  as_slot_q, em_q;
  logic        fin_q;
  logic        pw_in_v;           // writer input (pack path)
  logic [63:0] pw_in_d;
  logic [3:0]  pw_in_nb;
  logic        pw_in_last;
  always_comb begin
    pw_in_v = 1'b0; pw_in_d = '0; pw_in_nb = 4'd8; pw_in_last = 1'b0;
    if (em_q == 2'd2)      begin pw_in_v = 1'b1; pw_in_d = {at_q[3][31:16], at_q[1]}; end
    else if (em_q == 2'd1) begin pw_in_v = 1'b1; pw_in_d = {at_q[3][47:32], at_q[2]}; end
    else if (h2_v && !h2_last && as_slot_q == 2'd3)
                           begin pw_in_v = 1'b1; pw_in_d = {h2_tmp[15:0], at_q[0]}; end
    else if (fin_q)        begin pw_in_v = 1'b1; pw_in_d = {16'd0, at_q[0]}; pw_in_nb = 4'd5; pw_in_last = 1'b1; end
  end
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin as_slot_q <= '0; em_q <= '0; fin_q <= 1'b0; end
    else if (st_q == S_SETUP) begin as_slot_q <= '0; em_q <= '0; fin_q <= 1'b0; end
    else begin
      if (em_q != 2'd0) em_q <= em_q - 2'd1;
      else if (h2_v && !h2_last && as_slot_q == 2'd3) em_q <= 2'd2;
      if (h2_v && !h2_last) as_slot_q <= as_slot_q + 2'd1;
      if (h2_v && h2_last) fin_q <= 1'b1;
      else if (fin_q && em_q == 2'd0) fin_q <= 1'b0;
    end
  end
  always_ff @(posedge clk)
    if (h2_v) begin
      if (h2_last) at_q[0] <= h2_tmp;             // tail group (39 bits): slot 0 is free by then
      else at_q[as_slot_q] <= h2_tmp;
    end

  // ======================================================================================
  // Star CRT unpack: res words -> 48-bit groups -> digits -> 8-coef POLY words
  // ======================================================================================
  logic        ux_v, ux_last;
  logic [47:0] ux_x;
  logic [15:0] uh_q [3];
  logic [7:0]  u_idx_q;           // group index 0..204
  logic        u_run;
  assign u_run = unpack_star && (st_q == S_RUN) && !in_done_q && rd_ok;
  always_comb begin
    ux_v = u_run;
    ux_last = (u_idx_q == 8'd204);
    if (ux_last)                    ux_x = {9'd0, rd_field[38:0]};
    else if (u_idx_q[1:0] == 2'd3)  ux_x = {uh_q[2], uh_q[1], uh_q[0]};
    else                            ux_x = rd_field[47:0];
  end
  always_ff @(posedge clk)
    if (u_run && !ux_last && u_idx_q[1:0] != 2'd3) uh_q[u_idx_q[1:0]] <= rd_field[63:48];

  logic        ud_v, ud_last;
  logic [49:0] ud_d;
  codec_crt_unpack u_crt (
    .clk(clk), .rst_n(rst_n), .in_valid(ux_v), .in_x(ux_x), .in_tag(ux_last),
    .out_valid(ud_v), .out_tag(ud_last), .out_d(ud_d)
  );

  logic [9:0] ob_q [12];
  logic [3:0] ob_cnt_q, ob_new;
  logic       ob_emit;
  logic       up_fin_q;           // last unpack word written
  assign ob_new  = ob_cnt_q + (ud_v ? (ud_last ? 4'd4 : 4'd5) : 4'd0);
  assign ob_emit = ud_v && (ob_new >= 4'd8);
  logic [9:0] obn [12];
  always_comb begin
    for (int i = 0; i < 12; i++) begin
      obn[i] = ob_q[i];
      for (int j = 0; j < 5; j++)
        if (ud_v && (i == j + ob_cnt_q)) obn[i] = ud_d[10*j +: 10];
    end
  end
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin ob_cnt_q <= '0; up_fin_q <= 1'b0; end
    else if (st_q == S_SETUP) begin ob_cnt_q <= '0; up_fin_q <= 1'b0; end
    else begin
      ob_cnt_q <= ob_emit ? ob_new - 4'd8 : ob_new;
      if (ud_v && ud_last) up_fin_q <= 1'b1;
    end
  end
  always_ff @(posedge clk)
    for (int i = 0; i < 12; i++) ob_q[i] <= (ob_emit && i < 4) ? obn[i+8] : obn[i];

  // ======================================================================================
  // PKD non-Star: zero-selector decompress (selector bit window fed byte-wise)
  // ======================================================================================
  logic [15:0]  selwin_q;
  logic [4:0]   selwv_q;
  logic [5:0]   selptr_q;
  logic [7:0]   rz;
  logic [3:0]   rpre [8];
  logic [3:0]   rpc;
  logic [127:0] pkd_word;
  logic         pkd_run;
  assign pkd_run = (op_q == OP_PKD) && !star && (st_q == S_RUN) && !in_done_q && rd_ok;
  always_comb begin
    for (int j = 0; j < 8; j++) rz[j] = (rd_field[8*j +: 8] == 8'h00);
    rpre[0] = 4'd0;
    for (int j = 1; j < 8; j++) rpre[j] = rpre[j-1] + {3'd0, rz[j-1]};
    rpc = rpre[7] + {3'd0, rz[7]};
    for (int j = 0; j < 8; j++)
      pkd_word[16*j +: 16] = rz[j] ? {7'd0, selwin_q[rpre[j][2:0]], 8'd0} : {8'd0, rd_field[8*j +: 8]};
  end
  logic [15:0] sw_n;
  logic [4:0]  swv_n;
  logic [5:0]  sptr_n;
  logic [7:0]  selbyte;
  always_comb begin
    // selector byte selptr_q (Light only: the reference has no capacity guard and reads on)
    selbyte = (light && !selptr_q[5]) ? cm_rdata[8*selptr_q[1:0] +: 8] : 8'd0;
    sw_n   = selwin_q >> rpc;
    swv_n  = selwv_q - {1'b0, rpc};
    sptr_n = selptr_q;
    if (swv_n < 5'd8) begin
      sw_n   = sw_n | (16'(selbyte) << swv_n);
      swv_n  = swv_n + 5'd8;
      sptr_n = selptr_q + 6'd1;
    end
  end
  always_ff @(posedge clk) begin
    if (st_q == S_SELRD && sd_q == 4'd0 && rd_ok) begin
      selwin_q <= sel16 ? rd_field[15:0] : (light ? rd_field[15:0] : {8'd0, rd_field[7:0]});
      selwv_q  <= 5'd16;
      selptr_q <= 6'd2;
    end else if (pkd_run) begin
      selwin_q <= sw_n; selwv_q <= swv_n; selptr_q <= sptr_n;
    end
  end

  // ======================================================================================
  // POLY write registers (PKD, UIN)
  // ======================================================================================
  logic         pw_en_q;
  logic [6:0]   pw_addr_q, ow_q;
  logic [127:0] pw_wdata_q;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin pw_en_q <= 1'b0; ow_q <= '0; end
    else begin
      pw_en_q <= pkd_run || ob_emit;
      if (st_q == S_SETUP) ow_q <= '0;
      else if (ob_emit) ow_q <= ow_q + 7'd1;
    end
  end
  always_ff @(posedge clk) begin
    if (pkd_run) begin
      pw_addr_q <= bt_q; pw_wdata_q <= pkd_word;
    end else begin
      pw_addr_q <= ow_q;
      for (int j = 0; j < 8; j++) pw_wdata_q[16*j +: 16] <= {6'd0, obn[j]};
    end
  end
  assign pw_en    = pw_en_q;
  assign pw_sel   = dst_q;
  assign pw_addr  = pw_addr_q;
  assign pw_wdata = pw_wdata_q;

  // ======================================================================================
  // Writer (PK / CT) and compare
  // ======================================================================================
  logic        w_init, w_in_v, w_in_last, w_busy;
  logic [11:0] w_base;
  logic [63:0] w_in_d;
  logic [3:0]  w_in_nb;
  logic        wo_valid;
  logic [8:0]  wo_word;
  logic [63:0] wo_data;
  logic [7:0]  wo_bmask;
  always_comb begin
    if (pack_star) begin
      w_in_v = pw_in_v; w_in_d = pw_in_d; w_in_nb = pw_in_nb; w_in_last = pw_in_last;
    end else begin
      w_in_v = s1_v; w_in_d = s1_a; w_in_nb = s1_nb; w_in_last = s1_last;
    end
  end
  codec_wr u_wr (
    .clk(clk), .rst_n(rst_n), .init(w_init), .base(w_base),
    .in_valid(w_in_v), .in_data(w_in_d), .in_nb(w_in_nb), .in_last(w_in_last),
    .busy(w_busy), .wo_valid(wo_valid), .wo_word(wo_word), .wo_data(wo_data), .wo_bmask(wo_bmask)
  );

  logic [63:0] wo_bm64;
  always_comb for (int b = 0; b < 8; b++) wo_bm64[8*b +: 8] = {8{wo_bmask[b]}};

  logic        cv_q, chalf_q;
  logic [63:0] cexp_q;
  logic [7:0]  cmsk_q;
  logic        mm_q;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) cv_q <= 1'b0;
    else cv_q <= wo_valid && cmp_q && ((op_q == OP_UOUT) || (op_q == OP_VOUT));
  end
  always_ff @(posedge clk) begin
    chalf_q <= wo_word[0]; cexp_q <= wo_data; cmsk_q <= wo_bmask;
  end
  // CT read-data register: the compared half and its expectation are registered, the compare is one cycle later
  logic        cv2_q;
  logic [63:0] crd_q, cexp2_q, cdiff;
  logic [7:0]  cmsk2_q;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) cv2_q <= 1'b0;
    else        cv2_q <= cv_q;
  end
  always_ff @(posedge clk)
    if (cv_q) begin
      crd_q <= chalf_q ? ct_rdata[127:64] : ct_rdata[63:0];
      cexp2_q <= cexp_q; cmsk2_q <= cmsk_q;
    end
  assign cdiff = crd_q ^ cexp2_q;
  logic cneq;
  always_comb begin
    cneq = 1'b0;
    for (int b = 0; b < 8; b++) cneq = cneq | (cmsk2_q[b] && (cdiff[8*b +: 8] != 8'd0));
  end
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) mm_q <= 1'b0;
    else mm_q <= (mm_q && !cmp_clear) || (cv2_q && cneq);
  end
  assign mismatch = mm_q;

  // ======================================================================================
  // Polar encoder (Encode_m).  x_i = XOR_{p superset of i} u_p (= encode_polar_opt), u = placed m.
  // With i = 32a + k:  x_word[a] = T32( XOR_{b superset of a} u_word[b] ),  T32(v)[k] = XOR_{l sup k} v[l].
  // One word per cycle (2-stage pipeline) into the codeword SRAM; m_i must be stable during ENCM.
  // ======================================================================================
  logic [1023:0] u_pl;
  codec_place u_place (.set(set_q), .m(m_i), .u(u_pl));
  logic [31:0] e_sum, e_t;
  logic [31:0] e_s_q, e_w_q;
  logic [4:0]  e_a1_q, e_a2_q;
  logic        e_v1_q, e_v2_q, enc_run;
  assign enc_run = (op_q == OP_ENCM) && (st_q == S_RUN) && !in_done_q;
  codec_encsum u_esum (.u(u_pl), .a(bt_q[4:0]), .s(e_sum));
  codec_t32    u_t32  (.v(e_s_q), .t(e_t));
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin e_v1_q <= 1'b0; e_v2_q <= 1'b0; end
    else begin e_v1_q <= enc_run; e_v2_q <= e_v1_q; end
  end
  always_ff @(posedge clk) begin
    e_s_q <= e_sum; e_a1_q <= bt_q[4:0];
    e_w_q <= e_t;   e_a2_q <= e_a1_q;
  end

  // codeword SRAM port
  logic [6:0] bt_d;
  assign bt_d = bt_q + {6'd0, accept};
  always_comb begin
    cm_en = 1'b0; cm_we = 1'b0; cm_addr = '0; cm_wdata = e_w_q;
    if (op_q == OP_ENCM) begin
      cm_en = e_v2_q; cm_we = 1'b1; cm_addr = {1'b0, e_a2_q};
    end else if (op_q == OP_VOUT) begin
      cm_en = (st_q == S_CPRIME) || (st_q == S_RUN); cm_addr = {1'b0, bt_d[6:2]};
    end else if (op_q == OP_PKD && light) begin
      if (st_q == S_SELRD) begin
        cm_en = rd_ok; cm_we = 1'b1; cm_addr = {3'b100, sd_q[2:0]};
        cm_wdata = sd_q[0] ? rd_field[63:32] : rd_field[31:0];
      end else begin
        cm_en = (st_q == S_RDP0) || (st_q == S_RDP1) || (st_q == S_RUN);
        cm_addr = {3'b100, (pkd_run ? sptr_n[4:2] : selptr_q[4:2])};
      end
    end
  end

  // ======================================================================================
  // Main control
  // ======================================================================================
  always_comb begin
    is_ready = 1'b0;
    if (st_q == S_RUN && !in_done_q) begin
      case (op_q)
        OP_PKC:           is_ready = star ? (!pa_v || !pb_v || g_pop) : 1'b1;
        OP_UOUT:          is_ready = star ? (!pa_v || !pb_v || g_pop) : s0_can;
        OP_VOUT:          is_ready = s0_can;
        OP_HATM:          is_ready = s0_can && rd_ok;
        default:          is_ready = 1'b0;
      endcase
    end
  end
  assign accept = is_valid && is_ready;

  // reader control
  always_comb begin
    rd_load = 1'b0; rd_base = '0; rd_fadv = 1'b0; rd_take = 1'b0; rd_nb = 4'd8; rd_pcred = 1'b0;
    case (st_q)
      S_SETUP: begin
        rd_load = 1'b1;
        case (op_q)
          OP_PKD:  rd_base = star ? pk_base : sel_base;
          OP_HATM: rd_base = c1off;
          default: rd_base = ct_kcrt;
        endcase
      end
      S_SELP1, S_RDP1: begin rd_fadv = rd_ok; rd_pcred = rd_ok; end
      S_SELRD: if (rd_ok) begin
        rd_take = !light || sd_q[0];
        rd_pcred = rd_take;
        if (!light || sd_q == 4'd7) begin rd_load = 1'b1; rd_base = pk_base; end
      end
      S_RUN: begin
        if (op_q == OP_HATM) begin rd_take = accept; rd_nb = light ? 4'd3 : 4'd4; end
        else if (pkd_run)    begin rd_take = 1'b1; rd_pcred = 1'b1; end
        else if (u_run)      begin rd_take = (u_idx_q[1:0] != 2'd3) || ux_last; rd_pcred = rd_take; end
      end
      default: ;
    endcase
  end
  // fetch from the setup cycle on (the first word is then buffered before the priming states need it)
  assign rd_fen = op_reader && ((st_q == S_SETUP) || (st_q == S_SELP0) || (st_q == S_SELP1) || (st_q == S_SELRD) ||
                                (st_q == S_RDP0) || (st_q == S_RDP1) || (st_q == S_RUN));

  // writer init
  always_comb begin
    w_init = (st_q == S_SETUP);
    case (op_q)
      OP_PKC:  w_base = pk_base;
      OP_VOUT: w_base = c1off;
      default: w_base = ct_ubase;
    endcase
  end

  // RUN end condition per job
  always_comb begin
    case (op_q)
      OP_PKC, OP_UOUT: run_end = pack_star ? g_tail : (accept && bt_q == nbl);
      OP_VOUT, OP_HATM: run_end = accept && (bt_q == nbl);
      OP_PKD:  run_end = star ? (u_run && ux_last) : (pkd_run && bt_q == nbl);
      OP_UIN:  run_end = u_run && ux_last;
      OP_ENCM: run_end = enc_run && (bt_q[4:0] == nwl);
      default: run_end = 1'b1;
    endcase
  end

  assign drain_idle = !s0_v && !sb_v && !s1_v && !ho_valid && !g0_v && !h1_v && !h2_v && (em_q == 2'd0) && !fin_q && !w_busy &&
                      !w_in_v && !cv_q && !cv2_q && !pw_en_q && !e_v1_q && !e_v2_q && (!unpack_star || up_fin_q);

  logic done_n;
  assign done_n = (st_q == S_DRAIN) && drain_idle;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st_q <= S_IDLE; bt_q <= '0; in_done_q <= 1'b0; sd_q <= '0;
      sel_q <= '0; selcnt_q <= '0; ovf_q <= 1'b0; u_idx_q <= '0; g_idx_q <= '0;
      done <= 1'b0; ev_kg_overflow <= 1'b0;
    end else begin
      case (st_q)
        S_IDLE: if (cmd_fire) st_q <= S_SETUP;
        S_SETUP: begin
          bt_q <= '0; in_done_q <= 1'b0; sd_q <= '0; u_idx_q <= '0; g_idx_q <= '0;
          if (op_q == OP_PKC) begin sel_q <= '0; selcnt_q <= '0; ovf_q <= 1'b0; end
          case (op_q)
            OP_PKC:           st_q <= wrs_q ? S_SEED : S_RUN;
            OP_PKD:           st_q <= star ? S_RDP0 : S_SELP0;
            OP_UOUT, OP_VOUT: st_q <= S_CPRIME;
            OP_HATM, OP_UIN:  st_q <= S_RDP0;
            OP_ENCM:          st_q <= S_RUN;
            default:          st_q <= S_DRAIN;
          endcase
        end
        S_SEED: begin
          sd_q <= sd_q + 4'd1;
          if (sd_q == seedw - 4'd1) begin sd_q <= '0; st_q <= S_RUN; end
        end
        S_SELP0: st_q <= S_SELP1;
        S_SELP1: if (rd_ok) st_q <= S_SELRD;
        S_SELRD: if (rd_ok) begin
          sd_q <= sd_q + 4'd1;
          if (!light || sd_q == 4'd7) begin sd_q <= '0; st_q <= S_RDP0; end
        end
        S_RDP0:   st_q <= S_RDP1;
        S_RDP1:   if (rd_ok) st_q <= S_RUN;
        S_CPRIME: st_q <= S_RUN;
        S_RUN: begin
          if (accept || pkd_run || enc_run) begin
            bt_q <= bt_q + 7'd1;
            if (bt_q == nbl) in_done_q <= 1'b1;
          end
          if (u_run) begin
            u_idx_q <= u_idx_q + 8'd1;
            if (ux_last) in_done_q <= 1'b1;
          end
          if (g_take) g_idx_q <= g_idx_q + 8'd1;
          if (pkc_acc) begin
            sel_q <= sel_n; ovf_q <= ovf_n;
            selcnt_q <= ({1'b0, selcnt_q} + {2'd0, zpc} > 6'd31) ? 5'd31 : selcnt_q + {1'b0, zpc};
          end
          if (run_end) begin
            st_q <= (op_q == OP_PKC && !star) ? S_FIN : S_DRAIN;
            in_done_q <= 1'b1;
          end
        end
        S_FIN: st_q <= S_DRAIN;
        S_DRAIN: if (drain_idle) st_q <= S_IDLE;
        default: st_q <= S_IDLE;
      endcase
      done <= done_n;
      ev_kg_overflow <= done_n && (op_q == OP_PKC) && ovf_q;
    end
  end
  assign ovf = ovf_q;

  // ======================================================================================
  // Memory port muxing
  // ======================================================================================
  always_comb begin
    // PK
    pk_en = 1'b0; pk_we = 1'b0; pk_addr = '0; pk_wdata = '0; pk_wmask = '0;
    if (st_q == S_SEED) begin
      pk_en = 1'b1; pk_we = 1'b1; pk_addr = {5'd0, sd_q}; pk_wmask = '1;
      pk_wdata = pk_seed_i[64*sd_q[2:0] +: 64];
    end else if (op_q == OP_PKC) begin
      pk_en = wo_valid; pk_we = 1'b1; pk_addr = wo_word; pk_wdata = wo_data; pk_wmask = wo_bm64;
    end else if (op_q == OP_PKD) begin
      pk_en = rf_issue; pk_we = 1'b0; pk_addr = rf_addr;
    end
    // CT
    ct_en = 1'b0; ct_we = 1'b0; ct_addr = '0; ct_wdata = '0; ct_wmask = '0;
    if (op_rd_ct) begin
      ct_en = rf_issue; ct_addr = rf_addr[8:1];
    end else if ((op_q == OP_UOUT) || (op_q == OP_VOUT)) begin
      ct_en = wo_valid; ct_we = !cmp_q; ct_addr = wo_word[8:1];
      ct_wdata = {wo_data, wo_data};
      ct_wmask = wo_word[0] ? {wo_bm64, 64'd0} : {64'd0, wo_bm64};
    end
    // CAND
    // Star u already contains NTT(e1) (added by the PAU), so Star UOUT reads no candidate
    cr_en   = (((op_q == OP_UOUT) && !star) || (op_q == OP_VOUT)) && ((st_q == S_CPRIME) || (st_q == S_RUN));
    cr_sel  = cslot_q;
    cr_addr = bt_d[6:2];
  end
endmodule
