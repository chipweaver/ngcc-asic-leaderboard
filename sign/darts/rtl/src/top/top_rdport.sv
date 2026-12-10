// IO-buffer read client for one sram_arb port: reads `count` consecutive 64-bit words starting at
// `word` and delivers them on a valid/ready stream (in order). One-entry buffer with bypass:
// a word is delivered in its rvalid cycle when the consumer is ready, otherwise it is parked in
// the buffer; a new read is requested only when the buffer will be empty after this cycle, so the
// stream never overflows. Full rate (1 word/cycle) with an always-ready consumer.
module top_rdport #(parameter int AW = 10, parameter int CW = 11, parameter int D = 1) (
  input  logic          clk,
  input  logic          rst_n,
  input  logic          clr,          // synchronous clear (abort)
  input  logic          start,        // pulse: begin a request (previous one must be finished)
  input  logic [AW-1:0] word,
  input  logic [CW-1:0] count,
  output logic          req,
  output logic [AW-1:0] addr,
  input  logic          gnt,
  input  logic          rvalid,
  input  logic [63:0]   rdata,
  output logic          out_valid,
  input  logic          out_ready,
  output logic [63:0]   out_data,
  output logic          busy
);
  logic [CW-1:0] pend;
  logic          infl, pop;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      pend <= '0; infl <= 1'b0; addr <= '0;
    end else if (clr) begin
      pend <= '0; infl <= 1'b0;
    end else begin
      infl <= req & gnt;
      if (start) begin
        pend <= count; addr <= word;
      end else if (req & gnt) begin
        pend <= pend - 1'b1; addr <= addr + 1'b1;
      end
    end
  end
  if (D == 1) begin : g_d1
    // one-entry buffer with bypass; a read is requested only if the buffer is empty after this cycle
    logic          buf_v, buf_v_nx;
    logic [63:0]   buf_d;
    assign out_valid = buf_v | (rvalid & infl);
    assign out_data  = buf_v ? buf_d : rdata;
    assign pop       = out_valid & out_ready;
    assign buf_v_nx  = buf_v ? (pop ? (rvalid & infl) : 1'b1) : (rvalid & infl & ~pop);
    assign req       = (pend != '0) & ~buf_v_nx & ~clr;
    assign busy      = (pend != '0) | buf_v | infl;
    always_ff @(posedge clk or negedge rst_n)
      if (!rst_n) buf_v <= 1'b0; else if (clr) buf_v <= 1'b0; else buf_v <= buf_v_nx;
    always_ff @(posedge clk) if (rvalid & infl & (buf_v ? pop : ~pop)) buf_d <= rdata;
  end else begin : g_d2
    // two-entry FIFO (no bypass): sustains 1 word/cycle with a consumer that stalls now and then
    logic [1:0]  cnt;
    logic        wp, rp, push;
    logic [63:0] m [2];
    assign out_valid = (cnt != 2'd0);
    assign out_data  = m[rp];
    assign pop       = out_valid & out_ready;
    assign push      = rvalid & infl;
    assign req       = (pend != '0) & ~clr & (({1'b0, cnt} + {2'd0, infl} - {2'd0, pop}) < 3'd2);
    assign busy      = (pend != '0) | (cnt != 2'd0) | infl;
    always_ff @(posedge clk or negedge rst_n) begin
      if (!rst_n) begin cnt <= '0; wp <= 1'b0; rp <= 1'b0; end
      else if (clr) begin cnt <= '0; wp <= 1'b0; rp <= 1'b0; end
      else begin
        cnt <= cnt + {1'b0, push} - {1'b0, pop};
        if (push) wp <= ~wp;
        if (pop) rp <= ~rp;
      end
    end
    always_ff @(posedge clk) if (push) m[wp] <= rdata;
  end
endmodule

// Farm token sequence of one XOF stream: a first squeeze call of `fb` 128-byte blocks
// (tokens start=0, ct=1..4*fb), then one block per `more` pulse (start=fb, fb+1, ..., ct=1..4).
module top_tokgen (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        clr,
  input  logic        init,          // pulse: new stream
  input  logic [3:0]  fb,            // blocks of the first call
  input  logic        more,          // pulse: one more block (4 tokens)
  input  logic        issue,         // the current token was accepted by the farm
  output logic        pend,
  output logic [15:0] t_start,
  output logic [5:0]  t_ct
);
  logic [7:0] npend;
  logic [5:0] clen;
  assign pend = (npend != 8'd0);
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      npend <= '0; t_start <= '0; t_ct <= 6'd1; clen <= 6'd4;
    end else if (clr) begin
      npend <= '0;
    end else if (init) begin
      npend <= {2'b00, fb, 2'b00}; t_start <= '0; t_ct <= 6'd1; clen <= {fb, 2'b00};
    end else begin
      npend <= npend - {7'd0, issue} + (more ? 8'd4 : 8'd0);
      if (issue) begin
        if (t_ct == clen) begin
          t_start <= t_start + {12'd0, clen[5:2]}; t_ct <= 6'd1; clen <= 6'd4;
        end else t_ct <= t_ct + 6'd1;
      end
    end
  end
endmodule
