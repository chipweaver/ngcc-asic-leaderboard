// A compression request owns the calibrated two-round slice until feedforward.
// Blocks and chains use network byte order. Padding belongs to the requester.
module amoeba_sm3_compress(
 input clk, input rst_n,
 input req_valid, output req_ready,
 input [511:0] req_block, input [255:0] req_chain,
 output reg rsp_valid, output reg [255:0] rsp_chain, output busy
);
 reg active;
 reg [5:0] cycles;
 reg [255:0] chain;
 wire accept = req_valid && req_ready;
 wire [255:0] slice_state;
 wire [511:0] unused_window;
 assign req_ready = !active;
 assign busy = active;
 hash_slice #(.U(2)) rounds(
  .clk(clk),.rst_n(rst_n),.load(accept),.state_in(req_chain),
  .msg_in(req_block),.round_in(6'd0),.state_out(slice_state),
  .window_out(unused_window)
 );
 always @(posedge clk or negedge rst_n) begin
  if (!rst_n) begin
   active <= 1'b0; cycles <= 0; chain <= 0;
   rsp_valid <= 1'b0; rsp_chain <= 0;
  end else begin
   rsp_valid <= 1'b0;
   if (accept) begin
    active <= 1'b1; cycles <= 0; chain <= req_chain;
   end else if (active) begin
    // At count 32 the slice register contains all 64 rounds.
    if (cycles == 6'd32) begin
     rsp_chain <= chain ^ slice_state;
     rsp_valid <= 1'b1; active <= 1'b0;
    end else cycles <= cycles + 1'b1;
   end
  end
 end
endmodule
