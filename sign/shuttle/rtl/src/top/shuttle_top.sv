// shuttle_top: SHUTTLE-128/256/512 KeyGen / Sign / Verify accelerator top level.
// Glue: command/status controller (dependency-triggered task launches per op), object memories,
// astore/ystore row stores, the PE microcode sequencer and its stream source/sink, hash job
// sequencer, farm lane dispatcher, IRS glue, HashCh/rANS feeders, field packer and word copier.
module shuttle_top
  import shuttle_pkg::*;
  import top_pkg::*;
  import pe_ucode_pkg::*;
#(
  parameter int NUNI = 2,           // uni_sampler instances (2 ExpandA lanes each)
  parameter int NCORE = 20,         // xof_farm SM3 cores
  parameter int SIGN_ASLOTS = 3,
  parameter logic [7:0] PRIO_SIGN = 8'hF0   // Sign: high-class farm contexts besides the oldest gauss lane
) (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        cmd_valid,
  output logic        cmd_ready,
  input  logic [1:0]  cmd_op,
  input  logic [1:0]  cmd_lvl,
  input  logic [13:0] cmd_mlen,
  output logic        busy,
  output logic        done,
  output logic [2:0]  status,
  input  logic        host_en,
  input  logic        host_we,
  input  logic        host_sel,
  input  logic [9:0]  host_addr,
  input  logic [63:0] host_wdata,
  output logic [63:0] host_rdata,
  input  logic        rng_valid,
  output logic        rng_ready,
  input  logic [63:0] rng_data,
  input  logic        msg_valid,
  output logic        msg_ready,
  input  logic [63:0] msg_data
);
  logic rstn;
  logic cnt_clr_ys, cnt_clr_as;     // attempt / op start: clear slot progress
  rst_sync u_rst (.clk, .rst_n_in(rst_n), .rst_n_out(rstn));

  function automatic logic [8:0] sbase(input logic [3:0] s, input logic [1:0] l);
    case (l)
      2'd0:    return {1'b0, s, 4'd0};
      2'd1:    return {s, 5'd0};
      default: return {s[2:0], 6'd0};
    endcase
  endfunction

  localparam logic [2:0] J_ES = 3'd0, J_HPKK = 3'd1, J_HMS = 3'd2, J_ESS = 3'd3, J_HCH = 3'd4,
                         J_HPKV = 3'd5, J_HMV = 3'd6;

  // ====================================================================== command latch
  typedef enum logic [1:0] {T_IDLE, T_RUN, T_DRAIN, T_DONE} tst_t;
  tst_t        tst;
  logic [1:0]  op, lvl;
  logic [13:0] mlen;
  logic        mbig;                 // mlen > 8192
  logic        first;                // first RUN cycle
  logic [2:0]  st_code;
  logic        busy_r, done_r;

  assign cmd_ready = !busy_r && rstn;   // not ready while the synchronized reset is asserted
  assign busy      = busy_r;
  assign done      = done_r;
  assign status    = st_code;

  // ====================================================================== interconnect decls
  // objmem
  localparam int NO = 6;
  logic [NO-1:0]        m0_req, m0_we, m0_gnt, m0_rvalid, m1_req, m1_we, m1_gnt, m1_rvalid;
  logic [NO-1:0][9:0]   m0_addr, m1_addr;
  logic [NO-1:0][63:0]  m0_wdata, m1_wdata;
  logic [NO-1:0][7:0]   m0_wmask, m1_wmask;
  logic [63:0]          m0_rdata, m1_rdata;
  // astore / ystore
  localparam int NA = 2 + NUNI;
  localparam int NY = 8;
  logic [NA-1:0]         as_req, as_we, as_gnt, as_rvalid;
  logic [NA-1:0][8:0]    as_addr;
  logic [NA-1:0][255:0]  as_wdata;
  logic [NA-1:0][15:0]   as_wmask;
  logic [255:0]          as_rdata;
  logic [NY-1:0]         ys_req, ys_we, ys_gnt, ys_rvalid;
  logic [NY-1:0][8:0]    ys_addr;
  logic [NY-1:0][255:0]  ys_wdata;
  logic [NY-1:0][15:0]   ys_wmask;
  logic [255:0]          ys_rdata;
  logic                  pe_ast_ren;
  logic [8:0]            pe_ast_raddr;

  // ====================================================================== memories
  objmem #(.NC(NO)) u_obj (
    .clk, .rst_n(rstn), .idle(!busy_r),
    .host_en, .host_we, .host_sel, .host_addr, .host_wdata, .host_rdata,
    .m0_req, .m0_we, .m0_addr, .m0_wdata, .m0_wmask, .m0_gnt, .m0_rvalid, .m0_rdata,
    .m1_req, .m1_we, .m1_addr, .m1_wdata, .m1_wmask, .m1_gnt, .m1_rvalid, .m1_rdata);

  rowstore #(.NC(NA)) u_ast (
    .clk, .rst_n(rstn), .pr_ren(pe_ast_ren), .pr_raddr(pe_ast_raddr),
    .req(as_req), .we(as_we), .addr(as_addr), .wdata(as_wdata), .wmask(as_wmask),
    .gnt(as_gnt), .rvalid(as_rvalid), .rdata(as_rdata));

  rowstore #(.NC(NY)) u_ys (
    .clk, .rst_n(rstn), .pr_ren(1'b0), .pr_raddr(9'd0),
    .req(ys_req), .we(ys_we), .addr(ys_addr), .wdata(ys_wdata), .wmask(ys_wmask),
    .gnt(ys_gnt), .rvalid(ys_rvalid), .rdata(ys_rdata));

  // ====================================================================== farm + samplers
  logic        seed_we, h_seed_we, c_seed_we;
  logic [1:0]  seed_slot, h_seed_slot, c_seed_slot;
  logic [3:0]  seed_word, h_seed_word, c_seed_word;
  logic [63:0] seed_wdata, h_seed_wdata, c_wdata;
  logic        ctx_start, ctx_has_lane, ctx_multi;
  logic [2:0]  ctx_id;
  logic [7:0]  ctx_tag, ctx_seed_len, ctx_prio_hi, ctx_busy, credit_inc, ctx_stop;
  logic [1:0]  ctx_seed_slot;
  logic [3:0]  ctx_lane;
  logic [11:0] ctx_gen_bytes;
  logic        blk_valid, blk_gen_last;
  logic [2:0]  blk_ctx;
  logic [255:0] blk_data;
  logic [5:0]  blk_nbytes;
  logic [15:0] blk_seq;

  // farm priority: Sign favours SampleY (gauss 0..3), SampleC and IRS over ExpandA
  // Sign: the gauss context holding the oldest SampleY lane is promoted to the high class
  // (lowest id wins inside a class), so y polys complete in flat order for the PE program.
  logic [7:0] farm_prio;
  assign seed_we    = h_seed_we | c_seed_we;
  assign seed_slot  = h_seed_we ? h_seed_slot : c_seed_slot;
  assign seed_word  = h_seed_we ? h_seed_word : c_seed_word;
  assign seed_wdata = h_seed_we ? h_seed_wdata : c_wdata;

  xof_farm #(.NCORE(NCORE)) u_farm (
    .clk, .rst_n(rstn), .lvl,
    .seed_we, .seed_slot, .seed_word, .seed_wdata,
    .ctx_start, .ctx_id, .ctx_tag, .ctx_seed_slot, .ctx_seed_len, .ctx_has_lane, .ctx_lane,
    .ctx_gen_bytes, .ctx_multi, .ctx_prio_hi(farm_prio), .ctx_stop, .credit_inc, .ctx_busy,
    .blk_valid, .blk_ctx, .blk_data, .blk_nbytes, .blk_gen_last, .blk_seq);

  // farm sequencer
  logic                 fs_stop, a_go, a_done, g_go, g_mode, g_done, c_go, u_go, fs_idle;
  logic [2*NUNI-1:0]    a_slots, uni_start_v, uni_done_v, uni_busy_v;
  logic [3:0]           uni_lane, gs_start, gs_lane, gs_done, gs_busy;
  logic                 gs_mode, ch_start, uv_start;
  farm_seq #(.NUNI(NUNI)) u_fseq (
    .clk, .rst_n(rstn), .lvl, .stop(fs_stop),
    .a_go, .a_slots, .a_done, .g_go, .g_mode, .g_done, .c_go, .u_go, .idle(fs_idle),
    .ctx_start, .ctx_id, .ctx_tag, .ctx_seed_slot, .ctx_seed_len, .ctx_has_lane, .ctx_lane,
    .ctx_gen_bytes, .ctx_multi, .ctx_prio_hi, .ctx_busy,
    .uni_start(uni_start_v), .uni_lane, .uni_done(uni_done_v),
    .gs_start, .gs_lane, .gs_mode, .gs_done, .ch_start, .uv_start);

  logic [3:0] g_on;
  logic [3:0][3:0] g_ln;
  logic [3:0] g_old;
  always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) begin g_on <= '0; g_ln <= '0; end
    else for (int c = 0; c < 4; c++) begin
      if (gs_start[c]) begin g_on[c] <= 1'b1; g_ln[c] <= gs_lane; end
      else if (gs_done[c]) g_on[c] <= 1'b0;
    end
  end
  always_comb begin
    logic [4:0] best;
    g_old = '0; best = 5'd16;
    for (int c = 0; c < 4; c++)
      if (g_on[c] && {1'b0, g_ln[c]} < best) begin best = {1'b0, g_ln[c]}; g_old = 4'd1 << c; end
  end
  assign farm_prio = (op == OPC_SIGN) ? (PRIO_SIGN | {4'd0, g_old}) : ctx_prio_hi;

  logic [NUNI-1:0][7:0] uni_cr, uni_st;
  logic [7:0]  gs_cr, gs_st, ch_cr, ch_st;
  logic        uv_cr, uv_st;
  always_comb begin
    credit_inc = gs_cr | ch_cr | {uv_cr, 7'd0};
    ctx_stop   = gs_st | ch_st | {uv_st, 7'd0};
    for (int u = 0; u < NUNI; u++) begin
      credit_inc = credit_inc | uni_cr[u];
      ctx_stop   = ctx_stop | uni_st[u];
    end
  end

  // uni samplers: instance u on contexts {4,5}, {0,1}, {2,3}; astore clients 2+u
  logic [15:0] ast_inc;        // per astore slot: row written this cycle
  logic [NUNI-1:0][8:0] uni_row;
  for (genvar u = 0; u < NUNI; u++) begin : g_uni
    logic        wv;
    logic [255:0] wd;
    uni_sampler #(.CTX0((u == 0) ? 4 : (u == 1) ? 0 : 2)) u_uni (
      .clk, .rst_n(rstn), .lvl,
      .start(uni_start_v[2*u +: 2]), .start_lane(uni_lane),
      .busy(uni_busy_v[2*u +: 2]), .done(uni_done_v[2*u +: 2]),
      .blk_valid, .blk_ctx, .blk_data, .blk_nbytes, .blk_gen_last, .blk_seq,
      .credit_inc(uni_cr[u]), .ctx_stop(uni_st[u]),
      .ast_wvalid(wv), .ast_wrow(uni_row[u]), .ast_wdata(wd), .ast_wready(as_gnt[2+u]));
    assign as_req[2+u]   = wv;
    assign as_we[2+u]    = 1'b1;
    assign as_addr[2+u]  = uni_row[u];
    assign as_wdata[2+u] = wd;
    assign as_wmask[2+u] = 16'hFFFF;
  end

  // gauss sampler -> ystore coefficient writer (client 0)
  logic        gy_valid, gy_vec;
  logic [1:0]  gy_ctx;
  logic [12:0] gy_flat;
  logic [2:0]  gy_poly;
  logic [9:0]  gy_coeff;
  logic signed [15:0] gy_val;
  gauss_sampler u_gauss (
    .clk, .rst_n(rstn), .lvl, .start(gs_start), .start_lane(gs_lane), .start_mode(gs_mode),
    .busy(gs_busy), .done(gs_done),
    .blk_valid, .blk_ctx, .blk_data, .blk_nbytes, .blk_gen_last, .blk_seq,
    .credit_inc(gs_cr), .ctx_stop(gs_st),
    .ys_valid(gy_valid), .ys_ready(ys_gnt[0]), .ys_ctx(gy_ctx), .ys_vec(gy_vec),
    .ys_flat(gy_flat), .ys_poly(gy_poly), .ys_coeff(gy_coeff), .ys_val(gy_val));
  logic [3:0] gy_slot;
  assign gy_slot     = gy_vec ? 4'(ELL) + {1'b0, gy_poly} : {1'b0, gy_poly};
  assign ys_req[0]   = gy_valid;
  assign ys_we[0]    = 1'b1;
  assign ys_addr[0]  = sbase(gy_slot, lvl) + 9'(gy_coeff >> 4);
  assign ys_wdata[0] = {16{gy_val}};
  assign ys_wmask[0] = 16'd1 << gy_coeff[3:0];

  // SampleY watermark: flat y coefficients [0, ywm) are written. Lanes are dispatched in order and
  // each context writes its lane [l*w, (l+1)*w) in ascending order, so
  // ywm = min(next index of every active context, start of the next undispatched lane).
  // Two register stages on one consistent snapshot (pairwise minima, then the final minimum); a
  // late watermark only delays its users.
  logic [3:0][12:0] g_nx;      // next flat index per gauss context
  logic [12:0]      g_nb;      // start of the next undispatched lane
  logic [12:0]      g_w;       // lane width (112 / 192 / 384)
  logic [12:0]      wm_a, wm_b, wm_n;
  logic [12:0]      ywm;
  always_ff @(posedge clk) begin
    if (first) g_w <= (lvl == 2'd0) ? 13'd112 : (lvl == 2'd1) ? 13'd192 : 13'd384;
  end
  always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) begin
      g_nx <= '0; g_nb <= '0; wm_a <= '0; wm_b <= '0; wm_n <= '0; ywm <= '0;
    end else begin
      logic [12:0] x0, x1, x2, x3;
      if (cnt_clr_ys) g_nb <= '0;
      else if (gs_start != 4'd0) g_nb <= g_nb + g_w;
      for (int c = 0; c < 4; c++) begin
        if (gs_start[c]) g_nx[c] <= g_nb;
        else if (gy_valid && ys_gnt[0] && gy_ctx == 2'(c)) g_nx[c] <= gy_flat + 13'd1;
      end
      x0 = g_on[0] ? g_nx[0] : 13'h1FFF;
      x1 = g_on[1] ? g_nx[1] : 13'h1FFF;
      x2 = g_on[2] ? g_nx[2] : 13'h1FFF;
      x3 = g_on[3] ? g_nx[3] : 13'h1FFF;
      wm_a <= cnt_clr_ys ? 13'd0 : ((x0 < x1) ? x0 : x1);
      wm_b <= cnt_clr_ys ? 13'd0 : ((x2 < x3) ? x2 : x3);
      wm_n <= cnt_clr_ys ? 13'd0 : g_nb;
      begin
        logic [12:0] m;
        m = (wm_a < wm_b) ? wm_a : wm_b;
        ywm <= cnt_clr_ys ? 13'd0 : ((m < wm_n) ? m : wm_n);
      end
    end
  end

  // challenge sampler
  logic          ch_busy, ch_done, bm_valid, pos_valid, pos_last, pos_ready, irs_pos_ready;
  logic [1023:0] cbits;
  logic [6:0]    pos_k;
  logic [9:0]    pos_j;
  chal_sampler u_chal (
    .clk, .rst_n(rstn), .lvl, .start(ch_start), .busy(ch_busy), .done(ch_done),
    .blk_valid, .blk_ctx, .blk_data, .blk_nbytes, .blk_gen_last, .blk_seq,
    .credit_inc(ch_cr), .ctx_stop(ch_st),
    .c_bitmap(cbits), .bitmap_valid(bm_valid),
    .pos_valid, .pos_k, .pos_j, .pos_last, .pos_ready);
  assign pos_ready = (op == OPC_SIGN) ? irs_pos_ready : 1'b1;

  // ====================================================================== PE
  logic        pe_cmd_valid, pe_cmd_ready, pe_a_ast, pe_acc, pe_neg, pe_rev, pe_done;
  logic [3:0]  pe_op;
  logic [1:0]  pe_nsel, pe_pa, pe_pb;
  logic [4:0]  pe_bufa, pe_bufb, pe_bufd;
  logic [8:0]  pe_ast_base;
  logic [9:0]  pe_idx;
  logic        pe_in_valid, pe_in_ready, pe_out_valid, pe_out_ready, pe_out_last, pe_rd_valid;
  logic [383:0] pe_in_data;
  logic [255:0] pe_out_data;
  logic [15:0] pe_rd_data;
  poly_engine u_pe (
    .clk, .rst_n(rstn),
    .cmd_valid(pe_cmd_valid), .cmd_ready(pe_cmd_ready), .cmd_op(pe_op), .cmd_nsel(pe_nsel),
    .cmd_pa(pe_pa), .cmd_pb(pe_pb), .cmd_bufa(pe_bufa), .cmd_bufb(pe_bufb), .cmd_bufd(pe_bufd),
    .cmd_a_ast(pe_a_ast), .cmd_acc(pe_acc), .cmd_neg(pe_neg), .cmd_rev(pe_rev),
    .cmd_ast_base(pe_ast_base), .cmd_idx(pe_idx), .done(pe_done),
    .in_valid(pe_in_valid), .in_ready(pe_in_ready), .in_data(pe_in_data),
    .out_valid(pe_out_valid), .out_ready(pe_out_ready), .out_data(pe_out_data),
    .out_last(pe_out_last), .rd_valid(pe_rd_valid), .rd_data(pe_rd_data),
    .ast_ren(pe_ast_ren), .ast_raddr(pe_ast_raddr), .ast_rdata(as_rdata));

  // PE sequencer
  logic        ps_start, ps_redirect, ps_halt, ps_running, ps_idle, sig_valdone, sig_gstream;
  logic [9:0]  ps_entry, ps_entry_b;
  logic [15:0] ev_ast, ev_ys, bh_done;
  logic        crdy, fdone, gdone;
  logic        tread_go, tread_busy, irs_cmd_valid, irs_cmd_ready;
  logic [4:0]  tread_b1, tread_b2, irs_cmd_buf;
  logic [1:0]  irs_cmd_pc;
  logic [9:0]  irs_cmd_idx;
  logic        ld_go, ld_busy, sk_go, sk_busy;
  logic [2:0]  ld_src, sk_snk;
  logic [3:0]  ld_sarg, sk_sarg;
  pe_seq u_pseq (
    .clk, .rst_n(rstn), .lvl,
    .start(ps_start), .entry_a(ps_entry), .entry_b(ps_entry_b), .redirect(ps_redirect),
    .halt(ps_halt), .running(ps_running), .idle(ps_idle),
    .ev_ast, .ev_ys, .ev_bh(bh_done), .ev_crdy(crdy), .ev_fdone(fdone), .ev_gdone(gdone),
    .sig_valdone, .sig_gstream,
    .cmd_valid(pe_cmd_valid), .cmd_ready(pe_cmd_ready), .cmd_op(pe_op), .cmd_nsel(pe_nsel),
    .cmd_pa(pe_pa), .cmd_pb(pe_pb), .cmd_bufa(pe_bufa), .cmd_bufb(pe_bufb), .cmd_bufd(pe_bufd),
    .cmd_a_ast(pe_a_ast), .cmd_acc(pe_acc), .cmd_neg(pe_neg), .cmd_rev(pe_rev),
    .cmd_ast_base(pe_ast_base), .cmd_idx(pe_idx),
    .tread_go, .tread_b1, .tread_b2, .tread_busy,
    .irs_cmd_valid, .irs_cmd_buf, .irs_cmd_pc, .irs_cmd_idx, .irs_cmd_ready,
    .ld_go, .ld_src, .ld_sarg, .ld_busy, .sk_go, .sk_snk, .sk_sarg, .sk_busy);

  // LOAD source
  logic        clr_bad, sk_bad, pk_bad, cp_go, cp_valid, cp_ready, ld_ys_req;
  logic [31:0] cp_data;
  pe_ldsrc u_ld (
    .clk, .rst_n(rstn), .lvl, .go(ld_go), .src(ld_src), .sarg(ld_sarg), .busy(ld_busy),
    .clr_bad, .sk_bad, .pk_bad,
    .out_valid(pe_in_valid), .out_ready(pe_in_ready), .out_data(pe_in_data),
    .om_req(m0_req[2]), .om_addr(m0_addr[2]), .om_gnt(m0_gnt[2]), .om_rvalid(m0_rvalid[2]),
    .om_rdata(m0_rdata),
    .as_req(as_req[1]), .as_addr(as_addr[1]), .as_gnt(as_gnt[1]), .as_rvalid(as_rvalid[1]),
    .as_rdata,
    .ys_req(ld_ys_req), .ys_we(ys_we[3]), .ys_addr(ys_addr[3]), .ys_wdata(ys_wdata[3]),
    .ys_wmask(ys_wmask[3]), .ys_gnt(ys_gnt[3]), .ys_rvalid(ys_rvalid[3]), .ys_rdata,
    .cp_go, .cp_valid, .cp_ready, .cp_data);
  // Sign YRAW loads may start before their y slot is complete: a row read is held back until
  // the SampleY watermark has passed it (ystore address == flat y row for slots 0..KVEC-1; the
  // loader keeps req/addr stable until granted).
  logic ld_yraw;
  always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) ld_yraw <= 1'b0;
    else if (ld_go) ld_yraw <= ((ld_src == SRC_YRAW) || (ld_src == SRC_YCMP)) && (op == OPC_SIGN);
  end
  assign ys_req[3] = ld_ys_req && !(ld_yraw && !ys_we[3] && (ywm[12:4] <= ys_addr[3]));
  assign m0_we[2] = 1'b0; assign m0_wdata[2] = '0; assign m0_wmask[2] = '0;
  assign as_we[1] = 1'b0; assign as_wdata[1] = '0; assign as_wmask[1] = '0;

  // STORE sink
  logic        snk_ev;
  logic [2:0]  snk_kind;
  logic [3:0]  snk_slot;
  pe_snk u_snk (
    .clk, .rst_n(rstn), .lvl, .go(sk_go), .snk(sk_snk), .sarg(sk_sarg), .busy(sk_busy),
    .done_ev(snk_ev), .done_snk(snk_kind), .done_slot(snk_slot),
    .in_valid(pe_out_valid), .in_ready(pe_out_ready), .in_data(pe_out_data),
    .as_req(as_req[0]), .as_we(as_we[0]), .as_addr(as_addr[0]), .as_wdata(as_wdata[0]),
    .as_gnt(as_gnt[0]), .as_rvalid(as_rvalid[0]), .as_rdata,
    .ys_req(ys_req[2]), .ys_we(ys_we[2]), .ys_addr(ys_addr[2]), .ys_wdata(ys_wdata[2]),
    .ys_gnt(ys_gnt[2]), .ys_rvalid(ys_rvalid[2]), .ys_rdata);
  assign as_wmask[0] = 16'hFFFF;
  assign ys_wmask[2] = 16'hFFFF;

  // IRS glue
  logic         att_clr, rec_busy, uval_busy;
  logic [127:0] fneg;
  irs_glue u_irs (
    .clk, .rst_n(rstn), .lvl, .att_clr,
    .gstream(sig_gstream), .gdone,
    .ys_req(ys_req[4]), .ys_addr(ys_addr[4]), .ys_gnt(ys_gnt[4]), .ys_rvalid(ys_rvalid[4]),
    .ys_rdata,
    .pos_valid(pos_valid && (op == OPC_SIGN)), .pos_k, .pos_j, .pos_last,
    .pos_ready(irs_pos_ready), .crdy,
    .tread_go, .tread_b1, .tread_b2, .tread_busy,
    .irs_cmd_valid, .irs_cmd_buf, .irs_cmd_pc, .irs_cmd_idx, .irs_cmd_ready,
    .pe_rd_valid, .pe_rd_data,
    .cp_go, .cbits, .cp_valid, .cp_ready, .cp_data,
    .fneg, .fdone, .rec_busy,
    .uval_start(uv_start), .blk_valid, .blk_ctx, .blk_data, .blk_nbytes, .blk_gen_last,
    .uval_credit(uv_cr), .uval_stop(uv_st), .uval_busy);
  assign ys_we[4] = 1'b0; assign ys_wdata[4] = '0; assign ys_wmask[4] = '0;

  // ====================================================================== hash
  logic        hs_go, hs_abort, hs_busy, hs_done, hs_cmp_ok;
  logic [2:0]  hs_job;
  logic [9:0]  kappa;
  logic        shu_start, shu_in_valid, shu_in_ready, shu_out_valid, shu_done;
  logic [13:0] shu_msg_len;
  logic [9:0]  shu_out_len;
  logic [63:0] shu_in_data, shu_out_data;
  logic [3:0]  shu_in_nbytes;
  logic        hf_valid, hf_ready;
  logic [63:0] hf_data;
  logic [3:0]  hf_nb;
  hash_seq u_hseq (
    .clk, .rst_n(rstn), .lvl, .vmode(op == OPC_VERIFY), .go(hs_go), .job(hs_job), .kappa,
    .mlen, .abort(hs_abort), .busy(hs_busy), .done(hs_done), .cmp_ok(hs_cmp_ok),
    .shu_start, .shu_msg_len, .shu_out_len, .shu_in_valid, .shu_in_ready, .shu_in_data,
    .shu_in_nbytes, .shu_out_valid, .shu_out_data, .shu_done,
    .o0_req(m0_req[0]), .o0_we(m0_we[0]), .o0_addr(m0_addr[0]), .o0_wdata(m0_wdata[0]),
    .o0_gnt(m0_gnt[0]), .o0_rvalid(m0_rvalid[0]), .o0_rdata(m0_rdata),
    .o1_req(m1_req[0]), .o1_we(m1_we[0]), .o1_addr(m1_addr[0]), .o1_wdata(m1_wdata[0]),
    .o1_gnt(m1_gnt[0]), .o1_rvalid(m1_rvalid[0]), .o1_rdata(m1_rdata),
    .msg_valid, .msg_ready, .msg_data,
    .h_valid(hf_valid), .h_ready(hf_ready), .h_data(hf_data), .h_nb(hf_nb),
    .seed_we(h_seed_we), .seed_slot(h_seed_slot), .seed_word(h_seed_word),
    .seed_wdata(h_seed_wdata));
  assign m0_wmask[0] = 8'hFF;
  assign m1_wmask[0] = 8'hFF;

  shu u_shu (
    .clk, .rst_n(rstn), .start(shu_start), .msg_len(shu_msg_len), .out_len(shu_out_len),
    .in_valid(shu_in_valid), .in_ready(shu_in_ready), .in_data(shu_in_data),
    .in_nbytes(shu_in_nbytes), .out_valid(shu_out_valid), .out_data(shu_out_data),
    .out_nbytes(), .out_last(), .busy(), .done(shu_done));

  // HashCh feeder
  logic        hc_go, hc_flush, hc_busy;
  logic [15:0] raw_done, zt_done;
  logic [15:0] ys_full, ast_full;
  logic [7:0][10:0] ys_cnt;     // coefficients written per ystore slot 0..7
  logic [39:0] z2_norm;
  hch_feed u_hcf (
    .clk, .rst_n(rstn), .lvl, .vmode(op == OPC_VERIFY), .go(hc_go), .flush(hc_flush),
    .busy(hc_busy), .raw_done, .ys_full, .ys_cnt, .ywm, .cbits, .z2_norm,
    .ys_req(ys_req[5]), .ys_we(ys_we[5]), .ys_addr(ys_addr[5]), .ys_wdata(ys_wdata[5]),
    .ys_gnt(ys_gnt[5]), .ys_rvalid(ys_rvalid[5]), .ys_rdata,
    .o_valid(hf_valid), .o_ready(hf_ready), .o_data(hf_data), .o_nb(hf_nb));
  assign ys_wmask[5] = 16'hFFFF;

  // ====================================================================== rANS
  logic        sf_go, sf_busy, sym_valid, sym_ready;
  logic [15:0] sym_data;
  logic [39:0] sf_norm;
  logic [3:0]  zw_done;
  logic [6:0]  z0_cnt;
  sfeed u_sf (
    .clk, .rst_n(rstn), .lvl, .go(sf_go), .busy(sf_busy), .zt_done, .cbits, .fneg,
    .norm(sf_norm), .zw_done, .z0_cnt,
    .ys_req(ys_req[6]), .ys_we(ys_we[6]), .ys_addr(ys_addr[6]), .ys_wdata(ys_wdata[6]),
    .ys_gnt(ys_gnt[6]), .ys_rvalid(ys_rvalid[6]), .ys_rdata,
    .sym_valid, .sym_ready, .sym_data);
  assign ys_wmask[6] = 16'hFFFF;

  logic        re_start, re_busy, re_done, re_fail;
  logic [10:0] re_rlen;
  rans_enc u_renc (
    .clk, .rst_n(rstn), .lvl, .start(re_start), .sym_valid, .sym_ready, .sym_data,
    .mem_req(m1_req[1]), .mem_we(m1_we[1]), .mem_addr(m1_addr[1]), .mem_wdata(m1_wdata[1]),
    .mem_wmask(m1_wmask[1]), .mem_gnt(m1_gnt[1]), .mem_rdata(m1_rdata),
    .busy(re_busy), .done(re_done), .fail(re_fail), .rlen(re_rlen));

  logic        rd_start, rd_busy, rd_done, rd_accept, ds_valid, ds_ready;
  logic [7:0]  ds_sym;
  logic [12:0] ds_idx;
  rans_dec u_rdec (
    .clk, .rst_n(rstn), .lvl, .start(rd_start),
    .mem_req(m1_req[2]), .mem_addr(m1_addr[2]), .mem_gnt(m1_gnt[2]), .mem_rdata(m1_rdata),
    .out_valid(ds_valid), .out_ready(ds_ready), .out_sym(ds_sym), .out_idx(ds_idx),
    .busy(rd_busy), .done(rd_done), .accept(rd_accept));
  assign m1_we[2] = 1'b0; assign m1_wdata[2] = '0; assign m1_wmask[2] = '0;

  logic        vd_go, vd_row_ev;
  logic [3:0]  vd_row_slot;
  logic [39:0] z1_norm;
  vdec u_vdec (
    .clk, .rst_n(rstn), .lvl, .go(vd_go), .z1_norm,
    .s_valid(ds_valid), .s_ready(ds_ready), .s_sym(ds_sym), .s_idx(ds_idx),
    .om_req(m1_req[3]), .om_addr(m1_addr[3]), .om_gnt(m1_gnt[3]), .om_rvalid(m1_rvalid[3]),
    .om_rdata(m1_rdata),
    .ys_req(ys_req[1]), .ys_addr(ys_addr[1]), .ys_wdata(ys_wdata[1]), .ys_gnt(ys_gnt[1]),
    .row_ev(vd_row_ev), .row_slot(vd_row_slot));
  assign ys_we[1] = 1'b1; assign ys_wmask[1] = 16'hFFFF;
  assign m1_we[3] = 1'b0; assign m1_wdata[3] = '0; assign m1_wmask[3] = '0;

  // ====================================================================== packer / copier
  logic        fp_go, fp_kind, fp_busy;
  logic [31:0] sq_s, sq_e;
  fpack u_fp (
    .clk, .rst_n(rstn), .lvl, .go(fp_go), .kind(fp_kind), .rdy({12'd0, zw_done}), .z0_cnt, .busy(fp_busy),
    .sq_s, .sq_e,
    .ys_req(ys_req[7]), .ys_addr(ys_addr[7]), .ys_gnt(ys_gnt[7]), .ys_rvalid(ys_rvalid[7]),
    .ys_rdata,
    .om_req(m1_req[4]), .om_addr(m1_addr[4]), .om_wdata(m1_wdata[4]), .om_wmask(m1_wmask[4]),
    .om_gnt(m1_gnt[4]));
  assign ys_we[7] = 1'b0; assign ys_wdata[7] = '0; assign ys_wmask[7] = '0;
  assign m1_we[4] = 1'b1;

  logic        cp_go_r, cp_busy;
  logic [1:0]  cp_src, cp_dst, cp_dslot;
  logic [9:0]  cp_saddr, cp_daddr;
  logic [4:0]  cp_nw;
  copier u_cp (
    .clk, .rst_n(rstn), .go(cp_go_r), .src(cp_src), .saddr(cp_saddr), .dst(cp_dst),
    .daddr(cp_daddr), .dslot(cp_dslot), .nw(cp_nw), .busy(cp_busy),
    .rng_valid, .rng_ready, .rng_data,
    .o0_req(m0_req[1]), .o0_we(m0_we[1]), .o0_addr(m0_addr[1]), .o0_gnt(m0_gnt[1]),
    .o0_rvalid(m0_rvalid[1]), .o0_rdata(m0_rdata),
    .o1_req(m1_req[5]), .o1_we(m1_we[5]), .o1_addr(m1_addr[5]), .o1_gnt(m1_gnt[5]),
    .o1_rvalid(m1_rvalid[5]), .o1_rdata(m1_rdata),
    .wdata(c_wdata),
    .seed_block(h_seed_we), .seed_we(c_seed_we), .seed_slot(c_seed_slot), .seed_word(c_seed_word));
  assign m0_wdata[1] = c_wdata; assign m0_wmask[1] = 8'hFF;
  assign m1_wdata[5] = c_wdata; assign m1_wmask[5] = 8'hFF;
  // unused objmem client slots
  assign m0_req[5:3] = '0; assign m0_we[5:3] = '0;
  assign m0_addr[5:3] = '0; assign m0_wdata[5:3] = '0; assign m0_wmask[5:3] = '0;

  // ====================================================================== slot progress
  logic [11:0][6:0] as_cnt;     // rows written per astore slot 0..11
  // slot-complete flags, registered (one cycle after the last row / coefficient write)
  always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) begin
      ys_full <= '0; ast_full <= '0;
    end else begin
      ys_full <= '0; ast_full <= '0;
      for (int s = 0; s < 8; s++)  ys_full[s]  <= (ys_cnt[s] == 11'(f_n(lvl))) && !cnt_clr_ys;
      for (int s = 0; s < 12; s++) ast_full[s] <= (as_cnt[s] == 7'(f_rows(lvl))) && !cnt_clr_as;
    end
  end
  assign ev_ys  = ys_full;
  assign ev_ast = ast_full;

  always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) begin
      ys_cnt <= '0; as_cnt <= '0; raw_done <= '0; zt_done <= '0; bh_done <= '0;
    end else begin
      if (first) bh_done <= '0;
      else if (snk_ev && snk_kind == SNK_BHAT) bh_done[snk_slot] <= 1'b1;
      if (cnt_clr_ys) begin
        ys_cnt <= '0; raw_done <= '0; zt_done <= '0;
      end else begin
        if (gy_valid && ys_gnt[0] && gy_slot < 4'd8) ys_cnt[gy_slot[2:0]] <= ys_cnt[gy_slot[2:0]] + 11'd1;
        if (vd_row_ev && vd_row_slot < 4'd8) ys_cnt[vd_row_slot[2:0]] <= ys_cnt[vd_row_slot[2:0]] + 11'd16;
        if (snk_ev && snk_kind == SNK_RAW && (op != OPC_SIGN || gdone)) raw_done[snk_slot] <= 1'b1;
        if (snk_ev && snk_kind == SNK_ZT)  zt_done[snk_slot]  <= 1'b1;
      end
      if (cnt_clr_as) as_cnt <= '0;
      else begin
        for (int u = 0; u < NUNI; u++)
          if (as_req[2+u] && as_gnt[2+u]) begin
            logic [3:0] sl;
            sl = 4'(uni_row[u] >> f_rsh(lvl));
            if (sl < 4'd12) as_cnt[sl] <= as_cnt[sl] + 7'd1;
          end
      end
    end
  end

  // ====================================================================== controller
  // task flags
  logic f_cp0, f_cp1, f_cp2, f_cp3, f_cp4;       // copier jobs done
  logic l_cp0, l_cp1, l_cp2, l_cp3, l_cp4;       // copier jobs launched
  logic h_run;                                   // a hash job is running
  logic [2:0] h_cur;
  logic f_es, f_hms, f_ess, f_hch, f_hpk, f_hmv; // hash jobs done (attempt / op scoped)
  logic l_es, l_hms, l_ess, l_hch, l_hpk, l_hmv;
  logic l_a, l_g, l_c, l_u, l_hc, l_sf, l_fp, l_rd;
  logic pe_wait, pe_fin;
  logic sf_run, sf_fin, fp_run, fp_fin, hc_run, hc_fin, re_fin, re_bad, rd_fin, rd_bad;
  logic valdone, ab, acc_ok, kg_norm_ok;
  logic att_ok, att_pend;                        // Sign attempt decision
  logic [10:0] natt;
  logic quiet;

  assign quiet = !ps_running && ps_idle && !hs_busy && !h_run && fs_idle && (ctx_busy == '0) &&
                 !cp_busy && !fp_busy && !sf_busy && !hc_busy && !re_busy && !rd_busy &&
                 (uni_busy_v == '0) && (gs_busy == '0) && !ch_busy && !uval_busy && !rec_busy &&
                 !tread_busy && !ds_valid;

  // KeyGen norm (alpha_1^2 + alpha_s^2 S_s + alpha_e^2 S_e within [BK_LOW, BK])
  logic [39:0] kg_nrm;
  assign kg_nrm = 40'(f_alpha1(lvl) * f_alpha1(lvl)) +
                  40'(f_alphas(lvl) * f_alphas(lvl)) * 40'(sq_s) +
                  40'(f_alphae(lvl) * f_alphae(lvl)) * 40'(sq_e);
  assign kg_norm_ok = (kg_nrm >= 40'(BK_LOW_SQ)) && (kg_nrm <= 40'(f_bk_sq(lvl)));
  // Sign attempt acceptance (TB may force att_ok low for a forced restart)
  assign att_ok = !re_bad && (sf_norm <= 40'(f_bv_sq(lvl)));

  // word counts
  logic [4:0] w_sb, w_csb;
  assign w_sb  = 5'(f_seedbytes(lvl) / 8);
  assign w_csb = 5'(f_csb(lvl) / 8);

  always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) begin
      tst <= T_IDLE; op <= '0; lvl <= '0; mlen <= '0; mbig <= 1'b0; first <= 1'b0;
      st_code <= '0; busy_r <= 1'b0; done_r <= 1'b0; kappa <= '0; natt <= '0;
      {f_cp0, f_cp1, f_cp2, f_cp3, f_cp4, l_cp0, l_cp1, l_cp2, l_cp3, l_cp4} <= '0;
      h_run <= 1'b0; h_cur <= '0;
      {f_es, f_hms, f_ess, f_hch, f_hpk, f_hmv, l_es, l_hms, l_ess, l_hch, l_hpk, l_hmv} <= '0;
      {l_a, l_g, l_c, l_u, l_hc, l_sf, l_fp, l_rd} <= '0;
      {pe_wait, pe_fin, sf_run, sf_fin, fp_run, fp_fin, hc_run, hc_fin} <= '0;
      {re_fin, re_bad, rd_fin, rd_bad, valdone, ab, acc_ok, att_pend} <= '0;
    end else begin
      first <= 1'b0;
      case (tst)
        T_IDLE: if (cmd_valid) begin
          op <= cmd_op; lvl <= cmd_lvl; mlen <= cmd_mlen; mbig <= (cmd_mlen > 14'd8192);
          busy_r <= 1'b1; done_r <= 1'b0; st_code <= ST_OK;
          kappa <= (cmd_op == OPC_KEYGEN) ? 10'd1 : 10'd0; natt <= '0;
          {f_cp0, f_cp1, f_cp2, f_cp3, f_cp4, l_cp0, l_cp1, l_cp2, l_cp3, l_cp4} <= '0;
          {f_es, f_hms, f_ess, f_hch, f_hpk, f_hmv, l_es, l_hms, l_ess, l_hch, l_hpk, l_hmv} <= '0;
          {l_a, l_g, l_c, l_u, l_hc, l_sf, l_fp, l_rd} <= '0;
          {pe_wait, pe_fin, sf_run, sf_fin, fp_run, fp_fin, hc_run, hc_fin} <= '0;
          {re_fin, re_bad, rd_fin, rd_bad, valdone, ab, acc_ok, att_pend} <= '0;
          h_run <= 1'b0;
          if (cmd_op == 2'd3 || cmd_lvl == 2'd3) begin
            st_code <= ST_MALFORMED; tst <= T_DONE;
          end else begin
            tst <= T_RUN; first <= 1'b1;
          end
        end
        T_RUN, T_DRAIN: begin
          // ---------------- completion tracking ----------------
          if (ps_start) pe_wait <= 1'b1;
          else if (pe_wait && ps_idle && !ps_running) begin pe_wait <= 1'b0; pe_fin <= 1'b1; end
          if (cp_go_r) ;  // launch flags are set where the job is issued
          if (hs_done) begin
            h_run <= 1'b0;
            case (h_cur)
              J_ES:   f_es  <= 1'b1;
              J_HMS:  f_hms <= 1'b1;
              J_ESS:  begin f_ess <= 1'b1; kappa <= kappa + 10'd1; end
              J_HCH:  f_hch <= 1'b1;
              J_HPKV, J_HPKK: f_hpk <= 1'b1;
              J_HMV:  f_hmv <= 1'b1;
              default: ;
            endcase
          end
          if (sf_go) sf_run <= 1'b1; else if (sf_run && !sf_busy) begin sf_run <= 1'b0; sf_fin <= 1'b1; end
          if (fp_go) fp_run <= 1'b1; else if (fp_run && !fp_busy) begin fp_run <= 1'b0; fp_fin <= 1'b1; end
          if (hc_go) hc_run <= 1'b1; else if (hc_run && !hc_busy) begin hc_run <= 1'b0; hc_fin <= 1'b1; end
          if (re_done) begin re_fin <= 1'b1; re_bad <= re_fail; end
          if (rd_done) begin rd_fin <= 1'b1; rd_bad <= !rd_accept; end
          if (sig_valdone) valdone <= 1'b1;
          // copier completion: the job launched last completes when the copier goes idle
          if (!cp_busy && !cp_go_r) begin
            if (l_cp0) f_cp0 <= 1'b1;
            if (l_cp1 && f_cp0) f_cp1 <= 1'b1;
            if (l_cp2 && f_cp1) f_cp2 <= 1'b1;
            if (l_cp3) f_cp3 <= 1'b1;
            if (l_cp4 && f_cp3) f_cp4 <= 1'b1;
          end
          if (hs_go) begin h_run <= 1'b1; h_cur <= hs_job; end
          if (a_go) l_a <= 1'b1;
          if (g_go) l_g <= 1'b1;
          if (c_go) l_c <= 1'b1;
          if (u_go) l_u <= 1'b1;
          if (hc_go) l_hc <= 1'b1;
          if (sf_go) l_sf <= 1'b1;
          if (fp_go) l_fp <= 1'b1;
          if (rd_start) l_rd <= 1'b1;
          if (cp_go_r) begin
            if (!l_cp0) l_cp0 <= 1'b1;
            else if (!l_cp1) l_cp1 <= 1'b1;
            else if (!l_cp2) l_cp2 <= 1'b1;
            else if (!l_cp3) l_cp3 <= 1'b1;
            else l_cp4 <= 1'b1;
          end
          if (hs_go) begin
            case (hs_job)
              J_ES: l_es <= 1'b1;  J_HMS: l_hms <= 1'b1;  J_ESS: l_ess <= 1'b1;
              J_HCH: l_hch <= 1'b1; J_HPKV, J_HPKK: l_hpk <= 1'b1; J_HMV: l_hmv <= 1'b1;
              default: ;
            endcase
          end
          // ---------------- failures ----------------
          if (tst == T_RUN) begin
            if (op == OPC_SIGN && sk_bad) begin ab <= 1'b1; st_code <= ST_MALFORMED; tst <= T_DRAIN; end
            if (op == OPC_VERIFY && pk_bad) begin ab <= 1'b1; st_code <= ST_MALFORMED; tst <= T_DRAIN; end
          end
          // ---------------- decisions ----------------
          if (tst == T_RUN && !(op == OPC_SIGN && sk_bad) && !(op == OPC_VERIFY && pk_bad)) begin
            case (op)
              OPC_KEYGEN: begin
                if (fp_fin && !acc_ok && !att_pend) begin
                  if (kg_norm_ok) acc_ok <= 1'b1;
                  else if (kappa == 10'd1000) begin st_code <= ST_CAP; tst <= T_DRAIN; ab <= 1'b1; end
                  else att_pend <= 1'b1;   // new attempt once quiet
                end
                if (att_pend && quiet) begin
                  att_pend <= 1'b0;
                  {f_es, l_es, f_cp1, l_cp1, f_cp2, l_cp2} <= '0;
                  {l_a, l_g, pe_fin, fp_fin, l_fp} <= '0;
                  kappa <= kappa + 10'd1; natt <= natt + 11'd1;
                end
                if (acc_ok && f_hpk && !h_run) tst <= T_DRAIN;
              end
              OPC_SIGN: begin
                if (mbig) begin
                  if (pe_fin) begin st_code <= ST_MLEN; tst <= T_DRAIN; end
                end else begin
                  if (sf_fin && fp_fin && re_fin && !att_pend) begin
                    if (att_ok) tst <= T_DRAIN;
                    else if (kappa == 10'd1000) begin st_code <= ST_CAP; tst <= T_DRAIN; ab <= 1'b1; end
                    else att_pend <= 1'b1;
                  end
                  if (att_pend && quiet) begin
                    att_pend <= 1'b0;
                    {f_ess, l_ess, f_hch, l_hch, l_g, l_c, l_u, l_hc, l_sf, l_fp} <= '0;
                    {sf_fin, fp_fin, re_fin, re_bad, pe_fin, hc_fin} <= '0;
                    natt <= natt + 11'd1;
                  end
                end
              end
              default: begin  // Verify
                if (rd_fin && rd_bad && !ab) begin
                  ab <= 1'b1; st_code <= ST_INVALID; tst <= T_DRAIN;
                end else if (mbig) begin
                  if (pe_fin && rd_fin) begin st_code <= ST_MLEN; tst <= T_DRAIN; end
                end else if (pe_fin && rd_fin && hc_fin && f_hch && !h_run) begin
                  st_code <= (hs_cmp_ok && (z1_norm + z2_norm <= 40'(f_bv_sq(lvl)))) ? ST_OK : ST_INVALID;
                  tst <= T_DRAIN;
                end
              end
            endcase
          end
          // ---------------- drain ----------------
          if (tst == T_DRAIN && quiet && !ps_start) begin
            // late malformed detection keeps precedence (validation completes during drain)
            if (op == OPC_SIGN && sk_bad) st_code <= ST_MALFORMED;
            if (op == OPC_VERIFY && pk_bad) st_code <= ST_MALFORMED;
            tst <= T_DONE;
          end
        end
        T_DONE: begin
          busy_r <= 1'b0; done_r <= 1'b1; tst <= T_IDLE;
        end
        default: tst <= T_IDLE;
      endcase
    end
  end

  // ---------------- launches (combinational, from the flags) ----------------
  logic run;
  assign run = (tst == T_RUN);
  logic sgn, vfy, kgn;
  assign kgn = (op == OPC_KEYGEN);
  assign sgn = (op == OPC_SIGN);
  assign vfy = (op == OPC_VERIFY);

  // attempt-start pulse (KeyGen / Sign restart), also op start
  logic att_go;
  assign att_go = (tst == T_RUN) && att_pend && quiet;
  assign att_clr    = first || att_go;
  assign cnt_clr_ys = first || att_go;
  assign cnt_clr_as = first || (att_go && kgn);
  // malformed-input flags of the previous command are cleared while idle, so the T_RUN failure
  // check never sees a stale sk_bad / pk_bad in the first RUN cycle
  assign clr_bad    = (tst == T_IDLE);

  // PE program start
  always_comb begin
    ps_start = 1'b0; ps_entry = '0; ps_entry_b = '0; ps_redirect = 1'b0; ps_halt = 1'b0;
    if (first) begin
      ps_start   = 1'b1;
      ps_entry   = pe_entry_a(op, lvl, (mbig && !kgn) ? EK_VAL : EK_MAIN);
      ps_entry_b = pe_entry_b(op, lvl, (mbig && !kgn) ? EK_VAL : EK_MAIN);
    end else if (att_go) begin
      ps_start   = 1'b1;
      ps_entry   = pe_entry_a(op, lvl, kgn ? EK_MAIN : EK_RST);
      ps_entry_b = pe_entry_b(op, lvl, kgn ? EK_MAIN : EK_RST);
    end
    // Verify signature rejected: finish the pk validation only (thread B stops)
    if (vfy && rd_done && !rd_accept && !mbig) begin
      ps_redirect = 1'b1; ps_entry = pe_entry_a(op, lvl, EK_VAL);
    end
    if (ab && !(vfy && rd_bad)) ps_halt = 1'b1;
  end

  // copier jobs
  always_comb begin
    cp_go_r = 1'b0; cp_src = '0; cp_saddr = '0; cp_dst = '0; cp_daddr = '0; cp_dslot = '0; cp_nw = '0;
    if (run && !cp_busy && !ab && !(mbig && !kgn)) begin
      case (op)
        OPC_KEYGEN: begin
          if (!l_cp0) begin          // rng -> xi
            cp_go_r = 1'b1; cp_src = 2'd2; cp_dst = 2'd0; cp_daddr = SCR_RND; cp_nw = w_sb;
          end else if (f_es && !l_cp1) begin   // seedA -> slot 0
            cp_go_r = 1'b1; cp_src = 2'd0; cp_saddr = SCR_T; cp_dst = 2'd2; cp_dslot = 2'd0; cp_nw = w_sb;
          end else if (f_cp1 && !l_cp2) begin  // seedsk -> slot 1
            cp_go_r = 1'b1; cp_src = 2'd0; cp_saddr = SCR_T + 10'(w_sb); cp_dst = 2'd2; cp_dslot = 2'd1;
            cp_nw = w_csb;
          end else if (acc_ok && !l_cp3 && f_cp2) begin  // seedA -> sk
            cp_go_r = 1'b1; cp_src = 2'd0; cp_saddr = SCR_T; cp_dst = 2'd1; cp_daddr = '0; cp_nw = w_sb;
          end else if (f_cp3 && !l_cp4) begin  // K -> sk
            cp_go_r = 1'b1; cp_src = 2'd0; cp_saddr = SCR_T + 10'(w_sb) + 10'(w_csb); cp_dst = 2'd1;
            cp_daddr = 10'(f_off_k(lvl) / 8); cp_nw = w_csb;
          end
        end
        OPC_SIGN: begin
          if (!l_cp0) begin          // seedA -> slot 0
            cp_go_r = 1'b1; cp_src = 2'd0; cp_dst = 2'd2; cp_dslot = 2'd0; cp_nw = w_sb;
          end else if (f_cp0 && !l_cp1) begin  // rng -> rnd
            cp_go_r = 1'b1; cp_src = 2'd2; cp_dst = 2'd0; cp_daddr = SCR_RND; cp_nw = w_sb;
          end
        end
        default: begin
          if (!l_cp0) begin          // seedA -> slot 0
            cp_go_r = 1'b1; cp_src = 2'd0; cp_dst = 2'd2; cp_dslot = 2'd0; cp_nw = w_sb;
          end else if (f_cp0 && !l_cp1) begin  // seedC -> slot 2
            cp_go_r = 1'b1; cp_src = 2'd1; cp_dst = 2'd2; cp_dslot = 2'd2; cp_nw = w_csb;
          end
        end
      endcase
    end
  end

  // hash jobs
  always_comb begin
    hs_go = 1'b0; hs_job = '0;
    if (run && !h_run && !hs_busy && !ab && !(mbig && !kgn)) begin
      case (op)
        OPC_KEYGEN: begin
          if (f_cp0 && !l_es && !att_pend) begin hs_go = 1'b1; hs_job = J_ES; end
          else if (acc_ok && f_cp4 && !l_hpk) begin hs_go = 1'b1; hs_job = J_HPKK; end
        end
        OPC_SIGN: begin
          if (!l_hms) begin hs_go = 1'b1; hs_job = J_HMS; end
          else if (f_hms && f_cp1 && !l_ess && !att_pend) begin hs_go = 1'b1; hs_job = J_ESS; end
          else if (f_ess && !l_hch) begin hs_go = 1'b1; hs_job = J_HCH; end
        end
        default: begin
          if (!l_hpk) begin hs_go = 1'b1; hs_job = J_HPKV; end
          else if (f_hpk && !l_hmv) begin hs_go = 1'b1; hs_job = J_HMV; end
          else if (f_hmv && !l_hch) begin hs_go = 1'b1; hs_job = J_HCH; end
        end
      endcase
    end
  end
  assign hs_abort = ab;
  assign hc_flush = ab;

  // farm, feeders, rANS
  always_comb begin
    a_go = 1'b0; a_slots = '0; g_go = 1'b0; g_mode = 1'b0; c_go = 1'b0; u_go = 1'b0;
    hc_go = 1'b0; sf_go = 1'b0; fp_go = 1'b0; fp_kind = 1'b0; re_start = 1'b0; rd_start = 1'b0;
    vd_go = 1'b0;
    a_slots = '0; a_slots[1:0] = sgn ? 2'(SIGN_ASLOTS) : 2'b11;
    if (vfy) a_slots = '1;
    // Sign L0/L1 (farm-bound SampleY): until SampleY starts, gauss contexts 0/1 (uni instance 1)
    // also run ExpandA lanes, using farm cores that are idle during HashMsg / seedY. Not at L2:
    // there the PE is the bottleneck and the later start of gauss lanes 0/1 delays y_0 / y_1.
    if (sgn && !l_g && (lvl != 2'd2)) a_slots[3:2] = 2'b11;
    if (run && !ab) begin
      case (op)
        OPC_KEYGEN: begin
          if (f_cp1 && !l_a && !att_pend) a_go = 1'b1;
          if (f_cp2 && !l_g && !att_pend) begin g_go = 1'b1; g_mode = 1'b1; end
          if (pe_fin && !l_fp && !att_pend) begin fp_go = 1'b1; fp_kind = 1'b0; end
        end
        OPC_SIGN: if (!mbig) begin
          if (f_cp0 && !l_a) a_go = 1'b1;
          if (f_ess && !l_g && !att_pend) begin g_go = 1'b1; g_mode = 1'b0; end
          if (f_ess && !l_u && !att_pend) u_go = 1'b1;
          if (f_ess && !l_hc && !att_pend) hc_go = 1'b1;
          if (f_hch && !l_c && !att_pend) c_go = 1'b1;
          if (fdone && bm_valid && l_c && !l_sf && !att_pend) begin
            sf_go = 1'b1; re_start = 1'b1; fp_go = 1'b1; fp_kind = 1'b1;
          end
        end
        default: begin
          if (first) begin rd_start = 1'b1; vd_go = 1'b1; end
          if (!mbig) begin
            if (f_cp0 && !l_a) a_go = 1'b1;
            if (f_cp1 && !l_c) c_go = 1'b1;
            if (bm_valid && l_c && !l_hc) hc_go = 1'b1;
          end
        end
      endcase
    end
  end
  assign fs_stop = ab;
endmodule
