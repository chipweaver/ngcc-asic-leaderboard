// xof_unit: PolarLAC XOF subsystem.
//
// pseudoXOF(out, msg): chunk c = SM3(msg || BE32(c)). For every job of every set the counter-dependent
// part of the message fits in ONE final ("tail") block, so a job is: a serial chain over its prefix
// blocks (G, H, EXPAND) or a stored midstate (CAND: seed block, 512/Star GenA: pk_seed block, others IV),
// followed by independent tail blocks (one per output chunk) that run on any core.
//
// Storage (area version 2): one 512-bit message staging buffer M (prefix blocks, G/H tail data, the
// EXPAND/G seed block, the PKSEED pk_seed block), R1 (pk_seed_o = ss_g_o), R2 (ss_h_o), mid_c (seed
// midstate), pkm (pk_seed bytes for Light/128/256, pk_seed midstate for 512/Star); a 64 x 64 SRAM stages
// the 3-plane ternary converter (Light/256).
module xof_unit #(
  parameter int NCORE = 4
) (
  input  logic         clk,
  input  logic         rst_n,
  input  logic [2:0]   set,
  // job interface
  input  logic         job_valid,
  output logic         job_ready,
  input  logic [2:0]   job_type,
  input  logic [3:0]   job_tag,
  input  logic [1:0]   job_prio,
  input  logic         job_i,
  input  logic         job_j,
  input  logic         job_trans,
  input  logic [7:0]   job_nonce,
  input  logic [2:0]   job_slot,
  input  logic         job_seedsel,
  input  logic [511:0] seed_r,
  input  logic [511:0] m_r,
  input  logic [511:0] z_r,
  output logic         jdone,
  output logic [3:0]   jdone_tag,
  input  logic         cand_flush,
  input  logic         op_clear,
  output logic         idle,
  output logic [511:0] pk_seed_o,
  output logic [511:0] ss_g_o,
  output logic [511:0] ss_h_o,
  // PK read (req/gnt)
  output logic         pkr_req,
  output logic [8:0]   pkr_addr,
  input  logic         pkr_gnt,
  input  logic [63:0]  pkr_rdata,
  // CT read (req/gnt), pair address
  output logic         ctr_req,
  output logic [7:0]   ctr_addr,
  input  logic         ctr_gnt,
  input  logic [127:0] ctr_rdata,
  // A write
  output logic         aw_en,
  output logic [1:0]   aw_sel,
  output logic [6:0]   aw_addr,
  output logic [79:0]  aw_wdata,
  // CAND write
  output logic         cw_en,
  output logic [2:0]   cw_sel,
  output logic [4:0]   cw_addr,
  output logic [63:0]  cw_wdata,
  // events
  output logic         ev_gena_extra,
  output logic         ev_gena_q4,
  output logic         ev_mid_reuse
);
  localparam int NJ = 8;                        // job table entries (any mix of job types)
  localparam int JW = 3;
  localparam int CW = (NCORE > 1) ? $clog2(NCORE) : 1;
  localparam int FD = NCORE;                    // result FIFO depth (<= 1 unconsumed result per core)
  localparam int FW = (FD > 1) ? $clog2(FD) : 1;

  localparam logic [2:0] T_EXP = 3'd0, T_PKS = 3'd1, T_G = 3'd2, T_H = 3'd3, T_GENA = 3'd4, T_CAND = 3'd5;
  localparam logic [2:0] PH_PRE = 3'd0, PH_TAIL = 3'd1, PH_WAIT = 3'd2, PH_FIN = 3'd3, PH_DONE = 3'd4,
                         PH_FETCH = 3'd5, PH_CONV = 3'd6;
  localparam logic [1:0] BS_TAIL = 2'd0, BS_SEEDR = 2'd1, BS_M = 2'd2, BS_R1 = 2'd3;
  localparam logic [1:0] BK_PRE = 2'd0, BK_TAIL = 2'd1, BK_SEED = 2'd2, BK_PKSB = 2'd3;
  localparam logic [1:0] IV_IV = 2'd0, IV_MIDC = 2'd1, IV_PKM = 2'd2, IV_V = 2'd3;
  localparam logic [255:0] SM3_IV = 256'h7380166f4914b2b9172442d7da8a0600a96f30bc163138aae38dee4db0fb0e4e;
  localparam logic [47:0] Q5 = 48'hf4960e5a0f01;
  localparam logic [38:0] Q4 = 39'h516c360c01;
  localparam logic [1:0] SF_IDLE = 2'd0, SF_MAIN = 2'd1, SF_Q4 = 2'd2;
  // tail block formats (data bytes tl, message length): see f_ftl / f_flen
  localparam logic [3:0] F_EXP = 4'd0, F_C = 4'd10, F_A01 = 4'd11, F_A2 = 4'd12, F_A34 = 4'd13;

  // ------------------------------------------------------------------ per-set constants
  logic [2:0] sr;   // registered set (static during an op)
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) sr <= 3'd0; else sr <= set;

  function automatic logic [6:0] f_P(input logic [2:0] s);           // PK_SEED_LEN = |m|
    case (s) 3'd0, 3'd1: f_P = 7'd16; 3'd2: f_P = 7'd32; default: f_P = 7'd64; endcase
  endfunction
  function automatic logic [3:0] f_MW(input logic [2:0] s);          // |m| in 64-bit words
    case (s) 3'd0, 3'd1: f_MW = 4'd2; 3'd2: f_MW = 4'd4; default: f_MW = 4'd8; endcase
  endfunction
  function automatic logic [3:0] f_MP(input logic [2:0] s);          // |m| in 128-bit pairs
    case (s) 3'd0, 3'd1: f_MP = 4'd1; 3'd2: f_MP = 4'd2; default: f_MP = 4'd4; endcase
  endfunction
  function automatic logic [5:0] f_nb(input logic [2:0] s, input logic [2:0] ty);  // prefix blocks
    f_nb = 6'd1;
    if (ty == T_G) case (s) 3'd0, 3'd1: f_nb = 6'd8; 3'd2: f_nb = 6'd17; 3'd3: f_nb = 6'd34; default: f_nb = 6'd40; endcase
    if (ty == T_H) case (s) 3'd0: f_nb = 6'd9; 3'd1: f_nb = 6'd10; 3'd2: f_nb = 6'd20; 3'd3: f_nb = 6'd41; default: f_nb = 6'd47; endcase
  endfunction
  function automatic logic [5:0] f_nch(input logic [2:0] s, input logic [2:0] ty); // output chunks
    case (ty)
      T_EXP, T_G: f_nch = (s >= 3'd3) ? 6'd4 : 6'd3;
      T_H:        f_nch = (s >= 3'd3) ? 6'd2 : 6'd1;
      T_CAND:     case (s) 3'd0: f_nch = 6'd3; 3'd1: f_nch = 6'd4; 3'd2: f_nch = 6'd6; 3'd3: f_nch = 6'd28; default: f_nch = 6'd16; endcase
      default:    case (s) 3'd0, 3'd1: f_nch = 6'd8; 3'd2: f_nch = 6'd16; 3'd3: f_nch = 6'd32; default: f_nch = 6'd43; endcase
    endcase
  endfunction
  function automatic logic [3:0] f_tfc(input logic [2:0] s, input logic [2:0] ty); // tail words/pairs to fetch
    if (ty == T_G) case (s) 3'd0, 3'd1: f_tfc = 4'd5; 3'd2, 3'd3: f_tfc = 4'd1; default: f_tfc = 4'd4; endcase
    else           case (s) 3'd0: f_tfc = 4'd3; 3'd1: f_tfc = 4'd1; 3'd2: f_tfc = 4'd2; 3'd3: f_tfc = 4'd0; default: f_tfc = 4'd2; endcase
  endfunction
  // tail format of a job: 0 EXPAND, 1..4 G (Light/128, 256, 512, Star), 5..9 H (set 0..4), 10 CAND,
  // 11..13 GENA (Light/128, 256, 512/Star)
  function automatic logic [3:0] f_fmt(input logic [2:0] s, input logic [2:0] ty);
    case (ty)
      T_G:     f_fmt = (s <= 3'd1) ? 4'd1 : 4'(s);
      T_H:     f_fmt = 4'd5 + 4'(s);
      T_CAND:  f_fmt = F_C;
      T_GENA:  f_fmt = (s <= 3'd1) ? F_A01 : (s == 3'd2) ? F_A2 : F_A34;
      default: f_fmt = F_EXP;
    endcase
  endfunction
  function automatic logic [5:0] f_ftl(input logic [3:0] f);          // data bytes in the tail block
    case (f)
      4'd1: f_ftl = 6'd34; 4'd2, 4'd3: f_ftl = 6'd4; 4'd4: f_ftl = 6'd26;
      4'd5: f_ftl = 6'd48; 4'd6: f_ftl = 6'd16; 4'd7: f_ftl = 6'd32; 4'd9: f_ftl = 6'd26;
      F_C: f_ftl = 6'd5; F_A01: f_ftl = 6'd23; F_A2: f_ftl = 6'd39; F_A34: f_ftl = 6'd7;
      default: f_ftl = 6'd0;
    endcase
  endfunction
  function automatic logic [14:0] f_flen(input logic [3:0] f);        // message bits incl. counter
    case (f)
      4'd1: f_flen = 15'd4400;  4'd2: f_flen = 15'd8768;  4'd3: f_flen = 15'd17472; 4'd4: f_flen = 15'd20720;
      4'd5: f_flen = 15'd5024;  4'd6: f_flen = 15'd5280;  4'd7: f_flen = 15'd10528; 4'd8: f_flen = 15'd21024;
      4'd9: f_flen = 15'd24304; F_C: f_flen = 15'd584;    F_A01: f_flen = 15'd216;  F_A2: f_flen = 15'd344;
      F_A34: f_flen = 15'd600;  default: f_flen = 15'd544;
    endcase
  endfunction

  // ------------------------------------------------------------------ state declarations
  // job table
  logic [NJ-1:0] jv, jgi, jgj, jgt, jss, jow_v, jst, jid;
  logic [1:0]    jrg  [NJ];   // 3-plane staging region of a CAND job
  logic [2:0]    jty  [NJ];
  logic [3:0]    jtag [NJ];
  logic [1:0]    jpr  [NJ];
  logic [7:0]    jnon [NJ];
  logic [2:0]    jslot[NJ];
  logic [2:0]    jph  [NJ];
  logic [5:0]    jic  [NJ];   // prefix: next block; tail: tails issued
  logic [CW-1:0] jow  [NJ];   // owner core (chain jobs)
  logic [1:0]    jfn  [NJ];   // final blocks still to issue: [0] seed block, [1] pk_seed block
  logic [1:0]    jfo  [NJ];   // final block results outstanding
  logic [NJ-1:0] older [NJ];  // older[a][b] = entry a older than entry b

  // storage
  logic [511:0]  mb, r1, r2;
  logic [255:0]  mid_c, pkm;
  logic          pkm_v, midc_v, midc_tag;
  logic          sb_v;                     // M reserved for the seed block of an EXPAND / G job
  logic          mb_full, mb_tail;
  logic [271:0]  gt;                       // G tail data (<= 34 bytes), keeps M free for the G seed block
  logic          gt_full;
  logic [JW-1:0] mb_job;
  logic [5:0]    mb_blk;
  // fetch engine
  logic          fe_busy, fe_tgt, fe_mem, fe_rv, fe_gt;
  logic [JW-1:0] fe_job;
  logic [3:0]    fe_k, fe_kend, fe_rk;
  logic [5:0]    fe_blk;
  // Star GenA issuer
  logic          st_act, st_ph, gena_ep;
  logic [JW-1:0] st_job;
  logic [31:0]  st_blk;
  logic [5:0]   st_ct;
  // serialized CAND stream issuer (Light/256/512)
  logic          cs_act;
  logic [JW-1:0] cs_job;
  logic [3:0]    rg_busy;   // 3-plane staging regions (Light: 4 x 16 rows, 256: 2 x 32 rows)
  logic [1:0]    rg_nx;
  // issue descriptor (start in the cycle after the pick)
  logic          d_v, d_chain, d_sph, d_ep, d_cand, d_reuse;
  logic [CW-1:0] d_core, d_ivown;
  logic [1:0]    d_iv, d_bk, d_bs;
  logic [3:0]    d_fmt;
  logic [5:0]    d_ct;
  logic [7:0]    d_e0;
  logic          d_e1;
  logic [31:0]   d_blk;
  logic [JW-1:0] d_job;
  // core metadata
  logic [JW-1:0] cm_job [NCORE];
  logic [1:0]    cm_bk  [NCORE];
  logic [5:0]    cm_ct  [NCORE];
  logic [NCORE-1:0] cm_sph, cm_ep, cm_cand, cm_res;
  // result FIFO
  logic [CW-1:0] fq_core [FD];
  logic [JW-1:0] fq_job  [FD];
  logic [1:0]    fq_bk   [FD];
  logic [5:0]    fq_ct   [FD];
  logic [2:0]    fq_ty   [FD];   // job type captured at push (no job-table lookup at the head)
  logic [FD-1:0] fq_sph, fq_ep, fq_kill, fq_cand;
  logic [FW-1:0] fq_rd, fq_wr;
  logic [FW:0]   fq_cnt;
  // consumer
  logic [1:0]    csub;
  // Star front end
  logic [1:0]    sf_ph;
  logic [JW-1:0] sf_job;
  logic [1:0]    sf_sel;
  logic [7:0]    sf_t;
  logic [4:0]    sf_off;
  logic [2:0]    sf_cc;
  logic [31:0]   sf_car;
  logic [31:0]   sf_blk;
  logic          sf_pv, sf_pq4, sf_pl;
  logic [47:0]   sf_px;
  // packer
  logic [69:0]   pk_buf;
  logic [2:0]    pk_n;
  logic [6:0]    pk_addr;
  // 512 CAND stream converter
  // (byte stream, 8 bytes per cycle: 7-byte groups -> 8 coefficients, 4 groups -> one CAND word)
  logic [47:0]   c5_acc;  // leftover bytes (< 7)
  logic [2:0]    c5_n;
  logic [47:0]   c5_wb;   // pending groups (< 4) of 16-bit codes
  logic [1:0]    c5_g;
  logic [4:0]    c5_w;
  // 3-plane conversion engine
  logic          cv_act, cv_rv;
  logic [1:0]    cv_rg;
  logic [JW-1:0] cv_job;
  logic [2:0]    cv_slot;
  logic [4:0]    cv_w;      // next word to read (reads pipelined: 3 per word)
  logic [3:0]    cv_rw;     // word of the read in flight
  logic [1:0]    cv_r, cv_rr;
  logic          cv_pp;
  logic [31:0]   cv_t0, cv_t1;

  // ------------------------------------------------------------------ SM3 cores
  logic [NCORE-1:0] c_start, c_abort, c_busy, c_done;
  logic [255:0] c_vout [NCORE];
  logic [255:0] c_vmid [NCORE];
  logic [5:0]   c_rnd  [NCORE];
  logic [511:0] blk_bus;
  logic [255:0] iv_bus;

  for (genvar gc = 0; gc < NCORE; gc++) begin : g_core
    xof_sm3_core u_core (
      .clk, .rst_n, .start(c_start[gc]), .abort(c_abort[gc]), .chain(d_chain), .iv(iv_bus), .blk(blk_bus),
      .busy(c_busy[gc]), .done(c_done[gc]), .v_out(c_vout[gc]), .v_mid(c_vmid[gc]), .rnd_o(c_rnd[gc]));
  end

  // start: descriptor registered in the pick cycle; a CAND start is cancelled by cand_flush
  logic d_fire;
  assign d_fire = d_v && !(d_cand && cand_flush);
  always_comb begin
    for (int c = 0; c < NCORE; c++) begin
      c_start[c] = d_fire && (d_core == CW'(c));
      c_abort[c] = cand_flush && c_busy[c] && cm_cand[c];
    end
  end

  // message block assembly (combinational from the descriptor, consumed by the starting core).
  // Tail block: data bytes [0,tl) (M for G/H, pk_seed + exseed/counter bytes for GenA, nonce for CAND),
  // BE32(chunk) at tl, 0x80 at tl+4, bit length at bytes 62..63. Every per-byte choice is a function of
  // the 4-bit format code d_fmt (no byte-granular shifting).
  logic [6:0] Pb;
  assign Pb = f_P(sr);
  always_comb begin
    logic [5:0]  tl;
    logic [14:0] ln;
    logic [5:0]  eo;
    logic        f_g, f_h, f_pk;
    logic [7:0]  ext [7];
    tl = f_ftl(d_fmt);
    ln = f_flen(d_fmt);
    f_g = (d_fmt >= 4'd1) && (d_fmt <= 4'd4);
    f_h = (d_fmt >= 4'd5) && (d_fmt <= 4'd9);
    f_pk = (d_fmt == F_A01) || (d_fmt == F_A2);
    eo = (d_fmt == F_A01) ? 6'd16 : (d_fmt == F_A2) ? 6'd32 : 6'd0;
    ext[0] = d_e0; ext[1] = {7'd0, d_e1}; ext[2] = 8'd0;
    ext[3] = d_blk[31:24]; ext[4] = d_blk[23:16]; ext[5] = d_blk[15:8]; ext[6] = d_blk[7:0];
    for (int p = 0; p < 64; p++) begin
      logic [7:0] dd, tb, b;
      dd = 8'd0;
      if (f_g) dd = (p < 34) ? gt[8*(p % 34) +: 8] : 8'd0;
      else if (f_h) dd = mb[8*p +: 8];
      else if (f_pk && (6'(p) < eo)) dd = pkm[255 - 8*(p % 32) -: 8];
      else
        for (int k = 0; k < 7; k++)
          if (6'(p) == eo + 6'(k)) dd = ext[k];
      if (6'(p) < tl)               tb = dd;
      else if (6'(p) == tl + 6'd3)  tb = {2'b00, d_ct};
      else if (6'(p) == tl + 6'd4)  tb = 8'h80;
      else if (p == 62)             tb = {1'b0, ln[14:8]};
      else if (p == 63)             tb = ln[7:0];
      else                          tb = 8'd0;
      case (d_bs)
        BS_SEEDR: b = seed_r[8*p +: 8];
        BS_M:     b = mb[8*p +: 8];
        BS_R1:    b = r1[8*p +: 8];
        default:  b = tb;
      endcase
      blk_bus[511 - 8*p -: 8] = b;
    end
    case (d_iv)
      IV_MIDC: iv_bus = mid_c;
      IV_PKM:  iv_bus = pkm;
      IV_V:    iv_bus = c_vmid[d_ivown];
      default: iv_bus = SM3_IV;
    endcase
  end

  // ------------------------------------------------------------------ result FIFO view
  logic             hd_v, hd_kill, hd_sph, hd_ep;
  logic [CW-1:0]    hd_core;
  logic [JW-1:0]    hd_job;
  logic [1:0]       hd_bk;
  logic [5:0]       hd_ct;
  logic [255:0]     hv;
  logic [7:0]       cb [32];
  logic [NCORE-1:0] has_ent;
  logic [2:0]       ahead [NCORE];
  // the head entry is kept in registers (hd_*), updated with the next head of the FIFO
  logic [NCORE-1:0] hd_sel;   // one-hot head core
  logic [2:0]       hd_ty;
  always_comb begin
    hv = '0;
    for (int c = 0; c < NCORE; c++) if (hd_sel[c]) hv = hv | c_vout[c];
    for (int k = 0; k < 32; k++) cb[k] = hv[255 - 8*k -: 8];
    for (int c = 0; c < NCORE; c++) begin
      has_ent[c] = 1'b0; ahead[c] = 3'd0;
      for (int k = 0; k < FD; k++) begin
        logic [FW-1:0] pos;
        pos = FW'(k) - fq_rd;
        if ((FW+1)'(pos) < fq_cnt && fq_core[k] == CW'(c)) begin
          has_ent[c] = 1'b1; ahead[c] = 3'(pos);
        end
      end
    end
  end

  // ------------------------------------------------------------------ issue: per-job next action
  logic [NJ-1:0] a_rdy, a_own;
  logic          sf_ev_x, sf_ev_q;      // Star events (from the front end, below)
  logic          mbr_pre [NJ];
  logic          ser;                   // CAND jobs issue one at a time (Light/256/512)
  assign ser = (sr == 3'd0) || (sr == 3'd2) || (sr == 3'd3);
  always_comb begin
    for (int e = 0; e < NJ; e++) begin
      logic [5:0] nch;
      logic       tdat;
      nch = f_nch(sr, jty[e]);
      tdat = (f_tfc(sr, jty[e]) != 4'd0);
      mbr_pre[e] = mb_full && !mb_tail && (mb_job == JW'(e)) && (mb_blk == jic[e]);
      a_rdy[e] = 1'b0; a_own[e] = 1'b0;
      case (jty[e])
        T_EXP: case (jph[e])
          PH_PRE:  a_rdy[e] = 1'b1;
          PH_TAIL: if (jic[e] == 6'd0) begin a_own[e] = 1'b1; a_rdy[e] = !sb_v && !mb_full; end
                   else a_rdy[e] = 1'b1;
          PH_FIN:  a_rdy[e] = (jfn[e] != 2'd0);
          default: ;
        endcase
        T_G, T_H: case (jph[e])
          PH_PRE:  begin a_own[e] = (jic[e] != 6'd0); a_rdy[e] = mbr_pre[e]; end
          PH_TAIL: begin
            a_own[e] = (jic[e] == 6'd0);
            if (jty[e] == T_G) a_rdy[e] = gt_full && (jic[e] != 6'd0 || (!sb_v && !mb_full));
            else               a_rdy[e] = !tdat || (mb_full && mb_tail && mb_job == JW'(e));
          end
          PH_FIN:  a_rdy[e] = (jfn[e] != 2'd0);
          default: ;
        endcase
        T_PKS:  a_rdy[e] = (jph[e] == PH_FIN) && (jfn[e] != 2'd0);
        T_GENA: if (jph[e] == PH_TAIL) begin
          // (a Star issue in an event cycle is harmless: its result carries the old epoch and is dropped,
          //  and the event handler overrides the st_*/jst/jid updates of that issue)
          if (sr == 3'd4) a_rdy[e] = pkm_v &&
                                     ((st_act && st_job == JW'(e)) || (!st_act && !jst[e]));
          else            a_rdy[e] = pkm_v && (jic[e] < nch);
        end
        T_CAND: if (jph[e] == PH_TAIL) begin
          a_rdy[e] = midc_v && (midc_tag == jss[e]) && !cand_flush && (jic[e] < nch) &&
                     (!ser || (cs_act && cs_job == JW'(e)) ||
                      (!cs_act && !jst[e] && (sr == 3'd3 || !rg_busy[rg_nx])));
        end
        default: ;
      endcase
      a_rdy[e] = a_rdy[e] && jv[e];
    end
  end

  // Issue pipeline: stage A (cycle T-2) picks core + job from registered readiness; stage B (T-1) revalidates
  // with the current state, registers the descriptor and updates the job; the core starts in T.
  // A and B alternate (at most one start every 2 cycles), so at most one core finishes per cycle and the
  // core finishing in T (rnd==62 in T-2) always gets the stage-A slot (idle-core picks are held off when a
  // core is at rnd==61) -> chained blocks start in the done cycle.
  logic [NJ-1:0]    a_rdy_r, a_own_r;
  logic             p_v;
  logic [JW-1:0]    p_w;
  logic [CW-1:0]    p_core;
  logic [NCORE-1:0] resv, fin2, hold, idlec, usable;
  logic [JW-1:0]    resv_job [NCORE];
  logic [NCORE-1:0] resv_r;              // registered copies for stage A (stage B rechecks resv)
  logic [NCORE-1:0] gok_r;
  logic [JW-1:0]    resv_job_r [NCORE];
  logic             f_v;
  logic [CW-1:0]    f_c;
  logic [FW+1:0]    fcnt_eff;
  always_comb begin
    for (int c = 0; c < NCORE; c++) begin resv[c] = 1'b0; resv_job[c] = '0; end
    for (int e = 0; e < NJ; e++)
      if (jv[e] && jow_v[e]) begin resv[jow[e]] = 1'b1; resv_job[jow[e]] = JW'(e); end
    fcnt_eff = (FW+2)'(fq_cnt) + (FW+2)'(|(c_done & cm_res));
    for (int c = 0; c < NCORE; c++) begin
      logic gok;
      fin2[c]  = c_busy[c] && (c_rnd[c] == 6'd62);
      hold[c]  = c_busy[c] && (c_rnd[c] == 6'd61);
      idlec[c] = !c_busy[c] && !(d_v && d_core == CW'(c)) && !(p_v && p_core == CW'(c));
      // result guard: the core's unconsumed result (if any) must be <= 2 places from the FIFO head.
      // gok_r is computed one cycle earlier including that cycle's push but not its pop (conservative).
      if (fin2[c])                     gok = !cm_res[c] || (fcnt_eff <= (FW+2)'(2));
      else if (c_done[c] && cm_res[c]) gok = (fq_cnt <= (FW+1)'(2));
      else                             gok = gok_r[c];
      usable[c] = (fin2[c] || idlec[c]) && gok && (!resv_r[c] || a_rdy_r[resv_job_r[c]]);
    end
    f_v = 1'b0; f_c = '0;
    if (!(|hold)) begin
      for (int c = NCORE - 1; c >= 0; c--)
        if (idlec[c] && usable[c]) begin f_v = 1'b1; f_c = CW'(c); end
      // an idle owner core whose chain job is ready goes first (otherwise it could wait forever)
      for (int c = NCORE - 1; c >= 0; c--)
        if (idlec[c] && usable[c] && resv_r[c]) begin f_v = 1'b1; f_c = CW'(c); end
    end
    for (int c = 0; c < NCORE; c++)
      if (fin2[c] && usable[c]) begin f_v = 1'b1; f_c = CW'(c); end
    if (p_v) f_v = 1'b0;
  end

  // stage A job selection: highest job_prio, then oldest
  logic [NJ-1:0] iss, win;
  logic          pick;
  logic [JW-1:0] wa;
  always_comb begin
    for (int e = 0; e < NJ; e++)
      iss[e] = a_rdy_r[e] && f_v && (resv_r[f_c] ? (resv_job_r[f_c] == JW'(e)) : !a_own_r[e]);
    for (int e = 0; e < NJ; e++) begin
      win[e] = iss[e];
      for (int k = 0; k < NJ; k++)
        if (k != e && iss[k] && ((jpr[k] > jpr[e]) || (jpr[k] == jpr[e] && older[k][e]))) win[e] = 1'b0;
    end
    pick = |iss;
    wa = '0;
    for (int e = 0; e < NJ; e++) if (win[e]) wa = JW'(e);
  end

  // stage B: revalidate
  logic          issue;
  logic [JW-1:0] w;
  assign w = p_w;
  assign issue = p_v && a_rdy[p_w] &&
                 (a_own[p_w] ? (jow_v[p_w] && jow[p_w] == p_core) : (!resv[p_core] || resv_job[p_core] == p_w));

  // descriptor for the winner
  logic          n_chain, n_sph, n_cand, n_reuse;
  logic [1:0]    n_iv, n_bk, n_bs;
  logic [3:0]    n_fmt;
  logic [5:0]    n_ct;
  logic [7:0]    n_e0;
  logic          n_e1;
  logic [31:0]   n_blk;
  logic [CW-1:0] n_ivown;
  logic [2:0]    wty, wph;
  logic [5:0]    wic, wnb, wnch;
  always_comb begin
    wty = jty[w]; wph = jph[w]; wic = jic[w];
    wnb = f_nb(sr, wty); wnch = f_nch(sr, wty);
    n_chain = 1'b0; n_sph = 1'b0; n_cand = 1'b0;
    n_iv = IV_IV; n_bk = BK_TAIL; n_bs = BS_TAIL; n_ct = wic + 6'd1; n_fmt = f_fmt(sr, wty);
    n_e0 = 8'd0; n_e1 = 1'b0; n_blk = 32'd0; n_ivown = jow[w];
    case (wty)
      T_EXP, T_G, T_H: begin
        if (wph == PH_PRE) begin
          n_bk = BK_PRE; n_bs = (wty == T_EXP) ? BS_SEEDR : BS_M; n_chain = (wic != 6'd0);
        end else if (wph == PH_TAIL) begin
          n_chain = (wic == 6'd0); n_iv = IV_V;
        end else begin
          if (jfn[w][0]) begin n_bk = BK_SEED; n_bs = BS_M; end
          else           begin n_bk = BK_PKSB; n_bs = BS_R1; end
        end
      end
      T_PKS: begin n_bk = BK_PKSB; n_bs = BS_M; end
      T_GENA: begin
        n_iv = (sr >= 3'd3) ? IV_PKM : IV_IV;
        n_e0 = {7'd0, jgt[w] ? jgi[w] : jgj[w]};
        n_e1 = jgt[w] ? jgj[w] : jgi[w];
        if (sr == 3'd4) begin
          n_ct  = st_act ? st_ct : 6'd1;
          n_blk = st_act ? st_blk : 32'd0;
          n_sph = st_act ? st_ph : 1'b0;
        end
      end
      default: begin   // CAND
        n_iv = IV_MIDC; n_e0 = jnon[w]; n_cand = 1'b1;
      end
    endcase
    n_reuse = (n_iv == IV_MIDC) || (n_iv == IV_PKM) || (n_iv == IV_V && !n_chain);
  end

  // ------------------------------------------------------------------ consumer (result FIFO head)
  logic         drop, cons_pop, cons_inc;
  logic         hd_gena, hd_cand, hd_chain, hd_star;
  logic [2:0]   hty;
  // Star front end combinational
  logic         sf_init, sf_take, sf_acc;
  logic [47:0]  sf_x;
  logic         sf_xq4;
  logic [7:0]   g [6];
  logic         sf_fits;
  logic [4:0]   sf_nv, sf_noff;
  // A / CAND write sources
  logic         aw_ns_en, cw_q_en, sg_wr;
  logic [6:0]   aw_ns_addr;
  logic [79:0]  aw_ns_data;
  logic [4:0]   cw_q_addr;
  logic [63:0]  cw_q_data;
  logic [47:0]  c5_acc_n, c5_wb_n;
  logic [2:0]   c5_n_n;
  logic [1:0]   c5_g_n;
  logic         c5_emit;
  logic [1:0]   csub_n;

  function automatic logic [1:0] tcode(input logic x, input logic y);   // (x) - (y) -> 2-bit code
    tcode = {y & ~x, x ^ y};
  endfunction
  function automatic logic [1:0] code7(input logic [6:0] k);              // 512 ternary
    code7 = (k < 7'd11) ? 2'b11 : (k > 7'd116) ? 2'b01 : 2'b00;
  endfunction

  logic [7:0] s8 [8];   // 8-byte slice csub of the head chunk
  always_comb for (int k = 0; k < 8; k++) s8[k] = cb[8*csub + k];
  always_comb begin
    hty      = hd_ty;
    hd_gena  = (hd_bk == BK_TAIL) && (hty == T_GENA);
    hd_cand  = (hd_bk == BK_TAIL) && (hty == T_CAND);
    hd_chain = (hd_bk == BK_TAIL) && (hty == T_EXP || hty == T_G || hty == T_H);
    hd_star  = hd_gena && (sr == 3'd4);
    drop     = hd_kill || (hd_star && hd_ep != gena_ep);
    cons_pop = 1'b0; cons_inc = 1'b0; csub_n = csub;
    aw_ns_en = 1'b0; aw_ns_addr = '0; aw_ns_data = '0;
    cw_q_en = 1'b0; cw_q_addr = '0; cw_q_data = '0; sg_wr = 1'b0;
    sf_init = 1'b0; sf_take = 1'b0; sf_acc = 1'b0; sf_x = '0; sf_xq4 = 1'b0;
    sf_ev_x = 1'b0; sf_ev_q = 1'b0; sf_fits = 1'b0; sf_noff = '0;
    sf_nv = (hd_ct == 6'd43) ? 5'd24 : 5'd0;   // 0 encodes 32
    for (int k = 0; k < 6; k++) g[k] = 8'd0;
    c5_acc_n = c5_acc; c5_wb_n = c5_wb; c5_n_n = c5_n; c5_g_n = c5_g; c5_emit = 1'b0;
    if (hd_v) begin
      if (drop) cons_pop = 1'b1;
      else if (hd_bk == BK_SEED || hd_bk == BK_PKSB) cons_pop = 1'b1;
      else if (hd_chain) begin cons_pop = 1'b1; cons_inc = 1'b1; end
      else if (hd_gena && sr != 3'd4) begin
        // non-Star GenA: coefficient = byte; chunk ct -> A words 4(ct-1)..4(ct-1)+3
        aw_ns_en = 1'b1;
        aw_ns_addr = {hd_ct[4:0] - 5'd1, csub};
        for (int k = 0; k < 8; k++) aw_ns_data[10*k +: 10] = {2'b00, s8[k]};
        csub_n = csub + 2'd1;
        if (csub == 2'd3) begin cons_pop = 1'b1; cons_inc = 1'b1; csub_n = 2'd0; end
      end else if (hd_star) begin
        case (sf_ph)
          SF_IDLE: sf_init = !sf_pv;   // last value of the previous job must enter the digit pipe first
          SF_MAIN: if (hd_sph) cons_pop = 1'b1;              // cannot happen (stale), defensive
                   else if (!sf_pv) begin
                     sf_take = 1'b1;
                     if (sf_cc == 3'd2) begin
                       g[0] = sf_car[7:0]; g[1] = sf_car[15:8];
                       for (int k = 2; k < 6; k++) g[k] = cb[k-2];
                       sf_fits = 1'b1; sf_noff = 5'd4;
                     end else if (sf_cc == 3'd4) begin
                       g[0] = sf_car[7:0]; g[1] = sf_car[15:8]; g[2] = sf_car[23:16]; g[3] = sf_car[31:24];
                       g[4] = cb[0]; g[5] = cb[1];
                       sf_fits = 1'b1; sf_noff = 5'd2;
                     end else begin
                       for (int k = 0; k < 6; k++)
                         for (int q = 0; q < 14; q++)
                           if (sf_off[4:1] == 4'(q)) g[k] = cb[2*q + k];
                       sf_fits = ({1'b0, sf_off} + 6'd6) <= ((sf_nv == 5'd0) ? 6'd32 : {1'b0, sf_nv});
                       sf_noff = sf_off + 5'd6;
                     end
                     sf_x = {g[5], g[4], g[3], g[2], g[1], g[0]};
                     sf_acc = sf_fits && (sf_x < Q5);
                   end
          SF_Q4:   if (!hd_sph) cons_pop = 1'b1;              // main chunks not needed any more
                   else if (!sf_pv) begin
                     sf_take = 1'b1;
                     for (int q = 0; q < 6; q++)
                       if (sf_off[2:0] == 3'(q)) for (int k = 0; k < 5; k++) g[k] = cb[5*q + k];
                     g[4][7] = 1'b0;
                     sf_x = {8'd0, g[4], g[3], g[2], g[1], g[0]};
                     sf_xq4 = 1'b1;
                     sf_acc = (sf_x[38:0] < Q4);
                   end
          default: ;
        endcase
        if (sf_take) begin
          if (sf_ph == SF_MAIN) begin
            if (!sf_fits) cons_pop = 1'b1;                     // straddling group: bytes -> carry
            else if (sf_acc && sf_t == 8'd203) cons_pop = 1'b1; // 204 values: main phase done
            else if (sf_noff == sf_nv) begin                   // chunk exhausted (24 or 32 bytes)
              cons_pop = 1'b1;
              if (hd_ct == 6'd43) sf_ev_x = 1'b1;               // 1368 bytes used, t < 204: extra squeeze
            end
          end else begin
            if (sf_acc) cons_pop = 1'b1;
            else if (sf_off == 5'd5) begin cons_pop = 1'b1; sf_ev_q = 1'b1; end
          end
        end
      end else if (hd_cand) begin
        if (sr == 3'd1 || sr == 3'd4) begin
          // 4-plane: byte j -> coef j (bits 0,2,4,6) and coef j+N/2 (bits 1,3,5,7)
          cw_q_en = 1'b1;
          cw_q_addr = (csub == 2'd0) ? (hd_ct[4:0] - 5'd1) : (hd_ct[4:0] - 5'd1 + ((sr == 3'd1) ? 5'd4 : 5'd16));
          for (int k = 0; k < 32; k++)
            cw_q_data[2*k +: 2] = tcode(cb[k][csub[0]] & cb[k][csub[0] + 2], cb[k][csub[0] + 4] & cb[k][csub[0] + 6]);
          csub_n = csub + 2'd1;
          if (csub == 2'd1) begin cons_pop = 1'b1; cons_inc = 1'b1; csub_n = 2'd0; end
        end else if (sr == 3'd3) begin
          // 512: bytes 8*csub.. of the chunk appended to the leftover bytes; 1 or 2 groups of 7 bytes
          logic [7:0]  cat [14];
          logic [2:0]  n;
          logic [1:0]  g0, ng;
          logic [15:0] gc [2];
          logic [15:0] all [5];
          logic        first;
          first = (hd_ct == 6'd1) && (csub == 2'd0);
          n  = first ? 3'd0 : c5_n;
          g0 = first ? 2'd0 : c5_g;
          for (int j = 0; j < 14; j++) begin
            cat[j] = 8'd0;
            for (int m = 0; m < 7; m++)
              if (n == 3'(m)) cat[j] = (j < m) ? c5_acc[8*j +: 8] : ((j - m) < 8 ? s8[j - m] : 8'd0);
          end
          ng = (n == 3'd6) ? 2'd2 : 2'd1;
          for (int gi = 0; gi < 2; gi++) begin
            logic [6:0] k7;
            for (int k = 0; k < 7; k++) begin
              gc[gi][2*k +: 2] = code7(cat[7*gi + k][6:0]);
              k7[6 - k] = cat[7*gi + k][7];
            end
            gc[gi][15:14] = code7(k7);
          end
          for (int k = 0; k < 5; k++) begin
            all[k] = 16'd0;
            if (k < 3 && 2'(k) < g0) all[k] = c5_wb[16*k +: 16];
            for (int m = 0; m < 4; m++)
              if (g0 == 2'(m) && k >= m && k - m < 2) all[k] = gc[k - m];
          end
          for (int k = 0; k < 4; k++) cw_q_data[16*k +: 16] = all[k];
          c5_emit = ({1'b0, g0} + {1'b0, ng}) >= 3'd4;
          cw_q_en = c5_emit;
          cw_q_addr = first ? 5'd0 : c5_w;
          if (c5_emit) begin c5_g_n = 2'({1'b0, g0} + {1'b0, ng} - 3'd4); c5_wb_n[15:0] = all[4]; end
          else begin
            c5_g_n = g0 + ng;
            for (int k = 0; k < 3; k++) c5_wb_n[16*k +: 16] = all[k];
          end
          if (ng == 2'd2) begin c5_n_n = 3'd0; c5_acc_n = '0; end
          else begin
            c5_n_n = n + 3'd1;
            for (int j = 0; j < 6; j++) c5_acc_n[8*j +: 8] = cat[7 + j];
          end
          csub_n = csub + 2'd1;
          if (csub == 2'd3) begin cons_pop = 1'b1; cons_inc = 1'b1; csub_n = 2'd0; end
        end else begin
          // 3-plane: stage the chunk bit-plane sliced, 4 SRAM rows (plane pairs 0/1 .. 6/7)
          sg_wr = 1'b1;
          csub_n = csub + 2'd1;
          if (csub == 2'd3) begin cons_pop = 1'b1; cons_inc = 1'b1; csub_n = 2'd0; end
        end
      end
    end
    if (cand_flush && hd_cand) begin
      cons_pop = 1'b0; cons_inc = 1'b0; cw_q_en = 1'b0; sg_wr = 1'b0; csub_n = 2'd0;
    end
  end

  // ------------------------------------------------------------------ digit pipeline + packer (Star)
  logic          dg_beat, dg_ov, dg_oq4, dg_ol, dg_busy;
  logic [49:0]   dg_od;
  logic [1:0]    dg_osel;
  logic [JW-1:0] dg_ojob;
  xof_star_dig #(.JW(JW)) u_dig (
    .clk, .rst_n, .beat_end(dg_beat), .in_valid(sf_pv), .in_x(sf_px), .in_q4(sf_pq4),
    .in_last(sf_pl), .in_sel(sf_sel), .in_job(sf_job), .out_valid(dg_ov), .out_d(dg_od), .out_q4(dg_oq4),
    .out_last(dg_ol), .out_sel(dg_osel), .out_job(dg_ojob), .busy(dg_busy));

  logic        pk_we;
  logic [79:0] pk_word;
  logic [69:0] pk_buf_n;
  logic [2:0]  pk_n_n;
  always_comb begin
    logic [9:0] cmb [12];
    logic [3:0] tot;
    for (int k = 0; k < 12; k++) begin
      logic [3:0] idx;
      idx = 4'(k) - {1'b0, pk_n};
      if (k < pk_n) cmb[k] = pk_buf[10*k +: 10];
      else if (idx < 4'd5) cmb[k] = dg_od[10*idx +: 10];
      else cmb[k] = 10'd0;
    end
    tot = {1'b0, pk_n} + (dg_oq4 ? 4'd4 : 4'd5);
    pk_we = dg_ov && (tot >= 4'd8);
    for (int k = 0; k < 8; k++) pk_word[10*k +: 10] = cmb[k];
    pk_buf_n = pk_buf; pk_n_n = pk_n;
    if (dg_ov) begin
      if (tot >= 4'd8) begin
        for (int k = 0; k < 7; k++) pk_buf_n[10*k +: 10] = (k < 4) ? cmb[k + 8] : 10'd0;
        pk_n_n = 3'(tot - 4'd8);
      end else begin
        for (int k = 0; k < 7; k++) pk_buf_n[10*k +: 10] = cmb[k];
        pk_n_n = 3'(tot);
      end
    end
  end

  // ------------------------------------------------------------------ 3-plane staging + conversion
  // t[i*B + j] = bit i of buffer byte j (B = 3N/8 bytes = K chunks, K = 3 / 6). Chunk c' (0-based) of
  // plane i is the 32-bit group g = i*K + c'; the SRAM row {region, c', i/2} holds planes i, i+1 of
  // chunk c' (low / high 32 bits). Output word w (coefs 32w..32w+31) needs groups w, w+N/32, w+2N/32.
  logic         sg_en, sg_we, cv_rd;
  logic [5:0]   sg_addr;
  logic [63:0]  sg_rdata, sg_wdata;
  logic [5:0]   cv_g, cv_i;
  logic [2:0]   cv_c;
  logic [63:0]  cv_data;
  logic [JW-1:0] cv_pickj;
  logic         cv_pickv;
  always_comb begin
    cv_g = {1'b0, cv_w} + ((sr == 3'd0) ? {1'b0, cv_r, 3'd0} : {cv_r, 4'd0});
    if (sr == 3'd0) begin cv_i = cv_g / 6'd3; cv_c = 3'(cv_g % 6'd3); end
    else            begin cv_i = cv_g / 6'd6; cv_c = 3'(cv_g % 6'd6); end
    cv_rd = cv_act && !sg_wr && (cv_w != ((sr == 3'd0) ? 5'd8 : 5'd16)) && !cand_flush;
    for (int k = 0; k < 32; k++) begin
      logic t2;
      t2 = sg_rdata[32*cv_pp + k];
      cv_data[2*k +: 2] = t2 ? tcode(cv_t0[k], cv_t1[k]) : 2'b00;
    end
    cv_pickv = 1'b0; cv_pickj = '0;
    for (int e = NJ - 1; e >= 0; e--)
      if (jv[e] && jph[e] == PH_CONV) begin cv_pickv = 1'b1; cv_pickj = JW'(e); end
    sg_en   = sg_wr || cv_rd;
    sg_we   = sg_wr;
    if (sr == 3'd0) sg_addr = sg_wr ? {jrg[hd_job], 2'(hd_ct - 6'd1), csub} : {cv_rg, cv_c[1:0], cv_i[2:1]};
    else            sg_addr = sg_wr ? {jrg[hd_job][0], 3'(hd_ct - 6'd1), csub} : {cv_rg[0], cv_c, cv_i[2:1]};
    for (int k = 0; k < 32; k++) begin
      sg_wdata[k]      = cb[k][{csub, 1'b0}];
      sg_wdata[32 + k] = cb[k][{csub, 1'b1}];
    end
  end

  sram_1rw #(.DEPTH(64), .WIDTH(64)) u_stage (
    .clk, .en(sg_en), .we(sg_we), .addr(sg_addr), .wdata(sg_wdata), .wmask({64{1'b1}}), .rdata(sg_rdata));

  // ------------------------------------------------------------------ outputs (writes, registered)
  logic        aw_en_n, cw_en_n;
  logic [1:0]  aw_sel_n;
  logic [6:0]  aw_addr_n;
  logic [79:0] aw_wdata_n;
  logic [2:0]  cw_sel_n;
  logic [4:0]  cw_addr_n;
  logic [63:0] cw_wdata_n;
  always_comb begin
    if (sr == 3'd4) begin
      aw_en_n = pk_we; aw_sel_n = dg_osel; aw_addr_n = pk_addr; aw_wdata_n = pk_word;
    end else begin
      aw_en_n = aw_ns_en; aw_sel_n = {jgi[hd_job], jgj[hd_job]}; aw_addr_n = aw_ns_addr; aw_wdata_n = aw_ns_data;
    end
    if (sr == 3'd0 || sr == 3'd2) begin
      cw_en_n = cv_rv && (cv_rr == 2'd2) && cv_act && !cand_flush;
      cw_sel_n = cv_slot; cw_addr_n = {1'b0, cv_rw}; cw_wdata_n = cv_data;
    end else begin
      cw_en_n = cw_q_en && !cand_flush; cw_sel_n = jslot[hd_job]; cw_addr_n = cw_q_addr; cw_wdata_n = cw_q_data;
    end
  end
  assign pk_seed_o = r1;
  assign ss_g_o    = r1;
  assign ss_h_o    = r2;

  // fetch engine request
  logic [8:0] fe_pk_addr;
  logic [7:0] fe_ct_addr;
  always_comb begin
    fe_pk_addr = fe_tgt ? {5'd0, fe_k} : ({fe_blk, 3'd0} + {5'd0, fe_k} - {5'd0, f_MW(sr)});
    fe_ct_addr = {fe_blk, 2'd0} + {4'd0, fe_k} - {4'd0, f_MP(sr)};
    pkr_req  = fe_busy && !fe_mem && (fe_k < fe_kend);
    ctr_req  = fe_busy &&  fe_mem && (fe_k < fe_kend);
    pkr_addr = fe_pk_addr;
    ctr_addr = fe_ct_addr;
  end
  logic fe_gnt;
  assign fe_gnt = fe_mem ? (ctr_req && ctr_gnt) : (pkr_req && pkr_gnt);

  // fetch start selection (registered: decided in one cycle, executed in the next)
  // urgency class of a G/H block: 3 = owner idle waiting, 2 = owner in the 2nd half of its block, 1 = other
  logic          fc_v, fc_pks;
  logic [JW-1:0] fc_job;
  logic          fs_v, fs_pks, fs_gt;
  logic          fc_gt;
  logic [JW-1:0] fs_job;
  logic          m_free;
  assign m_free = !mb_full && !sb_v;
  always_comb begin
    logic [NJ-1:0] want, c3, c2, wgt;
    fc_v = 1'b0; fc_pks = 1'b0; fc_gt = 1'b0; fc_job = '0;
    for (int e = 0; e < NJ; e++) begin
      // G/H prefix blocks and H tail data -> M; G tail data -> gt
      want[e] = jv[e] && ((jty[e] == T_G && jph[e] == PH_PRE) ||
                          (jty[e] == T_H && (jph[e] == PH_PRE ||
                                             (jph[e] == PH_TAIL && jic[e] == 6'd0 && f_tfc(sr, T_H) != 4'd0))));
      wgt[e]  = jv[e] && jty[e] == T_G && jph[e] == PH_TAIL && jic[e] == 6'd0 && !gt_full;
      c3[e] = want[e] && jow_v[e] && !c_busy[jow[e]];
      c2[e] = want[e] && jow_v[e] && c_busy[jow[e]] && c_rnd[jow[e]][5];
    end
    if (!fe_busy && !fs_v) begin
      for (int e = NJ - 1; e >= 0; e--) if (wgt[e]) begin fc_v = 1'b1; fc_gt = 1'b1; fc_job = JW'(e); end
      if (m_free) begin
        for (int e = NJ - 1; e >= 0; e--) if (want[e]) begin fc_v = 1'b1; fc_job = JW'(e); end
        if (|c2) for (int e = NJ - 1; e >= 0; e--) if (c2[e]) fc_job = JW'(e);
        if (|c3) for (int e = NJ - 1; e >= 0; e--) if (c3[e]) fc_job = JW'(e);
        if (|want) fc_gt = 1'b0;
      end
      // PKSEED: Light/128/256 straight into pkm; 512/Star into M (then the pk_seed block is compressed)
      if (sr <= 3'd2 || m_free)
        for (int e = NJ - 1; e >= 0; e--)
          if (jv[e] && jty[e] == T_PKS && jph[e] == PH_FETCH) begin fc_v = 1'b1; fc_pks = 1'b1; fc_gt = 1'b0; fc_job = JW'(e); end
    end
  end

  // ------------------------------------------------------------------ jdone selection / alloc
  logic          jd_v;
  logic [JW-1:0] jd_e;
  logic          al_v;
  logic [JW-1:0] al_e;
  always_comb begin
    jd_v = 1'b0; jd_e = '0; al_v = 1'b0; al_e = '0;
    for (int e = NJ - 1; e >= 0; e--) begin
      if (jv[e] && jph[e] == PH_DONE) begin jd_v = 1'b1; jd_e = JW'(e); end
      if (!jv[e]) begin al_v = 1'b1; al_e = JW'(e); end
    end
  end
  assign job_ready = al_v;

  // idle
  logic fq_live;
  always_comb begin
    fq_live = 1'b0;
    for (int k = 0; k < FD; k++) begin
      logic [FW-1:0] pos;
      pos = FW'(k) - fq_rd;
      if ((FW+1)'(pos) < fq_cnt && !fq_kill[k]) fq_live = 1'b1;
    end
  end
  assign idle = !(|jv) && !(|c_busy) && !d_v && !fq_live && !fe_busy && !dg_busy && !dg_ov && !sf_pv && !cv_act &&
                !aw_en && !cw_en;

  // ------------------------------------------------------------------ sequential
  logic          push;
  logic [CW-1:0] pc;
  always_comb begin
    push = 1'b0; pc = '0;
    for (int c = 0; c < NCORE; c++) if (c_done[c] && cm_res[c]) begin push = 1'b1; pc = CW'(c); end
  end
  logic fe_last;
  assign fe_last = fe_rv && (fe_rk + 4'd1 == fe_kend);
  logic cv_last;
  assign cv_last = cv_act && cv_rv && (cv_rr == 2'd2) && (cv_rw == ((sr == 3'd0) ? 4'd7 : 4'd15)) && !cand_flush;
  logic c5_upd;
  assign c5_upd = hd_v && !drop && hd_cand && (sr == 3'd3) && !cand_flush;
  logic cap;   // chain output chunk consumed this cycle
  assign cap = hd_v && !drop && hd_chain;

  // ---------------- control state (async reset)
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      jv <= '0; jow_v <= '0; jst <= '0; jid <= '0;
      for (int e = 0; e < NJ; e++) begin
        jph[e] <= PH_DONE; jic[e] <= '0; jow[e] <= '0; jfn[e] <= '0; jfo[e] <= '0;
      end
      pkm_v <= 1'b0; midc_v <= 1'b0; midc_tag <= 1'b0; sb_v <= 1'b0;
      mb_full <= 1'b0; mb_tail <= 1'b0; mb_job <= '0; mb_blk <= '0;
      fe_busy <= 1'b0; fe_rv <= 1'b0; fe_tgt <= 1'b0; fe_mem <= 1'b0; fe_job <= '0; fe_k <= '0; fe_kend <= '0;
      fe_rk <= '0; fe_blk <= '0; fs_v <= 1'b0; fs_pks <= 1'b0; fs_gt <= 1'b0; fs_job <= '0; fe_gt <= 1'b0; gt_full <= 1'b0;
      st_act <= 1'b0; st_ph <= 1'b0; st_job <= '0; st_blk <= '0; st_ct <= '0; gena_ep <= 1'b0;
      cs_act <= 1'b0; cs_job <= '0; rg_busy <= '0; rg_nx <= 2'd0; c5_n <= '0; c5_g <= '0; c5_w <= '0;
      d_v <= 1'b0; p_v <= 1'b0; p_w <= '0; p_core <= '0; a_rdy_r <= '0; a_own_r <= '0; resv_r <= '0; gok_r <= '1;
      for (int c = 0; c < NCORE; c++) resv_job_r[c] <= '0;
      cm_cand <= '0; cm_res <= '0;
      fq_rd <= '0; fq_wr <= '0; fq_cnt <= '0; fq_kill <= '0;
      hd_v <= 1'b0; hd_kill <= 1'b0; hd_core <= '0; hd_job <= '0; hd_bk <= '0; hd_ct <= '0; hd_ty <= '0;
      hd_sph <= 1'b0; hd_ep <= 1'b0; hd_sel <= '0;
      csub <= '0;
      sf_ph <= SF_IDLE; sf_pv <= 1'b0; sf_off <= '0; sf_cc <= '0;
      pk_n <= '0; pk_addr <= '0;
      cv_act <= 1'b0; cv_rv <= 1'b0; cv_rr <= '0; cv_r <= '0; cv_w <= '0; cv_rw <= '0;
      jdone <= 1'b0; jdone_tag <= '0; aw_en <= 1'b0; cw_en <= 1'b0;
      ev_gena_extra <= 1'b0; ev_gena_q4 <= 1'b0; ev_mid_reuse <= 1'b0;
    end else begin
      jdone <= 1'b0;
      aw_en <= aw_en_n; cw_en <= cw_en_n;
      ev_gena_extra <= sf_ev_x;
      ev_gena_q4    <= sf_ev_q;
      ev_mid_reuse  <= d_fire && d_reuse;

      // issue pipeline
      a_rdy_r <= a_rdy; a_own_r <= a_own; resv_r <= resv;
      for (int c = 0; c < NCORE; c++)
        if (push && pc == CW'(c)) gok_r[c] <= (fq_cnt <= (FW+1)'(2));
        else                      gok_r[c] <= !has_ent[c] || (ahead[c] <= 3'd2);
      for (int c = 0; c < NCORE; c++) resv_job_r[c] <= resv_job[c];
      p_v <= f_v && pick;
      if (f_v && pick) begin p_w <= wa; p_core <= f_c; end
      d_v <= issue && !(n_cand && cand_flush);

      // core metadata (control part)
      for (int c = 0; c < NCORE; c++) begin
        if (c_start[c]) begin cm_cand[c] <= d_cand; cm_res[c] <= (d_bk != BK_PRE); end
        if (c_abort[c]) cm_cand[c] <= 1'b0;
      end

      // result FIFO pointers / kill flags
      if (push) begin
        fq_kill[fq_wr] <= cand_flush && cm_cand[pc];
        fq_wr <= fq_wr + 1'b1;
      end
      if (cons_pop) fq_rd <= fq_rd + 1'b1;
      fq_cnt <= fq_cnt + (push ? 1'b1 : 1'b0) - (cons_pop ? 1'b1 : 1'b0);
      if (cand_flush)
        for (int k = 0; k < FD; k++) if (fq_cand[k] && !(push && fq_wr == FW'(k))) fq_kill[k] <= 1'b1;
      // registered head: the entry at the next read pointer, as it will be after this cycle's updates
      begin
        logic [FW-1:0] rn;
        logic [FW:0]   cn;
        rn = cons_pop ? fq_rd + 1'b1 : fq_rd;
        cn = fq_cnt + (push ? 1'b1 : 1'b0) - (cons_pop ? 1'b1 : 1'b0);
        hd_v <= (cn != '0);
        if (push && fq_wr == rn) begin
          hd_kill <= cand_flush && cm_cand[pc];
          hd_core <= pc; hd_job <= cm_job[pc]; hd_bk <= cm_bk[pc]; hd_ct <= cm_ct[pc];
          hd_ty <= jty[cm_job[pc]]; hd_sph <= cm_sph[pc]; hd_ep <= cm_ep[pc];
          for (int c = 0; c < NCORE; c++) hd_sel[c] <= (pc == CW'(c));
        end else begin
          hd_kill <= fq_kill[rn] || (cand_flush && fq_cand[rn]);
          hd_core <= fq_core[rn]; hd_job <= fq_job[rn]; hd_bk <= fq_bk[rn]; hd_ct <= fq_ct[rn];
          hd_ty <= fq_ty[rn]; hd_sph <= fq_sph[rn]; hd_ep <= fq_ep[rn];
          for (int c = 0; c < NCORE; c++) hd_sel[c] <= (fq_core[rn] == CW'(c));
        end
      end
      csub <= csub_n;

      // consumer: valid flags of derived values
      if (hd_v && !drop) begin
        if (hd_bk == BK_SEED) begin midc_v <= 1'b1; midc_tag <= (hty == T_G); end
        if (hd_bk == BK_PKSB) pkm_v <= 1'b1;
      end
      if (cap && hty == T_EXP && hd_ct == 6'd1 && sr <= 3'd2) pkm_v <= 1'b1;

      // 512 CAND stream converter counters
      if (c5_upd) begin
        c5_n <= c5_n_n; c5_g <= c5_g_n;
        if (c5_emit) c5_w <= ((hd_ct == 6'd1 && csub == 2'd0) ? 5'd0 : c5_w) + 5'd1;
        else if (hd_ct == 6'd1 && csub == 2'd0) c5_w <= 5'd0;
      end

      // Star front end control
      if (sf_pv && dg_beat) sf_pv <= 1'b0;
      if (sf_init) begin sf_ph <= SF_MAIN; sf_off <= 5'd0; sf_cc <= 3'd0; end
      if (sf_take) begin
        if (sf_acc) sf_pv <= 1'b1;
        if (sf_ph == SF_MAIN) begin
          if (!sf_fits) begin
            sf_cc <= 3'(((sf_nv == 5'd0) ? 6'd32 : {1'b0, sf_nv}) - {1'b0, sf_off});
            sf_off <= 5'd0;
          end else begin
            sf_cc <= 3'd0;
            if (sf_acc && sf_t == 8'd203) begin sf_ph <= SF_Q4; sf_off <= 5'd0; end
            else if (sf_noff == sf_nv) sf_off <= 5'd0;
            else sf_off <= sf_noff;
          end
        end else begin
          if (sf_acc) begin sf_ph <= SF_IDLE; sf_off <= 5'd0; end
          else if (sf_off == 5'd5) sf_off <= 5'd0;
          else sf_off <= sf_off + 5'd1;
        end
      end

      // packer control
      pk_n <= pk_n_n;
      if (pk_we) pk_addr <= dg_ol ? 7'd0 : pk_addr + 7'd1;

      // 3-plane conversion engine control
      cv_rv <= cv_rd; cv_rr <= cv_r; cv_rw <= cv_w[3:0];
      if (cv_rd) begin
        if (cv_r == 2'd2) begin cv_r <= 2'd0; cv_w <= cv_w + 5'd1; end
        else cv_r <= cv_r + 2'd1;
      end
      if (!cv_act && cv_pickv && !cand_flush) begin cv_act <= 1'b1; cv_w <= 5'd0; cv_r <= 2'd0; end
      if (cv_last) begin cv_act <= 1'b0; rg_busy[cv_rg] <= 1'b0; end

      // fetch engine control
      fs_v <= fc_v; fs_pks <= fc_pks; fs_gt <= fc_gt; fs_job <= fc_job;
      fe_rv <= fe_gnt; fe_rk <= fe_k;
      if (fe_gnt) fe_k <= fe_k + 4'd1;
      if (fe_last) begin
        fe_busy <= 1'b0;
        if (fe_tgt) begin
          if (sr <= 3'd2) pkm_v <= 1'b1;
          else begin mb_full <= 1'b1; mb_tail <= 1'b0; mb_job <= fe_job; mb_blk <= 6'd63; end
        end else if (fe_gt) gt_full <= 1'b1;
        else mb_full <= 1'b1;
      end
      if (fs_v) begin
        logic [3:0] k0, ke;
        logic       tl;
        tl = (jph[fs_job] == PH_TAIL);
        if (fs_pks) begin
          k0 = 4'd0; ke = f_MW(sr);
        end else begin
          k0 = (tl || jic[fs_job] != 6'd0) ? 4'd0 : ((jty[fs_job] == T_G) ? f_MW(sr) : f_MP(sr));
          ke = tl ? f_tfc(sr, jty[fs_job]) : ((jty[fs_job] == T_G) ? 4'd8 : 4'd4);
          if (!fs_gt) begin mb_job <= fs_job; mb_tail <= tl; mb_blk <= tl ? f_nb(sr, jty[fs_job]) : jic[fs_job]; end
        end
        fe_tgt <= fs_pks; fe_gt <= fs_gt; fe_mem <= !fs_pks && (jty[fs_job] == T_H); fe_job <= fs_job;
        fe_blk <= tl ? f_nb(sr, jty[fs_job]) : jic[fs_job];
        fe_k <= k0; fe_kend <= ke;
        if (k0 == ke) begin
          if (!fs_pks && !fs_gt) mb_full <= 1'b1;
        end else fe_busy <= 1'b1;
      end

      // ---- job table
      if (job_valid && al_v) begin
        jv[al_e] <= 1'b1;
        jph[al_e] <= (job_type == T_EXP || job_type == T_G || job_type == T_H) ? PH_PRE :
                     (job_type == T_PKS) ? PH_FETCH : PH_TAIL;
        jic[al_e] <= 6'd0; jow_v[al_e] <= 1'b0; jfn[al_e] <= 2'd0; jfo[al_e] <= 2'd0;
        jst[al_e] <= 1'b0; jid[al_e] <= 1'b0;
      end

      if (issue) begin
        case (wty)
          T_EXP, T_G, T_H: begin
            if (wph == PH_PRE) begin
              if (wic == 6'd0) begin jow_v[w] <= 1'b1; jow[w] <= p_core; end
              if (wty != T_EXP) mb_full <= 1'b0;
              if (wic + 6'd1 == wnb) begin jph[w] <= PH_TAIL; jic[w] <= 6'd0; end
              else jic[w] <= wic + 6'd1;
            end else if (wph == PH_TAIL) begin
              if (wic == 6'd0 && wty != T_H) sb_v <= 1'b1;
              jic[w] <= wic + 6'd1;
              if (wic + 6'd1 == wnch) begin
                jph[w] <= PH_WAIT; jow_v[w] <= 1'b0;
                if (wty == T_H && f_tfc(sr, wty) != 4'd0) mb_full <= 1'b0;
                if (wty == T_G) gt_full <= 1'b0;
              end
            end else begin
              if (jfn[w][0]) begin jfn[w][0] <= 1'b0; jfo[w][0] <= 1'b1; sb_v <= 1'b0; end
              else           begin jfn[w][1] <= 1'b0; jfo[w][1] <= 1'b1; end
            end
          end
          T_PKS: begin jfn[w][1] <= 1'b0; jfo[w][1] <= 1'b1; mb_full <= 1'b0; end
          T_GENA: begin
            if (sr == 3'd4) begin
              logic [5:0]  ct;
              logic        ph;
              logic [31:0] bl;
              ct = st_act ? st_ct : 6'd1; ph = st_act ? st_ph : 1'b0; bl = st_act ? st_blk : 32'd0;
              jst[w] <= 1'b1;
              st_job <= w; st_act <= 1'b1;
              if (ph) begin st_act <= 1'b0; jid[w] <= 1'b1; end
              else if (ct == 6'd43) begin st_ph <= 1'b1; st_blk <= bl + 32'd1; st_ct <= 6'd1; end
              else begin st_ph <= 1'b0; st_blk <= bl; st_ct <= ct + 6'd1; end
            end else begin
              jic[w] <= wic + 6'd1;
              if (wic + 6'd1 == wnch) jph[w] <= PH_WAIT;
            end
          end
          default: begin   // CAND
            jic[w] <= wic + 6'd1;
            if (ser) begin
              jst[w] <= 1'b1; cs_act <= 1'b1; cs_job <= w;
              if (wic == 6'd0 && sr != 3'd3) begin rg_busy[rg_nx] <= 1'b1; rg_nx <= (sr == 3'd0) ? rg_nx + 2'd1 : {1'b0, ~rg_nx[0]}; end
            end
            if (wic + 6'd1 == wnch) begin
              jph[w] <= PH_WAIT;
              cs_act <= 1'b0;
            end
          end
        endcase
      end

      // consumer updates
      if (hd_v && !drop) begin
        if (hd_bk == BK_SEED) jfo[hd_job][0] <= 1'b0;
        if (hd_bk == BK_PKSB) jfo[hd_job][1] <= 1'b0;
      end
      if (cons_inc) begin
        // a job's chunks are issued and consumed in counter order: the last one ends the tail phase
        if (hd_ct == f_nch(sr, hty)) begin
          case (hty)
            T_EXP:   begin jph[hd_job] <= PH_FIN; jfn[hd_job] <= (sr >= 3'd3) ? 2'b11 : 2'b01; end
            T_G:     begin jph[hd_job] <= PH_FIN; jfn[hd_job] <= 2'b01; end
            T_CAND:  jph[hd_job] <= (sr == 3'd0 || sr == 3'd2) ? PH_CONV : PH_DONE;
            default: jph[hd_job] <= PH_DONE;   // H, non-Star GENA
          endcase
        end
      end
      // final blocks finished
      for (int e = 0; e < NJ; e++)
        if (jv[e] && jph[e] == PH_FIN && jfn[e] == 2'd0 && jfo[e] == 2'd0 &&
            !(hd_v && !drop && (hd_bk == BK_SEED || hd_bk == BK_PKSB) && hd_job == JW'(e)) &&
            !(issue && w == JW'(e)))
          jph[e] <= PH_DONE;
      // fetch completion for PKSEED
      if (fe_last && fe_tgt) begin
        jph[fe_job] <= (sr >= 3'd3) ? PH_FIN : PH_DONE;
        jfn[fe_job] <= (sr >= 3'd3) ? 2'b10 : 2'b00;
      end
      // Star GenA completion (last coefficient word written)
      if (sr == 3'd4 && pk_we && dg_ol) jph[dg_ojob] <= PH_DONE;
      // 3-plane conversion
      if (cv_last) jph[cv_job] <= PH_DONE;
      if (!cv_act && cv_pickv && !cand_flush) jph[cv_pickj] <= PH_WAIT;   // now in conversion
      // Star events: restart the current job's squeeze sequence, rewind all other Star GenA jobs
      if (sf_ev_x || sf_ev_q) begin
        gena_ep <= ~gena_ep;
        st_act <= 1'b1; st_job <= sf_job; st_ph <= sf_ev_q; st_ct <= 6'd1; st_blk <= sf_blk + 32'd1;
        jst[sf_job] <= 1'b1; jid[sf_job] <= 1'b0;
        for (int e = 0; e < NJ; e++)
          if (jv[e] && jty[e] == T_GENA && JW'(e) != sf_job && jph[e] == PH_TAIL) begin
            jst[e] <= 1'b0; jid[e] <= 1'b0;
          end
      end
      // jdone (never for a CAND job dropped by cand_flush in this cycle)
      if (jd_v && !(cand_flush && jty[jd_e] == T_CAND)) begin
        jdone <= 1'b1; jdone_tag <= jtag[jd_e]; jv[jd_e] <= 1'b0; jow_v[jd_e] <= 1'b0;
      end
      // cand_flush: drop every queued / running CAND job (no jdone), stop the CAND converters
      if (cand_flush) begin
        for (int e = 0; e < NJ; e++) if (jv[e] && jty[e] == T_CAND) jv[e] <= 1'b0;
        cs_act <= 1'b0; rg_busy <= '0;
        cv_act <= 1'b0; cv_rv <= 1'b0; cv_r <= 2'd0;
      end
      // op_clear: forget derived values of the previous op
      if (op_clear) begin
        pkm_v <= 1'b0; midc_v <= 1'b0; sb_v <= 1'b0; mb_full <= 1'b0; gt_full <= 1'b0;
        st_act <= 1'b0; cs_act <= 1'b0; rg_busy <= '0; rg_nx <= 2'd0; sf_ph <= SF_IDLE; pk_n <= '0; pk_addr <= '0;
      end
    end
  end

  // ---------------- datapath registers (no reset)
  always_ff @(posedge clk) begin
    if (issue) begin
      d_core <= p_core; d_chain <= n_chain; d_iv <= n_iv; d_ivown <= n_ivown; d_bs <= n_bs; d_bk <= n_bk;
      d_ct <= n_ct; d_fmt <= n_fmt;
      d_e0 <= n_e0; d_e1 <= n_e1; d_blk <= n_blk; d_job <= w; d_sph <= n_sph; d_ep <= gena_ep;
      d_cand <= n_cand; d_reuse <= n_reuse;
    end
    for (int c = 0; c < NCORE; c++)
      if (c_start[c]) begin
        cm_job[c] <= d_job; cm_bk[c] <= d_bk; cm_ct[c] <= d_ct; cm_sph[c] <= d_sph; cm_ep[c] <= d_ep;
      end
    if (push) begin
      fq_core[fq_wr] <= pc; fq_job[fq_wr] <= cm_job[pc]; fq_bk[fq_wr] <= cm_bk[pc]; fq_ct[fq_wr] <= cm_ct[pc];
      fq_ty[fq_wr] <= jty[cm_job[pc]];
      fq_sph[fq_wr] <= cm_sph[pc]; fq_ep[fq_wr] <= cm_ep[pc]; fq_cand[fq_wr] <= cm_cand[pc];
    end
    // consumer captures
    if (hd_v && !drop) begin
      if (hd_bk == BK_SEED) mid_c <= hv;
      if (hd_bk == BK_PKSB) pkm <= hv;
    end
    if (cap) begin
      if (hty == T_EXP && hd_ct == 6'd1 && sr <= 3'd2) pkm <= hv;   // pk_seed bytes (P <= 32)
      for (int o = 0; o < 64; o++) begin
        if (o < Pb && (o / 32) == (hd_ct - 6'd1)) begin
          if (hty != T_H) r1[8*o +: 8] <= cb[o % 32];
          else            r2[8*o +: 8] <= cb[o % 32];
        end
        if (hty != T_H && ((7'(o) + Pb) / 32) == 7'(hd_ct - 6'd1))
          mb[8*o +: 8] <= Pb[4] ? cb[(o + 16) % 32] : cb[o % 32];
      end
    end
    if (c5_upd) begin c5_acc <= c5_acc_n; c5_wb <= c5_wb_n; end
    // Star front end data
    if (sf_init) begin
      sf_job <= hd_job; sf_sel <= {jgi[hd_job], jgj[hd_job]}; sf_t <= 8'd0; sf_blk <= 32'd0;
    end
    if (sf_take) begin
      if (sf_acc) begin sf_px <= sf_x; sf_pq4 <= sf_xq4; sf_pl <= sf_xq4; end
      if (sf_ph == SF_MAIN) begin
        if (!sf_fits) begin
          for (int k = 0; k < 4; k++)
            for (int q = 12; q < 16; q++)
              if (sf_off[4:1] == 4'(q) && (2*q + k) < 32) sf_car[8*k +: 8] <= cb[2*q + k];
        end else begin
          if (sf_acc) sf_t <= sf_t + 8'd1;
          if (sf_acc && sf_t == 8'd203) sf_blk <= sf_blk + 32'd1;
          else if (sf_noff == sf_nv && hd_ct == 6'd43) sf_blk <= sf_blk + 32'd1;
        end
      end else if (!sf_acc && sf_off == 5'd5) sf_blk <= sf_blk + 32'd1;
    end
    pk_buf <= pk_buf_n;
    aw_sel <= aw_sel_n; aw_addr <= aw_addr_n; aw_wdata <= aw_wdata_n;
    cw_sel <= cw_sel_n; cw_addr <= cw_addr_n; cw_wdata <= cw_wdata_n;
    // 3-plane engine data
    if (cv_rd) cv_pp <= cv_i[0];
    if (cv_rv && cv_act) begin
      if (cv_rr == 2'd0) cv_t0 <= cv_pp ? sg_rdata[63:32] : sg_rdata[31:0];
      if (cv_rr == 2'd1) cv_t1 <= cv_pp ? sg_rdata[63:32] : sg_rdata[31:0];
    end
    if (!cv_act && cv_pickv) begin cv_job <= cv_pickj; cv_slot <= jslot[cv_pickj]; cv_rg <= jrg[cv_pickj]; end
    // fetched data
    if (fe_rv) begin
      if (fe_tgt && sr <= 3'd2) begin
        for (int i = 0; i < 8; i++)
          for (int k = 0; k < 4; k++)
            if (fe_rk[1:0] == 2'(k)) pkm[255 - 8*(8*k + i) -: 8] <= pkr_rdata[8*i +: 8];
      end
      else if (fe_gt) begin
        for (int k = 0; k < 5; k++)
          if (fe_rk[2:0] == 3'(k)) for (int i = 0; i < 8; i++) if (8*k + i < 34) gt[8*(8*k + i) +: 8] <= pkr_rdata[8*i +: 8];
      end
      else if (!fe_mem) mb[64*fe_rk[2:0] +: 64] <= pkr_rdata;
      else mb[128*fe_rk[1:0] +: 128] <= ctr_rdata;
    end
    if (fs_v && !fs_pks && jph[fs_job] == PH_PRE && jic[fs_job] == 6'd0)
      mb <= (jty[fs_job] == T_G) ? m_r : z_r;
    // job descriptors
    if (job_valid && al_v) begin
      jty[al_e] <= job_type; jtag[al_e] <= job_tag; jpr[al_e] <= job_prio;
      jgi[al_e] <= job_i; jgj[al_e] <= job_j; jgt[al_e] <= job_trans; jnon[al_e] <= job_nonce;
      jslot[al_e] <= job_slot; jss[al_e] <= job_seedsel;
      for (int k = 0; k < NJ; k++) begin
        older[al_e][k] <= 1'b0;
        if (k != al_e) older[k][al_e] <= jv[k];
      end
    end
    if (issue && wty == T_CAND && ser && wic == 6'd0 && sr != 3'd3) jrg[w] <= rg_nx;
  end

`ifndef SYNTHESIS
  // a core's result must be consumed before the core produces its next result
  always_ff @(posedge clk) begin
    for (int c = 0; c < NCORE; c++)
      if (c_done[c] && cm_res[c] && has_ent[c] && !(cons_pop && hd_core == CW'(c)))
        $error("xof_unit: core %0d result overwritten before consumption (head ty %0d bk %0d ct %0d)", c, hty, hd_bk, hd_ct);
    if (fq_cnt > FD) $error("xof_unit: result FIFO overflow");
  end
`endif
endmodule
