// pe_snk: STORE stream sinks of poly_engine (16 canonical coefficients per beat, natural order).
//   BHAT(s)  rows -> astore slot s
//   RAW(s)   rows -> ystore slot s
//   ZT(s)    ystore slot s: z~ = y + lift(r) (lift: r > (q-1)/2 ? r - q : r), written in place
//   KGB(i)   KeyGen: b0 = freeze(a_gen_i + r + e_i); b = RoundB(b0); e'_i = e_i + delta
//            (a_gen from astore slot EM*ELL+i, e_i ystore slot ELL+i -> e'_i in place,
//             b_i -> ystore slot ELL+EM+i)
// done_ev pulses (with done_snk/done_slot) when every row of the STORE is written.
//
// The PE holds a STORE beat (out_valid/out_data) until it is accepted, so the beat is not
// captured: in_ready is given with the last write of the row.
//  ZT : read the y row (only once the beat is present), then write y + lift(r) computed from the
//       ystore read data. While pe_snk keeps requesting, only clients 0/1 (write-only) can be
//       granted, so the read data holds until the write is granted. 3 cycles per row (one idle
//       ystore cycle per row keeps the sfeed row fetch going during ZT bursts).
//  KGB: a_gen row and e row are captured (e as 8-bit lanes, |e| <= 13), then two coefficients per
//       cycle are processed (rotating registers, results replace the operands in place; the PE
//       lanes are registered one cycle ahead), then the e' row and the b row are written.
module pe_snk
  import shuttle_pkg::*;
  import shuttle_arith_pkg::*;
  import top_pkg::*;
(
  input  logic         clk,
  input  logic         rst_n,
  input  logic [1:0]   lvl,
  input  logic         go,
  input  logic [2:0]   snk,
  input  logic [3:0]   sarg,
  output logic         busy,
  output logic         done_ev,
  output logic [2:0]   done_snk,
  output logic [3:0]   done_slot,
  // PE stream out
  input  logic         in_valid,
  output logic         in_ready,
  input  logic [255:0] in_data,
  // astore client
  output logic         as_req,
  output logic         as_we,
  output logic [8:0]   as_addr,
  output logic [255:0] as_wdata,
  input  logic         as_gnt,
  input  logic         as_rvalid,
  input  logic [255:0] as_rdata,
  // ystore client
  output logic         ys_req,
  output logic         ys_we,
  output logic [8:0]   ys_addr,
  output logic [255:0] ys_wdata,
  input  logic         ys_gnt,
  input  logic         ys_rvalid,
  input  logic [255:0] ys_rdata
);
  logic       act;
  logic [2:0] k_q;
  logic [3:0] s_q;
  logic [6:0] r;              // rows completed
  logic [6:0] rows;
  assign rows = 7'(f_rows(lvl));

  function automatic logic [8:0] sbase(input logic [3:0] s, input logic [1:0] l);
    case (l)
      2'd0:    return {1'b0, s, 4'd0};
      2'd1:    return {s, 5'd0};
      default: return {s[2:0], 6'd0};
    endcase
  endfunction

  typedef enum logic [2:0] {T_IDLE, T_RA, T_RY, T_WAIT, T_C, T_W1, T_W2} tst_t;
  tst_t         t;
  logic [255:0] ra;           // KGB: a_gen row -> b row (rotating)
  logic [127:0] re;           // KGB: e row (8-bit lanes) -> e' row (rotating)
  logic [3:0]   c;            // KGB lane counter

  logic [3:0] s_e, s_b, s_ag;
  assign s_ag = 4'(f_em(lvl) * ELL) + s_q;
  assign s_e  = 4'(ELL) + s_q;
  assign s_b  = 4'(ELL + f_em(lvl)) + s_q;

  logic [8:0] row_y;          // ZT: slot s_q; KGB: e slot
  assign row_y = sbase((k_q == SNK_ZT) ? s_q : s_e, lvl) + {2'd0, r};

  // ---------------- ZT datapath (16 lanes, from the held read data and the held beat) --------
  logic [255:0] zt_row;
  always_comb begin
    logic [15:0] q16, hq16;
    q16  = 16'(f_q(lvl));
    hq16 = 16'((f_q(lvl) - 1) / 2);
    for (int m = 0; m < 16; m++) begin
      logic [15:0] rv, lf;
      rv = in_data[16*m +: 16];
      lf = (rv > hq16) ? rv - q16 : rv;
      zt_row[16*m +: 16] = ys_rdata[16*m +: 16] + lf;
    end
  end

  // ---------------- KGB datapath (two lanes per cycle) ----------------
  // b0 = freeze(a + r + e) (v in (-2^7, 2q + 2^7)); RoundB: v0 = centered b0 mod alpha_b,
  // b = b0 - v0; delta = bmodpm_q(b - b0) = -v0 (|v0| <= alpha_b/2), e' = e - v0.
  logic [31:0] rq;            // in_data lanes c, c+1 (registered one cycle ahead)
  logic [31:0] k_b;
  logic [15:0] k_e;
  always_comb begin
    logic [16:0] q17;
    q17 = 17'(f_q(lvl));
    for (int j = 0; j < 2; j++) begin
      logic signed [18:0] v, b0;
      logic signed [7:0]  ev;
      logic signed [2:0]  v0;
      ev = $signed(re[8*j +: 8]);
      v  = $signed({3'd0, ra[16*j +: 16]}) + $signed({3'd0, rq[16*j +: 16]}) + 19'(ev);
      if (v >= $signed({1'b0, q17, 1'b0})) b0 = v - $signed({1'b0, q17, 1'b0});
      else if (v >= $signed({2'b0, q17})) b0 = v - $signed({2'b0, q17});
      else if (v < 0) b0 = v + $signed({2'b0, q17});
      else b0 = v;
      if (lvl == 2'd2) v0 = b0[1] ? $signed({1'b1, b0[1:0]}) : $signed({1'b0, b0[1:0]});
      else             v0 = b0[0] ? -3'sd1 : 3'sd0;
      k_b[16*j +: 16] = 16'(b0 - 19'(v0));
      k_e[8*j +: 8]   = 8'(ev - 8'(v0));
    end
  end
  logic [255:0] ep_row;
  always_comb for (int m = 0; m < 16; m++) ep_row[16*m +: 16] = 16'($signed(re[8*m +: 8]));

  // ---------------- BHAT astore write FIFO (2 entries) ----------------
  logic [1:0]   bq_cnt;
  logic         bq_rp, bq_wp;
  logic [8:0]   bq_a [2];
  logic [255:0] bq_d [2];
  logic         bq_push, bq_pop;
  assign bq_push = act && (k_q == SNK_BHAT) && in_valid && (bq_cnt != 2'd2);
  assign bq_pop  = act && (k_q == SNK_BHAT) && (bq_cnt != 2'd0) && as_gnt;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      bq_cnt <= 2'd0; bq_rp <= 1'b0; bq_wp <= 1'b0;
    end else begin
      if (go) begin
        bq_cnt <= 2'd0; bq_rp <= 1'b0; bq_wp <= 1'b0;
      end else begin
        bq_cnt <= bq_cnt + {1'b0, bq_push} - {1'b0, bq_pop};
        if (bq_push) bq_wp <= ~bq_wp;
        if (bq_pop)  bq_rp <= ~bq_rp;
      end
    end
  end
  always_ff @(posedge clk) begin
    if (bq_push) begin
      bq_a[bq_wp] <= sbase(s_q, lvl) + {2'd0, r};
      bq_d[bq_wp] <= in_data;
    end
  end

  // ---------------- client requests ----------------
  always_comb begin
    in_ready = 1'b0;
    as_req = 1'b0; as_we = 1'b0; as_addr = sbase(s_q, lvl) + {2'd0, r}; as_wdata = in_data;
    ys_req = 1'b0; ys_we = 1'b0; ys_addr = row_y; ys_wdata = in_data;
    if (act) begin
      case (k_q)
        SNK_BHAT: begin
          // 2-entry write FIFO: in_ready depends on flops only (breaks the astore grant ->
          // in_ready -> poly_engine fstall/ast_ren -> grant combinational loop).
          as_req = (bq_cnt != 2'd0); as_we = 1'b1;
          as_addr = bq_a[bq_rp]; as_wdata = bq_d[bq_rp];
          in_ready = (bq_cnt != 2'd2);
        end
        SNK_RAW: begin
          ys_req = in_valid; ys_we = 1'b1; ys_addr = sbase(s_q, lvl) + {2'd0, r};
          in_ready = ys_gnt;
        end
        SNK_ZT: begin
          if (t == T_RY) ys_req = in_valid && (r < rows);
          if (t == T_W1) begin
            ys_req = 1'b1; ys_we = 1'b1; ys_wdata = zt_row;
            in_ready = ys_gnt;
          end
        end
        default: begin     // KGB
          case (t)
            T_RA: begin as_req = in_valid && (r < rows); as_addr = sbase(s_ag, lvl) + {2'd0, r}; end
            T_RY: ys_req = 1'b1;
            T_W1: begin ys_req = 1'b1; ys_we = 1'b1; ys_wdata = ep_row; end
            T_W2: begin
              ys_req = 1'b1; ys_we = 1'b1; ys_wdata = ra;
              ys_addr = sbase(s_b, lvl) + {2'd0, r};
              in_ready = ys_gnt;
            end
            default: ;
          endcase
        end
      endcase
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      act <= 1'b0; k_q <= '0; s_q <= '0; r <= '0; t <= T_IDLE; c <= '0; done_ev <= 1'b0;
      done_snk <= '0; done_slot <= '0;
    end else begin
      done_ev <= 1'b0;
      if (go) begin
        act <= (snk != SNK_NONE); k_q <= snk; s_q <= sarg; r <= '0; c <= '0;
        t <= (snk == SNK_KGB) ? T_RA : T_RY;
      end else if (act) begin
        case (k_q)
          SNK_BHAT, SNK_RAW: if (in_valid && in_ready) r <= r + 7'd1;
          SNK_ZT: begin
            if (t == T_RY && ys_req && ys_gnt) t <= T_W1;
            if (t == T_W1 && ys_gnt) begin t <= T_W2; r <= r + 7'd1; end
            if (t == T_W2) t <= T_RY;   // one idle ystore cycle per row for the sfeed row fetch
          end
          default: begin
            case (t)
              T_RA:   if (as_req && as_gnt) t <= T_RY;
              T_RY:   if (ys_gnt) t <= T_WAIT;
              T_WAIT: if (ys_rvalid) begin t <= T_C; c <= 4'd2; end
              T_C: begin
                if (c == 4'd0) t <= T_W1;
                else c <= c + 4'd2;
              end
              T_W1: if (ys_gnt) t <= T_W2;
              T_W2: if (ys_gnt) begin t <= T_RA; r <= r + 7'd1; end
              default: t <= T_RA;
            endcase
          end
        endcase
        if ((r == rows) && (t == T_RY || t == T_RA || (k_q == SNK_ZT && t == T_W2)) &&
            ((k_q != SNK_BHAT) || (bq_cnt == 2'd0))) begin
          act <= 1'b0; done_ev <= 1'b1; done_snk <= k_q; done_slot <= s_q;
        end
      end
    end
  end

  // KGB operand / result registers
  always_ff @(posedge clk) begin
    if (act && (k_q == SNK_KGB)) begin
      if (as_rvalid) ra <= as_rdata;
      else if (t == T_C) ra <= {k_b, ra[255:32]};
      if (ys_rvalid && (t == T_WAIT)) begin
        for (int m = 0; m < 16; m++) re[8*m +: 8] <= ys_rdata[16*m +: 8];
      end else if (t == T_C) re <= {k_e, re[127:16]};
      if (t == T_WAIT || t == T_C) rq <= in_data[16*c +: 32];
    end
  end

  assign busy = act;

`ifndef SYNTHESIS
  // ZT relies on the ystore read data holding from the read to the write grant (only write-only
  // clients rank above pe_snk). Simulation check of that assumption.
  logic [255:0] zt_chk;
  always_ff @(posedge clk) begin
    if (act && k_q == SNK_ZT && t == T_W1) begin
      if (ys_rvalid) zt_chk <= ys_rdata;
      else if (ys_rdata !== zt_chk)
        $error("pe_snk: ystore read data changed before the ZT write");
    end
  end
`endif
endmodule
