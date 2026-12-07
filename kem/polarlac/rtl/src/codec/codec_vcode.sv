// VOUT c2 code of a canonical v' in [0,q) (v' = mq(x + e2) + RATIO*cw mod q, from codec_lmod):
// poly_compress_c2 code = ((v'<<d) + q/2) * RECIP_Q >> 24 & (2^d-1), evaluated exactly for v' in [0,q)
// by the equivalent closed forms (exhaustively checked): 257,d=3: (v'+15)>>5; 257,d=4: (v'+7)>>4;
// 769,d=4: floor((v'+23)/48) = ((((v'+23)>>4) * 43) >> 7).
module codec_vcode (
  input  logic       star,
  input  logic       light,
  input  logic [9:0] v,
  output logic [3:0] code
);
  logic [5:0]  w;
  logic [11:0] w43;
  always_comb begin
    w   = 6'((v + 10'd23) >> 4);
    w43 = {6'd0, w} * 12'd43;
    if (star)       code = w43[10:7];
    else if (light) code = {1'b0, 3'((v + 10'd15) >> 5)};
    else            code = 4'((v + 10'd7) >> 4);
  end
endmodule
