// samp_rom_pkg: ROMs for gauss_sampler (RCDT tables, ApproxExp approximation and exact coefficients).
// GENERATED from the reference rcdt_tables.h and
// approx_exp_poly.h -- do not hand-edit.
// ApproxExp bound (exhaustive over x=0..36, y=0..255): max|p_hat - p~| = 2^47.3530,
// DELTA_Q = 41 (delta = DELTA_Q * 2^42).
package samp_rom_pkg;

  // ---- RCDT table selector ----
  localparam logic [1:0] TS_Z = 2'd0, TS_N085 = 2'd1, TS_N090 = 2'd2, TS_N100 = 2'd3;

  // rcdt_z: 36 rows, {Z2,Z1,Z0} (Z = Z0 + Z1*2^32 + Z2*2^64)
  function automatic logic [95:0] rcdt_z_row(input logic [5:0] i);
    logic [95:0] r;
    case (i)
      6'd0: r = {32'hC7999458, 32'h12C69654, 32'h402F7FA2};
      6'd1: r = {32'h91D9D07A, 32'hE6782481, 32'h8E7FB711};
      6'd2: r = {32'h63548C39, 32'h9C4E92B4, 32'h08E4AE6C};
      6'd3: r = {32'h3EC320F8, 32'h153DAC5B, 32'hF198871F};
      6'd4: r = {32'h24A7FB57, 32'hC0D5F1C9, 32'h5B379FE3};
      6'd5: r = {32'h13BAD6C5, 32'h0A373A8C, 32'hA2890D59};
      6'd6: r = {32'h09C34493, 32'h77F6EF00, 32'h85ECF03B};
      6'd7: r = {32'h046EB351, 32'h657531BD, 32'h06BD7625};
      6'd8: r = {32'h01D7ED5B, 32'hF6A4CE61, 32'h0AE5CC87};
      6'd9: r = {32'h00B39140, 32'h80C6FB16, 32'h8E8C4290};
      6'd10: r = {32'h003E7104, 32'hFC91CEB4, 32'h945A8C25};
      6'd11: r = {32'h0013D35D, 32'hE3BC50BA, 32'hFFE7F159};
      6'd12: r = {32'h0005BE50, 32'h799C55C0, 32'hDBA3E1F9};
      6'd13: r = {32'h00018465, 32'h1CB2C576, 32'h16FF3692};
      6'd14: r = {32'h00005D81, 32'h2018307D, 32'h654B748F};
      6'd15: r = {32'h00001481, 32'hB2CD4BA0, 32'hCAAE107A};
      6'd16: r = {32'h00000418, 32'h6D1B1765, 32'h5842B889};
      6'd17: r = {32'h000000BE, 32'h9BDF6112, 32'h030C33B1};
      6'd18: r = {32'h0000001F, 32'h89A793B6, 32'h13DE9A9D};
      6'd19: r = {32'h00000004, 32'hBF71FA38, 32'hBA01FE36};
      6'd20: r = {32'h00000000, 32'hA673B059, 32'h7C388C2B};
      6'd21: r = {32'h00000000, 32'h14BB85E9, 32'hA0C47B37};
      6'd22: r = {32'h00000000, 32'h02592B23, 32'h82A7DEC0};
      6'd23: r = {32'h00000000, 32'h003DE9B7, 32'hDC786C9A};
      6'd24: r = {32'h00000000, 32'h0005CC00, 32'hF203DEDB};
      6'd25: r = {32'h00000000, 32'h00007E4E, 32'hC474C30E};
      6'd26: r = {32'h00000000, 32'h000009C5, 32'h85F8ADDF};
      6'd27: r = {32'h00000000, 32'h000000AF, 32'hE4013000};
      6'd28: r = {32'h00000000, 32'h0000000B, 32'h3D57DDC7};
      6'd29: r = {32'h00000000, 32'h00000000, 32'hA7163F8F};
      6'd30: r = {32'h00000000, 32'h00000000, 32'h08D11741};
      6'd31: r = {32'h00000000, 32'h00000000, 32'h006C385F};
      6'd32: r = {32'h00000000, 32'h00000000, 32'h0004B6EA};
      6'd33: r = {32'h00000000, 32'h00000000, 32'h00002FC3};
      6'd34: r = {32'h00000000, 32'h00000000, 32'h000001B6};
      6'd35: r = {32'h00000000, 32'h00000000, 32'h0000000D};
      default: r = 96'h0;
    endcase
    return r;
  endfunction

  // rcdt_n085: 9 rows, {Z2,Z1,Z0} (Z = Z0 + Z1*2^32 + Z2*2^64)
  function automatic logic [95:0] rcdt_n085_row(input logic [5:0] i);
    logic [95:0] r;
    case (i)
      6'd0: r = {32'h5C747AA6, 32'hF67BCC8D, 32'hC3CB73B8};
      6'd1: r = {32'h0A978F6E, 32'hC2A05C28, 32'h110C8F76};
      6'd2: r = {32'h00533DE7, 32'h2DDCC90A, 32'h9AB7E17D};
      6'd3: r = {32'h0000A6CA, 32'hE0213A50, 32'hBC9B329A};
      6'd4: r = {32'h00000054, 32'h1B1BFD11, 32'hB024ADB1};
      6'd5: r = {32'h00000000, 32'h0AA35023, 32'hC041BCDF};
      6'd6: r = {32'h00000000, 32'h00005653, 32'hDD3862DD};
      6'd7: r = {32'h00000000, 32'h00000000, 32'hAF89D7B3};
      6'd8: r = {32'h00000000, 32'h00000000, 32'h0000596F};
      default: r = 96'h0;
    endcase
    return r;
  endfunction

  // rcdt_n090: 10 rows, {Z2,Z1,Z0} (Z = Z0 + Z1*2^32 + Z2*2^64)
  function automatic logic [95:0] rcdt_n090_row(input logic [5:0] i);
    logic [95:0] r;
    case (i)
      6'd0: r = {32'h62C00D07, 32'h73D08C99, 32'h63C3A91B};
      6'd1: r = {32'h0DEDB092, 32'h9625D715, 32'h3E38EB38};
      6'd2: r = {32'h009DB3B9, 32'hE73FB18A, 32'h53FCB3E2};
      6'd3: r = {32'h00021365, 32'hBAF2F8FA, 32'h1CCE8231};
      6'd4: r = {32'h0000020C, 32'h79103336, 32'h81920B96};
      6'd5: r = {32'h00000000, 32'h96E7AD8B, 32'h73DC07FB};
      6'd6: r = {32'h00000000, 32'h000CA3F6, 32'h9BDF1816};
      6'd7: r = {32'h00000000, 32'h0000004E, 32'hE1610238};
      6'd8: r = {32'h00000000, 32'h00000000, 32'h008F3A79};
      6'd9: r = {32'h00000000, 32'h00000000, 32'h0000004B};
      default: r = 96'h0;
    endcase
    return r;
  endfunction

  // rcdt_n100: 11 rows, {Z2,Z1,Z0} (Z = Z0 + Z1*2^32 + Z2*2^64)
  function automatic logic [95:0] rcdt_n100_row(input logic [5:0] i);
    logic [95:0] r;
    case (i)
      6'd0: r = {32'h6DFDA4E6, 32'hB7D318D4, 32'h2BFDBDFC};
      6'd1: r = {32'h156E867A, 32'hB85F106C, 32'h2AA2B001};
      6'd2: r = {32'h01ABEA39, 32'h1625B451, 32'h15454C5F};
      6'd3: r = {32'h000CADCC, 32'hE66F73EE, 32'h26C842F8};
      6'd4: r = {32'h000023CE, 32'h4710A6BD, 32'hB773BC08};
      6'd5: r = {32'h00000025, 32'h5D28DCBB, 32'h0F92A8AD};
      6'd6: r = {32'h00000000, 32'h0E5DF25B, 32'hD8D1C6D8};
      6'd7: r = {32'h00000000, 32'h00020893, 32'hB536290E};
      6'd8: r = {32'h00000000, 32'h0000001B, 32'h1CBE1E4D};
      6'd9: r = {32'h00000000, 32'h00000000, 32'h0084FE20};
      6'd10: r = {32'h00000000, 32'h00000000, 32'h000000EF};
      default: r = 96'h0;
    endcase
    return r;
  endfunction

  function automatic logic [5:0] rcdt_len(input logic [1:0] ts);
    return (ts == TS_Z) ? 6'd36 : (ts == TS_N085) ? 6'd9 : (ts == TS_N090) ? 6'd10 : 6'd11;
  endfunction

  function automatic logic [95:0] rcdt_row(input logic [1:0] ts, input logic [5:0] i);
    logic [95:0] r;
    case (ts)
      TS_Z:    r = rcdt_z_row(i);
      TS_N085: r = rcdt_n085_row(i);
      TS_N090: r = rcdt_n090_row(i);
      default: r = rcdt_n100_row(i);
    endcase
    return r;
  endfunction

  // ---- ApproxExp fast approximation p~ (Q22) ----
  localparam int unsigned PEXP_KC = 4552;  // round(log2(e)/(2*825^2) * 2^32)
  localparam int unsigned PEXP_KS = 12;
  localparam logic [21:0] DELTA_Q = 22'd41;  // |p_hat - p~*2^42| <= DELTA_Q*2^42

  // A[i] = round(2^22*(2^(-i/64) - sag_i/2)), D[i] = round(2^22*(2^(-i/64)-2^(-(i+1)/64)))
  function automatic logic [21:0] pexp_a(input logic [5:0] i);
    logic [21:0] r;
    case (i)
      6'd0: r = 22'd4194273;
      6'd1: r = 22'd4149093;
      6'd2: r = 22'd4104399;
      6'd3: r = 22'd4060186;
      6'd4: r = 22'd4016450;
      6'd5: r = 22'd3973185;
      6'd6: r = 22'd3930386;
      6'd7: r = 22'd3888048;
      6'd8: r = 22'd3846166;
      6'd9: r = 22'd3804735;
      6'd10: r = 22'd3763750;
      6'd11: r = 22'd3723207;
      6'd12: r = 22'd3683101;
      6'd13: r = 22'd3643427;
      6'd14: r = 22'd3604180;
      6'd15: r = 22'd3565355;
      6'd16: r = 22'd3526949;
      6'd17: r = 22'd3488957;
      6'd18: r = 22'd3451374;
      6'd19: r = 22'd3414196;
      6'd20: r = 22'd3377418;
      6'd21: r = 22'd3341037;
      6'd22: r = 22'd3305047;
      6'd23: r = 22'd3269445;
      6'd24: r = 22'd3234227;
      6'd25: r = 22'd3199388;
      6'd26: r = 22'd3164924;
      6'd27: r = 22'd3130832;
      6'd28: r = 22'd3097106;
      6'd29: r = 22'd3063744;
      6'd30: r = 22'd3030742;
      6'd31: r = 22'd2998095;
      6'd32: r = 22'd2965799;
      6'd33: r = 22'd2933852;
      6'd34: r = 22'd2902248;
      6'd35: r = 22'd2870985;
      6'd36: r = 22'd2840059;
      6'd37: r = 22'd2809466;
      6'd38: r = 22'd2779202;
      6'd39: r = 22'd2749265;
      6'd40: r = 22'd2719650;
      6'd41: r = 22'd2690354;
      6'd42: r = 22'd2661373;
      6'd43: r = 22'd2632705;
      6'd44: r = 22'd2604346;
      6'd45: r = 22'd2576292;
      6'd46: r = 22'd2548540;
      6'd47: r = 22'd2521087;
      6'd48: r = 22'd2493930;
      6'd49: r = 22'd2467065;
      6'd50: r = 22'd2440490;
      6'd51: r = 22'd2414201;
      6'd52: r = 22'd2388195;
      6'd53: r = 22'd2362470;
      6'd54: r = 22'd2337021;
      6'd55: r = 22'd2311847;
      6'd56: r = 22'd2286944;
      6'd57: r = 22'd2262309;
      6'd58: r = 22'd2237939;
      6'd59: r = 22'd2213832;
      6'd60: r = 22'd2189985;
      6'd61: r = 22'd2166394;
      6'd62: r = 22'd2143058;
      6'd63: r = 22'd2119973;
      default: r = 22'd0;
    endcase
    return r;
  endfunction

  function automatic logic [15:0] pexp_d(input logic [5:0] i);
    logic [15:0] r;
    case (i)
      6'd0: r = 16'd45181;
      6'd1: r = 16'd44694;
      6'd2: r = 16'd44213;
      6'd3: r = 16'd43737;
      6'd4: r = 16'd43265;
      6'd5: r = 16'd42799;
      6'd6: r = 16'd42338;
      6'd7: r = 16'd41882;
      6'd8: r = 16'd41431;
      6'd9: r = 16'd40985;
      6'd10: r = 16'd40543;
      6'd11: r = 16'd40107;
      6'd12: r = 16'd39675;
      6'd13: r = 16'd39247;
      6'd14: r = 16'd38824;
      6'd15: r = 16'd38406;
      6'd16: r = 16'd37993;
      6'd17: r = 16'd37583;
      6'd18: r = 16'd37178;
      6'd19: r = 16'd36778;
      6'd20: r = 16'd36382;
      6'd21: r = 16'd35990;
      6'd22: r = 16'd35602;
      6'd23: r = 16'd35219;
      6'd24: r = 16'd34839;
      6'd25: r = 16'd34464;
      6'd26: r = 16'd34093;
      6'd27: r = 16'd33726;
      6'd28: r = 16'd33362;
      6'd29: r = 16'd33003;
      6'd30: r = 16'd32647;
      6'd31: r = 16'd32296;
      6'd32: r = 16'd31948;
      6'd33: r = 16'd31604;
      6'd34: r = 16'd31263;
      6'd35: r = 16'd30926;
      6'd36: r = 16'd30593;
      6'd37: r = 16'd30264;
      6'd38: r = 16'd29938;
      6'd39: r = 16'd29615;
      6'd40: r = 16'd29296;
      6'd41: r = 16'd28981;
      6'd42: r = 16'd28668;
      6'd43: r = 16'd28360;
      6'd44: r = 16'd28054;
      6'd45: r = 16'd27752;
      6'd46: r = 16'd27453;
      6'd47: r = 16'd27157;
      6'd48: r = 16'd26865;
      6'd49: r = 16'd26575;
      6'd50: r = 16'd26289;
      6'd51: r = 16'd26006;
      6'd52: r = 16'd25726;
      6'd53: r = 16'd25449;
      6'd54: r = 16'd25175;
      6'd55: r = 16'd24903;
      6'd56: r = 16'd24635;
      6'd57: r = 16'd24370;
      6'd58: r = 16'd24107;
      6'd59: r = 16'd23848;
      6'd60: r = 16'd23591;
      6'd61: r = 16'd23337;
      6'd62: r = 16'd23085;
      6'd63: r = 16'd22836;
      default: r = 16'd0;
    endcase
    return r;
  endfunction

  // ---- ApproxExp exact (reference) Horner coefficients C1..C8 (signed Q64) ----
  function automatic logic signed [63:0] eexp_coef(input logic [2:0] k);
    logic signed [63:0] r;
    case (k)
      3'd0: r = -64'sd888099775658129789;
      3'd1: r = 64'sd21378331275493551;
      3'd2: r = -64'sd343079355609610;
      3'd3: r = 64'sd4129301863954;
      3'd4: r = -64'sd39760209654;
      3'd5: r = 64'sd319035825;
      3'd6: r = -64'sd2194237;
      3'd7: r = 64'sd13205;
      default: r = 64'sd0;
    endcase
    return r;
  endfunction

endpackage
