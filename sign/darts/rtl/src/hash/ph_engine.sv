// pseudohash(512, msg) of auxfunc.c plus the XOF chaining value cv1 = compress(IV, h1||h2).
//   chain A (core A): HMAC inner hash SM3(K^ipad || 0x02 0x00 || msg), started from the ROM
//                     state S_I = compress(IV, K^ipad); then outer = compress(S_O, H1 || pad96)
//                     = k1, h2 = SM3(k1 || h1) (2 compressions), all on core A.
//   chain B (core B): h1 = SM3(msg || 0x02 0x00); then cv1 = compress(IV, h1 || h2).
// Both chains have the same number of blocks nb = ceil((L+11)/64).  The input is merged by a
// byte funnel into aligned 8-byte words of the stream X = 02 00 msg 02 00 80 00 00 ...
// (A coordinates).  A 9-word window buffer holds X[64k .. 64k+71]: core A's block k is bytes
// 0..63 (with the two A-specific pad bytes patched), core B's block k is bytes 2..65.  Both
// cores start together when the window holds 9 words; the cores copy the block into their
// message registers, so the next window fills while they compress (double buffering).
// Length fields follow the reference sm3_bit exactly: hi32 = ((bitlen>>9)>>32)<<9 (mod 2^32),
// lo32 = bitlen mod 2^32.
module ph_engine
  import sm3_fn_pkg::*;
#(
  parameter bit FAST = 1'b0   // 1: sm3_core15 (1.5 rounds/cycle, 44 cycles/block), 0: sm3_core (65)
) (
  input  logic         clk,
  input  logic         rst_n,
  input  logic         abort,
  input  logic         start,
  input  logic [63:0]  msg_len,     // bytes
  input  logic         in_valid,
  output logic         in_ready,
  input  logic [63:0]  in_data,     // byte k at [8k+7 -: 8]
  input  logic [3:0]   in_nbytes,   // 1..8
  output logic         busy,
  output logic         done,
  output logic [511:0] ds,          // h1 || h2, byte i at [511-8i -: 8]; valid from done until the next start
  output logic [255:0] cv1
);
  localparam logic [255:0] S_I = 256'h313eb6a4_48bef2d5_36e50983_d44b6bab_9f200854_8371a799_073ed128_d0a8dd79;
  localparam logic [255:0] S_O = 256'h747cc75d_e966127a_a24ac00f_62ab5c3f_1dd5568d_84c33065_05fff7c2_b97f411a;
  // second half of the outer block (H1 || pad, total 96 bytes = 768 bits)
  localparam logic [255:0] PAD96 = {8'h80, 184'd0, 64'd768};
  // padding block of a 64-byte message
  localparam logic [511:0] PAD64 = {8'h80, 440'd0, 64'd512};

  typedef enum logic [2:0] {S_IDLE, S_ABS, S_OUT, S_H2A, S_H2B, S_CV1} st_t;
  st_t state;

  // ---------------- cores ----------------
  logic         a_start, b_start, a_busy, b_busy, a_done, b_done;
  logic [255:0] a_cvin, b_cvin, a_out, b_out;
  logic [511:0] a_blk, b_blk;

  if (FAST) begin : g_core
    sm3_core15 u_a (.clk, .rst_n, .abort, .start(a_start), .cv_in(a_cvin), .blk_in(a_blk),
                    .busy(a_busy), .done(a_done), .cv_out(a_out));
    sm3_core15 u_b (.clk, .rst_n, .abort, .start(b_start), .cv_in(b_cvin), .blk_in(b_blk),
                    .busy(b_busy), .done(b_done), .cv_out(b_out));
  end else begin : g_core
    sm3_core u_a (.clk, .rst_n, .abort, .start(a_start), .cv_in(a_cvin), .blk_in(a_blk),
                  .busy(a_busy), .done(a_done), .cv_out(a_out));
    sm3_core u_b (.clk, .rst_n, .abort, .start(b_start), .cv_in(b_cvin), .blk_in(b_blk),
                  .busy(b_busy), .done(b_done), .cv_out(b_out));
  end

  // ---------------- registers ----------------
  logic [63:0]  len_q;        // msg_len
  logic [63:0]  rem;          // message bytes still to arrive
  logic [7:0]   fb [0:6];     // funnel bytes
  logic [2:0]   fill;         // funnel fill 0..7
  logic [7:0]   wb [0:71];    // window buffer (9 words)
  logic [3:0]   wp;           // words present 0..9
  logic         ended;        // pad marker injected
  logic signed [7:0] endoff;  // A-coordinate of the 0x02 marker (= L+2) relative to the window
  logic         first;        // next chain block is block 0
  logic         last_run;     // the running chain block is the last one
  logic         last_pending; // the last window has been started: no more pad beats
  logic         cv1_run;
  logic         last_ready;   // the last window may start (pad marker is in the buffer)

  // ---------------- funnel ----------------
  logic         beat;         // a beat (message or pad) enters the funnel this cycle
  logic [7:0]   lane [0:7];
  logic [3:0]   nb;
  logic [7:0]   cmb [0:14];
  logic [4:0]   tot;
  logic         emit;

  wire msg_phase = (state == S_ABS) && (rem != 64'd0);
  wire pad_phase = (state == S_ABS) && (rem == 64'd0) && !last_pending;
  assign in_ready = msg_phase && (wp != 4'd9);
  wire pad_beat   = pad_phase && (wp != 4'd9) && !last_ready;
  assign beat     = (in_valid && in_ready) || pad_beat;

  always_comb begin
    for (int k = 0; k < 8; k++) lane[k] = in_data[8*k +: 8];
    nb = in_nbytes;
    if (!msg_phase) begin
      for (int k = 0; k < 8; k++) lane[k] = 8'h00;
      if (!ended) begin lane[0] = 8'h02; lane[2] = 8'h80; end
      nb = 4'd8;
    end
    for (int i = 0; i < 15; i++) begin
      cmb[i] = (i < 7) ? fb[i < 7 ? i : 0] : 8'h00;
      for (int f = 0; f < 8; f++)
        if (fill == f[2:0] && i >= f && i - f < 8) cmb[i] = lane[(i - f) & 7];
    end
    tot  = {2'b0, fill} + {1'b0, nb};
    emit = beat && (tot >= 5'd8);
  end

  // ---------------- block assembly for the cores ----------------
  wire win_full = (wp == 4'd9);
  wire is_last  = ended && (endoff <= 8'sd55);
  // last window: words not yet written are pad zeros (masked below), so it may start as soon as
  // the pad marker bytes (up to A-offset endoff+2) are in the buffer
  wire signed [8:0] wbytes = $signed({2'b00, wp, 3'b000});
  assign last_ready = is_last && (wbytes >= $signed({endoff[7], endoff}) + 9'sd3);
  // chain blocks start when the window is complete and both cores are free
  wire chain_go = (state == S_ABS) && (win_full || last_ready) && !a_busy && !b_busy && !last_pending;

  // reference length fields
  logic [63:0] bl_b, bl_a, lf_a, lf_b;
  always_comb begin
    bl_b = {len_q[60:0], 3'b000} + 64'd16;
    bl_a = bl_b + 64'd512;
    lf_a = {bl_a[63:41], 9'd0, bl_a[31:0]};
    lf_b = {bl_b[63:41], 9'd0, bl_b[31:0]};
  end

  logic [511:0] blk_ca, blk_cb;
  always_comb begin
    for (int j = 0; j < 64; j++) begin
      logic [7:0] x;
      x = (wp > 4'(j / 8)) ? wb[j] : 8'h00;
      if (ended && (endoff == j))        x = 8'h80;   // A's 0x80 where X holds B's 0x02
      if (ended && (endoff + 8'sd2 == j)) x = 8'h00;   // X holds B's 0x80 here
      blk_ca[511-8*j -: 8] = x;
      blk_cb[511-8*j -: 8] = (wp > 4'((j + 2) / 8)) ? wb[j+2] : 8'h00;
    end
    if (is_last) begin
      blk_ca[63:0] = lf_a;
      blk_cb[63:0] = lf_b;
    end
  end

  // ---------------- core start / operand selection ----------------
  always_comb begin
    a_start = 1'b0; b_start = 1'b0;
    a_cvin  = a_out; b_cvin = b_out;
    a_blk   = blk_ca; b_blk = blk_cb;
    if (chain_go) begin
      a_start = 1'b1; b_start = 1'b1;
      if (first) begin a_cvin = S_I; b_cvin = SM3_IV; end
    end
    case (state)
      S_OUT: if (!a_busy) begin           // outer = compress(S_O, H1 || pad)
        a_start = 1'b1; a_cvin = S_O; a_blk = {a_out, PAD96};
      end
      S_H2A: if (!a_busy) begin                          // compress(IV, k1 || h1)
        a_start = 1'b1; a_cvin = SM3_IV; a_blk = {a_out, b_out};
      end
      S_H2B: if (!a_busy) begin                          // h2 = compress(., pad64)
        a_start = 1'b1; a_blk = PAD64;
      end
      S_CV1: if (!a_busy && !b_busy && !cv1_run) begin                         // cv1 = compress(IV, h1 || h2)
        b_start = 1'b1; b_cvin = SM3_IV; b_blk = {b_out, a_out};
      end
      default: ;
    endcase
  end

  // ---------------- sequencing ----------------
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state <= S_IDLE; done <= 1'b0; wp <= 4'd0; fill <= 3'd0; ended <= 1'b0;
      first <= 1'b0; last_run <= 1'b0; last_pending <= 1'b0; cv1_run <= 1'b0;
    end else if (abort) begin
      state <= S_IDLE; done <= 1'b0; wp <= 4'd0; fill <= 3'd0; ended <= 1'b0;
      first <= 1'b0; last_run <= 1'b0; last_pending <= 1'b0; cv1_run <= 1'b0;
    end else begin
      done <= 1'b0;
      case (state)
        S_IDLE: if (start) begin
          state <= S_ABS; wp <= 4'd0; fill <= 3'd2; ended <= 1'b0; first <= 1'b1;
          last_run <= 1'b0; last_pending <= 1'b0; cv1_run <= 1'b0;
        end
        S_ABS: begin
          if (beat) begin
            fill <= emit ? 3'(tot - 5'd8) : tot[2:0];
            if (!msg_phase) ended <= 1'b1;
          end
          if (chain_go) begin
            wp <= 4'd1; first <= 1'b0; last_run <= is_last;
            if (is_last) last_pending <= 1'b1;
          end else if (emit) begin
            wp <= wp + 4'd1;
          end
          if (a_done && last_run) state <= S_OUT;
        end
        S_OUT: if (a_start) state <= S_H2A;
        S_H2A: if (a_start) state <= S_H2B;
        S_H2B: if (a_start) state <= S_CV1;
        S_CV1: begin
          if (b_start) cv1_run <= 1'b1;
          if (b_done && cv1_run) begin done <= 1'b1; state <= S_IDLE; cv1_run <= 1'b0; end
        end
        default: state <= S_IDLE;
      endcase
    end
  end

  // datapath registers
  always_ff @(posedge clk) begin
    if (state == S_IDLE && start) begin
      len_q <= msg_len;
      rem   <= msg_len;
      fb[0] <= 8'h02; fb[1] <= 8'h00;
    end
    if (in_valid && in_ready) rem <= rem - {60'd0, in_nbytes};
    if (state == S_ABS && beat) begin
      for (int i = 0; i < 7; i++) fb[i] <= emit ? cmb[i+8] : cmb[i];
      if (!msg_phase && !ended)
        endoff <= $signed({1'b0, wp, 3'b000}) + $signed({5'b0, fill});
    end
    if (chain_go && ended) endoff <= endoff - 8'sd64;
    if (emit) for (int q = 0; q < 9; q++) if (wp == q[3:0]) for (int b = 0; b < 8; b++) wb[8*q+b] <= cmb[b];
    if (chain_go) for (int b = 0; b < 8; b++) wb[b] <= wb[64+b];
    // h1 is kept in the (idle) window buffer bytes 0..31 for the ds output
    if (state == S_OUT && a_start) for (int b = 0; b < 32; b++) wb[b] <= b_out[255-8*b -: 8];
  end

  assign busy = (state != S_IDLE);
  always_comb begin
    for (int b = 0; b < 32; b++) ds[511-8*b -: 8] = wb[b];
    ds[255:0] = a_out;
  end
  assign cv1  = b_out;
endmodule
