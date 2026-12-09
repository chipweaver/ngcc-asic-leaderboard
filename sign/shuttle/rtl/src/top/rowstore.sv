// rowstore: 512 rows x 16 coefficients x 16 bit (4 x sram_1rw_512x64; coefficient c of a row in
// macro c>>2, bits [16(c&3)+15 : 16(c&3)], i.e. row bits [16c+15:16c]).
// NC clients with fixed priority (client 0 highest); gnt in the request cycle, a granted read
// returns rdata (shared) with rvalid[c] exactly one cycle later. Optional priority read port
// (pr_ren/pr_raddr, used by poly_engine for astore) pre-empts all clients; its data is rdata the
// next cycle as well.
module rowstore #(
  parameter int NC = 4
) (
  input  logic                 clk,
  input  logic                 rst_n,
  input  logic                 pr_ren,
  input  logic [8:0]           pr_raddr,
  input  logic [NC-1:0]        req,
  input  logic [NC-1:0]        we,
  input  logic [NC-1:0][8:0]   addr,
  input  logic [NC-1:0][255:0] wdata,
  input  logic [NC-1:0][15:0]  wmask,     // per coefficient
  output logic [NC-1:0]        gnt,
  output logic [NC-1:0]        rvalid,
  output logic [255:0]         rdata
);
  logic         en, wen;
  logic [8:0]   a;
  logic [255:0] d, bm;

  always_comb begin
    gnt = '0;
    if (!pr_ren) begin
      for (int c = NC - 1; c >= 0; c--) if (req[c]) gnt = NC'(1) << c;
    end
  end

  always_comb begin
    en = pr_ren; wen = 1'b0; a = pr_raddr; d = '0; bm = '0;
    for (int c = 0; c < NC; c++) begin
      if (gnt[c]) begin
        en = 1'b1; wen = we[c]; a = addr[c]; d = wdata[c];
        for (int k = 0; k < 16; k++) bm[16*k +: 16] = {16{wmask[c][k]}};
      end
    end
  end

  for (genvar m = 0; m < 4; m++) begin : g_m
    sram_1rw_512x64 u_m (.clk(clk), .en(en), .we(wen), .wmask(bm[64*m +: 64]), .addr(a),
                         .wdata(d[64*m +: 64]), .rdata(rdata[64*m +: 64]));
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) rvalid <= '0;
    else        rvalid <= gnt & ~we;
  end
endmodule
