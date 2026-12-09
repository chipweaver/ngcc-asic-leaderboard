// shuttle_pkg: per-level constants of SHUTTLE-128/256/512 (params.h of the reference C).
// lvl encoding: 0 = SHUTTLE-128, 1 = SHUTTLE-256, 2 = SHUTTLE-512.
package shuttle_pkg;

  typedef logic [1:0] lvl_t;

  localparam int NMAX     = 1024;
  localparam int KVECMAX  = 7;
  localparam int EMMAX    = 3;
  localparam int ELL      = 3;
  localparam int Z1LEN    = 4;
  localparam int TAUMAX   = 115;

  // NTT primes used anywhere in the design
  localparam int P59393 = 59393;
  localparam int P61441 = 61441;
  localparam int P15361 = 15361;
  // D5 CRT primes
  localparam int CRT_P1 = 59393;
  localparam int CRT_P2 = 61441;

  function automatic int f_n(lvl_t l);      return (l == 2'd0) ? 256 : (l == 2'd1) ? 512 : 1024; endfunction
  function automatic int f_logn(lvl_t l);   return (l == 2'd0) ? 8 : (l == 2'd1) ? 9 : 10; endfunction
  function automatic int f_q(lvl_t l);      return (l == 2'd0) ? 15361 : (l == 2'd1) ? 61441 : 59393; endfunction
  function automatic int f_em(lvl_t l);     return (l == 2'd0) ? 3 : 2; endfunction
  function automatic int f_kvec(lvl_t l);   return (l == 2'd0) ? 7 : 6; endfunction
  function automatic int f_tau(lvl_t l);    return (l == 2'd0) ? 42 : (l == 2'd1) ? 58 : 115; endfunction
  function automatic int f_seedbytes(lvl_t l); return (l == 2'd0) ? 16 : (l == 2'd1) ? 32 : 64; endfunction
  function automatic int f_csb(lvl_t l);    return (l == 2'd0) ? 32 : (l == 2'd1) ? 64 : 128; endfunction
  function automatic int f_alpha1(lvl_t l); return (l == 2'd0) ? 90 : (l == 2'd1) ? 135 : 144; endfunction
  function automatic int f_alphas(lvl_t l); return (l == 2'd0) ? 10 : (l == 2'd1) ? 5 : 3; endfunction
  function automatic int f_alphae(lvl_t l); return (l == 2'd0) ? 5 : (l == 2'd1) ? 5 : 3; endfunction
  function automatic int f_alphah(lvl_t l); return (l == 2'd2) ? 2048 : 1024; endfunction
  function automatic int f_alphab(lvl_t l); return (l == 2'd2) ? 4 : 2; endfunction
  function automatic int f_bs_enc(lvl_t l); return (l == 2'd0) ? 9 : 10; endfunction
  function automatic int f_be_enc(lvl_t l); return (l == 2'd0) ? 10 : 12; endfunction
  localparam int DS_BITS = 5;
  localparam int DE_BITS = 5;
  function automatic int f_db(lvl_t l);     return (l == 2'd0) ? 13 : (l == 2'd1) ? 15 : 14; endfunction
  function automatic int f_dh(lvl_t l);     return (l == 2'd0) ? 5 : (l == 2'd1) ? 7 : 6; endfunction
  function automatic int f_hh(lvl_t l);     return (l == 2'd0) ? 30 : (l == 2'd1) ? 120 : 58; endfunction
  function automatic int f_dn(lvl_t l);     return (l == 2'd0) ? 8 : (l == 2'd1) ? 9 : 10; endfunction
  function automatic int f_bn(lvl_t l);     return (l == 2'd0) ? 1 : 2; endfunction
  function automatic int f_dq(lvl_t l);     return (l == 2'd0) ? 14 : 16; endfunction
  localparam int RANS_B0 = 2;
  function automatic int f_rans_bs(lvl_t l);  return (l == 2'd0) ? 6 : 7; endfunction
  function automatic int f_rans_res(lvl_t l); return (l == 2'd0) ? 509 : (l == 2'd1) ? 879 : 1927; endfunction
  function automatic int f_pkbytes(lvl_t l);  return (l == 2'd0) ? 1264 : (l == 2'd1) ? 1952 : 3648; endfunction
  function automatic int f_skbytes(lvl_t l);  return (l == 2'd0) ? 2288 : (l == 2'd1) ? 3680 : 7104; endfunction
  function automatic int f_sigbytes(lvl_t l); return (l == 2'd0) ? 1183 : (l == 2'd1) ? 2417 : 5001; endfunction
  function automatic int f_expand_seeds_bytes(lvl_t l); return (l == 2'd0) ? 80 : (l == 2'd1) ? 160 : 320; endfunction
  function automatic int f_gauss_block_y(lvl_t l);  return (l == 2'd0) ? 694 : (l == 2'd1) ? 704 : 728; endfunction
  localparam int GAUSS_BLOCK_S = 392;
  function automatic int f_sign_bytes(lvl_t l);     return (l == 2'd0) ? 14 : (l == 2'd1) ? 24 : 48; endfunction
  function automatic int f_uniform_draw(lvl_t l);   return (l == 2'd0) ? 768 : (l == 2'd1) ? 1024 : 2048; endfunction
  function automatic int f_samplec_draw(lvl_t l);   return (l == 2'd0) ? 128 : (l == 2'd1) ? 256 : 512; endfunction
  function automatic int f_noise_s_entries(lvl_t l); return (l == 2'd0) ? 9 : 10; endfunction
  function automatic int f_noise_e_entries(lvl_t l); return (l == 2'd0) ? 9 : (l == 2'd1) ? 11 : 10; endfunction
  localparam int RCDT_Z_ENTRIES = 36;
  localparam longint BK_LOW_SQ = 84100;
  function automatic longint f_bk_sq(lvl_t l); return (l == 2'd0) ? 87060 : (l == 2'd1) ? 87728 : 85708; endfunction
  function automatic longint f_bv_sq(lvl_t l); return (l == 2'd0) ? 54120740 : (l == 2'd1) ? 107859233 : 634782986; endfunction
  // packed sizes (bytes)
  function automatic int f_polypk_bytes(lvl_t l); return (l == 2'd0) ? 416 : (l == 2'd1) ? 960 : 1792; endfunction
  function automatic int f_polys_bytes(lvl_t l);  return (l == 2'd0) ? 160 : (l == 2'd1) ? 320 : 640; endfunction
  function automatic int f_polywh_bytes(lvl_t l); return (l == 2'd0) ? 160 : (l == 2'd1) ? 448 : 768; endfunction
  function automatic int f_polyw0_bytes(lvl_t l); return (l == 2'd0) ? 32 : (l == 2'd1) ? 64 : 128; endfunction
  function automatic int f_z0lo_bytes(lvl_t l);   return (l == 2'd0) ? 64 : (l == 2'd1) ? 128 : 256; endfunction
  function automatic int f_zslo_bytes(lvl_t l);   return (l == 2'd0) ? 576 : (l == 2'd1) ? 1344 : 2688; endfunction
  // rANS alphabets
  function automatic int f_rans_q0_lo(lvl_t l);   return (l == 2'd0) ? -26 : (l == 2'd1) ? -17 : -16; endfunction
  function automatic int f_rans_q0_n(lvl_t l);    return (l == 2'd0) ? 52 : (l == 2'd1) ? 35 : 33; endfunction
  function automatic int f_rans_qs_lo(lvl_t l);   return (l == 2'd2) ? -24 : -15; endfunction
  function automatic int f_rans_qs_n(lvl_t l);    return (l == 2'd2) ? 48 : 30; endfunction
  function automatic int f_rans_hint_n(lvl_t l);  return f_hh(l); endfunction

  // Domain-separation tags
  localparam logic [7:0] DS_EXPAND_SEEDS   = 8'h00;
  localparam logic [7:0] DS_EXPAND_SIGNING = 8'h01;
  localparam logic [7:0] DS_EXPAND_A       = 8'h02;
  localparam logic [7:0] DS_EXPAND_S       = 8'h03;
  localparam logic [7:0] DS_HASH_CH        = 8'h04;
  localparam logic [7:0] DS_HASH_PK        = 8'h05;
  localparam logic [7:0] DS_HASH_MSG       = 8'h06;
  localparam logic [7:0] DS_SAMPLE_C       = 8'h07;
  localparam logic [7:0] DS_SAMPLE_Y       = 8'h08;
  localparam logic [7:0] DS_IRS            = 8'h09;

  // Status codes
  localparam logic [2:0] ST_OK        = 3'd0;
  localparam logic [2:0] ST_INVALID   = 3'd1;  // reference -1
  localparam logic [2:0] ST_MALFORMED = 3'd2;  // reference -2 (and reserved op/level)
  localparam logic [2:0] ST_MLEN      = 3'd3;  // reference -4
  localparam logic [2:0] ST_CAP       = 3'd4;  // reference -3 / -5

endpackage
