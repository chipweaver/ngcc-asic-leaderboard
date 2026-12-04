`timescale 1ns/1ps
// Small sequential operations:
//   MO_ENC  : mu = msg_encode(m), m at KEY KW_M -> C2acc rows (CT bank p, word CW_C2ACC);
//             its KEY reads wait for k_gnt
//   MO_C2W  : C2 = C2acc + E2 (E2 2-bit at KEY KW_E2) -> packed C2 at CT bank 0 words CW_C2..
//   MO_C2C  : same values compared with the ct C2 at bank 0 -> mism
//   MO_CPK  : copy n_words KEY words src -> dst (KEY, 128-bit words)
//   MO_SS   : ss = (sel ? KEY[KW_KZ] : KEY[KW_KK]) -> CT bank 1 words CW_SS..
module scl_misc (
    input  wire          clk,
    input  wire          rst_n,
    input  wire          start,
    input  wire [2:0]    op,
    input  wire [2:0]    lvl,
    input  wire [11:0]   src,
    input  wire [11:0]   dst,
    input  wire [4:0]    nw,
    input  wire          sel,
    input  wire          k_gnt,
    output wire          busy,
    output reg           mism,
    output reg           k_en,
    output reg           k_we,
    output reg  [11:0]   k_addr,
    output reg  [127:0]  k_wdata,
    input  wire [127:0]  k_rdata,
    output reg  [15:0]   c_en,
    output reg  [15:0]   c_we,
    output reg  [127:0]  c_addr,
    output reg  [2047:0] c_wdata,
    input  wire [2047:0] c_rdata
);
  import scl_pkg::*;
  localparam MO_ENC = 3'd0, MO_C2W = 3'd1, MO_C2C = 3'd2, MO_CPK = 3'd3, MO_SS = 3'd4;
  reg  [2:0]  o;
  reg  [2:0]  lv;
  wire [4:0]  mbar = p_mbar(lv), nbar = p_nbar(lv);
  wire [2:0]  tau  = p_tau(lv);
  wire        rbw  = p_rbw(lv), bw32 = p_bw32(lv);
  wire [1:0]  subm = p_subm(lv);
  wire [6:0]  bc   = bw32 ? 7'd16 : 7'd64;
  wire [7:0]  bwn  = {bc, 1'b0};
  wire [6:0]  ssb  = p_ss(lv);
  wire [8:0]  c2b  = p_c2b(lv);
  wire [8:0]  total = mbar * nbar;       // mat entries
  wire [2:0]  mwords = (ssb + 7'd15) >> 4; // 128-bit words of m / ss
  wire [3:0]  sh   = 4'd10 - {1'b0, tau};

  localparam S_IDLE = 4'd0, S_MLD = 4'd1, S_VLD = 4'd2, S_LAY = 4'd3, S_EMIT = 4'd4, S_ROWW = 4'd5,
             S_CRD = 4'd6, S_CRD2 = 4'd7, S_CX = 4'd8, S_CFL = 4'd9, S_CP = 4'd10, S_DONE = 4'd11;
  reg  [3:0]  st;
  assign busy = (st != S_IDLE);

  // ---------------- encoder state ----------------
  reg  [511:0] msg;
  reg  [3:0]   mi;           // message word being loaded
  reg          pend;
  reg  [3:0]   vre [0:63];
  reg  [3:0]   vim [0:63];
  reg  [5:0]   vj;
  reg  [5:0]   stride;
  reg  [1:0]   blk;
  reg  [8:0]   x;            // global mat index
  reg  [159:0] rowr;
  reg  [4:0]   rp;           // current row
  function automatic [3:0] chunk_bits(input [5:0] j, input [2:0] tu, input rb);
    reg [3:0] pc; integer k; begin
      pc = 4'd0; for (k = 0; k < 6; k = k + 1) pc = pc + {3'd0, j[k]};
      chunk_bits = {tu, 1'b0} - pc - {3'd0, rb};
    end
  endfunction
  wire [3:0] cb  = chunk_bits(vj, tau, rbw);
  wire [3:0] rbt = (cb + 4'd1) >> 1;
  wire [3:0] tmask = (4'd1 << tau) - 4'd1;
  // mu value for global index xi (block = xi / bwn)
  reg  [39:0] mu4;                 // mu values of entries x .. x+3
  integer mi4;
  always @(*) begin
    for (mi4 = 0; mi4 < 4; mi4 = mi4 + 1) begin : m4
      reg [7:0] e; reg [5:0] vi; reg [3:0] mre, mim; reg signed [5:0] rre, rim; reg [8:0] xi;
      xi = x + mi4;
      e = xi[7:0] - (blk[0] ? bwn : 8'd0) - (blk[1] ? {bwn, 1'b0} : 8'd0);
      vi = e[6:1]; mre = vre[vi]; mim = vim[vi];
      rre = rbw ? ($signed({2'b0, mre}) - $signed({2'b0, mim})) : $signed({2'b0, mre});
      rim = rbw ? ($signed({2'b0, mre}) + $signed({2'b0, mim})) : $signed({2'b0, mim});
      mu4[10*mi4 +: 10] = ((e[0] ? {{4{rim[5]}}, rim} : {{4{rre[5]}}, rre}) << sh);
    end
  end
  reg  [8:0]  bend;         // end index (exclusive) of the current message block
  reg  [4:0]  xp, xk;       // row / column of mat index x
  // entries placed per EMIT cycle: up to 4, within the row and within the message block
  wire [4:0]  e_row  = nbar - xk;
  wire [8:0]  e_blk  = bend - x;
  wire        e_in   = (x < bend) && (blk < subm);
  wire [2:0]  e_n1   = (e_row < 5'd4) ? e_row[2:0] : 3'd4;
  wire [2:0]  e_n    = (e_in && e_blk < {6'd0, e_n1}) ? e_blk[2:0] : e_n1;
  wire        inblk = e_in;

  // ---------------- C2 finalize state ----------------
  // C2acc row and E2 word, shifted as entries are consumed (entry x / column xk at bit 0)
  reg  [159:0] accr;
  reg  [127:0] e2w; reg [11:0] e2a; reg e2v;
  reg  [255:0] ob; reg [8:0] obn; reg [7:0] ow; reg [8:0] obytes;   // output packer
  reg          cmp_v; reg [127:0] cmp_d, cmp_m;
  wire [4:0] c_row = nbar - xk;
  wire [6:0] c_wrd = 7'd64 - {1'b0, x[5:0]};
  wire [2:0] c_n1  = (c_row < 5'd4) ? c_row[2:0] : 3'd4;
  wire [2:0] c_n   = (c_wrd < {4'd0, c_n1}) ? c_wrd[2:0] : c_n1;
  reg  [39:0] c2v4;
  integer ci4;
  always @(*) begin
    for (ci4 = 0; ci4 < 4; ci4 = ci4 + 1)
      c2v4[10*ci4 +: 10] = accr[10*ci4 +: 10] + {{8{e2w[2*ci4+1]}}, e2w[2*ci4 +: 2]};
  end
  wire inblk_next_blk = (x == bend) && (blk + 2'd1 < subm);
  // ---------------- copy state ----------------
  reg  [4:0]  ci;

  integer i;
  always @(*) begin
    c_en = 16'd0; c_we = 16'd0; c_addr = 128'd0; c_wdata = 2048'd0;
    k_en = 1'b0; k_we = 1'b0; k_addr = 12'd0; k_wdata = 128'd0;
    case (st)
      S_MLD: if (!pend && mi != {1'b0, mwords} && k_gnt) begin k_en = 1'b1; k_addr = KW_M + {8'd0, mi}; end
      S_ROWW: begin
        c_en[rp] = 1'b1; c_we[rp] = 1'b1;
        c_addr[8*rp +: 8] = CW_C2ACC;
        c_wdata[128*rp +: 128] = rowr[127:0];
      end
      S_CRD:  begin c_en[rp] = 1'b1; c_addr[8*rp +: 8] = CW_C2ACC; end
      S_CX: begin
        if (!e2v || e2a != KW_E2 + {9'd0, x[8:6]}) begin k_en = 1'b1; k_addr = KW_E2 + {9'd0, x[8:6]}; end
        if (obn >= 9'd128 && !cmp_v) begin
          c_en[0] = 1'b1; c_addr[7:0] = CW_C2 + ow; c_we[0] = (o == MO_C2W); c_wdata[127:0] = ob[127:0];
        end
      end
      S_CFL: begin
        c_en[0] = 1'b1; c_addr[7:0] = CW_C2 + ow; c_we[0] = (o == MO_C2W);
        c_wdata[127:0] = (obn >= 9'd128) ? ob[127:0] : (ob[127:0] & ~({128{1'b1}} << obn[6:0]));
      end
      S_CP: begin
        if (o == MO_CPK) begin
          if (!pend) begin k_en = 1'b1; k_addr = src + {7'd0, ci}; end
          else begin k_en = 1'b1; k_we = 1'b1; k_addr = dst + {7'd0, ci}; k_wdata = k_rdata; end
        end else begin   // MO_SS: read KEY word ci, write bank-1 word ci
          if (!pend) begin k_en = 1'b1; k_addr = (sel ? KW_KZ : KW_KK) + {7'd0, ci}; end
          else begin
            c_en[1] = 1'b1; c_we[1] = 1'b1; c_addr[15:8] = CW_SS + {3'd0, ci};
            c_wdata[255:128] = k_rdata;
          end
        end
      end
      default: ;
    endcase
  end

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st <= S_IDLE; pend <= 1'b0; mism <= 1'b0; cmp_v <= 1'b0; e2v <= 1'b0;
    end else begin
      // C2C compare pipeline (bank-0 read issued last cycle)
      if (cmp_v) begin
        if (((c_rdata[127:0] ^ cmp_d) & cmp_m) != 128'd0) mism <= 1'b1;
        cmp_v <= 1'b0;
      end
      case (st)
        S_IDLE: if (start) begin
          o <= op; lv <= lvl; pend <= 1'b0; mi <= 4'd0; ci <= 5'd0;
          case (op)
            MO_ENC: begin st <= S_MLD; msg <= 512'd0; end
            MO_C2W, MO_C2C: begin st <= S_CRD; rp <= 5'd0; x <= 9'd0; xp <= 5'd0; xk <= 5'd0; obn <= 9'd0; ow <= 8'd0; e2v <= 1'b0; mism <= 1'b0; end
            default: st <= S_CP;
          endcase
        end
        // ===== encoder =====
        S_MLD: begin
          pend <= k_en;
          if (k_en) mi <= mi + 4'd1;
          if (pend) msg[128*(mi - 4'd1) +: 128] <= k_rdata;
          if (pend && mi == {1'b0, mwords}) begin st <= S_VLD; vj <= 6'd0; blk <= 2'd0; x <= 9'd0; xp <= 5'd0; xk <= 5'd0; bend <= {1'b0, bwn}; rp <= 5'd0; rowr <= 160'd0; end
        end
        S_VLD: begin   // load chunk vj from the message bit stream
          vre[vj] <= msg[3:0] & ((4'd1 << rbt) - 4'd1);
          vim[vj] <= (msg[7:0] >> rbt) & ((4'd1 << (cb - rbt)) - 4'd1);
          msg <= msg >> cb;
          vj <= vj + 6'd1;
          if ({1'b0, vj} + 7'd1 == bc) begin st <= S_LAY; stride <= 6'd1; end
        end
        S_LAY: begin   // one BW layer per cycle, mod 2^tau (fixed partner wiring per stride)
          for (i = 0; i < 64; i = i + 1) begin : pr
            reg [3:0] br, bi, ar, ai; reg act;
            br = vre[i]; bi = vim[i]; ar = 4'd0; ai = 4'd0; act = 1'b0;
            case (stride)
              6'd1:  if (i % 2  >= 1)  begin act = 1'b1; ar = vre[(i - 1)  & 63]; ai = vim[(i - 1)  & 63]; end
              6'd2:  if (i % 4  >= 2)  begin act = 1'b1; ar = vre[(i - 2)  & 63]; ai = vim[(i - 2)  & 63]; end
              6'd4:  if (i % 8  >= 4)  begin act = 1'b1; ar = vre[(i - 4)  & 63]; ai = vim[(i - 4)  & 63]; end
              6'd8:  if (i % 16 >= 8)  begin act = 1'b1; ar = vre[(i - 8)  & 63]; ai = vim[(i - 8)  & 63]; end
              6'd16: if (i % 32 >= 16) begin act = 1'b1; ar = vre[(i - 16) & 63]; ai = vim[(i - 16) & 63]; end
              default: if (i % 64 >= 32) begin act = 1'b1; ar = vre[(i - 32) & 63]; ai = vim[(i - 32) & 63]; end
            endcase
            if (act && i < bc) begin
              vre[i] <= (ar + br - bi) & tmask;
              vim[i] <= (ai + br + bi) & tmask;
            end
          end
          if ({stride, 1'b0} == {1'b0, bc[6:1], 1'b0}) st <= S_EMIT;
          stride <= {stride[4:0], 1'b0};
        end
        S_EMIT: begin  // place mu[x .. x+e_n-1] into the row register
          for (i = 0; i < 4; i = i + 1)
            if (i < e_n) rowr[10*(xk + i) +: 10] <= inblk ? mu4[10*i +: 10] : 10'd0;
          x <= x + {6'd0, e_n};
          if (xk + {2'd0, e_n} == nbar) begin xk <= 5'd0; xp <= xp + 5'd1; end else xk <= xk + {2'd0, e_n};
          if (xk + {2'd0, e_n} == nbar) st <= S_ROWW;
          else if (inblk && x + {6'd0, e_n} == bend && blk + 2'd1 < subm) begin
            blk <= blk + 2'd1; vj <= 6'd0; st <= S_VLD; bend <= bend + {1'b0, bwn};
          end
        end
        S_ROWW: begin
          rowr <= 160'd0;
          if (rp + 5'd1 == mbar) st <= S_DONE;
          else begin
            rp <= rp + 5'd1;
            if (inblk_next_blk) begin blk <= blk + 2'd1; vj <= 6'd0; st <= S_VLD; bend <= bend + {1'b0, bwn}; end
            else st <= S_EMIT;
          end
        end
        // ===== C2 finalize =====
        S_CRD:  st <= S_CRD2;
        S_CRD2: begin accr <= {32'd0, c_rdata[128*rp +: 128]}; st <= S_CX; end
        S_CX: begin : cx
          reg [255:0] nb; reg [8:0] nn;
          nb = ob; nn = obn;
          if (k_en) begin e2a <= KW_E2 + {9'd0, x[8:6]}; pend <= 1'b1; end else pend <= 1'b0;
          if (pend) begin e2w <= k_rdata; e2v <= 1'b1; end
          if (c_en[0]) begin
            if (o == MO_C2C) begin cmp_v <= 1'b1; cmp_d <= nb[127:0]; cmp_m <= {128{1'b1}}; end
            nb = nb >> 128; nn = nn - 9'd128; ow <= ow + 8'd1;
          end
          if (e2v && e2a == KW_E2 + {9'd0, x[8:6]} && !pend && nn <= 9'd176 && !(obn >= 9'd128 && !c_en[0])) begin
            nb = nb & ~({256{1'b1}} << nn);
            nb = nb | ({216'd0, c2v4 & ~({40{1'b1}} << ({3'd0, c_n} * 6'd10))} << nn); nn = nn + {2'd0, c_n, 3'b000} + {4'd0, c_n, 1'b0};
            accr <= accr >> ({3'd0, c_n} * 6'd10); e2w <= e2w >> {c_n, 1'b0};
            x <= x + {6'd0, c_n};
            if (xk + {2'd0, c_n} == nbar) begin xk <= 5'd0; xp <= xp + 5'd1; end else xk <= xk + {2'd0, c_n};
            if (xk + {2'd0, c_n} == nbar) begin
              if (rp + 5'd1 == mbar) st <= (nn == 9'd0) ? S_DONE : S_CFL;
              else begin rp <= rp + 5'd1; st <= S_CRD; end
            end
          end
          ob <= nb; obn <= nn;
        end
        S_CFL: begin : cfl
          // emit remaining full words and the final partial word
          if (o == MO_C2C) begin
            cmp_v <= 1'b1; cmp_d <= ob[127:0];
            cmp_m <= (obn >= 9'd128) ? {128{1'b1}} : ~({128{1'b1}} << obn[6:0]);
          end
          ow <= ow + 8'd1;
          if (obn > 9'd128) begin ob <= ob >> 128; obn <= obn - 9'd128; end
          else st <= S_DONE;
        end
        // ===== copies =====
        S_CP: begin
          pend <= ~pend;
          if (pend) begin
            ci <= ci + 5'd1;
            if (ci + 5'd1 == ((o == MO_SS) ? {2'b0, mwords} : nw)) st <= S_DONE;
          end
        end
        S_DONE: if (!cmp_v) st <= S_IDLE;
        default: st <= S_IDLE;
      endcase
    end
  end
endmodule
