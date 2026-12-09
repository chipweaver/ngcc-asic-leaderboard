// top_pkg: constants, object layouts and the PE microcode format of the shuttle_top glue.
package top_pkg;
  import shuttle_pkg::*;

  // ------------------------------------------------------------------ operations
  localparam logic [1:0] OPC_KEYGEN = 2'd0;
  localparam logic [1:0] OPC_SIGN   = 2'd1;
  localparam logic [1:0] OPC_VERIFY = 2'd2;

  // ------------------------------------------------------------------ objmem0 scratch (words)
  localparam logic [9:0] SCR_RND = 10'd896;   // rnd (Sign) / xi (KeyGen), <= 8 words
  localparam logic [9:0] SCR_MU  = 10'd904;   // mu, <= 16 words
  localparam logic [9:0] SCR_TR  = 10'd920;   // tr (Verify), <= 16 words
  localparam logic [9:0] SCR_T   = 10'd936;   // ExpandSeeds output (KeyGen), <= 40 words

  // ------------------------------------------------------------------ per-level helpers
  function automatic int f_rows(lvl_t l);   return f_n(l) / 16; endfunction
  function automatic int f_rsh(lvl_t l);    return (l == 2'd0) ? 4 : (l == 2'd1) ? 5 : 6; endfunction  // log2 rows
  function automatic int f_lgab(lvl_t l);   return (l == 2'd2) ? 2 : 1; endfunction
  function automatic int f_bmax(lvl_t l);   return (f_q(l) + f_alphab(l) - 1) / f_alphab(l) - 1; endfunction
  // byte offsets inside sk / pk
  function automatic int f_off_b(lvl_t l, int i); return f_seedbytes(l) + i * f_polypk_bytes(l); endfunction
  function automatic int f_off_k(lvl_t l);  return f_seedbytes(l) + f_em(l) * f_polypk_bytes(l); endfunction
  function automatic int f_off_tr(lvl_t l); return f_off_k(l) + f_csb(l); endfunction
  function automatic int f_off_s(lvl_t l);  return f_off_tr(l) + f_csb(l); endfunction
  // sk field poly p (0..ELL-1 = s, ELL.. = e')
  function automatic int f_off_se(lvl_t l, int p); return f_off_s(l) + p * f_polys_bytes(l); endfunction
  // signature
  function automatic int f_off_low(lvl_t l); return f_csb(l) + 2 + f_rans_res(l); endfunction
  function automatic int f_zs_lo_bytes(lvl_t l); return f_n(l) * f_rans_bs(l) / 8; endfunction

  // ------------------------------------------------------------------ PE microcode
  // op: PE opcodes 1..9 (pe_pkg OP_*) and pseudo ops
  localparam logic [3:0] UO_END   = 4'd0;
  localparam logic [3:0] UO_TREAD = 4'd10;   // irs_glue issues the 2*TAU READs of T1/T2
  localparam logic [3:0] UO_SIG   = 4'd11;   // pulse signal code `sig`
  localparam logic [3:0] UO_JMP   = 4'd12;   // pc <- jt
  localparam logic [3:0] UO_WAIT  = 4'd13;   // wait only

  // wait events (argument warg)
  localparam logic [2:0] EV_NONE  = 3'd0;
  localparam logic [2:0] EV_AST   = 3'd1;    // astore slot warg complete (uni rows)
  localparam logic [2:0] EV_YS    = 3'd2;    // ystore slot warg complete (sampler / rans_dec)
  localparam logic [2:0] EV_CRDY  = 3'd3;    // challenge positions loaded
  localparam logic [2:0] EV_FDONE = 3'd4;    // recurrence done (f' known)
  localparam logic [2:0] EV_GDONE = 3'd5;    // G stream finished (ystore G temps free)
  localparam logic [2:0] EV_BH    = 3'd6;    // b^ stored in astore slot warg (thread B, Verify)
  localparam logic [2:0] EV_TDONE = 3'd7;    // thread B finished (T1/T2 ready)

  // prime selectors
  localparam logic [1:0] PS_Q  = 2'd0;
  localparam logic [1:0] PS_P1 = 2'd1;       // 59393 (pe code 2)
  localparam logic [1:0] PS_P2 = 2'd2;       // 61441 (pe code 1)

  // LOAD sources
  localparam logic [2:0] SRC_NONE = 3'd0;
  localparam logic [2:0] SRC_STIL = 3'd1;    // s~_i from sk (objmem0), i = sarg (1..KVEC-1)
  localparam logic [2:0] SRC_B    = 3'd2;    // b_i << lg(alpha_b) (validation only)
  localparam logic [2:0] SRC_BMA  = 3'd3;    // b_i - a_gen_i
  localparam logic [2:0] SRC_YRAW = 3'd4;    // ystore slot sarg, raw signed
  localparam logic [2:0] SRC_YCMP = 3'd5;    // compress(ystore slot sarg)
  localparam logic [2:0] SRC_CPR  = 3'd6;    // c' (signed challenge)

  // STORE sinks
  localparam logic [2:0] SNK_NONE = 3'd0;
  localparam logic [2:0] SNK_BHAT = 3'd1;    // -> astore slot sarg
  localparam logic [2:0] SNK_RAW  = 3'd2;    // -> ystore slot sarg
  localparam logic [2:0] SNK_ZT   = 3'd3;    // ystore slot sarg: y + lift(r)
  localparam logic [2:0] SNK_KGB  = 3'd4;    // KeyGen b0 / roundB, i = sarg

  // signals
  localparam logic [2:0] SG_VALDONE = 3'd1;  // all validating LOADs issued and finished
  localparam logic [2:0] SG_GSTREAM = 3'd2;  // G1/G2 stored in ystore slots KVEC, KVEC+1

  typedef struct packed {
    logic [3:0] op;
    logic [2:0] wt;
    logic [3:0] warg;
    logic [1:0] pa;
    logic [1:0] pb;
    logic [4:0] ba;
    logic [4:0] bb;
    logic [4:0] bd;
    logic       ast;      // PWMAC a from astore slot aslot
    logic [3:0] aslot;
    logic       acc;
    logic       neg;
    logic       rev;
    logic [2:0] src;
    logic [2:0] snk;
    logic [3:0] sarg;
    logic [2:0] sig;
    logic [9:0] jt;
  } uop_t;

  // entry kinds
  localparam logic [1:0] EK_MAIN = 2'd0;
  localparam logic [1:0] EK_RST  = 2'd1;     // Sign restart
  localparam logic [1:0] EK_VAL  = 2'd2;     // validation only

endpackage
