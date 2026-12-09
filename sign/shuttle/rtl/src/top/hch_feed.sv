// hch_feed: EncodeCom(w_h, w_0) byte stream for HashCh (o_nb = 1..8 bytes per beat), two
// coefficients per cycle (the hash absorbs about one byte per cycle).
//  Sign  : poly i rows from t_i (ystore slot KVEC+i, INTT of w^_i), y_{1+ELL+i} and (i = 0) y_0:
//          t'_i = freeze(t + compress_e(y_e)) (written back to slot KVEC+i), comY = 2t' + q*par0,
//          w_h = highbits(comY); w_0 block: parity bits of y'_0 (bit 15 of the y_0 rows), then
//          (EM-1)*n/8 zero bytes. Row r of poly i is processed as soon as t_i is stored and the
//          gauss watermark ywm (flat y coefficients written) has passed the row.
//  Verify: poly i rows from t_i (slot 1+i), hint_i (slot 4+i), z1_0 (slot 0) and the challenge
//          bitmap: comY_tilde = (2t + q*(z0&1) - q*c) mod 2q (row 0), w_h = UseHint, z2' norm;
//          w_0 block: (z0 ^ c) & 1, then zero bytes.
// Row registers are shift registers (one coefficient pair per shift). In Sign t' re-enters the t
// register from the top one cycle after its pair left the bottom, so after 9 shifts it holds the
// t' row for the write-back. Datapath: S0 compress_e, S1 t' and comY, S2 highbits / use_hint,
// S3 bit packing and z2' = bmodpm, S4 z2'^2, S5 norm; S0..S3 stall together when the byte packer
// is full.
module hch_feed
  import shuttle_pkg::*;
  import top_pkg::*;
(
  input  logic          clk,
  input  logic          rst_n,
  input  logic [1:0]    lvl,
  input  logic          vmode,        // 1: Verify
  input  logic          go,
  input  logic          flush,        // abort: stop reading, drop state
  output logic          busy,
  input  logic [15:0]   raw_done,     // RAW sink finished per ystore slot
  input  logic [15:0]   ys_full,      // ystore slot complete (hints)
  input  logic [7:0][10:0] ys_cnt,     // coefficients written per ystore slot (Verify hint rows)
  input  logic [12:0]   ywm,          // Sign: flat y coefficients [0, ywm) are written
  input  logic [1023:0] cbits,        // challenge bitmap (Verify)
  output logic [39:0]   z2_norm,
  // ystore client
  output logic          ys_req,
  output logic          ys_we,
  output logic [8:0]    ys_addr,
  output logic [255:0]  ys_wdata,
  input  logic          ys_gnt,
  input  logic          ys_rvalid,
  input  logic [255:0]  ys_rdata,
  // byte stream
  output logic          o_valid,
  input  logic          o_ready,
  output logic [63:0]   o_data,
  output logic [3:0]    o_nb          // bytes valid in o_data[8*o_nb-1:0]
);
  // ---------------- per-level constants (registered at go) ----------------
  logic [6:0]  rows;
  logic [1:0]  em;
  logic [2:0]  dh;
  logic [15:0] q;
  logic [14:0] qh;                    // floor(q / 2)
  logic [6:0]  hh;
  logic        l2;                    // level 2: alpha_h = 2048, alpha_e = 3
  logic [1:0]  rsh;                   // log2(rows) - 4
  logic [3:0]  kvec;
  logic [9:0]  zb;                    // zero bytes of the w_0 block
  always_ff @(posedge clk) begin
    if (go) begin
      rows <= 7'(f_rows(lvl));
      em   <= 2'(f_em(lvl));
      dh   <= 3'(f_dh(lvl));
      q    <= 16'(f_q(lvl));
      qh   <= 15'(f_q(lvl) / 2);
      hh   <= 7'(f_hh(lvl));
      l2   <= (lvl == 2'd2);
      rsh  <= 2'(f_rsh(lvl) - 4);
      kvec <= 4'(f_kvec(lvl));
      zb   <= 10'((f_em(lvl) - 1) * f_n(lvl) / 8);
    end
  end

  function automatic logic [8:0] rowaddr(input logic [3:0] s, input logic [6:0] rr, input logic [1:0] sh);
    case (sh)
      2'd0:    return {1'b0, s, rr[3:0]};
      2'd1:    return {s, rr[4:0]};
      default: return {s[2:0], rr[5:0]};
    endcase
  endfunction

  // ---------------- control state ----------------
  typedef enum logic [2:0] {S_IDLE, S_RD, S_CMP, S_WB, S_W0, S_ZERO} st_t;
  st_t        st;
  logic [1:0] pi;            // poly
  logic [6:0] r;             // row
  logic [3:0] kc;            // shifts done in S_CMP (8 pairs, + 1 t' alignment shift in Sign)
  logic [1:0] nrq, iq, rq;   // reads needed / issued / returned for the row
  logic       w0p;           // w_0 phase: a row read is in flight
  logic [9:0] zrem;          // zero bytes left
  logic       zmode;         // emitting the zero bytes of the w_0 block

  logic need_c;
  assign need_c = (pi == 2'd0);
  logic last_row, last_poly;
  assign last_row  = (r + 7'd1 == rows);
  assign last_poly = ({1'b0, pi} + 3'd1 == {1'b0, em});

  // slots
  logic [3:0] sl_t, sl_b;
  assign sl_t = vmode ? (4'd1 + {2'd0, pi}) : (kvec + {2'd0, pi});
  assign sl_b = vmode ? (4'd4 + {2'd0, pi}) : (4'(1 + ELL) + {2'd0, pi});

  // row readiness
  logic       rdy;
  logic [8:0] yneed;         // Sign: flat y rows needed = (1+ELL+pi)*R + r + 1 (register: the rows
                             // of y_{1+ELL}, y_{2+ELL}, .. are consecutive, +1 per processed row)
  always_comb begin
    rdy = raw_done[sl_t] &&
          (vmode ? (ys_full[sl_b] || (ys_cnt[sl_b[2:0]][10:4] > {1'b0, r}))
                 : ({1'b0, ywm[12:4]} >= {1'b0, yneed}));
  end

  // ---------------- row registers ----------------
  logic [255:0] rt;          // t row (Sign: becomes t')
  logic [255:0] ry;          // Sign: y_e row; Verify: hint row
  logic [15:0]  rp;          // Sign: y_0 bit 15 (parity of y'_0); Verify: z1_0 bit 0
  logic [15:0]  rc;          // Verify: challenge bits of the row

  // ---------------- pipeline ----------------
  logic        stall;
  logic        s0_go;                  // a pair leaves the row registers this cycle
  logic        v1, v2, v3, v4, v5;
  logic [15:0] t1 [2];
  logic signed [13:0] yp1 [2];
  logic        a1 [2], b1 [2];
  logic [6:0]  h1 [2];
  logic [16:0] w2 [2];
  logic [6:0]  h2 [2];
  logic        c2 [2];
  logic [6:0]  o3 [2];
  logic [29:0] sq4 [2];

  // compress_e(y) = round-half-up(y / alpha_e) = (y * M + 2^15) >> 16 with M = 0x3333 (alpha_e 5)
  // or 0x5555 (alpha_e 3); exact for |y| <= 32511 (alpha_e 5) / 24574 (alpha_e 3, 14-bit result)
  // while sampled |y| <= 9471; checked exhaustively against shuttle_arith_pkg::compress_coef(y, lvl, 2).
  function automatic logic signed [13:0] cmp_e(input logic [15:0] y16, input logic is3);
    logic signed [18:0] y, k;
    logic signed [33:0] kk, p;
    y  = 19'($signed(y16));
    k  = is3 ? (y + (y <<< 2)) : (y + (y <<< 1));          // 5y (0x5555) or 3y (0x3333)
    kk = 34'(k);
    p  = kk + (kk <<< 4) + (kk <<< 8) + (kk <<< 12) + 34'sd32768;
    return 14'(p >>> 16);
  endfunction

  // S0 -> S1
  always_ff @(posedge clk) begin
    if (!stall) begin
      for (int l = 0; l < 2; l++) begin
        t1[l]  <= rt[16*l +: 16];
        yp1[l] <= cmp_e(ry[16*l +: 16], l2);
        h1[l]  <= ry[16*l +: 7];
        a1[l]  <= need_c && rp[l];
        b1[l]  <= need_c && vmode && rc[l];
      end
    end
  end

  // S1: t' = freeze(t + y'_e) (Sign); comY (Sign) / comY_tilde (Verify) in [0, 2q)
  logic [15:0] tp1 [2];
  logic [16:0] w1 [2];
  always_comb begin
    for (int l = 0; l < 2; l++) begin
      logic signed [17:0] s;
      logic signed [18:0] u;
      logic [15:0] tt;
      s = $signed({2'b0, t1[l]}) + 18'(yp1[l]);
      if (s < 0) s = s + $signed({2'b0, q});
      else if (s >= $signed({2'b0, q})) s = s - $signed({2'b0, q});
      tp1[l] = s[15:0];
      tt = vmode ? t1[l] : tp1[l];
      u = $signed({2'b0, tt, 1'b0}) + (a1[l] ? $signed({3'b0, q}) : 19'sd0) -
          (b1[l] ? $signed({3'b0, q}) : 19'sd0);
      if (u < 0) u = u + $signed({2'b0, q, 1'b0});
      else if (u >= $signed({2'b0, q, 1'b0})) u = u - $signed({2'b0, q, 1'b0});
      w1[l] = u[16:0];
    end
  end
  always_ff @(posedge clk) begin
    if (!stall) begin
      for (int l = 0; l < 2; l++) begin
        w2[l] <= w1[l];
        h2[l] <= h1[l];
        c2[l] <= a1[l] ^ b1[l];
      end
    end
  end

  // S2: highbits (Sign) / use_hint (Verify) and d = (alpha_h*h' + c0 - w) >> 1 in [-q, q]:
  //     (alpha_h*h' + c0 - w) >> 1 = (alpha_h/2)*h' + ((c0 - w) >> 1) as alpha_h*h' is even.
  // S3 (Verify): z2' = bmodpm_q(d) (d in [-q, q], one correction), |z2'|; S4 z2'^2; S5 norm.
  logic [6:0]  o2 [2];
  logic signed [17:0] d2 [2];
  always_comb begin
    for (int l = 0; l < 2; l++) begin
      logic [7:0]  hb, sh;
      logic signed [17:0] nw;
      hb = l2 ? 8'(({1'b0, w2[l]} + 18'd1024) >> 11) : 8'(({1'b0, w2[l]} + 18'd512) >> 10);
      if (hb >= {1'b0, hh}) hb = hb - {1'b0, hh};
      sh = {1'b0, h2[l]} + hb;
      if (sh >= {1'b0, hh}) sh = sh - {1'b0, hh};
      o2[l] = vmode ? sh[6:0] : hb[6:0];
      nw = ($signed({17'd0, c2[l]}) - $signed({1'b0, w2[l]})) >>> 1;
      d2[l] = (l2 ? $signed({1'b0, sh[6:0], 10'd0}) : $signed({2'b0, sh[6:0], 9'd0})) + nw;
    end
  end
  logic signed [17:0] d3 [2];
  logic [15:0] m4 [2];
  always_ff @(posedge clk) begin
    if (!stall) begin
      for (int l = 0; l < 2; l++) begin
        o3[l] <= o2[l];
        d3[l] <= d2[l];
      end
    end
    for (int l = 0; l < 2; l++) begin
      // |bmodpm_q(d)|: d > q/2 -> q - d, d < -q/2 -> d + q, else |d| (candidates in parallel)
      logic [17:0] qmd, dpq, nd;
      qmd = {2'b0, q} - d3[l];
      dpq = d3[l] + {2'b0, q};
      nd  = -d3[l];
      if (d3[l] > $signed({3'b0, qh}))       m4[l] <= qmd[15:0];
      else if (d3[l] < -$signed({3'b0, qh})) m4[l] <= dpq[15:0];
      else if (d3[l][17])                    m4[l] <= nd[15:0];
      else                                   m4[l] <= d3[l][15:0];
      sq4[l] <= 30'(m4[l] * m4[l]);
    end
  end

  // ---------------- byte packer (S3) ----------------
  logic [31:0] acc;
  logic [5:0]  cnt;          // bits in acc
  logic [2:0]  ebytes;       // bytes taken this cycle
  logic [5:0]  cnt_e;        // bits left after the take
  logic [4:0]  ins_n;
  logic [15:0] ins_d;
  logic        ins;
  assign o_valid = zmode ? (zrem != 10'd0) : (cnt >= 6'd8);
  assign o_nb    = zmode ? ((zrem >= 10'd8) ? 4'd8 : zrem[3:0]) :
                   ((cnt >= 6'd32) ? 4'd4 : {2'd0, cnt[4:3]});
  assign o_data  = zmode ? 64'd0 : {32'd0, acc};
  assign ebytes  = (o_valid && o_ready && !zmode) ? o_nb[2:0] : 3'd0;
  assign cnt_e   = cnt - {ebytes, 3'b000};

  logic [15:0] w0bits;
  always_comb
    for (int k = 0; k < 16; k++) w0bits[k] = vmode ? (ys_rdata[16*k] ^ rc[k]) : ys_rdata[16*k + 15];
  logic pipe_empty;
  assign pipe_empty = !v1 && !v2 && !v3;
  // w_0 phase: one row read in flight, its 16 bits are inserted when the data returns (the read
  // is only issued with room for them: cnt can only fall until then)
  logic w0rd, w0ins;
  assign w0rd  = (st == S_W0) && !w0p && pipe_empty && (cnt_e <= 6'd16);
  assign w0ins = w0p && ys_rvalid;
  assign stall = v3 && (cnt_e > (6'd32 - {2'b0, dh, 1'b0}));
  always_comb begin
    ins = 1'b0; ins_n = '0; ins_d = '0;
    if (v3 && !stall) begin
      ins = 1'b1; ins_n = {1'b0, dh, 1'b0};
      case (dh)
        3'd5:    ins_d = {6'd0, o3[1][4:0], o3[0][4:0]};
        3'd6:    ins_d = {4'd0, o3[1][5:0], o3[0][5:0]};
        default: ins_d = {2'd0, o3[1], o3[0]};
      endcase
    end else if (w0ins) begin
      ins = 1'b1; ins_n = 5'd16; ins_d = w0bits;
    end
  end

  // ---------------- ystore port ----------------
  logic [3:0] rd_sl;
  always_comb begin
    case (iq)
      2'd0:    rd_sl = sl_t;
      2'd1:    rd_sl = sl_b;
      default: rd_sl = 4'd0;
    endcase
    if (st == S_W0) rd_sl = 4'd0;
  end
  logic rd_iss;              // S_RD may issue (the first read waits for the row to be ready)
  assign rd_iss   = (st == S_RD) && (iq != nrq) && ((iq != 2'd0) || rdy);
  assign ys_req   = rd_iss || w0rd || (st == S_WB);
  assign ys_we    = (st == S_WB);
  assign ys_addr  = rowaddr((st == S_WB) ? sl_t : rd_sl, r, rsh);
  assign ys_wdata = rt;

  // ---------------- sequential ----------------
  assign s0_go = (st == S_CMP) && !stall && (kc < 4'd8);

  always_ff @(posedge clk) begin
    // read returns (in issue order: t, b, y_0/z1_0)
    if (ys_rvalid) begin
      if ((st == S_RD) && rq == 2'd0) rt <= ys_rdata;
      if ((st == S_RD) && rq == 2'd1) ry <= ys_rdata;
      if ((st == S_RD) && rq == 2'd2)
        for (int k = 0; k < 16; k++) rp[k] <= vmode ? ys_rdata[16*k] : ys_rdata[16*k + 15];
    end
    // shifts (S0 consumption; Sign: t' enters rt one shift later)
    if (st == S_CMP && !stall) begin
      if (!vmode) rt <= {tp1[1], tp1[0], rt[255:32]};
      else if (kc < 4'd8) rt <= {32'd0, rt[255:32]};
      if (kc < 4'd8) begin
        ry <= {32'd0, ry[255:32]};
        rp <= {2'd0, rp[15:2]};
        rc <= {2'd0, rc[15:2]};
      end
    end
    if ((rd_iss && iq == 2'd0) || w0rd) rc <= cbits[{r[5:0], 4'd0} +: 16];
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st <= S_IDLE; pi <= '0; r <= '0; kc <= '0; nrq <= '0; iq <= '0; rq <= '0; zrem <= '0;
      w0p <= 1'b0; yneed <= '0;
      v1 <= 1'b0; v2 <= 1'b0; v3 <= 1'b0; v4 <= 1'b0; v5 <= 1'b0;
      acc <= '0; cnt <= '0; zmode <= 1'b0; z2_norm <= '0;
    end else begin
      if (!stall) begin
        v1 <= s0_go;
        v2 <= v1;
        v3 <= v2;
      end
      v4 <= v3 && !stall;
      v5 <= v4;
      if (v5 && vmode) z2_norm <= z2_norm + 40'(sq4[0]) + 40'(sq4[1]);
      begin
        logic [31:0] a2;
        a2 = acc >> {ebytes, 3'b000};
        if (ins) a2 = a2 | (32'(ins_d) << cnt_e);
        acc <= a2;
        cnt <= cnt_e + (ins ? {1'b0, ins_n} : 6'd0);
      end
      if (zmode && o_valid && o_ready) zrem <= zrem - {6'd0, o_nb};
      if (ys_gnt && !ys_we) iq <= iq + 2'd1;
      if (ys_rvalid) rq <= rq + 2'd1;
      if (w0rd && ys_gnt) w0p <= 1'b1;
      else if (w0ins) w0p <= 1'b0;
      if (flush) begin
        st <= S_IDLE; cnt <= '0; zmode <= 1'b0; v1 <= 1'b0; v2 <= 1'b0; v3 <= 1'b0; v4 <= 1'b0;
        v5 <= 1'b0;
        w0p <= 1'b0;
      end else begin
        case (st)
          S_IDLE: if (go) begin
            st <= S_RD; pi <= '0; r <= '0; cnt <= '0; acc <= '0; zmode <= 1'b0; z2_norm <= '0;
            yneed <= (lvl == 2'd0) ? 9'd65 : (lvl == 2'd1) ? 9'd129 : 9'd257;   // 4R + 1
            iq <= '0; rq <= '0; nrq <= 2'd3;
          end
          S_RD: if (rq + {1'b0, ys_rvalid} == nrq) begin st <= S_CMP; kc <= '0; end
          S_CMP: if (!stall) begin
            kc <= kc + 4'd1;
            if (vmode && kc == 4'd7) begin          // Verify: next row
              st <= S_RD; iq <= '0; rq <= '0;
              if (!last_row) r <= r + 7'd1;
              else if (!last_poly) begin r <= '0; pi <= pi + 2'd1; nrq <= 2'd2; end
              else begin r <= '0; st <= S_W0; end
            end
            if (!vmode && kc == 4'd8) st <= S_WB;   // Sign: t' write-back
          end
          S_WB: if (ys_gnt) begin
            st <= S_RD; iq <= '0; rq <= '0; yneed <= yneed + 9'd1;
            if (!last_row) r <= r + 7'd1;
            else if (!last_poly) begin r <= '0; pi <= pi + 2'd1; nrq <= 2'd2; end
            else begin r <= '0; st <= S_W0; end
          end
          S_W0: if (w0ins) begin
            if (!last_row) r <= r + 7'd1;
            else begin st <= S_ZERO; zrem <= zb; end
          end
          S_ZERO: begin
            if (!zmode && cnt == 6'd0) zmode <= 1'b1;
            if (zmode && zrem == 10'd0) begin zmode <= 1'b0; st <= S_IDLE; end
          end
          default: st <= S_IDLE;
        endcase
      end
    end
  end

  assign busy = (st != S_IDLE) || v1 || v2 || v3 || v4 || v5 || (cnt != 6'd0);

  logic unused;
  assign unused = ^{ys_cnt[0][3:0], zb[9], o_nb[3]};
endmodule
