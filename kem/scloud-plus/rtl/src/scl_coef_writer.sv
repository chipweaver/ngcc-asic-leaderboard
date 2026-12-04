`timescale 1ns/1ps
// Coefficient writer for the sampler output.  Rows of 'rowlen' coefficients ('rows' rows)
// are packed 2-bit (two's complement) or 10-bit (mod q).  Destinations by mode:
//   WM_S   : 2-bit; KEY sequential from word key_base (64 coefs/word, rows contiguous)
//            and CT bank = row, words ct_base.. (each row starts a word)
//   WM_E   : 2-bit; a row is an E group g (NR matrix rows): CT bank g%16, words
//            ct_base + EGW*(g/16).. (each group starts a word)
//   WM_SP  : 2-bit; CT bank = row, words ct_base..
//   WM_E2  : 2-bit; KEY sequential from key_base
//   WM_E1W : 10-bit; CT bank = row, words 0.. written
//   WM_E1C : 10-bit; CT bank = row, words 0.. compared; mismatch flag accumulates
module scl_coef_writer (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         start,
    input  wire [2:0]   mode,
    input  wire [11:0]  rowlen,
    input  wire [11:0]  rows,
    input  wire [11:0]  key_base,
    input  wire [7:0]   ct_base,
    output wire         busy,
    output reg  [11:0]  rows_done,  // rows whose words are all in memory
    output reg  [7:0]   words_done, // CT words of the current row in memory
    output reg          mism,
    input  wire         i_valid,
    input  wire [6:0]   i_cnt,
    input  wire [127:0] i_coef,
    output wire [6:0]   i_lim,
    output wire         i_ready,
    output wire         kw_en,
    output wire [11:0]  kw_addr,
    output wire [127:0] kw_data,
    output wire         cw_en,
    output wire         cw_we,
    output wire [3:0]   cw_bank,
    output wire [7:0]   cw_addr,
    output wire [127:0] cw_data,
    input  wire [127:0] c_rdata,
    // a registered access is held until its memory grants it (cw_en/kw_en stay set)
    input  wire         cw_gnt,
    input  wire         kw_gnt
);
  localparam WM_S = 3'd0, WM_E = 3'd1, WM_SP = 3'd2, WM_E2 = 3'd3, WM_E1W = 3'd4, WM_E1C = 3'd5;
  reg  [2:0]   md;
  reg          run;
  reg  [11:0]  rleft, rowi, nrows, rlen;
  reg  [11:0]  ka;
  reg  [7:0]   cb, cwi;
  wire         ten  = (md == WM_E1W) || (md == WM_E1C);
  wire         kuse = (md == WM_S) || (md == WM_E2);
  wire         cuse = (md != WM_E2);
  // CT-side accumulator (row aligned); 2-bit: up to 128+64 bits; 10-bit: up to 128+120
  reg  [255:0] acc;  reg [8:0] accn;
  // KEY-side accumulator (continuous, 2-bit only)
  reg  [255:0] kac;  reg [8:0] kacn;
  reg          flush;
  // Output slots per port: slot 0 drives the memory port and is held until granted; slot 1
  // takes an entry emitted while slot 0 waits. The packing body advances only while both
  // slot-1 registers are empty, so its enables and i_ready come from registers only.
  reg          c0v, c1v, c0we, c1we, c0re, c1re;
  reg  [3:0]   c0b, c1b;
  reg  [7:0]   c0a, c1a;
  reg  [127:0] c0d, c1d;          // write data, or compare data (masked) of a read
  reg  [7:0]   c0n, c1n;          // compare mask: bit 7 = all 128 bits, else the low n bits
  reg          k0v, k1v;
  reg  [11:0]  k0a, k1a;
  reg  [127:0] k0d, k1d;
  wire         adv = !c1v && !k1v;
  assign cw_en = c0v; assign cw_we = c0we; assign cw_bank = c0b; assign cw_addr = c0a; assign cw_data = c0d;
  assign kw_en = k0v; assign kw_addr = k0a; assign kw_data = k0d;
  wire         cg = c0v && cw_gnt;
  wire         kg = k0v && kw_gnt;
  reg          cmp_v2;
  reg  [127:0] cmp_d2; reg [7:0] cmp_n2;
  wire [127:0] cmp_m2 = cmp_n2[7] ? {128{1'b1}} : ~({128{1'b1}} << cmp_n2[6:0]);
  assign busy = run || c0v || c1v || k0v || k1v || cmp_v2;
  // i_lim = min(rleft, 12 or 64), registered with rleft
  function automatic [6:0] limf(input [11:0] rl, input tn);
    reg [6:0] lm; begin lm = tn ? 7'd12 : 7'd64; limf = (rl < {5'd0, lm}) ? rl[6:0] : lm; end
  endfunction
  reg  [6:0] ilim;
  assign i_lim = ilim;
  // room is judged after this cycle's emission (one 128-bit unit leaves per cycle)
  wire [8:0] accn_e = (accn >= 9'd128) ? accn - 9'd128 : accn;
  wire [8:0] kacn_e = (kacn >= 9'd128) ? kacn - 9'd128 : kacn;
  assign i_ready = adv && run && !flush && (rleft != 12'd0) &&
                   (ten ? (accn_e <= 9'd136) : ((!cuse || accn_e <= 9'd128) && (!kuse || kacn_e <= 9'd128)));

  reg [159:0] in10; reg [8:0] inb;
  integer i;
  always @(*) begin
    in10 = 160'd0;
    for (i = 0; i < 12; i = i + 1) in10[10*i +: 10] = {{8{i_coef[2*i+1]}}, i_coef[2*i +: 2]};
    inb = ten ? ({2'd0, i_cnt} * 9'd10) : {1'd0, i_cnt, 1'b0};
  end
  wire take = i_valid && i_ready;
  wire c_emit = adv && run && cuse && ((accn >= 9'd128) || (flush && accn != 9'd0));
  wire last_unit = flush && (accn <= 9'd128);
  wire [127:0] emask = (accn >= 9'd128) ? {128{1'b1}} : ~({128{1'b1}} << accn[6:0]);
  wire k_emit = adv && run && kuse && ((kacn >= 9'd128) || (rowi == nrows && kacn != 9'd0));
  wire row_done = flush && (!cuse || last_unit) && (!cuse || c_emit);

  // ---- new entries ----
  wire [3:0]   ne_b = rowi[3:0];
  wire [7:0]   ne_a = (md == WM_E) ? (cb + {rowi[8:4], 2'b00} + {1'b0, rowi[8:4], 1'b0} + cwi) : (cb + cwi);
  wire         ne_we = (md != WM_E1C);
  wire         ne_re = flush && last_unit;
  wire [127:0] ne_d = acc[127:0] & emask;
  wire [7:0]   ne_n = (accn >= 9'd128) ? 8'h80 : {1'b0, accn[6:0]};

  // ---- output slots ----
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      c0v <= 1'b0; c1v <= 1'b0; k0v <= 1'b0; k1v <= 1'b0; cmp_v2 <= 1'b0; rows_done <= 12'd0; words_done <= 8'd0;
    end else begin
      // CT port
      if (!c0v || cg) begin
        if (c1v) begin
          c0v <= 1'b1; c0we <= c1we; c0re <= c1re; c0b <= c1b; c0a <= c1a; c0d <= c1d; c0n <= c1n; c1v <= 1'b0;
        end else begin
          c0v <= c_emit;
          if (c_emit) begin c0we <= ne_we; c0re <= ne_re; c0b <= ne_b; c0a <= ne_a; c0d <= ne_d; c0n <= ne_n; end
        end
      end else if (c_emit) begin
        c1v <= 1'b1; c1we <= ne_we; c1re <= ne_re; c1b <= ne_b; c1a <= ne_a; c1d <= ne_d; c1n <= ne_n;
      end
      // KEY port
      if (!k0v || kg) begin
        if (k1v) begin
          k0v <= 1'b1; k0a <= k1a; k0d <= k1d; k1v <= 1'b0;
        end else begin
          k0v <= k_emit;
          if (k_emit) begin k0a <= ka; k0d <= kac[127:0]; end
        end
      end else if (k_emit) begin
        k1v <= 1'b1; k1a <= ka; k1d <= kac[127:0];
      end
      // a granted compare read returns its word in the next cycle
      cmp_v2 <= cg && !c0we; cmp_d2 <= c0d; cmp_n2 <= c0n;
      // a row is in memory once its last CT word has been granted (rows without CT words
      // count when they end)
      if (start && !run) rows_done <= 12'd0;
      else if (cuse ? (cg && c0re) : run) rows_done <= cuse ? rows_done + 12'd1 : rowi;
      // CT words are granted in row order: words_done counts the current row's granted words
      if (start && !run) words_done <= 8'd0;
      else if (cg && c0re) words_done <= 8'd0;
      else if (cg && c0we) words_done <= words_done + 8'd1;
    end
  end

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      run <= 1'b0; accn <= 9'd0; kacn <= 9'd0; flush <= 1'b0; mism <= 1'b0; ilim <= 7'd0;
    end else begin : body
      reg [255:0] na; reg [8:0] nn; reg [255:0] nk; reg [8:0] nkn;
      if (cmp_v2 && (((c_rdata ^ cmp_d2) & cmp_m2) != 128'd0)) mism <= 1'b1;
      if (start && !run) begin
        run <= 1'b1; md <= mode; rlen <= rowlen; rleft <= rowlen; nrows <= rows; rowi <= 12'd0;
        ilim <= limf(rowlen, (mode == WM_E1W) || (mode == WM_E1C));
        ka <= key_base; cb <= ct_base; cwi <= 8'd0; accn <= 9'd0; kacn <= 9'd0; flush <= 1'b0; mism <= 1'b0;
      end else if (run && adv) begin
        na = acc; nn = accn; nk = kac; nkn = kacn;
        // ---- CT emission ----
        if (c_emit) begin
          cwi <= cwi + 8'd1;
          if (nn >= 9'd128) begin na = na >> 128; nn = nn - 9'd128; end
          else begin na = 256'd0; nn = 9'd0; end
        end
        // ---- KEY emission ----
        if (k_emit) begin
          ka <= ka + 12'd1;
          if (nkn >= 9'd128) begin nk = nk >> 128; nkn = nkn - 9'd128; end
          else begin nk = 256'd0; nkn = 9'd0; end
        end
        // ---- end of row ----
        if (flush && (!cuse || c_emit && last_unit)) begin
          flush <= 1'b0; cwi <= 8'd0;
          rowi <= rowi + 12'd1; rleft <= rlen; ilim <= limf(rlen, ten);
        end
        if (rowi == nrows && !flush && (!kuse || nkn == 9'd0) && !k_emit) run <= 1'b0;
        // ---- accept coefficients ----
        na = na & ~({256{1'b1}} << nn);
        nk = nk & ~({256{1'b1}} << nkn);
        if (take) begin
          if (cuse) begin
            if (ten) na = na | ({96'd0, in10} << nn);
            else     na = na | ({128'd0, i_coef & ~({128{1'b1}} << {i_cnt, 1'b0})} << nn);
            nn = nn + inb;
          end
          if (kuse) begin
            nk = nk | ({128'd0, i_coef & ~({128{1'b1}} << {i_cnt, 1'b0})} << nkn);
            nkn = nkn + inb;
          end
          rleft <= rleft - {5'd0, i_cnt}; ilim <= limf(rleft - {5'd0, i_cnt}, ten);
          if (rleft == {5'd0, i_cnt}) flush <= 1'b1;
        end
        acc <= na; accn <= nn; kac <= nk; kacn <= nkn;
      end
    end
  end
endmodule
