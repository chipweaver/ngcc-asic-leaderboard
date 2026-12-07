// Proven beta addition chains.
// beta_k=a^(2^k-1); case ROM constants survive synthesis.
function automatic [5:0] inverse_steps(input [1:0] lev);
  begin case(lev)
    2'd0: inverse_steps=6'd16;
    2'd1: inverse_steps=6'd19;
    2'd2: inverse_steps=6'd15;
    default: inverse_steps=0;
  endcase end
endfunction
function automatic [18:0] inverse_descriptor(input [1:0] lev,input [5:0] step);
  begin case({lev,step})
    8'd0: inverse_descriptor={1'b0,18'd6162}; // beta_1 + beta_1 -> beta_2
    8'd1: inverse_descriptor={1'b1,18'd6162}; // beta_2 + beta_1 -> beta_3
    8'd2: inverse_descriptor={1'b0,18'd7702}; // beta_3 + beta_3 -> beta_6
    8'd3: inverse_descriptor={1'b0,18'd10205}; // beta_6 + beta_6 -> beta_12
    8'd4: inverse_descriptor={1'b0,18'd352}; // beta_12 + beta_12 -> beta_24
    8'd5: inverse_descriptor={1'b0,18'd674}; // beta_24 + beta_24 -> beta_48
    8'd6: inverse_descriptor={1'b0,18'd10648}; // beta_48 + beta_48 -> beta_96
    8'd7: inverse_descriptor={1'b0,18'd8304}; // beta_96 + beta_96 -> beta_192
    8'd8: inverse_descriptor={1'b0,18'd9231}; // beta_192 + beta_192 -> beta_384
    8'd9: inverse_descriptor={1'b1,18'd6162}; // beta_384 + beta_1 -> beta_385
    8'd10: inverse_descriptor={1'b0,18'd11231}; // beta_385 + beta_385 -> beta_770
    8'd11: inverse_descriptor={1'b0,18'd9456}; // beta_770 + beta_770 -> beta_1540
    8'd12: inverse_descriptor={1'b0,18'd248}; // beta_1540 + beta_1540 -> beta_3080
    8'd13: inverse_descriptor={1'b0,18'd12212}; // beta_3080 + beta_3080 -> beta_6160
    8'd14: inverse_descriptor={1'b0,18'd12321}; // beta_6160 + beta_6160 -> beta_12320
    8'd15: inverse_descriptor={1'b1,18'd6162}; // beta_12320 + beta_1 -> beta_12321
    8'd64: inverse_descriptor={1'b0,18'd20487}; // beta_1 + beta_1 -> beta_2
    8'd65: inverse_descriptor={1'b0,18'd30730}; // beta_2 + beta_2 -> beta_4
    8'd66: inverse_descriptor={1'b1,18'd20487}; // beta_4 + beta_1 -> beta_5
    8'd67: inverse_descriptor={1'b0,18'd34571}; // beta_5 + beta_5 -> beta_10
    8'd68: inverse_descriptor={1'b0,18'd12604}; // beta_10 + beta_10 -> beta_20
    8'd69: inverse_descriptor={1'b0,18'd8495}; // beta_20 + beta_20 -> beta_40
    8'd70: inverse_descriptor={1'b0,18'd11572}; // beta_40 + beta_40 -> beta_80
    8'd71: inverse_descriptor={1'b0,18'd11420}; // beta_80 + beta_80 -> beta_160
    8'd72: inverse_descriptor={1'b0,18'd40314}; // beta_160 + beta_160 -> beta_320
    8'd73: inverse_descriptor={1'b0,18'd24551}; // beta_320 + beta_320 -> beta_640
    8'd74: inverse_descriptor={1'b0,18'd38771}; // beta_640 + beta_640 -> beta_1280
    8'd75: inverse_descriptor={1'b0,18'd13990}; // beta_1280 + beta_1280 -> beta_2560
    8'd76: inverse_descriptor={1'b0,18'd33052}; // beta_2560 + beta_2560 -> beta_5120
    8'd77: inverse_descriptor={1'b1,18'd20487}; // beta_5120 + beta_1 -> beta_5121
    8'd78: inverse_descriptor={1'b0,18'd6289}; // beta_5121 + beta_5121 -> beta_10242
    8'd79: inverse_descriptor={1'b0,18'd12576}; // beta_10242 + beta_10242 -> beta_20484
    8'd80: inverse_descriptor={1'b1,18'd20487}; // beta_20484 + beta_1 -> beta_20485
    8'd81: inverse_descriptor={1'b0,18'd40971}; // beta_20485 + beta_20485 -> beta_40970
    8'd82: inverse_descriptor={1'b1,18'd20487}; // beta_40970 + beta_1 -> beta_40971
    8'd128: inverse_descriptor={1'b0,18'd75001}; // beta_1 + beta_1 -> beta_2
    8'd129: inverse_descriptor={1'b0,18'd112501}; // beta_2 + beta_1 -> beta_3
    8'd130: inverse_descriptor={1'b0,18'd131251}; // beta_3 + beta_2 -> beta_5
    8'd131: inverse_descriptor={1'b0,18'd70313}; // beta_5 + beta_5 -> beta_10
    8'd132: inverse_descriptor={1'b0,18'd35010}; // beta_10 + beta_10 -> beta_20
    8'd133: inverse_descriptor={1'b0,18'd41929}; // beta_20 + beta_3 -> beta_23
    8'd134: inverse_descriptor={1'b0,18'd136492}; // beta_23 + beta_23 -> beta_46
    8'd135: inverse_descriptor={1'b0,18'd91865}; // beta_46 + beta_23 -> beta_69
    8'd136: inverse_descriptor={1'b0,18'd103989}; // beta_69 + beta_46 -> beta_115
    8'd137: inverse_descriptor={1'b0,18'd135800}; // beta_115 + beta_115 -> beta_230
    8'd138: inverse_descriptor={1'b0,18'd67057}; // beta_230 + beta_230 -> beta_460
    8'd139: inverse_descriptor={1'b0,18'd61272}; // beta_460 + beta_460 -> beta_920
    8'd140: inverse_descriptor={1'b0,18'd32956}; // beta_920 + beta_920 -> beta_1840
    8'd141: inverse_descriptor={1'b0,18'd90696}; // beta_1840 + beta_1840 -> beta_3680
    8'd142: inverse_descriptor={1'b0,18'd9578}; // beta_3680 + beta_69 -> beta_3749
    default: inverse_descriptor=0;
  endcase end
endfunction
function automatic [3:0] inverse_permutation_bank(input [1:0] lev,input [5:0] step);
  begin case({lev,step})
    8'd128: inverse_permutation_bank=4'd1;
    8'd129: inverse_permutation_bank=4'd1;
    8'd130: inverse_permutation_bank=4'd8;
    8'd131: inverse_permutation_bank=4'd4;
    8'd132: inverse_permutation_bank=4'd4;
    8'd133: inverse_permutation_bank=4'd7;
    8'd134: inverse_permutation_bank=4'd4;
    8'd135: inverse_permutation_bank=4'd3;
    8'd136: inverse_permutation_bank=4'd8;
    8'd137: inverse_permutation_bank=4'd4;
    8'd138: inverse_permutation_bank=4'd4;
    8'd139: inverse_permutation_bank=4'd4;
    8'd140: inverse_permutation_bank=4'd4;
    8'd141: inverse_permutation_bank=4'd4;
    8'd142: inverse_permutation_bank=4'd7;
    default: inverse_permutation_bank=4;
  endcase end
endfunction
function automatic [3:0] inverse_save_bank(input [1:0] lev,input [5:0] step);
  begin case({lev,step})
    8'd128: inverse_save_bank=4'd8;
    8'd129: inverse_save_bank=4'd7;
    8'd133: inverse_save_bank=4'd3;
    8'd134: inverse_save_bank=4'd8;
    8'd135: inverse_save_bank=4'd7;
    default: inverse_save_bank=0;
  endcase end
endfunction
