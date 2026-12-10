// fp_unit: final pass after INTT_OUT of row i (4 coefficients in [0,q) per beat, natural order).
//  Sign   (vmode=0): w = freeze(intt + round(y2_i)) -> W pool (row i), HighBits(w) packed as
//                    poly_pack_highbits -> byte stream (challenge message prefix).
//  Verify (vmode=1): t = freeze(intt + c_j*HALF_Q*[i==0]), w1 = compress(t) + h_i  packed as
//                    poly_pack_compressed (low D bits) -> byte stream.
// 1 beat/cycle; side data (y2 word or 4 h values) is prefetched through a 2-entry queue.
module fp_unit
  import fin_pkg::*;
(
  input  logic          clk,
  input  logic          rst_n,
  input  logic          abort,
  input  logic          start,
  input  logic [1:0]    mode,
  input  logic          vmode,
  input  logic          row,
  output logic          busy,
  output logic          done,
  // INTT_OUT stream
  input  logic          in_valid,
  output logic          in_ready,
  input  logic [71:0]   in_data,
  // Y pool read (Sign)
  output logic          y_ce,
  output logic [2:0]    y_poly,
  output logic [7:0]    y_addr,
  input  logic [127:0]  y_rdata,
  // W pool write (Sign)
  output logic          w_we,
  output logic [0:0]    w_poly,
  output logic [7:0]    w_addr,
  output logic [127:0]  w_wdata,
  // Verify side inputs
  input  logic [1023:0] c_vec,
  output logic          hb_rd_en,
  output logic [8:0]    hb_rd_addr,
  input  logic [43:0]   hb_rd_data,
  // packed byte stream
  output logic          hbo_valid,
  input  logic          hbo_ready,
  output logic [63:0]   hbo_data,
  output logic [3:0]    hbo_nbytes
);
  logic       act, vm, rw;
  logic [1:0] md;
  logic       m0, m2, d9;
  assign m0 = (md == 2'd0);
  assign m2 = (md == 2'd2);
  assign d9 = f_d9(md);
  assign busy = act;

  // ---------------- side-data prefetch ----------------
  logic [8:0]   ra;           // next word to read
  logic [8:0]   nwords;
  logic         rd, pend;
  logic [3:0]   cb_rd, cb_p;
  logic [131:0] q0, q1;       // {cbits, data}
  logic [1:0]   qc;
  logic         pop, frz, en;
  logic [8:0]   acnt;         // beats accepted
  logic [131:0] arrive;

  assign nwords = m2 ? 9'd256 : 9'd128;
  assign pop    = in_valid && in_ready;
  assign rd     = act && (ra != nwords) && ({1'b0, qc} + {1'b0, pend} - {1'b0, pop} < 3'd2);
  assign y_ce   = rd && !vm;
  assign y_poly = m0 ? {2'd1, rw} : {2'd1, rw} + 3'd1;      // y2_i = poly L+i
  assign y_addr = ra[7:0];
  assign hb_rd_en   = rd && vm;
  assign hb_rd_addr = m2 ? {rw, ra[7:0]} : {1'b0, rw, ra[6:0]};
  assign cb_rd  = (vm && !rw) ? c_vec[4*ra[7:0] +: 4] : 4'd0;
  assign arrive = {cb_p, vm ? {84'd0, hb_rd_data} : y_rdata};

  assign in_ready = act && en && (qc != 2'd0) && (acnt != nwords);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ra <= '0; pend <= 1'b0; qc <= '0; acnt <= '0;
    end else if (abort || (start && !act)) begin
      ra <= '0; pend <= 1'b0; qc <= '0; acnt <= '0;
    end else begin
      pend <= rd;
      if (rd) ra <= ra + 9'd1;
      if (pop) acnt <= acnt + 9'd1;
      qc <= qc + {1'b0, pend} - {1'b0, pop};
    end
  end

  always_ff @(posedge clk) begin
    if (rd) cb_p <= cb_rd;
    case ({pend, pop})
      2'b10: begin if (qc == 2'd0) q0 <= arrive; else q1 <= arrive; end
      2'b01: q0 <= q1;
      2'b11: begin if (qc == 2'd1) q0 <= arrive; else begin q0 <= q1; q1 <= arrive; end end
      default: ;
    endcase
  end

  // ---------------- pipeline ----------------
  logic        v1, v2, v3, v4;
  logic [17:0] in1 [4];
  logic [131:0] sd1;
  logic [7:0]  a1, a2;
  logic [17:0] w2 [4];
  logic [43:0] h2, h3, h4;
  logic [9:0]  u4 [4];
  logic        par2, par3, par4;
  logic [17:0] w_c [4];

  always_comb begin
    for (int k = 0; k < 4; k++) begin
      logic signed [31:0] y, yr;
      logic signed [19:0] s;
      y  = sd1[32*k +: 32];
      yr = y + 32'sd8192;
      if (!vm) s = $signed({2'b0, in1[k]}) + 20'($signed(yr[31:14]));
      else     s = $signed({2'b0, in1[k]}) + (sd1[128+k] ? $signed({2'b0, f_halfq(md)}) : 20'sd0);
      w_c[k] = f_freeze(s, md);
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) {v1, v2, v3, v4} <= '0;
    else if (abort || (start && !act)) {v1, v2, v3, v4} <= '0;
    else if (en) begin
      v1 <= pop; v2 <= v1; v3 <= v2; v4 <= v3;
    end
  end

  always_ff @(posedge clk) begin
    if (en) begin
      for (int k = 0; k < 4; k++) in1[k] <= in_data[18*k +: 18];
      sd1  <= q0;
      a1   <= acnt[7:0];
      for (int k = 0; k < 4; k++) w2[k] <= w_c[k];
      a2   <= a1;
      par2 <= a1[0];
      h2   <= sd1[43:0];
      h3 <= h2; h4 <= h3;
      par3 <= par2; par4 <= par3;
    end
  end

  // W write (Sign) from stage 2
  assign w_we    = v2 && en && !vm;
  assign w_poly  = rw;
  assign w_addr  = a2;
  assign w_wdata = {14'd0, w2[3], 14'd0, w2[2], 14'd0, w2[1], 14'd0, w2[0]};

  genvar g;
  generate
    for (g = 0; g < 4; g++) begin : g_cmp
      fin_cmp u_c (.clk, .en, .mode(md), .a(w2[g]), .u(u4[g]), .low());
    end
  endgenerate

  // stage 4: values and byte packing
  logic [9:0]  val [4];
  logic [39:0] bits40;
  logic [35:0] bits36;
  logic [3:0]  lo;            // D=9 leftover bits after an even beat
  logic [63:0] ob_d;
  logic [3:0]  ob_n;
  always_comb begin
    for (int k = 0; k < 4; k++) begin
      logic [10:0] t;
      t = vm ? ({1'b0, u4[k]} + h4[11*k +: 11]) : {1'b0, u4[k]};
      val[k] = d9 ? {1'b0, t[8:0]} : t[9:0];
    end
    bits40 = {val[3], val[2], val[1], val[0]};
    bits36 = {val[3][8:0], val[2][8:0], val[1][8:0], val[0][8:0]};
    if (!d9) begin
      ob_d = {24'd0, bits40};
      ob_n = 4'd5;
    end else if (!par4) begin
      ob_d = {32'd0, bits36[31:0]};
      ob_n = 4'd4;
    end else begin
      ob_d = {24'd0, bits36, lo};
      ob_n = 4'd5;
    end
  end

  always_ff @(posedge clk) begin
    if (en && v4 && d9 && !par4) lo <= bits36[35:32];
  end

  logic of_full, of_empty;
  fin_fifo2 #(.W(68)) u_of (
    .clk, .rst_n, .clr(abort || (start && !act)), .push(en && v4), .din({ob_n, ob_d}),
    .full(of_full), .empty(of_empty), .out_valid(hbo_valid), .out_ready(hbo_ready),
    .dout({hbo_nbytes, hbo_data}));
  assign frz = of_full;
  assign en  = !frz;

  // control
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      act <= 1'b0; done <= 1'b0; vm <= 1'b0; rw <= 1'b0; md <= '0;
    end else if (abort) begin
      act <= 1'b0; done <= 1'b0;
    end else begin
      done <= 1'b0;
      if (start && !act) begin
        act <= 1'b1; vm <= vmode; rw <= row; md <= mode;
      end else if (act && acnt == nwords && !(v1 | v2 | v3 | v4) && of_empty) begin
        act  <= 1'b0;
        done <= 1'b1;
      end
    end
  end
endmodule
