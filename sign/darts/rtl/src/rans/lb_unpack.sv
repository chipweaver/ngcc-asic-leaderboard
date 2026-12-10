// polyvecl_unpack_lowbits: LowBits(z1) coefficients from the packed byte stream (64-bit LE words),
// one coefficient per cycle, natural order (poly 0 coeff 0 first).
//   DARTS128: 57-bit groups of 8 coeffs: x2[j] = bits[3j+2:3j], v = bits[56:24] (33 bits),
//             x1[7..0] = v % 17, (v/17) % 17, ... (LSB first; x1[0] = (v/17^7) % 17 for any v < 2^33),
//             coeff = 8*x1 + x2 - 64
//   DARTS256: 65-bit groups: x2[j] = bits[4j+3:4j], v = bits[64:32]; coeff = 16*x1 + x2 - 128
//   DARTS512: one byte per coeff, coeff = byte - 128
// Groups are not word aligned; each polynomial ends on a word boundary (57/65/128 words).
// Digits are produced LSB first by a divide-by-17 step per cycle (q = v*0xF0F0F0F1 >> 36,
// exact for v < 2^36) into a work buffer, then copied to the output buffer (double buffering).
module lb_unpack (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        clr,
  input  logic [1:0]  mode,
  input  logic        drain,
  input  logic        w_valid,
  output logic        w_ready,
  input  logic [63:0] w_data,
  output logic        o_valid,
  input  logic        o_ready,
  output logic [8:0]  o_val       // signed
);
  // ---------------- bit queue ----------------
  logic [63:0] q0, q1;
  logic        v0, v1;
  logic [5:0]  bp;
  wire  [6:0]  gl   = (mode == 2'd0) ? 7'd57 : (mode == 2'd1) ? 7'd65 : 7'd64;
  wire  [7:0]  bend = {2'b00, bp} + {1'b0, gl};             // bp + G  (<= 128)
  wire         gavail = v0 & ((bend <= 8'd64) | v1);
  wire [127:0] cat  = {q1, q0} >> bp;
  wire [64:0]  grp  = cat[64:0];

  // ---------------- divide engine / work buffer ----------------
  logic        busy, wfull;
  logic [2:0]  k;                 // digit being produced (7..1)
  logic [32:0] v;
  logic [7:0]  dw [8];            // digits (512: bytes)
  logic [31:0] xw;                // x2 nibbles / 3-bit fields (packed 4 bits per coeff)
  // output buffer
  logic        rv;
  logic [2:0]  ri;
  logic [7:0]  dr [8];
  logic [31:0] xr;
  logic        ov;

  wire take_r  = wfull && (!rv || (rv && ri == 3'd7 && (!ov || o_ready)));  // W -> R
  wire start_g = gavail && !busy && (!wfull || take_r) && !drain;

  // step operand: freshly extracted group or running quotient
  wire [32:0] vin  = start_g ? ((mode == 2'd0) ? grp[56:24] : grp[64:32]) : v;
  wire [68:0] prd  = vin * 36'h0F0F0F0F1;
  wire [32:0] qv   = prd[68:36];
  wire [4:0]  rv17 = vin[4:0] - 5'(qv[4:0] * 5'd17);

  // group bits consumed
  wire take_g = start_g;
  wire [7:0] bpn = take_g ? bend : {2'b00, bp};
  wire [1:0] npop = bpn[7:6];
  assign w_ready = drain | ~v1 | (npop != 2'd0);
  wire w_acc = w_valid & w_ready & ~drain;

  // ---------------- output ----------------
  logic [8:0] val;
  always_comb begin
    case (mode)
      2'd0:    val = 9'({1'b0, dr[ri]} * 9'd8)  + 9'(xr[4*ri +: 3]) - 9'd64;
      2'd1:    val = 9'({1'b0, dr[ri]} * 9'd16) + 9'(xr[4*ri +: 4]) - 9'd128;
      default: val = 9'({1'b0, dr[ri]}) - 9'd128;
    endcase
  end
  wire o_load = rv && (!ov || o_ready);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      v0 <= 1'b0; v1 <= 1'b0; bp <= '0; busy <= 1'b0; wfull <= 1'b0; rv <= 1'b0; ri <= '0; ov <= 1'b0; k <= '0;
    end else if (clr) begin
      v0 <= 1'b0; v1 <= 1'b0; bp <= '0; busy <= 1'b0; wfull <= 1'b0; rv <= 1'b0; ri <= '0; ov <= 1'b0; k <= '0;
    end else begin
      // bit queue
      bp <= bpn[5:0];
      case (npop)
        2'd0: if (w_acc) begin if (!v0) v0 <= 1'b1; else v1 <= 1'b1; end
        2'd1: begin
          if (v1) v1 <= w_acc;
          else    v0 <= w_acc;
        end
        default: begin v0 <= w_acc; v1 <= 1'b0; end
      endcase
      // divide engine
      if (take_r) wfull <= 1'b0;
      if (start_g) begin
        if (mode == 2'd2) begin
          wfull <= 1'b1;
        end else begin
          busy <= 1'b1; k <= 3'd6;
        end
      end else if (busy) begin
        k <= k - 3'd1;
        if (k == 3'd1) begin busy <= 1'b0; wfull <= 1'b1; end
      end
      // output buffer
      if (o_load) begin
        ri <= ri + 3'd1;
        if (ri == 3'd7) rv <= 1'b0;
      end
      if (take_r) begin rv <= 1'b1; ri <= 3'd0; end
      if (o_load) ov <= 1'b1;
      else if (o_ready) ov <= 1'b0;
    end
  end

  always_ff @(posedge clk) begin
    case (npop)
      2'd0: if (w_acc) begin if (!v0) q0 <= w_data; else q1 <= w_data; end
      2'd1: begin
        if (v1) begin q0 <= q1; if (w_acc) q1 <= w_data; end
        else q0 <= w_data;
      end
      default: q0 <= w_data;
    endcase
    if (start_g) begin
      if (mode == 2'd2) begin
        for (int j = 0; j < 8; j++) dw[j] <= grp[8*j +: 8];
      end else begin
        dw[7] <= {3'b000, rv17};
        v     <= qv;
        for (int j = 0; j < 8; j++)
          xw[4*j +: 4] <= (mode == 2'd0) ? {1'b0, grp[3*j +: 3]} : grp[4*j +: 4];
      end
    end else if (busy) begin
      dw[k] <= {3'b000, rv17};
      v     <= qv;
      if (k == 3'd1) dw[0] <= (qv[7:0] >= 8'd17) ? qv[7:0] - 8'd17 : qv[7:0];   // x1[0] = (v/17^7) % 17
    end
    if (take_r) begin
      for (int j = 0; j < 8; j++) dr[j] <= dw[j];
      xr <= xw;
    end
    if (o_load) o_val <= val;
  end
  assign o_valid = ov;
endmodule
