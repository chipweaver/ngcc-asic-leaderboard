// hash_seq: runs one shu job (SM3 Hash-DRBG instantiation + one Generate) at a time.
// A job is a list of input segments (constant bytes, object-memory words, message stream,
// HashCh feeder bytes) concatenated into 8-byte beats, and an output destination.
//   J_ES     0x00 || xi || LE16(EM) || LE32(kappa)  -> objmem0 SCR_T       (KeyGen ExpandSeeds)
//   J_HPKK   0x05 || pk (objmem1)                   -> objmem1 tr field     (KeyGen HashPK)
//   J_HMS    0x06 || tr (sk, objmem0) || M          -> objmem0 SCR_MU      (Sign HashMsg)
//   J_ESS    0x01 || K || rnd || mu || LE32(kappa)  -> farm seed slot 1    (Sign seedY)
//   J_HCH    0x04 || EncodeCom || mu                -> Sign: objmem1 [0,CSB) + seed slot 2;
//                                                      Verify: compare with objmem1 [0,CSB)
//   J_HPKV   0x05 || pk (objmem0)                   -> objmem0 SCR_TR      (Verify HashPK)
//   J_HMV    0x06 || tr (SCR_TR) || M               -> objmem0 SCR_MU      (Verify HashMsg)
// abort: the remaining input bytes are fed as zeros (no further stream / memory reads) and the
// output is discarded, so shu always completes.
module hash_seq
  import shuttle_pkg::*;
  import top_pkg::*;
(
  input  logic         clk,
  input  logic         rst_n,
  input  logic [1:0]   lvl,
  input  logic         vmode,
  input  logic         go,
  input  logic [2:0]   job,
  input  logic [9:0]   kappa,
  input  logic [13:0]  mlen,
  input  logic         abort,
  output logic         busy,
  output logic         done,        // pulse
  output logic         cmp_ok,      // Verify HashCh: seedC' == seedC (valid after done)
  // shu
  output logic         shu_start,
  output logic [13:0]  shu_msg_len,
  output logic [9:0]   shu_out_len,
  output logic         shu_in_valid,
  input  logic         shu_in_ready,
  output logic [63:0]  shu_in_data,
  output logic [3:0]   shu_in_nbytes,
  input  logic         shu_out_valid,
  input  logic [63:0]  shu_out_data,
  input  logic         shu_done,
  // objmem clients (highest priority)
  output logic         o0_req,
  output logic         o0_we,
  output logic [9:0]   o0_addr,
  output logic [63:0]  o0_wdata,
  input  logic         o0_gnt,
  input  logic         o0_rvalid,
  input  logic [63:0]  o0_rdata,
  output logic         o1_req,
  output logic         o1_we,
  output logic [9:0]   o1_addr,
  output logic [63:0]  o1_wdata,
  input  logic         o1_gnt,
  input  logic         o1_rvalid,
  input  logic [63:0]  o1_rdata,
  // message stream
  input  logic         msg_valid,
  output logic         msg_ready,
  input  logic [63:0]  msg_data,
  // HashCh feeder
  input  logic         h_valid,
  output logic         h_ready,
  input  logic [63:0]  h_data,
  input  logic [3:0]   h_nb,        // bytes valid in h_data (1..8)
  // farm seed write
  output logic         seed_we,
  output logic [1:0]   seed_slot,
  output logic [3:0]   seed_word,
  output logic [63:0]  seed_wdata
);
  localparam logic [2:0] J_ES = 3'd0, J_HPKK = 3'd1, J_HMS = 3'd2, J_ESS = 3'd3, J_HCH = 3'd4,
                         J_HPKV = 3'd5, J_HMV = 3'd6;
  localparam logic [2:0] T_END = 3'd0, T_CONST = 3'd1, T_MEM = 3'd2, T_MSG = 3'd3, T_HCH = 3'd4;

  typedef struct packed {
    logic [2:0]  typ;
    logic        mem;       // objmem 0/1
    logic [9:0]  waddr;
    logic [13:0] nbytes;
    logic [63:0] cdata;
  } seg_t;

  function automatic seg_t seg(input logic [2:0] j, input logic [2:0] i, input logic [1:0] l,
                               input logic [9:0] kap, input logic [13:0] ml);
    seg_t s;
    int sb, csb, ehch;
    sb   = f_seedbytes(l);
    csb  = f_csb(l);
    ehch = f_em(l) * (f_polywh_bytes(l) + f_polyw0_bytes(l));
    s = '0;
    case (j)
      J_ES: case (i)
        3'd0: begin s.typ = T_CONST; s.nbytes = 14'd1; s.cdata = 64'h00; end
        3'd1: begin s.typ = T_MEM; s.waddr = SCR_RND; s.nbytes = 14'(sb); end
        3'd2: begin s.typ = T_CONST; s.nbytes = 14'd6; s.cdata = {16'd0, 22'd0, kap, 16'(f_em(l))}; end
        default: ;
      endcase
      J_HPKK: case (i)
        3'd0: begin s.typ = T_CONST; s.nbytes = 14'd1; s.cdata = 64'h05; end
        3'd1: begin s.typ = T_MEM; s.mem = 1'b1; s.waddr = '0; s.nbytes = 14'(f_pkbytes(l)); end
        default: ;
      endcase
      J_HMS, J_HMV: case (i)
        3'd0: begin s.typ = T_CONST; s.nbytes = 14'd1; s.cdata = 64'h06; end
        3'd1: begin s.typ = T_MEM; s.waddr = (j == J_HMS) ? 10'(f_off_tr(l) / 8) : SCR_TR; s.nbytes = 14'(csb); end
        3'd2: begin s.typ = (ml == 14'd0) ? T_END : T_MSG; s.nbytes = ml; end
        default: ;
      endcase
      J_ESS: case (i)
        3'd0: begin s.typ = T_CONST; s.nbytes = 14'd1; s.cdata = 64'h01; end
        3'd1: begin s.typ = T_MEM; s.waddr = 10'(f_off_k(l) / 8); s.nbytes = 14'(csb); end
        3'd2: begin s.typ = T_MEM; s.waddr = SCR_RND; s.nbytes = 14'(sb); end
        3'd3: begin s.typ = T_MEM; s.waddr = SCR_MU; s.nbytes = 14'(csb); end
        3'd4: begin s.typ = T_CONST; s.nbytes = 14'd4; s.cdata = {32'd0, 22'd0, kap}; end
        default: ;
      endcase
      J_HCH: case (i)
        3'd0: begin s.typ = T_CONST; s.nbytes = 14'd1; s.cdata = 64'h04; end
        3'd1: begin s.typ = T_HCH; s.nbytes = 14'(ehch); end
        3'd2: begin s.typ = T_MEM; s.waddr = SCR_MU; s.nbytes = 14'(csb); end
        default: ;
      endcase
      J_HPKV: case (i)
        3'd0: begin s.typ = T_CONST; s.nbytes = 14'd1; s.cdata = 64'h05; end
        3'd1: begin s.typ = T_MEM; s.waddr = '0; s.nbytes = 14'(f_pkbytes(l)); end
        default: ;
      endcase
      default: ;
    endcase
    return s;
  endfunction

  function automatic logic [13:0] total_len(input logic [2:0] j, input logic [1:0] l,
                                            input logic [13:0] ml);
    logic [13:0] t;
    seg_t sx;
    t = '0;
    for (int i = 0; i < 5; i++) begin sx = seg(j, 3'(i), l, 10'd0, ml); t = t + sx.nbytes; end
    return t;
  endfunction

  // ---------------- job state ----------------
  logic        act, out_phase;
  logic [2:0]  j_q;
  logic [2:0]  si;          // segment index
  logic [13:0] srem;        // bytes left in the segment
  logic [9:0]  sw;          // next word address (MEM)
  logic        mw_v, minfl;
  logic [63:0] mw;
  logic        ab;          // abort latched
  seg_t        sd;
  assign sd = seg(j_q, si, lvl, kappa, mlen);
  seg_t sd0, sdn;
  assign sd0 = seg(job, 3'd0, lvl, kappa, mlen);
  assign sdn = seg(j_q, si + 3'd1, lvl, kappa, mlen);

  // ---------------- byte concatenation ----------------
  logic [127:0] bb;
  logic [4:0]   cnt;
  logic         in_end;     // all segments pushed
  logic         pop;
  logic [4:0]   cnt_ap;
  assign shu_in_valid  = act && !out_phase && ((cnt >= 5'd8) || (in_end && cnt != 5'd0));
  assign shu_in_data   = bb[63:0];
  assign shu_in_nbytes = (cnt >= 5'd8) ? 4'd8 : cnt[3:0];
  assign pop    = shu_in_valid && shu_in_ready;
  assign cnt_ap = pop ? cnt - {1'b0, shu_in_nbytes} : cnt;

  logic        can_push;
  assign can_push = act && !in_end && (cnt_ap <= 5'd8);
  logic [3:0]  chunk_n;
  // HCH beats carry h_nb bytes; other segments 8 bytes per beat (fewer at the segment end)
  always_comb begin
    if (sd.typ == T_HCH && !ab) chunk_n = ({10'd0, h_nb} <= srem) ? h_nb : srem[3:0];
    else                        chunk_n = (srem >= 14'd8) ? 4'd8 : srem[3:0];
  end

  logic        sv;
  logic [63:0] sdat;
  always_comb begin
    sv = 1'b0; sdat = '0;
    if (ab) begin
      sv = (sd.typ != T_END);
    end else begin
      case (sd.typ)
        T_CONST: begin sv = 1'b1; sdat = sd.cdata; end
        T_MEM:   begin sv = mw_v; sdat = mw; end
        T_MSG:   begin sv = msg_valid; sdat = msg_data; end
        T_HCH:   begin sv = h_valid; sdat = h_data; end
        default: ;
      endcase
    end
  end
  logic push;
  assign push = can_push && sv;
  assign msg_ready = can_push && !ab && (sd.typ == T_MSG);
  assign h_ready   = can_push && !ab && (sd.typ == T_HCH);

  // memory reads for MEM segments
  logic mreq;
  assign mreq = act && !in_end && !ab && (sd.typ == T_MEM) && !mw_v && !minfl &&
                (srem != 14'd0);

  // ---------------- output ----------------
  logic [5:0]  ow;          // output word index
  logic [1:0]  dkind;       // 0: objmem0, 1: objmem1, 2: seed only
  logic [9:0]  dbase;
  logic        dseed;
  logic [1:0]  dslot;
  logic        dcmp;
  always_comb begin
    dkind = 2'd0; dbase = '0; dseed = 1'b0; dslot = '0; dcmp = 1'b0;
    case (j_q)
      J_ES:   begin dkind = 2'd0; dbase = SCR_T; end
      J_HPKK: begin dkind = 2'd1; dbase = 10'(f_off_tr(lvl) / 8); end
      J_HMS, J_HMV: begin dkind = 2'd0; dbase = SCR_MU; end
      J_ESS:  begin dkind = 2'd2; dseed = 1'b1; dslot = 2'd1; end
      J_HCH:  begin
        dkind = 2'd1; dbase = '0;
        if (vmode) dcmp = 1'b1; else begin dseed = 1'b1; dslot = 2'd2; end
      end
      J_HPKV: begin dkind = 2'd0; dbase = SCR_TR; end
      default: ;
    endcase
  end
  logic        ov;
  assign ov = shu_out_valid && !ab;

  logic        cmp_v;
  logic [63:0] cmp_d;

  always_comb begin
    o0_req = 1'b0; o0_we = 1'b0; o0_addr = sw; o0_wdata = shu_out_data;
    o1_req = 1'b0; o1_we = 1'b0; o1_addr = sw; o1_wdata = shu_out_data;
    if (ov && dkind == 2'd0) begin o0_req = 1'b1; o0_we = 1'b1; o0_addr = dbase + {4'd0, ow}; end
    else if (mreq && !sd.mem) o0_req = 1'b1;
    if (ov && dkind == 2'd1) begin o1_req = 1'b1; o1_we = !dcmp; o1_addr = dbase + {4'd0, ow}; end
    else if (mreq && sd.mem) o1_req = 1'b1;
  end
  assign seed_we    = ov && dseed;
  assign seed_slot  = dslot;
  assign seed_word  = ow[3:0];
  assign seed_wdata = shu_out_data;

  logic mgnt;
  assign mgnt = mreq && (sd.mem ? (o1_gnt && !(ov && dkind == 2'd1)) : (o0_gnt && !(ov && dkind == 2'd0)));
  logic mrv;
  assign mrv = sd.mem ? o1_rvalid : o0_rvalid;

  logic [1:0] dn_d;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      act <= 1'b0; out_phase <= 1'b0; j_q <= '0; si <= '0; srem <= '0; sw <= '0;
      mw_v <= 1'b0; minfl <= 1'b0; ab <= 1'b0; cnt <= '0; in_end <= 1'b0; ow <= '0;
      shu_start <= 1'b0; done <= 1'b0; cmp_ok <= 1'b0; cmp_v <= 1'b0; dn_d <= '0;
    end else begin
      shu_start <= 1'b0;
      done      <= 1'b0;
      dn_d      <= {dn_d[0], 1'b0};
      if (dn_d[1]) begin done <= 1'b1; act <= 1'b0; end
      if (abort && act) ab <= 1'b1;
      if (go) begin
        act <= 1'b1; out_phase <= 1'b0; j_q <= job; si <= '0; ab <= abort;
        mw_v <= 1'b0; minfl <= 1'b0; cnt <= '0; in_end <= 1'b0; ow <= '0; bb <= '0;
        shu_start <= 1'b1; cmp_ok <= 1'b1; cmp_v <= 1'b0;
        srem <= sd0.nbytes;
        sw   <= sd0.waddr;
      end else if (act) begin
        // byte buffer
        begin
          logic [127:0] b2;
          logic [4:0]   c2;
          logic [63:0]  dm;
          b2 = bb; c2 = cnt;
          if (pop) begin
            b2 = bb >> {shu_in_nbytes, 3'b000};
            c2 = cnt_ap;
          end
          if (push) begin
            dm = ab ? 64'd0 : sdat;
            if (chunk_n != 4'd8) dm = dm & ((64'd1 << {chunk_n, 3'b000}) - 64'd1);
            b2 = b2 | (128'(dm) << {c2, 3'b000});
            c2 = c2 + {1'b0, chunk_n};
          end
          bb <= b2; cnt <= c2;
        end
        // memory words
        if (mgnt) begin minfl <= 1'b1; sw <= sw + 10'd1; end
        if (minfl && mrv) begin minfl <= 1'b0; mw_v <= 1'b1; mw <= sd.mem ? o1_rdata : o0_rdata; end
        // segment progress
        if (push) begin
          if (sd.typ == T_MEM) mw_v <= 1'b0;
          if (srem == {10'd0, chunk_n}) begin
            si <= si + 3'd1;
            srem <= sdn.nbytes;
            sw   <= sdn.waddr;
            if (sdn.typ == T_END) in_end <= 1'b1;
          end else srem <= srem - {10'd0, chunk_n};
        end else if (!in_end && sd.typ == T_END) begin
          // empty segment (e.g. mlen = 0): skip
          si <= si + 3'd1;
          srem <= sdn.nbytes;
          sw   <= sdn.waddr;
          if (sdn.typ == T_END || si == 3'd4) in_end <= 1'b1;
        end
        // output
        if (shu_out_valid) ow <= ow + 6'd1;
        cmp_v <= ov && dcmp;
        cmp_d <= shu_out_data;
        if (cmp_v && o1_rvalid && (o1_rdata != cmp_d)) cmp_ok <= 1'b0;
        if (shu_done) dn_d[0] <= 1'b1;
        if (in_end && cnt == 5'd0) out_phase <= 1'b1;
      end
    end
  end

  assign shu_msg_len = total_len(j_q, lvl, mlen);
  assign shu_out_len = (j_q == J_ES) ? 10'(f_expand_seeds_bytes(lvl)) :
                       (j_q == J_ESS) ? 10'(f_seedbytes(lvl)) : 10'(f_csb(lvl));
  assign busy = act;

  logic unused;
  assign unused = ^{sd.typ, in_end};
endmodule
