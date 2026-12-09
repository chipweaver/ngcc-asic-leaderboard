// xof_farm: NCORE x sm3_core shared by NCTX SM3 Hash-DRBG contexts for short nonces.
//
// Context x (byte-exact with drng.c xof256_init / repeated xof256_squeeze(gen_bytes)):
//   nonce = tag || seed[slot][0:seed_len] || (has_lane ? LE16(lane) : empty)
//   INIT : V = df(nonce)            chains ctr=1,2: SM3(ctr||000001B8||nonce), 1..3 blocks each
//          C = df(00||V)            chains ctr=1,2: 61-byte message, 2 blocks (2nd constant)
//          rc = 1
//   GEN g: OUT blocks SM3(V+i), i < ceil(gen_bytes/32) (last one truncated)
//          H = SM3(03||V)           2 blocks (2nd constant)
//          V <- V + H + C + rc (mod 2^440), rc++
// Chains of several blocks stay on one core (its held digest is the next chaining value).
// C is computed at INIT for ctx_multi contexts; for the others lazily, once all OUT jobs of
// Generate 0 are issued and a further credit is present (C uses V_0, still installed then).
// UPD (H) is issued speculatively as soon as V_g is known for ctx_multi contexts, otherwise
// at the same point as lazy C. V_{g+1} is installed (serial 64-bit adder over the C/H store)
// once all OUT jobs of Generate g are issued and H_g and C are stored.
//
// Dispatcher (one block start per cycle, decided one cycle ahead into blk_q):
//   1. chain continuation of the core whose done is next cycle (always serviced, so a chain
//      restarts in its done cycle);
//   2. otherwise a new job on a free core (idle, or finishing an OUT block next cycle) from the
//      contexts with ctx_prio_hi (lowest id first), then the others (lowest id first);
//      ctx_prio_hi is registered, so a change takes effect one cycle later.
//   Job order within a context: DF ctr1, DF ctr2, C ctr1, C ctr2, UPD, OUT.
//   An OUT job needs a credit (credits start at 0, +1 per credit_inc, -1 per OUT issue).
// Chaining values: the cores have no cv register (sm3_core CV_REG = 0, dgst = raw state).
// Blocks started from the IV are finished with a constant XOR; a multi-block chain owns one
// entry of a shared NPOOL x 256-bit pool from its first block until its final digest has
// been consumed, and the pool entry holds the cv of the chain's current block. A chain job
// is dispatched only when a pool entry is free (single-block DF chains need none).
// Final digests of DF/C/UPD chains are held in their core until the result sequencer moves
// them into V (flops) or the C/H store (sram_1rw_128x64: ctx*16 + {C0..C6 at 0..6, H0..H3
// at 8..11}, 64-bit chunks of the big-endian numbers, chunk 0 = least significant).
//
// Block bus: OUT digests are delivered one cycle after the core's done (registered), at most
// one per cycle, in issue order. blk_data byte k (k = 0 first stream byte) is at
// blk_data[8k+7:8k]; blk_nbytes = 32, or gen_bytes mod 32 for the last block of a Generate
// (blk_gen_last). blk_seq counts delivered blocks of the context from 0.
// After ctx_stop no new job of the context is issued; blocks already issued are still
// delivered; ctx_busy drops when nothing of the context is in flight. ctx_start is accepted
// only for a context with ctx_busy = 0. The seed slot used by a context must not be rewritten
// while that context is busy (it is read when DF blocks are issued).
module xof_farm #(
  parameter int NCORE = 16,
  parameter int NCTX  = 8,
  parameter int NPOOL = 4        // chaining-value pool entries (concurrent multi-block chains)
) (
  input  logic             clk,
  input  logic             rst_n,
  input  logic [1:0]       lvl,
  // seed registers: slot 0 = 64 B (words 0..7), slots 1, 2 = 128 B (words 0..15);
  // byte k of a slot is word k>>3, bits [8(k&7)+7 : 8(k&7)]
  input  logic             seed_we,
  input  logic [1:0]       seed_slot,
  input  logic [3:0]       seed_word,
  input  logic [63:0]      seed_wdata,
  // context control
  input  logic             ctx_start,
  input  logic [2:0]       ctx_id,
  input  logic [7:0]       ctx_tag,
  input  logic [1:0]       ctx_seed_slot,
  input  logic [7:0]       ctx_seed_len,     // <= 128 (<= 64 for slot 0)
  input  logic             ctx_has_lane,
  input  logic [3:0]       ctx_lane,
  input  logic [11:0]      ctx_gen_bytes,    // bytes per Generate, >= 1
  input  logic             ctx_multi,
  input  logic [NCTX-1:0]  ctx_prio_hi,
  input  logic [NCTX-1:0]  ctx_stop,
  input  logic [NCTX-1:0]  credit_inc,
  output logic [NCTX-1:0]  ctx_busy,
  // block delivery bus
  output logic             blk_valid,
  output logic [2:0]       blk_ctx,
  output logic [255:0]     blk_data,
  output logic [5:0]       blk_nbytes,
  output logic             blk_gen_last,
  output logic [15:0]      blk_seq
);
  localparam logic [255:0] SM3_IV =
    256'h7380166F_4914B2B9_172442D7_DA8A0600_A96F30BC_163138AA_E38DEE4D_B0FB0E4E;
  localparam int CW = $clog2(NCORE);

  typedef enum logic [1:0] {K_OUT = 2'd0, K_DF = 2'd1, K_C = 2'd2, K_UPD = 2'd3} kind_t;

  // =====================================================================================
  // seed registers (no reset)
  // =====================================================================================
  logic [511:0]  seed0;
  logic [1023:0] seed1, seed2;
  always_ff @(posedge clk) begin
    if (seed_we) begin
      case (seed_slot)
        2'd0:    if (!seed_word[3]) seed0[64*seed_word[2:0] +: 64] <= seed_wdata;
        2'd1:    seed1[64*seed_word +: 64] <= seed_wdata;
        default: seed2[64*seed_word +: 64] <= seed_wdata;
      endcase
    end
  end

  // =====================================================================================
  // cores
  // =====================================================================================
  logic [NCORE-1:0] c_start, c_busy, c_done, c_dnx;
  logic [255:0]     c_dgst [NCORE];
  logic [511:0]     blk_q;
  logic             st_v, st_cont;
  logic [CW-1:0]    st_core;
  logic [255:0]     cv_bus;        // cv_in of the starting core (shared by all cores)

  for (genvar k = 0; k < NCORE; k++) begin : g_core
    assign c_start[k] = st_v && (st_core == CW'(k));
    sm3_core #(.CV_REG(1'b0)) u_core (
      .clk(clk), .rst_n(rst_n), .start(c_start[k]), .blk(blk_q), .cv_in(cv_bus),
      .busy(c_busy[k]), .done(c_done[k]), .done_nx(c_dnx[k]), .dgst(c_dgst[k]));
  end

  // core job records
  localparam int PW = (NPOOL > 1) ? $clog2(NPOOL) : 1;
  logic [NCORE-1:0] c_act, c_hold, c_ctr, c_last;
  logic [NCORE-1:0] c_ph, c_pv;    // owns a pool entry / current block's cv is that entry
  logic [PW-1:0]    c_pe   [NCORE];
  logic [2:0]       c_ctx  [NCORE];
  kind_t            c_kind [NCORE];
  logic [1:0]       c_blk  [NCORE];

  // ctx_prio_hi is registered (it is a slowly changing class selection)
  logic [NCTX-1:0]  prio_q;

  // V read mux owner: the install's C-chunk steps (else the dispatcher)
  logic             vbusy;

  // result sequencer state (see below)
  typedef enum logic [1:0] {R_DF = 2'd0, R_C = 2'd1, R_UPD = 2'd2, R_INST = 2'd3} rop_t;
  logic           rs_busy;
  rop_t           rs_op;
  logic [CW-1:0]  rs_core;
  logic [2:0]     rs_ctx;
  logic           rs_ctr;
  logic [3:0]     rs_step;
  logic [63:0]    rs_h;
  logic [1:0]     rs_cy;

  // chaining-value pool
  logic [255:0]     pool [NPOOL];
  logic [NPOOL-1:0] pool_busy;
  logic             pool_ok;
  logic [PW-1:0]    pool_free;
  always_comb begin
    pool_ok   = ~&pool_busy;
    pool_free = '0;
    for (int e = NPOOL - 1; e >= 0; e--) if (!pool_busy[e]) pool_free = PW'(e);
  end

  // =====================================================================================
  // context registers
  // =====================================================================================
  logic [NCTX-1:0] alloc, stopped, x_hl, x_multi, upd_iss, h_rdy, inst;
  logic [1:0]      df_iss [NCTX], df_got [NCTX], c_iss [NCTX], c_got [NCTX];
  logic [7:0]      x_tag  [NCTX], x_slen [NCTX];
  logic [1:0]      x_slot [NCTX];
  logic [3:0]      x_lane [NCTX];
  logic [11:0]     x_genb [NCTX];
  logic [7:0]      oi     [NCTX], dblk [NCTX];
  logic [5:0]      cred   [NCTX];
  logic [7:0]      nblk   [NCTX];        // ceil(gen_bytes/32), registered at ctx_start
  logic [1:0]      dfnb   [NCTX];        // df chain blocks (1..3), registered at ctx_start
  logic [NCTX-1:0] odone, cnz;           // all OUT jobs of the Generate issued / credits != 0
  logic [15:0]     rc     [NCTX], dseq [NCTX];
  logic [439:0]    V      [NCTX];

  // derived per-context state
  logic [NCTX-1:0] v_ok, c_ok, need, r_df1, r_df2, r_c1, r_c2, r_upd, r_out, r_any;
  logic [NCTX-1:0] inst_rdy, inflight;
  always_comb begin
    for (int x = 0; x < NCTX; x++) begin
      v_ok[x]  = &df_got[x];
      c_ok[x]  = &c_got[x];
      need[x]  = x_multi[x] | (odone[x] & cnz[x]);
      r_df1[x] = alloc[x] & ~stopped[x] & ~df_iss[x][0] & (pool_ok | (dfnb[x] == 2'd1));
      r_df2[x] = alloc[x] & ~stopped[x] & ~df_iss[x][1] & (pool_ok | (dfnb[x] == 2'd1));
      // jobs whose block is built from V wait while the install uses the V read mux
      r_c1[x]  = alloc[x] & ~stopped[x] & v_ok[x] & ~inst[x] & ~vbusy & need[x] & ~c_iss[x][0] & pool_ok;
      r_c2[x]  = alloc[x] & ~stopped[x] & v_ok[x] & ~inst[x] & ~vbusy & need[x] & ~c_iss[x][1] & pool_ok;
      r_upd[x] = alloc[x] & ~stopped[x] & v_ok[x] & ~inst[x] & ~vbusy & need[x] & ~upd_iss[x] & pool_ok;
      r_out[x] = alloc[x] & ~stopped[x] & v_ok[x] & ~inst[x] & ~vbusy & ~odone[x] & cnz[x];
      r_any[x] = r_df1[x] | r_df2[x] | r_c1[x] | r_c2[x] | r_upd[x] | r_out[x];
      inst_rdy[x] = alloc[x] & ~stopped[x] & v_ok[x] & c_ok[x] & h_rdy[x] & odone[x] & ~inst[x];
    end
  end

  // =====================================================================================
  // dispatcher (decision cycle)
  // =====================================================================================
  logic [NCORE-1:0] isout, freev, contv;
  logic             dnx_any, cont, fresh;
  logic [CW-1:0]    kd, kf;
  logic [2:0]       fx;          // fresh context
  logic             fany;
  always_comb begin
    for (int k = 0; k < NCORE; k++) isout[k] = (c_kind[k] == K_OUT);
    freev   = ~c_act | (c_dnx & isout);
    contv   = c_dnx & c_act & ~c_last;
    dnx_any = |c_dnx;
    cont    = |contv;
    kd = '0;
    for (int k = NCORE - 1; k >= 0; k--) if (c_dnx[k]) kd = CW'(k);
    kf = '0;
    for (int k = NCORE - 1; k >= 0; k--) if (freev[k]) kf = CW'(k);
    fany = 1'b0;
    fx   = '0;
    for (int x = NCTX - 1; x >= 0; x--) if (r_any[x]) begin fx = 3'(x); fany = 1'b1; end
    for (int x = NCTX - 1; x >= 0; x--) if (r_any[x] & prio_q[x]) fx = 3'(x);
    fresh = !cont && fany && (|freev);
  end

  // fresh job kind of the selected context
  kind_t f_kind;
  logic  f_ctr;
  always_comb begin
    f_ctr = 1'b0;
    if      (r_df1[fx]) f_kind = K_DF;
    else if (r_df2[fx]) begin f_kind = K_DF; f_ctr = 1'b1; end
    else if (r_c1[fx])  f_kind = K_C;
    else if (r_c2[fx])  begin f_kind = K_C; f_ctr = 1'b1; end
    else if (r_upd[fx]) f_kind = K_UPD;
    else                f_kind = K_OUT;
  end

  // ---------------- block builder ----------------
  logic [2:0]  b_ctx;
  logic        b_ctr;
  logic [1:0]  b_blk;
  kind_t       b_kind;
  assign b_ctx  = cont ? c_ctx[kd] : fx;
  assign b_ctr  = cont ? c_ctr[kd] : f_ctr;
  assign b_blk  = cont ? c_blk[kd] + 2'd1 : 2'd0;
  assign b_kind = cont ? c_kind[kd] : f_kind;

  // DF block b of chain ctr: message ctr || 00 00 01 B8 || tag || seed[0:slen] || lane || pad
  logic [511:0]  dfblk;
  logic [1023:0] sv;
  logic [7:0]    b_slen;
  logic          b_hl;
  logic [10:0]   b_bits;
  logic          b_lastblk;
  always_comb begin
    logic [8:0] L;
    case (x_slot[b_ctx])
      2'd0:    sv = {512'h0, seed0};
      2'd1:    sv = seed1;
      default: sv = seed2;
    endcase
    b_slen    = x_slen[b_ctx];
    b_hl      = x_hl[b_ctx];
    L         = 9'd6 + 9'(b_slen) + (b_hl ? 9'd2 : 9'd0);
    b_bits    = {L, 3'b000} > 12'd2047 ? 11'd0 : 11'({L, 3'b000});
    b_lastblk = (b_blk == dfnb[b_ctx] - 2'd1);
    for (int j = 0; j < 64; j++) begin
      logic [9:0] s;           // seed byte index of this lane (m - 6), signed range
      logic [7:0] sb;
      logic [7:0] bv;
      s = 10'(64 * b_blk) + 10'(j) - 10'd6;
      // seed byte 64b + j - 6: (j + 122) mod 128 serves b = 0 (j >= 6) and b = 2 (j < 6)
      case (b_blk)
        2'd1:    sb = sv[8*(j+58) +: 8];
        default: sb = sv[8*((j+122)%128) +: 8];
      endcase
      if (b_blk == 2'd0 && j < 6) begin
        case (j)
          0:       bv = b_ctr ? 8'h02 : 8'h01;
          3:       bv = 8'h01;
          4:       bv = 8'hB8;
          5:       bv = x_tag[b_ctx];
          default: bv = 8'h00;
        endcase
      end else if (s < 10'(b_slen)) begin
        bv = sb;
      end else if (b_hl && s == 10'(b_slen)) begin
        bv = {4'h0, x_lane[b_ctx]};
      end else if (s == 10'(b_slen) + (b_hl ? 10'd2 : 10'd0)) begin
        bv = 8'h80;
      end else begin
        bv = 8'h00;
      end
      if (b_lastblk && j == 62) bv = {5'h0, b_bits[10:8]};
      if (b_lastblk && j == 63) bv = b_bits[7:0];
      dfblk[511 - 8*j -: 8] = bv;
    end
  end

  logic [439:0] vsel, vplus;
  logic [511:0] blk_d;
  assign vsel  = V[vbusy ? rs_ctx : fx];
  assign vplus = vsel + 440'(oi[fx]);
  always_comb begin
    case (b_kind)
      K_DF:  blk_d = dfblk;
      K_C:   blk_d = cont ? {448'h0, 64'd488}
                          : {6'h0, b_ctr, ~b_ctr, 32'h0000_01B8, 8'h00, vsel, 8'h80, 16'h0};
      K_UPD: blk_d = cont ? {448'h0, 64'd448} : {8'h03, vsel, 8'h80, 56'h0};
      default: blk_d = {vplus, 8'h80, 64'd440};
    endcase
  end

  // =====================================================================================
  // result sequencer: held chain digests -> V / C,H store; V install
  // =====================================================================================

  logic           fin_v;
  logic [CW-1:0]  fin_core;
  logic [2:0]     fin_ctx;

  // digest port: chain continuation start > OUT delivery > result sequencer
  logic [255:0]   port;
  logic [CW-1:0]  pc;
  logic           pfree;
  assign pc     = (st_v && st_cont) ? st_core : fin_v ? fin_core : rs_core;
  assign port   = c_dgst[pc] ^ (c_pv[pc] ? pool[c_pe[pc]] : SM3_IV);
  assign pfree  = !fin_v && !(st_v && st_cont);
  assign cv_bus = st_cont ? port : SM3_IV;

  // held-core / install pick
  logic           h_any, i_any;
  logic [CW-1:0]  hk;
  logic [2:0]     ix;
  always_comb begin
    h_any = |c_hold;
    hk = '0;
    for (int k = NCORE - 1; k >= 0; k--) if (c_hold[k]) hk = CW'(k);
    i_any = |inst_rdy;
    ix = '0;
    for (int x = NCTX - 1; x >= 0; x--) if (inst_rdy[x]) ix = 3'(x);
  end

  // SRAM
  logic        m_en, m_we;
  logic [63:0] m_wmask, m_wdata, m_rdata;
  logic [6:0]  m_addr;
  sram_1rw_128x64 u_chstore (
    .clk(clk), .en(m_en), .we(m_we), .wmask(m_wmask), .addr(m_addr), .wdata(m_wdata),
    .rdata(m_rdata));

  // sequencer step decode
  logic        rs_adv;        // step performed this cycle
  logic        rs_fin;        // last step
  logic        v_we;
  logic [439:0] v_wmask, v_wdata;
  logic [2:0]  inst_k;        // C chunk processed in an INST step
  logic        inst_isc;
  logic [65:0] inst_sum;
  logic [63:0] vchunk, vchunk_q;
  // INST read order: H0 C0 H1 C1 H2 C2 H3 C3 C4 C5 C6 (step s issues read s; processes s-1)
  function automatic logic [3:0] inst_word(input logic [3:0] s);
    case (s)
      4'd0: inst_word = 4'd8;   4'd1: inst_word = 4'd0;
      4'd2: inst_word = 4'd9;   4'd3: inst_word = 4'd1;
      4'd4: inst_word = 4'd10;  4'd5: inst_word = 4'd2;
      4'd6: inst_word = 4'd11;  4'd7: inst_word = 4'd3;
      4'd8: inst_word = 4'd4;   4'd9: inst_word = 4'd5;
      default: inst_word = 4'd6;
    endcase
  endfunction

  always_comb begin
    logic [3:0] pw0;
    // the step that issues the SRAM read of C_k also reads V chunk k (registered in vchunk_q)
    pw0   = inst_word(rs_step);
    vbusy = rs_busy && (rs_op == R_INST) && (rs_step <= 4'd10) && !pw0[3];
  end

  always_comb begin
    logic [3:0] w;
    m_en = 1'b0; m_we = 1'b0; m_wmask = '1; m_addr = '0; m_wdata = '0;
    rs_adv = 1'b0; rs_fin = 1'b0;
    v_we = 1'b0; v_wmask = '0; v_wdata = '0;
    inst_k = '0; inst_isc = 1'b0;
    w = '0;
    vchunk = '0;
    inst_sum = '0;
    if (rs_busy) begin
      case (rs_op)
        R_DF: if (pfree) begin
          rs_adv = 1'b1; rs_fin = 1'b1; v_we = 1'b1;
          if (!rs_ctr) begin v_wmask = {{256{1'b1}}, 184'h0}; v_wdata = {port, 184'h0}; end
          else         begin v_wmask = {256'h0, {184{1'b1}}}; v_wdata = {256'h0, port[255:72]}; end
        end
        R_C: if (pfree) begin
          // C = d1 || d2[255:72]; chunk k = C[64k+63:64k]
          rs_adv = 1'b1; m_en = 1'b1; m_we = 1'b1;
          if (!rs_ctr) begin              // d1 -> C[439:184]: words 2(hi 8 b), 3, 4, 5, 6
            w = 4'd2 + rs_step;
            case (rs_step)
              4'd0: begin m_wmask = {8'hFF, 56'h0}; m_wdata = {port[7:0], 56'h0}; end
              4'd1: m_wdata = port[71:8];
              4'd2: m_wdata = port[135:72];
              4'd3: m_wdata = port[199:136];
              default: begin m_wdata = {8'h0, port[255:200]}; rs_fin = 1'b1; end
            endcase
          end else begin                  // d2[255:72] -> C[183:0]: words 0, 1, 2(lo 56 b)
            w = rs_step;
            case (rs_step)
              4'd0: m_wdata = port[135:72];
              4'd1: m_wdata = port[199:136];
              default: begin m_wmask = {8'h0, {56{1'b1}}}; m_wdata = {8'h0, port[255:200]};
                             rs_fin = 1'b1; end
            endcase
          end
          m_addr = {rs_ctx, w};
        end
        R_UPD: if (pfree) begin
          rs_adv = 1'b1; m_en = 1'b1; m_we = 1'b1;
          m_addr  = {rs_ctx, 4'd8 + rs_step};
          m_wdata = port[64*rs_step[1:0] +: 64];
          rs_fin  = (rs_step == 4'd3);
        end
        default: begin                    // R_INST
          rs_adv = 1'b1;
          if (rs_step <= 4'd10) begin
            m_en = 1'b1; m_we = 1'b0;
            m_addr = {rs_ctx, inst_word(rs_step)};
          end
          // process the word read in step rs_step-1
          if (rs_step != 4'd0) begin
            logic [3:0] pw;
            pw = inst_word(rs_step - 4'd1);
            if (!pw[3]) begin
              inst_isc = 1'b1;
              inst_k   = pw[2:0];
              vchunk   = vchunk_q;
              inst_sum = 66'(vchunk) + 66'(m_rdata) + ((pw[2:0] <= 3'd3) ? 66'(rs_h) : 66'd0)
                       + ((pw[2:0] == 3'd0) ? 66'(rc[rs_ctx]) : 66'd0) + 66'(rs_cy);
              v_we = 1'b1;
              for (int k = 0; k < 7; k++) begin
                if (pw[2:0] == 3'(k)) begin
                  if (k == 6) begin
                    v_wmask[439:384] = '1;
                    v_wdata[439:384] = inst_sum[55:0];
                  end else begin
                    v_wmask[64*k +: 64] = '1;
                    v_wdata[64*k +: 64] = inst_sum[63:0];
                  end
                end
              end
            end
          end
          rs_fin = (rs_step == 4'd11);
        end
      endcase
    end
  end

  // =====================================================================================
  // sequential: control
  // =====================================================================================
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st_v <= 1'b0; st_cont <= 1'b0; st_core <= '0; prio_q <= '0;
      c_act <= '0; c_hold <= '0; c_ctr <= '0; c_last <= '0; c_ph <= '0; c_pv <= '0;
      pool_busy <= '0;
      for (int k = 0; k < NCORE; k++) begin
        c_ctx[k] <= '0; c_kind[k] <= K_OUT; c_blk[k] <= '0; c_pe[k] <= '0;
      end
      fin_v <= 1'b0; fin_core <= '0; fin_ctx <= '0;
      rs_busy <= 1'b0; rs_op <= R_DF; rs_core <= '0; rs_ctx <= '0; rs_ctr <= 1'b0;
      rs_step <= '0; rs_cy <= '0;
      alloc <= '0; stopped <= '0; x_hl <= '0; x_multi <= '0; upd_iss <= '0; h_rdy <= '0;
      inst <= '0;
      for (int x = 0; x < NCTX; x++) begin
        df_iss[x] <= '0; df_got[x] <= '0; c_iss[x] <= '0; c_got[x] <= '0;
        x_tag[x] <= '0; x_slen[x] <= '0; x_slot[x] <= '0; x_lane[x] <= '0; x_genb[x] <= '0;
        oi[x] <= '0; dblk[x] <= '0; cred[x] <= '0; rc[x] <= '0; dseq[x] <= '0;
        nblk[x] <= '0; dfnb[x] <= '0; odone[x] <= 1'b0; cnz[x] <= 1'b0;
      end
      blk_valid <= 1'b0; blk_ctx <= '0; blk_nbytes <= '0; blk_gen_last <= 1'b0; blk_seq <= '0;
    end else begin
      // ---------------- dispatcher ----------------
      prio_q  <= ctx_prio_hi;
      st_v    <= cont | fresh;
      st_cont <= cont;
      st_core <= cont ? kd : kf;
      if (dnx_any && isout[kd]) c_act[kd] <= 1'b0;                  // OUT finishes (may be reused below)
      if (dnx_any && c_act[kd] && c_last[kd] && !isout[kd]) c_hold[kd] <= 1'b1;
      if (cont) begin
        c_blk[kd]  <= b_blk;
        c_last[kd] <= (c_kind[kd] == K_DF) ? (b_blk == dfnb[c_ctx[kd]] - 2'd1) : 1'b1;
      end else if (fresh) begin
        c_act[kf]  <= 1'b1;
        c_ctx[kf]  <= fx;
        c_kind[kf] <= f_kind;
        c_ctr[kf]  <= f_ctr;
        c_blk[kf]  <= 2'd0;
        c_last[kf] <= (f_kind == K_OUT) || (f_kind == K_DF && dfnb[fx] == 2'd1);
        c_pv[kf]   <= 1'b0;
        c_ph[kf]   <= !((f_kind == K_OUT) || (f_kind == K_DF && dfnb[fx] == 2'd1));
        c_pe[kf]   <= pool_free;
        if (!((f_kind == K_OUT) || (f_kind == K_DF && dfnb[fx] == 2'd1)))
          pool_busy[pool_free] <= 1'b1;
      end
      // continuation start: from now on the core's cv is its pool entry
      if (st_v && st_cont) c_pv[st_core] <= 1'b1;
      fin_v    <= dnx_any && isout[kd] && c_act[kd];
      fin_core <= kd;
      fin_ctx  <= c_ctx[kd];

      // ---------------- result sequencer ----------------
      if (!rs_busy) begin
        rs_step <= '0;
        rs_cy   <= '0;
        if (h_any) begin
          rs_busy <= 1'b1;
          rs_core <= hk;
          rs_ctx  <= c_ctx[hk];
          rs_ctr  <= c_ctr[hk];
          rs_op   <= (c_kind[hk] == K_DF) ? R_DF : (c_kind[hk] == K_C) ? R_C : R_UPD;
        end else if (i_any) begin
          rs_busy <= 1'b1;
          rs_ctx  <= ix;
          rs_op   <= R_INST;
          inst[ix] <= 1'b1;
        end
      end else if (rs_adv) begin
        rs_step <= rs_step + 4'd1;
        if (inst_isc) rs_cy <= inst_sum[65:64];
        if (rs_fin) begin
          rs_busy <= 1'b0;
          if (rs_op != R_INST) begin
            c_hold[rs_core] <= 1'b0;
            c_act[rs_core]  <= 1'b0;
            if (c_ph[rs_core]) pool_busy[c_pe[rs_core]] <= 1'b0;
          end
        end
      end

      // ---------------- contexts ----------------
      for (int x = 0; x < NCTX; x++) begin
        logic issue_x, out_x;
        issue_x = fresh && (fx == 3'(x));
        out_x   = issue_x && (f_kind == K_OUT);
        if (ctx_start && ctx_id == 3'(x) && !alloc[x]) begin
          alloc[x]   <= 1'b1;
          stopped[x] <= 1'b0;
          x_tag[x]   <= ctx_tag;
          x_slot[x]  <= ctx_seed_slot;
          x_slen[x]  <= ctx_seed_len;
          x_hl[x]    <= ctx_has_lane;
          x_lane[x]  <= ctx_lane;
          x_genb[x]  <= ctx_gen_bytes;
          x_multi[x] <= ctx_multi;
          df_iss[x]  <= '0;
          df_got[x]  <= '0;
          c_iss[x]   <= '0;
          c_got[x]   <= '0;
          upd_iss[x] <= 1'b0;
          h_rdy[x]   <= 1'b0;
          oi[x]      <= '0;
          cred[x]    <= {5'h0, credit_inc[x]};
          cnz[x]     <= credit_inc[x];
          odone[x]   <= 1'b0;
          nblk[x]    <= 8'((13'(ctx_gen_bytes) + 13'd31) >> 5);
          dfnb[x]    <= 2'(((9'd6 + 9'(ctx_seed_len) + (ctx_has_lane ? 9'd2 : 9'd0) + 9'd8) >> 6) + 9'd1);
          rc[x]      <= 16'd1;
          dseq[x]    <= '0;
          dblk[x]    <= '0;
        end else begin
          if (ctx_stop[x]) stopped[x] <= 1'b1;
          begin
            logic [5:0] cn;
            cn = cred[x] + {5'h0, credit_inc[x]} - {5'h0, out_x};
            cred[x] <= cn;
            cnz[x]  <= (cn != 6'd0);
          end
          if (issue_x) begin
            case (f_kind)
              K_DF:    df_iss[x][f_ctr] <= 1'b1;
              K_C:     c_iss[x][f_ctr]  <= 1'b1;
              K_UPD:   upd_iss[x]       <= 1'b1;
              default: begin
                oi[x]    <= oi[x] + 8'd1;
                odone[x] <= (oi[x] + 8'd1 == nblk[x]);
              end
            endcase
          end
          if (rs_busy && rs_adv && rs_fin && rs_ctx == 3'(x)) begin
            case (rs_op)
              R_DF:  df_got[x][rs_ctr] <= 1'b1;
              R_C:   c_got[x][rs_ctr]  <= 1'b1;
              R_UPD: h_rdy[x]          <= 1'b1;
              default: begin
                inst[x]    <= 1'b0;
                oi[x]      <= '0;
                odone[x]   <= 1'b0;
                h_rdy[x]   <= 1'b0;
                upd_iss[x] <= 1'b0;
                rc[x]      <= rc[x] + 16'd1;
              end
            endcase
          end
          if (fin_v && fin_ctx == 3'(x)) begin
            dseq[x] <= dseq[x] + 16'd1;
            dblk[x] <= (dblk[x] == nblk[x] - 8'd1) ? 8'd0 : dblk[x] + 8'd1;
          end
          if (alloc[x] && stopped[x] && !inflight[x]) alloc[x] <= 1'b0;
        end
      end

      // ---------------- delivery ----------------
      blk_valid <= fin_v;
      if (fin_v) begin
        blk_ctx      <= fin_ctx;
        blk_seq      <= dseq[fin_ctx];
        blk_gen_last <= (dblk[fin_ctx] == nblk[fin_ctx] - 8'd1);
        blk_nbytes   <= ((dblk[fin_ctx] == nblk[fin_ctx] - 8'd1) && (x_genb[fin_ctx][4:0] != 5'd0))
                        ? {1'b0, x_genb[fin_ctx][4:0]} : 6'd32;
      end
    end
  end

  // something of context x still in flight (blocks on cores, pending delivery, sequencer)
  always_comb begin
    for (int x = 0; x < NCTX; x++) begin
      inflight[x] = (fin_v && fin_ctx == 3'(x)) || (rs_busy && rs_ctx == 3'(x)) || inst[x];
      for (int k = 0; k < NCORE; k++)
        if (c_act[k] && c_ctx[k] == 3'(x)) inflight[x] = 1'b1;
    end
  end
  assign ctx_busy = alloc;

  // =====================================================================================
  // datapath registers (no reset)
  // =====================================================================================
  always_ff @(posedge clk) begin
    if (cont | fresh) blk_q <= blk_d;
    if (st_v && st_cont) pool[c_pe[st_core]] <= port;
    if (fin_v) begin
      for (int i = 0; i < 32; i++) blk_data[8*i +: 8] <= port[255 - 8*i -: 8];
    end
    if (rs_busy && rs_op == R_INST && rs_adv && rs_step != 4'd0 && inst_word(rs_step - 4'd1) >= 4'd8)
      rs_h <= m_rdata;
    if (rs_busy && rs_op == R_INST && rs_step == 4'd0) rs_h <= '0;
    if (vbusy) begin
      logic [3:0] vw;
      vw = inst_word(rs_step);
      vchunk_q <= (vw[2:0] == 3'd6) ? {8'h0, vsel[439:384]} : vsel[64*vw[2:0] +: 64];
    end
    for (int x = 0; x < NCTX; x++) begin
      if (v_we && rs_ctx == 3'(x)) begin
        for (int b = 0; b < 440; b++) if (v_wmask[b]) V[x][b] <= v_wdata[b];
      end
    end
  end

  logic unused;
  assign unused = ^lvl;

endmodule
