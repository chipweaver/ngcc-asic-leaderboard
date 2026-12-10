// scaler: hyperball scaling of polyfix.c polyfixveclk_sample_hyperball, bit-exact with fixpoint.c.
//
//   nw_start (+ sqsum, mode): xhalf = (sqsum+1)>>1 (the polyfix halving), fixpoint_newton_invsqrt,
//   fixpoint_mul_high by CK = (uint64_t)(B*LN+SQNM/2) << (28-LNBITS)  -> scale Y (kept internally),
//   nw_done pulse.  Then per coefficient {sign, r}: y = fixpoint_mul_rnd(r, Y, sign), 1/cycle, in order.
//   ynorm = sum of (int64)y*y mod 2^64 over the outputs since norm_clr; ynorm_bad = ynorm > BSQ*LN*LN.
//
// One shared datapath (3 x 32x32 multipliers, 4-stage token pipeline):
//   S0 issue: operand registers (6 x 32 bit) + token      <- microcode line or fast coefficient
//   S1      : 3 products -> R0..R2 (P1/SQ/fast) or 1 product -> R3 (P2)
//   S2      : assemble P (128 bit): full 64x64 product, sq48/sq64 partials, or truncated fast product
//   S3      : consume: microcode ALU op on the (L,H) limb accumulators / stores, or coefficient output
// Newton/mul_high run as microcode literally emulating the C 64-bit limb operations (sq48 dropped
// carry, mul48 bits above 111 dropped, mul64/sq64 exact as in the __int128 build of fixpoint.h,
// 64-bit wraps, unrenormalized fixpoint_sub result), so any sqsum is exact.  Newton+mul_high take
// 253 cycles from nw_start to nw_done.  Coefficients normally use
// the fast path: P = r1*Y2*2^64 + (r1*Y1 + r0*Y2)*2^32 (Y = scale < 2^96, 32-bit chunks), where
// y = floor((r*Y + 2^31 + 2^59 + 2^121) / 2^122) mod 2^32 (exact closed form of fixpoint_mul_rnd for
// Y < 2^96), = (P[121:90] + P[89]) unless the dropped partials can carry (P[89]==0 & P[88:66] all
// ones, p ~ 2^-24) or Y >= 2^96: then the younger in-flight coefficients are discarded, this
// coefficient is computed by the exact microcode (fixpoint_mul + rounding, 11 issue lines, ~17 cycles) and the
// pipeline re-issues from the coefficient queue (8 entries; entries leave the queue when output).
module scaler import darts_pkg::*; (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        abort,        // sync clear: stops Newton, drops queued coefficients, scale invalid
  input  logic [1:0]  mode,         // sampled at nw_start
  input  logic        nw_start,     // start Newton on sqsum (also clears the coefficient queue)
  input  logic [95:0] sqsum,        // limb1*2^48 + limb0 (renormalized, as gauss_front outputs it)
  output logic        nw_done,      // pulse: scale ready; in_ready rises the same cycle
  input  logic        in_valid,
  output logic        in_ready,
  input  logic [63:0] in_word,      // {sign, r[62:0]}
  output logic        out_valid,
  output logic signed [31:0] out_y,
  input  logic        norm_clr,
  output logic [63:0] ynorm,
  output logic        ynorm_bad,
  output logic        busy          // Newton running or coefficients accepted but not yet output
);
  // ---------------- per-mode constants (fixpoint.c / params.h)
  logic [1:0]  mode_r;
  logic [63:0] SC0, SC1, STH0, STH1, CK, BSQLL;
  always_comb begin
    case (mode_r)
      M256:    begin SC0 = 64'h107f5256727;  SC1 = 64'h816; STH0 = 64'h7a75107b7db5; STH1 = 64'h796251;
                     CK = 64'h49da3dd4000;  BSQLL = 64'h154e31160000000; end
      M512:    begin SC0 = 64'h491fa9186aab; SC1 = 64'h2dc; STH0 = 64'h912fd7c9421f; STH1 = 64'h55d926;
                     CK = 64'h121de2468000; BSQLL = 64'h148374dad0000000; end
      default: begin SC0 = 64'h770077e2e41a; SC1 = 64'h1162; STH0 = 64'h693861ad937b; STH1 = 64'h9caa56;
                     CK = 64'h17a1ca88000;  BSQLL = 64'h22e78970000000; end
    endcase
  end

  // ---------------- microcode
  localparam logic [1:0] PN = 2'd0, P1 = 2'd1, P2 = 2'd2, PS = 2'd3;          // product type
  localparam logic [2:0] A_XH0 = 3'd0, A_XH1 = 3'd1, A_T0 = 3'd2, A_T1 = 3'd3, A_IV0 = 3'd4,
                         A_IV1 = 3'd5, A_XX0 = 3'd6, A_XX1 = 3'd7;
  localparam logic [2:0] B_SC0 = 3'd0, B_SC1 = 3'd1, B_T0 = 3'd2, B_T1 = 3'd3, B_IV0 = 3'd4,
                         B_IV1 = 3'd5, B_CK = 3'd6;
  localparam logic [3:0] C_NOP = 4'd0, C_M1 = 4'd1, C_M2 = 4'd2, C_M3 = 4'd3, C_M4 = 4'd4,
                         C_Q1 = 4'd5, C_Q2 = 4'd6, C_H1 = 4'd7, C_H2 = 4'd8, C_SHR = 4'd9,
                         C_SHRR = 4'd10, C_HW = 4'd11, C_RNC = 4'd12, C_ADDC = 4'd13, C_ADDS = 4'd14,
                         C_RES = 4'd15;
  localparam logic [1:0] ST_NO = 2'd0, ST_T = 2'd1, ST_IV = 2'd2;
  localparam logic [1:0] X_SEQ = 2'd0, X_LOOP = 2'd1, X_END = 2'd2;
  localparam logic [5:0] PC_LOOP = 6'd11, PC_HIGH = 6'd40, PC_SLOW = 6'd47;
  typedef struct packed {
    logic [1:0] pt; logic [2:0] as; logic [2:0] bs; logic [3:0] cop; logic [1:0] cs; logic [1:0] st;
    logic sync; logic [1:0] ctl;
  } uop_t;
  function automatic uop_t U(logic [1:0] pt, logic [2:0] as, logic [2:0] bs, logic [3:0] cop,
                             logic [1:0] cs, logic [1:0] st, logic sync, logic [1:0] ctl);
    U = '{pt, as, bs, cop, cs, st, sync, ctl};
  endfunction
  // cs (RNC sign source): 0 -> 0, 1 -> 1, 2 -> H[63] (captured into sgn), 3 -> sgn
  function automatic uop_t rom(logic [5:0] pc);
    case (pc)
      // tmp = fixpoint_mul(xhalf, start_cube)
      6'd0:  rom = U(P1, A_XH0, B_SC0, C_NOP,  0, ST_NO, 1, X_SEQ);
      6'd1:  rom = U(P2, A_XH0, B_SC0, C_M1,   0, ST_NO, 0, X_SEQ);
      6'd2:  rom = U(P1, A_XH0, B_SC1, C_NOP,  0, ST_NO, 0, X_SEQ);
      6'd3:  rom = U(P2, A_XH0, B_SC1, C_M2,   0, ST_NO, 0, X_SEQ);
      6'd4:  rom = U(P1, A_XH1, B_SC0, C_NOP,  0, ST_NO, 0, X_SEQ);
      6'd5:  rom = U(P2, A_XH1, B_SC0, C_M3,   0, ST_NO, 0, X_SEQ);
      6'd6:  rom = U(PN, A_XH0, B_SC0, C_SHRR, 0, ST_NO, 0, X_SEQ);
      6'd7:  rom = U(P1, A_XH1, B_SC1, C_NOP,  0, ST_NO, 0, X_SEQ);
      6'd8:  rom = U(P2, A_XH1, B_SC1, C_M4,   0, ST_NO, 0, X_SEQ);
      // invsqrt = start_times_threehalves + copy_cneg(tmp, 1)   (fixpoint_sub, no renormalize)
      6'd9:  rom = U(PN, A_XH0, B_SC0, C_RNC,  1, ST_NO, 0, X_SEQ);
      6'd10: rom = U(PN, A_XH0, B_SC0, C_ADDS, 0, ST_IV, 0, X_SEQ);
      // loop x6:  T = fixpoint_square(IV)
      6'd11: rom = U(PS, A_IV0, B_IV0, C_Q1,   0, ST_NO, 1, X_SEQ);
      6'd12: rom = U(P1, A_IV0, B_IV1, C_NOP,  0, ST_NO, 0, X_SEQ);
      6'd13: rom = U(P2, A_IV0, B_IV1, C_Q2,   0, ST_NO, 0, X_SEQ);
      6'd14: rom = U(PN, A_XH0, B_SC0, C_SHR,  0, ST_NO, 0, X_SEQ);
      6'd15: rom = U(P1, A_IV1, B_IV1, C_NOP,  0, ST_NO, 0, X_SEQ);   // sq64 = exact (int128 build)
      6'd16: rom = U(P2, A_IV1, B_IV1, C_M4,   0, ST_NO, 0, X_SEQ);
      6'd17: rom = U(PN, A_XH0, B_SC0, C_RNC,  0, ST_T,  0, X_SEQ);
      //   U = fixpoint_mul(xhalf, T); sub_from_threehalves; T = copy_cneg(U, sign(U))
      6'd18: rom = U(P1, A_XH0, B_T0,  C_NOP,  0, ST_NO, 1, X_SEQ);
      6'd19: rom = U(P2, A_XH0, B_T0,  C_M1,   0, ST_NO, 0, X_SEQ);
      6'd20: rom = U(P1, A_XH0, B_T1,  C_NOP,  0, ST_NO, 0, X_SEQ);
      6'd21: rom = U(P2, A_XH0, B_T1,  C_M2,   0, ST_NO, 0, X_SEQ);
      6'd22: rom = U(P1, A_XH1, B_T0,  C_NOP,  0, ST_NO, 0, X_SEQ);
      6'd23: rom = U(P2, A_XH1, B_T0,  C_M3,   0, ST_NO, 0, X_SEQ);
      6'd24: rom = U(PN, A_XH0, B_SC0, C_SHRR, 0, ST_NO, 0, X_SEQ);
      6'd25: rom = U(P1, A_XH1, B_T1,  C_NOP,  0, ST_NO, 0, X_SEQ);
      6'd26: rom = U(P2, A_XH1, B_T1,  C_M4,   0, ST_NO, 0, X_SEQ);
      6'd27: rom = U(PN, A_XH0, B_SC0, C_RNC,  1, ST_NO, 0, X_SEQ);
      6'd28: rom = U(PN, A_XH0, B_SC0, C_ADDC, 0, ST_NO, 0, X_SEQ);
      6'd29: rom = U(PN, A_XH0, B_SC0, C_RNC,  2, ST_T,  0, X_SEQ);
      //   IV = copy_cneg(fixpoint_mul(T, IV), sign)
      6'd30: rom = U(P1, A_T0,  B_IV0, C_NOP,  0, ST_NO, 1, X_SEQ);
      6'd31: rom = U(P2, A_T0,  B_IV0, C_M1,   0, ST_NO, 0, X_SEQ);
      6'd32: rom = U(P1, A_T0,  B_IV1, C_NOP,  0, ST_NO, 0, X_SEQ);
      6'd33: rom = U(P2, A_T0,  B_IV1, C_M2,   0, ST_NO, 0, X_SEQ);
      6'd34: rom = U(P1, A_T1,  B_IV0, C_NOP,  0, ST_NO, 0, X_SEQ);
      6'd35: rom = U(P2, A_T1,  B_IV0, C_M3,   0, ST_NO, 0, X_SEQ);
      6'd36: rom = U(PN, A_XH0, B_SC0, C_SHRR, 0, ST_NO, 0, X_SEQ);
      6'd37: rom = U(P1, A_T1,  B_IV1, C_NOP,  0, ST_NO, 0, X_SEQ);
      6'd38: rom = U(P2, A_T1,  B_IV1, C_M4,   0, ST_NO, 0, X_SEQ);
      6'd39: rom = U(PN, A_XH0, B_SC0, C_RNC,  3, ST_IV, 0, X_LOOP);
      // scale = fixpoint_mul_high(IV, CK)
      6'd40: rom = U(P1, A_IV0, B_CK,  C_NOP,  0, ST_NO, 1, X_SEQ);
      6'd41: rom = U(P2, A_IV0, B_CK,  C_H1,   0, ST_NO, 0, X_SEQ);
      6'd42: rom = U(P1, A_IV1, B_CK,  C_NOP,  0, ST_NO, 0, X_SEQ);
      6'd43: rom = U(P2, A_IV1, B_CK,  C_H2,   0, ST_NO, 0, X_SEQ);
      6'd44: rom = U(PN, A_XH0, B_SC0, C_SHRR, 0, ST_NO, 0, X_SEQ);
      6'd45: rom = U(PN, A_XH0, B_SC0, C_HW,   0, ST_NO, 0, X_SEQ);
      6'd46: rom = U(PN, A_XH0, B_SC0, C_RNC,  0, ST_IV, 0, X_END);
      // slow coefficient: fixpoint_mul(xx(r), scale), res = (limb1 + 2^13) >> 14
      6'd47: rom = U(P1, A_XX0, B_IV0, C_NOP,  0, ST_NO, 0, X_SEQ);
      6'd48: rom = U(P2, A_XX0, B_IV0, C_M1,   0, ST_NO, 0, X_SEQ);
      6'd49: rom = U(P1, A_XX0, B_IV1, C_NOP,  0, ST_NO, 0, X_SEQ);
      6'd50: rom = U(P2, A_XX0, B_IV1, C_M2,   0, ST_NO, 0, X_SEQ);
      6'd51: rom = U(P1, A_XX1, B_IV0, C_NOP,  0, ST_NO, 0, X_SEQ);
      6'd52: rom = U(P2, A_XX1, B_IV0, C_M3,   0, ST_NO, 0, X_SEQ);
      6'd53: rom = U(PN, A_XH0, B_SC0, C_SHRR, 0, ST_NO, 0, X_SEQ);
      6'd54: rom = U(P1, A_XX1, B_IV1, C_NOP,  0, ST_NO, 0, X_SEQ);
      6'd55: rom = U(P2, A_XX1, B_IV1, C_M4,   0, ST_NO, 0, X_SEQ);
      6'd56: rom = U(PN, A_XH0, B_SC0, C_RNC,  0, ST_NO, 0, X_SEQ);
      default: rom = U(PN, A_XH0, B_SC0, C_RES, 0, ST_NO, 0, X_END);   // 57
    endcase
  endfunction

  // ---------------- state
  typedef struct packed {
    logic v; logic fast; logic s; logic [1:0] pt; logic [3:0] cop; logic [1:0] cs; logic [1:0] st;
    logic last;
  } tok_t;
  tok_t tk0, tk1, tk2;
  logic        eng, scale_ok, bigY, sgn, slow_s;
  logic [5:0]  pc;
  logic [2:0]  itc;
  logic [47:0] XH0, XH1;
  logic [63:0] T0, T1, IV0, IV1, L, H, W;
  logic [62:0] XXr;
  logic [63:0] q [0:7];
  logic [3:0]  wp, hp, ip;
  logic [31:0] o0a, o0b, o1a, o1b, o2a, o2b;
  logic [63:0] R0, R1, R2, R3;
  logic [127:0] P;

  wire clr = abort | nw_start;
  wire [3:0] cnt = wp - hp;
  assign in_ready = scale_ok & ~cnt[3];
  wire accept = in_valid & in_ready & ~clr;
  assign busy = eng | (cnt != 4'd0);

  // ---------------- S3: coefficient output decisions (fast path)
  wire        fev  = tk2.v & tk2.fast;
  wire [31:0] fmag = P[121:90] + {31'd0, P[89]};
  wire        famb = (~P[89] & (&P[88:66])) | bigY;
  wire        slow_go = fev & famb & ~clr;          // discard younger tokens, run the exact program
  wire        fout = fev & ~famb;
  wire        rout = tk2.v & (tk2.cop == C_RES);

  // ---------------- S0: issue
  uop_t u;
  assign u = rom(pc);
  wire pipe_busy = tk0.v | tk1.v | tk2.v;
  wire eng_iss  = eng & ~(u.sync & pipe_busy) & ~clr;
  wire fast_iss = ~eng & scale_ok & (ip != wp) & ~slow_go & ~clr;
  logic [63:0] qd, qh;
  assign qd = q[ip[2:0]];
  assign qh = q[hp[2:0]];
  logic [63:0] a64, b64;
  always_comb begin
    case (u.as)
      A_XH0: a64 = {16'd0, XH0};  A_XH1: a64 = {16'd0, XH1};
      A_T0:  a64 = T0;            A_T1:  a64 = T1;
      A_IV0: a64 = IV0;           A_IV1: a64 = IV1;
      A_XX0: a64 = {16'd0, XXr[31:0], 16'd0};
      default: a64 = {33'd0, XXr[62:32]};
    endcase
    case (u.bs)
      B_SC0: b64 = SC0;  B_SC1: b64 = SC1;  B_T0: b64 = T0;  B_T1: b64 = T1;
      B_IV0: b64 = IV0;  B_IV1: b64 = IV1;  default: b64 = CK;
    endcase
    if (fast_iss) begin
      a64 = {1'b0, qd[62:0]};
      b64 = {IV1[47:0], IV0[47:32]};        // Y[95:32]
    end
  end
  wire [1:0] ipt = fast_iss ? P1 : u.pt;
  wire       ld_op = (fast_iss | eng_iss) & (ipt != PN);

  always_ff @(posedge clk) begin
    if (ld_op) begin
      if (ipt == P2) begin o0a <= a64[31:0]; o0b <= b64[31:0]; end
      else begin
        o0a <= a64[63:32]; o0b <= b64[63:32];
        o1a <= a64[63:32]; o1b <= b64[31:0];
        o2a <= a64[31:0];  o2b <= (ipt == PS) ? b64[31:0] : b64[63:32];
      end
    end
  end

  // ---------------- S1: multipliers
  wire [63:0] m0 = o0a * o0b, m1 = o1a * o1b, m2 = o2a * o2b;
  always_ff @(posedge clk) begin
    if (tk0.v && tk0.pt == P2) R3 <= m0;
    else if (tk0.v && tk0.pt != PN) begin R0 <= m0; R1 <= m1; R2 <= m2; end
  end

  // ---------------- S2: assembly
  logic [127:0] psum;
  samp_sum #(.NI(3), .W(128)) u_asm (
    .in({{R0, (tk1.fast ? 64'd0 : R3)}, {32'd0, R1, 32'd0}, {32'd0, R2, 32'd0}}), .sum(psum));
  wire [63:0] sq_lo = R2 + {R1[30:0], 33'd0};
  wire [63:0] sq_hi = R0 + {32'd0, R1[62:31]};
  always_ff @(posedge clk)
    if (tk1.v && (tk1.fast || tk1.pt == P2 || tk1.pt == PS))
      P <= (tk1.pt == PS) ? {sq_hi, sq_lo} : psum;

  // ---------------- S3: consume
  logic [63:0] Ln, Hn;
  logic        rs_s;
  logic [63:0] h1;
  logic [48:0] l2;
  logic [63:0] lr;
  always_comb begin
    Ln = L; Hn = H;
    case (tk2.cs) 2'd0: rs_s = 1'b0; 2'd1: rs_s = 1'b1; 2'd2: rs_s = H[63]; default: rs_s = sgn; endcase
    h1 = H + {48'd0, L[63:48]};
    l2 = {1'b0, L[47:0] ^ {48{rs_s}}} + {48'd0, rs_s};
    lr = L + 64'd134217728;
    case (tk2.cop)
      C_M1:   Ln = P[111:48] + {63'd0, P[47]};
      C_M2:   begin Ln = L + {16'd0, P[47:0]}; Hn = P[111:48]; end
      C_M3:   begin Ln = L + {16'd0, P[47:0]}; Hn = H + P[111:48]; end
      C_M4:   begin Ln = L + {16'd0, P[27:0], 20'd0}; Hn = H + P[91:28]; end
      C_Q1:   Ln = P[111:48];
      C_Q2:   begin Ln = L + {15'd0, P[47:0], 1'b0}; Hn = {P[110:48], 1'b0}; end
      C_H1:   begin Ln = {16'd0, P[47:0]}; Hn = P[111:48]; end
      C_H2:   Hn = H + {16'd0, P[47:0]};
      C_SHR:  begin Ln = {28'd0, L[63:28]} + {16'd0, H[27:0], 20'd0}; Hn = {28'd0, H[63:28]}; end
      C_SHRR: begin Ln = {28'd0, lr[63:28]} + {16'd0, H[27:0], 20'd0}; Hn = {28'd0, H[63:28]}; end
      C_HW:   Hn = H + {W[43:0], 20'd0};
      C_RNC:  begin Ln = {16'd0, l2[47:0]}; Hn = (h1 ^ {64{rs_s}}) + {63'd0, l2[48]}; end
      C_ADDC: Hn = H + 64'h18000000;
      C_ADDS: begin Ln = L + STH0; Hn = H + STH1; end
      default: ;
    endcase
  end
  wire [63:0] res  = H + 64'd8192;                  // slow: (limb1 + 2^13) >> 14
  wire [31:0] omag = rout ? res[45:14] : fmag;
  wire        osgn = rout ? slow_s : tk2.s;
  wire [31:0] oy   = osgn ? (32'd0 - omag) : omag;
  wire [31:0] oay  = omag[31] ? (32'd0 - omag) : omag;   // |int32 y| (same for +-mag)

  always_ff @(posedge clk) begin
    if (tk2.v) begin
      L <= Ln; H <= Hn;
      if (tk2.cop == C_H2) W <= P[111:48];
      if (tk2.cop == C_RNC && tk2.cs == 2'd2) sgn <= H[63];
      if (tk2.st == ST_T)  begin T0 <= Ln; T1 <= Hn; end
      if (tk2.st == ST_IV) begin IV0 <= Ln; IV1 <= Hn; end
    end
    if (nw_start) begin
      {XH1, XH0} <= ({1'b0, sqsum} + 97'd1) >> 1;
    end
    if (accept) q[wp[2:0]] <= in_word;
    if (slow_go) begin XXr <= qh[62:0]; slow_s <= qh[63]; end
    if (fout | rout) out_y <= oy;
  end

  // ---------------- control
  logic        ov_ay_v, sqv;
  logic [31:0] ay_r;
  logic [63:0] sq_r;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      tk0 <= '0; tk1 <= '0; tk2 <= '0;
      eng <= 1'b0; scale_ok <= 1'b0; pc <= '0; itc <= '0; mode_r <= '0;
      wp <= '0; hp <= '0; ip <= '0; nw_done <= 1'b0; out_valid <= 1'b0; bigY <= 1'b0;
    end else begin
      nw_done <= 1'b0;
      out_valid <= ~clr & (fout | rout);
      // token pipeline
      tk1 <= (clr | slow_go) ? '0 : tk0;
      tk2 <= clr ? '0 : tk1;
      if (slow_go) tk2 <= '0;
      if (clr | slow_go) tk0 <= '0;
      else if (eng_iss) tk0 <= '{1'b1, 1'b0, 1'b0, u.pt, u.cop, u.cs, u.st, u.ctl == X_END && pc != 6'd57};
      else if (fast_iss) tk0 <= '{1'b1, 1'b1, qd[63], P1, C_NOP, 2'd0, ST_NO, 1'b0};
      else tk0 <= '0;
      // engine sequencing
      if (eng_iss) begin
        case (u.ctl)
          X_LOOP: if (itc == 3'd5) begin pc <= PC_HIGH; itc <= '0; end
                  else begin pc <= PC_LOOP; itc <= itc + 3'd1; end
          X_END:  eng <= 1'b0;
          default: pc <= pc + 6'd1;
        endcase
      end
      if (tk2.v && tk2.last && !clr) begin
        nw_done <= 1'b1; scale_ok <= 1'b1; bigY <= (Hn[63:48] != 16'd0);
      end
      // queue pointers
      if (accept) wp <= wp + 4'd1;
      if (fast_iss) ip <= ip + 4'd1;
      if ((fout | rout) && !clr) hp <= hp + 4'd1;
      if (slow_go) begin ip <= hp + 4'd1; eng <= 1'b1; pc <= PC_SLOW; end
      if (clr) begin
        wp <= '0; hp <= '0; ip <= '0; scale_ok <= 1'b0; eng <= 1'b0; itc <= '0;
      end
      if (nw_start) begin
        eng <= 1'b1; pc <= '0; mode_r <= mode;
      end
    end
  end

  // ---------------- y-norm: |y| -> square -> accumulate (counts outputs with out_valid at or after norm_clr)
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin ov_ay_v <= 1'b0; sqv <= 1'b0; end
    else begin ov_ay_v <= ~clr & (fout | rout); sqv <= ov_ay_v; end
  end
  always_ff @(posedge clk) begin
    if (fout | rout) ay_r <= oay;
    if (ov_ay_v) sq_r <= ay_r * ay_r;
    ynorm <= norm_clr ? 64'd0 : ynorm + (sqv ? sq_r : 64'd0);
  end
  assign ynorm_bad = ynorm > BSQLL;
endmodule
