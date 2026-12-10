// kg_pack — poly_q_pack (17-bit DARTS128/256, 18-bit DARTS512) and poly_p_pack (2-bit) as one
// LSB-first bit packer producing 64-bit little-endian words (byte k at [8k+7 -: 8]).
//   fmt 0: 17-bit lanes (poly_q_pack, Q=130817)   fmt 1: 18-bit lanes (poly_q_pack, Q=260609)
//   fmt 2: 2-bit lanes (poly_p_pack codes 1-c, e.g. kg_ternary out_code / sk bytes)
// Input beat: 4 coefficients, lane k (coefficient 4a+k) at [18k+17 -: 18] (poly_engine out_data
// format; for fmt 2 only bits [18k+1 -: 2] are used). Coefficients are consumed one per cycle;
// in_ready is high in the cycle lane 3 is consumed (data must be held while in_valid && !in_ready).
// Output: wr_valid/wr_ready, wr_data, wr_idx = word index since `start` (start clears the packer).
// A polynomial always ends on a word boundary (N*w is a multiple of 64), so polynomials of the same
// format can be streamed back to back; the top adds its IOB base address to wr_idx.
module kg_pack (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        abort,
  input  logic        start,       // clear (pulse); fmt must be stable until the next start
  input  logic [1:0]  fmt,
  input  logic        in_valid,
  output logic        in_ready,
  input  logic [71:0] in_data,
  output logic        wr_valid,
  input  logic        wr_ready,
  output logic [63:0] wr_data,
  output logic [9:0]  wr_idx
);
  logic [80:0] acc;      // datapath
  logic [6:0]  cnt;      // valid bits in acc (control)
  logic [1:0]  lane;     // control

  logic [17:0] c;
  logic [4:0]  w;
  always_comb begin
    c = in_data[18*lane +: 18];
    case (fmt)
      2'd0:    begin w = 5'd17; c = {1'b0, c[16:0]}; end
      2'd1:    begin w = 5'd18; end
      default: begin w = 5'd2;  c = {16'd0, c[1:0]}; end
    endcase
  end

  wire take = in_valid && (cnt < 7'd64);
  assign in_ready = take && (lane == 2'd3);
  assign wr_valid = (cnt >= 7'd64);
  assign wr_data  = acc[63:0];
  wire wfire = wr_valid && wr_ready;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      cnt <= '0; lane <= '0; wr_idx <= '0;
    end else if (abort || start) begin
      cnt <= '0; lane <= '0; wr_idx <= '0;
    end else if (wfire) begin
      cnt <= cnt - 7'd64; wr_idx <= wr_idx + 10'd1;
    end else if (take) begin
      cnt <= cnt + 7'(w); lane <= lane + 2'd1;
    end
  end

  always_ff @(posedge clk) begin
    if (abort || start) acc <= '0;
    else if (wfire) acc <= acc >> 64;
    else if (take) acc <= acc | (81'(c) << cnt[5:0]);
  end
endmodule
