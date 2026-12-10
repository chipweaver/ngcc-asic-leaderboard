// gauss_front: one hyperball stream of sample_gauss_N (sampler.c) as a continuous byte stream.
//   stream bytes [0, N/8)          : sign bits (coefficient i -> bit i%8 of byte i/8)
//   stream bytes N/8 + 17k + [0,17): candidate k (sample_gauss_sigma76)
// Words (32 bytes, byte i at in_data[255-8i -: 8]) are written to a 64-word ring SRAM; a 2-word
// funnel extracts one candidate per cycle into gauss_lane; decisions commit in order. The sign words
// (stream words 0..N/256-1) are also captured into a 1024-bit register as they are written.
// Exact fallback: a candidate inside the decision window flushes the lane, gauss_exact computes the
// exact approx_exp test, and the stream is replayed from that candidate (no pipeline enables).
// Credit rule: the controller issues a farm token for the current stream only while
// (tokens of this stream issued but not yet arrived) < credit. credit = 64 - (words held).
module gauss_front
  import darts_pkg::*;
(
  input  logic         clk,
  input  logic         rst_n,
  input  logic         abort,
  input  logic [1:0]   mode,
  input  logic         start,         // begin a stream (len, mode sampled); flushes everything
  input  logic [10:0]  len,           // N or N+1
  input  logic         sq_clr,        // sqsum <= 0 (sqsum <= V if a sample commits that cycle)
  input  logic         in_valid,
  input  logic [255:0] in_data,
  output logic [6:0]   credit,
  output logic [15:0]  need_words,    // hint: min. total words of this stream still needed (mod 2^16)
  output logic         busy,          // stream active (start .. done/abort)
  output logic         wr_valid,
  output logic [9:0]   wr_idx,
  output logic [63:0]  wr_data,       // {sign, r[62:0]}
  output logic         done,          // pulse: len samples accepted
  output logic [95:0]  sqsum
);
  localparam int DEPTH = 64;
  // ---------------- stream state ----------------
  logic        act;
  logic        n1k;                    // N = 1024
  logic [10:0] len_r;
  logic [15:0] wp;                     // words written (stream word index of the next write)
  logic [20:0] fpos;                   // byte position of the next candidate to issue
  logic [20:0] cpos;                   // byte position of the next candidate to commit
  logic [15:0] nl;                     // next stream word to load into the funnel
  logic        rd_pend;                // funnel SRAM read in flight (data next cycle)
  logic        rd_slot;
  logic [255:0] fs0, fs1;              // funnel slots (word w in slot w&1), little-endian bytes
  logic [1023:0] sgn_r;                // sign bits: sign word j at [256j +: 256] (N/256 words)
  logic [10:0] acnt;                   // accepted samples
  logic        forced;                 // next committed candidate uses the exact decision
  logic        c_valid;
  logic [135:0] c_bytes;

  logic        flush;                  // lane flush + funnel rewind (this cycle, from commit)
  logic        stop;                   // stream finished this cycle
  logic        fb_start;
  logic        ex_busy, ex_done, ex_dec;

  // little-endian byte layout of the input word
  logic [255:0] in_le;
  always_comb for (int b = 0; b < 32; b++) in_le[8*b +: 8] = in_data[255 - 8*b -: 8];

  // ---------------- write side ----------------
  logic        act_w;                  // the arriving word belongs to the active stream
  logic [15:0] wp_w;                   // its stream word index
  logic        we;
  assign act_w = start | act;
  assign wp_w  = start ? 16'd0 : wp;
  assign we    = in_valid & act_w & ~abort;

  // ---------------- free base, credit ----------------
  // credit is registered from the next-state values: at cycle t it equals 64 minus the words held
  // at t (written before t and not yet released). Words below fb not yet arrived hold nothing.
  logic [15:0] fb;
  logic [15:0] wp_n, fb_n, occ_n;
  logic        act_n;
  logic [20:0] cpos_nx;
  always_comb begin
    fb = cpos[20:5];
  end
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) credit <= 7'(DEPTH);
    else credit <= act_n ? 7'(DEPTH - int'(occ_n)) : 7'(DEPTH);
  end

  // ---------------- funnel ----------------
  logic        issue;
  logic [20:0] fpos_n;
  logic [15:0] cw, nl_arr, w1;
  logic        avail, can_load, ld_rd, ld_cap;
  always_comb begin
    nl_arr = nl - 16'(rd_pend);
    w1     = 16'((fpos + 21'd16) >> 5);
    avail  = $signed(nl_arr - w1) > 0;
    issue  = act & ~ex_busy & avail & ~flush;
    fpos_n = issue ? fpos + 21'd17 : fpos;
    cw     = fpos_n[20:5];
    can_load = act & ~flush & ($signed(cw + 16'd1 - nl) >= 0);
    ld_rd  = can_load & ~we & ($signed(wp - nl) > 0);
    ld_cap = can_load & we & (nl == wp_w) & ~start;
  end
  // SRAM (2 x 64x128 macros, little-endian word layout)
  logic        ce;
  logic [5:0]  addr;
  logic [255:0] rdata;
  assign ce   = we | ld_rd;
  assign addr = we ? wp_w[5:0] : nl[5:0];
  sram_1rw #(.DEPTH(DEPTH), .WIDTH(128)) u_ram_lo (
    .clk(clk), .ce(ce), .we(we), .addr(addr), .wdata(in_le[127:0]), .wmask({128{1'b1}}), .rdata(rdata[127:0]));
  sram_1rw #(.DEPTH(DEPTH), .WIDTH(128)) u_ram_hi (
    .clk(clk), .ce(ce), .we(we), .addr(addr), .wdata(in_le[255:128]), .wmask({128{1'b1}}), .rdata(rdata[255:128]));

  // candidate extraction: 17 bytes from the 64-byte ring {fs1, fs0} at byte fpos mod 64
  logic [1023:0] dbl;
  logic [135:0]  cand;
  always_comb begin
    dbl  = {fs1, fs0, fs1, fs0} >> {fpos[5:0], 3'd0};
    cand = dbl[135:0];
  end
  always_ff @(posedge clk) begin
    if (rd_pend) begin
      if (rd_slot) fs1 <= rdata; else fs0 <= rdata;
    end
    if (ld_cap) begin
      if (nl[0]) fs1 <= in_le; else fs0 <= in_le;
    end
    if (issue) c_bytes <= cand;
    // sign words are captured as they arrive (words 0 .. N/256-1)
    if (we && wp_w < 16'd4) sgn_r[256*wp_w[1:0] +: 256] <= in_le;
  end

  // ---------------- lane, exact unit ----------------
  logic        d_valid, d_lo, d_hi;
  logic [62:0] d_r;
  logic [81:0] d_v;
  logic [6:0]  d_x;
  logic [47:0] d_rej;
  gauss_lane u_lane (
    .clk(clk), .rst_n(rst_n), .flush(flush), .c_valid(c_valid), .c_bytes(c_bytes),
    .d_valid(d_valid), .d_lo(d_lo), .d_hi(d_hi), .d_r(d_r), .d_v(d_v), .d_x(d_x), .d_rej(d_rej));
  gauss_exact u_exact (
    .clk(clk), .rst_n(rst_n), .clr(abort | start), .start(fb_start), .vin(d_v[75:28]), .xin(d_x),
    .rejin(d_rej), .busy(ex_busy), .done(ex_done), .dec(ex_dec));

  // ---------------- commit ----------------
  logic dec, accept, commit, last;
  always_comb begin
    dec      = forced ? ex_dec : d_lo;
    fb_start = act & d_valid & ~forced & ~d_lo & ~d_hi;
    commit   = act & d_valid & ~fb_start;
    accept   = commit & dec & ((|d_r) | d_rej[0]);
    last     = accept & (acnt + 11'd1 == len_r);
    stop     = last;
    flush    = fb_start | last | abort | start;
  end
  logic [20:0] cpos_n;
  assign cpos_n = commit ? cpos + 21'd17 : cpos;
  always_comb begin
    act_n   = abort ? 1'b0 : start ? 1'b1 : (act & ~stop);
    wp_n    = abort ? wp : start ? (in_valid ? 16'd1 : 16'd0) : (we ? wp + 16'd1 : wp);
    cpos_nx = start ? ((mode == M512) ? 21'd128 : 21'd64) : cpos_n;
    fb_n    = cpos_nx[20:5];
    occ_n   = wp_n - fb_n;
    if (occ_n[15]) occ_n = '0;
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      act <= 1'b0; n1k <= 1'b0; len_r <= '0; wp <= '0; fpos <= '0; cpos <= '0; nl <= '0;
      rd_pend <= 1'b0; rd_slot <= 1'b0; acnt <= '0; forced <= 1'b0; c_valid <= 1'b0;
    end else if (abort) begin
      act <= 1'b0; rd_pend <= 1'b0; forced <= 1'b0; c_valid <= 1'b0;
    end else if (start) begin
      act     <= 1'b1;
      n1k     <= (mode == M512);
      len_r   <= len;
      wp      <= in_valid ? 16'd1 : 16'd0;
      fpos    <= (mode == M512) ? 21'd128 : 21'd64;
      cpos    <= (mode == M512) ? 21'd128 : 21'd64;
      nl      <= (mode == M512) ? 16'd4 : 16'd2;
      rd_pend <= 1'b0;
      acnt    <= '0;  forced <= 1'b0;  c_valid <= 1'b0;
    end else begin
      if (we) wp <= wp + 16'd1;
      // commit
      if (commit) begin
        cpos   <= cpos_n;
        forced <= 1'b0;
        if (accept) acnt <= acnt + 11'd1;
      end
      if (fb_start) forced <= 1'b1;
      if (stop) act <= 1'b0;
      // funnel
      if (flush) begin
        fpos    <= cpos_n;
        nl      <= cpos_n[20:5];
        rd_pend <= 1'b0;
        c_valid <= 1'b0;
      end else begin
        fpos    <= fpos_n;
        c_valid <= issue;
        rd_pend <= ld_rd;
        if (ld_rd) rd_slot <= nl[0];
        if (ld_rd | ld_cap) nl <= nl + 16'd1;
      end
    end
  end
  assign busy = act;

  // ---------------- outputs ----------------
  logic sgn;
  always_comb sgn = sgn_r[acnt[9:0]];
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      wr_valid <= 1'b0; done <= 1'b0;
    end else begin
      wr_valid <= accept & ~abort & ~start & (acnt != (n1k ? 11'd1024 : 11'd512));
      done     <= last & ~abort & ~start;
    end
  end
  always_ff @(posedge clk) begin
    if (accept) begin
      wr_idx  <= acnt[9:0];
      wr_data <= {sgn, d_r};
    end
  end
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) sqsum <= '0;
    else sqsum <= (sq_clr ? 96'd0 : sqsum) + ((accept & ~abort & ~start) ? 96'(d_v) : 96'd0);
  end
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) need_words <= '0;
    else need_words <= 16'((cpos + 21'(17 * 21'(len_r - acnt)) + 21'd31) >> 5);
  end

`ifndef SYNTHESIS
  // ring overflow: a write must never overwrite a word that is still held
  always_ff @(posedge clk) begin
    if (rst_n && we && !start && act && $signed(wp - fb) >= DEPTH)
      $error("gauss_front: ring overflow (wp=%0d fb=%0d cpos=%0d fpos=%0d nl=%0d credit=%0d) - controller exceeded credit", wp, fb, cpos, fpos, nl, credit);
  end
`endif
endmodule
