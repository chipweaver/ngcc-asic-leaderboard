// polarlac_top: PolarLAC KEM accelerator (KeyGen / Enc / Dec, five parameter sets).
// Memories, port crossbar and host buffer port live here; the operation sequencing is in
// polarlac_seq; engines: xof_unit (SM3 pseudoXOF), pau (NTT/INTT/base multiplication), codec (compress / pack /
// tail), fft_screen (FFT spectral screening), polar_dec (polar decoder).
module polarlac_top
  import polarlac_pkg::*;
(
  input  logic        clk,
  input  logic        rst_n,
  // command
  input  logic        cmd_valid,
  output logic        cmd_ready,
  input  logic [1:0]  cmd_op,
  input  logic [2:0]  cmd_set,
  // status
  output logic        busy,
  output logic        done,
  output logic        res_valid,
  output logic        err,
  output logic        dec_fail,
  // random bytes
  input  logic        rnd_valid,
  output logic        rnd_ready,
  input  logic [63:0] rnd_data,
  // host buffer port
  input  logic        hb_en,
  input  logic        hb_we,
  input  logic [2:0]  hb_region,
  input  logic [8:0]  hb_addr,
  input  logic [63:0] hb_wdata,
  output logic [63:0] hb_rdata,
  output logic        hb_rvalid
);
  // ================================================================== sequencer <-> engines
  logic [511:0] z_r, ss_r, seed_r, m_r;
  logic [2:0]   sks0, sks1, set; logic [1:0] op_cur;
  logic [3:0][2:0] pa_slot;   // POLY slots o[2..5] of the current op (sequencer registers): home of polar A banks
  // XOF
  logic x_job_valid, x_job_ready, x_job_i, x_job_j, x_job_trans, x_job_seedsel, x_jdone, x_cand_flush, x_op_clear, x_idle;
  logic [2:0] x_job_type, x_job_slot; logic [3:0] x_job_tag, x_jdone_tag; logic [1:0] x_job_prio; logic [7:0] x_job_nonce;
  logic [511:0] x_ss_g, x_ss_h, x_pk_seed;
  // PAU
  logic p_cmd_valid, p_cmd_ready, p_ct_poly, p_x_from_a, p_e_en, p_dst_stream, p_done;
  logic [1:0] p_op; logic [2:0] p_src, p_dst, p_x0_sel, p_x1_sel, p_y0_slot, p_y1_slot, p_e_slot;
  logic p_os_valid, p_os_ready, p_os_last; logic [127:0] p_os_data;
  // CODEC
  logic c_cmd_valid, c_cmd_ready, c_k, c_wr_seed, c_cmp, c_cmp_clear, c_done, c_ovf, c_mismatch;
  logic [2:0] c_op, c_dst, c_cslot;
  logic c_ho_valid, c_ho_ready; logic [79:0] c_ho_data;
  // FFT
  logic f_start, f_start_ready, f_abort, f_cin_valid, f_cin_ready, f_res_valid, f_res_accept;
  logic [31:0] f_cin_data;
  // polar
  logic pd_start, pd_idle, pd_done; logic [511:0] pd_m;
  // events
  logic dbg_mdec_valid; logic [511:0] dbg_mdec;
  logic ev_fft_reject, ev_spec_rollback, ev_kg_overflow, ev_gena_extra, ev_gena_q4, ev_mid_reuse, ev_r1_fallback;

  // ================================================================== memory ports
  // POLY read ports: 0..2 PAU pr0..pr2, 3 copy, 4 host
  localparam int NPR = 5;
  localparam int NPW = 4;     // POLY write ports: 0 PAU pw, 1 CODEC pw, 2 copy, 3 host
  logic         pr_en   [NPR];  logic [2:0] pr_sel [NPR];  logic [6:0] pr_addr [NPR];  logic [127:0] pr_rdata [NPR];
  logic         pw_en   [NPW];  logic [2:0] pw_sel [NPW];  logic [6:0] pw_addr [NPW];
  logic [127:0] pw_wdata[NPW];  logic [127:0] pw_wmask [NPW];
  logic [1:0]   pr_hm [NPR];  logic [1:0] pw_hm [NPW];   // POLY half enables per port ({hi, lo})
  // polar decoder A banks (external, homed in POLY half-macros)
  logic [7:0] xa_en, xa_we; logic [7:0][6:0] xa_addr; logic [7:0][63:0] xa_wdata, xa_rdata;
  // A: 2 PAU read ports, 1 XOF write port
  logic ar_en [2]; logic [1:0] ar_sel [2]; logic [6:0] ar_addr [2]; logic [79:0] ar_rdata [2];
  logic aw_en; logic [1:0] aw_sel; logic [6:0] aw_addr; logic [79:0] aw_wdata;
  // CAND: read ports 0 PAU, 1 CODEC, 2 FFT feeder; XOF write port
  localparam int NCR = 3;
  logic cr_en [NCR]; logic [2:0] cr_sel [NCR]; logic [4:0] cr_addr [NCR]; logic [63:0] cr_rdata [NCR];
  logic cw_en; logic [2:0] cw_sel; logic [4:0] cw_addr; logic [63:0] cw_wdata;
  // PK: CODEC rw, XOF read (req/gnt)
  logic pkc_en, pkc_we; logic [8:0] pkc_addr; logic [63:0] pkc_wdata, pkc_wmask, pkc_rdata;
  logic pkx_req, pkx_gnt; logic [8:0] pkx_addr; logic [63:0] pkx_rdata;
  // CT: CODEC rw pair, PAU read pair, XOF read pair (req/gnt)
  logic ctc_en, ctc_we; logic [7:0] ctc_addr; logic [127:0] ctc_wdata, ctc_wmask, ctc_rdata;
  logic ctp_en; logic [7:0] ctp_addr; logic [127:0] ctp_rdata;
  logic ctx_req, ctx_gnt; logic [7:0] ctx_addr; logic [127:0] ctx_rdata;

  // ================================================================== host buffer port
  // Request registered at the sampling edge r (ignored while busy and on the accept edge); memory access in the next
  // cycle; hb_rvalid/hb_rdata are driven in the cycle after that (from the memory read data), i.e. a read in cycle c
  // returns in cycle c+2: the first edge sampling hb_rvalid=1 is r+2 (fixed latency).
  logic       hq_v, hq_we; logic [2:0] hq_reg; logic [8:0] hq_addr; logic [63:0] hq_wdata;
  logic       hr_v; logic [2:0] hr_reg; logic hr_half; logic [2:0] hr_zw;
  wire        accept = cmd_valid && cmd_ready;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      hq_v <= 1'b0; hr_v <= 1'b0;
    end else begin
      hq_v <= hb_en && !busy && !accept;
      hr_v <= hq_v && !hq_we;
    end
  end
  always_ff @(posedge clk) begin
    if (hb_en) begin hq_we <= hb_we; hq_reg <= hb_region; hq_addr <= hb_addr; hq_wdata <= hb_wdata; end
    hr_reg <= hq_reg; hr_half <= hq_addr[0]; hr_zw <= hq_addr[2:0];
  end
  wire hq_pk  = hq_v && hq_reg == 3'd0;
  wire hq_sks = hq_v && hq_reg == 3'd1;
  wire hq_ct  = hq_v && hq_reg == 3'd3;
  wire [7:0] hq_g = hq_addr[8:1];
  // host read data (selected from the memory read data in the cycle after the access; 0 when not valid)
  logic [63:0] pk_rd_raw;
  logic [63:0] ct_rd_raw [2];
  assign hb_rvalid = hr_v;
  always_comb begin
    hb_rdata = '0;
    if (hr_v) begin
      case (hr_reg)
        3'd0: hb_rdata = pk_rd_raw;
        3'd1: hb_rdata = hr_half ? pr_rdata[4][127:64] : pr_rdata[4][63:0];
        3'd2: hb_rdata = z_r[64*hr_zw +: 64];
        3'd3: hb_rdata = hr_half ? ct_rd_raw[1] : ct_rd_raw[0];
        3'd4: hb_rdata = ss_r[64*hr_zw +: 64];
        default: hb_rdata = '0;
      endcase
    end
  end

  // ================================================================== POLY slots and crossbar
  // Each POLY slot is two 128x64 half-macros (lo = bits [63:0], hi = [127:64]) with their own en/we/addr. PAU, CODEC
  // and copy ports are 128 bits wide (both halves, same address); the host port touches one 64-bit half.
  // During Dec decoding the slots o[2..5] are idle and hold the polar decoder's A group: A bank k (0..7) lives in half
  // (k & 1) of slot pa_slot[k >> 1] = o[2 + (k >> 1)]. The bank -> half mapping is register-driven (pa_slot are
  // sequencer registers latched at accept; pm_v / pm_j below are their registered per-slot decode).
  assign pr_en[4]   = hq_sks && !hq_we;
  assign pr_sel[4]  = hq_g[7] ? sks1 : sks0;
  assign pr_addr[4] = hq_g[6:0];
  assign pr_hm[4]   = hq_addr[0] ? 2'b10 : 2'b01;
  assign pw_en[3]   = hq_sks && hq_we;
  assign pw_sel[3]  = hq_g[7] ? sks1 : sks0;
  assign pw_addr[3] = hq_g[6:0];
  assign pw_wdata[3] = {hq_wdata, hq_wdata};
  assign pw_wmask[3] = hq_addr[0] ? {{64{1'b1}}, 64'd0} : {64'd0, {64{1'b1}}};
  assign pw_hm[3]   = hq_addr[0] ? 2'b10 : 2'b01;
  for (genvar p = 0; p < 4; p++) begin : g_prhm
    assign pr_hm[p] = 2'b11;
  end
  for (genvar p = 0; p < 3; p++) begin : g_pwhm
    assign pw_hm[p] = 2'b11;
  end

  // registered slot -> A-pair decode: pm_v[s] = slot s is one of o[2..5], pm_j[s] = its index j (banks 2j, 2j+1)
  logic [7:0] pm_v; logic [7:0][1:0] pm_j;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin pm_v <= '0; pm_j <= '0; end
    else begin
      for (int sl = 0; sl < 8; sl++) begin
        pm_v[sl] <= 1'b0; pm_j[sl] <= 2'd0;
        for (int j = 0; j < 4; j++)
          if (pa_slot[j] == sl[2:0]) begin pm_v[sl] <= 1'b1; pm_j[sl] <= j[1:0]; end
      end
    end
  end

  logic [1:0][63:0] poly_hrd [8];   // half-macro read data
  logic [127:0] poly_rd [8];
  logic [2:0]   pr_sel_d [NPR];
  always_ff @(posedge clk) for (int p = 0; p < NPR; p++) pr_sel_d[p] <= pr_sel[p];
  always_comb for (int p = 0; p < NPR; p++) pr_rdata[p] = poly_rd[pr_sel_d[p]];
  // polar A read data: 8:1 select of the half-macro read data by the (static during the op) slot registers
  for (genvar k = 0; k < 8; k++) begin : g_xa_rd
    assign xa_rdata[k] = poly_hrd[pa_slot[k >> 1]][k & 1];
  end

  for (genvar s = 0; s < 8; s++) begin : g_poly
    assign poly_rd[s] = {poly_hrd[s][1], poly_hrd[s][0]};
    for (genvar h = 0; h < 2; h++) begin : g_half
      logic en, we; logic [6:0] addr; logic [63:0] wdata, wmask;
      logic [2:0] pk;        // polar A bank homed in this half (valid with pa_en)
      logic       pa_en;
      assign pk    = {pm_j[s], h[0]};
      assign pa_en = pm_v[s] && xa_en[pk];
      // One-hot AND-OR port mux: every requester enters at the same depth. At most one requester
      // per half-macro and cycle is guaranteed by the schedule and checked by the conflict assertion below, so
      // the AND-OR form is equivalent to a priority form whenever the assertion holds.
      always_comb begin
        logic hit;
        en = pa_en; we = pa_en && xa_we[pk];
        addr  = {7{pa_en}} & xa_addr[pk];
        wdata = {64{pa_en}} & xa_wdata[pk];
        wmask = {64{pa_en}};
        for (int p = 0; p < NPR; p++) begin
          hit = pr_en[p] && pr_sel[p] == s && pr_hm[p][h];
          en = en | hit; addr = addr | ({7{hit}} & pr_addr[p]);
        end
        for (int p = 0; p < NPW; p++) begin
          hit = pw_en[p] && pw_sel[p] == s && pw_hm[p][h];
          en = en | hit; we = we | hit; addr = addr | ({7{hit}} & pw_addr[p]);
          wdata = wdata | ({64{hit}} & pw_wdata[p][64*h +: 64]);
          wmask = wmask | ({64{hit}} & pw_wmask[p][64*h +: 64]);
        end
      end
      sram_1rw #(.DEPTH(128), .WIDTH(64)) u_mem (
        .clk(clk), .en(en), .we(we), .addr(addr), .wdata(wdata), .wmask(wmask), .rdata(poly_hrd[s][h]));
`ifndef SYNTHESIS
      // port conflict check: at most one requester per half-macro and cycle
      logic [3:0] nreq;
      always_comb begin
        nreq = {3'd0, pa_en};
        for (int p = 0; p < NPR; p++) nreq = nreq + {3'd0, pr_en[p] && pr_sel[p] == s && pr_hm[p][h]};
        for (int p = 0; p < NPW; p++) nreq = nreq + {3'd0, pw_en[p] && pw_sel[p] == s && pw_hm[p][h]};
      end
      initial $display("POLY conflict assertion armed: %m.g_poly[%0d].g_half[%0d].u_mem", s, h);
      always @(posedge clk)
        if (rst_n && nreq > 4'd1)
          $error("POLY bank conflict: slot %0d half %0d: %0d requesters (pr_en %b%b%b%b%b pw_en %b%b%b%b polar %b)",
                 s, h, nreq, pr_en[4] && pr_sel[4] == s, pr_en[3] && pr_sel[3] == s, pr_en[2] && pr_sel[2] == s,
                 pr_en[1] && pr_sel[1] == s, pr_en[0] && pr_sel[0] == s, pw_en[3] && pw_sel[3] == s,
                 pw_en[2] && pw_sel[2] == s, pw_en[1] && pw_sel[1] == s, pw_en[0] && pw_sel[0] == s, pa_en);
`endif
    end
  end

  // ================================================================== A memories
  logic [79:0] a_rd [4];
  logic [1:0]  ar_sel_d [2];
  always_ff @(posedge clk) for (int p = 0; p < 2; p++) ar_sel_d[p] <= ar_sel[p];
  always_comb for (int p = 0; p < 2; p++) ar_rdata[p] = a_rd[ar_sel_d[p]];
  for (genvar s = 0; s < 4; s++) begin : g_a
    logic en, we; logic [6:0] addr;
    always_comb begin
      en = 1'b0; we = 1'b0; addr = '0;
      for (int p = 1; p >= 0; p--) if (ar_en[p] && ar_sel[p] == s) begin en = 1'b1; addr = ar_addr[p]; end
      if (aw_en && aw_sel == s) begin en = 1'b1; we = 1'b1; addr = aw_addr; end
    end
    // 80-bit word split into an 8-bit-per-coefficient low plane (128x64) and a 2-bit-per-coefficient high plane
    // (128x16): CACTI models widths as powers of two, so a single 80-bit macro would cost a 128-bit one.
    logic [63:0] lo_w, lo_r; logic [15:0] hi_w, hi_r;
    always_comb for (int j = 0; j < 8; j++) begin
      lo_w[8*j +: 8] = aw_wdata[10*j +: 8];
      hi_w[2*j +: 2] = aw_wdata[10*j + 8 +: 2];
    end
    always_comb for (int j = 0; j < 8; j++) a_rd[s][10*j +: 10] = {hi_r[2*j +: 2], lo_r[8*j +: 8]};
    sram_1rw #(.DEPTH(128), .WIDTH(64)) u_lo (
      .clk(clk), .en(en), .we(we), .addr(addr), .wdata(lo_w), .wmask('1), .rdata(lo_r));
    sram_1rw #(.DEPTH(128), .WIDTH(16)) u_hi (
      .clk(clk), .en(en), .we(we), .addr(addr), .wdata(hi_w), .wmask('1), .rdata(hi_r));
  end

  // ================================================================== CAND slots
  logic [63:0] cand_rd [8];
  logic [2:0]  cr_sel_d [NCR];
  always_ff @(posedge clk) for (int p = 0; p < NCR; p++) cr_sel_d[p] <= cr_sel[p];
  always_comb for (int p = 0; p < NCR; p++) cr_rdata[p] = cand_rd[cr_sel_d[p]];
  for (genvar s = 0; s < 8; s++) begin : g_cand
    logic en, we; logic [4:0] addr;
    always_comb begin
      en = 1'b0; we = 1'b0; addr = '0;
      for (int p = NCR-1; p >= 0; p--) if (cr_en[p] && cr_sel[p] == s) begin en = 1'b1; addr = cr_addr[p]; end
      if (cw_en && cw_sel == s) begin en = 1'b1; we = 1'b1; addr = cw_addr; end
    end
    sram_1rw #(.DEPTH(32), .WIDTH(64)) u_mem (
      .clk(clk), .en(en), .we(we), .addr(addr), .wdata(cw_wdata), .wmask('1), .rdata(cand_rd[s]));
  end

  // ================================================================== PK memory
  logic        pk_en, pk_we; logic [8:0] pk_addr; logic [63:0] pk_wdata, pk_wmask;
  assign pkx_gnt = pkx_req && !pkc_en && !hq_pk;
  always_comb begin
    pk_en = 1'b0; pk_we = 1'b0; pk_addr = '0; pk_wdata = '0; pk_wmask = '1;
    if (hq_pk)       begin pk_en = 1'b1; pk_we = hq_we; pk_addr = hq_addr; pk_wdata = hq_wdata; end
    else if (pkc_en) begin pk_en = 1'b1; pk_we = pkc_we; pk_addr = pkc_addr; pk_wdata = pkc_wdata; pk_wmask = pkc_wmask; end
    else if (pkx_gnt) begin pk_en = 1'b1; pk_addr = pkx_addr; end
  end
  // PK: 320 words needed (2522 B max) -> 256x64 + 64x64 macros
  logic [63:0] pk_rd0, pk_rd1; logic pk_hi_d;
  sram_1rw #(.DEPTH(256), .WIDTH(64)) u_pk0 (
    .clk(clk), .en(pk_en && !pk_addr[8]), .we(pk_we), .addr(pk_addr[7:0]), .wdata(pk_wdata), .wmask(pk_wmask),
    .rdata(pk_rd0));
  sram_1rw #(.DEPTH(64), .WIDTH(64)) u_pk1 (
    .clk(clk), .en(pk_en && pk_addr[8] && pk_addr[7:6] == 2'b00), .we(pk_we), .addr(pk_addr[5:0]), .wdata(pk_wdata),
    .wmask(pk_wmask), .rdata(pk_rd1));
  always_ff @(posedge clk) if (pk_en && !pk_we) pk_hi_d <= pk_addr[8];
  assign pk_rd_raw = pk_hi_d ? pk_rd1 : pk_rd0;
  // Light Dec: the reference poly_decompress has no selector-capacity check and, for b poly 1, reads selector
  // bytes past the end of pk; inside kem_dec that pk lies in sk = SKS || PK || Z, so those bytes are z.
  // Overlay z onto CODEC reads of pk bytes 530..545 (words 66..68) in Light Dec.
  logic [8:0] pkc_addr_d;
  always_ff @(posedge clk) if (pkc_en && !pkc_we) pkc_addr_d <= pkc_addr;
  always_comb begin
    pkc_rdata = pk_rd_raw;
    if (set == 3'd0 && op_cur == OP_DEC) begin
      case (pkc_addr_d)
        9'd66: pkc_rdata[63:16] = z_r[47:0];
        9'd67: pkc_rdata        = z_r[111:48];
        9'd68: pkc_rdata[15:0]  = z_r[127:112];
        default: ;
      endcase
    end
  end
  assign pkx_rdata = pk_rd_raw;

  // ================================================================== CT memory (2 banks, pair addressing)
  logic ct_en [2], ct_we [2]; logic [7:0] ct_addr [2]; logic [63:0] ct_wdata [2], ct_wmask [2];
  assign ctx_gnt = ctx_req && !ctc_en && !ctp_en && !hq_ct;
  always_comb begin
    for (int b = 0; b < 2; b++) begin
      ct_en[b] = 1'b0; ct_we[b] = 1'b0; ct_addr[b] = '0; ct_wdata[b] = '0; ct_wmask[b] = '1;
      if (hq_ct) begin
        ct_en[b] = (hq_addr[0] == b[0]); ct_we[b] = hq_we; ct_addr[b] = hq_addr[8:1]; ct_wdata[b] = hq_wdata;
      end else if (ctc_en) begin
        ct_en[b] = 1'b1; ct_we[b] = ctc_we; ct_addr[b] = ctc_addr;
        ct_wdata[b] = ctc_wdata[64*b +: 64]; ct_wmask[b] = ctc_wmask[64*b +: 64];
        if (ctc_we && ctc_wmask[64*b +: 64] == 64'd0) ct_en[b] = 1'b0;
      end else if (ctp_en) begin
        ct_en[b] = 1'b1; ct_addr[b] = ctp_addr;
      end else if (ctx_gnt) begin
        ct_en[b] = 1'b1; ct_addr[b] = ctx_addr;
      end
    end
  end
  for (genvar b = 0; b < 2; b++) begin : g_ct
    sram_1rw #(.DEPTH(256), .WIDTH(64)) u_mem (
      .clk(clk), .en(ct_en[b]), .we(ct_we[b]), .addr(ct_addr[b]), .wdata(ct_wdata[b]), .wmask(ct_wmask[b]),
      .rdata(ct_rd_raw[b]));
  end
  assign ctc_rdata = {ct_rd_raw[1], ct_rd_raw[0]};
  assign ctp_rdata = {ct_rd_raw[1], ct_rd_raw[0]};
  assign ctx_rdata = {ct_rd_raw[1], ct_rd_raw[0]};

  // ================================================================== sequencer
  polarlac_seq u_seq (
    .clk, .rst_n,
    .cmd_valid, .cmd_op, .cmd_set, .cmd_ready, .busy, .done, .res_valid, .err, .dec_fail,
    .rnd_valid, .rnd_data, .rnd_ready,
    .hz_we(hq_v && hq_we && hq_reg == 3'd2), .hz_addr(hq_addr[2:0]), .hz_wdata(hq_wdata),
    .z_r, .ss_r, .sks_slot0(sks0), .sks_slot1(sks1), .pa_slot, .op_set(set), .op_cur(op_cur),
    .x_job_valid, .x_job_ready, .x_job_type, .x_job_tag, .x_job_prio, .x_job_i, .x_job_j, .x_job_trans,
    .x_job_nonce, .x_job_slot, .x_job_seedsel, .seed_r, .m_r, .x_jdone, .x_jdone_tag, .x_cand_flush, .x_op_clear,
    .x_idle, .x_ss_g, .x_ss_h,
    .p_cmd_valid, .p_cmd_ready, .p_op, .p_src, .p_dst, .p_ct_poly, .p_x_from_a, .p_x0_sel, .p_x1_sel,
    .p_y0_slot, .p_y1_slot, .p_e_en, .p_e_slot, .p_dst_stream, .p_done,
    .c_cmd_valid, .c_cmd_ready, .c_op, .c_k, .c_wr_seed, .c_dst, .c_cslot, .c_cmp, .c_cmp_clear, .c_done, .c_ovf,
    .c_mismatch,
    .f_start, .f_start_ready, .f_abort, .f_cin_valid, .f_cin_ready, .f_cin_data, .f_res_valid, .f_res_accept,
    .fr_en(cr_en[2]), .fr_sel(cr_sel[2]), .fr_addr(cr_addr[2]), .fr_rdata(cr_rdata[2]),
    .pd_start, .pd_idle, .pd_done, .pd_m,
    .cpr_en(pr_en[3]), .cpr_sel(pr_sel[3]), .cpr_addr(pr_addr[3]), .cpr_rdata(pr_rdata[3]),
    .cpw_en(pw_en[2]), .cpw_sel(pw_sel[2]), .cpw_addr(pw_addr[2]), .cpw_wdata(pw_wdata[2]),
    .dbg_mdec_valid, .dbg_mdec, .ev_fft_reject, .ev_spec_rollback, .ev_kg_overflow
  );
  assign pw_wmask[2] = '1;

  // ================================================================== engines
  xof_unit #(.NCORE(4)) u_xof (
    .clk, .rst_n, .set,
    .job_valid(x_job_valid), .job_ready(x_job_ready), .job_type(x_job_type), .job_tag(x_job_tag),
    .job_prio(x_job_prio), .job_i(x_job_i), .job_j(x_job_j), .job_trans(x_job_trans), .job_nonce(x_job_nonce),
    .job_slot(x_job_slot), .job_seedsel(x_job_seedsel),
    .seed_r, .m_r, .z_r,
    .jdone(x_jdone), .jdone_tag(x_jdone_tag), .cand_flush(x_cand_flush), .op_clear(x_op_clear), .idle(x_idle),
    .pk_seed_o(x_pk_seed), .ss_g_o(x_ss_g), .ss_h_o(x_ss_h),
    .pkr_req(pkx_req), .pkr_addr(pkx_addr), .pkr_gnt(pkx_gnt), .pkr_rdata(pkx_rdata),
    .ctr_req(ctx_req), .ctr_addr(ctx_addr), .ctr_gnt(ctx_gnt), .ctr_rdata(ctx_rdata),
    .aw_en, .aw_sel, .aw_addr, .aw_wdata,
    .cw_en, .cw_sel, .cw_addr, .cw_wdata,
    .ev_gena_extra, .ev_gena_q4, .ev_mid_reuse
  );

  pau u_pau (
    .clk, .rst_n,
    .cmd_valid(p_cmd_valid), .cmd_ready(p_cmd_ready), .cmd_op(p_op), .cmd_set(set), .cmd_src(p_src),
    .cmd_dst(p_dst), .cmd_ct_poly(p_ct_poly), .cmd_x_from_a(p_x_from_a), .cmd_x0_sel(p_x0_sel),
    .cmd_x1_sel(p_x1_sel), .cmd_y0_slot(p_y0_slot), .cmd_y1_slot(p_y1_slot), .cmd_e_en(p_e_en),
    .cmd_e_slot(p_e_slot), .cmd_dst_stream(p_dst_stream), .done(p_done),
    .os_valid(p_os_valid), .os_ready(p_os_ready), .os_data(p_os_data), .os_last(p_os_last),
    .pr0_en(pr_en[0]), .pr0_sel(pr_sel[0]), .pr0_addr(pr_addr[0]), .pr0_rdata(pr_rdata[0]),
    .pr1_en(pr_en[1]), .pr1_sel(pr_sel[1]), .pr1_addr(pr_addr[1]), .pr1_rdata(pr_rdata[1]),
    .pr2_en(pr_en[2]), .pr2_sel(pr_sel[2]), .pr2_addr(pr_addr[2]), .pr2_rdata(pr_rdata[2]),
    .pw_en(pw_en[0]), .pw_sel(pw_sel[0]), .pw_addr(pw_addr[0]), .pw_wdata(pw_wdata[0]),
    .ar0_en(ar_en[0]), .ar0_sel(ar_sel[0]), .ar0_addr(ar_addr[0]), .ar0_rdata(ar_rdata[0]),
    .ar1_en(ar_en[1]), .ar1_sel(ar_sel[1]), .ar1_addr(ar_addr[1]), .ar1_rdata(ar_rdata[1]),
    .cr_en(cr_en[0]), .cr_sel(cr_sel[0]), .cr_addr(cr_addr[0]), .cr_rdata(cr_rdata[0]),
    .ctr_en(ctp_en), .ctr_addr(ctp_addr), .ctr_rdata(ctp_rdata)
  );
  assign pw_wmask[0] = '1;

  codec u_codec (
    .clk, .rst_n,
    .cmd_valid(c_cmd_valid), .cmd_ready(c_cmd_ready), .cmd_op(c_op), .cmd_set(set), .cmd_k(c_k),
    .cmd_wr_seed(c_wr_seed), .cmd_dst(c_dst), .cmd_cslot(c_cslot), .cmd_cmp(c_cmp), .cmp_clear(c_cmp_clear),
    .done(c_done), .ovf(c_ovf), .mismatch(c_mismatch),
    .pk_seed_i(x_pk_seed), .m_i(m_r),
    .is_valid(p_os_valid), .is_ready(p_os_ready), .is_data(p_os_data),
    .ho_valid(c_ho_valid), .ho_ready(c_ho_ready), .ho_data(c_ho_data),
    .pk_en(pkc_en), .pk_we(pkc_we), .pk_addr(pkc_addr), .pk_wdata(pkc_wdata), .pk_wmask(pkc_wmask),
    .pk_rdata(pkc_rdata),
    .ct_en(ctc_en), .ct_we(ctc_we), .ct_addr(ctc_addr), .ct_wdata(ctc_wdata), .ct_wmask(ctc_wmask),
    .ct_rdata(ctc_rdata),
    .pw_en(pw_en[1]), .pw_sel(pw_sel[1]), .pw_addr(pw_addr[1]), .pw_wdata(pw_wdata[1]),
    .cr_en(cr_en[1]), .cr_sel(cr_sel[1]), .cr_addr(cr_addr[1]), .cr_rdata(cr_rdata[1]),
    .ev_kg_overflow()
  );
  assign pw_wmask[1] = '1;

  // ================================================================== shared FFT / polar working banks
  // fft_screen (candidate screening) and polar_dec (Dec decoding, before any re-encryption candidate) never run
  // at the same time; their 8 x (64x64) working banks are shared.
  logic [7:0] fm_en, fm_we, pm_en, pm_we; logic [7:0][5:0] fm_addr, pm_addr;
  logic [7:0][63:0] fm_wdata, pm_wdata, pm_wmask, sh_rdata;
  for (genvar b = 0; b < 8; b++) begin : g_shbank
    wire use_p = pm_en[b];
    sram_1rw #(.DEPTH(64), .WIDTH(64)) u_mem (
      .clk(clk), .en(pm_en[b] | fm_en[b]), .we(use_p ? pm_we[b] : fm_we[b]),
      .addr(use_p ? pm_addr[b] : fm_addr[b]), .wdata(use_p ? pm_wdata[b] : fm_wdata[b]),
      .wmask(use_p ? pm_wmask[b] : {64{1'b1}}), .rdata(sh_rdata[b]));
`ifndef SYNTHESIS
    always @(posedge clk) if (rst_n && pm_en[b] && fm_en[b]) $error("shared FFT/polar bank %0d conflict", b);
`endif
  end

  fft_screen #(.EXT_MEM(1'b1)) u_fft (
    .clk, .rst_n, .xm_en(fm_en), .xm_we(fm_we), .xm_addr(fm_addr), .xm_wdata(fm_wdata), .xm_rdata(sh_rdata), .start(f_start), .set, .start_ready(f_start_ready), .abort(f_abort),
    .cin_valid(f_cin_valid), .cin_ready(f_cin_ready), .cin_data(f_cin_data),
    .res_valid(f_res_valid), .res_accept(f_res_accept)
  );

  polar_dec #(.EXT_MEM(1'b1), .EXT_A(1'b1)) u_pdec (
    .clk, .rst_n, .xb_en(pm_en), .xb_we(pm_we), .xb_addr(pm_addr), .xb_wdata(pm_wdata), .xb_wmask(pm_wmask),
    .xb_rdata(sh_rdata), .xa_en, .xa_we, .xa_addr, .xa_wdata, .xa_rdata, .start(pd_start), .set, .idle(pd_idle),
    .hin_valid(c_ho_valid), .hin_ready(c_ho_ready), .hin_data(c_ho_data),
    .done(pd_done), .m_out(pd_m), .ev_r1_fallback(ev_r1_fallback)
  );
endmodule
