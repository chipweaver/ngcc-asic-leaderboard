// pe_ldsrc: LOAD stream sources of poly_engine (16 signed 24-bit values per beat, natural order).
//   STIL(i)  s~_i = alpha*(f - B) from the sk s/e' fields (objmem0, 5-bit), i = 1..KVEC-1;
//            fields outside [0, 2B] set sk_bad.
//   B(i)     b_i = f << lg(alpha_b) from the sk/pk b fields (objmem0, DB bits);
//            fields > ceil(q/alpha_b)-1 set pk_bad.
//   BMA(i)   b_i - a_gen_i (a_gen rows from astore slot EM*ELL+i); also checks the b fields.
//   YRAW(s)  ystore slot s, signed 16 bit.
//   YCMP(s)  compress(ystore slot s) (alpha_1 for slot 0, alpha_s otherwise); for slot 0 the row is
//            written back with bit 15 of each coefficient = parity of y'_0 (y_0 itself is < 2^14).
//   CPR      c' rows from irs_glue.
//
// Structure (sized to the PE LOAD rate where it matters):
//  - ob: output beat register (16 x 17-bit lanes, sign-extended to 24 bit on out_data).
//  - rr: row register: YRAW skid entry (1 beat/cycle), YCMP input row, BMA a_gen row.
//  - field window: 3 objmem words; STIL beats are extracted 16 lanes at once (word-bound,
//    1.25 cycles/beat); B/BMA beats in 4 steps of 4 lanes (word-bound for DB >= 13).
//  - YCMP: CL compress lanes (lane select -> MAC -> shift -> ob lanes), 16/CL+1 cycles/beat;
//    slot-0 parity write-back per lane group with a coefficient mask (data broadcast).
module pe_ldsrc
  import shuttle_pkg::*;
  import shuttle_arith_pkg::*;
  import top_pkg::*;
(
  input  logic         clk,
  input  logic         rst_n,
  input  logic [1:0]   lvl,
  input  logic         go,
  input  logic [2:0]   src,
  input  logic [3:0]   sarg,
  output logic         busy,
  input  logic         clr_bad,
  output logic         sk_bad,
  output logic         pk_bad,
  // PE stream in
  output logic         out_valid,
  input  logic         out_ready,
  output logic [383:0] out_data,
  // objmem0 read client
  output logic         om_req,
  output logic [9:0]   om_addr,
  input  logic         om_gnt,
  input  logic         om_rvalid,
  input  logic [63:0]  om_rdata,
  // astore read client
  output logic         as_req,
  output logic [8:0]   as_addr,
  input  logic         as_gnt,
  input  logic         as_rvalid,
  input  logic [255:0] as_rdata,
  // ystore client
  output logic         ys_req,
  output logic         ys_we,
  output logic [8:0]   ys_addr,
  output logic [255:0] ys_wdata,
  output logic [15:0]  ys_wmask,
  input  logic         ys_gnt,
  input  logic         ys_rvalid,
  input  logic [255:0] ys_rdata,
  // c' rows
  output logic         cp_go,
  input  logic         cp_valid,
  output logic         cp_ready,
  input  logic [31:0]  cp_data        // 16 x 2-bit two's complement
);
  // ---------------- command state ----------------
  logic       act;
  logic [2:0] s_q;
  logic [3:0] a_q;
  logic [6:0] nld;             // beats completed into ob
  logic [6:0] nrd;             // rows requested (ystore / astore)
  logic [6:0] rows;
  assign rows = 7'(f_rows(lvl));

  function automatic logic [8:0] sbase(input logic [3:0] s, input logic [1:0] l);
    case (l)
      2'd0:    return {1'b0, s, 4'd0};
      2'd1:    return {s, 5'd0};
      default: return {s[2:0], 6'd0};
    endcase
  endfunction

  logic m_stil, m_b, m_bma, m_fld, m_yraw, m_ycmp, m_cpr;
  assign m_stil = (s_q == SRC_STIL);
  assign m_bma  = (s_q == SRC_BMA);
  assign m_b    = (s_q == SRC_B) || m_bma;
  assign m_fld  = m_stil || m_b;
  assign m_yraw = (s_q == SRC_YRAW);
  assign m_ycmp = (s_q == SRC_YCMP);
  assign m_cpr  = (s_q == SRC_CPR);
  logic slot0;
  assign slot0 = (a_q == 4'd0);

  // ---------------- output register ----------------
  logic [16:0] ob [16];
  logic        ob_v;
  logic        ob_free;        // ob may be (re)written at this edge
  assign ob_free   = !ob_v || out_ready;
  assign out_valid = ob_v;
  always_comb for (int m = 0; m < 16; m++) out_data[24*m +: 24] = 24'($signed(ob[m]));

  // ---------------- row register ----------------
  logic [255:0] rr;
  logic         r_v;
  logic         pend;          // ystore / astore read in flight

  // ---------------- field window (objmem0) ----------------
  logic [63:0] w [3];
  logic [1:0]  wcnt;           // valid words
  logic        infl;           // read in flight
  logic [5:0]  bp;             // bit pointer into w[0]
  logic [9:0]  w_next;
  logic [7:0]  w_left;
  logic [3:0]  dd;             // B field width
  logic [4:0]  fb;             // STIL offset B
  logic [3:0]  alpha;          // STIL alpha
  logic [1:0]  bs;             // B/BMA step (lane group)

  assign om_req  = act && m_fld && (w_left != 8'd0) && ({1'b0, wcnt} + {2'd0, infl} < 3'd3);
  assign om_addr = w_next;

  logic [6:0] fbits;           // bits per step: 80 (STIL) or 4*D
  assign fbits = m_stil ? 7'd80 : {1'b0, dd, 2'b00};
  logic [7:0] fend;
  assign fend = {2'b0, bp} + {1'b0, fbits};
  logic wok;                   // window holds the step
  assign wok = (fend <= {wcnt, 6'd0});

  logic [319:0] wcat;
  assign wcat = {128'd0, w[2], w[1], w[0]};
  logic [79:0] x;              // window >> bp
  assign x = 80'({w[2], w[1], w[0]} >> bp);

  // STIL lanes
  logic [16:0] stv [16];
  logic        st_bad;
  always_comb begin
    st_bad = 1'b0;
    for (int m = 0; m < 16; m++) begin
      logic [4:0] f;
      logic signed [5:0] d;
      logic signed [9:0] v;
      f = x[5*m +: 5];
      d = $signed({1'b0, f}) - $signed({1'b0, fb});
      v = $signed({1'b0, alpha}) * d;           // 5 x 6 bit signed, |v| <= 190
      stv[m] = 17'(v);
      if (f > {fb[3:0], 1'b0}) st_bad = 1'b1;
    end
  end
  // B / BMA lanes (group bs)
  logic [16:0] bv [4];
  logic        b_bad;
  logic [15:0] bmax;
  assign bmax = 16'(f_bmax(lvl));
  always_comb begin
    b_bad = 1'b0;
    for (int i = 0; i < 4; i++) begin
      logic [14:0] f;
      logic [16:0] sh, ag;
      case (dd)
        4'd13:   f = 15'(x[13*i +: 13]);
        4'd14:   f = 15'(x[14*i +: 14]);
        default: f = x[15*i +: 15];
      endcase
      sh = (lvl == 2'd2) ? {f, 2'b00} : {1'b0, f, 1'b0};
      ag = m_bma ? {1'b0, rr[16*(4*bs + i) +: 16]} : 17'd0;
      bv[i] = sh - ag;
      if ({1'b0, f} > bmax) b_bad = 1'b1;
    end
  end

  logic st_fire, b_fire, b_last;
  assign st_fire = act && m_stil && ob_free && wok && (nld != rows);
  assign b_fire  = act && m_b && ob_free && wok && (nld != rows) && (!m_bma || r_v);
  assign b_last  = b_fire && (bs == 2'd3);

  // ---------------- YCMP: 2 compress lanes ----------------
  // compress_coef(v) == ((A v + B) >>> s)[15:0] exactly (A, B, s re-derived from the reference
  // rcp/bias/koff/sh and checked exhaustively over the 16-bit input range, 15-bit + alpha_1 for
  // blk 0): a 16x16 MAC instead of 16x24.
  logic [14:0] crcp;
  logic [21:0] cbias;
  logic [1:0]  csh;            // 0:16 1:17 2:20 3:22
  always_comb begin
    case (lvl)
      2'd0:    begin crcp = slot0 ? 15'd11651 : 15'd13107;
                     cbias = slot0 ? 22'd526857 : 22'd72089; csh = slot0 ? 2'd2 : 2'd1; end
      2'd1:    begin crcp = slot0 ? 15'd7767 : 15'd13107;
                     cbias = slot0 ? 22'd524202 : 22'd32767; csh = slot0 ? 2'd2 : 2'd0; end
      default: begin crcp = slot0 ? 15'd29127 : 15'd21845;
                     cbias = slot0 ? 22'd2098984 : 22'd32767; csh = slot0 ? 2'd3 : 2'd0; end
    endcase
  end

  localparam int CL  = 2;      // compress lanes
  localparam int NCI = 16 / CL;
  logic [3:0]  ci;             // next lane group to select from rr
  logic        c1_v, c2_v, c3_v;
  logic [3:0]  c1_i, c2_i, c3_i;
  logic signed [15:0] c1_x [CL];
  logic [14:0] c2_y [CL], c3_y [CL];
  logic [15:0] c2_m [CL];       // MAC bits [31:16]
  logic signed [15:0] c3_z [CL];
  logic        wb_need;        // c3 holds a slot-0 pair to be written back
  assign wb_need = c3_v && slot0;
  logic        cen;            // YCMP pipeline enable
  assign cen = !(c3_v && !ob_free) && !(wb_need && !ys_gnt);
  logic c_fire, c_last;
  assign c_fire = act && m_ycmp && r_v && cen;
  assign c_last = c_fire && (ci == 4'(NCI - 1));

  logic signed [31:0] cmac [CL];
  always_comb for (int j = 0; j < CL; j++)
    cmac[j] = c1_x[j] * $signed({1'b0, crcp}) + $signed({10'd0, cbias});
  function automatic logic [15:0] csel(input logic [15:0] m, input logic [1:0] s);
    case (s)
      2'd0:    return m;
      2'd1:    return {m[15], m[15:1]};
      2'd2:    return {{4{m[15]}}, m[15:4]};
      default: return {{6{m[15]}}, m[15:6]};
    endcase
  endfunction

  // ---------------- row reads ----------------
  // YRAW: up to two beats held (ob + rr) including the read in flight.
  logic [1:0] occ;
  assign occ = {1'b0, ob_v} + {1'b0, r_v} + {1'b0, pend} - {1'b0, ob_v && out_ready};
  logic yr_rd, yc_rd;
  assign yr_rd = act && m_yraw && (nrd != rows) && (occ <= 2'd1);
  // Read request computed without the ystore grant (the grant only enters cen through the
  // write-back term, and while wb_need=1 the request is the write-back and reads are not
  // counted): breaks the ys_gnt -> cen -> c_last -> ys_req combinational loop.
  logic c_last_nr;
  assign c_last_nr = act && m_ycmp && r_v && !(c3_v && !ob_free) && (ci == 4'(NCI - 1));
  assign yc_rd = act && m_ycmp && (nrd != rows) && !pend && (!r_v || c_last_nr) && !wb_need;

  assign ys_req   = wb_need || yr_rd || yc_rd;
  assign ys_we    = wb_need;
  assign ys_addr  = sbase(a_q, lvl) + {2'd0, wb_need ? nld : nrd};
  always_comb begin
    for (int m = 0; m < 16; m++) ys_wdata[16*m +: 16] = {c3_z[m % CL][0], c3_y[m % CL]};
  end
  assign ys_wmask = 16'((1 << CL) - 1) << (c3_i * CL);
  logic ys_rd_gnt;
  assign ys_rd_gnt = ys_gnt && !wb_need;

  // a_gen rows (BMA)
  assign as_req  = act && m_bma && (nrd != rows) && !pend && (!r_v || b_last);
  assign as_addr = sbase(4'(f_em(lvl) * ELL) + a_q, lvl) + {2'd0, nrd};

  // CPR
  assign cp_ready = act && m_cpr && ob_free && (nld != rows);
  assign cp_go    = go && (src == SRC_CPR);

  // ---------------- control ----------------
  logic yr_take_r;             // YRAW: rr moves to ob
  logic yr_in_ob;              // YRAW: arriving row goes straight to ob
  assign yr_take_r = m_yraw && r_v && ob_free;
  assign yr_in_ob  = m_yraw && ys_rvalid && !r_v && ob_free;

  logic [7:0] bp_new;
  assign bp_new = fend;
  logic [1:0] drop;
  assign drop = (st_fire || b_fire) ? bp_new[7:6] : 2'd0;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      act <= 1'b0; s_q <= '0; a_q <= '0; nld <= '0; nrd <= '0; ob_v <= 1'b0; r_v <= 1'b0;
      pend <= 1'b0; w_left <= '0; wcnt <= '0; infl <= '0; bp <= '0; bs <= '0; ci <= '0;
      c1_v <= 1'b0; c2_v <= 1'b0; c3_v <= 1'b0; sk_bad <= 1'b0; pk_bad <= 1'b0; w_next <= '0;
    end else begin
      if (clr_bad) begin sk_bad <= 1'b0; pk_bad <= 1'b0; end
      if (go) begin
        act <= (src != SRC_NONE); s_q <= src; a_q <= sarg; nld <= '0; nrd <= '0;
        ob_v <= 1'b0; r_v <= 1'b0; pend <= 1'b0; wcnt <= '0; infl <= '0; bp <= '0; bs <= '0;
        ci <= '0; c1_v <= 1'b0; c2_v <= 1'b0; c3_v <= 1'b0;
        case (src)
          SRC_STIL: begin
            w_next <= 10'(f_off_se(lvl, int'(sarg) - 1) / 8);
            w_left <= 8'(f_n(lvl) * 5 / 64);
          end
          SRC_B, SRC_BMA: begin
            w_next <= 10'(f_off_b(lvl, int'(sarg)) / 8);
            w_left <= 8'(f_polypk_bytes(lvl) / 8);
          end
          default: w_left <= '0;
        endcase
      end else if (act) begin
        // ---- output handshake ----
        if (ob_v && out_ready) ob_v <= 1'b0;
        // ---- field window ----
        if (om_req && om_gnt) begin w_next <= w_next + 10'd1; w_left <= w_left - 8'd1; end
        infl <= (om_req && om_gnt);
        if (m_fld) begin
          wcnt <= wcnt - drop + {1'b0, om_rvalid};
          if (st_fire || b_fire) bp <= bp_new[5:0];
        end
        if (st_fire) begin
          ob_v <= 1'b1; nld <= nld + 7'd1;
          if (st_bad) sk_bad <= 1'b1;
        end
        if (b_fire) begin
          bs <= bs + 2'd1;
          if (b_bad) pk_bad <= 1'b1;
          if (bs == 2'd3) begin ob_v <= 1'b1; nld <= nld + 7'd1; end
        end
        if (cp_ready && cp_valid) begin ob_v <= 1'b1; nld <= nld + 7'd1; end
        // ---- row reads ----
        if ((ys_req && ys_rd_gnt) || (as_req && as_gnt)) begin pend <= 1'b1; nrd <= nrd + 7'd1; end
        else if (pend && (ys_rvalid || as_rvalid)) pend <= 1'b0;
        // ---- YRAW ----
        if (m_yraw) begin
          if (yr_take_r) begin ob_v <= 1'b1; nld <= nld + 7'd1; end
          if (yr_in_ob) begin ob_v <= 1'b1; nld <= nld + 7'd1; end
          if (ys_rvalid && !yr_in_ob) r_v <= 1'b1;
          else if (yr_take_r) r_v <= 1'b0;
        end
        // ---- BMA ----
        if (m_bma) begin
          if (as_rvalid) r_v <= 1'b1;
          else if (b_last) r_v <= 1'b0;
        end
        // ---- YCMP ----
        if (m_ycmp) begin
          if (ys_rvalid) begin r_v <= 1'b1; ci <= '0; end
          else if (c_last) r_v <= 1'b0;
          if (cen) begin
            c1_v <= c_fire;
            c2_v <= c1_v;
            c3_v <= c2_v;
            if (c_fire) ci <= (ci == 4'(NCI - 1)) ? 4'd0 : ci + 4'd1;
            if (c3_v && (c3_i == 4'(NCI - 1))) begin ob_v <= 1'b1; nld <= nld + 7'd1; end
          end
        end
        if ((nld == rows) && !ob_v && !r_v && !pend && !c1_v && !c2_v && !c3_v) act <= 1'b0;
      end
    end
  end

  // ---------------- datapath registers ----------------
  always_ff @(posedge clk) begin
    // field window
    if (go) begin
      dd    <= 4'(f_db(lvl));
      fb    <= (int'(sarg) <= ELL) ? 5'(f_bs_enc(lvl)) : 5'(f_be_enc(lvl));
      alpha <= (int'(sarg) <= ELL) ? 4'(f_alphas(lvl)) : 4'(f_alphae(lvl));
    end
    if (act && m_fld) begin
      for (int i = 0; i < 3; i++) begin
        if (i + int'(drop) < int'(wcnt))
          w[i] <= wcat[64*(i + int'(drop)) +: 64];
        else if ((i + int'(drop) == int'(wcnt)) && om_rvalid)
          w[i] <= om_rdata;
      end
    end
    // row register
    if ((m_yraw && ys_rvalid && !yr_in_ob) || (m_ycmp && ys_rvalid)) rr <= ys_rdata;
    else if (m_bma && as_rvalid) rr <= as_rdata;
    // YCMP pipeline
    if (cen) begin
      if (c_fire) begin
        for (int j = 0; j < CL; j++) begin
          logic [15:0] y16;
          y16 = rr[16*(CL*ci + j) +: 16];
          c1_x[j] <= slot0 ? 16'($signed(y16[14:0])) : $signed(y16);
        end
        c1_i <= ci;
      end
      if (c1_v) begin
        for (int j = 0; j < CL; j++) begin c2_m[j] <= cmac[j][31:16]; c2_y[j] <= c1_x[j][14:0]; end
        c2_i <= c1_i;
      end
      if (c2_v) begin
        for (int j = 0; j < CL; j++) begin c3_z[j] <= csel(c2_m[j], csh); c3_y[j] <= c2_y[j]; end
        c3_i <= c2_i;
      end
    end
    // output lanes
    for (int m = 0; m < 16; m++) begin
      if (yr_take_r)                          ob[m] <= 17'($signed(rr[16*m +: 16]));
      else if (yr_in_ob)                      ob[m] <= 17'($signed(ys_rdata[16*m +: 16]));
      else if (cp_ready && cp_valid)          ob[m] <= 17'($signed(cp_data[2*m +: 2]));
      else if (st_fire)                       ob[m] <= stv[m];
      else if (b_fire && (bs == 2'(m / 4)))   ob[m] <= bv[m % 4];
      else if (m_ycmp && cen && c3_v && (c3_i == 4'(m / CL)))
                                              ob[m] <= 17'(c3_z[m % CL]);
    end
  end

  assign busy = act;
endmodule
