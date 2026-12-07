// Shared constants and per-set parameter functions for polarlac_top.
package polarlac_pkg;
  localparam logic [1:0] OP_KG  = 2'd0;
  localparam logic [1:0] OP_ENC = 2'd1;
  localparam logic [1:0] OP_DEC = 2'd2;

  // XOF job types
  localparam logic [2:0] XJ_EXPAND = 3'd0;
  localparam logic [2:0] XJ_PKSEED = 3'd1;
  localparam logic [2:0] XJ_G      = 3'd2;
  localparam logic [2:0] XJ_H      = 3'd3;
  localparam logic [2:0] XJ_GENA   = 3'd4;
  localparam logic [2:0] XJ_CAND   = 3'd5;

  // PAU ops
  localparam logic [1:0] PO_NTT_CAND = 2'd0;
  localparam logic [1:0] PO_NTT_CT   = 2'd1;
  localparam logic [1:0] PO_INTT     = 2'd2;
  localparam logic [1:0] PO_BMUL     = 2'd3;

  // CODEC ops
  localparam logic [2:0] CO_PKC  = 3'd0;
  localparam logic [2:0] CO_PKD  = 3'd1;
  localparam logic [2:0] CO_UOUT = 3'd2;
  localparam logic [2:0] CO_VOUT = 3'd3;
  localparam logic [2:0] CO_HATM = 3'd4;
  localparam logic [2:0] CO_ENCM = 3'd5;
  localparam logic [2:0] CO_UIN  = 3'd6;

  // number of 128-bit POLY words per polynomial (N/8): 32/32/64/128/128
  function automatic logic [7:0] f_nw(input logic [2:0] s);
    case (s)
      3'd0, 3'd1: f_nw = 8'd32;
      3'd2:       f_nw = 8'd64;
      default:    f_nw = 8'd128;
    endcase
  endfunction
  // message / z / ss length in 64-bit beats: 2/2/4/8/8
  function automatic logic [3:0] f_mbeats(input logic [2:0] s);
    case (s)
      3'd0, 3'd1: f_mbeats = 4'd2;
      3'd2:       f_mbeats = 4'd4;
      default:    f_mbeats = 4'd8;
    endcase
  endfunction
endpackage
