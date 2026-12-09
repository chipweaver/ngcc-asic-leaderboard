// pe_pkg: private constants, tags and modular-arithmetic helpers of poly_engine.
// Prime codes equal the lvl code of the level's q: 0 = 15361, 1 = 61441, 2 = 59393.
package pe_pkg;

  typedef logic [1:0] pcode_t;

  // ---------------- command opcodes (cmd_op) ----------------
  localparam logic [3:0] OP_NTT       = 4'd1;
  localparam logic [3:0] OP_INTT      = 4'd2;
  localparam logic [3:0] OP_NTT2      = 4'd3;
  localparam logic [3:0] OP_INTT2     = 4'd4;
  localparam logic [3:0] OP_LOAD      = 4'd5;
  localparam logic [3:0] OP_STORE     = 4'd6;
  localparam logic [3:0] OP_STORE_REV = 4'd7;
  localparam logic [3:0] OP_PWMAC     = 4'd8;
  localparam logic [3:0] OP_READ      = 4'd9;

  // ---------------- front-stage op kinds ----------------
  localparam logic [2:0] FK_BF = 3'd1;   // butterfly pair (NTT / INTT)
  localparam logic [2:0] FK_PW = 3'd2;   // PWMAC read slot
  localparam logic [2:0] FK_ST = 3'd3;   // STORE row
  localparam logic [2:0] FK_RD = 3'd4;   // READ coefficient

  // PWMAC slot types
  localparam logic [1:0] SL_NONE = 2'd0;
  localparam logic [1:0] SL_X    = 2'd1;
  localparam logic [1:0] SL_Y    = 2'd2;
  localparam logic [1:0] SL_D    = 2'd3;

  // ---------------- lane modes ----------------
  localparam logic [1:0] M_CT = 2'd0;    // forward CT butterfly
  localparam logic [1:0] M_GS = 2'd1;    // inverse GS butterfly
  localparam logic [1:0] M_PW = 2'd2;    // pointwise Montgomery product (+ accumulate)
  localparam logic [1:0] M_LD = 2'd3;    // load reduction

  // accumulator source at the post stage
  localparam logic [1:0] DS_ZERO = 2'd0;
  localparam logic [1:0] DS_R1LO = 2'd1;
  localparam logic [1:0] DS_DSLO = 2'd2;
  localparam logic [1:0] DS_DSHI = 2'd3;

  // front pipeline tag (AR, SR, R1 stages)
  typedef struct packed {
    logic       v;
    logic [2:0] kind;
    logic       lo_v;
    logic       hi_v;
    logic [8:0] lo_row;
    logic [8:0] hi_row;
    logic       ast_v;
    logic [8:0] ast_row;
    logic [1:0] pc;
    logic       inv;
    logic       dbl;
    logic [2:0] perm;     // 0 row-pair stage, l+1 in-row stage with len 2^l
    logic [7:0] tw_row;
    logic [3:0] tw_off;
    logic [2:0] tw_sh;
    logic [1:0] slot;
    logic [5:0] grp;
    logic [3:0] lane;
    logic       last;
  } ftag_t;

  // back pipeline tag (R2..R5 stages)
  typedef struct packed {
    logic       v;
    logic [1:0] mode;
    logic [1:0] pc;
    logic [2:0] perm;
    logic       neg;
    logic [1:0] dsrc;
    logic       lo_v;
    logic       hi_v;
    logic [8:0] lo_row;
    logic [8:0] hi_row;
    logic       last;
  } btag_t;

  // ---------------- per-prime constants ----------------
  function automatic logic [16:0] f_p(pcode_t pc);
    case (pc)
      2'd0:    f_p = 17'd15361;
      2'd1:    f_p = 17'd61441;
      default: f_p = 17'd59393;
    endcase
  endfunction

  // 2^29 mod p (LOAD: x' = h*2^13 + l, x' mod p = l + mont(h, 2^29 mod p))
  function automatic logic [15:0] f_c29(pcode_t pc);
    case (pc)
      2'd0:    f_c29 = 16'd3962;
      2'd1:    f_c29 = 16'd60895;
      default: f_c29 = 16'd17585;
    endcase
  endfunction

  // LOAD offset: multiple of p >= 2^23 (makes a signed 24-bit input non-negative)
  function automatic logic [23:0] f_off(pcode_t pc);
    case (pc)
      2'd0:    f_off = 24'd8402467;   // 547 * 15361
      2'd1:    f_off = 24'd8417417;   // 137 * 61441
      default: f_off = 24'd8433806;   // 142 * 59393
    endcase
  endfunction

  // One 8-bit Montgomery round: (t + u*p) / 2^8 with u = -t mod 2^8 (p = 1 mod 2^8, so
  // p^-1 = 1 mod 2^8). (p-1)/2^8 = 60, 240, 232.  t < 2^32.
  function automatic logic [24:0] f_redc8(logic [31:0] t, pcode_t pc);
    logic [7:0]  u;
    logic [15:0] uk, b240;
    u = 8'd0 - t[7:0];
    // 240u, then 232u = 240u - 8u (59393) or 60u = 240u / 4 (15361)
    b240 = {u, 8'd0} - {4'd0, u, 4'd0};
    case (pc)
      2'd0:    uk = {2'd0, b240[15:2]};
      2'd1:    uk = b240;
      default: uk = b240 - {5'd0, u, 3'd0};
    endcase
    f_redc8 = {1'b0, t[31:8]} + {24'd0, (t[7:0] != 8'd0)} + {9'd0, uk};
  endfunction

  // Montgomery reduction by 2^16 (two 8-bit rounds): returns t * 2^-16 mod p,
  // value < t/2^16 + p (< 2p when t < p*2^16).
  function automatic logic [16:0] f_redc16(logic [31:0] t, pcode_t pc);
    logic [24:0] t1;
    logic [24:0] t2;
    t1 = f_redc8(t, pc);
    t2 = f_redc8({7'd0, t1}, pc);
    f_redc16 = t2[16:0];
  endfunction

  // (a + b) mod p, a, b in [0,p)
  function automatic logic [15:0] f_addm(logic [15:0] a, logic [15:0] b, pcode_t pc);
    logic [16:0] s;
    logic [17:0] s1;
    s  = {1'b0, a} + {1'b0, b};
    s1 = {1'b0, s} - {1'b0, f_p(pc)};
    f_addm = s1[17] ? s[15:0] : s1[15:0];
  endfunction

  // (a - b) mod p, a, b in [0,p)
  function automatic logic [15:0] f_subm(logic [15:0] a, logic [15:0] b, pcode_t pc);
    logic [16:0] d;
    logic [16:0] d1;
    d  = {1'b0, a} - {1'b0, b};
    d1 = d + f_p(pc);
    f_subm = d[16] ? d1[15:0] : d[15:0];
  endfunction

endpackage
