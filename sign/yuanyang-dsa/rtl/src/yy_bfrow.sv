`timescale 1ns/1ps
// One row of eight unified butterflies. Latency: five clock edges (operand register, three multiplier stages,
// output register). The parameter-set select is static during an operation and is registered locally.
//   mode 0  forward (CT):  o0 = u + v*w            o1 = u - v*w
//   mode 1  inverse (GS):  o0 = (u + v)/2          o1 = ((v - u)*w)/2
//   mode 2  pointwise:     o0 = v*w + u (add) | u - v*w (sub) | v*w | v + u (nomul); o1 unused
// The pointwise variant is selected by pw_add / pw_sub / pw_nomul; u is the addend.
module yy_bfrow #(parameter integer LANE = 0) (
    input  wire         clk,
    input  wire         set2048,
    input  wire [1:0]   mode,
    input  wire         pw_add,
    input  wire         pw_sub,
    input  wire         pw_nomul,
    input  wire [247:0] u,        // 8 x 31 bits
    input  wire [247:0] v,
    input  wire [247:0] w,
    output wire [247:0] o0,
    output wire [247:0] o1
);
  reg  set_q;
  always @(posedge clk) set_q <= set2048;
  wire [30:0] q_mod = (LANE == 0) ? 31'd2147352577 : (set_q ? 31'd2147389441 : 31'd2147473409);
  function automatic [30:0] addm(input [30:0] x, input [30:0] y, input [30:0] q);
    reg [31:0] s; reg [32:0] d;
    begin s = {1'b0, x} + {1'b0, y}; d = {1'b0, s} - {2'd0, q}; addm = d[32] ? s[30:0] : d[30:0]; end
  endfunction
  function automatic [30:0] subm(input [30:0] x, input [30:0] y, input [30:0] q);
    reg [31:0] d;
    begin d = {1'b0, x} - {1'b0, y}; subm = d[31] ? (d[30:0] + q) : d[30:0]; end
  endfunction
  function automatic [30:0] halfm(input [30:0] x, input [30:0] q);
    reg [31:0] s;
    begin s = {1'b0, x} + {1'b0, q}; halfm = x[0] ? s[31:1] : {1'b0, x[30:1]}; end
  endfunction

  // control pipeline (aligned with the three multiplier stages)
  reg [1:0] mode_q0, mode_q1, mode_q2, mode_q3;
  reg [2:0] pwf_q0, pwf_q1, pwf_q2, pwf_q3;
  always @(posedge clk) begin
    mode_q0 <= mode;    pwf_q0 <= {pw_nomul, pw_sub, pw_add};
    mode_q1 <= mode_q0; pwf_q1 <= pwf_q0;
    mode_q2 <= mode_q1; pwf_q2 <= pwf_q1;
    mode_q3 <= mode_q2; pwf_q3 <= pwf_q2;
  end

  genvar i;
  generate
    for (i = 0; i < 8; i = i + 1) begin : g_bf
      wire [30:0] ui = u[31*i +: 31], vi = v[31*i +: 31], wi = w[31*i +: 31];
      // stage 1: multiplier operand v (forward, pointwise) or v - u (inverse); side value u or u + v
      reg [30:0] x_q, w_q, s0_q, v0_q;
      always @(posedge clk) begin
        x_q  <= (mode == 2'd1) ? subm(vi, ui, q_mod) : vi;
        w_q  <= wi;
        s0_q <= (mode == 2'd1) ? addm(ui, vi, q_mod) : ui;
        v0_q <= vi;
      end
      // stages 2..4: multiplier
      reg [30:0] s1_q, s2_q, s3_q, v1_q, v2_q, v3_q;
      wire [30:0] m;
      yy_modmul #(.LANE(LANE)) u_mul (.clk(clk), .set2048(set_q), .a(x_q), .b(w_q), .p(m));
      always @(posedge clk) begin
        s1_q <= s0_q; v1_q <= v0_q;
        s2_q <= s1_q; v2_q <= v1_q;
        s3_q <= s2_q; v3_q <= v2_q;
      end
      // stage 5: output
      wire [30:0] t = pwf_q3[2] ? v3_q : m;        // pointwise term
      reg [30:0] o0_q, o1_q;
      always @(posedge clk) begin
        case (mode_q3)
          2'd0: begin o0_q <= addm(s3_q, m, q_mod); o1_q <= subm(s3_q, m, q_mod); end
          2'd1: begin o0_q <= halfm(s3_q, q_mod);   o1_q <= halfm(m, q_mod); end
          default: begin
            o0_q <= pwf_q3[0] ? addm(t, s3_q, q_mod) : (pwf_q3[1] ? subm(s3_q, t, q_mod) : t);
            o1_q <= 31'd0;
          end
        endcase
      end
      assign o0[31*i +: 31] = o0_q;
      assign o1[31*i +: 31] = o1_q;
    end
  endgenerate
endmodule
