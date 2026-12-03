`timescale 1ns/1ps
// Signature codec: SIGDX (rANS decode of the signature object, read from the input object port, into
// ENC1(s1), with the salt, the malformed-signature checks and the sum of squares of s1), SIGEO (rANS
// encode of -lattice0 with the range and norm checks, then the signature object when it is valid).
// Tables: yy_cunit_tab.sv.
//
// Shared registers: four pool-word registers (rcur, rnxt, acur, anxt), one registered auxiliary
// request, two 16-byte registers (cd, hacc).
//   SIGDX   prelude: cd = input word (salt words, then downward from the end until the marker).
//           rcur/rnxt = rANS bytes, acur/anxt = raw sign/low bits (current and prefetched 32-byte word,
//           each fetched as two input words); one symbol per cycle.
//   SIGEO   rnxt = word read from the pool, anxt/rcur = next/current block of eight coefficients
//           (16 bits of lattice0, 14 bits of err1 and a fits-the-range flag each), acur = rans buffer
//           word being filled, {cd, hacc} = aux buffer word being filled; three cycles per coefficient
//           (renormalise, quotient estimate, state update); then cd/hacc pack the output words.
module yy_cunit (
    input  wire         clk,
    input  wire         rst_n,
    input  wire [1:0]   set,
    // command
    input  wire         start,
    input  wire [63:0]  ins,
    output reg          busy,
    // auxiliary pool port
    output reg          ax_req,
    output reg          ax_we,
    output reg  [5:0]   ax_bank,
    output reg  [7:0]   ax_adr,
    output reg  [255:0] ax_wd,
    input  wire         ax_gnt,
    input  wire [255:0] ax_rd,
    // input object port
    output wire         in_req,
    output wire [29:0]  in_addr,
    input  wire         in_gnt,
    input  wire [127:0] in_data,
    // output object port
    output reg          out_wr_en,
    output reg  [29:0]  out_wr_addr,
    output reg  [127:0] out_wr_data,
    output reg  [15:0]  out_wr_strb,
    // salt of the signature being written (sampler) / of the loaded signature
    input  wire [575:0] salt,
    output reg  [575:0] vsalt,
    // flags
    output reg          ok,            // SIGEO: signature encoded and written
    output reg          vbad,          // SIGDX: malformed signature or s1 out of range
    output wire [38:0]  s1_norm        // SIGDX: sum of s1[i]^2 (valid when the op is complete)
);
`include "yy_ucode.svh"
  `define FLD(op, f) ins[F_``op``_``f``_L +: F_``op``_``f``_W]

  localparam [4:0] PH_IDLE = 5'd0, PH_INIT = 5'd1, PH_LOAD = 5'd2, PH_DRUN = 5'd3, PH_DEND = 5'd4,
                   PH_ERUN = 5'd5, PH_EFIN1 = 5'd6, PH_EFIN2 = 5'd7, PH_EPAD = 5'd8,
                   PH_OSALT = 5'd9, PH_ORANS = 5'd10, PH_OAUX = 5'd11, PH_OMARK = 5'd12, PH_OZERO = 5'd13,
                   PH_OFLUSH = 5'd14, PH_FIN = 5'd15;
  localparam [1:0] OPR_DEC = 2'd1, OPR_ENC = 2'd2;
  localparam [1:0] ES_R = 2'd0, ES_M = 2'd1, ES_U = 2'd2;
  localparam [1:0] LS_DEC = 2'd1, LS_RANS = 2'd2, LS_AUX = 2'd3;
  localparam [1:0] K_LH = 2'd0, K_LL = 2'd1, K_EH = 2'd2, K_EL = 2'd3;      // SIGEO word kinds: lattice0 / err1, high / low

  // ------------------------------------------------------------------ instruction and constants
  reg  [4:0] ph;
  reg  [1:0] op_r, set_r;
  reg  [4:0] pa, pr;                  // buffer pairs: SIGEO aux buffer; SIGEO rans buffer
  reg  [7:0] ba, br;
  reg  [5:0] sl_a, sl_b, sl_c, sl_d;  // SIGDX: s1; SIGEO: l0lo, l0hi, e1lo, e1hi
  wire [4:0] opc = ins[63:59];
  wire is0 = (set_r == 2'd0), is1 = (set_r == 2'd1), is2 = set_r[1];

  wire [7:0]  c_lastcw = is0 ? 8'd63 : is1 ? 8'd127 : 8'd255;       // last coefficient word
  wire [11:0] c_d      = is0 ? 12'd512 : is1 ? 12'd1024 : 12'd2048;
  wire [10:0] c_auxb   = is0 ? 11'd384 : is1 ? 11'd640 : 11'd1280;  // bytes of raw sign/low bits
  wire [5:0]  c_lastaw = is0 ? 6'd11 : is1 ? 6'd19 : 6'd39;         // last word of them
  wire [11:0] c_maxr   = is0 ? 12'd150 : is1 ? 12'd467 : 12'd1011;  // rANS byte budget
  wire [6:0]  c_lastrw = is0 ? 7'd4 : is1 ? 7'd14 : 7'd31;          // word of byte c_maxr - 1
  wire [11:0] c_snb    = is0 ? 12'd561 : is1 ? 12'd1150 : 12'd2364; // signature bytes
  wire [7:0]  c_nin    = is0 ? 8'd36 : is1 ? 8'd72 : 8'd148;        // 16-byte words of the signature
  wire [3:0]  c_tail   = is0 ? 4'd1 : is1 ? 4'd14 : 4'd12;          // bytes in the last of them
  wire [6:0]  c_lastw  = is0 ? 7'd17 : is1 ? 7'd35 : 7'd73;         // last pool word of the signature
  wire [2:0]  c_sw     = is0 ? 3'd1 : is1 ? 3'd2 : 3'd4;            // 16-byte word and lane where the salt ends
  wire [4:0]  c_sl     = is2 ? 5'd8 : 5'd10;
  wire [11:0] c_thr    = is0 ? 12'd414 : is1 ? 12'd686 : 12'd1356;  // salt + aux bytes + 4
  wire [12:0] c_q      = is0 ? 13'd2689 : is1 ? 13'd4481 : 13'd7681;
  wire [25:0] c_bound  = is0 ? 26'd5461569 : is1 ? 26'd18636489 : 26'd58384881;
  wire [2:0]  c_nb     = is0 ? 3'd6 : 3'd5;                         // raw bits per coefficient

  function [13:0] baddr;      // byte buffer word -> {bank, address}
    input [4:0] pair; input [7:0] wd;
    begin baddr = {pair, wd[0], 1'b1, wd[7:1]}; end
  endfunction
  function [13:0] saddr;      // slot word -> {bank, address}
    input [5:0] s; input [7:0] w;
    begin saddr = {s[5:1], (^w) ^ s[0], s[0], w[7:1]}; end
  endfunction
  function [7:0] bsel;        // byte lane of two consecutive pool words
    input [511:0] v; input [5:0] i;
    begin bsel = v[{i, 3'b000} +: 8]; end
  endfunction
  function [15:0] hflags;     // per element: {all ones, all zeros}
    input [255:0] w;
    integer k;
    begin
      for (k = 0; k < 8; k = k + 1) hflags[2*k +: 2] = {&w[32*k +: 32], ~|w[32*k +: 32]};
    end
  endfunction

  // ------------------------------------------------------------------ shared state
  reg  [255:0] rcur, rnxt, acur, anxt;
  reg          rcur_v, rnxt_v, acur_v, anxt_v, r_pend, a_pend;
  reg          r_done;
  reg  [1:0]   fk, rk;                // SIGEO: kind of the next read / of the word in rnxt
  reg  [7:0]   ridx, aidx;
  reg  [5:0]   rp, ap;
  reg          ax_rv;
  reg  [127:0] cd, hacc;
  reg          cd_v;

  // ------------------------------------------------------------------ SIGDX prelude
  // Words 0 .. c_sw of the signature (salt, initial state), then downward from the last word until a
  // word with a non-zero byte after the salt: its highest such byte is the marker.
  reg  [7:0]  l_widx, l_fidx, cd_idx;
  reg         l_fl, l_dn, l_exh;
  reg         m_found, m_is80, w_nz, w_80;
  reg  [3:0]  w_top;
  reg  [11:0] m_pos;
  reg  [31:0] st0;
  wire ld = (ph == PH_LOAD);
  wire l_more = ~l_dn | (~m_found & ~l_exh);
  wire l_req  = ld & l_more;
  // decode fetch: 32-byte word f_idx as input words 2 f_idx, 2 f_idx + 1
  reg         f_act, f_ph, f_tag, f_d1, f_d1ph;
  reg  [7:0]  f_idx;
  reg  [127:0] f_lo;
  assign in_req  = l_req | f_act;
  assign in_addr = f_act ? {2'd3, 19'd0, f_idx, f_ph} : {2'd3, 20'd0, l_widx};
  wire l_fire = l_req & in_gnt;
  wire f_fire = f_act & in_gnt;
  wire f_dv   = f_d1 & f_d1ph;
  wire f_busy = f_act | f_d1;
  wire cd_last = (cd_idx == c_nin - 8'd1);
  wire cd_take = ld & cd_v;
  wire cd_bef  = (cd_idx < {5'd0, c_sw});
  wire cd_at   = (cd_idx == {5'd0, c_sw});
  reg  [127:0] cdm, cds;        // word without the lanes past the signature / salt part of the word
  reg  [15:0]  cd_nz, cd_80;
  reg  [3:0]   cd_top;
  reg          cd_top80;
  integer li;
  always @* begin
    cd_top = 4'd0; cd_top80 = 1'b0;
    for (li = 0; li < 16; li = li + 1) begin
      cdm[8*li +: 8] = (cd_last && li >= c_tail) ? 8'd0 : cd[8*li +: 8];
      cds[8*li +: 8] = (cd_bef || (cd_at && li < c_sl)) ? cd[8*li +: 8] : 8'd0;
      cd_nz[li] = (cdm[8*li +: 8] != 8'd0) & ~cd_bef & ~(cd_at && li < c_sl);
      cd_80[li] = (cdm[8*li +: 8] == 8'h80);
      if (cd_nz[li]) begin cd_top = li[3:0]; cd_top80 = cd_80[li]; end
    end
  end
  wire [31:0] cd_st = is2 ? cd[95:64] : cd[111:80];

  // ------------------------------------------------------------------ SIGDX decode
  reg  [30:0] st;
  reg  [11:0] rem, scnt;
  reg  [10:0] arem;
  reg  [23:0] bacc;
  reg  [4:0]  bc;
  reg         v_q;
  reg  [8:0]  sym_q;
  reg  [5:0]  grp_q;
  reg  [127:0] col;
  reg  [2:0]  ccnt;
  reg         col_full, qbad;
  reg  [7:0]  ow;
  wire ddrun = (ph == PH_DRUN);

  wire        di_bad    = ~m_found | ~m_is80 | (m_pos < c_thr) | st0[31] | ~(|st0[30:23]);
  wire [11:0] di_astart = m_pos - {1'b0, c_auxb};

  wire [15:0] d_low = is0 ? {4'd0, st[11:0]} : st[15:0];
  wire [18:0] d_hi  = is0 ? st[30:12] : {4'd0, st[30:16]};
  wire [13:0] d_freq;
  wire [15:0] d_start;
  wire [8:0]  d_sym;
  yy_cunit_dlut u_dlut (.set(set_r), .low(d_low), .freq(d_freq), .start(d_start), .sym(d_sym));
  wire [32:0] d_x  = d_freq * d_hi + {17'd0, d_low} - {17'd0, d_start};
  wire        d_n0 = |d_x[30:23];          // no byte
  wire        d_n1 = |d_x[22:15];          // one byte (when ~d_n0), else two
  // rp stays below 34 and ap below 33: only the first lanes of the prefetched word are reachable
  wire [7:0]  rb0  = bsel({240'd0, rnxt[15:0], rcur}, rp);
  wire [7:0]  rb1  = bsel({232'd0, rnxt[23:0], rcur}, rp + 6'd1);
  wire [30:0] d_stn = d_n0 ? d_x[30:0] : d_n1 ? {d_x[22:0], rb0} : {d_x[14:0], rb0, rb1};
  wire        d_under = ~d_n0 & ((rem == 12'd0) | (~d_n1 & (rem == 12'd1)));
  wire [11:0] d_remn = d_n0 ? rem : d_n1 ? (rem - 12'd1) : (rem - 12'd2);
  wire [5:0]  d_rpn  = d_n0 ? rp : d_n1 ? (rp + 6'd1) : (rp + 6'd2);

  wire r_rdy = rcur_v & ((rp <= 6'd30) | rnxt_v);
  wire a_rdy = (bc >= {2'd0, c_nb});
  wire adv   = ddrun & (scnt != 12'd0) & r_rdy & a_rdy & ~col_full & ~(v_q & (ccnt == 3'd7) & ax_req);
  wire r_mv  = rnxt_v & (~rcur_v | rp[5]);
  wire a_mv  = anxt_v & (~acur_v | ap[5]);

  // raw bit reader: bytes MSB first into bacc (head at bit 23)
  wire [7:0]  ab0  = bsel({248'd0, anxt[7:0], acur}, ap);
  wire        a_bv = acur_v & (~ap[5] | anxt_v) & (arem != 11'd0);
  wire [4:0]  bc1  = adv ? (bc - {2'd0, c_nb}) : bc;
  wire [23:0] bsh  = ~adv ? bacc : is0 ? {bacc[17:0], 6'd0} : {bacc[18:0], 5'd0};
  wire        a_ref = ddrun & a_bv & (bc1 <= 5'd16);
  wire [23:0] b_ins = {ab0, 16'd0} >> bc1;
  wire [23:0] baccn = a_ref ? (bsh | b_ins) : bsh;
  wire [4:0]  bcn   = a_ref ? (bc1 + 5'd8) : bc1;

  // second stage: coefficient value, checks, collection of eight
  wire        q_sign = grp_q[5];
  wire [13:0] q_abs  = is0 ? {sym_q, grp_q[4:0]} : {1'b0, sym_q, grp_q[4:1]};
  wire [15:0] q_s1   = q_sign ? (16'd0 - {2'd0, q_abs}) : {2'd0, q_abs};
  wire        q_neg0 = q_sign & (q_abs == 14'd0);
  wire        q_big  = ~q_sign & (q_abs > {1'b0, c_q});
  wire [127:0] coln  = {q_s1, col[127:16]};
  wire        d_wdir = ddrun & v_q & (ccnt == 3'd7) & ~ax_req;
  wire        d_wdef = ddrun & col_full & ~ax_req;
  wire        d_fail = ddrun & ((adv & d_under) | (v_q & q_neg0));
  wire [127:0] exs   = col_full ? col : coln;
  reg  [255:0] d_wd;                       // ENC1 of the eight coefficients
  integer di;
  reg  [17:0] d_t;
  always @* begin
    d_t = 18'd0;
    for (di = 0; di < 8; di = di + 1) begin
      d_t = 18'h20001 + {2'b11, exs[16*di +: 16]};
      d_wd[32*di +: 32] = exs[16*di + 15] ? {14'h1FFF, d_t} : {16'd0, exs[16*di +: 16]};
    end
  end
  wire d_rneed = ~rnxt_v & ~r_pend & (ridx <= {1'b0, c_lastw}) & (scnt != 12'd0);
  wire d_aneed = ~anxt_v & ~a_pend & (aidx <= {1'b0, c_lastw}) & (scnt != 12'd0);
  wire d_pickr = d_rneed & (~rcur_v | ~d_aneed | acur_v);
  wire f_go    = ddrun & ~f_busy & (d_rneed | d_aneed);
  wire [25:0] q_sq = q_abs[12:0] * q_abs[12:0];      // magnitudes are below 2^13 (largest symbol of the tables)

  // ------------------------------------------------------------------ SIGEO: coefficient pipeline
  reg  [15:0] hf;                     // per element of the last high word: {all ones, all zeros}
  reg  [2:0]  ek;
  reg         p1_v, p2_v;
  reg  [15:0] p1_s1;
  reg  [13:0] p1_e;
  reg         p1_fl, p1_fe;
  reg  [13:0] p2_freq;
  reg  [15:0] p2_start;
  reg  [3:0]  p2_sh;
  reg  [21:0] p2_m;
  reg  [26:0] p2_sq;
  reg  [5:0]  p2_grp;
  reg         p2_bad;
  reg  [1:0]  es;
  reg  [30:0] es_s;
  reg  [15:0] ex;
  reg  [20:0] ext;
  reg  [18:0] eq;
  reg  [13:0] c_f;
  reg  [15:0] c_start, c_sf;
  reg  [21:0] c_m;
  reg  [5:0]  c_grp;
  reg  [11:0] ecnt, ptr, roff;
  reg  [38:0] norm;
  assign s1_norm = norm;
  reg  [6:0]  eb;
  reg  [2:0]  ebc;
  reg  [4:0]  wbc;
  reg  [5:0]  awi;
  wire eph = (ph == PH_ERUN);

  // block fetch: (lattice0 high,) lattice0 low, (err1 high,) err1 low of word ridx; high words only for
  // set 2048 (range check). rnxt is reduced in the cycle after its arrival; anxt_v: block complete.
  wire        e_need = eph & ~rnxt_v & ~r_pend & ~anxt_v & ~r_done;
  wire [5:0]  e_slot = (fk == K_LH) ? sl_b : (fk == K_LL) ? sl_a : (fk == K_EH) ? sl_d : sl_c;
  wire        e_red  = eph & rnxt_v;
  wire        e_mv   = eph & anxt_v & ~rcur_v;
  reg  [255:0] e_cmp;                // rnxt as block fields: [16:0] lattice0, [31:17] err1
  integer ci;
  reg         c_z15, c_o15, c_z13, c_o13;
  always @* begin
    c_z15 = 1'b0; c_o15 = 1'b0; c_z13 = 1'b0; c_o13 = 1'b0;
    for (ci = 0; ci < 8; ci = ci + 1) begin
      c_z15 = ~|rnxt[32*ci + 15 +: 17]; c_o15 = &rnxt[32*ci + 15 +: 17];
      c_z13 = ~|rnxt[32*ci + 13 +: 19]; c_o13 = &rnxt[32*ci + 13 +: 19];
      e_cmp[32*ci +: 16] = rnxt[32*ci +: 16];
      e_cmp[32*ci + 16]  = (c_z15 & hf[2*ci]) | (c_o15 & hf[2*ci + 1]);          // lattice0 fits 16 bits
      e_cmp[32*ci + 17 +: 14] = rnxt[32*ci +: 14];
      e_cmp[32*ci + 31]  = is2 ? ((c_z13 & hf[2*ci]) | (c_o13 & hf[2*ci + 1])) : (c_z13 | c_o13);   // err1 fits 14 bits
    end
  end
  wire        es_take;
  wire        p2_ld = p1_v & (~p2_v | es_take);
  wire        p1_ld = eph & rcur_v & (~p1_v | p2_ld);
  wire [31:0] c_w  = rcur[{ek, 5'd0} +: 32];
  wire [15:0] c_s1 = 16'd0 - c_w[15:0];

  wire        p_sign = p1_s1[15];
  wire [15:0] p_abs  = p_sign ? (16'd0 - p1_s1) : p1_s1;                   // 32768 for s1 = -32768
  wire [8:0]  p_high = is0 ? {1'b0, p_abs[12:5]} : p_abs[12:4];
  wire [5:0]  p_grp  = is0 ? {p_abs[0], p_abs[1], p_abs[2], p_abs[3], p_abs[4], p_sign}
                           : {1'b0, p_abs[0], p_abs[1], p_abs[2], p_abs[3], p_sign};
  wire [13:0] p_eabs = p1_e[13] ? (14'd0 - p1_e) : p1_e;                   // 8192 for -8192
  wire [13:0] t_freq;
  wire [15:0] t_start;
  wire [3:0]  t_sh;
  wire [21:0] t_m;
  wire        t_bad;
  yy_cunit_etab u_etab (.set(set_r), .high(p_high), .freq(t_freq), .start(t_start), .sh(t_sh), .mu(t_m), .bad(t_bad));
  // magnitudes of 2^13 or more exceed every bound: sticky reject, squares on 13 bits
  wire        p_bad = (|p_abs[15:13]) | ~p1_fe | p_eabs[13] | t_bad | (is2 & (~p1_fl | (p_eabs > 14'd3840)));
  wire [25:0] p_sqa = p_abs[12:0] * p_abs[12:0];
  wire [25:0] p_sqe = p_eabs[12:0] * p_eabs[12:0];

  // ------------------------------------------------------------------ SIGEO: rANS encoder
  wire [15:0] e_t1 = is0 ? {4'd0, es_s[30:19]} : es_s[30:15];
  wire [7:0]  e_t2 = is0 ? {4'd0, es_s[30:27]} : es_s[30:23];
  wire        e_ge1 = (e_t1 >= {2'd0, p2_freq});
  wire        e_ge2 = ({6'd0, e_t2} >= p2_freq);
  wire        es_r  = eph & (es == ES_R) & p2_v;
  wire        e_bud = (e_ge1 & (ptr <= 12'd4)) | (e_ge2 & (ptr <= 12'd5));
  // byte push into the rans buffer (downwards): renormalisation, final state, padding of the last word
  reg  [1:0]  pb_n;
  reg  [7:0]  pb_1, pb_2;
  reg         pb_act;
  always @* begin
    pb_n = 2'd0; pb_1 = es_s[7:0]; pb_2 = es_s[15:8]; pb_act = 1'b0;
    case (ph)
      PH_ERUN:  begin pb_n = e_ge2 ? 2'd2 : e_ge1 ? 2'd1 : 2'd0; pb_act = es_r & ~p2_bad & ~e_bud; end
      PH_EFIN1: begin pb_n = 2'd2; pb_1 = {1'b0, es_s[30:24]}; pb_2 = es_s[23:16]; pb_act = 1'b1; end
      PH_EFIN2: begin pb_n = 2'd2; pb_1 = es_s[15:8]; pb_2 = es_s[7:0]; pb_act = 1'b1; end
      PH_EPAD:  begin pb_n = 2'd1; pb_1 = 8'd0; pb_act = (ptr[4:0] != 5'd0); end
      default: ;
    endcase
  end
  wire        pb_c1   = (pb_n != 2'd0) & (ptr[4:0] == 5'd1);
  wire        pb_c2   = (pb_n == 2'd2) & (ptr[4:0] == 5'd2);
  wire        pb_need = pb_c1 | pb_c2;
  wire        pb_go   = pb_act & (~pb_need | ~ax_req);
  wire        pb_wr   = pb_go & pb_need;
  wire [255:0] rw_1   = {acur[247:0], pb_1};
  wire [255:0] rw_2   = {acur[239:0], pb_1, pb_2};
  wire [255:0] pb_wd  = pb_c1 ? rw_1 : rw_2;
  assign es_take = (ph == PH_ERUN) & pb_go;
  wire [30:0] e_xr  = e_ge2 ? {16'd0, es_s[30:16]} : e_ge1 ? {8'd0, es_s[30:8]} : es_s;
  wire [31:0] e_xt  = {e_xr, 1'b0} >> p2_sh;
  // quotient estimate (own cycle): exact or one less; the remainder below 2 * freq corrects it.
  // state = {quotient, remainder + start}
  wire [42:0] e_prod = ext * c_m;
  wire [18:0] e_qn   = is0 ? e_prod[40:22] : {4'd0, e_prod[32:18]};
  wire [15:0] e_p16  = eq[15:0] * {2'd0, c_f};
  wire [15:0] e_rr   = ex - e_p16;
  wire        e_c    = (e_rr >= {2'd0, c_f});
  wire [15:0] e_lo   = e_rr + (e_c ? c_sf : c_start);
  wire [18:0] e_qh   = eq + {18'd0, e_c};
  wire [30:0] e_sn   = is0 ? {e_qh, e_lo[11:0]} : {e_qh[14:0], e_lo};
  // raw sign/low bits, six or five per coefficient from the highest position down: bytes (bit k of the
  // stream is bit 7 - (k & 7) of byte k >> 3) shifted into {cd, hacc}, one pool word per 32 bytes
  wire [3:0]  a_tc   = {1'b0, ebc} + {1'b0, c_nb};
  wire [12:0] a_full = is0 ? {eb, c_grp[5:0]} : {1'b0, eb, c_grp[4:0]};
  wire        a_bv8  = a_tc[3];
  reg  [7:0]  a_v8;
  always @* begin
    case (a_tc[2:0])
      3'd0: a_v8 = a_full[7:0];
      3'd1: a_v8 = a_full[8:1];
      3'd2: a_v8 = a_full[9:2];
      3'd3: a_v8 = a_full[10:3];
      3'd4: a_v8 = a_full[11:4];
      default: a_v8 = a_full[12:5];
    endcase
  end
  wire [7:0]  a_byte = {a_v8[0], a_v8[1], a_v8[2], a_v8[3], a_v8[4], a_v8[5], a_v8[6], a_v8[7]};
  wire [255:0] a_wn  = {cd[119:0], hacc, a_byte};
  wire        a_need = a_bv8 & (wbc == 5'd31);
  wire        es_m = eph & (es == ES_M);
  wire        m_go = es_m & (~a_need | ~ax_req);
  wire        m_wr = m_go & a_need;
  wire        e_nbad = (norm > {13'd0, c_bound});
  wire        e_rdok = eph & ~ax_req & ~pb_wr & ~m_wr;

  // ------------------------------------------------------------------ SIGEO: output object
  reg  [2:0]  osk;
  reg         oh;
  reg  [4:0]  c_lo, c_hi;
  reg  [3:0]  oc;
  reg  [7:0]  owidx;
  reg  [11:0] opos;
  wire o_rdph = (ph == PH_ORANS) | (ph == PH_OAUX);
  wire o_rd   = o_rdph & ~rnxt_v & ~r_pend & ~ax_req;
  wire [7:0] o_last = (ph == PH_ORANS) ? {1'b0, c_lastrw} : {2'd0, c_lastaw};
  wire [12:0] o_hb = {1'b0, ridx[6:0], oh, 4'd0};
  wire [12:0] o_d1 = {1'b0, roff} - o_hb;
  wire [12:0] o_d2 = {1'b0, c_maxr} - o_hb;
  wire [4:0]  o_lo = (o_d1[12] | (o_d1 == 13'd0)) ? 5'd0 : (|o_d1[11:4]) ? 5'd16 : {1'b0, o_d1[3:0]};
  wire [4:0]  o_hi = (o_d2[12] | (o_d2 == 13'd0)) ? 5'd0 : (|o_d2[11:4]) ? 5'd16 : {1'b0, o_d2[3:0]};
  wire [11:0] o_remn = c_snb - opos;
  reg         ch_mk;
  reg  [4:0]  ch_lo, ch_hi;
  reg  [127:0] ch_d;
  always @* begin
    ch_mk = 1'b0; ch_lo = 5'd0; ch_hi = 5'd16; ch_d = 128'd0;
    case (ph)
      PH_OSALT: begin
        ch_mk = 1'b1; ch_hi = (osk == c_sw) ? c_sl : 5'd16;
        case (osk)
          3'd0: ch_d = salt[127:0];
          3'd1: ch_d = salt[255:128];
          3'd2: ch_d = salt[383:256];
          3'd3: ch_d = salt[511:384];
          default: ch_d = {64'd0, salt[575:512]};
        endcase
      end
      PH_ORANS: begin ch_mk = rnxt_v; ch_lo = o_lo; ch_hi = o_hi; ch_d = oh ? rnxt[255:128] : rnxt[127:0]; end
      PH_OAUX:  begin ch_mk = rnxt_v; ch_d = oh ? rnxt[255:128] : rnxt[127:0]; end
      PH_OMARK: begin ch_mk = 1'b1; ch_hi = 5'd1; ch_d = 128'h80; end
      PH_OZERO: begin ch_mk = (o_remn != 12'd0); ch_hi = (|o_remn[11:4]) ? 5'd16 : {1'b0, o_remn[3:0]}; end
      default: ;
    endcase
  end
  // packer: the chunk's lanes c_lo .. c_hi-1 continue the stream at lane oc of the current output word
  wire o_ph = (ph >= PH_OSALT) & (ph <= PH_OFLUSH);
  wire o_pk = o_ph & cd_v;
  wire [4:0]  k_len = c_hi - c_lo;
  wire [3:0]  k_r   = oc - c_lo[3:0];
  wire [4:0]  k_sh  = 5'd16 - {1'b0, k_r};
  wire [255:0] k_rr = {cd, cd} >> {k_sh, 3'b000};
  wire [127:0] k_rot = k_rr[127:0];
  wire [4:0]  k_tot = {1'b0, oc} + k_len;
  reg  [127:0] k_out, k_acc;
  integer ki;
  always @* begin
    for (ki = 0; ki < 16; ki = ki + 1) begin
      k_out[8*ki +: 8] = (ki >= oc) ? k_rot[8*ki +: 8] : hacc[8*ki +: 8];
      k_acc[8*ki +: 8] = ((ki < oc) == k_tot[4]) ? k_rot[8*ki +: 8] : hacc[8*ki +: 8];
    end
  end
  reg  [127:0] f_out;
  reg  [15:0]  f_strb;
  integer fi;
  always @* begin
    for (fi = 0; fi < 16; fi = fi + 1) begin
      f_strb[fi] = (fi < oc);
      f_out[8*fi +: 8] = (fi < oc) ? hacc[8*fi +: 8] : 8'd0;
    end
  end

  // ------------------------------------------------------------------ auxiliary request
  // {bank, address} of every access
  wire [13:0] ad_1 = saddr(sl_a, ow);
  wire [13:0] ad_4 = baddr(pr, br + {1'b0, ptr[11:5]});
  wire [13:0] ad_5 = baddr(pa, ba + {2'd0, awi});
  wire [13:0] ad_6 = saddr(e_slot, ridx);
  wire [13:0] ad_7 = baddr(pr, br + ridx);
  wire [13:0] ad_8 = baddr(pa, ba + ridx);
  reg         l_v, l_we, l_rdr, l_rda;
  reg  [13:0] l_ba;
  reg  [1:0]  l_src;
  always @* begin
    l_v = 1'b0; l_we = 1'b0; l_rdr = 1'b0; l_rda = 1'b0; l_ba = 14'd0; l_src = LS_AUX;
    case (ph)
      PH_DRUN: begin
        l_src = LS_DEC;
        if (d_wdir | d_wdef) begin l_v = 1'b1; l_we = 1'b1; l_ba = ad_1; end
        if (f_go) begin l_rdr = d_pickr; l_rda = ~d_pickr; end
      end
      PH_ERUN, PH_EFIN1, PH_EFIN2, PH_EPAD: begin
        if (pb_wr) begin l_v = 1'b1; l_we = 1'b1; l_src = LS_RANS; l_ba = ad_4; end
        else if (m_wr) begin l_v = 1'b1; l_we = 1'b1; l_src = LS_AUX; l_ba = ad_5; end
        else if (e_rdok & e_need) begin l_v = 1'b1; l_rdr = 1'b1; l_ba = ad_6; end
      end
      PH_ORANS: if (o_rd) begin l_v = 1'b1; l_rdr = 1'b1; l_ba = ad_7; end
      PH_OAUX:  if (o_rd) begin l_v = 1'b1; l_rdr = 1'b1; l_ba = ad_8; end
      default: ;
    endcase
  end
  wire [255:0] l_wd = (l_src == LS_DEC) ? d_wd : (l_src == LS_RANS) ? pb_wd : a_wn;

  // ------------------------------------------------------------------ control registers
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      busy <= 1'b0; ph <= PH_IDLE; op_r <= 2'd0; set_r <= 2'd0; ok <= 1'b0; vbad <= 1'b0;
      pa <= 5'd0; pr <= 5'd0; ba <= 8'd0; br <= 8'd0; sl_a <= 6'd0; sl_b <= 6'd0; sl_c <= 6'd0; sl_d <= 6'd0;
      ax_req <= 1'b0; ax_we <= 1'b0; ax_bank <= 6'd0; ax_adr <= 8'd0; ax_rv <= 1'b0;
      out_wr_en <= 1'b0; out_wr_addr <= 30'd0; out_wr_strb <= 16'd0;
      rcur_v <= 1'b0; rnxt_v <= 1'b0; acur_v <= 1'b0; anxt_v <= 1'b0; r_pend <= 1'b0; a_pend <= 1'b0;
      r_done <= 1'b0; fk <= 2'd0; rk <= 2'd0; ridx <= 8'd0; aidx <= 8'd0; rp <= 6'd0; ap <= 6'd0; cd_v <= 1'b0;
      l_widx <= 8'd0; l_fidx <= 8'd0; cd_idx <= 8'd0; l_fl <= 1'b0; m_found <= 1'b0; m_is80 <= 1'b0; m_pos <= 12'd0;
      l_dn <= 1'b0; l_exh <= 1'b0; w_nz <= 1'b0; w_80 <= 1'b0; w_top <= 4'd0;
      f_act <= 1'b0; f_ph <= 1'b0; f_tag <= 1'b0; f_d1 <= 1'b0; f_d1ph <= 1'b0; f_idx <= 8'd0;
      st <= 31'd0; rem <= 12'd0; scnt <= 12'd0; arem <= 11'd0; bc <= 5'd0; v_q <= 1'b0; ccnt <= 3'd0;
      col_full <= 1'b0; qbad <= 1'b0; ow <= 8'd0;
      ek <= 3'd0; p1_v <= 1'b0; p2_v <= 1'b0; es <= ES_R; es_s <= 31'd0; ecnt <= 12'd0; ptr <= 12'd0; roff <= 12'd0;
      norm <= 39'd0; ebc <= 3'd0; wbc <= 5'd0; awi <= 6'd0;
      osk <= 3'd0; oh <= 1'b0; c_lo <= 5'd0; c_hi <= 5'd0; oc <= 4'd0; owidx <= 8'd0; opos <= 12'd0;
    end else begin
      out_wr_en <= 1'b0;
      ax_rv <= ax_req & ax_gnt & ~ax_we;
      if (l_v) begin
        ax_req <= 1'b1; ax_we <= l_we; ax_bank <= l_ba[13:8]; ax_adr <= l_ba[7:0];
      end else if (ax_gnt) ax_req <= 1'b0;
      if (ax_rv) begin rnxt_v <= 1'b1; r_pend <= 1'b0; end
      f_d1 <= f_fire; f_d1ph <= f_ph;
      if (f_fire) begin
        if (f_ph) f_act <= 1'b0;
        else f_ph <= 1'b1;
      end
      if (f_go) begin f_act <= 1'b1; f_ph <= 1'b0; f_tag <= l_rda; f_idx <= l_rda ? aidx : ridx; end
      if (f_dv) begin
        if (f_tag) begin anxt_v <= 1'b1; a_pend <= 1'b0; end
        else begin rnxt_v <= 1'b1; r_pend <= 1'b0; end
      end
      if (l_rdr) r_pend <= 1'b1;
      if (l_rda) a_pend <= 1'b1;

      case (ph)
        PH_INIT: begin
          case (op_r)
            OPR_DEC: begin
              if (di_bad) begin vbad <= 1'b1; ph <= PH_FIN; end
              else begin
                ph <= PH_DRUN; st <= st0[30:0]; rem <= m_pos - c_thr; scnt <= c_d;
                ridx <= is0 ? 8'd0 : is1 ? 8'd1 : 8'd2; rp <= is0 ? 6'd30 : is1 ? 6'd14 : 6'd12;
                aidx <= {1'b0, di_astart[11:5]}; ap <= {1'b0, di_astart[4:0]}; arem <= c_auxb; bc <= 5'd0;
                v_q <= 1'b0; ccnt <= 3'd0; col_full <= 1'b0; qbad <= 1'b0; ow <= 8'd0; norm <= 39'd0;
              end
            end
            default: begin
              ph <= PH_ERUN; ridx <= c_lastcw; fk <= is2 ? K_LH : K_LL; r_done <= 1'b0;
              ek <= 3'd7; p1_v <= 1'b0; p2_v <= 1'b0; es <= ES_R; es_s <= 31'h00800000; ecnt <= c_d; ptr <= c_maxr;
              norm <= 39'd0; ebc <= 3'd0; wbc <= 5'd0; awi <= c_lastaw; osk <= 3'd0; oh <= 1'b0; oc <= 4'd0; owidx <= 8'd0; opos <= 12'd0;
            end
          endcase
        end

        PH_LOAD: begin
          l_fl <= l_fire;
          if (l_fire) begin
            l_fidx <= l_widx;
            if (~l_dn) begin
              if (l_widx == {5'd0, c_sw}) begin l_dn <= 1'b1; l_widx <= c_nin - 8'd1; end
              else l_widx <= l_widx + 8'd1;
            end else begin
              l_widx <= l_widx - 8'd1;
              if (l_widx == {5'd0, c_sw} + 8'd1) l_exh <= 1'b1;
            end
          end
          cd_v <= l_fl;
          if (l_fl) cd_idx <= l_fidx;
          if (cd_take) begin
            if (cd_at) begin w_nz <= |cd_nz; w_top <= cd_top; w_80 <= cd_top80; end
            else if (~cd_bef & (|cd_nz) & ~m_found) begin m_found <= 1'b1; m_pos <= {cd_idx, cd_top}; m_is80 <= cd_top80; end
          end
          if (l_dn & ~l_more & ~l_fl & ~cd_v) begin
            if (~m_found & w_nz) begin m_found <= 1'b1; m_pos <= {5'd0, c_sw, w_top}; m_is80 <= w_80; end
            ph <= PH_INIT;
          end
        end

        PH_DRUN: begin
          if (r_mv) begin rcur_v <= 1'b1; rnxt_v <= 1'b0; end
          if (a_mv) begin acur_v <= 1'b1; anxt_v <= 1'b0; end
          if (adv) begin st <= d_stn; rem <= d_remn; scnt <= scnt - 12'd1; end
          if (r_mv) rp <= adv ? {1'b0, d_rpn[4:0]} : {1'b0, rp[4:0]};
          else if (adv) rp <= d_rpn;
          if (a_mv) ap <= a_ref ? ({1'b0, ap[4:0]} + 6'd1) : {1'b0, ap[4:0]};
          else if (a_ref) ap <= ap + 6'd1;
          if (a_ref) arem <= arem - 11'd1;
          bc <= bcn;
          v_q <= adv;
          if (l_rdr) ridx <= ridx + 8'd1;
          if (l_rda) aidx <= aidx + 8'd1;
          if (v_q) begin
            norm <= norm + {13'd0, q_sq};
            if (q_big) qbad <= 1'b1;
            if (ccnt != 3'd7) ccnt <= ccnt + 3'd1;
            else if (ax_req) col_full <= 1'b1;
          end
          if (d_wdir | d_wdef) begin
            col_full <= 1'b0; ccnt <= 3'd0; ow <= ow + 8'd1;
            if (ow == c_lastcw) ph <= PH_DEND;
          end
          if (d_fail) begin vbad <= 1'b1; ph <= PH_FIN; end
        end
        PH_DEND: begin
          if ((st != 31'h00800000) | (rem != 12'd0) | qbad) vbad <= 1'b1;
          ph <= PH_FIN;
        end

        PH_ERUN: begin
          if (l_rdr) begin
            rk <= fk;
            case (fk)
              K_LH: fk <= K_LL;
              K_LL: fk <= is2 ? K_EH : K_EL;
              K_EH: fk <= K_EL;
              default: begin
                fk <= is2 ? K_LH : K_LL; ridx <= ridx - 8'd1;
                if (ridx == 8'd0) r_done <= 1'b1;
              end
            endcase
          end
          if (e_red) begin rnxt_v <= 1'b0; if (rk == K_EL) anxt_v <= 1'b1; end
          if (e_mv) begin rcur_v <= 1'b1; anxt_v <= 1'b0; end
          if (p1_ld) begin
            p1_v <= 1'b1; ek <= ek - 3'd1;
            if (ek == 3'd0) rcur_v <= 1'b0;
          end else if (p2_ld) p1_v <= 1'b0;
          if (p2_ld) p2_v <= 1'b1; else if (es_take) p2_v <= 1'b0;
          case (es)
            ES_R: if (es_take) begin es <= ES_M; ptr <= ptr - {10'd0, pb_n}; norm <= norm + {12'd0, p2_sq}; end
            ES_M: if (m_go) begin
              es <= ES_U; ebc <= a_tc[2:0];
              if (a_bv8) wbc <= wbc + 5'd1;
              if (a_need) awi <= awi - 6'd1;
            end
            default: begin
              es_s <= e_sn; ecnt <= ecnt - 12'd1; es <= ES_R;
              if (ecnt == 12'd1) ph <= PH_EFIN1;
            end
          endcase
          if ((es_r & (p2_bad | e_bud)) | e_nbad) ph <= PH_FIN;
        end
        PH_EFIN1: begin
          if (pb_go) begin ptr <= ptr - 12'd2; ph <= PH_EFIN2; end
          if (e_nbad) ph <= PH_FIN;
        end
        PH_EFIN2: begin
          if (pb_go) begin ptr <= ptr - 12'd2; roff <= ptr - 12'd2; ph <= PH_EPAD; end
          if (e_nbad) ph <= PH_FIN;
        end
        PH_EPAD: begin
          if (e_nbad) ph <= PH_FIN;
          else if (ptr[4:0] == 5'd0) begin ok <= 1'b1; ph <= PH_OSALT; end
          else if (pb_go) ptr <= ptr - 12'd1;
        end

        PH_OSALT: begin
          if (osk == c_sw) begin ph <= PH_ORANS; ridx <= {1'b0, roff[11:5]}; oh <= 1'b0; end
          else osk <= osk + 3'd1;
        end
        PH_ORANS, PH_OAUX: begin
          if (rnxt_v) begin
            oh <= ~oh;
            if (oh) begin
              rnxt_v <= 1'b0;
              if (ridx == o_last) begin ridx <= 8'd0; ph <= (ph == PH_ORANS) ? PH_OAUX : PH_OMARK; end
              else ridx <= ridx + 8'd1;
            end
          end
        end
        PH_OMARK: ph <= PH_OZERO;
        PH_OZERO: if (o_remn == 12'd0) ph <= PH_OFLUSH;
        PH_OFLUSH: begin
          if (~cd_v) begin
            if (oc != 4'd0) begin
              out_wr_en <= 1'b1; out_wr_addr <= {2'd3, 20'd0, owidx}; out_wr_strb <= f_strb;
            end
            ph <= PH_FIN;
          end
        end
        PH_FIN: if (~ax_req & ~ax_rv & ~f_busy) begin busy <= 1'b0; ph <= PH_IDLE; end
        default: ;
      endcase

      // output chunk stage and packer
      if (o_ph) begin
        cd_v <= ch_mk;
        if (ch_mk) begin c_lo <= ch_lo; c_hi <= ch_hi; opos <= opos + {7'd0, ch_hi - ch_lo}; end
        if (cd_v) begin
          oc <= k_tot[3:0];
          if (k_tot[4]) begin
            out_wr_en <= 1'b1; out_wr_addr <= {2'd3, 20'd0, owidx}; out_wr_strb <= 16'hFFFF; owidx <= owidx + 8'd1;
          end
        end
      end

      if (start && (opc == OP_SIGDX || opc == OP_SIGEO)) begin
        busy <= 1'b1; ph <= (opc == OP_SIGDX) ? PH_LOAD : PH_INIT; set_r <= set;
        f_act <= 1'b0; f_d1 <= 1'b0;
        rcur_v <= 1'b0; rnxt_v <= 1'b0; acur_v <= 1'b0; anxt_v <= 1'b0; r_pend <= 1'b0; a_pend <= 1'b0;
        cd_v <= 1'b0; l_fl <= 1'b0;
        if (opc == OP_SIGDX) begin
          op_r <= OPR_DEC; sl_a <= `FLD(SIGDX, S1); vbad <= 1'b0;
          l_widx <= 8'd0; l_dn <= 1'b0; l_exh <= 1'b0; m_found <= 1'b0; w_nz <= 1'b0;
        end else begin
          op_r <= OPR_ENC; ok <= 1'b0;
          sl_a <= `FLD(SIGEO, L0LO); sl_b <= `FLD(SIGEO, L0HI); sl_c <= `FLD(SIGEO, E1LO); sl_d <= `FLD(SIGEO, E1HI);
          pa <= `FLD(SIGEO, APAIR); ba <= `FLD(SIGEO, ABASE); pr <= `FLD(SIGEO, RPAIR); br <= `FLD(SIGEO, RBASE);
        end
      end
    end
  end

  // ------------------------------------------------------------------ datapath registers
  integer dk;
  always @(posedge clk) begin
    if (l_v & l_we) ax_wd <= l_wd;
    if (ax_rv) rnxt <= ax_rd;
    if (f_d1 & ~f_d1ph) f_lo <= in_data;
    if (f_dv) begin
      if (f_tag) anxt <= {in_data, f_lo}; else rnxt <= {in_data, f_lo};
    end
    case (ph)
      PH_INIT: begin bacc <= 24'd0; acur <= 256'd0; end
      PH_LOAD: begin
        if (l_fl) cd <= in_data;
        if (cd_take & (cd_bef | cd_at)) begin
          if (cd_at) st0 <= cd_st;
          case (cd_idx)
            8'd0: vsalt[127:0] <= cds;
            8'd1: vsalt[255:128] <= cds;
            8'd2: vsalt[383:256] <= cds;
            8'd3: vsalt[511:384] <= cds;
            8'd4: vsalt[575:512] <= cds[63:0];
            default: ;
          endcase
        end
      end
      PH_DRUN: begin
        if (r_mv) rcur <= rnxt;
        if (a_mv) acur <= anxt;
        bacc <= baccn;
        if (adv) begin sym_q <= d_sym; grp_q <= bacc[23:18]; end
        if (v_q) col <= coln;
      end
      PH_ERUN: begin
        if (e_red) begin
          case (rk)
            K_LL: for (dk = 0; dk < 8; dk = dk + 1) anxt[32*dk +: 17] <= e_cmp[32*dk +: 17];
            K_EL: for (dk = 0; dk < 8; dk = dk + 1) anxt[32*dk + 17 +: 15] <= e_cmp[32*dk + 17 +: 15];
            default: hf <= hflags(rnxt);
          endcase
        end
        if (e_mv) rcur <= anxt;
        if (p1_ld) begin p1_s1 <= c_s1; p1_fl <= c_w[16]; p1_e <= c_w[30:17]; p1_fe <= c_w[31]; end
        if (p2_ld) begin
          p2_freq <= t_freq; p2_start <= t_start; p2_sh <= t_sh; p2_m <= t_m; p2_grp <= p_grp; p2_bad <= p_bad;
          p2_sq <= {1'b0, p_sqa} + {1'b0, p_sqe};
        end
        if (es_take) begin
          ex <= e_xr[15:0]; ext <= e_xt[20:0]; c_f <= p2_freq; c_start <= p2_start; c_sf <= p2_start - {2'd0, p2_freq};
          c_m <= p2_m; c_grp <= p2_grp;
        end
        if (m_go) begin
          eq <= e_qn; eb <= a_full[6:0];
          if (a_bv8) begin cd <= a_wn[255:128]; hacc <= a_wn[127:0]; end
        end
      end
      default: ;
    endcase
    if (pb_go) begin
      if (pb_n == 2'd1) acur <= rw_1;
      else if (pb_n == 2'd2) acur <= rw_2;
    end
    if (o_ph) begin
      if (ch_mk) cd <= ch_d;
      if (cd_v) begin
        hacc <= k_acc;
        if (k_tot[4]) out_wr_data <= k_out;
      end
      if ((ph == PH_OFLUSH) & ~cd_v) out_wr_data <= f_out;
    end
  end
`undef FLD
endmodule
