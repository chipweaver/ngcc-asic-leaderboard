// samp_pkg: helper functions shared by uni_sampler, gauss_sampler and chal_sampler
// (per-level stream geometry, RCDT compare kernels, ApproxExp approximation stages).
// The ROM contents live in the generated samp_rom_pkg.
package samp_pkg;
  import shuttle_pkg::*;
  import samp_rom_pkg::*;

  // ------------------------------------------------------------------------------------------
  // Per-level geometry
  // ------------------------------------------------------------------------------------------
  // SampleY lane chunk w = KVEC*n/16 (112/192/384)
  function automatic logic [8:0] gs_wy(input lvl_t l);
    return (l == 2'd0) ? 9'd112 : (l == 2'd1) ? 9'd192 : 9'd384;
  endfunction
  // sign bytes ceil(w/8) (14/24/48)
  function automatic logic [5:0] gs_signbytes(input lvl_t l);
    return (l == 2'd0) ? 6'd14 : (l == 2'd1) ? 6'd24 : 6'd48;
  endfunction
  // virtual shift for mode Y: makes sign bytes + minibatches word aligned (2/0/0)
  function automatic logic [2:0] gs_shy(input lvl_t l);
    return (l == 2'd0) ? 3'd2 : 3'd0;
  endfunction
  // ExpandS chunk widths ws = ELL*n/16, we = EM*n/16
  function automatic logic [8:0] gs_ws(input lvl_t l);
    return (l == 2'd0) ? 9'd48 : (l == 2'd1) ? 9'd96 : 9'd192;
  endfunction
  function automatic logic [8:0] gs_we(input lvl_t l);
    return (l == 2'd0) ? 9'd48 : (l == 2'd1) ? 9'd64 : 9'd128;
  endfunction
  // noise tables: s chunk / e chunk
  function automatic logic [1:0] gs_ts_s(input lvl_t l);
    return (l == 2'd0) ? TS_N085 : TS_N090;
  endfunction
  function automatic logic [1:0] gs_ts_e(input lvl_t l);
    return (l == 2'd0) ? TS_N085 : (l == 2'd1) ? TS_N100 : TS_N090;
  endfunction
  function automatic logic [3:0] gs_logn(input lvl_t l);
    return (l == 2'd0) ? 4'd8 : (l == 2'd1) ? 4'd9 : 4'd10;
  endfunction

  // ------------------------------------------------------------------------------------------
  // RCDT kernels (exact cdt_scan96 semantics)
  // ------------------------------------------------------------------------------------------
  // Exact borrow-FOLD compare of one row: b0=[v0<Z0]; b1=[v1<(Z1+b0) mod 2^32];
  // b2=[v2<(Z2+b1) mod 2^32].
  function automatic logic cdt_row_lt(input logic [31:0] v0, input logic [31:0] v1,
                                      input logic [31:0] v2, input logic [95:0] z);
    logic b0, b1, b2;
    logic [31:0] t1, t2;
    b0 = (v0 < z[31:0]);
    t1 = z[63:32] + {31'd0, b0};
    b1 = (v1 < t1);
    t2 = z[95:64] + {31'd0, b1};
    b2 = (v2 < t2);
    return b2;
  endfunction

  // Fast path over one (constant) table: x = #{i : v2 < Z2_i}; tie when some v2 == Z2_i
  // (or a row has Z2 = 0xFFFFFFFF, where the incoming borrow could wrap). Without a tie the
  // borrow chain cannot change any row's result, so x is exact.
  function automatic logic [6:0] cdt_fast_tab(input logic [1:0] ts, input logic [31:0] v2);
    logic [5:0] x;
    logic tie;
    logic [95:0] z;
    x = 6'd0;
    tie = 1'b0;
    for (int i = 0; i < 36; i++) begin
      if (i < rcdt_len(ts)) begin
        z = rcdt_row(ts, 6'(i));
        if (v2 < z[95:64]) x = x + 6'd1;
        if ((v2 == z[95:64]) || (z[95:64] == 32'hFFFF_FFFF)) tie = 1'b1;
      end
    end
    return {tie, x};
  endfunction

  // Variable-table fast path: four constant-table instances, result selected by ts.
  function automatic logic [6:0] cdt_fast(input logic [1:0] ts, input logic [31:0] v2);
    logic [6:0] rz, r85, r90, r100;
    rz   = cdt_fast_tab(TS_Z, v2);
    r85  = cdt_fast_tab(TS_N085, v2);
    r90  = cdt_fast_tab(TS_N090, v2);
    r100 = cdt_fast_tab(TS_N100, v2);
    case (ts)
      TS_Z:    return rz;
      TS_N085: return r85;
      TS_N090: return r90;
      default: return r100;
    endcase
  endfunction

  // ------------------------------------------------------------------------------------------
  // ApproxExp approximation p~ (bit-exact with the ROM generator model)
  // ------------------------------------------------------------------------------------------
  // stage 1: N = y*(y+512x)
  function automatic logic [22:0] pexp_n(input logic [5:0] x, input logic [7:0] y);
    logic [14:0] s;
    s = {x, 9'd0} + {7'd0, y};
    return 23'(23'(y) * 23'(s));
  endfunction
  // stage 2: t = (N*KC) >> KS  (Q20; t < 2^23)
  function automatic logic [22:0] pexp_t(input logic [22:0] n);
    logic [35:0] p;
    p = 36'(n) * 36'(PEXP_KC);
    return p[PEXP_KS +: 23];
  endfunction
  // stage 3a: ROM lookup {A[i], D[i], r}, i = f[19:14], r = f[13:2]
  function automatic logic [49:0] pexp_ad(input logic [19:0] f);
    return {pexp_a(f[19:14]), pexp_d(f[19:14]), f[13:2]};
  endfunction
  // stage 3b: pl = A - ((D*r) >> 12)  (Q22 of 2^-f)
  function automatic logic [21:0] pexp_interp(input logic [49:0] adr);
    logic [27:0] p;
    p = 28'(adr[27:12]) * 28'(adr[11:0]);
    return adr[49:28] - 22'(p[27:12]);
  endfunction
  // whole approximation p~ (Q22) = pl >> e (reference composition for unit tests)
  function automatic logic [21:0] pexp_ptilde(input logic [5:0] x, input logic [7:0] y);
    logic [22:0] t;
    t = pexp_t(pexp_n(x, y));
    return pexp_interp(pexp_ad(t[19:0])) >> t[22:20];
  endfunction

endpackage
