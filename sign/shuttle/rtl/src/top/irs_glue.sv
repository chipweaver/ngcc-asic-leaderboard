// irs_glue: IRS units (uval, irs_crt, irs_rec) and their glue.
//  - G stream: on gstream, irs_rec init, then G1/G2 rows from ystore slots KVEC/KVEC+1 are paired
//    coefficient by coefficient through irs_crt into irs_rec (d = 0..n-1); gdone afterwards.
//  - positions: chal_sampler stream -> irs_rec and posmem[k] = j_k (accepted only after this
//    attempt's irs_rec init); crdy after the last one.
//  - TREAD: for k < TAU: READ(T1, j_k), READ(T2, j_k) on the PE -> irs_crt -> tmem[k] = T(j_k).
//  - base server: irs_rec base_req k -> {tmem[k], y_0[j_k]} (y_0 from ystore slot 0, bit 15 is a flag).
//  - f' -> fneg[k]; fdone after irs_rec done.
//  - CPR: c' rows (16 x 2-bit) from posmem/fneg for the PE LOAD of c'.
module irs_glue
  import shuttle_pkg::*;
  import top_pkg::*;
(
  input  logic         clk,
  input  logic         rst_n,
  input  logic [1:0]   lvl,
  input  logic         att_clr,        // attempt start: clear position/recurrence state
  // G stream
  input  logic         gstream,
  output logic         gdone,
  // ystore client
  output logic         ys_req,
  output logic [8:0]   ys_addr,
  input  logic         ys_gnt,
  input  logic         ys_rvalid,
  input  logic [255:0] ys_rdata,
  // challenge positions
  input  logic         pos_valid,
  input  logic [6:0]   pos_k,
  input  logic [9:0]   pos_j,
  input  logic         pos_last,
  output logic         pos_ready,
  output logic         crdy,
  // TREAD
  input  logic         tread_go,
  input  logic [4:0]   tread_b1,
  input  logic [4:0]   tread_b2,
  output logic         tread_busy,
  output logic         irs_cmd_valid,
  output logic [4:0]   irs_cmd_buf,
  output logic [1:0]   irs_cmd_pc,
  output logic [9:0]   irs_cmd_idx,
  input  logic         irs_cmd_ready,
  input  logic         pe_rd_valid,
  input  logic [15:0]  pe_rd_data,
  // c' rows
  input  logic         cp_go,
  input  logic [1023:0] cbits,         // challenge bitmap (positions of c')
  output logic         cp_valid,
  input  logic         cp_ready,
  output logic [31:0]  cp_data,
  // recurrence results
  output logic [127:0] fneg,
  output logic         fdone,
  output logic         rec_busy,
  // uval / farm
  input  logic         uval_start,
  input  logic         blk_valid,
  input  logic [2:0]   blk_ctx,
  input  logic [255:0] blk_data,
  input  logic [5:0]   blk_nbytes,
  input  logic         blk_gen_last,
  output logic         uval_credit,
  output logic         uval_stop,
  output logic         uval_busy
);
  logic [6:0] tau;
  logic [6:0] rows;
  assign tau  = 7'(f_tau(lvl));
  assign rows = 7'(f_rows(lvl));

  function automatic logic [8:0] sbase(input logic [3:0] s, input logic [1:0] l);
    case (l)
      2'd0:    return {1'b0, s, 4'd0};
      2'd1:    return {s, 5'd0};
      default: return {s[2:0], 6'd0};
    endcase
  endfunction

  // ================================================================ units
  logic        rec_init, rec_start;
  logic        g_valid;
  logic signed [31:0] g_data;
  logic        rec_pos_valid;
  logic        base_req, base_valid;
  logic [6:0]  base_req_k;
  logic signed [31:0] base_t;
  logic signed [15:0] base_y0;
  logic        w_rd_en, w_rd_gnt;
  logic [6:0]  w_rd_addr;
  logic [26:0] w_rd_data;
  logic [7:0]  w_count;
  logic        f_valid, f_neg_o, rec_done;
  logic [6:0]  f_k;

  uval #(.CTX_ID(3'd7)) u_uval (
    .clk, .rst_n, .lvl, .start(uval_start),
    .blk_valid, .blk_ctx, .blk_data, .blk_nbytes, .blk_gen_last,
    .credit_inc(uval_credit), .ctx_stop(uval_stop),
    .w_rd_en, .w_rd_addr, .w_rd_gnt, .w_rd_data, .w_count,
    .busy(uval_busy), .done());

  irs_rec u_rec (
    .clk, .rst_n, .lvl, .init(rec_init),
    .g_valid, .g_data,
    .pos_valid(rec_pos_valid), .pos_data(pos_j),
    .start(rec_start), .base_req, .base_req_k, .base_valid, .base_t, .base_y0,
    .w_rd_en, .w_rd_addr, .w_rd_gnt, .w_rd_data, .w_count,
    .f_valid, .f_k, .f_neg(f_neg_o), .busy(rec_busy), .done(rec_done));

  logic        crt_in_v;
  logic [15:0] crt_r1, crt_r2;
  logic        crt_out_v;
  logic signed [31:0] crt_x;
  irs_crt #(.TW(1)) u_crt (
    .clk, .rst_n, .in_valid(crt_in_v), .in_r1(crt_r1), .in_r2(crt_r2), .in_tag(1'b0),
    .out_valid(crt_out_v), .out_x(crt_x), .out_tag());

  // ================================================================ memories
  logic        pm_en, pm_we;
  logic [6:0]  pm_addr;
  logic [31:0] pm_wdata, pm_rdata;
  sram_1rw_128x32 u_posmem (.clk, .en(pm_en), .we(pm_we), .wmask(32'h0000_03FF), .addr(pm_addr),
                            .wdata(pm_wdata), .rdata(pm_rdata));
  logic        tm_en, tm_we;
  logic [6:0]  tm_addr;
  logic [31:0] tm_wdata, tm_rdata;
  sram_1rw_128x32 u_tmem (.clk, .en(tm_en), .we(tm_we), .wmask(32'hFFFF_FFFF), .addr(tm_addr),
                          .wdata(tm_wdata), .rdata(tm_rdata));

  // ================================================================ G stream
  typedef enum logic [2:0] {G_IDLE, G_R1, G_R2, G_W2, G_FEED} gst_t;
  gst_t         gs;
  logic [6:0]   g_row;
  logic [1:0]   g_q;          // quarter of the row being fed
  logic [2:0]   g_c;
  logic [63:0]  g1_q, g2_q;   // G1 / G2 coefficients 4*g_q .. 4*g_q+3
  logic [10:0]  g_out;        // CRT outputs delivered
  logic         g_mode;       // irs_crt owned by the G stream
  logic         init_done;    // irs_rec init issued, positions may be loaded

  // ================================================================ TREAD
  typedef enum logic [2:0] {T_IDLE, T_PM, T_PMW, T_RD1, T_RD2} tst_t;
  tst_t        ts;
  logic [6:0]  t_k;
  logic [9:0]  t_j;
  logic [6:0]  t_cnt;         // T values written to tmem
  logic        rd_half;
  logic [15:0] rd_r1;
  logic        t_wr_v;
  logic [31:0] t_wr_d;

  // ================================================================ base server
  typedef enum logic [2:0] {B_IDLE, B_RD, B_WAIT, B_YR, B_YW} bst_t;
  bst_t        bs;
  logic [6:0]  bq [2];
  logic [1:0]  bq_n;
  logic [31:0] b_t;
  logic [9:0]  b_j;
  logic        rec_started;

  // ================================================================ CPR
  typedef enum logic [2:0] {C_IDLE, C_EMIT} cst_t;
  cst_t        cs;
  logic [6:0]  c_r;
  logic [6:0]  c_rk;          // rank (set bits of the bitmap) below row c_r

  // posmem port: chal writes > TREAD > base server > CPR
  logic pm_pos, pm_tr, pm_bs, pm_cp;
  assign pos_ready     = init_done && !crdy;
  assign rec_pos_valid = pos_valid && pos_ready;
  assign pm_pos = rec_pos_valid;
  assign pm_tr  = !pm_pos && (ts == T_PM);
  assign pm_bs  = !pm_pos && !pm_tr && (bs == B_RD) && (t_cnt > bq[0]) && !t_wr_v;
  assign pm_cp  = 1'b0;   // CPR rows are built from the bitmap (no posmem reads)
  // c' row c_r: bit k of the bitmap row, sign = fneg[rank], rank = c_rk + #set bits below k.
  // The bitmap row and fneg[c_rk +: 16] are registered one row ahead (loaded at cp_go and with
  // each accepted row), so cp_data comes from a short prefix-count select (it feeds pe_ldsrc ob).
  logic [15:0]  c_fs;      // fneg[c_rk +: 16]
  logic [15:0]  c_bm;      // cbits row c_r
  logic [31:0]  c_rowc;
  logic [4:0]   c_pc;
  logic [6:0]   c_rn, c_rkn;
  assign c_rn  = (cs == C_IDLE) ? 7'd0 : c_r + 7'd1;
  assign c_rkn = (cs == C_IDLE) ? 7'd0 : c_rk + {2'd0, c_pc};
  always_ff @(posedge clk) begin
    if ((cs == C_IDLE && cp_go) || (cs == C_EMIT && cp_ready)) begin
      c_bm <= cbits[{c_rn[5:0], 4'd0} +: 16];
      c_fs <= 16'({16'd0, fneg} >> c_rkn);
    end
  end
  always_comb begin
    logic [4:0] pre;
    pre = '0; c_rowc = '0;
    for (int k = 0; k < 16; k++) begin
      if (c_bm[k]) c_rowc[2*k +: 2] = c_fs[pre[3:0]] ? 2'b11 : 2'b01;
      pre = pre + {4'd0, c_bm[k]};
    end
    c_pc = pre;
  end
  always_comb begin
    pm_en    = pm_pos | pm_tr | pm_bs | pm_cp;
    pm_we    = pm_pos;
    pm_addr  = pm_pos ? pos_k : pm_tr ? t_k : bq[0];
    pm_wdata = {22'd0, pos_j};
  end
  // tmem port: TREAD writes > base server reads
  assign tm_en    = t_wr_v || pm_bs;
  assign tm_we    = t_wr_v;
  assign tm_addr  = t_wr_v ? t_cnt : bq[0];
  assign tm_wdata = t_wr_d;

  // CRT input mux
  always_comb begin
    crt_in_v = 1'b0; crt_r1 = g1_q[16*g_c[1:0] +: 16]; crt_r2 = g2_q[16*g_c[1:0] +: 16];
    if (gs == G_FEED) crt_in_v = 1'b1;
    else if (!g_mode && pe_rd_valid && rd_half) begin
      crt_in_v = 1'b1; crt_r1 = rd_r1; crt_r2 = pe_rd_data;
    end
  end
  assign g_valid = g_mode && crt_out_v;
  assign g_data  = crt_x;

  // TREAD PE commands
  always_comb begin
    irs_cmd_valid = (ts == T_RD1) || (ts == T_RD2);
    irs_cmd_buf   = (ts == T_RD1) ? tread_b1 : tread_b2;
    irs_cmd_pc    = (ts == T_RD1) ? 2'd2 : 2'd1;
    irs_cmd_idx   = t_j;
  end
  assign tread_busy = (ts != T_IDLE);

  // ystore port: G stream rows, base server y0 rows (never at the same time)
  always_comb begin
    ys_req = 1'b0; ys_addr = '0;
    if (gs == G_R1) begin ys_req = 1'b1; ys_addr = sbase(4'(f_kvec(lvl)), lvl) + {2'd0, g_row}; end
    else if (gs == G_R2) begin ys_req = 1'b1; ys_addr = sbase(4'(f_kvec(lvl) + 1), lvl) + {2'd0, g_row}; end
    else if (bs == B_YR) begin ys_req = 1'b1; ys_addr = sbase(4'd0, lvl) + {3'd0, b_j[9:4]}; end
  end

  assign base_t = b_t;
  always_comb begin
    logic [15:0] y16;
    y16 = ys_rdata[16*b_j[3:0] +: 16];
    base_y0 = 16'($signed(y16[14:0]));
  end
  assign base_valid = (bs == B_YW) && ys_rvalid;

  assign cp_valid = (cs == C_EMIT);
  assign cp_data  = c_rowc;

  logic bpush, bpop;
  assign bpush = base_req;
  assign bpop  = (bs == B_YW) && ys_rvalid;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      gs <= G_IDLE; g_row <= '0; g_q <= '0; g_c <= '0; g_out <= '0; g_mode <= 1'b0; gdone <= 1'b0;
      init_done <= 1'b0; crdy <= 1'b0; rec_init <= 1'b0; rec_start <= 1'b0; fdone <= 1'b0;
      rec_started <= 1'b0;
      ts <= T_IDLE; t_k <= '0; t_cnt <= '0; rd_half <= 1'b0; t_wr_v <= 1'b0; t_j <= '0;
      bs <= B_IDLE; bq_n <= '0; b_j <= '0;
      cs <= C_IDLE; c_r <= '0; c_rk <= '0;
      fneg <= '0;
    end else begin
      rec_init  <= 1'b0;
      rec_start <= 1'b0;
      if (att_clr) begin
        crdy <= 1'b0; fdone <= 1'b0; t_cnt <= '0; rec_started <= 1'b0; gdone <= 1'b0;
      end
      // ---------------- G stream ----------------
      case (gs)
        G_IDLE: if (gstream) begin
          gs <= G_R1; g_row <= '0; g_q <= '0; g_out <= '0; g_mode <= 1'b1; gdone <= 1'b0;
          rec_init <= 1'b1; init_done <= 1'b1;
        end
        G_R1: if (ys_gnt) gs <= G_R2;
        G_R2: begin
          if (ys_rvalid) g1_q <= ys_rdata[64*g_q +: 64];
          if (ys_gnt) gs <= G_W2;
        end
        G_W2: if (ys_rvalid) begin g2_q <= ys_rdata[64*g_q +: 64]; gs <= G_FEED; g_c <= '0; end
        G_FEED: begin
          g_c <= g_c + 3'd1;
          if (g_c == 3'd3) begin
            g_q <= g_q + 2'd1;
            if (g_q == 2'd3) begin
              g_row <= g_row + 7'd1;
              gs <= (g_row + 7'd1 == rows) ? G_IDLE : G_R1;
            end else gs <= G_R1;
          end
        end
        default: gs <= G_IDLE;
      endcase
      if (g_mode && crt_out_v) begin
        g_out <= g_out + 11'd1;
        if (g_out + 11'd1 == 11'(f_n(lvl))) begin g_mode <= 1'b0; gdone <= 1'b1; end
      end
      // ---------------- positions / recurrence ----------------
      if (rec_pos_valid && pos_last) begin crdy <= 1'b1; init_done <= 1'b0; end
      if (crdy && gdone && !rec_busy && !rec_started && !att_clr) begin
        rec_start <= 1'b1; rec_started <= 1'b1;
      end
      if (rec_done) fdone <= 1'b1;
      if (f_valid) fneg[f_k] <= f_neg_o;
      // ---------------- TREAD ----------------
      case (ts)
        T_IDLE: if (tread_go) begin ts <= T_PM; t_k <= '0; rd_half <= 1'b0; end
        T_PM:   if (pm_tr) ts <= T_PMW;
        T_PMW:  begin t_j <= pm_rdata[9:0]; ts <= T_RD1; end
        T_RD1:  if (irs_cmd_ready) ts <= T_RD2;
        T_RD2:  if (irs_cmd_ready) begin
          t_k <= t_k + 7'd1;
          ts <= (t_k + 7'd1 == tau) ? T_IDLE : T_PM;
        end
        default: ts <= T_IDLE;
      endcase
      if (!g_mode && pe_rd_valid) begin
        rd_half <= !rd_half;
        if (!rd_half) rd_r1 <= pe_rd_data;
      end
      t_wr_v <= !g_mode && crt_out_v;
      t_wr_d <= crt_x;
      if (t_wr_v) t_cnt <= t_cnt + 7'd1;
      // ---------------- base server ----------------
      case ({bpush, bpop})
        2'b10: begin
          if (bq_n == 2'd0) bq[0] <= base_req_k; else bq[1] <= base_req_k;
          bq_n <= bq_n + 2'd1;
        end
        2'b01: begin bq[0] <= bq[1]; bq_n <= bq_n - 2'd1; end
        2'b11: begin
          if (bq_n == 2'd1) bq[0] <= base_req_k;
          else begin bq[0] <= bq[1]; bq[1] <= base_req_k; end
        end
        default: ;
      endcase
      case (bs)
        B_IDLE: if (bq_n != 2'd0) bs <= B_RD;
        B_RD:   if (pm_bs) bs <= B_WAIT;
        B_WAIT: begin b_t <= tm_rdata; b_j <= pm_rdata[9:0]; bs <= B_YR; end
        B_YR:   if (ys_gnt) bs <= B_YW;
        B_YW:   if (ys_rvalid) bs <= B_IDLE;
        default: bs <= B_IDLE;
      endcase
      // ---------------- CPR ----------------
      case (cs)
        C_IDLE: if (cp_go) begin cs <= C_EMIT; c_r <= '0; c_rk <= '0; end
        C_EMIT: if (cp_ready) begin
          c_r  <= c_r + 7'd1;
          c_rk <= c_rkn;
          cs   <= (c_r + 7'd1 == rows) ? C_IDLE : C_EMIT;
        end
        default: cs <= C_IDLE;
      endcase
    end
  end

  logic unused;
  assign unused = ^{base_y0[15], w_count[7], c_r[6], c_rn[6]};

`ifndef SYNTHESIS
  // the registered bitmap row / fneg window must equal the direct values while a row is offered
  always_ff @(posedge clk) begin
    if (cs == C_EMIT && (c_bm !== cbits[{c_r[5:0], 4'd0} +: 16] ||
                         c_fs !== 16'({16'd0, fneg} >> c_rk)))
      $error("irs_glue: CPR row registers differ from cbits/fneg");
  end
`endif
endmodule
