// CODEC lane arithmetic, split over two register stages (S0 -> SB -> S1 / ho_data).
//
// The residue of the reference is rl_kem_mod_q(a) = a mod q (canonical) on the whole input domain
// (exhaustively checked).  With a = x + e (+ RATIO*cw for VOUT) the lane computes
// (x + k) mod q, k = e + (cwr ? RATIO : 0) in [-1, RATIO+1], as a folded sum (stage A) and a range
// correction (stage B):
//   q=769: s = x[9:0] + T(x[15:10] signed) + k in [-1, 2177], T(h) = 1024*h mod 769 (codec_t769, before S0)
//   q=257: r = x[7:0] - x[15:8] (signed) + k    in [-256, 641]  (256 = -1 mod 257)
//   stage B: m = s (or r) - j*q for the j in {-1,0,1,2} that lands in [0,q).
// Then:
//   UOUT (non-Star) ubyte = m & 0xFF                        (reference mq(x+e1) & 0xFF)
//   VOUT            code  = c2 compress of m                 (m = mq(x+e2) + RATIO*cw mod q, reference
//                                                              "- q, += (>>15)&q" form; codec_vcode)
//   Star HATM       hatm  = v - m, +769 if negative           (k = 0)
//   non-Star HATM   SB field {neg, big, su[9:0]} for the int16 reference su = x + (x<0 ? 257 : 0),
//                   neg = su < 0, big = su >= 512; hatm = low 10 bits of h = v - su, +257 if h < 0, where
//                   h < 0 <=> v < su <=> big | (!neg & v < su[9:0]) (v in [0,256]); the low 10 bits only
//                   depend on su[9:0].
// v = poly_decompress_c2(code) supplied by the caller.

module codec_t769 (            // T(h) = (1024*h) mod 769 for h = a[16:10] (signed 7-bit), computed on the
  input  logic [6:0] h,        // input beat and registered into S0 (Star only)
  output logic [9:0] t
);
function automatic logic [9:0] f_t769(input logic [6:0] h);   // (1024*h) mod 769, h signed 7-bit
  logic [9:0] t;
  case (h)
      7'h40: t = 10'd598; 7'h41: t = 10'd84; 7'h42: t = 10'd339; 7'h43: t = 10'd594;
      7'h44: t = 10'd80; 7'h45: t = 10'd335; 7'h46: t = 10'd590; 7'h47: t = 10'd76;
      7'h48: t = 10'd331; 7'h49: t = 10'd586; 7'h4a: t = 10'd72; 7'h4b: t = 10'd327;
      7'h4c: t = 10'd582; 7'h4d: t = 10'd68; 7'h4e: t = 10'd323; 7'h4f: t = 10'd578;
      7'h50: t = 10'd64; 7'h51: t = 10'd319; 7'h52: t = 10'd574; 7'h53: t = 10'd60;
      7'h54: t = 10'd315; 7'h55: t = 10'd570; 7'h56: t = 10'd56; 7'h57: t = 10'd311;
      7'h58: t = 10'd566; 7'h59: t = 10'd52; 7'h5a: t = 10'd307; 7'h5b: t = 10'd562;
      7'h5c: t = 10'd48; 7'h5d: t = 10'd303; 7'h5e: t = 10'd558; 7'h5f: t = 10'd44;
      7'h60: t = 10'd299; 7'h61: t = 10'd554; 7'h62: t = 10'd40; 7'h63: t = 10'd295;
      7'h64: t = 10'd550; 7'h65: t = 10'd36; 7'h66: t = 10'd291; 7'h67: t = 10'd546;
      7'h68: t = 10'd32; 7'h69: t = 10'd287; 7'h6a: t = 10'd542; 7'h6b: t = 10'd28;
      7'h6c: t = 10'd283; 7'h6d: t = 10'd538; 7'h6e: t = 10'd24; 7'h6f: t = 10'd279;
      7'h70: t = 10'd534; 7'h71: t = 10'd20; 7'h72: t = 10'd275; 7'h73: t = 10'd530;
      7'h74: t = 10'd16; 7'h75: t = 10'd271; 7'h76: t = 10'd526; 7'h77: t = 10'd12;
      7'h78: t = 10'd267; 7'h79: t = 10'd522; 7'h7a: t = 10'd8; 7'h7b: t = 10'd263;
      7'h7c: t = 10'd518; 7'h7d: t = 10'd4; 7'h7e: t = 10'd259; 7'h7f: t = 10'd514;
      7'h00: t = 10'd0; 7'h01: t = 10'd255; 7'h02: t = 10'd510; 7'h03: t = 10'd765;
      7'h04: t = 10'd251; 7'h05: t = 10'd506; 7'h06: t = 10'd761; 7'h07: t = 10'd247;
      7'h08: t = 10'd502; 7'h09: t = 10'd757; 7'h0a: t = 10'd243; 7'h0b: t = 10'd498;
      7'h0c: t = 10'd753; 7'h0d: t = 10'd239; 7'h0e: t = 10'd494; 7'h0f: t = 10'd749;
      7'h10: t = 10'd235; 7'h11: t = 10'd490; 7'h12: t = 10'd745; 7'h13: t = 10'd231;
      7'h14: t = 10'd486; 7'h15: t = 10'd741; 7'h16: t = 10'd227; 7'h17: t = 10'd482;
      7'h18: t = 10'd737; 7'h19: t = 10'd223; 7'h1a: t = 10'd478; 7'h1b: t = 10'd733;
      7'h1c: t = 10'd219; 7'h1d: t = 10'd474; 7'h1e: t = 10'd729; 7'h1f: t = 10'd215;
      7'h20: t = 10'd470; 7'h21: t = 10'd725; 7'h22: t = 10'd211; 7'h23: t = 10'd466;
      7'h24: t = 10'd721; 7'h25: t = 10'd207; 7'h26: t = 10'd462; 7'h27: t = 10'd717;
      7'h28: t = 10'd203; 7'h29: t = 10'd458; 7'h2a: t = 10'd713; 7'h2b: t = 10'd199;
      7'h2c: t = 10'd454; 7'h2d: t = 10'd709; 7'h2e: t = 10'd195; 7'h2f: t = 10'd450;
      7'h30: t = 10'd705; 7'h31: t = 10'd191; 7'h32: t = 10'd446; 7'h33: t = 10'd701;
      7'h34: t = 10'd187; 7'h35: t = 10'd442; 7'h36: t = 10'd697; 7'h37: t = 10'd183;
      7'h38: t = 10'd438; 7'h39: t = 10'd693; 7'h3a: t = 10'd179; 7'h3b: t = 10'd434;
      7'h3c: t = 10'd689; 7'h3d: t = 10'd175; 7'h3e: t = 10'd430; 7'h3f: t = 10'd685;
    default: t = 10'd0;
  endcase
  return t;
endfunction
  assign t = f_t769(h);
endmodule

module codec_lmod (             // stage A
  input  logic        star,
  input  logic        hatm,     // HATM job
  input  logic        cwr,      // VOUT and codeword bit set: add RATIO
  input  logic [15:0] x,
  input  logic [9:0]  t769,     // codec_t769 of {x[15], x[15:10]} (Star)
  input  logic [1:0]  e,        // 2-bit signed ternary (only -1, 0, +1 occur; 0 for HATM)
  output logic [12:0] f
);
  logic [15:0] su;
  logic signed [12:0] k;
  always_comb begin
    su = $signed(x) < 0 ? x + 16'd257 : x;
    k  = $signed({{11{e[1]}}, e}) + (cwr ? (star ? 13'sd385 : 13'sd129) : 13'sd0);
    if (hatm && !star) f = {1'b0, su[15], !su[15] && (su[14:9] != 6'd0), su[9:0]};
    else if (star)     f = $signed({3'b000, x[9:0]}) + $signed({3'b000, t769}) + k;
    else               f = $signed({5'b00000, x[7:0]}) - $signed({{5{x[15]}}, x[15:8]}) + k;
  end
endmodule

module codec_lcorr (            // stage B range correction: m = f mod q, f in [-q, 3q)
  input  logic        star,
  input  logic [12:0] f,
  output logic [9:0]  m
);
  logic signed [12:0] fs, q1, q2;
  always_comb begin
    fs = $signed(f);
    q1 = star ? 13'sd769 : 13'sd257;
    q2 = star ? 13'sd1538 : 13'sd514;
    if (fs < 0)        m = 10'(fs + q1);
    else if (fs >= q2) m = 10'(fs - q2);
    else if (fs >= q1) m = 10'(fs - q1);
    else               m = fs[9:0];
  end
endmodule

module codec_lane (             // stage B HATM
  input  logic        star,
  input  logic [11:0] f,       // non-Star: SB field {neg, big, su[9:0]}; Star: {2'b00, m}
  input  logic [9:0]  v,       // decompressed c2 value
  output logic [9:0]  hatm
);
  logic [10:0] hd;
  logic [9:0]  h769, hns;
  logic        lt;
  always_comb begin
    hd   = {1'b0, v} - {1'b0, f[9:0]};
    h769 = hd[10] ? 10'(hd + 11'd769) : hd[9:0];
    lt   = f[10] || (!f[11] && hd[10]);
    hns  = hd[9:0] + (lt ? 10'd257 : 10'd0);
    hatm = star ? h769 : hns;
  end
endmodule
