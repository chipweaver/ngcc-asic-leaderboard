// fin_unit: one Sign try after its challenge (sign.c from the compress check to pack_sig inputs).
//  - compress check on the TAU positions of c (only they can differ), riding on the first c*s block
//  - c*s by sparse rotation (fin_cs), 128-coefficient blocks, polynomials in the order of
//    fin_pkg::f_pseq (z1/z2 interleaved), blocks N/128-1 .. 0; one lane (fin_lane, 1 coefficient
//    per cycle) produces HighBits(z1) symbols + LowBits words for z1 and h symbols for z2
//  - norms from  ||y + LN cs'||^2 = Y2 + 2LN P + LN^2 C2  and  ||y + 2LN cs'||^2 = Y2 + 4LN P + 4LN^2 C2
//    (P = sum y*cs', C2 = sum cs^2, exact mod 2^64); Y2 = ynorm input (scaler's sum y^2 of the try)
//    or, with YSQ_INT=1, accumulated internally
//  - reject1 / reject2 / reject3 exactly as sign.c (uint64 wrap, bit 63)
// Symbols and LowBits are produced speculatively; on compress reject nothing is produced.
module fin_unit
  import fin_pkg::*;
#(parameter bit YSQ_INT = 1'b0)
(
  input  logic          clk,
  input  logic          rst_n,
  input  logic          abort,
  // control
  input  logic          start,
  input  logic [1:0]    mode,
  input  logic [1:0]    b,          // first byte of the next try's stream, bits 0 and 1
  input  logic [63:0]   ynorm,      // sum y^2 of the try (uint64), sampled at start (unused if YSQ_INT)
  input  logic [1023:0] c_vec,      // challenge, stable while busy
  output logic          busy,
  output logic          done,       // pulse
  output logic          accept,     // valid from done until next start
  output logic [2:0]    reason,     // [0] compress reject, [1] reject1, [2] reject2&reject3&!(b&2)
  // Y pool read
  output logic          y_ce,
  output logic [2:0]    y_poly,
  output logic [7:0]    y_addr,
  input  logic [127:0]  y_rdata,
  // W pool read
  output logic          w_ce,
  output logic [0:0]    w_poly,
  output logic [7:0]    w_addr,
  input  logic [127:0]  w_rdata,
  // S buffer read
  output logic          s_ce,
  output logic [7:0]    s_addr,
  input  logic [63:0]   s_rdata,
  // LowBits words
  output logic          lb_valid,
  input  logic          lb_ready,
  output logic [9:0]    lb_addr,
  output logic [63:0]   lb_data,
  // symbols
  output logic          hb_valid,
  input  logic          hb_ready,
  output logic [9:0]    hb_val,
  output logic          h_valid,
  input  logic          h_ready,
  output logic [10:0]   h_val
);
  typedef enum logic [3:0] {
    S_IDLE, S_PICK1, S_PICK2, S_LOAD, S_ENUM, S_HOLD, S_END, S_F1, S_F2, S_F3, S_F4, S_F5, S_DONE
  } st_t;
  st_t st;

  logic [1:0]  md;
  logic [1:0]  bq;
  logic [63:0] yn;
  logic [1:0]  fc;         // serial-add step counter
  logic        clr;        // abort or internal end-of-try clear
  logic        init;       // start accepted

  logic m0, m2;
  assign m0 = (md == 2'd0);
  assign m2 = (md == 2'd2);

  // ---------------- block scheduler ----------------
  // blocks: polynomial f_pseq[sq_i], i = 0 .. K+L-1; bi = nb-1 .. 0
  logic [5:0] sq_left;
  logic [2:0] sq_i, sq_bi;
  logic       cur_v, nxt_v;
  logic [2:0] cur_p, cur_bi, nxt_p, nxt_bi;
  logic       pk_v;
  logic [2:0] pk_p, pk_bi;
  logic       do_pick;
  logic [2:0] nbm1;
  logic [17:0] pseq;
  assign nbm1  = m2 ? 3'd7 : 3'd3;
  assign pseq  = f_pseq(md);
  assign pk_v  = (sq_left != 6'd0);
  assign pk_p  = pseq[3*sq_i +: 3];
  assign pk_bi = sq_bi;

  // s ring state
  logic [2:0] s_poly;
  logic       s_val;
  // c*s engine control
  logic       ld_go, ld_busy, en_go, en_busy, xfer, pop;
  logic [2:0] ld_p;
  logic       k_v;
  logic [9:0] k_o;
  logic [8:0] cs;
  logic [7:0] cnt;
  logic       first_blk, first_done;
  logic       first_blk_en;    // enumeration of the first block in progress

  // compress check
  logic       cc_rd, cc_rd_d, cc_v, cc_res_v, cc_eq, cc_fail, cc_done, go;
  logic [1:0] cc_sel;
  logic [7:0] cc_iss, cc_got;
  logic [17:0] cc_w;

  // lane
  logic        ln_done;
  logic signed [55:0] pacc;
  logic [30:0] c2acc;
  logic [63:0] y2acc;
  logic        wl_req;
  logic [2:0]  wl_poly;
  logic [7:0]  wl_addr;

  assign init = start && (st == S_IDLE) && !abort;
  assign busy = (st != S_IDLE);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st <= S_IDLE; md <= '0; bq <= '0;
      sq_left <= '0; sq_i <= '0; sq_bi <= '0;
      cur_v <= 1'b0; cur_p <= '0; cur_bi <= '0;
      nxt_v <= 1'b0; nxt_p <= '0; nxt_bi <= '0;
      s_poly <= '0; s_val <= 1'b0; cnt <= '0;
      first_blk <= 1'b0; first_done <= 1'b0;
    end else if (abort) begin
      st <= S_IDLE; s_val <= 1'b0; cnt <= '0; first_blk <= 1'b0; first_done <= 1'b0;
      cur_v <= 1'b0; nxt_v <= 1'b0;
    end else begin
      // lane buffer occupancy
      if (xfer)     cnt <= 8'd128;
      else if (pop) cnt <= cnt - 8'd1;
      if (do_pick && pk_v) begin
        sq_left <= sq_left - 6'd1;
        if (sq_bi == 3'd0) begin sq_bi <= nbm1; sq_i <= sq_i + 3'd1; end
        else sq_bi <= sq_bi - 3'd1;
      end
      if (ld_go) begin s_poly <= ld_p; s_val <= 1'b1; end
      if (en_go) first_blk <= 1'b0;
      if (st == S_ENUM && !en_busy && first_blk_en) first_done <= 1'b1;
      case (st)
        S_IDLE: if (init) begin
          md <= mode; bq <= b;
          sq_left <= (mode == 2'd0) ? 6'd12 : (mode == 2'd1) ? 6'd20 : 6'd40;
          sq_i    <= '0;
          sq_bi   <= (mode == 2'd2) ? 3'd7 : 3'd3;
          s_val   <= 1'b0;
          cnt     <= '0;
          first_blk <= 1'b1; first_done <= 1'b0;
          st <= S_PICK1;
        end
        S_PICK1: begin
          cur_v <= pk_v; cur_p <= pk_p; cur_bi <= pk_bi;
          st <= S_PICK2;
        end
        S_PICK2: begin
          nxt_v <= pk_v; nxt_p <= pk_p; nxt_bi <= pk_bi;
          st <= S_LOAD;
        end
        S_LOAD: if (en_go) st <= S_ENUM;
        S_ENUM: if (!en_busy) st <= S_HOLD;
        S_HOLD: if (xfer) begin
          cur_v <= nxt_v; cur_p <= nxt_p; cur_bi <= nxt_bi;
          nxt_v <= pk_v; nxt_p <= pk_p; nxt_bi <= pk_bi;
          st <= nxt_v ? S_LOAD : S_END;
        end
        S_END: if (ln_done && go) st <= S_F1;
        S_F1: st <= S_F2;
        S_F2: if (fc == 2'd3) st <= S_F3;
        S_F3: st <= S_F4;
        S_F4: if (fc == 2'd3) st <= S_F5;
        S_F5: st <= S_DONE;
        S_DONE: st <= S_IDLE;
        default: st <= S_IDLE;
      endcase
      if (cc_done && cc_fail && st != S_IDLE && st != S_DONE) st <= S_DONE;
    end
  end

  assign do_pick = (st == S_PICK1) || (st == S_PICK2) || ((st == S_HOLD) && xfer);

  // load / enumerate / transfer decisions
  always_comb begin
    ld_go = 1'b0; ld_p = cur_p; en_go = 1'b0; xfer = 1'b0;
    case (st)
      S_LOAD: if (!ld_busy) begin
        if (s_val && s_poly == cur_p) en_go = 1'b1;
        else begin ld_go = 1'b1; ld_p = cur_p; end
      end
      S_HOLD: begin
        if (cnt == 8'd0) xfer = 1'b1;
        // preload the next block's polynomial while waiting
        else if (nxt_v && !ld_busy && !(s_val && s_poly == nxt_p)) begin
          ld_go = 1'b1; ld_p = nxt_p;
        end
      end
      default: ;
    endcase
  end

  // internal clear at the end of a try (and abort)
  assign clr = abort || (st == S_DONE);

  fin_cs u_cs (
    .clk, .rst_n, .clr(clr | init), .mode(md), .c_vec,
    .ld_go, .ld_p, .ld_busy, .s_ce, .s_addr, .s_rdata,
    .en_go, .en_bi(cur_bi), .en_busy, .k_v, .k_o,
    .xfer, .pop, .cs);

  // ---------------- compress check ----------------
  // first block: every enumerated position k reads w0[k]; the item goes through the lane's compressors
  assign cc_rd = k_v && first_blk_en;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      first_blk_en <= 1'b0; cc_rd_d <= 1'b0; cc_iss <= '0; cc_got <= '0; cc_fail <= 1'b0;
    end else if (clr || init) begin
      first_blk_en <= 1'b0; cc_rd_d <= 1'b0; cc_iss <= '0; cc_got <= '0; cc_fail <= 1'b0;
    end else begin
      if (en_go && first_blk) first_blk_en <= 1'b1;
      else if (st == S_ENUM && !en_busy) first_blk_en <= 1'b0;
      cc_rd_d <= cc_rd;
      if (cc_rd) cc_iss <= cc_iss + 8'd1;
      if (cc_res_v) begin
        cc_got <= cc_got + 8'd1;
        if (!cc_eq) cc_fail <= 1'b1;
      end
    end
  end
  always_ff @(posedge clk) begin
    cc_sel <= k_o[1:0];
  end
  assign cc_v    = cc_rd_d;
  assign cc_w    = w_rdata[32*cc_sel +: 18];
  assign cc_done = first_done && (cc_iss == cc_got);
  assign go      = cc_done && !cc_fail;

  // ---------------- lane ----------------
  fin_lane #(.YSQ_INT(YSQ_INT)) u_ln (
    .clk, .rst_n, .clr, .init, .mode(init ? mode : md), .neg(bq[0]), .go,
    .cs, .cs_avail(cnt != 8'd0), .cs_pop(pop),
    .y_req(y_ce), .y_poly, .y_addr, .y_rdata,
    .w_req(wl_req), .w_poly(wl_poly), .w_addr(wl_addr), .w_rdata,
    .c_vec, .cc_v, .cc_w, .cc_res_v, .cc_eq,
    .hb_valid, .hb_ready, .hb_val,
    .h_valid, .h_ready, .h_val,
    .lb_valid, .lb_ready, .lb_addr, .lb_data,
    .pacc, .c2acc, .y2acc, .done(ln_done));

  assign w_ce   = cc_rd || wl_req;
  assign w_poly = cc_rd ? 1'b0 : wl_poly[0];
  assign w_addr = cc_rd ? k_o[9:2] : wl_addr;

  // ---------------- decision ----------------
  // Serial 64-bit sums (16 bits per cycle, the operands rotate right by 16 each step):
  // F1: n1 = n2 = Y2, e1 = +-P<<15, e2 = +-P<<16 (P' = -P as ~(P<<k) + carry-in 1)
  // F2 (4 cycles): n += e          -> n1 = Y2 + 2LN P', n2 = Y2 + 4LN P'
  // F3: e1 = C2<<28, e2 = C2<<30
  // F4 (4 cycles): n += e          -> + LN^2 C2, + 4LN^2 C2
  // F5: reject tests (uint64 wrap, bit 63)
  // (the lane accumulators are stable after the lane is done)
  logic [63:0] y2, n1, n2, e1, e2, p15, p16;
  logic        cy1, cy2;
  logic        r1, r2, r3;
  logic [16:0] s1, s2;
  assign y2  = YSQ_INT ? y2acc : yn;
  assign p15 = 64'(pacc) << 15;
  assign p16 = 64'(pacc) << 16;
  assign s1  = {1'b0, n1[15:0]} + {1'b0, e1[15:0]} + {16'd0, cy1};
  assign s2  = {1'b0, n2[15:0]} + {1'b0, e2[15:0]} + {16'd0, cy2};
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)                              fc <= '0;
    else if (st == S_F2 || st == S_F4)       fc <= fc + 2'd1;
    else                                     fc <= '0;
  end
  always_ff @(posedge clk) begin
    if (st == S_IDLE && init) yn <= ynorm;
    case (st)
      S_F1: begin
        n1 <= y2; n2 <= y2;
        e1 <= bq[0] ? ~p15 : p15;  cy1 <= bq[0];
        e2 <= bq[0] ? ~p16 : p16;  cy2 <= bq[0];
      end
      S_F3: begin
        e1 <= {33'd0, c2acc} << 28;  cy1 <= 1'b0;
        e2 <= {33'd0, c2acc} << 30;  cy2 <= 1'b0;
      end
      S_F2, S_F4: begin
        n1 <= {s1[15:0], n1[63:16]};  e1 <= {e1[15:0], e1[63:16]};  cy1 <= s1[16];
        n2 <= {s2[15:0], n2[63:16]};  e2 <= {e2[15:0], e2[63:16]};  cy2 <= s2[16];
      end
      S_F5: begin
        r1 <= 1'(64'(f_k1(md) - n1) >> 63);
        r2 <= 1'(64'(n2 - f_kb(md)) >> 63);
        r3 <= 1'(64'(f_k0(md) - n1) >> 63);
      end
      default: ;
    endcase
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      done <= 1'b0; accept <= 1'b0; reason <= '0;
    end else begin
      done <= 1'b0;
      if (abort) begin
        accept <= 1'b0; reason <= '0;
      end else if (init) begin
        accept <= 1'b0; reason <= '0;
      end else if (st == S_DONE) begin
        done <= 1'b1;
        if (cc_fail) begin
          accept <= 1'b0; reason <= 3'b001;
        end else begin
          accept <= !(r1 || (r2 && r3 && !bq[1]));
          reason <= {r2 && r3 && !bq[1], r1, 1'b0};
        end
      end
    end
  end
endmodule
