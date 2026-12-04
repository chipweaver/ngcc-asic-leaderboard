`timescale 1ns/1ps
// Keccak-f[1600] core, two rounds per cycle (12 cycles per permutation), with a
// 21-lane staging register used in both sponge directions:
//  - absorb: the controller inserts 1 or 2 lanes per cycle at the top of the rate
//    (positions r-1 / r-2,r-1) while shifting the stage down, during the previous
//    permutation; xor_go XORs stage lanes 0..r-1 into the state and starts a
//    permutation (while idle: in the xor_go cycle; with xor_go in the last step of a
//    permutation: into that step's result, so the chained permutation starts from it);
//  - squeeze: when a permutation finishes with cap_en set, the rate lanes of the new
//    state are copied into the stage; the controller shifts them out (lanes 0,1).
// rate_sel: 0 = 21 lanes (SHAKE128), 1 = 17 lanes (SHAKE256), 2 = 9 lanes (SHA3-512).
module scl_keccak_hc (
    input  wire          clk,
    input  wire          rst_n,
    input  wire          clr,        // state <= 0 (idle only)
    input  wire          xor_go,     // state ^= stage(rate); start permutation (idle, or chained in the last step)
    input  wire          perm_go,    // start permutation of the current state (idle, or chained in the last step)
    input  wire          cap_en,     // copy rate lanes to stage when the permutation ends
    input  wire          stall,      // hold before completing the last step (stage not drained)
    output wire          busy,
    output wire          at_last,    // executing the last step this cycle
    output reg           done,       // 1-cycle pulse: permutation finished
    input  wire [1:0]    rate_sel,
    input  wire          stg_shift,  // shift stage down one lane
    input  wire          stg_shift2, // shift stage down two lanes
    input  wire          stg_in_en,  // with a shift: insert stg_in lane(s) at the top of the rate
    input  wire [127:0]  stg_in,     // shift2: lane a (low) -> r-2, lane b (high) -> r-1; shift: low -> r-1
    output wire [127:0]  stg_lane01,
    output wire [127:0]  stg_lane23,
    output wire [511:0]  state_lo
);
  reg  [1599:0] st;
  reg  [63:0]   stg [0:20];
  reg  [3:0]    stp;          // step 0..11 (two rounds each)
  reg           run;
  assign busy = run;
  assign at_last = run && (stp == 4'd11);

  function automatic [63:0] rol64(input [63:0] x, input integer n);
    rol64 = (n == 0) ? x : ((x << n) | (x >> (64 - n)));
  endfunction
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
  function automatic [1599:0] kround(input [1599:0] s, input [63:0] rc);
    reg [63:0] A [0:24]; reg [63:0] B [0:24]; reg [63:0] C [0:4]; reg [63:0] D [0:4];
    integer x, y;
    begin
      for (x = 0; x < 25; x = x + 1) A[x] = s[64*x +: 64];
      for (x = 0; x < 5; x = x + 1) C[x] = A[x] ^ A[x+5] ^ A[x+10] ^ A[x+15] ^ A[x+20];
      for (x = 0; x < 5; x = x + 1) D[x] = C[(x+4)%5] ^ rol64(C[(x+1)%5], 1);
      for (y = 0; y < 5; y = y + 1)
        for (x = 0; x < 5; x = x + 1)
          B[y + 5*((2*x + 3*y) % 5)] = rol64(A[x + 5*y] ^ D[x], rho(x + 5*y));
      for (y = 0; y < 5; y = y + 1)
        for (x = 0; x < 5; x = x + 1)
          kround[64*(x+5*y) +: 64] = B[x + 5*y] ^ (~B[((x+1)%5) + 5*y] & B[((x+2)%5) + 5*y]);
      kround[63:0] = kround[63:0] ^ rc;
    end
  endfunction

  reg [63:0] rc0, rc1;
  always @(*) begin
    case (stp)
      4'd0:  begin rc0 = 64'h0000000000000001; rc1 = 64'h0000000000008082; end
      4'd1:  begin rc0 = 64'h800000000000808a; rc1 = 64'h8000000080008000; end
      4'd2:  begin rc0 = 64'h000000000000808b; rc1 = 64'h0000000080000001; end
      4'd3:  begin rc0 = 64'h8000000080008081; rc1 = 64'h8000000000008009; end
      4'd4:  begin rc0 = 64'h000000000000008a; rc1 = 64'h0000000000000088; end
      4'd5:  begin rc0 = 64'h0000000080008009; rc1 = 64'h000000008000000a; end
      4'd6:  begin rc0 = 64'h000000008000808b; rc1 = 64'h800000000000008b; end
      4'd7:  begin rc0 = 64'h8000000000008089; rc1 = 64'h8000000000008003; end
      4'd8:  begin rc0 = 64'h8000000000008002; rc1 = 64'h8000000000000080; end
      4'd9:  begin rc0 = 64'h000000000000800a; rc1 = 64'h800000008000000a; end
      4'd10: begin rc0 = 64'h8000000080008081; rc1 = 64'h8000000000008080; end
      default: begin rc0 = 64'h0000000080000001; rc1 = 64'h8000000080008008; end
    endcase
  end

  reg [1599:0] stg_vec;
  integer k;
  always @(*) begin
    stg_vec = 1600'b0;
    for (k = 0; k < 21; k = k + 1)
      if ((rate_sel == 2'd0) || (rate_sel == 2'd1 && k < 17) || (rate_sel == 2'd2 && k < 9))
        stg_vec[64*k +: 64] = stg[k];
  end

  wire [1599:0] nxt = kround(kround(st, rc0), rc1);

  reg cap_q;
  wire hold    = stall && (stp == 4'd11);
  wire fin_stp = run && (stp == 4'd11) && !stall;
  wire chain   = fin_stp && (perm_go || xor_go);
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      run <= 1'b0; stp <= 4'd0; done <= 1'b0; cap_q <= 1'b0;
    end else begin
      done <= 1'b0;
      if (run && !hold) begin
        if (stp == 4'd11) begin
          done <= 1'b1; stp <= 4'd0;
          if (chain) cap_q <= cap_en; else run <= 1'b0;
        end else stp <= stp + 4'd1;
      end else if (!run && (xor_go || perm_go)) begin
        run <= 1'b1; stp <= 4'd0; cap_q <= cap_en;
      end
    end
  end

  // a chained absorb XORs the stage into the result of the last step (the stage select is
  // off the round path)
  wire [1599:0] nxt_x = nxt ^ ((fin_stp && xor_go) ? stg_vec : 1600'b0);
  always @(posedge clk) begin
    if (run && !hold)  st <= nxt_x;
    else if (xor_go)   st <= st ^ stg_vec;
    else if (clr)      st <= 1600'b0;
  end

  // staging register
  wire [4:0] top = (rate_sel == 2'd0) ? 5'd20 : (rate_sel == 2'd1) ? 5'd16 : 5'd8;
  always @(posedge clk) begin
    if (fin_stp && cap_q) begin
      for (k = 0; k < 21; k = k + 1) stg[k] <= nxt[64*k +: 64];
    end else if (stg_shift2) begin
      for (k = 0; k < 19; k = k + 1) stg[k] <= stg[k+2];
      stg[19] <= 64'b0; stg[20] <= 64'b0;
      if (stg_in_en) begin stg[top - 5'd1] <= stg_in[63:0]; stg[top] <= stg_in[127:64]; end
    end else if (stg_shift) begin
      for (k = 0; k < 20; k = k + 1) stg[k] <= stg[k+1];
      stg[20] <= 64'b0;
      if (stg_in_en) stg[top] <= stg_in[63:0];
    end
  end

  assign stg_lane01 = {stg[1], stg[0]};
  assign stg_lane23 = {stg[3], stg[2]};
  assign state_lo   = st[511:0];
endmodule
