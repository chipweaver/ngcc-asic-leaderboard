// sm3_core: iterative SM3 compression function, one round per cycle.
//
// start   : loads blk (big-endian, W0 = blk[511:480]) and cv_in (A = cv_in[255:224]).
// rounds  : cycles start+1 .. start+64 (busy = 1).
// done    : pulses in cycle start+65 (fixed latency L_SM3 = 65); dgst valid.
// done_nx : pulses in cycle start+64 (one cycle before done), for schedulers that prepare
//           the next block / chaining decision one cycle ahead.
// A new start is accepted in any cycle with busy = 0, including the done cycle.
// After done the state is held, so dgst stays valid until the next start (callers may use
// it as the next chaining value or read it out later).
// CV_REG = 1 (default): the core keeps cv_in and dgst = state ^ cv.
// CV_REG = 0: no cv register; dgst is the raw final state and the caller, which supplied
//             cv_in, applies the feed-forward XOR itself (used by xof_farm, where most blocks
//             start from the IV and chaining values are kept in a small shared pool).
//
// Area/timing notes: the round's two serial carry-propagate additions (SS1, then TT1/TT2)
// are the critical path; D + W'_j and H + W_j enter the TT1/TT2 compressor trees early, so
// precomputing them one round ahead was measured to cost area without improving the
// achievable period (DC compile_ultra, tsmc090_wl10). The message window, T_j <<< j (a
// rotating register) and the round counter carry no hold enable: they free-run while idle and
// are reloaded by start. Only the state (and cv) hold, to keep dgst valid.
module sm3_core #(
  parameter bit CV_REG = 1'b1
) (
  input  logic         clk,
  input  logic         rst_n,
  input  logic         start,
  input  logic [511:0] blk,
  input  logic [255:0] cv_in,
  output logic         busy,
  output logic         done,
  output logic         done_nx,
  output logic [255:0] dgst
);
  logic [31:0] A, B, C, D, E, F, G, H;
  logic [31:0] w [0:15];        // W_j .. W_{j+15} in round j
  logic [31:0] tj;              // T_j <<< j
  logic [5:0]  rnd;

  function automatic logic [31:0] rol(input logic [31:0] x, input int n);
    rol = (x << n) | (x >> (32 - n));
  endfunction

  // ---------------- round function ----------------
  logic        hi;
  logic [31:0] a12, ss1, ss2, ff, gg, tt1, tt2, x16, wnew;
  assign hi  = rnd[5] | rnd[4];                      // j >= 16
  assign a12 = rol(A, 12);
  assign ss1 = rol(a12 + E + tj, 7);
  assign ss2 = ss1 ^ a12;
  assign ff  = hi ? ((A & B) | (A & C) | (B & C)) : (A ^ B ^ C);
  assign gg  = hi ? ((E & F) | (~E & G)) : (E ^ F ^ G);
  assign tt1 = ff + D + ss2 + (w[0] ^ w[4]);
  assign tt2 = gg + H + ss1 + w[0];
  // message expansion: W_{j+16}
  assign x16  = w[0] ^ w[7] ^ rol(w[13], 15);
  assign wnew = x16 ^ rol(x16, 15) ^ rol(x16, 23) ^ rol(w[3], 7) ^ w[10];

  // ---------------- control ----------------
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      busy <= 1'b0;
      done <= 1'b0;
      rnd  <= '0;
    end else begin
      done <= done_nx;
      if (start) begin
        busy <= 1'b1;
        rnd  <= '0;
      end else if (busy) begin
        rnd <= rnd + 6'd1;
        if (rnd == 6'd63) busy <= 1'b0;
      end
    end
  end
  assign done_nx = busy & (rnd == 6'd63);

  // ---------------- datapath (no reset) ----------------
  always_ff @(posedge clk) begin
    if (start) begin
      {A, B, C, D, E, F, G, H} <= cv_in;
    end else if (busy) begin
      A <= tt1;
      B <= A;
      C <= rol(B, 9);
      D <= C;
      E <= tt2 ^ rol(tt2, 9) ^ rol(tt2, 17);
      F <= E;
      G <= rol(F, 19);
      H <= G;
    end
    if (start) begin
      for (int i = 0; i < 16; i++) w[i] <= blk[511 - 32*i -: 32];
      tj <= 32'h79cc4519;
    end else begin
      for (int i = 0; i < 15; i++) w[i] <= w[i+1];
      w[15] <= wnew;
      tj <= (rnd == 6'd15) ? 32'h9d8a7a87 : rol(tj, 1);   // rol(0x7a879d8a, 16) at j = 16
    end
  end

  if (CV_REG) begin : g_cv
    logic [255:0] cv;
    always_ff @(posedge clk) if (start) cv <= cv_in;
    assign dgst = {A, B, C, D, E, F, G, H} ^ cv;
  end else begin : g_nocv
    assign dgst = {A, B, C, D, E, F, G, H};
  end

endmodule
