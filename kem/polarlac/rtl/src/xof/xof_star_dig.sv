// xof_star_dig: base-769 digit extraction for POLARLAC-512-Star GenA (poly_unpack of sample.c).
// A 48-bit value x (< 769^5, or < 769^4 for the q4 tail) is split into digits d0..d4 with
// x = d0 + 769*(d1 + 769*(d2 + 769*(d3 + 769*d4))), i.e. coefficients a[5k+0..4] of the reference.
// Four exact divisions by 769, each done MSB-first one byte per cycle (byte step: t = 256*r + b,
// q = floor(t/769), r' = t mod 769, using 256*r = 769*a + (256*c - a), a = floor(r/3), c = r mod 3).
// The quotients shrink (q1 < 2^39, q2 < 2^29, q3 < 2^20), so the divisions take 6, 5, 4 and 3 byte steps.
// Seven lock-step units, one byte step per cycle each, a "beat" of 3 cycles:
//   unit 0: div1 bytes 5,4,3   unit 1: div1 bytes 2,1,0 (-> d0)
//   unit 2: div2 bytes 4,3,2   unit 3: div2 bytes 1,0   (-> d1)
//   unit 4: div3 bytes 3,2,1   unit 5: div3 byte 0      (-> d2)
//   unit 6: div4 bytes 2,1,0   (-> d3, quotient d4)
// One value enters every beat (5 coefficients / 3 cycles); outputs leave 7 beats later in entry order.
module xof_star_dig #(
  parameter int JW = 3
) (
  input  logic          clk,
  input  logic          rst_n,
  output logic          beat_end,    // 1 in the last cycle of a beat (in_* sampled at its edge)
  input  logic          in_valid,
  input  logic [47:0]   in_x,
  input  logic          in_q4,       // 4-digit value (the q4 tail group)
  input  logic          in_last,     // last value of the polynomial
  input  logic [1:0]    in_sel,      // A instance
  input  logic [JW-1:0] in_job,
  output logic          out_valid,   // 1-cycle pulse
  output logic [49:0]   out_d,       // d0 at [9:0] ... d4 at [49:40]
  output logic          out_q4,
  output logic          out_last,
  output logic [1:0]    out_sel,
  output logic [JW-1:0] out_job,
  output logic          busy         // any stage holds a value
);
  localparam int NS = 7;
  logic [1:0] ph;
  assign beat_end = (ph == 2'd2);

  logic          sv  [NS];
  logic [47:0]   sy  [NS];
  logic [9:0]    sr  [NS];
  logic [29:0]   sd  [NS];   // digits so far (d0 at [9:0])
  logic          sq4 [NS];
  logic          sl  [NS];
  logic [1:0]    ss  [NS];
  logic [JW-1:0] sj  [NS];

  function automatic logic [17:0] bstep(input logic [9:0] r, input logic [7:0] b);
    // returns {q[7:0], r'[9:0]}
    logic [20:0] m;
    logic [7:0]  a;
    logic [1:0]  c;
    logic signed [11:0] s;
    logic [9:0]  rn;
    logic [7:0]  q;
    m = r * 11'd683;
    a = m[18:11];                  // floor(r/3) for r < 768 (r*683 >> 11 is exact for r < 2048)
    c = r - {a, 1'b0} - a;
    if (m[19]) begin
      // r = 768: t = 196608 + b = 769*255 + (513 + b)
      q  = 8'd255;
      rn = 10'd513 + {2'd0, b};
    end else begin
      s = $signed({2'd0, c, b}) - $signed({4'd0, a});
      if (s < 0) begin
        q  = a - 8'd1;
        rn = s[9:0] + 10'd769;
      end else begin
        q  = a;
        rn = s[9:0];
      end
    end
    return {q, rn};
  endfunction

  // byte processed by unit s in phase p, and whether the unit is active
  function automatic logic [2:0] f_bi(input int s, input logic [1:0] p);
    case (s)
      0: f_bi = 3'd5 - 3'(p);
      1: f_bi = 3'd2 - 3'(p);
      2: f_bi = 3'd4 - 3'(p);
      3: f_bi = 3'd1 - 3'(p);
      4: f_bi = 3'd3 - 3'(p);
      5: f_bi = 3'd0;
      default: f_bi = 3'd2 - 3'(p);
    endcase
  endfunction
  function automatic logic f_act(input int s, input logic [1:0] p);
    case (s)
      3: f_act = (p != 2'd2);
      5: f_act = (p == 2'd0);
      default: f_act = 1'b1;
    endcase
  endfunction
  // y width kept by unit s (upper bytes are zero by the quotient bounds)
  function automatic logic [47:0] f_ym(input int s);
    case (s)
      0, 1: f_ym = {48{1'b1}};
      2, 3: f_ym = {8'd0, {40{1'b1}}};
      4, 5: f_ym = {16'd0, {32{1'b1}}};
      default: f_ym = {24'd0, {24{1'b1}}};
    endcase
  endfunction

  logic [47:0] yn [NS];
  logic [9:0]  rn [NS];
  always_comb begin
    for (int s = 0; s < NS; s++) begin
      logic [2:0]  bi;
      logic [17:0] st;
      bi = f_bi(s, ph);
      st = bstep(sr[s], sy[s][8*bi +: 8]);
      yn[s] = sy[s];
      rn[s] = sr[s];
      if (f_act(s, ph)) begin
        yn[s][8*bi +: 8] = st[17:10];
        rn[s] = st[9:0];
      end
      yn[s] = yn[s] & f_ym(s);
    end
  end

  always_comb begin
    busy = 1'b0;
    for (int s = 0; s < NS; s++) busy = busy | sv[s];
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ph <= 2'd2;
      for (int s = 0; s < NS; s++) sv[s] <= 1'b0;
      out_valid <= 1'b0;
    end else begin
      out_valid <= 1'b0;
      // the beat phase parks at beat end while the pipeline is empty and nothing is offered, so a new value always
      // enters at the same phase (cycle counts independent of earlier transactions)
      ph <= (ph == 2'd2) ? ((busy || in_valid) ? 2'd0 : 2'd2) : ph + 2'd1;
      if (ph == 2'd2) begin
        out_valid <= sv[NS-1];
        for (int s = NS - 1; s > 0; s--) sv[s] <= sv[s-1];
        sv[0] <= in_valid;
      end
    end
  end

  always_ff @(posedge clk) begin
    if (ph != 2'd2) begin
      for (int s = 0; s < NS; s++) begin
        sy[s] <= yn[s];
        sr[s] <= rn[s];
      end
    end else begin
      // beat end: shift stages
      out_d    <= {yn[NS-1][9:0], rn[NS-1], sd[NS-1]};
      out_q4   <= sq4[NS-1];
      out_last <= sl[NS-1];
      out_sel  <= ss[NS-1];
      out_job  <= sj[NS-1];
      for (int s = NS - 1; s > 0; s--) begin
        sy[s]  <= yn[s-1] & f_ym(s);
        // the division continues from unit 0->1, 2->3, 4->5; units 1, 3, 5 end a division (digit out)
        sr[s]  <= (s == 1 || s == 3 || s == 5) ? rn[s-1] : 10'd0;
        sd[s]  <= sd[s-1];
        if (s == 2) sd[s][9:0]   <= rn[s-1];
        if (s == 4) sd[s][19:10] <= rn[s-1];
        if (s == 6) sd[s][29:20] <= rn[s-1];
        sq4[s] <= sq4[s-1];
        sl[s]  <= sl[s-1];
        ss[s]  <= ss[s-1];
        sj[s]  <= sj[s-1];
      end
      sy[0]  <= in_x;
      sr[0]  <= 10'd0;
      sd[0]  <= 30'd0;
      sq4[0] <= in_q4;
      sl[0]  <= in_last;
      ss[0]  <= in_sel;
      sj[0]  <= in_job;
    end
  end
endmodule
