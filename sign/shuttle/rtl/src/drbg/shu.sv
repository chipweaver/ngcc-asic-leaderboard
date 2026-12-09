// shu: serial hash unit. One SM3 Hash-DRBG instantiation over an arbitrary-length nonce M
// followed by ONE Generate of out_len bytes (xof256_init(M) + xof256_squeeze(out_len) of
// drng.c; C and the post-Generate state update are not needed and not computed).
//
//   V   = SM3(01 || 00 00 01 B8 || M)  ||  SM3(02 || 00 00 01 B8 || M)[0:23]   (SM3_df)
//   out = SM3(V+0) || SM3(V+1) || ...   truncated to out_len bytes
//
// The two df chains run on two sm3_core instances in lock step: both get the same padded
// blocks (assembled once in buf), only byte 0 of the first block differs (counter 1 / 2).
// Each block is compressed as soon as it is assembled; the next block is assembled while
// the cores compress (the core keeps its own copy of the block), so absorption runs at the
// core rate (65 cycles per 64-byte block) once the producer delivers >= 1 beat / 8 cycles.
// Generate: block i runs on core i&1 with message V+i || 80 || 00..01B8; a core is
// restarted after its previous digest has been streamed out (no output buffer).
//
// Input beats: byte 0 in in_data[7:0], in_nbytes = 8 except possibly the last beat; the
// producer sends exactly msg_len bytes. Output beats: byte 0 in out_data[7:0], out_nbytes =
// 8 except possibly the last beat (out_last). done pulses together with the out_last beat
// (or alone when out_len = 0). busy is high from the cycle after start until done.
module shu (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        start,
  input  logic [13:0] msg_len,
  input  logic [9:0]  out_len,
  input  logic        in_valid,
  output logic        in_ready,
  input  logic [63:0] in_data,
  input  logic [3:0]  in_nbytes,
  output logic        out_valid,
  output logic [63:0] out_data,
  output logic [3:0]  out_nbytes,
  output logic        out_last,
  output logic        busy,
  output logic        done
);
  localparam logic [255:0] SM3_IV =
    256'h7380166F_4914B2B9_172442D7_DA8A0600_A96F30BC_163138AA_E38DEE4D_B0FB0E4E;

  typedef enum logic [1:0] {S_IDLE, S_ABS, S_DFW, S_GEN} st_t;
  st_t st;

  // ---------------- cores ----------------
  logic         c_start [2];
  logic [511:0] c_blk   [2];
  logic [255:0] c_cv    [2];
  logic         c_busy  [2];
  logic         c_done  [2];
  logic         c_dnx   [2];
  logic [255:0] c_dgst  [2];

  for (genvar c = 0; c < 2; c++) begin : g_core
    sm3_core u_core (
      .clk(clk), .rst_n(rst_n), .start(c_start[c]), .blk(c_blk[c]), .cv_in(c_cv[c]),
      .busy(c_busy[c]), .done(c_done[c]), .done_nx(c_dnx[c]), .dgst(c_dgst[c]));
  end

  // ---------------- absorb state ----------------
  logic [511:0] buf_q;          // open block, byte k at [511-8k -: 8]
  logic [39:0]  sp_q;           // spill bytes 0..4 of the next block, byte s at [39-8s -: 8]
  logic [5:0]   p_q;            // next free byte of the open block (or of the next block when full)
  logic [13:0]  rem_q;          // message bytes still expected
  logic [16:0]  bitlen_q;       // 8 * (5 + msg_len)
  logic         bfull_q, bfinal_q, padded_q, lenpend_q, first_q;
  // ---------------- generate state ----------------
  logic [9:0]   olen_q, orem_q;
  logic [5:0]   gi_q, oi_q;     // next block to start / to emit
  logic [1:0]   ob_q;           // next beat within the emitted block
  logic         pend_q [2];     // core holds a digest not yet emitted
  logic [5:0]   nblk;
  assign nblk = 6'((11'(olen_q) + 11'd31) >> 5);

  // ---------------- beat placement ----------------
  // Every beat except the last is 8 bytes and the prefix is 5 bytes, so beats always land at
  // p = 8g + 5: bytes 0..2 -> lanes 8g+5..8g+7, bytes 3..7 -> lanes 8g+8..8g+12 (spill for g=7).
  logic        fire;
  logic [2:0]  g;
  logic [63:0] lane_we;
  logic [511:0] lane_wd;
  logic [39:0] sp_wd;
  logic [6:0]  newp;
  assign in_ready = (st == S_ABS) && !bfull_q && (rem_q != 14'd0);
  assign fire     = in_valid && in_ready;
  assign g        = p_q[5:3];
  assign newp     = 7'(p_q) + 7'(in_nbytes);

  always_comb begin
    for (int k = 0; k < 64; k++) begin
      int bi;
      logic m;
      if ((k % 8) >= 5) begin
        bi = (k % 8) - 5;
        m  = (32'(g) == k / 8);
      end else begin
        bi = (k % 8) + 3;
        m  = (k >= 8) && (32'(g) == k / 8 - 1);
      end
      lane_we[k] = fire && m && (bi < 32'(in_nbytes));
      lane_wd[511-8*k -: 8] = in_data[8*bi +: 8];
    end
    for (int s = 0; s < 5; s++)
      sp_wd[39-8*s -: 8] = ((s + 3) < 32'(in_nbytes)) ? in_data[8*(s+3) +: 8] : 8'h00;
  end

  // ---------------- core start control ----------------
  logic hand;                   // df block handover to both cores
  logic gstart;                 // generate block start
  logic gcore;
  logic emit;
  logic ecore;
  logic [3:0] e_nb;
  logic       e_last, e_blkend;
  assign hand   = (st == S_ABS) && bfull_q && !c_busy[0];
  assign gcore  = gi_q[0];
  assign gstart = (st == S_GEN) && (gi_q < nblk) && !c_busy[gcore] && !pend_q[gcore];
  assign ecore  = oi_q[0];
  assign emit   = (st == S_GEN) && (oi_q < nblk) && pend_q[ecore] && !c_busy[ecore];
  assign e_nb   = (orem_q >= 10'd8) ? 4'd8 : orem_q[3:0];
  assign e_last = (orem_q <= 10'd8);
  assign e_blkend = e_last || (ob_q == 2'd3);

  always_comb begin
    for (int c = 0; c < 2; c++) begin
      c_start[c] = hand || (gstart && (gcore == 1'(c)));
      if (st == S_GEN) begin
        c_blk[c] = buf_q;
        c_cv[c]  = SM3_IV;
      end else begin
        c_blk[c] = first_q ? {8'(c + 1), buf_q[503:0]} : buf_q;
        c_cv[c]  = first_q ? SM3_IV : c_dgst[c];
      end
    end
  end

  // ---------------- sequential ----------------
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st        <= S_IDLE;
      p_q       <= '0;
      rem_q     <= '0;
      bitlen_q  <= '0;
      bfull_q   <= 1'b0;
      bfinal_q  <= 1'b0;
      padded_q  <= 1'b0;
      lenpend_q <= 1'b0;
      first_q   <= 1'b0;
      olen_q    <= '0;
      orem_q    <= '0;
      gi_q      <= '0;
      oi_q      <= '0;
      ob_q      <= '0;
      pend_q[0] <= 1'b0;
      pend_q[1] <= 1'b0;
      out_valid <= 1'b0;
      out_last  <= 1'b0;
      out_nbytes <= '0;
      done      <= 1'b0;
    end else begin
      out_valid <= 1'b0;
      out_last  <= 1'b0;
      done      <= 1'b0;
      case (st)
        S_IDLE: if (start) begin
          st        <= S_ABS;
          p_q       <= 6'd5;
          rem_q     <= msg_len;
          bitlen_q  <= {msg_len + 14'd5, 3'b000};
          bfull_q   <= 1'b0;
          bfinal_q  <= 1'b0;
          padded_q  <= 1'b0;
          lenpend_q <= 1'b0;
          first_q   <= 1'b1;
          olen_q    <= out_len;
          orem_q    <= out_len;
          gi_q      <= '0;
          oi_q      <= '0;
          ob_q      <= '0;
        end
        S_ABS: begin
          if (fire) begin
            rem_q <= rem_q - 14'(in_nbytes);
            p_q   <= newp[5:0];
            if (newp[6]) bfull_q <= 1'b1;
          end else if (!bfull_q && rem_q == 14'd0 && !padded_q) begin
            padded_q <= 1'b1;
            bfull_q  <= 1'b1;
            if (p_q <= 6'd55) bfinal_q  <= 1'b1;
            else              lenpend_q <= 1'b1;
          end else if (!bfull_q && lenpend_q) begin
            lenpend_q <= 1'b0;
            bfull_q   <= 1'b1;
            bfinal_q  <= 1'b1;
          end
          if (hand) begin
            bfull_q <= 1'b0;
            first_q <= 1'b0;
            if (bfinal_q) st <= S_DFW;
          end
        end
        S_DFW: if (c_done[0]) st <= S_GEN;
        S_GEN: begin
          if (gstart) begin
            gi_q <= gi_q + 6'd1;
            pend_q[gcore] <= 1'b1;
          end
          if (emit) begin
            out_valid  <= 1'b1;
            out_nbytes <= e_nb;
            out_last   <= e_last;
            orem_q     <= orem_q - 10'(e_nb);
            ob_q       <= e_blkend ? 2'd0 : ob_q + 2'd1;
            if (e_blkend) begin
              oi_q <= oi_q + 6'd1;
              pend_q[ecore] <= 1'b0;
            end
            if (e_last) begin
              done <= 1'b1;
              st   <= S_IDLE;
            end
          end
          if (nblk == 6'd0) begin
            done <= 1'b1;
            st   <= S_IDLE;
          end
        end
        default: st <= S_IDLE;
      endcase
    end
  end

  // buffer datapath (no reset)
  logic [255:0] edg;
  assign edg = c_dgst[ecore];
  always_ff @(posedge clk) begin
    if (st == S_IDLE) begin
      if (start) begin
        buf_q <= {40'h00_000001B8, 472'h0};
        sp_q  <= '0;
      end
    end else if (st == S_ABS) begin
      if (hand) begin
        buf_q <= {sp_q, 472'h0};
      end else if (fire) begin
        for (int k = 0; k < 64; k++)
          if (lane_we[k]) buf_q[511-8*k -: 8] <= lane_wd[511-8*k -: 8];
      end else if (!bfull_q && rem_q == 14'd0 && !padded_q) begin
        for (int k = 0; k < 64; k++)
          if (6'(k) == p_q) buf_q[511-8*k -: 8] <= 8'h80;
        if (p_q <= 6'd55) buf_q[63:0] <= 64'(bitlen_q);
      end else if (!bfull_q && lenpend_q) begin
        buf_q[63:0] <= 64'(bitlen_q);
      end
      if (fire && g == 3'd7) sp_q <= sp_wd;
      else if (hand)         sp_q <= '0;
    end else if (st == S_DFW) begin
      if (c_done[0]) buf_q <= {c_dgst[0], c_dgst[1][255:72], 8'h80, 64'd440};
    end else begin
      if (gstart) buf_q[511:72] <= buf_q[511:72] + 440'd1;
    end
    if (emit) begin
      for (int i = 0; i < 8; i++) out_data[8*i +: 8] <= edg[255 - 64*ob_q - 8*i -: 8];
    end
  end

  assign busy = (st != S_IDLE);

endmodule
