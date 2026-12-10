// fin_unit lane: post-processing of z = y + LN*cs' for all K+L polynomials, 1 coefficient/cycle,
// in the polynomial order of fin_pkg::f_pseq (z1 and z2 interleaved, each family descending),
// coefficients N-1 .. 0 inside a polynomial.
// Per coefficient: r = round(z), a = freeze(r);
//  - z1 polys: HighBits symbol = compress(a) -> hb stream, LowBits = freeze_centered(a - decomp)
//    packed per poly_pack_lowbits into 64-bit words written top-down (addresses L*LBW-1 .. 0);
//  - z2 polys: w from the W pool, h = compress(w) - compress(freeze(w - a + (1-b0)*c_j*[row 0]))
//    -> h stream.
// Norm terms: P = sum y*cs, C2 = sum cs^2 (and optionally Y2 = sum y^2).
// Compress-check items injected at S4 before the lane starts (cc_v):
// compress(w0_k) == compress(freeze(w0_k + (1-b0))) -> cc_res_v / cc_eq.
// The whole pipeline freezes when an output FIFO is full or the LowBits packer holds a full word.
module fin_lane
  import fin_pkg::*;
#(parameter bit YSQ_INT = 1'b0)
(
  input  logic               clk,
  input  logic               rst_n,
  input  logic               clr,
  input  logic               init,
  input  logic [1:0]         mode,
  input  logic               neg,
  input  logic               go,
  // c*s lane buffer head
  input  logic [8:0]         cs,
  input  logic               cs_avail,
  output logic               cs_pop,
  // Y pool read
  output logic               y_req,
  output logic [2:0]         y_poly,
  output logic [7:0]         y_addr,
  input  logic [127:0]       y_rdata,
  // W pool read
  output logic               w_req,
  output logic [2:0]         w_poly,
  output logic [7:0]         w_addr,
  input  logic [127:0]       w_rdata,
  input  logic [1023:0]      c_vec,
  // compress-check items
  input  logic               cc_v,
  input  logic [17:0]        cc_w,
  output logic               cc_res_v,
  output logic               cc_eq,
  // HighBits(z1) symbols
  output logic               hb_valid,
  input  logic               hb_ready,
  output logic [9:0]         hb_val,
  // h symbols
  output logic               h_valid,
  input  logic               h_ready,
  output logic [10:0]        h_val,
  // LowBits words
  output logic               lb_valid,
  input  logic               lb_ready,
  output logic [9:0]         lb_addr,
  output logic [63:0]        lb_data,
  // norm terms
  output logic signed [55:0] pacc,
  output logic [30:0]        c2acc,
  output logic [63:0]        y2acc,
  output logic               done
);
  logic m0, m1, m2;
  assign m0 = (mode == 2'd0);
  assign m1 = (mode == 2'd1);
  assign m2 = (mode == 2'd2);

  // ---------------- issue ----------------
  logic [12:0] icnt;
  logic [9:0]  j;
  logic [2:0]  pi;            // index into the polynomial sequence
  logic [2:0]  pc;            // current polynomial
  logic        kz2;           // current polynomial is a z2 polynomial
  logic        y_av, w_av, y_pop, w_pop, iss, en, frz;
  logic [127:0] y_word, w_word;
  logic        hbf_full, hbf_empty, hf_full, hf_empty, lbf_full, lbf_empty;
  logic [7:0]  fill;
  logic        gv;
  logic [17:0] yseq, wseq;

  assign yseq = f_pseq(mode);
  assign wseq = m0 ? 18'd0 : 18'd1;      // W polynomials K-1 .. 0
  assign pc   = yseq[3*pi +: 3];
  assign kz2  = m0 ? (pc >= 3'd2) : (pc >= 3'd3);

  assign frz    = hbf_full | hf_full | lbf_full | fill[7] | fill[6];   // fill >= 64
  assign en     = !frz;
  assign iss    = go && en && (icnt != 13'd0) && cs_avail && y_av && (w_av || !kz2);
  assign cs_pop = iss;
  assign y_pop  = iss && (j[1:0] == 2'd0);
  assign w_pop  = y_pop && kz2;

  fin_fetch #(.W(128)) u_fy (
    .clk, .rst_n, .clr, .init,
    .seq(yseq), .np(m0 ? 3'd3 : 3'd5), .nw(m2 ? 9'd256 : 9'd128),
    .run(go), .req(y_req), .gnt(y_req), .rpoly(y_poly), .raddr(y_addr), .rdata(y_rdata),
    .avail(y_av), .data(y_word), .pop(y_pop));

  fin_fetch #(.W(128)) u_fw (
    .clk, .rst_n, .clr, .init,
    .seq(wseq), .np(m0 ? 3'd1 : 3'd2), .nw(m2 ? 9'd256 : 9'd128),
    .run(go), .req(w_req), .gnt(w_req), .rpoly(w_poly), .raddr(w_addr), .rdata(w_rdata),
    .avail(w_av), .data(w_word), .pop(w_pop));

  // ---------------- pipeline ----------------
  // S1: cs, y, w   S2: r = round(z), y*cs, cs^2   S3: a = freeze(r)
  // S4: compressor inputs (z1: a, -; z2: w, freeze(w - a + cb); cc item)   S5/S6: fin_cmp x2
  // S6: hb / h push   S7: LowBits digits
  logic        v1, v2, v3, v4, v5, v6, v7;
  logic        z1, z2_, z3, z4, z5, z6;          // coefficient belongs to a z2 polynomial
  logic        k4, k5, k6;                       // compress-check items
  logic        gs1, gs2, gs3, gs4, gs5, gs6, gs7;
  logic        ge1, ge2, ge3, ge4, ge5, ge6, ge7;
  logic signed [8:0]  cs1;
  logic signed [31:0] y1;
  logic [17:0] w1, w2, w3;
  logic [9:0]  j1;
  logic        p01, cb2, cb3;
  logic signed [17:0] r2;
  logic signed [40:0] prod2;
  logic [16:0] sq2;
  logic [17:0] a3, x4, a4;
  logic [9:0]  ua6, ub6;
  logic signed [8:0] low6;
  logic [4:0]  x1_7;
  logic [3:0]  x2_7;
  logic [7:0]  by7;

  // S1 -> S2
  logic signed [8:0]  csn;
  logic signed [31:0] yr;
  logic signed [17:0] r_c, csx;
  assign csx = cs1;
  assign csn = neg ? -cs1 : cs1;
  assign yr  = y1 + 32'sd8192;
  assign r_c = yr[31:14] + 18'(csn);

  // S3 -> S4
  logic signed [19:0] xa;
  logic [17:0] b_c, ccw1;
  // w, a in [0,q), cb in {0,1}  =>  xa in [-q+1, q]
  assign xa   = $signed({2'b0, w3}) - $signed({2'b0, a3}) + $signed({19'd0, cb3});
  assign b_c  = xa[19] ? 18'(xa + $signed({2'b0, f_q(mode)})) :
                (xa[17:0] == f_q(mode)) ? 18'd0 : xa[17:0];
  assign ccw1 = neg ? cc_w : ((cc_w == f_q(mode) - 18'd1) ? 18'd0 : cc_w + 18'd1);

  // S6 -> S7 (LowBits digits: x' = low + offset, x1 = x' / base, x2 = x' % base)
  logic [8:0]  xs_c;
  assign xs_c = 9'(low6 + (m0 ? 9'sd64 : 9'sd128));

  fin_cmp u_ca (.clk, .en, .mode, .a(x4), .u(ua6), .low(low6));
  fin_cmp u_cb (.clk, .en, .mode, .a(a4), .u(ub6), .low());

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      {v1, v2, v3, v4, v5, v6, v7} <= '0;
      {k4, k5, k6} <= '0;
      icnt <= '0; j <= '0; pi <= '0;
    end else if (clr) begin
      {v1, v2, v3, v4, v5, v6, v7} <= '0;
      {k4, k5, k6} <= '0;
      icnt <= '0;
    end else if (init) begin
      {v1, v2, v3, v4, v5, v6, v7} <= '0;
      {k4, k5, k6} <= '0;
      icnt <= m0 ? 13'd1536 : m1 ? 13'd2560 : 13'd5120;
      j    <= m2 ? 10'd1023 : 10'd511;
      pi   <= '0;
    end else begin
      if (iss) begin
        icnt <= icnt - 13'd1;
        if (j == 10'd0) begin
          j  <= m2 ? 10'd1023 : 10'd511;
          pi <= pi + 3'd1;
        end else j <= j - 10'd1;
      end
      if (en) begin
        v1 <= iss; v2 <= v1; v3 <= v2; v4 <= v3 && !cc_v; v5 <= v4; v6 <= v5; v7 <= v6 && !z6;
        k4 <= cc_v; k5 <= k4; k6 <= k5;
      end
    end
  end

  always_ff @(posedge clk) begin
    if (en) begin
      cs1   <= cs;
      y1    <= y_word[32*j[1:0] +: 32];
      w1    <= w_word[32*j[1:0] +: 18];
      j1    <= j;
      z1    <= kz2;
      p01   <= kz2 && (m0 ? (pc == 3'd2) : (pc == 3'd3));
      gs1   <= (j[2:0] == 3'd7);
      ge1   <= (j[2:0] == 3'd0);
      r2    <= r_c;
      prod2 <= y1 * cs1;
      sq2   <= 17'(csx * csx);
      w2    <= w1;
      cb2   <= p01 && !neg && c_vec[j1];
      z2_   <= z1; gs2 <= gs1; ge2 <= ge1;
      a3    <= f_freeze(20'(r2), mode);
      w3    <= w2;
      cb3   <= cb2;
      z3    <= z2_; gs3 <= gs2; ge3 <= ge2;
      x4    <= cc_v ? cc_w : (z3 ? w3 : a3);
      a4    <= cc_v ? ccw1 : b_c;
      z4    <= z3; gs4 <= gs3; ge4 <= ge3;
      z5    <= z4; gs5 <= gs4; ge5 <= ge4;
      z6    <= z5; gs6 <= gs5; ge6 <= ge5;
      x1_7  <= m0 ? 5'(xs_c >> 3) : 5'(xs_c >> 4);
      x2_7  <= m0 ? {1'b0, xs_c[2:0]} : xs_c[3:0];
      by7   <= xs_c[7:0];
      gs7   <= gs6; ge7 <= ge6;
    end
  end

  // ---------------- norm accumulation (S2 -> S3) ----------------
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      pacc <= '0; c2acc <= '0;
    end else if (clr || init) begin
      pacc <= '0; c2acc <= '0;
    end else if (en && v2) begin
      pacc  <= pacc + 56'(prod2);
      c2acc <= c2acc + {14'd0, sq2};
    end
  end

  generate
    if (YSQ_INT) begin : g_ysq
      logic signed [31:0] hh2;
      logic signed [32:0] hl2;
      logic [31:0]        ll2;
      logic [63:0]        ysq3;
      always_ff @(posedge clk) begin
        if (en) begin
          hh2  <= $signed(y1[31:16]) * $signed(y1[31:16]);
          hl2  <= $signed(y1[31:16]) * $signed({1'b0, y1[15:0]});
          ll2  <= y1[15:0] * y1[15:0];
          ysq3 <= {hh2, 32'd0} + (64'(hl2) <<< 17) + {32'd0, ll2};
        end
      end
      always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)              y2acc <= '0;
        else if (clr || init)    y2acc <= '0;
        else if (en && v3)       y2acc <= y2acc + ysq3;
      end
    end else begin : g_noysq
      assign y2acc = '0;
    end
  endgenerate

  // ---------------- compress check result ----------------
  assign cc_res_v = en && k6;
  assign cc_eq    = (ua6 == ub6);

  // ---------------- symbols ----------------
  fin_fifo2 #(.W(10)) u_hbf (
    .clk, .rst_n, .clr(clr | init), .push(en && v6 && !z6), .din(ua6),
    .full(hbf_full), .empty(hbf_empty), .out_valid(hb_valid), .out_ready(hb_ready), .dout(hb_val));

  fin_fifo2 #(.W(11)) u_hf (
    .clk, .rst_n, .clr(clr | init), .push(en && v6 && z6), .din(11'({1'b0, ua6} - {1'b0, ub6})),
    .full(hf_full), .empty(hf_empty), .out_valid(h_valid), .out_ready(h_ready), .dout(h_val));

  // ---------------- LowBits group assembly (S7 -> group regs) ----------------
  logic [32:0] b17;
  logic [28:0] pw;
  logic [63:0] lr;
  logic [33:0] b17p;
  assign b17p = x1_7 * pw;

  always_ff @(posedge clk) begin
    if (en && v7) begin
      if (gs7) begin
        b17 <= {28'd0, x1_7};
        pw  <= 29'd17;
      end else begin
        b17 <= b17 + 33'(b17p);
        pw  <= (pw << 4) + pw;
      end
      if (m0)      lr[23:0] <= {lr[20:0], x2_7[2:0]};
      else if (m1) lr[31:0] <= {lr[27:0], x2_7};
      else         lr       <= {lr[55:0], by7};
    end
  end

  // ---------------- top-down bit packer ----------------
  logic [127:0] pk, gal, pkm;
  logic [7:0]   len, fm;
  logic         lb_push;
  logic [63:0]  lb_din;
  logic [9:0]   lba;

  always_comb begin
    if (m0)      gal = {b17, lr[23:0], 71'd0};
    else if (m1) gal = {b17, lr[31:0], 63'd0};
    else         gal = {lr, 64'd0};
    len = m0 ? 8'd57 : m1 ? 8'd65 : 8'd64;
    pkm = pk | (gal >> fill[6:0]);
    fm  = fill + len;
    lb_push = 1'b0;
    lb_din  = pk[127:64];
    if (fill >= 8'd64) begin
      lb_push = !lbf_full;
      lb_din  = pk[127:64];
    end else if (gv) begin
      lb_push = (fm >= 8'd64) && !lbf_full;
      lb_din  = pkm[127:64];
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      fill <= '0; gv <= 1'b0; lba <= '0;
    end else if (clr) begin
      fill <= '0; gv <= 1'b0;
    end else if (init) begin
      fill <= '0; gv <= 1'b0;
      lba  <= m0 ? 10'd113 : m1 ? 10'd194 : 10'd383;   // L*LBW - 1
    end else begin
      if (fill >= 8'd64) begin
        if (!lbf_full) fill <= fill - 8'd64;
      end else if (gv) begin
        gv   <= 1'b0;
        fill <= lb_push ? fm - 8'd64 : fm;
      end
      if (en && v7 && ge7) gv <= 1'b1;
      if (lb_push) lba <= lba - 10'd1;
    end
  end

  always_ff @(posedge clk) begin
    if (fill >= 8'd64) begin
      if (!lbf_full) pk <= pk << 64;
    end else if (gv) begin
      pk <= lb_push ? (pkm << 64) : pkm;
    end
    if (init) pk <= '0;
  end

  fin_fifo2 #(.W(74)) u_lbf (
    .clk, .rst_n, .clr(clr | init), .push(lb_push), .din({lba, lb_din}),
    .full(lbf_full), .empty(lbf_empty), .out_valid(lb_valid), .out_ready(lb_ready),
    .dout({lb_addr, lb_data}));

  assign done = (icnt == 13'd0) && !(v1 | v2 | v3 | v4 | v5 | v6 | v7) && !gv &&
                (fill == 8'd0) && hbf_empty && hf_empty && lbf_empty;
endmodule
