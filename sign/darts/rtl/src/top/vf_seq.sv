// vf_seq — Verify sequencer (crypto_sign_verify).
//
// Overlapped organisation (all started at vf_start):
//  * sig_unpack (u_su) decodes the signature from io1 (3 read ports); z1 beats go into a z FIFO held
//    in two borrowed R-pool macros (kg_rp ports 0/1, 512 x 128 bit), so the hb decoder never waits for
//    the poly engine; h rows / c_vec feed fp_unit.
//  * phA: mu = pseudohash(pk || m) (pk from io0, message from msg_*), then 2 farm tokens; mu is parked
//    in R-pool macro 2 (8 words).
//  * phB: the K(L-1) A1 stream inits (seedA1 || nonce) -> farm contexts 1.., then the challenge
//    pseudohash(w1 || mu): w1 bytes from fp_unit through a w1 FIFO (borrowed macros 0/1 once the z
//    FIFO is drained, so INTT_OUT is never throttled by phB's ~1 B/cycle), then the 8 mu words.
//  * poly engine program (buffers 0..4, LOADOV): the z FIFO feeds the engine's independent loader;
//    z_j is loaded into buffer 0 / 2 / 4 (j = 0 / 1 / 2) back to back as it is decoded, while the
//    engine runs the commands; each z_j then only needs NTTP (NTT with ping-pong scratch). NTTP leaves
//    its result in the scratch buffer for N=512 (odd layer count) and in the data buffer for N=1024.
//    Column order, A1(i,j) = row i, column j+1:
//      K=1      : NTTP 0,1 | BMA 3=A0*1 | NTTP 2,0 | BMA 3+=A1(0,0)*0 | INTT_OUT 3 (scr 1) -> row 0
//      K=2 N=512: NTTP 0,1 | BMA 3=A0r0*1 | NTTP 2,0 | BMA 3+=A1(0,0)*0 | BMA 2=A0r1*1 | BMA 2+=A1(1,0)*0 |
//                 NTTP 4,1 | BMA 3+=A1(0,1)*1 | INTT_OUT 3 (scr 0) | BMA 2+=A1(1,1)*1 | INTT_OUT 2 (scr 4)
//      K=2 N=1024: same order with z^_0 in 0, z^_1 in 2 (NTTP 2,1), z^_2 in 4 (NTTP 4,0), row-1
//                 accumulator 1, INTT_OUT scratch 0
//    The row-first K=2 order is slower: mean +16 (DARTS256)
//    and +31 (DARTS512) cycles vs this order (row 1 then ends later; with the faster phB the end is set by the pe reaching row 1).
//    (A0 rows via the shared a0_unpack u_a0u (look-ahead in_ready); A1 via a1_gen.)
//  * challenge: farm squeeze blocks into chal_sampler (next block's tokens prefetched, see u_tch),
//    c compared with the signature's c.
//  Reject: sig_unpack fail (early exit: abort all units, drain the rest of the message) or c != c'.
module vf_seq
  import darts_pkg::*;
(
  input  logic          clk,
  input  logic          rst_n,
  // BEGIN GENERATED PORTS
  // farm (xof_farm)
  output logic vf_farm_abort,
  output logic vf_farm_ctx_we,
  output logic [3:0] vf_farm_ctx_idx,
  output logic [255:0] vf_farm_ctx_cv,
  output logic vf_farm_tok_valid,
  input  logic farm_tok_ready,
  output logic [3:0] vf_farm_tok_ctx,
  output logic [31:0] vf_farm_tok_start,
  output logic [31:0] vf_farm_tok_ct,
  output logic [7:0] vf_farm_tok_user,
  input  logic farm_out_valid,
  input  logic [7:0] farm_out_user,
  input  logic [255:0] farm_out_data,
  // phA (ph_engine)
  output logic vf_phA_abort,
  output logic vf_phA_start,
  output logic [63:0] vf_phA_msg_len,
  output logic vf_phA_in_valid,
  input  logic phA_in_ready,
  output logic [63:0] vf_phA_in_data,
  output logic [3:0] vf_phA_in_nbytes,
  input  logic phA_busy,
  input  logic phA_done,
  input  logic [511:0] phA_ds,
  input  logic [255:0] phA_cv1,
  // phB (ph_engine)
  output logic vf_phB_abort,
  output logic vf_phB_start,
  output logic [63:0] vf_phB_msg_len,
  output logic vf_phB_in_valid,
  input  logic phB_in_ready,
  output logic [63:0] vf_phB_in_data,
  output logic [3:0] vf_phB_in_nbytes,
  input  logic phB_busy,
  input  logic phB_done,
  input  logic [511:0] phB_ds,
  input  logic [255:0] phB_cv1,
  // pe (poly_engine)
  output logic vf_pe_abort,
  output logic vf_pe_cmd_valid,
  input  logic pe_cmd_ready,
  output logic [3:0] vf_pe_cmd_op,
  output logic [2:0] vf_pe_cmd_a,
  output logic [2:0] vf_pe_cmd_b,
  output logic [2:0] vf_pe_cmd_d,
  output logic vf_pe_cmd_flag,
  input  logic pe_busy,
  input  logic pe_inv_fail,
  output logic vf_pe_in_valid,
  input  logic pe_in_ready,
  output logic [127:0] vf_pe_in_data,
  output logic vf_pe_a_valid,
  input  logic pe_a_ready,
  output logic [71:0] vf_pe_a_data,
  input  logic pe_out_valid,
  output logic vf_pe_out_ready,
  input  logic [71:0] pe_out_data,
  output logic vf_pe_ld_start,
  output logic [2:0] vf_pe_ld_buf,
  input  logic pe_ld_busy,
  output logic vf_pe_ld_valid,
  input  logic pe_ld_ready,
  output logic [127:0] vf_pe_ld_data,
  // a0u (a0_unpack)
  output logic vf_a0u_abort,
  output logic vf_a0u_start,
  output logic vf_a0u_in_valid,
  input  logic a0u_in_ready,
  output logic [63:0] vf_a0u_in_data,
  input  logic a0u_out_valid,
  output logic vf_a0u_out_ready,
  input  logic [71:0] a0u_out_data,
  input  logic a0u_done,
  input  logic a0u_busy,
  // a1g (a1_gen)
  output logic vf_a1g_abort,
  output logic vf_a1g_start,
  output logic vf_a1g_in_valid,
  output logic [255:0] vf_a1g_in_data,
  input  logic [4:0] a1g_credit,
  input  logic a1g_need_block,
  input  logic a1g_a_valid,
  output logic vf_a1g_a_ready,
  input  logic [71:0] a1g_a_data,
  input  logic a1g_done,
  input  logic a1g_busy,
  // chal (chal_sampler)
  output logic vf_chal_abort,
  output logic vf_chal_start,
  output logic vf_chal_in_valid,
  output logic [255:0] vf_chal_in_data,
  input  logic [4:0] chal_credit,
  input  logic chal_need_block,
  input  logic chal_busy,
  input  logic chal_done,
  input  logic [1023:0] chal_c_vec,
  // fpu (fp_unit)
  output logic vf_fpu_abort,
  output logic vf_fpu_start,
  output logic vf_fpu_vmode,
  output logic vf_fpu_row,
  input  logic fpu_busy,
  input  logic fpu_done,
  output logic vf_fpu_in_valid,
  input  logic fpu_in_ready,
  output logic [71:0] vf_fpu_in_data,
  input  logic fpu_y_ce,
  input  logic [2:0] fpu_y_poly,
  input  logic [7:0] fpu_y_addr,
  output logic [127:0] vf_fpu_y_rdata,
  input  logic fpu_w_we,
  input  logic fpu_w_poly,
  input  logic [7:0] fpu_w_addr,
  input  logic [127:0] fpu_w_wdata,
  output logic [1023:0] vf_fpu_c_vec,
  input  logic fpu_hb_rd_en,
  input  logic [8:0] fpu_hb_rd_addr,
  output logic [43:0] vf_fpu_hb_rd_data,
  input  logic fpu_hbo_valid,
  output logic vf_fpu_hbo_ready,
  input  logic [63:0] fpu_hbo_data,
  input  logic [3:0] fpu_hbo_nbytes,  // END GENERATED PORTS
  input  logic [1:0]    mode_q,
  input  logic [31:0]   mlen_q,
  input  logic          vf_start,
  output logic          vf_done,
  output logic          vf_rej,
  input  logic          msg_valid,
  input  logic [63:0]   msg_data,
  output logic          vf_msg_ready,
  output logic [2:0]        vf_io0_req, vf_io0_we,
  output logic [2:0][9:0]   vf_io0_addr,
  output logic [2:0][63:0]  vf_io0_wdata, vf_io0_wmask,
  input  logic [2:0]        io0_gnt_vf, io0_rvalid_vf,
  input  logic [63:0]       io0_rdata,
  output logic [2:0]        vf_io1_req, vf_io1_we,
  output logic [2:0][9:0]   vf_io1_addr,
  output logic [2:0][63:0]  vf_io1_wdata, vf_io1_wmask,
  input  logic [2:0]        io1_gnt_vf, io1_rvalid_vf,
  input  logic [63:0]       io1_rdata,
  input  logic [255:0]      fhold,
  output logic [2:0]        vfq_rp_ce, vfq_rp_we,
  output logic [2:0][8:0]   vfq_rp_addr,
  output logic [2:0][63:0]  vfq_rp_wdata,
  input  logic [2:0][63:0]  kg_rp_rdata
);
  localparam logic [7:0] U_A1 = 8'h01, U_CH = 8'h02, U_MU = 8'h80;
  localparam logic [3:0] OP_BMACC = 4'd4, OP_INTT = 4'd6, OP_NTTP = 4'd14;

  // ------------------------------------------------------------------ per-mode constants
  logic        k2, m2;
  logic [9:0]  pkw, qpbw, seedw;
  logic [11:0] chb;                 // packed w1 bytes = K*N*D/8
  logic [2:0]  na1;                 // number of A1 polynomials K*(L-1)
  logic [3:0]  ncmd;
  assign k2    = (mode_q != 2'd0);
  assign m2    = (mode_q == 2'd2);
  assign pkw   = (mode_q == 2'd0) ? 10'd140 : (mode_q == 2'd1) ? 10'd276 : 10'd584;
  assign qpbw  = m2 ? 10'd288 : 10'd136;
  assign seedw = m2 ? 10'd8 : 10'd4;
  assign chb   = (mode_q == 2'd0) ? 12'd640 : (mode_q == 2'd1) ? 12'd1152 : 12'd2560;
  assign na1   = k2 ? 3'd4 : 3'd1;
  assign ncmd  = k2 ? 4'd11 : 4'd5;

  function automatic logic [63:0] fw2le(input logic [255:0] f, input logic [1:0] w);
    logic [63:0] r;
    for (int k = 0; k < 8; k++) r[8*k +: 8] = f[255 - 8*(8*w + k) -: 8];
    return r;
  endfunction

  logic        wphase, wf_wr, wf_rd, wf_dv, wf_pop, wf_sel;
  logic [9:0]  wf_wp, wf_rp;
  logic [10:0] wf_cnt;
  logic [63:0] wf_rq;
  logic [3:0] pc;
  logic [3:0] c_op;
  logic [2:0] c_a, c_b, c_d;
  logic       c_f;
  logic [1:0] c_kind, c_arg;
  logic pe_run, c_ok, c_iss, asrc;
  logic        a0f_v, a0f_busy;
  logic [71:0] a0f_d;

  // ------------------------------------------------------------------ global run / fail control
  logic run, failq, abort_all, fin;
  logic su_fail, su_done, su_done_seen;
  logic [32:0] mb_left;             // message bytes not yet taken from msg_*
  logic        fail_enter;
  assign fail_enter = run && !failq && su_fail;
  logic kill;                       // no new work
  assign kill = !run || failq || su_fail;

  // ------------------------------------------------------------------ sig_unpack + io1 read ports
  logic        su_rd_start [3];
  logic [9:0]  su_rd_word [3], su_rd_count [3];
  logic        su_rd_valid [3], su_rd_ready [3];
  logic [63:0] su_rd_data [3];
  logic [1023:0] su_c;
  logic        su_c_valid, su_z_valid, su_z_ready, su_busy;
  logic [127:0] su_z_data;
  logic [43:0] su_hb_rd_data;
  logic [1:0]  su_hrr;

  sig_unpack u_su (
    .clk, .rst_n, .abort(abort_all), .start(vf_start), .mode(mode_q),
    .rd0_start(su_rd_start[0]), .rd0_word(su_rd_word[0]), .rd0_count(su_rd_count[0]),
    .rd0_valid(su_rd_valid[0]), .rd0_ready(su_rd_ready[0]), .rd0_data(su_rd_data[0]),
    .rd1_start(su_rd_start[1]), .rd1_word(su_rd_word[1]), .rd1_count(su_rd_count[1]),
    .rd1_valid(su_rd_valid[1]), .rd1_ready(su_rd_ready[1]), .rd1_data(su_rd_data[1]),
    .rd2_start(su_rd_start[2]), .rd2_word(su_rd_word[2]), .rd2_count(su_rd_count[2]),
    .rd2_valid(su_rd_valid[2]), .rd2_ready(su_rd_ready[2]), .rd2_data(su_rd_data[2]),
    .c_vec(su_c), .c_valid(su_c_valid), .z_valid(su_z_valid), .z_ready(su_z_ready), .z_data(su_z_data),
    .hb_rd_en(fpu_hb_rd_en), .hb_rd_addr(fpu_hb_rd_addr), .hb_rd_data(su_hb_rd_data),
    .h_row_ready(su_hrr), .busy(su_busy), .done(su_done), .fail(su_fail));

  for (genvar p = 0; p < 3; p++) begin : g_io1
    logic rbusy;
    top_rdport #(.AW(10), .CW(11)) u_rp (
      .clk, .rst_n, .clr(abort_all), .start(su_rd_start[p]), .word(su_rd_word[p]),
      .count({1'b0, su_rd_count[p]}), .req(vf_io1_req[p]), .addr(vf_io1_addr[p]), .gnt(io1_gnt_vf[p]),
      .rvalid(io1_rvalid_vf[p]), .rdata(io1_rdata), .out_valid(su_rd_valid[p]),
      .out_ready(su_rd_ready[p]), .out_data(su_rd_data[p]), .busy(rbusy));
    assign vf_io1_we[p] = 1'b0; assign vf_io1_wdata[p] = '0; assign vf_io1_wmask[p] = '0;
  end

  // ------------------------------------------------------------------ io0 read ports
  // port 0: A0 rows -> a0_unpack (highest priority), port 1: seedA1 -> phB, port 2: pk -> phA
  logic        ra0_start, ra1_start;
  logic [9:0]  ra0_word;
  logic        ra0_v, ra1_v, rmu_v, ra0_r, ra1_r, rmu_r, ra0_busy, ra1_busy, rmu_busy;
  logic [63:0] ra0_d, ra1_d, rmu_d;
  top_rdport #(.AW(10), .CW(11), .D(2)) u_ra0 (
    .clk, .rst_n, .clr(abort_all), .start(ra0_start), .word(ra0_word), .count({1'b0, qpbw}),
    .req(vf_io0_req[0]), .addr(vf_io0_addr[0]), .gnt(io0_gnt_vf[0]), .rvalid(io0_rvalid_vf[0]),
    .rdata(io0_rdata), .out_valid(ra0_v), .out_ready(ra0_r), .out_data(ra0_d), .busy(ra0_busy));
  top_rdport #(.AW(10), .CW(11)) u_ra1 (
    .clk, .rst_n, .clr(abort_all), .start(ra1_start), .word(10'd0), .count({1'b0, seedw}),
    .req(vf_io0_req[1]), .addr(vf_io0_addr[1]), .gnt(io0_gnt_vf[1]), .rvalid(io0_rvalid_vf[1]),
    .rdata(io0_rdata), .out_valid(ra1_v), .out_ready(ra1_r), .out_data(ra1_d), .busy(ra1_busy));
  top_rdport #(.AW(10), .CW(11)) u_rmu (
    .clk, .rst_n, .clr(abort_all), .start(vf_start), .word(10'd0), .count({1'b0, pkw}),
    .req(vf_io0_req[2]), .addr(vf_io0_addr[2]), .gnt(io0_gnt_vf[2]), .rvalid(io0_rvalid_vf[2]),
    .rdata(io0_rdata), .out_valid(rmu_v), .out_ready(rmu_r), .out_data(rmu_d), .busy(rmu_busy));
  assign vf_io0_we = '0;
  assign vf_io0_wdata = '0;
  assign vf_io0_wmask = '0;

  // ------------------------------------------------------------------ farm tokens / contexts
  logic        ctxw_prev;
  logic        ctx_req_a, ctx_req_b, ctx_gnt_a, ctx_gnt_b;
  logic [3:0]  ctx_idx_b;
  assign ctx_gnt_b = ctx_req_b && !ctxw_prev;
  assign ctx_gnt_a = ctx_req_a && !ctx_req_b && !ctxw_prev;
  assign vf_farm_ctx_we  = ctx_gnt_a | ctx_gnt_b;
  assign vf_farm_ctx_idx = ctx_gnt_b ? ctx_idx_b : 4'd0;
  assign vf_farm_ctx_cv  = ctx_gnt_b ? phB_cv1 : phA_cv1;

  logic        a1t_pend, cht_pend, mut_req;
  logic [15:0] a1t_start, cht_start;
  logic [5:0]  a1t_ct, cht_ct;
  logic        mut_ct2;
  logic [2:0]  a1t_k;                    // A1 poly whose tokens are being issued
  logic [5:0]  a1_inf, ch_inf;           // tokens in flight
  logic        a1_cr, ch_cr;
  assign a1_cr = ({1'b0, a1_inf} < {1'b0, a1g_credit}) && (a1_inf != 6'd63);
  assign ch_cr = ({1'b0, ch_inf} < {1'b0, chal_credit});
  logic sel_ch, sel_a1, sel_mu, tok_acc;
  assign sel_ch = cht_pend && !kill;      // no credit gate: next-block tokens are prefetched (see u_tch)
  assign sel_a1 = !sel_ch && a1t_pend && a1_cr && !kill;
  assign sel_mu = !sel_ch && !sel_a1 && mut_req && !kill;
  assign vf_farm_tok_valid = sel_ch | sel_a1 | sel_mu;
  assign tok_acc = vf_farm_tok_valid && farm_tok_ready;
  assign vf_farm_tok_ctx   = sel_ch ? 4'd5 : sel_a1 ? (4'd1 + {1'b0, a1t_k}) : 4'd0;
  assign vf_farm_tok_start = sel_ch ? {16'd0, cht_start} : sel_a1 ? {16'd0, a1t_start} : 32'd0;
  assign vf_farm_tok_ct    = sel_ch ? {26'd0, cht_ct} : sel_a1 ? {26'd0, a1t_ct} : (mut_ct2 ? 32'd2 : 32'd1);
  assign vf_farm_tok_user  = sel_ch ? U_CH : sel_a1 ? U_A1 : U_MU;

  logic out_a1, out_ch, out_mu;
  // farm outputs count only while Verify runs (the farm is shared; KeyGen/Sign reuse the same tags)
  assign out_a1 = farm_out_valid && run && (farm_out_user == U_A1);
  assign out_ch = farm_out_valid && run && (farm_out_user == U_CH);
  assign out_mu = farm_out_valid && run && (farm_out_user == U_MU);
  assign vf_a1g_in_valid  = out_a1;
  assign vf_a1g_in_data   = farm_out_data;
  assign vf_chal_in_valid = out_ch;
  assign vf_chal_in_data  = farm_out_data;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ctxw_prev <= 1'b0; a1_inf <= '0; ch_inf <= '0;
    end else if (abort_all || vf_start) begin
      ctxw_prev <= 1'b0; a1_inf <= '0; ch_inf <= '0;
    end else begin
      ctxw_prev <= vf_farm_ctx_we;
      a1_inf <= a1_inf + {5'd0, tok_acc && sel_a1} - {5'd0, out_a1};
      ch_inf <= ch_inf + {5'd0, tok_acc && sel_ch} - {5'd0, out_ch};
    end
  end

  // ------------------------------------------------------------------ mu chain (phA) + mu store
  typedef enum logic [3:0] {MU_IDLE, MU_FEED, MU_CTX, MU_TOK, MU_WAIT, MU_ST, MU_RDY} mu_st_t;
  mu_st_t      mu_st;
  logic [9:0]  pk_left;
  logic        mu_half;                  // 0: first farm word, 1: second
  logic [1:0]  mu_w;                     // word within the farm word being stored
  logic        mu_wr;
  logic        a_pkph;
  assign a_pkph = (pk_left != 10'd0);
  // phA starts one cycle after vf_start with a registered length (keeps the 33-bit add off the unit
  // input path; phA's in_ready is low until its start, and mu is far off the Verify critical path)
  logic        pha_start_d;
  logic [32:0] pha_len_q;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin pha_start_d <= 1'b0; pha_len_q <= '0; end
    else begin
      pha_start_d <= vf_start;
      pha_len_q   <= {20'd0, pkw, 3'd0} + {1'b0, mlen_q};
    end
  end
  assign vf_phA_start   = pha_start_d;
  assign vf_phA_msg_len = {31'd0, pha_len_q};
  assign vf_phA_in_valid  = (mu_st == MU_FEED) && !kill && (a_pkph ? rmu_v : ((mb_left != 33'd0) && msg_valid));
  assign vf_phA_in_data   = a_pkph ? rmu_d : msg_data;
  assign vf_phA_in_nbytes = a_pkph ? 4'd8 : ((mb_left[32:3] != 30'd0) ? 4'd8 : {1'b0, mb_left[2:0]});
  assign rmu_r = (mu_st == MU_FEED) && !kill && a_pkph && phA_in_ready;
  logic msg_take;
  assign vf_msg_ready = ((mu_st == MU_FEED) && !kill && !a_pkph && (mb_left != 33'd0) && phA_in_ready) ||
                        (failq && (mb_left != 33'd0));
  assign msg_take = vf_msg_ready && msg_valid;
  assign ctx_req_a = (mu_st == MU_CTX) && !kill;
  assign mut_req   = (mu_st == MU_TOK);
  assign mut_ct2   = mu_half;
  assign mu_wr     = (mu_st == MU_ST);
  logic mu_ready;
  assign mu_ready = (mu_st == MU_RDY);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      mu_st <= MU_IDLE; pk_left <= '0; mb_left <= '0; mu_half <= 1'b0; mu_w <= '0;
    end else begin
      if (msg_take) begin   // whole 8-byte beats first, then the 0..7-byte remainder
        if (mb_left[32:3] != 30'd0) mb_left[32:3] <= mb_left[32:3] - 30'd1;
        else mb_left[2:0] <= 3'd0;
      end
      if (vf_phA_in_valid && phA_in_ready && a_pkph) pk_left <= pk_left - 10'd1;
      if (vf_start) begin
        mu_st <= MU_FEED; pk_left <= pkw; mb_left <= {1'b0, mlen_q}; mu_half <= 1'b0; mu_w <= '0;
      end else if (abort_all) begin
        mu_st <= MU_IDLE;
      end else case (mu_st)
        MU_FEED: if (phA_done) mu_st <= MU_CTX;
        MU_CTX:  if (ctx_gnt_a) mu_st <= MU_TOK;
        MU_TOK:  if (tok_acc && sel_mu) mu_st <= MU_WAIT;
        MU_WAIT: if (out_mu) begin mu_st <= MU_ST; mu_w <= '0; end
        MU_ST: begin
          mu_w <= mu_w + 2'd1;
          if (mu_w == 2'd3) begin
            if (mu_half) mu_st <= MU_RDY;
            else begin mu_half <= 1'b1; mu_st <= MU_TOK; end
          end
        end
        default: ;
      endcase
    end
  end

  // ------------------------------------------------------------------ phB: A1 stream inits, challenge
  typedef enum logic [3:0] {PB_IDLE, PB_INIT, PB_IFEED, PB_ICTX, PB_CSTART, PB_CFEED, PB_CCTX,
                            PB_CHAL, PB_CMP, PB_FIN} pb_st_t;
  pb_st_t      pb_st;
  logic [2:0]  pb_k;                     // A1 init index; number of contexts ready = pb_k (after PB_ICTX)
  logic [3:0]  ib_left;                  // seed words left; then the nonce beat
  logic        ib_nonce;
  logic [11:0] chb_fed;                  // w1 bytes given to phB
  logic [3:0]  mu_rd_n;                  // mu words read
  logic        mu_dv;                    // macro-2 read data valid (held in the macro output)
  logic        cf_fp, mu_rd, mu_pop;
  logic        mismatch;
  logic [7:0]  nonce_i, nonce_j;
  // A1 poly k = i + 2(j-1) is generated in the order the pe program consumes it
  assign nonce_i = {7'd0, k2 & pb_k[0]};
  assign nonce_j = {7'd0, k2 & pb_k[1]};
  assign cf_fp = (chb_fed != chb);
  assign vf_phB_start   = (pb_st == PB_INIT || pb_st == PB_CSTART) && !kill;
  assign vf_phB_msg_len = (pb_st == PB_INIT) ? {51'd0, seedw, 3'd0} + 64'd2 : {52'd0, chb} + 64'd64;
  assign ra1_start = (pb_st == PB_INIT) && !kill;
  always_comb begin
    vf_phB_in_valid = 1'b0; vf_phB_in_data = ra1_d; vf_phB_in_nbytes = 4'd8;
    ra1_r = 1'b0; mu_pop = 1'b0;
    if (pb_st == PB_IFEED && !kill) begin
      if (ib_left != 4'd0) begin
        vf_phB_in_valid = ra1_v; ra1_r = phB_in_ready;
      end else if (ib_nonce) begin
        vf_phB_in_valid = 1'b1; vf_phB_in_data = {48'd0, nonce_i, nonce_j}; vf_phB_in_nbytes = 4'd2;
      end
    end else if (pb_st == PB_CFEED && !kill) begin
      if (cf_fp) begin
        vf_phB_in_valid = wf_dv; vf_phB_in_data = {24'd0, wf_rq[39:0]}; vf_phB_in_nbytes = wf_rq[43:40];
      end else begin
        vf_phB_in_valid = mu_dv; vf_phB_in_data = kg_rp_rdata[2];
        mu_pop = mu_dv && phB_in_ready;
      end
    end
  end
  assign mu_rd = (pb_st == PB_CFEED) && !kill && !cf_fp && mu_ready && (mu_rd_n != 4'd8) && (!mu_dv || mu_pop);
  assign ctx_req_b = ((pb_st == PB_ICTX) || (pb_st == PB_CCTX)) && !kill;
  assign ctx_idx_b = (pb_st == PB_CCTX) ? 4'd5 : (4'd1 + {1'b0, pb_k});
  assign vf_chal_start = (pb_st == PB_CCTX) && ctx_gnt_b;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      pb_st <= PB_IDLE; pb_k <= '0; ib_left <= '0; ib_nonce <= 1'b0; chb_fed <= '0; mu_rd_n <= '0;
      mu_dv <= 1'b0; mismatch <= 1'b0;
    end else if (vf_start) begin
      pb_st <= PB_INIT; pb_k <= '0; chb_fed <= '0; mu_rd_n <= '0; mu_dv <= 1'b0; mismatch <= 1'b0;
    end else if (abort_all) begin
      pb_st <= PB_IDLE; mu_dv <= 1'b0;
    end else begin
      if (vf_phB_in_valid && phB_in_ready && pb_st == PB_CFEED && cf_fp) chb_fed <= chb_fed + {8'd0, vf_phB_in_nbytes};
      if (mu_rd) begin mu_rd_n <= mu_rd_n + 4'd1; mu_dv <= 1'b1; end
      else if (mu_pop) mu_dv <= 1'b0;
      case (pb_st)
        PB_INIT: if (!kill) begin pb_st <= PB_IFEED; ib_left <= seedw[3:0]; ib_nonce <= 1'b1; end
        PB_IFEED: begin
          if (ib_left != 4'd0) begin
            if (ra1_v && phB_in_ready) ib_left <= ib_left - 4'd1;
          end else if (ib_nonce && phB_in_ready) ib_nonce <= 1'b0;
          if (phB_done) pb_st <= PB_ICTX;
        end
        PB_ICTX: if (ctx_gnt_b) begin
          pb_k <= pb_k + 3'd1;
          pb_st <= (pb_k + 3'd1 == na1) ? PB_CSTART : PB_INIT;
        end
        PB_CSTART: if (!kill) pb_st <= PB_CFEED;
        PB_CFEED: if (phB_done) pb_st <= PB_CCTX;
        PB_CCTX: if (ctx_gnt_b) pb_st <= PB_CHAL;
        PB_CHAL: if (chal_done) pb_st <= PB_CMP;
        PB_CMP: begin mismatch <= (chal_c_vec != su_c); pb_st <= PB_FIN; end
        default: ;
      endcase
    end
  end

  // challenge squeeze tokens. The tokens of block b+1 are prefetched instead of waiting for need_block:
  // with the 4 words of block b arriving every other cycle from W_b, chal_sampler draws one byte pair per
  // cycle and pulses need_block exactly at W_b+66 (its word buffer is full until then, so a word arriving
  // at or before need_block would be dropped). The prefetch pulse at W_b+2 puts the first word of block
  // b+1 at about W_b+70 (token issue + farm latency 66), i.e. 3-4 cycles after need_block, instead of
  // need_block+68. During the challenge no other farm stream is active, so the timing is fixed. Tokens of
  // a block that turns out not to be needed produce words after done (ignored); abort_all clears the farm.
  logic [2:0] ch_pf_sr;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) ch_pf_sr <= '0;
    else if (abort_all) ch_pf_sr <= '0;
    else ch_pf_sr <= {ch_pf_sr[1:0], out_ch && chal_busy && (chal_credit == 5'd4)};
  end
  logic ch_more;
  assign ch_more = ch_pf_sr[1] && chal_busy;
  top_tokgen u_tch (.clk, .rst_n, .clr(abort_all || vf_start), .init(vf_chal_start), .fb(4'd1), .more(ch_more),
                    .issue(tok_acc && sel_ch), .pend(cht_pend), .t_start(cht_start), .t_ct(cht_ct));

  // ------------------------------------------------------------------ a1_gen control
  logic [2:0] a1_k;                     // polys started
  logic       a1_run;
  // pb_k = number of A1 contexts written (the write happened in an earlier cycle)
  assign vf_a1g_start = !kill && !a1_run && !a1g_busy && (a1_k != na1) && (pb_k > a1_k);
  top_tokgen u_ta1 (.clk, .rst_n, .clr(abort_all || vf_start), .init(vf_a1g_start), .fb(4'd9), .more(a1g_need_block && a1_run),
                    .issue(tok_acc && sel_a1), .pend(a1t_pend), .t_start(a1t_start), .t_ct(a1t_ct));
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      a1_k <= '0; a1_run <= 1'b0; a1t_k <= '0;
    end else if (vf_start || abort_all) begin
      a1_k <= '0; a1_run <= 1'b0; a1t_k <= '0;
    end else begin
      if (vf_a1g_start) begin a1_run <= 1'b1; a1_k <= a1_k + 3'd1; a1t_k <= a1_k; end
      else if (a1g_done) a1_run <= 1'b0;
    end
  end

  // ------------------------------------------------------------------ z FIFO in R-pool macros 0/1
  logic [8:0]   zf_wp, zf_rp;
  logic [9:0]   zf_cnt;
  logic         zf_wv, zf_dv, zf_wr, zf_rd, zf_pop, zf_rdc;
  logic [127:0] zf_wb;
  assign su_z_ready = !zf_wv;
  assign zf_pop = zf_dv && pe_ld_ready;
  assign zf_rdc = (zf_cnt != 10'd0) && (!zf_dv || zf_pop);
  // mode 0 is decode-bound (z writes first); modes 1/2 are engine-bound (reads first)
  assign zf_wr  = zf_wv && (zf_cnt != 10'd512) && (!k2 || !zf_rdc);
  assign zf_rd  = zf_rdc && !zf_wr;
  assign vf_pe_ld_valid = zf_dv;
  assign vf_pe_ld_data  = {kg_rp_rdata[1], kg_rp_rdata[0]};
  assign vf_pe_in_valid = 1'b0;     // Verify loads only through the independent loader
  assign vf_pe_in_data  = '0;

  // ------------------------------------------------------------------ z loads (LOADOV loader)
  // z_j -> buffer 2j, one load at a time, back to back; the target buffers are not used by any
  // command before the load completes (program above). lz_n = loads started.
  logic [1:0] lz_n;
  logic       lz_s1;                // ld_start issued last cycle (ld_busy not yet visible)
  logic       lz_go;
  assign lz_go = run && !kill && (lz_n != (k2 ? 2'd3 : 2'd2)) && !pe_ld_busy && !lz_s1;
  assign vf_pe_ld_start = lz_go;
  assign vf_pe_ld_buf   = {lz_n, 1'b0};
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin lz_n <= '0; lz_s1 <= 1'b0; end
    else if (vf_start || abort_all) begin lz_n <= '0; lz_s1 <= 1'b0; end
    else begin
      lz_s1 <= lz_go;
      if (lz_go) lz_n <= lz_n + 2'd1;
    end
  end
  // load j complete: a later load has started, or it is the last one started and the loader is idle
  function automatic logic lz_done(input logic [1:0] j, input logic [1:0] n, input logic bsy, input logic s1);
    return (n > j + 2'd1) || ((n == j + 2'd1) && !bsy && !s1);
  endfunction
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      zf_wp <= '0; zf_rp <= '0; zf_cnt <= '0; zf_wv <= 1'b0; zf_dv <= 1'b0;
    end else if (vf_start || abort_all) begin
      zf_wp <= '0; zf_rp <= '0; zf_cnt <= '0; zf_wv <= 1'b0; zf_dv <= 1'b0;
    end else begin
      if (su_z_valid && su_z_ready) zf_wv <= 1'b1;
      else if (zf_wr) zf_wv <= 1'b0;
      if (zf_wr) zf_wp <= zf_wp + 9'd1;
      if (zf_rd) zf_rp <= zf_rp + 9'd1;
      zf_cnt <= zf_cnt + {9'd0, zf_wr} - {9'd0, zf_rd};
      if (zf_rd) zf_dv <= 1'b1; else if (zf_pop) zf_dv <= 1'b0;
    end
  end
  always_ff @(posedge clk) if (su_z_valid && su_z_ready) zf_wb <= su_z_data;

  // ------------------------------------------------------------------ w1 byte FIFO (macros 0/1, ping-pong)
  // Once the first INTT_OUT is issued the z FIFO is empty for good; fp_unit's packed w1 beats
  // ({nbytes, 5 data bytes}) are then queued in macros 0/1 (entry e in macro e[0]) so the poly engine
  // is never throttled by the challenge hash; writes alternate macros, so reads find a free cycle.
  assign vf_fpu_hbo_ready = wphase && (wf_cnt != 11'd1024);
  assign wf_wr  = fpu_hbo_valid && vf_fpu_hbo_ready;
  assign wf_pop = wf_dv && phB_in_ready && (pb_st == PB_CFEED) && cf_fp && !kill;
  assign wf_rd  = (pb_st == PB_CFEED) && cf_fp && !kill && (wf_cnt != 11'd0) && (!wf_dv || wf_pop) &&
                  !(wf_wr && (wf_wp[0] == wf_rp[0]));
  assign wf_rq  = kg_rp_rdata[wf_sel];
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      wphase <= 1'b0; wf_wp <= '0; wf_rp <= '0; wf_cnt <= '0; wf_dv <= 1'b0; wf_sel <= 1'b0;
    end else if (vf_start || abort_all) begin
      wphase <= 1'b0; wf_wp <= '0; wf_rp <= '0; wf_cnt <= '0; wf_dv <= 1'b0;
    end else begin
      if (c_iss && c_kind == 2'd3) wphase <= 1'b1;
      if (wf_wr) wf_wp <= wf_wp + 10'd1;
      if (wf_rd) begin wf_rp <= wf_rp + 10'd1; wf_sel <= wf_rp[0]; end
      wf_cnt <= wf_cnt + {10'd0, wf_wr} - {10'd0, wf_rd};
      if (wf_rd) wf_dv <= 1'b1; else if (wf_pop) wf_dv <= 1'b0;
    end
  end

  // R-pool macro ports: 0/1 z FIFO halves (then w1 FIFO), 2 mu store
  always_comb begin
    for (int m = 0; m < 2; m++) begin
      if (!wphase) begin
        vfq_rp_ce[m] = zf_wr | zf_rd; vfq_rp_we[m] = zf_wr; vfq_rp_addr[m] = zf_wr ? zf_wp : zf_rp;
        vfq_rp_wdata[m] = m ? zf_wb[127:64] : zf_wb[63:0];
      end else begin
        logic w_here, r_here;
        w_here = wf_wr && (wf_wp[0] == m[0]);
        r_here = wf_rd && (wf_rp[0] == m[0]);
        vfq_rp_ce[m] = w_here | r_here; vfq_rp_we[m] = w_here;
        vfq_rp_addr[m] = w_here ? wf_wp[9:1] : wf_rp[9:1];
        vfq_rp_wdata[m] = {20'd0, fpu_hbo_nbytes, fpu_hbo_data[39:0]};
      end
    end
  end
  assign vfq_rp_ce[2] = mu_wr | mu_rd;  assign vfq_rp_we[2] = mu_wr;
  assign vfq_rp_addr[2] = mu_wr ? {6'd0, mu_half, mu_w} : {5'd0, mu_rd_n};
  assign vfq_rp_wdata[2] = fw2le(fhold, mu_w);

  // ------------------------------------------------------------------ poly engine program
  // kind: 0 NTTP of z_arg (needs its load), 1 A0 row (arg), 2 A1 poly (arg), 3 INTT_OUT -> fp row (arg)
  always_comb begin
    c_op = OP_NTTP; c_a = 3'd0; c_b = 3'd1; c_d = 3'd0; c_f = 1'b0; c_kind = 2'd0; c_arg = 2'd0;
    if (!k2) begin
      case (pc)
        4'd0: begin c_op = OP_NTTP;  c_a = 3'd0; c_b = 3'd1; c_kind = 2'd0; c_arg = 2'd0; end
        4'd1: begin c_op = OP_BMACC; c_d = 3'd3; c_a = 3'd1; c_f = 1'b1; c_kind = 2'd1; c_arg = 2'd0; end
        4'd2: begin c_op = OP_NTTP;  c_a = 3'd2; c_b = 3'd0; c_kind = 2'd0; c_arg = 2'd1; end
        4'd3: begin c_op = OP_BMACC; c_d = 3'd3; c_a = 3'd0; c_kind = 2'd2; c_arg = 2'd0; end
        default: begin c_op = OP_INTT; c_a = 3'd3; c_b = 3'd1; c_kind = 2'd3; c_arg = 2'd0; end
      endcase
    end else begin
      // z^_0, z^_1, z^_2 buffers and the row-1 accumulator per NTTP result parity
      logic [2:0] h0, h1, h2, r1, s2;
      h0 = m2 ? 3'd0 : 3'd1;  h1 = m2 ? 3'd2 : 3'd0;  h2 = m2 ? 3'd4 : 3'd1;
      r1 = m2 ? 3'd1 : 3'd2;  s2 = m2 ? 3'd0 : 3'd1;
      case (pc)
        4'd0: begin c_op = OP_NTTP;  c_a = 3'd0; c_b = 3'd1; c_kind = 2'd0; c_arg = 2'd0; end
        4'd1: begin c_op = OP_BMACC; c_d = 3'd3; c_a = h0; c_f = 1'b1; c_kind = 2'd1; c_arg = 2'd0; end
        4'd2: begin c_op = OP_NTTP;  c_a = 3'd2; c_b = m2 ? 3'd1 : 3'd0; c_kind = 2'd0; c_arg = 2'd1; end
        4'd3: begin c_op = OP_BMACC; c_d = 3'd3; c_a = h1; c_kind = 2'd2; c_arg = 2'd0; end
        4'd4: begin c_op = OP_BMACC; c_d = r1;   c_a = h0; c_f = 1'b1; c_kind = 2'd1; c_arg = 2'd1; end
        4'd5: begin c_op = OP_BMACC; c_d = r1;   c_a = h1; c_kind = 2'd2; c_arg = 2'd1; end
        4'd6: begin c_op = OP_NTTP;  c_a = 3'd4; c_b = s2; c_kind = 2'd0; c_arg = 2'd2; end
        4'd7: begin c_op = OP_BMACC; c_d = 3'd3; c_a = h2; c_kind = 2'd2; c_arg = 2'd2; end
        4'd8: begin c_op = OP_INTT;  c_a = 3'd3; c_b = 3'd0; c_kind = 2'd3; c_arg = 2'd0; end
        4'd9: begin c_op = OP_BMACC; c_d = r1;   c_a = h2; c_kind = 2'd2; c_arg = 2'd3; end
        default: begin c_op = OP_INTT; c_a = r1; c_b = m2 ? 3'd0 : 3'd4; c_kind = 2'd3; c_arg = 2'd1; end
      endcase
    end
  end
  logic [1:0] fp_done_n;
  always_comb begin
    case (c_kind)
      2'd0: c_ok = lz_done(c_arg, lz_n, pe_ld_busy, lz_s1);
      2'd1: c_ok = !a0f_busy && !ra0_busy;
      2'd2: c_ok = (a1_k > {1'b0, c_arg});
      default: c_ok = su_hrr[c_arg[0]] && su_c_valid && !fpu_busy;
    endcase
  end
  assign c_iss = pe_run && !kill && (pc != ncmd) && pe_cmd_ready && c_ok;
  assign vf_pe_cmd_valid = c_iss;
  assign vf_pe_cmd_op = c_op; assign vf_pe_cmd_a = c_a; assign vf_pe_cmd_b = c_b;
  assign vf_pe_cmd_d = c_d; assign vf_pe_cmd_flag = c_f;
  assign ra0_start    = c_iss && (c_kind == 2'd1);
  assign ra0_word     = seedw + (c_arg[0] ? qpbw : 10'd0);
  assign vf_fpu_start = c_iss && (c_kind == 2'd3);
  logic fp_row;
  assign vf_fpu_row = (c_iss && c_kind == 2'd3) ? c_arg[0] : fp_row;
  assign vf_fpu_vmode = 1'b1;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      pc <= '0; pe_run <= 1'b0; asrc <= 1'b0; fp_row <= 1'b0; fp_done_n <= '0;
    end else if (vf_start) begin
      pc <= '0; pe_run <= 1'b1; asrc <= 1'b0; fp_row <= 1'b0; fp_done_n <= '0;
    end else if (abort_all) begin
      pe_run <= 1'b0;
    end else begin
      if (c_iss) begin
        pc <= pc + 4'd1;
        if (c_kind == 2'd1) asrc <= 1'b0;
        if (c_kind == 2'd2) asrc <= 1'b1;
        if (c_kind == 2'd3) fp_row <= c_arg[0];
      end
      if (fpu_done) fp_done_n <= fp_done_n + 2'd1;
    end
  end
  // a stream: a0_unpack or a1_gen
  assign vf_pe_a_valid    = asrc ? a1g_a_valid : a0f_v;
  assign vf_pe_a_data     = asrc ? a1g_a_data  : a0f_d;
  assign vf_a1g_a_ready   = asrc & pe_a_ready;
  // A0 rows through the shared a0_unpack (u_a0u; look-ahead in_ready fixed in the unit)
  assign vf_a0u_start     = ra0_start;
  assign vf_a0u_in_valid  = ra0_v;
  assign vf_a0u_in_data   = ra0_d;
  assign ra0_r            = a0u_in_ready;
  assign vf_a0u_out_ready = !asrc & pe_a_ready;
  assign a0f_v            = a0u_out_valid;
  assign a0f_d            = a0u_out_data;
  assign a0f_busy         = a0u_busy;
  // INTT_OUT -> fp_unit (Verify mode)
  assign vf_fpu_in_valid   = pe_out_valid;
  assign vf_fpu_in_data    = pe_out_data;
  assign vf_pe_out_ready   = fpu_in_ready;
  assign vf_fpu_c_vec      = su_c;
  assign vf_fpu_hb_rd_data = su_hb_rd_data;
  assign vf_fpu_y_rdata    = '0;

  // ------------------------------------------------------------------ completion
  assign fin = run && !failq && (pb_st == PB_FIN) && su_done_seen && (fp_done_n == (k2 ? 2'd2 : 2'd1));
  assign vf_done = fin || (run && failq && (mb_left == 33'd0));
  assign abort_all = vf_done || fail_enter;
  assign vf_rej    = failq || mismatch;   // valid with vf_done
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      run <= 1'b0; failq <= 1'b0; su_done_seen <= 1'b0;
    end else begin
      if (vf_start) begin run <= 1'b1; failq <= 1'b0; su_done_seen <= 1'b0; end
      else begin
        if (su_done) su_done_seen <= 1'b1;
        if (fail_enter) failq <= 1'b1;
        if (vf_done) run <= 1'b0;
      end
    end
  end

  // unused bundle inputs of units not driven here
  assign vf_farm_abort = abort_all;
  assign vf_phA_abort  = abort_all;
  assign vf_phB_abort  = abort_all;
  assign vf_pe_abort   = abort_all;
  assign vf_a0u_abort  = abort_all;
  assign vf_a1g_abort  = abort_all;
  assign vf_chal_abort = abort_all;
  assign vf_fpu_abort  = abort_all;
endmodule
