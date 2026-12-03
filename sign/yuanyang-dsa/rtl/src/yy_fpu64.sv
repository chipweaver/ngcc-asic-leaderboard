`timescale 1ns/1ps
// IEEE-754 binary64 add/sub/mul/div, round to nearest even, subnormals supported, canonical NaN
// (0x7FF8000000000000) for every NaN result. Multi-cycle sequential unit; one operation at a time.
// op: 0 add, 1 sub, 2 mul, 3 div.
module yy_fpu64 (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        start,
    input  wire [1:0]  op,
    input  wire [63:0] a,
    input  wire [63:0] b,
    output wire        busy,
    output reg  [63:0] res
);
  localparam [63:0] QNAN = 64'h7FF8_0000_0000_0000;
  localparam [3:0] S_IDLE = 4'd0, S_ADD_ALIGN = 4'd1, S_ADD_SUM = 4'd2, S_NORM = 4'd3, S_ROUND = 4'd4,
                   S_MUL = 4'd5, S_DIV = 4'd6, S_DIV_FIN = 4'd7, S_DENORM = 4'd8, S_MUL2 = 4'd9;
  reg [3:0] st;
  assign busy = (st != S_IDLE);

  // ---------------- unpack (combinational from inputs at start) ----------------
  wire        sa = a[63], sb0 = b[63];
  wire [10:0] ea = a[62:52], eb = b[62:52];
  wire [51:0] fa = a[51:0], fb = b[51:0];
  wire a_nan = (ea == 11'h7FF) & (fa != 0), b_nan = (eb == 11'h7FF) & (fb != 0);
  wire a_inf = (ea == 11'h7FF) & (fa == 0), b_inf = (eb == 11'h7FF) & (fb == 0);
  wire a_zero = (ea == 0) & (fa == 0), b_zero = (eb == 0) & (fb == 0);
  wire [52:0] ma = {ea != 0, fa}, mb = {eb != 0, fb};
  wire [12:0] xa = (ea == 0) ? 13'd1 : {2'b00, ea};    // effective exponent
  wire [12:0] xb = (eb == 0) ? 13'd1 : {2'b00, eb};

  // ---------------- working registers ----------------
  reg               rs;          // result sign
  reg signed [13:0] re;          // result biased exponent (for sig[55] position)
  reg  [55:0]       sig;         // significand, hidden bit position 55
  reg               stk;         // sticky
  // add path
  reg  [55:0]       big, sml;
  reg  [12:0]       eb_big;
  reg  [12:0]       dexp;
  reg               eff_sub;
  reg  [56:0]       sum;
  // mul path
  reg  [52:0]       mma, mmb;
  reg  [105:0]      prod_q;
  // div path
  reg  [53:0]       drem;        // partial remainder
  reg  [52:0]       ddiv;
  reg  [56:0]       dq;
  reg  [5:0]        dcnt;

  // leading-zero count of a 57-bit value (for normalization)
  function automatic [6:0] lzc57(input [56:0] v);
    integer i; reg found;
    begin
      lzc57 = 7'd57; found = 1'b0;
      for (i = 56; i >= 0; i = i - 1)
        if (!found && v[i]) begin lzc57 = 7'(56 - i); found = 1'b1; end
    end
  endfunction
  function automatic [6:0] lzc106(input [105:0] v);
    integer i; reg found;
    begin
      lzc106 = 7'd106; found = 1'b0;
      for (i = 105; i >= 0; i = i - 1)
        if (!found && v[i]) begin lzc106 = 7'(105 - i); found = 1'b1; end
    end
  endfunction
  function automatic [5:0] lzc53(input [52:0] v);
    integer i; reg found;
    begin
      lzc53 = 6'd53; found = 1'b0;
      for (i = 52; i >= 0; i = i - 1)
        if (!found && v[i]) begin lzc53 = 6'(52 - i); found = 1'b1; end
    end
  endfunction

  // ---------------- normalization of the add sum (57 bits, bit 56 = carry) ----------------
  wire [6:0]  sum_lz = lzc57(sum);
  // ---------------- multiply ----------------
  wire [105:0] prod = mma * mmb;
  wire [6:0]   prod_lz = lzc106(prod_q);
  // ---------------- division step ----------------
  wire [54:0] dtrial = {drem, 1'b0} - {2'b00, ddiv};

  // ---------------- rounding ----------------
  // sig[55] hidden bit when re >= 1; S_DENORM shifts subnormal results first.
  wire        rnd_g  = sig[2];
  wire        rnd_s  = sig[1] | sig[0] | stk;
  wire        rnd_up = rnd_g & (rnd_s | sig[3]);
  wire [62:0] pk63 = {re[10:0], sig[54:3]} + {62'd0, rnd_up};

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st <= S_IDLE; res <= 64'd0; rs <= 1'b0; re <= 14'sd0; sig <= 56'd0; stk <= 1'b0;
      big <= 56'd0; sml <= 56'd0; eb_big <= 13'd0; dexp <= 13'd0; eff_sub <= 1'b0; sum <= 57'd0;
      mma <= 53'd0; mmb <= 53'd0; prod_q <= 106'd0; drem <= 54'd0; ddiv <= 53'd0; dq <= 57'd0; dcnt <= 6'd0;
    end else begin
      case (st)
        S_IDLE: if (start) begin
          case (op)
            2'd0, 2'd1: begin : add_start
              reg sb;
              sb = sb0 ^ op[0];
              if (a_nan | b_nan | (a_inf & b_inf & (sa != sb))) begin res <= QNAN; end
              else if (a_inf) res <= a;
              else if (b_inf) res <= {sb, b[62:0]};
              else if (a_zero & b_zero) res <= {sa & sb, 63'd0};
              else if (b_zero) res <= a;
              else if (a_zero) res <= {sb, b[62:0]};
              else begin
                eff_sub <= (sa != sb);
                if ({xa, ma} >= {xb, mb}) begin
                  rs <= sa; big <= {ma, 3'b000}; sml <= {mb, 3'b000}; eb_big <= xa; dexp <= xa - xb;
                end else begin
                  rs <= sb; big <= {mb, 3'b000}; sml <= {ma, 3'b000}; eb_big <= xb; dexp <= xb - xa;
                end
                st <= S_ADD_ALIGN;
              end
            end
            2'd2: begin
              if (a_nan | b_nan | (a_inf & b_zero) | (a_zero & b_inf)) res <= QNAN;
              else if (a_inf | b_inf) res <= {sa ^ sb0, 11'h7FF, 52'd0};
              else if (a_zero | b_zero) res <= {sa ^ sb0, 63'd0};
              else begin
                rs <= sa ^ sb0; mma <= ma; mmb <= mb;
                re <= $signed({1'b0, xa}) + $signed({1'b0, xb}) - 14'sd1023 + 14'sd1;
                st <= S_MUL;
              end
            end
            default: begin
              if (a_nan | b_nan | (a_inf & b_inf) | (a_zero & b_zero)) res <= QNAN;
              else if (a_inf | b_zero) res <= {sa ^ sb0, 11'h7FF, 52'd0};
              else if (a_zero | b_inf) res <= {sa ^ sb0, 63'd0};
              else begin : div_start
                reg [5:0] la, lb;
                la = lzc53(ma); lb = lzc53(mb);
                rs <= sa ^ sb0;
                // normalized significands in [1,2)
                drem <= {1'b0, ma << la};
                ddiv <= mb << lb;
                re <= $signed({1'b0, xa}) - $signed({8'd0, la}) - $signed({1'b0, xb}) + $signed({8'd0, lb}) + 14'sd1023;
                dq <= 57'd0; dcnt <= 6'd0;
                st <= S_DIV;
              end
            end
          endcase
        end
        // -------- add --------
        S_ADD_ALIGN: begin : align
          reg [55:0] sh; reg sticky;
          if (dexp >= 13'd56) begin sh = 56'd0; sticky = |sml; end
          else begin sh = sml >> dexp; sticky = |(sml & ((56'd1 << dexp) - 56'd1)); end
          sml <= {sh[55:1], sh[0] | sticky};
          st <= S_ADD_SUM;
        end
        S_ADD_SUM: begin
          sum <= eff_sub ? ({1'b0, big} - {1'b0, sml}) : ({1'b0, big} + {1'b0, sml});
          st <= S_NORM;
        end
        S_NORM: begin
          if (sum == 57'd0) begin
            res <= 64'd0;            // exact cancellation: +0 in round-to-nearest
            st <= S_IDLE;
          end else if (sum[56]) begin
            sig <= sum[56:1]; stk <= sum[0];
            re <= $signed({1'b0, eb_big}) + 14'sd1;
            st <= S_DENORM;
          end else begin
            // shift left by lz-1 so the leading one lands on bit 55
            sig <= sum[55:0] << (sum_lz - 7'd1);
            stk <= 1'b0;
            re <= $signed({1'b0, eb_big}) - $signed({7'd0, sum_lz}) + 14'sd1;
            st <= S_DENORM;
          end
        end
        // -------- mul --------
        S_MUL: begin
          prod_q <= prod;
          st <= S_MUL2;
        end
        S_MUL2: begin
          // prod has the leading one at bit 105 or 104 for normal inputs (lower for subnormals)
          sig <= (prod_q << prod_lz) >> 50;                     // bits [105:50] after normalization
          stk <= |((prod_q << prod_lz) & {50{1'b1}});
          re <= re - $signed({7'd0, prod_lz});
          st <= S_DENORM;
        end
        // -------- div: 57 quotient bits (q[56] is the integer bit) --------
        S_DIV: begin
          // first iteration compares drem (no shift) with ddiv to produce the integer bit
          if (dcnt == 0) begin
            if ({1'b0, drem} >= {2'b00, ddiv}) begin drem <= drem - {1'b0, ddiv}; dq <= 57'd1; end
            else dq <= 57'd0;
          end else begin
            if (!dtrial[54]) begin drem <= dtrial[53:0]; dq <= {dq[55:0], 1'b1}; end
            else begin drem <= {drem[52:0], 1'b0}; dq <= {dq[55:0], 1'b0}; end
          end
          dcnt <= dcnt + 6'd1;
          if (dcnt == 6'd56) st <= S_DIV_FIN;
        end
        S_DIV_FIN: begin
          // dq = quotient with 56 fraction bits; value in (0.5, 2)
          if (dq[56]) begin sig <= dq[56:1]; stk <= dq[0] | (drem != 0); end
          else begin sig <= dq[55:0]; stk <= (drem != 0); re <= re - 14'sd1; end
          st <= S_DENORM;
        end
        // -------- subnormal result handling --------
        S_DENORM: begin
          if (re >= 14'sd2047) begin
            res <= {rs, 11'h7FF, 52'd0};
            st <= S_IDLE;
          end else if (re <= 14'sd0) begin : dn
            reg [13:0] shn;
            shn = 14'sd1 - re;
            if (shn >= 14'd57) begin stk <= stk | (|sig); sig <= 56'd0; end
            else begin
              stk <= stk | (|(sig & ((56'd1 << shn) - 56'd1)));
              sig <= sig >> shn;
            end
            re <= 14'sd0;
            st <= S_ROUND;
          end else st <= S_ROUND;
        end
        S_ROUND: begin
          res <= {rs, pk63};
          st <= S_IDLE;
        end
        default: st <= S_IDLE;
      endcase
    end
  end
endmodule
