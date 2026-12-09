// gs_eexp: exact ApproxExp (bit-exact shuttle_exp_accept_poly_q64 of approx_exp_poly.h), multi-cycle.
// Used by gauss_sampler only when u falls inside the +-delta band of the fast approximation.
//
// Reference: s = N<<40 (N = y(y+512x)); acc = C8; 8 Horner steps acc = C + 2*floor(acc*s/2^64)
// (last addend 2^64-1, result taken mod 2^64); then 7 squarings v = floor(v*v/2^64).
// Since s = N*2^40, floor(acc*s/2^64) = floor(acc*N/2^24): the Horner product is |acc| (<2^60)
// times the 23-bit N. One digit-serial multiplier (64 x DW bits per cycle, LSB-first, carrying the
// floor remainder) serves both: Horner products take 24/DW cycles, squarings 64/DW cycles.
// Enumeration shows |acc| < 2^60 and no int64 truncation of any high product, so the
// 64-bit signed accumulator is exact for the whole domain x in 0..36, y in 0..255.
module gs_eexp #(
  parameter int DW = 4                       // multiplier digit width (bits of B per cycle)
) (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        start,                 // pulse (ignored while busy)
  input  logic [5:0]  x,
  input  logic [7:0]  y,
  output logic        busy,
  output logic        done,                  // pulse; phat valid from this cycle until next start
  output logic [63:0] phat
);
  import samp_pkg::*;
  import samp_rom_pkg::*;

  localparam int ND_H = 24 / DW;             // digits of a Horner product (N < 2^24)
  localparam int ND_S = 64 / DW;             // digits of a squaring
  localparam int TW   = 64 + DW;

  typedef enum logic [1:0] {S_IDLE, S_MUL, S_POST} st_t;
  st_t st;

  logic        sq_ph;                        // 0: Horner phase, 1: squaring phase
  logic [3:0]  k;                            // next Horner coefficient index (6..0), 7 = final step
  logic [2:0]  nsq;                          // squarings done
  logic [63:0] ma;                           // multiplicand |acc| or v
  logic [63:0] mb;                           // multiplier (shifted right DW per cycle)
  logic        neg;                          // sign of acc (Horner)
  logic [63:0] z;                            // running floor(product / 2^(DW*digits))
  logic        lonz;                         // shifted-out bits non-zero
  logic [4:0]  dcnt;                         // digit counter
  logic [22:0] nreg;

  // datapath
  logic [TW-1:0] t_full;
  assign t_full = TW'(z) + (TW'(ma) * TW'(mb[DW-1:0]));

  // Horner post-processing: h = floor(acc*N/2^24) = neg ? -(z + lonz) : z
  logic signed [65:0] h;
  logic signed [65:0] acc_new;
  logic signed [63:0] coef;
  always_comb begin
    coef = eexp_coef(k[2:0]);
    h = neg ? -($signed({2'b00, z}) + $signed({65'd0, lonz})) : $signed({2'b00, z});
    if (k[3]) acc_new = 66'sh0_FFFF_FFFF_FFFF_FFFF + (h <<< 1);   // final step (mod 2^64 below)
    else      acc_new = $signed({{2{coef[63]}}, coef}) + (h <<< 1);
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st   <= S_IDLE;
      done <= 1'b0;
    end else begin
      done <= 1'b0;
      case (st)
        S_IDLE: if (start) st <= S_MUL;
        S_MUL:  if (dcnt == 5'((sq_ph ? ND_S : ND_H) - 1)) st <= S_POST;
        S_POST: begin
          if (sq_ph && nsq == 3'd6) begin
            st   <= S_IDLE;
            done <= 1'b1;
          end else begin
            st <= S_MUL;
          end
        end
        default: st <= S_IDLE;
      endcase
    end
  end

  always_ff @(posedge clk) begin
    case (st)
      S_IDLE: if (start) begin
        nreg  <= pexp_n(x, y);
        ma    <= 64'(eexp_coef(3'd7));         // C8 = 13205 > 0
        neg   <= 1'b0;
        mb    <= 64'(pexp_n(x, y));
        z     <= '0;
        lonz  <= 1'b0;
        dcnt  <= '0;
        sq_ph <= 1'b0;
        k     <= 4'd6;
        nsq   <= '0;
      end
      S_MUL: begin
        z    <= t_full[TW-1:DW];
        lonz <= lonz | (|t_full[DW-1:0]);
        mb   <= mb >> DW;
        dcnt <= dcnt + 5'd1;
      end
      S_POST: begin
        z    <= '0;
        lonz <= 1'b0;
        dcnt <= '0;
        if (!sq_ph) begin
          if (k[3]) begin
            // final Horner step: v = (2^64 - 1 + 2h) mod 2^64 -> start squarings
            ma    <= acc_new[63:0];
            mb    <= acc_new[63:0];
            sq_ph <= 1'b1;
          end else begin
            ma  <= acc_new[65] ? 64'(-acc_new) : acc_new[63:0];
            neg <= acc_new[65];
            mb  <= 64'(nreg);
            k   <= (k == 4'd0) ? 4'd8 : k - 4'd1;
          end
        end else begin
          ma   <= z;
          mb   <= z;
          nsq  <= nsq + 3'd1;
          phat <= z;
        end
      end
      default: ;
    endcase
  end

  assign busy = (st != S_IDLE);

endmodule
