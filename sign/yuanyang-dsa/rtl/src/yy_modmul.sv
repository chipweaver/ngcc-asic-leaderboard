`timescale 1ns/1ps
// Modular multiplier modulo Q = 2^31 - c (Solinas folds), three register stages:
// product; first fold; second and third fold with the final conditional subtraction.
//   LANE = 0: Q1 = 2^31 - 2^17 + 1 (c = 2^17 - 1)
//   LANE = 1: Q2 = 2^31 - 10239 (set2048 = 0) or 2^31 - 94207 (set2048 = 1)
// Operands are residues below Q. No reset: pure datapath registers.
module yy_modmul #(parameter integer LANE = 0) (
    input  wire        clk,
    input  wire        set2048,
    input  wire [30:0] a,
    input  wire [30:0] b,
    output reg  [30:0] p        // a*b mod Q, three clock edges after a, b
);
  reg  [61:0] prod_q;
  always @(posedge clk) prod_q <= a * b;

  // x * c for the lane's fold constant
  function automatic [47:0] mulc(input [30:0] x);
    begin
      if (LANE == 0)           mulc = {x, 17'd0} - {17'd0, x};
      else if (set2048)        mulc = {x, 17'd0} - {2'd0, x, 15'd0} - {5'd0, x, 12'd0} - {17'd0, x};
      else                     mulc = {4'd0, x, 13'd0} + {6'd0, x, 11'd0} - {17'd0, x};
    end
  endfunction
  wire [30:0] q_mod = (LANE == 0) ? 31'd2147352577 : (set2048 ? 31'd2147389441 : 31'd2147473409);

  // fold 1: 62 -> 49 bits
  reg  [48:0] t1_q;
  always @(posedge clk) t1_q <= {1'b0, mulc(prod_q[61:31])} + {18'd0, prod_q[30:0]};
  // fold 2: -> 36 bits; fold 3: -> below 2Q; conditional subtraction
  wire [47:0] t1c = mulc({13'd0, t1_q[48:31]});
  wire [35:0] t2 = t1c[35:0] + {5'd0, t1_q[30:0]};
  wire [47:0] t2c = mulc({26'd0, t2[35:31]});
  wire [31:0] t3 = t2c[31:0] + {1'b0, t2[30:0]};
  wire [32:0] t3s = {1'b0, t3} - {2'd0, q_mod};
  always @(posedge clk) p <= t3s[32] ? t3[30:0] : t3s[30:0];
endmodule
