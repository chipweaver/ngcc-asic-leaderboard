// Signature tail copy: streams [2 length bytes][Enc(hb)][Enc(h)][zero padding] as 64-bit
// little-endian beats with byte enables; word addresses are relative to the signature start.
// Two passes over the staging SRAM (hb bytes end at staging byte 2048, h bytes at byte 4096):
//   pass 0: tail bytes [0, 2+len_hb)           length bytes + hb   (be = exactly these bytes)
//   pass 1: tail bytes [2+len_hb, SIGEND-S0)   h, then zero pad    (be = exactly these bytes)
// The word holding the hb/h boundary is emitted twice with disjoint byte enables.
// Tail byte p of a pass is staging byte D+p; a beat is ({W[k+1], W[k]} >> 8*(D&7)).
// Throughput 1 beat/cycle (2-entry output queue covers the SRAM read latency).
module rans_copy (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        clr,
  input  logic        go,           // copy command (mode, len_* stable until done)
  input  logic [1:0]  mode,
  input  logic [11:0] len_hb,
  input  logic [11:0] len_h,
  output logic        busy,
  output logic        done,         // pulse after the last beat was accepted
  // staging SRAM read port
  output logic        sr_en,
  output logic [8:0]  sr_addr,
  input  logic [63:0] sr_data,
  // tail stream
  output logic        tail_valid,
  input  logic        tail_ready,
  output logic [9:0]  tail_waddr,
  output logic [63:0] tail_data,
  output logic [7:0]  tail_be
);
  // per-mode constants
  logic [9:0]  s0w;      // word index (from the signature start) of the length bytes
  logic [11:0] relend;   // CRYPTO_SIGNATUREBYTES - S0
  logic [7:0]  bhb, bh;  // BASE_ENC_HB_Z1, BASE_ENC_H (low 8 bits)
  always_comb begin
    case (mode)
      2'd0:    begin s0w = 10'd122; relend = 12'd473;  bhb = 8'd220;          bh = 8'd80;           end
      2'd1:    begin s0w = 10'd203; relend = 12'd865;  bhb = 8'(400);         bh = 8'(300);         end
      default: begin s0w = 10'd400; relend = 12'd2651; bhb = 8'(1500);        bh = 8'(1000);        end
    endcase
  end

  localparam logic [1:0] C_IDLE = 2'd0, C_LOAD = 2'd1, C_RUN = 2'd2, C_DRAIN = 2'd3;
  logic [1:0] cs;
  logic       pass, first, infl, infl_prime;
  logic [8:0] rk;
  logic [9:0] nrd, wo;
  logic [63:0] prev;

  // pass parameters (static while a pass runs)
  wire [11:0] e_hb = 12'd2 + len_hb;
  wire [11:0] e_h  = e_hb + len_h;
  wire [11:0] dsrc = pass ? (12'd0 - len_h - e_hb) : (12'd2048 - e_hb);
  wire [11:0] dlo  = pass ? e_hb   : 12'd2;
  wire [11:0] dhi  = pass ? e_h    : e_hb;
  wire [11:0] blo  = pass ? e_hb   : 12'd0;
  wire [11:0] bhi  = pass ? relend : e_hb;
  wire [9:0]  w0   = pass ? {1'b0, e_hb[11:3]} : 10'd0;
  wire [11:0] bhm1 = bhi - 12'd1;
  wire [9:0]  w1   = {1'b0, bhm1[11:3]};
  wire [2:0]  sh   = dsrc[2:0];
  wire [11:0] k0b  = dsrc + {w0[8:0], 3'b000};

  // output queue
  logic [1:0]  qn;
  logic [81:0] q0, q1;   // {waddr, be, data}
  wire  pop    = (qn != 2'd0) & tail_ready;
  wire  [1:0] qn_eff = qn - {1'b0, pop};
  wire  issue  = (cs == C_RUN) && (nrd != 10'd0) && ({1'b0, qn_eff} + {2'b0, infl} < 3'd2);

  assign sr_en   = issue;
  assign sr_addr = rk;
  assign busy    = (cs != C_IDLE);
  assign tail_valid = (qn != 2'd0);
  assign tail_waddr = q0[81:72];
  assign tail_be    = q0[71:64];
  assign tail_data  = q0[63:0];

  function automatic logic [7:0] lt_mask(input logic [9:0] w, input logic [11:0] b);
    // lanes j of tail word w with 8w+j < b
    if (w < {1'b0, b[11:3]})       return 8'hFF;
    else if (w == {1'b0, b[11:3]}) return 8'hFF >> (4'd8 - {1'b0, b[2:0]});
    else                           return 8'h00;
  endfunction

  logic [127:0] cat;
  logic [63:0]  sdat, beat;
  logic [7:0]   dm, bm;
  always_comb begin
    cat  = {sr_data, prev} >> {sh, 3'b000};
    sdat = (sh == 3'd0) ? sr_data : cat[63:0];
    dm = lt_mask(wo, dhi) & ~lt_mask(wo, dlo);
    bm = lt_mask(wo, bhi) & ~lt_mask(wo, blo);
    for (int j = 0; j < 8; j++) beat[8*j +: 8] = dm[j] ? sdat[8*j +: 8] : 8'h00;
    if (!pass && wo == 10'd0) begin
      beat[7:0]  = len_hb[7:0] - bhb;
      beat[15:8] = len_h[7:0]  - bh;
    end
  end
  wire produce = infl & ~infl_prime;
  wire [81:0] qin = {s0w + wo, bm, beat};

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      cs <= C_IDLE; pass <= 1'b0; first <= 1'b0; infl <= 1'b0; infl_prime <= 1'b0;
      nrd <= '0; qn <= '0; done <= 1'b0;
    end else if (clr) begin
      cs <= C_IDLE; pass <= 1'b0; first <= 1'b0; infl <= 1'b0; infl_prime <= 1'b0;
      nrd <= '0; qn <= '0; done <= 1'b0;
    end else begin
      done <= 1'b0;
      infl <= issue;
      if (issue) begin
        infl_prime <= first;
        first      <= 1'b0;
        nrd        <= nrd - 1'b1;
      end
      qn <= qn_eff + {1'b0, produce};
      case (cs)
        C_IDLE: if (go) begin cs <= C_LOAD; pass <= 1'b0; end
        C_LOAD: begin
          nrd   <= w1 - w0 + 10'd1 + {9'd0, (sh != 3'd0)};
          first <= (sh != 3'd0);
          cs    <= C_RUN;
        end
        C_RUN: if (nrd == 10'd0 && !infl) begin
          if (!pass) begin pass <= 1'b1; cs <= C_LOAD; end
          else cs <= C_DRAIN;
        end
        default: if (qn_eff == 2'd0) begin cs <= C_IDLE; done <= 1'b1; end
      endcase
    end
  end

  always_ff @(posedge clk) begin
    if (cs == C_LOAD) begin
      rk <= k0b[11:3];
      wo <= w0;
    end else begin
      if (issue)   rk <= rk + 1'b1;
      if (produce) wo <= wo + 1'b1;
    end
    if (infl) prev <= sr_data;
    // queue: q0 is the head
    if (pop) begin
      q0 <= (qn == 2'd2) ? q1 : qin;
      if (produce && qn == 2'd2) q1 <= qin;
    end else if (produce) begin
      if (qn == 2'd0) q0 <= qin;
      else            q1 <= qin;
    end
  end
endmodule
