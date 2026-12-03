`timescale 1ns/1ps
// One vector lane: three rows of eight butterflies, the word commutators of the inter-word passes,
// the element wiring of the intra-word pass, the pointwise mode and the twiddle ROMs.
//
// Every input beat (in_vld) carries two words and its op descriptor; `in_first` marks the first beat of
// an op. Output beats (out_vld) carry two words.
//
//   kind 0  inter-word pass, nst = 1..3 stages. Input beat n carries units (kA, kB) of group n >> (nst-1):
//           forward: nst=3 (0,4) (2,6) (1,5) (3,7); nst=2 (0,2) (1,3); nst=1 (0,1)
//           inverse: (0,1) (2,3) (4,5) (6,7) (the first 2^(nst-1) of them)
//           Output beats: forward (0,1) (2,3) (4,5) (6,7); inverse in the forward input order.
//   kind 1  intra-word pass (the three finest stages, inside each word): beat n carries words 2n, 2n+1.
//   kind 2  pointwise: beat n carries words 2n, 2n+1 of a (in_a*), b (in_b*) and the addend c (in_c*).
//
// Latency from input beat to output beat (RL = 5): inter nst=1: 6, nst=2: 12, nst=3: 19; intra: 16;
// pointwise: 6.
// Rows are used at fixed offsets from the input beat: row 1 at +1; row 2 at +7 (inter, nst >= 2), +6 (intra)
// or +1 (pointwise); row 3 at +14 (inter, nst = 3) or +11 (intra). A new op may follow the previous one when
// its first output beat comes after the previous op's last output beat and it reaches every row after the
// previous op has left it; an intra pass of the other direction must additionally wait for the twiddle
// ROMs (until the previous op's last row-3 lookup, ten cycles after its last input beat).
module yy_lane #(parameter integer LANE = 0) (
    input  wire         clk,
    input  wire         rst_n,
    input  wire [1:0]   set,          // 0: 512, 1: 1024, 2: 2048
    // input beat with its op descriptor
    input  wire         in_vld,
    input  wire         in_first,
    input  wire [1:0]   in_kind,
    input  wire         in_inv,
    input  wire [3:0]   in_m0,        // pass: log2 of the first stage's m (forward) / hm (inverse)
    input  wire [1:0]   in_nst,
    input  wire [4:0]   in_pw,        // pointwise: {NOMUL, SQR, CONST, SUB, ADD}
    input  wire [255:0] in_a0,        // pass: first word; pointwise: a word 2n
    input  wire [255:0] in_a1,        // pass: second word; pointwise: a word 2n+1
    input  wire [255:0] in_b0,
    input  wire [255:0] in_b1,
    input  wire [255:0] in_c0,
    input  wire [255:0] in_c1,
    // output beat
    output wire         out_vld,
    output wire [255:0] out_0,
    output wire [255:0] out_1
);
  localparam [1:0] K_INTER = 2'd0, K_INTRA = 2'd1, K_PW = 2'd2;
  localparam integer DW = 14;                     // descriptor: {pw[4:0], nst[1:0], m0[3:0], inv, kind[1:0]}
  // pipeline stages (cycles after the input beat); RL is the latency of a butterfly row
  localparam integer RL = 5;
  localparam integer S_R1O = 1 + RL;              // row-1 outputs
  localparam integer S_R2E = 2 + RL;              // row-2 inputs, inter-word pass
  localparam integer S_R2A = 1 + RL;              // row-2 inputs, intra-word pass
  localparam integer S_R2EO = 2 + 2*RL;           // row-2 outputs, inter
  localparam integer S_R2AO = 1 + 2*RL;           // row-2 outputs, intra
  localparam integer S_R3E = 4 + 2*RL;            // row-3 inputs, inter
  localparam integer S_R3A = 1 + 2*RL;            // row-3 inputs, intra
  localparam integer S_R3EO = 4 + 3*RL;           // row-3 outputs, inter
  localparam integer S_R3AO = 1 + 3*RL;           // row-3 outputs, intra
  localparam integer NS = S_R3EO;                 // pipeline depth
  wire set2048 = (set == 2'd2);
  wire [3:0] logd = (set == 2'd0) ? 4'd9 : (set == 2'd1) ? 4'd10 : 4'd11;
  wire [30:0] r_const = (LANE == 0) ? 31'd262142 : (set2048 ? 31'd188414 : 31'd20478);   // 2^32 mod Q

  function automatic [247:0] strip(input [255:0] w);
    integer i;
    begin for (i = 0; i < 8; i = i + 1) strip[31*i +: 31] = w[32*i +: 31]; end
  endfunction
  function automatic [255:0] pad(input [247:0] w);
    integer i;
    begin for (i = 0; i < 8; i = i + 1) pad[32*i +: 32] = {1'b0, w[31*i +: 31]}; end
  endfunction
  // butterfly operand gathering inside one word: stride 4, 2, 1 -> {v[4], u[4]} (4 x 31 bits each)
  function automatic [247:0] gat4(input [247:0] w);
    begin gat4 = {w[31*4 +: 124], w[0 +: 124]}; end
  endfunction
  function automatic [247:0] gat2(input [247:0] w);
    begin
      gat2 = {w[31*7 +: 31], w[31*6 +: 31], w[31*3 +: 31], w[31*2 +: 31],
              w[31*5 +: 31], w[31*4 +: 31], w[31*1 +: 31], w[31*0 +: 31]};
    end
  endfunction
  function automatic [247:0] gat1(input [247:0] w);
    begin
      gat1 = {w[31*7 +: 31], w[31*5 +: 31], w[31*3 +: 31], w[31*1 +: 31],
              w[31*6 +: 31], w[31*4 +: 31], w[31*2 +: 31], w[31*0 +: 31]};
    end
  endfunction
  // inverse wiring: {o1[4], o0[4]} -> word
  function automatic [247:0] sca4(input [247:0] g);
    begin sca4 = g; end
  endfunction
  function automatic [247:0] sca2(input [247:0] g);
    reg [30:0] u0, u1, u2, u3, v0, v1, v2, v3;
    begin
      {v3, v2, v1, v0, u3, u2, u1, u0} = g;
      sca2 = {v3, v2, u3, u2, v1, v0, u1, u0};
    end
  endfunction
  function automatic [247:0] sca1(input [247:0] g);
    reg [30:0] u0, u1, u2, u3, v0, v1, v2, v3;
    begin
      {v3, v2, v1, v0, u3, u2, u1, u0} = g;
      sca1 = {v3, u3, v2, u2, v1, u1, v0, u0};
    end
  endfunction

  // ------------------------------------------------------------------ valid / descriptor pipeline
  // index k: the beat that entered k cycles ago (k = 0 is the input beat itself)
  reg  [NS:1]   vld_q;
  reg  [NS:1]   first_q;
  reg  [DW-1:0] dsc_q [1:NS];
  wire [DW-1:0] dsc_in = {in_pw, in_nst, in_m0, in_inv, in_kind};
  integer k;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin vld_q <= {NS{1'b0}}; first_q <= {NS{1'b0}}; end
    else begin vld_q <= {vld_q[NS-1:1], in_vld}; first_q <= {first_q[NS-1:1], in_vld & in_first}; end
  end
  always @(posedge clk) begin
    dsc_q[1] <= dsc_in;
    for (k = 2; k <= NS; k = k + 1) dsc_q[k] <= dsc_q[k-1];
  end
  function automatic [1:0] dk(input [DW-1:0] d);   begin dk = d[1:0]; end endfunction
  function automatic       di(input [DW-1:0] d);   begin di = d[2]; end endfunction
  function automatic [3:0] dm(input [DW-1:0] d);   begin dm = d[6:3]; end endfunction
  function automatic [1:0] dn(input [DW-1:0] d);   begin dn = d[8:7]; end endfunction
  function automatic [4:0] dp(input [DW-1:0] d);   begin dp = d[13:9]; end endfunction

  // row 1 works on stage 1; its twiddle lookup on stage 0. Rows 2 and 3 look their twiddles up one stage
  // before their input stage.
  wire r2_lk_inter = vld_q[S_R2E-1] & (dk(dsc_q[S_R2E-1]) == K_INTER) & (dn(dsc_q[S_R2E-1]) != 2'd1);
  wire r2_lk_intra = vld_q[S_R2A-1] & (dk(dsc_q[S_R2A-1]) == K_INTRA);
  wire r3_lk_inter = vld_q[S_R3E-1] & (dk(dsc_q[S_R3E-1]) == K_INTER) & (dn(dsc_q[S_R3E-1]) == 2'd3);
  wire r3_lk_intra = vld_q[S_R3A-1] & (dk(dsc_q[S_R3A-1]) == K_INTRA);
  wire [DW-1:0] d1_lk = dsc_in;
  wire [DW-1:0] d2_lk = r2_lk_inter ? dsc_q[S_R2E-1] : dsc_q[S_R2A-1];
  wire [DW-1:0] d3_lk = r3_lk_inter ? dsc_q[S_R3E-1] : dsc_q[S_R3A-1];
  wire r2_lk = r2_lk_inter | r2_lk_intra;
  wire r3_lk = r3_lk_inter | r3_lk_intra;
  wire r2_lk_first = r2_lk_inter ? first_q[S_R2E-1] : first_q[S_R2A-1];
  wire r3_lk_first = r3_lk_inter ? first_q[S_R3E-1] : first_q[S_R3A-1];

  // beat counters at the lookup stages (value = index of the beat being looked up)
  reg  [7:0] n1_q, n2_q, n3_q;
  wire [7:0] n1 = in_first ? 8'd0 : n1_q;
  wire [7:0] n2 = r2_lk_first ? 8'd0 : n2_q;
  wire [7:0] n3 = r3_lk_first ? 8'd0 : n3_q;
  reg  [1:0] ph2_q, ph3_q;                        // beat index (mod 4) of the beat at the row input
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin n1_q <= 8'd0; n2_q <= 8'd0; n3_q <= 8'd0; ph2_q <= 2'd0; ph3_q <= 2'd0; end
    else begin
      if (in_vld) n1_q <= n1 + 8'd1;
      if (r2_lk) begin n2_q <= n2 + 8'd1; ph2_q <= n2[1:0]; end
      if (r3_lk) begin n3_q <= n3 + 8'd1; ph3_q <= n3[1:0]; end
    end
  end

  // ------------------------------------------------------------------ twiddle index generation
  // inter-word passes: one table index per row and beat
  function automatic [7:0] inter_idx(input [1:0] row, input [DW-1:0] d, input [7:0] n, input [3:0] lg);
    reg [1:0] ns; reg [3:0] mm; reg [3:0] slog; reg [7:0] g, j, blk, big_m, x;
    begin
      ns = dn(d); mm = dm(d);
      g = n >> (ns - 2'd1);
      j = n & ((8'd1 << (ns - 2'd1)) - 8'd1);
      big_m = 8'd1 << mm;
      x = 8'd0;
      if (!di(d)) begin
        slog = lg - 4'd4 - mm - {2'd0, ns - 2'd1};
        blk = g >> slog;
        case (row)
          2'd1: x = big_m + blk;
          2'd2: x = (big_m << 1) + (blk << 1) + {7'd0, j[0]};
          default: x = (big_m << 2) + (blk << 2) + {6'd0, j[1:0]};
        endcase
      end else begin
        slog = lg - 4'd4 - mm;
        blk = g >> slog;
        case (row)
          2'd1: x = (big_m << 1) - 8'd1 - ((blk << (ns - 2'd1)) + j);
          2'd2: x = big_m - 8'd1 - ((ns == 2'd3) ? ((blk << 1) + {7'd0, j[1]}) : blk);
          default: x = (big_m >> 1) - 8'd1 - blk;
        endcase
      end
      inter_idx = x;
    end
  endfunction
  // intra-word pass: word index, complemented within log2(D/8) bits for the inverse direction
  function automatic [7:0] intra_w(input [7:0] w, input inv, input [3:0] lg);
    reg [7:0] msk;
    begin msk = (8'd1 << (lg - 4'd3)) - 8'd1; intra_w = inv ? (~w & msk) : w; end
  endfunction

  wire [7:0] x1 = inter_idx(2'd1, d1_lk, n1, logd);
  wire [7:0] x2 = inter_idx(2'd2, d2_lk, n2, logd);
  wire [7:0] x3 = inter_idx(2'd3, d3_lk, n3, logd);
  wire [30:0] twi1, twi2, twi3;
  yy_twrom_i #(.LANE(LANE)) u_rom_i1 (.set2048(set2048), .x(x1), .tw(twi1));
  yy_twrom_i #(.LANE(LANE)) u_rom_i2 (.set2048(set2048), .x(x2), .tw(twi2));
  yy_twrom_i #(.LANE(LANE)) u_rom_i3 (.set2048(set2048), .x(x3), .tw(twi3));

  // intra ROMs: A (stride-4 stage, one twiddle per word), B (stride 2, two), C (stride 1, four).
  // forward: row1 A, row2 B, row3 C; inverse: row1 C, row2 B, row3 A.
  wire a_use_r3 = r3_lk_intra & di(dsc_q[S_R3A-1]);                     // inverse intra beat at the row-3 lookup stage
  wire c_use_r3 = r3_lk_intra & ~di(dsc_q[S_R3A-1]);
  wire [7:0] wa0 = a_use_r3 ? intra_w({n3[6:0], 1'b0}, 1'b1, logd) : intra_w({n1[6:0], 1'b0}, 1'b0, logd);
  wire [7:0] wa1 = a_use_r3 ? intra_w({n3[6:0], 1'b1}, 1'b1, logd) : intra_w({n1[6:0], 1'b1}, 1'b0, logd);
  wire [7:0] wb0 = intra_w({n2[6:0], 1'b0}, di(dsc_q[S_R2A-1]), logd);
  wire [7:0] wb1 = intra_w({n2[6:0], 1'b1}, di(dsc_q[S_R2A-1]), logd);
  wire [7:0] wc0 = c_use_r3 ? intra_w({n3[6:0], 1'b0}, 1'b0, logd) : intra_w({n1[6:0], 1'b0}, 1'b1, logd);
  wire [7:0] wc1 = c_use_r3 ? intra_w({n3[6:0], 1'b1}, 1'b0, logd) : intra_w({n1[6:0], 1'b1}, 1'b1, logd);
  wire [30:0]  ra0, ra1;
  wire [61:0]  rb0, rb1;
  wire [123:0] rc0, rc1;
  yy_twrom_a #(.LANE(LANE)) u_rom_a0 (.set(set), .w(wa0), .t(ra0));
  yy_twrom_a #(.LANE(LANE)) u_rom_a1 (.set(set), .w(wa1), .t(ra1));
  yy_twrom_b #(.LANE(LANE)) u_rom_b0 (.set(set), .w(wb0), .t(rb0));
  yy_twrom_b #(.LANE(LANE)) u_rom_b1 (.set(set), .w(wb1), .t(rb1));
  yy_twrom_c #(.LANE(LANE)) u_rom_c0 (.set(set), .w(wc0), .t(rc0));
  yy_twrom_c #(.LANE(LANE)) u_rom_c1 (.set(set), .w(wc1), .t(rc1));

  // twiddle bundles of the three rows (registered at the lookup stage)
  function automatic [123:0] rep4(input [30:0] t);  begin rep4 = {4{t}}; end endfunction
  function automatic [123:0] rev4(input [123:0] t); begin rev4 = {t[30:0], t[61:31], t[92:62], t[123:93]}; end endfunction
  function automatic [123:0] dup2(input [61:0] t);  begin dup2 = {t[61:31], t[61:31], t[30:0], t[30:0]}; end endfunction
  function automatic [123:0] dup2r(input [61:0] t); begin dup2r = {t[30:0], t[30:0], t[61:31], t[61:31]}; end endfunction
  reg [247:0] tw1_q, tw2_q, tw3_q;
  always @(posedge clk) begin
    if (in_vld) begin
      if (in_kind == K_INTER) tw1_q <= {8{twi1}};
      else tw1_q <= in_inv ? {rev4(rc1), rev4(rc0)} : {rep4(ra1), rep4(ra0)};
    end
    if (r2_lk) begin
      if (r2_lk_inter) tw2_q <= {8{twi2}};
      else tw2_q <= di(dsc_q[S_R2A-1]) ? {dup2r(rb1), dup2r(rb0)} : {dup2(rb1), dup2(rb0)};
    end
    if (r3_lk) begin
      if (r3_lk_inter) tw3_q <= {8{twi3}};
      else tw3_q <= di(dsc_q[S_R3A-1]) ? {rep4(ra1), rep4(ra0)} : {rc1, rc0};
    end
  end

  // ------------------------------------------------------------------ input registers (stage 1)
  reg [247:0] a0_q, a1_q, b0_q, b1_q, c0_q, c1_q;
  always @(posedge clk) begin
    if (in_vld) begin
      a0_q <= strip(in_a0); a1_q <= strip(in_a1);
      if (in_kind == K_PW) begin
        b0_q <= strip(in_b0); b1_q <= strip(in_b1); c0_q <= strip(in_c0); c1_q <= strip(in_c1);
      end
    end
  end

  // ------------------------------------------------------------------ row 1 (stage 1 -> outputs at stage S_R1O)
  wire [DW-1:0] d1 = dsc_q[1];
  wire [247:0] g1a = di(d1) ? gat1(a0_q) : gat4(a0_q);           // intra: {v[4], u[4]} of the first word
  wire [247:0] g1b = di(d1) ? gat1(a1_q) : gat4(a1_q);
  reg  [247:0] r1_u, r1_v, r1_w;
  wire [4:0]   pw1 = dp(d1);
  always @* begin
    case (dk(d1))
      K_INTER: begin r1_u = a0_q; r1_v = a1_q; r1_w = tw1_q; end
      K_INTRA: begin r1_u = {g1b[123:0], g1a[123:0]}; r1_v = {g1b[247:124], g1a[247:124]}; r1_w = tw1_q; end
      default: begin r1_u = c0_q; r1_v = a0_q; r1_w = pw1[2] ? {8{r_const}} : (pw1[3] ? a0_q : b0_q); end
    endcase
  end
  wire [1:0] r1_mode = (dk(d1) == K_PW) ? 2'd2 : {1'b0, di(d1)};
  wire [247:0] r1_o0, r1_o1;
  yy_bfrow #(.LANE(LANE)) u_row1 (.clk(clk), .set2048(set2048), .mode(r1_mode),
    .pw_add(pw1[0]), .pw_sub(pw1[1]), .pw_nomul(pw1[4]), .u(r1_u), .v(r1_v), .w(r1_w), .o0(r1_o0), .o1(r1_o1));
  // intra: words reassembled from the row-1 outputs
  wire [DW-1:0] d4 = dsc_q[S_R1O];
  wire [247:0] r1_wa = di(d4) ? sca1({r1_o1[123:0], r1_o0[123:0]}) : sca4({r1_o1[123:0], r1_o0[123:0]});
  wire [247:0] r1_wb = di(d4) ? sca1({r1_o1[247:124], r1_o0[247:124]}) : sca4({r1_o1[247:124], r1_o0[247:124]});
  // commutator 1 registers
  reg [247:0] r1o0_d1, r1o1_d1, r1o1_d2;
  always @(posedge clk) begin r1o0_d1 <= r1_o0; r1o1_d1 <= r1_o1; r1o1_d2 <= r1o1_d1; end

  // ------------------------------------------------------------------ row 2
  // pointwise beats use row 2 at stage 1, in parallel with row 1
  wire r2_inter = vld_q[S_R2E] & (dk(dsc_q[S_R2E]) == K_INTER) & (dn(dsc_q[S_R2E]) != 2'd1);
  wire r2_intra = vld_q[S_R2A] & (dk(dsc_q[S_R2A]) == K_INTRA);
  wire [247:0] g2a = gat2(r1_wa), g2b = gat2(r1_wb);
  reg  [247:0] r2_u, r2_v, r2_w;
  reg  [1:0]   r2_mode;
  reg  [4:0]   pw2;
  always @* begin
    pw2 = 5'd0;
    if (r2_inter) begin
      r2_u = ph2_q[0] ? r1o1_d2 : r1o0_d1;
      r2_v = ph2_q[0] ? r1o1_d1 : r1_o0;
      r2_w = tw2_q; r2_mode = {1'b0, di(dsc_q[S_R2E])};
    end else if (r2_intra) begin
      r2_u = {g2b[123:0], g2a[123:0]}; r2_v = {g2b[247:124], g2a[247:124]};
      r2_w = tw2_q; r2_mode = {1'b0, di(dsc_q[S_R2A])};
    end else begin
      pw2 = pw1;
      r2_u = c1_q; r2_v = a1_q; r2_w = pw1[2] ? {8{r_const}} : (pw1[3] ? a1_q : b1_q); r2_mode = 2'd2;
    end
  end
  wire [247:0] r2_o0, r2_o1;
  yy_bfrow #(.LANE(LANE)) u_row2 (.clk(clk), .set2048(set2048), .mode(r2_mode),
    .pw_add(pw2[0]), .pw_sub(pw2[1]), .pw_nomul(pw2[4]), .u(r2_u), .v(r2_v), .w(r2_w), .o0(r2_o0), .o1(r2_o1));
  wire [247:0] r2_wa = sca2({r2_o1[123:0], r2_o0[123:0]});       // intra
  wire [247:0] r2_wb = sca2({r2_o1[247:124], r2_o0[247:124]});
  // commutator 2 registers
  reg [247:0] r2o0_d1, r2o0_d2, r2o0_d3, r2o1_d1, r2o1_d2, r2o1_d3, r2o1_d4;
  always @(posedge clk) begin
    r2o0_d1 <= r2_o0; r2o0_d2 <= r2o0_d1; r2o0_d3 <= r2o0_d2;
    r2o1_d1 <= r2_o1; r2o1_d2 <= r2o1_d1; r2o1_d3 <= r2o1_d2; r2o1_d4 <= r2o1_d3;
  end

  // ------------------------------------------------------------------ row 3
  wire r3_inter = vld_q[S_R3E] & (dk(dsc_q[S_R3E]) == K_INTER) & (dn(dsc_q[S_R3E]) == 2'd3);
  wire [DW-1:0] d7 = dsc_q[S_R3A];
  wire [247:0] g3a = di(d7) ? gat4(r2_wa) : gat1(r2_wa);
  wire [247:0] g3b = di(d7) ? gat4(r2_wb) : gat1(r2_wb);
  reg  [247:0] r3_u, r3_v;
  reg  [1:0]   r3_mode;
  always @* begin
    if (r3_inter) begin
      r3_mode = {1'b0, di(dsc_q[S_R3E])};
      case (ph3_q)
        2'd0: begin r3_u = r2o0_d2; r3_v = r2_o0; end
        2'd1: begin r3_u = r2o1_d3; r3_v = r2o1_d1; end
        2'd2: begin r3_u = r2o0_d3; r3_v = r2o0_d1; end
        default: begin r3_u = r2o1_d4; r3_v = r2o1_d2; end
      endcase
    end else begin
      r3_mode = {1'b0, di(d7)};
      r3_u = {g3b[123:0], g3a[123:0]}; r3_v = {g3b[247:124], g3a[247:124]};
    end
  end
  wire [247:0] r3_o0, r3_o1;
  yy_bfrow #(.LANE(LANE)) u_row3 (.clk(clk), .set2048(set2048), .mode(r3_mode),
    .pw_add(1'b0), .pw_sub(1'b0), .pw_nomul(1'b0), .u(r3_u), .v(r3_v), .w(tw3_q), .o0(r3_o0), .o1(r3_o1));
  wire [DW-1:0] d10 = dsc_q[S_R3AO];
  wire [247:0] r3_wa = di(d10) ? sca4({r3_o1[123:0], r3_o0[123:0]}) : sca1({r3_o1[123:0], r3_o0[123:0]});
  wire [247:0] r3_wb = di(d10) ? sca4({r3_o1[247:124], r3_o0[247:124]}) : sca1({r3_o1[247:124], r3_o0[247:124]});

  // ------------------------------------------------------------------ output
  wire o_r1 = vld_q[S_R1O] & ((dk(dsc_q[S_R1O]) == K_PW) | ((dk(dsc_q[S_R1O]) == K_INTER) & (dn(dsc_q[S_R1O]) == 2'd1)));
  wire o_r2 = vld_q[S_R2EO] & (dk(dsc_q[S_R2EO]) == K_INTER) & (dn(dsc_q[S_R2EO]) == 2'd2);
  wire o_ra = vld_q[S_R3AO] & (dk(dsc_q[S_R3AO]) == K_INTRA);
  wire o_r3 = vld_q[S_R3EO] & (dk(dsc_q[S_R3EO]) == K_INTER) & (dn(dsc_q[S_R3EO]) == 2'd3);
  assign out_vld = o_r1 | o_r2 | o_ra | o_r3;
  assign out_0 = o_r3 ? pad(r3_o0) : o_ra ? pad(r3_wa) : o_r2 ? pad(r2_o0) : pad(r1_o0);
  assign out_1 = o_r3 ? pad(r3_o1) : o_ra ? pad(r3_wb) : o_r2 ? pad(r2_o1) :
                 ((dk(dsc_q[S_R1O]) == K_PW) ? pad(r2_o0) : pad(r1_o1));
endmodule
