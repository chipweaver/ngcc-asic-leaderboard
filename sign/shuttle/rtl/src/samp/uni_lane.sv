// uni_lane: one ExpandA lane on one farm context (used twice by uni_sampler).
// Candidates are LE16 & (2^DQ-1) of the context stream, accepted if < q; the first
// wa = EM*n/16 accepted values are a_gen flat t*wa.., the next wh = EM*ELL*n/16 are hAgen flat
// t*wh.. . Accepted values are packed into 16-coefficient rows (astore row convention:
// coefficient c of a row in bits [16c+15:16c]); Â row = flat/16, a_gen row = wh + flat/16.
// Input blocks (always 32 bytes: UNIFORM_DRAW is a multiple of 32) are buffered in an FD-entry
// FIFO and consumed at 4 candidates per cycle. Credits: one per FIFO slot, and only for blocks
// that are certainly needed (accepted + 16*outstanding < wa+wh).
module uni_lane #(
  parameter int FD = 4                       // block FIFO depth (= max outstanding credits)
) (
  input  logic         clk,
  input  logic         rst_n,
  input  logic [1:0]   lvl,
  input  logic         start,                // pulse: begin lane
  input  logic [3:0]   lane,                 // sampled with start
  output logic         busy,
  output logic         done,                 // pulse: all rows of the lane written
  input  logic         in_valid,             // farm block for this context
  input  logic [255:0] in_data,
  output logic         credit,               // credit_inc pulse
  output logic         stop,                 // ctx_stop pulse
  output logic         row_valid,
  output logic [8:0]   row_addr,
  output logic [255:0] row_data,
  input  logic         row_ready
);
  import shuttle_pkg::*;

  localparam int PW = (FD > 1) ? $clog2(FD) : 1;

  // ---------------- per-level constants ----------------
  logic [15:0] qv, dqmask;
  logic [9:0]  total;                        // wa + wh (192/256/512)
  logic [4:0]  wa_rows;                      // wa/16 (3/4/8)
  logic [4:0]  wh_rows;                      // wh/16 (9/12/24)
  logic [8:0]  wh_all;                       // EM*ELL*n/16 = first a_gen row (144/192/384)
  always_comb begin
    qv      = 16'(f_q(lvl));
    dqmask  = (lvl == 2'd0) ? 16'h3FFF : 16'hFFFF;
    total   = (lvl == 2'd0) ? 10'd192 : (lvl == 2'd1) ? 10'd256 : 10'd512;
    wa_rows = (lvl == 2'd0) ? 5'd3 : (lvl == 2'd1) ? 5'd4 : 5'd8;
    wh_rows = (lvl == 2'd0) ? 5'd9 : (lvl == 2'd1) ? 5'd12 : 5'd24;
    wh_all  = (lvl == 2'd0) ? 9'd144 : (lvl == 2'd1) ? 9'd192 : 9'd384;
  end

  // ---------------- control state ----------------
  logic          act, fin;
  logic [3:0]    tl;                         // lane
  logic [9:0]    acc_cnt;                    // accepted coefficients
  logic [5:0]    rows;                       // rows written
  logic [PW:0]   outst;                      // credits granted - blocks popped
  logic [PW:0]   fcnt;                       // FIFO occupancy
  logic [PW-1:0] wp, rp;
  logic [1:0]    qtr;                        // quarter (4 candidates) of the head block
  logic [4:0]    rc;                         // row-assembler fill (0..19)

  logic [255:0]  fifo [FD];
  logic [15:0]   rb [19];                    // row assembler

  // ---------------- candidate filter (4 per cycle) ----------------
  logic [63:0]   quad;
  logic [15:0]   cand [4];
  logic [3:0]    ok;
  logic [9:0]    remain;
  logic [2:0]    pre [4];                    // prefix count of accepted before i
  logic [2:0]    nnew;
  logic [3:0]    take;                       // ok and within the remaining count

  assign quad = fifo[rp][{qtr, 6'd0} +: 64];
  assign remain = total - acc_cnt;
  always_comb begin
    logic [2:0] c;
    c = 3'd0;
    for (int i = 0; i < 4; i++) begin
      cand[i] = quad[16*i +: 16] & dqmask;
      ok[i]   = (cand[i] < qv);
      pre[i]  = c;
      take[i] = ok[i] && (10'(c) < remain);
      if (take[i]) c = c + 3'd1;
    end
    nnew = c;
  end

  // ---------------- row output ----------------
  logic fire, rowfull, proc;
  assign rowfull   = (rc >= 5'd16);
  assign row_valid = act && rowfull;
  assign fire      = row_valid && row_ready;
  always_comb begin
    for (int i = 0; i < 16; i++) row_data[16*i +: 16] = rb[i];
    if (rows < 6'(wa_rows)) row_addr = wh_all + 9'(tl) * 9'(wa_rows) + 9'(rows);
    else                    row_addr = 9'(tl) * 9'(wh_rows) + 9'(rows) - 9'(wa_rows);
  end

  // process one quarter when the FIFO has a block and no completed row is blocking
  assign proc = act && !fin && (fcnt != '0) && (!rowfull || fire);

  // ---------------- credits ----------------
  logic grant;
  assign grant = act && !fin && (outst < (PW+1)'(FD)) &&
                 ((acc_cnt + {outst, 4'd0}) < total);
  assign credit = grant;

  // ---------------- sequential ----------------
  logic       pop;
  logic [4:0] base;
  assign pop  = proc && (qtr == 2'd3);
  assign base = (rowfull && fire) ? (rc - 5'd16) : rc;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      act <= 1'b0; fin <= 1'b0; tl <= '0; acc_cnt <= '0; rows <= '0; outst <= '0;
      fcnt <= '0; wp <= '0; rp <= '0; qtr <= '0; rc <= '0; stop <= 1'b0; done <= 1'b0;
    end else begin
      stop <= 1'b0;
      done <= 1'b0;
      if (start) begin
        act <= 1'b1; fin <= 1'b0; tl <= lane; acc_cnt <= '0; rows <= '0; outst <= '0;
        fcnt <= '0; wp <= '0; rp <= '0; qtr <= '0; rc <= '0;
      end else if (act) begin
        // FIFO push / pop
        if (in_valid && !fin) wp <= (wp == PW'(FD-1)) ? '0 : wp + 1'b1;
        if (pop) rp <= (rp == PW'(FD-1)) ? '0 : rp + 1'b1;
        fcnt  <= fcnt + ((in_valid && !fin) ? 1'b1 : 1'b0) - (pop ? 1'b1 : 1'b0);
        outst <= outst + (grant ? 1'b1 : 1'b0) - (pop ? 1'b1 : 1'b0);
        if (proc) begin
          qtr     <= qtr + 2'd1;
          acc_cnt <= acc_cnt + 10'(nnew);
          if (acc_cnt + 10'(nnew) == total) begin
            fin  <= 1'b1;
            stop <= 1'b1;
          end
        end
        if (fire) rows <= rows + 6'd1;
        rc <= base + (proc ? 5'(nnew) : 5'd0);
        // lane complete: everything accepted and the last row written
        if (fin && !rowfull) begin
          act  <= 1'b0;
          done <= 1'b1;
        end
      end
    end
  end

  // datapath: FIFO storage and row assembler (no reset needed)
  always_ff @(posedge clk) begin
    if (act && in_valid && !fin) fifo[wp] <= in_data;
    if (act) begin
      logic [15:0] nb [19];
      for (int i = 0; i < 19; i++) nb[i] = rb[i];
      if (rowfull && fire) begin
        for (int i = 0; i < 3; i++) nb[i] = rb[16 + i];
      end
      if (proc) begin
        for (int i = 0; i < 4; i++)
          if (take[i]) nb[base + 5'(pre[i])] = cand[i];
      end
      for (int i = 0; i < 19; i++) rb[i] <= nb[i];
    end
  end

  assign busy = act;

endmodule
