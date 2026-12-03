`timescale 1ns/1ps
// Sampler unit: SALT, SAMPZ, SAMPL, SAMPS, D1, DOTD2.
//
// The random stream is consumed exactly as the reference's buffered generator does (1024-byte blocks,
// the 64-bit read skips the tail of a block when fewer than ten bytes are left).
//
// Gaussian trials run through three stages with the consumption of every trial predicted
// (entropy byte if needed + 12 table bytes + one acceptance byte) and every trial predicted to accept:
//   T1  table compare on the stream window                       -> z0
//   T2  centered: y = c0 + z0*c1 and the 2^-frac(y) table lookup; zero-centered: exact threshold lookup
//   T3  decision on the first two acceptance bytes; a rejection or a second byte flushes the younger
//       trials; an undecided comparison takes the exact path (yy_sscal) on the shared multiplier
// The per-coefficient constants come from the front end: residue fetch, reconstruction, the
// fixed-point chain (yy_stheta) and the context builder.
module yy_sunit (
    input  wire         clk,
    input  wire         rst_n,
    input  wire [1:0]   set,
    input  wire         start,
    input  wire [63:0]  ins,
    output wire         busy,
    input  wire         sop_clr,       // start of a Sign operation: empty stream state
    // random stream
    input  wire         rnd_valid,
    output wire         rnd_ready,
    input  wire [127:0] rnd_data,
    // auxiliary pool port
    output reg          ax_req,
    output reg          ax_we,
    output reg  [5:0]   ax_bank,
    output reg  [7:0]   ax_adr,
    output reg  [255:0] ax_wd,
    input  wire         ax_gnt,
    input  wire [255:0] ax_rd,
    // results
    output reg  [575:0] salt,
    output reg          d1,
    output reg          d2
);
`include "yy_ucode.svh"
`include "yy_stab.svh"
  `define FLD(op, f) ins[F_``op``_``f``_L +: F_``op``_``f``_W]
  localparam [30:0] Q1 = 31'd2147352577;
  wire set2048 = (set == 2'd2);
  wire [30:0] q2    = set2048 ? 31'd2147389441 : 31'd2147473409;
  wire [30:0] q1inv = set2048 ? 31'd715854732  : 31'd2111093327;
  wire [61:0] mhalf = set2048 ? 62'd2305601124976969728 : 62'd2305691279427562496;
  wire [62:0] mfull = set2048 ? 63'd4611202249953939457 : 63'd4611382558855124993;
  wire [3:0]  logd  = (set == 2'd0) ? 4'd9 : (set == 2'd1) ? 4'd10 : 4'd11;
  wire [11:0] dsize = 12'd1 << logd;
  wire [8:0]  nword = 9'd1 << (logd - 4'd3);

  // pool address of word w of slot s: {bank[5:0], adr[7:0]}
  function automatic [13:0] waddr(input [5:0] s, input [7:0] w);
    begin waddr = {s[5:1], (^w) ^ s[0], s[0], w[7:1]}; end
  endfunction

  // ------------------------------------------------------------------ op state
  localparam [2:0] O_IDLE = 3'd0, O_SALT = 3'd1, O_SAMP = 3'd2, O_D1 = 3'd3, O_DOT = 3'd4, O_D2 = 3'd5;
  reg  [2:0]  op;
  reg         tz, tsmall, two_poly, m_z1, e2_en;      // sampler variant
  reg  [5:0]  sl [0:8];                               // operand slots (see the start decode)
  wire        samp_done, salt_done, sc_done, dot_done;
  assign busy = (op != O_IDLE);
  wire [4:0] opc = ins[63:59];
  wire start_samp = start & ((opc == OP_SAMPZ) | (opc == OP_SAMPL) | (opc == OP_SAMPS));
  integer si;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      op <= O_IDLE; tz <= 1'b0; tsmall <= 1'b0; two_poly <= 1'b0; m_z1 <= 1'b0; e2_en <= 1'b0;
      for (si = 0; si < 9; si = si + 1) sl[si] <= 6'd0;
    end else begin
      if (start) begin
        case (opc)
          OP_SALT: op <= O_SALT;
          OP_SAMPZ: begin
            op <= O_SAMP; tz <= 1'b1; tsmall <= 1'b0; two_poly <= 1'b1; e2_en <= 1'b1;
            sl[5] <= `FLD(SAMPZ, X0E1); sl[6] <= `FLD(SAMPZ, X0E2); sl[7] <= `FLD(SAMPZ, X1E1); sl[8] <= `FLD(SAMPZ, X1E2);
          end
          OP_SAMPL: begin
            op <= O_SAMP; tz <= 1'b0; tsmall <= 1'b0; two_poly <= 1'b1; e2_en <= 1'b1;
            sl[0] <= `FLD(SAMPL, P0R1); sl[1] <= `FLD(SAMPL, P0R2); sl[2] <= `FLD(SAMPL, P1R1); sl[3] <= `FLD(SAMPL, P1R2);
            sl[4] <= `FLD(SAMPL, C);
            sl[5] <= `FLD(SAMPL, C0E1); sl[6] <= `FLD(SAMPL, C0E2); sl[7] <= `FLD(SAMPL, C1E1); sl[8] <= `FLD(SAMPL, C1E2);
          end
          OP_SAMPS: begin
            op <= O_SAMP; tz <= 1'b0; tsmall <= 1'b1; two_poly <= 1'b0; m_z1 <= `FLD(SAMPS, MODE); e2_en <= `FLD(SAMPS, E2_EN);
            sl[0] <= `FLD(SAMPS, R1); sl[1] <= `FLD(SAMPS, R2); sl[2] <= `FLD(SAMPS, R3);
            sl[5] <= `FLD(SAMPS, E1); sl[6] <= `FLD(SAMPS, E2);
          end
          OP_D1: op <= O_D1;
          default: begin   // OP_DOTD2
            op <= O_DOT;
            sl[0] <= `FLD(DOTD2, E0LO); sl[1] <= `FLD(DOTD2, E0HI); sl[2] <= `FLD(DOTD2, A0LO); sl[3] <= `FLD(DOTD2, A0HI);
            sl[4] <= `FLD(DOTD2, E1LO); sl[5] <= `FLD(DOTD2, E1HI); sl[6] <= `FLD(DOTD2, A1LO); sl[7] <= `FLD(DOTD2, A1HI);
          end
        endcase
      end else begin
        case (op)
          O_SALT: if (salt_done) op <= O_IDLE;
          O_SAMP: if (samp_done) op <= O_IDLE;
          O_D1:   if (sc_done) op <= O_IDLE;
          O_DOT:  if (dot_done) op <= O_D2;
          O_D2:   if (sc_done) op <= O_IDLE;
          default: ;
        endcase
      end
    end
  end
  wire centered = ~tz;
  wire [12:0] ntot = two_poly ? {dsize, 1'b0} : {1'b0, dsize};

  // ------------------------------------------------------------------ random stream ring buffer
  reg  [1023:0] rb;                    // 128 bytes, byte k in bits [8k +: 8]
  reg  [6:0]   rp;                     // read pointer (byte)
  reg  [2:0]   wbeat;                  // next beat slot
  reg  [7:0]   cnt;                    // valid bytes
  reg  [9:0]   sptr;                   // offset of the head byte inside its 1024-byte block
  reg  [4:0]   take;                   // bytes consumed this cycle
  assign rnd_ready = busy & (cnt <= 8'd112);
  wire rnd_fire = rnd_valid & rnd_ready;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin rp <= 7'd0; wbeat <= 3'd0; cnt <= 8'd0; sptr <= 10'd0; end
    else if (sop_clr) begin rp <= 7'd0; wbeat <= 3'd0; cnt <= 8'd0; sptr <= 10'd0; end
    else begin
      rp <= rp + {2'd0, take};
      sptr <= sptr + {5'd0, take};
      cnt <= cnt - {3'd0, take} + (rnd_fire ? 8'd16 : 8'd0);
      if (rnd_fire) wbeat <= wbeat + 3'd1;
    end
  end
  always @(posedge clk) if (rnd_fire) rb[{wbeat, 7'd0} +: 128] <= rnd_data;

  // window of 28 bytes at rp + off
  wire [4:0]  o1;
  wire [6:0]  ra = rp + {2'd0, o1};
  wire [2047:0] rb2 = {rb, rb};
  wire [223:0] win = rb2[{ra, 3'd0} +: 224];
  `define WB(k) win[8*(k) +: 8]

  // ------------------------------------------------------------------ contexts of the centered samplers
  // entry: {s[21:0], r[42:0], c0[33:0] and c1[33:0] of bit 1, c0 and c1 of bit 0}
  localparam integer CW = 65 + 2 * 68;
  reg  [CW-1:0] cx [0:7];
  reg  [2:0]    cx_rd;
  reg  [3:0]    cx_cnt;
  wire          cx_push;
  wire [CW-1:0] cx_din;
  wire          cx_pop;
  wire [CW-1:0] cx0 = cx[cx_rd], cx1 = cx[cx_rd + 3'd1];
  reg  [2:0]    cx_wr;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin cx_rd <= 3'd0; cx_wr <= 3'd0; cx_cnt <= 4'd0; end
    else if (start_samp) begin cx_rd <= 3'd0; cx_wr <= 3'd0; cx_cnt <= 4'd0; end
    else begin
      if (cx_push) cx_wr <= cx_wr + 3'd1;
      if (cx_pop) cx_rd <= cx_rd + 3'd1;
      cx_cnt <= cx_cnt + {3'd0, cx_push} - {3'd0, cx_pop};
    end
  end
  always @(posedge clk) if (cx_push) cx[cx_wr] <= cx_din;

  // ------------------------------------------------------------------ trial pipeline
  reg  [12:0] iss_coef, c_commit;
  reg  [2:0]  iss_i;
  reg         iss_e;
  reg  [7:0]  iss_ent;
  // stage registers
  reg         t2_v, t3_v;
  reg  [5:0]  t2_z0, t3_z0;
  reg         t2_bit, t3_bit;
  reg  [7:0]  t2_b0, t2_b1, t3_b0, t3_b1, t2_ent, t3_ent;
  reg  [2:0]  t2_i, t3_i;
  reg  [12:0] t2_coef, t3_coef;
  reg  [3:0]  t2_pred, t3_pred;
  reg  [7:0]  t3_s;
  reg  [24:0] t3_tab;
  reg  [15:0] t3_d, t3_thr;
  reg  [13:0] t3_fl;
  reg  [3:0]  x_extra;                // bytes still to consume after a flush (second byte, exact path)
  reg         sl_busy;                // exact path running for the trial held in T3
  wire        sl_done, sl_acc;
  wire [3:0]  sl_nb;
  wire        wr_ready;

  // offset of the next trial: the bytes of the trials in flight (the trial on the exact path has
  // already been consumed)
  assign o1 = ((t3_v & ~sl_busy) ? {1'b0, t3_pred} : 5'd0) + (t2_v ? {1'b0, t2_pred} : 5'd0);
  wire        pipe_empty = ~t2_v & ~t3_v;
  // T1: issue
  wire        e1s = iss_e;
  wire [7:0]  ent1 = e1s ? `WB(0) : iss_ent;
  wire        bit1 = ent1[iss_i];
  wire [95:0] v96 = e1s ? win[8 +: 96] : win[0 +: 96];
  wire [7:0]  b0_1 = e1s ? `WB(13) : `WB(12);
  wire [7:0]  b1_1 = e1s ? `WB(14) : `WB(13);
  wire        has_ber = tz ? bit1 : 1'b1;
  wire [3:0]  pred1 = 4'd12 + {3'd0, e1s} + {3'd0, has_ber};
  wire [9:0]  p64 = sptr + {5'd0, o1} + {9'd0, e1s};
  wire        skip_need = (p64 >= 10'd1015);
  wire [7:0]  need1 = {3'd0, o1} + 8'd14 + {7'd0, e1s};
  reg  [5:0]  z0_1;
  integer ci;
  always @* begin
    z0_1 = 6'd0;
    for (ci = 0; ci < 47; ci = ci + 1)
      z0_1 = z0_1 + {5'd0, (v96 < st_cdt(set, tsmall, ci[5:0]))};
  end
  wire samp_run = (op == O_SAMP);
  wire iss_more = (iss_coef != ntot);
  wire squash;                         // younger trials are flushed this cycle
  wire t3_fire;
  // T2 -> T3
  wire [CW-1:0] cxs = (t2_coef == c_commit) ? cx0 : cx1;
  wire          cx_ok = tz | (cx_cnt > {3'd0, (t2_coef != c_commit)});
  wire [67:0]   cb = t2_bit ? cxs[135:68] : cxs[67:0];            // {c0, c1} of the bit
  wire [33:0]   y_c0 = cb[67:34];
  wire [33:0]   y_c1 = cb[33:0];
  wire [35:0]   y_m3 = {2'd0, y_c1} + {1'b0, y_c1, 1'b0};
  wire [36:0]   y_m5 = {3'd0, y_c1} + {1'b0, y_c1, 2'd0};
  wire [36:0]   y_m7 = {y_c1, 3'd0} - {3'd0, y_c1};
  reg  [39:0]   y_lo, y_hi;
  always @* begin
    case (t2_z0[2:0])
      3'd0: y_lo = 40'd0;
      3'd1: y_lo = {6'd0, y_c1};
      3'd2: y_lo = {5'd0, y_c1, 1'b0};
      3'd3: y_lo = {4'd0, y_m3};
      3'd4: y_lo = {4'd0, y_c1, 2'd0};
      3'd5: y_lo = {3'd0, y_m5};
      3'd6: y_lo = {3'd0, y_m3, 1'b0};
      default: y_lo = {3'd0, y_m7};
    endcase
    case (t2_z0[5:3])
      3'd0: y_hi = 40'd0;
      3'd1: y_hi = {3'd0, y_c1, 3'd0};
      3'd2: y_hi = {2'd0, y_c1, 4'd0};
      3'd3: y_hi = {1'b0, y_m3, 3'd0};
      3'd4: y_hi = {1'b0, y_c1, 5'd0};
      default: y_hi = {y_m5, 3'd0};
    endcase
  end
  wire [39:0] yv = {6'd0, y_c0} + y_lo + y_hi;
  wire [40:0] ex2 = st_exp2(yv[31:24]);
  wire [63:0] lzb2 = st_lzb(set, t2_z0);
  wire t2_adv = t2_v & cx_ok & (~t3_v | t3_fire) & ~squash;
  wire t1_iss = samp_run & iss_more & ~squash & (x_extra == 4'd0) & ~sl_busy & (need1 <= cnt) & ~skip_need &
                (~t2_v | t2_adv);
  // alignment step before a 64-bit read near the end of a block: consume the entropy byte and the tail
  wire [4:0] align_n = {4'd0, e1s} + (5'd16 - {1'b0, p64[3:0]});         // e + (1024 - p64), 1..10
  wire t1_align = samp_run & iss_more & pipe_empty & (x_extra == 4'd0) & ~sl_busy & skip_need & ({3'd0, align_n} <= cnt);

  // T3: decision
  wire [29:0] dfl = t3_d * t3_fl;
  wire [24:0] wm = t3_tab - {9'd0, dfl[29:14]};
  wire [25:0] wlo = {1'b0, wm} - 26'd64;
  wire [25:0] whi = {1'b0, wm} + 26'd64;
  // two leading threshold bytes of the bounds at bit position 8 + s of the mantissa (s < 16)
  wire [25:0] lo_f = wlo >> (5'd8 + {1'b0, t3_s[3:0]});
  wire [25:0] hi_f = whi >> (5'd8 + {1'b0, t3_s[3:0]});
  wire [15:0] lo16 = lo_f[15:0];
  wire [15:0] hi16c = (|hi_f[25:16]) ? 16'hFFFF : hi_f[15:0];
  reg  r_acc, r_rej, r_two, r_slow;
  always @* begin
    r_acc = 1'b0; r_rej = 1'b0; r_two = 1'b0; r_slow = 1'b0;
    if (tz) begin
      if (!t3_bit) r_acc = 1'b1;
      else if (t3_b0 < t3_thr[15:8]) r_acc = 1'b1;
      else if (t3_b0 > t3_thr[15:8]) r_rej = 1'b1;
      else begin
        r_two = 1'b1;
        if (t3_b1 < t3_thr[7:0]) r_acc = 1'b1;
        else if (t3_b1 > t3_thr[7:0]) r_rej = 1'b1;
        else begin r_two = 1'b0; r_slow = 1'b1; end
      end
    end else if (|t3_s[7:4]) begin
      if (t3_b0 != 8'd0) r_rej = 1'b1; else r_slow = 1'b1;
    end else if (lo16[15:8] != hi16c[15:8]) r_slow = 1'b1;
    else if (t3_b0 != lo16[15:8]) begin
      if (t3_b0 < lo16[15:8]) r_acc = 1'b1; else r_rej = 1'b1;
    end else begin
      r_two = 1'b1;
      if (t3_b1 < lo16[7:0]) r_acc = 1'b1;
      else if (t3_b1 > hi16c[7:0]) r_rej = 1'b1;
      else begin r_two = 1'b0; r_slow = 1'b1; end
    end
  end
  // the trial in T3 leaves when decided (an accepted value needs the writer) or enters the exact path
  assign t3_fire = t3_v & ~sl_busy & (r_slow | r_rej | (r_acc & wr_ready));
  wire t3_slow_go = t3_fire & r_slow;
  // exact-path completion: the trial is still held in the T3 registers
  wire sl_fin = sl_busy & sl_done & (~sl_acc | wr_ready);
  assign squash = (t3_fire & (r_rej | r_two | r_slow)) | sl_fin;
  wire acc_now = (t3_fire & r_acc) | (sl_fin & sl_acc);
  wire rej_now = (t3_fire & r_rej) | (sl_fin & ~sl_acc);
  // value of an accepted coefficient
  wire signed [21:0] ctx_s = cx0[CW-1 -: 22];
  wire signed [23:0] zval = t3_bit ? {18'd0, t3_z0} + 24'sd1 : -{18'd0, t3_z0};
  wire signed [23:0] w_val = tz ? zval : ({{2{ctx_s[21]}}, ctx_s} + zval);
  assign cx_pop = acc_now & centered;

  wire [4:0] sc_take;
  wire       salt_go;
  wire [4:0] salt_chunk;
  wire x_take = (op == O_SAMP) & ~t3_fire & (x_extra != 4'd0) & pipe_empty & ~sl_busy & ({4'd0, x_extra} <= cnt);
  always @* begin
    take = 5'd0;
    if (op == O_SAMP) begin
      if (t3_fire) take = {1'b0, t3_pred};
      else if (x_take) take = {1'b0, x_extra};
      else if (t1_align) take = align_n;
    end else if (op == O_SALT) take = salt_go ? salt_chunk : 5'd0;
    else take = sc_take;
  end

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      iss_coef <= 13'd0; c_commit <= 13'd0; iss_i <= 3'd0; iss_e <= 1'b1; iss_ent <= 8'd0;
      t2_v <= 1'b0; t3_v <= 1'b0; x_extra <= 4'd0; sl_busy <= 1'b0;
    end else if (start_samp) begin
      iss_coef <= 13'd0; c_commit <= 13'd0; iss_i <= 3'd0; iss_e <= 1'b1;
      t2_v <= 1'b0; t3_v <= 1'b0; x_extra <= 4'd0; sl_busy <= 1'b0;
    end else begin
      // T3
      if (t3_fire & ~r_slow) t3_v <= 1'b0;
      if (sl_fin) begin t3_v <= 1'b0; sl_busy <= 1'b0; end
      if (t3_slow_go) sl_busy <= 1'b1;
      if (t2_adv) t3_v <= 1'b1;
      // T2
      if (t2_adv | squash) t2_v <= 1'b0;
      if (t1_iss) t2_v <= 1'b1;
      // extra bytes after a flush
      if (t3_fire & r_two) x_extra <= 4'd1;
      else if (sl_fin) x_extra <= sl_nb - 4'd1;
      else if (x_take) x_extra <= 4'd0;
      // commit / issue state
      if (acc_now) c_commit <= c_commit + 13'd1;
      if (squash) begin
        if (acc_now) begin iss_coef <= t3_coef + 13'd1; iss_i <= 3'd0; iss_e <= 1'b1; end
        else begin
          iss_coef <= t3_coef; iss_i <= t3_i + 3'd1; iss_e <= (t3_i == 3'd7); iss_ent <= t3_ent;
        end
      end else if (t1_iss) begin
        iss_coef <= iss_coef + 13'd1; iss_i <= 3'd0; iss_e <= 1'b1;
      end else if (t1_align) begin
        iss_e <= 1'b0; iss_ent <= ent1;
      end
    end
  end
  always @(posedge clk) begin
    if (t1_iss) begin
      t2_z0 <= z0_1; t2_bit <= bit1; t2_b0 <= b0_1; t2_b1 <= b1_1; t2_ent <= ent1; t2_i <= iss_i;
      t2_coef <= iss_coef; t2_pred <= pred1;
    end
    if (t2_adv) begin
      t3_z0 <= t2_z0; t3_bit <= t2_bit; t3_b0 <= t2_b0; t3_b1 <= t2_b1; t3_ent <= t2_ent; t3_i <= t2_i;
      t3_coef <= t2_coef; t3_pred <= t2_pred;
      t3_s <= yv[39:32]; t3_fl <= yv[23:10]; t3_tab <= ex2[40:16]; t3_d <= ex2[15:0]; t3_thr <= lzb2[63:48];
    end
  end

  // ------------------------------------------------------------------ writer
  // coefficient index: two polynomials interleaved (poly = bit 0) or one
  wire        w_push = acc_now;
  wire        w_poly = two_poly & t3_coef[0];
  wire [10:0] w_pos = two_poly ? t3_coef[11:1] : t3_coef[10:0];
  reg  [255:0] cw_q;                    // challenge word of the current output word (SAMPL)
  reg          cw_v;
  reg  [7:0]   cw_idx;
  wire         use_c = centered & two_poly;            // SAMPL
  wire [12:0]  c_el = cw_q[{w_pos[2:0], 5'd0} +: 13];
  wire signed [23:0] w_tr = !use_c ? w_val : (w_poly ? ($signed({9'd0, c_el, 2'd0}) - w_val) : -w_val);
  wire [30:0] w_enc1 = w_tr[23] ? (Q1 + {{7{1'b1}}, w_tr}) : {7'd0, w_tr};
  wire [30:0] w_enc2 = w_tr[23] ? (q2 + {{7{1'b1}}, w_tr}) : {7'd0, w_tr};
  reg  [255:0] as1 [0:1], as2 [0:1];    // assembly words per polynomial
  reg  [255:0] pw_d [0:3];              // pending words: index {poly, lane}
  reg  [7:0]   pw_w [0:3];
  reg  [3:0]   pw_v;
  wire         w_last = (w_pos[2:0] == 3'd7);
  wire         pw_busy_p = pw_v[{w_poly, 1'b0}] | pw_v[{w_poly, 1'b1}];
  assign wr_ready = ~(w_last & pw_busy_p) & (~(use_c & w_poly) | (cw_v & (cw_idx == w_pos[10:3])));
  wire [255:0] as1_n = as1[w_poly] | ({224'd0, 1'b0, w_enc1} << {w_pos[2:0], 5'd0});
  wire [255:0] as2_n = as2[w_poly] | ({224'd0, 1'b0, w_enc2} << {w_pos[2:0], 5'd0});
  // pending write selection
  wire [1:0] pw_sel = pw_v[0] ? 2'd0 : pw_v[1] ? 2'd1 : pw_v[2] ? 2'd2 : 2'd3;
  wire       pw_any = |pw_v;
  wire       pw_gnt;
  integer wi;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) pw_v <= 4'd0;
    else if (start_samp) pw_v <= 4'd0;
    else begin
      if (pw_gnt) pw_v[pw_sel] <= 1'b0;
      if (w_push & w_last) begin
        pw_v[{w_poly, 1'b0}] <= 1'b1;
        if (e2_en) pw_v[{w_poly, 1'b1}] <= 1'b1;
      end
    end
  end
  always @(posedge clk) begin
    if (start_samp) begin as1[0] <= 256'd0; as1[1] <= 256'd0; as2[0] <= 256'd0; as2[1] <= 256'd0; end
    else if (w_push) begin
      as1[w_poly] <= w_last ? 256'd0 : as1_n;
      as2[w_poly] <= w_last ? 256'd0 : as2_n;
      if (w_last) begin
        pw_d[{w_poly, 1'b0}] <= as1_n; pw_w[{w_poly, 1'b0}] <= w_pos[10:3];
        pw_d[{w_poly, 1'b1}] <= as2_n; pw_w[{w_poly, 1'b1}] <= w_pos[10:3];
      end
    end
  end
  wire [5:0] pw_slot = sl[4'd5 + {2'd0, pw_sel}];
  // challenge word fetch (SAMPL): word 0 at the start, the next word after the last element of a word
  reg  [7:0] cf_idx;
  reg        cf_req, cf_wait;
  wire       cf_gnt;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin cf_req <= 1'b0; cf_wait <= 1'b0; cw_v <= 1'b0; cf_idx <= 8'd0; cw_idx <= 8'd0; end
    else if (start_samp) begin cf_req <= (opc == OP_SAMPL); cf_wait <= 1'b0; cw_v <= 1'b0; cf_idx <= 8'd0; cw_idx <= 8'd0; end
    else begin
      if (cf_gnt) begin cf_req <= 1'b0; cf_wait <= 1'b1; end
      if (cf_wait) begin cf_wait <= 1'b0; cw_v <= 1'b1; cw_idx <= cf_idx; end
      if (w_push & use_c & w_poly & w_last & ({1'b0, w_pos[10:3]} + 9'd1 != nword)) begin
        cw_v <= 1'b0; cf_req <= 1'b1; cf_idx <= w_pos[10:3] + 8'd1;
      end
    end
  end
  always @(posedge clk) if (cf_wait) cw_q <= ax_rd;

  // ------------------------------------------------------------------ front end: residue fetch
  // fetch words fj of the input slots into fb (current) through nb (next)
  wire [1:0] f_nsl = two_poly ? 2'd3 : (m_z1 ? 2'd2 : 2'd0);            // index of the last slot to read
  reg  [255:0] fbuf [0:3], nbuf [0:3];
  reg          fb_v, nb_v;
  reg  [8:0]   f_word;                 // next word index to fetch
  reg  [1:0]   f_k;                    // slot being fetched
  reg          f_req, f_wait;
  reg  [1:0]   f_kq;
  wire         f_gnt;
  wire         fe_on = samp_run & centered;
  wire         fb_take;                // the current buffer has been emitted completely
  integer fi;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin fb_v <= 1'b0; nb_v <= 1'b0; f_word <= 9'd0; f_k <= 2'd0; f_req <= 1'b0; f_wait <= 1'b0; f_kq <= 2'd0; end
    else if (start_samp) begin
      fb_v <= 1'b0; nb_v <= 1'b0; f_word <= 9'd0; f_k <= 2'd0; f_wait <= 1'b0;
      f_req <= (opc != OP_SAMPZ);
    end else begin
      if (f_gnt) begin f_req <= 1'b0; f_wait <= 1'b1; f_kq <= f_k; end
      if (f_wait) begin
        f_wait <= 1'b0;
        if (f_kq == f_nsl) begin nb_v <= 1'b1; f_k <= 2'd0; f_word <= f_word + 9'd1; end
        else begin f_k <= f_kq + 2'd1; f_req <= 1'b1; end
      end
      // move next -> current when the current buffer is free
      if (nb_v & (~fb_v | fb_take)) begin
        fb_v <= 1'b1; nb_v <= 1'b0;
        if (fe_on & (f_word != nword)) f_req <= 1'b1;
      end else if (fb_take) fb_v <= 1'b0;
    end
  end
  always @(posedge clk) begin
    if (f_wait) nbuf[f_kq] <= ax_rd;
    if (nb_v & (~fb_v | fb_take)) for (fi = 0; fi < 4; fi = fi + 1) fbuf[fi] <= nbuf[fi];
  end
  wire [5:0] f_slot = sl[{2'd0, f_k}];

  // emission of coefficients into the reconstruction pipeline (credits bound the work in flight)
  reg  [2:0] e_k;
  reg        e_p;
  reg  [3:0] cr1;                      // emitted, not yet taken from the number queue (eight entries)
  reg  [3:0] cr2;                      // taken from the number queue, not yet popped from the context FIFO
  wire       th_rdy;
  wire       nq_pop;
  wire       emit = fe_on & fb_v & (cr1 < 4'd8);
  assign fb_take = emit & (e_k == 3'd7) & (~two_poly | e_p);
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin e_k <= 3'd0; e_p <= 1'b0; cr1 <= 4'd0; cr2 <= 4'd0; end
    else if (start_samp) begin e_k <= 3'd0; e_p <= 1'b0; cr1 <= 4'd0; cr2 <= 4'd0; end
    else begin
      if (emit) begin
        if (two_poly) begin e_p <= ~e_p; if (e_p) e_k <= e_k + 3'd1; end
        else e_k <= e_k + 3'd1;
      end
      cr1 <= cr1 + {3'd0, emit} - {3'd0, nq_pop};
      cr2 <= cr2 + {3'd0, nq_pop} - {3'd0, cx_pop};
    end
  end
  wire [30:0] e_r1 = (two_poly & e_p) ? fbuf[2][{e_k, 5'd0} +: 31] : fbuf[0][{e_k, 5'd0} +: 31];
  wire [30:0] e_r2 = (two_poly & e_p) ? fbuf[3][{e_k, 5'd0} +: 31] : fbuf[1][{e_k, 5'd0} +: 31];
  wire [30:0] e_r3 = fbuf[2][{e_k, 5'd0} +: 31];
  // reconstruction: stage 1 residues, stages 2..4 multiplier, stage 5 number
  reg  [5:1]  n_v;
  reg  [30:0] n_r1 [1:4], n_r3 [1:4];
  reg  [30:0] n_r2;
  integer ni;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) n_v <= 5'd0;
    else if (start_samp) n_v <= 5'd0;
    else n_v <= {n_v[4:1], emit};
  end
  always @(posedge clk) begin
    n_r1[1] <= e_r1; n_r2 <= e_r2; n_r3[1] <= e_r3;
    for (ni = 2; ni <= 4; ni = ni + 1) begin n_r1[ni] <= n_r1[ni-1]; n_r3[ni] <= n_r3[ni-1]; end
  end
  wire [31:0] n_ds = {1'b0, n_r2} - {1'b0, n_r1[1]};
  wire [30:0] n_diff = n_ds[31] ? (n_ds[30:0] + q2) : n_ds[30:0];
  wire [30:0] n_t;
  yy_modmul #(.LANE(1)) u_crt (.clk(clk), .set2048(set2048), .a(n_diff), .b(q1inv), .p(n_t));
  wire [61:0] n_q1t = {n_t, 31'd0} - {14'd0, n_t, 17'd0} + {31'd0, n_t};
  wire [62:0] n_x = {1'b0, n_q1t} + {32'd0, n_r1[4]};
  wire        n_xneg = (n_x > {1'b0, mhalf});
  wire [62:0] n_xmag = n_xneg ? (mfull - n_x) : n_x;
  wire [63:0] n_crt = n_xneg ? (~{1'b0, n_xmag} + 64'd1) : {1'b0, n_xmag};
  function automatic [63:0] cen1(input [30:0] x);
    begin cen1 = (x > 31'd1073676288) ? (~{33'd0, Q1 - x} + 64'd1) : {33'd0, x}; end
  endfunction
  wire [63:0] n_c1 = cen1(n_r1[4]);
  wire [63:0] n_c3 = cen1(n_r3[4]);
  reg  [63:0] n_num, n_add;
  always @(posedge clk) begin
    // SAMPL: p (2^22 scale); SAMPS z2: bottom * 2^11; SAMPS z1: hat0 numerator, addend u*z2 << 32
    n_num <= (two_poly | m_z1) ? n_crt : {n_c1[52:0], 11'd0};
    n_add <= m_z1 ? {n_c3[31:0], 32'd0} : 64'd0;
  end
  // number queue in front of the fixed-point chain (SAMPS) or the context builder (SAMPL)
  reg  [127:0] nq [0:7];
  reg  [2:0]   nq_rd, nq_wr;
  reg  [3:0]   nq_cnt;
  wire         nq_push = n_v[5];
  wire         cr2_ok = (cr2 < 4'd6);
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin nq_rd <= 3'd0; nq_wr <= 3'd0; nq_cnt <= 4'd0; end
    else if (start_samp) begin nq_rd <= 3'd0; nq_wr <= 3'd0; nq_cnt <= 4'd0; end
    else begin
      if (nq_push) nq_wr <= nq_wr + 3'd1;
      if (nq_pop) nq_rd <= nq_rd + 3'd1;
      nq_cnt <= nq_cnt + {3'd0, nq_push} - {3'd0, nq_pop};
    end
  end
  always @(posedge clk) if (nq_push) nq[nq_wr] <= {n_add, n_num};

  // ------------------------------------------------------------------ fixed-point chain and shared multipliers
  wire        th_cvld, th_idle;
  wire [63:0] th_center, th_acc;
  wire        m0_hold;                 // the exact path wants multiplier 0
  wire        x0_vld, x0_sgn, x1_vld;
  wire [63:0] x0_a, x0_b, x0_p, x1_a, x1_b, x1_p;
  wire [1:0]  x0_sh;
  wire [127:0] x0_pr, x1_pr;
  wire        x0_neg, x1_neg;
  wire nq_av = (nq_cnt != 4'd0) & cr2_ok;
  assign nq_pop = nq_av & (tsmall ? th_rdy : 1'b1);
  yy_stheta u_theta (.clk(clk), .rst_n(rst_n), .set(set), .clr(start_samp),
    .in_vld(nq_av & tsmall), .in_rdy(th_rdy), .hold(m0_hold), .in_num(nq[nq_rd][63:0]), .in_add(nq[nq_rd][127:64]),
    .c_vld(th_cvld), .c_center(th_center), .idle(th_idle), .acc(th_acc),
    .x0_vld(x0_vld), .x0_a(x0_a), .x0_b(x0_b), .x0_sgn(x0_sgn), .x0_sh(x0_sh), .x0_p(x0_p),
    .x1_vld(x1_vld), .x1_a(x1_a), .x1_b(x1_b), .x1_sgn(1'b1), .x1_p(x1_p),
    .x0_pr(x0_pr), .x0_neg(x0_neg), .x1_pr(x1_pr), .x1_neg(x1_neg));
  reg [63:0] acc_a, acc_b;             // delta' (z2) and delta'' (z1)

  // ------------------------------------------------------------------ context builder
  // stage 1: snapped center -> s, r; stage 2: c1 of both bits; stage 3: c0 and the multiples
  wire        cb_in_v = tsmall ? th_cvld : nq_pop;
  wire [63:0] cb_center = tsmall ? th_center : {nq[nq_rd][42:0], 21'd0};
  wire [42:0] cb_f = cb_center[42:0];
  wire        cb_dn = (cb_f <= 43'd16399);
  wire        cb_up = (cb_f >= 43'h7FFFFFFC000);
  wire [20:0] cb_fl = cb_center[63:43];
  reg  [3:1]  cb_v;
  reg  [21:0] cb_s1, cb_s2, cb_s3;
  reg  [42:0] cb_r1, cb_r2, cb_r3;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) cb_v <= 3'd0;
    else if (start_samp) cb_v <= 3'd0;
    else cb_v <= {cb_v[2:1], cb_in_v};
  end
  wire [34:0] cb_g = tsmall ? ST_G_SMALL : ST_G_LARGE;
  wire [43:0] cb_t0 = {1'b0, cb_r1};
  wire [43:0] cb_t1 = 44'h80000000000 - {1'b0, cb_r1};
  wire [63:0] cb_p0 = cb_t0[43:15] * cb_g;
  wire [63:0] cb_p1 = cb_t1[43:15] * cb_g;
  reg  [33:0] cb_c1a, cb_c1b;          // c1 of bit 0 / bit 1
  reg  [28:0] cb_tta, cb_ttb;
  wire [62:0] cb_q0 = cb_tta * cb_c1a;
  wire [62:0] cb_q1 = cb_ttb * cb_c1b;
  reg  [33:0] cb_c0a, cb_c0b, cb_c1a3, cb_c1b3;
  always @(posedge clk) begin
    cb_s1 <= cb_up ? ({cb_fl[20], cb_fl} + 22'd1) : {cb_fl[20], cb_fl};
    cb_r1 <= (cb_dn | cb_up) ? 43'd0 : cb_f;
    cb_s2 <= cb_s1; cb_r2 <= cb_r1;
    cb_c1a <= cb_p0[63:30]; cb_c1b <= cb_p1[63:30]; cb_tta <= cb_t0[43:15]; cb_ttb <= cb_t1[43:15];
    cb_s3 <= cb_s2; cb_r3 <= cb_r2;
    cb_c0a <= cb_q0[62:29]; cb_c0b <= cb_q1[62:29]; cb_c1a3 <= cb_c1a; cb_c1b3 <= cb_c1b;
  end
  assign cx_push = cb_v[3];
  assign cx_din = {cb_s3, cb_r3, cb_c0b, cb_c1b3, cb_c0a, cb_c1a3};

  // ------------------------------------------------------------------ exact path, draws (yy_sscal)
  wire        sc_go_thr = t3_slow_go;
  wire        sc_go_d1 = start & (opc == OP_D1);
  wire        sc_go_d2;
  wire [63:0] dot_weight;
  wire        sc_flag;
  wire        sx_vld, sx_sgn;
  wire [63:0] sx_a, sx_b;
  wire [1:0]  sx_sh;
  yy_sscal u_scal (.clk(clk), .rst_n(rst_n), .set(set),
    .go_thr(sc_go_thr), .thr_zero(tz), .thr_small(tsmall), .thr_r(cx0[CW-23 -: 43]), .thr_z0(t3_z0), .thr_bit(t3_bit),
    .thr_b0(t3_b0), .thr_ack(sl_fin), .thr_done(sl_done), .thr_acc(sl_acc), .thr_nb(sl_nb),
    .go_d1(sc_go_d1), .acc_a(acc_a), .acc_b(acc_b), .go_d2(sc_go_d2), .weight(dot_weight),
    .draw_done(sc_done), .draw_flag(sc_flag),
    .m0_hold(m0_hold), .m_vld(sx_vld), .m_a(sx_a), .m_b(sx_b), .m_sgn(sx_sgn), .m_sh(sx_sh), .m_p(x0_p),
    .win(win[127:0]), .cnt(cnt[7] ? 7'd127 : cnt[6:0]), .sptr(sptr), .take(sc_take));
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin d1 <= 1'b0; d2 <= 1'b0; end
    else if (sc_done) begin
      if (op == O_D1) d1 <= sc_flag;
      if (op == O_D2) d2 <= sc_flag;
    end
  end

  // ------------------------------------------------------------------ SALT
  reg  [6:0] salt_n;
  wire [6:0] salt_left = ST_SALT - salt_n;
  assign salt_chunk = (salt_left > 7'd16) ? 5'd16 : salt_left[4:0];
  assign salt_go = (op == O_SALT) & (salt_left != 7'd0) & ({3'd0, salt_chunk} <= cnt);
  assign salt_done = (op == O_SALT) & (salt_left == 7'd0);
  integer sb;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) salt_n <= 7'd0;
    else if (start) salt_n <= 7'd0;
    else if (salt_go) salt_n <= salt_n + {2'd0, salt_chunk};
  end
  always @(posedge clk) begin
    if (salt_go)
      for (sb = 0; sb < 16; sb = sb + 1)
        if (sb[4:0] < salt_chunk) salt[{salt_n + sb[6:0], 3'd0} +: 8] <= win[8*sb +: 8];
  end

  // ------------------------------------------------------------------ dot product (DOTD2)
  // per word: fetch e.lo, e.hi, a.lo, a.hi (one read per cycle); eight coefficients, two products per cycle
  reg  [1:0]   dt_pair_k;              // slot within the pair being requested (0..3)
  reg          dt_p;                   // pair 0: (e0, act0), pair 1: (e1, act1)
  reg  [8:0]   dt_word;
  reg          dt_req, dt_fdone;
  reg          dt_dv;                  // read data of the previous grant is on ax_rd
  reg  [1:0]   dt_dk;
  reg  [255:0] dn [0:3], dc [0:3];     // next / current words
  reg          dn_v, dc_v;
  reg  [1:0]   dt_m;                   // multiply phase within the current word
  wire         dt_gnt;
  wire         dt_on = (op == O_DOT);
  wire         dc_last = dc_v & (dt_m == 2'd3);
  wire         dn_move = dn_v & (~dc_v | dc_last);
  reg  [3:0]   dt_pipe;                // products in flight
  reg  [127:0] dpos, dneg;
  reg          dt_all;                 // all words issued
  wire [5:0]   dt_slot = sl[{1'b0, dt_p, dt_pair_k}];
  integer di;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      dt_pair_k <= 2'd0; dt_p <= 1'b0; dt_word <= 9'd0; dt_req <= 1'b0; dt_fdone <= 1'b0; dt_dv <= 1'b0; dt_dk <= 2'd0;
      dn_v <= 1'b0; dc_v <= 1'b0; dt_m <= 2'd0; dt_pipe <= 4'd0; dt_all <= 1'b0;
    end else if (start & (opc == OP_DOTD2)) begin
      dt_pair_k <= 2'd0; dt_p <= 1'b0; dt_word <= 9'd0; dt_req <= 1'b1; dt_fdone <= 1'b0; dt_dv <= 1'b0;
      dn_v <= 1'b0; dc_v <= 1'b0; dt_m <= 2'd0; dt_pipe <= 4'd0; dt_all <= 1'b0;
    end else if (dt_on) begin
      // requests: the four words of a group back to back; the next group once the buffer is handed over
      dt_dv <= dt_gnt; dt_dk <= dt_pair_k;
      if (dt_gnt) begin
        if (dt_pair_k == 2'd3) begin
          dt_req <= 1'b0; dt_pair_k <= 2'd0;
          if (dt_word + 9'd1 == nword) begin
            dt_word <= 9'd0;
            if (dt_p) dt_fdone <= 1'b1; else dt_p <= 1'b1;
          end else dt_word <= dt_word + 9'd1;
        end else dt_pair_k <= dt_pair_k + 2'd1;
      end
      if (dt_dv & (dt_dk == 2'd3)) dn_v <= 1'b1;
      if (dn_move) begin
        dc_v <= 1'b1; dn_v <= 1'b0; dt_m <= 2'd0;
        if (!dt_fdone) dt_req <= 1'b1;
      end else if (dc_last) begin
        dc_v <= 1'b0;
        if (dt_fdone & ~dn_v & ~dt_req & ~dt_dv) dt_all <= 1'b1;
      end else if (dc_v) dt_m <= dt_m + 2'd1;
      if (!dc_v & dt_fdone & ~dn_v & ~dt_req & ~dt_dv & ~dt_gnt) dt_all <= 1'b1;
      dt_pipe <= {dt_pipe[2:0], dc_v};
    end
  end
  always @(posedge clk) begin
    if (dt_dv) dn[dt_dk] <= ax_rd;
    if (dn_move) for (di = 0; di < 4; di = di + 1) dc[di] <= dn[di];
  end
  wire [2:0] dk0 = {dt_m, 1'b0}, dk1 = {dt_m, 1'b1};
  wire [63:0] de0 = {dc[1][{dk0, 5'd0} +: 32], dc[0][{dk0, 5'd0} +: 32]};
  wire [63:0] da0 = {dc[3][{dk0, 5'd0} +: 32], dc[2][{dk0, 5'd0} +: 32]};
  wire [63:0] de1 = {dc[1][{dk1, 5'd0} +: 32], dc[0][{dk1, 5'd0} +: 32]};
  wire [63:0] da1 = {dc[3][{dk1, 5'd0} +: 32], dc[2][{dk1, 5'd0} +: 32]};
  // products appear two cycles after the operands
  wire dt_pv = dt_pipe[1];
  always @(posedge clk) begin
    if (start) begin dpos <= 128'd0; dneg <= 128'd0; end
    else if (dt_pv) begin
      dpos <= dpos + (x0_neg ? 128'd0 : x0_pr) + (x1_neg ? 128'd0 : x1_pr);
      dneg <= dneg + (x0_neg ? x0_pr : 128'd0) + (x1_neg ? x1_pr : 128'd0);
    end
  end
  wire [127:0] ddiff = dpos - dneg;
  wire [63:0]  dsh = ddiff[63:0] << (logd - 4'd1);
  assign dot_weight = (dpos <= dneg) ? 64'd0 : dsh;
  assign dot_done = dt_on & dt_all & (dt_pipe == 4'd0);
  assign sc_go_d2 = dot_done;
  // multiplier operands of the dot product (the exact path owns multiplier 0 otherwise)
  assign x1_vld = dt_on & dc_v;
  assign x1_a = de1;
  assign x1_b = da1;

  // ------------------------------------------------------------------ SAMPS/SAMPL/SAMPZ completion
  wire wr_idle = ~(|pw_v);
  reg  samp_fin;
  wire samp_all = samp_run & (c_commit == ntot) & pipe_empty & ~sl_busy & (x_extra == 4'd0) & wr_idle &
                  (~tsmall | (th_idle & (nq_cnt == 4'd0)));
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin samp_fin <= 1'b0; acc_a <= 64'd0; acc_b <= 64'd0; end
    else begin
      samp_fin <= samp_all & ~samp_fin;
      if (samp_all & tsmall) begin
        if (m_z1) acc_b <= th_acc; else acc_a <= th_acc;
      end
    end
  end
  assign samp_done = samp_fin;

  // ------------------------------------------------------------------ auxiliary port
  // priority: pending output words, challenge word, residue fetch; the dot product runs alone
  localparam [1:0] AX_NONE = 2'd0, AX_PW = 2'd1, AX_CF = 2'd2, AX_FE = 2'd3;
  reg [1:0] ax_who;
  reg [13:0] ax_a;
  always @* begin
    ax_who = AX_NONE; ax_req = 1'b0; ax_we = 1'b0; ax_a = 14'd0; ax_wd = 256'd0;
    if (dt_on) begin
      ax_req = dt_req; ax_a = waddr(dt_slot, dt_word[7:0]);
    end else if (samp_run) begin
      if (pw_any) begin
        ax_who = AX_PW; ax_req = 1'b1; ax_we = 1'b1; ax_a = waddr(pw_slot, pw_w[pw_sel]); ax_wd = pw_d[pw_sel];
      end else if (cf_req) begin
        ax_who = AX_CF; ax_req = 1'b1; ax_a = waddr(sl[4], cf_idx);
      end else if (f_req) begin
        ax_who = AX_FE; ax_req = 1'b1; ax_a = waddr(f_slot, f_word[7:0]);
      end
    end
    ax_bank = ax_a[13:8]; ax_adr = ax_a[7:0];
  end
  assign pw_gnt = ax_gnt & (ax_who == AX_PW);
  assign cf_gnt = ax_gnt & (ax_who == AX_CF);
  assign f_gnt  = ax_gnt & (ax_who == AX_FE);
  assign dt_gnt = ax_gnt & dt_on;

  // multiplier 0: dot product operands or the exact path
  assign x0_vld = dt_on ? dc_v : sx_vld;
  assign x0_a   = dt_on ? de0 : sx_a;
  assign x0_b   = dt_on ? da0 : sx_b;
  assign x0_sgn = dt_on ? 1'b1 : sx_sgn;
  assign x0_sh  = dt_on ? 2'd1 : sx_sh;
  `undef FLD
  `undef WB
endmodule
