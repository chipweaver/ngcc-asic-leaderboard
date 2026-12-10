// kg_ternary — poly_ternary_p (poly.c) with rej_p (sampler.c) per-call semantics, one stream.
//
// Input: farm output words of the stream (32 bytes, byte i at [255-8i -: 8]) in stream order:
//   call 1 = blocks_numbers*4 words (12/8/20 for DARTS128/256/512), every later call = 4 words.
//   rej_p state (bit accumulator) is reset at every call; leftover bits of a call are dropped.
// Output: 4 coefficients per beat, coefficient 4a+k in lane k:
//   out_code lane k at [2k+1:2k] = 1 - c  (poly_p_pack code: +1 -> 0, 0 -> 1, -1 -> 2)
//   out_data lane k at [32k+31:32k] = c as int32.
// Flow control:
//   credit     = number of further words the unit can accept, *after* this cycle's in_valid word
//                (0 or 1: one-word buffer). Controller: issue a token only if (tokens issued and
//                not yet delivered, counting the word delivered this cycle as delivered) < credit.
//   need_block = pulse when the reference would call sm3_xof_squeezeblocks(buf, 1) (a new call
//                starts). Tokens may be issued either per need_block (4 per pulse) or as the
//                continuous reference token sequence; in both cases gated by credit.
//   done       = pulse after the N-th coefficient beat was accepted. Words that arrive while the
//                unit is idle are dropped (controller must not `start` a new stream while words of
//                the previous one are still in flight).
module kg_ternary
  import darts_pkg::*;
(
  input  logic         clk,
  input  logic         rst_n,
  input  logic         abort,
  input  logic [1:0]   mode,
  input  logic         start,
  output logic         busy,
  input  logic         in_valid,
  input  logic [255:0] in_data,
  output logic [4:0]   credit,
  output logic         need_block,
  output logic         out_valid,
  input  logic         out_ready,
  output logic [7:0]   out_code,
  output logic [127:0] out_data,
  output logic         done
);
  // ---------------- per-mode constants
  logic        p3125;            // DARTS256: 12-bit chunks of 3 nibbles
  logic [3:0]  thr;              // digit threshold (3 / 4)
  logic [4:0]  need_bits;        // 13 / 15
  logic [9:0]  call1_bytes;      // 384 / 256 / 640
  logic [10:0] n_coef;
  always_comb begin
    p3125       = (mode == M256);
    thr         = (mode == M128) ? 4'd3 : 4'd4;
    need_bits   = p3125 ? 5'd15 : 5'd13;
    call1_bytes = (mode == M128) ? 10'd384 : (mode == M256) ? 10'd256 : 10'd640;
    n_coef      = (mode == M512) ? 11'd1024 : 11'd512;
  end

  // ---------------- state
  logic         run;             // control
  logic         wfull;           // control
  logic [255:0] wbuf;            // datapath
  logic [9:0]   pos;             // bytes consumed in this call (control)
  logic [9:0]   buflen;          // bytes of this call (control)
  logic [21:0]  acc;             // bit accumulator (datapath, cleared per call)
  logic [4:0]   acc_bits;        // control
  logic [11:0]  t;               // current chunk / remaining digits
  logic [1:0]   g;               // 0: no group in progress, 1..3: next coefficient of group
  logic [10:0]  ctr;             // coefficients produced
  logic [1:0]   lane;            // lane of the next coefficient in the beat
  logic         bfull;           // beat complete, waiting for out_ready
  logic [7:0]   codes;

  assign busy = run;

  // ---------------- combinational step
  logic [7:0]  byte_cur;
  assign byte_cur = wbuf[255 - 8*pos[4:0] -: 8];

  // digits of t: P=0.15/0.2 decimal digits via floor10/mod10, P=0.3125 nibbles
  logic [9:0]  t10, q10;
  logic [3:0]  d10, dig;
  logic        nz, sgn;
  always_comb begin
    t10 = t[9:0];
    q10 = 10'((18'(t10) * 18'd205) >> 11);       // floor10 (exact for t < 1024)
    d10 = 4'(t10 - q10 * 10'd10);           // mod10
    dig = p3125 ? t[3:0] : d10;
    nz  = p3125 ? (dig < 4'd10) : (dig < thr);
    sgn = acc[0];
  end

  wire idle_step  = (g == 2'd0) && (ctr != n_coef);            // between groups
  wire call_end   = idle_step && (acc_bits < need_bits) && (pos == buflen);
  wire take_byte  = idle_step && (acc_bits < need_bits) && (pos != buflen) && wfull;
  wire grp_start  = idle_step && (acc_bits >= need_bits);
  wire emit       = (g != 2'd0) && !bfull;
  wire last_coef  = emit && (ctr == n_coef - 11'd1);
  wire out_fire   = out_valid && out_ready;

  assign out_valid = bfull;
  assign credit    = {4'd0, run && !wfull && !in_valid};

  // ---------------- sequential
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      run <= 1'b0; wfull <= 1'b0; pos <= '0; buflen <= '0; acc_bits <= '0; g <= '0;
      ctr <= '0; lane <= '0; bfull <= 1'b0; need_block <= 1'b0; done <= 1'b0;
    end else begin
      need_block <= 1'b0;
      done       <= 1'b0;
      if (abort) begin
        run <= 1'b0; wfull <= 1'b0; g <= '0; bfull <= 1'b0;
      end else if (start && !run) begin
        run <= 1'b1; wfull <= 1'b0; pos <= '0; buflen <= call1_bytes; acc_bits <= '0;
        g <= '0; ctr <= '0; lane <= '0; bfull <= 1'b0;
      end else if (run) begin
        // input word buffer
        if (in_valid && !wfull) wfull <= 1'b1;
        if (take_byte && pos[4:0] == 5'd31) wfull <= 1'b0;   // in_valid cannot coincide (credit)
        // beat output
        if (out_fire) begin
          bfull <= 1'b0;
          if (ctr == n_coef) begin run <= 1'b0; done <= 1'b1; wfull <= 1'b0; end
        end
        if (emit) begin
          lane <= lane + 2'd1;
          if (lane == 2'd3) bfull <= 1'b1;
          ctr  <= ctr + 11'd1;
          g    <= (g == 2'd3 || last_coef) ? 2'd0 : g + 2'd1;
          if (nz) acc_bits <= acc_bits - 5'd1;
        end else if (idle_step) begin
          if (grp_start) begin
            acc_bits <= acc_bits - (p3125 ? 5'd12 : 5'd10);
            if (p3125 || acc[9:0] < 10'd1000) g <= 2'd1;
          end else if (take_byte) begin
            acc_bits <= acc_bits + 5'd8;
            pos      <= pos + 10'd1;
          end else if (call_end) begin
            acc_bits   <= '0;
            pos        <= '0;
            buflen     <= 10'd128;
            need_block <= 1'b1;
          end
        end
      end
    end
  end

  // datapath registers (no reset)
  always_ff @(posedge clk) begin
    if (run && in_valid && !wfull) wbuf <= in_data;
    if (start && !run) acc <= '0;
    else if (run) begin
      if (emit) begin
        if (nz) acc <= acc >> 1;
        t <= p3125 ? (t >> 4) : {2'b00, q10};
        codes[2*lane +: 2]           <= nz ? (sgn ? 2'd0 : 2'd2) : 2'd1;
      end else if (idle_step) begin
        if (grp_start) begin
          t   <= p3125 ? acc[11:0] : {2'b00, acc[9:0]};
          acc <= p3125 ? (acc >> 12) : (acc >> 10);
        end else if (take_byte) begin
          acc <= acc | (22'(byte_cur) << acc_bits);
        end else if (call_end) begin
          acc <= '0;
        end
      end
    end
  end
  assign out_code = codes;
  for (genvar k = 0; k < 4; k++) begin : g_lane
    assign out_data[32*k +: 32] = (codes[2*k +: 2] == 2'd0) ? 32'd1 : (codes[2*k +: 2] == 2'd2) ? 32'hFFFF_FFFF : 32'd0;
  end
endmodule
