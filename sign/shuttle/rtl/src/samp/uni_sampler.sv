// uni_sampler: ExpandA consumer on farm contexts CTX0 and CTX0+1 (default 4, 5), one lane each.
// Writes complete 16-coefficient rows into astore: Â poly p (flat/n) at astore poly p, a_gen poly i
// at astore poly EM*ELL+i (row address = poly*(n/16) + coeff/16). Row writes may be refused
// (ast_wready = 0); the lanes then hold their row and throttle via credits.
//
// Integration rules:
//  - start[s] (pulse) begins a lane on slot s with lane index start_lane; the sequencer issues the
//    farm ctx_start for context CTX0+s in the same cycle (credits are only issued from the
//    following cycle on). A slot must not be restarted before the farm reports the context idle
//    (ctx_busy = 0) -- blocks of a finished lane still in flight would otherwise be taken as the
//    new lane's data.
//  - credit_inc/ctx_stop are full 8-bit vectors (only bits CTX0, CTX0+1 driven), OR them with the
//    other consumers' vectors.
module uni_sampler #(
  parameter int FD   = 4,                    // per-lane block FIFO depth
  parameter int CTX0 = 4
) (
  input  logic         clk,
  input  logic         rst_n,
  input  logic [1:0]   lvl,
  input  logic [1:0]   start,
  input  logic [3:0]   start_lane,
  output logic [1:0]   busy,
  output logic [1:0]   done,
  // farm block bus
  input  logic         blk_valid,
  input  logic [2:0]   blk_ctx,
  input  logic [255:0] blk_data,
  input  logic [5:0]   blk_nbytes,
  input  logic         blk_gen_last,
  input  logic [15:0]  blk_seq,
  output logic [7:0]   credit_inc,
  output logic [7:0]   ctx_stop,
  // astore row write port
  output logic         ast_wvalid,
  output logic [8:0]   ast_wrow,
  output logic [255:0] ast_wdata,
  input  logic         ast_wready
);
  logic [1:0]   rv, rr, cr, sp;
  logic [8:0]   ra [2];
  logic [255:0] rd [2];

  for (genvar s = 0; s < 2; s++) begin : g_lane
    uni_lane #(.FD(FD)) u_lane (
      .clk, .rst_n, .lvl,
      .start    (start[s]),
      .lane     (start_lane),
      .busy     (busy[s]),
      .done     (done[s]),
      .in_valid (blk_valid && (blk_ctx == 3'(CTX0 + s))),
      .in_data  (blk_data),
      .credit   (cr[s]),
      .stop     (sp[s]),
      .row_valid(rv[s]),
      .row_addr (ra[s]),
      .row_data (rd[s]),
      .row_ready(rr[s])
    );
  end

  // round-robin row arbiter (priority toggles after each granted write)
  logic pri;                                  // 0: slot 0 first
  logic sel;
  assign sel        = (rv[1] && (!rv[0] || pri));
  assign ast_wvalid = |rv;
  assign ast_wrow   = ra[sel];
  assign ast_wdata  = rd[sel];
  assign rr[0]      = ast_wready && !sel;
  assign rr[1]      = ast_wready && sel;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) pri <= 1'b0;
    else if (ast_wvalid && ast_wready) pri <= !sel;
  end

  always_comb begin
    credit_inc = '0;
    ctx_stop   = '0;
    credit_inc[CTX0]     = cr[0];
    credit_inc[CTX0 + 1] = cr[1];
    ctx_stop[CTX0]       = sp[0];
    ctx_stop[CTX0 + 1]   = sp[1];
  end

  // blk_nbytes / blk_gen_last / blk_seq are not needed: ExpandA blocks are always full (the
  // Generate size UNIFORM_DRAW is a multiple of 32) and arrive in order.
  logic unused;
  assign unused = ^{blk_nbytes, blk_gen_last, blk_seq};

endmodule
