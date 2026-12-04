`timescale 1ns/1ps
// Matrix-A row generator: NR consecutive rows i0..i0+NR-1 in lockstep, row r on Keccak
// core r (SHAKE128(seedA || LE32(i))).
// Presents one 16-byte word of each of the NR rows at a time (src_w[r]),
// word index running 0..RW-1 per row (RW = ceil(rb/16); the last word holds
// 8 valid bytes when rb mod 16 = 8, upper half zero, src_half=1).
// The consumer pops a word with src_pop.  After the last word of a group the
// generator moves to the next group (i0 += NR) until 'ngroups' groups are done.
module scl_agen #(parameter NR = 32) (
    input  wire          clk,
    input  wire          rst_n,
    input  wire          start,
    input  wire [127:0]  seed,        // seedA (byte i at [8i+7:8i])
    input  wire [11:0]   rb,          // row bytes
    input  wire [9:0]    ngroups,     // m/NR
    output wire          busy,
    // word source
    output wire          src_v,
    output wire [128*NR-1:0] src_w,   // row r word at [128r +: 128]
    output wire          src_half,
    output wire          src_last,    // last word of the row group
    input  wire          src_pop,
    // Keccak cores 0..NR-1 (common control, per-core data)
    output wire          k_init,
    output wire [1600*NR-1:0] k_init_state,
    output wire          k_perm,
    output wire          k_stall,
    output wire          k_shift,
    output wire          k_shift2,
    input  wire          k_busy,      // core 0
    input  wire          k_done,
    input  wire          k_at_last,
    input  wire [128*NR-1:0] k_lane01,  // core r stage {lane1,lane0} at [128r +: 128]
    input  wire [128*NR-1:0] k_lane23   // core r stage {lane3,lane2}
);
  reg         run;
  reg  [9:0]  grp;          // current group
  reg  [9:0]  ng;
  reg  [7:0]  rw;           // words per row
  reg  [7:0]  wi;           // next word to present
  reg  [11:0] rbq;
  wire        half_last = (rbq[3] == 1'b1);   // rb mod 16 == 8
  assign busy = run;
  wire last_w = (wi == rw - 8'd1);
  assign src_half = last_w && half_last;
  assign src_last = last_w;

  reg  [4:0]  kav;          // lanes available in stage
  reg  [8:0]  klanes;       // lanes still to deliver for the row (excluding hold)
  reg  [8:0]  kneed;        // lanes still to be produced into the stage (beyond capture)
  reg         khold_v;
  reg  [64*NR-1:0] khold;   // held lane per row
  reg         kstarted;
  reg  [9:0]  kpg;          // next producer group to start
  // init state per core
  genvar r;
  generate
    for (r = 0; r < NR; r = r + 1) begin : g_ki
      wire [31:0] rowi = {22'd0, kpg} * NR + r;
      assign k_init_state[1600*r +: 1600] = {256'd0, 64'h8000000000000000, 1088'd0,
                                             {24'd0, 8'h1f, rowi}, seed};
    end
  endgenerate
  // The stage shift is applied one cycle after the lanes are taken (sh_q, registered), so the
  // shift enable of every core's stage comes from a register. Until it is applied the logical
  // stage lanes 0/1 are the physical lanes sh_q, sh_q+1.
  reg  [1:0] sh_q;
  reg  [128*NR-1:0] k_l01;
  integer q;
  always @(*) begin
    for (q = 0; q < NR; q = q + 1)
      case (sh_q)
        2'd1:    k_l01[128*q +: 128] = {k_lane23[128*q +: 64], k_lane01[128*q + 64 +: 64]};
        2'd2:    k_l01[128*q +: 128] = k_lane23[128*q +: 128];
        default: k_l01[128*q +: 128] = k_lane01[128*q +: 128];
      endcase
  end
  // word from stage
  wire k_lastlane = (klanes == 9'd1);
  wire k_word_hold = khold_v && (kav >= 5'd1);
  wire k_word_two  = !khold_v && (kav >= 5'd2) && (klanes >= 9'd2);
  wire k_word_half = !khold_v && (kav >= 5'd1) && k_lastlane;
  wire k_to_hold   = !khold_v && (kav == 5'd1) && !k_lastlane;
  assign src_v = run && kstarted && (k_word_hold || k_word_two || k_word_half);
  reg [128*NR-1:0] k_w;
  always @(*) begin
    for (q = 0; q < NR; q = q + 1) begin
      if (k_word_hold) k_w[128*q +: 128] = {k_l01[128*q +: 64], khold[64*q +: 64]};
      else if (k_word_half) k_w[128*q +: 128] = {64'd0, k_l01[128*q +: 64]};
      else k_w[128*q +: 128] = k_l01[128*q +: 128];
    end
  end
  assign src_w = k_w;
  wire k_pop = src_v && src_pop;
  wire u_two = k_pop && k_word_two;
  wire u_one = (k_pop && (k_word_hold || k_word_half)) || (run && kstarted && k_to_hold);
  wire [4:0] k_used = u_two ? 5'd2 : (u_one ? 5'd1 : 5'd0);
  assign k_shift2 = (sh_q == 2'd2);
  assign k_shift  = (sh_q == 2'd1);
  // the last round completes once the stage is empty (registered level only: the
  // stall gates every core's state register)
  assign k_stall = k_at_last && (kav != 5'd0);
  wire k_issue_ok = run && ((k_at_last && !k_stall) || !k_busy) && ((kneed != 9'd0) || (kpg < ng));
  assign k_perm = k_issue_ok && (kneed != 9'd0);
  assign k_init = k_issue_ok && (kneed == 9'd0);

  integer i;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      run <= 1'b0; kstarted <= 1'b0; khold_v <= 1'b0; sh_q <= 2'd0;
    end else begin
      sh_q <= (run && !start) ? k_used[1:0] : 2'd0;
      if (start && !run) begin
        run <= 1'b1; grp <= 10'd0; ng <= ngroups; rbq <= rb;
        rw <= rb[11:4] + {7'd0, (rb[3:0] != 4'd0)};
        wi <= 8'd0;
        kstarted <= 1'b0; khold_v <= 1'b0; kav <= 5'd0; kpg <= 10'd0; kneed <= 9'd0;
      end else if (run) begin
        // ---------- word index / group progression ----------
        if (k_pop) begin
          if (last_w) begin
            wi <= 8'd0;
            if (grp + 10'd1 == ng) run <= 1'b0;
            grp <= grp + 10'd1;
          end else wi <= wi + 8'd1;
        end
        // producer: issue the next permutation (or the next group's absorb) so that it
        // starts the cycle the current one finishes; kneed counts lanes not yet issued
        if (k_perm) kneed <= (kneed > 9'd21) ? kneed - 9'd21 : 9'd0;
        if (k_init) begin
          kneed <= {rbq[11:3]} - 9'd21; kpg <= kpg + 10'd1;
          if (!kstarted) begin kstarted <= 1'b1; klanes <= {rbq[11:3]}; end
        end
        if (kstarted) begin
          kav <= kav - k_used;
          if (u_one && k_to_hold && !k_pop) begin
            khold_v <= 1'b1;
            for (i = 0; i < NR; i = i + 1) khold[64*i +: 64] <= k_l01[128*i +: 64];
          end
          if (k_pop) begin
            if (k_word_hold) begin khold_v <= 1'b0; klanes <= klanes - 9'd2; end
            else if (k_word_two) klanes <= klanes - 9'd2;
            else klanes <= klanes - 9'd1;
          end
          if (k_done) kav <= 5'd21 - k_used;
          // consumer group finished: discard leftover stage lanes, switch to the next group
          if (k_pop && last_w) begin
            khold_v <= 1'b0; kav <= 5'd0; klanes <= {rbq[11:3]};
            if (grp + 10'd1 == ng) kstarted <= 1'b0;
          end
        end
      end
    end
  end
endmodule
