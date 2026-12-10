// sg_ctl: Sign sequencer of darts_top -- all Sign control, glue and pool port muxing.
// sg_sub = sg_ctl + Sign-only units (gauss_front, scaler, fin_unit, rans_enc_top) + pool macros.
// Reference: crypto_sign_signature (sign.c).
//
// Try pipeline (tries t = 0,1,2,..., stream nonces n = t*(K+L)+j):
//   F  gauss_front samples the K+L streams of a try into the R ring (stream n -> slot n mod NRS)
//   S  scaler: Newton on the try's sqsum, then y = scale(r) poly by poly into the Y ring
//      ((t,j) -> slot (t*(K+L)+j) mod NYS); ||y||^2 bound -> try dropped (hyperball retry)
//   W  poly_engine: round(y1_j) is loaded through the engine's independent loader (LOADOV) while
//      the engine runs the previous commands, then NTTP; BASEMUL_ACC with A0 (a0_unpack from the IO
//      buffer) and A1 (a1_gen, regenerated per try), INTT_OUT -> fp_unit -> W ring + HighBits bytes
//      into phB (challenge pseudohash, + mu)
//   C  farm squeeze -> chal_sampler -> c; fin_unit (+ rans_enc_top, speculative encoding)
//      -> accept: copy the encoded tail -> done; reject / pack failure -> next try.
// Each stage processes tries in order; F runs ahead of C by up to NT tries.  b of try t is the
// first byte of the stream with nonce (t+1)(K+L): one extra farm token per try.
module sg_ctl
  import darts_pkg::*;
#(
  parameter int NR = 12,     // R pool macros (512x64)
  parameter int NY = 20,     // Y pool macros (128x128)
  parameter int NW = 8,      // W pool macros (128x72)
  parameter int NT = 4,      // tries in flight (power of 2, <= 8)
  parameter int GM = 2,      // gauss token margin (words beyond need_words)
  parameter int PF = 3,      // stream-init prefetch distance (streams)
  parameter int GAP = 12     // cycles between the last token of a stream and pre-issue of the next
) (
  input  logic          clk,
  input  logic          rst_n,
  input  logic [1:0]    mode_q,
  input  logic          sg_start,
  input  logic [31:0]   mlen_q,
  output logic          sg_done,
  output logic          sg_busy,
  // message stream
  input  logic          msg_valid,
  output logic          sg_msg_ready,
  input  logic [63:0]   msg_data,
  // IO buffer clients
  output logic [2:0]        sg_io0_req, sg_io0_we,
  output logic [2:0][9:0]   sg_io0_addr,
  output logic [2:0][63:0]  sg_io0_wdata, sg_io0_wmask,
  input  logic [2:0]        io0_gnt_sg, io0_rvalid_sg,
  input  logic [63:0]       io0_rdata,
  output logic [2:0]        sg_io1_req, sg_io1_we,
  output logic [2:0][9:0]   sg_io1_addr,
  output logic [2:0][63:0]  sg_io1_wdata, sg_io1_wmask,
  input  logic [2:0]        io1_gnt_sg, io1_rvalid_sg,
  input  logic [63:0]       io1_rdata,
  // KeyGen borrows R macros 0..2 while Sign is idle
  input  logic [2:0]        kg_rp_ce, kg_rp_we,
  input  logic [2:0][8:0]   kg_rp_addr,
  input  logic [2:0][63:0]  kg_rp_wdata,
  output logic [2:0][63:0]  kg_rp_rdata,
  // ---- shared unit bundles ----
  output logic          sg_farm_abort, sg_farm_ctx_we,
  output logic [3:0]    sg_farm_ctx_idx,
  output logic [255:0]  sg_farm_ctx_cv,
  output logic          sg_farm_tok_valid,
  output logic [3:0]    sg_farm_tok_ctx,
  output logic [31:0]   sg_farm_tok_start, sg_farm_tok_ct,
  output logic [7:0]    sg_farm_tok_user,
  input  logic          farm_tok_ready, farm_out_valid,
  input  logic [7:0]    farm_out_user,
  input  logic [255:0]  farm_out_data,
  output logic          sg_phA_abort, sg_phA_start,
  output logic [63:0]   sg_phA_msg_len,
  output logic          sg_phA_in_valid,
  output logic [63:0]   sg_phA_in_data,
  output logic [3:0]    sg_phA_in_nbytes,
  input  logic          phA_in_ready, phA_busy, phA_done,
  input  logic [511:0]  phA_ds,
  input  logic [255:0]  phA_cv1,
  output logic          sg_phB_abort, sg_phB_start,
  output logic [63:0]   sg_phB_msg_len,
  output logic          sg_phB_in_valid,
  output logic [63:0]   sg_phB_in_data,
  output logic [3:0]    sg_phB_in_nbytes,
  input  logic          phB_in_ready, phB_busy, phB_done,
  input  logic [511:0]  phB_ds,
  input  logic [255:0]  phB_cv1,
  output logic          sg_pe_abort, sg_pe_cmd_valid,
  output logic [3:0]    sg_pe_cmd_op,
  output logic [2:0]    sg_pe_cmd_a, sg_pe_cmd_b, sg_pe_cmd_d,
  output logic          sg_pe_cmd_flag,
  output logic          sg_pe_in_valid,
  output logic [127:0]  sg_pe_in_data,
  output logic          sg_pe_a_valid,
  output logic [71:0]   sg_pe_a_data,
  output logic          sg_pe_out_ready,
  input  logic          pe_cmd_ready, pe_busy, pe_inv_fail, pe_in_ready, pe_a_ready, pe_out_valid,
  input  logic [71:0]   pe_out_data,
  output logic          sg_pe_ld_start,
  output logic [2:0]    sg_pe_ld_buf,
  output logic          sg_pe_ld_valid,
  output logic [127:0]  sg_pe_ld_data,
  input  logic          pe_ld_busy, pe_ld_ready,
  output logic          sg_a0u_abort, sg_a0u_start, sg_a0u_in_valid,
  output logic [63:0]   sg_a0u_in_data,
  output logic          sg_a0u_out_ready,
  input  logic          a0u_in_ready, a0u_out_valid,
  input  logic [71:0]   a0u_out_data,
  input  logic          a0u_done, a0u_busy,
  output logic          sg_a1g_abort, sg_a1g_start, sg_a1g_in_valid,
  output logic [255:0]  sg_a1g_in_data,
  output logic          sg_a1g_a_ready,
  input  logic [4:0]    a1g_credit,
  input  logic          a1g_need_block, a1g_a_valid,
  input  logic [71:0]   a1g_a_data,
  input  logic          a1g_done, a1g_busy,
  output logic          sg_chal_abort, sg_chal_start, sg_chal_in_valid,
  output logic [255:0]  sg_chal_in_data,
  input  logic [4:0]    chal_credit,
  input  logic          chal_need_block, chal_busy, chal_done,
  input  logic [1023:0] chal_c_vec,
  output logic          sg_fpu_abort, sg_fpu_start, sg_fpu_vmode, sg_fpu_row, sg_fpu_in_valid,
  output logic [71:0]   sg_fpu_in_data,
  output logic [127:0]  sg_fpu_y_rdata,
  output logic [1023:0] sg_fpu_c_vec,
  output logic [43:0]   sg_fpu_hb_rd_data,
  output logic          sg_fpu_hbo_ready,
  input  logic          fpu_busy, fpu_done, fpu_in_ready, fpu_y_ce,
  input  logic [2:0]    fpu_y_poly,
  input  logic [7:0]    fpu_y_addr,
  input  logic          fpu_w_we,
  input  logic [0:0]    fpu_w_poly,
  input  logic [7:0]    fpu_w_addr,
  input  logic [127:0]  fpu_w_wdata,
  input  logic          fpu_hb_rd_en,
  input  logic [8:0]    fpu_hb_rd_addr,
  input  logic          fpu_hbo_valid,
  input  logic [63:0]   fpu_hbo_data,
  input  logic [3:0]    fpu_hbo_nbytes,
  // ---- Sign-only units (inside sg_sub) ----
  output logic          gf_abort, gf_start, gf_sq_clr, gf_in_valid,
  output logic [10:0]   gf_len,
  input  logic [6:0]    gf_credit,
  input  logic [15:0]   gf_need_words,
  input  logic          gf_busy, gf_wr_valid, gf_done,
  input  logic [9:0]    gf_wr_idx,
  input  logic [63:0]   gf_wr_data,
  input  logic [95:0]   gf_sqsum,
  output logic          sc_abort, sc_nw_start, sc_in_valid, sc_norm_clr,
  output logic [95:0]   sc_sqsum,
  output logic [63:0]   sc_in_word,
  input  logic          sc_nw_done, sc_in_ready, sc_out_valid, sc_ynorm_bad, sc_busy,
  input  logic signed [31:0] sc_out_y,
  input  logic [63:0]   sc_ynorm,
  output logic          fn_abort, fn_start,
  output logic [1:0]    fn_b,
  output logic [63:0]   fn_ynorm,
  input  logic          fn_busy, fn_done, fn_accept,
  input  logic [2:0]    fn_reason,
  input  logic          fn_y_ce,
  input  logic [2:0]    fn_y_poly,
  input  logic [7:0]    fn_y_addr,
  output logic [127:0]  fn_y_rdata,
  input  logic          fn_w_ce,
  input  logic [0:0]    fn_w_poly,
  input  logic [7:0]    fn_w_addr,
  output logic [127:0]  fn_w_rdata,
  input  logic          fn_s_ce,
  input  logic [7:0]    fn_s_addr,
  output logic [63:0]   fn_s_rdata,
  input  logic          fn_lb_valid,
  output logic          fn_lb_ready,
  input  logic [9:0]    fn_lb_addr,
  input  logic [63:0]   fn_lb_data,
  output logic          rn_abort, rn_start, rn_copy,
  input  logic          rn_busy, rn_done, rn_fail, rn_copy_done,
  input  logic          rn_tail_valid,
  output logic          rn_tail_ready,
  input  logic [9:0]    rn_tail_waddr,
  input  logic [63:0]   rn_tail_data,
  input  logic [7:0]    rn_tail_be,
  // ---- pools ----
  output logic [NR-1:0]        r_ce, r_we,
  output logic [NR-1:0][8:0]   r_addr,
  output logic [NR-1:0][63:0]  r_wdata,
  input  logic [NR-1:0][63:0]  r_rdata,
  output logic [NY-1:0]        y_ce, y_we,
  output logic [NY-1:0][6:0]   y_addr,
  output logic [127:0]         y_wdata,
  input  logic [NY-1:0][127:0] y_rdata,
  output logic [NW-1:0]        w_ce, w_we,
  output logic [NW-1:0][6:0]   w_addr,
  output logic [71:0]          w_wdata,
  input  logic [NW-1:0][71:0]  w_rdata
);
  localparam int TW  = 8;                 // try counter width
  localparam int NTW = (NT > 1) ? $clog2(NT) : 1;
  localparam int RIW = $clog2(NR);
  localparam int YIW = $clog2(NY);
  localparam int WIW = $clog2(NW);

  // ============================================================ command, global state
  logic        busy_r;
  logic [1:0]  md;
  logic [31:0] mlen_r;
  logic        clr;          // start of a Sign op: clear all state
  logic        kill;         // accept: abort every speculative unit/FSM (pulse)
  logic        fin_ok;       // after accept: everything but the tail copy is idle
  assign clr = sg_start;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      busy_r <= 1'b0; md <= '0; mlen_r <= '0;
    end else if (clr) begin
      busy_r <= 1'b1; md <= mode_q; mlen_r <= mlen_q;
    end else if (sg_done) begin
      busy_r <= 1'b0;
    end
  end
  assign sg_busy = busy_r;

  // per-mode constants
  logic m0, m2;
  assign m0 = (md == 2'd0);
  assign m2 = (md == 2'd2);
  logic [2:0]  KL, KK, LL;
  logic [10:0] NN;
  logic [8:0]  NWD;          // words per polynomial in Y/W (N/4)
  logic [9:0]  NSAMP;        // R words per stream - 1 (N-1)
  logic [9:0]  PKW, KEYW, A0N, A0B;
  logic [6:0]  SBB;          // SEEDBYTES
  logic [12:0] PKB;          // PKBYTES
  logic [12:0] HBB;          // K*N*D/8
  logic [4:0]  CWN;          // c words N/64
  logic [5:0]  NRS, NYS, NWS;  // ring sizes in polynomial slots
  logic [7:0]  NBB;          // NB
  always_comb begin
    KL   = m0 ? 3'd3 : 3'd5;
    KK   = m0 ? 3'd1 : 3'd2;
    LL   = m0 ? 3'd2 : 3'd3;
    NN   = m2 ? 11'd1024 : 11'd512;
    NWD  = m2 ? 9'd256 : 9'd128;
    NSAMP= m2 ? 10'd1023 : 10'd511;
    PKW  = m0 ? 10'd140 : (md == 2'd1) ? 10'd276 : 10'd584;
    PKB  = m0 ? 13'd1120 : (md == 2'd1) ? 13'd2208 : 13'd4672;
    KEYW = m0 ? 10'd188 : (md == 2'd1) ? 10'd356 : 10'd744;
    SBB  = m2 ? 7'd64 : 7'd32;
    A0B  = m2 ? 10'd8 : 10'd4;
    A0N  = m2 ? 10'd288 : 10'd136;
    HBB  = m0 ? 13'd640 : (md == 2'd1) ? 13'd1152 : 13'd2560;
    CWN  = m2 ? 5'd16 : 5'd8;
    NRS  = m2 ? 6'(NR / 2) : 6'(NR);
    NYS  = m2 ? 6'(NY / 2) : 6'(NY);
    NWS  = m2 ? 6'(NW / 2) : 6'(NW);
    NBB  = m2 ? 8'd136 : 8'd68;
  end

  // ring helpers
  function automatic logic [5:0] rinc(input logic [5:0] p, input logic [5:0] n);
    return (p == n - 6'd1) ? 6'd0 : p + 6'd1;
  endfunction
  function automatic logic [5:0] radd(input logic [5:0] p, input logic [2:0] k, input logic [5:0] n);
    logic [6:0] s;
    s = {1'b0, p} + {4'd0, k};
    return (s >= {1'b0, n}) ? 6'(s - {1'b0, n}) : s[5:0];
  endfunction
  // farm word index -> (start, ct) of a stream whose first call squeezes nb blocks
  function automatic logic [63:0] tok_sc(input logic [11:0] w, input logic [7:0] nb);
    logic [11:0] f, r;
    f = {2'd0, nb, 2'd0};
    if (w < f) return {32'd0, 20'd0, w + 12'd1};
    r = w - f;
    return {16'd0, 16'(nb) + {6'd0, r[11:2]}, 29'd0, {1'b0, r[1:0]} + 3'd1};
  endfunction
  // 8-byte little-endian beat k (0..7) of a 64-byte value held as two farm words
  function automatic logic [63:0] beat64(input logic [511:0] v, input logic [2:0] k);
    logic [63:0] o;
    for (int b = 0; b < 8; b++) o[8*b +: 8] = v[511 - 8*(8*k + b) -: 8];
    return o;
  endfunction

  // ============================================================ forward declarations
  // try counters of the stages
  logic [TW-1:0] s_t, s_nw, s_out_t, w_t, c_t, f_done, c_chd, chal_rdy, bt_next;
  logic [2:0]    s_out_j;          // poly of s_out_t being written
  logic [7:0]    s_out_w;          // words of it written
  logic [15:0]   B_n, rel_r, ctx_cnt;
  logic          a1ctx_ok;
  logic          w_chreq;          // W stage wants CHAL(w_t) on phB
  logic          c_free_ev;        // try c_t leaves the pipeline (reject / drop)
  // a strictly ahead of b (modular try counters)
  function automatic logic gt(input logic [7:0] a, input logic [7:0] b);
    logic [7:0] d; d = a - b;
    return (d != 8'd0) && !d[7];
  endfunction

  // ============================================================ ctx write arbitration
  logic        pa_wctx, pb_wctx, pa_ack, pb_ack, cx_cool;
  logic [3:0]  pa_ent, pb_ent;
  logic        pa_req_ctx, pb_req_ctx;
  logic [2:0]  pa_job;  // 0 MU, 1 SEED, 2 STR
  logic [1:0]  pb_job;  // 0 A1, 1 CH
  logic [TW-1:0] pb_t;
  logic [1:0]  mu_have, seed_have;
  localparam logic [2:0] J_MU = 3'd0, J_SEED = 3'd1, J_STR = 3'd2;

  assign pb_req_ctx = pb_wctx && ((pb_job == 2'd0) || !gt(pb_t, c_chd + 1'b1));
  assign pa_req_ctx = pa_wctx && ((pa_job != J_SEED) || (mu_have == 2'b11));
  always_comb begin
    pb_ack = 1'b0; pa_ack = 1'b0;
    sg_farm_ctx_we = 1'b0; sg_farm_ctx_idx = '0; sg_farm_ctx_cv = phA_cv1;
    if (!cx_cool && busy_r && !kill) begin
      if (pb_req_ctx) begin
        pb_ack = 1'b1; sg_farm_ctx_we = 1'b1; sg_farm_ctx_idx = pb_ent; sg_farm_ctx_cv = phB_cv1;
      end else if (pa_req_ctx) begin
        pa_ack = 1'b1; sg_farm_ctx_we = 1'b1; sg_farm_ctx_idx = pa_ent; sg_farm_ctx_cv = phA_cv1;
      end
    end
  end
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) cx_cool <= 1'b0; else cx_cool <= sg_farm_ctx_we;

  // ============================================================ io0 port 1 reader (phA pk/key, a0u)
  logic        rd1_start, rd1_own;         // own: 0 phA feeder, 1 a0u
  logic [9:0]  rd1_base, rd1_cnt;
  logic        rd1_v, rd1_rdy, rd1_idle;
  logic [63:0] rd1_d;
  sg_rdq #(.W(64), .D(3)) u_rd1 (
    .clk, .rst_n, .clr(clr || kill), .start(rd1_start), .base(rd1_base), .count(rd1_cnt),
    .req(sg_io0_req[1]), .addr(sg_io0_addr[1]), .gnt(io0_gnt_sg[1]), .rvalid(io0_rvalid_sg[1]),
    .rdata(io0_rdata), .out_valid(rd1_v), .out_ready(rd1_rdy), .out_data(rd1_d), .idle(rd1_idle));
  // io0 port 2 reader (phB seedA1)
  logic        rd2_start, rd2_v, rd2_rdy, rd2_idle;
  logic [63:0] rd2_d;
  sg_rdq #(.W(64), .D(1)) u_rd2 (
    .clk, .rst_n, .clr(clr || kill), .start(rd2_start), .base(10'd0), .count({6'd0, SBB[6:3]}),
    .req(sg_io0_req[2]), .addr(sg_io0_addr[2]), .gnt(io0_gnt_sg[2]), .rvalid(io0_rvalid_sg[2]),
    .rdata(io0_rdata), .out_valid(rd2_v), .out_ready(rd2_rdy), .out_data(rd2_d), .idle(rd2_idle));
  assign sg_io0_we = '0;
  assign sg_io0_wdata = '0;
  assign sg_io0_wmask = '0;
  // io0 port 0: fin_unit s reads (always granted: highest-priority Sign port)
  assign sg_io0_req[0]  = fn_s_ce;
  assign sg_io0_addr[0] = PKW + {2'd0, fn_s_addr};
  assign fn_s_rdata     = io0_rdata;

  // ============================================================ mu / seed registers
  logic [511:0] mu_r, seed_r;

  // ============================================================ phA: mu, seed, stream contexts
  logic        pa_go, pa_run, pa_strt;
  logic [15:0] pa_n;
  logic [1:0]  pa_seg;            // 0 seg A, 1 seg B, 2 end
  logic [31:0] pa_rem;
  logic [2:0]  pa_k;
  logic        pro_go;            // PRO squeeze pending (mu if pro_w=0, seed if 1)
  logic        pro_w;
  logic [1:0]  pro_cnt;
  logic        pa_pop;
  logic [3:0]  pa_nb;
  logic        pa_v;
  logic [63:0] pa_d;

  // start conditions
  logic pa_str_ok;
  assign pa_str_ok = (pa_job == J_STR) && (seed_have == 2'b11) && (16'(ctx_cnt - B_n) < 16'(PF));
  assign pa_strt = busy_r && !kill && !pa_run && !phA_busy && (pa_go || pa_str_ok);

  always_comb begin
    sg_phA_msg_len = (pa_job == J_MU) ? 64'(PKB) + 64'(mlen_r) :
                     (pa_job == J_SEED) ? 64'(SBB) + 64'd64 : 64'd66;
  end
  assign sg_phA_start = pa_strt;

  // phA feeder
  always_comb begin
    pa_v = 1'b0; pa_d = rd1_d; pa_nb = 4'd8; rd1_rdy = rd1_own && a0u_in_ready; sg_msg_ready = 1'b0;
    if (pa_run && !pa_wctx) begin
      case (pa_job)
        J_MU: if (pa_seg == 2'd0) begin
                pa_v = rd1_v && !rd1_own; pa_d = rd1_d; pa_nb = 4'd8;
              end else if (pa_seg == 2'd1) begin
                pa_v = msg_valid && (pa_rem != 32'd0); pa_d = msg_data; pa_nb = (pa_rem < 32'd8) ? pa_rem[3:0] : 4'd8;
              end
        J_SEED: if (pa_seg == 2'd0) begin
                pa_v = rd1_v && !rd1_own; pa_d = rd1_d; pa_nb = 4'd8;
              end else if (pa_seg == 2'd1) begin
                pa_v = (mu_have == 2'b11); pa_d = beat64(mu_r, pa_k); pa_nb = 4'd8;
              end
        default: if (pa_seg == 2'd0) begin
                pa_v = 1'b1; pa_d = beat64(seed_r, pa_k); pa_nb = 4'd8;
              end else if (pa_seg == 2'd1) begin
                pa_v = 1'b1; pa_d = {48'd0, pa_n}; pa_nb = 4'd2;
              end
      endcase
    end
    pa_pop = pa_v && phA_in_ready;
    if (pa_run && !pa_wctx && pa_seg == 2'd0 && (pa_job != J_STR)) rd1_rdy = phA_in_ready && !rd1_own;
    if (pa_run && !pa_wctx && pa_seg == 2'd1 && (pa_job == J_MU) && pa_rem != 32'd0) sg_msg_ready = phA_in_ready;
  end
  assign sg_phA_in_valid  = pa_v;
  assign sg_phA_in_data   = pa_d;
  assign sg_phA_in_nbytes = pa_nb;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      pa_job <= J_MU; pa_go <= 1'b0; pa_run <= 1'b0; pa_wctx <= 1'b0; pa_n <= '0; pa_seg <= '0;
      pa_rem <= '0; pa_k <= '0; ctx_cnt <= '0; pro_go <= 1'b0; pro_w <= 1'b0; pa_ent <= '0;
    end else if (clr || kill) begin
      pa_job <= J_MU; pa_go <= clr; pa_run <= 1'b0; pa_wctx <= 1'b0; pa_n <= '0; pa_seg <= '0;
      pa_rem <= '0; pa_k <= '0; ctx_cnt <= '0; pro_go <= 1'b0; pro_w <= 1'b0;
    end else begin
      if (pa_strt) begin
        pa_go <= 1'b0; pa_run <= 1'b1; pa_seg <= 2'd0; pa_k <= '0;
        if (pa_job == J_MU) begin
          pa_rem <= {19'd0, PKB}; pa_ent <= 4'd6;
        end else if (pa_job == J_SEED) begin
          pa_rem <= {25'd0, SBB}; pa_ent <= 4'd6;
        end else begin
          pa_rem <= 32'd64; pa_n <= ctx_cnt; pa_ent <= {1'b1, ctx_cnt[2:0]};
        end
      end else if (pa_pop) begin
        pa_k <= pa_k + 3'd1;
        if (pa_rem == 32'(pa_nb)) begin
          pa_k <= '0;
          if (pa_seg == 2'd0) begin
            pa_seg <= 2'd1;
            pa_rem <= (pa_job == J_MU) ? mlen_r : (pa_job == J_SEED) ? 32'd64 : 32'd2;
          end else pa_seg <= 2'd2;
        end else pa_rem <= pa_rem - 32'(pa_nb);
      end else if (pa_run && pa_seg == 2'd0 && pa_job == J_MU && pa_rem == 32'd0) begin
        pa_seg <= 2'd1; pa_rem <= mlen_r;    // (PKB > 0 always; kept for safety)
      end
      if (pa_run && pa_seg == 2'd1 && pa_rem == 32'd0 && !pa_pop) pa_seg <= 2'd2;   // mlen = 0
      if (phA_done && pa_run) pa_wctx <= 1'b1;
      if (pa_ack) begin
        pa_wctx <= 1'b0; pa_run <= 1'b0;
        case (pa_job)
          J_MU:   begin pa_job <= J_SEED; pa_go <= 1'b1; pro_go <= 1'b1; pro_w <= 1'b0; end
          J_SEED: begin pa_job <= J_STR; pro_go <= 1'b1; pro_w <= 1'b1; end
          default: ctx_cnt <= pa_n + 16'd1;
        endcase
      end
      if (pro_go && pro_cnt == 2'd2) pro_go <= 1'b0;
    end
  end
  // io0 reader 1 start for phA (MU: pk words, SEED: key words)
  logic rd1_a0_start;
  logic [9:0] rd1_a0_base;
  always_comb begin
    rd1_start = 1'b0; rd1_base = '0; rd1_cnt = '0;
    if (pa_strt && pa_job == J_MU)        begin rd1_start = 1'b1; rd1_base = 10'd0; rd1_cnt = PKW; end
    else if (pa_strt && pa_job == J_SEED) begin rd1_start = 1'b1; rd1_base = KEYW; rd1_cnt = {6'd0, SBB[6:3]}; end
    else if (rd1_a0_start)                begin rd1_start = 1'b1; rd1_base = rd1_a0_base; rd1_cnt = A0N; end
  end

  // ============================================================ phB: A1 contexts, challenges
  logic        pb_go, pb_run, pb_strt;
  logic [1:0]  pb_idx;
  logic [1:0]  pb_seg;
  logic [12:0] pb_rem;
  logic [2:0]  pb_k;
  logic        pb_v, pb_pop;
  logic [63:0] pb_d;
  logic [3:0]  pb_nb;
  logic [1:0]  pb_i, pb_j;
  logic [2:0]  NA1;
  assign NA1  = m0 ? 3'd1 : 3'd4;
  assign pb_i = m0 ? pb_idx : {1'b0, pb_idx[1]};
  assign pb_j = m0 ? 2'd0 : {1'b0, pb_idx[0]};

  // hb byte queue (fp_unit -> io1 ring -> phB)
  logic        hq_v, hq_rdy;
  logic [63:0] hq_d;
  sg_hbq u_hbq (
    .clk, .rst_n, .clr(clr || kill), .in_valid(fpu_hbo_valid), .in_ready(sg_fpu_hbo_ready),
    .in_data(fpu_hbo_data), .in_nbytes(fpu_hbo_nbytes),
    .wp_req(sg_io1_req[1]), .wp_addr(sg_io1_addr[1]), .wp_wdata(sg_io1_wdata[1]), .wp_gnt(io1_gnt_sg[1]),
    .rp_req(sg_io1_req[2]), .rp_addr(sg_io1_addr[2]), .rp_gnt(io1_gnt_sg[2]), .rp_rvalid(io1_rvalid_sg[2]),
    .rp_rdata(io1_rdata), .out_valid(hq_v), .out_ready(hq_rdy), .out_data(hq_d));
  assign sg_io1_we[1] = 1'b1;  assign sg_io1_wmask[1] = '1;
  assign sg_io1_we[2] = 1'b0;  assign sg_io1_wmask[2] = '0;  assign sg_io1_wdata[2] = '0;

  assign pb_strt = busy_r && !kill && !pb_run && !phB_busy &&
                   ((pb_job == 2'd0) ? pb_go : (w_chreq && ((pb_t == w_t) || gt(w_t, pb_t))));
  assign sg_phB_start   = pb_strt;
  assign sg_phB_msg_len = (pb_job == 2'd0) ? 64'(SBB) + 64'd2 : 64'(HBB) + 64'd64;
  assign rd2_start      = pb_strt && (pb_job == 2'd0);

  always_comb begin
    pb_v = 1'b0; pb_d = rd2_d; pb_nb = 4'd8; rd2_rdy = 1'b0; hq_rdy = 1'b0;
    if (pb_run && !pb_wctx) begin
      if (pb_job == 2'd0) begin
        if (pb_seg == 2'd0) begin pb_v = rd2_v; pb_d = rd2_d; pb_nb = 4'd8; rd2_rdy = phB_in_ready; end
        else if (pb_seg == 2'd1) begin pb_v = 1'b1; pb_d = {48'd0, 6'd0, pb_i, 6'd0, pb_j}; pb_nb = 4'd2; end
      end else begin
        if (pb_seg == 2'd0) begin
          pb_v = hq_v; pb_d = hq_d; pb_nb = 4'd8; hq_rdy = phB_in_ready;
        end else if (pb_seg == 2'd1) begin
          pb_v = 1'b1; pb_d = beat64(mu_r, pb_k); pb_nb = 4'd8;
        end
      end
    end
    pb_pop = pb_v && phB_in_ready;
  end
  assign sg_phB_in_valid  = pb_v;
  assign sg_phB_in_data   = pb_d;
  assign sg_phB_in_nbytes = pb_nb;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      pb_job <= 2'd0; pb_go <= 1'b0; pb_run <= 1'b0; pb_wctx <= 1'b0; pb_idx <= '0; pb_t <= '0;
      pb_seg <= '0; pb_rem <= '0; pb_k <= '0; a1ctx_ok <= 1'b0; chal_rdy <= '0; pb_ent <= '0;
    end else if (clr || kill) begin
      pb_job <= 2'd0; pb_go <= clr; pb_run <= 1'b0; pb_wctx <= 1'b0; pb_idx <= '0; pb_t <= '0;
      pb_seg <= '0; pb_rem <= '0; pb_k <= '0; a1ctx_ok <= 1'b0; chal_rdy <= '0;
    end else begin
      if (pb_strt) begin
        pb_go <= 1'b0; pb_run <= 1'b1; pb_seg <= 2'd0; pb_k <= '0;
        if (pb_job == 2'd0) begin pb_rem <= {6'd0, SBB}; pb_ent <= {2'd0, pb_idx}; end
        else begin pb_rem <= HBB; pb_ent <= {3'b010, pb_t[0]}; end
      end else if (pb_pop) begin
        pb_k <= pb_k + 3'd1;
        if (pb_rem == 13'(pb_nb)) begin
          pb_k <= '0;
          if (pb_seg == 2'd0) begin
            pb_seg <= 2'd1; pb_rem <= (pb_job == 2'd0) ? 13'd2 : 13'd64;
          end else pb_seg <= 2'd2;
        end else pb_rem <= pb_rem - 13'(pb_nb);
      end
      if (phB_done && pb_run) pb_wctx <= 1'b1;
      if (pb_ack) begin
        pb_wctx <= 1'b0; pb_run <= 1'b0;
        if (pb_job == 2'd0) begin
          if ({1'b0, pb_idx} == NA1 - 3'd1) begin pb_job <= 2'd1; a1ctx_ok <= 1'b1; end
          else begin pb_idx <= pb_idx + 2'd1; pb_go <= 1'b1; end
        end else begin
          chal_rdy <= pb_t + 1'b1; pb_t <= pb_t + 1'b1;
        end
      end
    end
  end

  // ============================================================ farm tokens
  // tag: [7]=1 gauss {ep, n mod 4}; [7:5]=000 PRO {which, half}; 001 CHAL; 010 BTOK {try}; 011 A1
  logic        g_req;  logic [3:0] g_ctx;  logic [11:0] g_w;  logic [7:0] g_nb;  logic [7:0] g_tag;
  logic        ch_req; logic [3:0] ch_ctx; logic [31:0] ch_start; logic [2:0] ch_owed;
  logic [TW-1:0] ch_blk;
  logic        bt_req; logic [15:0] bt_n;
  logic        a1_req; logic [3:0] a1_ent; logic [11:0] a1_w; logic [8:0] a1_owed; logic [5:0] a1_infl;
  logic        tok_go;
  logic [2:0]  tok_sel;   // 0 pro 1 chal 2 bt 3 a1 4 gauss
  logic        pro_req;
  assign pro_req = pro_go && (pro_cnt != 2'd2);
  logic [63:0] g_sc, a1_sc;
  assign g_sc  = tok_sc(g_w, g_nb);
  assign a1_sc = tok_sc(a1_w, 8'd9);

  always_comb begin
    tok_sel = 3'd0;
    sg_farm_tok_valid = busy_r && !kill && (pro_req || ch_req || bt_req || a1_req || g_req);
    sg_farm_tok_ctx = 4'd6; sg_farm_tok_start = '0; sg_farm_tok_ct = {30'd0, pro_cnt} + 32'd1;
    sg_farm_tok_user = {3'b000, 3'd0, pro_w, pro_cnt[0]};
    if (pro_req) begin
      tok_sel = 3'd0;
    end else if (ch_req) begin
      tok_sel = 3'd1; sg_farm_tok_ctx = ch_ctx; sg_farm_tok_start = ch_start;
      sg_farm_tok_ct = 32'(3'd4 - ch_owed) + 32'd1; sg_farm_tok_user = {3'b001, 5'd0};
    end else if (bt_req) begin
      tok_sel = 3'd2; sg_farm_tok_ctx = {1'b1, bt_n[2:0]}; sg_farm_tok_start = '0; sg_farm_tok_ct = 32'd1;
      sg_farm_tok_user = {3'b010, 2'd0, 3'(bt_next)};
    end else if (a1_req) begin
      tok_sel = 3'd3; sg_farm_tok_ctx = a1_ent; sg_farm_tok_start = a1_sc[63:32]; sg_farm_tok_ct = a1_sc[31:0];
      sg_farm_tok_user = {3'b011, 5'd0};
    end else begin
      tok_sel = 3'd4; sg_farm_tok_ctx = g_ctx; sg_farm_tok_start = g_sc[63:32]; sg_farm_tok_ct = g_sc[31:0];
      sg_farm_tok_user = g_tag;
    end
  end
  assign tok_go = sg_farm_tok_valid && farm_tok_ready;

  // PRO squeeze (mu / seed): 2 tokens on entry 6
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) pro_cnt <= '0;
    else if (clr || kill) pro_cnt <= '0;
    else if (pa_ack && (pa_job == J_MU || pa_job == J_SEED)) pro_cnt <= '0;
    else if (tok_go && tok_sel == 3'd0) pro_cnt <= pro_cnt + 2'd1;
  end

  // ---- farm output routing
  logic o_g, o_pro, o_ch, o_bt, o_a1;
  always_comb begin
    o_g   = farm_out_valid && farm_out_user[7] && busy_r;
    o_pro = farm_out_valid && (farm_out_user[7:5] == 3'b000) && busy_r;
    o_ch  = farm_out_valid && (farm_out_user[7:5] == 3'b001) && busy_r;
    o_bt  = farm_out_valid && (farm_out_user[7:5] == 3'b010) && busy_r;
    o_a1  = farm_out_valid && (farm_out_user[7:5] == 3'b011) && busy_r;
  end
  assign sg_chal_in_valid = o_ch;
  assign sg_chal_in_data  = farm_out_data;
  assign sg_a1g_in_valid  = o_a1;
  assign sg_a1g_in_data   = farm_out_data;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin mu_have <= '0; seed_have <= '0; end
    else if (clr) begin mu_have <= '0; seed_have <= '0; end
    else if (o_pro) begin
      if (farm_out_user[1]) seed_have[farm_out_user[0]] <= 1'b1;
      else                  mu_have[farm_out_user[0]]   <= 1'b1;
    end
  end
  always_ff @(posedge clk) begin
    if (o_pro) begin
      if (farm_out_user[1]) begin
        if (farm_out_user[0]) seed_r[255:0] <= farm_out_data; else seed_r[511:256] <= farm_out_data;
      end else begin
        if (farm_out_user[0]) mu_r[255:0] <= farm_out_data; else mu_r[511:256] <= farm_out_data;
      end
    end
  end

  // ============================================================ b tokens
  logic [1:0]    b_r  [NT];
  logic [NT-1:0] bv_r;
  assign bt_req = busy_r && (bt_n < ctx_cnt) && (TW'(bt_next - c_t) < TW'(NT));
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin bt_next <= '0; bt_n <= '0; bv_r <= '0; end
    else if (clr || kill) begin bt_next <= '0; bt_n <= {13'd0, (mode_q == 2'd0) ? 3'd3 : 3'd5}; bv_r <= '0; end
    else begin
      if (tok_go && tok_sel == 3'd2) begin bt_next <= bt_next + 1'b1; bt_n <= bt_n + 16'(KL); end
      if (o_bt) bv_r[farm_out_user[NTW-1:0]] <= 1'b1;
      if (c_free_ev) bv_r[c_t[NTW-1:0]] <= 1'b0;
    end
  end
  always_ff @(posedge clk) if (o_bt) b_r[farm_out_user[NTW-1:0]] <= farm_out_data[249:248];

  // ============================================================ A1 generation (continuous sequence)
  logic        a1_act;            // current poly started
  logic [2:0]  a1_k;              // index in the per-try sequence
  logic        a1_strt;
  // sequence (i, j-1) in the W-stage order: j outer, i inner -> entry i*(L-1)+j-1
  always_comb begin
    if (m0) a1_ent = 4'd0;
    else    a1_ent = {2'd0, a1_k[0], a1_k[1]};   // k = 0..3 -> (i,j') = (0,0),(1,0),(0,1),(1,1)
  end
  assign a1_strt = busy_r && !kill && a1ctx_ok && !a1_act && !a1g_busy && (a1_owed == 9'd0) && (a1_infl == 6'd0);
  assign sg_a1g_start = a1_strt;
  assign a1_req = (a1_owed != 9'd0) && ({1'b0, a1_infl} < {2'd0, a1g_credit});
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin a1_act <= 1'b0; a1_k <= '0; a1_w <= '0; a1_owed <= '0; a1_infl <= '0; end
    else if (clr || kill) begin a1_act <= 1'b0; a1_k <= '0; a1_w <= '0; a1_owed <= '0; a1_infl <= '0; end
    else begin
      if (a1_strt) begin
        a1_act <= 1'b1; a1_w <= '0; a1_owed <= 9'd36;
      end else begin
        if (tok_go && tok_sel == 3'd3) begin a1_w <= a1_w + 12'd1; end
        a1_owed <= a1_owed + (a1g_need_block ? 9'd4 : 9'd0) - ((tok_go && tok_sel == 3'd3) ? 9'd1 : 9'd0);
        if (a1g_done) begin
          a1_act <= 1'b0;
          a1_k <= (a1_k == NA1 - 3'd1) ? 3'd0 : a1_k + 3'd1;
        end
      end
      a1_infl <= a1_infl + ((tok_go && tok_sel == 3'd3) ? 6'd1 : 6'd0) - (o_a1 ? 6'd1 : 6'd0);
    end
  end

  // ============================================================ F: gauss stream issue / receive
  logic          A_act, A_fresh1, A_fresh2;
  logic [15:0]   A_n;
  logic [2:0]    A_j, B_j;
  logic [TW-1:0] A_t, B_t;
  logic [11:0]   A_cnt, A_dlv, B_cnt;
  logic [5:0]    A_pos, B_pos;
  logic          ep, nopre;
  logic [95:0]   sq_q [2];
  logic          A_ok, B_ok, B_startable, rew_req;
  logic [11:0]   needA;
  logic          gA_sel;
  logic [1:0]    t_n4;
  logic          r_ep, r_isA, r_isB, r_dlvA, r_startB, r_conf;
  logic          gdone_eff;
  logic [5:0]    g_gap;          // cycles since the last token of the active stream
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) g_gap <= '0;
    else if (tok_go && tok_sel == 3'd4 && gA_sel) g_gap <= '0;
    else if (g_gap != 6'h3f) g_gap <= g_gap + 6'd1;

  assign needA = gf_need_words[11:0];
  assign gdone_eff = gf_done;
  always_comb begin
    logic need_ok;
    need_ok = A_fresh1 || A_fresh2 || (A_cnt < needA + 12'(GM));
    A_ok = A_act && !gf_done && need_ok && ((A_cnt - A_dlv) < {5'd0, gf_credit}) && (B_cnt == 12'd0);
    B_startable = (B_n < ctx_cnt) && (16'(B_n - rel_r) < {10'd0, NRS}) &&
                  ((B_j != 3'd0) || ((TW'(B_t - c_t) < TW'(NT)) && (TW'(B_t - s_nw) < TW'(2))));
    B_ok = B_startable && (B_cnt < 12'd48) &&
           (!A_act || gf_done || (!need_ok && !nopre && !A_fresh1 && !A_fresh2 && (g_gap >= 6'(GAP))));
    rew_req = A_act && !gf_done && (B_cnt != 12'd0) && (A_cnt < needA) && (A_cnt == A_dlv) && !A_fresh1 && !A_fresh2;
    g_req = busy_r && !kill && !rew_req && (A_ok || B_ok);
    gA_sel = A_ok;
    g_w   = gA_sel ? A_cnt : B_cnt;
    g_ctx = gA_sel ? {1'b1, A_n[2:0]} : {1'b1, B_n[2:0]};
    g_nb  = NBB;
    g_tag = gA_sel ? {1'b1, ep, A_n[1:0], 4'd0} : {1'b1, ep, B_n[1:0], 4'd0};
  end
  // receiver
  always_comb begin
    t_n4   = farm_out_user[5:4];
    r_ep   = (farm_out_user[6] == ep);
    r_isA  = (t_n4 == A_n[1:0]);
    r_isB  = (t_n4 == B_n[1:0]);
    r_dlvA   = o_g && r_ep && r_isA && A_act && !gf_done;
    r_startB = o_g && r_ep && r_isB && (!A_act || gf_done) && !kill;
    r_conf   = o_g && r_ep && r_isB && A_act && !gf_done;
  end
  assign gf_in_valid = r_dlvA || r_startB;
  assign gf_start    = r_startB;
  assign gf_len      = (B_j < 3'd2) ? NN + 11'd1 : NN;
  assign gf_sq_clr   = r_startB && (B_j == 3'd0);
  assign gf_abort    = kill;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      A_act <= 1'b0; A_fresh1 <= 1'b0; A_fresh2 <= 1'b0; A_n <= '0; A_j <= '0; A_t <= '0;
      A_cnt <= '0; A_dlv <= '0; A_pos <= '0; B_n <= '0; B_j <= '0; B_t <= '0; B_cnt <= '0;
      B_pos <= '0; ep <= 1'b0; nopre <= 1'b0; f_done <= '0;
    end else if (clr || kill) begin
      A_act <= 1'b0; A_fresh1 <= 1'b0; A_fresh2 <= 1'b0; A_n <= 16'hFFFF; A_j <= '0; A_t <= '0;
      A_cnt <= '0; A_dlv <= '0; A_pos <= '0; B_n <= '0; B_j <= '0; B_t <= '0; B_cnt <= '0;
      B_pos <= '0; ep <= 1'b0; nopre <= 1'b0; f_done <= '0;
    end else begin
      logic [11:0] a_cnt_n, a_dlv_n, b_cnt_n;
      a_cnt_n = A_cnt; a_dlv_n = A_dlv; b_cnt_n = B_cnt;
      A_fresh2 <= A_fresh1; A_fresh1 <= 1'b0;
      if (tok_go && tok_sel == 3'd4) begin
        if (gA_sel) a_cnt_n = a_cnt_n + 12'd1; else b_cnt_n = b_cnt_n + 12'd1;
      end
      if (r_dlvA) a_dlv_n = a_dlv_n + 12'd1;
      if (gf_done) begin
        A_act <= 1'b0; nopre <= 1'b0;
        if (A_j == KL - 3'd1) begin
          sq_q[A_t[0]] <= gf_sqsum;
          f_done <= A_t + 1'b1;
        end
      end
      if (r_conf || rew_req) begin
        ep <= ~ep; a_cnt_n = a_dlv_n; b_cnt_n = 12'd0;
        if (r_conf) nopre <= 1'b1;
      end
      if (r_startB) begin
        // B becomes the active stream; its tokens issued so far continue as A's
        A_act <= 1'b1; A_fresh1 <= 1'b1; A_n <= B_n; A_j <= B_j; A_t <= B_t; A_pos <= B_pos;
        a_cnt_n = b_cnt_n; a_dlv_n = 12'd1; b_cnt_n = 12'd0; nopre <= 1'b0;
        B_n <= B_n + 16'd1;
        B_pos <= rinc(B_pos, NRS);
        if (B_j == KL - 3'd1) begin B_j <= 3'd0; B_t <= B_t + 1'b1; end
        else B_j <= B_j + 3'd1;
      end
      A_cnt <= a_cnt_n; A_dlv <= a_dlv_n; B_cnt <= b_cnt_n;
    end
  end

  // ============================================================ R pool write (gauss) / read (scaler)
  // macro of ring slot p, sample index i
  function automatic logic [4:0] rmac(input logic [5:0] p, input logic [9:0] i, input logic big);
    return big ? {p[3:0], i[9]} : p[4:0];
  endfunction
  logic [4:0]  rw_mac;
  assign rw_mac = rmac(A_pos, gf_wr_idx, m2);

  // S-stage R reader
  logic        rr_start, rr_req, rr_v, rr_rdy, rr_idle;
  logic [9:0]  rr_addr;
  logic [63:0] rr_d;
  logic [5:0]  rs_pos;
  logic [4:0]  rr_mac;
  logic [63:0] rr_rdata;
  logic [4:0]  rr_mac_q;
  assign rr_mac = rmac(rs_pos, rr_addr, m2);
  sg_rdq #(.W(64), .D(3), .CW(11)) u_rr (
    .clk, .rst_n, .clr(clr || kill), .start(rr_start), .base(10'd0), .count({1'b0, NSAMP} + 11'd1),
    .req(rr_req), .addr(rr_addr), .gnt(1'b1), .rvalid(1'b1), .rdata(rr_rdata),
    .out_valid(rr_v), .out_ready(rr_rdy), .out_data(rr_d), .idle(rr_idle));
  always_ff @(posedge clk) if (rr_req) rr_mac_q <= rr_mac;
  assign rr_rdata = r_rdata[rr_mac_q];

  always_comb begin
    for (int m = 0; m < NR; m++) begin
      r_ce[m] = 1'b0; r_we[m] = 1'b0; r_addr[m] = '0; r_wdata[m] = gf_wr_data;
      if (!busy_r) begin
        if (m < 3) begin
          r_ce[m] = kg_rp_ce[m]; r_we[m] = kg_rp_we[m]; r_addr[m] = kg_rp_addr[m]; r_wdata[m] = kg_rp_wdata[m];
        end
      end else if (gf_wr_valid && rw_mac == 5'(m)) begin
        r_ce[m] = 1'b1; r_we[m] = 1'b1; r_addr[m] = gf_wr_idx[8:0];
      end else if (rr_req && rr_mac == 5'(m)) begin
        r_ce[m] = 1'b1; r_addr[m] = rr_addr[8:0];
      end
    end
    for (int k = 0; k < 3; k++) kg_rp_rdata[k] = r_rdata[k];
  end

  // ============================================================ S: scaler
  typedef enum logic [2:0] {S_IDLE, S_NW, S_FEED, S_WAIT, S_END} s_st_t;
  s_st_t       s_st;
  logic [2:0]  s_j;              // poly being fed
  logic        s_feeding;
  logic [15:0] y_alloc, y_free;  // polys
  logic [5:0]  ya_pos;           // Y ring position of the next allocation
  logic [3:0]  s_wcnt;           // wait counter
  logic [63:0] ynorm_r [NT];
  logic [NT-1:0] drop_r;
  // output side
  logic [9:0]  so_cnt;           // coefficient within poly
  logic [1:0]  so_lane;
  logic [95:0] so_acc;
  logic [5:0]  yo_pos;           // Y ring pos of the poly being written
  logic [14:0] s_outs;           // outputs of this try
  logic        ys_en;
  logic [4:0]  ys_mac;
  logic [6:0]  ys_addr;

  assign sc_abort    = kill;
  assign sc_sqsum    = sq_q[s_t[0]];
  assign sc_nw_start = (s_st == S_IDLE) && busy_r && !kill && (TW'(f_done - s_t) != 0) && (TW'(f_done - s_t) < TW'(128)) && !sc_busy;
  assign sc_norm_clr = sc_nw_start;
  assign rr_start    = (s_st == S_FEED) && !s_feeding && rr_idle && (16'(y_alloc - y_free) < {10'd0, NYS});
  assign sc_in_valid = rr_v;
  assign sc_in_word  = rr_d;
  assign rr_rdy      = sc_in_ready;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      s_st <= S_IDLE; s_t <= '0; s_nw <= '0; s_j <= '0; s_feeding <= 1'b0; y_alloc <= '0;
      ya_pos <= '0; rel_r <= '0; rs_pos <= '0; s_wcnt <= '0; drop_r <= '0;
    end else if (clr || kill) begin
      s_st <= S_IDLE; s_t <= '0; s_nw <= '0; s_j <= '0; s_feeding <= 1'b0; y_alloc <= '0;
      ya_pos <= '0; rel_r <= '0; rs_pos <= '0; s_wcnt <= '0; drop_r <= '0;
    end else begin
      case (s_st)
        S_IDLE: if (sc_nw_start) begin s_st <= S_NW; s_nw <= s_t + 1'b1; end
        S_NW:   if (sc_nw_done) begin s_st <= S_FEED; s_j <= '0; end
        S_FEED: begin
          if (rr_start) begin
            s_feeding <= 1'b1; y_alloc <= y_alloc + 16'd1; ya_pos <= rinc(ya_pos, NYS);
          end
          // stream fully read (all reads done, data captured): release the R slot
          if (s_feeding && rr_idle && !rr_start) begin
            s_feeding <= 1'b0; rel_r <= rel_r + 16'd1; rs_pos <= rinc(rs_pos, NRS);
            if (s_j == KL - 3'd1) begin s_st <= S_WAIT; s_wcnt <= '0; end
            else s_j <= s_j + 3'd1;
          end
        end
        S_WAIT: if (s_outs == 15'(KL) * 15'(NN) && !sc_busy) begin
          s_wcnt <= s_wcnt + 4'd1;
          if (s_wcnt == 4'd4) begin
            ynorm_r[s_t[NTW-1:0]] <= sc_ynorm;
            drop_r[s_t[NTW-1:0]]  <= sc_ynorm_bad;
            s_t <= s_t + 1'b1; s_st <= S_IDLE;
          end
        end
        default: s_st <= S_IDLE;
      endcase
    end
  end

  // scaler output -> Y ring
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      so_cnt <= '0; so_lane <= '0; yo_pos <= '0; s_out_t <= '0; s_out_j <= '0; s_out_w <= '0; s_outs <= '0;
    end else if (clr || kill) begin
      so_cnt <= '0; so_lane <= '0; yo_pos <= '0; s_out_t <= '0; s_out_j <= '0; s_out_w <= '0; s_outs <= '0;
    end else begin
      if (sc_nw_start) s_outs <= '0;
      if (sc_out_valid) begin
        so_lane <= so_lane + 2'd1;
        s_outs  <= s_outs + 15'd1;
        if (so_lane == 2'd3) s_out_w <= s_out_w + 8'd1;
        if (so_cnt == NN[9:0] - 10'd1) begin
          so_cnt <= '0; s_out_w <= '0; yo_pos <= rinc(yo_pos, NYS);
          if (s_out_j == KL - 3'd1) begin s_out_j <= '0; s_out_t <= s_out_t + 1'b1; end
          else s_out_j <= s_out_j + 3'd1;
        end else so_cnt <= so_cnt + 10'd1;
      end
    end
  end
  always_ff @(posedge clk) if (sc_out_valid) so_acc <= {sc_out_y, so_acc[95:32]};
  function automatic logic [4:0] ymac(input logic [5:0] p, input logic [7:0] a, input logic big);
    return big ? {p[3:0], a[7]} : p[4:0];
  endfunction
  assign ys_en   = sc_out_valid && (so_lane == 2'd3);
  assign ys_mac  = ymac(yo_pos, {s_out_w[7:0]}, m2);
  assign ys_addr = s_out_w[6:0];
  assign y_wdata = {sc_out_y, so_acc};

  // "word k of poly j of try t is in Y"
  function automatic logic [8:0] ywritten(input logic [TW-1:0] t, input logic [2:0] j,
                                          input logic [TW-1:0] ot, input logic [2:0] oj,
                                          input logic [7:0] ow, input logic [8:0] nwd);
    logic [TW-1:0] d;
    d = TW'(ot - t);
    if (d != '0 && !d[TW-1]) return nwd;           // try t completely written
    if (d[TW-1]) return 9'd0;                        // not started
    if (j < oj) return nwd;
    if (j == oj) return {1'b0, ow};
    return 9'd0;
  endfunction

  // ============================================================ W: poly_engine sequence
  // Buffers: K row accumulators 3, 4 (row i -> 3+i); buffers 0..2 rotate between three roles:
  //   rb_d  data of the next NTTP (loaded / being loaded through the loader)
  //   rb_s  scratch of the next NTTP (and of the INTT_OUTs)
  //   rb_t  the third: result of the last NTTP while its BASEMUL_ACCs run
  // NTTP k on (rb_d, rb_s) leaves y^_k in res = (N=1024 ? rb_d : rb_s); in the same cycle the load of
  // poly k+1 (the next y1, of this or of the next try) starts into rb_t, whose previous content (y^_{k-1})
  // is dead because its BASEMUL_ACCs have completed. Then (rb_d, rb_s, rb_t) <- (rb_t, other, res).
  // The y1 loads run back to back with the commands: only the NTT remains on the engine's path.
  typedef enum logic [2:0] {W_LOAD, W_BM, W_INTT, W_FIN, W_IDLE} w_st_t;
  w_st_t       w_st;
  logic [2:0]  w_j, w_i;
  logic [5:0]  yw_base, ww_base, wa_pos;
  logic [15:0] w_alloc, w_free;
  logic        w_src1;           // BASEMUL_ACC A source: 1 = a1_gen
  logic        a0_go;            // a0u job running
  logic [2:0]  rb_d, rb_s, rb_t;  // buffer roles (see above)
  logic        l_first;          // the first load of this Sign op is still to be started
  logic        l_s1;             // ld_start issued last cycle (pe ld_busy not yet visible)
  logic        l_go;             // start a load now
  logic        l_idle;           // no load in flight (the last started load is complete)
  logic [TW-1:0] l_t;            // try / poly / Y base of the load in flight (or last started)
  logic [2:0]  l_j;
  logic [5:0]  l_yb;
  logic [TW-1:0] ln_t;           // the poly after (l_t, l_j)
  logic [2:0]  ln_j;
  logic [5:0]  ln_yb;
  logic        pr_start, pr_req, pr_v, pr_rdy, pr_idle, pr_gnt, pr_req_ok;
  logic [8:0]  pr_addr9;
  logic [9:0]  pr_addr;
  logic [71:0] pr_d;
  logic [4:0]  pr_mac;
  logic [5:0]  pr_slot;
  logic [127:0] pr_rd128;
  logic [71:0] pr_rnd;
  logic [8:0]  pr_wr;            // words of the poly available
  logic        w_issue;
  logic        fp_go;

  assign pr_slot = radd(l_yb, l_j, NYS);
  assign pr_wr   = ywritten(l_t, l_j, s_out_t, s_out_j, s_out_w, NWD);
  assign l_idle  = !pe_ld_busy && !l_s1 && !l_first;
  always_comb begin
    if (l_j == LL - 3'd1) begin ln_t = l_t + 1'b1; ln_j = 3'd0; ln_yb = radd(l_yb, KL, NYS); end
    else begin ln_t = l_t; ln_j = l_j + 3'd1; ln_yb = l_yb; end
  end
  assign pr_mac  = ymac(pr_slot, pr_addr[7:0], m2);

  // pe loader feed: Y words -> round -> 4 x 18-bit (|round(y1)| <= B < q: in the loader's [-q,q))
  sg_rdq #(.W(72), .D(3)) u_pr (
    .clk, .rst_n, .clr(clr || kill), .start(pr_start), .base(10'd0), .count({1'b0, NWD}),
    .req(pr_req), .addr(pr_addr), .gnt(pr_gnt && pr_req_ok), .rvalid(1'b1), .rdata(pr_rnd),
    .out_valid(pr_v), .out_ready(pr_rdy), .out_data(pr_d), .idle(pr_idle));
  always_comb begin
    for (int k = 0; k < 4; k++) begin
      logic [31:0] yr;
      yr = pr_rd128[32*k +: 32] + 32'd8192;
      pr_rnd[18*k +: 18] = yr[31:14];
    end
  end
  always_comb begin
    sg_pe_ld_valid = pr_v;
    for (int k = 0; k < 4; k++) sg_pe_ld_data[32*k +: 32] = {{14{pr_d[18*k+17]}}, pr_d[18*k +: 18]};
  end
  assign pr_rdy = pe_ld_ready;
  assign sg_pe_in_valid = 1'b0;     // Sign loads only through the independent loader
  assign sg_pe_in_data  = '0;

  // command issue
  assign sg_pe_abort = kill;
  always_comb begin
    w_issue = 1'b0; sg_pe_cmd_op = 4'd0; sg_pe_cmd_a = '0; sg_pe_cmd_b = '0; sg_pe_cmd_d = '0;
    sg_pe_cmd_flag = 1'b0; pr_start = 1'b0; fp_go = 1'b0; rd1_a0_start = 1'b0; rd1_a0_base = '0;
    l_go = 1'b0;
    w_chreq = busy_r;
    // first load of the op (try 0, poly 0) into rb_d (not again after the accept: fin_ok)
    if (busy_r && !kill && !fin_ok && l_first && !pe_ld_busy && pr_idle && !pr_v) begin
      l_go = 1'b1; pr_start = 1'b1;
    end
    if (busy_r && !kill && pe_cmd_ready) begin
      case (w_st)
        // NTTP of y1_j once its load is complete; the next poly's load starts into rb_t
        W_LOAD: if (l_idle && pr_idle && !pr_v) begin
          w_issue = 1'b1; sg_pe_cmd_op = 4'd14; sg_pe_cmd_a = rb_d; sg_pe_cmd_b = rb_s;
          l_go = 1'b1; pr_start = 1'b1;
        end
        W_BM: if (w_j != 3'd0 || (!a0_go && !a0u_busy && rd1_idle && !rd1_v)) begin
          w_issue = 1'b1; sg_pe_cmd_op = 4'd4; sg_pe_cmd_d = 3'd3 + w_i; sg_pe_cmd_a = rb_t;
          sg_pe_cmd_flag = (w_j == 3'd0);
          if (w_j == 3'd0) begin rd1_a0_start = 1'b1; rd1_a0_base = A0B + (w_i[0] ? A0N : 10'd0); end
        end
        W_INTT: begin
          if ((ywritten(w_t, LL + w_i, s_out_t, s_out_j, s_out_w, NWD) == NWD) && !fpu_busy &&
              (16'(w_alloc - w_free) < {10'd0, NWS})) begin
            w_issue = 1'b1; sg_pe_cmd_op = 4'd6; sg_pe_cmd_a = 3'd3 + w_i; sg_pe_cmd_b = rb_s; fp_go = 1'b1;
          end
        end
        default: ;
      endcase
    end
  end
  assign sg_pe_cmd_valid = w_issue;
  assign sg_pe_ld_start  = l_go;
  assign sg_pe_ld_buf    = l_first ? rb_d : rb_t;
  // loader bookkeeping and buffer-role rotation
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      l_first <= 1'b1; l_s1 <= 1'b0; l_t <= '0; l_j <= '0; l_yb <= '0;
      rb_d <= 3'd0; rb_s <= 3'd1; rb_t <= 3'd2;
    end else if (clr || kill) begin
      l_first <= 1'b1; l_s1 <= 1'b0; l_t <= '0; l_j <= '0; l_yb <= '0;
      rb_d <= 3'd0; rb_s <= 3'd1; rb_t <= 3'd2;
    end else begin
      l_s1 <= l_go;
      if (l_go) begin
        l_first <= 1'b0;
        if (!l_first) begin l_t <= ln_t; l_j <= ln_j; l_yb <= ln_yb; end
      end
      if (w_issue && w_st == W_LOAD) begin   // NTTP issued: rotate
        rb_d <= rb_t;
        rb_s <= m2 ? rb_s : rb_d;
        rb_t <= m2 ? rb_d : rb_s;
      end
    end
  end
  assign sg_fpu_start    = fp_go;
  assign sg_fpu_row      = w_i[0];
  assign sg_fpu_vmode    = 1'b0;
  assign sg_fpu_abort    = kill;
  assign sg_fpu_c_vec    = '0;
  assign sg_fpu_hb_rd_data = '0;
  assign sg_fpu_in_valid = pe_out_valid;
  assign sg_fpu_in_data  = pe_out_data;
  assign sg_pe_out_ready = fpu_in_ready;
  assign sg_a0u_start    = rd1_a0_start;
  assign sg_a0u_abort    = kill;
  assign sg_a0u_in_valid = rd1_v && rd1_own;
  assign sg_a0u_in_data  = rd1_d;
  // a-stream mux
  assign sg_pe_a_valid    = w_src1 ? a1g_a_valid : a0u_out_valid;
  assign sg_pe_a_data     = w_src1 ? a1g_a_data : a0u_out_data;
  assign sg_a1g_a_ready   = w_src1 && pe_a_ready;
  assign sg_a0u_out_ready = !w_src1 && pe_a_ready;
  assign sg_a1g_abort     = kill;
  assign sg_chal_abort    = kill;
  assign sg_farm_abort    = kill;
  assign sg_phA_abort     = kill;
  assign sg_phB_abort     = kill;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      w_st <= W_LOAD; w_j <= '0; w_i <= '0; w_t <= '0; yw_base <= '0; ww_base <= '0; wa_pos <= '0;
      w_alloc <= '0; w_src1 <= 1'b0; a0_go <= 1'b0; rd1_own <= 1'b0;
    end else if (clr || kill) begin
      w_st <= W_LOAD; w_j <= '0; w_i <= '0; w_t <= '0; yw_base <= '0; ww_base <= '0; wa_pos <= '0;
      w_alloc <= '0; w_src1 <= 1'b0; a0_go <= 1'b0; rd1_own <= 1'b0;
    end else begin
      if (a0u_done) a0_go <= 1'b0;
      if (w_issue) begin
        case (w_st)
          W_LOAD: begin w_st <= W_BM; w_i <= '0; end
          W_BM: begin
            w_src1 <= (w_j != 3'd0);
            if (w_j == 3'd0) begin a0_go <= 1'b1; rd1_own <= 1'b1; end
            if (w_i == KK - 3'd1) begin
              w_i <= '0;
              if (w_j == LL - 3'd1) w_st <= W_INTT;
              else begin w_j <= w_j + 3'd1; w_st <= W_LOAD; end
            end else w_i <= w_i + 3'd1;
          end
          W_INTT: begin
            w_alloc <= w_alloc + 16'd1; wa_pos <= rinc(wa_pos, NWS);
            if (w_i == KK - 3'd1) w_st <= W_FIN;
            else w_i <= w_i + 3'd1;
          end
          default: ;
        endcase
      end
      if (w_st == W_FIN && fpu_done) begin
        w_st <= W_LOAD; w_i <= '0; w_j <= '0; w_t <= w_t + 1'b1;
        yw_base <= radd(yw_base, KL, NYS);
        ww_base <= radd(ww_base, KK, NWS);
      end
    end
  end
  // the loader must not run ahead of the Y data that S produces: per-word gating (pr_req_ok) does that.

  // the LOAD reader must not overtake the scaler: gate the request by the written count
  assign pr_req_ok = ({1'b0, pr_addr[8:0]} < {1'b0, pr_wr});

  // ============================================================ Y pool ports
  logic [5:0]  fy_slot, cy_slot;
  logic [4:0]  fy_mac, cy_mac, wy_mac_q, cy_mac_q;
  logic        fy_rd, cy_rd;
  assign fy_slot = radd(yw_base, fpu_y_poly, NYS);
  assign fy_mac  = ymac(fy_slot, fpu_y_addr, m2);
  logic [5:0]  yc_base, wc_base;
  assign cy_slot = radd(yc_base, fn_y_poly, NYS);
  assign cy_mac  = ymac(cy_slot, fn_y_addr, m2);
  assign fy_rd = fpu_y_ce;
  assign cy_rd = fn_y_ce;
  // loader Y reads: scaler writes win; fp_unit reads (y2, during INTT_OUT) win and share the read-data
  // select register with the loader; fin reads (other tries' slots) never hit the same macro
  assign pr_gnt = !(ys_en && ys_mac == pr_mac) && !fy_rd && !(cy_rd && cy_mac == pr_mac);
  logic pr_do;
  assign pr_do = pr_req && pr_gnt && pr_req_ok;
  always_comb begin
    for (int m = 0; m < NY; m++) begin
      y_ce[m] = 1'b0; y_we[m] = 1'b0; y_addr[m] = '0;
      if (ys_en && ys_mac == 5'(m)) begin
        y_ce[m] = 1'b1; y_we[m] = 1'b1; y_addr[m] = ys_addr;
      end else if (fy_rd && fy_mac == 5'(m)) begin
        y_ce[m] = 1'b1; y_addr[m] = fpu_y_addr[6:0];
      end else if (cy_rd && cy_mac == 5'(m)) begin
        y_ce[m] = 1'b1; y_addr[m] = fn_y_addr[6:0];
      end else if (pr_do && pr_mac == 5'(m)) begin
        y_ce[m] = 1'b1; y_addr[m] = pr_addr[6:0];
      end
    end
  end
  always_ff @(posedge clk) begin
    if (fy_rd) wy_mac_q <= fy_mac;
    else if (pr_do) wy_mac_q <= pr_mac;
    if (cy_rd) cy_mac_q <= cy_mac;
  end
  assign sg_fpu_y_rdata = y_rdata[wy_mac_q];
  assign pr_rd128       = y_rdata[wy_mac_q];
  assign fn_y_rdata     = y_rdata[cy_mac_q];


  // ============================================================ W pool ports
  logic [5:0]  fw_slot, cw_slot;
  logic [4:0]  fw_mac, cw_mac, cw_mac_q;
  assign fw_slot = radd(ww_base, {2'd0, fpu_w_poly}, NWS);
  assign fw_mac  = ymac(fw_slot, fpu_w_addr, m2);
  assign cw_slot = radd(wc_base, {2'd0, fn_w_poly}, NWS);
  assign cw_mac  = ymac(cw_slot, fn_w_addr, m2);
  always_comb begin
    for (int k = 0; k < 4; k++) w_wdata[18*k +: 18] = fpu_w_wdata[32*k +: 18];
    for (int m = 0; m < NW; m++) begin
      w_ce[m] = 1'b0; w_we[m] = 1'b0; w_addr[m] = '0;
      if (fpu_w_we && fw_mac == 5'(m)) begin
        w_ce[m] = 1'b1; w_we[m] = 1'b1; w_addr[m] = fpu_w_addr[6:0];
      end else if (fn_w_ce && cw_mac == 5'(m)) begin
        w_ce[m] = 1'b1; w_addr[m] = fn_w_addr[6:0];
      end
    end
  end
  always_ff @(posedge clk) if (fn_w_ce) cw_mac_q <= cw_mac;
  always_comb begin
    logic [71:0] wr;
    wr = w_rdata[cw_mac_q];
    for (int k = 0; k < 4; k++) fn_w_rdata[32*k +: 32] = {14'd0, wr[18*k +: 18]};
  end

`ifndef SYNTHESIS
  always_ff @(posedge clk) if (busy_r) begin
    if (fy_rd && ys_en && fy_mac == ys_mac) $error("sg_ctl: fp_unit Y read collides with scaler write");
    if (cy_rd && ys_en && cy_mac == ys_mac) $error("sg_ctl: fin Y read collides with scaler write");
    if (cy_rd && fy_rd && cy_mac == fy_mac) $error("sg_ctl: fin / fp_unit Y read collision");
    if (gf_wr_valid && rr_req && rw_mac == rr_mac) $error("sg_ctl: R write/read collision");
    if (fpu_w_we && fn_w_ce && fw_mac == cw_mac) $error("sg_ctl: W write/read collision");
    if (pr_do && (fy_rd || (cy_rd && cy_mac == pr_mac) || (ys_en && ys_mac == pr_mac)))
      $error("sg_ctl: loader Y read collision");
  end
`endif

  // ============================================================ C: challenge, fin, encode, output
  typedef enum logic [2:0] {C_WAIT, C_CHAL, C_FIN, C_ENC, C_COPY, C_END} c_st_t;
  c_st_t       c_st;
  logic        r_seen, r_fail;
  logic [4:0]  cw_cnt;           // c words left to write
  logic        cw_act;
  logic [TW-1:0] c_tm;
  logic        c_go_fin, c_go_chal, c_drop;
  logic        tail_done, copy_seen;
  logic [15:0] y_free_n;

  logic chal_seen, c_bok;
  assign c_bok     = bv_r[c_t[NTW-1:0]];
  assign c_drop    = (c_st == C_WAIT) && busy_r && !kill && gt(w_t, c_t) && gt(s_t, c_t) &&
                     drop_r[c_t[NTW-1:0]] && c_bok;
  assign c_go_chal = (c_st == C_WAIT) && busy_r && !kill && gt(w_t, c_t) && gt(s_t, c_t) &&
                     !drop_r[c_t[NTW-1:0]] && gt(chal_rdy, c_t) && !chal_busy;
  assign sg_chal_start = c_go_chal;
  assign c_go_fin  = (c_st == C_CHAL) && (chal_done || chal_seen) && c_bok && !kill;
  assign fn_start  = c_go_fin;
  assign fn_b      = b_r[c_t[NTW-1:0]];
  assign fn_ynorm  = ynorm_r[c_t[NTW-1:0]];
  assign rn_start  = c_go_fin;
  assign ch_ctx    = {3'b010, c_t[0]};
  assign ch_start  = 32'(ch_blk);
  assign ch_req    = (ch_owed != 3'd0);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      c_st <= C_WAIT; c_t <= '0; c_chd <= '0; yc_base <= '0; wc_base <= '0; y_free <= '0; w_free <= '0;
      ch_owed <= '0; ch_blk <= '0; r_seen <= 1'b0; r_fail <= 1'b0; kill <= 1'b0; fin_ok <= 1'b0;
      copy_seen <= 1'b0;
    end else if (clr) begin
      c_st <= C_WAIT; c_t <= '0; c_chd <= '0; yc_base <= '0; wc_base <= '0; y_free <= '0; w_free <= '0;
      ch_owed <= '0; ch_blk <= '0; r_seen <= 1'b0; r_fail <= 1'b0; kill <= 1'b0; fin_ok <= 1'b0;
      copy_seen <= 1'b0;
    end else begin
      kill <= 1'b0;
      if (tok_go && tok_sel == 3'd1) ch_owed <= ch_owed - 3'd1;
      if (rn_done) begin r_seen <= 1'b1; r_fail <= rn_fail; end
      case (c_st)
        C_WAIT: begin
          if (c_drop) begin
            c_t <= c_t + 1'b1; c_chd <= c_t + 1'b1;
            y_free <= y_free + 16'(KL); w_free <= w_free + 16'(KK);
            yc_base <= radd(yc_base, KL, NYS); wc_base <= radd(wc_base, KK, NWS);
          end else if (c_go_chal) begin
            c_st <= C_CHAL; ch_owed <= 3'd4; ch_blk <= '0;
          end
        end
        C_CHAL: begin
          if (chal_need_block) begin ch_owed <= 3'd4; ch_blk <= ch_blk + 1'b1; end
          if (c_go_fin) begin
            c_st <= C_FIN; c_chd <= c_t + 1'b1; r_seen <= 1'b0; r_fail <= 1'b0;
          end
        end
        C_FIN: if (fn_done) begin
          if (!fn_accept) begin
            c_st <= C_WAIT; c_t <= c_t + 1'b1;
            y_free <= y_free + 16'(KL); w_free <= w_free + 16'(KK);
            yc_base <= radd(yc_base, KL, NYS); wc_base <= radd(wc_base, KK, NWS);
          end else c_st <= C_ENC;
        end
        C_ENC: if (r_seen || rn_done) begin
          if (r_seen ? r_fail : rn_fail) begin
            c_st <= C_WAIT; c_t <= c_t + 1'b1;
            y_free <= y_free + 16'(KL); w_free <= w_free + 16'(KK);
            yc_base <= radd(yc_base, KL, NYS); wc_base <= radd(wc_base, KK, NWS);
          end else begin
            c_st <= C_COPY; kill <= 1'b1; fin_ok <= 1'b1; copy_seen <= 1'b0;
          end
        end
        C_COPY: begin
          if (rn_copy_done) copy_seen <= 1'b1;
          if (copy_seen && !rn_tail_valid && !cw_act) c_st <= C_END;
        end
        C_END: c_st <= C_WAIT;
        default: c_st <= C_WAIT;
      endcase
    end
  end
  // chal_done is a pulse; b may arrive later: remember it (c_vec is held by chal_sampler)
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) chal_seen <= 1'b0;
    else if (clr || c_go_chal) chal_seen <= 1'b0;
    else if (chal_done) chal_seen <= 1'b1;

  assign c_free_ev = ((c_st == C_FIN) && fn_done && !fn_accept) || c_drop ||
                     ((c_st == C_ENC) && (r_seen || rn_done) && (r_seen ? r_fail : rn_fail));
  assign rn_abort = c_free_ev && !c_drop;
  logic copy_issued;
  assign rn_copy  = (c_st == C_COPY) && !copy_issued;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) copy_issued <= 1'b0;
    else if (clr || c_st != C_COPY) copy_issued <= 1'b0;
    else copy_issued <= 1'b1;
  assign fn_abort = 1'b0;
  assign sg_done  = (c_st == C_END);

  // ============================================================ signature writer (io1 port 0)
  // tail beats (rans copy) > c words (at fin start) > LowBits words (fin)
  logic [4:0] cw_idx;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin cw_act <= 1'b0; cw_idx <= '0; end
    else if (clr) begin cw_act <= 1'b0; cw_idx <= '0; end
    else if (c_go_fin) begin cw_act <= 1'b1; cw_idx <= '0; end
    else if (cw_act && io1_gnt_sg[0] && !rn_tail_valid) begin
      cw_idx <= cw_idx + 5'd1;
      if (cw_idx == CWN - 5'd1) cw_act <= 1'b0;
    end
  end
  always_comb begin
    sg_io1_req[0] = 1'b0; sg_io1_we[0] = 1'b0; sg_io1_addr[0] = '0; sg_io1_wdata[0] = '0; sg_io1_wmask[0] = '0;
    rn_tail_ready = 1'b0; fn_lb_ready = 1'b0;
    if (rn_tail_valid) begin
      sg_io1_req[0] = 1'b1; sg_io1_we[0] = 1'b1; sg_io1_addr[0] = rn_tail_waddr; sg_io1_wdata[0] = rn_tail_data;
      for (int b = 0; b < 8; b++) sg_io1_wmask[0][8*b +: 8] = {8{rn_tail_be[b]}};
      rn_tail_ready = io1_gnt_sg[0];
    end else if (cw_act) begin
      sg_io1_req[0] = 1'b1; sg_io1_we[0] = 1'b1; sg_io1_addr[0] = {5'd0, cw_idx};
      sg_io1_wdata[0] = chal_c_vec[64*cw_idx +: 64]; sg_io1_wmask[0] = '1;
    end else if (fn_lb_valid) begin
      sg_io1_req[0] = 1'b1; sg_io1_we[0] = 1'b1; sg_io1_addr[0] = {5'd0, CWN} + fn_lb_addr;
      sg_io1_wdata[0] = fn_lb_data; sg_io1_wmask[0] = '1;
      fn_lb_ready = io1_gnt_sg[0];
    end
  end
endmodule
