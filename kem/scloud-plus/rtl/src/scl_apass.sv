`timescale 1ns/1ps
// Matrix pass controller, NR = 32 rows of A per group.
//   AM_KG  : B = A*S + E      (KeyGen). A rows from scl_agen -> scl_kmac; S rows (2-bit) in CT
//            bank k (words CW_S..), latched one word per k; E group g in CT bank g%16 words
//            CW_E + EGW*(g/16)..; B packed10 -> KEY pk field (byte pkesk..), write pointer on bwp.
//   AM_ENC : C1 += S'*A (+E1 in the last group) (Encaps), RMW of CT banks 0..mbar-1 words
//            0..RW-1; with c2f the B rows of the group are appended as one RMW word at
//            CW_C2ACC (C2acc += S'*B).
//   AM_DEC : C1 -= S'*A (+E1 in the last group) (Decaps), c2f as above; mism = some final C1
//            word (row bytes only) is nonzero.
//   AM_C1S : D = C1*S (Decaps). C1 rows from CT banks -> scl_kmac; S rows from the sk field of
//            KEY; D[p][k] (16-bit fields) -> KEY words KW_D + 2p + k/8.
// S'[p][32g..32g+31] for group g is read from CT bank p word CW_SP + g/2, bits 64*(g%2).
// RMW banks: set X = banks 0..5, set Y = banks 6..11 (one cycle behind X), sharing one
// scl_rmw of six trees. A word's terms enter the RMW in S_RD (X) and S_WR (Y); its C words
// are read in yw (X) and yw2 (Y) and written in yw2 (X) and yw3 (Y).  E1 row p (2-bit) is read from bank p word CW_E1 + w/5 once per five C1
// words of the last group.
module scl_apass #(parameter NR = 32) (
    input  wire              clk,
    input  wire              rst_n,
    input  wire              start,
    input  wire [2:0]        mode,
    input  wire [2:0]        lvl,
    input  wire              c2f,
    output wire              busy,
    output reg               mism,
    // generator
    output reg               g_start,
    output wire [9:0]        g_ngroups,
    input  wire              g_busy,
    input  wire              g_v,
    input  wire [128*NR-1:0] g_w,
    input  wire              g_half,
    input  wire              g_last,
    output wire              g_pop,
    // KEY port
    output reg               k_en,
    output reg               k_we,
    output reg  [1:0]        k_hwe,
    output reg  [11:0]       k_addr,
    output reg  [127:0]      k_wdata,
    input  wire [127:0]      k_rdata,
    output wire [11:0]       bwp,          // KeyGen: KEY words below this address hold final pk bytes
    // CT banks
    output reg  [15:0]       c_en,
    output reg  [15:0]       c_we,
    output reg  [127:0]      c_addr,
    output wire [2047:0]     c_wdata,
    input  wire [2047:0]     c_rdata,
    // KeyGen with E written concurrently: banks written by another client this cycle, and
    // the number of E groups already in memory
    input  wire [15:0]       c_busy,
    input  wire [11:0]       e_groups,
    // Encaps/Decaps: E1 rows complete in the bank tails (the last group waits for it)
    input  wire              e1_ready,
    // S (KeyGen) / S' (Encaps/Decaps) words of the last row in memory (all rows before it are
    // complete when the pass starts); 8'hff once sampling has finished
    input  wire [7:0]        sp_rdy,
    // banks this client leaves free this cycle (another client may access them)
    output wire [15:0]       c_free
);
  import scl_pkg::*;
  localparam AM_KG = 3'd0, AM_ENC = 3'd1, AM_DEC = 3'd2, AM_C1S = 3'd4;
  localparam NK = 11;              // row-MAC outputs (nbar <= 11)
  localparam NB = 6;               // banks per RMW set

  reg  [2:0]  md;
  reg  [2:0]  lv;
  reg         c2q;
  wire [11:0] n    = p_n(lv);
  wire [4:0]  mbar = p_mbar(lv);
  wire [4:0]  nbar = p_nbar(lv);
  wire [11:0] rb   = p_rb(lv);
  wire [7:0]  rw   = rb[11:4] + {7'd0, (rb[3:0] != 4'd0)};
  wire        rhalf = rb[3];
  wire [9:0]  ngr  = n[11:5];
  wire [15:0] pk_in = p_pkesk(lvl);              // m/32
  assign g_ngroups = p_n(lvl) >> 5;
  // per-level constants that gate the memory requests, registered with the command
  reg  [15:0] bankmask;
  reg  [NK-1:0] kmask;
  reg  [11:0] nsteps;              // 6-term steps per row: ceil(n/6)
  reg  [11:0] nsm1;                // nsteps - 1
  reg         last48;              // n mod 6 = 4 (last step shift 48 bits), else 2 (32 bits)
  reg  [11:0] lmask;               // S value mask of the last step: n mod 6 values
  reg  [5:0]  s_words;
  reg  [2:0]  ewords;
  always @(posedge clk)
    if (start && !busy) begin : lc
      reg [11:0] nn;
      nn = p_n(lvl);
      bankmask <= (p_mbar(lvl) == 5'd8) ? 16'h00ff : 16'h0fff;
      kmask    <= (p_nbar(lvl) == 5'd8) ? 11'h0ff : 11'h7ff;
      case (lvl)
        3'd0:    begin nsteps <= 12'd102; nsm1 <= 12'd101; last48 <= 1'b0; lmask <= 12'h00f; end
        3'd1:    begin nsteps <= 12'd139; nsm1 <= 12'd138; last48 <= 1'b1; lmask <= 12'h0ff; end
        default: begin nsteps <= 12'd198; nsm1 <= 12'd197; last48 <= 1'b0; lmask <= 12'h00f; end
      endcase
      s_words  <= nn[11:6] + {5'd0, (nn[5:0] != 6'd0)};
      ewords   <= (p_nbar(lvl) == 5'd8) ? 3'd4 : 3'd6;
    end

  localparam S_IDLE = 4'd0, S_SP = 4'd1, S_SPW = 4'd2, S_RD = 4'd3, S_WR = 4'd4, S_YD = 4'd5,
             S_KG = 4'd6, S_C1S = 4'd8, S_C1D = 4'd9, S_FIN = 4'd11,
             S_E0 = 4'd12, S_E1 = 4'd13, S_EW = 4'd14;
  // last group of Encaps/Decaps: S_E0 (wait for E1 complete; Y set writes) -> S_E1 (read the E1
  // words of block e1wi) -> S_EW (latch) -> five RMW words -> S_E0 ...
  reg [3:0]  st;
  reg [9:0]  g;
  reg [7:0]  wl;
  reg [2:0]  ph;
  reg        c2ph;                 // RMW on the C2 accumulation word
  assign busy = (st != S_IDLE);
  wire       lastg = (g + 10'd1 == ngr);
  wire       sp_ok = ({1'b0, g[9:1]} < {1'b0, sp_rdy});   // S' word CW_SP + g/2 of the last row stored
  wire       e1on  = lastg && !c2ph && (md == AM_ENC || md == AM_DEC);

  // =================== RMW datapath ===================
  reg  [64*12-1:0] spr;            // S' values per bank for the current group
  reg  [7*12-1:0]  carry;          // 7-bit signed carry per bank
  wire [128*NB-1:0] rmw_out; wire [7*NB-1:0] rmw_cout;
  reg          yw, yw2, yw3; reg [7:0] ywa, ywa2, ywa3;
  wire         ya = (st == S_WR);
  reg  [128*NR-1:0] lane_w;
  wire         rneg = (md == AM_DEC) && !c2ph;
  // packed10 image of the 2-bit E1 word (64 coefficients) for word phase p of its 5-word block
  function automatic [127:0] e1exp(input [127:0] w, input [2:0] p);
    reg [639:0] x; integer i; begin
      for (i = 0; i < 64; i = i + 1) x[10*i +: 10] = {{8{w[2*i+1]}}, w[2*i +: 2]};
      e1exp = x[128*p +: 128];
    end
  endfunction
  // sw: Encaps/Decaps E1 word of the current 5-word block per bank (12);
  //     KeyGen / C1*S prefetched next S word per k (NK)
  reg  [127:0] sw [0:11];
  reg          e1lat;              // c_rdata holds the E1 words (cycle after S_E1)
  reg  [4:0]   e1wi;               // E1 word of the current block
  reg  [128*NB-1:0] e1img;
  reg  [128*NB-1:0] cin_w;
  // Encaps starts C1 at zero: the first group's RMW ignores the memory word
  reg          cz;               // registered: g and c2ph change at least two cycles before the first
                                 // word after the change reaches the C stage
  always @(posedge clk) cz <= (md == AM_ENC) && (g == 10'd0) && !c2ph;
  integer b;
  always @(*) begin
    for (b = 0; b < NB; b = b + 1) begin
      cin_w[128*b +: 128] = cz ? 128'd0 : yw3 ? c_rdata[128*(b+NB) +: 128] : c_rdata[128*b +: 128];
      e1img[128*b +: 128] = e1exp(ya ? sw[b+NB] : sw[b], ph);
    end
  end
  scl_rmw #(.NR(NR), .NB(NB)) u_rmw (.clk(clk), .a(lane_w), .sp(ya ? spr[64*NB +: 64*NB] : spr[0 +: 64*NB]), .neg(rneg),
                   .e1(e1img), .e1_en(e1on), .ph(ph),
                   .c(cin_w), .cin(yw3 ? carry[7*NB +: 7*NB] : carry[0 +: 7*NB]), .cn(rmw_out), .cout(rmw_cout));
  assign c_wdata = {512'd0, rmw_out, rmw_out};

  // =================== B group buffer (fused C2) ===================
  // group bits: NR rows x nbar x 10 bits (<= 3520), first chunk at bit 3584 - 128*nchunks.
  // bsh is shared: Encaps/Decaps hold the B group here, KeyGen the B write-back accumulators.
  reg  [3583:0] bsh;
  reg  [4:0]    gch;               // chunks placed
  reg           gready;
  reg  [255:0]  ub; reg [8:0] ubn; reg [6:0] uskip; reg upend;
  reg  [11:0]   ua;                // next KEY word of the B stream
  reg  [4:0]    ureq;              // words still to request for this group
  wire [4:0]    nchunks = (nbar == 5'd8) ? 5'd20 : 5'd28;
  wire [7:0]    rbits = (nbar == 5'd8) ? 8'd80 : 8'd110;
  reg  [128*NR-1:0] c2_lane;
  integer r;
  always @(*) begin
    for (r = 0; r < NR; r = r + 1) begin : cl
      reg [109:0] row;
      row = (nbar == 5'd11) ? bsh[110*r +: 110] : {30'd0, bsh[1024 + 80*r +: 80]};
      c2_lane[128*r +: 128] = {18'd0, row};
    end
  end

  // =================== KeyGen: kmac, S latches, E, write-back ===================
  reg          km_clr, km_accclr;
  reg          km_wv; reg [128*NR-1:0] km_wd; reg km_wh; wire km_wr;
  wire         km_sreq; wire [11:0] km_sj; wire km_stepping;
  reg          km_step_en;
  reg  [12*NK-1:0] km_slice;
  wire [10*NK*NR-1:0] acc;
  reg  [127:0] slat [0:NK-1];      // S word in use (per k)
  reg  [5:0]   slat_jw; reg slat_v;
  reg  [5:0]   slatn_jw; reg slatn_v; reg [5:0] srd_jw;
  reg          srd_pend;           // S word read in flight (KeyGen, CT)
  reg  [11:0]  steps;
  wire         km_slast = (steps == nsm1);   // the next step is the row's last
  scl_kmac #(.NR(NR), .NK(NK)) u_kmac (.clk(clk), .rst_n(rst_n), .clr(km_clr), .acc_clr(km_accclr),
    .w_valid(km_wv), .w_data(km_wd), .w_half(km_wh), .w_ready(km_wr),
    .step_en(km_step_en), .s_last(km_slast), .last48(last48), .s_req(km_sreq), .s_j(km_sj), .s_slice(km_slice), .s_kmask(kmask),
    .stepping(km_stepping), .acc_flat(acc));
  // S window of a step: 6 values from coefficient j = km_sj, in word jw = j/64 at value offset
  // j mod 64; a window at offset 60 or 62 straddles into word jw+1, which the prefetch latch
  // sw then holds (no row's last step straddles: n mod 64 leaves it inside the word)
  wire use_n   = slatn_v && (slatn_jw == km_sj[11:6]);
  wire slat_cur = slat_v && (slat_jw == km_sj[11:6]);
  wire strad   = (km_sj[5:2] == 4'hf) && !km_slast;
  wire nxt_ok  = slatn_v && (slatn_jw == km_sj[11:6] + 6'd1);
  always @(*)
    for (b = 0; b < NK; b = b + 1) begin : sl
      reg [255:0] w2;
      w2 = use_n ? {128'd0, sw[b]} : {sw[b], slat[b]};
      km_slice[12*b +: 12] = (w2 >> {km_sj[5:1], 2'b00})   // j is even (a multiple of 6)
                              & (km_slast ? lmask : 12'hfff);
    end
  wire slat_ok  = (slat_cur && (!strad || nxt_ok)) || use_n;
  // word fetched into sw: the demanded word, else the one after the word in use
  wire [5:0] s_tgt = slat_cur ? km_sj[11:6] + 6'd1 : km_sj[11:6];
  wire s_refill;   // KeyGen: read the next S word of every k this cycle
  wire e_rd;       // KeyGen: read one E word this cycle
  // E words of the current group (NR rows x nbar x 2 bits, row-major)
  reg  [128*EGW-1:0] es; reg [2:0] ecnt; reg epend; reg [2:0] eidx;
  wire [3:0] gb = g[3:0];
  wire [7:0] e_base = CW_E + {1'b0, g[8:4], 2'b00} + {2'b00, g[8:4], 1'b0};   // CW_E + EGW*(g/16)
  wire s_want;     // KeyGen: an S word refill is due (before the sampling gate)
  assign s_refill = s_want && ({2'd0, s_tgt} < sp_rdy);
  // the pass is held at the S / S' sampling gate this cycle (observation signal, D-R4-04)
  wire sp_hold = (s_want && !({2'd0, s_tgt} < sp_rdy)) || (st == S_SP && !sp_ok);
  assign s_want   = (md == AM_KG) && (st == S_KG) && !srd_pend && (steps != nsteps) && !use_n &&
                    (s_tgt < s_words) && !(slatn_v && (slatn_jw == s_tgt)) && ((c_busy[NK-1:0] & kmask) == {NK{1'b0}});
  assign e_rd     = (md == AM_KG) && (st == S_KG) && !s_refill && !epend && (ecnt != ewords) &&
                    !c_busy[gb] && ({2'd0, g} < e_groups);
  // B write-back (from shadow copies, overlapping the next group's accumulation)
  reg  [128*EGW-1:0] ess;
  reg  [8:0]   wbi;                // coefficient index within the group (row-major r, k)
  reg  [255:0] pb; reg [8:0] pbn; reg pfirst;
  reg  [11:0]  bwa;
  assign bwp = bwa;
  wire [8:0]   gcoefs = {nbar[3:0], 5'd0};   // NR * nbar
  // bsh holds the group's B accumulators compacted row-major (r, k < nbar) and shifts by 8
  // coefficients per write-back cycle; ess holds the matching E values (2-bit)
  reg  [79:0]  wbv;
  always @(*) begin
    for (b = 0; b < 8; b = b + 1) wbv[10*b +: 10] = bsh[10*b +: 10] + {{8{ess[2*b+1]}}, ess[2*b +: 2]};
  end
  reg  [10*NK*NR-1:0] acc_c;       // acc compacted for the current nbar
  always @(*) begin
    acc_c = {10*NK*NR{1'b0}};
    for (r = 0; r < NR; r = r + 1)
      for (b = 0; b < NK; b = b + 1) begin
        if (nbar == 5'd11) acc_c[10*(NK*r + b) +: 10] = acc[10*(NK*r + b) +: 10];
        else if (b < 8) acc_c[10*(8*r + b) +: 10] = acc[10*(NK*r + b) +: 10];
      end
  end
  wire [8:0] wb_left = gcoefs - wbi;
  wire [3:0] wb_n = (wb_left >= 9'd8) ? 4'd8 : wb_left[3:0];
  wire [6:0] wb_bits = {wb_n, 3'b000} + {2'd0, wb_n, 1'b0};
  reg        wb_act;
  wire       wb_take = wb_act && (wb_left != 9'd0) && (pbn <= 9'd176);
  wire       pb_emit = (pbn >= 9'd128);

  // =================== C1S feeder / D write ===================
  reg  [7:0]  fw; reg fpend, fpend_h;
  reg  [4:0]  sk;                  // KEY S fetch: k index
  reg         sk2;                 // second word of a misaligned row
  reg         sf_act; reg sf_q; reg [4:0] sf_kq; reg sf_2q;
  reg  [5:0]  sf_jw;
  reg  [127:0] sf_lo;              // first word of a misaligned row
  function automatic [16:0] sword(input [4:0] k, input [5:0] jw, input [11:0] nn);
    sword = (k * {nn, 1'b0} + {jw, 7'd0}) >> 7;
  endfunction
  wire        smis = n[5] & sk[0];                    // (2n*k) mod 128 == 64
  reg  [4:0]  dp; reg dk;
  // D words are formed in S_C1D and written to KEY from a register in the next cycle
  reg         dw_v; reg [11:0] dw_a; reg [127:0] dw_d;
  integer     dt;

  // =================== zero check (Decaps, last group) ===================
  wire [127:0] wmask = (rhalf && wl == rw - 8'd1) ? {64'd0, {64{1'b1}}} : {128{1'b1}};
  reg  [127:0] ymask, ymask2, ymask3;
  reg  [8*NB-1:0] zp;
  integer zb, zt;

  // =================== generator pop ===================
  assign g_pop = ((md == AM_ENC || md == AM_DEC) && st == S_WR && !c2ph) ||
                 (md == AM_KG && g_v && km_wr && st == S_KG);
  wire src_v_rmw = c2ph ? gready : g_v;
  wire rmw_last  = c2ph ? 1'b1 : g_last;
  wire [7:0] wbase = c2ph ? CW_C2ACC : 8'd0;
  // a new 5-word E1 block starts at word wl (last group)
  wire e1blk = e1on && (ph == 3'd0);
  reg  e1have;                     // E1 words of the current block are loaded

  // =================== combinational requests ===================
  always @(*) begin
    c_en = 16'd0; c_we = 16'd0; c_addr = 128'd0;
    k_en = 1'b0; k_we = 1'b0; k_hwe = 2'b11; k_addr = 12'd0; k_wdata = 128'd0;
    km_wv = 1'b0; km_wd = g_w; km_wh = g_half; km_step_en = 1'b0;
    lane_w = c2ph ? c2_lane : g_w;
    case (st)
      S_SP: if (sp_ok) begin
        c_en = bankmask;
        for (b = 0; b < 16; b = b + 1) c_addr[8*b +: 8] = CW_SP + {2'd0, g[6:1]};
      end
      S_E1: begin
        c_en = bankmask;
        for (b = 0; b < 16; b = b + 1) c_addr[8*b +: 8] = CW_E1 + {3'd0, e1wi};
      end
      default: ;
    endcase
    // set X read the cycle after S_WR; set X written and set Y read one cycle later; set Y
    // written one cycle after that
    if (yw) begin
      c_en[NB-1:0] = bankmask[NB-1:0];
      for (b = 0; b < NB; b = b + 1) c_addr[8*b +: 8] = ywa;
    end
    if (yw2) begin
      c_en[2*NB-1:0] = bankmask[2*NB-1:0]; c_we[NB-1:0] = bankmask[NB-1:0];
      for (b = 0; b < 2*NB; b = b + 1) c_addr[8*b +: 8] = ywa2;
    end
    if (yw3) begin
      c_en[2*NB-1:NB] = bankmask[2*NB-1:NB]; c_we[2*NB-1:NB] = bankmask[2*NB-1:NB];
      for (b = NB; b < 2*NB; b = b + 1) c_addr[8*b +: 8] = ywa3;
    end
    // ---- KeyGen ----
    if (md == AM_KG && st == S_KG) begin
      km_wv = g_v;
      km_step_en = slat_ok && (steps != nsteps) && !km_accclr;
      if (s_refill) begin
        c_en[NK-1:0] = kmask;
        for (b = 0; b < NK; b = b + 1) c_addr[8*b +: 8] = CW_S + {2'd0, s_tgt};
      end else if (e_rd) begin
        c_en[gb] = 1'b1;
        c_addr[8*gb +: 8] = e_base + {5'd0, ecnt};
      end
    end
    if (md == AM_KG && pb_emit) begin
      k_en = 1'b1; k_we = 1'b1; k_addr = bwa; k_wdata = pb[127:0]; k_hwe = pfirst ? 2'b10 : 2'b11;
    end
    // ---- C1S ----
    if (md == AM_C1S && st == S_C1S) begin
      km_wv = fpend; km_wh = fpend_h;
      for (b = 0; b < NR; b = b + 1) km_wd[128*b +: 128] = (b < 12 && bankmask[b]) ? c_rdata[128*b +: 128] : 128'd0;
      if (!fpend && fw != rw && km_wr) begin
        c_en = bankmask;
        for (b = 0; b < 16; b = b + 1) c_addr[8*b +: 8] = fw;
      end
      km_step_en = slat_ok && (steps != nsteps) && !km_accclr;
      if (sf_act) begin
        k_en = 1'b1;
        k_addr = sword(sk, sf_jw, n) + {11'd0, sk2};
      end
    end
    if (dw_v) begin
      k_en = 1'b1; k_we = 1'b1; k_addr = dw_a; k_wdata = dw_d;
    end
    // ---- B stream reads (fused C2) ----
    if ((md == AM_ENC || md == AM_DEC) && c2q && st != S_IDLE && st != S_FIN && ureq != 5'd0 &&
        ({1'b0, ubn} + (upend ? 10'd128 : 10'd0)) <= 10'd128) begin
      k_en = 1'b1; k_addr = ua;
    end
  end
  assign c_free = ~c_en;

  // Y-set write address/phase and zero-check mask of the word written by set X last cycle
  always @(posedge clk) begin
    ywa <= wbase + wl; ywa2 <= ywa; ywa3 <= ywa2;
    ymask <= (md == AM_DEC && st == S_WR && e1on) ? wmask : 128'd0;
    ymask2 <= ymask; ymask3 <= ymask2;
    for (zb = 0; zb < NB; zb = zb + 1)
      for (zt = 0; zt < 8; zt = zt + 1)
        zp[8*zb + zt] <= ((yw2 && bankmask[zb]) || (yw3 && bankmask[zb+NB])) &&
                         ((rmw_out[128*zb + 16*zt +: 16] & (yw2 ? ymask2[16*zt +: 16] : ymask3[16*zt +: 16])) != 16'd0);
  end

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) dw_v <= 1'b0;
    else        dw_v <= (md == AM_C1S && st == S_C1D);
  end
  always @(posedge clk) begin
    dw_a <= KW_D + {6'd0, dp, dk};
    for (dt = 0; dt < 8; dt = dt + 1)
      dw_d[16*dt +: 16] <= (8*dk + dt < NK) ? {6'd0, acc[10*(NK*dp + 8*dk + dt) +: 10]} : 16'd0;
  end

  // =================== sequential ===================
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st <= S_IDLE; g_start <= 1'b0; km_clr <= 1'b0; km_accclr <= 1'b0; yw <= 1'b0; yw2 <= 1'b0; yw3 <= 1'b0; mism <= 1'b0;
      fpend <= 1'b0; upend <= 1'b0; gready <= 1'b0; wb_act <= 1'b0; srd_pend <= 1'b0; slat_v <= 1'b0;
      sf_act <= 1'b0; sf_q <= 1'b0; epend <= 1'b0; c2ph <= 1'b0; pbn <= 9'd0; e1lat <= 1'b0; e1have <= 1'b0;
    end else begin
      g_start <= 1'b0; km_clr <= 1'b0; km_accclr <= 1'b0;
      yw <= (st == S_WR); yw2 <= yw; yw3 <= yw2;
      e1lat <= (st == S_E1);
      if (e1lat) for (b = 0; b < 12; b = b + 1) sw[b] <= c_rdata[128*b +: 128];
      if (yw2) carry[0 +: 7*NB] <= rmw_cout;
      if (yw3) carry[7*NB +: 7*NB] <= rmw_cout;
      // zero check of the final C1 words (Decaps, last group): reduced to 16-bit chunk flags
      // in the yw2 (X) / yw3 (Y) cycle, accumulated one cycle later
      if (zp != {8*NB{1'b0}}) mism <= 1'b1;
      if (km_sreq) steps <= steps + 12'd1;
      // ---- S latch refill ----
      // the step that first uses the prefetched word moves it into the in-use latch
      if ((md == AM_KG || md == AM_C1S) && km_sreq && use_n) begin
        for (b = 0; b < NK; b = b + 1) slat[b] <= sw[b];
        slat_jw <= slatn_jw; slat_v <= 1'b1; slatn_v <= 1'b0;
      end
      if (md == AM_KG) begin
        if (s_refill) begin srd_pend <= 1'b1; srd_jw <= s_tgt; slatn_v <= 1'b0; end
        if (srd_pend) begin
          srd_pend <= 1'b0; slatn_v <= 1'b1; slatn_jw <= srd_jw;
          for (b = 0; b < NK; b = b + 1) sw[b] <= c_rdata[128*b +: 128];
        end
        // E words
        if (e_rd) begin
          epend <= 1'b1; eidx <= ecnt; ecnt <= ecnt + 3'd1;
        end else epend <= 1'b0;
        if (epend) es[128*eidx +: 128] <= c_rdata[128*gb +: 128];
      end
      // ---- B packer (KeyGen write-back) ----
      if (md == AM_KG) begin : bpk
        reg [255:0] tb; reg [8:0] tn;
        tb = pb; tn = pbn;
        if (pb_emit) begin tb = tb >> 128; tn = tn - 9'd128; bwa <= bwa + 12'd1; pfirst <= 1'b0; end
        tb = tb & ~({256{1'b1}} << tn);
        if (wb_take) begin
          tb = tb | ({176'd0, wbv & ~({80{1'b1}} << wb_bits)} << tn);
          tn = tn + {2'd0, wb_bits};
          wbi <= wbi + {5'd0, wb_n};
          bsh <= bsh >> 80; ess <= ess >> 16;
        end
        pb <= tb; pbn <= tn;
      end
      // ---- B stream unpacker (fused C2) ----
      if ((md == AM_ENC || md == AM_DEC) && c2q && st != S_IDLE) begin : unp
        reg [255:0] u; reg [8:0] un;
        u = ub; un = ubn;
        if (k_en && !k_we) begin upend <= 1'b1; ua <= ua + 12'd1; ureq <= ureq - 5'd1; end else upend <= 1'b0;
        if (!gready && un >= 9'd128) begin
          bsh <= {u[127:0], bsh[3583:128]};
          u = u >> 128; un = un - 9'd128;
          gch <= gch + 5'd1;
          if (gch + 5'd1 == nchunks) gready <= 1'b1;
        end
        u = u & ~({256{1'b1}} << un);
        if (upend) begin
          if (uskip != 7'd0) begin u = u | ({128'd0, k_rdata >> uskip} << un); un = un + 9'd128 - {2'd0, uskip}; uskip <= 7'd0; end
          else begin u = u | ({128'd0, k_rdata} << un); un = un + 9'd128; end
        end
        ub <= u; ubn <= un;
      end
      case (st)
        S_IDLE: if (start) begin
          md <= mode; lv <= lvl; c2q <= c2f && (mode == AM_ENC || mode == AM_DEC);
          g <= 10'd0; wl <= 8'd0; ph <= 3'd0; steps <= 12'd0; c2ph <= 1'b0; mism <= 1'b0;
          km_clr <= 1'b1; slat_v <= 1'b0; slatn_v <= 1'b0; srd_pend <= 1'b0; ecnt <= 3'd0; epend <= 1'b0; wb_act <= 1'b0;
          es <= {128*EGW{1'b0}}; e1have <= 1'b0;
          wbi <= 9'd0; pfirst <= pk_in[3];
          pbn <= pk_in[3] ? 9'd64 : 9'd0; pb <= 256'd0;
          bwa <= pk_in[15:4];
          // B stream for the fused C2: group 0 bits start at bit 8*pkesk
          ua <= pk_in[15:4]; uskip <= {pk_in[3], 6'd0}; ubn <= 9'd0; upend <= 1'b0; gready <= 1'b0; gch <= 5'd0;
          ureq <= ((p_nbar(lvl) == 5'd8) ? 5'd20 : 5'd28) + {4'd0, pk_in[3]};
          case (mode)
            AM_KG: begin st <= S_KG; g_start <= 1'b1; end
            AM_ENC, AM_DEC: begin st <= S_SP; g_start <= 1'b1; end
            default: begin st <= S_C1S; fw <= 8'd0; fpend <= 1'b0; sf_act <= 1'b1; sk <= 5'd0; sk2 <= 1'b0; sf_jw <= 6'd0; sf_q <= 1'b0; end
          endcase
        end
        // ===== RMW modes =====
        S_SP: if (sp_ok) st <= S_SPW;
        S_SPW: begin
          for (b = 0; b < 12; b = b + 1) spr[64*b +: 64] <= c_rdata[128*b + {g[0], 6'd0} +: 64];
          wl <= 8'd0; ph <= 3'd0; carry <= {7*12{1'b0}}; e1have <= 1'b0; e1wi <= 5'd0;
          st <= (lastg && (md == AM_ENC || md == AM_DEC)) ? S_E0 : S_RD;
        end
        S_E0: if (e1_ready && !yw && !yw2) st <= S_E1;   // S_E1 reads every bank: after the Y write
        S_E1: st <= S_EW;
        S_EW: begin st <= S_RD; e1have <= 1'b1; end
        S_RD: if (src_v_rmw && !(e1blk && !e1have)) st <= S_WR;
        S_WR: begin
          if (rmw_last) begin
            st <= S_YD;
          end else begin
            wl <= wl + 8'd1; ph <= (ph == 3'd4) ? 3'd0 : ph + 3'd1;
            if (e1on && ph == 3'd4) begin st <= S_E0; e1have <= 1'b0; e1wi <= e1wi + 5'd1; end
            else st <= S_RD;
          end
        end
        // the last word: set X written in yw2, set Y in yw3. The C2 words may start while set Y
        // is still writing and using its carry (S_RD/S_WR access no bank; their first word has
        // phase 0, which takes no carry); the next group's S' read (every bank) waits for the
        // set Y write.
        S_YD: if (!yw && (!yw2 || (!c2ph && c2q))) begin
          if (!c2ph && c2q) begin
            c2ph <= 1'b1; st <= S_RD; wl <= 8'd0; ph <= 3'd0;   // carry: the phase-0 first word ignores it
          end else begin
            if (c2ph) begin
              gready <= 1'b0; gch <= 5'd0;
              // next group's B stream: words cover bits [8*pkesk + (g+1)*NR*nbar*10, ...)
              begin : nx
                reg [19:0] sb;
                sb = {1'b0, p_pkesk(lv), 3'b000} + (g + 10'd1) * {7'd0, rbits, 5'b00000};
                ua <= sb[18:7]; uskip <= sb[6:0]; ubn <= 9'd0;
                ureq <= nchunks + {4'd0, (sb[6:0] != 7'd0)};
              end
            end
            c2ph <= 1'b0;
            if (lastg) st <= S_FIN;
            else begin g <= g + 10'd1; st <= S_SP; end
          end
        end
        // ===== KeyGen =====
        S_KG: begin
          if (wb_act && wb_left == 9'd0 && !wb_take) wb_act <= 1'b0;
          if (steps == nsteps && !km_sreq && !km_stepping && !km_accclr && !wb_act && ecnt == ewords && !epend) begin
            bsh <= {{3584-10*NK*NR{1'b0}}, acc_c}; ess <= es; wb_act <= 1'b1; wbi <= 9'd0;
            km_accclr <= 1'b1; steps <= 12'd0; slat_v <= 1'b0; slatn_v <= 1'b0; ecnt <= 3'd0;
            if (lastg) st <= S_FIN; else g <= g + 10'd1;
          end
        end
        // ===== C1S =====
        S_C1S: begin
          // C1 feeder (all banks, one word per cycle)
          if (c_en[0] && !fpend) begin fpend <= 1'b1; fpend_h <= rhalf && (fw == rw - 8'd1); fw <= fw + 8'd1; end
          else fpend <= 1'b0;
          // S fetch from KEY: rows k = 0..nbar-1 of chunk sf_jw (two words for misaligned rows)
          sf_q <= sf_act; sf_kq <= sk; sf_2q <= sk2;
          if (sf_act) begin
            if (smis && !sk2) sk2 <= 1'b1;
            else begin
              sk2 <= 1'b0;
              if (sk + 5'd1 == nbar) begin sk <= 5'd0; sf_act <= 1'b0; end else sk <= sk + 5'd1;
            end
          end
          if (sf_q) begin
            if (n[5] & sf_kq[0] & !sf_2q) sf_lo <= k_rdata;
            else if (n[5] & sf_kq[0]) sw[sf_kq] <= {k_rdata[63:0], sf_lo[127:64]};
            else sw[sf_kq] <= k_rdata;
            if (sf_kq + 5'd1 == nbar && (sf_2q || !(n[5] & sf_kq[0]))) begin slatn_v <= 1'b1; slatn_jw <= sf_jw; end
          end
          // fetch the next chunk into sw while the steps use slat
          if (!sf_act && !sf_q && !use_n && steps != nsteps && s_tgt < s_words && !(slatn_v && slatn_jw == s_tgt)) begin
            slatn_v <= 1'b0; sf_act <= 1'b1; sk <= 5'd0; sk2 <= 1'b0; sf_jw <= s_tgt;
          end
          if (steps == nsteps && !km_sreq && !km_stepping) begin st <= S_C1D; dp <= 5'd0; dk <= 1'b0; end
        end
        S_C1D: begin
          dk <= ~dk;
          if (dk) begin
            dp <= dp + 5'd1;
            if (dp + 5'd1 == mbar) st <= S_FIN;
          end
        end
        S_FIN: begin
          if (md == AM_KG && (pbn != 9'd0 || wb_act)) begin
            if (wb_act && wb_left == 9'd0 && !wb_take) wb_act <= 1'b0;
          end
          else if (!g_busy || md == AM_C1S) st <= S_IDLE;
        end
        default: st <= S_IDLE;
      endcase
    end
  end
endmodule
