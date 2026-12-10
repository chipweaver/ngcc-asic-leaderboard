// a0_unpack: poly_q_unpack (17-bit for DARTS128/256, 18-bit for DARTS512) from 64-bit little-endian
// IOB words (byte k at [8k+7:8k]); the stream starts at the polynomial's first byte. The packed format
// is one little-endian bit stream of Q_BITS-bit coefficients, so the unit is a bit FIFO: 64 bits in,
// 4*Q_BITS bits out per beat. Coefficients are passed unreduced (< 2^Q_BITS, may be >= q).
// Accepts exactly N*Q_BITS/64 words (136 / 288) after start, outputs N/4 beats; done pulses with the
// last beat. Throughput: one input word per cycle when the bit buffer (after this cycle's output beat) has <= 72 bits.
module a0_unpack (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        abort,
  input  logic        start,
  input  logic [1:0]  mode,
  input  logic        in_valid,
  output logic        in_ready,
  input  logic [63:0] in_data,
  output logic        out_valid,
  input  logic        out_ready,
  output logic [71:0] out_data,    // coeff 4b+k at [18k+17:18k]
  output logic        done,
  output logic        busy
);
  logic        q2;
  assign q2 = (mode == 2'd2);
  logic [135:0] bb;
  logic [7:0]   nb;          // valid bits in bb
  logic [8:0]   w_left;      // input words still to accept
  logic [8:0]   b_left;      // beats still to output
  logic [7:0]   bw;          // bits per beat
  assign bw = q2 ? 8'd72 : 8'd68;
  assign out_valid = (b_left != 9'd0) && (nb >= bw);
  logic ofire, ifire;
  assign ofire = out_valid && out_ready;
  assign ifire = in_valid && in_ready;
  // look ahead through this cycle's output beat so input and output can transfer in the same cycle
  assign in_ready  = (w_left != 9'd0) && ((ofire ? nb - bw : nb) <= 8'd72);
  always_comb begin
    for (int k = 0; k < 4; k++)
      out_data[18*k +: 18] = q2 ? bb[18*k +: 18] : {1'b0, bb[17*k +: 17]};
  end
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      nb <= '0; w_left <= '0; b_left <= '0; done <= 1'b0;
    end else if (abort) begin
      nb <= '0; w_left <= '0; b_left <= '0; done <= 1'b0;
    end else if (start) begin
      nb <= '0; w_left <= q2 ? 9'd288 : 9'd136; b_left <= q2 ? 9'd256 : 9'd128; done <= 1'b0;
    end else begin
      logic [7:0] n1;
      n1 = ofire ? nb - bw : nb;
      nb <= n1 + (ifire ? 8'd64 : 8'd0);
      if (ifire) w_left <= w_left - 9'd1;
      if (ofire) b_left <= b_left - 9'd1;
      done <= ofire && (b_left == 9'd1);
    end
  end
  always_ff @(posedge clk) begin
    logic [135:0] t;
    logic [7:0]   n1;
    n1 = ofire ? nb - bw : nb;
    t  = ofire ? (q2 ? (bb >> 72) : (bb >> 68)) : bb;
    if (ifire) t = t | (136'(in_data) << n1);
    if (!start) bb <= t;
    else bb <= '0;
  end
  assign busy = (w_left != 9'd0) || (b_left != 9'd0);
endmodule
