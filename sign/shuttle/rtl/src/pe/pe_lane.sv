// pe_lane: one butterfly / Montgomery lane of poly_engine.
// Pipeline (one lane, no stalls):
//   pre  (operands valid in the R1 cycle) -> R2 : GS add/sub (+ optional x2), LOAD pre-reduction
//   mult (R2 cycle)                       -> R3 : 16x16 product
//   redc1 (R3 cycle)                      -> R3B: first 8-bit Montgomery round
//   redc2 (R3B cycle)                     -> R4 : second round, t = x*y*2^-16 mod p, t < 2p
//   post (R4 cycle, combinational outputs top/bot; registered by the caller into R5)
// Modes: M_CT  top = a + mont(b,tw),  bot = a - mont(b,tw)
//        M_GS  top = (a+b)*k,          bot = mont((b-a)*k, tw)      k = 2 if dbl else 1
//        M_PW  top = d +/- mont(b,tw)  (b = first operand, tw = second operand, d = post_d)
//        M_LD  top = ld mod p = l + mont(h, 2^29 mod p),  ld = h*2^13 + l (< 2^25, signed input
//              plus a multiple of p), l < 2^13 < p
module pe_lane
  import pe_pkg::*;
(
  input  logic        clk,
  // pre stage
  input  logic [1:0]  pre_mode,
  input  logic        pre_dbl,
  input  pcode_t      pre_pc,
  input  logic [15:0] in_a,
  input  logic [15:0] in_b,
  input  logic [15:0] in_tw,
  input  logic [24:0] in_ld,
  // reduction stage
  input  pcode_t      redc1_pc,
  input  pcode_t      redc2_pc,
  // post stage
  input  logic [1:0]  post_mode,
  input  pcode_t      post_pc,
  input  logic        post_neg,
  input  logic [15:0] post_d,
  output logic [15:0] top,
  output logic [15:0] bot
);

  // ---------------- pre stage ----------------
  logic [15:0] s1, d1, s2, d2;
  logic [15:0] x_d, y_d, a_d;

  always_comb begin
    s1   = f_addm(in_a, in_b, pre_pc);
    d1   = f_subm(in_b, in_a, pre_pc);
    s2   = pre_dbl ? f_addm(s1, s1, pre_pc) : s1;
    d2   = pre_dbl ? f_addm(d1, d1, pre_pc) : d1;
    case (pre_mode)
      M_GS:    begin x_d = d2;          y_d = in_tw;          a_d = s2;   end
      M_LD:    begin x_d = {4'd0, in_ld[24:13]}; y_d = f_c29(pre_pc); a_d = {3'd0, in_ld[12:0]}; end
      default: begin x_d = in_b;        y_d = in_tw;          a_d = in_a; end
    endcase
  end

  logic [15:0] x_q, y_q, a2_q;
  always_ff @(posedge clk) begin
    x_q  <= x_d;
    y_q  <= y_d;
    a2_q <= a_d;
  end

  // ---------------- multiply ----------------
  logic [31:0] p_q;
  logic [15:0] a3_q;
  always_ff @(posedge clk) begin
    p_q  <= x_q * y_q;
    a3_q <= a2_q;
  end

  // ---------------- Montgomery reduction (two 8-bit rounds, one per stage) ----------------
  logic [24:0] t1_q;
  logic [15:0] a3b_q;
  always_ff @(posedge clk) begin
    t1_q  <= f_redc8(p_q, redc1_pc);
    a3b_q <= a3_q;
  end

  logic [24:0] t2;
  logic [16:0] t_q;
  logic [15:0] a4_q;
  assign t2 = f_redc8({7'd0, t1_q}, redc2_pc);
  always_ff @(posedge clk) begin
    t_q  <= t2[16:0];
    a4_q <= a3b_q;
  end

  // ---------------- post stage ----------------
  logic [15:0] aa;
  logic [17:0] ps0, ps1, ps2;
  logic [18:0] ms0, ms1, ms2;
  logic [15:0] plus, minus;
  logic [16:0] p;

  always_comb begin
    p  = f_p(post_pc);
    case (post_mode)
      M_CT,
      M_LD:    aa = a4_q;
      M_PW:    aa = post_d;
      default: aa = '0;
    endcase
    // aa in [0,p), t in [0,2p)
    ps0 = {2'b0, aa} + {1'b0, t_q};
    ps1 = ps0 - {1'b0, p};
    ps2 = ps0 - {p, 1'b0};
    plus = !ps2[17] ? ps2[15:0] : (!ps1[17] ? ps1[15:0] : ps0[15:0]);
    ms0 = {3'b0, aa} - {2'b0, t_q};
    ms1 = ms0 + {2'b0, p};
    ms2 = ms0 + {1'b0, p, 1'b0};
    minus = !ms0[18] ? ms0[15:0] : (!ms1[18] ? ms1[15:0] : ms2[15:0]);
    case (post_mode)
      M_GS:    begin top = a4_q;                       bot = plus;  end
      M_PW:    begin top = post_neg ? minus : plus;    bot = minus; end
      default: begin top = plus;                       bot = minus; end
    endcase
  end

endmodule
