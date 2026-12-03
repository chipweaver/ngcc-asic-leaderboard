`timescale 1ns/1ps
// Vector unit: executes PASS / PASS2 / PW / PW2 / W / VFOLD microinstructions on the pool.
// VFOLD is a lane-0 pass whose output beats go to the Verify norm check (yy_vfin) together with the
// challenge words read at the same word indices, instead of to the pool; no instruction is accepted
// while its output beats are pending.
// Every op streams D/16 beats of two words per operand. Reads of the next op may start while the
// previous op is still writing when (a) the instruction does not set waitw, (b) its first output beat
// comes after the previous op's last output beat, and (c) the twiddle ROMs are free.
module yy_vunit #(parameter integer NR = 6, parameter integer NW = 4, parameter integer WK = 2) (
    input  wire               clk,
    input  wire               rst_n,
    input  wire [1:0]         set,
    // instruction from the sequencer
    input  wire               ins_vld,
    input  wire [63:0]        ins,
    output wire               ins_rdy,
    output wire               busy,          // reads in progress or writes pending
    output wire               vf_done,
    output wire               vf_bad,
    input  wire [38:0]        s1_norm,       // sum of squares of the decoded signature (codec)
    // pool vector ports
    output reg  [NR-1:0]      rp_en,
    output reg  [NR*5-1:0]    rp_pair,
    output reg  [NR*8-1:0]    rp_adr0,
    output reg  [NR*8-1:0]    rp_adr1,
    input  wire [NR*256-1:0]  rp_d0,
    input  wire [NR*256-1:0]  rp_d1,
    output reg  [NW-1:0]      wp_en0,
    output reg  [NW-1:0]      wp_en1,
    output reg  [NW*5-1:0]    wp_pair,
    output reg  [NW*8-1:0]    wp_adr0,
    output reg  [NW*8-1:0]    wp_adr1,
    output reg  [NW*256-1:0]  wp_d0,
    output reg  [NW*256-1:0]  wp_d1
);
`include "yy_ucode.svh"
  localparam [1:0] T_PASS = 2'd0, T_PW = 2'd1, T_W = 2'd2;
  wire [3:0] logd = (set == 2'd0) ? 4'd9 : (set == 2'd1) ? 4'd10 : 4'd11;
  wire [7:0] nbm1 = (set == 2'd0) ? 8'd31 : (set == 2'd1) ? 8'd63 : 8'd127;      // beats per op - 1

  `define FLD(op, f) ins[F_``op``_``f``_L +: F_``op``_``f``_W]

  // ------------------------------------------------------------------ instruction decode
  wire [4:0] opc = ins[63:59];
  reg  [1:0] d_typ;
  reg        d_l0, d_l1, d_inv, d_waitw, d_fold;
  reg  [5:0] d_fc;
  reg  [3:0] d_m0;
  reg  [1:0] d_nst;
  reg  [4:0] d_pw;
  reg  [5:0] d_a0, d_b0, d_c0, d_d0, d_a1, d_b1, d_c1, d_d1;      // lane operands; W: r1, ilo, -, olo / r2, ihi, e1, ohi
  reg  [5:0] d_e2;
  reg        d_src, d_scale, d_neg, d_oen, d_e1en, d_e2en;
  reg  [1:0] d_inmode;
  always @* begin
    d_typ = T_PASS; d_l0 = 1'b0; d_l1 = 1'b0; d_inv = 1'b0; d_waitw = 1'b0; d_m0 = 4'd0; d_nst = 2'd0; d_pw = 5'd0;
    d_fold = 1'b0; d_fc = 6'd0;
    d_a0 = 6'd0; d_b0 = 6'd0; d_c0 = 6'd0; d_d0 = 6'd0; d_a1 = 6'd0; d_b1 = 6'd0; d_c1 = 6'd0; d_d1 = 6'd0; d_e2 = 6'd0;
    d_src = 1'b0; d_scale = 1'b0; d_neg = 1'b0; d_oen = 1'b0; d_e1en = 1'b0; d_e2en = 1'b0; d_inmode = 2'd0;
    case (opc)
      OP_PASS: begin
        d_typ = T_PASS; d_l0 = ~`FLD(PASS, LANE); d_l1 = `FLD(PASS, LANE); d_inv = `FLD(PASS, INV);
        d_m0 = `FLD(PASS, M0); d_nst = `FLD(PASS, NST); d_waitw = `FLD(PASS, WAITW);
        d_a0 = `FLD(PASS, SRC); d_d0 = `FLD(PASS, DST); d_a1 = `FLD(PASS, SRC); d_d1 = `FLD(PASS, DST);
      end
      OP_PASS2: begin
        d_typ = T_PASS; d_l0 = 1'b1; d_l1 = 1'b1; d_inv = `FLD(PASS2, INV); d_m0 = `FLD(PASS2, M0);
        d_nst = `FLD(PASS2, NST); d_waitw = `FLD(PASS2, WAITW);
        d_a0 = `FLD(PASS2, S0); d_d0 = `FLD(PASS2, D0); d_a1 = `FLD(PASS2, S1); d_d1 = `FLD(PASS2, D1);
      end
      OP_PW: begin
        d_typ = T_PW; d_l0 = ~`FLD(PW, LANE); d_l1 = `FLD(PW, LANE); d_pw = `FLD(PW, MODE); d_waitw = `FLD(PW, WAITW);
        d_a0 = `FLD(PW, A); d_b0 = `FLD(PW, B); d_c0 = `FLD(PW, C); d_d0 = `FLD(PW, D);
        d_a1 = `FLD(PW, A); d_b1 = `FLD(PW, B); d_c1 = `FLD(PW, C); d_d1 = `FLD(PW, D);
      end
      OP_PW2: begin
        d_typ = T_PW; d_l0 = 1'b1; d_l1 = 1'b1; d_pw = `FLD(PW2, MODE); d_waitw = `FLD(PW2, WAITW);
        d_a0 = `FLD(PW2, A0); d_b0 = `FLD(PW2, B0); d_c0 = `FLD(PW2, C0); d_d0 = `FLD(PW2, D0);
        d_a1 = `FLD(PW2, A1); d_b1 = `FLD(PW2, B1); d_c1 = `FLD(PW2, C1); d_d1 = `FLD(PW2, D1);
      end
      OP_W: begin
        d_typ = T_W; d_waitw = `FLD(W, WAITW); d_src = `FLD(W, SRC); d_scale = `FLD(W, SCALE);
        d_inmode = `FLD(W, IN_MODE); d_neg = `FLD(W, NEG);
        d_a0 = `FLD(W, R1); d_a1 = `FLD(W, R2); d_b0 = `FLD(W, ILO); d_b1 = `FLD(W, IHI);
        d_d0 = `FLD(W, OLO); d_d1 = `FLD(W, OHI); d_c1 = `FLD(W, E1); d_e2 = `FLD(W, E2);
        d_oen = `FLD(W, O_EN); d_e1en = `FLD(W, E1_EN); d_e2en = `FLD(W, E2_EN);
      end
      default: begin    // OP_VFOLD
        d_typ = T_PASS; d_l0 = 1'b1; d_inv = `FLD(VFOLD, INV); d_m0 = `FLD(VFOLD, M0); d_nst = `FLD(VFOLD, NST);
        d_waitw = `FLD(VFOLD, WAITW); d_a0 = `FLD(VFOLD, SRC); d_a1 = `FLD(VFOLD, SRC);
        d_fold = 1'b1; d_fc = `FLD(VFOLD, C);
      end
    endcase
  end
  wire d_intra = (d_typ == T_PASS) & (d_nst == 2'd3) & (d_inv ? (d_m0 == logd - 4'd1) : (d_m0 == logd - 4'd3));
  // latency from input beat to output beat (see yy_lane, yy_wide) and row use offsets (0: row not used)
  localparam [4:0] RL = 5'd5;      // latency of a butterfly row (yy_lane)
  localparam [4:0] WLAT = (WK == 1) ? 5'd8 : (5'd8 + WK);   // latency of the wide datapath (yy_wide)
  wire [4:0] d_lat = (d_typ == T_PASS) ? (d_intra ? (5'd1 + 5'd3 * RL) : (d_nst == 2'd1) ? (5'd1 + RL) :
                                          (d_nst == 2'd2) ? (5'd2 + 5'd2 * RL) : (5'd4 + 5'd3 * RL)) :
                     (d_typ == T_PW) ? (5'd1 + RL) : WLAT;
  wire [4:0] d_o2 = (d_typ == T_PW) ? 5'd1 : (d_typ != T_PASS) ? 5'd0 : d_intra ? (5'd1 + RL) :
                    (d_nst != 2'd1) ? (5'd2 + RL) : 5'd0;
  wire [4:0] d_o3 = (d_typ != T_PASS) ? 5'd0 : d_intra ? (5'd1 + 5'd2 * RL) : (d_nst == 2'd3) ? (5'd4 + 5'd2 * RL) : 5'd0;

  // ------------------------------------------------------------------ read phase
  reg        rd_act;
  reg  [7:0] rd_n;
  reg  [1:0] c_typ;
  reg        c_l0, c_l1, c_inv, c_intra;
  reg  [3:0] c_m0;
  reg  [1:0] c_nst;
  reg  [4:0] c_pw;
  reg  [5:0] c_a0, c_b0, c_c0, c_a1, c_b1;
  reg  [5:0] c_c1;
  reg        c_src, c_scale, c_neg;
  reg  [1:0] c_inmode;
  reg  [4:0] p_lat, p_o2, p_o3;     // latency and row offsets of the last op
  reg        p_intra, p_inv;
  reg  [4:0] since;                 // cycles since the last read beat (saturating)

  // write queue (two entries)
  reg        wq_v [0:1];
  reg  [1:0] wq_typ [0:1];
  reg        wq_l0 [0:1], wq_l1 [0:1], wq_inv [0:1], wq_intra [0:1], wq_oen [0:1], wq_e1en [0:1], wq_e2en [0:1];
  reg  [3:0] wq_m0 [0:1];
  reg  [1:0] wq_nst [0:1];
  reg  [5:0] wq_d0 [0:1], wq_d1 [0:1], wq_e1 [0:1], wq_e2 [0:1], wq_fc [0:1];
  reg        wq_fold [0:1];
  reg        fold_act;                // a VFOLD has been accepted and its last output beat is still to come
  reg  [7:0] wr_n;
  wire       wr_empty = ~wq_v[0];

  wire gap_ok = ({1'b0, since} + {1'b0, d_lat} >= {1'b0, p_lat}) &
                ((d_o2 == 5'd0) | (p_o2 == 5'd0) | ({1'b0, since} + {1'b0, d_o2} >= {1'b0, p_o2})) &
                ((d_o3 == 5'd0) | (p_o3 == 5'd0) | ({1'b0, since} + {1'b0, d_o3} >= {1'b0, p_o3})) &
                ~(d_intra & p_intra & (d_inv != p_inv) & (since < 5'd2 * RL));
  wire accept = ins_vld & ~rd_act & gap_ok & (~d_waitw | wr_empty) & ~wq_v[1] & ~fold_act;
  assign ins_rdy = accept;
  assign busy = rd_act | wq_v[0];

  // wide ops hold each beat for WK cycles
  reg  [1:0] rd_ph;
  wire c_wide = (c_typ != T_PASS) & (c_typ != T_PW);
  wire beat_end = ~c_wide | (rd_ph == WK - 1);
  wire rd_last = rd_act & (rd_n == nbm1) & beat_end;
  wire out_beat;
  wire wr_last = out_beat & (wr_n == nbm1);
  wire wq_push = wq_v[0] & ~wr_last;      // entry taken by an accepted instruction
  integer q;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rd_act <= 1'b0; rd_n <= 8'd0; rd_ph <= 2'd0; since <= 5'd31; p_lat <= 5'd0; p_o2 <= 5'd0; p_o3 <= 5'd0; p_intra <= 1'b0; p_inv <= 1'b0;
      wr_n <= 8'd0; fold_act <= 1'b0;
      for (q = 0; q < 2; q = q + 1) wq_v[q] <= 1'b0;
      c_typ <= 2'd0; c_l0 <= 1'b0; c_l1 <= 1'b0; c_inv <= 1'b0; c_intra <= 1'b0; c_m0 <= 4'd0; c_nst <= 2'd0; c_pw <= 5'd0;
      c_a0 <= 6'd0; c_b0 <= 6'd0; c_c0 <= 6'd0; c_a1 <= 6'd0; c_b1 <= 6'd0; c_c1 <= 6'd0;
      c_src <= 1'b0; c_scale <= 1'b0; c_neg <= 1'b0; c_inmode <= 2'd0;
    end else begin
      if (accept) begin
        rd_act <= 1'b1; rd_n <= 8'd0; rd_ph <= 2'd0;
        c_typ <= d_typ; c_l0 <= d_l0; c_l1 <= d_l1; c_inv <= d_inv; c_intra <= d_intra; c_m0 <= d_m0; c_nst <= d_nst;
        c_pw <= d_pw; c_a0 <= d_a0; c_b0 <= d_b0; c_c0 <= d_c0; c_a1 <= d_a1; c_b1 <= d_b1; c_c1 <= d_c1;
        c_src <= d_src; c_scale <= d_scale; c_neg <= d_neg; c_inmode <= d_inmode;
        p_lat <= d_lat; p_o2 <= d_o2; p_o3 <= d_o3; p_intra <= d_intra; p_inv <= d_inv;
      end else if (rd_act) begin
        if (beat_end) begin rd_n <= rd_n + 8'd1; rd_ph <= 2'd0; end
        else rd_ph <= rd_ph + 2'd1;
        if (rd_last) rd_act <= 1'b0;
      end
      if (rd_act) since <= 5'd0;
      else if (since != 5'd31) since <= since + 5'd1;
      // write queue: push at accept, pop after the last output beat
      if (out_beat) wr_n <= wr_last ? 8'd0 : (wr_n + 8'd1);
      if (wr_last) begin wq_v[0] <= wq_v[1]; wq_v[1] <= 1'b0; end
      if (accept) wq_v[wq_push] <= 1'b1;
      if (accept & d_fold) fold_act <= 1'b1;
      else if (wr_last & wq_fold[0]) fold_act <= 1'b0;
    end
  end
  // queue payload (valid under wq_v)
  always @(posedge clk) begin
    if (wr_last) begin
      wq_typ[0] <= wq_typ[1]; wq_l0[0] <= wq_l0[1]; wq_l1[0] <= wq_l1[1]; wq_inv[0] <= wq_inv[1];
      wq_intra[0] <= wq_intra[1]; wq_oen[0] <= wq_oen[1]; wq_e1en[0] <= wq_e1en[1]; wq_e2en[0] <= wq_e2en[1];
      wq_m0[0] <= wq_m0[1]; wq_nst[0] <= wq_nst[1]; wq_d0[0] <= wq_d0[1]; wq_d1[0] <= wq_d1[1];
      wq_e1[0] <= wq_e1[1]; wq_e2[0] <= wq_e2[1]; wq_fold[0] <= wq_fold[1]; wq_fc[0] <= wq_fc[1];
    end
    if (accept) begin
      wq_typ[wq_push] <= d_typ; wq_l0[wq_push] <= d_l0; wq_l1[wq_push] <= d_l1; wq_inv[wq_push] <= d_inv;
      wq_intra[wq_push] <= d_intra; wq_oen[wq_push] <= d_oen; wq_e1en[wq_push] <= d_e1en; wq_e2en[wq_push] <= d_e2en;
      wq_m0[wq_push] <= d_m0; wq_nst[wq_push] <= d_nst; wq_d0[wq_push] <= d_d0; wq_d1[wq_push] <= d_d1;
      wq_e1[wq_push] <= d_c1; wq_e2[wq_push] <= d_e2; wq_fold[wq_push] <= d_fold; wq_fc[wq_push] <= d_fc;
    end
  end

  // ------------------------------------------------------------------ beat -> word indices
  // {wb, wa}: the two word indices of beat n. Inter-word passes read in the staged order (forward) or
  // in sequential pairs (inverse) and write the other way round; everything else uses words 2n, 2n+1.
  function automatic [15:0] beat_words(input inter, input inv, input [3:0] m0, input [1:0] nst, input [7:0] n,
                                       input wr, input [3:0] lg);
    reg [3:0] slog; reg [7:0] g, j, blk, r, a; reg [2:0] ka, kb; reg seq;
    begin
      if (!inter) beat_words = {n[6:0], 1'b1, n[6:0], 1'b0};
      else begin
        slog = inv ? (lg - 4'd4 - m0) : (lg - 4'd4 - m0 - {2'd0, nst - 2'd1});
        g = n >> (nst - 2'd1);
        j = n & ((8'd1 << (nst - 2'd1)) - 8'd1);
        blk = g >> slog;
        r = g & ((8'd1 << slog) - 8'd1);
        a = (blk << ({2'd0, nst} + slog)) + r;
        seq = inv ^ wr;
        if (seq) begin ka = {j[1:0], 1'b0}; kb = {j[1:0], 1'b1}; end
        else begin
          // staged order: nst=3 (0,4) (2,6) (1,5) (3,7); nst=2 (0,2) (1,3); nst=1 (0,1)
          if (nst == 2'd3) begin
            case (j[1:0])
              2'd0: begin ka = 3'd0; kb = 3'd4; end
              2'd1: begin ka = 3'd2; kb = 3'd6; end
              2'd2: begin ka = 3'd1; kb = 3'd5; end
              default: begin ka = 3'd3; kb = 3'd7; end
            endcase
          end else if (nst == 2'd2) begin
            ka = j[0] ? 3'd1 : 3'd0; kb = j[0] ? 3'd3 : 3'd2;
          end else begin ka = 3'd0; kb = 3'd1; end
        end
        beat_words = {a + ({5'd0, kb} << slog), a + ({5'd0, ka} << slog)};
      end
    end
  endfunction
  // pool addresses of a word pair of slot s: {swap, adr1, adr0}; swap: the first word lies in bank 1
  function automatic [16:0] slot_adr(input [5:0] s, input [15:0] ww);
    reg [7:0] wa, wb, aa, ab; reg ba;
    begin
      wa = ww[7:0]; wb = ww[15:8];
      ba = (^wa) ^ s[0];
      aa = {s[0], wa[7:1]}; ab = {s[0], wb[7:1]};
      slot_adr = {ba, ba ? aa : ab, ba ? ab : aa};
    end
  endfunction

  wire        fold_rd;
  wire [15:0] wr_ww;
  wire [15:0] rd_ww = beat_words((c_typ == T_PASS) & ~c_intra, c_inv, c_m0, c_nst, rd_n, 1'b0, logd);
  // operand usage of the pointwise modes
  wire pw_b = ~(c_pw[2] | c_pw[3] | c_pw[4]);
  wire pw_c = c_pw[0] | c_pw[1];
  reg  [NR-1:0] rp_swap_q;
  reg  [NR-1:0] rp_swap;
  `define RDP(i, en, s) begin rp_t = slot_adr(s, rd_ww); rp_en[i] = en; rp_pair[5*(i) +: 5] = s[5:1]; \
      rp_adr0[8*(i) +: 8] = rp_t[7:0]; rp_adr1[8*(i) +: 8] = rp_t[15:8]; rp_swap[i] = rp_t[16]; end
  reg [16:0] rp_t;
  always @* begin
    rp_en = {NR{1'b0}}; rp_pair = {NR*5{1'b0}}; rp_adr0 = {NR*8{1'b0}}; rp_adr1 = {NR*8{1'b0}}; rp_swap = {NR{1'b0}};
    rp_t = 17'd0;
    if (rd_act) begin
      case (c_typ)
        T_PASS: begin `RDP(0, c_l0, c_a0) `RDP(3, c_l1, c_a1) end
        T_PW: begin
          `RDP(0, c_l0, c_a0) `RDP(1, c_l0 & pw_b, c_b0) `RDP(2, c_l0 & pw_c, c_c0)
          `RDP(3, c_l1, c_a1) `RDP(4, c_l1 & pw_b, c_b1) `RDP(5, c_l1 & pw_c, c_c1)
        end
        T_W: begin
          `RDP(0, 1'b1, c_a0) `RDP(3, ~c_src, c_a1)
          `RDP(1, c_inmode != 2'd0, c_b0) `RDP(4, c_inmode == 2'd1, c_b1)
        end
        default: ;
      endcase
    end
    // VFOLD: challenge words of the output beat (port 1 is not used by a pass)
    if (fold_rd) begin
      rp_t = slot_adr(wq_fc[0], wr_ww); rp_en[1] = 1'b1; rp_pair[5*1 +: 5] = wq_fc[0][5:1];
      rp_adr0[8*1 +: 8] = rp_t[7:0]; rp_adr1[8*1 +: 8] = rp_t[15:8]; rp_swap[1] = rp_t[16];
    end
  end
  `undef RDP

  // read data stage (the cycle after the address)
  reg        s_vld, s_first;
  reg  [1:0] s_typ;
  reg        s_l0, s_l1, s_inv, s_intra, s_src, s_scale, s_neg;
  reg  [3:0] s_m0;
  reg  [1:0] s_nst, s_inmode;
  reg  [4:0] s_pw;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin s_vld <= 1'b0; s_first <= 1'b0; rp_swap_q <= {NR{1'b0}}; end
    else begin
      s_vld <= rd_act & (rd_ph == 2'd0); s_first <= rd_act & (rd_n == 8'd0) & (rd_ph == 2'd0);
      rp_swap_q <= rp_swap;
    end
  end
  always @(posedge clk) begin
    s_typ <= c_typ; s_l0 <= c_l0; s_l1 <= c_l1; s_inv <= c_inv; s_intra <= c_intra; s_m0 <= c_m0; s_nst <= c_nst;
    s_pw <= c_pw; s_src <= c_src; s_scale <= c_scale; s_neg <= c_neg; s_inmode <= c_inmode;
  end
  wire [255:0] rda [0:NR-1], rdb [0:NR-1];       // first / second word of each read port
  genvar gi;
  generate
    for (gi = 0; gi < NR; gi = gi + 1) begin : g_rdsw
      assign rda[gi] = rp_swap_q[gi] ? rp_d1[256*gi +: 256] : rp_d0[256*gi +: 256];
      assign rdb[gi] = rp_swap_q[gi] ? rp_d0[256*gi +: 256] : rp_d1[256*gi +: 256];
    end
  endgenerate

  wire lane_op = (s_typ == T_PASS) | (s_typ == T_PW);
  wire [1:0] s_kind = (s_typ == T_PW) ? 2'd2 : (s_intra ? 2'd1 : 2'd0);
  wire        lo_vld [0:1];
  wire [255:0] lo_0 [0:1], lo_1 [0:1];
  yy_lane #(.LANE(0)) u_lane0 (.clk(clk), .rst_n(rst_n), .set(set),
    .in_vld(s_vld & lane_op & s_l0), .in_first(s_first), .in_kind(s_kind), .in_inv(s_inv), .in_m0(s_m0), .in_nst(s_nst),
    .in_pw(s_pw), .in_a0(rda[0]), .in_a1(rdb[0]), .in_b0(rda[1]), .in_b1(rdb[1]), .in_c0(rda[2]), .in_c1(rdb[2]),
    .out_vld(lo_vld[0]), .out_0(lo_0[0]), .out_1(lo_1[0]));
  yy_lane #(.LANE(1)) u_lane1 (.clk(clk), .rst_n(rst_n), .set(set),
    .in_vld(s_vld & lane_op & s_l1), .in_first(s_first), .in_kind(s_kind), .in_inv(s_inv), .in_m0(s_m0), .in_nst(s_nst),
    .in_pw(s_pw), .in_a0(rda[3]), .in_a1(rdb[3]), .in_b0(rda[4]), .in_b1(rdb[4]), .in_c0(rda[5]), .in_c1(rdb[5]),
    .out_vld(lo_vld[1]), .out_0(lo_0[1]), .out_1(lo_1[1]));

  wire         wd_vld;
  wire [511:0] wd_lo, wd_hi, wd_e1, wd_e2;
  yy_wide #(.K(WK)) u_wide (.clk(clk), .rst_n(rst_n), .set(set),
    .in_vld(s_vld & ~lane_op),
    .in_src(s_src), .in_scale(s_scale), .in_mode(s_inmode), .in_neg(s_neg),
    .in_r1({rdb[0], rda[0]}), .in_r2({rdb[3], rda[3]}), .in_ilo({rdb[1], rda[1]}), .in_ihi({rdb[4], rda[4]}),
    .out_vld(wd_vld), .out_lo(wd_lo), .out_hi(wd_hi), .out_e1(wd_e1), .out_e2(wd_e2));

  // ------------------------------------------------------------------ VFOLD: lane-0 output beat, one cycle later
  // with the challenge words read in the cycle of the beat
  reg          f_vld, f_first, f_last;
  reg  [511:0] f_hs;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin f_vld <= 1'b0; f_first <= 1'b0; f_last <= 1'b0; end
    else begin f_vld <= fold_rd; f_first <= fold_rd & (wr_n == 8'd0); f_last <= fold_rd & (wr_n == nbm1); end
  end
  always @(posedge clk) if (fold_rd) f_hs <= {lo_1[0], lo_0[0]};
  yy_vfin u_vfin (.clk(clk), .rst_n(rst_n), .set(set),
    .in_vld(f_vld), .in_first(f_first), .in_last(f_last), .in_hs(f_hs), .in_c({rdb[1], rda[1]}),
    .s1_norm(s1_norm), .vf_done(vf_done), .vf_bad(vf_bad));

  // ------------------------------------------------------------------ write phase (head of the queue)
  wire h_lane = (wq_typ[0] == T_PASS) | (wq_typ[0] == T_PW);
  assign out_beat = wq_v[0] & (h_lane ? (wq_l0[0] ? lo_vld[0] : lo_vld[1]) : wd_vld);
  assign fold_rd = out_beat & wq_fold[0];
  assign wr_ww = beat_words((wq_typ[0] == T_PASS) & ~wq_intra[0], wq_inv[0], wq_m0[0], wq_nst[0], wr_n, 1'b1, logd);
  `define WRP(i, en, s, w0, w1) begin wp_t = slot_adr(s, wr_ww); wp_en0[i] = en; wp_en1[i] = en; \
      wp_pair[5*(i) +: 5] = s[5:1]; wp_adr0[8*(i) +: 8] = wp_t[7:0]; wp_adr1[8*(i) +: 8] = wp_t[15:8]; \
      wp_d0[256*(i) +: 256] = wp_t[16] ? w1 : w0; wp_d1[256*(i) +: 256] = wp_t[16] ? w0 : w1; end
  reg [16:0] wp_t;
  always @* begin
    wp_en0 = {NW{1'b0}}; wp_en1 = {NW{1'b0}}; wp_pair = {NW*5{1'b0}}; wp_adr0 = {NW*8{1'b0}}; wp_adr1 = {NW*8{1'b0}};
    wp_d0 = {NW*256{1'b0}}; wp_d1 = {NW*256{1'b0}};
    wp_t = 17'd0;
    if (out_beat & ~wq_fold[0]) begin
      if (h_lane) begin
        `WRP(0, wq_l0[0], wq_d0[0], lo_0[0], lo_1[0])
        `WRP(1, wq_l1[0], wq_d1[0], lo_0[1], lo_1[1])
      end else if (wq_typ[0] == T_W) begin
        `WRP(0, wq_oen[0], wq_d0[0], wd_lo[255:0], wd_lo[511:256])
        `WRP(1, wq_oen[0], wq_d1[0], wd_hi[255:0], wd_hi[511:256])
        `WRP(2, wq_e1en[0], wq_e1[0], wd_e1[255:0], wd_e1[511:256])
        `WRP(3, wq_e2en[0], wq_e2[0], wd_e2[255:0], wd_e2[511:256])
      end
    end
  end
  `undef WRP
`undef FLD
endmodule
