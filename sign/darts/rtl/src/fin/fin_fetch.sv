// One-word read-ahead for a lane that consumes a pool polynomial sequence word by word:
// polynomials seq[0], seq[1], ..., seq[np-1] (3 bits each), words nw-1 down to 0 in each.
// Read port with 1-cycle latency; the arriving word is usable in its arrival cycle (bypass) and
// kept in buf.
// A new read is requested when the held word is empty or being released (pop) in this cycle,
// so a consumer taking one word per >= 1 cycle never waits once granted.
module fin_fetch #(parameter int W = 128) (
  input  logic          clk,
  input  logic          rst_n,
  input  logic          clr,        // sync clear (abort / start)
  input  logic          init,       // load the sequence (one cycle)
  input  logic [17:0]   seq,        // polynomial sequence, entry i at [3i+2:3i] (i < 6)
  input  logic [2:0]    np,
  input  logic [8:0]    nw,         // words per polynomial (128 or 256)
  input  logic          run,        // requests allowed
  // read port
  output logic          req,
  input  logic          gnt,
  output logic [2:0]    rpoly,
  output logic [7:0]    raddr,
  input  logic [W-1:0]  rdata,
  // consumer
  output logic          avail,
  output logic [W-1:0]  data,
  input  logic          pop         // consumer releases the current word (only when avail)
);
  logic          bv, pend;
  logic [W-1:0]  buf_q;
  logic [2:0]    cp;
  logic [7:0]    ca;
  logic [2:0]    pleft, pi;

  assign rpoly = cp;
  assign raddr = ca;
  assign req   = run && (pleft != 3'd0) && !pend && (!bv || pop);
  assign avail = bv || pend;
  assign data  = bv ? buf_q : rdata;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      bv <= 1'b0; pend <= 1'b0; cp <= '0; ca <= '0; pleft <= '0; pi <= '0;
    end else if (clr) begin
      bv <= 1'b0; pend <= 1'b0; pleft <= '0;
    end else if (init) begin
      bv <= 1'b0; pend <= 1'b0;
      cp <= seq[2:0]; pi <= 3'd1; ca <= 8'(nw - 9'd1); pleft <= np;
    end else begin
      pend <= req && gnt;
      if (pend)     bv <= !pop;
      else if (pop) bv <= 1'b0;
      if (req && gnt) begin
        if (ca == 8'd0) begin
          ca    <= 8'(nw - 9'd1);
          cp    <= seq[3*pi +: 3];
          pi    <= pi + 3'd1;
          pleft <= pleft - 3'd1;
        end else begin
          ca <= ca - 8'd1;
        end
      end
    end
  end

  always_ff @(posedge clk) begin
    if (pend) buf_q <= rdata;
  end
endmodule
