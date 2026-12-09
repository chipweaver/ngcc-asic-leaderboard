// farm_seq: xof_farm context starts and lane dispatch.
//  ExpandA: lanes 0..15 in order on free uni slots (slot s of uni instance u = s>>1 uses farm
//           context CTX(u)+(s&1), CTX = 4, 0, 2), only slots enabled by a_slots.
//  Gauss  : lanes 0..15 on contexts 0..3 (SampleY: 0x08||seedY, ExpandS: 0x03||seedsk).
//  SampleC: context 6 (0x07||seedC||LE16(0)); IRS: context 7 (0x09||seedY).
// One ctx_start per cycle (priority SampleC > IRS > ExpandA > Gauss); the sampler start is pulsed
// in the same cycle. A slot is reused only after its lane is done and the farm context is idle.
module farm_seq
  import shuttle_pkg::*;
  import top_pkg::*;
#(
  parameter int NUNI = 1
) (
  input  logic              clk,
  input  logic              rst_n,
  input  logic [1:0]        lvl,
  input  logic              stop,           // no new lanes; ends the current dispatch
  input  logic              a_go,
  input  logic [2*NUNI-1:0] a_slots,
  output logic              a_done,         // all 16 ExpandA lanes complete (level)
  input  logic              g_go,
  input  logic              g_mode,         // 0 SampleY, 1 ExpandS
  output logic              g_done,
  input  logic              c_go,
  input  logic              u_go,
  output logic              idle,
  // farm
  output logic              ctx_start,
  output logic [2:0]        ctx_id,
  output logic [7:0]        ctx_tag,
  output logic [1:0]        ctx_seed_slot,
  output logic [7:0]        ctx_seed_len,
  output logic              ctx_has_lane,
  output logic [3:0]        ctx_lane,
  output logic [11:0]       ctx_gen_bytes,
  output logic              ctx_multi,
  output logic [7:0]        ctx_prio_hi,
  input  logic [7:0]        ctx_busy,
  // samplers
  output logic [2*NUNI-1:0] uni_start,
  output logic [3:0]        uni_lane,
  input  logic [2*NUNI-1:0] uni_done,
  output logic [3:0]        gs_start,
  output logic [3:0]        gs_lane,
  output logic              gs_mode,
  input  logic [3:0]        gs_done,
  output logic              ch_start,
  output logic              uv_start
);
  localparam int NS = 2 * NUNI;
  function automatic logic [2:0] uctx(input int s);
    int base;
    base = (s / 2 == 0) ? 4 : (s / 2 == 1) ? 0 : 2;
    return 3'(base + (s % 2));
  endfunction

  logic [NS-1:0] a_used;
  logic [4:0]    a_next, a_cnt;
  logic          a_act;
  logic [3:0]    g_used;
  logic [4:0]    g_next, g_cnt;
  logic          g_act, gm_q;
  logic          c_pend, u_pend;

  // free slots
  logic [NS-1:0] a_free;
  logic [3:0]    g_free;
  always_comb begin
    for (int s = 0; s < NS; s++) a_free[s] = a_slots[s] && !a_used[s] && !ctx_busy[uctx(s)];
    for (int c = 0; c < 4; c++)  g_free[c] = !g_used[c] && !ctx_busy[c];
  end
  logic a_want, g_want;
  assign a_want = a_act && !stop && (a_next != 5'd16) && (|a_free);
  assign g_want = g_act && !stop && (g_next != 5'd16) && (|g_free);
  logic [2:0] a_sel;
  logic [1:0] g_sel;
  always_comb begin
    a_sel = '0;
    for (int s = NS - 1; s >= 0; s--) if (a_free[s]) a_sel = 3'(s);
    g_sel = '0;
    for (int c = 3; c >= 0; c--) if (g_free[c]) g_sel = 2'(c);
  end

  logic [4:0] n_ud, n_gd;
  always_comb begin
    n_ud = '0; n_gd = '0;
    for (int s = 0; s < NS; s++) n_ud = n_ud + {4'd0, uni_done[s]};
    for (int c = 0; c < 4; c++)  n_gd = n_gd + {4'd0, gs_done[c]};
  end
  logic do_c, do_u, do_a, do_g;
  assign do_c = c_pend && !ctx_busy[6];
  assign do_u = !do_c && u_pend && !ctx_busy[7];
  assign do_a = !do_c && !do_u && a_want;
  assign do_g = !do_c && !do_u && !do_a && g_want;

  always_comb begin
    ctx_start = do_c | do_u | do_a | do_g;
    ctx_id = '0; ctx_tag = '0; ctx_seed_slot = '0; ctx_seed_len = '0; ctx_has_lane = 1'b1;
    ctx_lane = '0; ctx_gen_bytes = '0; ctx_multi = 1'b0;
    uni_start = '0; gs_start = '0; ch_start = 1'b0; uv_start = 1'b0;
    if (do_c) begin
      ctx_id = 3'd6; ctx_tag = DS_SAMPLE_C; ctx_seed_slot = 2'd2; ctx_seed_len = 8'(f_csb(lvl));
      ctx_lane = 4'd0; ctx_gen_bytes = 12'(f_samplec_draw(lvl));
      ch_start = 1'b1;
    end else if (do_u) begin
      ctx_id = 3'd7; ctx_tag = DS_IRS; ctx_seed_slot = 2'd1; ctx_seed_len = 8'(f_seedbytes(lvl));
      ctx_has_lane = 1'b0; ctx_gen_bytes = 12'(f_tau(lvl) * 18);
      uv_start = 1'b1;
    end else if (do_a) begin
      ctx_id = uctx(int'(a_sel)); ctx_tag = DS_EXPAND_A; ctx_seed_slot = 2'd0;
      ctx_seed_len = 8'(f_seedbytes(lvl)); ctx_lane = a_next[3:0];
      ctx_gen_bytes = 12'(f_uniform_draw(lvl));
      uni_start[a_sel] = 1'b1;
    end else if (do_g) begin
      ctx_id = {1'b0, g_sel}; ctx_seed_slot = 2'd1; ctx_lane = g_next[3:0]; ctx_multi = 1'b1;
      if (gm_q) begin
        ctx_tag = DS_EXPAND_S; ctx_seed_len = 8'(f_csb(lvl)); ctx_gen_bytes = 12'(GAUSS_BLOCK_S);
      end else begin
        ctx_tag = DS_SAMPLE_Y; ctx_seed_len = 8'(f_seedbytes(lvl)); ctx_gen_bytes = 12'(f_gauss_block_y(lvl));
      end
      gs_start[g_sel] = 1'b1;
    end
  end
  assign uni_lane    = a_next[3:0];
  assign gs_lane     = g_next[3:0];
  assign gs_mode     = gm_q;
  assign ctx_prio_hi = 8'hF0;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      a_used <= '0; a_next <= '0; a_cnt <= '0; a_act <= 1'b0;
      g_used <= '0; g_next <= '0; g_cnt <= '0; g_act <= 1'b0; gm_q <= 1'b0;
      c_pend <= 1'b0; u_pend <= 1'b0;
    end else begin
      if (a_go) begin a_act <= 1'b1; a_next <= '0; a_cnt <= '0; end
      else begin
        if (do_a) a_next <= a_next + 5'd1;
        a_cnt <= a_cnt + n_ud;
        if (a_cnt == 5'd16) a_act <= 1'b0;
      end
      for (int s = 0; s < NS; s++) begin
        if (uni_start[s]) a_used[s] <= 1'b1;
        else if (uni_done[s]) a_used[s] <= 1'b0;
      end
      if (g_go) begin g_act <= 1'b1; g_next <= '0; g_cnt <= '0; gm_q <= g_mode; end
      else begin
        if (do_g) g_next <= g_next + 5'd1;
        g_cnt <= g_cnt + n_gd;
        if (g_cnt == 5'd16) g_act <= 1'b0;
      end
      for (int c = 0; c < 4; c++) begin
        if (gs_start[c]) g_used[c] <= 1'b1;
        else if (gs_done[c]) g_used[c] <= 1'b0;
      end
      if (c_go) c_pend <= 1'b1; else if (do_c) c_pend <= 1'b0;
      if (u_go) u_pend <= 1'b1; else if (do_u) u_pend <= 1'b0;
      // stop (abort) also ends the ExpandA / Gauss lane dispatch: undispatched lanes of an aborted
      // op must not be launched once stop drops at the next command accept
      if (stop) begin c_pend <= 1'b0; u_pend <= 1'b0; a_act <= 1'b0; g_act <= 1'b0; end
    end
  end

  assign a_done = (a_cnt == 5'd16);
  assign g_done = (g_cnt == 5'd16);
  assign idle   = (a_used == '0) && (g_used == '0) && !c_pend && !u_pend;
endmodule
