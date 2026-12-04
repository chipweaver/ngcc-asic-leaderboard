`timescale 1ns/1ps
// Keccak-f[1600] core, one round per cycle, with a 21-lane staging register.
//
// The staging register serves both sponge directions:
//  - absorb: the controller shifts lanes into the stage (lane order 0..r-1) while
//    the previous permutation runs; xor_go XORs stage lanes 0..r-1 into the state
//    and starts a permutation;
//  - squeeze: when a permutation finishes with cap_en set, the rate lanes of the
//    new state are copied into the stage; the controller shifts them out from
//    lane 0 while the next permutation runs.
// rate_sel: 0 = 21 lanes (SHAKE128, 168 B), 1 = 17 lanes (SHAKE256, 136 B),
//           2 = 9 lanes (SHA3-512, 72 B).
module scl_keccak_core (
    input  wire          clk,
    input  wire          rst_n,
    // state control
    input  wire          clr,        // state <= 0 (idle only)
    input  wire          xor_go,     // state ^= stage(rate); start permutation
    input  wire          init_go,    // state <= init_state; start permutation
    input  wire [1599:0] init_state,
    input  wire          perm_go,    // start permutation of current state
    input  wire          cap_en,     // copy rate lanes to stage when permutation ends
    input  wire          stall,      // hold before completing the last round (stage not drained)
    output wire          busy,
    output wire          at_last,    // executing the last round this cycle
    output reg           done,       // 1-cycle pulse: permutation finished
    // staging register
    input  wire [1:0]    rate_sel,
    input  wire          stg_shift,  // shift stage down one lane (lane0 out)
    input  wire          stg_shift2, // shift stage down two lanes (A generation)
    input  wire          stg_in_en,  // with stg_shift: load stg_in at top lane (r-1)
    input  wire [63:0]   stg_in,
    input  wire          stg_clr,    // stage <= 0
    output wire [63:0]   stg_lane0,
    output wire [127:0]  stg_lane01,
    output wire [127:0]  stg_lane23,
    output wire [511:0]  state_lo    // lanes 0..7 of state (hash digest read)
);
  reg  [1599:0] st;
  reg  [63:0]   stg [0:20];
  reg  [4:0]    rnd;
  reg           run;
  assign busy = run;
  assign at_last = run && (rnd == 5'd23);

  // ---------------- round function ----------------
  function automatic [63:0] rol64(input [63:0] x, input integer n);
    rol64 = (n == 0) ? x : ((x << n) | (x >> (64 - n)));
  endfunction

  function automatic [63:0] rcf(input [4:0] i);
    case (i)
      5'd0:  rcf = 64'h0000000000000001; 5'd1:  rcf = 64'h0000000000008082;
      5'd2:  rcf = 64'h800000000000808a; 5'd3:  rcf = 64'h8000000080008000;
      5'd4:  rcf = 64'h000000000000808b; 5'd5:  rcf = 64'h0000000080000001;
      5'd6:  rcf = 64'h8000000080008081; 5'd7:  rcf = 64'h8000000000008009;
      5'd8:  rcf = 64'h000000000000008a; 5'd9:  rcf = 64'h0000000000000088;
      5'd10: rcf = 64'h0000000080008009; 5'd11: rcf = 64'h000000008000000a;
      5'd12: rcf = 64'h000000008000808b; 5'd13: rcf = 64'h800000000000008b;
      5'd14: rcf = 64'h8000000000008089; 5'd15: rcf = 64'h8000000000008003;
      5'd16: rcf = 64'h8000000000008002; 5'd17: rcf = 64'h8000000000000080;
      5'd18: rcf = 64'h000000000000800a; 5'd19: rcf = 64'h800000008000000a;
      5'd20: rcf = 64'h8000000080008081; 5'd21: rcf = 64'h8000000000008080;
      5'd22: rcf = 64'h0000000080000001; 5'd23: rcf = 64'h8000000080008008;
      default: rcf = 64'h0;
    endcase
  endfunction
  // round constant of the current round, registered together with rnd
  reg [63:0] rc;

  // rho offsets indexed x + 5*y
  function automatic integer rho(input integer i);
    case (i)
      0: rho = 0;   1: rho = 1;   2: rho = 62;  3: rho = 28;  4: rho = 27;
      5: rho = 36;  6: rho = 44;  7: rho = 6;   8: rho = 55;  9: rho = 20;
      10: rho = 3;  11: rho = 10; 12: rho = 43; 13: rho = 25; 14: rho = 39;
      15: rho = 41; 16: rho = 45; 17: rho = 15; 18: rho = 21; 19: rho = 8;
      20: rho = 18; 21: rho = 2;  22: rho = 61; 23: rho = 56; 24: rho = 14;
      default: rho = 0;
    endcase
  endfunction

  reg [1599:0] nxt;
  integer x, y;
  reg [63:0] A [0:24];
  reg [63:0] B [0:24];
  reg [63:0] C [0:4];
  reg [63:0] D [0:4];
  always @(*) begin
    for (x = 0; x < 25; x = x + 1) A[x] = st[64*x +: 64];
    for (x = 0; x < 5; x = x + 1) C[x] = A[x] ^ A[x+5] ^ A[x+10] ^ A[x+15] ^ A[x+20];
    for (x = 0; x < 5; x = x + 1) D[x] = C[(x+4)%5] ^ rol64(C[(x+1)%5], 1);
    for (y = 0; y < 5; y = y + 1)
      for (x = 0; x < 5; x = x + 1)
        B[y + 5*((2*x + 3*y) % 5)] = rol64(A[x + 5*y] ^ D[x], rho(x + 5*y));
    for (y = 0; y < 5; y = y + 1)
      for (x = 0; x < 5; x = x + 1)
        nxt[64*(x+5*y) +: 64] = B[x + 5*y] ^ (~B[((x+1)%5) + 5*y] & B[((x+2)%5) + 5*y]);
    nxt[63:0] = nxt[63:0] ^ rc;
  end

  // stage lanes 0..r-1 as a 1600-bit vector (zero above rate)
  reg [1599:0] stg_vec;
  integer k;
  always @(*) begin
    stg_vec = 1600'b0;
    for (k = 0; k < 21; k = k + 1) begin
      if ((rate_sel == 2'd0) || (rate_sel == 2'd1 && k < 17) || (rate_sel == 2'd2 && k < 9))
        stg_vec[64*k +: 64] = stg[k];
    end
  end

  reg cap_q;
  wire fin_rnd = run && (rnd == 5'd23) && !stall;     // last round completes this cycle
  wire chain   = fin_rnd && (perm_go || init_go);      // next permutation starts without a gap
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      run <= 1'b0; rnd <= 5'd0; rc <= rcf(5'd0); done <= 1'b0; cap_q <= 1'b0;
    end else begin
      done <= 1'b0;
      if (run && !(stall && rnd == 5'd23)) begin
        if (rnd == 5'd23) begin
          done <= 1'b1; rnd <= 5'd0; rc <= rcf(5'd0);
          if (chain) cap_q <= cap_en; else run <= 1'b0;
        end else begin
          rnd <= rnd + 5'd1; rc <= rcf(rnd + 5'd1);
        end
      end else if (!run && (xor_go || init_go || perm_go)) begin
        run <= 1'b1; rnd <= 5'd0; rc <= rcf(5'd0); cap_q <= cap_en;
      end
    end
  end

  // state register (no reset needed: qualified by control)
  always @(posedge clk) begin
    if (fin_rnd && init_go)                   st <= init_state;
    else if (run && !(stall && rnd == 5'd23)) st <= nxt;
    else if (init_go)                         st <= init_state;
    else if (xor_go)                          st <= st ^ stg_vec;
    else if (clr)                             st <= 1600'b0;
  end

  // staging register
  wire last_round = run && (rnd == 5'd23) && !stall;
  always @(posedge clk) begin
    if (last_round && cap_q) begin
      for (k = 0; k < 21; k = k + 1) stg[k] <= nxt[64*k +: 64];
    end else if (stg_clr) begin
      for (k = 0; k < 21; k = k + 1) stg[k] <= 64'b0;
    end else if (stg_shift2) begin
      for (k = 0; k < 19; k = k + 1) stg[k] <= stg[k+2];
      stg[19] <= 64'b0; stg[20] <= 64'b0;
    end else if (stg_shift) begin
      for (k = 0; k < 20; k = k + 1) stg[k] <= stg[k+1];
      stg[20] <= 64'b0;
      if (stg_in_en) begin
        case (rate_sel)
          2'd0: stg[20] <= stg_in;
          2'd1: stg[16] <= stg_in;
          default: stg[8] <= stg_in;
        endcase
      end
    end
  end

  assign stg_lane0  = stg[0];
  assign stg_lane01 = {stg[1], stg[0]};
  assign stg_lane23 = {stg[3], stg[2]};
  assign state_lo   = st[511:0];
endmodule
