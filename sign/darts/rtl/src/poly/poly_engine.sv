// poly_engine: all mod-q polynomial work of DARTS.
//
// Arithmetic: every coefficient held in [0,q). 8 lanes of pe_mm (exact x*y*2^-32 mod q).
// Storage   : NB buffers of 64 words x 16 coeff x 18 bit (pe_buf). One read channel A, one read
//             channel B, one write port (registered), each buffer one access per cycle.
// Pipeline  : ISSUE(t: SRAM read, ROM read) -> OP(t+1: operand select, lane input regs)
//             -> M1 -> M2 -> M3 -> POST(t+5: add/sub, out regs) -> WB(t+6: word assembly,
//             write register / output FIFO) -> SRAM write (t+7).
// Command opcodes (cmd_op):
//   0 NOP | 1 LOAD d | 2 LOAD_NTT d (scratch b) | 3 NTT a (in place, scratch b)
//   4 BASEMUL_ACC d,a,flag (A on a_*; flag=1: d = A o a, else d += A o a; requires d != a)
//   5 BASEMUL d,a,b | 6 INTT_OUT a (scratch b; a and b destroyed) | 7 OUT a
//   8 NEG d,a | 9 ADD d,a,b | 10 SUB d,a,b | 11 FROMMONT d,a | 12 BASEINV d,a | 13 CLRFAIL
//   14 NTTP a,b (NTT of buffer a, ping-pong with b at full rate; result in b when the layer count is
//      odd (N=512), in a when it is even (N=1024); the other buffer is destroyed)
// Scratch / ping-pong operands must differ from the main operand (b != a, b != d).
// Loader (LOADOV): independent port ld_* writes N coefficients (inputs in [-q,q), one conditional +q)
// into buffer ld_buf in the layout LOAD leaves, concurrently with any command that does not use ld_buf.
module poly_engine #(parameter int NB = 5, parameter int FD = 5) (
  input  logic          clk,
  input  logic          rst_n,
  input  logic          abort,
  input  logic [1:0]    mode,
  input  logic          cmd_valid,
  output logic          cmd_ready,
  input  logic [3:0]    cmd_op,
  input  logic [2:0]    cmd_a, cmd_b, cmd_d,
  input  logic          cmd_flag,
  output logic          busy,
  output logic          inv_fail,
  input  logic          in_valid,
  output logic          in_ready,
  input  logic [127:0]  in_data,
  input  logic          a_valid,
  output logic          a_ready,
  input  logic [71:0]   a_data,
  output logic          out_valid,
  input  logic          out_ready,
  output logic [71:0]   out_data,
  // independent loader
  input  logic          ld_start,      // pulse, accepted when !ld_busy
  input  logic [2:0]    ld_buf,
  output logic          ld_busy,
  input  logic          ld_valid,
  output logic          ld_ready,
  input  logic [127:0]  ld_data        // 4 x int32 in [-q,q), coeff 4b+k at [32k+31:32k]
);
  `include "poly_tables.svh"

  // ------------------------------------------------------------------ constants / helpers
  localparam logic [3:0] OP_NOP = 0, OP_LOAD = 1, OP_LNTT = 2, OP_NTT = 3, OP_BMACC = 4, OP_BM = 5,
                         OP_INTT = 6, OP_OUT = 7, OP_NEG = 8, OP_ADD = 9, OP_SUB = 10, OP_FM = 11,
                         OP_BINV = 12, OP_CLRF = 13, OP_NTTP = 14;
  localparam logic [3:0] K_NONE = 0, K_LO = 1, K_HI = 2, K_W = 3, K_EW0 = 4, K_EW1 = 5, K_LD = 6,
                         K_SH = 7, K_SB = 8, K_BM = 9, K_BIM = 10, K_BIL = 11, K_BIS = 12;
  localparam logic [2:0] S_IDLE = 0, S_LOAD = 1, S_LAY = 2, S_BM = 3, S_EW = 4, S_STRM = 5, S_BI = 6,
                         S_DRAIN = 7;

  logic        q2;
  logic [17:0] QV;
  logic [6:0]  NW;      // words per polynomial (32 / 64)
  logic [3:0]  LGN;     // log2 N
  logic [10:0] NN;      // N
  assign q2  = (mode == 2'd2);
  assign QV  = q2 ? 18'd260609 : 18'd130817;
  assign NW  = q2 ? 7'd64 : 7'd32;
  assign LGN = q2 ? 4'd10 : 4'd9;
  assign NN  = q2 ? 11'd1024 : 11'd512;

  function automatic logic [17:0] madd(input logic [17:0] a, input logic [17:0] b, input logic [17:0] q);
    logic [18:0] s, t;
    s = {1'b0, a} + {1'b0, b}; t = s - {1'b0, q};
    return t[18] ? s[17:0] : t[17:0];
  endfunction
  function automatic logic [17:0] msub(input logic [17:0] a, input logic [17:0] b, input logic [17:0] q);
    logic [18:0] d;
    d = {1'b0, a} - {1'b0, b};
    return d[18] ? (d[17:0] + q) : d[17:0];
  endfunction
  // reduce S < 16q to [0,q)
  function automatic logic [17:0] red16(input logic [23:0] s, input logic h);
    logic [4:0] k; logic [23:0] r, t; logic [17:0] q;
    q = h ? 18'd260609 : 18'd130817;
    k = h ? s[22:18] : s[21:17];
    r = s - k * q;
    t = r - {6'd0, q};
    return t[23] ? r[17:0] : t[17:0];
  endfunction
  // matrix entry (< 2^18) to [0,q)
  function automatic logic [17:0] ared(input logic [17:0] a, input logic h);
    logic [18:0] t1, t2;
    t1 = {1'b0, a} - (h ? 19'd260609 : 19'd130817);
    t2 = {1'b0, a} - 19'd261634;                 // 2*130817 (only for q1)
    if (h) return t1[18] ? a : t1[17:0];
    else   return !t2[18] ? t2[17:0] : (!t1[18] ? t1[17:0] : a);
  endfunction

  typedef struct packed {
    logic        v;
    logic [3:0]  kind;
    logic [1:0]  sub;    // half / beat / psi
    logic        h1;     // K_LO: also do half 1 of the previous pair
    logic        rn;     // K_SB: read next hi word
    logic        gs;     // inverse (GS) butterfly / INTT stream
    logic        len4;
    logic        ph;     // stream phase (INTT: 0 = lower half, 1 = upper half)
    logic [2:0]  wbuf;
    logic [5:0]  wa0, wa1;
    logic        hf;     // half-word select (BM, BI)
    logic        acc;    // BM: accumulate into d
    logic [1:0]  eop;    // EW: 0 NEG 1 ADD 2 SUB 3 FROMMONT ; SB: 0 OUT 1 INTT
    logic [15:0] aux;    // SB: {7'b0, ep[1:0], grp[6:0]} ; BM: period ; BIM: ucode fields
  } uop_t;

  // ------------------------------------------------------------------ state
  logic [2:0]  st;
  logic [3:0]  c_op;
  logic [2:0]  c_a, c_b, c_d;
  logic        c_flag;
  // LOAD
  logic [7:0]  ld_cnt;
  // layers
  logic [3:0]  lg;
  logic        lgs, inpl, first;
  logic [2:0]  src, dst;
  logic [5:0]  cnt, prev_lo, prev_hi;
  logic [2:0]  sub;
  logic [3:0]  gap;   // idle cycles before the next layer / stream (last writes of the previous pass)
  // BM
  logic [6:0]  bp;
  logic [1:0]  bpsi;
  // EW
  logic [5:0]  ew_w;
  logic [1:0]  ew_s;
  // stream
  logic [6:0]  sg;
  logic [1:0]  sj;
  logic        s_needsh, s_wait, s_intt;
  logic [1:0]  s_ep;
  logic [2:0]  sbuf;
  // BI
  logic [5:0]  bi_w, bi_pc;
  logic        bi_h;
  logic [2:0]  bi_wait;

  // pipeline
  uop_t        u_op, u_m1, u_m2, u_m3, u_po, u_wb;
  uop_t        iss;
  logic [15:0] opk;     // one-hot of u_op.kind (registered decode, timing)
  // issue-side requests
  logic        rdA_v, rdB_vi;  logic [2:0] rdA_buf, rdB_bufi; logic [5:0] rdA_addr, rdB_addri;
  logic        rom_v;  logic [7:0] rom_i0, rom_i1;  logic rom_neg;
  // read data
  logic [287:0] rdata [NB];
  logic [287:0] rdA_d, rdB_d;
  logic [2:0]   rdA_sel_q, rdB_sel_q;
  logic         rdB_v;  logic [2:0] rdB_buf; logic [5:0] rdB_addr;
  // write register
  logic         wr_v;  logic [2:0] wr_buf; logic [5:0] wr_addr; logic [287:0] wr_data; logic [1:0] wr_hm;
  logic         pend_hi; logic [2:0] pend_buf; logic [5:0] pend_addr;
  // operand registers
  logic [15:0][17:0] opr_a, opr_b;
  logic [15:0][17:0] wh0;
  logic [7:0][17:0]  wh1;
  logic [127:0]      ldr;
  logic [7:0][17:0]  abuf;  logic [1:0] abuf_cnt;
  // twiddle ROM regs
  logic [17:0] zr_e, zr_o;  logic zsel_q, zneg_q;
  logic [17:0] z0, z1;
  // lanes
  logic [7:0][17:0] lx, ly, lb, lm, lbyp;
  logic [7:0][17:0] out0, out1;
  // basemul
  logic [5:0][17:0] pr0, pr1;
  // T / P values of a basemul block pair, stored unreduced (< 16q); red16 is applied after the
  // zeta-lane operand mux (timing: sum and reduction in separate cycles)
  logic [1:0][2:0][23:0] tpt;   // [blk][t]
  logic [1:0][3:0][23:0] tpp;   // [blk][k]
  logic [17:0] tpz;
  logic        zs_act; logic [1:0] zs_j;
  logic [5:0]  zs_wa; logic zs_hf, zs_acc; logic [2:0] zs_buf;
  typedef struct packed { logic v; logic [1:0] j; logic [5:0] wa; logic hf; logic acc; logic [2:0] buf_; } bz_t;
  bz_t bz_op, bz1, bz2, bz3, bz_po, bz_wb;
  // baseinv
  logic [1:0][3:0][17:0] bt;    // T0..T3 of lanes 0,1
  logic [17:0] bz_z;
  // output fifo
  logic [FD-1:0][71:0] fq;  logic [2:0] f_cnt;
  logic        rew_v; logic [6:0] rew_g;  logic grp_ok;


  logic pipe_idle;
  logic bi_fail;
  logic bi_wen0, bi_wen1;  logic [2:0] bi_dst;  logic [1:0][17:0] bi_res;
  assign pipe_idle = !(u_op.v | u_m1.v | u_m2.v | u_m3.v | u_po.v | u_wb.v | bz_op.v | bz1.v | bz2.v |
                       bz3.v | bz_po.v | bz_wb.v | zs_act | wr_v | pend_hi);

  assign cmd_ready = (st == S_IDLE);
  assign busy      = (st != S_IDLE) || (f_cnt != 3'd0);
  assign in_ready  = (st == S_LOAD);

  // a_* : 2-beat buffer, filled only during BASEMUL_ACC (N/4 beats), emptied at OP of psi 0.
  logic       abuf_pop;
  logic [8:0] a_rcv;
  logic [8:0] NQ;          // N/4 beats
  assign NQ       = q2 ? 9'd256 : 9'd128;
  // abuf_pop == (u_op is a psi-0 BASEMUL_ACC uop), registered from the issue stage (timing)
  assign a_ready  = (st == S_BM) && (c_op == OP_BMACC) && (a_rcv != NQ) &&
                    ((abuf_cnt != 2'd2) || abuf_pop);

  // ------------------------------------------------------------------ issue stage
  // next-state values
  logic [2:0]  n_st;
  logic [7:0]  n_ld_cnt;
  logic [3:0]  n_lg;  logic n_lgs, n_inpl, n_first; logic [3:0] n_gap;
  logic [2:0]  n_src, n_dst, n_sub;
  logic [5:0]  n_cnt, n_prev_lo, n_prev_hi;
  logic [6:0]  n_bp;  logic [1:0] n_bpsi;
  logic [5:0]  n_ew_w; logic [1:0] n_ew_s;
  logic [6:0]  n_sg;  logic [1:0] n_sj; logic n_needsh, n_wait; logic [1:0] n_ep; logic [2:0] n_sbuf;
  logic [5:0]  n_bi_w, n_bi_pc; logic n_bi_h; logic [2:0] n_bi_wait;
  logic        lay_end;
  logic [23:0] uc;
  logic [3:0]  ld_lg0;           // first layer log2(len) for forward NTT
  logic        nlay_odd;         // forward NTT layer count odd (N=512)
  assign ld_lg0   = LGN - 4'd1;
  assign nlay_odd = !q2;
  assign uc       = binv_uc(q2, bi_pc);

  // layer geometry
  logic [5:0] pdist, blk, lo_w, hi_w;
  logic [7:0] tw_ntt, tw_intt;
  always_comb begin
    pdist = 6'd1 << (lg - 4'd4);
    blk  = (lg >= 4'd4) ? (cnt >> (lg - 4'd4)) : cnt;
    lo_w = (blk << (lg - 4'd3)) | (cnt & (pdist - 6'd1));
    hi_w = lo_w + pdist;
    tw_ntt  = 8'((NN >> (lg + 4'd1)) + {5'd0, blk});
    tw_intt = 8'((NN >> lg) - 11'd1 - {5'd0, blk});
  end
  // stream geometry
  logic [5:0] s_lo, s_hi, s_hin;
  logic [6:0] sg1;
  always_comb begin
    s_lo  = sg[5:0] & (NW[6:1] - 6'd1);
    s_hi  = s_lo + NW[6:1];
    sg1   = sg + 7'd1;
    s_hin = (sg1[5:0] & (NW[6:1] - 6'd1)) + NW[6:1];
  end

  always_comb begin
    iss = '0;
    rdA_v = 1'b0; rdA_buf = '0; rdA_addr = '0;
    rdB_vi = 1'b0; rdB_bufi = '0; rdB_addri = '0;
    rom_v = 1'b0; rom_i0 = '0; rom_i1 = '0; rom_neg = 1'b0;
    n_st = st; n_ld_cnt = ld_cnt;
    n_lg = lg; n_lgs = lgs; n_inpl = inpl; n_first = first; n_gap = gap; n_src = src; n_dst = dst;
    n_sub = sub; n_cnt = cnt; n_prev_lo = prev_lo; n_prev_hi = prev_hi;
    n_bp = bp; n_bpsi = bpsi; n_ew_w = ew_w; n_ew_s = ew_s;
    n_sg = sg; n_sj = sj; n_needsh = s_needsh; n_wait = s_wait; n_ep = s_ep; n_sbuf = sbuf;
    n_bi_w = bi_w; n_bi_pc = bi_pc; n_bi_h = bi_h; n_bi_wait = bi_wait;
    lay_end = 1'b0;
    case (st)
      S_IDLE: begin
        if (cmd_valid) begin
          case (cmd_op)
            OP_LOAD:  begin n_st = S_LOAD; n_ld_cnt = '0; end
            OP_LNTT:  begin n_st = S_LOAD; n_ld_cnt = '0; end
            OP_NTT, OP_NTTP: begin n_st = S_LAY; end
            OP_BMACC, OP_BM: begin n_st = S_BM; n_bp = '0; n_bpsi = '0; end
            OP_INTT:  begin n_st = S_LAY; end
            OP_OUT:   begin n_st = S_STRM; end
            OP_NEG, OP_ADD, OP_SUB, OP_FM: begin n_st = S_EW; n_ew_w = '0; n_ew_s = '0; end
            OP_BINV:  begin n_st = S_BI; n_bi_w = '0; n_bi_h = 1'b0; n_bi_pc = '0; n_bi_wait = '0; end
            default:  n_st = S_DRAIN;
          endcase
          // layer setup
          n_cnt = '0; n_sub = '0; n_first = 1'b1; n_gap = '0;
          if (cmd_op == OP_INTT) begin
            n_lg = 4'd2; n_lgs = 1'b1; n_inpl = 1'b0; n_src = cmd_a; n_dst = cmd_b;
          end else begin
            n_lg = ld_lg0; n_lgs = 1'b0;
            if (cmd_op == OP_NTT) begin
              n_inpl = nlay_odd; n_src = cmd_a; n_dst = nlay_odd ? cmd_a : cmd_b;
            end else if (cmd_op == OP_NTTP) begin   // ping-pong from a: result in b (odd) / a (even)
              n_inpl = 1'b0; n_src = cmd_a; n_dst = cmd_b;
            end else begin   // LOAD_NTT: load into the buffer the layers start from
              n_inpl = 1'b0; n_src = nlay_odd ? cmd_b : cmd_d; n_dst = nlay_odd ? cmd_d : cmd_b;
            end
          end
          // stream setup (OUT)
          n_sg = '0; n_sj = '0; n_needsh = 1'b0; n_wait = 1'b0; n_sbuf = cmd_a;
        end
      end
      // ---------------------------------------------------------------- LOAD
      S_LOAD: begin
        if (in_valid) begin
          iss.v = 1'b1; iss.kind = K_LD; iss.sub = ld_cnt[1:0]; iss.wa0 = ld_cnt[7:2];
          iss.wbuf = (c_op == OP_LNTT) ? src : c_d;
          n_ld_cnt = ld_cnt + 8'd1;
          if ({1'b0, ld_cnt} == NQ - 9'd1) begin n_st = (c_op == OP_LNTT) ? S_LAY : S_DRAIN; n_gap = 4'd7; end
        end
      end
      // ---------------------------------------------------------------- NTT / INTT layers
      S_LAY: begin
        if (gap != 4'd0) n_gap = gap - 4'd1;
        else if (lg >= 4'd4) begin
          case (sub)
            3'd0: begin
              iss.v = 1'b1; iss.kind = K_LO; iss.h1 = !first; iss.wa0 = prev_lo; iss.wa1 = prev_hi;
              iss.wbuf = dst; iss.gs = lgs; iss.rn = 1'b1;
              rdA_v = 1'b1; rdA_buf = src; rdA_addr = lo_w;
              n_sub = 3'd1;
            end
            3'd1: begin
              iss.v = 1'b1; iss.kind = K_HI; iss.gs = lgs; iss.wbuf = dst; iss.wa0 = lo_w; iss.wa1 = hi_w;
              rdA_v = 1'b1; rdA_buf = src; rdA_addr = hi_w;
              rom_v = 1'b1; rom_i0 = lgs ? tw_intt : tw_ntt; rom_i1 = rom_i0; rom_neg = lgs;
              n_prev_lo = lo_w; n_prev_hi = hi_w; n_first = 1'b0;
              if (inpl) n_sub = 3'd2;
              else if ({1'b0, cnt} == NW[6:1] - 7'd1) n_sub = 3'd2;
              else begin n_sub = 3'd0; n_cnt = cnt + 6'd1; end
            end
            3'd2: begin
              iss.v = 1'b1; iss.kind = K_LO; iss.h1 = 1'b1; iss.wa0 = prev_lo; iss.wa1 = prev_hi;
              iss.wbuf = dst; iss.gs = lgs;
              if (inpl) n_sub = 3'd3;
              else lay_end = 1'b1;
            end
            3'd5: begin
              if ({1'b0, cnt} == NW[6:1] - 7'd1) lay_end = 1'b1;
              else begin n_sub = 3'd0; n_cnt = cnt + 6'd1; n_first = 1'b1; end
            end
            default: n_sub = sub + 3'd1;
          endcase
        end else begin
          iss.v = 1'b1; iss.kind = K_W; iss.gs = lgs; iss.len4 = (lg == 4'd2); iss.wbuf = dst; iss.wa0 = cnt;
          rdA_v = 1'b1; rdA_buf = src; rdA_addr = cnt;
          rom_v = 1'b1; rom_neg = lgs;
          if (lg == 4'd3) begin
            rom_i0 = lgs ? tw_intt : tw_ntt; rom_i1 = rom_i0;
          end else if (!lgs) begin
            rom_i0 = 8'(NN >> 3) + {1'b0, cnt, 1'b0}; rom_i1 = rom_i0 + 8'd1;
          end else begin
            rom_i0 = 8'(NN >> 2) - 8'd1 - {1'b0, cnt, 1'b0}; rom_i1 = rom_i0 - 8'd1;
          end
          n_cnt = cnt + 6'd1;
          if ({1'b0, cnt} == NW - 7'd1) lay_end = 1'b1;
        end
        if (lay_end) begin
          n_cnt = '0; n_sub = '0; n_first = 1'b1;
          if (inpl) begin n_inpl = 1'b0; n_dst = c_b; end
          else begin n_src = dst; n_dst = src; end
          n_gap = inpl ? 4'd5 : (lg >= 4'd4) ? 4'd8 : 4'd7;
          if (!lgs) begin
            if (lg == 4'd2) n_st = S_DRAIN;
            else n_lg = lg - 4'd1;
          end else begin
            if (lg == LGN - 4'd2) begin
              n_st = S_STRM; n_sbuf = dst; n_sg = '0; n_sj = '0; n_needsh = 1'b1; n_wait = 1'b0;
            end else n_lg = lg + 4'd1;
          end
        end
      end
      // ---------------------------------------------------------------- basemul
      S_BM: begin
        case (bpsi)
          2'd0: begin
            if ((c_op != OP_BMACC) || (abuf_cnt == 2'd2 && !abuf_pop)) begin
              iss.v = 1'b1; iss.kind = K_BM; iss.sub = 2'd0; iss.wbuf = c_d; iss.wa0 = bp[6:1]; iss.hf = bp[0];
              iss.acc = (c_op == OP_BMACC) && !c_flag; iss.eop = {1'b0, c_op == OP_BMACC};
              iss.aux = {9'd0, bp};
              rdA_v = 1'b1; rdA_buf = c_a; rdA_addr = bp[6:1];
              if (c_op == OP_BM) begin rdB_vi = 1'b1; rdB_bufi = c_b; rdB_addri = bp[6:1]; end
              n_bpsi = 2'd1;
            end
          end
          default: begin
            iss.v = 1'b1; iss.kind = K_BM; iss.sub = bpsi; iss.wbuf = c_d; iss.wa0 = bp[6:1]; iss.hf = bp[0];
            iss.acc = (c_op == OP_BMACC) && !c_flag; iss.eop = {1'b0, c_op == OP_BMACC};
            iss.aux = {9'd0, bp};
            if (bpsi == 2'd2) begin
              n_bpsi = 2'd0; n_bp = bp + 7'd1;
              if ({1'b0, bp} == {NW, 1'b0} - 8'd1) n_st = S_DRAIN;
            end else n_bpsi = 2'd2;
          end
        endcase
      end
      // ---------------------------------------------------------------- element-wise
      S_EW: begin
        case (ew_s)
          2'd0: begin
            iss.v = 1'b1; iss.kind = K_EW0; iss.wbuf = c_d; iss.wa0 = ew_w;
            iss.eop = (c_op == OP_NEG) ? 2'd0 : (c_op == OP_ADD) ? 2'd1 : (c_op == OP_SUB) ? 2'd2 : 2'd3;
            rdA_v = 1'b1; rdA_buf = c_a; rdA_addr = ew_w;
            if (c_op == OP_ADD || c_op == OP_SUB) begin rdB_vi = 1'b1; rdB_bufi = c_b; rdB_addri = ew_w; end
            n_ew_s = 2'd1;
          end
          2'd1: begin
            iss.v = 1'b1; iss.kind = K_EW1; iss.wbuf = c_d; iss.wa0 = ew_w;
            iss.eop = (c_op == OP_NEG) ? 2'd0 : (c_op == OP_ADD) ? 2'd1 : (c_op == OP_SUB) ? 2'd2 : 2'd3;
            n_ew_s = 2'd2;
          end
          default: begin
            n_ew_s = 2'd0; n_ew_w = ew_w + 6'd1;
            if ({1'b0, ew_w} == NW - 7'd1) n_st = S_DRAIN;
          end
        endcase
      end
      // ---------------------------------------------------------------- output streams
      S_STRM: begin
        if (gap != 4'd0) n_gap = gap - 4'd1;
        else if (rew_v) begin
          n_sg = rew_g; n_sj = '0; n_needsh = s_intt; n_ep = s_ep + 2'd1; n_wait = 1'b1;
        end else if (s_wait) begin
          if (f_cnt <= 3'd1) n_wait = 1'b0;
        end else if (sg != NW) begin
          if (s_needsh) begin
            iss.v = 1'b1; iss.kind = K_SH;
            rdA_v = 1'b1; rdA_buf = sbuf; rdA_addr = s_hi;
            n_needsh = 1'b0;
          end else begin
            iss.v = 1'b1; iss.kind = K_SB; iss.sub = sj; iss.gs = s_intt; iss.ph = sg[6:0] >= {1'b0, NW[6:1]};
            iss.eop = {1'b0, s_intt}; iss.aux = {7'd0, s_ep, sg};
            if (sj == 2'd0) begin
              rdA_v = 1'b1; rdA_buf = sbuf; rdA_addr = s_intt ? s_lo : sg[5:0];
            end
            if (sj == 2'd3 && s_intt && sg1 != NW) begin
              iss.rn = 1'b1; rdA_v = 1'b1; rdA_buf = sbuf; rdA_addr = s_hin;
            end
            n_sj = sj + 2'd1;
            if (sj == 2'd3) n_sg = sg1;
          end
        end else if (pipe_idle) n_st = S_IDLE;
      end
      // ---------------------------------------------------------------- BASEINV micro-program
      S_BI: begin
        if (bi_wait != 3'd0) n_bi_wait = bi_wait - 3'd1;
        else begin
          case (uc[23:22])
            2'd0: begin
              iss.v = 1'b1; iss.kind = K_BIM; iss.aux = uc[21:6];
              n_bi_pc = bi_pc + 6'd1; n_bi_wait = uc[5:3];
            end
            2'd1: begin
              iss.v = 1'b1; iss.kind = K_BIL; iss.hf = bi_h;
              rdA_v = 1'b1; rdA_buf = c_a; rdA_addr = bi_w;
              rom_v = 1'b1; rom_i0 = 8'(NN >> 3) + {1'b0, bi_w, bi_h}; rom_i1 = rom_i0;
              n_bi_pc = bi_pc + 6'd1; n_bi_wait = uc[5:3];
            end
            2'd2: begin
              iss.v = 1'b1; iss.kind = K_BIS; iss.wbuf = c_d; iss.wa0 = bi_w; iss.hf = bi_h;
              n_bi_pc = bi_pc + 6'd1; n_bi_wait = uc[5:3];
            end
            default: begin   // END of group
              n_bi_pc = '0; n_bi_h = !bi_h; n_bi_wait = 3'd1;
              if (bi_h) begin
                n_bi_w = bi_w + 6'd1;
                if ({1'b0, bi_w} == NW - 7'd1) n_st = S_DRAIN;
              end
            end
          endcase
        end
      end
      S_DRAIN: if (pipe_idle) n_st = S_IDLE;
      default: n_st = S_IDLE;
    endcase
  end

  // ------------------------------------------------------------------ control state registers
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st <= S_IDLE; c_op <= '0; c_a <= '0; c_b <= '0; c_d <= '0; c_flag <= 1'b0;
      ld_cnt <= '0; lg <= '0; lgs <= 1'b0; inpl <= 1'b0; first <= 1'b1; gap <= '0; src <= '0; dst <= '0;
      sub <= '0; cnt <= '0; prev_lo <= '0; prev_hi <= '0; bp <= '0; bpsi <= '0; ew_w <= '0; ew_s <= '0;
      sg <= '0; sj <= '0; s_needsh <= 1'b0; s_wait <= 1'b0; s_ep <= '0; sbuf <= '0; s_intt <= 1'b0;
      bi_w <= '0; bi_pc <= '0; bi_h <= 1'b0; bi_wait <= '0;
      u_op <= '0; u_m1 <= '0; u_m2 <= '0; u_m3 <= '0; u_po <= '0; u_wb <= '0;
      opk <= 16'd1; abuf_pop <= 1'b0;
      inv_fail <= 1'b0;
    end else if (abort) begin
      st <= S_IDLE; s_wait <= 1'b0; gap <= '0;
      u_op <= '0; u_m1 <= '0; u_m2 <= '0; u_m3 <= '0; u_po <= '0; u_wb <= '0;
      opk <= 16'd1; abuf_pop <= 1'b0;
      inv_fail <= 1'b0;
    end else begin
      st <= n_st; ld_cnt <= n_ld_cnt;
      lg <= n_lg; lgs <= n_lgs; inpl <= n_inpl; first <= n_first; gap <= n_gap; src <= n_src; dst <= n_dst;
      sub <= n_sub; cnt <= n_cnt; prev_lo <= n_prev_lo; prev_hi <= n_prev_hi;
      bp <= n_bp; bpsi <= n_bpsi; ew_w <= n_ew_w; ew_s <= n_ew_s;
      sg <= n_sg; sj <= n_sj; s_needsh <= n_needsh; s_wait <= n_wait; s_ep <= n_ep; sbuf <= n_sbuf;
      bi_w <= n_bi_w; bi_pc <= n_bi_pc; bi_h <= n_bi_h; bi_wait <= n_bi_wait;
      if (st == S_IDLE && cmd_valid) begin
        c_op <= cmd_op; c_a <= cmd_a; c_b <= cmd_b; c_d <= cmd_d; c_flag <= cmd_flag;
        s_intt <= (cmd_op == OP_INTT);
      end
      opk <= 16'd1 << iss.kind;
      abuf_pop <= iss.v && (iss.kind == K_BM) && (iss.sub == 2'd0) && iss.eop[0];
      u_op <= iss; u_m1 <= u_op; u_m2 <= u_m1; u_m3 <= u_m2; u_po <= u_m3; u_wb <= u_po;
      if (st == S_IDLE && cmd_valid && (cmd_op == OP_BINV || cmd_op == OP_CLRF)) inv_fail <= 1'b0;
      else if (bi_fail) inv_fail <= 1'b1;
    end
  end

  // ------------------------------------------------------------------ buffers
  logic acc_rd;
  assign acc_rd   = bz_wb.v && (bz_wb.j == 2'd1) && bz_wb.acc;
  assign rdB_v    = rdB_vi | acc_rd;
  assign rdB_buf  = acc_rd ? bz_wb.buf_ : rdB_bufi;
  assign rdB_addr = acc_rd ? bz_wb.wa   : rdB_addri;
  // loader write register (declared here, driven in the loader section below)
  logic        l_wv;  logic [2:0] l_b;  logic [5:0] l_waddr;  logic [1:0] l_whm;
  logic [7:0][17:0] l_wd;
  generate
    for (genvar i = 0; i < NB; i++) begin : g_buf
      logic hA, hB, hW, hL;
      assign hA = rdA_v && (rdA_buf == 3'(i));
      assign hB = rdB_v && (rdB_buf == 3'(i));
      assign hW = wr_v  && (wr_buf  == 3'(i));
      assign hL = l_wv  && (l_b     == 3'(i));   // loader half-word write (never shares a buffer)
      pe_buf u_buf (.clk(clk), .ce(hA | hB | hW | hL), .we(hW | hL),
                    .addr(hL ? l_waddr : hW ? wr_addr : hA ? rdA_addr : rdB_addr),
                    .wdata(hL ? {l_wd, l_wd} : wr_data), .hm(hL ? l_whm : wr_hm), .rdata(rdata[i]));
`ifndef SYNTHESIS
      always_ff @(posedge clk) if (rst_n && !abort) begin
        if (hW && (hA || hB)) $error("poly_engine: read/write conflict on buffer %0d", i);
        if (hA && hB && rdA_addr != rdB_addr) $error("poly_engine: A/B read conflict on buffer %0d", i);
        if (hL && (hA || hB || hW)) $error("poly_engine: loader / command conflict on buffer %0d", i);
      end
`endif
    end
  endgenerate
  always_ff @(posedge clk) begin rdA_sel_q <= rdA_buf; rdB_sel_q <= rdB_buf; end
  assign rdA_d = rdata[rdA_sel_q];
  assign rdB_d = rdata[rdB_sel_q];
  logic [15:0][17:0] rA, rB;
  assign rA = rdA_d;
  assign rB = rdB_d;

  // ------------------------------------------------------------------ twiddle ROM
  logic       rom_go;  logic [7:0] rom_a0, rom_a1;  logic rom_ng;
  logic [6:0] rom_ea, rom_oa;
  always_comb begin
    rom_go = rom_v; rom_a0 = rom_i0; rom_a1 = rom_i1; rom_ng = rom_neg;
    if (u_m3.v && u_m3.kind == K_BM && u_m3.sub == 2'd2) begin
      rom_go = 1'b1; rom_a0 = 8'(NN >> 3) + {1'b0, u_m3.aux[6:0]}; rom_a1 = rom_a0; rom_ng = 1'b0;
    end
    rom_ea = rom_a0[0] ? rom_a1[7:1] : rom_a0[7:1];
    rom_oa = rom_a0[0] ? rom_a0[7:1] : rom_a1[7:1];
  end
  always_ff @(posedge clk) if (rom_go) begin
    zr_e <= zrom_e(q2, rom_ea); zr_o <= zrom_o(q2, rom_oa); zsel_q <= rom_a0[0]; zneg_q <= rom_ng;
  end
  always_comb begin
    logic [17:0] v0, v1;
    v0 = zsel_q ? zr_o : zr_e;  v1 = zsel_q ? zr_e : zr_o;
    z0 = zneg_q ? QV - v0 : v0;  z1 = zneg_q ? QV - v1 : v1;
  end

  // ------------------------------------------------------------------ OP stage
  function automatic logic [17:0] bm_e(input logic [3:0][17:0] c, input logic [3:0] t, input logic [17:0] q);
    logic [17:0] s02, s13;
    s02 = madd(c[0], c[2], q); s13 = madd(c[1], c[3], q);
    case (t)
      4'd0: return c[0];
      4'd1: return c[1];
      4'd2: return madd(c[0], c[1], q);
      4'd3: return c[2];
      4'd4: return c[3];
      4'd5: return madd(c[2], c[3], q);
      4'd6: return s02;
      4'd7: return s13;
      default: return madd(s02, s13, q);
    endcase
  endfunction
  function automatic logic [17:0] bi_r(input logic [15:0][17:0] oa, input logic [1:0][3:0][17:0] t,
                                       input logic l, input logic [3:0] code, input logic [17:0] z,
                                       input logic [17:0] q);
    case (code)
      4'd0, 4'd1, 4'd2, 4'd3: return oa[{l, code[1:0]}];
      4'd4, 4'd5, 4'd6, 4'd7: return t[l][code[1:0]];
      4'd8: return l ? q - z : z;
      default: return 18'd1;
    endcase
  endfunction

  // basemul blocks (V side / W side), 2 blocks x 4: from the SRAM word (sub 0) or the operand regs
  logic [7:0][17:0] bv0, bw0, bvr, bwr;
  always_comb begin
    for (int i = 0; i < 8; i++) begin
      bv0[i] = rA[{u_op.hf, 3'(i)}];
      bw0[i] = u_op.eop[0] ? abuf[i] : rB[{u_op.hf, 3'(i)}];
      bvr[i] = opr_a[i];
      bwr[i] = opr_b[i];
    end
  end
  function automatic logic [17:0] bm_e1(input logic [3:0][17:0] c, input logic [2:0] t);
    case (t)
      3'd0: return c[0];
      3'd1: return c[1];
      3'd2: return madd(c[0], c[1], QV);
      3'd3: return c[2];
      3'd4: return c[3];
      default: return madd(c[2], c[3], QV);
    endcase
  endfunction

  always_comb begin
    for (int l = 0; l < 8; l++) begin
      logic [17:0] ua, ub, sm, df, zz;
      logic [3:0]  s4;
      logic        bk; logic [3:0] bt_;
      ua = '0; ub = '0; lx[l] = '0; ly[l] = '0; lb[l] = '0;
      s4 = (l < 4) ? 4'(l) : 4'(l + 4);
      case (1'b1)
        opk[K_HI]:  begin ua = opr_a[l]; ub = rA[l]; end
        opk[K_LO]:  begin ua = opr_a[8 + l]; ub = opr_b[8 + l]; end
        opk[K_W]:   begin
                 if (u_op.len4) begin ua = rA[s4]; ub = rA[s4 + 4'd4]; end
                 else begin ua = rA[l]; ub = rA[8 + l]; end
               end
        opk[K_EW0]: begin ua = rA[l]; ub = rB[l]; end
        opk[K_EW1]: begin ua = opr_a[8 + l]; ub = opr_b[8 + l]; end
        opk[K_SB]:  if (l < 4) begin
                 ua = (u_op.sub == 2'd0) ? rA[l] : opr_a[{u_op.sub, 2'(l)}];
                 ub = opr_b[{u_op.sub, 2'(l)}];
               end
        default: ;
      endcase
      sm = madd(ua, ub, QV);
      df = msub(ua, ub, QV);
      zz = (opk[K_W] && u_op.len4 && l >= 4) ? z1 : z0;
      case (1'b1)
        opk[K_HI], opk[K_LO], opk[K_W]: begin
          if (!u_op.gs) begin lx[l] = ub; ly[l] = zz; lb[l] = ua; end
          else begin lx[l] = df; ly[l] = zz; lb[l] = sm; end
        end
        opk[K_EW0], opk[K_EW1]: begin
          case (u_op.eop)
            2'd0: lb[l] = msub(18'd0, ua, QV);
            2'd1: lb[l] = sm;
            2'd2: lb[l] = df;
            default: begin lx[l] = ua; ly[l] = k_montsq(q2); end
          endcase
        end
        opk[K_LD]: begin
          if (l < 4) begin
            logic [15:0] xh;
            xh = ldr[32*l + 16 +: 16];
            lx[l] = xh[15] ? (QV - {2'd0, 16'(~xh + 16'd1)}) : {2'd0, xh};
            ly[l] = k_c1(q2);
          end else begin
            lx[l] = {2'd0, ldr[32*(l-4) +: 16]};
            ly[l] = k_c2(q2);
          end
        end
        opk[K_SB]: if (l < 4) begin
          if (!u_op.gs) lb[l] = ua;
          else begin lx[l] = u_op.ph ? df : sm; ly[l] = u_op.ph ? k_cf(q2) : k_f(q2); end
        end
        opk[K_BM]: if (l < 6) begin
          case (u_op.sub)
            2'd0: begin bk = 1'b0; bt_ = 4'(l); end
            2'd1: begin bk = (l >= 3); bt_ = (l < 3) ? 4'(6 + l) : 4'(l - 3); end
            default: begin bk = 1'b1; bt_ = 4'(3 + l); end
          endcase
          // sub 0 reads the SRAM word directly and needs at most one madd (timing); subs 1/2 use
          // the operand registers and may need two levels
          if (u_op.sub == 2'd0) begin
            lx[l] = bm_e1(bv0[3:0], 3'(l));
            ly[l] = bm_e1(bw0[3:0], 3'(l));
          end else begin
            lx[l] = bm_e(bk ? bvr[7:4] : bvr[3:0], bt_, QV);
            ly[l] = bm_e(bk ? bwr[7:4] : bwr[3:0], bt_, QV);
          end
        end
        opk[K_BIM]: if (l < 2) begin
          lx[l] = bi_r(opr_a, bt, l[0], {1'b0, u_op.aux[12:10]}, bz_z, QV);
          ly[l] = bi_r(opr_a, bt, l[0], u_op.aux[9:6], bz_z, QV);
        end
        default: ;
      endcase
      // basemul zeta lanes (driven by the zeta sequencer, independent of the uop in OP)
      if (zs_act) begin
        if (l == 6) begin
          lx[l] = red16((zs_j == 2'd0) ? tpt[0][0] : (zs_j == 2'd1) ? tpt[0][2] : tpt[1][1], q2);
          lb[l] = red16((zs_j == 2'd0) ? tpp[0][0] : (zs_j == 2'd1) ? tpp[0][2] : tpp[1][1], q2);
          ly[l] = tpz;
        end
        if (l == 7) begin
          lx[l] = red16((zs_j == 2'd0) ? tpt[0][1] : (zs_j == 2'd1) ? tpt[1][0] : tpt[1][2], q2);
          lb[l] = red16((zs_j == 2'd0) ? tpp[0][1] : (zs_j == 2'd1) ? tpp[1][0] : tpp[1][2], q2);
          ly[l] = tpz;
        end
        if (l < 2 && zs_j == 2'd0) lb[l] = red16(tpp[l][3], q2);
      end
    end
  end

  generate
    for (genvar l = 0; l < 8; l++) begin : g_lane
      pe_mm u_mm (.clk(clk), .q2(q2), .x_in(lx[l]), .y_in(ly[l]), .b_in(lb[l]), .m(lm[l]), .byp(lbyp[l]));
    end
  endgenerate

  // operand registers, input registers (datapath, no reset)
  always_ff @(posedge clk) begin
    if (iss.v && iss.kind == K_LD) ldr <= in_data;
    if (u_op.v) begin
      case (u_op.kind)
        K_LO:  if (u_op.rn) opr_a <= rA;
        K_HI:  for (int i = 8; i < 16; i++) opr_b[i] <= rA[i];
        K_EW0: for (int i = 8; i < 16; i++) begin opr_a[i] <= rA[i]; opr_b[i] <= rB[i]; end
        K_SH:  opr_b <= rA;
        K_SB:  begin
                 if (u_op.sub == 2'd0) opr_a <= rA;
                 if (u_op.rn) opr_b <= rA;
               end
        K_BM:  if (u_op.sub == 2'd0) for (int i = 0; i < 8; i++) begin opr_a[i] <= bv0[i]; opr_b[i] <= bw0[i]; end
        K_BIL: begin
                 for (int i = 0; i < 8; i++) opr_a[i] <= rA[{u_op.hf, 3'(i)}];
                 bz_z <= z0;
               end
        default: ;
      endcase
    end
    if (bi_wen0 && !bi_dst[2]) opr_a[{1'b0, bi_dst[1:0]}] <= bi_res[0];
    if (bi_wen1 && !bi_dst[2]) opr_a[{1'b1, bi_dst[1:0]}] <= bi_res[1];
    if (bi_wen0 &&  bi_dst[2]) bt[0][bi_dst[1:0]] <= bi_res[0];
    if (bi_wen1 &&  bi_dst[2]) bt[1][bi_dst[1:0]] <= bi_res[1];
  end

  // ------------------------------------------------------------------ POST stage
  logic [7:0][17:0] o0n, o1n;
  logic [1:0][2:0][23:0] tpt_n;
  logic [1:0][3:0][23:0] tpp_n;
  always_comb begin
    logic [17:0] lo0, lo2, lo1p, hi0, hi2, hi1p, mid0, mid2, mid1p;
    logic [23:0] q2x, q4x;
    o0n = out0; o1n = out1;
    bi_wen0 = 1'b0; bi_wen1 = 1'b0; bi_dst = u_po.aux[15:13]; bi_res = '0; bi_fail = 1'b0;
    for (int l = 0; l < 8; l++) begin
      case (u_po.kind)
        K_HI, K_LO, K_W: begin
          if (!u_po.gs) begin o0n[l] = madd(lbyp[l], lm[l], QV); o1n[l] = msub(lbyp[l], lm[l], QV); end
          else begin o0n[l] = lbyp[l]; o1n[l] = lm[l]; end
        end
        K_EW0, K_EW1: o0n[l] = (u_po.eop == 2'd3) ? lm[l] : lbyp[l];
        K_LD:  if (l < 4) o0n[l] = madd(lm[l], lm[l + 4], QV);
        K_SB:  o0n[l] = u_po.gs ? lm[l] : lbyp[l];
        default: ;
      endcase
    end
    // basemul zeta lanes
    if (bz_po.v) begin
      o0n[6] = (bz_po.j == 2'd2) ? msub(lbyp[6], lm[6], QV) : madd(lbyp[6], lm[6], QV);
      o0n[7] = (bz_po.j == 2'd0) ? madd(lbyp[7], lm[7], QV) : msub(lbyp[7], lm[7], QV);
      if (bz_po.j == 2'd0) begin o1n[0] = lbyp[0]; o1n[1] = lbyp[1]; end
    end
    // baseinv lanes 0,1
    if (u_po.v && u_po.kind == K_BIM) begin
      for (int l = 0; l < 2; l++) begin
        logic [17:0] rp;
        rp = bi_r(opr_a, bt, l[0], {1'b0, u_po.aux[3:1]}, bz_z, QV);
        case (u_po.aux[5:4])
          2'd0: bi_res[l] = lm[l];
          2'd1: bi_res[l] = madd(rp, lm[l], QV);
          2'd2: bi_res[l] = msub(rp, lm[l], QV);
          default: bi_res[l] = msub(lm[l], rp, QV);
        endcase
        if (u_po.aux[0] && bi_res[l] == 18'd0) bi_fail = 1'b1;
      end
      bi_wen0 = 1'b1; bi_wen1 = 1'b1;
    end
    // basemul T / P values of the period (psi 2 results are in the lanes now)
    q2x = {6'd0, QV, 1'b0}; q4x = {5'd0, QV, 2'b0};
    for (int b = 0; b < 2; b++) begin
      if (b == 0) begin
        lo0 = pr0[0]; lo2 = pr0[1]; lo1p = pr0[2]; hi0 = pr0[3]; hi2 = pr0[4]; hi1p = pr0[5];
        mid0 = pr1[0]; mid2 = pr1[1]; mid1p = pr1[2];
      end else begin
        lo0 = pr1[3]; lo2 = pr1[4]; lo1p = pr1[5]; hi0 = lm[0]; hi2 = lm[1]; hi1p = lm[2];
        mid0 = lm[3]; mid2 = lm[4]; mid1p = lm[5];
      end
      tpt_n[b][0] = (24'(hi0) + 24'(mid2) + q2x - 24'(lo2) - 24'(hi2));
      tpt_n[b][1] = (24'(hi1p) + q2x - 24'(hi0) - 24'(hi2));
      tpt_n[b][2] = 24'(hi2);
      tpp_n[b][0] = 24'(lo0);
      tpp_n[b][1] = (24'(lo1p) + q2x - 24'(lo0) - 24'(lo2));
      tpp_n[b][2] = (24'(lo2) + 24'(mid0) + q2x - 24'(lo0) - 24'(hi0));
      tpp_n[b][3] = (24'(mid1p) + 24'(lo0) + 24'(lo2) + 24'(hi0) + 24'(hi2) + q4x
                          - 24'(mid0) - 24'(mid2) - 24'(lo1p) - 24'(hi1p));
    end
  end

  logic bm_po;
  assign bm_po = u_po.v && u_po.kind == K_BM;
  always_ff @(posedge clk) begin
    out0 <= o0n; out1 <= o1n;
    if (bm_po && u_po.sub == 2'd0) for (int k = 0; k < 6; k++) pr0[k] <= lm[k];
    if (bm_po && u_po.sub == 2'd1) for (int k = 0; k < 6; k++) pr1[k] <= lm[k];
    if (bm_po && u_po.sub == 2'd2) begin tpt <= tpt_n; tpp <= tpp_n; tpz <= z0; end
  end
  // zeta sequencer (= OP stage of the basemul zeta items) and its control pipeline
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      zs_act <= 1'b0; zs_j <= '0; zs_wa <= '0; zs_hf <= 1'b0; zs_acc <= 1'b0; zs_buf <= '0;
      bz1 <= '0; bz2 <= '0; bz3 <= '0; bz_po <= '0; bz_wb <= '0;
    end else if (abort) begin
      zs_act <= 1'b0; bz1 <= '0; bz2 <= '0; bz3 <= '0; bz_po <= '0; bz_wb <= '0;
    end else begin
      if (bm_po && u_po.sub == 2'd2) begin
        zs_act <= 1'b1; zs_j <= '0; zs_wa <= u_po.wa0; zs_hf <= u_po.hf; zs_acc <= u_po.acc; zs_buf <= u_po.wbuf;
      end else if (zs_act) begin
        zs_j <= zs_j + 2'd1;
        if (zs_j == 2'd2) zs_act <= 1'b0;
      end
      bz1 <= bz_op; bz2 <= bz1; bz3 <= bz2; bz_po <= bz3; bz_wb <= bz_po;
    end
  end
  assign bz_op = {zs_act, zs_j, zs_wa, zs_hf, zs_acc, zs_buf};

  // ------------------------------------------------------------------ WB stage
  logic        wr_n_v;  logic [2:0] wr_n_buf; logic [5:0] wr_n_addr; logic [15:0][17:0] wr_n_d; logic [1:0] wr_n_hm;
  logic        f_push;  logic [71:0] f_din;  logic f_pop;
  logic        rew_n;   logic grp_ok_n;
  logic [2:0]  f_free;
  assign f_pop  = out_valid && out_ready;
  assign f_free = 3'(FD) - f_cnt + {2'd0, f_pop};
  always_comb begin
    logic [7:0][17:0] r8;
    wr_n_v = 1'b0; wr_n_buf = u_wb.wbuf; wr_n_addr = u_wb.wa0; wr_n_d = '0; wr_n_hm = 2'b11;
    f_push = 1'b0; f_din = {out0[3], out0[2], out0[1], out0[0]};
    rew_n = 1'b0; grp_ok_n = grp_ok;
    r8 = '0;
    if (u_wb.v) begin
      case (u_wb.kind)
        K_LO: if (u_wb.h1) begin
          wr_n_v = 1'b1;
          for (int i = 0; i < 8; i++) begin wr_n_d[i] = wh0[i]; wr_n_d[8 + i] = out0[i]; end
        end
        K_W: begin
          wr_n_v = 1'b1;
          for (int l = 0; l < 8; l++) begin
            if (u_wb.len4) begin
              wr_n_d[(l < 4) ? l : l + 4] = out0[l]; wr_n_d[(l < 4) ? l + 4 : l + 8] = out1[l];
            end else begin
              wr_n_d[l] = out0[l]; wr_n_d[l + 8] = out1[l];
            end
          end
        end
        K_EW1: begin
          wr_n_v = 1'b1;
          for (int i = 0; i < 8; i++) begin wr_n_d[i] = wh0[i]; wr_n_d[8 + i] = out0[i]; end
        end
        K_LD: if (u_wb.sub == 2'd3) begin
          wr_n_v = 1'b1;
          for (int i = 0; i < 12; i++) wr_n_d[i] = wh0[i];
          for (int i = 0; i < 4; i++) wr_n_d[12 + i] = out0[i];
        end
        K_SB: if (u_wb.aux[8:7] == s_ep && !rew_v) begin
          if (u_wb.sub == 2'd0) begin
            if (f_free >= 3'd4) begin f_push = 1'b1; grp_ok_n = 1'b1; end
            else begin rew_n = 1'b1; grp_ok_n = 1'b0; end
          end else if (grp_ok) f_push = 1'b1;
        end
        default: ;
      endcase
    end
    if (pend_hi) begin
      wr_n_v = 1'b1; wr_n_buf = pend_buf; wr_n_addr = pend_addr; wr_n_hm = 2'b11;
      for (int i = 0; i < 8; i++) begin wr_n_d[i] = wh0[8 + i]; wr_n_d[8 + i] = wh1[i]; end
    end
    if (bz_wb.v && bz_wb.j == 2'd2) begin
      r8 = {wh1[7], out0[7], out0[6], wh1[4], wh1[3], wh1[2], wh1[1], wh1[0]};
      for (int i = 0; i < 8; i++) begin
        if (bz_wb.acc) r8[i] = madd(r8[i], rB[{bz_wb.hf, 3'(i)}], QV);
        wr_n_d[{bz_wb.hf, 3'(i)}] = r8[i];
      end
      wr_n_v = 1'b1; wr_n_buf = bz_wb.buf_; wr_n_addr = bz_wb.wa; wr_n_hm = bz_wb.hf ? 2'b10 : 2'b01;
    end
    if (u_op.v && u_op.kind == K_BIS) begin
      wr_n_v = 1'b1; wr_n_buf = u_op.wbuf; wr_n_addr = u_op.wa0; wr_n_hm = u_op.hf ? 2'b10 : 2'b01;
      for (int l = 0; l < 2; l++) begin
        wr_n_d[{u_op.hf, l[0], 2'd0}] = bt[l][2];
        wr_n_d[{u_op.hf, l[0], 2'd1}] = bt[l][0];
        wr_n_d[{u_op.hf, l[0], 2'd2}] = opr_a[{l[0], 2'd2}];
        wr_n_d[{u_op.hf, l[0], 2'd3}] = opr_a[{l[0], 2'd3}];
      end
    end
  end
`ifndef SYNTHESIS
  always_ff @(posedge clk) if (rst_n && !abort) begin
    if (pend_hi && u_wb.v && ((u_wb.kind == K_LO && u_wb.h1) || u_wb.kind == K_W || u_wb.kind == K_EW1 ||
        (u_wb.kind == K_LD && u_wb.sub == 2'd3))) $error("poly_engine: write port conflict (pend)");
    if (bz_wb.v && bz_wb.j == 2'd2 && (pend_hi || (u_op.v && u_op.kind == K_BIS))) $error("poly_engine: write port conflict (bm)");
    if (acc_rd && rdB_vi) $error("poly_engine: rdB conflict");
  end
`endif

  always_ff @(posedge clk) begin   // datapath holding registers
    if (u_wb.v) begin
      case (u_wb.kind)
        K_HI:  for (int i = 0; i < 8; i++) begin wh0[i] <= out0[i]; wh0[8 + i] <= out1[i]; end
        K_LO:  if (u_wb.h1) for (int i = 0; i < 8; i++) wh1[i] <= out1[i];
        K_EW0: for (int i = 0; i < 8; i++) wh0[i] <= out0[i];
        K_LD:  if (u_wb.sub != 2'd3) for (int i = 0; i < 4; i++) wh0[{u_wb.sub, 2'(i)}] <= out0[i];
        default: ;
      endcase
    end
    if (bz_wb.v && bz_wb.j == 2'd0) begin wh1[0] <= out0[6]; wh1[1] <= out0[7]; wh1[3] <= out1[0]; wh1[7] <= out1[1]; end
    if (bz_wb.v && bz_wb.j == 2'd1) begin wh1[2] <= out0[6]; wh1[4] <= out0[7]; end
    wr_buf <= wr_n_buf; wr_addr <= wr_n_addr; wr_data <= wr_n_d; wr_hm <= wr_n_hm;
  end
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      wr_v <= 1'b0; pend_hi <= 1'b0; pend_buf <= '0; pend_addr <= '0; rew_v <= 1'b0; rew_g <= '0; grp_ok <= 1'b0;
      f_cnt <= '0; abuf_cnt <= '0; a_rcv <= '0;
    end else if (abort) begin
      wr_v <= 1'b0; pend_hi <= 1'b0; rew_v <= 1'b0; grp_ok <= 1'b0; f_cnt <= '0; abuf_cnt <= '0; a_rcv <= '0;
    end else begin
      wr_v    <= wr_n_v;
      pend_hi <= u_wb.v && u_wb.kind == K_LO && u_wb.h1;
      if (u_wb.v && u_wb.kind == K_LO && u_wb.h1) begin pend_buf <= u_wb.wbuf; pend_addr <= u_wb.wa1; end
      rew_v <= rew_n; grp_ok <= grp_ok_n;
      if (rew_n) rew_g <= u_wb.aux[6:0];
      f_cnt <= f_cnt + {2'd0, f_push} - {2'd0, f_pop};
      // a_* buffer
      if (st == S_IDLE && cmd_valid) begin abuf_cnt <= '0; a_rcv <= '0; end
      else begin
        if (a_valid && a_ready) a_rcv <= a_rcv + 9'd1;
        if (abuf_pop) abuf_cnt <= (a_valid && a_ready) ? 2'd1 : 2'd0;
        else if (a_valid && a_ready) abuf_cnt <= abuf_cnt + 2'd1;
      end
    end
  end
  // FIFO storage and a_* data (datapath)
  logic [1:0] ab_wi;
  assign ab_wi = abuf_pop ? 2'd0 : abuf_cnt;
  always_ff @(posedge clk) begin
    if (f_pop) for (int i = 0; i < FD - 1; i++) fq[i] <= fq[i + 1];
    if (f_push) fq[f_cnt - {2'd0, f_pop}] <= f_din;
    if (a_valid && a_ready)
      for (int i = 0; i < 4; i++) abuf[{ab_wi[0], 2'(i)}] <= ared(a_data[18*i +: 18], q2);
  end
  assign out_valid = (f_cnt != 3'd0);
  assign out_data  = fq[0];
  // ------------------------------------------------------------------ independent loader (LOADOV)
  // ld_start (when !ld_busy) selects buffer ld_buf; exactly N/4 beats follow on ld_* (1 beat/cycle,
  // valid gaps allowed). Pipeline: IN (input register) -> RED (conditional +q, pair two beats into a
  // half-word) -> WR (half-word write into the buffer through its own per-buffer mux).
  logic        l_act, l_iv;
  logic [8:0]  l_cnt;
  logic [7:0]  l_ii;
  logic [127:0] l_id;
  logic [3:0][17:0] l_h, l_r;
  logic        l_q2;               // modulus of the load, captured at ld_start (keeps mode off this path)
  assign ld_ready = l_act;
  assign ld_busy  = l_act | l_iv | l_wv;
  always_comb
    for (int k = 0; k < 4; k++) begin
      logic [18:0] v;
      v = l_id[32*k +: 19];
      l_r[k] = v[18] ? 18'(v + (l_q2 ? 19'd260609 : 19'd130817)) : v[17:0];
    end
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      l_act <= 1'b0; l_iv <= 1'b0; l_wv <= 1'b0; l_cnt <= '0; l_b <= '0; l_q2 <= 1'b0;
    end else if (abort) begin
      l_act <= 1'b0; l_iv <= 1'b0; l_wv <= 1'b0;
    end else begin
      if (ld_start && !ld_busy) begin l_act <= 1'b1; l_cnt <= '0; l_b <= ld_buf; l_q2 <= q2; end
      else if (ld_valid && l_act) begin
        l_cnt <= l_cnt + 9'd1;
        if (l_cnt == NQ - 9'd1) l_act <= 1'b0;
      end
      l_iv <= ld_valid && l_act;
      l_wv <= l_iv && l_ii[0];
    end
  end
  always_ff @(posedge clk) begin   // datapath
    if (ld_valid && l_act) begin l_id <= ld_data; l_ii <= l_cnt[7:0]; end
    if (l_iv && !l_ii[0]) l_h <= l_r;
    if (l_iv && l_ii[0]) begin
      l_wd <= {l_r, l_h}; l_waddr <= l_ii[7:2]; l_whm <= l_ii[1] ? 2'b10 : 2'b01;
    end
  end
`ifndef SYNTHESIS
  // controller contract checks: the loader target is never used by the running / accepted command
  function automatic logic [7:0] bufs_of(input logic [3:0] op, input logic [2:0] a, input logic [2:0] b,
                                         input logic [2:0] d);
    logic [7:0] m; m = '0;
    case (op)
      OP_LOAD: m[d] = 1'b1;
      OP_LNTT: begin m[d] = 1'b1; m[b] = 1'b1; end
      OP_NTT, OP_INTT, OP_NTTP: begin m[a] = 1'b1; m[b] = 1'b1; end
      OP_BMACC, OP_NEG, OP_FM, OP_BINV: begin m[a] = 1'b1; m[d] = 1'b1; end
      OP_BM, OP_ADD, OP_SUB: begin m[a] = 1'b1; m[b] = 1'b1; m[d] = 1'b1; end
      OP_OUT: m[a] = 1'b1;
      default: ;
    endcase
    return m;
  endfunction
  logic [7:0] u_cmd, u_run;
  assign u_cmd = bufs_of(cmd_op, cmd_a, cmd_b, cmd_d);
  assign u_run = bufs_of(c_op, c_a, c_b, c_d);
  always_ff @(posedge clk) if (rst_n && !abort) begin
    if (cmd_valid && cmd_ready && ld_busy && u_cmd[l_b])
      $error("poly_engine: command op %0d uses buffer %0d while it is being loaded", cmd_op, l_b);
    if (ld_start && !ld_busy && !cmd_ready && u_run[ld_buf])
      $error("poly_engine: load into buffer %0d used by the running command op %0d", ld_buf, c_op);
    if (ld_start && !ld_busy && cmd_valid && cmd_ready && u_cmd[ld_buf])
      $error("poly_engine: load into buffer %0d used by the command accepted now (op %0d)", ld_buf, cmd_op);
    if (ld_start && ld_busy) $error("poly_engine: ld_start while ld_busy (ignored)");
    if (ld_valid && l_act)
      for (int k = 0; k < 4; k++)
        if ($signed(ld_data[32*k +: 32]) < -$signed({14'd0, QV}) || $signed(ld_data[32*k +: 32]) >= $signed({14'd0, QV}))
          $error("poly_engine: loader input %0d out of [-q,q)", $signed(ld_data[32*k +: 32]));
  end
`endif
endmodule
