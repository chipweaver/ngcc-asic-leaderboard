// kg_sqsing — polyveckl_sqsing_value (polyvec.c) bit-exact, plus the sign.c reject comparison.
//
// For each of the K+L ternary polynomials (s0, s1[0..L-2], e[0..K-1]):
//   INIT : fft_init_and_bitrev (data[brv(i)] = c_i * roots[i]), 2 cycles / coefficient
//   FFT  : fft() — radix-2 in place, reference loop order, 4 cycles / butterfly (one 18x29
//          multiplier, four rounded products _mulrnd16 per butterfly), 1 bubble period per layer
//   SQ   : sum[j] (+)= complex_fp_sqabs(data[j]) (int32 wrap), 4 cycles / element
// then top-(N/TAU+1) selection by m+1 sequential passes over sum[] (exact multiset semantics of
// the minmax network), and the weighted sum (fac = TAU / N%TAU, int32 wrap), (res+512)>>10.
//
// Storage: three 512x64 R-pool macros through plain synchronous ports (1-cycle read latency,
// read data held until the next read of that macro, write does not change rdata):
//   macro 0/1: complex FFT buffer, complex index a -> macro a[9], word a[8:0];
//              word = {im[31:0], re[31:0]} (macro 1 only used for N = 1024)
//   macro 2  : sum[] (sum[2w] in bits [31:0] of word w, sum[2w+1] in [63:32])
// Coefficient input: 64-bit words in poly_p_pack format (sk byte order, little-endian: coefficient
// 4k+m at bits [8k+2m+1 -: 2], code 1-c), the K+L polynomials back to back ((K+L)*N/32 words).
// in_data must be held while in_valid && !in_ready; in_ready pulses when the 32nd coefficient of a
// word is taken.
module kg_sqsing
  import darts_pkg::*;
(
  input  logic          clk,
  input  logic          rst_n,
  input  logic          abort,
  input  logic [1:0]    mode,
  input  logic          start,        // accepted when !busy
  output logic          busy,
  input  logic          in_valid,
  output logic          in_ready,
  input  logic [63:0]   in_data,
  output logic          done,         // pulse; sq_value / sq_reject valid from done to next start
  output logic [63:0]   sq_value,     // int64 returned by polyveckl_sqsing_value
  output logic          sq_reject,    // sq_value >= GAMMA*GAMMA*N (double compare of sign.c)
  output logic [2:0]    rp_ce,
  output logic [2:0]    rp_we,
  output logic [26:0]   rp_addr,      // macro k at [9k+8 -: 9]
  output logic [191:0]  rp_wdata,     // macro k at [64k+63 -: 64]
  input  logic [191:0]  rp_rdata
);
  localparam int DW = 29;             // |FFT values| <= N*65537*(1+2^-15) < 2^27

  typedef enum logic [2:0] {ST_IDLE, ST_INIT, ST_FFT, ST_SQ, ST_TOP, ST_FIN, ST_END} st_t;

  // ---------------- per-mode constants
  logic [1:0]  mode_r;            // mode latched at start (keeps the input port off internal paths)
  logic        n1024;
  logic [3:0]  logn;
  logic [2:0]  npoly;
  logic [4:0]  mtop;
  logic [6:0]  tau, nmod;
  logic [22:0] thr;
  always_comb begin
    n1024 = (mode_r == M512);
    logn  = n1024 ? 4'd10 : 4'd9;
    npoly = (mode_r == M128) ? 3'd3 : 3'd5;
    mtop  = (mode_r == M128) ? 5'd18 : 5'd9;              // N/TAU + 1
    tau   = (mode_r == M128) ? 7'd30 : (mode_r == M256) ? 7'd59 : 7'd115;
    nmod  = (mode_r == M128) ? 7'd2  : (mode_r == M256) ? 7'd40 : 7'd104;   // N % TAU
    // smallest integer >= GAMMA*GAMMA*N evaluated in double (624693.7088 / 1973210.3168 / 5416604.5696)
    thr   = (mode_r == M128) ? 23'd624694 : (mode_r == M256) ? 23'd1973211 : 23'd5416605;
  end
  wire [10:0] ncoef = n1024 ? 11'd1024 : 11'd512;

  // ---------------- control state
  st_t        st;
  logic [1:0] ph;
  logic [10:0] it;          // issue counter (butterfly / element / coefficient)
  logic       cur_v, prev_v;
  logic [9:0] cur_i, prev_i;
  logic [3:0] lay;          // FFT layer r (1..logn)
  logic [2:0] pidx;         // polynomial index
  logic       sub, wpend;   // INIT sub-step, pending INIT write
  logic [4:0] pass;         // TOP pass
  logic       have, tpre;   // TOP: best valid, pre-read cycle
  logic [10:0] e;           // TOP element
  logic       f1, f2;       // FIN pipeline valid

  // ---------------- datapath registers
  logic signed [17:0]  mA;
  logic signed [DW-1:0] mB;
  logic signed [46:0]  P;
  logic signed [DW-1:0] xre, xim;
  logic [31:0] tre, tim, lo;
  logic [9:0]  twc, twp;
  logic [9:0]  iaddr;
  logic [31:0] vprev, vbest;
  logic [9:0]  iprev, ibest;
  logic        dsel;
  logic signed [21:0] sq_val22;     // (res + 512) >> 10 of an int32 fits 22 bits
  assign sq_value = 64'(sq_val22);

  // ---------------- memory port view
  logic        d_ce, d_we;  logic [9:0] d_addr; logic [63:0] d_wdata;
  logic        s_ce, s_we;  logic [8:0] s_addr; logic [63:0] s_wdata;
  wire  [63:0] d_rdata = dsel ? rp_rdata[127:64] : rp_rdata[63:0];
  wire  [63:0] s_rdata = rp_rdata[191:128];
  assign rp_ce    = {s_ce, d_ce & d_addr[9], d_ce & ~d_addr[9]};
  assign rp_we    = {s_we, d_we, d_we};
  assign rp_addr  = {s_addr, d_addr[8:0], d_addr[8:0]};
  assign rp_wdata = {s_wdata, d_wdata, d_wdata};

  wire signed [DW-1:0] u_re = d_rdata[DW-1:0];
  wire signed [DW-1:0] u_im = d_rdata[32+DW-1:32];

  // ---------------- FFT addressing
  wire [9:0] lowmask = (10'd1 << (lay - 4'd1)) - 10'd1;
  function automatic [9:0] f_even(input [9:0] b, input [9:0] lm);
    f_even = ((b & ~lm) << 1) | (b & lm);
  endfunction
  wire [9:0] cur_odd   = f_even(cur_i, lowmask) | (lowmask + 10'd1);
  wire [9:0] prev_even = f_even(prev_i, lowmask);
  wire [9:0] prev_odd  = prev_even | (lowmask + 10'd1);
  wire [9:0] tw_next   = (it[9:0] & lowmask) << (4'd11 - lay);      // twid of the item issued next

  // ---------------- root ROM: roots1024[j] = (S[512-j] | -S[j-512], -S[j] | -S[1024-j])
  logic [9:0] rj; logic rim;
  logic [9:0] ridx; logic rneg;
  logic [16:0] rs;
  logic signed [17:0] rval;
  always_comb begin
    rim = 1'b0; rj = twc;
    if (st == ST_INIT) begin
      rj  = n1024 ? it[9:0] : {it[8:0], 1'b0};
      rim = sub;
    end else begin
      case (ph)
        2'd0: begin rj = twp; rim = 1'b1; end
        2'd2: begin rj = twc; rim = 1'b1; end
        default: begin rj = twc; rim = 1'b0; end
      endcase
    end
    if (!rim) begin ridx = rj[9] ? {1'b0, rj[8:0]} : (10'd512 - rj); rneg = rj[9]; end
    else      begin ridx = rj[9] ? (10'd0 - rj)    : rj;             rneg = 1'b1;  end
  end
  kg_sin_rom u_rom (.idx(ridx), .s(rs));
  // INIT: c*root folded in (code 0: +1, 2: -1, 1/3: 0)
  wire [1:0] ccode = in_data[2*it[4:0] +: 2];
  wire       rzero = (st == ST_INIT) && ccode[0];
  wire       rnegx = rneg ^ ((st == ST_INIT) && ccode[1]);
  assign rval = rzero ? 18'sd0 : rnegx ? -$signed({1'b0, rs}) : $signed({1'b0, rs});

  // ---------------- arithmetic
  wire signed [46:0] Pp = mA * mB;
  // accumulator: acc_sum = acc_a + acc_b + acc_c, with _mulrnd16(P) = P[46:16] + P[15] and
  // -_mulrnd16(P) = ~P[46:16] + !P[15] (int32 truncation = mod 2^32 arithmetic)
  wire [31:0] p_hi = {P[46], P[46:16]};
  wire [31:0] p_lo = P[31:0];
  logic [31:0] acc_a, acc_b; logic acc_c;
  always_comb begin
    acc_a = 32'd0; acc_b = p_hi; acc_c = P[15];
    if (st == ST_FFT) begin
      case (ph)
        2'd0: begin acc_a = tre; acc_b = ~p_hi; acc_c = ~P[15]; end   // tre = r(p0) - r(p1)
        2'd2: acc_a = tim;                                            // tim = r(p2) + r(p3)
        default: ;                                                    // ph1 / ph3: load r(p)
      endcase
    end else if (st == ST_SQ) begin
      case (ph)
        2'd0: begin acc_a = tre; acc_b = p_lo; acc_c = 1'b0; end      // m_re = x*xh + r(x*xl)
        2'd1: acc_a = tre;                                            // m_re + r(xi*xl)
        2'd2: begin acc_a = tim; acc_b = p_lo; acc_c = 1'b0; end      // sqabs
        default: ;
      endcase
    end else begin
      acc_a = tre; acc_b = p_lo; acc_c = 1'b0;                        // FIN: res += fac*r
    end
  end
  wire [31:0] acc_sum = acc_a + acc_b + {31'd0, acc_c};

  // write adders: FFT even'/odd' (ph2 add, ph3 subtract); SQ sum update on the re adder
  wire        sqm  = (st == ST_SQ);
  wire        wsub = !sqm && ph[0];
  wire [31:0] sbase = (pidx == 3'd0) ? 32'd0 : (prev_i[0] ? s_rdata[63:32] : s_rdata[31:0]);
  wire [31:0] wa_re = sqm ? sbase : 32'($signed(u_re));
  wire [31:0] wb_re = sqm ? tim : tre;
  wire [31:0] wb_im = ph[0] ? tim : acc_sum;
  wire [31:0] w_re  = wa_re + (wsub ? ~wb_re : wb_re) + {31'd0, wsub};
  wire [31:0] w_im  = 32'($signed(u_im)) + (wsub ? ~wb_im : wb_im) + {31'd0, wsub};

  // TOP / FIN element
  wire [31:0] tv = e[0] ? s_rdata[63:32] : s_rdata[31:0];
  wire [31:0] fdiff   = vprev - tv;
  wire        eq_prev = (tv == vprev);
  wire        lt_prev = (tv[31] != vprev[31]) ? tv[31] : (!fdiff[31] && !eq_prev);
  wire        elig    = (pass == 5'd0) || lt_prev || (eq_prev && (e[9:0] > iprev));
  wire        better  = !have || ($signed(tv) > $signed(vbest));
  wire        take_b  = elig && better;
  wire [31:0] nbest   = take_b ? tv : vbest;
  wire [9:0]  nbesti  = take_b ? e[9:0] : ibest;
  wire        fsel    = (!lt_prev && !eq_prev) || (eq_prev && (e[9:0] <= iprev));
  wire [6:0]  fac     = fdiff[31] ? tau : nmod;
  wire [31:0] fr32    = tv + 32'd32;
  wire signed [25:0] fr = fr32[31:6];
  wire [31:0] fres    = tre + 32'd512;
  wire signed [21:0] fval = fres[31:10];

  // ---------------- control FSM
  wire last_e = (e == ncoef - 11'd1);
  wire [10:0] count = (st == ST_FFT) ? {1'b0, ncoef[10:1]} : ncoef;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st <= ST_IDLE; ph <= '0; it <= '0; cur_v <= 1'b0; prev_v <= 1'b0; cur_i <= '0; prev_i <= '0;
      lay <= 4'd1; pidx <= '0; sub <= 1'b0; wpend <= 1'b0; pass <= '0; have <= 1'b0; tpre <= 1'b0;
      e <= '0; f1 <= 1'b0; f2 <= 1'b0; done <= 1'b0; dsel <= 1'b0; mode_r <= '0;
    end else begin
      done <= 1'b0;
      if (d_ce && !d_we) dsel <= d_addr[9];
      if (abort) begin
        st <= ST_IDLE; wpend <= 1'b0; cur_v <= 1'b0; prev_v <= 1'b0; f1 <= 1'b0; f2 <= 1'b0;
      end else begin
        case (st)
          ST_IDLE: if (start) begin
            st <= ST_INIT; mode_r <= mode; pidx <= '0; it <= '0; sub <= 1'b0; wpend <= 1'b0;
          end
          ST_INIT: begin
            if (wpend) wpend <= 1'b0;
            if (!sub) begin
              if (it == ncoef) begin
                if (!wpend) begin            // last write done: start the FFT
                  st <= ST_FFT; lay <= 4'd1; it <= '0; ph <= 2'd3; cur_v <= 1'b0; prev_v <= 1'b0;
                end
              end else if (in_valid) sub <= 1'b1;
            end else begin
              sub <= 1'b0; wpend <= 1'b1; it <= it + 11'd1;
            end
          end
          ST_FFT, ST_SQ: begin
            ph <= ph + 2'd1;
            if (ph == 2'd3) begin
              if (!cur_v && it == count && (prev_v || count == 11'd0) ) begin
                // bubble period finished: layer / pass complete
                prev_v <= 1'b0; it <= 11'd1; cur_v <= 1'b1; cur_i <= '0;
                if (st == ST_FFT && lay != logn) begin
                  lay <= lay + 4'd1;
                end else if (st == ST_FFT) begin
                  st <= ST_SQ;
                end else begin              // SQ done
                  cur_v <= 1'b0;
                  if (pidx == npoly - 3'd1) begin
                    st <= ST_TOP; pass <= '0; have <= 1'b0; tpre <= 1'b1; e <= '0;
                  end else begin
                    st <= ST_INIT; pidx <= pidx + 3'd1; it <= '0; sub <= 1'b0; wpend <= 1'b0;
                  end
                end
              end else begin
                prev_v <= cur_v; prev_i <= cur_i;
                if (it < count) begin
                  cur_v <= 1'b1; cur_i <= it[9:0]; it <= it + 11'd1;
                end else cur_v <= 1'b0;
              end
            end
          end
          ST_TOP, ST_FIN: begin
            if (tpre) tpre <= 1'b0;
            else begin
              if (st == ST_TOP) begin
                have <= have | take_b;
              end
              if (last_e) begin
                e <= '0; tpre <= 1'b1; have <= 1'b0;
                if (st == ST_TOP) begin
                  pass <= pass + 5'd1;
                  if (pass == mtop - 5'd1) st <= ST_FIN;
                end else st <= ST_END;
              end else e <= e + 11'd1;
            end
            f1 <= (st == ST_FIN) && !tpre;
            f2 <= f1;
          end
          ST_END: begin
            f1 <= 1'b0; f2 <= f1;
            if (!f1 && !f2) begin st <= ST_IDLE; done <= 1'b1; end
          end
          default: st <= ST_IDLE;
        endcase
      end
    end
  end
  assign busy = (st != ST_IDLE);

  // ---------------- memory requests (combinational)
  always_comb begin
    d_ce = 1'b0; d_we = 1'b0; d_addr = '0; d_wdata = '0;
    s_ce = 1'b0; s_we = 1'b0; s_addr = '0; s_wdata = '0;
    in_ready = 1'b0;
    case (st)
      ST_INIT: begin
        if (wpend) begin
          d_ce = 1'b1; d_we = 1'b1; d_addr = iaddr;
          d_wdata = {32'(mA), 32'(mB)};
        end
        in_ready = sub && (it[4:0] == 5'd31);
      end
      ST_FFT: case (ph)
        2'd0: if (cur_v)  begin d_ce = 1'b1; d_addr = cur_odd; end
        2'd1: if (prev_v) begin d_ce = 1'b1; d_addr = prev_even; end
        2'd2: if (prev_v) begin d_ce = 1'b1; d_we = 1'b1; d_addr = prev_even; d_wdata = {w_im, w_re}; end
        2'd3: if (prev_v) begin d_ce = 1'b1; d_we = 1'b1; d_addr = prev_odd;  d_wdata = {w_im, w_re}; end
      endcase
      ST_SQ: begin
        if (ph == 2'd0 && cur_v) begin d_ce = 1'b1; d_addr = cur_i; end
        if (ph == 2'd2 && prev_v && !prev_i[0] && pidx != 3'd0) begin s_ce = 1'b1; s_addr = prev_i[9:1]; end
        if (ph == 2'd3 && prev_v && prev_i[0]) begin
          s_ce = 1'b1; s_we = 1'b1; s_addr = prev_i[9:1]; s_wdata = {w_re, lo};
        end
      end
      ST_TOP, ST_FIN: begin
        if (tpre || (e[0] && !last_e)) begin s_ce = 1'b1; s_addr = tpre ? 9'd0 : (e[9:1] + 9'd1); end
      end
      default: ;
    endcase
  end

  // ---------------- datapath
  always_ff @(posedge clk) begin
    P <= Pp;
    case (st)
      ST_IDLE: tre <= '0;
      ST_INIT: begin
        mA <= rval;
        if (sub) begin
          mB    <= DW'(mA);
          iaddr <= n1024 ? {<<{it[9:0]}} : {1'b0, {<<{it[8:0]}}};
        end
      end
      ST_FFT: begin
        mA <= rval;
        case (ph)
          2'd0: begin mB <= xre; tre <= acc_sum; end
          2'd1: begin mB <= u_re; xre <= u_re; xim <= u_im; tim <= acc_sum; end
          2'd2: begin mB <= xim; tim <= acc_sum; end
          2'd3: begin mB <= xim; tre <= acc_sum;
                  if (it < count) twc <= tw_next; else twc <= '0;
                  twp <= twc; end
        endcase
      end
      ST_SQ: begin
        case (ph)
          2'd0: begin mA <= 18'($signed(xim) >>> 16); mB <= xim; tre <= acc_sum; end
          2'd1: begin mA <= $signed({2'b00, u_re[15:0]}); mB <= u_re; xre <= u_re; xim <= u_im; tim <= acc_sum; end
          2'd2: begin mA <= 18'($signed(xre) >>> 16); mB <= xre; tim <= acc_sum; end
          2'd3: begin mA <= $signed({2'b00, xim[15:0]}); mB <= xim; tre <= acc_sum;
                  if (prev_v && !prev_i[0]) lo <= w_re;
                  twc <= '0; twp <= '0; end
        endcase
      end
      ST_TOP: begin
        tre <= '0;
        if (!tpre) begin
          if (take_b) begin vbest <= tv; ibest <= e[9:0]; end
          if (last_e) begin vprev <= nbest; iprev <= nbesti; end
        end
      end
      ST_FIN: begin
        mA <= (!tpre && fsel) ? $signed({11'd0, fac}) : 18'sd0;
        mB <= DW'(fr);
        if (f2) tre <= acc_sum;
      end
      ST_END: begin
        if (f2) tre <= acc_sum;
        if (!f1 && !f2) begin
          sq_val22  <= fval;
          sq_reject <= ($signed(fval) >= $signed({1'b0, thr}));
        end
      end
      default: ;
    endcase
  end
endmodule
