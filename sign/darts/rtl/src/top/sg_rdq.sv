// sg_rdq: read queue for a word source with a 1-cycle read latency (SRAM / sram_arb port).
// start (pulse) loads a word range [base, base+count); reads are requested in order while the
// queue has room (counting reads in flight), the returned words are queued and offered on
// out_valid/out_ready.  req depends on registered state only; a request is performed in a cycle
// with gnt (for directly owned SRAMs tie gnt to the arbitration result of that cycle); its data
// arrives with rvalid in the next cycle.  D = queue depth (D = 3 gives 1 word/cycle).
// clr drops everything (outstanding read data is ignored).
module sg_rdq #(parameter int W = 64, parameter int D = 3, parameter int AW = 10, parameter int CW = 10) (
  input  logic          clk,
  input  logic          rst_n,
  input  logic          clr,
  input  logic          start,
  input  logic [AW-1:0] base,
  input  logic [CW-1:0] count,
  output logic          req,
  output logic [AW-1:0] addr,
  input  logic          gnt,
  input  logic          rvalid,
  input  logic [W-1:0]  rdata,
  output logic          out_valid,
  input  logic          out_ready,
  output logic [W-1:0]  out_data,
  output logic          idle         // nothing left to read and nothing in flight
);
  localparam int QW = $clog2(D + 1);
  logic [CW-1:0] rem;
  logic          pend;
  logic [QW-1:0] cnt;
  logic [W-1:0]  q [D];
  logic          push, pop;

  logic [AW-1:0] addr_r;
  assign addr      = addr_r;
  assign req       = (rem != '0) && ({1'b0, cnt} + QW'(pend) < (QW+1)'(D));
  assign push      = pend && rvalid;
  assign pop       = out_valid && out_ready;
  assign out_valid = (cnt != '0);
  assign out_data  = q[0];
  assign idle      = (rem == '0) && !pend;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rem <= '0; pend <= 1'b0; cnt <= '0; addr_r <= '0;
    end else if (clr) begin
      rem <= '0; pend <= 1'b0; cnt <= '0;
    end else begin
      if (start) begin
        rem <= count; addr_r <= base;
      end else if (req && gnt) begin
        rem <= rem - 1'b1; addr_r <= addr_r + 1'b1;
      end
      pend <= req && gnt && !start;
      cnt  <= cnt + QW'(push) - QW'(pop);
    end
  end

  // shift-register queue: entry 0 is the head
  always_ff @(posedge clk) begin
    for (int i = 0; i < D; i++) begin
      if (pop) begin
        if (push && (QW'(i) == cnt - 1'b1)) q[i] <= rdata;
        else if (i < D - 1)                 q[i] <= q[i+1];
      end else if (push && (QW'(i) == cnt)) begin
        q[i] <= rdata;
      end
    end
  end
endmodule
