// shuttle_arith_pkg: per-coefficient arithmetic of rounding.c / reduce.c, bit-exact.
// All functions are combinational; callers pipeline as needed.
package shuttle_arith_pkg;
  import shuttle_pkg::*;

  // ---------------------------------------------------------------- modular helpers
  // freeze(a) for -q <= a < 2q: canonical representative in [0,q)
  function automatic logic [15:0] freeze_q(input logic signed [31:0] a, input lvl_t l);
    logic signed [31:0] q, r;
    q = f_q(l);
    r = a;
    if (r < 0) r = r + q;
    else if (r >= q) r = r - q;
    return r[15:0];
  endfunction

  // reduce_mod_2q(a) for -2q <= a < 4q: canonical representative in [0,2q)
  function automatic logic [16:0] mod_2q(input logic signed [31:0] a, input lvl_t l);
    logic signed [31:0] d, r;
    d = 2 * f_q(l);
    r = a;
    if (r < 0) r = r + d;
    else if (r >= d) r = r - d;
    return r[16:0];
  endfunction

  // bmodpm_q(a) for |a| < 2q: reduce32 (sign-symmetric remainder) then center to
  // [-(q-1)/2, (q-1)/2]
  function automatic logic signed [16:0] bmodpm_q(input logic signed [31:0] a, input lvl_t l);
    logic signed [31:0] q, r, hi;
    q  = f_q(l);
    hi = (q - 1) / 2;
    r  = a;
    if (r >= q) r = r - q;
    else if (r <= -q) r = r + q;
    if (r > hi)  r = r - q;
    if (r < -hi) r = r + q;
    return r[16:0];
  endfunction

  // ---------------------------------------------------------------- compress_y
  // blk: 0 = y_0 (alpha_1), 1 = s block (alpha_s), 2 = e block (alpha_e)
  function automatic logic signed [15:0] compress_coef(input logic signed [23:0] v, input lvl_t l,
                                                       input logic [1:0] blk);
    logic [22:0] rcp; logic [5:0] sh; logic [43:0] bias; logic [18:0] koff;
    logic signed [63:0] t;
    case (l)
      2'd0: case (blk)
              2'd0:    begin rcp = 23'd2982617; sh = 6'd29; bias = 44'd6255353155590;  koff = 19'd11651;  end
              2'd1:    begin rcp = 23'd838861;  sh = 6'd24; bias = 44'd1759234123370;  koff = 19'd104858; end
              default: begin rcp = 23'd6710887; sh = 6'd26; bias = 44'd14073837335355; koff = 19'd209716; end
            endcase
      2'd1: case (blk)
              2'd0:    begin rcp = 23'd1988411; sh = 6'd29; bias = 44'd4170682130445;  koff = 19'd7768;   end
              default: begin rcp = 23'd6710887; sh = 6'd26; bias = 44'd14073837335355; koff = 19'd209716; end
            endcase
      default: case (blk)
              2'd0:    begin rcp = 23'd3728271; sh = 6'd30; bias = 44'd7819526464560;  koff = 19'd7282;   end
              default: begin rcp = 23'd2796203; sh = 6'd24; bias = 44'd5864082287277;  koff = 19'd349526; end
            endcase
    endcase
    t = (64'sd2 * $signed({{40{v[23]}}, v}) * $signed({41'd0, rcp}) + $signed({20'd0, bias})) >>> sh;
    return 16'(t - $signed({45'd0, koff}));
  endfunction

  // ---------------------------------------------------------------- high bits / hints
  function automatic int f_log2_alphah(lvl_t l); return (l == 2'd2) ? 11 : 10; endfunction

  // highbits_reduced(x), x in [0,2q)
  function automatic logic [6:0] highbits(input logic [16:0] x, input lvl_t l);
    logic [17:0] b;
    b = ({1'b0, x} + 18'(f_alphah(l) >> 1)) >> f_log2_alphah(l);
    if (b >= 18'(f_hh(l))) b = b - 18'(f_hh(l));
    return b[6:0];
  endfunction

  // make_hint for one coefficient: w = comY in [0,2q), z2 = compressed e-block z coefficient
  function automatic logic [6:0] make_hint_coef(input logic [16:0] w, input logic signed [15:0] z2,
                                                input lvl_t l);
    logic [16:0] wt; logic signed [8:0] hb;
    wt = mod_2q($signed({15'd0, w}) - 32'(2 * z2), l);
    hb = $signed({2'b0, highbits(w, l)}) - $signed({2'b0, highbits(wt, l)});
    if (hb < 0) hb = hb + 9'(f_hh(l));
    return hb[6:0];
  endfunction

  // use_hint for one coefficient. wt = comY_tilde in [0,2q), c0 = commitment low bit (row 0 only).
  // Returns comY_h (bucket) and z2p (centered).
  function automatic logic [6:0] use_hint_h(input logic [6:0] h, input logic [16:0] wt, input lvl_t l);
    logic [7:0] s;
    s = {1'b0, h} + {1'b0, highbits(wt, l)};
    if (s >= 8'(f_hh(l))) s = s - 8'(f_hh(l));
    return s[6:0];
  endfunction

  function automatic logic signed [16:0] use_hint_z2p(input logic [6:0] cyh, input logic [16:0] wt,
                                                       input logic c0, input lvl_t l);
    logic signed [31:0] app, even;
    app  = 32'(f_alphah(l)) * $signed({25'd0, cyh}) + $signed({31'd0, c0});
    even = app - $signed({15'd0, wt});
    return bmodpm_q(even >>> 1, l);
  endfunction

  // ---------------------------------------------------------------- commitment
  // comY row value from t' (= freeze(t + y'_e)) and the row-0 parity bit
  function automatic logic [16:0] comy_from_tp(input logic [15:0] tp, input logic par0, input lvl_t l);
    logic [17:0] v;
    v = {1'b0, tp, 1'b0} + (par0 ? 18'(f_q(l)) : 18'd0);
    if (v >= 18'(2 * f_q(l))) v = v - 18'(2 * f_q(l));
    return v[16:0];
  endfunction

  // ---------------------------------------------------------------- KeyGen round_b
  // b0 in [0,q) (already frozen): b = vp - v0, v0 = bmodpm_pow2(vp, alpha_b); returns b and delta
  function automatic logic [15:0] roundb_b(input logic [15:0] b0, input lvl_t l);
    logic signed [31:0] vp, r, v0;
    vp = $signed({16'd0, b0});
    r  = vp & (f_alphab(l) - 1);
    v0 = (r >= (f_alphab(l) >> 1)) ? r - f_alphab(l) : r;
    return 16'(vp - v0);
  endfunction
  function automatic logic signed [15:0] roundb_delta(input logic [15:0] b0, input lvl_t l);
    logic signed [31:0] b;
    b = $signed({16'd0, roundb_b(b0, l)});
    return 16'(bmodpm_q(b - $signed({16'd0, b0}), l));
  endfunction

endpackage
