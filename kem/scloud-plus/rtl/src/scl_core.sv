`timescale 1ns/1ps
// Scloud+ KEM core (SHAKE family): operation sequencer, engines and memory-port arbitration.
// Phase register q (Q_*) is the operating phase.
module scl_core #(parameter NR = 32) (
    input  wire          clk,
    input  wire          rst_n,
    input  wire          go,
    input  wire [1:0]    op,
    input  wire [2:0]    lvl,
    output reg           fin,
    output wire          rnd_ready,
    input  wire          rnd_valid,
    input  wire [63:0]   rnd_data,
    // KEY memory port (128-bit words, half write enables)
    output reg           k_en,
    output reg           k_we,
    output reg  [1:0]    k_hwe,
    output reg  [11:0]   k_addr,
    output reg  [127:0]  k_wdata,
    input  wire [127:0]  k_rdata,
    // CT memory banks
    output reg  [15:0]   c_en,
    output reg  [15:0]   c_we,
    output reg  [127:0]  c_addr,
    output reg  [2047:0] c_wdata,
    input  wire [2047:0] c_rdata
);
  import scl_pkg::*;

  // ---------------- latched command ----------------
  reg  [1:0] cop; reg [2:0] clv;
  wire [11:0] n     = p_n(clv);
  wire [4:0]  mbar  = p_mbar(clv);
  wire [4:0]  nbar  = p_nbar(clv);
  wire [15:0] pkesk = p_pkesk(clv);
  wire [15:0] pkb   = p_pkb(clv);
  wire [15:0] pkl   = p_pk(clv);
  wire [7:0]  hb    = p_hb(clv);
  wire [6:0]  ssb   = p_ss(clv);
  wire [15:0] skl   = p_sk(clv);
  wire [3:0]  sbd   = p_sbd(clv), ebd = p_ebd(clv);
  wire        s256  = p_samp256(clv);
  wire [11:0] w_tail = (pkesk + pkb) >> 4;        // pk tail (seedA) word
  wire [11:0] w_hpk  = (pkesk + pkl) >> 4;        // H(pk) field word
  wire [11:0] w_z    = (skl - {8'd0, hb}) >> 4;   // z field word
  wire [11:0] w_r2   = KW_R1 + {8'd0, hb[7:4]};   // r2 (after seedA || r1 or r1)
  wire [11:0] w_k    = KW_RK + {8'd0, hb[7:4]};
  // Decaps: ct is copied above sk during the BW decode; K(k||ct) and K(z||ct) read the copy
  wire [11:0] w_ctc  = (skl + 16'd15) >> 4;
  wire [16:0] ctl    = {1'b0, p_c1b(clv)} + {8'd0, p_c2b(clv)};

  wire        a_mode;    // a matrix pass owns the generator cores
  wire        q_cp;      // ct copy running (Decaps BW decode phase)
  wire        ke_run;    // KeyGen E stream running alongside the matrix pass
  wire        cp_en, cp_free;
  wire        apk_en;
  // ================= engines =================
  // ---- message source ----
  reg         ms_go_c; reg [7:0] ms_kinds_c; reg [63:0] ms_addrs_c; reg [67:0] ms_lens_c; reg [95:0] ms_cvals_c;
  wire        ms_busy, mo_v, mo_l, mo_r; wire [127:0] mo_d; wire [4:0] mo_n;
  wire        ms_ken; wire [11:0] ms_ka; wire ms_cen; wire [3:0] ms_cb; wire [7:0] ms_ca;
  reg  [3:0]  ms_cb_q;
  wire        ms_kgnt, ms_cgnt;
  reg         klim_en;
  wire [11:0] ap_bwp;
  scl_msgsrc u_src (.clk(clk), .rst_n(rst_n), .start(ms_go_c),
    .kinds(ms_kinds_c), .addrs(ms_addrs_c), .lens(ms_lens_c),
    .cvals(ms_cvals_c), .mbar(mbar), .rb(p_rb(clv)), .c2b(p_c2b(clv)), .busy(ms_busy),
    .o_valid(mo_v), .o_data(mo_d), .o_nb(mo_n), .o_last(mo_l), .o_ready(mo_r),
    .k_en(ms_ken), .k_addr(ms_ka), .k_gnt(ms_kgnt), .k_lim_en(klim_en), .k_lim(ap_bwp), .k_rdata(k_rdata),
    .c_en(ms_cen), .c_bank(ms_cb), .c_addr(ms_ca), .c_gnt(ms_cgnt), .c_rdata(c_rdata[128*ms_cb_q +: 128]));
  always @(posedge clk) if (ms_cen && ms_cgnt) ms_cb_q <= ms_cb;

  // ---- Keccak hash core (two rounds per cycle) ----
  reg         kh_go; reg [1:0] kh_rate; reg [7:0] kh_pad; reg kh_xof; reg [8:0] kh_olen; reg [11:0] kh_oadr; reg hx_stop;
  wire        kh_busy, kh_lr, kh_xv, kh_x2; wire [127:0] kh_xd; wire kh_wen; wire [11:0] kh_wa; wire [127:0] kh_wd;
  wire        hc_clr, hc_xor, hc_perm, hc_cap, hc_stall, hc_sh, hc_sh2, hc_inen; wire [1:0] hc_rate; wire [127:0] hc_in;
  wire        hc_busy, hc_done, hc_atl; wire [127:0] hc_l01, hc_l23; wire [511:0] hc_slo;
  wire        x_ready;
  wire        kh_hold;
  scl_kc_hash u_kh (.clk(clk), .rst_n(rst_n), .start(kh_go), .rate_sel(kh_rate), .pad(kh_pad), .xof(kh_xof),
    .outlen(kh_olen), .out_addr(kh_oadr), .stop(hx_stop), .w_hold(kh_hold), .busy(kh_busy),
    .l_valid(mo_v && !q_cp), .l_data(mo_d), .l_nb(mo_n), .l_last(mo_l), .l_ready(kh_lr),
    .x_valid(kh_xv), .x_data(kh_xd), .x_two(kh_x2), .x_ready(x_ready),
    .kw_en(kh_wen), .kw_addr(kh_wa), .kw_data(kh_wd),
    .c_clr(hc_clr), .c_xor_go(hc_xor), .c_perm_go(hc_perm), .c_cap_en(hc_cap), .c_stall(hc_stall),
    .c_rate(hc_rate), .c_shift(hc_sh), .c_shift2(hc_sh2), .c_in_en(hc_inen), .c_in(hc_in),
    .c_busy(hc_busy), .c_done(hc_done), .c_at_last(hc_atl), .c_lane01(hc_l01), .c_lane23(hc_l23));
  scl_keccak_hc u_hc (.clk(clk), .rst_n(rst_n), .clr(hc_clr), .xor_go(hc_xor), .perm_go(hc_perm), .cap_en(hc_cap),
    .stall(hc_stall), .busy(hc_busy), .at_last(hc_atl), .done(hc_done), .rate_sel(hc_rate),
    .stg_shift(hc_sh), .stg_shift2(hc_sh2), .stg_in_en(hc_inen), .stg_in(hc_in), .stg_lane01(hc_l01), .stg_lane23(hc_l23), .state_lo(hc_slo));
  // ct copy: words from the message source wait in two slots and slot 0 is written to KEY when
  // the port is free, so the source's ready (and its buffer) depends on registers only
  reg         cs0v, cs1v; reg [127:0] cs0d, cs1d;
  wire        cp_take = q_cp && mo_v && !cs1v;
  assign mo_r = q_cp ? !cs1v : kh_lr;

  // ---- sampler + writer ----
  reg         sm_go, sm_cont; reg [3:0] sm_bd; reg [16:0] sm_cnt;
  reg         wr_go; reg [2:0] wr_mode; reg [11:0] wr_rl, wr_rows; reg [11:0] wr_kb; reg [7:0] wr_cb;
  wire        sm_busy, so_v, so_r; wire [6:0] so_c, so_lim; wire [127:0] so_d;
  wire        wr_busy, wr_mism, wk_en; wire [11:0] wk_a; wire [127:0] wk_d; wire [11:0] wr_rdone; wire [7:0] wr_wdone;
  wire        wc_en, wc_we; wire [3:0] wc_b; wire [7:0] wc_a; wire [127:0] wc_d;
  wire        wc_gnt, wk_gnt;
  reg  [3:0]  wc_b_q;
  scl_sampler u_sm (.clk(clk), .rst_n(rst_n), .start(sm_go), .cont(sm_cont), .bd(sm_bd), .count(sm_cnt), .busy(sm_busy),
    .x_valid(kh_xv), .x_data(kh_xd), .x_two(kh_x2), .x_ready(x_ready),
    .o_valid(so_v), .o_cnt(so_c), .o_coef(so_d), .o_lim(so_lim), .o_ready(so_r),
    .rowlen(wr_rl), .ten(wr_mode == 3'd4 || wr_mode == 3'd5));
  scl_coef_writer u_wr (.clk(clk), .rst_n(rst_n), .start(wr_go), .mode(wr_mode), .rowlen(wr_rl), .rows(wr_rows),
    .key_base(wr_kb), .ct_base(wr_cb), .busy(wr_busy), .rows_done(wr_rdone), .words_done(wr_wdone), .mism(wr_mism),
    .i_valid(so_v), .i_cnt(so_c), .i_coef(so_d), .i_lim(so_lim), .i_ready(so_r),
    .kw_en(wk_en), .kw_addr(wk_a), .kw_data(wk_d),
    .cw_en(wc_en), .cw_we(wc_we), .cw_bank(wc_b), .cw_addr(wc_a), .cw_data(wc_d), .c_rdata(c_rdata[128*wc_b_q +: 128]),
    .cw_gnt(wc_gnt), .kw_gnt(wk_gnt));
  always @(posedge clk) if (wc_en) wc_b_q <= wc_b;
  wire        wc_use = wc_en && wc_gnt;
  wire        wk_use = wk_en && wk_gnt;

  // ---- A generator + pass controller ----
  reg  [127:0] seedA;
  wire        ag_start, ag_busy, ag_v, ag_half, ag_last, ag_pop; wire [9:0] ag_ng; wire [128*NR-1:0] ag_w;
  wire        ak_init, ak_perm, ak_stall, ak_shift, ak_shift2; wire [1600*NR-1:0] ak_is;
  wire [NR-1:0] kc_busy, kc_done, kc_atl; wire [128*NR-1:0] kc_l01, kc_l23;
  scl_agen #(.NR(NR)) u_ag (.clk(clk), .rst_n(rst_n), .start(ag_start), .seed(seedA), .rb(p_rb(clv)), .ngroups(ag_ng),
    .busy(ag_busy), .src_v(ag_v), .src_w(ag_w), .src_half(ag_half), .src_last(ag_last), .src_pop(ag_pop),
    .k_init(ak_init), .k_init_state(ak_is), .k_perm(ak_perm), .k_stall(ak_stall), .k_shift(ak_shift), .k_shift2(ak_shift2),
    .k_busy(kc_busy[0]), .k_done(kc_done[0]), .k_at_last(kc_atl[0]), .k_lane01(kc_l01), .k_lane23(kc_l23));
  reg         ap_go; reg [2:0] ap_mode;
  reg         apl;           // the matrix pass of this operation has been launched
  wire [11:0] e_grp;
  wire [7:0]  sp_rdy;
  reg         e1done;
  wire        ap_busy, ap_mism, apk_we; wire [1:0] apk_hwe; wire [11:0] apk_a; wire [127:0] apk_d;
  wire [15:0] apc_en, apc_we, apc_free; wire [127:0] apc_a; wire [2047:0] apc_d;
  scl_apass #(.NR(NR)) u_ap (.clk(clk), .rst_n(rst_n), .start(ap_go), .mode(ap_mode), .lvl(clv), .c2f(1'b1),
    .busy(ap_busy), .mism(ap_mism),
    .g_start(ag_start), .g_ngroups(ag_ng), .g_busy(ag_busy), .g_v(ag_v), .g_w(ag_w), .g_half(ag_half), .g_last(ag_last), .g_pop(ag_pop),
    .k_en(apk_en), .k_we(apk_we), .k_hwe(apk_hwe), .k_addr(apk_a), .k_wdata(apk_d), .k_rdata(k_rdata), .bwp(ap_bwp),
    .c_en(apc_en), .c_we(apc_we), .c_addr(apc_a), .c_wdata(apc_d), .c_rdata(c_rdata),
    .c_busy(wc_en ? (16'd1 << wc_b) : 16'd0), .e_groups(e_grp),
    .e1_ready(e1done), .sp_rdy(sp_rdy), .c_free(apc_free));
  assign      a_mode = ap_busy && (ap_mode <= 3'd2);   // matrix passes own the generator cores

  // ---- Keccak generator cores (one per row) ----
  genvar gi;
  generate
    for (gi = 0; gi < NR; gi = gi + 1) begin : g_kc
      wire [511:0] slo;
      scl_keccak_core u_kc (.clk(clk), .rst_n(rst_n),
        .clr(1'b0), .xor_go(1'b0), .init_go(a_mode ? ak_init : 1'b0),
        .init_state(ak_is[1600*gi +: 1600]), .perm_go(a_mode ? ak_perm : 1'b0),
        .cap_en(1'b1), .stall(a_mode ? ak_stall : 1'b0),
        .busy(kc_busy[gi]), .at_last(kc_atl[gi]), .done(kc_done[gi]),
        .rate_sel(2'd0), .stg_shift(a_mode ? ak_shift : 1'b0),
        .stg_shift2(a_mode ? ak_shift2 : 1'b0), .stg_in_en(1'b0), .stg_in(64'd0), .stg_clr(1'b0),
        .stg_lane0(), .stg_lane01(kc_l01[128*gi +: 128]), .stg_lane23(kc_l23[128*gi +: 128]), .state_lo(slo));
    end
  endgenerate

  // ---- BW decoder ----
  reg         bd_go;
  wire        bd_busy, bdk_en, bdk_we; wire [11:0] bdk_a; wire [127:0] bdk_d;
  wire [15:0] bdc_en, bdc_we; wire [127:0] bdc_a; wire [2047:0] bdc_d;
  scl_bwd u_bd (.clk(clk), .rst_n(rst_n), .start(bd_go), .lvl(clv), .busy(bd_busy),
    .k_en(bdk_en), .k_we(bdk_we), .k_addr(bdk_a), .k_wdata(bdk_d), .k_rdata(k_rdata),
    .c_en(bdc_en), .c_we(bdc_we), .c_addr(bdc_a), .c_wdata(bdc_d), .c_rdata(c_rdata));
  // ---- misc ----
  reg         mi_go; reg [2:0] mi_op; reg [11:0] mi_src, mi_dst; reg [4:0] mi_nw; reg mi_sel;
  wire        mi_busy, mi_mism, mik_en, mik_we; wire [11:0] mik_a; wire [127:0] mik_d;
  wire [15:0] mic_en, mic_we; wire [127:0] mic_a; wire [2047:0] mic_d;
  wire        mi_kgnt;
  scl_misc u_mi (.clk(clk), .rst_n(rst_n), .start(mi_go), .op(mi_op), .lvl(clv), .src(mi_src), .dst(mi_dst), .nw(mi_nw),
    .sel(mi_sel), .k_gnt(mi_kgnt), .busy(mi_busy), .mism(mi_mism),
    .k_en(mik_en), .k_we(mik_we), .k_addr(mik_a), .k_wdata(mik_d), .k_rdata(k_rdata),
    .c_en(mic_en), .c_we(mic_we), .c_addr(mic_a), .c_wdata(mic_d), .c_rdata(c_rdata));

  // ================= sequencer =================
  localparam [4:0]
    Q_IDLE = 5'd0,
    Q_KZ = 5'd1, Q_KA = 5'd2, Q_KF = 5'd3, Q_KS = 5'd4, Q_KTL = 5'd5, Q_KSEED = 5'd6, Q_KAP = 5'd7,
    Q_EM = 5'd8, Q_EH = 5'd9, Q_EG = 5'd10, Q_EF = 5'd11, Q_ESP = 5'd12, Q_ESEED = 5'd13, Q_EAP = 5'd14,
    Q_EFIN = 5'd15, Q_ESS = 5'd17,
    Q_DC1S = 5'd18, Q_DBD = 5'd19, Q_DG = 5'd20, Q_DF = 5'd21, Q_DSP = 5'd22, Q_DSEED = 5'd23, Q_DAP = 5'd24,
    Q_DFIN = 5'd25, Q_DKZ = 5'd26, Q_DSS = 5'd27, Q_DONE = 5'd28;
  reg  [4:0]  q;
  reg  [1:0]  ph;
  reg  [4:0]  rcnt;
  reg         spend;
  reg         fail;          // Decaps re-encryption mismatch
  // KeyGen: E is sampled during the matrix pass, then H(pk) takes the hash core
  localparam [1:0] KS_NONE = 2'd0, KS_E = 2'd1, KS_STOP = 2'd2, KS_H = 2'd3;
  reg  [1:0]  kst;
  // Encaps/Decaps pass: E1 (CT bank tails) then E2 (KEY) from one XOF stream, then (Decaps) K(k||ct)
  localparam [2:0] ES_E1 = 3'd0, ES_E2 = 3'd1, ES_STOP = 3'd2, ES_K = 3'd3, ES_DONE = 3'd4;
  reg  [2:0]  est;

  assign q_cp   = (q == Q_DBD);
  assign ke_run = (q == Q_KAP) && (kst == KS_E);
  // KeyGen E groups in the CT E words: none while S is sampled (the pass may already run) and
  // until the E writer has restarted its count; all once the E stream has finished
  assign e_grp  = (q == Q_KS || (q == Q_KAP && kst == KS_NONE)) ? 12'd0 :
                  ke_run ? (wr_go ? 12'd0 : wr_rdone) : 12'hfff;
  // S / S' sampling: the pass starts once every row but the last is stored and reads the last
  // row's words as the writer stores them
  wire [11:0] samp_rows = (q == Q_KS) ? {7'd0, nbar} : {7'd0, mbar};
  wire        samp_st   = (q == Q_KS) || (q == Q_ESP) || (q == Q_DSP);
  assign sp_rdy = !samp_st ? 8'hff : (ph == 2'd0 || wr_go) ? 8'd0 :
                  (wr_rdone >= samp_rows) ? 8'hff : (wr_rdone + 12'd1 == samp_rows) ? wr_wdone : 8'd0;
  wire        ap_early  = samp_st && ph == 2'd1 && !wr_go && !apl && (wr_rdone + 12'd1 >= samp_rows) &&
                          !mi_busy && !mi_go;
  wire is_pass  = (q == Q_EAP) || (q == Q_DAP);
  wire any_busy = kh_busy || ms_busy || sm_busy || wr_busy || ap_busy || bd_busy || mi_busy || cs0v || cs1v;
  assign rnd_ready = (q == Q_KZ) || (q == Q_KA) || (q == Q_EM);
  wire rbeat = rnd_valid && rnd_ready;
  wire gos  = ap_go || bd_go || mi_go || kh_go || ms_go_c || sm_go || wr_go;

  task automatic seg(input integer i, input [1:0] k, input [15:0] a, input [16:0] l, input [23:0] c);
    begin
      ms_kinds_c[2*i +: 2] = k; ms_addrs_c[16*i +: 16] = a; ms_lens_c[17*i +: 17] = l; ms_cvals_c[24*i +: 24] = c;
    end
  endtask
  localparam [1:0] SK_NONE = 2'd0, SK_KEY = 2'd1, SK_CT = 2'd2, SK_CONST = 2'd3;
  function automatic [15:0] ba(input [11:0] w); ba = {w, 4'd0}; endfunction
  always @(*) begin
    ms_kinds_c = 8'd0; ms_addrs_c = 64'd0; ms_lens_c = 68'd0; ms_cvals_c = 96'd0;
    case (q)
      Q_KF: begin seg(0, SK_CONST, 16'd0, 17'd1, 24'h46); seg(1, SK_KEY, ba(KW_COINS), {9'd0, hb}, 24'd0); end
      Q_KS: seg(0, SK_KEY, ba(KW_R1), {9'd0, hb}, 24'd0);
      Q_KAP: if (kst == KS_E || kst == KS_STOP) seg(0, SK_KEY, ba(w_r2), {9'd0, hb}, 24'd0);
             else begin seg(0, SK_CONST, 16'd0, 17'd1, 24'h48); seg(1, SK_KEY, pkesk, {1'b0, pkl}, 24'd0); end
      Q_EH: begin seg(0, SK_CONST, 16'd0, 17'd1, 24'h48); seg(1, SK_KEY, pkesk, {1'b0, pkl}, 24'd0); end
      Q_EG: begin seg(0, SK_CONST, 16'd0, 17'd1, 24'h47); seg(1, SK_KEY, ba(KW_M), {10'd0, ssb}, 24'd0); seg(2, SK_KEY, ba(KW_HPK), {9'd0, hb}, 24'd0); end
      Q_DG: begin seg(0, SK_CONST, 16'd0, 17'd1, 24'h47); seg(1, SK_KEY, ba(KW_M), {10'd0, ssb}, 24'd0); seg(2, SK_KEY, ba(w_hpk), {9'd0, hb}, 24'd0); end
      Q_EF, Q_DF: begin seg(0, SK_CONST, 16'd0, 17'd1, 24'h46); seg(1, SK_KEY, ba(KW_RK), {9'd0, hb}, 24'd0); end
      Q_ESP, Q_DSP: seg(0, SK_KEY, ba(KW_R1), {9'd0, hb}, 24'd0);
      Q_EAP, Q_DAP: if (est == ES_K) begin seg(0, SK_CONST, 16'd0, 17'd1, 24'h4b); seg(1, SK_KEY, ba(w_k), {9'd0, hb}, 24'd0); seg(2, SK_KEY, ba(w_ctc), ctl, 24'd0); end
                    else seg(0, SK_KEY, ba(w_r2), {9'd0, hb}, 24'd0);
      Q_EFIN: begin seg(0, SK_CONST, 16'd0, 17'd1, 24'h4b); seg(1, SK_KEY, ba(w_k), {9'd0, hb}, 24'd0); seg(2, SK_CT, 16'd0, 17'd0, 24'd0); end
      Q_DKZ: begin seg(0, SK_CONST, 16'd0, 17'd1, 24'h4b); seg(1, SK_KEY, ba(w_z), {9'd0, hb}, 24'd0); seg(2, SK_KEY, ba(w_ctc), ctl, 24'd0); end
      Q_DBD: seg(0, SK_CT, 16'd0, 17'd0, 24'd0);
      default: ;
    endcase
  end

  wire is_hash_fixed = (q == Q_KF) || (q == Q_EH) || (q == Q_EG) || (q == Q_DG) || (q == Q_EF) ||
                       (q == Q_DF) || (q == Q_DKZ);
  wire is_samp = (q == Q_KS) || (q == Q_ESP) || (q == Q_DSP);

  // XOF stream on the current message (sampling)
  task automatic launch_x;
    begin ms_go_c <= 1'b1; kh_go <= 1'b1; kh_xof <= 1'b1; kh_pad <= 8'h1f; kh_rate <= s256 ? 2'd1 : 2'd0; end
  endtask
  // fixed-length SHAKE256 output (F, G, K) to KEY
  task automatic launch_f(input [8:0] olen, input [11:0] oadr);
    begin ms_go_c <= 1'b1; kh_go <= 1'b1; kh_xof <= 1'b0; kh_pad <= 8'h1f; kh_rate <= 2'd1; kh_olen <= olen; kh_oadr <= oadr; end
  endtask
  // H(pk): SHA3-512 when hb = 64, else SHAKE256
  task automatic launch_h(input [11:0] oadr);
    begin
      ms_go_c <= 1'b1; kh_go <= 1'b1; kh_xof <= 1'b0; kh_olen <= {1'b0, hb}; kh_oadr <= oadr;
      if (hb == 8'd64) begin kh_rate <= 2'd2; kh_pad <= 8'h06; end else begin kh_rate <= 2'd1; kh_pad <= 8'h1f; end
    end
  endtask

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      q <= Q_IDLE; ph <= 2'd0; fin <= 1'b0; klim_en <= 1'b0;
      ms_go_c <= 1'b0; kh_go <= 1'b0; hx_stop <= 1'b0;
      sm_go <= 1'b0; wr_go <= 1'b0; ap_go <= 1'b0; bd_go <= 1'b0; mi_go <= 1'b0; spend <= 1'b0; fail <= 1'b0;
      kst <= KS_NONE; est <= ES_DONE; e1done <= 1'b0; apl <= 1'b0;
    end else begin
      fin <= 1'b0; ms_go_c <= 1'b0; kh_go <= 1'b0; hx_stop <= 1'b0;
      sm_go <= 1'b0; wr_go <= 1'b0; ap_go <= 1'b0; bd_go <= 1'b0; mi_go <= 1'b0;
      if (klim_en && !ap_busy && !ap_go) klim_en <= 1'b0;
      case (q)
        Q_IDLE: if (go) begin
          cop <= op; clv <= lvl; rcnt <= 5'd0; ph <= 2'd0; fail <= 1'b0; kst <= KS_NONE; est <= ES_DONE; e1done <= 1'b0;
          apl <= 1'b0;
          q <= (op == 2'd0) ? Q_KZ : (op == 2'd1) ? Q_EM : Q_DC1S;
        end
        Q_KZ, Q_KA, Q_EM: if (rbeat) begin
          rcnt <= rcnt + 5'd1;
          if (q == Q_KZ && {rcnt, 3'b000} + 8'd8 == hb) begin rcnt <= 5'd0; q <= Q_KA; end
          if (q == Q_KA && {rcnt, 3'b000} + 8'd8 == hb) begin rcnt <= 5'd0; q <= Q_KF; ph <= 2'd0; end
          if (q == Q_EM && {rcnt, 3'b000} + 8'd8 == {1'b0, ssb}) begin rcnt <= 5'd0; q <= Q_EH; ph <= 2'd0; end
        end
        Q_KSEED, Q_ESEED, Q_DSEED: begin
          spend <= ~spend;
          if (spend) begin
            seedA <= k_rdata; ph <= 2'd0;
            q <= (q == Q_KSEED) ? Q_KS : (q == Q_ESEED) ? Q_ESP : Q_DSP;
          end
        end
        default: begin
          if (ph == 2'd0) begin
            ph <= 2'd1;
            if (is_hash_fixed) begin
              case (q)
                Q_KF: launch_f({hb, 1'b0} + 9'd16, KW_SEEDA);
                Q_EH: begin launch_h(KW_HPK); mi_go <= 1'b1; mi_op <= 3'd0; end    // mu encoded concurrently
                Q_EG: launch_f({hb, 1'b0}, KW_RK);
                Q_DG: begin launch_f({hb, 1'b0}, KW_RK); mi_go <= 1'b1; mi_op <= 3'd0; end
                Q_EF, Q_DF: launch_f({hb, 1'b0}, KW_R1);
                Q_DKZ: launch_f({2'd0, ssb}, KW_KZ);
                default: ;
              endcase
            end else if (is_samp) begin
              launch_x;
              sm_go <= 1'b1; sm_cont <= 1'b0; wr_go <= 1'b1;
              case (q)
                Q_KS: begin sm_bd <= sbd; sm_cnt <= n * nbar; wr_mode <= 3'd0; wr_rl <= n; wr_rows <= {7'd0, nbar}; wr_kb <= 12'd0; wr_cb <= CW_S; end
                default: begin sm_bd <= sbd; sm_cnt <= n * mbar; wr_mode <= 3'd2; wr_rl <= n; wr_rows <= {7'd0, mbar}; wr_cb <= CW_SP; end
              endcase
            end else begin
              case (q)
                Q_KAP: begin
                  // E (r2) -> CT E words while the pass runs; the pass reads a group's E words
                  // once the writer has stored them
                  kst <= KS_E;
                  launch_x;
                  sm_go <= 1'b1; sm_cont <= 1'b0; sm_bd <= ebd; sm_cnt <= n * nbar;
                  wr_go <= 1'b1; wr_mode <= 3'd1; wr_rl <= {2'd0, nbar, 5'd0}; wr_rows <= {5'd0, n[11:5]}; wr_cb <= CW_E;
                end
                Q_EAP, Q_DAP: begin
                  // E1 (r2) -> CT bank tails, E2 -> KEY, during the pass; the last group adds E1
                  est <= ES_E1; e1done <= 1'b0;
                  launch_x;
                  sm_go <= 1'b1; sm_cont <= 1'b0; sm_bd <= ebd; sm_cnt <= n * mbar;
                  wr_go <= 1'b1; wr_mode <= 3'd2; wr_rl <= n; wr_rows <= {7'd0, mbar}; wr_cb <= CW_E1;
                end
                Q_DBD: begin bd_go <= 1'b1; ms_go_c <= 1'b1; end      // decode and ct copy
                Q_DC1S: begin ap_go <= 1'b1; ap_mode <= 3'd4; end
                Q_KTL: begin mi_go <= 1'b1; mi_op <= 3'd3; mi_src <= KW_SEEDA; mi_dst <= w_tail; mi_nw <= 5'd1; end
                // C2 = C2acc + E2 written while K(k||ct) absorbs k||C1; the message source
                // reads the C2 words once the misc engine has finished (CT grant below)
                Q_EFIN: begin mi_go <= 1'b1; mi_op <= 3'd1; launch_f({2'd0, ssb}, KW_KK); end
                Q_DFIN: begin mi_go <= 1'b1; mi_op <= 3'd2; end
                Q_ESS: begin mi_go <= 1'b1; mi_op <= 3'd4; mi_sel <= 1'b0; end
                Q_DSS: begin mi_go <= 1'b1; mi_op <= 3'd4; mi_sel <= fail; end
                default: ;
              endcase
            end
          end else begin
            if (ap_early) begin
              apl <= 1'b1; ap_go <= 1'b1;
              ap_mode <= (q == Q_KS) ? 3'd0 : (q == Q_ESP) ? 3'd1 : 3'd2;
            end
            if (is_samp) begin
              if (!sm_busy && !wr_busy && !sm_go && !wr_go && apl) begin
                if (!hx_stop && kh_busy) hx_stop <= 1'b1;
                else if (!kh_busy && !ms_busy) begin q <= next_q(q); ph <= 2'd0; spend <= 1'b0; end
              end
            end else if (q == Q_KAP && kst == KS_E) begin
              if (!sm_busy && !wr_busy && !sm_go && !wr_go) begin
                if (kh_busy) hx_stop <= 1'b1;
                kst <= KS_STOP;
              end
            end else if (q == Q_KAP && kst == KS_STOP) begin
              if (!hx_stop && !kh_busy && !ms_busy) begin
                klim_en <= 1'b1; launch_h(w_hpk); kst <= KS_H;
              end
            end else if (is_pass && est != ES_DONE) begin
              case (est)
                ES_E1: if (!sm_busy && !wr_busy && !sm_go && !wr_go) begin
                  e1done <= 1'b1; est <= ES_E2;
                  sm_go <= 1'b1; sm_cont <= 1'b1; sm_bd <= ebd; sm_cnt <= {12'd0, mbar} * {12'd0, nbar};
                  wr_go <= 1'b1; wr_mode <= 3'd3; wr_rl <= {7'd0, mbar} * {7'd0, nbar}; wr_rows <= 12'd1; wr_kb <= KW_E2;
                end
                ES_E2: if (!sm_busy && !wr_busy && !sm_go && !wr_go) begin
                  if (kh_busy) hx_stop <= 1'b1;
                  est <= ES_STOP;
                end
                ES_STOP: if (!hx_stop && !kh_busy && !ms_busy) begin
                  if (q == Q_DAP) begin launch_f({2'd0, ssb}, KW_KK); est <= ES_K; end
                  else est <= ES_DONE;
                end
                ES_K: if (!kh_busy && !ms_busy && !kh_go && !ms_go_c) est <= ES_DONE;
                default: ;
              endcase
            end else if ((q == Q_DG || q == Q_DF) ? (!kh_busy && !ms_busy && !kh_go && !ms_go_c)
                                                  : (!any_busy && !gos)) begin
              ph <= 2'd0; spend <= 1'b0;
              if (q == Q_DAP) fail <= ap_mism;
              if (q == Q_DFIN) begin
                if (fail | mi_mism) begin fail <= 1'b1; q <= Q_DKZ; end else q <= Q_DSS;
              end else q <= next_q(q);
            end
          end
        end
      endcase
      if (q == Q_DONE) begin fin <= 1'b1; q <= Q_IDLE; end
    end
  end

  function automatic [4:0] next_q(input [4:0] s);
    case (s)
      Q_KF: next_q = Q_KTL;  Q_KTL: next_q = Q_KSEED;  Q_KS: next_q = Q_KAP;  Q_KAP: next_q = Q_DONE;
      Q_EH: next_q = Q_EG;   Q_EG: next_q = Q_EF;   Q_EF: next_q = Q_ESEED;  Q_ESP: next_q = Q_EAP;
      Q_EAP: next_q = Q_EFIN; Q_EFIN: next_q = Q_ESS; Q_ESS: next_q = Q_DONE;
      Q_DC1S: next_q = Q_DBD; Q_DBD: next_q = Q_DG; Q_DG: next_q = Q_DF;  Q_DF: next_q = Q_DSEED;
      Q_DSP: next_q = Q_DAP; Q_DAP: next_q = Q_DFIN; Q_DKZ: next_q = Q_DSS; Q_DSS: next_q = Q_DONE;
      default: next_q = Q_DONE;
    endcase
  endfunction

  // ================= memory arbitration =================
  // KEY priority: pass > decoder > random bytes > seed load > misc > writer > hash output > ct copy > message source
  reg  [11:0] cp_a;
  always @(posedge clk)
    if (q_cp && ph == 2'd0) cp_a <= w_ctc;
    else if (cp_en)         cp_a <= cp_a + 12'd1;
  wire        sd_ken = (q == Q_KSEED || q == Q_ESEED || q == Q_DSEED) && !spend;
  wire        rn_ken = rbeat;
  wire [11:0] rn_ka  = ((q == Q_KZ) ? w_z : (q == Q_KA) ? KW_COINS : KW_M) + {8'd0, rcnt[4:1]};
  wire        k_hi   = apk_en || bdk_en || rn_ken || sd_ken;
  assign      mi_kgnt = !k_hi;
  assign      wk_gnt  = !(k_hi || mik_en);
  assign      kh_hold = k_hi || mik_en || wk_use;
  assign      cp_free = !(k_hi || mik_en || wk_use || kh_wen);
  assign      cp_en   = cs0v && cp_free;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      cs0v <= 1'b0; cs1v <= 1'b0;
    end else if (!cs0v || cp_en) begin
      if (cs1v) begin cs0v <= 1'b1; cs0d <= cs1d; cs1v <= 1'b0; end
      else begin cs0v <= cp_take; if (cp_take) cs0d <= mo_d; end
    end else if (cp_take) begin
      cs1v <= 1'b1; cs1d <= mo_d;
    end
  end
  assign      ms_kgnt = cp_free && !cp_en;
  // CT priority per bank: pass > decoder > misc > writer > message source (misc writes without a
  // grant; the writer holds its word until granted)
  assign      wc_gnt  = !(apc_en[wc_b] || bdc_en[wc_b] || mic_en[wc_b]);
  assign      ms_cgnt = !(apc_en[ms_cb] || bdc_en[ms_cb] || (wc_use && wc_b == ms_cb) || mic_en[ms_cb]) &&
                        !(q == Q_EFIN && (mi_busy || mi_go) && ms_cb == 4'd0 && ms_ca[7:6] == 2'b11);
  integer b;
  always @(*) begin
    k_en = 1'b0; k_we = 1'b0; k_hwe = 2'b11; k_addr = 12'd0; k_wdata = 128'd0;
    if (apk_en)        begin k_en = 1'b1; k_we = apk_we; k_hwe = apk_hwe; k_addr = apk_a; k_wdata = apk_d; end
    else if (bdk_en)   begin k_en = 1'b1; k_we = bdk_we; k_addr = bdk_a; k_wdata = bdk_d; end
    else if (rn_ken)   begin k_en = 1'b1; k_we = 1'b1; k_hwe = rcnt[0] ? 2'b10 : 2'b01; k_addr = rn_ka; k_wdata = {rnd_data, rnd_data}; end
    else if (sd_ken)   begin k_en = 1'b1; k_addr = w_tail; end
    else if (mik_en)   begin k_en = 1'b1; k_we = mik_we; k_addr = mik_a; k_wdata = mik_d; end
    else if (wk_en)    begin k_en = 1'b1; k_we = 1'b1; k_addr = wk_a; k_wdata = wk_d; end
    else if (kh_wen)   begin k_en = 1'b1; k_we = 1'b1; k_addr = kh_wa; k_wdata = kh_wd; end
    else if (cp_en)    begin k_en = 1'b1; k_we = 1'b1; k_addr = cp_a; k_wdata = cs0d; end
    else if (ms_ken)   begin k_en = 1'b1; k_addr = ms_ka; end
    for (b = 0; b < 16; b = b + 1) begin
      c_en[b] = 1'b0; c_we[b] = 1'b0; c_addr[8*b +: 8] = 8'd0; c_wdata[128*b +: 128] = 128'd0;
      if (apc_en[b]) begin c_en[b] = 1'b1; c_we[b] = apc_we[b]; c_addr[8*b +: 8] = apc_a[8*b +: 8]; c_wdata[128*b +: 128] = apc_d[128*b +: 128]; end
      else if (bdc_en[b]) begin c_en[b] = 1'b1; c_we[b] = bdc_we[b]; c_addr[8*b +: 8] = bdc_a[8*b +: 8]; c_wdata[128*b +: 128] = bdc_d[128*b +: 128]; end
      else if (mic_en[b]) begin c_en[b] = 1'b1; c_we[b] = mic_we[b]; c_addr[8*b +: 8] = mic_a[8*b +: 8]; c_wdata[128*b +: 128] = mic_d[128*b +: 128]; end
      else if (wc_en && wc_b == b) begin c_en[b] = 1'b1; c_we[b] = wc_we; c_addr[8*b +: 8] = wc_a; c_wdata[128*b +: 128] = wc_d; end
      else if (ms_cen && ms_cb == b) begin c_en[b] = 1'b1; c_addr[8*b +: 8] = ms_ca; end
    end
  end

`ifndef SYNTHESIS
  // simulation check: at most one requester per memory port in any cycle
  integer nk, nc, bb2;
  always @(posedge clk) if (rst_n) begin
    nk = apk_en + bdk_en + rn_ken + sd_ken + mik_en + wk_use + kh_wen + cp_en + (ms_ken && ms_kgnt);
    if (q_cp && cp_en && (cp_a >= KW_SEEDA)) $display("%m: ERROR ct copy reaches the KEY scratch at %0t", $time);
    if (nk > 1) $display("%m: ERROR KEY port conflict (%0d requesters) at %0t", nk, $time);
    if (kh_wen && kh_hold) $display("%m: ERROR hash write while held at %0t", $time);
    for (bb2 = 0; bb2 < 16; bb2 = bb2 + 1) begin
      nc = (ms_cen && ms_cgnt && ms_cb == bb2) + (wc_use && wc_b == bb2) + apc_en[bb2] + bdc_en[bb2] + mic_en[bb2];
      if (nc > 1) $display("%m: ERROR CT bank %0d conflict (%0d requesters) at %0t", bb2, nc, $time);
    end
  end
`endif
endmodule
