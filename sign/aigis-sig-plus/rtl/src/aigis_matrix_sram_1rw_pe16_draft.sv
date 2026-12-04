// One physical synchronous single read/write SRAM, one operation per cycle.
// Simulation is read-first and read data holds when disabled or writing.
// No memory bit reset. The controller invalidates storage ownership on reset.
`ifdef SYNTHESIS
(* black_box *)
module aigis_matrix_sram_1rw_pe16_draft #(parameter integer DEPTH=512, WIDTH=32, AW=9)(
 input wire clk, input wire en, input wire we,
 input wire [AW-1:0] addr, input wire [WIDTH-1:0] wdata,
 output wire [WIDTH-1:0] rdata
);
endmodule
`else
module aigis_matrix_sram_1rw_pe16_draft #(parameter integer DEPTH=512, WIDTH=32, AW=9)(
 input wire clk, input wire en, input wire we,
 input wire [AW-1:0] addr, input wire [WIDTH-1:0] wdata,
 output reg [WIDTH-1:0] rdata
);
 reg [WIDTH-1:0] words [0:DEPTH-1];
 always @(posedge clk) if(en) begin
   if(we) words[addr] <= wdata;
   else rdata <= words[addr];
 end
endmodule
`endif
