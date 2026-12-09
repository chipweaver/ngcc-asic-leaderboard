// chal_sampler: SampleC consumer on farm context CTX (default 6; Generate size SAMPLEC_DRAW, a
// multiple of 32, so blocks are always full).
// Partial Fisher-Yates exactly as sample_c(): for i = n-TAU .. n-1: draw BN-byte LE values
// j = v & (2^DN-1) until j <= i; c[i] = c[j]; c[j] = 1. One draw per cycle.
// Results: the n-bit bitmap c_bitmap (bit k = coefficient k; bits >= n are 0), valid from the end
// of the draw phase until the next start, and the ascending positions j_1 < ... < j_TAU as a
// valid/ready stream (pos_k = 0..TAU-1, pos_last on the TAU-th). done pulses after the last
// position is accepted.
// Integration: start together with the farm ctx_start of context CTX; do not restart before the
// farm reports the context idle.
module chal_sampler #(
  parameter int FD  = 4,                     // block FIFO depth (= max outstanding credits)
  parameter int CTX = 6
) (
  input  logic          clk,
  input  logic          rst_n,
  input  logic [1:0]    lvl,
  input  logic          start,
  output logic          busy,
  output logic          done,
  // farm block bus
  input  logic          blk_valid,
  input  logic [2:0]    blk_ctx,
  input  logic [255:0]  blk_data,
  input  logic [5:0]    blk_nbytes,
  input  logic          blk_gen_last,
  input  logic [15:0]   blk_seq,
  output logic [7:0]    credit_inc,
  output logic [7:0]    ctx_stop,
  // results
  output logic [1023:0] c_bitmap,
  output logic          bitmap_valid,
  output logic          pos_valid,
  output logic [6:0]    pos_k,
  output logic [9:0]    pos_j,
  output logic          pos_last,
  input  logic          pos_ready
);
  import shuttle_pkg::*;

  localparam int PW = (FD > 1) ? $clog2(FD) : 1;

  // ---------------- per-level constants ----------------
  logic [10:0] nn;                           // n
  logic [10:0] i0;                           // n - TAU
  logic [9:0]  dnmask;
  logic        bn2;                          // BN == 2
  logic [6:0]  taum1;                        // TAU - 1
  always_comb begin
    nn     = 11'(f_n(lvl));
    i0     = 11'(f_n(lvl) - f_tau(lvl));
    dnmask = (lvl == 2'd0) ? 10'h0FF : (lvl == 2'd1) ? 10'h1FF : 10'h3FF;
    bn2    = (lvl != 2'd0);
    taum1  = 7'(f_tau(lvl) - 1);
  end

  typedef enum logic [1:0] {S_IDLE, S_DRAW, S_SCAN} st_t;
  st_t st;

  logic [255:0]  fifo [FD];
  logic [PW:0]   fcnt, outst;
  logic [PW-1:0] wp, rp;
  logic [4:0]    bp;                         // byte pointer in the head block
  logic [10:0]   ii;                         // Fisher-Yates index i
  logic [3:0]    wi;                         // scan word index
  logic [63:0]   cw;                         // scan word (bits cleared as emitted)
  logic          cw_ld;                      // cw holds word wi
  logic [6:0]    nk;                         // positions emitted so far

  // ---------------- draw datapath ----------------
  logic [15:0] raw;
  logic [9:0]  jj;
  logic        have, acc_j, pop;
  assign raw   = 16'(fifo[rp] >> {bp, 3'd0});
  assign jj    = (bn2 ? raw[9:0] : {2'b00, raw[7:0]}) & dnmask;
  assign have  = (st == S_DRAW) && (fcnt != '0);
  assign acc_j = have && ({1'b0, jj} <= ii);
  assign pop   = have && (bp == (bn2 ? 5'd30 : 5'd31));

  logic in_ok, grant;
  assign in_ok = blk_valid && (blk_ctx == 3'(CTX)) && (st == S_DRAW);
  assign grant = (st == S_DRAW) && (outst < (PW+1)'(FD));

  // ---------------- scan datapath ----------------
  logic [5:0] ffs;
  logic       cw_nz;
  always_comb begin
    ffs = '0;
    for (int b = 63; b >= 0; b--) if (cw[b]) ffs = 6'(b);
  end
  assign cw_nz = |cw;
  logic emit;
  assign emit = (st == S_SCAN) && cw_ld && cw_nz && (nk <= taum1) && (!pos_valid || pos_ready);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st <= S_IDLE; fcnt <= '0; outst <= '0; wp <= '0; rp <= '0; bp <= '0; ii <= '0;
      wi <= '0; cw_ld <= 1'b0; pos_valid <= 1'b0; pos_k <= '0; pos_j <= '0; pos_last <= 1'b0;
      nk <= '0; done <= 1'b0; bitmap_valid <= 1'b0; c_bitmap <= '0;
      credit_inc <= '0; ctx_stop <= '0;
    end else begin
      done       <= 1'b0;
      credit_inc <= '0;
      ctx_stop   <= '0;
      if (start) begin
        st <= S_DRAW; fcnt <= '0; outst <= '0; wp <= '0; rp <= '0; bp <= '0; ii <= i0;
        wi <= '0; cw_ld <= 1'b0; pos_valid <= 1'b0; pos_k <= '0; pos_last <= 1'b0; nk <= '0;
        bitmap_valid <= 1'b0; c_bitmap <= '0;
      end else begin
        case (st)
          S_DRAW: begin
            credit_inc[CTX] <= grant;
            if (in_ok) wp <= (wp == PW'(FD-1)) ? '0 : wp + 1'b1;
            if (pop)   rp <= (rp == PW'(FD-1)) ? '0 : rp + 1'b1;
            fcnt  <= fcnt + (in_ok ? 1'b1 : 1'b0) - (pop ? 1'b1 : 1'b0);
            outst <= outst + (grant ? 1'b1 : 1'b0) - (pop ? 1'b1 : 1'b0);
            if (have) bp <= pop ? 5'd0 : bp + (bn2 ? 5'd2 : 5'd1);
            if (acc_j) begin
              c_bitmap[ii[9:0]] <= c_bitmap[jj];
              c_bitmap[jj]      <= 1'b1;
              ii                <= ii + 11'd1;
              if (ii + 11'd1 == nn) begin
                st              <= S_SCAN;
                ctx_stop[CTX]   <= 1'b1;
                bitmap_valid    <= 1'b1;
              end
            end
          end
          S_SCAN: begin
            if (pos_valid && pos_ready) begin
              pos_valid <= 1'b0;
              if (pos_last) begin
                st   <= S_IDLE;
                done <= 1'b1;
              end
            end
            if (!cw_ld) begin
              cw_ld <= 1'b1;                 // cw loaded below from word wi
            end else if (!cw_nz) begin
              wi    <= wi + 4'd1;
              cw_ld <= 1'b0;
            end
            if (emit) begin
              pos_valid <= 1'b1;
              pos_j     <= {wi, ffs};
              pos_k     <= nk;
              pos_last  <= (nk == taum1);
              nk        <= nk + 7'd1;
            end
          end
          default: ;
        endcase
      end
    end
  end

  // FIFO storage and scan word (datapath)
  always_ff @(posedge clk) begin
    if (in_ok) fifo[wp] <= blk_data;
    if (st == S_SCAN) begin
      if (!cw_ld)    cw <= c_bitmap[{wi, 6'd0} +: 64];
      else if (emit) cw[ffs] <= 1'b0;
    end
  end

  assign busy = (st != S_IDLE);

  logic unused;
  assign unused = ^{blk_nbytes, blk_gen_last, blk_seq};

endmodule
