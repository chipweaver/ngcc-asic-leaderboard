// PAU shared arithmetic helpers and the base-multiplication schedule tables.
package pau_pkg;

  // Montgomery reduction, bit-exact to the reference montgomery_reduce():
  //   u = (int16)(p * QINV); t = (p - u*q) >> 16; return (int16)t
  // QINV = -255 (q=257) or -767 (q=769). Because u*q == p (mod 2^16) the result equals
  // (p >>> 16) - ((u*q) >>> 16) exactly. Valid for |p| < 2^26.
  function automatic logic signed [15:0] mr_u(input logic [15:0] pl, input logic star);
    logic [7:0] lo, hi, uh;
    lo = pl[7:0];
    hi = pl[15:8];
    // u = p_lo * (1 - 256) or p_lo * (1 - 768) mod 2^16
    uh = star ? (hi - lo - {lo[6:0], 1'b0}) : (hi - lo);
    mr_u = {uh, lo};
  endfunction

  function automatic logic signed [15:0] mr_fin(input logic signed [10:0] ph, input logic signed [15:0] u,
                                                input logic star);
    logic signed [26:0] uq;
    // u*q with q = 257 = 256+1 or 769 = 512+256+1
    uq = {{11{u[15]}}, u} + ({{11{u[15]}}, u} <<< 8) + (star ? ({{11{u[15]}}, u} <<< 9) : 27'sd0);
    mr_fin = {{5{ph[10]}}, ph} - {{5{uq[26]}}, uq[26:16]};
  endfunction

  function automatic logic signed [15:0] mredc(input logic signed [26:0] p, input logic star);
    mredc = mr_fin(p[26:16], mr_u(p[15:0], star), star);
  endfunction

  // Canonical reduction s mod q of an 18-bit signed s in two pipeline steps (exhaustively checked
  // against s mod q for all 2^18 values). For these sets rl_kem_mod_q(s) is the
  // canonical residue of s (2^16 == 1 mod 257; 171 * 2^-16 == 1 mod 769).
  //   q = 769: r1 = s[11:0] + 251*(s >>> 12)                 in [-8032, 11876]   (2^12 == 251)
  //            r2 = r1[11:0] + 251*(r1 >>> 12) in [-502, 4597]; r3 = r2[9:0] + 255*(r2 >>> 10) in [-255, 2043]
  //            out = (r3 + 769) - k*769, k = 0..3
  //   q = 257: r1 = s[7:0] - (s >>> 8)                        in [-511, 767]      (2^8 == -1)
  //            r2 = r1[7:0] - (r1 >>> 8) in [-2, 257]; out = r2 (+257 / -257)
  function automatic logic signed [14:0] fold1(input logic signed [17:0] s, input logic star);
    logic signed [5:0]  a7;
    logic signed [9:0]  a2;
    logic signed [14:0] r7, r2;
    a7 = s[17:12];
    a2 = s[17:8];
    r7 = $signed({3'b000, s[11:0]}) + ($signed({{9{a7[5]}}, a7}) <<< 8) - ($signed({{9{a7[5]}}, a7}) <<< 2)
         - $signed({{9{a7[5]}}, a7});
    r2 = $signed({7'd0, s[7:0]}) - $signed({{5{a2[9]}}, a2});
    fold1 = star ? r7 : r2;
  endfunction

  function automatic logic [9:0] fold2(input logic signed [14:0] r1, input logic star);
    logic signed [2:0]  a2;
    logic signed [13:0] r2;
    logic signed [3:0]  a3;
    logic signed [11:0] r3;
    logic signed [12:0] v7;
    logic signed [10:0] w2, v2;
    // q = 769
    a2 = r1[14:12];
    r2 = $signed({2'b00, r1[11:0]}) + (a2 == -3'sd2 ? -14'sd502 : a2 == -3'sd1 ? -14'sd251 :
                                       a2 == 3'sd1 ? 14'sd251 : a2 == 3'sd2 ? 14'sd502 : 14'sd0);
    a3 = r2[13:10];
    r3 = $signed({2'b00, r2[9:0]}) + (a3 == -4'sd1 ? -12'sd255 : a3 == 4'sd1 ? 12'sd255 :
                                      a3 == 4'sd2 ? 12'sd510 : a3 == 4'sd3 ? 12'sd765 :
                                      a3 == 4'sd4 ? 12'sd1020 : 12'sd0);
    v7 = 13'(r3) + 13'sd769;
    if (v7 >= 13'sd2307)      v7 = v7 - 13'sd2307;
    else if (v7 >= 13'sd1538) v7 = v7 - 13'sd1538;
    else if (v7 >= 13'sd769)  v7 = v7 - 13'sd769;
    // q = 257
    w2 = $signed({3'b000, r1[7:0]}) - $signed({{8{r1[10]}}, r1[10:8]});
    v2 = w2;
    if (w2 < 0)                 v2 = w2 + 11'sd257;
    else if (w2 >= 11'sd257)    v2 = w2 - 11'sd257;
    fold2 = star ? v7[9:0] : v2[9:0];
  endfunction

  // int16 -> [0,257) (exact for every int16): x = 256h + l == l - h (mod 257)
  function automatic logic [9:0] red257(input logic signed [15:0] x);
    logic signed [10:0] v;
    v = $signed({3'b000, x[7:0]}) - $signed({{3{x[15]}}, x[15:8]});
    if (v < 0)            v = v + 11'sd257;
    else if (v >= 11'sd257) v = v - 11'sd257;
    red257 = v[9:0];
  endfunction

  // X operand (BMUL a-side) reduced to [0,1024) with the residue mod q kept: non-Star any int16 ->
  // l - h (+257 if negative) in [0,384); Star: domain [0,769) taken as is.
  function automatic logic [9:0] xcanon(input logic signed [15:0] x, input logic star);
    logic signed [9:0] v;
    v = $signed({2'b00, x[7:0]}) - $signed({{2{x[15]}}, x[15:8]});
    if (v < 0) v = v + 10'sd257;
    xcanon = star ? x[9:0] : v[9:0];
  endfunction

  // (a + b) mod q for a, b in [0,q)
  function automatic logic [9:0] addq(input logic [9:0] a, input logic [9:0] b, input logic star);
    logic [10:0] s;
    s = {1'b0, a} + {1'b0, b};
    if (s >= (star ? 11'd769 : 11'd257)) s = s - (star ? 11'd769 : 11'd257);
    addq = s[9:0];
  endfunction

  // NTT_CAND layer 0 + layer-1 pre-add on ternary inputs: a +- fqmul(f[1], b) for a, b in {-1,0,1}
  // as a constant table indexed by {star, sub, code_b[1:0], code_a[1:0]} (code: 00/10 = 0, 01 = +1, 11 = -1)
  function automatic logic signed [15:0] p1_entry(input int idx);
    int av, bv, tv, r, st, sb;
    st = (idx >> 5) & 1; sb = (idx >> 4) & 1;
    bv = ((idx >> 2) & 1) ? (((idx >> 3) & 1) ? -1 : 1) : 0;
    av = (idx & 1) ? (((idx >> 1) & 1) ? -1 : 1) : 0;
    tv = (bv == 0) ? 0 : int'(mredc(27'(bv * (st ? 605 : 241)), st[0]));
    r  = sb ? (av - tv) : (av + tv);
    return 16'(r);
  endfunction
  function automatic logic signed [15:0] p1_lut(input logic [5:0] idx);
    logic signed [15:0] r;
    r = '0;
    for (int i = 0; i < 64; i++) if (idx == 6'(i)) r = p1_entry(i);
    return r;
  endfunction

  // ---------------------------------------------------------------------------------------
  // BMUL schedule. A word = 8 coefficients (d=8: 1 block, d=4: 2 blocks, d=2: 4 blocks).
  // Lane pair m (lanes 2m, 2m+1) computes the same product type for operand pairs 0 and 1;
  // the two results are summed (u_m). C_i = (X_i)(Y_i), S_ij = (X_i+X_j)(Y_i+Y_j)
  // (i, j = word coefficient indices). Period P = 5 (d8), 3 (d4), 2 (d2) cycles per word.
  // dsel: 0 = d2, 1 = d4, 2 = d8.
  // typ: 0 idle, 1 C, 2 S, 3 Z (zeta multiplications of an older word, per-lane mapping).
  // ---------------------------------------------------------------------------------------
  typedef struct packed {
    logic [1:0] typ;
    logic [2:0] i;
    logic [2:0] j;
  } bslot_t;

  function automatic bslot_t bs(input logic [1:0] typ, input int i, input int j);
    bslot_t r;
    r.typ = typ; r.i = 3'(i); r.j = 3'(j);
    return r;
  endfunction

  function automatic bslot_t bm_slot(input int dsel, input int c, input int m);
    bslot_t r;
    r = bs(2'd0, 0, 0);
    if (dsel == 2) begin // d = 8
      case (c)
        0: r = bs(2'd1, m, m);
        1: case (m)
             0: r = bs(2'd2,1,7); 1: r = bs(2'd2,2,6); 2: r = bs(2'd2,3,5); 3: r = bs(2'd2,2,7);
             4: r = bs(2'd2,3,6); 5: r = bs(2'd2,4,5); 6: r = bs(2'd2,3,7); default: r = bs(2'd2,4,6);
           endcase
        2: case (m)
             0: r = bs(2'd2,4,7); 1: r = bs(2'd2,5,6); 2: r = bs(2'd2,5,7); 3: r = bs(2'd2,6,7);
             4: r = bs(2'd2,0,1); 5: r = bs(2'd2,0,2); 6: r = bs(2'd2,0,3); default: r = bs(2'd2,1,2);
           endcase
        3: case (m)
             0: r = bs(2'd2,0,4); 1: r = bs(2'd2,1,3); 2: r = bs(2'd2,0,5); 3: r = bs(2'd2,1,4);
             4: r = bs(2'd2,2,3); 5: r = bs(2'd2,0,6); 6: r = bs(2'd2,1,5); default: r = bs(2'd2,2,4);
           endcase
        4: case (m)
             0: r = bs(2'd2,0,7); 1: r = bs(2'd2,1,6); 2: r = bs(2'd2,2,5); 3: r = bs(2'd2,3,4);
             default: r = bs(2'd3,0,0);
           endcase
        default: r = bs(2'd0,0,0);
      endcase
    end else if (dsel == 1) begin // d = 4, blocks at coefs 0..3 and 4..7
      case (c)
        0: r = bs(2'd1, m, m);
        1: case (m)
             0: r = bs(2'd2,0,1); 1: r = bs(2'd2,0,2); 2: r = bs(2'd2,0,3); 3: r = bs(2'd2,1,2);
             4: r = bs(2'd2,1,3); default: r = bs(2'd3,0,0);
           endcase
        2: case (m)
             0: r = bs(2'd2,2,3); 1: r = bs(2'd2,4,5); 2: r = bs(2'd2,4,6); 3: r = bs(2'd2,4,7);
             4: r = bs(2'd2,5,6); 5: r = bs(2'd2,5,7); 6: r = bs(2'd2,6,7); default: r = bs(2'd0,0,0);
           endcase
        default: r = bs(2'd0,0,0);
      endcase
    end else begin // d = 2, blocks (0,1) (2,3) (4,5) (6,7)
      case (c)
        0: if (m < 6) r = bs(2'd1, m, m); else r = bs(2'd3,0,0);
        1: case (m)
             0: r = bs(2'd1,6,6); 1: r = bs(2'd1,7,7);
             2: r = bs(2'd2,0,1); 3: r = bs(2'd2,2,3); 4: r = bs(2'd2,4,5); 5: r = bs(2'd2,6,7);
             default: r = bs(2'd0,0,0);
           endcase
        default: r = bs(2'd0,0,0);
      endcase
    end
    return r;
  endfunction

  // Zeta lane mapping in the Z cycle: lane -> word coefficient n whose high part H[n] it multiplies.
  // d8: lanes 8..14 -> n = 0..6. d4: lanes 10..15 -> n = 4b+k (b = 0,1; k = 0..2). d2: lanes 12..15 -> n = 2b.
  function automatic logic [3:0] bm_zlane(input int dsel, input int lane); // {valid, n[2:0]}
    int n;
    bm_zlane = 4'd0;
    if (dsel == 2) begin
      if (lane >= 8 && lane <= 14) bm_zlane = {1'b1, 3'(lane - 8)};
    end else if (dsel == 1) begin
      if (lane >= 10) begin
        n = ((lane - 10) / 3) * 4 + ((lane - 10) % 3);
        bm_zlane = {1'b1, 3'(n)};
      end
    end else begin
      if (lane >= 12) bm_zlane = {1'b1, 3'((lane - 12) * 2)};
    end
  endfunction

  // inverse: word coefficient n -> zeta lane (valid when n has a high part)
  function automatic int bm_nlane(input int dsel, input int n);
    if (dsel == 2) bm_nlane = 8 + n;
    // lanes with n % 4 == 3 carry no zeta product in this stage (has = 0); return an in-range dummy index
    else if (dsel == 1) bm_nlane = ((n % 4) == 3) ? 0 : 10 + (n / 4) * 3 + (n % 4);
    else bm_nlane = 12 + n / 2;
  endfunction

endpackage
