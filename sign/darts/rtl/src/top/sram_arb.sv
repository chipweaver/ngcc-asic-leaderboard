// Fixed-priority arbiter in front of one single-port SRAM (port 0 highest priority).
// A port's access happens in the cycle its gnt is high; read data is presented on rdata with
// rvalid[p] high in the following cycle.
module sram_arb #(
  parameter int NP    = 2,
  parameter int DEPTH = 1024,
  parameter int WIDTH = 64,
  localparam int AW   = $clog2(DEPTH)
) (
  input  logic                      clk,
  input  logic                      rst_n,
  input  logic [NP-1:0]             req,
  input  logic [NP-1:0]             we,
  input  logic [NP-1:0][AW-1:0]     addr,
  input  logic [NP-1:0][WIDTH-1:0]  wdata,
  input  logic [NP-1:0][WIDTH-1:0]  wmask,
  output logic [NP-1:0]             gnt,
  output logic [NP-1:0]             rvalid,
  output logic [WIDTH-1:0]          rdata
);
  logic             ce, s_we;
  logic [AW-1:0]    s_addr;
  logic [WIDTH-1:0] s_wdata, s_wmask;

  always_comb begin
    gnt = '0;
    for (int p = NP - 1; p >= 0; p--) if (req[p]) gnt = NP'(1) << p;
    ce = |req; s_we = 1'b0; s_addr = '0; s_wdata = '0; s_wmask = '0;
    for (int p = 0; p < NP; p++) if (gnt[p]) begin
      s_we = we[p]; s_addr = addr[p]; s_wdata = wdata[p]; s_wmask = wmask[p];
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) rvalid <= '0;
    else        rvalid <= gnt & ~we;
  end

  sram_1rw #(.DEPTH(DEPTH), .WIDTH(WIDTH)) u_ram (
    .clk(clk), .ce(ce), .we(s_we), .addr(s_addr), .wdata(s_wdata), .wmask(s_wmask), .rdata(rdata));
endmodule
