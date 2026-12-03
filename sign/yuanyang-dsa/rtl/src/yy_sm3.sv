`timescale 1ns/1ps
// SM3 compression core, two rounds per cycle.
//
//   load   one-cycle pulse while rdy (or in the cycle after clr): starts the compression of blk.
//          chain = 0: chaining value vin; chain = 1: chaining value = current vout (previous result).
//   blk    64-byte block, byte k in bits [511-8k -: 8] (word W[j] = blk[511-32j -: 32]).
//   vin    chaining value {V0, ..., V7}, V0 in bits [255:224].
//   rdy    low during the 32 round cycles that follow load; the next load may come in the first
//          cycle rdy is high again (33 cycles block to block).
//   vout   chaining value after the block, {V0, ..., V7}; valid while rdy, held until the next load.
//   clr    synchronous abort: the core becomes ready, vout is undefined until the next block completes.
//
// The round operands D + W' and H + W of both rounds are added one cycle ahead (at load: from vin/blk),
// every three-operand sum is one carry-save level and one carry-propagate adder, and vout is the XOR of
// the held chaining value and the held state.
module yy_sm3 (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         clr,
    input  wire         load,
    input  wire         chain,
    input  wire [255:0] vin,
    input  wire [511:0] blk,
    output wire         rdy,
    output wire [255:0] vout
);
  function [31:0] rol;
    input [31:0] x;
    input integer n;
    begin
      rol = (x << n) | (x >> (32 - n));
    end
  endfunction
  function [31:0] add3;
    input [31:0] x, y, z;
    reg [31:0] s, c;
    begin
      s = x ^ y ^ z;
      c = (x & y) | (x & z) | (y & z);
      add3 = s + {c[30:0], 1'b0};
    end
  endfunction
  function [31:0] p0;
    input [31:0] x;
    begin
      p0 = x ^ rol(x, 9) ^ rol(x, 17);
    end
  endfunction
  function [31:0] p1;
    input [31:0] x;
    begin
      p1 = x ^ rol(x, 15) ^ rol(x, 23);
    end
  endfunction

  reg         run;
  reg  [4:0]  cnt;
  reg         lo;                               // rounds 0..15
  reg  [31:0] a, b, c, d, e, f, g, h;
  reg  [31:0] v0, v1, v2, v3, v4, v5, v6, v7;
  reg  [31:0] w [0:15];
  reg  [31:0] dw1, hw1, dw2, hw2;               // D + W'[j], H + W[j], C + W'[j+1], G + W[j+1]
  reg  [31:0] tc;                               // T_j <<< j

  assign rdy  = ~run;
  assign vout = {v0 ^ a, v1 ^ b, v2 ^ c, v3 ^ d, v4 ^ e, v5 ^ f, v6 ^ g, v7 ^ h};
  wire [255:0] cv = chain ? vout : vin;

  // ---- round j
  wire [31:0] a12  = rol(a, 12);
  wire [31:0] ss1  = rol(add3(a12, e, tc), 7);
  wire [31:0] ss2  = ss1 ^ a12;
  wire [31:0] ff1  = lo ? (a ^ b ^ c) : ((a & b) | (a & c) | (b & c));
  wire [31:0] gg1  = lo ? (e ^ f ^ g) : ((e & f) | (~e & g));
  wire [31:0] tt1  = add3(ff1, ss2, dw1);
  wire [31:0] tt2  = add3(gg1, ss1, hw1);
  wire [31:0] a1   = tt1;
  wire [31:0] c1   = rol(b, 9);
  wire [31:0] e1   = p0(tt2);
  wire [31:0] g1   = rol(f, 19);
  // ---- round j+1 (B = a, D = c, F = e, H = g of the cycle start)
  wire [31:0] a112 = rol(a1, 12);
  wire [31:0] ss1b = rol(add3(a112, e1, rol(tc, 1)), 7);
  wire [31:0] ss2b = ss1b ^ a112;
  wire [31:0] ff2  = lo ? (a1 ^ a ^ c1) : ((a1 & a) | (a1 & c1) | (a & c1));
  wire [31:0] gg2  = lo ? (e1 ^ e ^ g1) : ((e1 & e) | (~e1 & g1));
  wire [31:0] tt1b = add3(ff2, ss2b, dw2);
  wire [31:0] tt2b = add3(gg2, ss1b, hw2);

  // ---- message schedule, two words per cycle
  wire [31:0] wn0 = p1(w[0] ^ w[7] ^ rol(w[13], 15)) ^ rol(w[3], 7) ^ w[10];
  wire [31:0] wn1 = p1(w[1] ^ w[8] ^ rol(w[14], 15)) ^ rol(w[4], 7) ^ w[11];

  // ---- operands of the next cycle's pre-added terms
  wire [31:0] bw0 = blk[511 -: 32], bw1 = blk[479 -: 32], bw4 = blk[383 -: 32], bw5 = blk[351 -: 32];
  wire [31:0] pd1 = load ? cv[159:128] : c1;             // D of round j+2
  wire [31:0] ph1 = load ? cv[31:0]    : g1;             // H of round j+2
  wire [31:0] pd2 = load ? cv[191:160] : rol(a, 9);      // D of round j+3
  wire [31:0] ph2 = load ? cv[63:32]   : rol(e, 19);     // H of round j+3
  wire [31:0] pw1 = load ? bw0 : w[2];
  wire [31:0] px1 = load ? (bw0 ^ bw4) : (w[2] ^ w[6]);
  wire [31:0] pw2 = load ? bw1 : w[3];
  wire [31:0] px2 = load ? (bw1 ^ bw5) : (w[3] ^ w[7]);

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      run <= 1'b0; cnt <= 5'd0; lo <= 1'b1;
    end else if (clr) begin
      run <= 1'b0;
    end else if (load) begin
      run <= 1'b1; cnt <= 5'd0; lo <= 1'b1;
    end else if (run) begin
      cnt <= cnt + 5'd1;
      if (cnt == 5'd7) lo <= 1'b0;
      if (cnt == 5'd31) run <= 1'b0;
    end
  end

  integer i;
  always @(posedge clk) begin
    if (load) begin
      {v0, v1, v2, v3, v4, v5, v6, v7} <= cv;
      {a, b, c, d, e, f, g, h} <= cv;
      for (i = 0; i < 16; i = i + 1) w[i] <= blk[511 - 32*i -: 32];
      tc <= 32'h79cc4519;
    end else if (run) begin
      a <= tt1b; b <= a1; c <= rol(a, 9); d <= c1;
      e <= p0(tt2b); f <= e1; g <= rol(e, 19); h <= g1;
      for (i = 0; i < 14; i = i + 1) w[i] <= w[i + 2];
      w[14] <= wn0; w[15] <= wn1;
      tc <= (cnt == 5'd7) ? 32'h9d8a7a87 : rol(tc, 2);
    end
    if (load | run) begin
      dw1 <= pd1 + px1; hw1 <= ph1 + pw1;
      dw2 <= pd2 + px2; hw2 <= ph2 + pw2;
    end
  end
endmodule
