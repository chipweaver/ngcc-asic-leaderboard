// rANS decoder of decode_hb_z1 (ST=0) / decode_h (ST=1) with its byte window.
//   init   : x = LE32(4 bytes); fail if x < 2^23 or x >= 2^31          ("corrupted initial state")
//   symbol : slot = x & 1023; s = symbol(slot); x = f_s*(x>>10) + slot - start_s;
//            while (x < 2^23 && ptr < end) x = (x << 8) | *ptr++      (at most 2 bytes)
//   final  : fail if x != 2^23 or ptr != end                      ("final state" / "size mismatch")
// All slot -> symbol tables are consistent (every slot maps to a valid symbol with
// start <= slot < start+freq), so the "invalid symbol" return is unreachable.
// While bytes remain, x stays in [2^23, 2^31); after the end x may drop below 2^23 and keeps
// evolving with the same arithmetic (x < 2^31 always), exactly like the reference.
// TWO=0: one symbol per cycle (lookup, multiply-add, renorm in one cycle).
// TWO=1: one symbol per two cycles (lookup registered, then multiply-add/renorm).
module rans_dec_core import rans_tab_pkg::*; #(
  parameter bit ST  = 1'b0,
  parameter bit TWO = 1'b0
) (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        clr,
  input  logic [1:0]  mode,
  input  logic        start,      // pulse: begin (size, off, nsym stable from start to done)
  input  logic [11:0] size,       // stream bytes (size_in)
  input  logic [2:0]  off,        // lane of the first stream byte in the first word
  input  logic [11:0] nsym,
  input  logic        drain,      // accept and drop words (after done / on failure)
  // word input (stream bytes, little endian lanes)
  input  logic        w_valid,
  output logic        w_ready,
  input  logic [63:0] w_data,
  // symbol output
  input  logic        hold,       // do not produce a symbol this cycle
  output logic        sym_valid,
  output logic [6:0]  sym,
  output logic        done,       // pulse
  output logic        fail        // valid with done
);
  localparam int MM = ST ? 71 : 35;     // max alphabet size over the modes

  localparam logic [2:0] D_IDLE = 3'd0, D_INIT0 = 3'd1, D_INIT1 = 3'd2, D_RUN = 3'd3, D_FIN = 3'd4;
  logic [2:0]  ds;
  logic [30:0] x;
  logic [11:0] rem, cnt;
  logic        ph2;                 // TWO: 0 = lookup cycle, 1 = update cycle

  // ---------------- byte window ----------------
  // Two words q0 (older), q1 and a byte pointer p in [0, 9] into {q1, q0}. A word is popped in
  // the cycle after it was consumed (p >= 8, decided from registers), so the late renorm byte
  // count only drives the 4-bit pointer.
  logic [63:0] q0, q1;
  logic        v0, v1;
  logic [3:0]  p;
  wire [127:0] cat  = {q1, q0};
  wire  [7:0]  b0   = cat[8*p +: 8];
  wire  [7:0]  b1   = cat[8*(p+4'd1) +: 8];
  wire  popc   = v0 & p[3];                                   // q0 fully consumed
  wire  avail1 = v0 & (v1 | (p <= 4'd7));
  wire  avail2 = v0 & (v1 ? (p <= 4'd14) : (p <= 4'd6));
  wire  rem0   = (rem == 12'd0);
  wire  rem1   = (rem == 12'd1);
  wire  bytes_ok = rem0 | (rem1 & avail1) | avail2;
  assign w_ready = drain | ~v1 | popc;
  wire  w_acc  = w_valid & w_ready & ~drain;

  // ---------------- symbol lookup ----------------
  wire [9:0] slot = x[9:0];
  logic [MM-1:0] ge [3];
  logic [9:0]  lf, lst;
  logic [6:0]  lsym;
  always_comb begin
    lf = '0; lst = '0; lsym = '0;
    for (int m = 0; m < 3; m++) begin
      for (int s = 0; s < MM; s++) begin
        if (s < dec_m(ST, 2'(m))) ge[m][s] = (slot >= dec_start(ST, 2'(m), 7'(s)));
        else                      ge[m][s] = 1'b0;
      end
      if (mode == 2'(m)) begin
        for (int s = 0; s < MM; s++) begin
          if (s < dec_m(ST, 2'(m))) begin
            if (ge[m][s] && (s == MM-1 || !ge[m][(s+1) % MM])) begin
              lf   = lf   | dec_freq(ST, 2'(m), 7'(s));
              lst  = lst  | dec_start(ST, 2'(m), 7'(s));
              lsym = lsym | 7'(s);
            end
          end
        end
      end
    end
  end

  // lookup register (TWO) or direct (one cycle)
  logic [9:0] rf, rst_, rslot;
  logic [6:0] rsym;
  wire [9:0] uf    = TWO ? rf    : lf;
  wire [9:0] ust   = TWO ? rst_  : lst;
  wire [9:0] uslot = TWO ? rslot : slot;
  wire [6:0] usym  = TWO ? rsym  : lsym;

  // ---------------- state update ----------------
  wire [30:0] xd    = 31'(uf * x[30:10]) + {21'd0, uslot} - {21'd0, ust};
  wire        need1 = (xd[30:23] == 8'd0);
  wire        need2 = (xd[30:15] == 16'd0);
  wire        t1    = need1 & ~rem0;
  wire        t2    = need1 & need2 & ~rem0 & ~rem1;
  wire [1:0]  nb    = t2 ? 2'd2 : (t1 ? 2'd1 : 2'd0);
  wire [30:0] xnx   = t2 ? {xd[14:0], b0, b1} : (t1 ? {xd[22:0], b0} : xd);

  wire step_cyc = (ds == D_RUN) && (!TWO || ph2);
  wire look_cyc = (ds == D_RUN) && TWO && !ph2;
  wire step     = step_cyc && !hold && bytes_ok;
  wire init_ok  = avail2;
  wire init     = (ds == D_INIT0 || ds == D_INIT1) && init_ok;
  wire [1:0] adv = step ? nb : (init ? 2'd2 : 2'd0);

  // window advance
  wire [3:0] pb = popc ? {1'b0, p[2:0]} : p;
  wire [3:0] pn = pb + {2'b00, adv};

  assign sym_valid = step;
  assign sym       = usym;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ds <= D_IDLE; v0 <= 1'b0; v1 <= 1'b0; ph2 <= 1'b0; done <= 1'b0; fail <= 1'b0;
    end else if (clr) begin
      ds <= D_IDLE; v0 <= 1'b0; v1 <= 1'b0; ph2 <= 1'b0; done <= 1'b0; fail <= 1'b0;
    end else begin
      done <= 1'b0;
      if (start) begin
        ds <= D_INIT0; ph2 <= 1'b0; fail <= 1'b0;
      end else begin
        case (ds)
          D_INIT0: if (init_ok) ds <= D_INIT1;
          D_INIT1: if (init_ok) begin
            // x = {b1, b0, x[15:0]}: fail if >= 2^31 (b1[7]) or < 2^23 (bits 30..23 zero)
            if (b1[7] || ({b1[6:0], b0[7]} == 8'd0)) begin
              ds <= D_IDLE; done <= 1'b1; fail <= 1'b1;
            end else ds <= (nsym == 12'd0) ? D_FIN : D_RUN;
          end
          D_RUN: begin
            if (look_cyc) ph2 <= 1'b1;
            if (step) begin
              ph2 <= 1'b0;
              if (cnt == nsym - 12'd1) ds <= D_FIN;
            end
          end
          D_FIN: begin
            ds <= D_IDLE; done <= 1'b1;
            fail <= (x != 31'h0080_0000) || !rem0;
          end
          default: ;
        endcase
      end
      // window
      if (start) begin
        v0 <= 1'b0; v1 <= 1'b0;
      end else if (popc) begin
        if (v1) begin v1 <= w_acc; end
        else    begin v0 <= w_acc; end
      end else if (w_acc) begin
        if (!v0) v0 <= 1'b1;
        else     v1 <= 1'b1;
      end
    end
  end

  always_ff @(posedge clk) begin
    if (start) begin
      p   <= {1'b0, off};
      rem <= size;
      cnt <= '0;
    end else begin
      p <= pn;
      if (init) rem <= rem - 12'd2;
      if (step) begin
        rem <= rem - {10'd0, nb};
        cnt <= cnt + 12'd1;
      end
    end
    if (ds == D_INIT0 && init_ok) x[15:0]  <= {b1, b0};
    if (ds == D_INIT1 && init_ok) x[30:16] <= {b1[6:0], b0};
    if (step) x <= xnx;
    if (look_cyc) begin
      rf <= lf; rst_ <= lst; rslot <= slot; rsym <= lsym;
    end
    if (popc) begin
      if (v1) begin q0 <= q1; if (w_acc) q1 <= w_data; end
      else    q0 <= w_data;
    end else if (w_acc) begin
      if (!v0) q0 <= w_data;
      else     q1 <= w_data;
    end
  end
endmodule
