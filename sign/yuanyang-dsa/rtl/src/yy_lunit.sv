`timescale 1ns/1ps
// Loader: LOADP field e1 e2 e2_en. Reads one secret-key field through the input object port and writes
// ENC1(v) to slot e1 and, when e2_en, ENC2(v) to slot e2 through the auxiliary port.
//
// Every field starts on a 16-byte word of the SK object: word base + (m << (3 + set)), base = h bytes / 16.
//   input words -> three-word buffer -> byte-aligned extraction -> value word vw (eight int32)
//               -> eight ENC lanes (ENC1, then ENC2 of the same values) -> auxiliary write register.
// int32 and 22-bit fields come four values per beat (one input word, or 11 bytes through
// |z| * inv_sigma_sq with one multiplier stage and one rounding stage); the first beat of a pool word
// waits in zl, the second one loads vw together with it.
// Stages hand over with valid/ready; ready depends on ax_gnt, the input requests stop when the buffer
// (plus the words under way) is full.
// Cycles per pool word without stalls: 1 (int8, int16 with one destination), 2 otherwise.
module yy_lunit (
    input  wire         clk,
    input  wire         rst_n,
    input  wire [1:0]   set,
    // command
    input  wire         start,
    input  wire [63:0]  ins,
    output wire         busy,
    // input object port
    output wire         in_req,
    output wire [29:0]  in_addr,
    input  wire         in_gnt,
    input  wire [127:0] in_data,
    // auxiliary port
    output wire         ax_req,
    output wire         ax_we,
    output wire [5:0]   ax_bank,
    output wire [7:0]   ax_adr,
    output wire [255:0] ax_wd,
    input  wire         ax_gnt,
    input  wire [255:0] ax_rd
);
`include "yy_ucode.svh"
  `define LFLD(f) ins[F_LOADP_``f``_L +: F_LOADP_``f``_W]
  localparam [1:0] T8 = 2'd0, T16 = 2'd1, T32 = 2'd2, TZ = 2'd3;

  // ------------------------------------------------------------------ command decode
  wire [3:0] d_field = `LFLD(FIELD);
  wire [1:0] d_ty = (d_field < 4'd4) ? T8 : (d_field == 4'd4) ? T16 : (d_field < 4'd8) ? T32 : TZ;
  reg  [6:0] d_m;                    // field start in units of D/64 words
  always @* begin
    case (d_field)
      4'd0: d_m = 7'd0;   4'd1: d_m = 7'd4;   4'd2: d_m = 7'd8;   4'd3: d_m = 7'd12;
      4'd4: d_m = 7'd16;  4'd5: d_m = 7'd24;  4'd6: d_m = 7'd40;  4'd7: d_m = 7'd56;
      4'd8: d_m = 7'd72;  4'd9: d_m = 7'd83;  4'd10: d_m = 7'd94; default: d_m = 7'd105;
    endcase
  end
  wire [27:0] d_base  = (set == 2'd0) ? 28'd46 : (set == 2'd1) ? 28'd98 : 28'd208;
  wire [27:0] d_first = d_base + ({21'd0, d_m} << (3 + set));
  wire [9:0]  d_unit  = 10'd32 << set;                                  // D / 16
  wire [9:0]  d_words = (d_ty == T8) ? d_unit : (d_ty == T16) ? {d_unit[8:0], 1'b0} :
                        (d_ty == T32) ? {d_unit[7:0], 2'b00} : ((10'd88) << set);
  wire [9:0]  d_beats = (d_ty == TZ || d_ty == T32) ? {d_unit[7:0], 2'b00} : {d_unit[8:0], 1'b0};

  reg         busy_r, fin;
  reg  [1:0]  ty, set_r;
  reg  [5:0]  e1, e2;
  reg         e2en;
  assign busy = busy_r;

  // ------------------------------------------------------------------ handshakes
  reg         in_req_r, dv;
  reg  [27:0] in_widx;
  reg  [9:0]  rq_left, gleft;
  reg  [127:0] w0, w1, w2;
  reg  [1:0]  wcnt;
  reg  [3:0]  off;                   // byte offset of the next beat in w0
  reg         m0_v, m0_h, m1_v, m1_h, zh;
  reg         zl_v, vw_v, ph;
  reg         ax_req_r;
  reg  [7:0]  wi;

  wire        ax_ready = ~ax_req_r | ax_gnt;
  wire        enc_fire = vw_v & ax_ready;
  wire        vw_rel   = enc_fire & (ph | ~e2en);
  wire        vw_ready = ~vw_v | vw_rel;
  wire        m1_fire  = m1_v & (m1_h ? vw_ready : ~zl_v);
  wire        m1_ready = ~m1_v | m1_fire;
  wire        m0_fire  = m0_v & m1_ready;
  wire        m0_ready = ~m0_v | m1_ready;

  wire        need2 = (ty == TZ) & (off > 4'd5);
  wire        have  = (need2 ? wcnt[1] : (wcnt != 2'd0)) & (gleft != 10'd0);
  wire        fire  = have & ((ty == TZ) ? m0_ready : (ty == T32 && !zh) ? ~zl_v : vw_ready);
  wire [4:0]  offn  = {1'b0, off} + ((ty == TZ) ? 5'd11 : 5'd8);
  wire        adv   = fire & ((ty == T32) | (ty == T16) | offn[4]);
  wire        zl_ld = (fire & (ty == T32) & ~zh) | (m1_fire & ~m1_h);       // first half of a pool word
  wire        vw_ld = (fire & ((ty == T8) | (ty == T16) | ((ty == T32) & zh))) | (m1_fire & m1_h);
  wire [1:0]  wkeep = wcnt - {1'b0, adv};
  wire        gnt_ok = in_req_r & in_gnt;
  wire [9:0]  rq_n  = rq_left - {9'd0, gnt_ok};
  wire [2:0]  occ   = {1'b0, wkeep} + {2'd0, dv} + {2'd0, gnt_ok};
  wire [7:0]  nwm1  = (set_r == 2'd0) ? 8'd63 : (set_r == 2'd1) ? 8'd127 : 8'd255;

  assign in_req  = in_req_r;
  assign in_addr = {2'd2, in_widx};

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      busy_r <= 1'b0; fin <= 1'b0; ty <= 2'd0; set_r <= 2'd0; e1 <= 6'd0; e2 <= 6'd0; e2en <= 1'b0;
      in_req_r <= 1'b0; dv <= 1'b0; in_widx <= 28'd0; rq_left <= 10'd0; gleft <= 10'd0; wcnt <= 2'd0; off <= 4'd0;
      m0_v <= 1'b0; m0_h <= 1'b0; m1_v <= 1'b0; m1_h <= 1'b0; zh <= 1'b0; zl_v <= 1'b0; vw_v <= 1'b0; ph <= 1'b0;
      ax_req_r <= 1'b0; wi <= 8'd0;
    end else if (start) begin
      busy_r <= 1'b1; fin <= 1'b0; ty <= d_ty; set_r <= set; e1 <= `LFLD(E1); e2 <= `LFLD(E2); e2en <= `LFLD(E2_EN);
      in_req_r <= 1'b0; dv <= 1'b0; in_widx <= d_first; rq_left <= d_words; gleft <= d_beats; wcnt <= 2'd0; off <= 4'd0;
      m0_v <= 1'b0; m0_h <= 1'b0; m1_v <= 1'b0; m1_h <= 1'b0; zh <= 1'b0; zl_v <= 1'b0; vw_v <= 1'b0; ph <= 1'b0;
      ax_req_r <= 1'b0; wi <= 8'd0;
    end else if (busy_r) begin
      // input requests
      in_req_r <= (in_req_r & ~in_gnt) | ((rq_n != 10'd0) & (occ < 3'd3));
      dv <= gnt_ok;
      if (gnt_ok) begin in_widx <= in_widx + 28'd1; rq_left <= rq_n; end
      wcnt <= wkeep + {1'b0, dv};
      // gather
      if (fire) begin
        gleft <= gleft - 10'd1;
        if (ty == T8 || ty == TZ) off <= offn[3:0];
        if (ty == TZ || ty == T32) zh <= ~zh;
      end
      // multiplier stages
      if (fire && ty == TZ) begin m0_v <= 1'b1; m0_h <= zh; end
      else if (m0_fire) m0_v <= 1'b0;
      if (m0_fire) begin m1_v <= 1'b1; m1_h <= m0_h; end
      else if (m1_fire) m1_v <= 1'b0;
      // value word
      if (zl_ld) zl_v <= 1'b1;
      else if (vw_ld) zl_v <= 1'b0;
      if (vw_ld) vw_v <= 1'b1;
      else if (vw_rel) vw_v <= 1'b0;
      // encode and write
      if (enc_fire) begin
        ax_req_r <= 1'b1;
        if (ph | ~e2en) begin
          ph <= 1'b0; wi <= wi + 8'd1;
          if (wi == nwm1) fin <= 1'b1;
        end else ph <= 1'b1;
      end else if (ax_gnt) ax_req_r <= 1'b0;
      if (fin & ax_ready) busy_r <= 1'b0;
    end
  end

  // ------------------------------------------------------------------ input buffer
  always @(posedge clk) begin
    if (busy_r) begin
      if (adv) begin w0 <= w1; w1 <= w2; end
      if (dv) begin
        case (wkeep)
          2'd0: w0 <= in_data;
          2'd1: w1 <= in_data;
          default: w2 <= in_data;
        endcase
      end
    end
  end

  // ------------------------------------------------------------------ extraction
  wire [255:0] win = {w1, w0};
  wire [255:0] wsh = win >> {off, 3'b000};
  wire [87:0]  ex  = wsh[87:0];
  reg  [255:0] gv;                   // eight int32 of an int8 / int16 field
  integer k;
  always @* begin
    for (k = 0; k < 8; k = k + 1)
      gv[32*k +: 32] = (ty == T8) ? {{24{ex[8*k + 7]}}, ex[8*k +: 8]} : {{16{w0[16*k + 15]}}, w0[16*k +: 16]};
  end

  // ------------------------------------------------------------------ scaling of the 22-bit fields
  wire [127:0] zv;
  genvar gi;
  generate
    for (gi = 0; gi < 4; gi = gi + 1) begin : g_z
      yy_lscale u_sc (.clk(clk), .set(set_r), .ld0(fire & (ty == TZ)), .ld1(m0_fire), .z(ex[22*gi +: 22]), .v(zv[32*gi +: 32]));
    end
  endgenerate

  reg [127:0] zl;
  reg [255:0] vw;
  always @(posedge clk) begin
    if (zl_ld) zl <= (ty == T32) ? w0 : zv;
    if (vw_ld) vw <= (ty == T32) ? {w0, zl} : (ty == TZ) ? {zv, zl} : gv;
  end

  // ------------------------------------------------------------------ residue encoders
  wire [5:0]   esl = ph ? e2 : e1;
  wire [255:0] ew;
  generate
    for (gi = 0; gi < 8; gi = gi + 1) begin : g_enc
      yy_lenc u_enc (.set(set_r), .two(ph), .x(vw[32*gi +: 32]), .y(ew[32*gi +: 32]));
    end
  endgenerate

  reg [255:0] ax_wd_r;
  reg [5:0]   ax_bank_r;
  reg [7:0]   ax_adr_r;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin ax_bank_r <= 6'd0; ax_adr_r <= 8'd0; end
    else if (enc_fire) begin
      ax_bank_r <= {esl[5:1], (^wi) ^ esl[0]};
      ax_adr_r  <= {esl[0], wi[7:1]};
    end
  end
  always @(posedge clk) if (enc_fire) ax_wd_r <= ew;

  assign ax_req  = ax_req_r;
  assign ax_we   = 1'b1;
  assign ax_bank = ax_bank_r;
  assign ax_adr  = ax_adr_r;
  assign ax_wd   = ax_wd_r;
  `undef LFLD
endmodule

// Scaling lane of the 22-bit fields: v = sign(z) * RNE(|z| * inv_sigma_sq / 2^22), |z| <= 2^21.
// ld0 loads |z|; ld1 loads the product (quotient, guard, sticky); v is the rounded signed result.
module yy_lscale (
    input  wire        clk,
    input  wire [1:0]  set,
    input  wire        ld0,
    input  wire        ld1,
    input  wire [21:0] z,
    output wire [31:0] v
);
  reg         m0_s, m1_s, m1_g, m1_t;
  reg  [21:0] m0_m;
  reg  [30:0] m1_q;
  wire [30:0] isq = (set == 2'd0) ? 31'h7168fbaa : (set == 2'd1) ? 31'h3a4b55f2 : 31'h204e59c7;
  wire [52:0] zp  = m0_m * isq;
  always @(posedge clk) begin
    if (ld0) begin
      m0_s <= z[21];
      m0_m <= z[21] ? (22'd0 - z) : z;
    end
    if (ld1) begin
      m1_s <= m0_s; m1_q <= zp[52:22]; m1_g <= zp[21]; m1_t <= |zp[20:0];
    end
  end
  wire m1_inc = m1_g & (m1_t | m1_q[0]);
  assign v = m1_s ? (~{1'b0, m1_q} + {31'd0, ~m1_inc}) : ({1'b0, m1_q} + {31'd0, m1_inc});
endmodule

// Residue encoder (ENC1 / ENC2) for an int32 x. With Q = 2^31 - c, c < 2^17, and
// u = x[30:0]:
//   x >= 0:        u + c >= 2^31 ? u + c - 2^31 : u            (x >= Q ? x - Q : x)
//   x <  0:        u >= c ? u - c : u + 2^31 - 2c              (Q - |x| or 2Q - |x|; no carry out of 18 bits)
//   x = -2^31:     Q - cf (cf = fold constant; differs from c for ENC2 of set 512)
module yy_lenc (
    input  wire [1:0]  set,
    input  wire        two,          // 0: ENC1, 1: ENC2
    input  wire [31:0] x,
    output wire [31:0] y
);
  wire [16:0] c  = ~two ? 17'd131071 : (set == 2'd2) ? 17'd94207 : 17'd10239;
  wire [16:0] cf = ~two ? 17'd131071 : (set == 2'd1) ? 17'd10239 : 17'd94207;
  wire [31:0] t  = x[31] ? ({1'b0, x[30:0]} - {15'd0, c}) : ({1'b0, x[30:0]} + {15'd0, c});
  wire [17:0] k2 = 18'd0 - {c, 1'b0};                 // (2^31 - 2c) mod 2^18; the upper bits are 2^31 - 2^18
  wire [17:0] w  = k2 + {1'b0, x[16:0]};
  wire [31:0] qm = 32'h80000000 - {15'd0, c} - {15'd0, cf};
  assign y = (x == 32'h80000000) ? qm :
             x[31] ? (t[31] ? {1'b0, 13'h1FFF, w} : t) :
                     (t[31] ? {1'b0, t[30:0]} : x);
endmodule
