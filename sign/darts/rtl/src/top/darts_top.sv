// darts_top — DARTS KeyGen / Sign / Verify accelerator (DARTS128/256/512, SM3_XOF).
// Command/status FSM,
// IO buffer (io0 1024x64, io1 1024x64, byte masks) with a host port active only while idle,
// shared units muxed by the active operation (bundle convention), KeyGen sequencer
// kg_seq, Verify sequencer vf_seq, Sign subsystem sg_sub.
module darts_top (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        cmd_valid,
  output logic        cmd_ready,
  input  logic [1:0]  cmd_op,
  input  logic [1:0]  cmd_mode,
  input  logic [31:0] cmd_mlen,
  output logic        busy,
  output logic        done,
  output logic        res_valid,
  output logic [1:0]  res_status,
  input  logic        hm_en,
  input  logic        hm_we,
  input  logic [10:0] hm_addr,
  input  logic [7:0]  hm_be,
  input  logic [63:0] hm_wdata,
  output logic [63:0] hm_rdata,
  input  logic        rnd_valid,
  output logic        rnd_ready,
  input  logic [63:0] rnd_data,
  input  logic        msg_valid,
  output logic        msg_ready,
  input  logic [63:0] msg_data
);
  // ------------------------------------------------------------------ reset synchronizer
  logic rst_n_s;
  darts_rst_sync u_rst (.clk(clk), .rst_n_in(rst_n), .rst_n_out(rst_n_s));

  // ------------------------------------------------------------------ command / status FSM
  logic        idle_q, busy_q, done_q, res_valid_q;
  logic [1:0]  res_status_q, mode_q;
  logic [31:0] mlen_q;
  logic        sel_kg, sel_vf, sel_sg;           // active operation (one-hot or none)
  logic        kg_start, vf_start, sg_start;     // pulses, cycle after acceptance
  logic        kg_done, vf_done, sg_done, vf_rej, sg_busy;
  logic        accept, op_end;
  assign accept = idle_q & cmd_valid;
  assign op_end = (sel_kg & kg_done) | (sel_vf & vf_done) | (sel_sg & sg_done);

  always_ff @(posedge clk or negedge rst_n_s) begin
    if (!rst_n_s) begin
      idle_q <= 1'b0; busy_q <= 1'b0; done_q <= 1'b0; res_valid_q <= 1'b0; res_status_q <= 2'd0;
      sel_kg <= 1'b0; sel_vf <= 1'b0; sel_sg <= 1'b0;
      kg_start <= 1'b0; vf_start <= 1'b0; sg_start <= 1'b0;
      mode_q <= 2'd0; mlen_q <= '0;
    end else begin
      kg_start <= 1'b0; vf_start <= 1'b0; sg_start <= 1'b0; done_q <= 1'b0;
      if (!busy_q && !accept) idle_q <= 1'b1;
      if (accept) begin
        idle_q <= 1'b0; busy_q <= 1'b1; res_valid_q <= 1'b0;
        mode_q <= cmd_mode; mlen_q <= cmd_mlen;
        if (cmd_op == 2'd3 || cmd_mode == 2'd3) begin
          done_q <= 1'b1; res_valid_q <= 1'b1; res_status_q <= 2'd2;   // illegal: no unit runs
        end else begin
          sel_kg <= (cmd_op == 2'd0); kg_start <= (cmd_op == 2'd0);
          sel_sg <= (cmd_op == 2'd1); sg_start <= (cmd_op == 2'd1);
          sel_vf <= (cmd_op == 2'd2); vf_start <= (cmd_op == 2'd2);
        end
      end
      if (busy_q && op_end) begin
        done_q <= 1'b1; res_valid_q <= 1'b1;
        res_status_q <= (sel_vf & vf_rej) ? 2'd1 : 2'd0;
        sel_kg <= 1'b0; sel_vf <= 1'b0; sel_sg <= 1'b0;
      end
      if (done_q) begin busy_q <= 1'b0; idle_q <= 1'b1; end
    end
  end
  assign cmd_ready  = idle_q;
  assign busy       = busy_q;
  assign done       = done_q;
  assign res_valid  = res_valid_q;
  assign res_status = res_status_q;

  // ------------------------------------------------------------------ IO buffer
  // io0 = host bytes [0,6016) (words 0..751), io1 = host bytes [6016,12288) (io1 word a = host word 752+a)
  // arbiter port 0: host (idle only); ports 1..3: client ports 0..2 of the active sequencer
  logic [2:0]       kg_io0_req, kg_io0_we, vf_io0_req, vf_io0_we, sg_io0_req, sg_io0_we;
  logic [2:0][9:0]  kg_io0_addr, vf_io0_addr, sg_io0_addr;
  logic [2:0][63:0] kg_io0_wdata, vf_io0_wdata, sg_io0_wdata, kg_io0_wmask, vf_io0_wmask, sg_io0_wmask;
  logic [2:0]       vf_io1_req, vf_io1_we, sg_io1_req, sg_io1_we;
  logic [2:0][9:0]  vf_io1_addr, sg_io1_addr;
  logic [2:0][63:0] vf_io1_wdata, sg_io1_wdata, vf_io1_wmask, sg_io1_wmask;
  logic [2:0]       io0_gnt_kg, io0_rvalid_kg, io0_gnt_vf, io0_rvalid_vf, io0_gnt_sg, io0_rvalid_sg;
  logic [2:0]       io1_gnt_vf, io1_rvalid_vf, io1_gnt_sg, io1_rvalid_sg;
  logic [63:0]      io0_rdata, io1_rdata;

  logic        h_io0, h_io1, h_sel1_q;
  logic [63:0] h_mask;
  logic [10:0] h_a1;
  assign h_io0 = hm_en & ~busy_q & (hm_addr < 11'd752);   // honoured whenever busy=0
  assign h_io1 = hm_en & ~busy_q & (hm_addr >= 11'd752) & (hm_addr < 11'd1536);
  assign h_a1  = hm_addr - 11'd752;
  always_comb for (int b = 0; b < 8; b++) h_mask[8*b +: 8] = {8{hm_be[b]}};
  always_ff @(posedge clk)   // read-data select (datapath, no reset: valid also during reset release)
    if (h_io0 | h_io1) h_sel1_q <= h_io1;
  assign hm_rdata = h_sel1_q ? io1_rdata : io0_rdata;

  logic [3:0]       a0_req, a0_we, a0_gnt, a0_rv, a1_req, a1_we, a1_gnt, a1_rv;
  logic [3:0][9:0]  a0_addr, a1_addr;
  logic [3:0][63:0] a0_wd, a0_wm, a1_wd, a1_wm;
  always_comb begin
    a0_req[0] = h_io0; a0_we[0] = hm_we; a0_addr[0] = hm_addr[9:0]; a0_wd[0] = hm_wdata; a0_wm[0] = h_mask;
    a1_req[0] = h_io1; a1_we[0] = hm_we; a1_addr[0] = h_a1[9:0];    a1_wd[0] = hm_wdata; a1_wm[0] = h_mask;
    for (int p = 0; p < 3; p++) begin
      a0_req[p+1]  = (sel_kg & kg_io0_req[p]) | (sel_vf & vf_io0_req[p]) | (sel_sg & sg_io0_req[p]);
      a0_we[p+1]   = (sel_kg & kg_io0_we[p])  | (sel_vf & vf_io0_we[p])  | (sel_sg & sg_io0_we[p]);
      a0_addr[p+1] = ({10{sel_kg}} & kg_io0_addr[p]) | ({10{sel_vf}} & vf_io0_addr[p]) | ({10{sel_sg}} & sg_io0_addr[p]);
      a0_wd[p+1]   = ({64{sel_kg}} & kg_io0_wdata[p]) | ({64{sel_sg}} & sg_io0_wdata[p]);
      a0_wm[p+1]   = ({64{sel_kg}} & kg_io0_wmask[p]) | ({64{sel_sg}} & sg_io0_wmask[p]);
      a1_req[p+1]  = (sel_vf & vf_io1_req[p]) | (sel_sg & sg_io1_req[p]);
      a1_we[p+1]   = sel_sg & sg_io1_we[p];
      a1_addr[p+1] = ({10{sel_vf}} & vf_io1_addr[p]) | ({10{sel_sg}} & sg_io1_addr[p]);
      a1_wd[p+1]   = {64{sel_sg}} & sg_io1_wdata[p];
      a1_wm[p+1]   = {64{sel_sg}} & sg_io1_wmask[p];
    end
  end
  sram_arb #(.NP(4), .DEPTH(1024), .WIDTH(64)) u_io0 (
    .clk(clk), .rst_n(rst_n_s), .req(a0_req), .we(a0_we), .addr(a0_addr), .wdata(a0_wd), .wmask(a0_wm),
    .gnt(a0_gnt), .rvalid(a0_rv), .rdata(io0_rdata));
  sram_arb #(.NP(4), .DEPTH(1024), .WIDTH(64)) u_io1 (
    .clk(clk), .rst_n(rst_n_s), .req(a1_req), .we(a1_we), .addr(a1_addr), .wdata(a1_wd), .wmask(a1_wm),
    .gnt(a1_gnt), .rvalid(a1_rv), .rdata(io1_rdata));
  assign io0_gnt_kg = a0_gnt[3:1] & {3{sel_kg}};  assign io0_rvalid_kg = a0_rv[3:1] & {3{sel_kg}};
  assign io0_gnt_vf = a0_gnt[3:1] & {3{sel_vf}};  assign io0_rvalid_vf = a0_rv[3:1] & {3{sel_vf}};
  assign io0_gnt_sg = a0_gnt[3:1] & {3{sel_sg}};  assign io0_rvalid_sg = a0_rv[3:1] & {3{sel_sg}};
  assign io1_gnt_vf = a1_gnt[3:1] & {3{sel_vf}};  assign io1_rvalid_vf = a1_rv[3:1] & {3{sel_vf}};
  assign io1_gnt_sg = a1_gnt[3:1] & {3{sel_sg}};  assign io1_rvalid_sg = a1_rv[3:1] & {3{sel_sg}};

  // ------------------------------------------------------------------ R-pool macros borrowed from sg_sub
  logic [2:0]       kg_rp_ce, kg_rp_we, kgq_rp_ce, kgq_rp_we, vfq_rp_ce, vfq_rp_we;
  logic [2:0][8:0]  kg_rp_addr, kgq_rp_addr, vfq_rp_addr;
  logic [2:0][63:0] kg_rp_wdata, kgq_rp_wdata, vfq_rp_wdata, kg_rp_rdata;
  always_comb
    for (int k = 0; k < 3; k++) begin
      kg_rp_ce[k]    = (sel_kg & kgq_rp_ce[k]) | (sel_vf & vfq_rp_ce[k]);
      kg_rp_we[k]    = (sel_kg & kgq_rp_we[k]) | (sel_vf & vfq_rp_we[k]);
      kg_rp_addr[k]  = ({9{sel_kg}} & kgq_rp_addr[k]) | ({9{sel_vf}} & vfq_rp_addr[k]);
      kg_rp_wdata[k] = ({64{sel_kg}} & kgq_rp_wdata[k]) | ({64{sel_vf}} & vfq_rp_wdata[k]);
    end

  // ------------------------------------------------------------------ streams
  logic kg_rnd_ready, vf_msg_ready, sg_msg_ready;
  assign rnd_ready = sel_kg & kg_rnd_ready;
  assign msg_ready = (sel_vf & vf_msg_ready) | (sel_sg & sg_msg_ready);

  // BEGIN GENERATED BUNDLE
  // ---- shared-unit bundle: per-sequencer drive wires, unit output wires, muxes, instances
  // farm: xof_farm
  logic kg_farm_abort;
  logic vf_farm_abort;
  logic sg_farm_abort;
  logic m_farm_abort;
  logic kg_farm_ctx_we;
  logic vf_farm_ctx_we;
  logic sg_farm_ctx_we;
  logic m_farm_ctx_we;
  logic [3:0] kg_farm_ctx_idx;
  logic [3:0] vf_farm_ctx_idx;
  logic [3:0] sg_farm_ctx_idx;
  logic [3:0] m_farm_ctx_idx;
  logic [255:0] kg_farm_ctx_cv;
  logic [255:0] vf_farm_ctx_cv;
  logic [255:0] sg_farm_ctx_cv;
  logic [255:0] m_farm_ctx_cv;
  logic kg_farm_tok_valid;
  logic vf_farm_tok_valid;
  logic sg_farm_tok_valid;
  logic m_farm_tok_valid;
  logic farm_tok_ready;
  logic [3:0] kg_farm_tok_ctx;
  logic [3:0] vf_farm_tok_ctx;
  logic [3:0] sg_farm_tok_ctx;
  logic [3:0] m_farm_tok_ctx;
  logic [31:0] kg_farm_tok_start;
  logic [31:0] vf_farm_tok_start;
  logic [31:0] sg_farm_tok_start;
  logic [31:0] m_farm_tok_start;
  logic [31:0] kg_farm_tok_ct;
  logic [31:0] vf_farm_tok_ct;
  logic [31:0] sg_farm_tok_ct;
  logic [31:0] m_farm_tok_ct;
  logic [7:0] kg_farm_tok_user;
  logic [7:0] vf_farm_tok_user;
  logic [7:0] sg_farm_tok_user;
  logic [7:0] m_farm_tok_user;
  logic farm_out_valid;
  logic [7:0] farm_out_user;
  logic [255:0] farm_out_data;
  // the farm is also aborted in the start cycle of every operation: it is idle then, and the abort realigns
  // its 2-cycle phase to the acceptance edge, so an operation's cycle count does not depend on history
  assign m_farm_abort = ({1{sel_kg}} & kg_farm_abort) | ({1{sel_vf}} & vf_farm_abort) | ({1{sel_sg}} & sg_farm_abort)
                      | kg_start | vf_start | sg_start;
  assign m_farm_ctx_we = ({1{sel_kg}} & kg_farm_ctx_we) | ({1{sel_vf}} & vf_farm_ctx_we) | ({1{sel_sg}} & sg_farm_ctx_we);
  assign m_farm_ctx_idx = ({4{sel_kg}} & kg_farm_ctx_idx) | ({4{sel_vf}} & vf_farm_ctx_idx) | ({4{sel_sg}} & sg_farm_ctx_idx);
  assign m_farm_ctx_cv = ({256{sel_kg}} & kg_farm_ctx_cv) | ({256{sel_vf}} & vf_farm_ctx_cv) | ({256{sel_sg}} & sg_farm_ctx_cv);
  assign m_farm_tok_valid = ({1{sel_kg}} & kg_farm_tok_valid) | ({1{sel_vf}} & vf_farm_tok_valid) | ({1{sel_sg}} & sg_farm_tok_valid);
  assign m_farm_tok_ctx = ({4{sel_kg}} & kg_farm_tok_ctx) | ({4{sel_vf}} & vf_farm_tok_ctx) | ({4{sel_sg}} & sg_farm_tok_ctx);
  assign m_farm_tok_start = ({32{sel_kg}} & kg_farm_tok_start) | ({32{sel_vf}} & vf_farm_tok_start) | ({32{sel_sg}} & sg_farm_tok_start);
  assign m_farm_tok_ct = ({32{sel_kg}} & kg_farm_tok_ct) | ({32{sel_vf}} & vf_farm_tok_ct) | ({32{sel_sg}} & sg_farm_tok_ct);
  assign m_farm_tok_user = ({8{sel_kg}} & kg_farm_tok_user) | ({8{sel_vf}} & vf_farm_tok_user) | ({8{sel_sg}} & sg_farm_tok_user);
  xof_farm u_farm (
    .clk(clk), .rst_n(rst_n_s), .abort(m_farm_abort), .ctx_we(m_farm_ctx_we),
    .ctx_idx(m_farm_ctx_idx), .ctx_cv(m_farm_ctx_cv), .tok_valid(m_farm_tok_valid), .tok_ready(farm_tok_ready),
    .tok_ctx(m_farm_tok_ctx), .tok_start(m_farm_tok_start), .tok_ct(m_farm_tok_ct), .tok_user(m_farm_tok_user),
    .out_valid(farm_out_valid), .out_user(farm_out_user), .out_data(farm_out_data)
  );
  // phA: ph_engine
  logic kg_phA_abort;
  logic vf_phA_abort;
  logic sg_phA_abort;
  logic m_phA_abort;
  logic kg_phA_start;
  logic vf_phA_start;
  logic sg_phA_start;
  logic m_phA_start;
  logic [63:0] kg_phA_msg_len;
  logic [63:0] vf_phA_msg_len;
  logic [63:0] sg_phA_msg_len;
  logic [63:0] m_phA_msg_len;
  logic kg_phA_in_valid;
  logic vf_phA_in_valid;
  logic sg_phA_in_valid;
  logic m_phA_in_valid;
  logic phA_in_ready;
  logic [63:0] kg_phA_in_data;
  logic [63:0] vf_phA_in_data;
  logic [63:0] sg_phA_in_data;
  logic [63:0] m_phA_in_data;
  logic [3:0] kg_phA_in_nbytes;
  logic [3:0] vf_phA_in_nbytes;
  logic [3:0] sg_phA_in_nbytes;
  logic [3:0] m_phA_in_nbytes;
  logic phA_busy;
  logic phA_done;
  logic [511:0] phA_ds;
  logic [255:0] phA_cv1;
  assign m_phA_abort = ({1{sel_kg}} & kg_phA_abort) | ({1{sel_vf}} & vf_phA_abort) | ({1{sel_sg}} & sg_phA_abort);
  assign m_phA_start = ({1{sel_kg}} & kg_phA_start) | ({1{sel_vf}} & vf_phA_start) | ({1{sel_sg}} & sg_phA_start);
  assign m_phA_msg_len = ({64{sel_kg}} & kg_phA_msg_len) | ({64{sel_vf}} & vf_phA_msg_len) | ({64{sel_sg}} & sg_phA_msg_len);
  assign m_phA_in_valid = ({1{sel_kg}} & kg_phA_in_valid) | ({1{sel_vf}} & vf_phA_in_valid) | ({1{sel_sg}} & sg_phA_in_valid);
  assign m_phA_in_data = ({64{sel_kg}} & kg_phA_in_data) | ({64{sel_vf}} & vf_phA_in_data) | ({64{sel_sg}} & sg_phA_in_data);
  assign m_phA_in_nbytes = ({4{sel_kg}} & kg_phA_in_nbytes) | ({4{sel_vf}} & vf_phA_in_nbytes) | ({4{sel_sg}} & sg_phA_in_nbytes);
  ph_engine u_phA (
    .clk(clk), .rst_n(rst_n_s), .abort(m_phA_abort), .start(m_phA_start),
    .msg_len(m_phA_msg_len), .in_valid(m_phA_in_valid), .in_ready(phA_in_ready), .in_data(m_phA_in_data),
    .in_nbytes(m_phA_in_nbytes), .busy(phA_busy), .done(phA_done), .ds(phA_ds),
    .cv1(phA_cv1)
  );
  // phB: ph_engine
  logic kg_phB_abort;
  logic vf_phB_abort;
  logic sg_phB_abort;
  logic m_phB_abort;
  logic kg_phB_start;
  logic vf_phB_start;
  logic sg_phB_start;
  logic m_phB_start;
  logic [63:0] kg_phB_msg_len;
  logic [63:0] vf_phB_msg_len;
  logic [63:0] sg_phB_msg_len;
  logic [63:0] m_phB_msg_len;
  logic kg_phB_in_valid;
  logic vf_phB_in_valid;
  logic sg_phB_in_valid;
  logic m_phB_in_valid;
  logic phB_in_ready;
  logic [63:0] kg_phB_in_data;
  logic [63:0] vf_phB_in_data;
  logic [63:0] sg_phB_in_data;
  logic [63:0] m_phB_in_data;
  logic [3:0] kg_phB_in_nbytes;
  logic [3:0] vf_phB_in_nbytes;
  logic [3:0] sg_phB_in_nbytes;
  logic [3:0] m_phB_in_nbytes;
  logic phB_busy;
  logic phB_done;
  logic [511:0] phB_ds;
  logic [255:0] phB_cv1;
  assign m_phB_abort = ({1{sel_kg}} & kg_phB_abort) | ({1{sel_vf}} & vf_phB_abort) | ({1{sel_sg}} & sg_phB_abort);
  assign m_phB_start = ({1{sel_kg}} & kg_phB_start) | ({1{sel_vf}} & vf_phB_start) | ({1{sel_sg}} & sg_phB_start);
  assign m_phB_msg_len = ({64{sel_kg}} & kg_phB_msg_len) | ({64{sel_vf}} & vf_phB_msg_len) | ({64{sel_sg}} & sg_phB_msg_len);
  assign m_phB_in_valid = ({1{sel_kg}} & kg_phB_in_valid) | ({1{sel_vf}} & vf_phB_in_valid) | ({1{sel_sg}} & sg_phB_in_valid);
  assign m_phB_in_data = ({64{sel_kg}} & kg_phB_in_data) | ({64{sel_vf}} & vf_phB_in_data) | ({64{sel_sg}} & sg_phB_in_data);
  assign m_phB_in_nbytes = ({4{sel_kg}} & kg_phB_in_nbytes) | ({4{sel_vf}} & vf_phB_in_nbytes) | ({4{sel_sg}} & sg_phB_in_nbytes);
  ph_engine #(.FAST(1'b1)) u_phB (
    .clk(clk), .rst_n(rst_n_s), .abort(m_phB_abort), .start(m_phB_start),
    .msg_len(m_phB_msg_len), .in_valid(m_phB_in_valid), .in_ready(phB_in_ready), .in_data(m_phB_in_data),
    .in_nbytes(m_phB_in_nbytes), .busy(phB_busy), .done(phB_done), .ds(phB_ds),
    .cv1(phB_cv1)
  );
  // pe: poly_engine
  logic kg_pe_abort;
  logic vf_pe_abort;
  logic sg_pe_abort;
  logic m_pe_abort;
  logic kg_pe_cmd_valid;
  logic vf_pe_cmd_valid;
  logic sg_pe_cmd_valid;
  logic m_pe_cmd_valid;
  logic pe_cmd_ready;
  logic [3:0] kg_pe_cmd_op;
  logic [3:0] vf_pe_cmd_op;
  logic [3:0] sg_pe_cmd_op;
  logic [3:0] m_pe_cmd_op;
  logic [2:0] kg_pe_cmd_a;
  logic [2:0] vf_pe_cmd_a;
  logic [2:0] sg_pe_cmd_a;
  logic [2:0] m_pe_cmd_a;
  logic [2:0] kg_pe_cmd_b;
  logic [2:0] vf_pe_cmd_b;
  logic [2:0] sg_pe_cmd_b;
  logic [2:0] m_pe_cmd_b;
  logic [2:0] kg_pe_cmd_d;
  logic [2:0] vf_pe_cmd_d;
  logic [2:0] sg_pe_cmd_d;
  logic [2:0] m_pe_cmd_d;
  logic kg_pe_cmd_flag;
  logic vf_pe_cmd_flag;
  logic sg_pe_cmd_flag;
  logic m_pe_cmd_flag;
  logic pe_busy;
  logic pe_inv_fail;
  logic kg_pe_in_valid;
  logic vf_pe_in_valid;
  logic sg_pe_in_valid;
  logic m_pe_in_valid;
  logic pe_in_ready;
  logic [127:0] kg_pe_in_data;
  logic [127:0] vf_pe_in_data;
  logic [127:0] sg_pe_in_data;
  logic [127:0] m_pe_in_data;
  logic kg_pe_a_valid;
  logic vf_pe_a_valid;
  logic sg_pe_a_valid;
  logic m_pe_a_valid;
  logic pe_a_ready;
  logic [71:0] kg_pe_a_data;
  logic [71:0] vf_pe_a_data;
  logic [71:0] sg_pe_a_data;
  logic [71:0] m_pe_a_data;
  logic pe_out_valid;
  logic kg_pe_out_ready;
  logic vf_pe_out_ready;
  logic sg_pe_out_ready;
  logic m_pe_out_ready;
  logic [71:0] pe_out_data;
  logic kg_pe_ld_start;
  logic vf_pe_ld_start;
  logic sg_pe_ld_start;
  logic m_pe_ld_start;
  logic [2:0] kg_pe_ld_buf;
  logic [2:0] vf_pe_ld_buf;
  logic [2:0] sg_pe_ld_buf;
  logic [2:0] m_pe_ld_buf;
  logic pe_ld_busy;
  logic kg_pe_ld_valid;
  logic vf_pe_ld_valid;
  logic sg_pe_ld_valid;
  logic m_pe_ld_valid;
  logic pe_ld_ready;
  logic [127:0] kg_pe_ld_data;
  logic [127:0] vf_pe_ld_data;
  logic [127:0] sg_pe_ld_data;
  logic [127:0] m_pe_ld_data;
  assign m_pe_abort = ({1{sel_kg}} & kg_pe_abort) | ({1{sel_vf}} & vf_pe_abort) | ({1{sel_sg}} & sg_pe_abort);
  assign m_pe_cmd_valid = ({1{sel_kg}} & kg_pe_cmd_valid) | ({1{sel_vf}} & vf_pe_cmd_valid) | ({1{sel_sg}} & sg_pe_cmd_valid);
  assign m_pe_cmd_op = ({4{sel_kg}} & kg_pe_cmd_op) | ({4{sel_vf}} & vf_pe_cmd_op) | ({4{sel_sg}} & sg_pe_cmd_op);
  assign m_pe_cmd_a = ({3{sel_kg}} & kg_pe_cmd_a) | ({3{sel_vf}} & vf_pe_cmd_a) | ({3{sel_sg}} & sg_pe_cmd_a);
  assign m_pe_cmd_b = ({3{sel_kg}} & kg_pe_cmd_b) | ({3{sel_vf}} & vf_pe_cmd_b) | ({3{sel_sg}} & sg_pe_cmd_b);
  assign m_pe_cmd_d = ({3{sel_kg}} & kg_pe_cmd_d) | ({3{sel_vf}} & vf_pe_cmd_d) | ({3{sel_sg}} & sg_pe_cmd_d);
  assign m_pe_cmd_flag = ({1{sel_kg}} & kg_pe_cmd_flag) | ({1{sel_vf}} & vf_pe_cmd_flag) | ({1{sel_sg}} & sg_pe_cmd_flag);
  assign m_pe_in_valid = ({1{sel_kg}} & kg_pe_in_valid) | ({1{sel_vf}} & vf_pe_in_valid) | ({1{sel_sg}} & sg_pe_in_valid);
  assign m_pe_in_data = ({128{sel_kg}} & kg_pe_in_data) | ({128{sel_vf}} & vf_pe_in_data) | ({128{sel_sg}} & sg_pe_in_data);
  assign m_pe_a_valid = ({1{sel_kg}} & kg_pe_a_valid) | ({1{sel_vf}} & vf_pe_a_valid) | ({1{sel_sg}} & sg_pe_a_valid);
  assign m_pe_a_data = ({72{sel_kg}} & kg_pe_a_data) | ({72{sel_vf}} & vf_pe_a_data) | ({72{sel_sg}} & sg_pe_a_data);
  assign m_pe_out_ready = ({1{sel_kg}} & kg_pe_out_ready) | ({1{sel_vf}} & vf_pe_out_ready) | ({1{sel_sg}} & sg_pe_out_ready);
  assign m_pe_ld_start = ({1{sel_kg}} & kg_pe_ld_start) | ({1{sel_vf}} & vf_pe_ld_start) | ({1{sel_sg}} & sg_pe_ld_start);
  assign m_pe_ld_buf = ({3{sel_kg}} & kg_pe_ld_buf) | ({3{sel_vf}} & vf_pe_ld_buf) | ({3{sel_sg}} & sg_pe_ld_buf);
  assign m_pe_ld_valid = ({1{sel_kg}} & kg_pe_ld_valid) | ({1{sel_vf}} & vf_pe_ld_valid) | ({1{sel_sg}} & sg_pe_ld_valid);
  assign m_pe_ld_data = ({128{sel_kg}} & kg_pe_ld_data) | ({128{sel_vf}} & vf_pe_ld_data) | ({128{sel_sg}} & sg_pe_ld_data);
  poly_engine u_pe (
    .clk(clk), .rst_n(rst_n_s), .mode(mode_q), .abort(m_pe_abort),
    .cmd_valid(m_pe_cmd_valid), .cmd_ready(pe_cmd_ready), .cmd_op(m_pe_cmd_op), .cmd_a(m_pe_cmd_a),
    .cmd_b(m_pe_cmd_b), .cmd_d(m_pe_cmd_d), .cmd_flag(m_pe_cmd_flag), .busy(pe_busy),
    .inv_fail(pe_inv_fail), .in_valid(m_pe_in_valid), .in_ready(pe_in_ready), .in_data(m_pe_in_data),
    .a_valid(m_pe_a_valid), .a_ready(pe_a_ready), .a_data(m_pe_a_data), .out_valid(pe_out_valid),
    .out_ready(m_pe_out_ready), .out_data(pe_out_data), .ld_start(m_pe_ld_start), .ld_buf(m_pe_ld_buf),
    .ld_busy(pe_ld_busy), .ld_valid(m_pe_ld_valid), .ld_ready(pe_ld_ready), .ld_data(m_pe_ld_data)
  );
  // a0u: a0_unpack
  logic kg_a0u_abort;
  logic vf_a0u_abort;
  logic sg_a0u_abort;
  logic m_a0u_abort;
  logic kg_a0u_start;
  logic vf_a0u_start;
  logic sg_a0u_start;
  logic m_a0u_start;
  logic kg_a0u_in_valid;
  logic vf_a0u_in_valid;
  logic sg_a0u_in_valid;
  logic m_a0u_in_valid;
  logic a0u_in_ready;
  logic [63:0] kg_a0u_in_data;
  logic [63:0] vf_a0u_in_data;
  logic [63:0] sg_a0u_in_data;
  logic [63:0] m_a0u_in_data;
  logic a0u_out_valid;
  logic kg_a0u_out_ready;
  logic vf_a0u_out_ready;
  logic sg_a0u_out_ready;
  logic m_a0u_out_ready;
  logic [71:0] a0u_out_data;
  logic a0u_done;
  logic a0u_busy;
  assign m_a0u_abort = ({1{sel_kg}} & kg_a0u_abort) | ({1{sel_vf}} & vf_a0u_abort) | ({1{sel_sg}} & sg_a0u_abort);
  assign m_a0u_start = ({1{sel_kg}} & kg_a0u_start) | ({1{sel_vf}} & vf_a0u_start) | ({1{sel_sg}} & sg_a0u_start);
  assign m_a0u_in_valid = ({1{sel_kg}} & kg_a0u_in_valid) | ({1{sel_vf}} & vf_a0u_in_valid) | ({1{sel_sg}} & sg_a0u_in_valid);
  assign m_a0u_in_data = ({64{sel_kg}} & kg_a0u_in_data) | ({64{sel_vf}} & vf_a0u_in_data) | ({64{sel_sg}} & sg_a0u_in_data);
  assign m_a0u_out_ready = ({1{sel_kg}} & kg_a0u_out_ready) | ({1{sel_vf}} & vf_a0u_out_ready) | ({1{sel_sg}} & sg_a0u_out_ready);
  a0_unpack u_a0u (
    .clk(clk), .rst_n(rst_n_s), .mode(mode_q), .abort(m_a0u_abort),
    .start(m_a0u_start), .in_valid(m_a0u_in_valid), .in_ready(a0u_in_ready), .in_data(m_a0u_in_data),
    .out_valid(a0u_out_valid), .out_ready(m_a0u_out_ready), .out_data(a0u_out_data), .done(a0u_done),
    .busy(a0u_busy)
  );
  // a1g: a1_gen
  logic kg_a1g_abort;
  logic vf_a1g_abort;
  logic sg_a1g_abort;
  logic m_a1g_abort;
  logic kg_a1g_start;
  logic vf_a1g_start;
  logic sg_a1g_start;
  logic m_a1g_start;
  logic kg_a1g_in_valid;
  logic vf_a1g_in_valid;
  logic sg_a1g_in_valid;
  logic m_a1g_in_valid;
  logic [255:0] kg_a1g_in_data;
  logic [255:0] vf_a1g_in_data;
  logic [255:0] sg_a1g_in_data;
  logic [255:0] m_a1g_in_data;
  logic [4:0] a1g_credit;
  logic a1g_need_block;
  logic a1g_a_valid;
  logic kg_a1g_a_ready;
  logic vf_a1g_a_ready;
  logic sg_a1g_a_ready;
  logic m_a1g_a_ready;
  logic [71:0] a1g_a_data;
  logic a1g_done;
  logic a1g_busy;
  assign m_a1g_abort = ({1{sel_kg}} & kg_a1g_abort) | ({1{sel_vf}} & vf_a1g_abort) | ({1{sel_sg}} & sg_a1g_abort);
  assign m_a1g_start = ({1{sel_kg}} & kg_a1g_start) | ({1{sel_vf}} & vf_a1g_start) | ({1{sel_sg}} & sg_a1g_start);
  assign m_a1g_in_valid = ({1{sel_kg}} & kg_a1g_in_valid) | ({1{sel_vf}} & vf_a1g_in_valid) | ({1{sel_sg}} & sg_a1g_in_valid);
  assign m_a1g_in_data = ({256{sel_kg}} & kg_a1g_in_data) | ({256{sel_vf}} & vf_a1g_in_data) | ({256{sel_sg}} & sg_a1g_in_data);
  assign m_a1g_a_ready = ({1{sel_kg}} & kg_a1g_a_ready) | ({1{sel_vf}} & vf_a1g_a_ready) | ({1{sel_sg}} & sg_a1g_a_ready);
  a1_gen u_a1g (
    .clk(clk), .rst_n(rst_n_s), .mode(mode_q), .abort(m_a1g_abort),
    .start(m_a1g_start), .in_valid(m_a1g_in_valid), .in_data(m_a1g_in_data), .credit(a1g_credit),
    .need_block(a1g_need_block), .a_valid(a1g_a_valid), .a_ready(m_a1g_a_ready), .a_data(a1g_a_data),
    .done(a1g_done), .busy(a1g_busy)
  );
  // chal: chal_sampler
  logic kg_chal_abort;
  logic vf_chal_abort;
  logic sg_chal_abort;
  logic m_chal_abort;
  logic kg_chal_start;
  logic vf_chal_start;
  logic sg_chal_start;
  logic m_chal_start;
  logic kg_chal_in_valid;
  logic vf_chal_in_valid;
  logic sg_chal_in_valid;
  logic m_chal_in_valid;
  logic [255:0] kg_chal_in_data;
  logic [255:0] vf_chal_in_data;
  logic [255:0] sg_chal_in_data;
  logic [255:0] m_chal_in_data;
  logic [4:0] chal_credit;
  logic chal_need_block;
  logic chal_busy;
  logic chal_done;
  logic [1023:0] chal_c_vec;
  assign m_chal_abort = ({1{sel_kg}} & kg_chal_abort) | ({1{sel_vf}} & vf_chal_abort) | ({1{sel_sg}} & sg_chal_abort);
  assign m_chal_start = ({1{sel_kg}} & kg_chal_start) | ({1{sel_vf}} & vf_chal_start) | ({1{sel_sg}} & sg_chal_start);
  assign m_chal_in_valid = ({1{sel_kg}} & kg_chal_in_valid) | ({1{sel_vf}} & vf_chal_in_valid) | ({1{sel_sg}} & sg_chal_in_valid);
  assign m_chal_in_data = ({256{sel_kg}} & kg_chal_in_data) | ({256{sel_vf}} & vf_chal_in_data) | ({256{sel_sg}} & sg_chal_in_data);
  chal_sampler u_chal (
    .clk(clk), .rst_n(rst_n_s), .mode(mode_q), .abort(m_chal_abort),
    .start(m_chal_start), .in_valid(m_chal_in_valid), .in_data(m_chal_in_data), .credit(chal_credit),
    .need_block(chal_need_block), .busy(chal_busy), .done(chal_done), .c_vec(chal_c_vec)
  );
  // fpu: fp_unit
  logic kg_fpu_abort;
  logic vf_fpu_abort;
  logic sg_fpu_abort;
  logic m_fpu_abort;
  logic kg_fpu_start;
  logic vf_fpu_start;
  logic sg_fpu_start;
  logic m_fpu_start;
  logic kg_fpu_vmode;
  logic vf_fpu_vmode;
  logic sg_fpu_vmode;
  logic m_fpu_vmode;
  logic kg_fpu_row;
  logic vf_fpu_row;
  logic sg_fpu_row;
  logic m_fpu_row;
  logic fpu_busy;
  logic fpu_done;
  logic kg_fpu_in_valid;
  logic vf_fpu_in_valid;
  logic sg_fpu_in_valid;
  logic m_fpu_in_valid;
  logic fpu_in_ready;
  logic [71:0] kg_fpu_in_data;
  logic [71:0] vf_fpu_in_data;
  logic [71:0] sg_fpu_in_data;
  logic [71:0] m_fpu_in_data;
  logic fpu_y_ce;
  logic [2:0] fpu_y_poly;
  logic [7:0] fpu_y_addr;
  logic [127:0] kg_fpu_y_rdata;
  logic [127:0] vf_fpu_y_rdata;
  logic [127:0] sg_fpu_y_rdata;
  logic [127:0] m_fpu_y_rdata;
  logic fpu_w_we;
  logic fpu_w_poly;
  logic [7:0] fpu_w_addr;
  logic [127:0] fpu_w_wdata;
  logic [1023:0] kg_fpu_c_vec;
  logic [1023:0] vf_fpu_c_vec;
  logic [1023:0] sg_fpu_c_vec;
  logic [1023:0] m_fpu_c_vec;
  logic fpu_hb_rd_en;
  logic [8:0] fpu_hb_rd_addr;
  logic [43:0] kg_fpu_hb_rd_data;
  logic [43:0] vf_fpu_hb_rd_data;
  logic [43:0] sg_fpu_hb_rd_data;
  logic [43:0] m_fpu_hb_rd_data;
  logic fpu_hbo_valid;
  logic kg_fpu_hbo_ready;
  logic vf_fpu_hbo_ready;
  logic sg_fpu_hbo_ready;
  logic m_fpu_hbo_ready;
  logic [63:0] fpu_hbo_data;
  logic [3:0] fpu_hbo_nbytes;
  assign m_fpu_abort = ({1{sel_kg}} & kg_fpu_abort) | ({1{sel_vf}} & vf_fpu_abort) | ({1{sel_sg}} & sg_fpu_abort);
  assign m_fpu_start = ({1{sel_kg}} & kg_fpu_start) | ({1{sel_vf}} & vf_fpu_start) | ({1{sel_sg}} & sg_fpu_start);
  assign m_fpu_vmode = ({1{sel_kg}} & kg_fpu_vmode) | ({1{sel_vf}} & vf_fpu_vmode) | ({1{sel_sg}} & sg_fpu_vmode);
  assign m_fpu_row = ({1{sel_kg}} & kg_fpu_row) | ({1{sel_vf}} & vf_fpu_row) | ({1{sel_sg}} & sg_fpu_row);
  assign m_fpu_in_valid = ({1{sel_kg}} & kg_fpu_in_valid) | ({1{sel_vf}} & vf_fpu_in_valid) | ({1{sel_sg}} & sg_fpu_in_valid);
  assign m_fpu_in_data = ({72{sel_kg}} & kg_fpu_in_data) | ({72{sel_vf}} & vf_fpu_in_data) | ({72{sel_sg}} & sg_fpu_in_data);
  assign m_fpu_y_rdata = ({128{sel_kg}} & kg_fpu_y_rdata) | ({128{sel_vf}} & vf_fpu_y_rdata) | ({128{sel_sg}} & sg_fpu_y_rdata);
  assign m_fpu_c_vec = ({1024{sel_kg}} & kg_fpu_c_vec) | ({1024{sel_vf}} & vf_fpu_c_vec) | ({1024{sel_sg}} & sg_fpu_c_vec);
  assign m_fpu_hb_rd_data = ({44{sel_kg}} & kg_fpu_hb_rd_data) | ({44{sel_vf}} & vf_fpu_hb_rd_data) | ({44{sel_sg}} & sg_fpu_hb_rd_data);
  assign m_fpu_hbo_ready = ({1{sel_kg}} & kg_fpu_hbo_ready) | ({1{sel_vf}} & vf_fpu_hbo_ready) | ({1{sel_sg}} & sg_fpu_hbo_ready);
  fp_unit u_fpu (
    .clk(clk), .rst_n(rst_n_s), .mode(mode_q), .abort(m_fpu_abort),
    .start(m_fpu_start), .vmode(m_fpu_vmode), .row(m_fpu_row), .busy(fpu_busy),
    .done(fpu_done), .in_valid(m_fpu_in_valid), .in_ready(fpu_in_ready), .in_data(m_fpu_in_data),
    .y_ce(fpu_y_ce), .y_poly(fpu_y_poly), .y_addr(fpu_y_addr), .y_rdata(m_fpu_y_rdata),
    .w_we(fpu_w_we), .w_poly(fpu_w_poly), .w_addr(fpu_w_addr), .w_wdata(fpu_w_wdata),
    .c_vec(m_fpu_c_vec), .hb_rd_en(fpu_hb_rd_en), .hb_rd_addr(fpu_hb_rd_addr), .hb_rd_data(m_fpu_hb_rd_data),
    .hbo_valid(fpu_hbo_valid), .hbo_ready(m_fpu_hbo_ready), .hbo_data(fpu_hbo_data), .hbo_nbytes(fpu_hbo_nbytes)
  );  // END GENERATED BUNDLE

  // ------------------------------------------------------------------ farm output catcher (KeyGen/Verify)
  logic [255:0] fhold;
  always_ff @(posedge clk)
    if (farm_out_valid & farm_out_user[7] & (sel_kg | sel_vf)) fhold <= farm_out_data;

  // ------------------------------------------------------------------ sequencers
  kg_seq u_kg (.*, .rst_n(rst_n_s));
  vf_seq u_vf (.*, .rst_n(rst_n_s));
  sg_sub u_sg (.*, .rst_n(rst_n_s));
endmodule
