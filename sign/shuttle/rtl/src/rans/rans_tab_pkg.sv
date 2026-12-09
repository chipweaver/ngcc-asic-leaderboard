// rans_tab_pkg: rANS model tables of SHUTTLE-128/256/512 (reference rans.h).
// GENERATED from the reference rans.h -- do not hand-edit.
// tbl encoding: 0 = Q0, 1 = QS, 2 = HINT.  lvl encoding as shuttle_pkg.
package rans_tab_pkg;

  localparam logic [1:0] TB_Q0 = 2'd0;
  localparam logic [1:0] TB_QS = 2'd1;
  localparam logic [1:0] TB_HINT = 2'd2;

  // symbol value of slot 0 (two's complement, 8 bit) and alphabet size
  function automatic logic [7:0] rt_lo(input logic [1:0] lvl, input logic [1:0] tbl);
    logic [7:0] r;
    r = 8'd0;
    case ({lvl, tbl})
      4'd0: r = 8'he6;  // 128 Q0 LO=-26
      4'd1: r = 8'hf1;  // 128 QS LO=-15
      4'd2: r = 8'h00;  // 128 HINT LO=0
      4'd4: r = 8'hef;  // 256 Q0 LO=-17
      4'd5: r = 8'hf1;  // 256 QS LO=-15
      4'd6: r = 8'h00;  // 256 HINT LO=0
      4'd8: r = 8'hf0;  // 512 Q0 LO=-16
      4'd9: r = 8'he8;  // 512 QS LO=-24
      4'd10: r = 8'h00;  // 512 HINT LO=0
      default: r = 8'd0;
    endcase
    return r;
  endfunction

  function automatic logic [7:0] rt_n(input logic [1:0] lvl, input logic [1:0] tbl);
    logic [7:0] r;
    r = 8'd0;
    case ({lvl, tbl})
      4'd0: r = 8'd52;
      4'd1: r = 8'd30;
      4'd2: r = 8'd30;
      4'd4: r = 8'd35;
      4'd5: r = 8'd30;
      4'd6: r = 8'd120;
      4'd8: r = 8'd33;
      4'd9: r = 8'd48;
      4'd10: r = 8'd58;
      default: r = 8'd0;
    endcase
    return r;
  endfunction

  // encoder: slot -> {freq[9:0], cdf[9:0]} (slot already range-checked against rt_n)
  function automatic logic [19:0] rt_enc(input logic [1:0] lvl, input logic [1:0] tbl,
                                         input logic [6:0] slot);
    logic [9:0] f, c;
    f = 10'd1;
    c = 10'd0;
    case ({lvl, tbl})
      4'd0: begin  // 128 Q0
        case (slot)
          7'd19: begin f = 10'd3; c = 10'd19; end
          7'd20: begin f = 10'd9; c = 10'd22; end
          7'd21: begin f = 10'd24; c = 10'd31; end
          7'd22: begin f = 10'd52; c = 10'd55; end
          7'd23: begin f = 10'd93; c = 10'd107; end
          7'd24: begin f = 10'd138; c = 10'd200; end
          7'd25: begin f = 10'd170; c = 10'd338; end
          7'd26: begin f = 10'd139; c = 10'd508; end
          7'd27: begin f = 10'd148; c = 10'd647; end
          7'd28: begin f = 10'd104; c = 10'd795; end
          7'd29: begin f = 10'd61; c = 10'd899; end
          7'd30: begin f = 10'd29; c = 10'd960; end
          7'd31: begin f = 10'd12; c = 10'd989; end
          7'd32: begin f = 10'd4; c = 10'd1001; end
          default: begin
            if (slot <= 7'd18) c = 10'(slot) + 10'd0;  // run 0..18
            else c = 10'(slot) + 10'd972;  // run 33..51
          end
        endcase
      end
      4'd1: begin  // 128 QS
        case (slot)
          7'd11: begin f = 10'd9; c = 10'd11; end
          7'd12: begin f = 10'd51; c = 10'd20; end
          7'd13: begin f = 10'd161; c = 10'd71; end
          7'd14: begin f = 10'd287; c = 10'd232; end
          7'd15: begin f = 10'd269; c = 10'd519; end
          7'd16: begin f = 10'd164; c = 10'd788; end
          7'd17: begin f = 10'd52; c = 10'd952; end
          7'd18: begin f = 10'd9; c = 10'd1004; end
          default: begin
            if (slot <= 7'd10) c = 10'(slot) + 10'd0;  // run 0..10
            else c = 10'(slot) + 10'd994;  // run 19..29
          end
        endcase
      end
      4'd2: begin  // 128 HINT
        case (slot)
          7'd0: begin f = 10'd735; c = 10'd0; end
          7'd1: begin f = 10'd131; c = 10'd735; end
          7'd29: begin f = 10'd131; c = 10'd893; end
          default: begin
            c = 10'(slot) + 10'd864;  // run 2..28
          end
        endcase
      end
      4'd4: begin  // 256 Q0
        case (slot)
          7'd12: begin f = 10'd3; c = 10'd12; end
          7'd13: begin f = 10'd17; c = 10'd15; end
          7'd14: begin f = 10'd63; c = 10'd32; end
          7'd15: begin f = 10'd152; c = 10'd95; end
          7'd16: begin f = 10'd242; c = 10'd247; end
          7'd17: begin f = 10'd232; c = 10'd489; end
          7'd18: begin f = 10'd178; c = 10'd721; end
          7'd19: begin f = 10'd82; c = 10'd899; end
          7'd20: begin f = 10'd25; c = 10'd981; end
          7'd21: begin f = 10'd5; c = 10'd1006; end
          default: begin
            if (slot <= 7'd11) c = 10'(slot) + 10'd0;  // run 0..11
            else c = 10'(slot) + 10'd989;  // run 22..34
          end
        endcase
      end
      4'd5: begin  // 256 QS
        case (slot)
          7'd11: begin f = 10'd9; c = 10'd11; end
          7'd12: begin f = 10'd51; c = 10'd20; end
          7'd13: begin f = 10'd162; c = 10'd71; end
          7'd14: begin f = 10'd287; c = 10'd233; end
          7'd15: begin f = 10'd269; c = 10'd520; end
          7'd16: begin f = 10'd163; c = 10'd789; end
          7'd17: begin f = 10'd52; c = 10'd952; end
          7'd18: begin f = 10'd9; c = 10'd1004; end
          default: begin
            if (slot <= 7'd10) c = 10'(slot) + 10'd0;  // run 0..10
            else c = 10'(slot) + 10'd994;  // run 19..29
          end
        endcase
      end
      4'd6: begin  // 256 HINT
        case (slot)
          7'd0: begin f = 10'd645; c = 10'd0; end
          7'd1: begin f = 10'd131; c = 10'd645; end
          7'd119: begin f = 10'd131; c = 10'd893; end
          default: begin
            c = 10'(slot) + 10'd774;  // run 2..118
          end
        endcase
      end
      4'd8: begin  // 512 Q0
        case (slot)
          7'd11: begin f = 10'd2; c = 10'd11; end
          7'd12: begin f = 10'd13; c = 10'd13; end
          7'd13: begin f = 10'd56; c = 10'd26; end
          7'd14: begin f = 10'd151; c = 10'd82; end
          7'd15: begin f = 10'd255; c = 10'd233; end
          7'd16: begin f = 10'd247; c = 10'd488; end
          7'd17: begin f = 10'd180; c = 10'd735; end
          7'd18: begin f = 10'd75; c = 10'd915; end
          7'd19: begin f = 10'd19; c = 10'd990; end
          7'd20: begin f = 10'd3; c = 10'd1009; end
          default: begin
            if (slot <= 7'd10) c = 10'(slot) + 10'd0;  // run 0..10
            else c = 10'(slot) + 10'd991;  // run 21..32
          end
        endcase
      end
      4'd9: begin  // 512 QS
        case (slot)
          7'd17: begin f = 10'd2; c = 10'd17; end
          7'd18: begin f = 10'd8; c = 10'd19; end
          7'd19: begin f = 10'd22; c = 10'd27; end
          7'd20: begin f = 10'd51; c = 10'd49; end
          7'd21: begin f = 10'd97; c = 10'd100; end
          7'd22: begin f = 10'd148; c = 10'd197; end
          7'd23: begin f = 10'd183; c = 10'd345; end
          7'd24: begin f = 10'd150; c = 10'd528; end
          7'd25: begin f = 10'd149; c = 10'd678; end
          7'd26: begin f = 10'd97; c = 10'd827; end
          7'd27: begin f = 10'd51; c = 10'd924; end
          7'd28: begin f = 10'd22; c = 10'd975; end
          7'd29: begin f = 10'd8; c = 10'd997; end
          7'd30: begin f = 10'd2; c = 10'd1005; end
          default: begin
            if (slot <= 7'd16) c = 10'(slot) + 10'd0;  // run 0..16
            else c = 10'(slot) + 10'd976;  // run 31..47
          end
        endcase
      end
      4'd10: begin  // 512 HINT
        case (slot)
          7'd0: begin f = 10'd749; c = 10'd0; end
          7'd1: begin f = 10'd110; c = 10'd749; end
          7'd57: begin f = 10'd110; c = 10'd914; end
          default: begin
            c = 10'(slot) + 10'd857;  // run 2..56
          end
        endcase
      end
      default: begin f = 10'd1; c = 10'd0; end
    endcase
    return {f, c};
  endfunction

  // encoder: freq (> 1) -> {rsh[3:0], rcp[31:0]}; floor(x/f) = (x*rcp >> 32) >> rsh, exact for x < 2^31
  function automatic logic [35:0] rt_rcp(input logic [9:0] f);
    logic [35:0] r;
    case (f)
      10'd2: r = {4'd0, 32'h80000000};
      10'd3: r = {4'd1, 32'haaaaaaab};
      10'd4: r = {4'd1, 32'h80000000};
      10'd5: r = {4'd2, 32'hcccccccd};
      10'd8: r = {4'd2, 32'h80000000};
      10'd9: r = {4'd3, 32'he38e38e4};
      10'd12: r = {4'd3, 32'haaaaaaab};
      10'd13: r = {4'd3, 32'h9d89d89e};
      10'd17: r = {4'd4, 32'hf0f0f0f1};
      10'd19: r = {4'd4, 32'hd79435e6};
      10'd22: r = {4'd4, 32'hba2e8ba3};
      10'd24: r = {4'd4, 32'haaaaaaab};
      10'd25: r = {4'd4, 32'ha3d70a3e};
      10'd29: r = {4'd4, 32'h8d3dcb09};
      10'd51: r = {4'd5, 32'ha0a0a0a1};
      10'd52: r = {4'd5, 32'h9d89d89e};
      10'd56: r = {4'd5, 32'h92492493};
      10'd61: r = {4'd5, 32'h864b8a7e};
      10'd63: r = {4'd5, 32'h82082083};
      10'd75: r = {4'd6, 32'hda740da8};
      10'd82: r = {4'd6, 32'hc7ce0c7d};
      10'd93: r = {4'd6, 32'hb02c0b03};
      10'd97: r = {4'd6, 32'ha8e83f58};
      10'd104: r = {4'd6, 32'h9d89d89e};
      10'd110: r = {4'd6, 32'h94f20950};
      10'd131: r = {4'd7, 32'hfa232cf3};
      10'd138: r = {4'd7, 32'hed7303b6};
      10'd139: r = {4'd7, 32'hebbdb2a6};
      10'd148: r = {4'd7, 32'hdd67c8a7};
      10'd149: r = {4'd7, 32'hdbeb61ef};
      10'd150: r = {4'd7, 32'hda740da8};
      10'd151: r = {4'd7, 32'hd901b204};
      10'd152: r = {4'd7, 32'hd79435e6};
      10'd161: r = {4'd7, 32'hcb8727c1};
      10'd162: r = {4'd7, 32'hca4587e7};
      10'd163: r = {4'd7, 32'hc907da4f};
      10'd164: r = {4'd7, 32'hc7ce0c7d};
      10'd170: r = {4'd7, 32'hc0c0c0c1};
      10'd178: r = {4'd7, 32'hb81702e1};
      10'd180: r = {4'd7, 32'hb60b60b7};
      10'd183: r = {4'd7, 32'hb30f6353};
      10'd232: r = {4'd7, 32'h8d3dcb09};
      10'd242: r = {4'd7, 32'h8767ab60};
      10'd247: r = {4'd7, 32'h84a9f9c9};
      10'd255: r = {4'd7, 32'h80808081};
      10'd269: r = {4'd8, 32'hf3a0d52d};
      10'd287: r = {4'd8, 32'he45932d8};
      10'd645: r = {4'd9, 32'hcb36600d};
      10'd735: r = {4'd9, 32'hb25449d7};
      10'd749: r = {4'd9, 32'haefef982};
      default: r = 36'd0;
    endcase
    return r;
  endfunction

  // decoder: val = x mod 1024 -> {slot[6:0], freq[9:0], cdf[9:0]} with cdf <= val < cdf + freq
  function automatic logic [26:0] rt_dec(input logic [1:0] lvl, input logic [1:0] tbl,
                                         input logic [9:0] val);
    logic [6:0] s;
    logic [9:0] f, c;
    s = 7'd0;
    f = 10'd0;
    c = 10'd0;
    case ({lvl, tbl})
      4'd0: begin  // 128 Q0
        if (val >= 10'd19 && val < 10'd22) begin s = s | 7'd19; f = f | 10'd3; c = c | 10'd19; end
        if (val >= 10'd22 && val < 10'd31) begin s = s | 7'd20; f = f | 10'd9; c = c | 10'd22; end
        if (val >= 10'd31 && val < 10'd55) begin s = s | 7'd21; f = f | 10'd24; c = c | 10'd31; end
        if (val >= 10'd55 && val < 10'd107) begin s = s | 7'd22; f = f | 10'd52; c = c | 10'd55; end
        if (val >= 10'd107 && val < 10'd200) begin s = s | 7'd23; f = f | 10'd93; c = c | 10'd107; end
        if (val >= 10'd200 && val < 10'd338) begin s = s | 7'd24; f = f | 10'd138; c = c | 10'd200; end
        if (val >= 10'd338 && val < 10'd508) begin s = s | 7'd25; f = f | 10'd170; c = c | 10'd338; end
        if (val >= 10'd508 && val < 10'd647) begin s = s | 7'd26; f = f | 10'd139; c = c | 10'd508; end
        if (val >= 10'd647 && val < 10'd795) begin s = s | 7'd27; f = f | 10'd148; c = c | 10'd647; end
        if (val >= 10'd795 && val < 10'd899) begin s = s | 7'd28; f = f | 10'd104; c = c | 10'd795; end
        if (val >= 10'd899 && val < 10'd960) begin s = s | 7'd29; f = f | 10'd61; c = c | 10'd899; end
        if (val >= 10'd960 && val < 10'd989) begin s = s | 7'd30; f = f | 10'd29; c = c | 10'd960; end
        if (val >= 10'd989 && val < 10'd1001) begin s = s | 7'd31; f = f | 10'd12; c = c | 10'd989; end
        if (val >= 10'd1001 && val < 10'd1005) begin s = s | 7'd32; f = f | 10'd4; c = c | 10'd1001; end
        if (val < 10'd19) begin s = s | 7'(val - 10'd0); f = f | 10'd1; c = c | val; end
        if (val >= 10'd1005) begin s = s | 7'(val - 10'd972); f = f | 10'd1; c = c | val; end
      end
      4'd1: begin  // 128 QS
        if (val >= 10'd11 && val < 10'd20) begin s = s | 7'd11; f = f | 10'd9; c = c | 10'd11; end
        if (val >= 10'd20 && val < 10'd71) begin s = s | 7'd12; f = f | 10'd51; c = c | 10'd20; end
        if (val >= 10'd71 && val < 10'd232) begin s = s | 7'd13; f = f | 10'd161; c = c | 10'd71; end
        if (val >= 10'd232 && val < 10'd519) begin s = s | 7'd14; f = f | 10'd287; c = c | 10'd232; end
        if (val >= 10'd519 && val < 10'd788) begin s = s | 7'd15; f = f | 10'd269; c = c | 10'd519; end
        if (val >= 10'd788 && val < 10'd952) begin s = s | 7'd16; f = f | 10'd164; c = c | 10'd788; end
        if (val >= 10'd952 && val < 10'd1004) begin s = s | 7'd17; f = f | 10'd52; c = c | 10'd952; end
        if (val >= 10'd1004 && val < 10'd1013) begin s = s | 7'd18; f = f | 10'd9; c = c | 10'd1004; end
        if (val < 10'd11) begin s = s | 7'(val - 10'd0); f = f | 10'd1; c = c | val; end
        if (val >= 10'd1013) begin s = s | 7'(val - 10'd994); f = f | 10'd1; c = c | val; end
      end
      4'd2: begin  // 128 HINT
        if (val < 10'd735) begin s = s | 7'd0; f = f | 10'd735; c = c | 10'd0; end
        if (val >= 10'd735 && val < 10'd866) begin s = s | 7'd1; f = f | 10'd131; c = c | 10'd735; end
        if (val >= 10'd893) begin s = s | 7'd29; f = f | 10'd131; c = c | 10'd893; end
        if (val >= 10'd866 && val < 10'd893) begin s = s | 7'(val - 10'd864); f = f | 10'd1; c = c | val; end
      end
      4'd4: begin  // 256 Q0
        if (val >= 10'd12 && val < 10'd15) begin s = s | 7'd12; f = f | 10'd3; c = c | 10'd12; end
        if (val >= 10'd15 && val < 10'd32) begin s = s | 7'd13; f = f | 10'd17; c = c | 10'd15; end
        if (val >= 10'd32 && val < 10'd95) begin s = s | 7'd14; f = f | 10'd63; c = c | 10'd32; end
        if (val >= 10'd95 && val < 10'd247) begin s = s | 7'd15; f = f | 10'd152; c = c | 10'd95; end
        if (val >= 10'd247 && val < 10'd489) begin s = s | 7'd16; f = f | 10'd242; c = c | 10'd247; end
        if (val >= 10'd489 && val < 10'd721) begin s = s | 7'd17; f = f | 10'd232; c = c | 10'd489; end
        if (val >= 10'd721 && val < 10'd899) begin s = s | 7'd18; f = f | 10'd178; c = c | 10'd721; end
        if (val >= 10'd899 && val < 10'd981) begin s = s | 7'd19; f = f | 10'd82; c = c | 10'd899; end
        if (val >= 10'd981 && val < 10'd1006) begin s = s | 7'd20; f = f | 10'd25; c = c | 10'd981; end
        if (val >= 10'd1006 && val < 10'd1011) begin s = s | 7'd21; f = f | 10'd5; c = c | 10'd1006; end
        if (val < 10'd12) begin s = s | 7'(val - 10'd0); f = f | 10'd1; c = c | val; end
        if (val >= 10'd1011) begin s = s | 7'(val - 10'd989); f = f | 10'd1; c = c | val; end
      end
      4'd5: begin  // 256 QS
        if (val >= 10'd11 && val < 10'd20) begin s = s | 7'd11; f = f | 10'd9; c = c | 10'd11; end
        if (val >= 10'd20 && val < 10'd71) begin s = s | 7'd12; f = f | 10'd51; c = c | 10'd20; end
        if (val >= 10'd71 && val < 10'd233) begin s = s | 7'd13; f = f | 10'd162; c = c | 10'd71; end
        if (val >= 10'd233 && val < 10'd520) begin s = s | 7'd14; f = f | 10'd287; c = c | 10'd233; end
        if (val >= 10'd520 && val < 10'd789) begin s = s | 7'd15; f = f | 10'd269; c = c | 10'd520; end
        if (val >= 10'd789 && val < 10'd952) begin s = s | 7'd16; f = f | 10'd163; c = c | 10'd789; end
        if (val >= 10'd952 && val < 10'd1004) begin s = s | 7'd17; f = f | 10'd52; c = c | 10'd952; end
        if (val >= 10'd1004 && val < 10'd1013) begin s = s | 7'd18; f = f | 10'd9; c = c | 10'd1004; end
        if (val < 10'd11) begin s = s | 7'(val - 10'd0); f = f | 10'd1; c = c | val; end
        if (val >= 10'd1013) begin s = s | 7'(val - 10'd994); f = f | 10'd1; c = c | val; end
      end
      4'd6: begin  // 256 HINT
        if (val < 10'd645) begin s = s | 7'd0; f = f | 10'd645; c = c | 10'd0; end
        if (val >= 10'd645 && val < 10'd776) begin s = s | 7'd1; f = f | 10'd131; c = c | 10'd645; end
        if (val >= 10'd893) begin s = s | 7'd119; f = f | 10'd131; c = c | 10'd893; end
        if (val >= 10'd776 && val < 10'd893) begin s = s | 7'(val - 10'd774); f = f | 10'd1; c = c | val; end
      end
      4'd8: begin  // 512 Q0
        if (val >= 10'd11 && val < 10'd13) begin s = s | 7'd11; f = f | 10'd2; c = c | 10'd11; end
        if (val >= 10'd13 && val < 10'd26) begin s = s | 7'd12; f = f | 10'd13; c = c | 10'd13; end
        if (val >= 10'd26 && val < 10'd82) begin s = s | 7'd13; f = f | 10'd56; c = c | 10'd26; end
        if (val >= 10'd82 && val < 10'd233) begin s = s | 7'd14; f = f | 10'd151; c = c | 10'd82; end
        if (val >= 10'd233 && val < 10'd488) begin s = s | 7'd15; f = f | 10'd255; c = c | 10'd233; end
        if (val >= 10'd488 && val < 10'd735) begin s = s | 7'd16; f = f | 10'd247; c = c | 10'd488; end
        if (val >= 10'd735 && val < 10'd915) begin s = s | 7'd17; f = f | 10'd180; c = c | 10'd735; end
        if (val >= 10'd915 && val < 10'd990) begin s = s | 7'd18; f = f | 10'd75; c = c | 10'd915; end
        if (val >= 10'd990 && val < 10'd1009) begin s = s | 7'd19; f = f | 10'd19; c = c | 10'd990; end
        if (val >= 10'd1009 && val < 10'd1012) begin s = s | 7'd20; f = f | 10'd3; c = c | 10'd1009; end
        if (val < 10'd11) begin s = s | 7'(val - 10'd0); f = f | 10'd1; c = c | val; end
        if (val >= 10'd1012) begin s = s | 7'(val - 10'd991); f = f | 10'd1; c = c | val; end
      end
      4'd9: begin  // 512 QS
        if (val >= 10'd17 && val < 10'd19) begin s = s | 7'd17; f = f | 10'd2; c = c | 10'd17; end
        if (val >= 10'd19 && val < 10'd27) begin s = s | 7'd18; f = f | 10'd8; c = c | 10'd19; end
        if (val >= 10'd27 && val < 10'd49) begin s = s | 7'd19; f = f | 10'd22; c = c | 10'd27; end
        if (val >= 10'd49 && val < 10'd100) begin s = s | 7'd20; f = f | 10'd51; c = c | 10'd49; end
        if (val >= 10'd100 && val < 10'd197) begin s = s | 7'd21; f = f | 10'd97; c = c | 10'd100; end
        if (val >= 10'd197 && val < 10'd345) begin s = s | 7'd22; f = f | 10'd148; c = c | 10'd197; end
        if (val >= 10'd345 && val < 10'd528) begin s = s | 7'd23; f = f | 10'd183; c = c | 10'd345; end
        if (val >= 10'd528 && val < 10'd678) begin s = s | 7'd24; f = f | 10'd150; c = c | 10'd528; end
        if (val >= 10'd678 && val < 10'd827) begin s = s | 7'd25; f = f | 10'd149; c = c | 10'd678; end
        if (val >= 10'd827 && val < 10'd924) begin s = s | 7'd26; f = f | 10'd97; c = c | 10'd827; end
        if (val >= 10'd924 && val < 10'd975) begin s = s | 7'd27; f = f | 10'd51; c = c | 10'd924; end
        if (val >= 10'd975 && val < 10'd997) begin s = s | 7'd28; f = f | 10'd22; c = c | 10'd975; end
        if (val >= 10'd997 && val < 10'd1005) begin s = s | 7'd29; f = f | 10'd8; c = c | 10'd997; end
        if (val >= 10'd1005 && val < 10'd1007) begin s = s | 7'd30; f = f | 10'd2; c = c | 10'd1005; end
        if (val < 10'd17) begin s = s | 7'(val - 10'd0); f = f | 10'd1; c = c | val; end
        if (val >= 10'd1007) begin s = s | 7'(val - 10'd976); f = f | 10'd1; c = c | val; end
      end
      4'd10: begin  // 512 HINT
        if (val < 10'd749) begin s = s | 7'd0; f = f | 10'd749; c = c | 10'd0; end
        if (val >= 10'd749 && val < 10'd859) begin s = s | 7'd1; f = f | 10'd110; c = c | 10'd749; end
        if (val >= 10'd914) begin s = s | 7'd57; f = f | 10'd110; c = c | 10'd914; end
        if (val >= 10'd859 && val < 10'd914) begin s = s | 7'(val - 10'd857); f = f | 10'd1; c = c | val; end
      end
      default: begin s = 7'd0; f = 10'd1; c = val; end
    endcase
    return {s, f, c};
  endfunction

endpackage
