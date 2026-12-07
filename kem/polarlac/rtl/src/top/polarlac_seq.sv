// polarlac_seq: operation sequencer of polarlac_top.
//  - command accept / status (busy, done, res_valid, err, dec_fail), random-byte intake, seed/m/z/ss registers
//  - XOF job issue (EXPAND/PKSEED/G/H/GENA/CAND), candidate manager (nonce order, FFT screening, speculative NTT,
//    role assignment, KeyGen overflow rounds), FFT feeder, PAU / CODEC / polar dispatch, SKS copy engine.
// Role ordinals: KeyGen round roles 0..3 = s0,s1,e0,e1; Enc / re-enc roles 0..3 = r0,r1,e1_0,e1_1, e2 = the
// candidate following the 4th accepted one (unscreened), as in the reference sample_screened_polyvec order.
module polarlac_seq
  import polarlac_pkg::*;
(
  input  logic         clk,
  input  logic         rst_n,
  // command / status
  input  logic         cmd_valid,
  input  logic [1:0]   cmd_op,
  input  logic [2:0]   cmd_set,
  output logic         cmd_ready,
  output logic         busy,
  output logic         done,
  output logic         res_valid,
  output logic         err,
  output logic         dec_fail,
  // random bytes
  input  logic         rnd_valid,
  input  logic [63:0]  rnd_data,
  output logic         rnd_ready,
  // host access to Z (write) and Z/SS registers (read)
  input  logic         hz_we,
  input  logic [2:0]   hz_addr,
  input  logic [63:0]  hz_wdata,
  output logic [511:0] z_r,
  output logic [511:0] ss_r,
  output logic [2:0]   sks_slot0,
  output logic [2:0]   sks_slot1,
  output logic [3:0][2:0] pa_slot,  // POLY slots o[2..5] of the current op (polar A group home; registers)
  output logic [2:0]   op_set,
  output logic [1:0]   op_cur,
  // XOF
  output logic         x_job_valid,
  input  logic         x_job_ready,
  output logic [2:0]   x_job_type,
  output logic [3:0]   x_job_tag,
  output logic [1:0]   x_job_prio,
  output logic         x_job_i,
  output logic         x_job_j,
  output logic         x_job_trans,
  output logic [7:0]   x_job_nonce,
  output logic [2:0]   x_job_slot,
  output logic         x_job_seedsel,
  output logic [511:0] seed_r,
  output logic [511:0] m_r,
  input  logic         x_jdone,
  input  logic [3:0]   x_jdone_tag,
  output logic         x_cand_flush,
  output logic         x_op_clear,
  input  logic         x_idle,
  input  logic [511:0] x_ss_g,
  input  logic [511:0] x_ss_h,
  // PAU
  output logic         p_cmd_valid,
  input  logic         p_cmd_ready,
  output logic [1:0]   p_op,
  output logic [2:0]   p_src,
  output logic [2:0]   p_dst,
  output logic         p_ct_poly,
  output logic         p_x_from_a,
  output logic [2:0]   p_x0_sel,
  output logic [2:0]   p_x1_sel,
  output logic [2:0]   p_y0_slot,
  output logic [2:0]   p_y1_slot,
  output logic         p_e_en,
  output logic [2:0]   p_e_slot,
  output logic         p_dst_stream,
  input  logic         p_done,
  // CODEC
  output logic         c_cmd_valid,
  input  logic         c_cmd_ready,
  output logic [2:0]   c_op,
  output logic         c_k,
  output logic         c_wr_seed,
  output logic [2:0]   c_dst,
  output logic [2:0]   c_cslot,
  output logic         c_cmp,
  output logic         c_cmp_clear,
  input  logic         c_done,
  input  logic         c_ovf,
  input  logic         c_mismatch,
  // FFT screen
  output logic         f_start,
  input  logic         f_start_ready,
  output logic         f_abort,
  output logic         f_cin_valid,
  input  logic         f_cin_ready,
  output logic [31:0]  f_cin_data,
  input  logic         f_res_valid,
  input  logic         f_res_accept,
  output logic         fr_en,
  output logic [2:0]   fr_sel,
  output logic [4:0]   fr_addr,
  input  logic [63:0]  fr_rdata,
  // polar decoder
  output logic         pd_start,
  input  logic         pd_idle,
  input  logic         pd_done,
  input  logic [511:0] pd_m,
  // copy engine POLY ports
  output logic         cpr_en,
  output logic [2:0]   cpr_sel,
  output logic [6:0]   cpr_addr,
  input  logic [127:0] cpr_rdata,
  output logic         cpw_en,
  output logic [2:0]   cpw_sel,
  output logic [6:0]   cpw_addr,
  output logic [127:0] cpw_wdata,
  // debug / coverage
  output logic         dbg_mdec_valid,
  output logic [511:0] dbg_mdec,
  output logic         ev_fft_reject,
  output logic         ev_spec_rollback,
  output logic         ev_kg_overflow
);
  localparam int LA = 2;            // candidate look-ahead beyond the needed count

  logic fin_ok;     // all work of the operation complete (defined below)
  // ------------------------------------------------------------------ op state
  typedef enum logic [1:0] {S_IDLE, S_RUN, S_FIN, S_FIN2} st_t;
  st_t st;
  logic [1:0] op;
  logic [2:0] set;
  logic       star;
  logic [7:0] nw;          // POLY words per poly
  logic       n1024;
  assign op_set = set;
  assign op_cur = op;
  assign star   = (set == 3'd4);
  assign nw     = f_nw(set);
  assign n1024  = nw[7];

  logic rdy_q;                       // 0 in reset, 1 from the first edge after release
  logic dfl_q;                       // Dec compare result, presented on dec_fail with done
  assign cmd_ready = rdy_q && (st == S_IDLE);
  assign busy      = (st != S_IDLE);
  wire accept = cmd_valid && cmd_ready;
  wire legal  = (cmd_op != 2'd3) && (cmd_set <= 3'd4);

  // slot map
  logic [2:0] sks0, sks1;
  assign sks_slot0 = sks0;
  assign sks_slot1 = sks1;
  logic [2:0] o [0:5];        // the six slots other than sks0/sks1 (ascending), latched at accept
  logic [2:0] o_c [0:5];
  for (genvar j = 0; j < 4; j++) begin : g_pa_slot
    assign pa_slot[j] = o[2 + j];
  end
  always_comb begin
    int n;
    n = 0;
    for (int s = 0; s < 6; s++) o_c[s] = 3'd0;
    for (int s = 0; s < 8; s++) begin
      if (s[2:0] != sks0 && s[2:0] != sks1 && n < 6) begin
        o_c[n] = s[2:0];
        n++;
      end
    end
  end

  // ------------------------------------------------------------------ random intake
  logic [4:0] rcnt;          // beats received
  logic [4:0] rneed;         // beats needed
  logic [3:0] mb;            // |m| beats
  assign mb = f_mbeats(set);
  // registered ready (computed one cycle ahead) keeps the host handshake off the 512-bit capture enables
  logic rr_q;
  assign rnd_ready = rr_q;
  wire  rnd_fire = rnd_valid && rnd_ready;
  wire  seed_ok  = (op == OP_KG) && (rcnt >= 5'd8);
  wire  m_ok     = (op == OP_ENC) && (rcnt >= rneed);
  wire  rnd_all  = (rcnt >= rneed);

  // ------------------------------------------------------------------ task flags
  // XOF fixed jobs: tag 0 EXPAND, 1 PKSEED, 2 G, 3 H, 4..7 GENA(i,j)
  logic [7:0] xi, xd;        // issued / done
  // PAU tasks
  localparam int PT_ROW0 = 0, PT_ROW1 = 1, PT_BU0 = 2, PT_BU1 = 3, PT_BV = 4, PT_IU0 = 5, PT_IU1 = 6,
                 PT_IV = 7, PT_NCT0 = 8, PT_NCT1 = 9, PT_BSU = 10, PT_ISU = 11, PT_NTTC = 12, PT_NONE = 15;
  localparam int CT_PKC0 = 0, CT_PKC1 = 1, CT_PKD0 = 2, CT_PKD1 = 3, CT_ENCM = 4, CT_UIN0 = 5, CT_UIN1 = 6,
                 CT_HATM = 7, CT_UOUT0 = 8, CT_UOUT1 = 9, CT_VOUT = 10, CT_NONE = 15;
  logic [15:0] pi, pd;       // PAU task issued / PAU done
  logic [15:0] ci, cd;       // CODEC task issued / done
  logic [3:0]  p_cur, c_cur; // current task
  logic [3:0]  p_cur_e;      // candidate entry of a PT_NTTC
  logic        p_busy, c_busy;
  logic        cp_iss, cp_done;   // SKS copy
  logic        pd_iss, pd_dn;     // polar
  logic        t_busy;            // non-Star T slot holds a BMUL result not yet consumed by INTT
  logic        ovf_acc;           // overflow seen in this KeyGen round
  logic        cm_on;             // candidate manager active
  logic        encp;              // Enc-type phase (Enc, or Dec after m')
  logic        renc;              // re-encryption (compare mode)
  logic [1:0]  round;

  logic       fe_busy;         // FFT feeder: feeding in progress
  logic [3:0] fe_e;            // entry being fed
  // ------------------------------------------------------------------ candidate manager
  localparam int NE = 8;
  logic [7:0]  nxt_nonce;        // nonce of the next candidate to issue (window entries are allocated in nonce order)
  logic        e_wr  [0:NE-1];
  logic        e_fq  [0:NE-1];   // fed / feeding to FFT
  logic        e_fed [0:NE-1];   // feed complete
  logic        e_fd  [0:NE-1];   // verdict known
  logic        e_acc [0:NE-1];
  logic [1:0]  e_nst [0:NE-1];   // 0 none, 1 running, 2 done
  logic [2:0]  e_cs  [0:NE-1];
  logic        e_csv [0:NE-1];
  logic [2:0]  e_ps  [0:NE-1];
  logic        e_psv [0:NE-1];
  logic [7:0]  cs_free;          // CAND slots free
  logic [7:0]  ps_free;          // POLY slots free for candidate NTT
  logic [3:0]  nttmask;
  logic        cm_U;             // e2 needed

  // Candidate-manager view, computed in entry space. bq[e][f] = entry f precedes entry e in nonce order: on allocation
  // an entry's row is set to the entries then valid and its column is cleared in every other row, so the order is
  // independent of entry position and entries can leave the window from any position. Prefix counts are popcounts over
  // bq rows; "first in order" picks are entries with no earlier hit. Ordinals of non-rejected entries are distinct,
  // so role / presumed-role hits are unique and are encoded by OR.
  function automatic logic [3:0] pc8(input logic [7:0] x);
    pc8 = '0;
    for (int i = 0; i < 8; i++) pc8 = pc8 + {3'd0, x[i]};
  endfunction
  logic [7:0]  bq [0:NE-1];
  logic [7:0]  fV, fA, fU, fR, fW, fQ, fN0, fN2, fFE;
  logic [3:0]  accb  [0:NE-1];
  logic [3:0]  undb  [0:NE-1];
  logic [3:0]  ordp  [0:NE-1];
  logic [4:0]  nonrej;
  logic        role_hit [0:3];
  logic [3:0]  role_e   [0:3];   // entry index of role r
  logic        role_ok  [0:3];   // role final and (if NTT role) NTT done
  logic        pr_hit   [0:3];   // presumed role r exists with NTT done (speculative operand)
  logic [3:0]  pr_e     [0:3];
  logic        e2_hit;
  logic [3:0]  e2_e;
  logic        scr_hit;  logic [3:0] scr_e;   // next entry to screen
  logic        ntt_hit;  logic [3:0] ntt_e;   // next entry to NTT
  logic [7:0]  r3_upto;
  logic [7:0]  r3q;
  logic [7:0]  ev_q;                          // entry valid (registered window membership)                       // entries at or before role 3
  always_comb begin
    logic [7:0] scr_c, ntt_c, e2_c;
    for (int e = 0; e < NE; e++) begin
      fV[e] = ev_q[e];
      fA[e] = e_fd[e] && e_acc[e];  fU[e] = !e_fd[e];  fR[e] = e_fd[e] && !e_acc[e];
      fW[e] = e_wr[e]; fQ[e] = e_fq[e]; fN0[e] = (e_nst[e] == 2'd0); fN2[e] = (e_nst[e] == 2'd2);
      fFE[e] = fe_busy && (fe_e[2:0] == e[2:0]);
    end
    nonrej = {1'b0, pc8(fV & ~fR)};
    for (int r = 0; r < 4; r++) begin role_hit[r] = 1'b0; role_e[r] = '0; role_ok[r] = 1'b0; pr_hit[r] = 1'b0; pr_e[r] = '0; end
    e2_hit = 1'b0; e2_e = '0; scr_hit = 1'b0; scr_e = '0; ntt_hit = 1'b0; ntt_e = '0; r3_upto = '0;
    for (int e = 0; e < NE; e++) begin
      accb[e] = pc8(fA & fV & bq[e]);
      undb[e] = pc8(fU & fV & bq[e]);
      ordp[e] = accb[e] + undb[e];
    end
    for (int e = 0; e < NE; e++) begin
      for (int r = 0; r < 4; r++) begin
        if (fV[e] && !fR[e] && ordp[e] == r && fN2[e]) begin pr_hit[r] = 1'b1; pr_e[r] = pr_e[r] | e[3:0]; end
        if (fV[e] && undb[e] == 0 && fA[e] && accb[e] == r) begin
          role_hit[r] = 1'b1; role_e[r] = role_e[r] | e[3:0];
          role_ok[r] = role_ok[r] | (!nttmask[r] || fN2[e]);
          if (r == 3) r3_upto = r3_upto | (fV & bq[e]) | (8'd1 << e);
        end
      end
      e2_c[e]  = fV[e] && undb[e] == 0 && accb[e] == 4 && cm_U;
      scr_c[e] = fV[e] && fW[e] && !fQ[e] && fU[e] && ordp[e] < 4;
      ntt_c[e] = fV[e] && fW[e] && !fR[e] && fN0[e] && ordp[e] < 4 && !fFE[e] && nttmask[ordp[e][1:0]];
    end
    for (int e = 0; e < NE; e++) begin
      if (e2_c[e]  && !(|(e2_c  & bq[e]))) begin e2_hit  = 1'b1; e2_e  = e2_e  | e[3:0]; end
      if (scr_c[e] && !(|(scr_c & bq[e]))) begin scr_hit = 1'b1; scr_e = scr_e | e[3:0]; end
      if (ntt_c[e] && !(|(ntt_c & bq[e]))) begin ntt_hit = 1'b1; ntt_e = ntt_e | e[3:0]; end
    end
  end

  // An entry can become e2 iff accb <= 4 <= ordp; e2 is not screened by the reference, so a speculative screen
  // reject must not free its CAND copy until e2 is determined to be another entry.
  logic [7:0] e2_cand;
  always_comb
    for (int e = 0; e < NE; e++)
      e2_cand[e] = cm_U && fV[e] && accb[e] <= 4 && ordp[e] >= 4 && !(e2_hit && e2_e != e[3:0]);

  // entries that are final NTT roles (their CAND copy is no longer needed once fed and transformed)
  logic is_ntt_role [0:NE-1];
  always_comb begin
    for (int e = 0; e < NE; e++) is_ntt_role[e] = 1'b0;
    for (int r = 0; r < 4; r++) if (role_hit[r] && nttmask[r]) is_ntt_role[role_e[r]] = 1'b1;
  end
  // lowest free slots
  logic [2:0] cs_pick, ps_pick;
  logic       cs_any, ps_any;
  always_comb begin
    cs_any = |cs_free; ps_any = |ps_free; cs_pick = '0; ps_pick = '0;
    for (int s = 7; s >= 0; s--) begin
      if (cs_free[s]) cs_pick = s[2:0];
      if (ps_free[s]) ps_pick = s[2:0];
    end
  end

  // ------------------------------------------------------------------ slot assignment per op
  logic [2:0] sl_b0, sl_b1, sl_T, sl_U0, sl_U1, sl_S0, sl_S1;
  always_comb begin
    sl_b0 = o[0]; sl_b1 = o[1];
    sl_U0 = o[0]; sl_U1 = o[1];
    sl_S0 = sks0; sl_S1 = n1024 ? sks1 : o[5];
    sl_T  = star ? e_ps[role_e[2]] : o[2];
  end
  wire [2:0] sl_Tsu = o[2];
  wire [2:0] sl_TV  = star ? e_ps[role_e[2]] : o[5];   // v accumulator (non-Star: dedicated slot)

  // ------------------------------------------------------------------ FFT feeder
  logic [2:0] fe_cs;
  logic [5:0] fe_rd;           // next word to read
  logic [5:0] fe_nwords;
  logic       fe_rinfl;        // read in flight
  logic [63:0] fe_buf;  logic fe_bv;  logic fe_half;
  logic [63:0] fe_nbuf; logic fe_nbv;
  logic [3:0] fq_q [0:3];      // verdict order queue
  logic [2:0] fq_n;
  logic       start_feed;
  assign fe_nwords = {1'b0, nw[7:3]} << 1;  // N/32 words (8/8/16/32)
  // feeder may not read a CAND slot that the PAU is reading (NTT of the same entry)
  wire pau_reads_e = p_busy && (p_cur == PT_NTTC);
  assign start_feed = (st == S_RUN) && !fin_ok && cm_on && scr_hit && !fe_busy && (e_nst[scr_e] != 2'd1) && f_start_ready && (fq_n < 3'd3) &&
                      !codec_reads(scr_e) &&
                      !(pau_reads_e && p_cur_e == scr_e);
  assign f_start = start_feed;
  assign fr_en   = fe_busy && (fe_rd != fe_nwords) && !fe_rinfl && !fe_nbv;
  assign fr_sel  = fe_cs;
  assign fr_addr = fe_rd[4:0];
  assign f_cin_valid = fe_bv;
  assign f_cin_data  = fe_half ? fe_buf[63:32] : fe_buf[31:0];
  wire beat_fire = fe_bv && f_cin_ready;
  wire word_done = beat_fire && fe_half;

  // a CAND slot read by the CODEC (e1 / e2) must not be fed / transformed at the same time
  function automatic logic cand_quiet(input logic [3:0] e);
    cand_quiet = !(fe_busy && fe_e == e) && (e_nst[e] != 2'd1);
  endfunction

  logic       c_rd_on;  logic [3:0] c_rd_e;    // CODEC job reading a candidate's CAND slot
  function automatic logic codec_reads(input logic [3:0] e);
    codec_reads = c_rd_on && (c_rd_e == e);
  endfunction

  // ------------------------------------------------------------------ dispatch selection
  // PAU task selection
  logic [3:0] p_sel;
  logic       p_go, p_stream_c;   // p_stream_c: task also starts a CODEC job
  logic       c_idle_now, p_idle_now;
  assign p_idle_now = !p_busy && !p_cmd_valid;
  assign c_idle_now = !c_busy && !c_cmd_valid;
  wire ga_row0 = xd[4] && xd[5];
  wire ga_row1 = xd[6] && xd[7];
  wire roles_r = role_ok[0] && role_ok[1];
  wire pr01    = pr_hit[0] && pr_hit[1];
  // speculative BMUL records (non-stream BMUL tasks PT_BU0, PT_BU1, PT_BV): operand entries used for r0/r1
  // Star BU0/BU1 also record the e1_i entry (rec2), their E operand.
  logic [3:0] rec0 [0:4], rec1 [0:4], rec2 [0:4];
  logic [4:0] inv_pend;
  logic [15:0] c_inv;          // CODEC stream job whose result is invalidated (redo after it finishes)
  logic        cmp_redo;       // (unused: per-job compare results make a global redo unnecessary)
  logic [2:0]  mmj;            // per-job compare mismatch: UOUT0, UOUT1, VOUT (last valid run of each job)
  function automatic logic spec_valid(input int t);
    spec_valid = pr01 && pr_e[0] == rec0[t] && pr_e[1] == rec1[t] &&
                 (!(star && (t == PT_BU0 || t == PT_BU1)) ||
                  (pr_hit[(t == PT_BU0) ? 2 : 3] && pr_e[(t == PT_BU0) ? 2 : 3] == rec2[t]));
  endfunction
  function automatic logic spec_final(input int t);
    spec_final = role_hit[0] && role_hit[1] && role_e[0] == rec0[t] && role_e[1] == rec1[t] &&
                 (!(star && (t == PT_BU0 || t == PT_BU1)) ||
                  (role_hit[(t == PT_BU0) ? 2 : 3] && role_e[(t == PT_BU0) ? 2 : 3] == rec2[t]));
  endfunction
  always_comb begin
    p_sel = PT_NONE;
    p_stream_c = 1'b0;
    if (st == S_RUN && !fin_ok && p_idle_now) begin
      if (op == OP_KG) begin
        if (!pi[PT_ROW0] && ga_row0 && roles_r && role_ok[2] && c_idle_now) begin
          p_sel = PT_ROW0; p_stream_c = 1'b1;
        end else if (pi[PT_ROW0] && !pi[PT_ROW1] && ga_row1 && roles_r && role_ok[3] && c_idle_now) begin
          p_sel = PT_ROW1; p_stream_c = 1'b1;
        end
      end
      if (op == OP_DEC && p_sel == PT_NONE) begin
        if (!pi[PT_ISU] && pd[PT_BSU] && c_idle_now && pd_idle) begin
          p_sel = PT_ISU; p_stream_c = 1'b1;
        end else if (!pi[PT_BSU] && (star ? (cd[CT_UIN0] && cd[CT_UIN1]) : (pd[PT_NCT0] && pd[PT_NCT1])) &&
                     (n1024 || cp_done)) begin
          p_sel = PT_BSU;
        end else if (!star && !pi[PT_NCT0]) begin
          p_sel = PT_NCT0;
        end else if (!star && !pi[PT_NCT1]) begin
          p_sel = PT_NCT1;
        end
      end
      if (encp && p_sel == PT_NONE) begin
        if (!star && pd[PT_BU0] && spec_final(PT_BU0) && !pi[PT_IU0] && role_hit[2] && cand_quiet(role_e[2]) && c_idle_now) begin
          p_sel = PT_IU0; p_stream_c = 1'b1;
        end else if (!star && pd[PT_BU1] && spec_final(PT_BU1) && !pi[PT_IU1] && role_hit[3] && cand_quiet(role_e[3]) && c_idle_now) begin
          p_sel = PT_IU1; p_stream_c = 1'b1;
        end else if (pd[PT_BV] && spec_final(PT_BV) && !pi[PT_IV] && !cmp_redo && e2_hit && e_wr[e2_e] && cand_quiet(e2_e) && cd[CT_ENCM] && c_idle_now) begin
          p_sel = PT_IV; p_stream_c = 1'b1;
        end else if (!pi[PT_BU0] && ga_row0 && !cmp_redo &&
                     (star ? (pr01 && pr_hit[2] && c_idle_now) : (pr01 && !t_busy))) begin
          p_sel = PT_BU0; p_stream_c = star;
        end else if (!pi[PT_BU1] && ga_row1 && !cmp_redo &&
                     (star ? (pr01 && pr_hit[3] && c_idle_now) : (pr01 && !t_busy))) begin
          p_sel = PT_BU1; p_stream_c = star;
        end else if (!pi[PT_BV] && cd[CT_PKD0] && cd[CT_PKD1] &&
                     (star ? (roles_r && role_hit[2] && pd[PT_BU0] && spec_final(PT_BU0)) : pr01)) begin
          p_sel = PT_BV;
        end
      end
      if (p_sel == PT_NONE && cm_on && ntt_hit && ps_any && !(fe_busy && fe_e == ntt_e) &&
          !(start_feed && scr_e == ntt_e) && !codec_reads(ntt_e)) begin
        p_sel = PT_NTTC;
      end
    end
  end

  // CODEC standalone selection (only if PAU did not take the CODEC this cycle)
  logic [3:0] c_sel;
  always_comb begin
    c_sel = CT_NONE;
    if (st == S_RUN && !fin_ok && c_idle_now && !p_stream_c) begin
      if (op == OP_DEC && star && !ci[CT_UIN0]) c_sel = CT_UIN0;
      else if (op == OP_DEC && star && !ci[CT_UIN1]) c_sel = CT_UIN1;
      else if (((op == OP_ENC) || (op == OP_DEC && cd[CT_HATM])) && !ci[CT_PKD0]) c_sel = CT_PKD0;
      else if (((op == OP_ENC) || (op == OP_DEC && cd[CT_HATM])) && !ci[CT_PKD1]) c_sel = CT_PKD1;
      else if (((op == OP_ENC && m_ok) || (op == OP_DEC && pd_dn)) && !ci[CT_ENCM]) c_sel = CT_ENCM;
    end
  end

  // window maintenance: lowest free entry for the next candidate; rejected entries leave from any position once
  // nothing refers to them (rejected entries never count in ordinals, so dropping them changes no role)
  logic [7:0] rdrop;
  logic [2:0] ae;  logic ae_any;
  always_comb begin
    ae_any = !(&ev_q); ae = '0;
    for (int e = NE - 1; e >= 0; e--) if (!ev_q[e]) ae = e[2:0];
    for (int e = 0; e < NE; e++) begin
      rdrop[e] = (st == S_RUN) && fV[e] && fR[e] && !e_psv[e] && !e_csv[e] && !e2_cand[e] &&
                 !(fe_busy && fe_e[2:0] == e[2:0]);
      for (int t = PT_BU0; t <= PT_BV; t++)
        if ((pi[t] || inv_pend[t]) && (rec0[t] == e[3:0] || rec1[t] == e[3:0] || rec2[t] == e[3:0])) rdrop[e] = 1'b0;
      for (int q = 0; q < 4; q++) if (q < fq_n && fq_q[q] == e[3:0]) rdrop[e] = 1'b0;
    end
  end

 
  // XOF job selection
  logic       xs_go;
  logic [2:0] xs_type; logic [3:0] xs_tag; logic [1:0] xs_prio;
  logic       xs_i, xs_j, xs_trans, xs_seedsel; logic [7:0] xs_nonce; logic [2:0] xs_slot;
  logic       xs_cand;
  wire cand_issue_ok = cm_on && ae_any && cs_any && (nonrej < (5'd4 + {4'd0, cm_U} + LA[4:0]));
  always_comb begin
    xs_go = 1'b0; xs_type = '0; xs_tag = '0; xs_prio = '0; xs_i = 0; xs_j = 0; xs_trans = 0;
    xs_seedsel = 0; xs_nonce = '0; xs_slot = '0; xs_cand = 1'b0;
    if (st == S_RUN && !fin_ok && !x_job_valid) begin
      if (op == OP_KG && seed_ok && !xi[0]) begin
        xs_go = 1; xs_type = XJ_EXPAND; xs_tag = 4'd0; xs_prio = 2'd3;
      end else if (op != OP_KG && !xi[1]) begin
        xs_go = 1; xs_type = XJ_PKSEED; xs_tag = 4'd1; xs_prio = 2'd3;
      end else if (op == OP_DEC && !xi[3]) begin
        xs_go = 1; xs_type = XJ_H; xs_tag = 4'd3; xs_prio = 2'd2;
      end else if (((op == OP_ENC && m_ok) || (op == OP_DEC && pd_dn)) && !xi[2]) begin
        xs_go = 1; xs_type = XJ_G; xs_tag = 4'd2; xs_prio = 2'd3;
      end else if (cand_issue_ok) begin
        xs_go = 1; xs_type = XJ_CAND; xs_tag = {1'b1, cs_pick}; xs_cand = 1'b1;
        xs_prio = (nonrej < (5'd4 + {4'd0, cm_U})) ? 2'd2 : 2'd0;   // look-ahead candidates use idle cores only
        xs_nonce = nxt_nonce; xs_slot = cs_pick; xs_seedsel = (op != OP_KG);
      end else begin
        for (int g = 3; g >= 0; g--) begin
          if (!xi[4+g] && ((op == OP_KG) ? xd[0] : xd[1])) begin
            xs_go = 1; xs_type = XJ_GENA; xs_tag = 4'd4 + g[3:0]; xs_prio = 2'd1;
            xs_i = g[1]; xs_j = g[0]; xs_trans = (op != OP_KG);
          end
        end
      end
    end
  end

  // ------------------------------------------------------------------ end-of-op conditions
  always_comb begin
    fin_ok = 1'b0;
    case (op)
      OP_KG:  fin_ok = pd[PT_ROW1] && cd[CT_PKC1] && !ovf_acc && !p_busy && !c_busy &&
                       (n1024 || cp_done) && rnd_all && !c_cmd_valid && !p_cmd_valid;
      default: fin_ok = encp && !cmp_redo && (star ? (cd[CT_UOUT0] && cd[CT_UOUT1]) : (cd[CT_UOUT0] && cd[CT_UOUT1])) &&
                        cd[CT_VOUT] && xd[2] && (op != OP_DEC || xd[3]) && !p_busy && !c_busy &&
                        !p_cmd_valid && !c_cmd_valid && rnd_all;
    endcase
  end

  // KeyGen round result available
  wire kg_round_end = (op == OP_KG) && pd[PT_ROW1] && cd[CT_PKC1] && !c_busy && !p_busy;
 // ------------------------------------------------------------------ copy engine
  logic       cp_act;
  logic [6:0] cp_i;          // words read
  logic       cp_rv;         // read data valid next
  logic [6:0] cp_wi;
  logic [2:0] cp_src, cp_dst;
  logic [6:0] cp_sbase, cp_dbase;
  assign cpr_en   = cp_act && (cp_i != nw[6:0] || n1024) && (cp_i < nw[6:0]);
  assign cpr_sel  = cp_src;
  assign cpr_addr = cp_sbase + cp_i;
  assign cpw_en   = cp_rv;
  assign cpw_sel  = cp_dst;
  assign cpw_addr = cp_dbase + cp_wi;
  assign cpw_wdata = cpr_rdata;
  // KeyGen copy starts after the final round; Dec copy at start (non-1024 sets)
  wire cp_start_kg  = (op == OP_KG) && !n1024 && !cp_iss && kg_round_end && !ovf_acc;
  wire cp_start_dec = (op == OP_DEC) && !n1024 && !cp_iss;

  // ------------------------------------------------------------------ sequential
  logic fin_wait;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st <= S_IDLE; op <= '0; set <= '0;
      done <= 1'b0; res_valid <= 1'b0; err <= 1'b0; dec_fail <= 1'b0; rdy_q <= 1'b0; dfl_q <= 1'b0;
      rcnt <= '0; rneed <= '0; rr_q <= 1'b0;
      sks0 <= 3'd0; sks1 <= 3'd1;
      for (int s = 0; s < 6; s++) o[s] <= '0;
      xi <= '0; xd <= '0; pi <= '0; pd <= '0; ci <= '0; cd <= '0;
      p_cur <= PT_NONE; c_cur <= CT_NONE; p_cur_e <= '0; p_busy <= 1'b0; c_busy <= 1'b0;
      c_rd_on <= 1'b0; c_rd_e <= '0;
      cp_iss <= 1'b0; cp_done <= 1'b0; cp_act <= 1'b0; cp_i <= '0; cp_rv <= 1'b0; cp_wi <= '0;
      cp_src <= '0; cp_dst <= '0; cp_sbase <= '0; cp_dbase <= '0;
      pd_iss <= 1'b0; pd_dn <= 1'b0; t_busy <= 1'b0; ovf_acc <= 1'b0; cm_on <= 1'b0;
      encp <= 1'b0; renc <= 1'b0; round <= '0;
      nxt_nonce <= '0; cs_free <= 8'hFF; ps_free <= '0; r3q <= '0; ev_q <= '0;
      for (int e = 0; e < NE; e++) bq[e] <= '0;
      nttmask <= '0; cm_U <= 1'b0;
      for (int e = 0; e < NE; e++) begin
        e_wr[e] <= 0; e_fq[e] <= 0; e_fed[e] <= 0; e_fd[e] <= 0; e_acc[e] <= 0; e_nst[e] <= 0;
        e_cs[e] <= 0; e_csv[e] <= 0; e_ps[e] <= 0; e_psv[e] <= 0;
      end
      fe_busy <= 1'b0; fe_e <= '0; fe_cs <= '0; fe_rd <= '0; fe_rinfl <= 1'b0; fe_bv <= 1'b0; fe_half <= 1'b0;
      fe_nbv <= 1'b0; fq_n <= '0;
      for (int q = 0; q < 4; q++) fq_q[q] <= '0;
      x_job_valid <= 1'b0; p_cmd_valid <= 1'b0; c_cmd_valid <= 1'b0;
      x_cand_flush <= 1'b0; x_op_clear <= 1'b0; f_abort <= 1'b0; pd_start <= 1'b0; c_cmp_clear <= 1'b0;
      dbg_mdec_valid <= 1'b0; ev_fft_reject <= 1'b0; ev_spec_rollback <= 1'b0; ev_kg_overflow <= 1'b0;
      fin_wait <= 1'b0;
      inv_pend <= '0; c_inv <= '0; cmp_redo <= 1'b0; mmj <= '0;
      for (int t = 0; t < 5; t++) begin rec0[t] <= '0; rec1[t] <= '0; rec2[t] <= '0; end
    end else begin
      done <= 1'b0; rdy_q <= 1'b1;
      x_cand_flush <= 1'b0; x_op_clear <= 1'b0; f_abort <= 1'b0; pd_start <= 1'b0; c_cmp_clear <= 1'b0;
      dbg_mdec_valid <= 1'b0; ev_fft_reject <= 1'b0; ev_spec_rollback <= 1'b0; ev_kg_overflow <= 1'b0;

      case (st)
        // -------------------------------------------------------------- idle / accept
        S_IDLE: begin
          if (accept) begin
            res_valid <= 1'b0; err <= 1'b0; dec_fail <= 1'b0;
            if (!legal) begin
              st   <= S_FIN2;            // completes next cycle (no task, no random bytes)
              rneed <= '0; rcnt <= '0;
            end else begin
              st  <= S_RUN;
              op  <= cmd_op; set <= cmd_set;
              rcnt <= '0;
              rneed <= (cmd_op == OP_KG) ? (5'd8 + {1'b0, f_mbeats(cmd_set)}) :
                       (cmd_op == OP_ENC) ? {1'b0, f_mbeats(cmd_set)} : 5'd0;
              for (int s = 0; s < 6; s++) o[s] <= o_c[s];
              xi <= '0; xd <= '0; pi <= '0; pd <= '0; ci <= '0; cd <= '0; inv_pend <= '0; c_inv <= '0; cmp_redo <= 1'b0;
              cp_iss <= 1'b0; cp_done <= 1'b0; pd_iss <= 1'b0; pd_dn <= 1'b0; t_busy <= 1'b0;
              ovf_acc <= 1'b0; cm_on <= 1'b0; round <= '0;
              encp <= (cmd_op == OP_ENC); renc <= (cmd_op == OP_DEC);
              nxt_nonce <= '0; cs_free <= 8'hFF; ev_q <= '0;
              nttmask <= (cmd_op == OP_KG || cmd_set == 3'd4) ? 4'b1111 : 4'b0011;
              cm_U <= (cmd_op != OP_KG);
              for (int e = 0; e < NE; e++) begin
                e_wr[e] <= 0; e_fq[e] <= 0; e_fed[e] <= 0; e_fd[e] <= 0; e_acc[e] <= 0; e_nst[e] <= 0;
                e_csv[e] <= 0; e_psv[e] <= 0;
              end
              fq_n <= '0;
              x_op_clear <= 1'b1;
              c_cmp_clear <= 1'b1;
              mmj <= '0;
            end
          end
        end

        // -------------------------------------------------------------- run
        S_RUN: begin
          if (fin_ok) begin
            st <= S_FIN;
            x_cand_flush <= 1'b1;
            x_job_valid <= 1'b0;          // a job not accepted by now is dropped (none is needed any more)
            f_abort <= 1'b1;
            cm_on <= 1'b0;
            if (op == OP_DEC) begin
              dfl_q <= |mmj;
              ss_r <= (|mmj) ? x_ss_h : x_ss_g;
            end
          end
        end

        S_FIN: begin
          // all engines idle: XOF drops flushed candidate work within 2 cycles
          fin_wait <= 1'b1;
          if (fin_wait && x_idle && !fe_busy) begin
            fin_wait <= 1'b0;
            st <= S_IDLE; done <= 1'b1; res_valid <= 1'b1; dec_fail <= (op == OP_DEC) && dfl_q;
          end
        end

        S_FIN2: begin
          st <= S_IDLE; done <= 1'b1; err <= 1'b1;   // illegal command: err=1 with done, res_valid stays 0
        end
        default: st <= S_IDLE;
      endcase

      // ---------------------------------------------------------------- random intake
      rr_q <= (st == S_RUN) && ((rcnt + {4'd0, rnd_fire}) < rneed);
      if (rnd_fire) begin
        rcnt <= rcnt + 5'd1;
        if (op == OP_KG) begin
          if (rcnt < 5'd8) seed_r[64*rcnt[2:0] +: 64] <= rnd_data;
          else             z_r[64*rcnt[2:0] +: 64] <= rnd_data;
        end else begin
          m_r[64*rcnt[2:0] +: 64] <= rnd_data;
        end
      end
      if (hz_we && st == S_IDLE) z_r[64*hz_addr +: 64] <= hz_wdata;

      // ---------------------------------------------------------------- XOF jobs
      if (x_job_valid && x_job_ready) x_job_valid <= 1'b0;
      if (xs_go && st == S_RUN) begin
        x_job_valid <= 1'b1;
        x_job_type <= xs_type; x_job_tag <= xs_tag; x_job_prio <= xs_prio; x_job_i <= xs_i; x_job_j <= xs_j;
        x_job_trans <= xs_trans; x_job_nonce <= xs_nonce; x_job_slot <= xs_slot; x_job_seedsel <= xs_seedsel;
        if (xs_cand) begin
          e_wr[ae] <= 1'b0; e_fq[ae] <= 1'b0; e_fed[ae] <= 1'b0; e_fd[ae] <= 1'b0; e_acc[ae] <= 1'b0; e_nst[ae] <= 2'd0;
          e_cs[ae] <= cs_pick; e_csv[ae] <= 1'b1; e_psv[ae] <= 1'b0;
          cs_free[cs_pick] <= 1'b0;
          nxt_nonce <= nxt_nonce + 8'd1;
          ev_q[ae] <= 1'b1;
          for (int e = 0; e < NE; e++)
            if (e[2:0] == ae) bq[e] <= ev_q & ~rdrop & ~((kg_round_end && ovf_acc) ? r3q : 8'h00);
            else              bq[e][ae] <= 1'b0;
        end else begin
          xi[xs_tag[2:0]] <= 1'b1;
        end
      end
      if (x_jdone && st == S_RUN) begin
        if (!x_jdone_tag[3]) begin
          xd[x_jdone_tag[2:0]] <= 1'b1;
          // job completion side effects
          if (x_jdone_tag == 4'd0) begin              // EXPAND -> candidates (seed_se)
            cm_on <= 1'b1;
            ps_free <= 8'hFF;
          end
          if (x_jdone_tag == 4'd2) begin              // G -> ss, candidates (seed_enc)
            ss_r <= x_ss_g;
            cm_on <= 1'b1;
            ps_free <= '0;
            if (star) begin
              ps_free[o[2]] <= 1'b1; ps_free[o[3]] <= 1'b1; ps_free[o[4]] <= 1'b1; ps_free[o[5]] <= 1'b1;
            end else begin
              ps_free[o[3]] <= 1'b1; ps_free[o[4]] <= 1'b1;
            end
          end
        end else begin
          for (int e = 0; e < NE; e++)
            if (e_csv[e] && !e_wr[e] && e_cs[e] == x_jdone_tag[2:0]) e_wr[e] <= 1'b1;
        end
      end

      // ---------------------------------------------------------------- PAU dispatch
      if (p_cmd_valid && p_cmd_ready) begin
        p_cmd_valid <= 1'b0;
        p_busy <= 1'b1;
      end
      if (p_done) begin
        p_busy <= 1'b0;
        if (p_cur == PT_NTTC) begin
          e_nst[p_cur_e] <= 2'd2;
        end else if (p_cur <= PT_BV && inv_pend[p_cur]) begin
          // speculative result invalidated while running: redo
          pi[p_cur] <= 1'b0; inv_pend[p_cur] <= 1'b0;
          if (p_cur != PT_BV && !star) t_busy <= 1'b0;
        end else begin
          pd[p_cur] <= 1'b1;
          if (p_cur == PT_IU0 || p_cur == PT_IU1) t_busy <= 1'b0;
        end
        p_cur <= PT_NONE;
      end
      if (p_sel != PT_NONE) begin
        p_cmd_valid <= 1'b1;
        p_cur <= p_sel;
        p_op <= PO_BMUL; p_src <= '0; p_dst <= '0; p_ct_poly <= 1'b0; p_x_from_a <= 1'b1;
        p_x0_sel <= '0; p_x1_sel <= '0; p_y0_slot <= e_ps[pr_e[0]]; p_y1_slot <= e_ps[pr_e[1]];
        if (p_sel <= PT_BV) begin
          rec0[p_sel] <= pr_e[0]; rec1[p_sel] <= pr_e[1]; rec2[p_sel] <= pr_e[(p_sel == PT_BU0) ? 2 : 3];
        end
        p_e_en <= 1'b0; p_e_slot <= '0; p_dst_stream <= 1'b0;
        if (p_sel != PT_NTTC) pi[p_sel] <= 1'b1;
        case (p_sel)
          PT_ROW0, PT_ROW1: begin
            p_x0_sel <= (p_sel == PT_ROW0) ? 3'd0 : 3'd2;
            p_x1_sel <= (p_sel == PT_ROW0) ? 3'd1 : 3'd3;
            p_e_en <= 1'b1; p_e_slot <= e_ps[role_e[(p_sel == PT_ROW0) ? 2 : 3]];
            p_dst_stream <= 1'b1;
          end
          PT_BU0, PT_BU1: begin
            p_x0_sel <= (p_sel == PT_BU0) ? 3'd0 : 3'd2;
            p_x1_sel <= (p_sel == PT_BU0) ? 3'd1 : 3'd3;
            if (star) begin
              p_e_en <= 1'b1; p_e_slot <= e_ps[pr_e[(p_sel == PT_BU0) ? 2 : 3]];
              p_dst_stream <= 1'b1;
            end else begin
              p_dst <= o[2]; t_busy <= 1'b1;
            end
          end
          PT_BV: begin
            p_x_from_a <= 1'b0; p_x0_sel <= sl_b0; p_x1_sel <= sl_b1; p_dst <= sl_TV;
          end
          PT_IU0, PT_IU1: begin
            p_op <= PO_INTT; p_src <= sl_T;
          end
          PT_IV: begin
            p_op <= PO_INTT; p_src <= sl_TV;
          end
          PT_NCT0, PT_NCT1: begin
            p_op <= PO_NTT_CT; p_ct_poly <= (p_sel == PT_NCT1); p_dst <= (p_sel == PT_NCT0) ? sl_U0 : sl_U1;
          end
          PT_BSU: begin
            p_x_from_a <= 1'b0; p_x0_sel <= sl_U0; p_x1_sel <= sl_U1; p_y0_slot <= sl_S0; p_y1_slot <= sl_S1;
            p_dst <= sl_Tsu;
          end
          PT_ISU: begin
            p_op <= PO_INTT; p_src <= sl_Tsu;
            pd_start <= 1'b1; pd_iss <= 1'b1;
          end
          PT_NTTC: begin
            p_op <= PO_NTT_CAND; p_src <= e_cs[ntt_e]; p_dst <= ps_pick;
            p_cur_e <= ntt_e;
            e_nst[ntt_e] <= 2'd1; e_ps[ntt_e] <= ps_pick; e_psv[ntt_e] <= 1'b1;
            ps_free[ps_pick] <= 1'b0;
          end
          default: ;
        endcase
        // paired CODEC stream job
        if (p_stream_c) begin
          c_cmd_valid <= 1'b1;
          c_k <= 1'b0; c_wr_seed <= 1'b0; c_dst <= '0; c_cslot <= '0; c_cmp <= renc;
          if (renc) c_cmp_clear <= 1'b1;     // each compare job starts from a clear mismatch flag
          case (p_sel)
            PT_ROW0: begin c_op <= CO_PKC; c_k <= 1'b0; c_wr_seed <= 1'b1; c_cur <= CT_PKC0[3:0]; ci[CT_PKC0] <= 1'b1; end
            PT_ROW1: begin c_op <= CO_PKC; c_k <= 1'b1; c_cur <= CT_PKC1[3:0]; ci[CT_PKC1] <= 1'b1; end
            PT_BU0, PT_IU0: begin c_op <= CO_UOUT; c_k <= 1'b0; c_cslot <= e_cs[role_e[2]]; c_cur <= CT_UOUT0[3:0]; ci[CT_UOUT0] <= 1'b1;
                                  c_rd_on <= !star; c_rd_e <= role_e[2]; end
            PT_BU1, PT_IU1: begin c_op <= CO_UOUT; c_k <= 1'b1; c_cslot <= e_cs[role_e[3]]; c_cur <= CT_UOUT1[3:0]; ci[CT_UOUT1] <= 1'b1;
                                  c_rd_on <= !star; c_rd_e <= role_e[3]; end
            PT_IV:  begin c_op <= CO_VOUT; c_cslot <= e_cs[e2_e]; c_cur <= CT_VOUT[3:0]; ci[CT_VOUT] <= 1'b1;
                          c_rd_on <= 1'b1; c_rd_e <= e2_e; end
            PT_ISU: begin c_op <= CO_HATM; c_cmp <= 1'b0; c_cur <= CT_HATM[3:0]; ci[CT_HATM] <= 1'b1; end
            default: ;
          endcase
        end
      end

      // ---------------------------------------------------------------- CODEC dispatch
      if (c_cmd_valid && c_cmd_ready) begin
        c_cmd_valid <= 1'b0;
        c_busy <= 1'b1;
      end
      if (c_done) begin
        c_busy <= 1'b0;
        c_rd_on <= 1'b0;
        if (c_cur != CT_NONE) begin
          if (c_inv[c_cur]) begin ci[c_cur] <= 1'b0; c_inv[c_cur] <= 1'b0; end
          else begin
            cd[c_cur] <= 1'b1;
            if (c_cur == CT_UOUT0[3:0]) mmj[0] <= c_mismatch;
            if (c_cur == CT_UOUT1[3:0]) mmj[1] <= c_mismatch;
            if (c_cur == CT_VOUT[3:0])  mmj[2] <= c_mismatch;
          end
        end
        if ((c_cur == CT_PKC0 || c_cur == CT_PKC1) && c_ovf && !star) ovf_acc <= 1'b1;
        c_cur <= CT_NONE;
      end
      if (c_sel != CT_NONE) begin
        c_cmd_valid <= 1'b1;
        c_cur <= c_sel; ci[c_sel] <= 1'b1;
        c_k <= 1'b0; c_wr_seed <= 1'b0; c_dst <= '0; c_cslot <= '0; c_cmp <= 1'b0;
        case (c_sel)
          CT_UIN0: begin c_op <= CO_UIN; c_k <= 1'b0; c_dst <= sl_U0; end
          CT_UIN1: begin c_op <= CO_UIN; c_k <= 1'b1; c_dst <= sl_U1; end
          CT_PKD0: begin c_op <= CO_PKD; c_k <= 1'b0; c_dst <= sl_b0; end
          CT_PKD1: begin c_op <= CO_PKD; c_k <= 1'b1; c_dst <= sl_b1; end
          CT_ENCM: begin c_op <= CO_ENCM; end
          default: ;
        endcase
      end

      // ---------------------------------------------------------------- polar decoder
      if (pd_done && pd_iss && !pd_dn) begin
        pd_dn <= 1'b1;
        m_r <= pd_m;
        dbg_mdec_valid <= 1'b1;
        dbg_mdec <= pd_m;
        encp <= 1'b1;
      end

      // ---------------------------------------------------------------- KeyGen round end
      if (kg_round_end && ovf_acc && st == S_RUN) begin
        // overflow: drop this round's candidates (up to role 3), resample s,e with later nonces
        ev_kg_overflow <= 1'b1;
        ovf_acc <= 1'b0;
        round <= round + 2'd1;
        pi[PT_ROW0] <= 1'b0; pi[PT_ROW1] <= 1'b0; pd[PT_ROW0] <= 1'b0; pd[PT_ROW1] <= 1'b0;
        ci[CT_PKC0] <= 1'b0; ci[CT_PKC1] <= 1'b0; cd[CT_PKC0] <= 1'b0; cd[CT_PKC1] <= 1'b0;
        for (int e = 0; e < NE; e++) begin
          // (an entry allocated in this same cycle is never part of the dropped round)
          if (r3q[e] && !(xs_go && xs_cand && e[2:0] == ae)) begin
            ev_q[e] <= 1'b0;
            if (e_psv[e]) ps_free[e_ps[e]] <= 1'b1;
            if (e_csv[e]) cs_free[e_cs[e]] <= 1'b1;
            e_psv[e] <= 1'b0; e_csv[e] <= 1'b0;
          end
        end
      end
      r3q <= r3_upto;
      for (int e = 0; e < NE; e++) if (rdrop[e]) ev_q[e] <= 1'b0;

      // ---------------------------------------------------------------- copy engine
      if (cp_start_kg && st == S_RUN) begin
        cp_iss <= 1'b1; cp_act <= 1'b1; cp_i <= '0; cp_wi <= '0;
        cp_src <= e_ps[role_e[1]]; cp_dst <= e_ps[role_e[0]]; cp_sbase <= '0; cp_dbase <= nw[6:0];
      end else if (cp_start_dec && st == S_RUN) begin
        cp_iss <= 1'b1; cp_act <= 1'b1; cp_i <= '0; cp_wi <= '0;
        cp_src <= sks0; cp_dst <= o[5]; cp_sbase <= nw[6:0]; cp_dbase <= '0;
      end
      cp_rv <= cpr_en;
      if (cpr_en) cp_i <= cp_i + 7'd1;
      if (cp_rv) begin
        cp_wi <= cp_wi + 7'd1;
        if (cp_wi == nw[6:0] - 7'd1) begin
          cp_act <= 1'b0; cp_done <= 1'b1;
        end
      end
      // KeyGen: publish the s_ntt slots as the SKS map
      if (op == OP_KG && st == S_RUN && fin_ok) begin
        sks0 <= e_ps[role_e[0]];
        sks1 <= e_ps[role_e[1]];
      end

      // ---------------------------------------------------------------- FFT feeder
      if (start_feed) begin
        fe_busy <= 1'b1; fe_e <= scr_e; fe_cs <= e_cs[scr_e]; fe_rd <= '0; fe_rinfl <= 1'b0;
        fe_bv <= 1'b0; fe_half <= 1'b0; fe_nbv <= 1'b0;
        e_fq[scr_e] <= 1'b1;
      end
      if (fr_en) fe_rd <= fe_rd + 6'd1;
      fe_rinfl <= fr_en;
      if (fe_busy) begin
        // next-word buffer
        if (fe_rinfl) begin fe_nbuf <= fr_rdata; fe_nbv <= 1'b1; end
        // output word buffer
        if (fe_bv && beat_fire && !fe_half) fe_half <= 1'b1;
        if ((!fe_bv || word_done) && fe_nbv) begin
          fe_buf <= fe_nbuf; fe_bv <= 1'b1; fe_half <= 1'b0;
          if (!fe_rinfl) fe_nbv <= 1'b0;
        end else if (word_done) begin
          fe_bv <= 1'b0;
          if (fe_rd == fe_nwords && !fe_rinfl) begin
            fe_busy <= 1'b0; e_fed[fe_e] <= 1'b1;
          end
        end
      end
      // verdict queue (feeding order)
      begin
        logic pop;
        logic [2:0] nn;
        pop = f_res_valid && (fq_n != 3'd0);
        if (pop) begin
          e_fd[fq_q[0]] <= 1'b1; e_acc[fq_q[0]] <= f_res_accept;
          if (!f_res_accept) ev_fft_reject <= 1'b1;
          for (int q = 0; q < 3; q++) fq_q[q] <= fq_q[q+1];
        end
        nn = fq_n - (pop ? 3'd1 : 3'd0);
        if (start_feed) fq_q[nn[1:0]] <= scr_e;
        fq_n <= nn + (start_feed ? 3'd1 : 3'd0);
      end

      // ---------------------------------------------------------------- speculative BMUL invalidation
      if (st == S_RUN && !star) begin
        for (int t = PT_BU0; t <= PT_BV; t++) begin
          // ev_spec_rollback: one pulse per invalidated speculative BMUL (not repeated while it drains)
          if (pi[t] && !inv_pend[t] && !spec_valid(t) && !(p_sel == t[3:0])) begin
            if ((p_busy || p_cmd_valid) && p_cur == t[3:0] && !p_done) inv_pend[t] <= 1'b1;
            else begin
              pi[t] <= 1'b0; pd[t] <= 1'b0; inv_pend[t] <= 1'b0;
              if (t != PT_BV) t_busy <= 1'b0;
            end
            ev_spec_rollback <= 1'b1;
          end
        end
      end
      // Star: u_i streams (BU0 / BU1 + CODEC UOUT_i) issued on presumed roles
      if (st == S_RUN && star && encp) begin
        for (int t = PT_BU0; t <= PT_BU1; t++) begin
          if (pi[t] && !spec_valid(t) && !(p_sel == t[3:0])) begin
            ev_spec_rollback <= 1'b1;
            if (renc) begin
              // keep the record consistent so this does not re-trigger: mark the task for redo
              pi[t] <= 1'b0; pd[t] <= 1'b0;
              if ((p_busy || p_cmd_valid) && p_cur == t[3:0] && !p_done) inv_pend[t] <= 1'b1;
              if ((c_busy || c_cmd_valid) && c_cur == ((t == PT_BU0) ? CT_UOUT0 : CT_UOUT1) && !c_done) c_inv[(t == PT_BU0) ? CT_UOUT0 : CT_UOUT1] <= 1'b1;
              else begin ci[(t == PT_BU0) ? CT_UOUT0 : CT_UOUT1] <= 1'b0; cd[(t == PT_BU0) ? CT_UOUT0 : CT_UOUT1] <= 1'b0; end
            end else begin
              pi[t] <= 1'b0; pd[t] <= 1'b0;
              if ((p_busy || p_cmd_valid) && p_cur == t[3:0] && !p_done) inv_pend[t] <= 1'b1;
              if ((c_busy || c_cmd_valid) && c_cur == ((t == PT_BU0) ? CT_UOUT0 : CT_UOUT1) && !c_done) c_inv[(t == PT_BU0) ? CT_UOUT0 : CT_UOUT1] <= 1'b1;
              else begin ci[(t == PT_BU0) ? CT_UOUT0 : CT_UOUT1] <= 1'b0; cd[(t == PT_BU0) ? CT_UOUT0 : CT_UOUT1] <= 1'b0; end
            end
          end
        end
      end
      // compare rollback: once PAU and CODEC are idle, clear the mismatch flag and redo all compare jobs
      if (cmp_redo && !p_busy && !p_cmd_valid && !c_busy && !c_cmd_valid && p_sel == PT_NONE && c_sel == CT_NONE) begin
        cmp_redo <= 1'b0;
        c_cmp_clear <= 1'b1;
        pi[PT_BU0] <= 1'b0; pd[PT_BU0] <= 1'b0; pi[PT_BU1] <= 1'b0; pd[PT_BU1] <= 1'b0;
        pi[PT_IV] <= 1'b0; pd[PT_IV] <= 1'b0;
        ci[CT_UOUT0] <= 1'b0; cd[CT_UOUT0] <= 1'b0; ci[CT_UOUT1] <= 1'b0; cd[CT_UOUT1] <= 1'b0;
        ci[CT_VOUT] <= 1'b0; cd[CT_VOUT] <= 1'b0;
        inv_pend <= '0; c_inv <= '0;
      end

      // ---------------------------------------------------------------- slot release
      for (int e = 0; e < NE; e++) begin
        // POLY slot of a rejected candidate (speculative NTT discarded)
        if (e_psv[e] && e_fd[e] && !e_acc[e] && e_nst[e] != 2'd1 && !(p_sel == PT_NTTC && ntt_e == e[3:0])) begin
          e_psv[e] <= 1'b0; ps_free[e_ps[e]] <= 1'b1;
        end
        // CAND slot: rejected and not being read, or NTT-role entry fully consumed (fed + NTT done)
        if (e_csv[e] && !(fe_busy && fe_e == e[3:0]) && e_nst[e] != 2'd1 && !(start_feed && scr_e == e[3:0]) &&
            !(p_sel == PT_NTTC && ntt_e == e[3:0]) &&
            ((e_fd[e] && !e_acc[e] && !e2_cand[e]) || (e_fed[e] && e_nst[e] == 2'd2 && is_ntt_role[e]))) begin
          e_csv[e] <= 1'b0; cs_free[e_cs[e]] <= 1'b1;
        end
      end

      // abort / reset of per-op state at FIN
      if (st == S_FIN && !fin_wait) begin
        fe_busy <= 1'b0; fe_bv <= 1'b0; fe_nbv <= 1'b0; fq_n <= '0;
      end
    end
  end
endmodule
