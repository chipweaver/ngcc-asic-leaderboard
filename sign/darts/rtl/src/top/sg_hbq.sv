// sg_hbq: HighBits byte queue between fp_unit (4/5 bytes per beat, up to 1 beat/cycle) and the
// challenge ph_engine (~1 byte/cycle).  Bytes are packed into 64-bit little-endian words and kept
// in a 256-word ring in the IO buffer io1 words 768..1023 (Sign scratch: beyond every signature;
// words 784..1023 are not host-visible).  Write port: sram_arb client wp_*, read port: rp_*.
// The total byte count per try (K*N*D/8) is a multiple of 8, so words never straddle tries.
module sg_hbq (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        clr,
  // fp_unit byte stream
  input  logic        in_valid,
  output logic        in_ready,
  input  logic [63:0] in_data,
  input  logic [3:0]  in_nbytes,
  // io1 write client
  output logic        wp_req,
  output logic [9:0]  wp_addr,
  output logic [63:0] wp_wdata,
  input  logic        wp_gnt,
  // io1 read client
  output logic        rp_req,
  output logic [9:0]  rp_addr,
  input  logic        rp_gnt,
  input  logic        rp_rvalid,
  input  logic [63:0] rp_rdata,
  // word stream to the ph_engine feeder
  output logic        out_valid,
  input  logic        out_ready,
  output logic [63:0] out_data
);
  // ---- packer: up to 16 bytes
  logic [127:0] acc;
  logic [4:0]   ac;
  logic [7:0]   wptr, rptr;      // ring pointers (words written / words read-requested)
  logic [8:0]   wcnt;            // words in the ring (written, not yet read-requested)
  logic         emit, take;
  assign in_ready = (ac <= 5'd11) && !clr;
  assign take     = in_valid && in_ready;
  assign wp_req   = (ac >= 5'd8) && (wcnt < 9'd256);
  assign wp_addr  = {2'b11, wptr};
  assign wp_wdata = acc[63:0];
  assign emit     = wp_req && wp_gnt;

  always_ff @(posedge clk) begin
    logic [127:0] a;
    logic [4:0]   c;
    a = acc; c = ac;
    if (emit) begin a = {64'd0, a[127:64]}; c = c - 5'd8; end
    if (take) begin
      a = (a & ~({64'd0, 64'hFFFF_FFFF_FFFF_FFFF} << {c[3:0], 3'b000})) | ({64'd0, in_data} << {c[3:0], 3'b000});
      c = c + {1'b0, in_nbytes};
    end
    acc <= a;
  end

  // ---- reader: 2-entry queue
  logic [1:0] qc;
  logic       pend;
  logic [63:0] q0, q1;
  logic       push, pop;
  assign rp_req    = (wcnt != 9'd0) && ({1'b0, qc} + {2'd0, pend} < 3'd2);
  assign rp_addr   = {2'b11, rptr};
  assign push      = pend && rp_rvalid;
  assign out_valid = (qc != 2'd0);
  assign out_data  = q0;
  assign pop       = out_valid && out_ready;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ac <= '0; wptr <= '0; rptr <= '0; wcnt <= '0; qc <= '0; pend <= 1'b0;
    end else if (clr) begin
      ac <= '0; wptr <= '0; rptr <= '0; wcnt <= '0; qc <= '0; pend <= 1'b0;
    end else begin
      ac <= ac - (emit ? 5'd8 : 5'd0) + (take ? {1'b0, in_nbytes} : 5'd0);
      if (emit) wptr <= wptr + 8'd1;
      if (rp_req && rp_gnt) rptr <= rptr + 8'd1;
      wcnt <= wcnt + (emit ? 9'd1 : 9'd0) - ((rp_req && rp_gnt) ? 9'd1 : 9'd0);
      pend <= rp_req && rp_gnt;
      qc   <= qc + {1'b0, push} - {1'b0, pop};
    end
  end
  always_ff @(posedge clk) begin
    case ({push, pop})
      2'b10: if (qc == 2'd0) q0 <= rp_rdata; else q1 <= rp_rdata;
      2'b01: q0 <= q1;
      2'b11: if (qc == 2'd1) q0 <= rp_rdata; else begin q0 <= q1; q1 <= rp_rdata; end
      default: ;
    endcase
  end
endmodule
