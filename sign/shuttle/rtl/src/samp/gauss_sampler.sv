// gauss_sampler: SampleY (mode Y) / ExpandS (mode S) consumer for farm contexts 0..3.
//
// Byte-exact with gauss_stream_chunk (mode Y) and expand_s/noise_minibatch (mode S) of polyvec.c:
//  Y: sign bytes ceil(w/8) at the lane start (bit k = sign of output k), then minibatches of
//     672 B: CDT 384 B (candidate (g,l): v0/v1/v2 at g*96+4l+{0,32,64}), y 32 B, u 8 B/candidate;
//     value 256x+y, keep = (u < p_hat(x,y)) && !(value==0 && sign); stop at w outputs.
//  S: minibatches of 392 B: CDT 384 B (noise table s for the s chunk, e for the e chunk, each chunk
//     starting at a fresh minibatch) + 8 tail bytes (2 bits/candidate: bit0 sign, bit1 zero-fold);
//     reject when mag==0 && fold.
//
// Buffering: each context owns a 32-block ring (1 KB) in sbuf = 8 x sram_1rw_64x64, organised as
// 8 word banks (bank = virtual word mod 8, row = ctx*16 + ring row). Incoming blocks (any byte
// offset: Generates of 694/704/728/392 B end in truncated blocks) are byte-rotated into place with
// the bit write mask. Mode Y uses a virtual byte shift (2 B at SHUTTLE-128) so that every minibatch
// is word aligned, and pins ring row 0 (the sign bytes) for the whole lane; the rest of the ring
// (rows 1..15) is circular. Credits are granted when ring space is free AND the block is certainly
// needed (it starts before the end of the minimum number of further minibatches).
//
// Engine (shared by the 4 contexts, round robin over contexts with a complete minibatch). Two
// minibatch slots: the fetch of the next minibatch (another context) starts while the previous one
// drains; candidates carry their slot tag, the output stage uses the slot's k / sign window.
//  fetch (aligned 64-bit word reads, up to 3 per candidate, bank-conflict aware, writes have
//  priority) -> 3-entry candidate FIFO -> P0 CDT fast compare on v2 (exact unless v2 equals a
//  threshold limb; then an exact sequential borrow-chain scan after re-reading v0/v1) -> P1 N ->
//  P2 t / ROM -> P3 interpolation -> P4 p~ and band test (|u - p~| > delta decides directly) ->
//  P5 (exact ApproxExp gs_eexp inside the band) -> output stage (output-indexed sign, zero-fold).
//
// Integration rules: start[c] (pulse, with start_lane/start_mode) together with the farm ctx_start
// of context c; do not restart context c before the farm reports it idle. Outputs: one accepted
// coefficient per ys handshake, flat index within the vector (y, s or e) and poly/coeff split.
module gauss_sampler (
  input  logic          clk,
  input  logic          rst_n,
  input  logic [1:0]    lvl,
  input  logic [3:0]    start,
  input  logic [3:0]    start_lane,
  input  logic          start_mode,          // 0: SampleY, 1: ExpandS
  output logic [3:0]    busy,
  output logic [3:0]    done,                // pulse: lane complete, all outputs accepted
  // farm block bus
  input  logic          blk_valid,
  input  logic [2:0]    blk_ctx,
  input  logic [255:0]  blk_data,
  input  logic [5:0]    blk_nbytes,
  input  logic          blk_gen_last,
  input  logic [15:0]   blk_seq,
  output logic [7:0]    credit_inc,
  output logic [7:0]    ctx_stop,
  // ystore write port
  output logic          ys_valid,
  input  logic          ys_ready,
  output logic [1:0]    ys_ctx,
  output logic          ys_vec,              // 0: y (mode Y) or s (mode S), 1: e
  output logic [12:0]   ys_flat,             // flat index within the vector
  output logic [2:0]    ys_poly,             // ys_flat / n
  output logic [9:0]    ys_coeff,            // ys_flat % n
  output logic signed [15:0] ys_val
);
  import shuttle_pkg::*;
  import samp_pkg::*;
  import samp_rom_pkg::*;

  localparam int GFD = 3;                    // candidate FIFO depth

  // ============================================================================================
  // per-level constants
  // ============================================================================================
  logic [8:0]  k_wy, k_ws, k_we;
  logic [5:0]  k_sb;
  logic [2:0]  k_sh;
  logic [1:0]  k_tss, k_tse;
  logic [3:0]  k_logn;
  always_comb begin
    k_wy   = gs_wy(lvl);
    k_ws   = gs_ws(lvl);
    k_we   = gs_we(lvl);
    k_sb   = gs_signbytes(lvl);
    k_sh   = gs_shy(lvl);
    k_tss  = gs_ts_s(lvl);
    k_tse  = gs_ts_e(lvl);
    k_logn = gs_logn(lvl);
  end

  function automatic logic [20:0] mb672(input logic [4:0] c);
    return 21'(c) * 21'd672;
  endfunction
  function automatic logic [20:0] mb392(input logic [4:0] c);
    return 21'(c) * 21'd392;
  endfunction
  function automatic logic [4:0] ceil32(input logic [8:0] r);
    return 5'((10'(r) + 10'd31) >> 5);
  endfunction
  // ring row advance (row 15 wraps to row 1 when row 0 is the pinned Y header)
  function automatic logic [3:0] nxt_rp(input logic [3:0] rp, input logic ph);
    return (rp == 4'd15) ? {3'd0, ph} : rp + 4'd1;
  endfunction

  // ============================================================================================
  // context state
  // ============================================================================================
  logic        c_act  [4];
  logic        c_mode [4];                   // 0: Y, 1: S
  logic        c_ech  [4];                   // S: e chunk
  logic [3:0]  c_lane [4];
  logic [8:0]  c_k    [4];                   // outputs of the current chunk
  logic [17:0] c_mbs  [4];                   // virtual word of the current minibatch start
  logic [3:0]  c_mrp  [4];                   // ring row of that word's row
  logic [20:0] c_dv   [4];                   // virtual byte end of the delivered data
  logic [3:0]  c_wrp  [4];                   // ring row of row c_dv>>6
  logic [5:0]  c_out  [4];                   // credits granted - blocks received
  logic [20:0] c_need [4];                   // virtual byte end of the certainly needed data

  // ============================================================================================
  // write path: W0 registers the bus, W1 rotates and writes
  // ============================================================================================
  logic         w_v;
  logic [1:0]   w_ctx;
  logic [255:0] w_data;
  logic [5:0]   w_nb;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) w_v <= 1'b0;
    else        w_v <= blk_valid && !blk_ctx[2];
  end
  always_ff @(posedge clk) begin
    w_ctx  <= blk_ctx[1:0];
    w_data <= blk_data;
    w_nb   <= blk_nbytes;
  end

  logic         w1;                          // write this cycle
  logic [20:0]  w_dv;
  logic [3:0]   w_rp;
  logic         w_ph;
  logic [319:0] w_wide;
  logic [39:0]  w_bmask;
  logic [7:0]   wen;
  logic [5:0]   waddr [8];
  logic [63:0]  wdat  [8];
  logic [63:0]  wmsk  [8];
  always_comb begin
    w1      = w_v && c_act[w_ctx] && !start[w_ctx];
    w_dv    = c_dv[w_ctx];
    w_rp    = c_wrp[w_ctx];
    w_ph    = !c_mode[w_ctx];
    w_wide  = {64'd0, w_data} << {w_dv[2:0], 3'd0};
    w_bmask = ((40'd1 << w_nb) - 40'd1) << w_dv[2:0];
    for (int b = 0; b < 8; b++) begin
      logic [2:0] i;
      logic [3:0] s;
      i        = 3'(b) - w_dv[5:3];          // word index within the 5-word window
      s        = {1'b0, w_dv[5:3]} + {1'b0, i};
      wdat[b]  = w_wide[{i, 6'd0} +: 64];
      for (int y = 0; y < 8; y++) wmsk[b][8*y +: 8] = {8{(i <= 3'd4) && w_bmask[{i, 3'd0} + 6'(y)]}};
      wen[b]   = w1 && (i <= 3'd4) && (|w_bmask[{i, 3'd0} +: 8]);
      waddr[b] = {w_ctx, s[3] ? nxt_rp(w_rp, w_ph) : w_rp};
    end
  end

  // ============================================================================================
  // sbuf: 8 banks of sram_1rw_64x64
  // ============================================================================================
  logic [7:0]  ren;
  logic [5:0]  raddr [8];
  logic [63:0] rdat  [8];
  for (genvar b = 0; b < 8; b++) begin : g_bank
    sram_1rw_64x64 u_sbuf (
      .clk   (clk),
      .en    (wen[b] | ren[b]),
      .we    (wen[b]),
      .wmask (wmsk[b]),
      .addr  (wen[b] ? waddr[b] : raddr[b]),
      .wdata (wdat[b]),
      .rdata (rdat[b])
    );
  end

  // ============================================================================================
  // engine: two minibatch slots (fetch of the next minibatch overlaps the drain of the previous
  // one when it belongs to another context); candidates carry their slot tag
  // ============================================================================================
  typedef enum logic [1:0] {E_IDLE, E_PRE, E_PREC, E_RUN} est_t;
  est_t est;
  logic         fs;                          // slot being fetched
  logic [1:0]   rr_ptr;                      // round-robin pointer

  logic         sl_busy  [2];                // allocated (until commit)
  logic         sl_fend  [2];                // fetch finished
  logic         sl_full  [2];                // chunk target reached
  logic [1:0]   sl_ctx   [2];
  logic         sl_mode  [2];                // 0: Y, 1: S
  logic         sl_ech   [2];                // S: e chunk
  logic [1:0]   sl_ts    [2];
  logic [17:0]  sl_mbs   [2];
  logic [3:0]   sl_mrp   [2];
  logic [8:0]   sl_k     [2];
  logic [8:0]   sl_tgt   [2];
  logic [12:0]  sl_fbase [2];
  logic [127:0] sl_win   [2];                // Y: sign window, S: tail word in [63:0]
  logic [6:0]   sl_sptr  [2];
  logic [3:0]   sl_cnt   [2];                // candidates issued and not yet past the output stage

  // minibatch word address: virtual word mbs + off of slot s -> {sbuf row, bank}
  function automatic logic [8:0] mbaddr(input logic s, input logic [6:0] off);
    logic [7:0] a;
    logic [4:0] rp;
    a  = 8'(sl_mbs[s][2:0]) + 8'(off);
    rp = 5'(sl_mrp[s]) + 5'(a[7:3]);
    if (rp >= 5'd16) rp = rp - (sl_mode[s] ? 5'd16 : 5'd15);
    return {sl_ctx[s], rp[3:0], a[2:0]};
  endfunction

  // ============================================================================================
  // fetch
  // ============================================================================================
  logic [5:0]  f_j;                          // next candidate (32 = done)
  logic        f_pu, f_pv, f_py;             // pending words of candidate f_j
  logic        f_init;                       // pending bits not yet initialised for f_j
  logic [63:0] f_ureg, f_vreg, f_yreg;
  logic        cap_u, cap_v, cap_y, cap_c;   // capture this cycle (granted last cycle)
  logic [2:0]  cap_bu, cap_bv, cap_by;
  logic [4:0]  cap_j;
  logic        cap_s;
  logic [1:0]  g_fcnt;                       // candidate FIFO occupancy
  logic        cs_rd;                        // CDT slow path owns the read port this cycle

  logic [8:0]  a_u, a_v, a_y;
  logic        nu, nv, ny;                   // needs of candidate f_j
  logic        gu, gv, gy, fdone, f_go, f_ymode;
  always_comb begin
    f_ymode = !sl_mode[fs];
    a_u = mbaddr(fs, 7'd52 + 7'(f_j[4:0]));
    a_v = mbaddr(fs, 7'(f_j[4:3]) * 7'd12 + 7'd8 + 7'(f_j[2:1]));
    a_y = mbaddr(fs, 7'd48 + 7'(f_j[4:3]));
    nu  = f_init ? f_ymode                    : f_pu;
    nv  = f_init ? !f_j[0]                    : f_pv;
    ny  = f_init ? (f_ymode && f_j[2:0] == 0) : f_py;
    f_go = (est == E_RUN) && !f_j[5] && !sl_full[fs] && !cs_rd &&
           ((3'(g_fcnt) + (cap_c ? 3'd1 : 3'd0)) < 3'(GFD));
    gu = f_go && nu && !wen[a_u[2:0]];
    gv = f_go && nv && !wen[a_v[2:0]] && !(gu && a_u[2:0] == a_v[2:0]);
    gy = f_go && ny && !wen[a_y[2:0]] && !(gu && a_u[2:0] == a_y[2:0]) &&
         !(gv && a_v[2:0] == a_y[2:0]);
    fdone = f_go && !(nu && !gu) && !(nv && !gv) && !(ny && !gy);
  end

  // ============================================================================================
  // CDT slow path (exact sequential borrow-chain scan)
  // ============================================================================================
  typedef enum logic [2:0] {CS_IDLE, CS_RD, CS_CAP, CS_SCAN, CS_DONE} cst_t;
  cst_t        cs;
  logic [31:0] cs_v0, cs_v1;
  logic [5:0]  cs_i, cs_x;
  logic        cs_g0, cs_g1;                 // v0 / v1 word read granted
  logic [8:0]  a_v0, a_v1;
  assign cs_rd = (cs == CS_RD);

  // ============================================================================================
  // preamble reads (slot fs): Y sign window (2 words of row 0), S tail word
  // ============================================================================================
  logic [9:0]  pre_sbit;                     // virtual sign bit index of output sl_k
  logic [2:0]  pre_w;
  logic [8:0]  a_t;
  logic        pre_go;
  always_comb begin
    pre_sbit = {4'd0, k_sh, 3'd0} + 10'(sl_k[fs]);
    pre_w    = pre_sbit[8:6];
    a_t      = mbaddr(fs, 7'd48);
    if (f_ymode) pre_go = (est == E_PRE) && !cs_rd && !wen[pre_w] && !wen[pre_w + 3'd1];
    else         pre_go = (est == E_PRE) && !cs_rd && !wen[a_t[2:0]];
  end

  // ============================================================================================
  // read port drive
  // ============================================================================================
  always_comb begin
    ren = '0;
    for (int b = 0; b < 8; b++) raddr[b] = '0;
    if (pre_go) begin
      if (f_ymode) begin
        ren[pre_w]        = 1'b1; raddr[pre_w]        = {sl_ctx[fs], 4'd0};
        ren[pre_w + 3'd1] = 1'b1; raddr[pre_w + 3'd1] = {sl_ctx[fs], 4'd0};
      end else begin
        ren[a_t[2:0]] = 1'b1; raddr[a_t[2:0]] = a_t[8:3];
      end
    end
    if (cs == CS_RD) begin
      if (!cs_g0 && !wen[a_v0[2:0]]) begin ren[a_v0[2:0]] = 1'b1; raddr[a_v0[2:0]] = a_v0[8:3]; end
      if (!cs_g1 && !wen[a_v1[2:0]]) begin ren[a_v1[2:0]] = 1'b1; raddr[a_v1[2:0]] = a_v1[8:3]; end
    end
    if (gu) begin ren[a_u[2:0]] = 1'b1; raddr[a_u[2:0]] = a_u[8:3]; end
    if (gv) begin ren[a_v[2:0]] = 1'b1; raddr[a_v[2:0]] = a_v[8:3]; end
    if (gy) begin ren[a_y[2:0]] = 1'b1; raddr[a_y[2:0]] = a_y[8:3]; end
  end

  // ============================================================================================
  // candidate FIFO
  // ============================================================================================
  logic [63:0] q_u  [GFD];
  logic [31:0] q_v2 [GFD];
  logic [7:0]  q_y  [GFD];
  logic [4:0]  q_j  [GFD];
  logic        q_s  [GFD];
  logic [1:0]  q_wp, q_rp;
  logic [63:0] cu_w, cv_w, cy_w;
  always_comb begin
    cu_w = cap_u ? rdat[cap_bu] : f_ureg;
    cv_w = cap_v ? rdat[cap_bv] : f_vreg;
    cy_w = cap_y ? rdat[cap_by] : f_yreg;
  end

  // ============================================================================================
  // processing pipeline
  // ============================================================================================
  logic        en;                           // pipeline advance
  logic        p0_v, pop;
  logic [6:0]  p0_fast;
  logic [5:0]  p0_x;
  logic [31:0] h_v2;
  logic [4:0]  h_j;
  logic        h_s;
  logic [1:0]  h_ts;
  assign h_v2    = q_v2[q_rp];
  assign h_j     = q_j[q_rp];
  assign h_s     = q_s[q_rp];
  assign h_ts    = sl_ts[h_s];
  assign p0_fast = cdt_fast(h_ts, h_v2);
  assign p0_v    = (g_fcnt != 2'd0) && (!p0_fast[6] || (cs == CS_DONE));
  assign p0_x    = p0_fast[6] ? cs_x : p0_fast[5:0];
  assign pop     = p0_v && en;

  assign a_v0 = mbaddr(h_s, 7'(h_j[4:3]) * 7'd12 + 7'(h_j[2:1]));
  assign a_v1 = mbaddr(h_s, 7'(h_j[4:3]) * 7'd12 + 7'd4 + 7'(h_j[2:1]));

  logic        p1_v, p2_v, p3_v, p4_v, p5_v;
  logic        p1_s, p2_s, p3_s, p4_s, p5_s;
  logic [4:0]  p1_j, p2_j, p3_j, p4_j, p5_j;
  logic [5:0]  p1_x, p2_x, p3_x, p4_x, p5_x;
  logic [7:0]  p1_y, p2_y, p3_y, p4_y, p5_y;
  logic [63:0] p1_u, p2_u, p3_u, p4_u, p5_u;
  logic [22:0] p2_n;
  logic [49:0] p3_adr;                       // {A[i], D[i], r}
  logic [2:0]  p3_e, p4_e;
  logic [21:0] p4_pl;
  logic        p5_acc, p5_band;

  // P2 -> P3: t = N*KC >> KS, ROM lookup
  logic [22:0] p2_t;
  assign p2_t = pexp_t(p2_n);
  // P4 -> P5: p~ = pl >> e; band test on u[63:42]
  logic [21:0] p4_pt;
  logic [22:0] p4_lo, p4_hi;
  logic [21:0] p4_uh;
  logic        p4_acc, p4_rej, p4_ymode;
  always_comb begin
    p4_ymode = !sl_mode[p4_s];
    p4_pt  = p4_pl >> p4_e;
    p4_uh  = p4_u[63:42];
    p4_lo  = {1'b0, p4_pt} - {1'b0, DELTA_Q};       // may be negative (bit 22 set)
    p4_hi  = {1'b0, p4_pt} + {1'b0, DELTA_Q};       // may exceed 2^22
    p4_acc = !p4_lo[22] && ({1'b0, p4_uh} < p4_lo);  // u < (p~ - delta)  => u < p_hat
    p4_rej = !p4_hi[22] && ({1'b0, p4_uh} >= p4_hi); // u >= (p~ + delta) => u >= p_hat
  end

  // exact ApproxExp for the band
  logic        ee_start, ee_busy, ee_done;
  logic [63:0] ee_phat;
  logic        ee_req;                       // EEU started for the P5 candidate
  gs_eexp #(.DW(4)) u_eexp (
    .clk, .rst_n,
    .start(ee_start), .x(p5_x), .y(p5_y),
    .busy(ee_busy), .done(ee_done), .phat(ee_phat)
  );
  assign ee_start = p5_v && p5_band && !ee_req;

  // output stage (state of the candidate's slot)
  logic [13:0] o_cand;
  logic        o_sgn, o_keep, o_z0, o_ymode;
  logic [1:0]  o_tail;
  logic [8:0]  o_k;
  logic signed [15:0] o_val;
  always_comb begin
    o_ymode = !sl_mode[p5_s];
    o_k     = sl_k[p5_s];
    o_tail  = sl_win[p5_s][{p5_j, 1'b0} +: 2];
    if (o_ymode) begin
      o_cand = {p5_x, p5_y};                 // 256x + y
      o_sgn  = sl_win[p5_s][sl_sptr[p5_s]];
      o_z0   = (o_cand == 14'd0);
      o_keep = p5_acc && !(o_z0 && o_sgn);
    end else begin
      o_cand = {8'd0, p5_x};
      o_sgn  = o_tail[0];
      o_z0   = (p5_x == 6'd0);
      o_keep = !(o_z0 && o_tail[1]);
    end
    o_keep = o_keep && p5_v && (o_k < sl_tgt[p5_s]);
    o_val  = o_sgn ? -$signed({2'b00, o_cand}) : $signed({2'b00, o_cand});
  end
  assign en = !(ys_valid && !ys_ready) && !(p5_v && p5_band);

  logic ys_s;                                // slot of the output register

  // ============================================================================================
  // minibatch selection
  // ============================================================================================
  logic [3:0] rdy;
  always_comb begin
    for (int c = 0; c < 4; c++)
      rdy[c] = c_act[c] && !start[c] &&
               !(sl_busy[0] && sl_ctx[0] == 2'(c)) && !(sl_busy[1] && sl_ctx[1] == 2'(c)) &&
               (c_dv[c] >= ({c_mbs[c], 3'd0} + (c_mode[c] ? 21'd392 : 21'd672)));
  end
  logic       sel_v;
  logic [1:0] sel_c;
  logic       ns;                            // slot to allocate
  always_comb begin
    sel_v = 1'b0;
    sel_c = rr_ptr;
    for (int i = 3; i >= 0; i--) begin
      if (rdy[2'(rr_ptr + 2'(i))]) begin
        sel_v = 1'b1;
        sel_c = 2'(rr_ptr + 2'(i));
      end
    end
    ns = sl_busy[0];
  end

  // ============================================================================================
  // minibatch commit (slot whose fetch ended and whose candidates all left the pipeline)
  // ============================================================================================
  logic        cmv0, cmv1, cm_v, cm_s;
  logic [1:0]  cm_ctx;
  logic        cm_fin, cm_toe;
  logic [17:0] cm_mbs;
  logic [3:0]  cm_mrp;
  logic [20:0] cm_need;
  logic [8:0]  cm_k;
  always_comb begin
    logic [7:0] a;
    logic [4:0] rp;
    logic [4:0] nmb;
    logic [8:0] rem;
    cmv0   = sl_busy[0] && sl_fend[0] && (sl_cnt[0] == 4'd0) && !(ys_valid && !ys_s);
    cmv1   = sl_busy[1] && sl_fend[1] && (sl_cnt[1] == 4'd0) && !(ys_valid && ys_s);
    cm_v   = cmv0 || cmv1;
    cm_s   = !cmv0;
    cm_ctx = sl_ctx[cm_s];
    cm_k   = sl_k[cm_s];
    rem    = sl_tgt[cm_s] - cm_k;
    cm_mbs = sl_mbs[cm_s] + (sl_mode[cm_s] ? 18'd49 : 18'd84);
    a      = 8'(sl_mbs[cm_s][2:0]) + (sl_mode[cm_s] ? 8'd49 : 8'd84);
    rp     = 5'(sl_mrp[cm_s]) + 5'(a[7:3]);
    if (rp >= 5'd16) rp = rp - (sl_mode[cm_s] ? 5'd16 : 5'd15);
    cm_mrp = rp[3:0];
    cm_fin = 1'b0;
    cm_toe = 1'b0;
    if (!sl_mode[cm_s]) begin
      cm_fin  = (rem == 9'd0);
      cm_need = {cm_mbs, 3'd0} + mb672(ceil32(rem));
    end else if (!sl_ech[cm_s]) begin
      cm_toe  = (rem == 9'd0);
      nmb     = cm_toe ? ceil32(k_we) : ceil32(rem) + ceil32(k_we);
      cm_need = {cm_mbs, 3'd0} + mb392(nmb);
    end else begin
      cm_fin  = (rem == 9'd0);
      cm_need = {cm_mbs, 3'd0} + mb392(ceil32(rem));
    end
  end

  // ============================================================================================
  // engine / fetch / pipeline sequential logic
  // ============================================================================================
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      est <= E_IDLE; rr_ptr <= '0; fs <= 1'b0;
      for (int s = 0; s < 2; s++) begin
        sl_busy[s] <= 1'b0; sl_fend[s] <= 1'b0; sl_full[s] <= 1'b0; sl_ctx[s] <= '0;
        sl_mode[s] <= 1'b0; sl_ech[s] <= 1'b0; sl_ts[s] <= '0; sl_mbs[s] <= '0; sl_mrp[s] <= '0;
        sl_k[s] <= '0; sl_tgt[s] <= '0; sl_fbase[s] <= '0; sl_sptr[s] <= '0; sl_cnt[s] <= '0;
      end
      f_j <= '0; f_pu <= 1'b0; f_pv <= 1'b0; f_py <= 1'b0; f_init <= 1'b0;
      cap_u <= 1'b0; cap_v <= 1'b0; cap_y <= 1'b0; cap_c <= 1'b0;
      cap_bu <= '0; cap_bv <= '0; cap_by <= '0; cap_j <= '0; cap_s <= 1'b0;
      g_fcnt <= '0; q_wp <= '0; q_rp <= '0;
      p1_v <= 1'b0; p2_v <= 1'b0; p3_v <= 1'b0; p4_v <= 1'b0; p5_v <= 1'b0;
      p5_acc <= 1'b0; p5_band <= 1'b0; ee_req <= 1'b0;
      cs <= CS_IDLE; cs_g0 <= 1'b0; cs_g1 <= 1'b0; cs_i <= '0; cs_x <= '0;
      ys_valid <= 1'b0; ys_s <= 1'b0;
    end else begin
      // ---------------- engine FSM (allocation / preamble / fetch) ----------------
      case (est)
        E_IDLE: if (sel_v && !(sl_busy[0] && sl_busy[1])) begin
          est    <= E_PRE;
          rr_ptr <= sel_c + 2'd1;
          fs     <= ns;
          sl_busy[ns]  <= 1'b1;
          sl_fend[ns]  <= 1'b0;
          sl_full[ns]  <= 1'b0;
          sl_ctx[ns]   <= sel_c;
          sl_mode[ns]  <= c_mode[sel_c];
          sl_ech[ns]   <= c_ech[sel_c];
          sl_ts[ns]    <= !c_mode[sel_c] ? TS_Z : (c_ech[sel_c] ? k_tse : k_tss);
          sl_mbs[ns]   <= c_mbs[sel_c];
          sl_mrp[ns]   <= c_mrp[sel_c];
          sl_k[ns]     <= c_k[sel_c];
          sl_tgt[ns]   <= !c_mode[sel_c] ? k_wy : (c_ech[sel_c] ? k_we : k_ws);
          sl_fbase[ns] <= 13'(c_lane[sel_c]) *
                          13'(!c_mode[sel_c] ? k_wy : (c_ech[sel_c] ? k_we : k_ws));
        end
        E_PRE: if (pre_go) est <= E_PREC;
        E_PREC: begin
          est         <= E_RUN;
          sl_sptr[fs] <= {1'b0, pre_sbit[5:0]};
          f_j         <= '0;
          f_init      <= 1'b1;
        end
        E_RUN: if (f_j[5] || sl_full[fs] || (fdone && f_j[4:0] == 5'd31)) begin
          est         <= E_IDLE;
          sl_fend[fs] <= 1'b1;
        end
        default: est <= E_IDLE;
      endcase
      if (cm_v) sl_busy[cm_s] <= 1'b0;

      // ---------------- fetch ----------------
      if (f_go) begin
        if (fdone) begin
          f_j    <= f_j + 6'd1;
          f_init <= 1'b1;
        end else begin
          f_init <= 1'b0;
          f_pu   <= nu && !gu;
          f_pv   <= nv && !gv;
          f_py   <= ny && !gy;
        end
      end
      cap_u  <= gu;  cap_bu <= a_u[2:0];
      cap_v  <= gv;  cap_bv <= a_v[2:0];
      cap_y  <= gy;  cap_by <= a_y[2:0];
      cap_c  <= fdone;
      cap_j  <= f_j[4:0];
      cap_s  <= fs;

      // in-flight candidate count per slot
      for (int s = 0; s < 2; s++)
        sl_cnt[s] <= sl_cnt[s] + ((fdone && fs == 1'(s)) ? 4'd1 : 4'd0)
                               - ((en && p5_v && p5_s == 1'(s)) ? 4'd1 : 4'd0);

      // ---------------- candidate FIFO ----------------
      if (cap_c) q_wp <= (q_wp == 2'(GFD - 1)) ? 2'd0 : q_wp + 2'd1;
      if (pop)   q_rp <= (q_rp == 2'(GFD - 1)) ? 2'd0 : q_rp + 2'd1;
      g_fcnt <= g_fcnt + (cap_c ? 2'd1 : 2'd0) - (pop ? 2'd1 : 2'd0);

      // ---------------- CDT slow path ----------------
      case (cs)
        CS_IDLE: if ((g_fcnt != 2'd0) && p0_fast[6]) begin
          cs <= CS_RD; cs_g0 <= 1'b0; cs_g1 <= 1'b0;
        end
        CS_RD: begin
          if (!wen[a_v0[2:0]]) cs_g0 <= 1'b1;
          if (!wen[a_v1[2:0]]) cs_g1 <= 1'b1;
          if ((cs_g0 || !wen[a_v0[2:0]]) && (cs_g1 || !wen[a_v1[2:0]])) cs <= CS_CAP;
        end
        CS_CAP: begin
          cs <= CS_SCAN; cs_i <= '0; cs_x <= '0;
        end
        CS_SCAN: begin
          if (cdt_row_lt(cs_v0, cs_v1, h_v2, rcdt_row(h_ts, cs_i))) cs_x <= cs_x + 6'd1;
          if (cs_i == rcdt_len(h_ts) - 6'd1) cs <= CS_DONE;
          cs_i <= cs_i + 6'd1;
        end
        CS_DONE: if (pop) cs <= CS_IDLE;
        default: cs <= CS_IDLE;
      endcase

      // ---------------- pipeline ----------------
      if (en) begin
        p1_v <= pop;
        p2_v <= p1_v;
        p3_v <= p2_v;
        p4_v <= p3_v;
        p5_v <= p4_v;
        p5_acc  <= p4_ymode ? p4_acc : 1'b1;
        p5_band <= p4_ymode && !p4_acc && !p4_rej;
        ee_req  <= 1'b0;
        ys_valid <= o_keep;
        if (o_keep) begin
          ys_s           <= p5_s;
          sl_k[p5_s]     <= o_k + 9'd1;
          sl_sptr[p5_s]  <= sl_sptr[p5_s] + 7'd1;
          if (o_k + 9'd1 == sl_tgt[p5_s]) sl_full[p5_s] <= 1'b1;
        end
      end else begin
        if (ys_valid && ys_ready) ys_valid <= 1'b0;
        if (ee_start) ee_req <= 1'b1;
        if (ee_done) begin
          p5_acc  <= (p5_u < ee_phat);
          p5_band <= 1'b0;
        end
      end
    end
  end

  // ---------------- datapath registers (no reset) ----------------
  always_ff @(posedge clk) begin
    if (cap_u) f_ureg <= rdat[cap_bu];
    if (cap_v) f_vreg <= rdat[cap_bv];
    if (cap_y) f_yreg <= rdat[cap_by];
    if (cap_c) begin
      q_u[q_wp]  <= cu_w;
      q_v2[q_wp] <= cv_w[{cap_j[0], 5'd0} +: 32];
      q_y[q_wp]  <= cy_w[{cap_j[2:0], 3'd0} +: 8];
      q_j[q_wp]  <= cap_j;
      q_s[q_wp]  <= cap_s;
    end
    if (est == E_PREC) begin
      if (f_ymode) sl_win[fs] <= {rdat[pre_w + 3'd1], rdat[pre_w]};
      else         sl_win[fs] <= {64'd0, rdat[a_t[2:0]]};
    end
    if (cs == CS_CAP) begin
      cs_v0 <= rdat[a_v0[2:0]][{h_j[0], 5'd0} +: 32];
      cs_v1 <= rdat[a_v1[2:0]][{h_j[0], 5'd0} +: 32];
    end
    if (en) begin
      p1_s <= h_s;  p1_j <= h_j;  p1_x <= p0_x;  p1_y <= q_y[q_rp];  p1_u <= q_u[q_rp];
      p2_s <= p1_s; p2_j <= p1_j; p2_x <= p1_x; p2_y <= p1_y; p2_u <= p1_u; p2_n <= pexp_n(p1_x, p1_y);
      p3_s <= p2_s; p3_j <= p2_j; p3_x <= p2_x; p3_y <= p2_y; p3_u <= p2_u;
      p3_e <= p2_t[22:20]; p3_adr <= pexp_ad(p2_t[19:0]);
      p4_s <= p3_s; p4_j <= p3_j; p4_x <= p3_x; p4_y <= p3_y; p4_u <= p3_u; p4_e <= p3_e;
      p4_pl <= pexp_interp(p3_adr);
      p5_s <= p4_s; p5_j <= p4_j; p5_x <= p4_x; p5_y <= p4_y; p5_u <= p4_u;
      if (o_keep) begin
        ys_ctx  <= sl_ctx[p5_s];
        ys_vec  <= sl_mode[p5_s] && sl_ech[p5_s];
        ys_flat <= sl_fbase[p5_s] + 13'(o_k);
        ys_val  <= o_val;
      end
    end
  end

  always_comb begin
    ys_poly  = 3'(ys_flat >> k_logn);
    ys_coeff = 10'(ys_flat & ((13'd1 << k_logn) - 13'd1));
  end

  // ============================================================================================
  // context state update and credits
  // ============================================================================================
  logic [3:0] grant;
  always_comb begin
    for (int c = 0; c < 4; c++) begin
      logic [17:0] fw;
      logic [17:0] lim;
      logic [20:0] nxt_end;
      fw      = (!c_mode[c] && c_mbs[c] < 18'd8) ? 18'd8 : c_mbs[c];
      lim     = fw + (c_mode[c] ? 18'd128 : 18'd120);
      nxt_end = c_dv[c] + {10'd0, c_out[c], 5'd0};        // start of the next requested block
      grant[c] = c_act[c] && !start[c] &&
                 (18'((nxt_end + 21'd31) >> 3) < lim) &&    // ring space
                 (nxt_end < c_need[c]);                     // certainly needed
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      for (int c = 0; c < 4; c++) begin
        c_act[c] <= 1'b0; c_mode[c] <= 1'b0; c_ech[c] <= 1'b0; c_lane[c] <= '0; c_k[c] <= '0;
        c_mbs[c] <= '0; c_mrp[c] <= '0; c_dv[c] <= '0; c_wrp[c] <= '0; c_out[c] <= '0;
        c_need[c] <= '0;
      end
      credit_inc <= '0;
      ctx_stop   <= '0;
      done       <= '0;
    end else begin
      credit_inc <= {4'd0, grant};
      ctx_stop   <= '0;
      done       <= '0;
      for (int c = 0; c < 4; c++) begin
        if (start[c]) begin
          c_act[c]  <= 1'b1;
          c_mode[c] <= start_mode;
          c_ech[c]  <= 1'b0;
          c_lane[c] <= start_lane;
          c_k[c]    <= '0;
          c_out[c]  <= '0;
          c_mrp[c]  <= '0;
          c_wrp[c]  <= '0;
          if (!start_mode) begin
            c_mbs[c]  <= 18'(({3'd0, k_sh} + k_sb) >> 3);
            c_dv[c]   <= 21'(k_sh);
            c_need[c] <= 21'(k_sh) + 21'(k_sb) + mb672(ceil32(k_wy));
          end else begin
            c_mbs[c]  <= '0;
            c_dv[c]   <= '0;
            c_need[c] <= mb392(ceil32(k_ws) + ceil32(k_we));
          end
        end else begin
          // block written
          if (w1 && w_ctx == 2'(c)) begin
            c_dv[c] <= c_dv[c] + 21'(w_nb);
            if (((c_dv[c] + 21'(w_nb)) >> 6) != (c_dv[c] >> 6)) c_wrp[c] <= nxt_rp(c_wrp[c], !c_mode[c]);
          end
          c_out[c] <= c_out[c] + (grant[c] ? 6'd1 : 6'd0) - ((w1 && w_ctx == 2'(c)) ? 6'd1 : 6'd0);
          // minibatch commit
          if (cm_v && cm_ctx == 2'(c)) begin
            c_mbs[c]  <= cm_mbs;
            c_mrp[c]  <= cm_mrp;
            c_need[c] <= cm_need;
            if (cm_toe) begin
              c_ech[c] <= 1'b1;
              c_k[c]   <= '0;
            end else begin
              c_k[c]   <= cm_k;
            end
            if (cm_fin) begin
              c_act[c]    <= 1'b0;
              ctx_stop[c] <= 1'b1;
              done[c]     <= 1'b1;
            end
          end
        end
      end
    end
  end

  always_comb for (int c = 0; c < 4; c++) busy[c] = c_act[c];

  logic unused;
  assign unused = ^{blk_gen_last, blk_seq, ee_busy};

endmodule
