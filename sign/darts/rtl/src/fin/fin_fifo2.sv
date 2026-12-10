// 2-entry FIFO with registered status (full/empty come straight from flops).
// push is ignored when full; pop (= out_valid & out_ready) when not empty.
module fin_fifo2 #(parameter int W = 8) (
  input  logic         clk,
  input  logic         rst_n,
  input  logic         clr,
  input  logic         push,
  input  logic [W-1:0] din,
  output logic         full,
  output logic         empty,
  output logic         out_valid,
  input  logic         out_ready,
  output logic [W-1:0] dout
);
  logic [W-1:0] m0, m1;     // m0 = head
  logic [1:0]   cnt;
  logic         pop, pu;

  assign full      = (cnt == 2'd2);
  assign empty     = (cnt == 2'd0);
  assign out_valid = !empty;
  assign dout      = m0;
  assign pop       = out_ready && !empty;
  assign pu        = push && !full;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)   cnt <= '0;
    else if (clr) cnt <= '0;
    else          cnt <= cnt + {1'b0, pu} - {1'b0, pop};
  end

  always_ff @(posedge clk) begin
    case ({pu, pop})
      2'b10: begin if (cnt == 2'd0) m0 <= din; else m1 <= din; end
      2'b01: m0 <= m1;
      2'b11: begin if (cnt == 2'd1) m0 <= din; else begin m0 <= m1; m1 <= din; end end
      default: ;
    endcase
  end
endmodule
