// fft_magchk: reject test of one FFT output, given r = rsh32(v,8) of re and im (9-bit signed,
// range [-128,128]) and bound (<= 4096):  rej = (re^2 + im^2 >= bound)   [C: ((bound-1)-comp)>>31]
// r outside [-64,63] always rejects (r^2 >= 4096 >= bound); otherwise the 7-bit signed square is used
// (r = -64 gives 4096, also a reject).  Exhaustively checked.
module fft_magchk (
  input  logic [8:0]  re, im,
  input  logic [12:0] bound,
  output logic        rej
);
  logic signed [6:0] a, b;
  logic              big;
  logic [13:0]       cmp;          // up to 2*4096
  assign a   = re[6:0];
  assign b   = im[6:0];
  assign big = ~((re[8:6] == 3'b000) | (re[8:6] == 3'b111)) |
               ~((im[8:6] == 3'b000) | (im[8:6] == 3'b111));
  assign cmp = 14'(a * a) + 14'(b * b);
  assign rej = big | (cmp >= {1'b0, bound});
endmodule
