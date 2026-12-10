// Counter-mode SM3 XOF farm: out = SM3(ds || BE32(start) || BE32(ct))
//   = compress(cv1, tail) ^ cv1, tail = {start, ct, 0x80000000, 0 x 12 words, 576}.
// Folded pipeline: 32 stages, stage s performs rounds 2s (phase 0) and 2s+1 (phase 1); every
// stage computes its round from its own registers; at the end of phase 1 every stage hands its
// registers to the next one and stage 0 takes the new token.  One token per 2 cycles.
//
// Message schedule: the tail block has only 64 variable bits (seed = {start, ct}); every W_k is
// an affine GF(2) function of the seed (sm3_tail_pkg, generated).  Instead of a 16-word window
// per stage, each stage carries the seed plus a 5-word window W_j..W_{j+4} (W'_j = W_j ^ W_{j+4}
// from registers); the word W_{j+5} that enters the window is computed by a flat XOR tree of
// the seed (a full cycle, off the round's critical path).  Words that do not depend on the seed
// are constants.
//
// Timing: token accepted in cycle t (tok_valid & tok_ready; tok_ready high every other cycle) ->
//         out_valid in cycle t+65 (CTX_SRAM=0) / t+66 (CTX_SRAM=1), fixed, in issue order,
//         no backpressure.
// A ctx_we in cycle t is seen by tokens accepted in cycles > t (a token accepted in cycle t
// reads the previous entry).  The entry must stay unchanged until the token's output
// (feed-forward read at the output).
module xof_farm_core
  import sm3_fn_pkg::*;
  import sm3_tail_pkg::*;
#(
  // 0: context table in flip-flops (two 16:1 read muxes); tok_ready = phase 1; latency 65.
  // 1: context table in two copies of 2 x sram_1rw(32x128) (input copy, feed-forward copy),
  //    read in phase 0 and written in phase 1; tok_ready = phase 0; latency 66; ctx_we must not
  //    be asserted in two consecutive cycles (a phase-0 write is buffered for one cycle).
  parameter bit CTX_SRAM = 1'b1
)
(
  input  logic         clk,
  input  logic         rst_n,
  input  logic         abort,
  input  logic         ctx_we,
  input  logic [3:0]   ctx_idx,
  input  logic [255:0] ctx_cv,
  input  logic         tok_valid,
  output logic         tok_ready,
  input  logic [3:0]   tok_ctx,
  input  logic [31:0]  tok_start,
  input  logic [31:0]  tok_ct,
  input  logic [7:0]   tok_user,
  output logic         out_valid,
  output logic [7:0]   out_user,
  output logic [255:0] out_data,
  // context-table SRAM interface (CTX_SRAM=1): copy I (input) and copy O (feed-forward),
  // each 32 x 256 (two sram_1rw 32x128 in xof_farm); read data valid the cycle after ce & ~we
  output logic         sr_ce_i,
  output logic         sr_ce_o,
  output logic         sr_we,
  output logic [4:0]   sr_a_i,
  output logic [4:0]   sr_a_o,
  output logic [255:0] sr_wdata,
  input  logic [255:0] sr_q_i,
  input  logic [255:0] sr_q_o
);
  localparam int S = 32;

  // W_idx of the tail block as a function of the seed (idx <= 67; larger idx: unused, 0)
  function automatic logic [31:0] tailw(input int idx, input logic [63:0] seed);
    logic [2047:0] m;
    logic [31:0]   w;
    m = tailw_mask(idx);
    for (int b = 0; b < 32; b++) w[b] = ^(seed & m[64*b +: 64]);
    return w ^ tailw_val(idx);
  endfunction

  // ---------------- phase ----------------
  logic ph;   // 0: rounds 2s, 1: rounds 2s+1 and hand-off at the end of the cycle
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) ph <= 1'b0; else if (abort) ph <= 1'b0; else ph <= ~ph;   // abort realigns the phase

  // ---------------- context table (CV1 per stream) + stage-0 inputs ----------------
  logic [255:0] cv_in0;        // CV1 of the token entering stage 0 (valid in the hand-off cycle)
  logic [255:0] cv_ff;         // CV1 of the token leaving stage 31 (valid in the hand-off cycle)
  logic [63:0]  in_sd;         // token fields entering stage 0
  logic         in_v;
  logic [3:0]   in_c;
  logic [7:0]   in_u;
  logic [3:0]   c_last;        // context of stage 31

  generate
    if (!CTX_SRAM) begin : g_ff
      logic [255:0] ctab [0:15];
      always_ff @(posedge clk) if (ctx_we) ctab[ctx_idx] <= ctx_cv;
      assign tok_ready = ph;
      assign cv_in0 = ctab[tok_ctx];
      assign cv_ff  = ctab[c_last];
      assign in_sd = {tok_start, tok_ct}; assign in_v = tok_valid; assign in_c = tok_ctx; assign in_u = tok_user;
      assign sr_ce_i = 1'b0; assign sr_ce_o = 1'b0; assign sr_we = 1'b0;
      assign sr_a_i = '0; assign sr_a_o = '0; assign sr_wdata = '0;
    end else begin : g_sram
      // token accepted in phase 0 into a pre-stage; its CV1 is read from copy I in that cycle
      assign tok_ready = ~ph;
      logic [63:0] p_sd; logic p_v; logic [3:0] p_c; logic [7:0] p_u;
      always_ff @(posedge clk) if (!ph) begin p_sd <= {tok_start, tok_ct}; p_c <= tok_ctx; p_u <= tok_user; end
      always_ff @(posedge clk or negedge rst_n)
        if (!rst_n) p_v <= 1'b0; else if (abort) p_v <= 1'b0; else if (!ph) p_v <= tok_valid;
      assign in_sd = p_sd; assign in_v = p_v; assign in_c = p_c; assign in_u = p_u;
      // writes: in phase 1; a phase-0 request waits one cycle in wq
      logic wq_v; logic [3:0] wq_i; logic [255:0] wq_d;
      always_ff @(posedge clk or negedge rst_n)
        if (!rst_n) wq_v <= 1'b0; else wq_v <= ~ph & ctx_we;
      always_ff @(posedge clk) if (~ph & ctx_we) begin wq_i <= ctx_idx; wq_d <= ctx_cv; end
      wire         w_en  = ph & (wq_v | ctx_we);
      wire [3:0]   w_idx = wq_v ? wq_i : ctx_idx;
      wire [255:0] w_dat = wq_v ? wq_d : ctx_cv;
      // copy I: read tok_ctx in phase 0; copy O: read stage 31's context in phase 0
      assign sr_ce_i  = w_en | (~ph & tok_valid);
      assign sr_ce_o  = w_en | ~ph;
      assign sr_we    = ph;
      assign sr_a_i   = {1'b0, ph ? w_idx : tok_ctx};
      assign sr_a_o   = {1'b0, ph ? w_idx : c_last};
      assign sr_wdata = w_dat;
      assign cv_in0   = sr_q_i;
      assign cv_ff    = sr_q_o;
`ifndef SYNTHESIS
      always @(posedge clk) if (rst_n && ph && wq_v && ctx_we)
        $error("xof_farm_core: ctx_we in two consecutive cycles (CTX_SRAM=1)");
`endif
    end
  endgenerate

  // ---------------- stages ----------------
  logic [255:0] ro   [0:S-1];          // round output of stage s (this cycle)
  logic [159:0] wo   [0:S-1];          // window shifted by one word (+ new word)
  logic [63:0]  sdq  [0:S-1];
  logic         vq   [0:S-1];
  logic [3:0]   cq   [0:S-1];
  logic [7:0]   uq   [0:S-1];

  genvar s, k;
  generate
    for (s = 0; s < S; s++) begin : stg
      localparam int J0 = 2*s;         // round in phase 0
      logic [255:0] sr;                // state A..H
      logic [63:0]  sd;                // seed {start, ct}
      logic [31:0]  wr [0:4];          // window registers (only the variable ones survive)
      logic [31:0]  wv [0:4];          // window values with constant words folded in
      logic [31:0]  wn;                // W_{j+5} (enters the window)
      logic         v_r;
      logic [3:0]   c_r;
      logic [7:0]   u_r;

      for (k = 0; k < 5; k++) begin : wvsel
        localparam bit C0 = tailw_const(J0 + k);
        localparam bit C1 = tailw_const(J0 + 1 + k);
        localparam logic [31:0] V0 = tailw_val(J0 + k);
        localparam logic [31:0] V1 = tailw_val(J0 + 1 + k);
        if (C0 && C1)      assign wv[k] = ph ? V1 : V0;
        else if (C0)       assign wv[k] = ph ? wr[k] : V0;
        else if (C1)       assign wv[k] = ph ? V1 : wr[k];
        else               assign wv[k] = wr[k];
      end

      assign wn    = ph ? tailw(J0 + 6, sd) : tailw(J0 + 5, sd);
      assign ro[s] = sm3_round(sr, wv[0], wv[0] ^ wv[4],
                               ph ? tjrot(J0 + 1) : tjrot(J0), (J0 >= 16));
      assign wo[s] = {wv[1], wv[2], wv[3], wv[4], wn};

      // inputs handed over at the end of phase 1
      logic [255:0] sp;
      logic [159:0] wp;
      logic [63:0]  dp;
      logic         vp;
      logic [3:0]   cp;
      logic [7:0]   up;
      if (s == 0) begin : first
        assign sp = cv_in0;
        assign wp = {in_sd, 32'h80000000, 32'd0, 32'd0};
        assign dp = in_sd;
        assign vp = in_v; assign cp = in_c; assign up = in_u;
      end else begin : rest
        assign sp = ro[s-1];
        assign wp = wo[s-1];
        assign dp = sdq[s-1];
        assign vp = vq[s-1]; assign cp = cq[s-1]; assign up = uq[s-1];
      end

      always_ff @(posedge clk) begin
        sr <= ph ? sp : ro[s];
        for (int q = 0; q < 5; q++) wr[q] <= ph ? wp[159-32*q -: 32] : wo[s][159-32*q -: 32];
        if (ph) begin sd <= dp; c_r <= cp; u_r <= up; end
      end
      always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)      v_r <= 1'b0;
        else if (abort)  v_r <= 1'b0;
        else if (ph)     v_r <= vp;
      end
      assign sdq[s] = sd; assign vq[s] = v_r; assign cq[s] = c_r; assign uq[s] = u_r;
    end
  endgenerate

  // ---------------- output (feed-forward) ----------------
  assign c_last = cq[S-1];
  always_ff @(posedge clk) begin
    out_data <= ro[S-1] ^ cv_ff;
    out_user <= uq[S-1];
  end
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)      out_valid <= 1'b0;
    else if (abort)  out_valid <= 1'b0;
    else             out_valid <= ph & vq[S-1];
  end
endmodule

// Top: xof_farm_core plus, for CTX_SRAM=1, the four context-table macros.
module xof_farm #(parameter bit CTX_SRAM = 1'b1) (
  input  logic         clk,
  input  logic         rst_n,
  input  logic         abort,
  input  logic         ctx_we,
  input  logic [3:0]   ctx_idx,
  input  logic [255:0] ctx_cv,
  input  logic         tok_valid,
  output logic         tok_ready,
  input  logic [3:0]   tok_ctx,
  input  logic [31:0]  tok_start,
  input  logic [31:0]  tok_ct,
  input  logic [7:0]   tok_user,
  output logic         out_valid,
  output logic [7:0]   out_user,
  output logic [255:0] out_data
);
  logic         sr_ce_i, sr_ce_o, sr_we;
  logic [4:0]   sr_a_i, sr_a_o;
  logic [255:0] sr_wdata, sr_q_i, sr_q_o;

  xof_farm_core #(.CTX_SRAM(CTX_SRAM)) u_core (.*);

  generate
    if (CTX_SRAM) begin : g_sram
      for (genvar h = 0; h < 2; h++) begin : half
        sram_1rw #(.DEPTH(32), .WIDTH(128)) u_ci (.clk, .ce(sr_ce_i), .we(sr_we), .addr(sr_a_i),
          .wdata(sr_wdata[255-128*h -: 128]), .wmask({128{1'b1}}), .rdata(sr_q_i[255-128*h -: 128]));
        sram_1rw #(.DEPTH(32), .WIDTH(128)) u_co (.clk, .ce(sr_ce_o), .we(sr_we), .addr(sr_a_o),
          .wdata(sr_wdata[255-128*h -: 128]), .wmask({128{1'b1}}), .rdata(sr_q_o[255-128*h -: 128]));
      end
    end else begin : g_nosram
      assign sr_q_i = '0;
      assign sr_q_o = '0;
    end
  endgenerate
endmodule
