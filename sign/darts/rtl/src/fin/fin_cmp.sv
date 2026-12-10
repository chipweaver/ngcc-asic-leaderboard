// poly_compress of one coefficient a in [0,q):  u = ((a << D) + Q/2) / Q  (masked to D bits)
// and the matching poly_lowbits value  low = freeze_centered(a - decompress(u_masked)).
// 2-stage pipeline (latency 2 enabled cycles), registers enabled by en, no reset (datapath).
//   u0  = (a*513) >> 16 (q=130817, D=10) | (a+128) >> 8 (q=130817, D=9) | (a*515) >> 17 (q=260609)
//         -> u0 in {u-1, u}
//   e   = (a<<D) + Q/2 - (u0+1)*Q            (20-bit two's complement, |e| < Q)
//   u   = u0 + (e >= 0);  rem = e >= 0 ? e : e + Q   (= n - u*Q in [0,Q))
//   low = (rem - (Q/2 - 2^(D-1) + 1)) >>> D
// Exhaustively checked against the reference formulas for every a in [0,q) of all three
// parameter sets.
module fin_cmp
  import fin_pkg::*;
(
  input  logic              clk,
  input  logic              en,
  input  logic [1:0]        mode,
  input  logic [17:0]       a,
  output logic [9:0]        u,      // compress(a) & (2^D-1)
  output logic signed [8:0] low     // lowbits value, [-128,128]
);
  logic        m512, d9;
  assign m512 = (mode == 2'd2);
  assign d9   = f_d9(mode);

  // ---- stage 1
  logic [26:0] s27;
  logic [10:0] u0_c;
  logic [19:0] n20, nq, uq, e_c;
  logic [19:0] q20;
  assign q20 = {2'd0, f_q(mode)};

  always_comb begin
    if (m512)    s27 = ({9'd0, a} << 9) + ({9'd0, a} << 1) + {9'd0, a};
    else if (d9) s27 = {9'd0, a} + 27'd128;
    else         s27 = ({9'd0, a} << 9) + {9'd0, a};
    u0_c = m512 ? 11'(s27 >> 17) : d9 ? 11'(s27 >> 8) : 11'(s27 >> 16);
    n20  = (d9 ? {a[10:0], 9'd0} : {a[9:0], 10'd0}) + {2'd0, f_qh(mode)};
    nq   = n20 - q20;                               // n - Q
    if (m512) uq = ({9'd0, u0_c} << 18) - ({9'd0, u0_c} << 11) + ({9'd0, u0_c} << 9) + {9'd0, u0_c};
    else      uq = ({9'd0, u0_c} << 17) - ({9'd0, u0_c} << 8) + {9'd0, u0_c};
    e_c  = nq - uq;                                 // n - (u0+1)Q  mod 2^20
  end

  logic [19:0] e1;
  logic [10:0] u01;
  always_ff @(posedge clk) begin
    if (en) begin
      e1  <= e_c;
      u01 <= u0_c;
    end
  end

  // ---- stage 2
  logic        ge;
  logic [10:0] u_c;
  logic [19:0] kd, la, lb;
  assign ge  = !e1[19];
  assign u_c = u01 + {10'd0, ge};
  // K_D = Q/2 - 2^(D-1) + 1
  assign kd  = {2'd0, f_qh(mode)} - (d9 ? 20'd256 : 20'd512) + 20'd1;
  assign la  = e1 - kd;                 // rem = e
  assign lb  = e1 + q20 - kd;           // rem = e + Q
  always_ff @(posedge clk) begin
    if (en) begin
      u   <= d9 ? {1'b0, u_c[8:0]} : u_c[9:0];
      low <= ge ? (d9 ? 9'(signed'(la) >>> 9) : 9'(signed'(la) >>> 10))
                : (d9 ? 9'(signed'(lb) >>> 9) : 9'(signed'(lb) >>> 10));
    end
  end
endmodule
