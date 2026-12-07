// xof_sm3_core: copy of sm3_core (bit-identical compression datapath) with three port tweaks for xof_unit:
//   abort  : stop a running compression (cand_flush); no done pulse is produced for it.
//   v_mid  : the chaining value V of the current/last block (the midstate a block was started with),
//            so other cores can start counter chunks from this core's midstate (midstate sharing).
//   rnd_o  : current round counter (scheduler look-ahead: rnd_o==63 && busy -> done next cycle).
// SM3 compression core, one round per cycle.
// start: loads iv (or chains the previous result when chain=1) and the 512-bit block (big-endian words,
// word 0 in blk[511:480]). Rounds run for 64 cycles; on the 65th cycle after start the result
// v_out = V ^ ABCDEFGH is registered and done pulses. If start is asserted in the done cycle the next
// block begins immediately (65 cycles per block when chained).
module xof_sm3_core (
  input  logic         clk,
  input  logic         rst_n,
  input  logic         start,
  input  logic         abort,
  input  logic         chain,     // 1: use the previous v_out as IV (valid only when done is high now)
  input  logic [255:0] iv,
  input  logic [511:0] blk,
  output logic         busy,      // 1 while rounds are running (start not accepted)
  output logic         done,      // 1-cycle pulse: v_out valid (held until the next done)
  output logic [255:0] v_out,
  output logic [255:0] v_mid,
  output logic [5:0]   rnd_o
);
  logic [31:0] A, B, C, D, E, F, G, H;
  logic [31:0] HW, DW;            // H + W_j and D + W'_j of the current round (precomputed)
  logic [31:0] w [0:15];          // w[0] = W_j ... w[15] = W_{j+15}
  logic [255:0] V;                // chaining value of this block
  logic [5:0]  rnd;
  logic        run;
  logic [31:0] tjr;               // T_j <<< j for the current round (registered)
  logic        lo;                // current round < 16

  function automatic [31:0] rol(input [31:0] x, input int n);
    rol = (x << n) | (x >> (32 - n));
  endfunction
  function automatic [31:0] p0(input [31:0] x); p0 = x ^ rol(x, 9) ^ rol(x, 17); endfunction
  function automatic [31:0] p1(input [31:0] x); p1 = x ^ rol(x, 15) ^ rol(x, 23); endfunction

  // T_j <<< (j mod 32)
  function automatic [31:0] tj(input [5:0] j);
    logic [31:0] t;
    t = (j < 16) ? 32'h79cc4519 : 32'h7a879d8a;
    tj = rol(t, j[4:0]);
  endfunction

  // round datapath
  logic [31:0] a12, ss1, ss2, ff, gg, tt1, tt2, wnew;
  always_comb begin
    a12 = rol(A, 12);
    ss1 = rol(a12 + E + tjr, 7);
    ss2 = ss1 ^ a12;
    ff  = lo ? (A ^ B ^ C) : ((A & B) | (A & C) | (B & C));
    gg  = lo ? (E ^ F ^ G) : ((E & F) | (~E & G));
    tt1 = ff + ss2 + DW;
    tt2 = gg + ss1 + HW;
    wnew = p1(w[0] ^ w[7] ^ rol(w[13], 15)) ^ rol(w[3], 7) ^ w[10];
  end

  // start values
  logic [255:0] iv_sel;
  logic [31:0]  bw [0:15];
  always_comb begin
    iv_sel = chain ? v_out : iv;
    for (int i = 0; i < 16; i++) bw[i] = blk[511 - 32*i -: 32];
  end

  assign busy = run;
  assign v_mid = V;
  assign rnd_o = rnd;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      run  <= 1'b0;
      done <= 1'b0;
      rnd  <= '0;
    end else begin
      done <= 1'b0;
      if (abort) begin
        run <= 1'b0;
      end else if (start && !run) begin
        run <= 1'b1;
        rnd <= '0;
      end else if (run) begin
        if (rnd == 6'd63) begin
          run  <= 1'b0;
          done <= 1'b1;
        end
        rnd <= rnd + 6'd1;
      end
    end
  end

  always_ff @(posedge clk) begin
    if (start && !run) begin
      V <= iv_sel;
      tjr <= tj(6'd0); lo <= 1'b1;
      {A, B, C, D, E, F, G, H} <= iv_sel;
      for (int i = 0; i < 16; i++) w[i] <= bw[i];
      HW <= iv_sel[31:0] + bw[0];                       // H + W_0
      DW <= iv_sel[159:128] + (bw[0] ^ bw[4]);          // D + W'_0
    end else if (run) begin
      // next-round precompute: H_{j+1} = G_j, D_{j+1} = C_j
      tjr <= tj(rnd + 6'd1); lo <= (rnd < 6'd15);
      HW <= G + w[1];
      DW <= C + (w[1] ^ w[5]);
      D <= C; C <= rol(B, 9); B <= A; A <= tt1;
      H <= G; G <= rol(F, 19); F <= E; E <= p0(tt2);
      for (int i = 0; i < 15; i++) w[i] <= w[i+1];
      w[15] <= wnew;
      if (rnd == 6'd63) v_out <= V ^ {tt1, A, rol(B, 9), C, p0(tt2), E, rol(F, 19), G};
    end
  end
endmodule
