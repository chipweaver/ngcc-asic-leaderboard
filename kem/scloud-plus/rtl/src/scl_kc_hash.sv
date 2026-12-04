`timescale 1ns/1ps
// Keccak sponge controller (SHAKE128 / SHAKE256 / SHA3-512) over the two-round core.
// Absorbs a 16-byte word stream (1..16 valid bytes per word, little endian, the final
// word flagged), applies the padding, then squeezes either 'outlen' bytes to KEY memory
// (128-bit words from out_addr) or a lane stream (xof mode, 1-2 lanes per cycle) until
// 'stop'.  Up to two lanes per cycle move in each direction.
module scl_kc_hash (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         start,
    input  wire [1:0]   rate_sel,   // 0: r=168 1: r=136 2: r=72
    input  wire [7:0]   pad,        // 0x1F (SHAKE) or 0x06 (SHA3)
    input  wire         xof,        // 1: stream output; 0: write outlen bytes to KEY
    input  wire [8:0]   outlen,     // bytes (multiple of 8)
    input  wire [11:0]  out_addr,
    input  wire         stop,       // xof mode: finish
    input  wire         w_hold,     // KEY mode: another client uses the KEY port this cycle (output word waits)
    output wire         busy,
    // message words
    input  wire         l_valid,
    input  wire [127:0] l_data,
    input  wire [4:0]   l_nb,       // 1..16
    input  wire         l_last,
    output wire         l_ready,
    // xof output stream
    output wire         x_valid,
    output wire [127:0] x_data,
    output wire         x_two,      // 1: two lanes valid, 0: low lane only
    input  wire         x_ready,
    // KEY write
    output wire         kw_en,
    output wire [11:0]  kw_addr,
    output wire [127:0] kw_data,
    // core control
    output reg          c_clr,
    output wire         c_xor_go,
    output wire         c_perm_go,
    output wire         c_cap_en,
    output wire         c_stall,
    output wire [1:0]   c_rate,
    output wire         c_shift,
    output wire         c_shift2,
    output wire         c_in_en,
    output wire [127:0] c_in,
    input  wire         c_busy,
    input  wire         c_done,
    input  wire         c_at_last,
    input  wire [127:0] c_lane01,
    input  wire [127:0] c_lane23
);
  localparam S_IDLE = 3'd0, S_ABS = 3'd1, S_WAITP = 3'd2, S_SQZ = 3'd3, S_FIN = 3'd4;
  reg [2:0]  st;
  reg [4:0]  rl;
  always @(*) case (rate_sel) 2'd0: rl = 5'd21; 2'd1: rl = 5'd17; default: rl = 5'd9; endcase
  assign c_rate = rate_sel;
  assign busy = (st != S_IDLE);

  // ---------------- absorb lane buffer (up to 4 lanes) ----------------
  reg [63:0] lb [0:3];
  reg [2:0]  lc;             // lanes buffered
  reg        lpad_seen;      // the lane carrying the pad byte has entered the buffer
  reg        msg_end;        // all message lanes (incl. pad lane) are in the buffer
  reg [4:0]  li;             // lanes inserted into the stage for the current block
  reg        fin_blk;        // current block contains the pad lane
  reg [7:0]  padb;
  reg        xofm, stopq;
  reg        wskip;
  // incoming word -> lanes (pad byte appended after the last message byte)
  reg [63:0] in_l0, in_l1, in_l2; reg [1:0] in_n;
  always @(*) begin
    in_l0 = l_data[63:0]; in_l1 = l_data[127:64]; in_l2 = 64'd0;
    in_n = (l_nb > 5'd8) ? 2'd2 : 2'd1;
    if (l_last) begin
      if (l_nb == 5'd16)      begin in_l2 = {56'd0, padb}; in_n = 2'd3; end
      else if (l_nb == 5'd8)  begin in_l1 = {56'd0, padb}; in_n = 2'd2; end
      else if (l_nb > 5'd8)   begin in_l1 = (l_data[127:64] & ~({64{1'b1}} << {l_nb[2:0], 3'b000})) | ({56'd0, padb} << {l_nb[2:0], 3'b000}); end
      else                    begin in_l0 = (l_data[63:0] & ~({64{1'b1}} << {l_nb[2:0], 3'b000})) | ({56'd0, padb} << {l_nb[2:0], 3'b000}); end
    end
  end
  // lanes inserted this cycle
  wire [4:0] room  = rl - li;
  wire       ab_on = (st == S_ABS) && (li != rl);
  wire [1:0] avail = msg_end ? 2'd2 : ((lc >= 3'd2) ? 2'd2 : lc[1:0]);   // after msg_end zeros are free
  wire [1:0] take  = !ab_on ? 2'd0 : ((room >= 5'd2 && avail == 2'd2) ? 2'd2 : (avail != 2'd0) ? 2'd1 : 2'd0);
  // lane values: buffered lanes first, then zero padding lanes
  wire [63:0] v0 = (lc >= 3'd1) ? lb[0] : 64'd0;
  wire [63:0] v1 = (lc >= 3'd2) ? lb[1] : 64'd0;
  // 0x80 goes into lane rl-1 of the final block: the final block is the one that holds the
  // pad lane; it is final once the pad lane has been inserted or is in this insertion
  wire padlane_in = msg_end && (lc <= {1'b0, take});      // all buffered lanes leave now
  wire fin_now = fin_blk || padlane_in;
  reg [63:0] w0, w1;
  always @(*) begin
    w0 = v0; w1 = v1;
    if (fin_now) begin
      if (take == 2'd2 && li + 5'd1 == rl - 5'd1) w1 = w1 ^ 64'h8000_0000_0000_0000;
      if (take != 2'd0 && li == rl - 5'd1)        w0 = w0 ^ 64'h8000_0000_0000_0000;
    end
  end
  assign c_in_en = (take != 2'd0);
  assign c_in    = {w1, w0};
  // accept an incoming word when the buffer has room after this cycle's take
  wire [2:0] lc_after = lc - {1'b0, take};
  assign l_ready = (st == S_ABS) && !msg_end && (lc_after + {1'b0, in_n} <= 3'd4);
  wire acc = l_valid && l_ready;

  // ---------------- squeeze ----------------
  // Squeezed lanes leave the stage one cycle after they are taken (sh_q, registered), so the
  // stage shift comes from registers only. Until the shift is applied the logical lanes 0/1
  // are the physical lanes sh_q, sh_q+1. A permutation that completes in the cycle its last
  // lanes are taken overwrites the stage, and its shift is dropped.
  reg  [1:0] sh_q;
  wire [127:0] l01 = (sh_q == 2'd2) ? c_lane23 :
                     (sh_q == 2'd1) ? {c_lane23[63:0], c_lane01[127:64]} : c_lane01;
  reg  [4:0] avl;            // rate lanes left in the stage
  reg  [8:0] left;           // KEY mode bytes left
  reg  [11:0] waddr;
  reg        hold_v; reg [63:0] hold_l;   // KEY mode: odd lane carried across a block boundary
  wire sq   = (st == S_SQZ);
  // xof: emit min(2, avl) lanes
  wire [1:0] xn = (avl >= 5'd2) ? 2'd2 : (avl == 5'd1) ? 2'd1 : 2'd0;
  wire x_go = sq && xofm && !stopq && (xn != 2'd0) && x_ready;
  assign x_valid = sq && xofm && !stopq && (xn != 2'd0);
  assign x_data  = l01;
  assign x_two   = (xn == 2'd2);
  // KEY: a 128-bit word from hold+lane0 or lane0+lane1
  wire k_one  = !hold_v && (left == 9'd8);       // final 8-byte word
  wire k_pair = hold_v ? (avl >= 5'd1) : k_one ? (avl >= 5'd1) : (avl >= 5'd2);
  wire k_go   = sq && !xofm && (left != 9'd0) && k_pair && !w_hold;
  assign kw_en   = k_go;
  assign kw_addr = waddr;
  assign kw_data = hold_v ? {l01[63:0], hold_l} : l01;
  wire k_hold = sq && !xofm && (left > 9'd8) && !hold_v && (avl == 5'd1);   // odd last lane of a block
  wire [1:0] sq_used = x_go ? xn : k_go ? ((hold_v || k_one) ? 2'd1 : 2'd2) : k_hold ? 2'd1 : 2'd0;
  assign c_shift2 = (take == 2'd2) || (sh_q == 2'd2);
  assign c_shift  = (take == 2'd1) || (sh_q == 2'd1);
  // the last step completes once every lane of the stage has been taken; in xof mode the lanes
  // taken this cycle count (x_ready comes from the consumer's registers), in KEY mode only
  // lanes taken in earlier cycles (k_go waits on the KEY port arbitration)
  wire [4:0] avl_left = avl - ((xofm && x_go) ? {3'd0, xn} : 5'd0);
  assign c_stall  = sq && !stopq && c_at_last && (avl_left != 5'd0);

  // block issue: from idle, or chained in the core's last step (the next permutation starts
  // without a gap; an absorbed block is XORed into that step's result)
  wire ab_issue = (st == S_ABS) && (li == rl) && (!c_busy || (c_at_last && !c_stall));
  wire sq_issue = sq && (xofm ? (!stopq && (!c_busy || c_at_last))
                              : (!c_busy && !c_done && (left > {1'b0, avl, 3'b000} + (hold_v ? 9'd8 : 9'd0))));
  assign c_xor_go  = ab_issue;
  assign c_perm_go = sq_issue;
  assign c_cap_en  = ab_issue ? fin_blk : 1'b1;
  wire [8:0] blk_bytes = {1'b0, rl, 3'b000};
  integer i;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st <= S_IDLE; c_clr <= 1'b0;
      lc <= 3'd0; li <= 5'd0; msg_end <= 1'b0; fin_blk <= 1'b0; avl <= 5'd0; stopq <= 1'b0; hold_v <= 1'b0;
      sh_q <= 2'd0;
    end else begin
      c_clr <= 1'b0;
      // a stage captured this cycle replaces the lanes still to be shifted out
      sh_q <= (sq && c_at_last && !c_stall) ? 2'd0 : sq_used;
      if (stop) stopq <= 1'b1;
      case (st)
        S_IDLE: if (start) begin
          st <= S_ABS; c_clr <= 1'b1; lc <= 3'd0; li <= 5'd0; msg_end <= 1'b0; fin_blk <= 1'b0;
          xofm <= xof; left <= outlen; waddr <= out_addr; padb <= pad; stopq <= 1'b0; hold_v <= 1'b0;
        end
        S_ABS: begin : ab
          reg [63:0] t [0:5]; reg [2:0] n; integer j;
          // buffer: drop taken lanes, append incoming lanes
          for (j = 0; j < 4; j = j + 1) t[j] = lb[j];
          t[4] = 64'd0; t[5] = 64'd0;
          if (take == 2'd2) begin t[0] = t[2]; t[1] = t[3]; t[2] = 64'd0; t[3] = 64'd0; end
          else if (take == 2'd1) begin t[0] = t[1]; t[1] = t[2]; t[2] = t[3]; t[3] = 64'd0; end
          n = (lc > {1'b0, take}) ? lc - {1'b0, take} : 3'd0;
          if (acc) begin
            t[n] = in_l0; t[n + 3'd1] = in_l1; t[n + 3'd2] = in_l2;
            n = n + {1'b0, in_n};
            if (l_last) msg_end <= 1'b1;
          end
          for (j = 0; j < 4; j = j + 1) lb[j] <= t[j];
          lc <= n;
          li <= li + {3'd0, take};
          if (padlane_in && take != 2'd0) fin_blk <= 1'b1;
          // block complete -> absorb into the state
          if (ab_issue) begin
            li <= 5'd0;
            if (fin_blk) begin st <= S_WAITP; wskip <= c_busy; end
          end
        end
        // a final block chained in the last step waits past that permutation's done
        S_WAITP: if (c_done) begin if (wskip) wskip <= 1'b0; else begin st <= S_SQZ; avl <= rl; end end
        S_SQZ: begin
          if (sq_used != 2'd0) avl <= avl - {3'd0, sq_used};
          if (k_go) begin
            waddr <= waddr + 12'd1; left <= (left > 9'd16) ? left - 9'd16 : 9'd0; hold_v <= 1'b0;
          end
          if (k_hold) begin hold_v <= 1'b1; hold_l <= l01[63:0]; end
          if (c_done) avl <= rl;
          if (xofm ? (stopq && !c_busy) : (left <= 9'd16 && k_go)) st <= S_FIN;
        end
        S_FIN: if (!c_busy) begin st <= S_IDLE; avl <= 5'd0; end
        default: st <= S_IDLE;
      endcase
    end
  end
endmodule
