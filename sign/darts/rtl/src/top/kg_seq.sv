// kg_seq — KeyGen sequencer (crypto_sign_keypair). Sequential, area-lean (no cycle target).
//
//  1. rnd beats -> phA (sm3_xof_absorb_once of SEEDBYTES) -> farm ctx 0 -> squeeze 2*SEEDBYTES+CRHBYTES:
//     seedbuf[0, SEED+64) is written straight to io0 bytes [0, SEED+64) (seedA1 at its final place, seed_s
//     parked at the start of the A0 area), key to its final sk place.
//  2. K(L-1) A1 stream inits (seedA1 || nonce) on phA -> farm ctx 1.. (row-major order).
//  3. attempt: K+L ternary streams (seed_s || counter+p) -> kg_ternary -> kg_pack (p_pack) -> sk s-region;
//     kg_sqsing reads the s-region back (R-pool macros as FFT scratch) while the poly engine computes
//     NTT(s0), NEG, BASEINV (s0 unpacked from the s-region); reject -> counter += K+L, repeat.
//  4. A0 rows (poly engine, s1/e from the s-region, A1 via a1_gen, halfq*beta via a LOAD_NTT stream)
//     -> kg_pack (q_pack) -> pk A0 area (overwrites the parked seed_s).
//  Poly engine buffers: b0 scratch / NTT(-s0), b1 = NTT(-s0)^-1, b2 load, b3 accumulator.
module kg_seq
  import darts_pkg::*;
(
  input  logic          clk,
  input  logic          rst_n,
  // BEGIN GENERATED PORTS
  // farm (xof_farm)
  output logic kg_farm_abort,
  output logic kg_farm_ctx_we,
  output logic [3:0] kg_farm_ctx_idx,
  output logic [255:0] kg_farm_ctx_cv,
  output logic kg_farm_tok_valid,
  input  logic farm_tok_ready,
  output logic [3:0] kg_farm_tok_ctx,
  output logic [31:0] kg_farm_tok_start,
  output logic [31:0] kg_farm_tok_ct,
  output logic [7:0] kg_farm_tok_user,
  input  logic farm_out_valid,
  input  logic [7:0] farm_out_user,
  input  logic [255:0] farm_out_data,
  // phA (ph_engine)
  output logic kg_phA_abort,
  output logic kg_phA_start,
  output logic [63:0] kg_phA_msg_len,
  output logic kg_phA_in_valid,
  input  logic phA_in_ready,
  output logic [63:0] kg_phA_in_data,
  output logic [3:0] kg_phA_in_nbytes,
  input  logic phA_busy,
  input  logic phA_done,
  input  logic [511:0] phA_ds,
  input  logic [255:0] phA_cv1,
  // phB (ph_engine)
  output logic kg_phB_abort,
  output logic kg_phB_start,
  output logic [63:0] kg_phB_msg_len,
  output logic kg_phB_in_valid,
  input  logic phB_in_ready,
  output logic [63:0] kg_phB_in_data,
  output logic [3:0] kg_phB_in_nbytes,
  input  logic phB_busy,
  input  logic phB_done,
  input  logic [511:0] phB_ds,
  input  logic [255:0] phB_cv1,
  // pe (poly_engine)
  output logic kg_pe_abort,
  output logic kg_pe_cmd_valid,
  input  logic pe_cmd_ready,
  output logic [3:0] kg_pe_cmd_op,
  output logic [2:0] kg_pe_cmd_a,
  output logic [2:0] kg_pe_cmd_b,
  output logic [2:0] kg_pe_cmd_d,
  output logic kg_pe_cmd_flag,
  input  logic pe_busy,
  input  logic pe_inv_fail,
  output logic kg_pe_in_valid,
  input  logic pe_in_ready,
  output logic [127:0] kg_pe_in_data,
  output logic kg_pe_a_valid,
  input  logic pe_a_ready,
  output logic [71:0] kg_pe_a_data,
  input  logic pe_out_valid,
  output logic kg_pe_out_ready,
  input  logic [71:0] pe_out_data,
  output logic kg_pe_ld_start,
  output logic [2:0] kg_pe_ld_buf,
  input  logic pe_ld_busy,
  output logic kg_pe_ld_valid,
  input  logic pe_ld_ready,
  output logic [127:0] kg_pe_ld_data,
  // a0u (a0_unpack)
  output logic kg_a0u_abort,
  output logic kg_a0u_start,
  output logic kg_a0u_in_valid,
  input  logic a0u_in_ready,
  output logic [63:0] kg_a0u_in_data,
  input  logic a0u_out_valid,
  output logic kg_a0u_out_ready,
  input  logic [71:0] a0u_out_data,
  input  logic a0u_done,
  input  logic a0u_busy,
  // a1g (a1_gen)
  output logic kg_a1g_abort,
  output logic kg_a1g_start,
  output logic kg_a1g_in_valid,
  output logic [255:0] kg_a1g_in_data,
  input  logic [4:0] a1g_credit,
  input  logic a1g_need_block,
  input  logic a1g_a_valid,
  output logic kg_a1g_a_ready,
  input  logic [71:0] a1g_a_data,
  input  logic a1g_done,
  input  logic a1g_busy,
  // chal (chal_sampler)
  output logic kg_chal_abort,
  output logic kg_chal_start,
  output logic kg_chal_in_valid,
  output logic [255:0] kg_chal_in_data,
  input  logic [4:0] chal_credit,
  input  logic chal_need_block,
  input  logic chal_busy,
  input  logic chal_done,
  input  logic [1023:0] chal_c_vec,
  // fpu (fp_unit)
  output logic kg_fpu_abort,
  output logic kg_fpu_start,
  output logic kg_fpu_vmode,
  output logic kg_fpu_row,
  input  logic fpu_busy,
  input  logic fpu_done,
  output logic kg_fpu_in_valid,
  input  logic fpu_in_ready,
  output logic [71:0] kg_fpu_in_data,
  input  logic fpu_y_ce,
  input  logic [2:0] fpu_y_poly,
  input  logic [7:0] fpu_y_addr,
  output logic [127:0] kg_fpu_y_rdata,
  input  logic fpu_w_we,
  input  logic fpu_w_poly,
  input  logic [7:0] fpu_w_addr,
  input  logic [127:0] fpu_w_wdata,
  output logic [1023:0] kg_fpu_c_vec,
  input  logic fpu_hb_rd_en,
  input  logic [8:0] fpu_hb_rd_addr,
  output logic [43:0] kg_fpu_hb_rd_data,
  input  logic fpu_hbo_valid,
  output logic kg_fpu_hbo_ready,
  input  logic [63:0] fpu_hbo_data,
  input  logic [3:0] fpu_hbo_nbytes,  // END GENERATED PORTS
  input  logic [1:0]    mode_q,
  input  logic          kg_start,
  output logic          kg_done,
  input  logic          rnd_valid,
  input  logic [63:0]   rnd_data,
  output logic          kg_rnd_ready,
  output logic [2:0]        kg_io0_req, kg_io0_we,
  output logic [2:0][9:0]   kg_io0_addr,
  output logic [2:0][63:0]  kg_io0_wdata, kg_io0_wmask,
  input  logic [2:0]        io0_gnt_kg, io0_rvalid_kg,
  input  logic [63:0]       io0_rdata,
  input  logic [255:0]      fhold,
  output logic [2:0]        kgq_rp_ce, kgq_rp_we,
  output logic [2:0][8:0]   kgq_rp_addr,
  output logic [2:0][63:0]  kgq_rp_wdata,
  input  logic [2:0][63:0]  kg_rp_rdata
);
  localparam logic [7:0] U_A1 = 8'h01, U_TN = 8'h02, U_SD = 8'h80;
  localparam logic [3:0] OP_LNTT = 4'd2, OP_BMACC = 4'd4, OP_BM = 4'd5, OP_OUT = 4'd7, OP_NEG = 4'd8,
                         OP_ADD = 4'd9, OP_SUB = 4'd10, OP_FM = 4'd11, OP_BINV = 4'd12;

  // ------------------------------------------------------------------ per-mode constants
  logic        k2, m2;
  logic [9:0]  seedw, pkw, keyw, qpbw, nw32, sqw;
  logic [2:0]  na1, np, nwq;
  logic [3:0]  tfb;
  logic [4:0]  pc_end;
  logic [17:0] halfq;
  assign k2     = (mode_q != 2'd0);
  assign m2     = (mode_q == 2'd2);
  assign seedw  = m2 ? 10'd8 : 10'd4;
  assign pkw    = (mode_q == 2'd0) ? 10'd140 : (mode_q == 2'd1) ? 10'd276 : 10'd584;
  assign keyw   = (mode_q == 2'd0) ? 10'd188 : (mode_q == 2'd1) ? 10'd356 : 10'd744;
  assign qpbw   = m2 ? 10'd288 : 10'd136;
  assign nw32   = m2 ? 10'd32 : 10'd16;                       // words per packed ternary poly
  assign sqw    = (mode_q == 2'd0) ? 10'd48 : (mode_q == 2'd1) ? 10'd80 : 10'd160;
  assign na1    = k2 ? 3'd4 : 3'd1;
  assign np     = k2 ? 3'd5 : 3'd3;
  assign nwq    = m2 ? 3'd6 : 3'd4;                           // farm words of seedbuf
  assign tfb    = (mode_q == 2'd0) ? 4'd3 : (mode_q == 2'd1) ? 4'd2 : 4'd5;
  assign pc_end = k2 ? 5'd25 : 5'd13;
  assign halfq  = m2 ? 18'd130305 : 18'd65409;

  function automatic logic [63:0] fw2le(input logic [255:0] f, input logic [1:0] w);
    logic [63:0] r;
    for (int k = 0; k < 8; k++) r[8*k +: 8] = f[255 - 8*(8*w + k) -: 8];
    return r;
  endfunction

  // ------------------------------------------------------------------ main FSM
  typedef enum logic [4:0] {KS_IDLE, KS_RND, KS_SCTX, KS_STOK, KS_SWAIT, KS_SWR, KS_AINIT, KS_AFEED,
                            KS_ACTX, KS_TINIT, KS_TFEED, KS_TCTX, KS_TRUN, KS_CHK, KS_DEC, KS_A0,
                            KS_FIN} ks_t;
  ks_t         st;
  logic [3:0]  rb_left;                // rnd beats
  logic [2:0]  sc;                     // seedbuf farm word
  logic [1:0]  sw;                     // IOB word within the farm word
  logic [2:0]  ak;                     // A1 init index
  logic [2:0]  tp;                     // ternary poly index in the attempt
  logic [15:0] counter;                // reference uint16 counter
  logic [3:0]  fw_left;                // ph feed: IOB words left
  logic        fnonce;                 // ph feed: nonce beat pending
  logic        abort_all;
  assign abort_all = kg_done;

  // io0 read port 1 (ph feed / s-unpacker) and 2 (sqsing input)
  logic        r1_start, r1_v, r1_r, r1_busy, r2_start, r2_v, r2_r, r2_busy;
  logic [9:0]  r1_word;
  logic [10:0] r1_cnt;
  logic [63:0] r1_d, r2_d;
  top_rdport #(.AW(10), .CW(11)) u_r1 (
    .clk, .rst_n, .clr(abort_all), .start(r1_start), .word(r1_word), .count(r1_cnt),
    .req(kg_io0_req[1]), .addr(kg_io0_addr[1]), .gnt(io0_gnt_kg[1]), .rvalid(io0_rvalid_kg[1]),
    .rdata(io0_rdata), .out_valid(r1_v), .out_ready(r1_r), .out_data(r1_d), .busy(r1_busy));
  top_rdport #(.AW(10), .CW(11)) u_r2 (
    .clk, .rst_n, .clr(abort_all), .start(r2_start), .word(pkw), .count({1'b0, sqw}),
    .req(kg_io0_req[2]), .addr(kg_io0_addr[2]), .gnt(io0_gnt_kg[2]), .rvalid(io0_rvalid_kg[2]),
    .rdata(io0_rdata), .out_valid(r2_v), .out_ready(r2_r), .out_data(r2_d), .busy(r2_busy));
  assign kg_io0_we[2:1] = 2'b00;
  assign kg_io0_wdata[1] = '0; assign kg_io0_wdata[2] = '0;
  assign kg_io0_wmask[1] = '0; assign kg_io0_wmask[2] = '0;

  // ------------------------------------------------------------------ phA feeding
  logic ph_feed;                         // KS_AFEED / KS_TFEED
  logic [15:0] nonce;
  logic [2:0]  ai, aj;
  assign ai = k2 ? {2'd0, ak[1]} : 3'd0;
  assign aj = k2 ? {2'd0, ak[0]} : 3'd0;
  assign nonce = (st == KS_TFEED) ? (counter + {13'd0, tp}) : {5'd0, ai, 5'd0, aj};
  assign ph_feed = (st == KS_AFEED) || (st == KS_TFEED);
  assign kg_phA_start   = (st == KS_RND && rb_left == 4'hF) || st == KS_AINIT || st == KS_TINIT;
  assign kg_phA_msg_len = (st == KS_RND) ? {51'd0, seedw, 3'd0} :
                          (st == KS_AINIT) ? {51'd0, seedw, 3'd0} + 64'd2 : 64'd66;
  always_comb begin
    kg_phA_in_valid = 1'b0; kg_phA_in_data = r1_d; kg_phA_in_nbytes = 4'd8; kg_rnd_ready = 1'b0;
    if (st == KS_RND && rb_left != 4'hF && rb_left != 4'd0) begin
      kg_phA_in_valid = rnd_valid; kg_phA_in_data = rnd_data; kg_rnd_ready = phA_in_ready;
    end else if (ph_feed) begin
      if (fw_left != 4'd0) kg_phA_in_valid = r1_v;
      else if (fnonce) begin
        kg_phA_in_valid = 1'b1; kg_phA_in_data = {48'd0, nonce}; kg_phA_in_nbytes = 4'd2;
      end
    end
  end

  // ------------------------------------------------------------------ farm
  logic [4:0]  kg_ternary_credit;
  logic        kg_ternary_need_block;
  logic        ctxw_prev, ctx_req, ctx_gnt;
  logic [3:0]  ctx_idx;
  assign ctx_req = (st == KS_SCTX) || (st == KS_ACTX) || (st == KS_TCTX);
  assign ctx_gnt = ctx_req && !ctxw_prev;
  assign ctx_idx = (st == KS_SCTX) ? 4'd0 : (st == KS_ACTX) ? (4'd1 + {1'b0, ak}) : 4'd5;
  assign kg_farm_ctx_we  = ctx_gnt;
  assign kg_farm_ctx_idx = ctx_idx;
  assign kg_farm_ctx_cv  = phA_cv1;

  logic        a1t_pend, tnt_pend;
  logic [15:0] a1t_start, tnt_start;
  logic [5:0]  a1t_ct, tnt_ct;
  logic [2:0]  a1t_k;
  logic [5:0]  a1_inf, tn_inf;
  logic        sel_a1, sel_tn, sel_sd, tok_acc, tern_start, a1g_go;
  assign sel_tn = tnt_pend && (tn_inf == 6'd0) && (kg_ternary_credit != 5'd0) && !kg_done;
  assign sel_a1 = !sel_tn && a1t_pend && ({1'b0, a1_inf} < {1'b0, a1g_credit}) && !kg_done;
  assign sel_sd = !sel_tn && !sel_a1 && (st == KS_STOK);
  assign kg_farm_tok_valid = sel_tn | sel_a1 | sel_sd;
  assign tok_acc = kg_farm_tok_valid && farm_tok_ready;
  assign kg_farm_tok_ctx   = sel_tn ? 4'd5 : sel_a1 ? (4'd1 + {1'b0, a1t_k}) : 4'd0;
  assign kg_farm_tok_start = sel_tn ? {16'd0, tnt_start} : sel_a1 ? {16'd0, a1t_start} : 32'd0;
  assign kg_farm_tok_ct    = sel_tn ? {26'd0, tnt_ct} : sel_a1 ? {26'd0, a1t_ct} : {29'd0, sc} + 32'd1;
  assign kg_farm_tok_user  = sel_tn ? U_TN : sel_a1 ? U_A1 : U_SD;
  logic out_a1, out_tn, out_sd;
  // farm outputs count only while KeyGen runs (the farm is shared; Verify/Sign reuse the same tags)
  assign out_a1 = farm_out_valid && (st != KS_IDLE) && (farm_out_user == U_A1);
  assign out_tn = farm_out_valid && (st != KS_IDLE) && (farm_out_user == U_TN);
  assign out_sd = farm_out_valid && (st != KS_IDLE) && (farm_out_user == U_SD);
  assign kg_a1g_in_valid = out_a1;
  assign kg_a1g_in_data  = farm_out_data;

  top_tokgen u_ttn (.clk, .rst_n, .clr(abort_all || kg_start), .init(tern_start), .fb(tfb), .more(kg_ternary_need_block && (st != KS_IDLE)),
                    .issue(tok_acc && sel_tn), .pend(tnt_pend), .t_start(tnt_start), .t_ct(tnt_ct));
  top_tokgen u_ta1 (.clk, .rst_n, .clr(abort_all || kg_start), .init(a1g_go), .fb(4'd9), .more(a1g_need_block && (st != KS_IDLE)),
                    .issue(tok_acc && sel_a1), .pend(a1t_pend), .t_start(a1t_start), .t_ct(a1t_ct));
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ctxw_prev <= 1'b0; a1_inf <= '0; tn_inf <= '0;
    end else if (abort_all || kg_start) begin
      ctxw_prev <= 1'b0; a1_inf <= '0; tn_inf <= '0;
    end else begin
      ctxw_prev <= ctx_gnt;
      a1_inf <= a1_inf + {5'd0, tok_acc && sel_a1} - {5'd0, out_a1};
      tn_inf <= tn_inf + {5'd0, tok_acc && sel_tn} - {5'd0, out_tn};
    end
  end

  // ------------------------------------------------------------------ KeyGen-only units
  logic        tn_busy, tn_out_valid, tn_out_ready, tn_done;
  logic [7:0]  tn_out_code;
  logic [127:0] tn_out_data;
  kg_ternary u_tern (
    .clk, .rst_n, .abort(abort_all), .mode(mode_q), .start(tern_start), .busy(tn_busy),
    .in_valid(out_tn), .in_data(farm_out_data), .credit(kg_ternary_credit), .need_block(kg_ternary_need_block),
    .out_valid(tn_out_valid), .out_ready(tn_out_ready), .out_code(tn_out_code), .out_data(tn_out_data),
    .done(tn_done));

  logic        sq_start, sq_busy, sq_done, sq_reject;
  logic [63:0] sq_value;
  logic [2:0]  sq_rp_ce, sq_rp_we;
  logic [26:0] sq_rp_addr;
  logic [191:0] sq_rp_wdata, sq_rp_rdata;
  kg_sqsing u_sq (
    .clk, .rst_n, .abort(abort_all), .mode(mode_q), .start(sq_start), .busy(sq_busy),
    .in_valid(r2_v), .in_ready(r2_r), .in_data(r2_d), .done(sq_done), .sq_value(sq_value),
    .sq_reject(sq_reject), .rp_ce(sq_rp_ce), .rp_we(sq_rp_we), .rp_addr(sq_rp_addr),
    .rp_wdata(sq_rp_wdata), .rp_rdata(sq_rp_rdata));
  always_comb
    for (int k = 0; k < 3; k++) begin
      kgq_rp_ce[k] = sq_rp_ce[k]; kgq_rp_we[k] = sq_rp_we[k];
      kgq_rp_addr[k] = sq_rp_addr[9*k +: 9]; kgq_rp_wdata[k] = sq_rp_wdata[64*k +: 64];
      sq_rp_rdata[64*k +: 64] = kg_rp_rdata[k];
    end
  assign r2_start = sq_start;

  logic        kp_start, kp_in_valid, kp_in_ready, kp_wr_valid, kp_wr_ready, kp_src;
  logic [1:0]  kp_fmt;
  logic [71:0] kp_in_data;
  logic [63:0] kp_wr_data;
  logic [9:0]  kp_wr_idx, kp_base, kp_wcnt, kp_wexp;
  kg_pack u_pack (
    .clk, .rst_n, .abort(abort_all), .start(kp_start), .fmt(kp_fmt), .in_valid(kp_in_valid),
    .in_ready(kp_in_ready), .in_data(kp_in_data), .wr_valid(kp_wr_valid), .wr_ready(kp_wr_ready),
    .wr_data(kp_wr_data), .wr_idx(kp_wr_idx));
  always_comb begin
    kp_in_data = '0;
    if (kp_src) kp_in_data = pe_out_data;
    else for (int k = 0; k < 4; k++) kp_in_data[18*k +: 2] = tn_out_code[2*k +: 2];
  end
  assign kp_in_valid  = kp_src ? pe_out_valid : tn_out_valid;
  assign tn_out_ready = !kp_src && kp_in_ready;
  assign kg_pe_out_ready = kp_src && kp_in_ready;

  // io0 write port 0: seed words or packer words
  logic [9:0] sd_word, sd_lin;
  assign sd_lin  = {5'd0, sc, sw};
  assign sd_word = (sd_lin < seedw + 10'd8) ? sd_lin : (keyw + sd_lin - seedw - 10'd8);
  assign kg_io0_req[0]   = (st == KS_SWR) || kp_wr_valid;
  assign kg_io0_we[0]    = 1'b1;
  assign kg_io0_addr[0]  = (st == KS_SWR) ? sd_word : (kp_base + kp_wr_idx);
  assign kg_io0_wdata[0] = (st == KS_SWR) ? fw2le(fhold, sw) : kp_wr_data;
  assign kg_io0_wmask[0] = '1;
  assign kp_wr_ready     = (st != KS_SWR) && io0_gnt_kg[0];

  // ------------------------------------------------------------------ poly engine program
  // kind: 0 plain, 1 LNTT from s-region poly arg, 2 LNTT halfq stream, 3 BMA with A1 poly arg, 4 OUT row arg
  logic [4:0] pc;
  logic [3:0] c_op;
  logic [2:0] c_a, c_b, c_d, c_kind, c_arg;
  logic       c_f;
  always_comb begin
    c_op = OP_LNTT; c_a = 3'd0; c_b = 3'd0; c_d = 3'd0; c_f = 1'b0; c_kind = 3'd0; c_arg = 3'd0;
    case (pc)
      5'd0: begin c_op = OP_LNTT; c_d = 3'd0; c_b = 3'd1; c_kind = 3'd1; c_arg = 3'd0; end   // NTT(s0)
      5'd1: begin c_op = OP_NEG;  c_d = 3'd0; c_a = 3'd0; end
      5'd2: begin c_op = OP_BINV; c_d = 3'd1; c_a = 3'd0; end
      default: begin
        logic [4:0] q; logic [2:0] row;
        if (!k2) begin q = pc - 5'd3; row = 3'd0; end
        else if (pc < 5'd15) begin q = pc - 5'd3; row = 3'd0; end
        else begin q = pc - 5'd15; row = 3'd1; end
        // per-row list (K=2 rows have two s1 columns; K=1 one); q indexes it
        if (!k2) begin
          case (q)
            5'd0: begin c_op = OP_LNTT;  c_d = 3'd2; c_b = 3'd0; c_kind = 3'd1; c_arg = 3'd1; end
            5'd1: begin c_op = OP_BMACC; c_d = 3'd3; c_a = 3'd2; c_f = 1'b1; c_kind = 3'd3; c_arg = 3'd0; end
            5'd2: begin c_op = OP_FM;    c_d = 3'd3; c_a = 3'd3; end
            5'd3: begin c_op = OP_LNTT;  c_d = 3'd2; c_b = 3'd0; c_kind = 3'd1; c_arg = 3'd2; end
            5'd4: begin c_op = OP_ADD;   c_d = 3'd3; c_a = 3'd3; c_b = 3'd2; end
            5'd5: begin c_op = OP_LNTT;  c_d = 3'd2; c_b = 3'd0; c_kind = 3'd2; end
            5'd6: begin c_op = OP_SUB;   c_d = 3'd3; c_a = 3'd3; c_b = 3'd2; end
            5'd7: begin c_op = OP_BM;    c_d = 3'd3; c_a = 3'd3; c_b = 3'd1; end
            5'd8: begin c_op = OP_FM;    c_d = 3'd3; c_a = 3'd3; end
            default: begin c_op = OP_OUT; c_a = 3'd3; c_kind = 3'd4; c_arg = 3'd0; end
          endcase
        end else begin
          logic [4:0] r;   // row 1 skips the halfq LNTT/SUB pair
          r = (row == 3'd1 && q >= 5'd7) ? q + 5'd2 : q;
          case (r)
            5'd0:  begin c_op = OP_LNTT;  c_d = 3'd2; c_b = 3'd0; c_kind = 3'd1; c_arg = 3'd1; end
            5'd1:  begin c_op = OP_BMACC; c_d = 3'd3; c_a = 3'd2; c_f = 1'b1; c_kind = 3'd3; c_arg = {row[1:0], 1'b0}; end
            5'd2:  begin c_op = OP_LNTT;  c_d = 3'd2; c_b = 3'd0; c_kind = 3'd1; c_arg = 3'd2; end
            5'd3:  begin c_op = OP_BMACC; c_d = 3'd3; c_a = 3'd2; c_kind = 3'd3; c_arg = {row[1:0], 1'b1}; end
            5'd4:  begin c_op = OP_FM;    c_d = 3'd3; c_a = 3'd3; end
            5'd5:  begin c_op = OP_LNTT;  c_d = 3'd2; c_b = 3'd0; c_kind = 3'd1; c_arg = 3'd3 + row; end
            5'd6:  begin c_op = OP_ADD;   c_d = 3'd3; c_a = 3'd3; c_b = 3'd2; end
            5'd7:  begin c_op = OP_LNTT;  c_d = 3'd2; c_b = 3'd0; c_kind = 3'd2; end
            5'd8:  begin c_op = OP_SUB;   c_d = 3'd3; c_a = 3'd3; c_b = 3'd2; end
            5'd9:  begin c_op = OP_BM;    c_d = 3'd3; c_a = 3'd3; c_b = 3'd1; end
            5'd10: begin c_op = OP_FM;    c_d = 3'd3; c_a = 3'd3; end
            default: begin c_op = OP_OUT; c_a = 3'd3; c_kind = 3'd4; c_arg = row; end
          endcase
        end
      end
    endcase
  end

  logic [4:0] pc_lim;
  logic       c_ok, c_iss, insrc, sb_act;
  logic [2:0] sb_beat;
  logic [8:0] hq_left;
  logic [2:0] a1_k;
  logic       a1_run, kp_busy;
  assign kp_busy = (kp_wcnt != kp_wexp) || kp_wr_valid;
  always_comb begin
    case (c_kind)
      3'd1: c_ok = !r1_busy && !sb_act;
      3'd3: c_ok = (a1_k > c_arg);
      3'd4: c_ok = !kp_busy;
      default: c_ok = 1'b1;
    endcase
  end
  assign pc_lim = (st == KS_CHK) ? 5'd3 : (st == KS_A0) ? pc_end : 5'd0;
  assign c_iss  = (pc < pc_lim) && pe_cmd_ready && c_ok;
  assign kg_pe_cmd_valid = c_iss;
  assign kg_pe_cmd_op = c_op; assign kg_pe_cmd_a = c_a; assign kg_pe_cmd_b = c_b;
  assign kg_pe_cmd_d = c_d; assign kg_pe_cmd_flag = c_f;

  // s-region unpacker (2-bit codes -> int32 1-code) and halfq*beta stream
  logic [127:0] sb_data;
  always_comb
    for (int m = 0; m < 4; m++)
      sb_data[32*m +: 32] = 32'sd1 - {30'd0, r1_d[8*sb_beat + 2*m +: 2]};
  assign kg_pe_in_valid = insrc ? (hq_left != 9'd0) : (sb_act && r1_v);
  assign kg_pe_in_data  = insrc ? ((hq_left == (m2 ? 9'd256 : 9'd128)) ? {110'd0, halfq} : 128'd0) : sb_data;
  logic ph_r1_r;
  assign ph_r1_r = ph_feed && (fw_left != 4'd0) && phA_in_ready;
  assign r1_r    = sb_act ? (pe_in_ready && sb_beat == 3'd7) : ph_r1_r;
  assign r1_start = (st == KS_AINIT) || (st == KS_TINIT) || (c_iss && c_kind == 3'd1);
  assign r1_word  = (st == KS_AINIT) ? 10'd0 : (st == KS_TINIT) ? seedw :
                    (pkw + (c_arg[2] ? {nw32[7:0], 2'b00} : 10'd0) + (c_arg[1] ? {nw32[8:0], 1'b0} : 10'd0) +
                     (c_arg[0] ? nw32 : 10'd0));
  assign r1_cnt   = (st == KS_AINIT) ? {1'b0, seedw} : (st == KS_TINIT) ? 11'd8 : {1'b0, nw32};

  // A1 for the A0 rows
  assign a1g_go = (st == KS_A0) && !a1_run && !a1g_busy && (a1_k != na1);
  assign kg_a1g_start   = a1g_go;
  assign kg_pe_a_valid  = a1g_a_valid;
  assign kg_pe_a_data   = a1g_a_data;
  assign kg_a1g_a_ready = pe_a_ready;

  logic       inv_fail_q, dec_wait;
  assign sq_start = (st == KS_CHK) && (pc == 5'd0) && c_iss;   // together with the first LNTT

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      pc <= '0; insrc <= 1'b0; sb_act <= 1'b0; sb_beat <= '0; hq_left <= '0;
      a1_k <= '0; a1_run <= 1'b0; a1t_k <= '0;
    end else if (kg_start || abort_all) begin
      pc <= '0; insrc <= 1'b0; sb_act <= 1'b0; sb_beat <= '0; hq_left <= '0;
      a1_k <= '0; a1_run <= 1'b0; a1t_k <= '0;
    end else begin
      if (st == KS_DEC) pc <= 5'd3;
      else if (st == KS_TINIT) pc <= 5'd0;
      else if (c_iss) pc <= pc + 5'd1;
      if (c_iss && c_kind == 3'd1) begin insrc <= 1'b0; sb_act <= 1'b1; sb_beat <= '0; end
      if (c_iss && c_kind == 3'd2) begin insrc <= 1'b1; hq_left <= m2 ? 9'd256 : 9'd128; end
      if (sb_act && !insrc && r1_v && pe_in_ready) begin
        sb_beat <= sb_beat + 3'd1;
        if (sb_beat == 3'd7 && !r1_busy) sb_act <= 1'b0;
      end
      if (sb_act && !r1_busy && !r1_v) sb_act <= 1'b0;
      if (insrc && hq_left != 9'd0 && pe_in_ready) hq_left <= hq_left - 9'd1;
      if (a1g_go) begin a1_run <= 1'b1; a1_k <= a1_k + 3'd1; a1t_k <= a1_k; end
      else if (a1g_done) a1_run <= 1'b0;
    end
  end

  // ------------------------------------------------------------------ packer control
  always_comb begin
    kp_start = 1'b0;
    if (st == KS_TINIT && tp == 3'd0) kp_start = 1'b1;
    if (c_iss && c_kind == 3'd4) kp_start = 1'b1;
  end
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      kp_src <= 1'b0; kp_fmt <= 2'd2; kp_base <= '0; kp_wcnt <= '0; kp_wexp <= '0;
    end else if (kg_start || abort_all) begin
      kp_src <= 1'b0; kp_fmt <= 2'd2; kp_wcnt <= '0; kp_wexp <= '0;
    end else begin
      if (kp_wr_valid && kp_wr_ready) kp_wcnt <= kp_wcnt + 10'd1;
      if (st == KS_TINIT && tp == 3'd0) begin
        kp_src <= 1'b0; kp_fmt <= 2'd2; kp_base <= pkw; kp_wcnt <= '0; kp_wexp <= '0;
      end
      if (tern_start) kp_wexp <= kp_wexp + nw32;
      if (c_iss && c_kind == 3'd4) begin
        kp_src <= 1'b1; kp_fmt <= m2 ? 2'd1 : 2'd0; kp_wcnt <= '0; kp_wexp <= qpbw;
        kp_base <= seedw + (c_arg[0] ? qpbw : 10'd0);
      end
    end
  end

  // ------------------------------------------------------------------ main FSM sequencing
  logic tn_done_seen, sq_done_seen;
  assign tern_start = (st == KS_TCTX) && ctx_gnt;
  logic chk_end;
  assign chk_end = (pc == 5'd3) && pe_cmd_ready && !pe_busy && sq_done_seen;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st <= KS_IDLE; rb_left <= '0; sc <= '0; sw <= '0; ak <= '0; tp <= '0; counter <= '0;
      fw_left <= '0; fnonce <= 1'b0; tn_done_seen <= 1'b0; sq_done_seen <= 1'b0; inv_fail_q <= 1'b0;
    end else if (kg_start) begin
      st <= KS_RND; rb_left <= 4'hF; sc <= '0; sw <= '0; ak <= '0; tp <= '0; counter <= '0;
    end else begin
      if (ph_feed && fw_left != 4'd0 && r1_v && phA_in_ready) fw_left <= fw_left - 4'd1;
      else if (ph_feed && fw_left == 4'd0 && fnonce && phA_in_ready) fnonce <= 1'b0;
      case (st)
        KS_RND: begin
          if (rb_left == 4'hF) rb_left <= seedw[3:0];
          else if (rb_left != 4'd0 && rnd_valid && phA_in_ready) rb_left <= rb_left - 4'd1;
          if (phA_done) st <= KS_SCTX;
        end
        KS_SCTX:  if (ctx_gnt) st <= KS_STOK;
        KS_STOK:  if (tok_acc && sel_sd) st <= KS_SWAIT;
        KS_SWAIT: if (out_sd) begin st <= KS_SWR; sw <= '0; end
        KS_SWR: if (io0_gnt_kg[0]) begin
          sw <= sw + 2'd1;
          if (sw == 2'd3) begin
            sc <= sc + 3'd1;
            st <= (sc + 3'd1 == nwq) ? KS_AINIT : KS_STOK;
          end
        end
        KS_AINIT: begin st <= KS_AFEED; fw_left <= seedw[3:0]; fnonce <= 1'b1; end
        KS_AFEED: if (phA_done) st <= KS_ACTX;
        KS_ACTX:  if (ctx_gnt) begin
          ak <= ak + 3'd1;
          st <= (ak + 3'd1 == na1) ? KS_TINIT : KS_AINIT;
        end
        KS_TINIT: begin st <= KS_TFEED; fw_left <= 4'd8; fnonce <= 1'b1; end
        KS_TFEED: if (phA_done) st <= KS_TCTX;
        KS_TCTX:  if (ctx_gnt) begin st <= KS_TRUN; tn_done_seen <= 1'b0; end
        KS_TRUN: begin
          if (tn_done) tn_done_seen <= 1'b1;
          if (tn_done_seen && tn_inf == 6'd0 && !tn_busy && !kp_busy) begin
            tp <= tp + 3'd1;
            if (tp + 3'd1 == np) begin st <= KS_CHK; sq_done_seen <= 1'b0; end
            else st <= KS_TINIT;
          end
        end
        KS_CHK: begin
          if (sq_done) sq_done_seen <= 1'b1;
          if (chk_end) st <= KS_DEC;
        end
        KS_DEC: begin
          if (sq_reject || pe_inv_fail) begin
            counter <= counter + {13'd0, np}; tp <= '0; st <= KS_TINIT;
          end else st <= KS_A0;
        end
        KS_A0: if (pc == pc_end && pe_cmd_ready && !pe_busy && !kp_busy) st <= KS_FIN;
        KS_FIN: st <= KS_IDLE;
        default: ;
      endcase
    end
  end
  assign kg_done = (st == KS_FIN);

  // ------------------------------------------------------------------ unused bundle members
  assign kg_farm_abort = abort_all;
  assign kg_phA_abort  = abort_all;
  assign kg_pe_abort   = abort_all;
  // KeyGen uses LOAD / LOAD_NTT on in_*; the independent loader (LOADOV) stays idle
  assign kg_pe_ld_start = 1'b0;
  assign kg_pe_ld_buf   = 3'd0;
  assign kg_pe_ld_valid = 1'b0;
  assign kg_pe_ld_data  = 128'd0;
  assign kg_a1g_abort  = abort_all;
  assign kg_phB_abort = 1'b0; assign kg_phB_start = 1'b0; assign kg_phB_msg_len = '0;
  assign kg_phB_in_valid = 1'b0; assign kg_phB_in_data = '0; assign kg_phB_in_nbytes = '0;
  assign kg_a0u_abort = 1'b0; assign kg_a0u_start = 1'b0; assign kg_a0u_in_valid = 1'b0;
  assign kg_a0u_in_data = '0; assign kg_a0u_out_ready = 1'b0;
  assign kg_chal_abort = 1'b0; assign kg_chal_start = 1'b0; assign kg_chal_in_valid = 1'b0;
  assign kg_chal_in_data = '0;
  assign kg_fpu_abort = 1'b0; assign kg_fpu_start = 1'b0; assign kg_fpu_vmode = 1'b0; assign kg_fpu_row = 1'b0;
  assign kg_fpu_in_valid = 1'b0; assign kg_fpu_in_data = '0; assign kg_fpu_y_rdata = '0;
  assign kg_fpu_c_vec = '0; assign kg_fpu_hb_rd_data = '0; assign kg_fpu_hbo_ready = 1'b0;
endmodule
