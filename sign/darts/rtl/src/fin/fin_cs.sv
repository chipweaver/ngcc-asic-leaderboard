// fin_unit c*s engine: sparse negacyclic product c*s for one 128-coefficient output block per
// enumeration, one c position per cycle.
//  - s ring: 1024 x 2-bit codes in flops (poly_p_pack codes, value = 1 - code, code 3 -> -2 as in
//    poly_p_unpack). N=512: both halves hold the polynomial, so a rotation mod 1024 equals mod 512.
//    Loaded from the S buffer (64-bit word = 32 coefficients) in N/32 cycles.
//  - enumerator: scans c_vec in 64-bit chunks; emits the set positions (lowest first) one per
//    cycle; an empty chunk costs one cycle.
//  - for position k: window[l] = ring[(j0 - k + l) mod N], negated where j0 + l < k (wrap);
//    rotation by a pruned 10-level log shifter (128 outputs).
//  - acc[l] += contribution (9-bit signed, |c*s| <= 2*TAU).
//  - a lane buffer (128 x 9 shift register) receives the finished block (xfer) so the next block
//    can accumulate while the lane drains it; the lane reads buf[127] (highest coefficient first)
//    and shifts with pop.
// Pipeline: scan -> k reg -> (r, clamp) reg -> window reg -> acc.
module fin_cs (
  input  logic          clk,
  input  logic          rst_n,
  input  logic          clr,
  input  logic [1:0]    mode,
  input  logic [1023:0] c_vec,
  // s load
  input  logic          ld_go,
  input  logic [2:0]    ld_p,
  output logic          ld_busy,
  output logic          s_ce,
  output logic [7:0]    s_addr,
  input  logic [63:0]   s_rdata,
  // block enumeration
  input  logic          en_go,
  input  logic [2:0]    en_bi,
  output logic          en_busy,
  output logic          k_v,
  output logic [9:0]    k_o,
  // transfer to the lane buffer
  input  logic          xfer,
  input  logic          pop,
  output logic [8:0]    cs
);
  logic m2;
  assign m2 = (mode == 2'd2);

  // ---------------- s ring load ----------------
  logic        ld_act, ld_d;
  logic [4:0]  ld_cnt, ld_w;
  logic [2047:0] sr;
  logic [2:0]  ld_p_q;

  assign ld_busy = ld_act | ld_d;
  assign s_ce    = ld_act;
  assign s_addr  = m2 ? {ld_p_q, 5'd0} + {3'd0, ld_cnt} : {1'b0, ld_p_q, 4'd0} + {3'd0, ld_cnt};

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ld_act <= 1'b0; ld_d <= 1'b0; ld_cnt <= '0; ld_w <= '0; ld_p_q <= '0;
    end else if (clr) begin
      ld_act <= 1'b0; ld_d <= 1'b0;
    end else begin
      ld_d <= ld_act;
      ld_w <= ld_cnt;
      if (ld_go) begin
        ld_act <= 1'b1; ld_cnt <= '0; ld_p_q <= ld_p;
      end else if (ld_act) begin
        ld_cnt <= ld_cnt + 5'd1;
        if (ld_cnt == (m2 ? 5'd31 : 5'd15)) ld_act <= 1'b0;
      end
    end
  end

  genvar g;
  generate
    for (g = 0; g < 32; g++) begin : g_ring
      always_ff @(posedge clk) begin
        if (ld_d && (m2 ? (ld_w == 5'(g)) : (ld_w[3:0] == 4'(g % 16))))
          sr[64*g +: 64] <= s_rdata;
      end
    end
  endgenerate

  // ---------------- enumerator ----------------
  logic        sc_act;
  logic [3:0]  ch;
  logic [63:0] rem;
  logic [9:0]  j0;
  logic [63:0] remd, rem1, lsb;
  logic [5:0]  idx;
  logic        last_ch, adv;
  logic [63:0] chunk_n;
  logic [3:0]  ch_n;

  assign remd    = rem - 64'd1;
  assign rem1    = rem & remd;
  assign lsb     = rem & ~remd;
  assign last_ch = (ch == (m2 ? 4'd15 : 4'd7));
  assign adv     = (rem1 == 64'd0);          // chunk exhausted after this cycle (or was empty)
  assign ch_n    = ch + 4'd1;
  assign chunk_n = c_vec[64*ch_n +: 64];

  always_comb begin
    idx = '0;
    for (int b = 0; b < 6; b++)
      for (int i = 0; i < 64; i++)
        if (i[b]) idx[b] = idx[b] | lsb[i];
  end

  logic        ke_v;
  logic [9:0]  ke;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      sc_act <= 1'b0; ke_v <= 1'b0;
    end else if (clr) begin
      sc_act <= 1'b0; ke_v <= 1'b0;
    end else begin
      ke_v <= sc_act && (rem != 64'd0);
      if (en_go) begin
        sc_act <= 1'b1;
      end else if (sc_act && adv && last_ch) begin
        sc_act <= 1'b0;
      end
    end
  end

  always_ff @(posedge clk) begin
    ke <= {ch, idx};
    if (en_go) begin
      ch  <= '0;
      rem <= c_vec[63:0];
      j0  <= {en_bi, 7'd0};
    end else if (sc_act) begin
      if (adv) begin
        ch  <= ch_n;
        rem <= chunk_n;
      end else begin
        rem <= rem1;
      end
    end
  end

  assign k_v = ke_v;
  assign k_o = ke;

  // ---------------- R0: rotation amount and wrap clamp ----------------
  logic        r0_v;
  logic [9:0]  r0;
  logic [7:0]  dd0;
  logic signed [10:0] d_c;
  logic [9:0]  r_c;
  assign r_c = m2 ? (j0 - ke) : {1'b0, 9'(j0[8:0] - ke[8:0])};
  assign d_c = $signed({1'b0, ke}) - $signed({1'b0, j0});

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)   r0_v <= 1'b0;
    else if (clr) r0_v <= 1'b0;
    else          r0_v <= ke_v;
  end
  always_ff @(posedge clk) begin
    r0  <= r_c;
    dd0 <= d_c[10] ? 8'd0 : (d_c >= 11'sd128) ? 8'd128 : 8'(d_c);
  end

  // ---------------- R1: rotator ----------------
  genvar b, i;
  generate
    for (b = 9; b >= 0; b--) begin : g_lv
      localparam int SZ = 128 + (1 << b) - 1;
      logic [2*SZ-1:0] x;
      for (i = 0; i < SZ; i++) begin : g_e
        if (b == 9) begin : g_top
          assign x[2*i +: 2] = r0[b] ? sr[2*((i + 512) % 1024) +: 2] : sr[2*i +: 2];
        end else begin : g_mid
          assign x[2*i +: 2] = r0[b] ? g_lv[b+1].x[2*(i + (1 << b)) +: 2] : g_lv[b+1].x[2*i +: 2];
        end
      end
    end
  endgenerate

  logic         r1_v;
  logic [255:0] win1;
  logic [127:0] neg1;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)   r1_v <= 1'b0;
    else if (clr) r1_v <= 1'b0;
    else          r1_v <= r0_v;
  end
  always_ff @(posedge clk) begin
    win1 <= g_lv[0].x;
    for (int l = 0; l < 128; l++) neg1[l] <= (8'(l) < dd0);
  end

  // ---------------- R2: accumulate ----------------
  logic [8:0] acc  [128];
  logic [8:0] bufq [128];

  generate
    for (i = 0; i < 128; i++) begin : g_acc
      logic signed [2:0] pv, cv;
      assign pv = 3'sd1 - $signed({1'b0, win1[2*i +: 2]});
      assign cv = neg1[i] ? -pv : pv;
      always_ff @(posedge clk) begin
        if (xfer || clr)  acc[i] <= '0;
        else if (r1_v)    acc[i] <= acc[i] + 9'(cv);
        if (xfer)         bufq[i] <= acc[i];
        else if (pop)     bufq[i] <= (i == 0) ? 9'd0 : bufq[(i == 0) ? 0 : i-1];
      end
    end
  endgenerate

  assign cs = bufq[127];

  assign en_busy = sc_act | ke_v | r0_v | r1_v;
endmodule
