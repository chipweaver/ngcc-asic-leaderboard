// vdec: Verify signature decode glue. rans_dec symbols (flat order t) are merged with the low
// bits of the signature (objmem1 from byte CSB+2+R: 2 bits per z_0 coefficient, BS bits per z_s
// coefficient) into z1 = (head << b) | low, assembled into ystore rows (z1_j in slot j, hint_i in
// slot 4+i). Also accumulates ||z1||^2.
module vdec
  import shuttle_pkg::*;
  import top_pkg::*;
(
  input  logic         clk,
  input  logic         rst_n,
  input  logic [1:0]   lvl,
  input  logic         go,
  output logic [39:0]  z1_norm,
  // rans_dec symbols
  input  logic         s_valid,
  output logic         s_ready,
  input  logic [7:0]   s_sym,
  input  logic [12:0]  s_idx,
  // objmem1 read client
  output logic         om_req,
  output logic [9:0]   om_addr,
  input  logic         om_gnt,
  input  logic         om_rvalid,
  input  logic [63:0]  om_rdata,
  // ystore write client
  output logic         ys_req,
  output logic [8:0]   ys_addr,
  output logic [255:0] ys_wdata,
  input  logic         ys_gnt,
  output logic         row_ev,        // a row of slot row_slot was written
  output logic [3:0]   row_slot
);
  logic [12:0] n4;
  logic [3:0]  logn;
  assign n4   = 13'(4 * f_n(lvl));
  assign logn = 4'(f_logn(lvl));

  // ---------------- low-bit reader ----------------
  logic [63:0] lw [2];
  logic [1:0]  nv;           // words valid
  logic        infl;
  logic [6:0]  bp;
  logic [9:0]  wa;
  logic        lact;
  logic [2:0]  dl;           // current field width
  logic        is_hint;
  assign is_hint = (s_idx >= n4);
  always_comb begin
    if (s_idx < 13'(f_n(lvl))) dl = 3'd2;
    else                        dl = 3'(f_rans_bs(lvl));
  end
  logic        lav;          // a low field is available
  assign lav = (nv == 2'd2) || ((nv == 2'd1) && ({1'b0, bp} + 8'(dl) <= 8'd64));
  logic [127:0] lwin;
  logic [6:0]   low;
  assign lwin = {lw[1], lw[0]} >> bp;
  always_comb low = lwin[6:0] & ((7'd1 << dl) - 7'd1);

  assign om_req  = lact && !infl && (nv != 2'd2);
  assign om_addr = wa;

  // ---------------- row assembly ----------------
  logic [255:0] rb;
  logic [255:0] wbq;          // row write buffer (double buffer)
  logic         wpend;
  logic [8:0]   waddr;
  logic [3:0]   wslot;

  logic take;
  assign s_ready = !(wpend && (s_idx[3:0] == 4'd15)) && (is_hint || lav);
  assign take    = s_valid && s_ready;

  logic signed [15:0] zval;
  always_comb begin
    logic signed [15:0] hd;
    hd   = 16'($signed(s_sym));
    zval = (s_idx < 13'(f_n(lvl))) ? ((hd <<< 2) | 16'(low)) : ((hd <<< f_rans_bs(lvl)) | 16'(low));
  end
  // |zval| <= 2^14 (8-bit signed head << <= 7 | low): 15-bit square
  logic signed [14:0] z15;
  assign z15 = zval[14:0];
  logic [15:0] cval;
  assign cval = is_hint ? {8'd0, s_sym} : zval;

  // slot / row of s_idx
  logic [3:0] tslot;
  logic [9:0] tco;
  always_comb begin
    logic [12:0] t;
    t = is_hint ? s_idx - n4 : s_idx;
    tslot = 4'(t >> logn) + (is_hint ? 4'd4 : 4'd0);
    tco   = 10'(t & ((13'd1 << logn) - 13'd1));
  end
  function automatic logic [8:0] sbase(input logic [3:0] s, input logic [1:0] l);
    case (l)
      2'd0:    return {1'b0, s, 4'd0};
      2'd1:    return {s, 5'd0};
      default: return {s[2:0], 6'd0};
    endcase
  endfunction

  assign ys_req   = wpend;
  assign ys_addr  = waddr;
  assign ys_wdata = wbq;
  assign row_ev   = wpend && ys_gnt;
  assign row_slot = wslot;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      nv <= '0; infl <= 1'b0; bp <= '0; wa <= '0; lact <= 1'b0; wpend <= 1'b0; z1_norm <= '0;
    end else begin
      if (go) begin
        lact <= 1'b1; nv <= '0; infl <= 1'b0; wpend <= 1'b0; z1_norm <= '0;
        wa <= 10'(f_off_low(lvl) / 8);
        bp <= 7'((f_off_low(lvl) % 8) * 8);
      end else begin
        // low reader
        logic [1:0] nv2;
        logic [6:0] bp2;
        nv2 = nv; bp2 = bp;
        if (take && !is_hint) begin
          bp2 = bp + 7'(dl);
          if (bp2 >= 7'd64) begin
            lw[0] <= lw[1];
            nv2 = nv2 - 2'd1;
            bp2 = bp2 - 7'd64;
          end
        end
        if (om_req && om_gnt) begin infl <= 1'b1; wa <= wa + 10'd1; end
        if (infl && om_rvalid) begin
          infl <= 1'b0;
          // the new word lands after the remaining valid words
          if (nv2 == 2'd0) lw[0] <= om_rdata; else lw[1] <= om_rdata;
          nv2 = nv2 + 2'd1;
        end
        nv <= nv2; bp <= bp2;
        if (take && (s_idx == n4 - 13'd1)) lact <= 1'b0;
        // rows
        if (take) begin
          rb[16*tco[3:0] +: 16] <= cval;
          if (!is_hint) z1_norm <= z1_norm + 40'(z15 * z15);
          if (tco[3:0] == 4'd15) begin
            wbq   <= {cval, rb[239:0]};
            wpend <= 1'b1;
            waddr <= sbase(tslot, lvl) + 9'(tco >> 4);
            wslot <= tslot;
          end
        end
        if (wpend && ys_gnt) wpend <= 1'b0;
      end
    end
  end
endmodule
