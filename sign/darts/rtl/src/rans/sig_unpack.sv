// Verify front end: unpack_sig + polyvecl_compose.
//   sig_unpack_logic : all logic, h-buffer SRAM ports exposed (module-level synthesis)
//   sig_unpack       : logic + the two h-buffer SRAMs (one 256x32 macro per h row)
// Read ports (3, words relative to the signature start, words delivered in order):
//   rd0 : c + LowBits(z1)                      words [0, S0/8)
//   rd1 : length word, then the Enc(hb) words, then the zero-padding words
//   rd2 : Enc(h) words
module sig_unpack_logic import rans_tab_pkg::*; (
  input  logic          clk,
  input  logic          rst_n,
  input  logic          abort,
  input  logic          start,
  input  logic [1:0]    mode,
  // read ports
  output logic          rd0_start, output logic [9:0] rd0_word, output logic [9:0] rd0_count,
  input  logic          rd0_valid, output logic rd0_ready, input logic [63:0] rd0_data,
  output logic          rd1_start, output logic [9:0] rd1_word, output logic [9:0] rd1_count,
  input  logic          rd1_valid, output logic rd1_ready, input logic [63:0] rd1_data,
  output logic          rd2_start, output logic [9:0] rd2_word, output logic [9:0] rd2_count,
  input  logic          rd2_valid, output logic rd2_ready, input logic [63:0] rd2_data,
  // outputs
  output logic [1023:0] c_vec,
  output logic          c_valid,
  output logic          z_valid,
  input  logic          z_ready,
  output logic [127:0]  z_data,
  input  logic          hb_rd_en,
  input  logic [8:0]    hb_rd_addr,
  output logic [43:0]   hb_rd_data,
  output logic [1:0]    h_row_ready,
  output logic          busy,
  output logic          done,
  output logic          fail,
  // h buffer SRAMs (row 0 / row 1), 256 x 32, 4 symbol indices of 7 bits per word
  output logic          hm0_ce, hm0_we, output logic [7:0] hm0_addr, output logic [31:0] hm0_wdata, input logic [31:0] hm0_rdata,
  output logic          hm1_ce, hm1_we, output logic [7:0] hm1_addr, output logic [31:0] hm1_wdata, input logic [31:0] hm1_rdata
);
  logic [1:0] md;
  wire clr = start | abort;

  // ---------------- per-mode constants ----------------
  logic [9:0]  s0w, ncw;           // S0/8, N/64
  logic [11:0] nhb, nh;            // L*N, K*N
  logic [11:0] bhb, bh, emax;      // BASE_ENC_HB_Z1, BASE_ENC_H, CRYPTO_SIGNATUREBYTES - S0 - 2
  logic [9:0]  zbeats;             // L*N/4
  logic [8:0]  rowg;               // N/4 (groups per h row)
  always_comb begin
    case (md)
      2'd0:    begin s0w = 10'd122; ncw = 10'd8;  nhb = 12'd1024; nh = 12'd512;  bhb = 12'd220;  bh = 12'd80;   emax = 12'd471;  zbeats = 10'd256; rowg = 9'd128; end
      2'd1:    begin s0w = 10'd203; ncw = 10'd8;  nhb = 12'd1536; nh = 12'd1024; bhb = 12'd400;  bh = 12'd300;  emax = 12'd863;  zbeats = 10'd384; rowg = 9'd128; end
      default: begin s0w = 10'd400; ncw = 10'd16; nhb = 12'd3072; nh = 12'd2048; bhb = 12'd1500; bh = 12'd1000; emax = 12'd2649; zbeats = 10'd768; rowg = 9'd256; end
    endcase
  end

  // ---------------- control state ----------------
  localparam logic [1:0] U_IDLE = 2'd0, U_LEN = 2'd1, U_RUN = 2'd2, U_END = 2'd3;
  localparam logic [1:0] P1_LEN = 2'd0, P1_HB = 2'd1, P1_PAD = 2'd2, P1_NONE = 2'd3;
  logic [1:0]  us, p1ph;
  logic        fail_r, hb_ok, h_ok, pad_ok, hb_fin, h_fin;
  logic [9:0]  p0left, p1left, p2left, w0cnt, zcnt, pw;    // pw: tail-relative word of the next pad word
  logic [11:0] shb, sh;                                    // stream sizes
  logic [11:0] l_hb_r, l_h_r;                              // registered sizes
  logic        dec_go;

  // length word -> sizes and size check
  wire [11:0] l_hb  = {4'd0, rd1_data[7:0]}  + bhb;
  wire [11:0] l_h   = {4'd0, rd1_data[15:8]} + bh;
  wire        l_bad = ({1'b0, l_hb} + {1'b0, l_h}) > {1'b0, emax};
  wire        len_acc = (us == U_LEN) && (p1ph == P1_LEN) && rd1_valid && rd1_ready;

  // stream geometry (tail-relative bytes: hb at 2, h at 2+shb, pad at 2+shb+sh, end emax+2)
  wire [11:0] h0b   = 12'd2 + shb;
  wire [11:0] hendb = h0b + sh;                // first pad byte
  wire [11:0] relend = emax + 12'd2;
  wire [11:0] hlast = hendb - 12'd1;
  wire [11:0] rlast = relend - 12'd1;

  // ---------------- port 0: c then LowBits ----------------
  logic lb_wr, lb_ov, lb_ordy;
  logic [8:0] lb_val;
  wire  p0_c = (w0cnt < ncw);
  assign rd0_ready = p0_c | lb_wr;
  wire  p0_acc = rd0_valid & rd0_ready;
  lb_unpack u_lb (
    .clk, .rst_n, .clr, .mode(md), .drain(fail_r),
    .w_valid(rd0_valid & ~p0_c), .w_ready(lb_wr), .w_data(rd0_data),
    .o_valid(lb_ov), .o_ready(lb_ordy), .o_val(lb_val));

  // ---------------- hb decoder ----------------
  logic [2:0]  hbq_n;
  logic        hb_sv, hb_done, hb_fail, hb_wrdy;
  logic [6:0]  hb_sym;
  wire  hb_drain = fail_r | hb_fin;
  rans_dec_core #(.ST(1'b0), .TWO(1'b0)) u_dhb (
    .clk, .rst_n, .clr, .mode(md), .start(dec_go), .size(l_hb_r), .off(3'd2), .nsym(nhb), .drain(hb_drain),
    .w_valid(rd1_valid & (p1ph == P1_HB)), .w_ready(hb_wrdy), .w_data(rd1_data),
    .hold(hbq_n >= 3'd3), .sym_valid(hb_sv), .sym(hb_sym), .done(hb_done), .fail(hb_fail));
  assign shb = l_hb_r;
  assign sh  = l_h_r;

  // ---------------- h decoder ----------------
  logic       h_sv, h_done, h_fail, h_wrdy;
  logic [6:0] h_sym;
  wire  h_drain = fail_r | h_fin;
  rans_dec_core #(.ST(1'b1), .TWO(1'b1)) u_dh (
    .clk, .rst_n, .clr, .mode(md), .start(dec_go), .size(l_h_r), .off(h0b[2:0]), .nsym(nh), .drain(h_drain),
    .w_valid(rd2_valid), .w_ready(h_wrdy), .w_data(rd2_data),
    .hold(1'b0), .sym_valid(h_sv), .sym(h_sym), .done(h_done), .fail(h_fail));

  assign rd1_ready = (p1ph == P1_LEN) ? 1'b1 : (p1ph == P1_HB) ? hb_wrdy : 1'b1;
  assign rd2_ready = h_wrdy;
  wire p1_acc = rd1_valid & rd1_ready;
  wire p2_acc = rd2_valid & rd2_ready;

  // ---------------- padding check (rd1 after the hb words) ----------------
  logic [7:0] padm;
  always_comb begin
    for (int j = 0; j < 8; j++) begin
      padm[j] = ({pw, 3'(j)} >= {1'b0, hendb}) && ({pw, 3'(j)} < {1'b0, relend});
    end
  end
  logic pad_nz;
  always_comb begin
    pad_nz = 1'b0;
    for (int j = 0; j < 8; j++) if (padm[j] && rd1_data[8*j +: 8] != 8'd0) pad_nz = 1'b1;
  end
  wire pad_acc = (p1ph == P1_PAD) && p1_acc;

  // ---------------- hb values and compose ----------------
  logic [9:0] hbq [4];
  logic [1:0] hbq_r, hbq_w;
  wire  [6:0] hp  = 7'(hb_pos_start(md));
  wire  [9:0] hbv_in = (hb_sym < hp) ? {3'd0, hb_sym} : 10'({3'd0, hb_sym} - {3'd0, hp} + 10'(hb_pos(md)));
  logic       zv;
  logic [1:0] zl;
  logic [95:0] zacc;
  wire  cmp_go = (hbq_n != 3'd0) && lb_ov && !fail_r && ((zl != 2'd3) || !zv || z_ready);
  assign lb_ordy = cmp_go;
  wire  [9:0] hbh = hbq[hbq_r];
  // decompress: (hb*Q + 2^(D-1)) >> D
  logic [27:0] hq;
  logic [17:0] dmid;
  always_comb begin
    case (md)
      2'd0:    begin hq = 28'(hbh) * 28'd130817; dmid = 18'((hq + 28'd512) >> 10); end
      2'd1:    begin hq = 28'(hbh) * 28'd130817; dmid = 18'((hq + 28'd256) >> 9);  end
      default: begin hq = 28'(hbh) * 28'd260609; dmid = 18'((hq + 28'd512) >> 10); end
    endcase
  end
  wire [31:0] z1 = {14'd0, dmid} + {{23{lb_val[8]}}, lb_val};
  assign z_valid = zv & ~fail_r;

  // ---------------- h buffer write ----------------
  logic [20:0] hasm;
  logic [1:0]  hal;
  logic [8:0]  hgrp;
  wire  hw   = h_sv && (hal == 2'd3);
  wire  hrow = (md == 2'd2) ? hgrp[8] : hgrp[7];
  wire [7:0] hwa = (md == 2'd2) ? hgrp[7:0] : {1'b0, hgrp[6:0]};
  wire [31:0] hwd = {4'd0, h_sym, hasm};
  // reads (row selected by the group index)
  wire  rrow = (md == 2'd2) ? hb_rd_addr[8] : hb_rd_addr[7];
  wire [7:0] rra = (md == 2'd2) ? hb_rd_addr[7:0] : {1'b0, hb_rd_addr[6:0]};
  assign hm0_ce    = (hw & ~hrow) | (hb_rd_en & ~rrow);
  assign hm0_we    = hw & ~hrow;
  assign hm0_addr  = (hw & ~hrow) ? hwa : rra;
  assign hm0_wdata = hwd;
  assign hm1_ce    = (hw & hrow) | (hb_rd_en & rrow);
  assign hm1_we    = hw & hrow;
  assign hm1_addr  = (hw & hrow) ? hwa : rra;
  assign hm1_wdata = hwd;
  logic rsel;
  wire [27:0] hr = rsel ? hm1_rdata[27:0] : hm0_rdata[27:0];
  always_comb begin
    int c, ng, ps, ns, pst, e;
    c = h_center(md); ng = h_neg(md); ps = h_pos(md); ns = h_neg_start(md); pst = h_pos_start(md); e = h_edge(md);
    for (int j = 0; j < 4; j++) begin
      int s, v;
      s = {25'd0, hr[7*j +: 7]};
      if (s <= 2*c)       v = s - c;
      else if (s < ns + e) v = s - ns - ng;
      else                v = s - pst + ps;
      hb_rd_data[11*j +: 11] = 11'(v);
    end
  end

  // ---------------- sequential ----------------
  assign busy = (us != U_IDLE);
  assign fail = fail_r;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      md <= '0; us <= U_IDLE; p1ph <= P1_NONE; fail_r <= 1'b0; hb_ok <= 1'b0; h_ok <= 1'b0; pad_ok <= 1'b0;
      hb_fin <= 1'b0; h_fin <= 1'b0; p0left <= '0; p1left <= '0; p2left <= '0; w0cnt <= '0; zcnt <= '0;
      dec_go <= 1'b0; rd0_start <= 1'b0; rd1_start <= 1'b0; rd2_start <= 1'b0; done <= 1'b0; c_valid <= 1'b0;
      hbq_n <= '0; hbq_r <= '0; hbq_w <= '0; zv <= 1'b0; zl <= '0; hal <= '0; hgrp <= '0; h_row_ready <= '0;
    end else if (clr) begin
      if (start) md <= mode;
      us <= start ? U_LEN : U_IDLE; p1ph <= start ? P1_LEN : P1_NONE;
      fail_r <= 1'b0; hb_ok <= 1'b0; h_ok <= 1'b0; pad_ok <= 1'b0;
      hb_fin <= 1'b0; h_fin <= 1'b0; p0left <= '0; p1left <= '0; p2left <= '0; w0cnt <= '0; zcnt <= '0;
      dec_go <= 1'b0; rd0_start <= start; rd1_start <= start; rd2_start <= 1'b0; done <= 1'b0; c_valid <= 1'b0;
      hbq_n <= '0; hbq_r <= '0; hbq_w <= '0; zv <= 1'b0; zl <= '0; hal <= '0; hgrp <= '0; h_row_ready <= '0;
    end else begin
      rd0_start <= 1'b0; rd1_start <= 1'b0; rd2_start <= 1'b0; dec_go <= 1'b0; done <= 1'b0;
      // port bookkeeping (counts loaded in the cycle of the start pulse)
      if (rd0_start) p0left <= rd0_count; else if (p0_acc) p0left <= p0left - 1'b1;
      if (rd1_start) p1left <= rd1_count; else if (p1_acc) p1left <= p1left - 1'b1;
      if (rd2_start) p2left <= rd2_count; else if (p2_acc) p2left <= p2left - 1'b1;
      if (p0_acc) begin
        w0cnt <= w0cnt + 1'b1;
        if (w0cnt == ncw - 10'd1) c_valid <= 1'b1;
      end
      // length word
      if (len_acc) begin
        if (l_bad) begin
          fail_r <= 1'b1; p1ph <= P1_NONE; us <= U_END;
        end else begin
          p1ph <= P1_HB; us <= U_RUN; dec_go <= 1'b1;
          rd1_start <= 1'b1; rd2_start <= 1'b1;
        end
      end
      // hb words done -> padding words
      if (p1ph == P1_HB && !rd1_start && p1left == 10'd0) begin
        if (hendb < relend && !fail_r) begin
          p1ph <= P1_PAD; rd1_start <= 1'b1;
        end else begin
          p1ph <= P1_NONE; pad_ok <= 1'b1;
        end
      end
      if (pad_acc) begin
        if (pad_nz) fail_r <= 1'b1;
        if (p1left == 10'd1) begin pad_ok <= 1'b1; p1ph <= P1_NONE; end
      end
      // decoders
      if (hb_done) begin hb_fin <= 1'b1; if (hb_fail) fail_r <= 1'b1; else hb_ok <= 1'b1; end
      if (h_done)  begin h_fin  <= 1'b1; if (h_fail)  fail_r <= 1'b1; else h_ok  <= 1'b1; end
      // hb queue
      hbq_n <= hbq_n + {2'd0, hb_sv} - {2'd0, cmp_go};
      if (hb_sv)  hbq_w <= hbq_w + 1'b1;
      if (cmp_go) hbq_r <= hbq_r + 1'b1;
      // z beats
      if (cmp_go) zl <= zl + 1'b1;
      if (cmp_go && zl == 2'd3) begin zv <= 1'b1; zcnt <= zcnt + 1'b1; end
      else if (zv && z_ready) zv <= 1'b0;
      // h buffer
      if (h_sv) begin
        hal <= hal + 1'b1;
        if (hal == 2'd3) begin
          hgrp <= hgrp + 1'b1;
          if (hgrp == rowg - 9'd1)            h_row_ready[0] <= 1'b1;
          if (hgrp == {rowg[7:0], 1'b0} - 9'd1) h_row_ready[1] <= 1'b1;
        end
      end
      // completion
      if (us == U_RUN && fail_r) us <= U_END;
      if (us == U_RUN && hb_ok && h_ok && pad_ok && zcnt == zbeats && !zv &&
          p0left == 10'd0 && p1left == 10'd0 && p2left == 10'd0 && !rd1_start) begin
        us <= U_IDLE; done <= 1'b1;
      end
      if (us == U_END && p0left == 10'd0 && p1left == 10'd0 && p2left == 10'd0 &&
          !rd0_start && !rd1_start && !rd2_start && !dec_go) begin
        us <= U_IDLE; done <= 1'b1;
      end
    end
  end

  // port start parameters
  always_ff @(posedge clk) begin
    if (start) begin
      rd0_word <= 10'd0;      rd0_count <= s0w_m(mode);
      rd1_word <= s0w_m(mode); rd1_count <= 10'd1;
    end else if (len_acc && !l_bad) begin
      // hb: tail bytes [2, 2+size_hb) ; h: [2+size_hb, 2+size_hb+size_h)
      rd1_word  <= s0w;
      rd1_count <= 10'((l_hb + 12'd1) >> 3) + 10'd1;
      rd2_word  <= s0w + 10'((l_hb + 12'd2) >> 3);
      rd2_count <= 10'((l_hb + l_h + 12'd1) >> 3) - 10'((l_hb + 12'd2) >> 3) + 10'd1;
    end else if (p1ph == P1_HB && !rd1_start && p1left == 10'd0 && !fail_r) begin
      rd1_word  <= s0w + {1'b0, hendb[11:3]};
      rd1_count <= {1'b0, rlast[11:3]} - {1'b0, hendb[11:3]} + 10'd1;
    end
    if (len_acc) begin l_hb_r <= l_hb; l_h_r <= l_h; end
    if (rd1_start && p1ph == P1_PAD) pw <= {1'b0, hendb[11:3]};
    else if (pad_acc) pw <= pw + 1'b1;
    if (p0_acc && p0_c) begin
      c_vec[64*w0cnt[3:0] +: 64] <= rd0_data;
      if (ncw == 10'd8) c_vec[64*(w0cnt[3:0] + 4'd8) +: 64] <= '0;
    end
    if (hb_sv) hbq[hbq_w] <= hbv_in;
    if (cmp_go) begin
      case (zl)
        2'd0: zacc[31:0]  <= z1;
        2'd1: zacc[63:32] <= z1;
        2'd2: zacc[95:64] <= z1;
        default: z_data <= {z1, zacc};
      endcase
    end
    if (h_sv) begin
      case (hal)
        2'd0: hasm[6:0]   <= h_sym;
        2'd1: hasm[13:7]  <= h_sym;
        2'd2: hasm[20:14] <= h_sym;
        default: ;
      endcase
    end
    if (hb_rd_en) rsel <= rrow;
  end

  function automatic logic [9:0] s0w_m(input logic [1:0] m);
    case (m) 2'd0: return 10'd122; 2'd1: return 10'd203; default: return 10'd400; endcase
  endfunction
endmodule

module sig_unpack (
  input  logic          clk,
  input  logic          rst_n,
  input  logic          abort,
  input  logic          start,
  input  logic [1:0]    mode,
  output logic          rd0_start, output logic [9:0] rd0_word, output logic [9:0] rd0_count,
  input  logic          rd0_valid, output logic rd0_ready, input logic [63:0] rd0_data,
  output logic          rd1_start, output logic [9:0] rd1_word, output logic [9:0] rd1_count,
  input  logic          rd1_valid, output logic rd1_ready, input logic [63:0] rd1_data,
  output logic          rd2_start, output logic [9:0] rd2_word, output logic [9:0] rd2_count,
  input  logic          rd2_valid, output logic rd2_ready, input logic [63:0] rd2_data,
  output logic [1023:0] c_vec,
  output logic          c_valid,
  output logic          z_valid,
  input  logic          z_ready,
  output logic [127:0]  z_data,
  input  logic          hb_rd_en,
  input  logic [8:0]    hb_rd_addr,
  output logic [43:0]   hb_rd_data,
  output logic [1:0]    h_row_ready,
  output logic          busy,
  output logic          done,
  output logic          fail
);
  logic hm0_ce, hm0_we, hm1_ce, hm1_we;
  logic [7:0] hm0_addr, hm1_addr;
  logic [31:0] hm0_wdata, hm0_rdata, hm1_wdata, hm1_rdata;
  sig_unpack_logic u_logic (.*);
  sram_1rw #(.DEPTH(256), .WIDTH(32)) u_hrow0 (
    .clk, .ce(hm0_ce), .we(hm0_we), .addr(hm0_addr), .wdata(hm0_wdata), .wmask('1), .rdata(hm0_rdata));
  sram_1rw #(.DEPTH(256), .WIDTH(32)) u_hrow1 (
    .clk, .ce(hm1_ce), .we(hm1_we), .addr(hm1_addr), .wdata(hm1_wdata), .wmask('1), .rdata(hm1_rdata));
endmodule
