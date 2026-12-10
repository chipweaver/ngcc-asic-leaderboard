// sg_sub: Sign subsystem of darts_top.
//   sg_ctl        Sign sequencer, try pipeline, glue, pool port muxing (all Sign control logic)
//   gauss_front   hyperball sample streams           (Sign-only unit, src/samp)
//   scaler        Newton + fixpoint_mul_rnd           (Sign-only unit, src/samp)
//   fin_unit      compress check, c*s, z, rejections, LowBits, symbols (src/fin)
//   rans_enc_top  encoders + signature tail copy      (src/rans)
//   pools         R: NR x 512x64, Y: NY x 128x128, W: NW x (128x64 + 128x8)
//                 (defaults 10 / 12 / 4)
// Port names follow the darts_top bundle convention: outputs sg_<inst>_<p>
// to the shared units, inputs <inst>_<q> from them; darts_top instantiates sg_sub with .*.
module sg_sub
  import darts_pkg::*;
#(
  parameter int NR = 10,     // R pool macros (512x64); >= 10 (DARTS512 needs K+L = 5 slots of 2 macros)
  parameter int NY = 12,     // Y pool macros (128x128); even, >= 10
  parameter int NW = 4,      // W pool slot pairs (128x64 + 128x8); even, >= 4
  parameter int NT = 4,      // tries in flight (power of 2)
  parameter int GM = 2,
  parameter int PF = 3,
  parameter int GAP = 12
) (
  input  logic          clk,
  input  logic          rst_n,
  input  logic [1:0]    mode_q,
  input  logic          sg_start,
  input  logic [31:0]   mlen_q,
  output logic          sg_done,
  output logic          sg_busy,
  input  logic          msg_valid,
  output logic          sg_msg_ready,
  input  logic [63:0]   msg_data,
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
  input  logic [2:0]        kg_rp_ce, kg_rp_we,
  input  logic [2:0][8:0]   kg_rp_addr,
  input  logic [2:0][63:0]  kg_rp_wdata,
  output logic [2:0][63:0]  kg_rp_rdata,
  // farm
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
  // phA / phB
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
  // pe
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
  // a0u
  output logic          sg_a0u_abort, sg_a0u_start, sg_a0u_in_valid,
  output logic [63:0]   sg_a0u_in_data,
  output logic          sg_a0u_out_ready,
  input  logic          a0u_in_ready, a0u_out_valid,
  input  logic [71:0]   a0u_out_data,
  input  logic          a0u_done, a0u_busy,
  // a1g
  output logic          sg_a1g_abort, sg_a1g_start, sg_a1g_in_valid,
  output logic [255:0]  sg_a1g_in_data,
  output logic          sg_a1g_a_ready,
  input  logic [4:0]    a1g_credit,
  input  logic          a1g_need_block, a1g_a_valid,
  input  logic [71:0]   a1g_a_data,
  input  logic          a1g_done, a1g_busy,
  // chal
  output logic          sg_chal_abort, sg_chal_start, sg_chal_in_valid,
  output logic [255:0]  sg_chal_in_data,
  input  logic [4:0]    chal_credit,
  input  logic          chal_need_block, chal_busy, chal_done,
  input  logic [1023:0] chal_c_vec,
  // fpu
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
  input  logic [3:0]    fpu_hbo_nbytes
);
  // ---------------- Sign-only unit interfaces ----------------
  logic          gf_abort, gf_start, gf_sq_clr, gf_in_valid;
  logic [10:0]   gf_len;
  logic [6:0]    gf_credit;
  logic [15:0]   gf_need_words;
  logic          gf_busy, gf_wr_valid, gf_done;
  logic [9:0]    gf_wr_idx;
  logic [63:0]   gf_wr_data;
  logic [95:0]   gf_sqsum;
  logic          sc_abort, sc_nw_start, sc_in_valid, sc_norm_clr;
  logic [95:0]   sc_sqsum;
  logic [63:0]   sc_in_word;
  logic          sc_nw_done, sc_in_ready, sc_out_valid, sc_ynorm_bad, sc_busy;
  logic signed [31:0] sc_out_y;
  logic [63:0]   sc_ynorm;
  logic          fn_abort, fn_start;
  logic [1:0]    fn_b;
  logic [63:0]   fn_ynorm;
  logic          fn_busy, fn_done, fn_accept;
  logic [2:0]    fn_reason;
  logic          fn_y_ce;
  logic [2:0]    fn_y_poly;
  logic [7:0]    fn_y_addr;
  logic [127:0]  fn_y_rdata;
  logic          fn_w_ce;
  logic [0:0]    fn_w_poly;
  logic [7:0]    fn_w_addr;
  logic [127:0]  fn_w_rdata;
  logic          fn_s_ce;
  logic [7:0]    fn_s_addr;
  logic [63:0]   fn_s_rdata;
  logic          fn_lb_valid, fn_lb_ready;
  logic [9:0]    fn_lb_addr;
  logic [63:0]   fn_lb_data;
  logic          sy_hb_valid, sy_hb_ready, sy_h_valid, sy_h_ready;
  logic [9:0]    sy_hb_val;
  logic [10:0]   sy_h_val;
  logic          rn_abort, rn_start, rn_copy;
  logic          rn_busy, rn_done, rn_fail, rn_copy_done;
  logic [11:0]   rn_len_hb, rn_len_h;
  logic          rn_tail_valid, rn_tail_ready;
  logic [9:0]    rn_tail_waddr;
  logic [63:0]   rn_tail_data;
  logic [7:0]    rn_tail_be;
  // ---------------- pools ----------------
  logic [NR-1:0]        r_ce, r_we;
  logic [NR-1:0][8:0]   r_addr;
  logic [NR-1:0][63:0]  r_wdata, r_rdata;
  logic [NY-1:0]        y_ce, y_we;
  logic [NY-1:0][6:0]   y_addr;
  logic [127:0]         y_wdata;
  logic [NY-1:0][127:0] y_rdata;
  logic [NW-1:0]        w_ce, w_we;
  logic [NW-1:0][6:0]   w_addr;
  logic [71:0]          w_wdata;
  logic [NW-1:0][71:0]  w_rdata;

  sg_ctl #(.NR(NR), .NY(NY), .NW(NW), .NT(NT), .GM(GM), .PF(PF), .GAP(GAP)) u_ctl (.*);

  gauss_front u_gauss (
    .clk, .rst_n, .abort(gf_abort), .mode(mode_q), .start(gf_start), .len(gf_len), .sq_clr(gf_sq_clr),
    .in_valid(gf_in_valid), .in_data(farm_out_data), .credit(gf_credit), .need_words(gf_need_words),
    .busy(gf_busy), .wr_valid(gf_wr_valid), .wr_idx(gf_wr_idx), .wr_data(gf_wr_data), .done(gf_done),
    .sqsum(gf_sqsum));

  scaler u_scaler (
    .clk, .rst_n, .abort(sc_abort), .mode(mode_q), .nw_start(sc_nw_start), .sqsum(sc_sqsum),
    .nw_done(sc_nw_done), .in_valid(sc_in_valid), .in_ready(sc_in_ready), .in_word(sc_in_word),
    .out_valid(sc_out_valid), .out_y(sc_out_y), .norm_clr(sc_norm_clr), .ynorm(sc_ynorm),
    .ynorm_bad(sc_ynorm_bad), .busy(sc_busy));

  fin_unit #(.YSQ_INT(1'b0)) u_fin (
    .clk, .rst_n, .abort(fn_abort), .start(fn_start), .mode(mode_q), .b(fn_b), .ynorm(fn_ynorm),
    .c_vec(chal_c_vec), .busy(fn_busy), .done(fn_done), .accept(fn_accept), .reason(fn_reason),
    .y_ce(fn_y_ce), .y_poly(fn_y_poly), .y_addr(fn_y_addr), .y_rdata(fn_y_rdata),
    .w_ce(fn_w_ce), .w_poly(fn_w_poly), .w_addr(fn_w_addr), .w_rdata(fn_w_rdata),
    .s_ce(fn_s_ce), .s_addr(fn_s_addr), .s_rdata(fn_s_rdata),
    .lb_valid(fn_lb_valid), .lb_ready(fn_lb_ready), .lb_addr(fn_lb_addr), .lb_data(fn_lb_data),
    .hb_valid(sy_hb_valid), .hb_ready(sy_hb_ready), .hb_val(sy_hb_val),
    .h_valid(sy_h_valid), .h_ready(sy_h_ready), .h_val(sy_h_val));

  rans_enc_top u_rans (
    .clk, .rst_n, .abort(rn_abort), .start(rn_start), .mode(mode_q),
    .hb_valid(sy_hb_valid), .hb_ready(sy_hb_ready), .hb_val(sy_hb_val),
    .h_valid(sy_h_valid), .h_ready(sy_h_ready), .h_val(sy_h_val),
    .busy(rn_busy), .done(rn_done), .fail(rn_fail), .len_hb(rn_len_hb), .len_h(rn_len_h),
    .copy(rn_copy), .copy_done(rn_copy_done), .tail_valid(rn_tail_valid), .tail_ready(rn_tail_ready),
    .tail_waddr(rn_tail_waddr), .tail_data(rn_tail_data), .tail_be(rn_tail_be));

  // ---------------- pool macros ----------------
  generate
    for (genvar m = 0; m < NR; m++) begin : g_r
      sram_1rw #(.DEPTH(512), .WIDTH(64)) u_r (
        .clk, .ce(r_ce[m]), .we(r_we[m]), .addr(r_addr[m]), .wdata(r_wdata[m]), .wmask({64{1'b1}}),
        .rdata(r_rdata[m]));
    end
    for (genvar m = 0; m < NY; m++) begin : g_y
      sram_1rw #(.DEPTH(128), .WIDTH(128)) u_y (
        .clk, .ce(y_ce[m]), .we(y_we[m]), .addr(y_addr[m]), .wdata(y_wdata), .wmask({128{1'b1}}),
        .rdata(y_rdata[m]));
    end
    for (genvar m = 0; m < NW; m++) begin : g_w
      sram_1rw #(.DEPTH(128), .WIDTH(64)) u_wl (
        .clk, .ce(w_ce[m]), .we(w_we[m]), .addr(w_addr[m]), .wdata(w_wdata[63:0]), .wmask({64{1'b1}}),
        .rdata(w_rdata[m][63:0]));
      sram_1rw #(.DEPTH(128), .WIDTH(8)) u_wh (
        .clk, .ce(w_ce[m]), .we(w_we[m]), .addr(w_addr[m]), .wdata(w_wdata[71:64]), .wmask({8{1'b1}}),
        .rdata(w_rdata[m][71:64]));
    end
  endgenerate
endmodule
