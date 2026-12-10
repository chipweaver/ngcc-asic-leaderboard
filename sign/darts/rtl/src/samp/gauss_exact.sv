// gauss_exact: exact approx_exp (sampler.c, int128 smulh48) for the rare exact fallback.
// h0 = C0; h_{k+1} = (((h_k*e + 2^47) >>> 48) + rnd_k) >>> sh_k + C_{k+1}, k = 0..6.
// The 50x47 product is formed with one 50x8 multiplier over 6 byte chunks of e (LSB first),
// pipelined multiply-accumulate, 9 cycles per step, 64 cycles from start to done. Output dec = (rej & ~1) < h7 (the approx_exp test only).
module gauss_exact (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        clr,          // synchronous abort
  input  logic        start,        // accepted when !busy
  input  logic [47:0] vin,          // sqr bits [75:28]
  input  logic [6:0]  xin,          // CDT sample x
  input  logic [47:0] rejin,        // rand_rej
  output logic        busy,
  output logic        done,         // pulse; dec valid from then until the next start
  output logic        dec
);
  function automatic logic signed [49:0] cst(input logic [2:0] i);
    case (i)
      3'd0: cst = -50'shB6C6340925AE;  3'd1: cst = 50'shB4BD4DF85227;
      3'd2: cst = -50'sh887F727491E2;  3'd3: cst = 50'shAAAA643C7E8D;
      3'd4: cst = -50'shAAAAA98179E6;  3'd5: cst = 50'shFFFFFFFB2E7A;
      3'd6: cst = -50'shFFFFFFFFF85F;  default: cst = 50'shFFFFFFFFFFFC;
    endcase
  endfunction
  logic [2:0]  k;        // Horner step (7: final compare)
  logic [3:0]  j;        // 0..5: issue h*e_j; 1..6: accumulate; 7: round/shift; 8: add C
  logic        run;
  logic signed [49:0] h;
  logic signed [58:0] pr;          // registered h * e_{j-1}
  logic signed [59:0] acc;
  logic        p47;      // bit 47 of P = h*e
  logic [47:0] e;
  logic [48:0] rje;      // rej_even
  // exp_in from (V[75:28], x)
  logic [13:0] xsq;
  logic [47:0] dd;
  logic [47:0] e0;
  always_comb begin
    xsq = 14'(xin) * 14'(xin);
    dd  = {vin[47:40] - xsq[7:0], vin[39:0]};
    e0  = 48'((49'(dd) + 49'd1) >> 1);
  end
  logic signed [59:0] s;
  logic signed [58:0] prn;
  logic [7:0]  ech;
  logic signed [49:0] m, hn, rnd, msh, mshr;
  // h * e_j (50-bit signed x 8-bit unsigned) as one carry-save sum of 8 rows, mod 2^59
  samp_mac #(.WD(8), .WX(59), .W(59)) u_m (.d(ech), .x(59'(h)), .c(59'd0), .t(prn));
  always_comb begin
    ech = (j < 4'd6) ? e[8*j[2:0] +: 8] : 8'd0;
    s   = acc + 60'(pr);
    // m = (P + 2^47) >>> 48 = acc + p47 ; hn = ((m + rnd_k) >>> sh_k) + C_{k+1}
    case (k)
      3'd0, 3'd1: begin rnd = 50'sd4; end
      3'd2, 3'd3: begin rnd = 50'sd2; end
      3'd4, 3'd5: begin rnd = 50'sd1; end
      default:    begin rnd = 50'sd0; end
    endcase
    m   = 50'(acc) + rnd + 50'(p47);
    case (k)
      3'd0, 3'd1: msh = m >>> 3;
      3'd2, 3'd3: msh = m >>> 2;
      3'd4, 3'd5: msh = m >>> 1;
      default:    msh = m;
    endcase
    hn  = mshr + cst(k + 3'd1);
  end
  always_ff @(posedge clk) begin
    if (start && !run) begin
      e <= e0;  rje <= {1'b0, rejin[47:1], 1'b0};
      h <= cst(3'd0);  acc <= '0;
    end else if (run) begin
      if (k == 3'd7) dec <= $signed({1'b0, rje}) < h;
      else if (j == 4'd8) begin h <= hn;  acc <= '0; end
      else if (j == 4'd7) mshr <= msh;
      else begin
        pr <= prn;
        if (j != 4'd0) begin
          acc <= s >>> 8;
          if (j == 4'd6) p47 <= s[7];
        end
      end
    end
  end
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      run <= 1'b0; k <= '0; j <= '0; done <= 1'b0;
    end else if (clr) begin
      run <= 1'b0; k <= '0; j <= '0; done <= 1'b0;
    end else begin
      done <= 1'b0;
      if (start && !run) begin
        run <= 1'b1; k <= '0; j <= '0;
      end else if (run) begin
        if (k == 3'd7) begin run <= 1'b0; done <= 1'b1; end
        else if (j == 4'd8) begin j <= '0; k <= k + 3'd1; end
        else j <= j + 4'd1;
      end
    end
  end
  assign busy = run;
endmodule
