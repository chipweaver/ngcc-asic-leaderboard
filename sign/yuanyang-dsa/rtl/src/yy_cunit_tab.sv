`timescale 1ns/1ps
// Generated. rANS tables of the signature codec.
// Symbols from index NH on have frequency 1 and consecutive starts.
module yy_cunit_dlut (
    input  wire [1:0]  set,
    input  wire [15:0] low,       // state modulo 2^scale_bits
    output wire [13:0] freq,
    output wire [15:0] start,     // start of the symbol (frequency-1 symbols: low itself)
    output wire [8:0]  sym
);
  wire s0 = (set == 2'd0);
  wire [7:0] g0;
  assign g0[0] = 1'b1;
  assign g0[1] = (low >= 16'd1425);
  assign g0[2] = (low >= 16'd2606);
  assign g0[3] = (low >= 16'd3384);
  assign g0[4] = (low >= 16'd3794);
  assign g0[5] = (low >= 16'd3966);
  assign g0[6] = (low >= 16'd4020);
  assign g0[7] = (low >= 16'd4029);
  wire [7:0] h0 = {g0[7], g0[6:0] & ~g0[7:1]} & {8{s0}};
  wire [15:0] t0 = low + 16'd61514;
  wire s1 = (set == 2'd1);
  wire [24:0] g1;
  assign g1[0] = 1'b1;
  assign g1[1] = (low >= 16'd9041);
  assign g1[2] = (low >= 16'd18093);
  assign g1[3] = (low >= 16'd26583);
  assign g1[4] = (low >= 16'd34283);
  assign g1[5] = (low >= 16'd41089);
  assign g1[6] = (low >= 16'd46868);
  assign g1[7] = (low >= 16'd51638);
  assign g1[8] = (low >= 16'd55414);
  assign g1[9] = (low >= 16'd58353);
  assign g1[10] = (low >= 16'd60553);
  assign g1[11] = (low >= 16'd62143);
  assign g1[12] = (low >= 16'd63254);
  assign g1[13] = (low >= 16'd64010);
  assign g1[14] = (low >= 16'd64510);
  assign g1[15] = (low >= 16'd64824);
  assign g1[16] = (low >= 16'd65021);
  assign g1[17] = (low >= 16'd65136);
  assign g1[18] = (low >= 16'd65206);
  assign g1[19] = (low >= 16'd65243);
  assign g1[20] = (low >= 16'd65265);
  assign g1[21] = (low >= 16'd65277);
  assign g1[22] = (low >= 16'd65284);
  assign g1[23] = (low >= 16'd65287);
  assign g1[24] = (low >= 16'd65290);
  wire [24:0] h1 = {g1[24], g1[23:0] & ~g1[24:1]} & {25{s1}};
  wire [15:0] t1 = low + 16'd270;
  wire s2 = (set == 2'd2);
  wire [32:0] g2;
  assign g2[0] = 1'b1;
  assign g2[1] = (low >= 16'd7066);
  assign g2[2] = (low >= 16'd14214);
  assign g2[3] = (low >= 16'd21092);
  assign g2[4] = (low >= 16'd27587);
  assign g2[5] = (low >= 16'd33596);
  assign g2[6] = (low >= 16'd39044);
  assign g2[7] = (low >= 16'd43878);
  assign g2[8] = (low >= 16'd48078);
  assign g2[9] = (low >= 16'd51673);
  assign g2[10] = (low >= 16'd54663);
  assign g2[11] = (low >= 16'd57126);
  assign g2[12] = (low >= 16'd59115);
  assign g2[13] = (low >= 16'd60680);
  assign g2[14] = (low >= 16'd61890);
  assign g2[15] = (low >= 16'd62809);
  assign g2[16] = (low >= 16'd63488);
  assign g2[17] = (low >= 16'd63984);
  assign g2[18] = (low >= 16'd64339);
  assign g2[19] = (low >= 16'd64588);
  assign g2[20] = (low >= 16'd64761);
  assign g2[21] = (low >= 16'd64877);
  assign g2[22] = (low >= 16'd64953);
  assign g2[23] = (low >= 16'd65004);
  assign g2[24] = (low >= 16'd65035);
  assign g2[25] = (low >= 16'd65056);
  assign g2[26] = (low >= 16'd65068);
  assign g2[27] = (low >= 16'd65076);
  assign g2[28] = (low >= 16'd65081);
  assign g2[29] = (low >= 16'd65084);
  assign g2[30] = (low >= 16'd65086);
  assign g2[31] = (low >= 16'd65088);
  assign g2[32] = (low >= 16'd65090);
  wire [32:0] h2 = {g2[32], g2[31:0] & ~g2[32:1]} & {33{s2}};
  wire [15:0] t2 = low + 16'd478;
  assign freq = ({14{h0[0]}} & 14'd1425)
      | ({14{h0[1]}} & 14'd1181)
      | ({14{h0[2]}} & 14'd778)
      | ({14{h0[3]}} & 14'd410)
      | ({14{h0[4]}} & 14'd172)
      | ({14{h0[5]}} & 14'd54)
      | ({14{h0[6]}} & 14'd9)
      | {13'd0, h0[7]}
      | ({14{h1[0]}} & 14'd9041)
      | ({14{h1[1]}} & 14'd9052)
      | ({14{h1[2]}} & 14'd8490)
      | ({14{h1[3]}} & 14'd7700)
      | ({14{h1[4]}} & 14'd6806)
      | ({14{h1[5]}} & 14'd5779)
      | ({14{h1[6]}} & 14'd4770)
      | ({14{h1[7]}} & 14'd3776)
      | ({14{h1[8]}} & 14'd2939)
      | ({14{h1[9]}} & 14'd2200)
      | ({14{h1[10]}} & 14'd1590)
      | ({14{h1[11]}} & 14'd1111)
      | ({14{h1[12]}} & 14'd756)
      | ({14{h1[13]}} & 14'd500)
      | ({14{h1[14]}} & 14'd314)
      | ({14{h1[15]}} & 14'd197)
      | ({14{h1[16]}} & 14'd115)
      | ({14{h1[17]}} & 14'd70)
      | ({14{h1[18]}} & 14'd37)
      | ({14{h1[19]}} & 14'd22)
      | ({14{h1[20]}} & 14'd12)
      | ({14{h1[21]}} & 14'd7)
      | ({14{h1[22]}} & 14'd3)
      | ({14{h1[23]}} & 14'd3)
      | {13'd0, h1[24]}
      | ({14{h2[0]}} & 14'd7066)
      | ({14{h2[1]}} & 14'd7148)
      | ({14{h2[2]}} & 14'd6878)
      | ({14{h2[3]}} & 14'd6495)
      | ({14{h2[4]}} & 14'd6009)
      | ({14{h2[5]}} & 14'd5448)
      | ({14{h2[6]}} & 14'd4834)
      | ({14{h2[7]}} & 14'd4200)
      | ({14{h2[8]}} & 14'd3595)
      | ({14{h2[9]}} & 14'd2990)
      | ({14{h2[10]}} & 14'd2463)
      | ({14{h2[11]}} & 14'd1989)
      | ({14{h2[12]}} & 14'd1565)
      | ({14{h2[13]}} & 14'd1210)
      | ({14{h2[14]}} & 14'd919)
      | ({14{h2[15]}} & 14'd679)
      | ({14{h2[16]}} & 14'd496)
      | ({14{h2[17]}} & 14'd355)
      | ({14{h2[18]}} & 14'd249)
      | ({14{h2[19]}} & 14'd173)
      | ({14{h2[20]}} & 14'd116)
      | ({14{h2[21]}} & 14'd76)
      | ({14{h2[22]}} & 14'd51)
      | ({14{h2[23]}} & 14'd31)
      | ({14{h2[24]}} & 14'd21)
      | ({14{h2[25]}} & 14'd12)
      | ({14{h2[26]}} & 14'd8)
      | ({14{h2[27]}} & 14'd5)
      | ({14{h2[28]}} & 14'd3)
      | ({14{h2[29]}} & 14'd2)
      | ({14{h2[30]}} & 14'd2)
      | ({14{h2[31]}} & 14'd2)
      | {13'd0, h2[32]};
  assign start = ({16{h0[1]}} & 16'd1425)
      | ({16{h0[2]}} & 16'd2606)
      | ({16{h0[3]}} & 16'd3384)
      | ({16{h0[4]}} & 16'd3794)
      | ({16{h0[5]}} & 16'd3966)
      | ({16{h0[6]}} & 16'd4020)
      | ({16{h0[7]}} & low)
      | ({16{h1[1]}} & 16'd9041)
      | ({16{h1[2]}} & 16'd18093)
      | ({16{h1[3]}} & 16'd26583)
      | ({16{h1[4]}} & 16'd34283)
      | ({16{h1[5]}} & 16'd41089)
      | ({16{h1[6]}} & 16'd46868)
      | ({16{h1[7]}} & 16'd51638)
      | ({16{h1[8]}} & 16'd55414)
      | ({16{h1[9]}} & 16'd58353)
      | ({16{h1[10]}} & 16'd60553)
      | ({16{h1[11]}} & 16'd62143)
      | ({16{h1[12]}} & 16'd63254)
      | ({16{h1[13]}} & 16'd64010)
      | ({16{h1[14]}} & 16'd64510)
      | ({16{h1[15]}} & 16'd64824)
      | ({16{h1[16]}} & 16'd65021)
      | ({16{h1[17]}} & 16'd65136)
      | ({16{h1[18]}} & 16'd65206)
      | ({16{h1[19]}} & 16'd65243)
      | ({16{h1[20]}} & 16'd65265)
      | ({16{h1[21]}} & 16'd65277)
      | ({16{h1[22]}} & 16'd65284)
      | ({16{h1[23]}} & 16'd65287)
      | ({16{h1[24]}} & low)
      | ({16{h2[1]}} & 16'd7066)
      | ({16{h2[2]}} & 16'd14214)
      | ({16{h2[3]}} & 16'd21092)
      | ({16{h2[4]}} & 16'd27587)
      | ({16{h2[5]}} & 16'd33596)
      | ({16{h2[6]}} & 16'd39044)
      | ({16{h2[7]}} & 16'd43878)
      | ({16{h2[8]}} & 16'd48078)
      | ({16{h2[9]}} & 16'd51673)
      | ({16{h2[10]}} & 16'd54663)
      | ({16{h2[11]}} & 16'd57126)
      | ({16{h2[12]}} & 16'd59115)
      | ({16{h2[13]}} & 16'd60680)
      | ({16{h2[14]}} & 16'd61890)
      | ({16{h2[15]}} & 16'd62809)
      | ({16{h2[16]}} & 16'd63488)
      | ({16{h2[17]}} & 16'd63984)
      | ({16{h2[18]}} & 16'd64339)
      | ({16{h2[19]}} & 16'd64588)
      | ({16{h2[20]}} & 16'd64761)
      | ({16{h2[21]}} & 16'd64877)
      | ({16{h2[22]}} & 16'd64953)
      | ({16{h2[23]}} & 16'd65004)
      | ({16{h2[24]}} & 16'd65035)
      | ({16{h2[25]}} & 16'd65056)
      | ({16{h2[26]}} & 16'd65068)
      | ({16{h2[27]}} & 16'd65076)
      | ({16{h2[28]}} & 16'd65081)
      | ({16{h2[29]}} & 16'd65084)
      | ({16{h2[30]}} & 16'd65086)
      | ({16{h2[31]}} & 16'd65088)
      | ({16{h2[32]}} & low);
  assign sym = ({9{h0[1]}} & 9'd1)
      | ({9{h0[2]}} & 9'd2)
      | ({9{h0[3]}} & 9'd3)
      | ({9{h0[4]}} & 9'd4)
      | ({9{h0[5]}} & 9'd5)
      | ({9{h0[6]}} & 9'd6)
      | ({9{h0[7]}} & t0[8:0])
      | ({9{h1[1]}} & 9'd1)
      | ({9{h1[2]}} & 9'd2)
      | ({9{h1[3]}} & 9'd3)
      | ({9{h1[4]}} & 9'd4)
      | ({9{h1[5]}} & 9'd5)
      | ({9{h1[6]}} & 9'd6)
      | ({9{h1[7]}} & 9'd7)
      | ({9{h1[8]}} & 9'd8)
      | ({9{h1[9]}} & 9'd9)
      | ({9{h1[10]}} & 9'd10)
      | ({9{h1[11]}} & 9'd11)
      | ({9{h1[12]}} & 9'd12)
      | ({9{h1[13]}} & 9'd13)
      | ({9{h1[14]}} & 9'd14)
      | ({9{h1[15]}} & 9'd15)
      | ({9{h1[16]}} & 9'd16)
      | ({9{h1[17]}} & 9'd17)
      | ({9{h1[18]}} & 9'd18)
      | ({9{h1[19]}} & 9'd19)
      | ({9{h1[20]}} & 9'd20)
      | ({9{h1[21]}} & 9'd21)
      | ({9{h1[22]}} & 9'd22)
      | ({9{h1[23]}} & 9'd23)
      | ({9{h1[24]}} & t1[8:0])
      | ({9{h2[1]}} & 9'd1)
      | ({9{h2[2]}} & 9'd2)
      | ({9{h2[3]}} & 9'd3)
      | ({9{h2[4]}} & 9'd4)
      | ({9{h2[5]}} & 9'd5)
      | ({9{h2[6]}} & 9'd6)
      | ({9{h2[7]}} & 9'd7)
      | ({9{h2[8]}} & 9'd8)
      | ({9{h2[9]}} & 9'd9)
      | ({9{h2[10]}} & 9'd10)
      | ({9{h2[11]}} & 9'd11)
      | ({9{h2[12]}} & 9'd12)
      | ({9{h2[13]}} & 9'd13)
      | ({9{h2[14]}} & 9'd14)
      | ({9{h2[15]}} & 9'd15)
      | ({9{h2[16]}} & 9'd16)
      | ({9{h2[17]}} & 9'd17)
      | ({9{h2[18]}} & 9'd18)
      | ({9{h2[19]}} & 9'd19)
      | ({9{h2[20]}} & 9'd20)
      | ({9{h2[21]}} & 9'd21)
      | ({9{h2[22]}} & 9'd22)
      | ({9{h2[23]}} & 9'd23)
      | ({9{h2[24]}} & 9'd24)
      | ({9{h2[25]}} & 9'd25)
      | ({9{h2[26]}} & 9'd26)
      | ({9{h2[27]}} & 9'd27)
      | ({9{h2[28]}} & 9'd28)
      | ({9{h2[29]}} & 9'd29)
      | ({9{h2[30]}} & 9'd30)
      | ({9{h2[31]}} & 9'd31)
      | ({9{h2[32]}} & t2[8:0]);
endmodule

// Encoder entry of symbol high: frequency, start and the division constants: with L = bitlen(freq),
// sh = L - 1 and mu = floor(2^(S+1+L) / freq), S = 31 - scale_bits, the estimate
// (((2x) >> sh) * mu) >> (S+3) of floor(x / freq) is exact or one less for x < freq << S.
module yy_cunit_etab (
    input  wire [1:0]  set,
    input  wire [8:0]  high,
    output reg  [13:0] freq,
    output reg  [15:0] start,
    output reg  [3:0]  sh,
    output reg  [21:0] mu,
    output wire        bad        // high is not a symbol
);
  wire [8:0] nsym = (set == 2'd0) ? 9'd74 : (set == 2'd1) ? 9'd270 : 9'd478;
  assign bad = (high >= nsym);
  always @* begin
    case (set)
      2'd0: begin
        freq = 14'd1; start = 16'd4022 + {7'd0, high}; sh = 4'd0; mu = 22'd2097152;
        case (high)
          9'd0: begin freq = 14'd1425; start = 16'd0; sh = 4'd10; mu = 22'd1507006; end
          9'd1: begin freq = 14'd1181; start = 16'd1425; sh = 4'd10; mu = 22'd1818360; end
          9'd2: begin freq = 14'd778; start = 16'd2606; sh = 4'd9; mu = 22'd1380130; end
          9'd3: begin freq = 14'd410; start = 16'd3384; sh = 4'd8; mu = 22'd1309441; end
          9'd4: begin freq = 14'd172; start = 16'd3794; sh = 4'd7; mu = 22'd1560671; end
          9'd5: begin freq = 14'd54; start = 16'd3966; sh = 4'd5; mu = 22'd1242756; end
          9'd6: begin freq = 14'd9; start = 16'd4020; sh = 4'd3; mu = 22'd1864135; end
          default: ;
        endcase
      end
      2'd1: begin
        freq = 14'd1; start = 16'd65266 + {7'd0, high}; sh = 4'd0; mu = 22'd131072;
        case (high)
          9'd0: begin freq = 14'd9041; start = 16'd0; sh = 4'd13; mu = 22'd118763; end
          9'd1: begin freq = 14'd9052; start = 16'd9041; sh = 4'd13; mu = 22'd118619; end
          9'd2: begin freq = 14'd8490; start = 16'd18093; sh = 4'd13; mu = 22'd126471; end
          9'd3: begin freq = 14'd7700; start = 16'd26583; sh = 4'd12; mu = 22'd69723; end
          9'd4: begin freq = 14'd6806; start = 16'd34283; sh = 4'd12; mu = 22'd78882; end
          9'd5: begin freq = 14'd5779; start = 16'd41089; sh = 4'd12; mu = 22'd92900; end
          9'd6: begin freq = 14'd4770; start = 16'd46868; sh = 4'd12; mu = 22'd112551; end
          9'd7: begin freq = 14'd3776; start = 16'd51638; sh = 4'd11; mu = 22'd71089; end
          9'd8: begin freq = 14'd2939; start = 16'd55414; sh = 4'd11; mu = 22'd91335; end
          9'd9: begin freq = 14'd2200; start = 16'd58353; sh = 4'd11; mu = 22'd122016; end
          9'd10: begin freq = 14'd1590; start = 16'd60553; sh = 4'd10; mu = 22'd84413; end
          9'd11: begin freq = 14'd1111; start = 16'd62143; sh = 4'd10; mu = 22'd120808; end
          9'd12: begin freq = 14'd756; start = 16'd63254; sh = 4'd9; mu = 22'd88768; end
          9'd13: begin freq = 14'd500; start = 16'd64010; sh = 4'd8; mu = 22'd67108; end
          9'd14: begin freq = 14'd314; start = 16'd64510; sh = 4'd8; mu = 22'd106861; end
          9'd15: begin freq = 14'd197; start = 16'd64824; sh = 4'd7; mu = 22'd85163; end
          9'd16: begin freq = 14'd115; start = 16'd65021; sh = 4'd6; mu = 22'd72944; end
          9'd17: begin freq = 14'd70; start = 16'd65136; sh = 4'd6; mu = 22'd119837; end
          9'd18: begin freq = 14'd37; start = 16'd65206; sh = 4'd5; mu = 22'd113359; end
          9'd19: begin freq = 14'd22; start = 16'd65243; sh = 4'd4; mu = 22'd95325; end
          9'd20: begin freq = 14'd12; start = 16'd65265; sh = 4'd3; mu = 22'd87381; end
          9'd21: begin freq = 14'd7; start = 16'd65277; sh = 4'd2; mu = 22'd74898; end
          9'd22: begin freq = 14'd3; start = 16'd65284; sh = 4'd1; mu = 22'd87381; end
          9'd23: begin freq = 14'd3; start = 16'd65287; sh = 4'd1; mu = 22'd87381; end
          default: ;
        endcase
      end
      default: begin
        freq = 14'd1; start = 16'd65058 + {7'd0, high}; sh = 4'd0; mu = 22'd131072;
        case (high)
          9'd0: begin freq = 14'd7066; start = 16'd0; sh = 4'd12; mu = 22'd75979; end
          9'd1: begin freq = 14'd7148; start = 16'd7066; sh = 4'd12; mu = 22'd75107; end
          9'd2: begin freq = 14'd6878; start = 16'd14214; sh = 4'd12; mu = 22'd78056; end
          9'd3: begin freq = 14'd6495; start = 16'd21092; sh = 4'd12; mu = 22'd82659; end
          9'd4: begin freq = 14'd6009; start = 16'd27587; sh = 4'd12; mu = 22'd89344; end
          9'd5: begin freq = 14'd5448; start = 16'd33596; sh = 4'd12; mu = 22'd98544; end
          9'd6: begin freq = 14'd4834; start = 16'd39044; sh = 4'd12; mu = 22'd111061; end
          9'd7: begin freq = 14'd4200; start = 16'd43878; sh = 4'd12; mu = 22'd127826; end
          9'd8: begin freq = 14'd3595; start = 16'd48078; sh = 4'd11; mu = 22'd74669; end
          9'd9: begin freq = 14'd2990; start = 16'd51673; sh = 4'd11; mu = 22'd89777; end
          9'd10: begin freq = 14'd2463; start = 16'd54663; sh = 4'd11; mu = 22'd108987; end
          9'd11: begin freq = 14'd1989; start = 16'd57126; sh = 4'd10; mu = 22'd67480; end
          9'd12: begin freq = 14'd1565; start = 16'd59115; sh = 4'd10; mu = 22'd85762; end
          9'd13: begin freq = 14'd1210; start = 16'd60680; sh = 4'd10; mu = 22'd110923; end
          9'd14: begin freq = 14'd919; start = 16'd61890; sh = 4'd9; mu = 22'd73023; end
          9'd15: begin freq = 14'd679; start = 16'd62809; sh = 4'd9; mu = 22'd98834; end
          9'd16: begin freq = 14'd496; start = 16'd63488; sh = 4'd8; mu = 22'd67650; end
          9'd17: begin freq = 14'd355; start = 16'd63984; sh = 4'd8; mu = 22'd94519; end
          9'd18: begin freq = 14'd249; start = 16'd64339; sh = 4'd7; mu = 22'd67378; end
          9'd19: begin freq = 14'd173; start = 16'd64588; sh = 4'd7; mu = 22'd96978; end
          9'd20: begin freq = 14'd116; start = 16'd64761; sh = 4'd6; mu = 22'd72315; end
          9'd21: begin freq = 14'd76; start = 16'd64877; sh = 4'd6; mu = 22'd110376; end
          9'd22: begin freq = 14'd51; start = 16'd64953; sh = 4'd5; mu = 22'd82241; end
          9'd23: begin freq = 14'd31; start = 16'd65004; sh = 4'd4; mu = 22'd67650; end
          9'd24: begin freq = 14'd21; start = 16'd65035; sh = 4'd4; mu = 22'd99864; end
          9'd25: begin freq = 14'd12; start = 16'd65056; sh = 4'd3; mu = 22'd87381; end
          9'd26: begin freq = 14'd8; start = 16'd65068; sh = 4'd3; mu = 22'd131072; end
          9'd27: begin freq = 14'd5; start = 16'd65076; sh = 4'd2; mu = 22'd104857; end
          9'd28: begin freq = 14'd3; start = 16'd65081; sh = 4'd1; mu = 22'd87381; end
          9'd29: begin freq = 14'd2; start = 16'd65084; sh = 4'd1; mu = 22'd131072; end
          9'd30: begin freq = 14'd2; start = 16'd65086; sh = 4'd1; mu = 22'd131072; end
          9'd31: begin freq = 14'd2; start = 16'd65088; sh = 4'd1; mu = 22'd131072; end
          default: ;
        endcase
      end
    endcase
  end
endmodule
