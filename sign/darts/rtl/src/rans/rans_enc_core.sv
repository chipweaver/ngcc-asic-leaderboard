// rANS encoders of encode_hb_z1 / encode_h (thread 0 = hb, thread 1 = h) in one shared pipeline
// that interleaves the two threads (each thread: 1 symbol / 2 cycles, both run concurrently).
//
// Per symbol (ryg rans_byte, SCALE_BITS = 10; all reference tables are consistent):
//   renorm : while (x >= f<<21) { *--ptr = x & 255; x >>= 8; }        (0..2 bytes)
//   step   : x = (x/f)*1024 + x%f + start
// The quotient uses a 23x23 reciprocal estimate q' in {q-1, q} (r = floor(2^(22+s)/f),
// s = ceil(log2 f), x_t = x >> (s-2)) corrected with the remainder taken modulo 4096
// (exhaustively verified for every table frequency and every x < f*2^21).
//
// Schedule of a thread T (ph = thread owning stage A in a cycle):
//   cycle c-1 (ph = ~T, "load slot"): fetch T's next symbol parameters (shared ROM), take T's
//              state x (from stage B if T was there), decide the renorm byte count nb for the
//              next symbol (on both quotient candidates of stage B), load the stage-A registers.
//   cycle c   (ph =  T, stage A)    : emit nb bytes, x_t = x >> (8nb+s-2), q' = (x_t*r) >> 24.
//   cycle c+1 (ph = ~T, stage B)    : remainder, correction, new x  (and the next load slot).
// Bytes are written backwards into the staging SRAM: hb bytes end at byte 2048, h at byte 4096.
module rans_enc_core import rans_tab_pkg::*; (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        clr,          // start or abort: synchronous clear
  input  logic        go,           // start: begin a new try (with clr)
  input  logic [1:0]  mode,
  // symbol sources (FIFO outputs, symbol indices)
  input  logic        sv0, sv1,
  output logic        pop0, pop1,
  input  logic [7:0]  sym0, sym1,
  // status
  output logic        thr_done,     // both threads flushed (level)
  output logic        ovf,          // a stream exceeded BASE+255 bytes (sticky)
  output logic [12:0] ptr_hb,       // len_hb = 2048 - ptr_hb, len_h = 4096 - ptr_h
  output logic [12:0] ptr_h,
  input  logic        kill,         // failure known: stop
  // staging SRAM write port
  output logic        sw_en,
  output logic [8:0]  sw_addr,
  output logic [63:0] sw_data
);
  localparam logic [1:0] S_IDLE = 2'd0, S_RUN = 2'd1, S_FL = 2'd2, S_DONE = 2'd3;

  logic [11:0] nsym [2];
  logic [11:0] lmax [2];   // BASE + 255
  always_comb begin
    case (mode)
      2'd0:    begin nsym[0] = 12'd1024; nsym[1] = 12'd512;  lmax[0] = 12'd475;  lmax[1] = 12'd335;  end
      2'd1:    begin nsym[0] = 12'd1536; nsym[1] = 12'd1024; lmax[0] = 12'd655;  lmax[1] = 12'd555;  end
      default: begin nsym[0] = 12'd3072; nsym[1] = 12'd2048; lmax[0] = 12'd1755; lmax[1] = 12'd1255; end
    endcase
  end

  // ---------------- thread state ----------------
  logic [1:0]  st   [2];
  logic [1:0]  fl   [2];      // flush step
  logic [11:0] nld  [2];      // symbols loaded into stage A
  logic [30:0] x    [2];      // rANS state (x < 2^31), valid when T is not in stage A/B
  logic [12:0] ptr  [2];      // byte pointer (next byte goes to ptr-1)
  logic [63:0] asmw [2];      // word under assembly
  logic        ph;

  assign ptr_hb   = ptr[0];
  assign ptr_h    = ptr[1];
  assign thr_done = (st[0] == S_DONE) && (st[1] == S_DONE);

  // ---------------- stage B (thread bt, issued to A in the previous cycle) ----------------
  // re = xr - q'*f in [0, 2f); re - f in [-f, f) so ge = (re >= f) = ~bit11 of (xr - f - q'*f) mod 4096;
  // new state x = {q' + ge, (xr + start - q'*f - ge*f) mod 1024}; operands prepared in stage A.
  logic        bv, bt;
  logic [20:0] bq;
  logic [9:0]  bf;
  logic [11:0] bxf;           // (xr - f) mod 4096
  logic [9:0]  bc0, bc1;      // (xr + start) mod 1024, (xr + start - f) mod 1024
  wire [11:0] lp  = bq[11:0] * {2'b00, bf};
  wire [11:0] dd  = bxf - lp;
  wire        ge  = ~dd[11];
  wire [20:0] bq1 = bq + 21'd1;
  wire [20:0] qn  = ge ? bq1 : bq;
  wire [9:0]  lo0 = bc0 - lp[9:0];
  wire [9:0]  lo1 = bc1 - lp[9:0];
  wire [30:0] xn  = {qn, ge ? lo1 : lo0};

  // ---------------- load slot for thread u = ~ph ----------------
  wire        u     = ~ph;
  wire        su_v  = u ? sv1 : sv0;
  wire [7:0]  su    = u ? sym1 : sym0;
  wire        inB   = bv && (bt == u);                 // u's previous symbol is in stage B now
  wire        ld    = (st[u] == S_RUN) && !kill && su_v && (nld[u] != nsym[u]);
  wire        fl_ld = (st[u] == S_FL) && !kill;
  assign pop0 = ld & ~u;
  assign pop1 = ld &  u;
  wire [45:0] rom = enc_prm(u, mode, su[6:0]);
  wire [9:0]  fu  = rom[45:36];
  wire [3:0]  su_s = rom[25:22];
  // renorm byte count on candidate states: x >= f<<21 <=> x[30:21] >= f, x >= f<<29 <=> x[30:29] >= f
  function automatic logic [1:0] nbf(input logic [9:0] hi10, input logic [9:0] f);
    nbf = (hi10 >= f) ? (({8'd0, hi10[9:8]} >= f) ? 2'd2 : 2'd1) : 2'd0;
  endfunction
  wire [1:0]  nb_q0 = nbf(bq[20:11], fu);
  wire [1:0]  nb_q1 = nbf(bq1[20:11], fu);
  wire [1:0]  nb_x  = nbf(x[u][30:21], fu);
  wire [1:0]  nb_u  = inB ? (ge ? nb_q1 : nb_q0) : nb_x;
  wire [30:0] xu    = inB ? xn : x[u];

  // ---------------- stage A registers ----------------
  logic        av, afl, at;
  logic [1:0]  afs;           // flush step of an A flush op
  logic [30:0] ax;
  logic [1:0]  anb;
  logic [4:0]  ash;           // 8*nb + s
  logic [21:0] ar;
  logic [9:0]  af, ast;

  // stage A datapath
  logic [30:0] xr;
  always_comb begin
    case (anb)
      2'd2:    xr = {16'd0, ax[30:16]};
      2'd1:    xr = {8'd0,  ax[30:8]};
      default: xr = ax;
    endcase
  end
  wire [32:0] ysh  = {ax, 2'b00} >> ash;
  wire [22:0] xt   = ysh[22:0];
  wire [45:0] prod = xt * {1'b1, ar};

  // byte emission of the stage-A thread
  logic [1:0] en_n;
  logic [7:0] e_hi, e_lo;     // e_hi goes to ptr-1, e_lo to ptr-2
  always_comb begin
    en_n = 2'd0; e_hi = ax[7:0]; e_lo = ax[15:8];
    if (av) en_n = anb;
    else if (afl) begin
      if (afs == 2'd0)      begin en_n = 2'd2; e_hi = {1'b0, ax[30:24]}; e_lo = ax[23:16]; end
      else if (afs == 2'd1) begin en_n = 2'd2; e_hi = ax[15:8];          e_lo = ax[7:0];   end
    end
  end

  // byte writer (only the stage-A thread writes in a cycle)
  wire [12:0] pw  = ptr[at];
  wire [12:0] a1  = pw - 13'd1;
  wire [2:0]  l1  = a1[2:0];
  wire [2:0]  l2  = l1 - 3'd1;
  logic [63:0] wbase, wnext;
  logic        wr;
  logic [8:0]  wa;
  always_comb begin
    wbase = asmw[at];
    wr    = 1'b0;
    wa    = a1[11:3];
    if (en_n != 2'd0) wbase[8*l1 +: 8] = e_hi;
    if (en_n == 2'd2 && l1 != 3'd0) wbase[8*l2 +: 8] = e_lo;
    wnext = wbase;
    if (en_n != 2'd0 && (l1 == 3'd0 || (en_n == 2'd2 && l1 == 3'd1))) begin
      wr = 1'b1;
      if (en_n == 2'd2 && l1 == 3'd0) wnext[63:56] = e_lo;
    end
    if (afl && afs == 2'd2) begin
      wr = (pw[2:0] != 3'd0);     // final partial word (lanes >= ptr&7)
      wa = pw[11:3];
    end
  end
  assign sw_en   = wr & ~kill;
  assign sw_addr = wa;
  assign sw_data = wbase;

  wire [12:0] ptr_n = pw - {11'd0, en_n};
  wire [12:0] ebase = at ? 13'd4096 : 13'd2048;
  wire [12:0] cnt_n = ebase - ptr_n;
  wire        aact  = (av | afl) & ~kill;

  // ---------------- sequential ----------------
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ph <= 1'b1; bv <= 1'b0; av <= 1'b0; afl <= 1'b0; ovf <= 1'b0;
      for (int i = 0; i < 2; i++) begin
        st[i] <= S_IDLE; fl[i] <= '0; nld[i] <= '0; ptr[i] <= '0;
      end
    end else if (clr) begin
      ph <= 1'b1; bv <= 1'b0; av <= 1'b0; afl <= 1'b0; ovf <= 1'b0;
      for (int i = 0; i < 2; i++) begin
        st[i] <= go ? S_RUN : S_IDLE; fl[i] <= '0; nld[i] <= '0;
        ptr[i] <= i ? 13'd4096 : 13'd2048;
      end
    end else begin
      ph  <= ~ph;
      bv  <= av & ~kill;
      av  <= ld;
      afl <= fl_ld;
      if (ld) nld[u] <= nld[u] + 1'b1;
      // RUN -> FL once every symbol was loaded and the last one has left stage B
      if (st[u] == S_RUN && nld[u] == nsym[u] && !inB && !(av && at == u)) st[u] <= S_FL;
      if (fl_ld) begin
        if (fl[u] == 2'd2) st[u] <= S_DONE;
        fl[u] <= fl[u] + 1'b1;
      end
      if (aact) ptr[at] <= ptr_n;
      if (aact && cnt_n > {1'b0, lmax[at]}) ovf <= 1'b1;
    end
  end

  always_ff @(posedge clk) begin
    if (go) begin
      x[0] <= 31'h0080_0000;
      x[1] <= 31'h0080_0000;
    end else if (bv) begin
      x[bt] <= xn;
    end
    // stage A load (thread u)
    at  <= u;
    afs <= fl[u];
    ax  <= xu;
    anb <= nb_u;
    ash <= {nb_u, 3'b000} + {1'b0, su_s};
    ar  <= rom[21:0];
    af  <= fu;
    ast <= rom[35:26];
    if (aact) asmw[at] <= wnext;
    // stage B load
    bt  <= at;
    bq  <= prod[44:24];
    bf  <= af;
    bxf <= xr[11:0] - {2'b00, af};
    bc0 <= xr[9:0] + ast;
    bc1 <= xr[9:0] + ast - af;
  end
endmodule
