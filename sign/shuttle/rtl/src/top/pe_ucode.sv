// GENERATED -- do not edit.
// PE microcode ROMs: thread A (356 instructions), thread B (225 instructions).
package pe_ucode_pkg;
  import top_pkg::*;
  function automatic uop_t pe_ucode_a(input logic [9:0] pc);
    uop_t u;
    u = '0;
    case (pc)
      // ---- kg0
      10'd0: begin u.op = 4'd5; u.wt = 3'd2; u.src = 3'd4; end
      10'd1: begin u.op = 4'd1; end
      10'd2: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd1; u.ba = 5'd1; u.src = 3'd4; u.sarg = 4'd1; end
      10'd3: begin u.op = 4'd1; u.ba = 5'd1; end
      10'd4: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd2; u.ba = 5'd2; u.src = 3'd4; u.sarg = 4'd2; end
      10'd5: begin u.op = 4'd1; u.ba = 5'd2; end
      10'd6: begin u.op = 4'd8; u.wt = 3'd1; u.bd = 5'd3; u.ast = 1'd1; end
      10'd7: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd1; u.bb = 5'd1; u.bd = 5'd3; u.ast = 1'd1; u.aslot = 4'd1; u.acc = 1'd1; end
      10'd8: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd2; u.bb = 5'd2; u.bd = 5'd3; u.ast = 1'd1; u.aslot = 4'd2; u.acc = 1'd1; end
      10'd9: begin u.op = 4'd2; u.ba = 5'd3; end
      10'd10: begin u.op = 4'd13; u.wt = 3'd2; u.warg = 4'd3; end
      10'd11: begin u.op = 4'd6; u.wt = 3'd1; u.warg = 4'd9; u.ba = 5'd3; u.snk = 3'd4; end
      10'd12: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd3; u.bd = 5'd3; u.ast = 1'd1; u.aslot = 4'd3; end
      10'd13: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd4; u.bb = 5'd1; u.bd = 5'd3; u.ast = 1'd1; u.aslot = 4'd4; u.acc = 1'd1; end
      10'd14: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd5; u.bb = 5'd2; u.bd = 5'd3; u.ast = 1'd1; u.aslot = 4'd5; u.acc = 1'd1; end
      10'd15: begin u.op = 4'd2; u.ba = 5'd3; end
      10'd16: begin u.op = 4'd13; u.wt = 3'd2; u.warg = 4'd4; end
      10'd17: begin u.op = 4'd6; u.wt = 3'd1; u.warg = 4'd10; u.ba = 5'd3; u.snk = 3'd4; u.sarg = 4'd1; end
      10'd18: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd6; u.bd = 5'd3; u.ast = 1'd1; u.aslot = 4'd6; end
      10'd19: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd7; u.bb = 5'd1; u.bd = 5'd3; u.ast = 1'd1; u.aslot = 4'd7; u.acc = 1'd1; end
      10'd20: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd8; u.bb = 5'd2; u.bd = 5'd3; u.ast = 1'd1; u.aslot = 4'd8; u.acc = 1'd1; end
      10'd21: begin u.op = 4'd2; u.ba = 5'd3; end
      10'd22: begin u.op = 4'd13; u.wt = 3'd2; u.warg = 4'd5; end
      10'd23: begin u.op = 4'd6; u.wt = 3'd1; u.warg = 4'd11; u.ba = 5'd3; u.snk = 3'd4; u.sarg = 4'd2; end
      10'd24: begin  end
      // ---- sgA0
      10'd25: begin u.op = 4'd5; u.ba = 5'd8; u.src = 3'd1; u.sarg = 4'd1; end
      10'd26: begin u.op = 4'd1; u.ba = 5'd8; end
      10'd27: begin u.op = 4'd5; u.ba = 5'd9; u.src = 3'd1; u.sarg = 4'd2; end
      10'd28: begin u.op = 4'd1; u.ba = 5'd9; end
      10'd29: begin u.op = 4'd5; u.ba = 5'd10; u.src = 3'd1; u.sarg = 4'd3; end
      10'd30: begin u.op = 4'd1; u.ba = 5'd10; end
      10'd31: begin u.op = 4'd5; u.ba = 5'd11; u.src = 3'd1; u.sarg = 4'd4; end
      10'd32: begin u.op = 4'd1; u.ba = 5'd11; end
      10'd33: begin u.op = 4'd5; u.ba = 5'd12; u.src = 3'd1; u.sarg = 4'd5; end
      10'd34: begin u.op = 4'd1; u.ba = 5'd12; end
      10'd35: begin u.op = 4'd5; u.ba = 5'd13; u.src = 3'd1; u.sarg = 4'd6; end
      10'd36: begin u.op = 4'd1; u.ba = 5'd13; end
      10'd37: begin u.op = 4'd5; u.wt = 3'd2; u.ba = 5'd3; u.src = 3'd5; end
      10'd38: begin u.op = 4'd1; u.ba = 5'd3; end
      10'd39: begin u.op = 4'd5; u.wt = 3'd1; u.warg = 4'd9; u.src = 3'd3; end
      10'd40: begin u.op = 4'd1; end
      10'd41: begin u.op = 4'd6; u.snk = 3'd1; u.sarg = 4'd9; end
      10'd42: begin u.op = 4'd5; u.wt = 3'd1; u.warg = 4'd10; u.src = 3'd3; u.sarg = 4'd1; end
      10'd43: begin u.op = 4'd1; end
      10'd44: begin u.op = 4'd6; u.snk = 3'd1; u.sarg = 4'd10; end
      10'd45: begin u.op = 4'd5; u.wt = 3'd1; u.warg = 4'd11; u.src = 3'd3; u.sarg = 4'd2; end
      10'd46: begin u.op = 4'd1; end
      10'd47: begin u.op = 4'd6; u.snk = 3'd1; u.sarg = 4'd11; end
      10'd48: begin u.op = 4'd8; u.bb = 5'd3; u.bd = 5'd1; u.ast = 1'd1; u.aslot = 4'd9; u.neg = 1'd1; end
      10'd49: begin u.op = 4'd8; u.bb = 5'd3; u.bd = 5'd2; u.ast = 1'd1; u.aslot = 4'd10; u.neg = 1'd1; end
      10'd50: begin u.op = 4'd8; u.bb = 5'd3; u.bd = 5'd3; u.ast = 1'd1; u.aslot = 4'd11; u.neg = 1'd1; end
      10'd51: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd1; u.src = 3'd5; u.sarg = 4'd1; end
      10'd52: begin u.op = 4'd1; end
      10'd53: begin u.op = 4'd8; u.wt = 3'd1; u.bd = 5'd1; u.ast = 1'd1; u.acc = 1'd1; end
      10'd54: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd3; u.bd = 5'd2; u.ast = 1'd1; u.aslot = 4'd3; u.acc = 1'd1; end
      10'd55: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd6; u.bd = 5'd3; u.ast = 1'd1; u.aslot = 4'd6; u.acc = 1'd1; end
      10'd56: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd2; u.src = 3'd5; u.sarg = 4'd2; end
      10'd57: begin u.op = 4'd1; end
      10'd58: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd1; u.bd = 5'd1; u.ast = 1'd1; u.aslot = 4'd1; u.acc = 1'd1; end
      10'd59: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd4; u.bd = 5'd2; u.ast = 1'd1; u.aslot = 4'd4; u.acc = 1'd1; end
      10'd60: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd7; u.bd = 5'd3; u.ast = 1'd1; u.aslot = 4'd7; u.acc = 1'd1; end
      10'd61: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd3; u.src = 3'd5; u.sarg = 4'd3; end
      10'd62: begin u.op = 4'd1; end
      10'd63: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd2; u.bd = 5'd1; u.ast = 1'd1; u.aslot = 4'd2; u.acc = 1'd1; end
      10'd64: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd5; u.bd = 5'd2; u.ast = 1'd1; u.aslot = 4'd5; u.acc = 1'd1; end
      10'd65: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd8; u.bd = 5'd3; u.ast = 1'd1; u.aslot = 4'd8; u.acc = 1'd1; end
      10'd66: begin u.op = 4'd2; u.ba = 5'd1; end
      10'd67: begin u.op = 4'd6; u.wt = 3'd5; u.ba = 5'd1; u.snk = 3'd2; u.sarg = 4'd7; end
      10'd68: begin u.op = 4'd2; u.ba = 5'd2; end
      10'd69: begin u.op = 4'd6; u.wt = 3'd5; u.ba = 5'd2; u.snk = 3'd2; u.sarg = 4'd8; end
      10'd70: begin u.op = 4'd2; u.ba = 5'd3; end
      10'd71: begin u.op = 4'd6; u.wt = 3'd5; u.ba = 5'd3; u.snk = 3'd2; u.sarg = 4'd9; end
      10'd72: begin u.op = 4'd13; u.wt = 3'd7; end
      10'd73: begin u.op = 4'd10; u.wt = 3'd3; u.ba = 5'd28; u.bb = 5'd29; end
      10'd74: begin u.op = 4'd5; u.wt = 3'd4; u.ba = 5'd14; u.src = 3'd6; end
      10'd75: begin u.op = 4'd1; u.ba = 5'd14; end
      10'd76: begin u.op = 4'd8; u.ba = 5'd14; u.bb = 5'd13; u.bd = 5'd15; end
      10'd77: begin u.op = 4'd2; u.ba = 5'd15; end
      10'd78: begin u.op = 4'd6; u.ba = 5'd15; u.snk = 3'd3; u.sarg = 4'd6; end
      10'd79: begin u.op = 4'd8; u.ba = 5'd14; u.bb = 5'd12; u.bd = 5'd15; end
      10'd80: begin u.op = 4'd2; u.ba = 5'd15; end
      10'd81: begin u.op = 4'd6; u.ba = 5'd15; u.snk = 3'd3; u.sarg = 4'd5; end
      10'd82: begin u.op = 4'd8; u.ba = 5'd14; u.bb = 5'd11; u.bd = 5'd15; end
      10'd83: begin u.op = 4'd2; u.ba = 5'd15; end
      10'd84: begin u.op = 4'd6; u.ba = 5'd15; u.snk = 3'd3; u.sarg = 4'd4; end
      10'd85: begin u.op = 4'd8; u.ba = 5'd14; u.bb = 5'd10; u.bd = 5'd15; end
      10'd86: begin u.op = 4'd2; u.ba = 5'd15; end
      10'd87: begin u.op = 4'd6; u.ba = 5'd15; u.snk = 3'd3; u.sarg = 4'd3; end
      10'd88: begin u.op = 4'd8; u.ba = 5'd14; u.bb = 5'd9; u.bd = 5'd15; end
      10'd89: begin u.op = 4'd2; u.ba = 5'd15; end
      10'd90: begin u.op = 4'd6; u.ba = 5'd15; u.snk = 3'd3; u.sarg = 4'd2; end
      10'd91: begin u.op = 4'd8; u.ba = 5'd14; u.bb = 5'd8; u.bd = 5'd15; end
      10'd92: begin u.op = 4'd2; u.ba = 5'd15; end
      10'd93: begin u.op = 4'd6; u.ba = 5'd15; u.snk = 3'd3; u.sarg = 4'd1; end
      10'd94: begin  end
      // ---- sgA0_rst
      10'd95: begin u.op = 4'd5; u.wt = 3'd2; u.ba = 5'd3; u.src = 3'd5; end
      10'd96: begin u.op = 4'd1; u.ba = 5'd3; end
      10'd97: begin u.op = 4'd8; u.bb = 5'd3; u.bd = 5'd1; u.ast = 1'd1; u.aslot = 4'd9; u.neg = 1'd1; end
      10'd98: begin u.op = 4'd8; u.bb = 5'd3; u.bd = 5'd2; u.ast = 1'd1; u.aslot = 4'd10; u.neg = 1'd1; end
      10'd99: begin u.op = 4'd8; u.bb = 5'd3; u.bd = 5'd3; u.ast = 1'd1; u.aslot = 4'd11; u.neg = 1'd1; end
      10'd100: begin u.op = 4'd12; u.jt = 10'd51; end
      // ---- sgA0_val
      10'd101: begin u.op = 4'd5; u.src = 3'd1; u.sarg = 4'd1; end
      10'd102: begin u.op = 4'd5; u.src = 3'd1; u.sarg = 4'd2; end
      10'd103: begin u.op = 4'd5; u.src = 3'd1; u.sarg = 4'd3; end
      10'd104: begin u.op = 4'd5; u.src = 3'd1; u.sarg = 4'd4; end
      10'd105: begin u.op = 4'd5; u.src = 3'd1; u.sarg = 4'd5; end
      10'd106: begin u.op = 4'd5; u.src = 3'd1; u.sarg = 4'd6; end
      10'd107: begin u.op = 4'd11; u.sig = 3'd1; end
      10'd108: begin  end
      // ---- vfA0
      10'd109: begin u.op = 4'd5; u.wt = 3'd2; u.src = 3'd4; end
      10'd110: begin u.op = 4'd1; end
      10'd111: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd1; u.ba = 5'd1; u.src = 3'd4; u.sarg = 4'd1; end
      10'd112: begin u.op = 4'd1; u.ba = 5'd1; end
      10'd113: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd2; u.ba = 5'd2; u.src = 3'd4; u.sarg = 4'd2; end
      10'd114: begin u.op = 4'd1; u.ba = 5'd2; end
      10'd115: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd3; u.ba = 5'd3; u.src = 3'd4; u.sarg = 4'd3; end
      10'd116: begin u.op = 4'd1; u.ba = 5'd3; end
      10'd117: begin u.op = 4'd11; u.sig = 3'd1; end
      10'd118: begin u.op = 4'd8; u.wt = 3'd6; u.warg = 4'd9; u.bd = 5'd5; u.ast = 1'd1; u.aslot = 4'd9; u.neg = 1'd1; end
      10'd119: begin u.op = 4'd8; u.wt = 3'd1; u.bb = 5'd1; u.bd = 5'd5; u.ast = 1'd1; u.acc = 1'd1; end
      10'd120: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd1; u.bb = 5'd2; u.bd = 5'd5; u.ast = 1'd1; u.aslot = 4'd1; u.acc = 1'd1; end
      10'd121: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd2; u.bb = 5'd3; u.bd = 5'd5; u.ast = 1'd1; u.aslot = 4'd2; u.acc = 1'd1; end
      10'd122: begin u.op = 4'd2; u.ba = 5'd5; end
      10'd123: begin u.op = 4'd6; u.ba = 5'd5; u.snk = 3'd2; u.sarg = 4'd1; end
      10'd124: begin u.op = 4'd8; u.wt = 3'd6; u.warg = 4'd10; u.bd = 5'd6; u.ast = 1'd1; u.aslot = 4'd10; u.neg = 1'd1; end
      10'd125: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd3; u.bb = 5'd1; u.bd = 5'd6; u.ast = 1'd1; u.aslot = 4'd3; u.acc = 1'd1; end
      10'd126: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd4; u.bb = 5'd2; u.bd = 5'd6; u.ast = 1'd1; u.aslot = 4'd4; u.acc = 1'd1; end
      10'd127: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd5; u.bb = 5'd3; u.bd = 5'd6; u.ast = 1'd1; u.aslot = 4'd5; u.acc = 1'd1; end
      10'd128: begin u.op = 4'd2; u.ba = 5'd6; end
      10'd129: begin u.op = 4'd6; u.ba = 5'd6; u.snk = 3'd2; u.sarg = 4'd2; end
      10'd130: begin u.op = 4'd8; u.wt = 3'd6; u.warg = 4'd11; u.bd = 5'd7; u.ast = 1'd1; u.aslot = 4'd11; u.neg = 1'd1; end
      10'd131: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd6; u.bb = 5'd1; u.bd = 5'd7; u.ast = 1'd1; u.aslot = 4'd6; u.acc = 1'd1; end
      10'd132: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd7; u.bb = 5'd2; u.bd = 5'd7; u.ast = 1'd1; u.aslot = 4'd7; u.acc = 1'd1; end
      10'd133: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd8; u.bb = 5'd3; u.bd = 5'd7; u.ast = 1'd1; u.aslot = 4'd8; u.acc = 1'd1; end
      10'd134: begin u.op = 4'd2; u.ba = 5'd7; end
      10'd135: begin u.op = 4'd6; u.ba = 5'd7; u.snk = 3'd2; u.sarg = 4'd3; end
      10'd136: begin  end
      // ---- vfA0_val
      10'd137: begin u.op = 4'd5; u.src = 3'd2; end
      10'd138: begin u.op = 4'd5; u.src = 3'd2; u.sarg = 4'd1; end
      10'd139: begin u.op = 4'd5; u.src = 3'd2; u.sarg = 4'd2; end
      10'd140: begin u.op = 4'd11; u.sig = 3'd1; end
      10'd141: begin  end
      // ---- kg1
      10'd142: begin u.op = 4'd5; u.wt = 3'd2; u.src = 3'd4; end
      10'd143: begin u.op = 4'd1; end
      10'd144: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd1; u.ba = 5'd1; u.src = 3'd4; u.sarg = 4'd1; end
      10'd145: begin u.op = 4'd1; u.ba = 5'd1; end
      10'd146: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd2; u.ba = 5'd2; u.src = 3'd4; u.sarg = 4'd2; end
      10'd147: begin u.op = 4'd1; u.ba = 5'd2; end
      10'd148: begin u.op = 4'd8; u.wt = 3'd1; u.bd = 5'd3; u.ast = 1'd1; end
      10'd149: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd1; u.bb = 5'd1; u.bd = 5'd3; u.ast = 1'd1; u.aslot = 4'd1; u.acc = 1'd1; end
      10'd150: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd2; u.bb = 5'd2; u.bd = 5'd3; u.ast = 1'd1; u.aslot = 4'd2; u.acc = 1'd1; end
      10'd151: begin u.op = 4'd2; u.ba = 5'd3; end
      10'd152: begin u.op = 4'd13; u.wt = 3'd2; u.warg = 4'd3; end
      10'd153: begin u.op = 4'd6; u.wt = 3'd1; u.warg = 4'd6; u.ba = 5'd3; u.snk = 3'd4; end
      10'd154: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd3; u.bd = 5'd3; u.ast = 1'd1; u.aslot = 4'd3; end
      10'd155: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd4; u.bb = 5'd1; u.bd = 5'd3; u.ast = 1'd1; u.aslot = 4'd4; u.acc = 1'd1; end
      10'd156: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd5; u.bb = 5'd2; u.bd = 5'd3; u.ast = 1'd1; u.aslot = 4'd5; u.acc = 1'd1; end
      10'd157: begin u.op = 4'd2; u.ba = 5'd3; end
      10'd158: begin u.op = 4'd13; u.wt = 3'd2; u.warg = 4'd4; end
      10'd159: begin u.op = 4'd6; u.wt = 3'd1; u.warg = 4'd7; u.ba = 5'd3; u.snk = 3'd4; u.sarg = 4'd1; end
      10'd160: begin  end
      // ---- sgA1
      10'd161: begin u.op = 4'd5; u.wt = 3'd2; u.ba = 5'd2; u.src = 3'd5; end
      10'd162: begin u.op = 4'd1; u.ba = 5'd2; end
      10'd163: begin u.op = 4'd5; u.wt = 3'd1; u.warg = 4'd6; u.src = 3'd3; end
      10'd164: begin u.op = 4'd1; end
      10'd165: begin u.op = 4'd6; u.snk = 3'd1; u.sarg = 4'd6; end
      10'd166: begin u.op = 4'd5; u.wt = 3'd1; u.warg = 4'd7; u.src = 3'd3; u.sarg = 4'd1; end
      10'd167: begin u.op = 4'd1; end
      10'd168: begin u.op = 4'd6; u.snk = 3'd1; u.sarg = 4'd7; end
      10'd169: begin u.op = 4'd8; u.bb = 5'd2; u.bd = 5'd1; u.ast = 1'd1; u.aslot = 4'd6; u.neg = 1'd1; end
      10'd170: begin u.op = 4'd8; u.bb = 5'd2; u.bd = 5'd2; u.ast = 1'd1; u.aslot = 4'd7; u.neg = 1'd1; end
      10'd171: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd1; u.src = 3'd5; u.sarg = 4'd1; end
      10'd172: begin u.op = 4'd1; end
      10'd173: begin u.op = 4'd8; u.wt = 3'd1; u.bd = 5'd1; u.ast = 1'd1; u.acc = 1'd1; end
      10'd174: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd3; u.bd = 5'd2; u.ast = 1'd1; u.aslot = 4'd3; u.acc = 1'd1; end
      10'd175: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd2; u.src = 3'd5; u.sarg = 4'd2; end
      10'd176: begin u.op = 4'd1; end
      10'd177: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd1; u.bd = 5'd1; u.ast = 1'd1; u.aslot = 4'd1; u.acc = 1'd1; end
      10'd178: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd4; u.bd = 5'd2; u.ast = 1'd1; u.aslot = 4'd4; u.acc = 1'd1; end
      10'd179: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd3; u.src = 3'd5; u.sarg = 4'd3; end
      10'd180: begin u.op = 4'd1; end
      10'd181: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd2; u.bd = 5'd1; u.ast = 1'd1; u.aslot = 4'd2; u.acc = 1'd1; end
      10'd182: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd5; u.bd = 5'd2; u.ast = 1'd1; u.aslot = 4'd5; u.acc = 1'd1; end
      10'd183: begin u.op = 4'd2; u.ba = 5'd1; end
      10'd184: begin u.op = 4'd6; u.wt = 3'd5; u.ba = 5'd1; u.snk = 3'd2; u.sarg = 4'd6; end
      10'd185: begin u.op = 4'd2; u.ba = 5'd2; end
      10'd186: begin u.op = 4'd6; u.wt = 3'd5; u.ba = 5'd2; u.snk = 3'd2; u.sarg = 4'd7; end
      10'd187: begin u.op = 4'd13; u.wt = 3'd7; end
      10'd188: begin u.op = 4'd10; u.wt = 3'd3; u.ba = 5'd4; u.bb = 5'd5; end
      10'd189: begin u.op = 4'd5; u.wt = 3'd4; u.src = 3'd6; end
      10'd190: begin u.op = 4'd1; end
      10'd191: begin u.op = 4'd8; u.bb = 5'd15; u.bd = 5'd1; end
      10'd192: begin u.op = 4'd2; u.ba = 5'd1; end
      10'd193: begin u.op = 4'd6; u.ba = 5'd1; u.snk = 3'd3; u.sarg = 4'd5; end
      10'd194: begin u.op = 4'd8; u.bb = 5'd13; u.bd = 5'd1; end
      10'd195: begin u.op = 4'd2; u.ba = 5'd1; end
      10'd196: begin u.op = 4'd6; u.ba = 5'd1; u.snk = 3'd3; u.sarg = 4'd4; end
      10'd197: begin u.op = 4'd8; u.bb = 5'd11; u.bd = 5'd1; end
      10'd198: begin u.op = 4'd2; u.ba = 5'd1; end
      10'd199: begin u.op = 4'd6; u.ba = 5'd1; u.snk = 3'd3; u.sarg = 4'd3; end
      10'd200: begin u.op = 4'd8; u.bb = 5'd9; u.bd = 5'd1; end
      10'd201: begin u.op = 4'd2; u.ba = 5'd1; end
      10'd202: begin u.op = 4'd6; u.ba = 5'd1; u.snk = 3'd3; u.sarg = 4'd2; end
      10'd203: begin u.op = 4'd8; u.bb = 5'd7; u.bd = 5'd1; end
      10'd204: begin u.op = 4'd2; u.ba = 5'd1; end
      10'd205: begin u.op = 4'd6; u.ba = 5'd1; u.snk = 3'd3; u.sarg = 4'd1; end
      10'd206: begin  end
      // ---- sgA1_rst
      10'd207: begin u.op = 4'd5; u.wt = 3'd2; u.ba = 5'd2; u.src = 3'd5; end
      10'd208: begin u.op = 4'd1; u.ba = 5'd2; end
      10'd209: begin u.op = 4'd8; u.bb = 5'd2; u.bd = 5'd1; u.ast = 1'd1; u.aslot = 4'd6; u.neg = 1'd1; end
      10'd210: begin u.op = 4'd8; u.bb = 5'd2; u.bd = 5'd2; u.ast = 1'd1; u.aslot = 4'd7; u.neg = 1'd1; end
      10'd211: begin u.op = 4'd12; u.jt = 10'd171; end
      // ---- sgA1_val
      10'd212: begin u.op = 4'd5; u.src = 3'd1; u.sarg = 4'd1; end
      10'd213: begin u.op = 4'd5; u.src = 3'd1; u.sarg = 4'd2; end
      10'd214: begin u.op = 4'd5; u.src = 3'd1; u.sarg = 4'd3; end
      10'd215: begin u.op = 4'd5; u.src = 3'd1; u.sarg = 4'd4; end
      10'd216: begin u.op = 4'd5; u.src = 3'd1; u.sarg = 4'd5; end
      10'd217: begin u.op = 4'd11; u.sig = 3'd1; end
      10'd218: begin  end
      // ---- vfA1
      10'd219: begin u.op = 4'd5; u.wt = 3'd2; u.src = 3'd4; end
      10'd220: begin u.op = 4'd1; end
      10'd221: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd1; u.ba = 5'd1; u.src = 3'd4; u.sarg = 4'd1; end
      10'd222: begin u.op = 4'd1; u.ba = 5'd1; end
      10'd223: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd2; u.ba = 5'd2; u.src = 3'd4; u.sarg = 4'd2; end
      10'd224: begin u.op = 4'd1; u.ba = 5'd2; end
      10'd225: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd3; u.ba = 5'd3; u.src = 3'd4; u.sarg = 4'd3; end
      10'd226: begin u.op = 4'd1; u.ba = 5'd3; end
      10'd227: begin u.op = 4'd11; u.sig = 3'd1; end
      10'd228: begin u.op = 4'd8; u.wt = 3'd6; u.warg = 4'd6; u.bd = 5'd5; u.ast = 1'd1; u.aslot = 4'd6; u.neg = 1'd1; end
      10'd229: begin u.op = 4'd8; u.wt = 3'd1; u.bb = 5'd1; u.bd = 5'd5; u.ast = 1'd1; u.acc = 1'd1; end
      10'd230: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd1; u.bb = 5'd2; u.bd = 5'd5; u.ast = 1'd1; u.aslot = 4'd1; u.acc = 1'd1; end
      10'd231: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd2; u.bb = 5'd3; u.bd = 5'd5; u.ast = 1'd1; u.aslot = 4'd2; u.acc = 1'd1; end
      10'd232: begin u.op = 4'd2; u.ba = 5'd5; end
      10'd233: begin u.op = 4'd6; u.ba = 5'd5; u.snk = 3'd2; u.sarg = 4'd1; end
      10'd234: begin u.op = 4'd8; u.wt = 3'd6; u.warg = 4'd7; u.bd = 5'd6; u.ast = 1'd1; u.aslot = 4'd7; u.neg = 1'd1; end
      10'd235: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd3; u.bb = 5'd1; u.bd = 5'd6; u.ast = 1'd1; u.aslot = 4'd3; u.acc = 1'd1; end
      10'd236: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd4; u.bb = 5'd2; u.bd = 5'd6; u.ast = 1'd1; u.aslot = 4'd4; u.acc = 1'd1; end
      10'd237: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd5; u.bb = 5'd3; u.bd = 5'd6; u.ast = 1'd1; u.aslot = 4'd5; u.acc = 1'd1; end
      10'd238: begin u.op = 4'd2; u.ba = 5'd6; end
      10'd239: begin u.op = 4'd6; u.ba = 5'd6; u.snk = 3'd2; u.sarg = 4'd2; end
      10'd240: begin  end
      // ---- vfA1_val
      10'd241: begin u.op = 4'd5; u.src = 3'd2; end
      10'd242: begin u.op = 4'd5; u.src = 3'd2; u.sarg = 4'd1; end
      10'd243: begin u.op = 4'd11; u.sig = 3'd1; end
      10'd244: begin  end
      // ---- kg2
      10'd245: begin u.op = 4'd5; u.wt = 3'd2; u.src = 3'd4; end
      10'd246: begin u.op = 4'd1; end
      10'd247: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd1; u.ba = 5'd1; u.src = 3'd4; u.sarg = 4'd1; end
      10'd248: begin u.op = 4'd1; u.ba = 5'd1; end
      10'd249: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd2; u.ba = 5'd2; u.src = 3'd4; u.sarg = 4'd2; end
      10'd250: begin u.op = 4'd1; u.ba = 5'd2; end
      10'd251: begin u.op = 4'd8; u.wt = 3'd1; u.bd = 5'd3; u.ast = 1'd1; end
      10'd252: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd1; u.bb = 5'd1; u.bd = 5'd3; u.ast = 1'd1; u.aslot = 4'd1; u.acc = 1'd1; end
      10'd253: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd2; u.bb = 5'd2; u.bd = 5'd3; u.ast = 1'd1; u.aslot = 4'd2; u.acc = 1'd1; end
      10'd254: begin u.op = 4'd2; u.ba = 5'd3; end
      10'd255: begin u.op = 4'd13; u.wt = 3'd2; u.warg = 4'd3; end
      10'd256: begin u.op = 4'd6; u.wt = 3'd1; u.warg = 4'd6; u.ba = 5'd3; u.snk = 3'd4; end
      10'd257: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd3; u.bd = 5'd3; u.ast = 1'd1; u.aslot = 4'd3; end
      10'd258: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd4; u.bb = 5'd1; u.bd = 5'd3; u.ast = 1'd1; u.aslot = 4'd4; u.acc = 1'd1; end
      10'd259: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd5; u.bb = 5'd2; u.bd = 5'd3; u.ast = 1'd1; u.aslot = 4'd5; u.acc = 1'd1; end
      10'd260: begin u.op = 4'd2; u.ba = 5'd3; end
      10'd261: begin u.op = 4'd13; u.wt = 3'd2; u.warg = 4'd4; end
      10'd262: begin u.op = 4'd6; u.wt = 3'd1; u.warg = 4'd7; u.ba = 5'd3; u.snk = 3'd4; u.sarg = 4'd1; end
      10'd263: begin  end
      // ---- sgA2
      10'd264: begin u.op = 4'd5; u.wt = 3'd2; u.ba = 5'd2; u.src = 3'd5; end
      10'd265: begin u.op = 4'd1; u.ba = 5'd2; end
      10'd266: begin u.op = 4'd5; u.wt = 3'd1; u.warg = 4'd6; u.src = 3'd3; end
      10'd267: begin u.op = 4'd1; end
      10'd268: begin u.op = 4'd6; u.snk = 3'd1; u.sarg = 4'd6; end
      10'd269: begin u.op = 4'd5; u.wt = 3'd1; u.warg = 4'd7; u.src = 3'd3; u.sarg = 4'd1; end
      10'd270: begin u.op = 4'd1; end
      10'd271: begin u.op = 4'd6; u.snk = 3'd1; u.sarg = 4'd7; end
      10'd272: begin u.op = 4'd8; u.bb = 5'd2; u.bd = 5'd1; u.ast = 1'd1; u.aslot = 4'd6; u.neg = 1'd1; end
      10'd273: begin u.op = 4'd8; u.bb = 5'd2; u.bd = 5'd2; u.ast = 1'd1; u.aslot = 4'd7; u.neg = 1'd1; end
      10'd274: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd1; u.src = 3'd5; u.sarg = 4'd1; end
      10'd275: begin u.op = 4'd1; end
      10'd276: begin u.op = 4'd8; u.wt = 3'd1; u.bd = 5'd1; u.ast = 1'd1; u.acc = 1'd1; end
      10'd277: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd3; u.bd = 5'd2; u.ast = 1'd1; u.aslot = 4'd3; u.acc = 1'd1; end
      10'd278: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd2; u.src = 3'd5; u.sarg = 4'd2; end
      10'd279: begin u.op = 4'd1; end
      10'd280: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd1; u.bd = 5'd1; u.ast = 1'd1; u.aslot = 4'd1; u.acc = 1'd1; end
      10'd281: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd4; u.bd = 5'd2; u.ast = 1'd1; u.aslot = 4'd4; u.acc = 1'd1; end
      10'd282: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd3; u.src = 3'd5; u.sarg = 4'd3; end
      10'd283: begin u.op = 4'd1; end
      10'd284: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd2; u.bd = 5'd1; u.ast = 1'd1; u.aslot = 4'd2; u.acc = 1'd1; end
      10'd285: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd5; u.bd = 5'd2; u.ast = 1'd1; u.aslot = 4'd5; u.acc = 1'd1; end
      10'd286: begin u.op = 4'd2; u.ba = 5'd1; end
      10'd287: begin u.op = 4'd6; u.wt = 3'd5; u.ba = 5'd1; u.snk = 3'd2; u.sarg = 4'd6; end
      10'd288: begin u.op = 4'd2; u.ba = 5'd2; end
      10'd289: begin u.op = 4'd6; u.wt = 3'd5; u.ba = 5'd2; u.snk = 3'd2; u.sarg = 4'd7; end
      10'd290: begin u.op = 4'd13; u.wt = 3'd7; end
      10'd291: begin u.op = 4'd10; u.wt = 3'd3; u.ba = 5'd4; u.bb = 5'd5; end
      10'd292: begin u.op = 4'd5; u.src = 3'd1; u.sarg = 4'd1; end
      10'd293: begin u.op = 4'd1; end
      10'd294: begin u.op = 4'd5; u.ba = 5'd1; u.src = 3'd1; u.sarg = 4'd2; end
      10'd295: begin u.op = 4'd1; u.ba = 5'd1; end
      10'd296: begin u.op = 4'd5; u.ba = 5'd2; u.src = 3'd1; u.sarg = 4'd3; end
      10'd297: begin u.op = 4'd1; u.ba = 5'd2; end
      10'd298: begin u.op = 4'd5; u.ba = 5'd6; u.src = 3'd1; u.sarg = 4'd4; end
      10'd299: begin u.op = 4'd1; u.ba = 5'd6; end
      10'd300: begin u.op = 4'd5; u.wt = 3'd4; u.ba = 5'd7; u.src = 3'd6; end
      10'd301: begin u.op = 4'd1; u.ba = 5'd7; end
      10'd302: begin u.op = 4'd8; u.ba = 5'd7; u.bb = 5'd3; u.bd = 5'd3; end
      10'd303: begin u.op = 4'd2; u.ba = 5'd3; end
      10'd304: begin u.op = 4'd6; u.ba = 5'd3; u.snk = 3'd3; u.sarg = 4'd5; end
      10'd305: begin u.op = 4'd8; u.ba = 5'd7; u.bb = 5'd6; u.bd = 5'd6; end
      10'd306: begin u.op = 4'd2; u.ba = 5'd6; end
      10'd307: begin u.op = 4'd6; u.ba = 5'd6; u.snk = 3'd3; u.sarg = 4'd4; end
      10'd308: begin u.op = 4'd8; u.ba = 5'd7; u.bb = 5'd2; u.bd = 5'd2; end
      10'd309: begin u.op = 4'd2; u.ba = 5'd2; end
      10'd310: begin u.op = 4'd6; u.ba = 5'd2; u.snk = 3'd3; u.sarg = 4'd3; end
      10'd311: begin u.op = 4'd8; u.ba = 5'd7; u.bb = 5'd1; u.bd = 5'd1; end
      10'd312: begin u.op = 4'd2; u.ba = 5'd1; end
      10'd313: begin u.op = 4'd6; u.ba = 5'd1; u.snk = 3'd3; u.sarg = 4'd2; end
      10'd314: begin u.op = 4'd8; u.ba = 5'd7; end
      10'd315: begin u.op = 4'd2; end
      10'd316: begin u.op = 4'd6; u.snk = 3'd3; u.sarg = 4'd1; end
      10'd317: begin  end
      // ---- sgA2_rst
      10'd318: begin u.op = 4'd5; u.wt = 3'd2; u.ba = 5'd2; u.src = 3'd5; end
      10'd319: begin u.op = 4'd1; u.ba = 5'd2; end
      10'd320: begin u.op = 4'd8; u.bb = 5'd2; u.bd = 5'd1; u.ast = 1'd1; u.aslot = 4'd6; u.neg = 1'd1; end
      10'd321: begin u.op = 4'd8; u.bb = 5'd2; u.bd = 5'd2; u.ast = 1'd1; u.aslot = 4'd7; u.neg = 1'd1; end
      10'd322: begin u.op = 4'd12; u.jt = 10'd274; end
      // ---- sgA2_val
      10'd323: begin u.op = 4'd5; u.src = 3'd1; u.sarg = 4'd1; end
      10'd324: begin u.op = 4'd5; u.src = 3'd1; u.sarg = 4'd2; end
      10'd325: begin u.op = 4'd5; u.src = 3'd1; u.sarg = 4'd3; end
      10'd326: begin u.op = 4'd5; u.src = 3'd1; u.sarg = 4'd4; end
      10'd327: begin u.op = 4'd5; u.src = 3'd1; u.sarg = 4'd5; end
      10'd328: begin u.op = 4'd11; u.sig = 3'd1; end
      10'd329: begin  end
      // ---- vfA2
      10'd330: begin u.op = 4'd5; u.wt = 3'd2; u.src = 3'd4; end
      10'd331: begin u.op = 4'd1; end
      10'd332: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd1; u.ba = 5'd1; u.src = 3'd4; u.sarg = 4'd1; end
      10'd333: begin u.op = 4'd1; u.ba = 5'd1; end
      10'd334: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd2; u.ba = 5'd2; u.src = 3'd4; u.sarg = 4'd2; end
      10'd335: begin u.op = 4'd1; u.ba = 5'd2; end
      10'd336: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd3; u.ba = 5'd3; u.src = 3'd4; u.sarg = 4'd3; end
      10'd337: begin u.op = 4'd1; u.ba = 5'd3; end
      10'd338: begin u.op = 4'd11; u.sig = 3'd1; end
      10'd339: begin u.op = 4'd8; u.wt = 3'd6; u.warg = 4'd6; u.bd = 5'd5; u.ast = 1'd1; u.aslot = 4'd6; u.neg = 1'd1; end
      10'd340: begin u.op = 4'd8; u.wt = 3'd1; u.bb = 5'd1; u.bd = 5'd5; u.ast = 1'd1; u.acc = 1'd1; end
      10'd341: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd1; u.bb = 5'd2; u.bd = 5'd5; u.ast = 1'd1; u.aslot = 4'd1; u.acc = 1'd1; end
      10'd342: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd2; u.bb = 5'd3; u.bd = 5'd5; u.ast = 1'd1; u.aslot = 4'd2; u.acc = 1'd1; end
      10'd343: begin u.op = 4'd2; u.ba = 5'd5; end
      10'd344: begin u.op = 4'd6; u.ba = 5'd5; u.snk = 3'd2; u.sarg = 4'd1; end
      10'd345: begin u.op = 4'd8; u.wt = 3'd6; u.warg = 4'd7; u.bd = 5'd6; u.ast = 1'd1; u.aslot = 4'd7; u.neg = 1'd1; end
      10'd346: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd3; u.bb = 5'd1; u.bd = 5'd6; u.ast = 1'd1; u.aslot = 4'd3; u.acc = 1'd1; end
      10'd347: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd4; u.bb = 5'd2; u.bd = 5'd6; u.ast = 1'd1; u.aslot = 4'd4; u.acc = 1'd1; end
      10'd348: begin u.op = 4'd8; u.wt = 3'd1; u.warg = 4'd5; u.bb = 5'd3; u.bd = 5'd6; u.ast = 1'd1; u.aslot = 4'd5; u.acc = 1'd1; end
      10'd349: begin u.op = 4'd2; u.ba = 5'd6; end
      10'd350: begin u.op = 4'd6; u.ba = 5'd6; u.snk = 3'd2; u.sarg = 4'd2; end
      10'd351: begin  end
      // ---- vfA2_val
      10'd352: begin u.op = 4'd5; u.src = 3'd2; end
      10'd353: begin u.op = 4'd5; u.src = 3'd2; u.sarg = 4'd1; end
      10'd354: begin u.op = 4'd11; u.sig = 3'd1; end
      10'd355: begin  end
      default: u = '0;
    endcase
    return u;
  endfunction
  function automatic uop_t pe_ucode_b(input logic [9:0] pc);
    uop_t u;
    u = '0;
    case (pc)
      // ---- idleB
      10'd0: begin  end
      // ---- sgB0
      10'd1: begin u.op = 4'd5; u.pa = 2'd1; u.ba = 5'd16; u.src = 3'd1; u.sarg = 4'd1; end
      10'd2: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd17; u.src = 3'd1; u.sarg = 4'd1; end
      10'd3: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd16; u.bb = 5'd17; end
      10'd4: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd16; u.bb = 5'd16; u.bd = 5'd28; u.rev = 1'd1; end
      10'd5: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd17; u.bb = 5'd17; u.bd = 5'd29; u.rev = 1'd1; end
      10'd6: begin u.op = 4'd5; u.pa = 2'd1; u.ba = 5'd18; u.src = 3'd1; u.sarg = 4'd2; end
      10'd7: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd19; u.src = 3'd1; u.sarg = 4'd2; end
      10'd8: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd18; u.bb = 5'd19; end
      10'd9: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd18; u.bb = 5'd18; u.bd = 5'd28; u.acc = 1'd1; u.rev = 1'd1; end
      10'd10: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd19; u.bb = 5'd19; u.bd = 5'd29; u.acc = 1'd1; u.rev = 1'd1; end
      10'd11: begin u.op = 4'd5; u.pa = 2'd1; u.ba = 5'd20; u.src = 3'd1; u.sarg = 4'd3; end
      10'd12: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd21; u.src = 3'd1; u.sarg = 4'd3; end
      10'd13: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd20; u.bb = 5'd21; end
      10'd14: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd20; u.bb = 5'd20; u.bd = 5'd28; u.acc = 1'd1; u.rev = 1'd1; end
      10'd15: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd21; u.bb = 5'd21; u.bd = 5'd29; u.acc = 1'd1; u.rev = 1'd1; end
      10'd16: begin u.op = 4'd5; u.pa = 2'd1; u.ba = 5'd22; u.src = 3'd1; u.sarg = 4'd4; end
      10'd17: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd23; u.src = 3'd1; u.sarg = 4'd4; end
      10'd18: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd22; u.bb = 5'd23; end
      10'd19: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd22; u.bb = 5'd22; u.bd = 5'd28; u.acc = 1'd1; u.rev = 1'd1; end
      10'd20: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd23; u.bb = 5'd23; u.bd = 5'd29; u.acc = 1'd1; u.rev = 1'd1; end
      10'd21: begin u.op = 4'd5; u.pa = 2'd1; u.ba = 5'd24; u.src = 3'd1; u.sarg = 4'd5; end
      10'd22: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd25; u.src = 3'd1; u.sarg = 4'd5; end
      10'd23: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd24; u.bb = 5'd25; end
      10'd24: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd24; u.bb = 5'd24; u.bd = 5'd28; u.acc = 1'd1; u.rev = 1'd1; end
      10'd25: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd25; u.bb = 5'd25; u.bd = 5'd29; u.acc = 1'd1; u.rev = 1'd1; end
      10'd26: begin u.op = 4'd5; u.pa = 2'd1; u.ba = 5'd26; u.src = 3'd1; u.sarg = 4'd6; end
      10'd27: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd27; u.src = 3'd1; u.sarg = 4'd6; end
      10'd28: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd26; u.bb = 5'd27; end
      10'd29: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd26; u.bb = 5'd26; u.bd = 5'd28; u.acc = 1'd1; u.rev = 1'd1; end
      10'd30: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd27; u.bb = 5'd27; u.bd = 5'd29; u.acc = 1'd1; u.rev = 1'd1; end
      10'd31: begin u.op = 4'd11; u.sig = 3'd1; end
      10'd32: begin u.op = 4'd4; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd28; u.bb = 5'd29; end
      10'd33: begin u.op = 4'd6; u.ba = 5'd28; u.snk = 3'd2; u.sarg = 4'd7; end
      10'd34: begin u.op = 4'd6; u.ba = 5'd29; u.snk = 3'd2; u.sarg = 4'd8; end
      10'd35: begin u.op = 4'd11; u.sig = 3'd2; end
      10'd36: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd1; u.pa = 2'd1; u.ba = 5'd30; u.src = 3'd4; u.sarg = 4'd1; end
      10'd37: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd31; u.src = 3'd4; u.sarg = 4'd1; end
      10'd38: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd30; u.bb = 5'd31; end
      10'd39: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd30; u.bb = 5'd16; u.bd = 5'd28; u.rev = 1'd1; end
      10'd40: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd31; u.bb = 5'd17; u.bd = 5'd29; u.rev = 1'd1; end
      10'd41: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd2; u.pa = 2'd1; u.ba = 5'd30; u.src = 3'd4; u.sarg = 4'd2; end
      10'd42: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd31; u.src = 3'd4; u.sarg = 4'd2; end
      10'd43: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd30; u.bb = 5'd31; end
      10'd44: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd30; u.bb = 5'd18; u.bd = 5'd28; u.acc = 1'd1; u.rev = 1'd1; end
      10'd45: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd31; u.bb = 5'd19; u.bd = 5'd29; u.acc = 1'd1; u.rev = 1'd1; end
      10'd46: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd3; u.pa = 2'd1; u.ba = 5'd30; u.src = 3'd4; u.sarg = 4'd3; end
      10'd47: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd31; u.src = 3'd4; u.sarg = 4'd3; end
      10'd48: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd30; u.bb = 5'd31; end
      10'd49: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd30; u.bb = 5'd20; u.bd = 5'd28; u.acc = 1'd1; u.rev = 1'd1; end
      10'd50: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd31; u.bb = 5'd21; u.bd = 5'd29; u.acc = 1'd1; u.rev = 1'd1; end
      10'd51: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd4; u.pa = 2'd1; u.ba = 5'd30; u.src = 3'd4; u.sarg = 4'd4; end
      10'd52: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd31; u.src = 3'd4; u.sarg = 4'd4; end
      10'd53: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd30; u.bb = 5'd31; end
      10'd54: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd30; u.bb = 5'd22; u.bd = 5'd28; u.acc = 1'd1; u.rev = 1'd1; end
      10'd55: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd31; u.bb = 5'd23; u.bd = 5'd29; u.acc = 1'd1; u.rev = 1'd1; end
      10'd56: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd5; u.pa = 2'd1; u.ba = 5'd30; u.src = 3'd4; u.sarg = 4'd5; end
      10'd57: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd31; u.src = 3'd4; u.sarg = 4'd5; end
      10'd58: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd30; u.bb = 5'd31; end
      10'd59: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd30; u.bb = 5'd24; u.bd = 5'd28; u.acc = 1'd1; u.rev = 1'd1; end
      10'd60: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd31; u.bb = 5'd25; u.bd = 5'd29; u.acc = 1'd1; u.rev = 1'd1; end
      10'd61: begin u.op = 4'd5; u.pa = 2'd1; u.ba = 5'd30; u.src = 3'd4; u.sarg = 4'd6; end
      10'd62: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd31; u.src = 3'd4; u.sarg = 4'd6; end
      10'd63: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd30; u.bb = 5'd31; end
      10'd64: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd30; u.bb = 5'd26; u.bd = 5'd28; u.acc = 1'd1; u.rev = 1'd1; end
      10'd65: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd31; u.bb = 5'd27; u.bd = 5'd29; u.acc = 1'd1; u.rev = 1'd1; end
      10'd66: begin u.op = 4'd4; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd28; u.bb = 5'd29; end
      10'd67: begin  end
      // ---- vfB0
      10'd68: begin u.op = 4'd5; u.wt = 3'd1; u.warg = 4'd9; u.ba = 5'd4; u.src = 3'd3; end
      10'd69: begin u.op = 4'd1; u.ba = 5'd4; end
      10'd70: begin u.op = 4'd6; u.ba = 5'd4; u.snk = 3'd1; u.sarg = 4'd9; end
      10'd71: begin u.op = 4'd5; u.wt = 3'd1; u.warg = 4'd10; u.ba = 5'd4; u.src = 3'd3; u.sarg = 4'd1; end
      10'd72: begin u.op = 4'd1; u.ba = 5'd4; end
      10'd73: begin u.op = 4'd6; u.ba = 5'd4; u.snk = 3'd1; u.sarg = 4'd10; end
      10'd74: begin u.op = 4'd5; u.wt = 3'd1; u.warg = 4'd11; u.ba = 5'd4; u.src = 3'd3; u.sarg = 4'd2; end
      10'd75: begin u.op = 4'd1; u.ba = 5'd4; end
      10'd76: begin u.op = 4'd6; u.ba = 5'd4; u.snk = 3'd1; u.sarg = 4'd11; end
      10'd77: begin  end
      // ---- sgB1
      10'd78: begin u.op = 4'd5; u.pa = 2'd1; u.ba = 5'd6; u.src = 3'd1; u.sarg = 4'd1; end
      10'd79: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd7; u.src = 3'd1; u.sarg = 4'd1; end
      10'd80: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd6; u.bb = 5'd7; end
      10'd81: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd6; u.bb = 5'd6; u.bd = 5'd4; u.rev = 1'd1; end
      10'd82: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd7; u.bb = 5'd7; u.bd = 5'd5; u.rev = 1'd1; end
      10'd83: begin u.op = 4'd5; u.pa = 2'd1; u.ba = 5'd8; u.src = 3'd1; u.sarg = 4'd2; end
      10'd84: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd9; u.src = 3'd1; u.sarg = 4'd2; end
      10'd85: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd8; u.bb = 5'd9; end
      10'd86: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd8; u.bb = 5'd8; u.bd = 5'd4; u.acc = 1'd1; u.rev = 1'd1; end
      10'd87: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd9; u.bb = 5'd9; u.bd = 5'd5; u.acc = 1'd1; u.rev = 1'd1; end
      10'd88: begin u.op = 4'd5; u.pa = 2'd1; u.ba = 5'd10; u.src = 3'd1; u.sarg = 4'd3; end
      10'd89: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd11; u.src = 3'd1; u.sarg = 4'd3; end
      10'd90: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd10; u.bb = 5'd11; end
      10'd91: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd10; u.bb = 5'd10; u.bd = 5'd4; u.acc = 1'd1; u.rev = 1'd1; end
      10'd92: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd11; u.bb = 5'd11; u.bd = 5'd5; u.acc = 1'd1; u.rev = 1'd1; end
      10'd93: begin u.op = 4'd5; u.pa = 2'd1; u.ba = 5'd12; u.src = 3'd1; u.sarg = 4'd4; end
      10'd94: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd13; u.src = 3'd1; u.sarg = 4'd4; end
      10'd95: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd12; u.bb = 5'd13; end
      10'd96: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd12; u.bb = 5'd12; u.bd = 5'd4; u.acc = 1'd1; u.rev = 1'd1; end
      10'd97: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd13; u.bb = 5'd13; u.bd = 5'd5; u.acc = 1'd1; u.rev = 1'd1; end
      10'd98: begin u.op = 4'd5; u.pa = 2'd1; u.ba = 5'd14; u.src = 3'd1; u.sarg = 4'd5; end
      10'd99: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd15; u.src = 3'd1; u.sarg = 4'd5; end
      10'd100: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd14; u.bb = 5'd15; end
      10'd101: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd14; u.bb = 5'd14; u.bd = 5'd4; u.acc = 1'd1; u.rev = 1'd1; end
      10'd102: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd15; u.bb = 5'd15; u.bd = 5'd5; u.acc = 1'd1; u.rev = 1'd1; end
      10'd103: begin u.op = 4'd11; u.sig = 3'd1; end
      10'd104: begin u.op = 4'd4; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd4; u.bb = 5'd5; end
      10'd105: begin u.op = 4'd6; u.ba = 5'd4; u.snk = 3'd2; u.sarg = 4'd6; end
      10'd106: begin u.op = 4'd6; u.ba = 5'd5; u.snk = 3'd2; u.sarg = 4'd7; end
      10'd107: begin u.op = 4'd11; u.sig = 3'd2; end
      10'd108: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd1; u.pa = 2'd1; u.ba = 5'd3; u.src = 3'd4; u.sarg = 4'd1; end
      10'd109: begin u.op = 4'd1; u.pa = 2'd1; u.ba = 5'd3; end
      10'd110: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd3; u.bb = 5'd6; u.bd = 5'd4; u.rev = 1'd1; end
      10'd111: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd3; u.src = 3'd4; u.sarg = 4'd1; end
      10'd112: begin u.op = 4'd1; u.pa = 2'd2; u.ba = 5'd3; end
      10'd113: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd3; u.bb = 5'd7; u.bd = 5'd5; u.rev = 1'd1; end
      10'd114: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd2; u.pa = 2'd1; u.ba = 5'd3; u.src = 3'd4; u.sarg = 4'd2; end
      10'd115: begin u.op = 4'd1; u.pa = 2'd1; u.ba = 5'd3; end
      10'd116: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd3; u.bb = 5'd8; u.bd = 5'd4; u.acc = 1'd1; u.rev = 1'd1; end
      10'd117: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd3; u.src = 3'd4; u.sarg = 4'd2; end
      10'd118: begin u.op = 4'd1; u.pa = 2'd2; u.ba = 5'd3; end
      10'd119: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd3; u.bb = 5'd9; u.bd = 5'd5; u.acc = 1'd1; u.rev = 1'd1; end
      10'd120: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd3; u.pa = 2'd1; u.ba = 5'd3; u.src = 3'd4; u.sarg = 4'd3; end
      10'd121: begin u.op = 4'd1; u.pa = 2'd1; u.ba = 5'd3; end
      10'd122: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd3; u.bb = 5'd10; u.bd = 5'd4; u.acc = 1'd1; u.rev = 1'd1; end
      10'd123: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd3; u.src = 3'd4; u.sarg = 4'd3; end
      10'd124: begin u.op = 4'd1; u.pa = 2'd2; u.ba = 5'd3; end
      10'd125: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd3; u.bb = 5'd11; u.bd = 5'd5; u.acc = 1'd1; u.rev = 1'd1; end
      10'd126: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd4; u.pa = 2'd1; u.ba = 5'd3; u.src = 3'd4; u.sarg = 4'd4; end
      10'd127: begin u.op = 4'd1; u.pa = 2'd1; u.ba = 5'd3; end
      10'd128: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd3; u.bb = 5'd12; u.bd = 5'd4; u.acc = 1'd1; u.rev = 1'd1; end
      10'd129: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd3; u.src = 3'd4; u.sarg = 4'd4; end
      10'd130: begin u.op = 4'd1; u.pa = 2'd2; u.ba = 5'd3; end
      10'd131: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd3; u.bb = 5'd13; u.bd = 5'd5; u.acc = 1'd1; u.rev = 1'd1; end
      10'd132: begin u.op = 4'd5; u.pa = 2'd1; u.ba = 5'd3; u.src = 3'd4; u.sarg = 4'd5; end
      10'd133: begin u.op = 4'd1; u.pa = 2'd1; u.ba = 5'd3; end
      10'd134: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd3; u.bb = 5'd14; u.bd = 5'd4; u.acc = 1'd1; u.rev = 1'd1; end
      10'd135: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd3; u.src = 3'd4; u.sarg = 4'd5; end
      10'd136: begin u.op = 4'd1; u.pa = 2'd2; u.ba = 5'd3; end
      10'd137: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd3; u.bb = 5'd15; u.bd = 5'd5; u.acc = 1'd1; u.rev = 1'd1; end
      10'd138: begin u.op = 4'd4; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd4; u.bb = 5'd5; end
      10'd139: begin  end
      // ---- vfB1
      10'd140: begin u.op = 4'd5; u.wt = 3'd1; u.warg = 4'd6; u.ba = 5'd4; u.src = 3'd3; end
      10'd141: begin u.op = 4'd1; u.ba = 5'd4; end
      10'd142: begin u.op = 4'd6; u.ba = 5'd4; u.snk = 3'd1; u.sarg = 4'd6; end
      10'd143: begin u.op = 4'd5; u.wt = 3'd1; u.warg = 4'd7; u.ba = 5'd4; u.src = 3'd3; u.sarg = 4'd1; end
      10'd144: begin u.op = 4'd1; u.ba = 5'd4; end
      10'd145: begin u.op = 4'd6; u.ba = 5'd4; u.snk = 3'd1; u.sarg = 4'd7; end
      10'd146: begin  end
      // ---- sgB2
      10'd147: begin u.op = 4'd5; u.pa = 2'd1; u.ba = 5'd4; u.src = 3'd1; u.sarg = 4'd1; end
      10'd148: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd5; u.src = 3'd1; u.sarg = 4'd1; end
      10'd149: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd4; u.bb = 5'd5; end
      10'd150: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd4; u.bb = 5'd4; u.bd = 5'd6; u.rev = 1'd1; end
      10'd151: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd5; u.bb = 5'd5; u.bd = 5'd7; u.rev = 1'd1; end
      10'd152: begin u.op = 4'd5; u.pa = 2'd1; u.ba = 5'd4; u.src = 3'd1; u.sarg = 4'd2; end
      10'd153: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd5; u.src = 3'd1; u.sarg = 4'd2; end
      10'd154: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd4; u.bb = 5'd5; end
      10'd155: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd4; u.bb = 5'd4; u.bd = 5'd6; u.acc = 1'd1; u.rev = 1'd1; end
      10'd156: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd5; u.bb = 5'd5; u.bd = 5'd7; u.acc = 1'd1; u.rev = 1'd1; end
      10'd157: begin u.op = 4'd5; u.pa = 2'd1; u.ba = 5'd4; u.src = 3'd1; u.sarg = 4'd3; end
      10'd158: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd5; u.src = 3'd1; u.sarg = 4'd3; end
      10'd159: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd4; u.bb = 5'd5; end
      10'd160: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd4; u.bb = 5'd4; u.bd = 5'd6; u.acc = 1'd1; u.rev = 1'd1; end
      10'd161: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd5; u.bb = 5'd5; u.bd = 5'd7; u.acc = 1'd1; u.rev = 1'd1; end
      10'd162: begin u.op = 4'd5; u.pa = 2'd1; u.ba = 5'd4; u.src = 3'd1; u.sarg = 4'd4; end
      10'd163: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd5; u.src = 3'd1; u.sarg = 4'd4; end
      10'd164: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd4; u.bb = 5'd5; end
      10'd165: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd4; u.bb = 5'd4; u.bd = 5'd6; u.acc = 1'd1; u.rev = 1'd1; end
      10'd166: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd5; u.bb = 5'd5; u.bd = 5'd7; u.acc = 1'd1; u.rev = 1'd1; end
      10'd167: begin u.op = 4'd5; u.pa = 2'd1; u.ba = 5'd3; u.src = 3'd1; u.sarg = 4'd5; end
      10'd168: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd5; u.src = 3'd1; u.sarg = 4'd5; end
      10'd169: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd3; u.bb = 5'd5; end
      10'd170: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd3; u.bb = 5'd3; u.bd = 5'd6; u.acc = 1'd1; u.rev = 1'd1; end
      10'd171: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd5; u.bb = 5'd5; u.bd = 5'd7; u.acc = 1'd1; u.rev = 1'd1; end
      10'd172: begin u.op = 4'd11; u.sig = 3'd1; end
      10'd173: begin u.op = 4'd4; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd6; u.bb = 5'd7; end
      10'd174: begin u.op = 4'd6; u.ba = 5'd6; u.snk = 3'd2; u.sarg = 4'd6; end
      10'd175: begin u.op = 4'd6; u.ba = 5'd7; u.snk = 3'd2; u.sarg = 4'd7; end
      10'd176: begin u.op = 4'd11; u.sig = 3'd2; end
      10'd177: begin u.op = 4'd5; u.pa = 2'd1; u.ba = 5'd7; u.src = 3'd1; u.sarg = 4'd1; end
      10'd178: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd1; u.pa = 2'd1; u.ba = 5'd6; u.src = 3'd4; u.sarg = 4'd1; end
      10'd179: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd1; u.ba = 5'd6; u.bb = 5'd7; end
      10'd180: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd6; u.bb = 5'd7; u.bd = 5'd4; u.rev = 1'd1; end
      10'd181: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd7; u.src = 3'd1; u.sarg = 4'd1; end
      10'd182: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd6; u.src = 3'd4; u.sarg = 4'd1; end
      10'd183: begin u.op = 4'd3; u.pa = 2'd2; u.pb = 2'd2; u.ba = 5'd6; u.bb = 5'd7; end
      10'd184: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd6; u.bb = 5'd7; u.bd = 5'd5; u.rev = 1'd1; end
      10'd185: begin u.op = 4'd5; u.pa = 2'd1; u.ba = 5'd7; u.src = 3'd1; u.sarg = 4'd2; end
      10'd186: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd2; u.pa = 2'd1; u.ba = 5'd6; u.src = 3'd4; u.sarg = 4'd2; end
      10'd187: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd1; u.ba = 5'd6; u.bb = 5'd7; end
      10'd188: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd6; u.bb = 5'd7; u.bd = 5'd4; u.acc = 1'd1; u.rev = 1'd1; end
      10'd189: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd7; u.src = 3'd1; u.sarg = 4'd2; end
      10'd190: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd6; u.src = 3'd4; u.sarg = 4'd2; end
      10'd191: begin u.op = 4'd3; u.pa = 2'd2; u.pb = 2'd2; u.ba = 5'd6; u.bb = 5'd7; end
      10'd192: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd6; u.bb = 5'd7; u.bd = 5'd5; u.acc = 1'd1; u.rev = 1'd1; end
      10'd193: begin u.op = 4'd5; u.pa = 2'd1; u.ba = 5'd7; u.src = 3'd1; u.sarg = 4'd3; end
      10'd194: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd3; u.pa = 2'd1; u.ba = 5'd6; u.src = 3'd4; u.sarg = 4'd3; end
      10'd195: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd1; u.ba = 5'd6; u.bb = 5'd7; end
      10'd196: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd6; u.bb = 5'd7; u.bd = 5'd4; u.acc = 1'd1; u.rev = 1'd1; end
      10'd197: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd7; u.src = 3'd1; u.sarg = 4'd3; end
      10'd198: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd6; u.src = 3'd4; u.sarg = 4'd3; end
      10'd199: begin u.op = 4'd3; u.pa = 2'd2; u.pb = 2'd2; u.ba = 5'd6; u.bb = 5'd7; end
      10'd200: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd6; u.bb = 5'd7; u.bd = 5'd5; u.acc = 1'd1; u.rev = 1'd1; end
      10'd201: begin u.op = 4'd5; u.pa = 2'd1; u.ba = 5'd7; u.src = 3'd1; u.sarg = 4'd4; end
      10'd202: begin u.op = 4'd5; u.wt = 3'd2; u.warg = 4'd4; u.pa = 2'd1; u.ba = 5'd6; u.src = 3'd4; u.sarg = 4'd4; end
      10'd203: begin u.op = 4'd3; u.pa = 2'd1; u.pb = 2'd1; u.ba = 5'd6; u.bb = 5'd7; end
      10'd204: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd6; u.bb = 5'd7; u.bd = 5'd4; u.acc = 1'd1; u.rev = 1'd1; end
      10'd205: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd7; u.src = 3'd1; u.sarg = 4'd4; end
      10'd206: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd6; u.src = 3'd4; u.sarg = 4'd4; end
      10'd207: begin u.op = 4'd3; u.pa = 2'd2; u.pb = 2'd2; u.ba = 5'd6; u.bb = 5'd7; end
      10'd208: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd6; u.bb = 5'd7; u.bd = 5'd5; u.acc = 1'd1; u.rev = 1'd1; end
      10'd209: begin u.op = 4'd5; u.pa = 2'd1; u.ba = 5'd6; u.src = 3'd4; u.sarg = 4'd5; end
      10'd210: begin u.op = 4'd1; u.pa = 2'd1; u.ba = 5'd6; end
      10'd211: begin u.op = 4'd8; u.pa = 2'd1; u.ba = 5'd6; u.bb = 5'd3; u.bd = 5'd4; u.acc = 1'd1; u.rev = 1'd1; end
      10'd212: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd7; u.src = 3'd1; u.sarg = 4'd5; end
      10'd213: begin u.op = 4'd5; u.pa = 2'd2; u.ba = 5'd6; u.src = 3'd4; u.sarg = 4'd5; end
      10'd214: begin u.op = 4'd3; u.pa = 2'd2; u.pb = 2'd2; u.ba = 5'd6; u.bb = 5'd7; end
      10'd215: begin u.op = 4'd8; u.pa = 2'd2; u.ba = 5'd6; u.bb = 5'd7; u.bd = 5'd5; u.acc = 1'd1; u.rev = 1'd1; end
      10'd216: begin u.op = 4'd4; u.pa = 2'd1; u.pb = 2'd2; u.ba = 5'd4; u.bb = 5'd5; end
      10'd217: begin  end
      // ---- vfB2
      10'd218: begin u.op = 4'd5; u.wt = 3'd1; u.warg = 4'd6; u.ba = 5'd4; u.src = 3'd3; end
      10'd219: begin u.op = 4'd1; u.ba = 5'd4; end
      10'd220: begin u.op = 4'd6; u.ba = 5'd4; u.snk = 3'd1; u.sarg = 4'd6; end
      10'd221: begin u.op = 4'd5; u.wt = 3'd1; u.warg = 4'd7; u.ba = 5'd4; u.src = 3'd3; u.sarg = 4'd1; end
      10'd222: begin u.op = 4'd1; u.ba = 5'd4; end
      10'd223: begin u.op = 4'd6; u.ba = 5'd4; u.snk = 3'd1; u.sarg = 4'd7; end
      10'd224: begin  end
      default: u = '0;
    endcase
    return u;
  endfunction
  function automatic logic [9:0] pe_entry_a(input logic [1:0] op, input logic [1:0] lvl, input logic [1:0] ek);
    case ({op, lvl, ek})
      6'b000000: return 10'd0;
      6'b000100: return 10'd142;
      6'b001000: return 10'd245;
      6'b010000: return 10'd25;
      6'b010001: return 10'd95;
      6'b010010: return 10'd101;
      6'b010100: return 10'd161;
      6'b010101: return 10'd207;
      6'b010110: return 10'd212;
      6'b011000: return 10'd264;
      6'b011001: return 10'd318;
      6'b011010: return 10'd323;
      6'b100000: return 10'd109;
      6'b100010: return 10'd137;
      6'b100100: return 10'd219;
      6'b100110: return 10'd241;
      6'b101000: return 10'd330;
      6'b101010: return 10'd352;
      default: return 10'd0;
    endcase
  endfunction
  function automatic logic [9:0] pe_entry_b(input logic [1:0] op, input logic [1:0] lvl, input logic [1:0] ek);
    case ({op, lvl, ek})
      6'b010000: return 10'd1;
      6'b010001: return 10'd1;
      6'b010100: return 10'd78;
      6'b010101: return 10'd78;
      6'b011000: return 10'd147;
      6'b011001: return 10'd147;
      6'b100000: return 10'd68;
      6'b100100: return 10'd140;
      6'b101000: return 10'd218;
      default: return 10'd0;
    endcase
  endfunction
endpackage
