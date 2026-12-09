// irs_rec: IRS recurrence (D5).
//   t_m = base_m + sum_{k<m} f'_k G(j_m - j_k),  base_m = alpha1*y0[j_m] + T(j_m)
//   m* = max m in [0,29] with m(2|t_m| + m V) <= W_m, V = alpha1^2 + G(0)
//   f'_m = -1  iff  (m* odd) XOR (t_m <= 0)          (== reference R_transition)
//
// Evaluation order ("pull" form with a deferred last term, equivalent to the push form):
//   the sweep engine computes, for target m, acc_m = sum_{k<=m-2} f'_k G(j_m-j_k) and
//   gl_m = G(j_m - j_{m-1}) reading two G values per cycle (two gtab copies) with position
//   pairs (j_2w, j_2w+1) from one posram word per cycle; it only needs f'_0..f'_{m-2}, so the
//   sweep for m+1 runs while the decision for m is in flight. The decision engine forms
//   t_m = base_m + acc_m +- gl_m (sign f'_{m-1}) and finds m* with a 5-step greedy bit search
//   using only shifts and adds. Cycles start->done ~ TAU^2/4 + 4*TAU.
//
// Storage: gtab0/gtab1 = sram_1rw_1024x32 (G(d) at address d, both written at load),
//          posram      = sram_1rw_128x32 (word w = {j_2w+1 [25:16], j_2w [9:0]}),
//          f' bits in flops. No per-position accumulators are stored.
//
// Interfaces
//   init        : pulse, clears the load counters (lvl sampled). Then, in any order:
//   g_valid/g_data   : G(d) for d = 0..n-1 in order (CRT output, |G| < 2^23).
//   pos_valid/pos_data: j_k for k = 0..TAU-1 in ascending order.
//   start       : pulse, runs the recurrence (after both loads are complete).
//   base_req/base_req_k : credit pulse; for each pulse the provider returns ONE record
//                 {base_t = T(j_k), base_y0 = y0[j_k]} on base_valid, in k order, any latency.
//                 At most 2 records are outstanding.
//   w_rd_*      : W_k fetch from uval (w_rd_en/addr, granted by w_rd_gnt, data the next cycle);
//                 W_k is fetched only once w_count > k.
//   f_valid/f_k/f_neg : one pulse per k in order, f_neg = 1 iff f'_k = -1.
//   done        : pulse after the last f'.
module irs_rec (
  input  logic               clk,
  input  logic               rst_n,
  input  logic [1:0]         lvl,
  input  logic               init,
  // G table load
  input  logic               g_valid,
  input  logic signed [31:0] g_data,
  // position load
  input  logic               pos_valid,
  input  logic [9:0]         pos_data,
  // run
  input  logic               start,
  output logic               base_req,
  output logic [6:0]         base_req_k,
  input  logic               base_valid,
  input  logic signed [31:0] base_t,
  input  logic signed [15:0] base_y0,
  output logic               w_rd_en,
  output logic [6:0]         w_rd_addr,
  input  logic               w_rd_gnt,
  input  logic [26:0]        w_rd_data,
  input  logic [7:0]         w_count,
  output logic               f_valid,
  output logic [6:0]         f_k,
  output logic               f_neg,
  output logic               busy,
  output logic               done
);
  // ------------------------------------------------------------------
  // level constants
  // ------------------------------------------------------------------
  logic [1:0]  lvl_r;
  logic [6:0]  tau;
  logic [7:0]  alpha1;
  logic [14:0] alpha1sq;
  always_comb begin
    case (lvl_r)
      2'd0:    begin tau = 7'd42;  alpha1 = 8'd90;  alpha1sq = 15'd8100;  end
      2'd1:    begin tau = 7'd58;  alpha1 = 8'd135; alpha1sq = 15'd18225; end
      default: begin tau = 7'd115; alpha1 = 8'd144; alpha1sq = 15'd20736; end
    endcase
  end

  localparam logic [1:0] K_NONE = 2'd0, K_ACC = 2'd1, K_GL = 2'd2;

  // ------------------------------------------------------------------
  // state
  // ------------------------------------------------------------------
  logic        run;
  logic [9:0]  gcnt;
  logic [6:0]  pcnt;
  logic [23:0] vreg;                // V = alpha1^2 + G(0)
  logic [115:0] fbits;
  logic [6:0]  fcount;              // number of decided f'
  logic        flast;               // f'_{fcount-1} (1 = negative)

  // sweep engine
  logic        sw_busy;
  logic [6:0]  sw_m;
  logic [5:0]  sw_w;
  logic [5:0]  sw_plast;            // ceil(m/2) - 1
  // stage B / C pipeline registers
  logic        b_v, b_jm, b_last, b_par, b_fE, b_fO;
  logic [1:0]  b_kE, b_kO;
  logic        c_v, c_jm, c_last, c_fE, c_fO;
  logic [1:0]  c_kE, c_kO;
  logic [9:0]  jm_r;
  logic signed [31:0] acc_s, accR;
  logic signed [23:0] gl_s, glR;
  logic        rvalid;

  // decision engine
  typedef enum logic [1:0] {D_IDLE, D_ABS, D_STEP} dst_t;
  dst_t        dst;
  logic signed [33:0] t_r;
  logic        sgn_r;
  logic [26:0] wd;
  logic [26:0] gc;
  logic [35:0] hs, vs;
  logic [4:0]  cur;
  logic [2:0]  si;

  // W prefetch
  logic [6:0]  wk;
  logic        wvalid, wpend;
  logic [26:0] wreg;

  // base FIFO
  logic [6:0]  breq_cnt, bpop_cnt;
  logic        bin_v;
  logic signed [31:0] bin_t;
  logic signed [15:0] bin_y0;
  logic signed [31:0] bq0, bq1;
  logic [1:0]  bq_n;

  // ------------------------------------------------------------------
  // memories
  // ------------------------------------------------------------------
  logic        g_we;
  logic        gt0_en, gt1_en;
  logic [9:0]  gt0_addr, gt1_addr;
  logic [31:0] gt0_rdata, gt1_rdata;
  logic        pr_en, pr_we;
  logic [6:0]  pr_addr;
  logic [31:0] pr_wmask, pr_wdata, pr_rdata;

  assign g_we = g_valid && !run;

  sram_1rw_1024x32 u_gtab0 (.clk(clk), .en(gt0_en), .we(g_we), .wmask(32'hFFFF_FFFF),
                            .addr(gt0_addr), .wdata(g_data), .rdata(gt0_rdata));
  sram_1rw_1024x32 u_gtab1 (.clk(clk), .en(gt1_en), .we(g_we), .wmask(32'hFFFF_FFFF),
                            .addr(gt1_addr), .wdata(g_data), .rdata(gt1_rdata));
  sram_1rw_128x32  u_posram (.clk(clk), .en(pr_en), .we(pr_we), .wmask(pr_wmask),
                             .addr(pr_addr), .wdata(pr_wdata), .rdata(pr_rdata));

  // ------------------------------------------------------------------
  // load phase
  // ------------------------------------------------------------------
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      gcnt  <= 10'd0;
      pcnt  <= 7'd0;
      lvl_r <= 2'd2;
    end else if (init) begin
      gcnt  <= 10'd0;
      pcnt  <= 7'd0;
      lvl_r <= lvl;
    end else begin
      if (g_we) gcnt <= gcnt + 10'd1;
      if (pos_valid && !run) pcnt <= pcnt + 7'd1;
    end
  end
  always_ff @(posedge clk)
    if (g_we && (gcnt == 10'd0)) vreg <= {9'd0, alpha1sq} + g_data[23:0];

  // ------------------------------------------------------------------
  // sweep engine, stage A (issue)
  // ------------------------------------------------------------------
  wire sw_can_start = run && !sw_busy && (sw_m < tau) && !rvalid && !b_v && !c_v &&
                      ({1'b0, fcount} + 8'd1 >= {1'b0, sw_m});
  wire        a_jm   = sw_can_start;
  wire        a_pair = sw_busy;
  wire [6:0]  ke     = {sw_w, 1'b0};
  wire [6:0]  ko     = {sw_w, 1'b1};

  function automatic logic [1:0] kind(input logic [6:0] kp, input logic [6:0] m);
    if ({1'b0, kp} + 8'd2 <= {1'b0, m})      kind = K_ACC;
    else if ({1'b0, kp} + 8'd1 == {1'b0, m}) kind = K_GL;
    else                                     kind = K_NONE;
  endfunction

  always_comb begin
    // posram port: load write or sweep read
    pr_en    = 1'b0;
    pr_we    = 1'b0;
    pr_addr  = 7'd0;
    pr_wmask = 32'h0;
    pr_wdata = {6'd0, pos_data, 6'd0, pos_data};
    if (pos_valid && !run) begin
      pr_en    = 1'b1;
      pr_we    = 1'b1;
      pr_addr  = {1'b0, pcnt[6:1]};
      pr_wmask = pcnt[0] ? 32'h03FF_0000 : 32'h0000_03FF;
    end else if (a_jm) begin
      pr_en   = 1'b1;
      pr_addr = {1'b0, sw_m[6:1]};
    end else if (a_pair) begin
      pr_en   = 1'b1;
      pr_addr = {1'b0, sw_w};
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      sw_busy <= 1'b0;
      sw_m    <= 7'd0;
      sw_w    <= 6'd0;
      b_v     <= 1'b0;
    end else if (start && !run) begin
      sw_busy <= 1'b0;
      sw_m    <= 7'd0;
      b_v     <= 1'b0;
    end else begin
      b_v <= a_jm || a_pair;
      if (a_jm) begin
        sw_w     <= 6'd0;
        sw_plast <= sw_m[6:1] + {5'd0, sw_m[0]} - 6'd1;   // ceil(m/2) - 1
        if (sw_m == 7'd0) sw_m <= 7'd1;                     // nothing to sweep for m = 0
        else              sw_busy <= 1'b1;
      end else if (a_pair) begin
        sw_w <= sw_w + 6'd1;
        if (sw_w == sw_plast) begin
          sw_busy <= 1'b0;
          sw_m    <= sw_m + 7'd1;
        end
      end
    end
  end
  always_ff @(posedge clk) begin
    b_jm   <= a_jm;
    b_last <= a_jm ? (sw_m == 7'd0) : (sw_w == sw_plast);
    b_par  <= sw_m[0];
    b_kE   <= a_pair ? kind(ke, sw_m) : K_NONE;
    b_kO   <= a_pair ? kind(ko, sw_m) : K_NONE;
    b_fE   <= fbits[ke];
    b_fO   <= fbits[ko];
  end

  // ------------------------------------------------------------------
  // stage B: positions -> G addresses
  // ------------------------------------------------------------------
  wire [9:0] je = pr_rdata[9:0];
  wire [9:0] jo = pr_rdata[25:16];
  always_comb begin
    gt0_en   = g_we || (b_v && !b_jm && (b_kE != K_NONE));
    gt1_en   = g_we || (b_v && !b_jm && (b_kO != K_NONE));
    gt0_addr = g_we ? gcnt : (jm_r - je);
    gt1_addr = g_we ? gcnt : (jm_r - jo);
  end
  always_ff @(posedge clk)
    if (b_v && b_jm) jm_r <= b_par ? pr_rdata[25:16] : pr_rdata[9:0];

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) c_v <= 1'b0;
    else        c_v <= b_v && !(start && !run);
  end
  always_ff @(posedge clk) begin
    c_jm <= b_jm; c_last <= b_last; c_kE <= b_kE; c_kO <= b_kO; c_fE <= b_fE; c_fO <= b_fO;
  end

  // ------------------------------------------------------------------
  // stage C: accumulate
  // ------------------------------------------------------------------
  logic signed [23:0] g0, g1;
  logic signed [31:0] tE, tO, acc_n;
  logic signed [23:0] gl_n;
  always_comb begin
    g0 = gt0_rdata[23:0];
    g1 = gt1_rdata[23:0];
    tE = (c_kE == K_ACC) ? (c_fE ? -32'(g0) : 32'(g0)) : 32'sd0;
    tO = (c_kO == K_ACC) ? (c_fO ? -32'(g1) : 32'(g1)) : 32'sd0;
    acc_n = (c_jm ? 32'sd0 : acc_s) + tE + tO;
    gl_n  = (c_jm ? 24'sd0 : gl_s) + ((c_kE == K_GL) ? g0 : 24'sd0) + ((c_kO == K_GL) ? g1 : 24'sd0);
  end
  always_ff @(posedge clk)
    if (c_v) begin
      acc_s <= acc_n;
      gl_s  <= gl_n;
      if (c_last) begin
        accR <= acc_n;
        glR  <= gl_n;
      end
    end

  // ------------------------------------------------------------------
  // base records: credits, input register, FIFO (2 entries)
  // ------------------------------------------------------------------
  wire [6:0] b_inflight = breq_cnt - bpop_cnt;
  assign base_req   = run && (breq_cnt < tau) && (b_inflight < 7'd2);
  assign base_req_k = breq_cnt;

  wire d_go = run && (dst == D_IDLE) && rvalid && (bq_n != 2'd0) && wvalid && (fcount < tau);
  logic signed [31:0] bpush;
  always_comb bpush = bin_t + $signed({1'b0, alpha1}) * bin_y0;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      breq_cnt <= 7'd0;
      bpop_cnt <= 7'd0;
      bin_v    <= 1'b0;
      bq_n     <= 2'd0;
    end else if (start && !run) begin
      breq_cnt <= 7'd0;
      bpop_cnt <= 7'd0;
      bin_v    <= 1'b0;
      bq_n     <= 2'd0;
    end else begin
      if (base_req) breq_cnt <= breq_cnt + 7'd1;
      if (d_go)     bpop_cnt <= bpop_cnt + 7'd1;
      bin_v <= base_valid && run;
      bq_n  <= bq_n + {1'b0, bin_v} - {1'b0, d_go};
    end
  end
  always_ff @(posedge clk) begin
    bin_t  <= base_t;
    bin_y0 <= base_y0;
    // FIFO: head bq0, tail bq1
    if (d_go) begin
      if (bin_v && (bq_n == 2'd1)) bq0 <= bpush;
      else                         bq0 <= bq1;
      if (bin_v && (bq_n == 2'd2)) bq1 <= bpush;
    end else if (bin_v) begin
      if (bq_n == 2'd0) bq0 <= bpush;
      else              bq1 <= bpush;
    end
  end

  // ------------------------------------------------------------------
  // W prefetch
  // ------------------------------------------------------------------
  assign w_rd_en   = run && !wvalid && !wpend && (wk < tau) && ({1'b0, wk} < w_count);
  assign w_rd_addr = wk;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      wk <= 7'd0; wvalid <= 1'b0; wpend <= 1'b0;
    end else if (start && !run) begin
      wk <= 7'd0; wvalid <= 1'b0; wpend <= 1'b0;
    end else begin
      if (w_rd_en && w_rd_gnt) wpend <= 1'b1;
      if (wpend) begin
        wpend  <= 1'b0;
        wvalid <= 1'b1;
        wk     <= wk + 7'd1;
      end else if (d_go) begin
        wvalid <= 1'b0;
      end
    end
  end
  always_ff @(posedge clk)
    if (wpend) wreg <= w_rd_data;

  // ------------------------------------------------------------------
  // decision engine
  // ------------------------------------------------------------------
  logic [33:0] t_abs;
  logic [27:0] at;
  logic [35:0] cand, hs_add;
  logic [5:0]  cur_b;
  logic        ok;
  always_comb begin
    t_abs = t_r[33] ? 34'(-t_r) : 34'(t_r);
    at    = (t_abs >= 34'd134217728) ? 28'd134217728 : t_abs[27:0];      // clamp at 2^27
    cand  = {9'd0, gc} + hs + vs;
    cur_b = {1'b0, cur} + (6'd1 << si);
    ok    = (cand <= {9'd0, wd}) && (cur_b <= 6'd29);
    hs_add = ok ? (hs + {vs[34:0], 1'b0}) : hs;
  end
  wire        d_fin  = (dst == D_STEP) && (si == 3'd0);
  wire        neg_fin = (ok ? cur_b[0] : cur[0]) ^ sgn_r;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      run     <= 1'b0;
      dst     <= D_IDLE;
      rvalid  <= 1'b0;
      fcount  <= 7'd0;
      flast   <= 1'b0;
      f_valid <= 1'b0;
      f_k     <= 7'd0;
      f_neg   <= 1'b0;
      done    <= 1'b0;
    end else begin
      f_valid <= 1'b0;
      done    <= 1'b0;
      if (start && !run) begin
        run    <= 1'b1;
        dst    <= D_IDLE;
        rvalid <= 1'b0;
        fcount <= 7'd0;
        flast  <= 1'b0;
      end else begin
        if (c_v && c_last) rvalid <= 1'b1;
        case (dst)
          D_IDLE: if (d_go) begin
            rvalid <= 1'b0;
            dst    <= D_ABS;
          end
          D_ABS: dst <= D_STEP;
          default: if (si == 3'd0) begin
            dst     <= D_IDLE;
            fcount  <= fcount + 7'd1;
            flast   <= neg_fin;
            f_valid <= 1'b1;
            f_k     <= fcount;
            f_neg   <= neg_fin;
            if (fcount + 7'd1 == tau) begin
              done <= 1'b1;
              run  <= 1'b0;
            end
          end
        endcase
      end
    end
  end

  always_ff @(posedge clk) begin
    if (d_go) begin
      t_r <= 34'(bq0) + 34'(accR) + ((fcount == 7'd0) ? 34'sd0 : (flast ? -34'(glR) : 34'(glR)));
      wd  <= wreg;
    end
    if (dst == D_ABS) begin
      sgn_r <= t_r[33] || (t_r == 34'sd0);
      gc    <= 27'd0;
      hs    <= {3'd0, at, 5'd0};          // 2|t| << 4
      vs    <= {4'd0, vreg, 8'd0};        // V << 8
      cur   <= 5'd0;
      si    <= 3'd4;
    end else if (dst == D_STEP) begin
      if (ok) begin
        gc  <= cand[26:0];
        cur <= cur_b[4:0];
      end
      hs <= hs_add >> 1;
      vs <= vs >> 2;
      si <= si - 3'd1;
    end
    if (d_fin) fbits[fcount] <= neg_fin;
  end

  assign busy = run;

endmodule
