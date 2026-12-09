// objmem: the two host-visible object memories (1024 x 64 each) with the host port (honoured
// while the core is idle) and NC internal clients per memory (fixed priority, client 0 highest).
// Internal protocol per client c of memory m: req/we/addr/wdata/wmask, gnt in the same cycle;
// a granted read returns rdata with rvalid exactly one cycle later.
module objmem #(
  parameter int NC = 6
) (
  input  logic              clk,
  input  logic              rst_n,
  input  logic              idle,          // core idle: host owns both memories
  // host port: 1-cycle read latency
  input  logic              host_en,
  input  logic              host_we,
  input  logic              host_sel,
  input  logic [9:0]        host_addr,
  input  logic [63:0]       host_wdata,
  output logic [63:0]       host_rdata,
  // internal clients, memory 0
  input  logic [NC-1:0]     m0_req,
  input  logic [NC-1:0]     m0_we,
  input  logic [NC-1:0][9:0]  m0_addr,
  input  logic [NC-1:0][63:0] m0_wdata,
  input  logic [NC-1:0][7:0]  m0_wmask,   // byte enables
  output logic [NC-1:0]     m0_gnt,
  output logic [NC-1:0]     m0_rvalid,
  output logic [63:0]       m0_rdata,
  // internal clients, memory 1
  input  logic [NC-1:0]     m1_req,
  input  logic [NC-1:0]     m1_we,
  input  logic [NC-1:0][9:0]  m1_addr,
  input  logic [NC-1:0][63:0] m1_wdata,
  input  logic [NC-1:0][7:0]  m1_wmask,
  output logic [NC-1:0]     m1_gnt,
  output logic [NC-1:0]     m1_rvalid,
  output logic [63:0]       m1_rdata
);
  logic        en0, we0, en1, we1;
  logic [9:0]  a0, a1;
  logic [63:0] d0, d1, bm0, bm1, q0, q1;
  logic        host_rd_sel_q;

  function automatic logic [63:0] expand_mask(input logic [7:0] bm);
    for (int b = 0; b < 8; b++) expand_mask[8*b +: 8] = {8{bm[b]}};
  endfunction

  // fixed-priority grant
  always_comb begin
    m0_gnt = '0; m1_gnt = '0;
    if (!idle) begin
      for (int c = NC - 1; c >= 0; c--) begin
        if (m0_req[c]) m0_gnt = (NC)'(1) << c;
        if (m1_req[c]) m1_gnt = (NC)'(1) << c;
      end
    end
  end

  always_comb begin
    en0 = 1'b0; we0 = 1'b0; a0 = '0; d0 = '0; bm0 = '0;
    en1 = 1'b0; we1 = 1'b0; a1 = '0; d1 = '0; bm1 = '0;
    if (idle) begin
      if (host_en && !host_sel) begin en0 = 1'b1; we0 = host_we; a0 = host_addr; d0 = host_wdata; bm0 = '1; end
      if (host_en &&  host_sel) begin en1 = 1'b1; we1 = host_we; a1 = host_addr; d1 = host_wdata; bm1 = '1; end
    end else begin
      for (int c = 0; c < NC; c++) begin
        if (m0_gnt[c]) begin en0 = 1'b1; we0 = m0_we[c]; a0 = m0_addr[c]; d0 = m0_wdata[c]; bm0 = expand_mask(m0_wmask[c]); end
        if (m1_gnt[c]) begin en1 = 1'b1; we1 = m1_we[c]; a1 = m1_addr[c]; d1 = m1_wdata[c]; bm1 = expand_mask(m1_wmask[c]); end
      end
    end
  end

  sram_1rw_1024x64 u_obj0 (.clk(clk), .en(en0), .we(we0), .wmask(bm0), .addr(a0), .wdata(d0), .rdata(q0));
  sram_1rw_1024x64 u_obj1 (.clk(clk), .en(en1), .we(we1), .wmask(bm1), .addr(a1), .wdata(d1), .rdata(q1));

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      m0_rvalid <= '0; m1_rvalid <= '0; host_rd_sel_q <= 1'b0;
    end else begin
      m0_rvalid <= m0_gnt & ~m0_we;
      m1_rvalid <= m1_gnt & ~m1_we;
      if (idle && host_en && !host_we) host_rd_sel_q <= host_sel;
    end
  end

  assign m0_rdata   = q0;
  assign m1_rdata   = q1;
  assign host_rdata = host_rd_sel_q ? q1 : q0;
endmodule
