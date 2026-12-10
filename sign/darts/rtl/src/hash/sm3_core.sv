// Iterative SM3 compression core, one round per cycle.
//   start (accepted when !busy) in cycle t -> rounds in t+1..t+64 -> done pulse in t+65.
//   cv_out = compress(cv_in, blk_in) (feed-forward XOR included), valid from done until the
//   next accepted start (it is st ^ cv of held registers).  A start may be given in the done
//   cycle (back-to-back blocks every 65 cycles); cv_in may be cv_out (chaining).
//   abort: synchronous, returns to idle (cv_out undefined afterwards).
module sm3_core
  import sm3_fn_pkg::*;
(
  input  logic         clk,
  input  logic         rst_n,
  input  logic         abort,
  input  logic         start,
  input  logic [255:0] cv_in,    // word k (A..H) at [255-32k -: 32]
  input  logic [511:0] blk_in,   // message byte i at [511-8i -: 8]
  output logic         busy,
  output logic         done,
  output logic [255:0] cv_out
);
  // datapath (no reset)
  logic [255:0] st, cv;
  logic [31:0]  w [0:15];
  logic [31:0]  tq;              // T_j <<< j for the current round
  // control
  logic [5:0]   cnt;
  logic         sel;             // round index >= 16

  wire load = start & ~busy;

  logic [255:0] rnd;
  logic [31:0]  wnew;
  always_comb begin
    rnd  = sm3_round(st, w[0], w[0] ^ w[4], tq, sel);
    wnew = wexp(w[0], w[3], w[7], w[10], w[13]);
  end

  always_ff @(posedge clk) begin
    if (load) begin
      st <= cv_in;
      cv <= cv_in;
    end else if (busy) begin
      st <= rnd;
    end
    // window and T rotate freely when idle (only meaningful while busy)
    if (load) begin
      for (int k = 0; k < 16; k++) w[k] <= blk_in[511-32*k -: 32];
      tq <= tjrot(0);
    end else begin
      for (int k = 0; k < 15; k++) w[k] <= w[k+1];
      w[15] <= wnew;
      tq <= (cnt == 6'd15) ? tjrot(16) : rol(tq, 1);
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      busy <= 1'b0; done <= 1'b0; cnt <= 6'd0; sel <= 1'b0;
    end else if (abort) begin
      busy <= 1'b0; done <= 1'b0; cnt <= 6'd0; sel <= 1'b0;
    end else begin
      done <= 1'b0;
      if (load) begin
        busy <= 1'b1; cnt <= 6'd0; sel <= 1'b0;
      end else if (busy) begin
        cnt <= cnt + 6'd1;
        if (cnt == 6'd15) sel <= 1'b1;
        if (cnt == 6'd63) begin busy <= 1'b0; done <= 1'b1; end
      end
    end
  end

  assign cv_out = st ^ cv;
endmodule
