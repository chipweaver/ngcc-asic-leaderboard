// Symbol FIFO for one rANS encoder stream, stored in a single-port SRAM of DEPTH x 32 bits
// (4 symbol slots of 8 bits per word, first-arrived symbol in bits [7:0]).
// Input: 1 symbol/cycle. Output: popped by the encoder (<= 1 symbol / 2 cycles).
// The SRAM port is used for one word write per 4 input symbols (priority) and one word read per
// 4 output symbols; a 2-word output buffer hides the read latency.
module rans_sym_fifo #(
  parameter int DEPTH = 512,
  localparam int AW = $clog2(DEPTH)
) (
  input  logic          clk,
  input  logic          rst_n,
  input  logic          clr,        // synchronous clear (start / abort)
  input  logic          in_valid,
  output logic          in_ready,
  input  logic [7:0]    in_sym,
  output logic          out_valid,
  input  logic          out_pop,
  output logic [7:0]    out_sym,
  // SRAM port (sram_1rw DEPTH x 32)
  output logic          ce,
  output logic          we,
  output logic [AW-1:0] addr,
  output logic [31:0]   wdata,
  input  logic [31:0]   rdata
);
  // ---------------- write side ----------------
  logic [23:0] asm_q;            // up to 3 assembled symbols (datapath)
  logic [1:0]  acnt;             // number of symbols in asm_q
  logic        wpend;            // wbuf holds a full word to write this cycle
  logic [31:0] wbuf;
  logic [AW:0] wptr, rptr;       // word pointers (wptr: written, rptr: read issued)
  logic [AW:0] used;

  assign used     = wptr - rptr + {{AW{1'b0}}, wpend};
  assign in_ready = (acnt != 2'd3) || (used < DEPTH[AW:0]);
  wire in_fire = in_valid & in_ready;

  // ---------------- read side ----------------
  logic [31:0] s0, s1;           // output word buffer (s0 = current)
  logic        v0, v1, infl;
  logic [1:0]  idx;              // next symbol slot of s0

  wire rd_issue = !wpend && (wptr != rptr) && ({1'b0, v0} + {1'b0, v1} + {1'b0, infl} < 2'd2);

  assign ce    = wpend | rd_issue;
  assign we    = wpend;
  assign addr  = wpend ? wptr[AW-1:0] : rptr[AW-1:0];
  assign wdata = wbuf;

  assign out_valid = v0;
  always_comb begin
    case (idx)
      2'd0: out_sym = s0[7:0];
      2'd1: out_sym = s0[15:8];
      2'd2: out_sym = s0[23:16];
      default: out_sym = s0[31:24];
    endcase
  end
  wire pop_word = out_pop & v0 & (idx == 2'd3);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      acnt <= '0; wpend <= 1'b0; wptr <= '0; rptr <= '0;
      v0 <= 1'b0; v1 <= 1'b0; infl <= 1'b0; idx <= '0;
    end else if (clr) begin
      acnt <= '0; wpend <= 1'b0; wptr <= '0; rptr <= '0;
      v0 <= 1'b0; v1 <= 1'b0; infl <= 1'b0; idx <= '0;
    end else begin
      // write side
      if (wpend) begin
        wpend <= 1'b0;
        wptr  <= wptr + 1'b1;
      end
      if (in_fire) begin
        if (acnt == 2'd3) begin
          acnt  <= 2'd0;
          wpend <= 1'b1;
        end else begin
          acnt <= acnt + 1'b1;
        end
      end
      // read side
      if (rd_issue) rptr <= rptr + 1'b1;
      infl <= rd_issue;
      if (out_pop & v0) idx <= idx + 1'b1;
      if (pop_word) begin
        v0 <= v1 | infl;
        v1 <= v1 & infl;
      end else if (infl) begin
        if (!v0) v0 <= 1'b1;
        else     v1 <= 1'b1;
      end
    end
  end

  // datapath (no reset)
  always_ff @(posedge clk) begin
    if (in_fire) begin
      case (acnt)
        2'd0: asm_q[7:0]   <= in_sym;
        2'd1: asm_q[15:8]  <= in_sym;
        2'd2: asm_q[23:16] <= in_sym;
        default: wbuf <= {in_sym, asm_q};
      endcase
    end
    if (pop_word) begin
      s0 <= v1 ? s1 : rdata;
      if (v1 & infl) s1 <= rdata;
    end else if (infl) begin
      if (!v0) s0 <= rdata;
      else     s1 <= rdata;
    end
  end
endmodule
