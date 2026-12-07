// Generated from the reference poly.c/polar.c of each set. Do not edit.

// polar_llr_rom: folded |llr_table| ROM.  mag = M[f], corr = D[f] (two's complement, 4 bits);
// |llr_table[idx]| = M[f] - (idx > h ? D[f] : 0) with f = idx or q-1-idx.
module polar_llr_rom (
  input  logic [2:0]  set,
  input  logic [8:0]  f,
  output logic [54:0] mag,
  output logic [3:0]  corr
);
  always_comb begin
    mag = '0; corr = '0;
    case (set)
      3'd0: case (f)
        9'd0: begin mag = 55'h1005ed1ca4ca1; corr = 4'h0; end
        9'd1: begin mag = 55'h3011c755ee5e5; corr = 4'h1; end
        9'd2: begin mag = 55'h501da18f37f28; corr = 4'h0; end
        9'd3: begin mag = 55'h70297bc88186d; corr = 4'h0; end
        9'd4: begin mag = 55'h90355601cb1b0; corr = 4'h0; end
        9'd5: begin mag = 55'hb041303b14af3; corr = 4'h0; end
        9'd6: begin mag = 55'hd04d0a745e437; corr = 4'h0; end
        9'd7: begin mag = 55'hf058e4ada7d7a; corr = 4'h0; end
        9'd8: begin mag = 55'h11064bee6f16bd; corr = 4'h0; end
        9'd9: begin mag = 55'h1307099203b001; corr = 4'h0; end
        9'd10: begin mag = 55'h1507c735984945; corr = 4'h0; end
        9'd11: begin mag = 55'h170884d92ce288; corr = 4'h0; end
        9'd12: begin mag = 55'h1909427cc17bcc; corr = 4'h0; end
        9'd13: begin mag = 55'h1b0a002056150e; corr = 4'h0; end
        9'd14: begin mag = 55'h1d0abdc3eaae53; corr = 4'h0; end
        9'd15: begin mag = 55'h1f0b7b677f4795; corr = 4'h0; end
        9'd16: begin mag = 55'h210c390b13e0d8; corr = 4'h0; end
        9'd17: begin mag = 55'h230cf6aea87a1c; corr = 4'h0; end
        9'd18: begin mag = 55'h250db4523d1360; corr = 4'h0; end
        9'd19: begin mag = 55'h270e71f5d1aca4; corr = 4'h0; end
        9'd20: begin mag = 55'h290f2f996645e6; corr = 4'h0; end
        9'd21: begin mag = 55'h2b0fed3cfadf2a; corr = 4'h0; end
        9'd22: begin mag = 55'h2d10aae08f786e; corr = 4'h0; end
        9'd23: begin mag = 55'h2f1168842411b0; corr = 4'h0; end
        9'd24: begin mag = 55'h31122627b8aaf2; corr = 4'h0; end
        9'd25: begin mag = 55'h3312e3cb4d4438; corr = 4'h0; end
        9'd26: begin mag = 55'h3513a16ee1dd7a; corr = 4'h0; end
        9'd27: begin mag = 55'h37145f127676be; corr = 4'h0; end
        9'd28: begin mag = 55'h39151cb60b1004; corr = 4'h0; end
        9'd29: begin mag = 55'h3b15da599fa944; corr = 4'h0; end
        9'd30: begin mag = 55'h3d1697fd34428a; corr = 4'h0; end
        9'd31: begin mag = 55'h3f1755a0c8dbcc; corr = 4'h0; end
        9'd32: begin mag = 55'h411813445d7510; corr = 4'h0; end
        9'd33: begin mag = 55'h4318d0e7f20e54; corr = 4'h0; end
        9'd34: begin mag = 55'h45198e8b86a798; corr = 4'h0; end
        9'd35: begin mag = 55'h471a4c2f1b40d8; corr = 4'h0; end
        9'd36: begin mag = 55'h491b09d2afda1c; corr = 4'h0; end
        9'd37: begin mag = 55'h4b1bc776447364; corr = 4'h0; end
        9'd38: begin mag = 55'h4d1c8519d90ca4; corr = 4'h0; end
        9'd39: begin mag = 55'h4f1d42bd6da5e8; corr = 4'h0; end
        9'd40: begin mag = 55'h511e0061023f28; corr = 4'h0; end
        9'd41: begin mag = 55'h531ebe0496d868; corr = 4'h0; end
        9'd42: begin mag = 55'h551f7ba82b719c; corr = 4'h0; end
        9'd43: begin mag = 55'h5720394bc00a98; corr = 4'h0; end
        9'd44: begin mag = 55'h5920f6ef54a2bc; corr = 4'h0; end
        9'd45: begin mag = 55'h5b21b492e93788; corr = 4'h0; end
        9'd46: begin mag = 55'h5d2272367dbef4; corr = 4'h0; end
        9'd47: begin mag = 55'h5f232fda1210f4; corr = 4'h0; end
        9'd48: begin mag = 55'h6123ed7da58d50; corr = 4'h0; end
        9'd49: begin mag = 55'h6324ab2135b404; corr = 4'h0; end
        9'd50: begin mag = 55'h652568c4b8871c; corr = 4'h0; end
        9'd51: begin mag = 55'h672626680617ac; corr = 4'h0; end
        9'd52: begin mag = 55'h6926e40a7ece64; corr = 4'h0; end
        9'd53: begin mag = 55'h6b27a1a9a4ddd4; corr = 4'h0; end
        9'd54: begin mag = 55'h6d285f3b8350d0; corr = 4'h0; end
        9'd55: begin mag = 55'h6f291c984f54cc; corr = 4'h0; end
        9'd56: begin mag = 55'h7129d92101cb30; corr = 4'h0; end
        9'd57: begin mag = 55'h732a925a11880c; corr = 4'h0; end
        9'd58: begin mag = 55'h752b3e57d2638c; corr = 4'h0; end
        9'd59: begin mag = 55'h772bb5782f5f30; corr = 4'h0; end
        9'd60: begin mag = 55'h792b5990cbec2c; corr = 4'h0; end
        9'd61: begin mag = 55'h7b27b622e07378; corr = 4'h0; end
        9'd62: begin mag = 55'h7d1733c7588824; corr = 4'h0; end
        9'd63: begin mag = 55'h7ed6b768cd3c04; corr = 4'h0; end
        9'd64: begin mag = 55'h7ffffffffffffc; corr = 4'h0; end
        9'd65: begin mag = 55'h7ff9f1aa6a165c; corr = 4'h0; end
        9'd66: begin mag = 55'h7ec48c680b7f28; corr = 4'h0; end
        9'd67: begin mag = 55'h7cf8ec1b6af80c; corr = 4'h0; end
        9'd68: begin mag = 55'h7afd51cbc71020; corr = 4'h0; end
        9'd69: begin mag = 55'h78f4d88e86b598; corr = 4'h0; end
        9'd70: begin mag = 55'h76e917cabe555c; corr = 4'h0; end
        9'd71: begin mag = 55'h74dc83ff358674; corr = 4'h0; end
        9'd72: begin mag = 55'h72cfbb5648d7bc; corr = 4'h0; end
        9'd73: begin mag = 55'h70c2e5720d479c; corr = 4'h0; end
        9'd74: begin mag = 55'h6eb60c3e2efdfc; corr = 4'h0; end
        9'd75: begin mag = 55'h6ca932363726c8; corr = 4'h0; end
        9'd76: begin mag = 55'h6a9c57f92ce08c; corr = 4'h0; end
        9'd77: begin mag = 55'h688f7daedafddc; corr = 4'h0; end
        9'd78: begin mag = 55'h6682a3613673e8; corr = 4'h0; end
        9'd79: begin mag = 55'h6475c912bd1014; corr = 4'h0; end
        9'd80: begin mag = 55'h6268eec40e69c4; corr = 4'h0; end
        9'd81: begin mag = 55'h605c1475526fd0; corr = 4'h0; end
        9'd82: begin mag = 55'h5e4f3a26932030; corr = 4'h0; end
        9'd83: begin mag = 55'h5c425fd7d2fafc; corr = 4'h4; end
        9'd84: begin mag = 55'h5a35858912a04c; corr = 4'h0; end
        9'd85: begin mag = 55'h5828ab3a523844; corr = 4'h0; end
        9'd86: begin mag = 55'h561bd0eb91cce0; corr = 4'h0; end
        9'd87: begin mag = 55'h540ef69cd160a8; corr = 4'h0; end
        9'd88: begin mag = 55'h52021c4e10f434; corr = 4'h0; end
        9'd89: begin mag = 55'h4ff541ff5087b8; corr = 4'h0; end
        9'd90: begin mag = 55'h4de867b0901b38; corr = 4'h0; end
        9'd91: begin mag = 55'h4bdb8d61cfaeb8; corr = 4'h0; end
        9'd92: begin mag = 55'h49ceb3130f4238; corr = 4'h0; end
        9'd93: begin mag = 55'h47c1d8c44ed5b8; corr = 4'h0; end
        9'd94: begin mag = 55'h45b4fe758e6934; corr = 4'h0; end
        9'd95: begin mag = 55'h43a82426cdfcb0; corr = 4'h0; end
        9'd96: begin mag = 55'h419b49d80d9030; corr = 4'h0; end
        9'd97: begin mag = 55'h3f8e6f894d23ae; corr = 4'he; end
        9'd98: begin mag = 55'h3d81953a8cb72e; corr = 4'h0; end
        9'd99: begin mag = 55'h3b74baebcc4aac; corr = 4'h0; end
        9'd100: begin mag = 55'h3967e09d0bde2a; corr = 4'h0; end
        9'd101: begin mag = 55'h375b064e4b71aa; corr = 4'h0; end
        9'd102: begin mag = 55'h354e2bff8b0526; corr = 4'h0; end
        9'd103: begin mag = 55'h334151b0ca98a6; corr = 4'h0; end
        9'd104: begin mag = 55'h313477620a2c22; corr = 4'h0; end
        9'd105: begin mag = 55'h2f279d1349bfa2; corr = 4'h0; end
        9'd106: begin mag = 55'h2d1ac2c4895320; corr = 4'h0; end
        9'd107: begin mag = 55'h2b0de875c8e6a0; corr = 4'h0; end
        9'd108: begin mag = 55'h29010e27087a1e; corr = 4'h0; end
        9'd109: begin mag = 55'h26f433d8480d9c; corr = 4'h0; end
        9'd110: begin mag = 55'h24e7598987a11c; corr = 4'h0; end
        9'd111: begin mag = 55'h22da7f3ac7349a; corr = 4'h0; end
        9'd112: begin mag = 55'h20cda4ec06c81a; corr = 4'h0; end
        9'd113: begin mag = 55'h1ec0ca9d465b97; corr = 4'h0; end
        9'd114: begin mag = 55'h1cb3f04e85ef13; corr = 4'h0; end
        9'd115: begin mag = 55'h1aa715ffc58295; corr = 4'h0; end
        9'd116: begin mag = 55'h189a3bb1051611; corr = 4'h0; end
        9'd117: begin mag = 55'h168d616244a991; corr = 4'h0; end
        9'd118: begin mag = 55'h14808713843d10; corr = 4'h0; end
        9'd119: begin mag = 55'h1273acc4c3d08e; corr = 4'h0; end
        9'd120: begin mag = 55'h1066d27603640c; corr = 4'h0; end
        9'd121: begin mag = 55'he59f82742f78b; corr = 4'h0; end
        9'd122: begin mag = 55'hc4d1dd8828b0a; corr = 4'h0; end
        9'd123: begin mag = 55'ha404389c21e87; corr = 4'h0; end
        9'd124: begin mag = 55'h833693b01b206; corr = 4'h0; end
        9'd125: begin mag = 55'h6268eec414584; corr = 4'h0; end
        9'd126: begin mag = 55'h419b49d80d904; corr = 4'h0; end
        9'd127: begin mag = 55'h20cda4ec06c82; corr = 4'h0; end
        9'd128: begin mag = 55'h0; corr = 4'h0; end
        default: ;
      endcase
      3'd1: case (f)
        9'd0: begin mag = 55'h100c7784dee02; corr = 4'h0; end
        9'd1: begin mag = 55'h3025668e9ca03; corr = 4'h0; end
        9'd2: begin mag = 55'h503e55985a606; corr = 4'h0; end
        9'd3: begin mag = 55'h705744a218209; corr = 4'h0; end
        9'd4: begin mag = 55'h907033abd5e0a; corr = 4'h0; end
        9'd5: begin mag = 55'hb08922b593a0d; corr = 4'h0; end
        9'd6: begin mag = 55'hd0a211bf5160f; corr = 4'h0; end
        9'd7: begin mag = 55'hf0bb00c90f212; corr = 4'h0; end
        9'd8: begin mag = 55'h110d3efd2cce14; corr = 4'h0; end
        9'd9: begin mag = 55'h130ecdedc8aa15; corr = 4'h0; end
        9'd10: begin mag = 55'h15105cde648618; corr = 4'h0; end
        9'd11: begin mag = 55'h1711ebcf00621b; corr = 4'h0; end
        9'd12: begin mag = 55'h19137abf9c3e1c; corr = 4'h0; end
        9'd13: begin mag = 55'h1b1509b0381a1f; corr = 4'h0; end
        9'd14: begin mag = 55'h1d1698a0d3f622; corr = 4'h0; end
        9'd15: begin mag = 55'h1f1827916fd223; corr = 4'hf; end
        9'd16: begin mag = 55'h2119b6820bae26; corr = 4'h0; end
        9'd17: begin mag = 55'h231b4572a78a28; corr = 4'h0; end
        9'd18: begin mag = 55'h251cd46343662a; corr = 4'h0; end
        9'd19: begin mag = 55'h271e6353df422c; corr = 4'h0; end
        9'd20: begin mag = 55'h291ff2447b1e2e; corr = 4'h0; end
        9'd21: begin mag = 55'h2b21813516fa30; corr = 4'h0; end
        9'd22: begin mag = 55'h2d231025b2d634; corr = 4'h0; end
        9'd23: begin mag = 55'h2f249f164eb236; corr = 4'h0; end
        9'd24: begin mag = 55'h31262e06ea8e38; corr = 4'h0; end
        9'd25: begin mag = 55'h3327bcf7866a3a; corr = 4'h0; end
        9'd26: begin mag = 55'h35294be822463c; corr = 4'h0; end
        9'd27: begin mag = 55'h372adad8be223e; corr = 4'h0; end
        9'd28: begin mag = 55'h392c69c959fe42; corr = 4'h0; end
        9'd29: begin mag = 55'h3b2df8b9f5da44; corr = 4'h0; end
        9'd30: begin mag = 55'h3d2f87aa91b648; corr = 4'h0; end
        9'd31: begin mag = 55'h3f31169b2d9248; corr = 4'h0; end
        9'd32: begin mag = 55'h4132a58bc96e4c; corr = 4'h0; end
        9'd33: begin mag = 55'h4334347c654a4c; corr = 4'h0; end
        9'd34: begin mag = 55'h4535c36d012650; corr = 4'h0; end
        9'd35: begin mag = 55'h4737525d9d0254; corr = 4'h0; end
        9'd36: begin mag = 55'h4938e14e38de54; corr = 4'h0; end
        9'd37: begin mag = 55'h4b3a703ed4ba54; corr = 4'h0; end
        9'd38: begin mag = 55'h4d3bff2f709654; corr = 4'h0; end
        9'd39: begin mag = 55'h4f3d8e200c724c; corr = 4'h0; end
        9'd40: begin mag = 55'h513f1d10a84e2c; corr = 4'h0; end
        9'd41: begin mag = 55'h5340ac014429c0; corr = 4'h0; end
        9'd42: begin mag = 55'h55423af1e00430; corr = 4'h0; end
        9'd43: begin mag = 55'h5743c9e27bdac0; corr = 4'h0; end
        9'd44: begin mag = 55'h594558d317a3bc; corr = 4'h0; end
        9'd45: begin mag = 55'h5b46e7c3b33d5c; corr = 4'h0; end
        9'd46: begin mag = 55'h5d4876b44e31b0; corr = 4'h0; end
        9'd47: begin mag = 55'h5f4a05a4e6e540; corr = 4'h0; end
        9'd48: begin mag = 55'h614b949577bc20; corr = 4'h0; end
        9'd49: begin mag = 55'h634d2385ed2384; corr = 4'h0; end
        9'd50: begin mag = 55'h654eb27602cde4; corr = 4'h0; end
        9'd51: begin mag = 55'h67504164ca61d4; corr = 4'h0; end
        9'd52: begin mag = 55'h6951d04f0421ec; corr = 4'h0; end
        9'd53: begin mag = 55'h6b535f2959a05c; corr = 4'h0; end
        9'd54: begin mag = 55'h6d54edcc3a9970; corr = 4'h0; end
        9'd55: begin mag = 55'h6f567bad97c570; corr = 4'h0; end
        9'd56: begin mag = 55'h715806ebadf260; corr = 4'h0; end
        9'd57: begin mag = 55'h735988f571dfe8; corr = 4'h0; end
        9'd58: begin mag = 55'h755aeae20f3450; corr = 4'h0; end
        9'd59: begin mag = 55'h775bdccfc20e84; corr = 4'h0; end
        9'd60: begin mag = 55'h795b48c07b8d30; corr = 4'h0; end
        9'd61: begin mag = 55'h7b556dd312d118; corr = 4'h0; end
        9'd62: begin mag = 55'h7d3d9f78bbad84; corr = 4'h0; end
        9'd63: begin mag = 55'h7eec478fe35384; corr = 4'h0; end
        9'd64: begin mag = 55'h7fffffffffffdc; corr = 4'h0; end
        9'd65: begin mag = 55'h7ff9ef31914ee4; corr = 4'h0; end
        9'd66: begin mag = 55'h7eda15249740a0; corr = 4'h0; end
        9'd67: begin mag = 55'h7d1f4b709238b8; corr = 4'h0; end
        9'd68: begin mag = 55'h7b2af82e0bfa5c; corr = 4'h0; end
        9'd69: begin mag = 55'h7924b17e97548c; corr = 4'h0; end
        9'd70: begin mag = 55'h771923f10073f4; corr = 4'h0; end
        9'd71: begin mag = 55'h750c10667037d4; corr = 4'h0; end
        9'd72: begin mag = 55'h72fe8cdcf5817c; corr = 4'h0; end
        9'd73: begin mag = 55'h70f0e936543208; corr = 4'h0; end
        9'd74: begin mag = 55'h6ee33c5b60a330; corr = 4'h4; end
        9'd75: begin mag = 55'h6cd58cdd261540; corr = 4'h0; end
        9'd76: begin mag = 55'h6ac7dc9d67ba40; corr = 4'h0; end
        9'd77: begin mag = 55'h68ba2c2634d9e4; corr = 4'h0; end
        9'd78: begin mag = 55'h66ac7b9f1db7e8; corr = 4'h0; end
        9'd79: begin mag = 55'h649ecb1378c204; corr = 4'h0; end
        9'd80: begin mag = 55'h62911a8685b5bc; corr = 4'h0; end
        9'd81: begin mag = 55'h608369f932ec6c; corr = 4'h0; end
        9'd82: begin mag = 55'h5e75b96bc4b3a0; corr = 4'h0; end
        9'd83: begin mag = 55'h5c6808de4e9e24; corr = 4'h0; end
        9'd84: begin mag = 55'h5a5a5850d647e0; corr = 4'h0; end
        9'd85: begin mag = 55'h584ca7c35d4c58; corr = 4'h0; end
        9'd86: begin mag = 55'h563ef735e4216c; corr = 4'h0; end
        9'd87: begin mag = 55'h543146a86ae8f8; corr = 4'h0; end
        9'd88: begin mag = 55'h5223961af1ac94; corr = 4'h0; end
        9'd89: begin mag = 55'h5015e58d786f18; corr = 4'h0; end
        9'd90: begin mag = 55'h4e0834ffff3150; corr = 4'h0; end
        9'd91: begin mag = 55'h4bfa847285f36c; corr = 4'h0; end
        9'd92: begin mag = 55'h49ecd3e50cb57c; corr = 4'h0; end
        9'd93: begin mag = 55'h47df2357937794; corr = 4'h0; end
        9'd94: begin mag = 55'h45d172ca1a39a4; corr = 4'h0; end
        9'd95: begin mag = 55'h43c3c23ca0fbb4; corr = 4'h0; end
        9'd96: begin mag = 55'h41b611af27bdc4; corr = 4'h0; end
        9'd97: begin mag = 55'h3fa86121ae7fda; corr = 4'h0; end
        9'd98: begin mag = 55'h3d9ab0943541ea; corr = 4'h0; end
        9'd99: begin mag = 55'h3b8d0006bc03fe; corr = 4'h2; end
        9'd100: begin mag = 55'h397f4f7942c60e; corr = 4'h0; end
        9'd101: begin mag = 55'h37719eebc98820; corr = 4'h0; end
        9'd102: begin mag = 55'h3563ee5e504a32; corr = 4'h0; end
        9'd103: begin mag = 55'h33563dd0d70c42; corr = 4'h0; end
        9'd104: begin mag = 55'h31488d435dce56; corr = 4'h0; end
        9'd105: begin mag = 55'h2f3adcb5e49064; corr = 4'h0; end
        9'd106: begin mag = 55'h2d2d2c286b527a; corr = 4'h0; end
        9'd107: begin mag = 55'h2b1f7b9af2148a; corr = 4'h0; end
        9'd108: begin mag = 55'h2911cb0d78d69c; corr = 4'h0; end
        9'd109: begin mag = 55'h27041a7fff98ac; corr = 4'h0; end
        9'd110: begin mag = 55'h24f669f2865abe; corr = 4'h0; end
        9'd111: begin mag = 55'h22e8b9650d1cd0; corr = 4'h0; end
        9'd112: begin mag = 55'h20db08d793dee4; corr = 4'h0; end
        9'd113: begin mag = 55'h1ecd584a1aa0f5; corr = 4'h0; end
        9'd114: begin mag = 55'h1cbfa7bca16307; corr = 4'h0; end
        9'd115: begin mag = 55'h1ab1f72f282517; corr = 4'h0; end
        9'd116: begin mag = 55'h18a446a1aee72a; corr = 4'h0; end
        9'd117: begin mag = 55'h1696961435a93b; corr = 4'h0; end
        9'd118: begin mag = 55'h1488e586bc6b4f; corr = 4'h0; end
        9'd119: begin mag = 55'h127b34f9432d60; corr = 4'h0; end
        9'd120: begin mag = 55'h106d846bc9ef71; corr = 4'h0; end
        9'd121: begin mag = 55'he5fd3de50b184; corr = 4'h0; end
        9'd122: begin mag = 55'hc522350d77396; corr = 4'h0; end
        9'd123: begin mag = 55'ha4472c35e35a8; corr = 4'h0; end
        9'd124: begin mag = 55'h836c235e4f7b8; corr = 4'h0; end
        9'd125: begin mag = 55'h62911a86bb9ca; corr = 4'h0; end
        9'd126: begin mag = 55'h41b611af27bdc; corr = 4'h0; end
        9'd127: begin mag = 55'h20db08d793dee; corr = 4'h0; end
        9'd128: begin mag = 55'h0; corr = 4'h0; end
        default: ;
      endcase
      3'd2: case (f)
        9'd0: begin mag = 55'h8051e28dcea7; corr = 4'h0; end
        9'd1: begin mag = 55'h180f5a7a96bf2; corr = 4'h0; end
        9'd2: begin mag = 55'h281996cc50940; corr = 4'h0; end
        9'd3: begin mag = 55'h3823d31e0a68c; corr = 4'h0; end
        9'd4: begin mag = 55'h482e0f6fc43d9; corr = 4'h0; end
        9'd5: begin mag = 55'h58384bc17e125; corr = 4'h0; end
        9'd6: begin mag = 55'h6842881337e72; corr = 4'h0; end
        9'd7: begin mag = 55'h784cc464f1bbf; corr = 4'h0; end
        9'd8: begin mag = 55'h885700b6ab90c; corr = 4'h0; end
        9'd9: begin mag = 55'h98613d0865658; corr = 4'h0; end
        9'd10: begin mag = 55'ha86b795a1f3a5; corr = 4'h0; end
        9'd11: begin mag = 55'hb875b5abd90f1; corr = 4'h0; end
        9'd12: begin mag = 55'hc87ff1fd92e3e; corr = 4'h0; end
        9'd13: begin mag = 55'hd88a2e4f4cb8a; corr = 4'h0; end
        9'd14: begin mag = 55'he8946aa1068d7; corr = 4'h0; end
        9'd15: begin mag = 55'hf89ea6f2c0624; corr = 4'h0; end
        9'd16: begin mag = 55'h108a8e3447a370; corr = 4'h0; end
        9'd17: begin mag = 55'h118b31f96340bd; corr = 4'h0; end
        9'd18: begin mag = 55'h128bd5be7ede0a; corr = 4'h0; end
        9'd19: begin mag = 55'h138c79839a7b55; corr = 4'h0; end
        9'd20: begin mag = 55'h148d1d48b618a2; corr = 4'h0; end
        9'd21: begin mag = 55'h158dc10dd1b5ef; corr = 4'h0; end
        9'd22: begin mag = 55'h168e64d2ed533b; corr = 4'h0; end
        9'd23: begin mag = 55'h178f089808f089; corr = 4'h1; end
        9'd24: begin mag = 55'h188fac5d248dd4; corr = 4'h0; end
        9'd25: begin mag = 55'h19905022402b22; corr = 4'h0; end
        9'd26: begin mag = 55'h1a90f3e75bc86d; corr = 4'h0; end
        9'd27: begin mag = 55'h1b9197ac7765bb; corr = 4'h0; end
        9'd28: begin mag = 55'h1c923b71930308; corr = 4'h0; end
        9'd29: begin mag = 55'h1d92df36aea053; corr = 4'h0; end
        9'd30: begin mag = 55'h1e9382fbca3da1; corr = 4'h0; end
        9'd31: begin mag = 55'h1f9426c0e5daee; corr = 4'h2; end
        9'd32: begin mag = 55'h2094ca8601783a; corr = 4'h0; end
        9'd33: begin mag = 55'h21956e4b1d1586; corr = 4'h0; end
        9'd34: begin mag = 55'h2296121038b2d4; corr = 4'h0; end
        9'd35: begin mag = 55'h2396b5d5545020; corr = 4'h0; end
        9'd36: begin mag = 55'h2497599a6fed6c; corr = 4'h0; end
        9'd37: begin mag = 55'h2597fd5f8b8ab8; corr = 4'h0; end
        9'd38: begin mag = 55'h2698a124a72804; corr = 4'h0; end
        9'd39: begin mag = 55'h279944e9c2c550; corr = 4'h0; end
        9'd40: begin mag = 55'h2899e8aede6296; corr = 4'h0; end
        9'd41: begin mag = 55'h299a8c73f9ffd0; corr = 4'h0; end
        9'd42: begin mag = 55'h2a9b3039159cd0; corr = 4'h0; end
        9'd43: begin mag = 55'h2b9bd3fe31390c; corr = 4'h0; end
        9'd44: begin mag = 55'h2c9c77c34cd27a; corr = 4'h0; end
        9'd45: begin mag = 55'h2d9d1b886861a6; corr = 4'h0; end
        9'd46: begin mag = 55'h2e9dbf4d83cb7a; corr = 4'h0; end
        9'd47: begin mag = 55'h2f9e63129ead54; corr = 4'h0; end
        9'd48: begin mag = 55'h309f06d7b79fd4; corr = 4'h0; end
        9'd49: begin mag = 55'h319faa9cc985fc; corr = 4'h0; end
        9'd50: begin mag = 55'h32a04e61c1bfac; corr = 4'h0; end
        9'd51: begin mag = 55'h33a0f2265c74a0; corr = 4'h0; end
        9'd52: begin mag = 55'h34a195e9a283a0; corr = 4'h0; end
        9'd53: begin mag = 55'h35a239a80fbc34; corr = 4'h0; end
        9'd54: begin mag = 55'h36a2dd54d51ce6; corr = 4'h0; end
        9'd55: begin mag = 55'h37a380c14aa80a; corr = 4'h0; end
        9'd56: begin mag = 55'h38a423437e01a6; corr = 4'h0; end
        9'd57: begin mag = 55'h39a4c2706b3598; corr = 4'h0; end
        9'd58: begin mag = 55'h3aa55579a3b26e; corr = 4'h0; end
        9'd59: begin mag = 55'h3ba5bc503f51ec; corr = 4'h0; end
        9'd60: begin mag = 55'h3ca582709f5072; corr = 4'h0; end
        9'd61: begin mag = 55'h3da302df07e642; corr = 4'h0; end
        9'd62: begin mag = 55'h3e986c5b4ab534; corr = 4'h0; end
        9'd63: begin mag = 55'h3f72a14077cc56; corr = 4'h0; end
        9'd64: begin mag = 55'h3fffffffffffec; corr = 4'h0; end
        9'd65: begin mag = 55'h3ffcf804ba2156; corr = 4'h0; end
        9'd66: begin mag = 55'h3f69894ea6309a; corr = 4'h0; end
        9'd67: begin mag = 55'h3e894472ed5c4a; corr = 4'h0; end
        9'd68: begin mag = 55'h3d8dcb001ed030; corr = 4'h0; end
        9'd69: begin mag = 55'h3c8a3a9b2a7d34; corr = 4'h0; end
        9'd70: begin mag = 55'h3b8464843ec188; corr = 4'h0; end
        9'd71: begin mag = 55'h3a7dedb71764dc; corr = 4'h0; end
        9'd72: begin mag = 55'h39774ab7532ade; corr = 4'h0; end
        9'd73: begin mag = 55'h38709b93da39bc; corr = 4'h0; end
        9'd74: begin mag = 55'h3769e91b1b22f8; corr = 4'h0; end
        9'd75: begin mag = 55'h366335b819daae; corr = 4'h0; end
        9'd76: begin mag = 55'h355c8214c8bcd0; corr = 4'h0; end
        9'd77: begin mag = 55'h3455ce5fcfc712; corr = 4'h0; end
        9'd78: begin mag = 55'h334f1aa5fdfae8; corr = 4'h0; end
        9'd79: begin mag = 55'h324866ead788c8; corr = 4'h0; end
        9'd80: begin mag = 55'h3141b32f5391f0; corr = 4'h0; end
        9'd81: begin mag = 55'h303aff73b5ee9e; corr = 4'h0; end
        9'd82: begin mag = 55'h2f344bb8113ef4; corr = 4'h0; end
        9'd83: begin mag = 55'h2e2d97fc6a9ff0; corr = 4'h0; end
        9'd84: begin mag = 55'h2d26e440c378f0; corr = 4'h0; end
        9'd85: begin mag = 55'h2c2030851c2c9a; corr = 4'h0; end
        9'd86: begin mag = 55'h2b197cc974d604; corr = 4'h0; end
        9'd87: begin mag = 55'h2a12c90dcd7c9e; corr = 4'h0; end
        9'd88: begin mag = 55'h290c1552262272; corr = 4'h0; end
        9'd89: begin mag = 55'h280561967ec80e; corr = 4'h0; end
        9'd90: begin mag = 55'h26feaddad76d9c; corr = 4'h0; end
        9'd91: begin mag = 55'h25f7fa1f301328; corr = 4'h0; end
        9'd92: begin mag = 55'h24f1466388b8b4; corr = 4'h0; end
        9'd93: begin mag = 55'h23ea92a7e15e3c; corr = 4'h0; end
        9'd94: begin mag = 55'h22e3deec3a03c4; corr = 4'h0; end
        9'd95: begin mag = 55'h21dd2b3092a950; corr = 4'h0; end
        9'd96: begin mag = 55'h20d67774eb4ed8; corr = 4'h0; end
        9'd97: begin mag = 55'h1fcfc3b943f460; corr = 4'h0; end
        9'd98: begin mag = 55'h1ec90ffd9c99eb; corr = 4'h0; end
        9'd99: begin mag = 55'h1dc25c41f53f73; corr = 4'h0; end
        9'd100: begin mag = 55'h1cbba8864de4fc; corr = 4'h0; end
        9'd101: begin mag = 55'h1bb4f4caa68a86; corr = 4'h0; end
        9'd102: begin mag = 55'h1aae410eff300f; corr = 4'h0; end
        9'd103: begin mag = 55'h19a78d5357d599; corr = 4'h0; end
        9'd104: begin mag = 55'h18a0d997b07b21; corr = 4'h0; end
        9'd105: begin mag = 55'h179a25dc0920ab; corr = 4'h0; end
        9'd106: begin mag = 55'h1693722061c634; corr = 4'h0; end
        9'd107: begin mag = 55'h158cbe64ba6bbd; corr = 4'h0; end
        9'd108: begin mag = 55'h14860aa9131147; corr = 4'h0; end
        9'd109: begin mag = 55'h137f56ed6bb6cf; corr = 4'h0; end
        9'd110: begin mag = 55'h1278a331c45c59; corr = 4'h0; end
        9'd111: begin mag = 55'h1171ef761d01e3; corr = 4'h0; end
        9'd112: begin mag = 55'h106b3bba75a76c; corr = 4'h0; end
        9'd113: begin mag = 55'hf6487fece4cf5; corr = 4'hf; end
        9'd114: begin mag = 55'he5dd44326f27f; corr = 4'h0; end
        9'd115: begin mag = 55'hd5720877f9808; corr = 4'h0; end
        9'd116: begin mag = 55'hc506ccbd83d91; corr = 4'h0; end
        9'd117: begin mag = 55'hb49b91030e31a; corr = 4'h0; end
        9'd118: begin mag = 55'ha4305548988a4; corr = 4'h0; end
        9'd119: begin mag = 55'h93c5198e22e2d; corr = 4'h0; end
        9'd120: begin mag = 55'h8359ddd3ad3b7; corr = 4'h0; end
        9'd121: begin mag = 55'h72eea2193793f; corr = 4'h0; end
        9'd122: begin mag = 55'h6283665ec1ec9; corr = 4'h0; end
        9'd123: begin mag = 55'h52182aa44c451; corr = 4'h0; end
        9'd124: begin mag = 55'h41aceee9d69db; corr = 4'h0; end
        9'd125: begin mag = 55'h3141b32f60f64; corr = 4'h0; end
        9'd126: begin mag = 55'h20d67774eb4ee; corr = 4'h0; end
        9'd127: begin mag = 55'h106b3bba75a77; corr = 4'h1; end
        9'd128: begin mag = 55'h0; corr = 4'h0; end
        default: ;
      endcase
      3'd3: case (f)
        9'd0: begin mag = 55'h400f6528c1df; corr = 4'h0; end
        9'd1: begin mag = 55'hc02e2f7a459d; corr = 4'h0; end
        9'd2: begin mag = 55'h1404cf9cbc95b; corr = 4'h0; end
        9'd3: begin mag = 55'h1c06bc41d4d19; corr = 4'h0; end
        9'd4: begin mag = 55'h2408a8e6ed0d8; corr = 4'h0; end
        9'd5: begin mag = 55'h2c0a958c05495; corr = 4'h0; end
        9'd6: begin mag = 55'h340c82311d854; corr = 4'h0; end
        9'd7: begin mag = 55'h3c0e6ed635c12; corr = 4'h0; end
        9'd8: begin mag = 55'h44105b7b4dfd0; corr = 4'h0; end
        9'd9: begin mag = 55'h4c1248206638e; corr = 4'h0; end
        9'd10: begin mag = 55'h541434c57e74c; corr = 4'h0; end
        9'd11: begin mag = 55'h5c16216a96b0a; corr = 4'h0; end
        9'd12: begin mag = 55'h64180e0faeec8; corr = 4'h0; end
        9'd13: begin mag = 55'h6c19fab4c7286; corr = 4'h0; end
        9'd14: begin mag = 55'h741be759df644; corr = 4'h0; end
        9'd15: begin mag = 55'h7c1dd3fef7a02; corr = 4'h0; end
        9'd16: begin mag = 55'h841fc0a40fdc0; corr = 4'h0; end
        9'd17: begin mag = 55'h8c21ad492817e; corr = 4'h0; end
        9'd18: begin mag = 55'h942399ee4053d; corr = 4'h0; end
        9'd19: begin mag = 55'h9c258693588fa; corr = 4'h0; end
        9'd20: begin mag = 55'ha427733870cb8; corr = 4'h0; end
        9'd21: begin mag = 55'hac295fdd89077; corr = 4'h0; end
        9'd22: begin mag = 55'hb42b4c82a1434; corr = 4'h0; end
        9'd23: begin mag = 55'hbc2d3927b97f3; corr = 4'h0; end
        9'd24: begin mag = 55'hc42f25ccd1bb1; corr = 4'h0; end
        9'd25: begin mag = 55'hcc311271e9f6f; corr = 4'h0; end
        9'd26: begin mag = 55'hd432ff170232d; corr = 4'h0; end
        9'd27: begin mag = 55'hdc34ebbc1a6eb; corr = 4'h0; end
        9'd28: begin mag = 55'he436d86132aa9; corr = 4'h0; end
        9'd29: begin mag = 55'hec38c5064ae67; corr = 4'h0; end
        9'd30: begin mag = 55'hf43ab1ab63225; corr = 4'h0; end
        9'd31: begin mag = 55'hfc3c9e507b5e3; corr = 4'h0; end
        9'd32: begin mag = 55'h1043e8af5939a1; corr = 4'h0; end
        9'd33: begin mag = 55'h10c40779aabd5f; corr = 4'h0; end
        9'd34: begin mag = 55'h11442643fc411d; corr = 4'h0; end
        9'd35: begin mag = 55'h11c4450e4dc4db; corr = 4'h0; end
        9'd36: begin mag = 55'h124463d89f4899; corr = 4'h0; end
        9'd37: begin mag = 55'h12c482a2f0cc57; corr = 4'h0; end
        9'd38: begin mag = 55'h1344a16d425015; corr = 4'h0; end
        9'd39: begin mag = 55'h13c4c03793d3d3; corr = 4'h0; end
        9'd40: begin mag = 55'h1444df01e55791; corr = 4'h0; end
        9'd41: begin mag = 55'h14c4fdcc36db4f; corr = 4'h0; end
        9'd42: begin mag = 55'h15451c96885f0c; corr = 4'h0; end
        9'd43: begin mag = 55'h15c53b60d9e2c4; corr = 4'h0; end
        9'd44: begin mag = 55'h16455a2b2b6669; corr = 4'h0; end
        9'd45: begin mag = 55'h16c578f57ce9be; corr = 4'h0; end
        9'd46: begin mag = 55'h174597bfce6bc1; corr = 4'h0; end
        9'd47: begin mag = 55'h17c5b68a1fe83a; corr = 4'h0; end
        9'd48: begin mag = 55'h1845d554714d73; corr = 4'h0; end
        9'd49: begin mag = 55'h18c5f41ec250ee; corr = 4'h0; end
        9'd50: begin mag = 55'h194612e911b9b8; corr = 4'h0; end
        9'd51: begin mag = 55'h19c631b35a64c8; corr = 4'h0; end
        9'd52: begin mag = 55'h1a46507d86bc5c; corr = 4'h0; end
        9'd53: begin mag = 55'h1ac66f473c0d41; corr = 4'h0; end
        9'd54: begin mag = 55'h1b468e0efd38a8; corr = 4'h0; end
        9'd55: begin mag = 55'h1bc6acce88c7fc; corr = 4'h0; end
        9'd56: begin mag = 55'h1c46cb6b956bf9; corr = 4'h0; end
        9'd57: begin mag = 55'h1cc6e977af12fd; corr = 4'h0; end
        9'd58: begin mag = 55'h1d470522bd8ed0; corr = 4'h0; end
        9'd59: begin mag = 55'h1dc716cf284d5e; corr = 4'h0; end
        9'd60: begin mag = 55'h1e46fe86018e7e; corr = 4'h0; end
        9'd61: begin mag = 55'h1ec636995c67a0; corr = 4'h0; end
        9'd62: begin mag = 55'h1f42985151033c; corr = 4'h0; end
        9'd63: begin mag = 55'h1fb3ccedc42076; corr = 4'h0; end
        9'd64: begin mag = 55'h1ffffffffffff7; corr = 4'h0; end
        9'd65: begin mag = 55'h1ffe7c9cdac0ee; corr = 4'h0; end
        9'd66: begin mag = 55'h1faf42c454635b; corr = 4'h0; end
        9'd67: begin mag = 55'h1f3b076196c80d; corr = 4'h0; end
        9'd68: begin mag = 55'h1ebb9ee357ae5f; corr = 4'h0; end
        9'd69: begin mag = 55'h1e396009b2572a; corr = 4'h0; end
        9'd70: begin mag = 55'h1db6718c8e97f8; corr = 4'h0; end
        9'd71: begin mag = 55'h1d335919d95b57; corr = 4'h0; end
        9'd72: begin mag = 55'h1cb036a8806171; corr = 4'h0; end
        9'd73: begin mag = 55'h1c2d11d61c3c5b; corr = 4'h0; end
        9'd74: begin mag = 55'h1ba9ec72c51a4b; corr = 4'h0; end
        9'd75: begin mag = 55'h1b26c6ecef0ce5; corr = 4'h0; end
        9'd76: begin mag = 55'h1aa3a15ee3636b; corr = 4'h0; end
        9'd77: begin mag = 55'h1a207bcee39473; corr = 4'h0; end
        9'd78: begin mag = 55'h199d563e6cbecd; corr = 4'h0; end
        9'd79: begin mag = 55'h191a30add995aa; corr = 4'h0; end
        9'd80: begin mag = 55'h18970b1d3faecf; corr = 4'h0; end
        9'd81: begin mag = 55'h1813e58ca42d40; corr = 4'h0; end
        9'd82: begin mag = 55'h1790bffc0849f6; corr = 4'h0; end
        9'd83: begin mag = 55'h170d9a6b6c4f69; corr = 4'h0; end
        9'd84: begin mag = 55'h168a74dad04f54; corr = 4'h0; end
        9'd85: begin mag = 55'h16074f4a344dec; corr = 4'h0; end
        9'd86: begin mag = 55'h158429b9984c34; corr = 4'h0; end
        9'd87: begin mag = 55'h15010428fc4a69; corr = 4'h0; end
        9'd88: begin mag = 55'h147dde9860489a; corr = 4'h0; end
        9'd89: begin mag = 55'h13fab907c446ca; corr = 4'h0; end
        9'd90: begin mag = 55'h137793772844f9; corr = 4'h0; end
        9'd91: begin mag = 55'h12f46de68c4328; corr = 4'h0; end
        9'd92: begin mag = 55'h12714855f04158; corr = 4'h0; end
        9'd93: begin mag = 55'h11ee22c5543f87; corr = 4'h0; end
        9'd94: begin mag = 55'h116afd34b83db7; corr = 4'h0; end
        9'd95: begin mag = 55'h10e7d7a41c3be6; corr = 4'h0; end
        9'd96: begin mag = 55'h1064b213803a15; corr = 4'h0; end
        9'd97: begin mag = 55'hfe18c82e43845; corr = 4'h0; end
        9'd98: begin mag = 55'hf5e66f2483674; corr = 4'h0; end
        9'd99: begin mag = 55'hedb4161ac34a4; corr = 4'h0; end
        9'd100: begin mag = 55'he581bd11032d3; corr = 4'h0; end
        9'd101: begin mag = 55'hdd4f640743102; corr = 4'h0; end
        9'd102: begin mag = 55'hd51d0afd82f31; corr = 4'h0; end
        9'd103: begin mag = 55'hcceab1f3c2d60; corr = 4'h0; end
        9'd104: begin mag = 55'hc4b858ea02b90; corr = 4'h0; end
        9'd105: begin mag = 55'hbc85ffe0429c0; corr = 4'h0; end
        9'd106: begin mag = 55'hb453a6d6827ef; corr = 4'h0; end
        9'd107: begin mag = 55'hac214dccc261e; corr = 4'h0; end
        9'd108: begin mag = 55'ha3eef4c30244e; corr = 4'h0; end
        9'd109: begin mag = 55'h9bbc9bb94227c; corr = 4'h0; end
        9'd110: begin mag = 55'h938a42af820ac; corr = 4'h0; end
        9'd111: begin mag = 55'h8b57e9a5c1edc; corr = 4'h0; end
        9'd112: begin mag = 55'h8325909c01d0b; corr = 4'h0; end
        9'd113: begin mag = 55'h7af3379241b3a; corr = 4'h0; end
        9'd114: begin mag = 55'h72c0de8881969; corr = 4'h0; end
        9'd115: begin mag = 55'h6a8e857ec1799; corr = 4'h0; end
        9'd116: begin mag = 55'h625c2c75015c8; corr = 4'h0; end
        9'd117: begin mag = 55'h5a29d36b413f7; corr = 4'h0; end
        9'd118: begin mag = 55'h51f77a6181227; corr = 4'h0; end
        9'd119: begin mag = 55'h49c52157c1056; corr = 4'h0; end
        9'd120: begin mag = 55'h4192c84e00e85; corr = 4'h0; end
        9'd121: begin mag = 55'h39606f4440cb5; corr = 4'h0; end
        9'd122: begin mag = 55'h312e163a80ae4; corr = 4'h0; end
        9'd123: begin mag = 55'h28fbbd30c0913; corr = 4'h0; end
        9'd124: begin mag = 55'h20c9642700743; corr = 4'h0; end
        9'd125: begin mag = 55'h18970b1d40572; corr = 4'h0; end
        9'd126: begin mag = 55'h1064b213803a1; corr = 4'h0; end
        9'd127: begin mag = 55'h8325909c01d1; corr = 4'h0; end
        9'd128: begin mag = 55'h0; corr = 4'h0; end
        default: ;
      endcase
      3'd4: case (f)
        9'd0: begin mag = 55'h1567e8539ca5; corr = 4'h0; end
        9'd1: begin mag = 55'h4037b8fad5ef; corr = 4'h0; end
        9'd2: begin mag = 55'h6b0789a20f39; corr = 4'h0; end
        9'd3: begin mag = 55'h95d75a494883; corr = 4'h0; end
        9'd4: begin mag = 55'hc0a72af081cd; corr = 4'h0; end
        9'd5: begin mag = 55'heb76fb97bb17; corr = 4'h0; end
        9'd6: begin mag = 55'h11646cc3ef461; corr = 4'h0; end
        9'd7: begin mag = 55'h141169ce62dac; corr = 4'h0; end
        9'd8: begin mag = 55'h16be66d8d66f6; corr = 4'h0; end
        9'd9: begin mag = 55'h196b63e34a040; corr = 4'h0; end
        9'd10: begin mag = 55'h1c1860edbd98a; corr = 4'h0; end
        9'd11: begin mag = 55'h1ec55df8312d4; corr = 4'h0; end
        9'd12: begin mag = 55'h21725b02a4c1e; corr = 4'h0; end
        9'd13: begin mag = 55'h241f580d18568; corr = 4'h0; end
        9'd14: begin mag = 55'h26cc55178beb2; corr = 4'h0; end
        9'd15: begin mag = 55'h29795221ff7fc; corr = 4'h0; end
        9'd16: begin mag = 55'h2c264f2c73146; corr = 4'h0; end
        9'd17: begin mag = 55'h2ed34c36e6a90; corr = 4'h0; end
        9'd18: begin mag = 55'h318049415a3da; corr = 4'h0; end
        9'd19: begin mag = 55'h342d464bcdd24; corr = 4'h0; end
        9'd20: begin mag = 55'h36da43564166e; corr = 4'h0; end
        9'd21: begin mag = 55'h39874060b4fb8; corr = 4'h0; end
        9'd22: begin mag = 55'h3c343d6b28903; corr = 4'h0; end
        9'd23: begin mag = 55'h3ee13a759c24c; corr = 4'h0; end
        9'd24: begin mag = 55'h418e37800fb97; corr = 4'h0; end
        9'd25: begin mag = 55'h443b348a834e1; corr = 4'h0; end
        9'd26: begin mag = 55'h46e83194f6e2b; corr = 4'h0; end
        9'd27: begin mag = 55'h49952e9f6a775; corr = 4'h0; end
        9'd28: begin mag = 55'h4c422ba9de0bf; corr = 4'h0; end
        9'd29: begin mag = 55'h4eef28b451a09; corr = 4'h0; end
        9'd30: begin mag = 55'h519c25bec5353; corr = 4'h0; end
        9'd31: begin mag = 55'h544922c938c9d; corr = 4'h0; end
        9'd32: begin mag = 55'h56f61fd3ac5e7; corr = 4'h0; end
        9'd33: begin mag = 55'h59a31cde1ff31; corr = 4'h0; end
        9'd34: begin mag = 55'h5c5019e89387c; corr = 4'h0; end
        9'd35: begin mag = 55'h5efd16f3071c5; corr = 4'h0; end
        9'd36: begin mag = 55'h61aa13fd7ab0f; corr = 4'h0; end
        9'd37: begin mag = 55'h64571107ee45a; corr = 4'h0; end
        9'd38: begin mag = 55'h67040e1261da3; corr = 4'h0; end
        9'd39: begin mag = 55'h69b10b1cd56ee; corr = 4'h0; end
        9'd40: begin mag = 55'h6c5e082749038; corr = 4'h0; end
        9'd41: begin mag = 55'h6f0b0531bc982; corr = 4'h0; end
        9'd42: begin mag = 55'h71b8023c302cc; corr = 4'h0; end
        9'd43: begin mag = 55'h7464ff46a3c16; corr = 4'h0; end
        9'd44: begin mag = 55'h7711fc5117560; corr = 4'h0; end
        9'd45: begin mag = 55'h79bef95b8aeaa; corr = 4'h0; end
        9'd46: begin mag = 55'h7c6bf665fe7f4; corr = 4'h0; end
        9'd47: begin mag = 55'h7f18f3707213e; corr = 4'h0; end
        9'd48: begin mag = 55'h81c5f07ae5a89; corr = 4'h0; end
        9'd49: begin mag = 55'h8472ed85593d3; corr = 4'h0; end
        9'd50: begin mag = 55'h871fea8fccd1d; corr = 4'h0; end
        9'd51: begin mag = 55'h89cce79a40667; corr = 4'h0; end
        9'd52: begin mag = 55'h8c79e4a4b3fb1; corr = 4'h0; end
        9'd53: begin mag = 55'h8f26e1af278fb; corr = 4'h0; end
        9'd54: begin mag = 55'h91d3deb99b245; corr = 4'h0; end
        9'd55: begin mag = 55'h9480dbc40eb8f; corr = 4'h0; end
        9'd56: begin mag = 55'h972dd8ce824d9; corr = 4'h0; end
        9'd57: begin mag = 55'h99dad5d8f5e22; corr = 4'h0; end
        9'd58: begin mag = 55'h9c87d2e36976d; corr = 4'hf; end
        9'd59: begin mag = 55'h9f34cfeddd0b7; corr = 4'h0; end
        9'd60: begin mag = 55'ha1e1ccf850a01; corr = 4'h0; end
        9'd61: begin mag = 55'ha48eca02c434b; corr = 4'h0; end
        9'd62: begin mag = 55'ha73bc70d37c95; corr = 4'h0; end
        9'd63: begin mag = 55'ha9e8c417ab5e0; corr = 4'h1; end
        9'd64: begin mag = 55'hac95c1221ef29; corr = 4'h0; end
        9'd65: begin mag = 55'haf42be2c92874; corr = 4'h0; end
        9'd66: begin mag = 55'hb1efbb37061bd; corr = 4'h0; end
        9'd67: begin mag = 55'hb49cb84179b08; corr = 4'h0; end
        9'd68: begin mag = 55'hb749b54bed452; corr = 4'h0; end
        9'd69: begin mag = 55'hb9f6b25660d9c; corr = 4'h0; end
        9'd70: begin mag = 55'hbca3af60d46e6; corr = 4'h0; end
        9'd71: begin mag = 55'hbf50ac6b48030; corr = 4'h0; end
        9'd72: begin mag = 55'hc1fda975bb97a; corr = 4'h0; end
        9'd73: begin mag = 55'hc4aaa6802f2c4; corr = 4'h0; end
        9'd74: begin mag = 55'hc757a38aa2c0e; corr = 4'h0; end
        9'd75: begin mag = 55'hca04a09516558; corr = 4'h0; end
        9'd76: begin mag = 55'hccb19d9f89ea3; corr = 4'h0; end
        9'd77: begin mag = 55'hcf5e9aa9fd7ed; corr = 4'h0; end
        9'd78: begin mag = 55'hd20b97b471136; corr = 4'h0; end
        9'd79: begin mag = 55'hd4b894bee4a80; corr = 4'h0; end
        9'd80: begin mag = 55'hd76591c9583cb; corr = 4'h0; end
        9'd81: begin mag = 55'hda128ed3cbd15; corr = 4'h0; end
        9'd82: begin mag = 55'hdcbf8bde3f65f; corr = 4'h0; end
        9'd83: begin mag = 55'hdf6c88e8b2fa9; corr = 4'h0; end
        9'd84: begin mag = 55'he21985f3268f2; corr = 4'h0; end
        9'd85: begin mag = 55'he4c682fd9a23d; corr = 4'h0; end
        9'd86: begin mag = 55'he77380080db86; corr = 4'h0; end
        9'd87: begin mag = 55'hea207d12814d1; corr = 4'h0; end
        9'd88: begin mag = 55'heccd7a1cf4e1b; corr = 4'h0; end
        9'd89: begin mag = 55'hef7a772768765; corr = 4'h0; end
        9'd90: begin mag = 55'hf2277431dc0af; corr = 4'h0; end
        9'd91: begin mag = 55'hf4d4713c4f9f9; corr = 4'h0; end
        9'd92: begin mag = 55'hf7816e46c3343; corr = 4'h0; end
        9'd93: begin mag = 55'hfa2e6b5136c8e; corr = 4'h0; end
        9'd94: begin mag = 55'hfcdb685baa5d7; corr = 4'h0; end
        9'd95: begin mag = 55'hff8865661df22; corr = 4'h0; end
        9'd96: begin mag = 55'h1023562709186c; corr = 4'h0; end
        9'd97: begin mag = 55'h104e25f7b051b6; corr = 4'h0; end
        9'd98: begin mag = 55'h1078f5c8578b00; corr = 4'h0; end
        9'd99: begin mag = 55'h10a3c598fec449; corr = 4'h0; end
        9'd100: begin mag = 55'h10ce9569a5fd93; corr = 4'h0; end
        9'd101: begin mag = 55'h10f9653a4d36de; corr = 4'h0; end
        9'd102: begin mag = 55'h1124350af47028; corr = 4'h0; end
        9'd103: begin mag = 55'h114f04db9ba971; corr = 4'h0; end
        9'd104: begin mag = 55'h1179d4ac42e2bb; corr = 4'h0; end
        9'd105: begin mag = 55'h11a4a47cea1c06; corr = 4'h0; end
        9'd106: begin mag = 55'h11cf744d915550; corr = 4'h0; end
        9'd107: begin mag = 55'h11fa441e388e9a; corr = 4'h0; end
        9'd108: begin mag = 55'h122513eedfc7e5; corr = 4'h0; end
        9'd109: begin mag = 55'h124fe3bf87012e; corr = 4'h0; end
        9'd110: begin mag = 55'h127ab3902e3a79; corr = 4'h0; end
        9'd111: begin mag = 55'h12a58360d573c2; corr = 4'h0; end
        9'd112: begin mag = 55'h12d053317cad0c; corr = 4'h0; end
        9'd113: begin mag = 55'h12fb230223e656; corr = 4'h0; end
        9'd114: begin mag = 55'h1325f2d2cb1fa0; corr = 4'h0; end
        9'd115: begin mag = 55'h1350c2a37258eb; corr = 4'h0; end
        9'd116: begin mag = 55'h137b9274199234; corr = 4'h0; end
        9'd117: begin mag = 55'h13a66244c0cb7e; corr = 4'h0; end
        9'd118: begin mag = 55'h13d132156804c8; corr = 4'h0; end
        9'd119: begin mag = 55'h13fc01e60f3e12; corr = 4'h0; end
        9'd120: begin mag = 55'h1426d1b6b6775d; corr = 4'h0; end
        9'd121: begin mag = 55'h1451a1875db0a7; corr = 4'h0; end
        9'd122: begin mag = 55'h147c715804e9f1; corr = 4'h0; end
        9'd123: begin mag = 55'h14a74128ac233c; corr = 4'h0; end
        9'd124: begin mag = 55'h14d210f9535c85; corr = 4'h0; end
        9'd125: begin mag = 55'h14fce0c9fa95cf; corr = 4'h0; end
        9'd126: begin mag = 55'h1527b09aa1cf1a; corr = 4'h0; end
        9'd127: begin mag = 55'h1552806b490864; corr = 4'h0; end
        9'd128: begin mag = 55'h157d503bf041ad; corr = 4'h0; end
        9'd129: begin mag = 55'h15a8200c977af7; corr = 4'h0; end
        9'd130: begin mag = 55'h15d2efdd3eb442; corr = 4'h0; end
        9'd131: begin mag = 55'h15fdbfade5ed8c; corr = 4'h0; end
        9'd132: begin mag = 55'h16288f7e8d26d5; corr = 4'h0; end
        9'd133: begin mag = 55'h16535f4f34601f; corr = 4'h0; end
        9'd134: begin mag = 55'h167e2f1fdb996a; corr = 4'h0; end
        9'd135: begin mag = 55'h16a8fef082d2b4; corr = 4'h0; end
        9'd136: begin mag = 55'h16d3cec12a0bfe; corr = 4'h0; end
        9'd137: begin mag = 55'h16fe9e91d14548; corr = 4'h0; end
        9'd138: begin mag = 55'h17296e62787e93; corr = 4'h0; end
        9'd139: begin mag = 55'h17543e331fb7dd; corr = 4'h0; end
        9'd140: begin mag = 55'h177f0e03c6f127; corr = 4'h0; end
        9'd141: begin mag = 55'h17a9ddd46e2a71; corr = 4'h0; end
        9'd142: begin mag = 55'h17d4ada51563bb; corr = 4'h0; end
        9'd143: begin mag = 55'h17ff7d75bc9d04; corr = 4'h0; end
        9'd144: begin mag = 55'h182a4d4663d64f; corr = 4'h0; end
        9'd145: begin mag = 55'h18551d170b0f99; corr = 4'h0; end
        9'd146: begin mag = 55'h187fece7b248e2; corr = 4'h0; end
        9'd147: begin mag = 55'h18aabcb859822c; corr = 4'h0; end
        9'd148: begin mag = 55'h18d58c8900bb77; corr = 4'h0; end
        9'd149: begin mag = 55'h19005c59a7f4c1; corr = 4'h0; end
        9'd150: begin mag = 55'h192b2c2a4f2e0b; corr = 4'h0; end
        9'd151: begin mag = 55'h1955fbfaf66755; corr = 4'h0; end
        9'd152: begin mag = 55'h1980cbcb9da0a0; corr = 4'h0; end
        9'd153: begin mag = 55'h19ab9b9c44d9e8; corr = 4'h0; end
        9'd154: begin mag = 55'h19d66b6cec1332; corr = 4'h0; end
        9'd155: begin mag = 55'h1a013b3d934c7c; corr = 4'h0; end
        9'd156: begin mag = 55'h1a2c0b0e3a85c6; corr = 4'h0; end
        9'd157: begin mag = 55'h1a56dadee1bf0d; corr = 4'h0; end
        9'd158: begin mag = 55'h1a81aaaf88f851; corr = 4'h0; end
        9'd159: begin mag = 55'h1aac7a8030318f; corr = 4'h0; end
        9'd160: begin mag = 55'h1ad74a50d76ab7; corr = 4'h0; end
        9'd161: begin mag = 55'h1b021a217ea3b5; corr = 4'h0; end
        9'd162: begin mag = 55'h1b2ce9f225dc45; corr = 4'h0; end
        9'd163: begin mag = 55'h1b57b9c2cd13d6; corr = 4'h0; end
        9'd164: begin mag = 55'h1b8289937448fe; corr = 4'h0; end
        9'd165: begin mag = 55'h1bad59641b786a; corr = 4'h0; end
        9'd166: begin mag = 55'h1bd82934c29a29; corr = 4'h0; end
        9'd167: begin mag = 55'h1c02f905699b30; corr = 4'h0; end
        9'd168: begin mag = 55'h1c2dc8d6104e21; corr = 4'h0; end
        9'd169: begin mag = 55'h1c5898a6b6468a; corr = 4'h0; end
        9'd170: begin mag = 55'h1c8368775a816e; corr = 4'h0; end
        9'd171: begin mag = 55'h1cae3847fa9444; corr = 4'h0; end
        9'd172: begin mag = 55'h1cd9081890b9b5; corr = 4'h0; end
        9'd173: begin mag = 55'h1d03d7e90f2951; corr = 4'h0; end
        9'd174: begin mag = 55'h1d2ea7b954f7ca; corr = 4'h0; end
        9'd175: begin mag = 55'h1d59778913856a; corr = 4'h0; end
        9'd176: begin mag = 55'h1d8447578f0965; corr = 4'h0; end
        9'd177: begin mag = 55'h1daf1723070325; corr = 4'h0; end
        9'd178: begin mag = 55'h1dd9e6e74c407e; corr = 4'h0; end
        9'd179: begin mag = 55'h1e04b69a60562e; corr = 4'h0; end
        9'd180: begin mag = 55'h1e2f862464daf5; corr = 4'h0; end
        9'd181: begin mag = 55'h1e5a554c584bd8; corr = 4'h0; end
        9'd182: begin mag = 55'h1e85238a16bcb8; corr = 4'h0; end
        9'd183: begin mag = 55'h1eafef9889cf7b; corr = 4'h0; end
        9'd184: begin mag = 55'h1edab66fa6abc9; corr = 4'h0; end
        9'd185: begin mag = 55'h1f0570d42d37ad; corr = 4'h0; end
        9'd186: begin mag = 55'h1f300d8d5cd5b0; corr = 4'h0; end
        9'd187: begin mag = 55'h1f5a63c1b1407b; corr = 4'h0; end
        9'd188: begin mag = 55'h1f841376b7094f; corr = 4'h0; end
        9'd189: begin mag = 55'h1fac402b043a7d; corr = 4'h0; end
        9'd190: begin mag = 55'h1fd108f82fd96f; corr = 4'h0; end
        9'd191: begin mag = 55'h1feec8f7b6f24d; corr = 4'h0; end
        9'd192: begin mag = 55'h1ffffffffffff1; corr = 4'h0; end
        9'd193: begin mag = 55'h1fffd51391b9de; corr = 4'h0; end
        9'd194: begin mag = 55'h1fee48326c2015; corr = 4'h0; end
        9'd195: begin mag = 55'h1fd0325a087b11; corr = 4'h0; end
        9'd196: begin mag = 55'h1fab13b4004ff9; corr = 4'h0; end
        9'd197: begin mag = 55'h1f829126d692a7; corr = 4'h0; end
        9'd198: begin mag = 55'h1f588b98f43dae; corr = 4'h0; end
        9'd199: begin mag = 55'h1f2ddf8bc346be; corr = 4'h0; end
        9'd200: begin mag = 55'h1f02ecf9b71c96; corr = 4'h0; end
        9'd201: begin mag = 55'h1ed7dcbc54048b; corr = 4'h0; end
        9'd202: begin mag = 55'h1eacc00c5a9c18; corr = 4'h0; end
        9'd203: begin mag = 55'h1e819e250afd2f; corr = 4'h0; end
        9'd204: begin mag = 55'h1e567a0e70002c; corr = 4'h0; end
        9'd205: begin mag = 55'h1e2b550da00322; corr = 4'h0; end
        9'd206: begin mag = 55'h1e002faabef235; corr = 4'h0; end
        9'd207: begin mag = 55'h1dd50a1ece5060; corr = 4'h0; end
        9'd208: begin mag = 55'h1da9e481ac86e2; corr = 4'h0; end
        9'd209: begin mag = 55'h1d7ebedd5800fd; corr = 4'h0; end
        9'd210: begin mag = 55'h1d539935fff0dd; corr = 4'h0; end
        9'd211: begin mag = 55'h1d28738d64d716; corr = 4'h0; end
        9'd212: begin mag = 55'h1cfd4de4427c79; corr = 4'h0; end
        9'd213: begin mag = 55'h1cd2283ae780b6; corr = 4'h0; end
        9'd214: begin mag = 55'h1ca7029174cf21; corr = 4'h0; end
        9'd215: begin mag = 55'h1c7bdce7f83025; corr = 4'h0; end
        9'd216: begin mag = 55'h1c50b73e77691c; corr = 4'h0; end
        9'd217: begin mag = 55'h1c259194f4e48f; corr = 4'h0; end
        9'd218: begin mag = 55'h1bfa6beb71a579; corr = 4'h0; end
        9'd219: begin mag = 55'h1bcf4641ee184b; corr = 4'h0; end
        9'd220: begin mag = 55'h1ba420986a6a68; corr = 4'h0; end
        9'd221: begin mag = 55'h1b78faeee6aed4; corr = 4'h0; end
        9'd222: begin mag = 55'h1b4dd54562ed88; corr = 4'h0; end
        9'd223: begin mag = 55'h1b22af9bdf29d2; corr = 4'h0; end
        9'd224: begin mag = 55'h1af789f25b651c; corr = 4'h0; end
        9'd225: begin mag = 55'h1acc6448d79ffa; corr = 4'h0; end
        9'd226: begin mag = 55'h1aa13e9f53daac; corr = 4'h0; end
        9'd227: begin mag = 55'h1a7618f5d01549; corr = 4'h0; end
        9'd228: begin mag = 55'h1a4af34c4c4fe0; corr = 4'h0; end
        9'd229: begin mag = 55'h1a1fcda2c88a73; corr = 4'h0; end
        9'd230: begin mag = 55'h19f4a7f944c504; corr = 4'h0; end
        9'd231: begin mag = 55'h19c9824fc0ff95; corr = 4'h0; end
        9'd232: begin mag = 55'h199e5ca63d3a26; corr = 4'h0; end
        9'd233: begin mag = 55'h197336fcb974b7; corr = 4'h0; end
        9'd234: begin mag = 55'h1948115335af48; corr = 4'h0; end
        9'd235: begin mag = 55'h191ceba9b1e9d9; corr = 4'h0; end
        9'd236: begin mag = 55'h18f1c6002e2468; corr = 4'h0; end
        9'd237: begin mag = 55'h18c6a056aa5ef9; corr = 4'h0; end
        9'd238: begin mag = 55'h189b7aad26998a; corr = 4'h0; end
        9'd239: begin mag = 55'h18705503a2d419; corr = 4'h0; end
        9'd240: begin mag = 55'h18452f5a1f0eac; corr = 4'h0; end
        9'd241: begin mag = 55'h181a09b09b493c; corr = 4'h0; end
        9'd242: begin mag = 55'h17eee4071783cc; corr = 4'h0; end
        9'd243: begin mag = 55'h17c3be5d93be5d; corr = 4'h0; end
        9'd244: begin mag = 55'h179898b40ff8ed; corr = 4'h0; end
        9'd245: begin mag = 55'h176d730a8c337e; corr = 4'h0; end
        9'd246: begin mag = 55'h17424d61086e0f; corr = 4'h0; end
        9'd247: begin mag = 55'h171727b784a89f; corr = 4'h0; end
        9'd248: begin mag = 55'h16ec020e00e32f; corr = 4'h0; end
        9'd249: begin mag = 55'h16c0dc647d1dc0; corr = 4'h0; end
        9'd250: begin mag = 55'h1695b6baf95851; corr = 4'h0; end
        9'd251: begin mag = 55'h166a91117592e2; corr = 4'h0; end
        9'd252: begin mag = 55'h163f6b67f1cd72; corr = 4'h0; end
        9'd253: begin mag = 55'h161445be6e0802; corr = 4'h0; end
        9'd254: begin mag = 55'h15e92014ea4293; corr = 4'h0; end
        9'd255: begin mag = 55'h15bdfa6b667d24; corr = 4'h0; end
        9'd256: begin mag = 55'h1592d4c1e2b7b4; corr = 4'h0; end
        9'd257: begin mag = 55'h1567af185ef245; corr = 4'h0; end
        9'd258: begin mag = 55'h153c896edb2cd6; corr = 4'h0; end
        9'd259: begin mag = 55'h151163c5576767; corr = 4'h0; end
        9'd260: begin mag = 55'h14e63e1bd3a1f7; corr = 4'h0; end
        9'd261: begin mag = 55'h14bb18724fdc87; corr = 4'h0; end
        9'd262: begin mag = 55'h148ff2c8cc1718; corr = 4'h0; end
        9'd263: begin mag = 55'h1464cd1f4851a8; corr = 4'h0; end
        9'd264: begin mag = 55'h1439a775c48c39; corr = 4'h0; end
        9'd265: begin mag = 55'h140e81cc40c6ca; corr = 4'h0; end
        9'd266: begin mag = 55'h13e35c22bd015a; corr = 4'h0; end
        9'd267: begin mag = 55'h13b83679393beb; corr = 4'h1; end
        9'd268: begin mag = 55'h138d10cfb5767b; corr = 4'h0; end
        9'd269: begin mag = 55'h1361eb2631b10b; corr = 4'h0; end
        9'd270: begin mag = 55'h1336c57cadeb9c; corr = 4'h0; end
        9'd271: begin mag = 55'h130b9fd32a262d; corr = 4'h0; end
        9'd272: begin mag = 55'h12e07a29a660be; corr = 4'h0; end
        9'd273: begin mag = 55'h12b55480229b4e; corr = 4'h0; end
        9'd274: begin mag = 55'h128a2ed69ed5df; corr = 4'h0; end
        9'd275: begin mag = 55'h125f092d1b1070; corr = 4'h0; end
        9'd276: begin mag = 55'h1233e383974b00; corr = 4'h0; end
        9'd277: begin mag = 55'h1208bdda138591; corr = 4'h0; end
        9'd278: begin mag = 55'h11dd98308fc021; corr = 4'h0; end
        9'd279: begin mag = 55'h11b272870bfab2; corr = 4'h0; end
        9'd280: begin mag = 55'h11874cdd883543; corr = 4'h0; end
        9'd281: begin mag = 55'h115c2734046fd3; corr = 4'h0; end
        9'd282: begin mag = 55'h1131018a80aa63; corr = 4'h0; end
        9'd283: begin mag = 55'h1105dbe0fce4f4; corr = 4'h0; end
        9'd284: begin mag = 55'h10dab637791f85; corr = 4'h0; end
        9'd285: begin mag = 55'h10af908df55a16; corr = 4'h0; end
        9'd286: begin mag = 55'h10846ae47194a6; corr = 4'h0; end
        9'd287: begin mag = 55'h1059453aedcf37; corr = 4'h0; end
        9'd288: begin mag = 55'h102e1f916a09c7; corr = 4'h0; end
        9'd289: begin mag = 55'h1002f9e7e64458; corr = 4'h0; end
        9'd290: begin mag = 55'hfd7d43e627ee9; corr = 4'h0; end
        9'd291: begin mag = 55'hfacae94deb979; corr = 4'h0; end
        9'd292: begin mag = 55'hf8188eb5af40a; corr = 4'h0; end
        9'd293: begin mag = 55'hf566341d72e9a; corr = 4'h0; end
        9'd294: begin mag = 55'hf2b3d9853692a; corr = 4'h0; end
        9'd295: begin mag = 55'hf0017eecfa3bb; corr = 4'h0; end
        9'd296: begin mag = 55'hed4f2454bde4c; corr = 4'h0; end
        9'd297: begin mag = 55'hea9cc9bc818dd; corr = 4'h0; end
        9'd298: begin mag = 55'he7ea6f244536d; corr = 4'h0; end
        9'd299: begin mag = 55'he538148c08dfe; corr = 4'h0; end
        9'd300: begin mag = 55'he285b9f3cc88f; corr = 4'h0; end
        9'd301: begin mag = 55'hdfd35f5b9031f; corr = 4'h0; end
        9'd302: begin mag = 55'hdd2104c353db0; corr = 4'h0; end
        9'd303: begin mag = 55'hda6eaa2b17840; corr = 4'h0; end
        9'd304: begin mag = 55'hd7bc4f92db2d1; corr = 4'h0; end
        9'd305: begin mag = 55'hd509f4fa9ed62; corr = 4'h0; end
        9'd306: begin mag = 55'hd2579a62627f2; corr = 4'h0; end
        9'd307: begin mag = 55'hcfa53fca26282; corr = 4'h0; end
        9'd308: begin mag = 55'hccf2e531e9d13; corr = 4'h0; end
        9'd309: begin mag = 55'hca408a99ad7a4; corr = 4'h0; end
        9'd310: begin mag = 55'hc78e300171234; corr = 4'h0; end
        9'd311: begin mag = 55'hc4dbd56934cc5; corr = 4'h0; end
        9'd312: begin mag = 55'hc2297ad0f8756; corr = 4'h0; end
        9'd313: begin mag = 55'hbf772038bc1e6; corr = 4'h0; end
        9'd314: begin mag = 55'hbcc4c5a07fc77; corr = 4'h0; end
        9'd315: begin mag = 55'hba126b0843708; corr = 4'h0; end
        9'd316: begin mag = 55'hb760107007198; corr = 4'h0; end
        9'd317: begin mag = 55'hb4adb5d7cac29; corr = 4'h0; end
        9'd318: begin mag = 55'hb1fb5b3f8e6b9; corr = 4'h0; end
        9'd319: begin mag = 55'haf4900a75214a; corr = 4'h0; end
        9'd320: begin mag = 55'hac96a60f15bda; corr = 4'h0; end
        9'd321: begin mag = 55'ha9e44b76d966b; corr = 4'h0; end
        9'd322: begin mag = 55'ha731f0de9d0fc; corr = 4'h0; end
        9'd323: begin mag = 55'ha47f964660b8c; corr = 4'h0; end
        9'd324: begin mag = 55'ha1cd3bae2461d; corr = 4'h0; end
        9'd325: begin mag = 55'h9f1ae115e80ad; corr = 4'h0; end
        9'd326: begin mag = 55'h9c68867dabb3e; corr = 4'h0; end
        9'd327: begin mag = 55'h99b62be56f5cf; corr = 4'h0; end
        9'd328: begin mag = 55'h9703d14d3305f; corr = 4'h0; end
        9'd329: begin mag = 55'h945176b4f6af0; corr = 4'h0; end
        9'd330: begin mag = 55'h919f1c1cba580; corr = 4'h0; end
        9'd331: begin mag = 55'h8eecc1847e011; corr = 4'h0; end
        9'd332: begin mag = 55'h8c3a66ec41aa2; corr = 4'h0; end
        9'd333: begin mag = 55'h89880c5405532; corr = 4'hf; end
        9'd334: begin mag = 55'h86d5b1bbc8fc3; corr = 4'h0; end
        9'd335: begin mag = 55'h842357238ca53; corr = 4'h0; end
        9'd336: begin mag = 55'h8170fc8b504e4; corr = 4'h0; end
        9'd337: begin mag = 55'h7ebea1f313f75; corr = 4'h0; end
        9'd338: begin mag = 55'h7c0c475ad7a05; corr = 4'h0; end
        9'd339: begin mag = 55'h7959ecc29b496; corr = 4'h0; end
        9'd340: begin mag = 55'h76a7922a5ef26; corr = 4'h0; end
        9'd341: begin mag = 55'h73f53792229b6; corr = 4'hf; end
        9'd342: begin mag = 55'h7142dcf9e6447; corr = 4'h0; end
        9'd343: begin mag = 55'h6e908261a9ed8; corr = 4'h0; end
        9'd344: begin mag = 55'h6bde27c96d968; corr = 4'hf; end
        9'd345: begin mag = 55'h692bcd31313f9; corr = 4'h0; end
        9'd346: begin mag = 55'h66797298f4e8a; corr = 4'h0; end
        9'd347: begin mag = 55'h63c71800b891a; corr = 4'h0; end
        9'd348: begin mag = 55'h6114bd687c3ab; corr = 4'h0; end
        9'd349: begin mag = 55'h5e6262d03fe3b; corr = 4'h0; end
        9'd350: begin mag = 55'h5bb00838038cc; corr = 4'h0; end
        9'd351: begin mag = 55'h58fdad9fc735d; corr = 4'h0; end
        9'd352: begin mag = 55'h564b53078aded; corr = 4'h0; end
        9'd353: begin mag = 55'h5398f86f4e87e; corr = 4'h0; end
        9'd354: begin mag = 55'h50e69dd71230e; corr = 4'h0; end
        9'd355: begin mag = 55'h4e34433ed5d9f; corr = 4'h0; end
        9'd356: begin mag = 55'h4b81e8a69982f; corr = 4'h0; end
        9'd357: begin mag = 55'h48cf8e0e5d2c0; corr = 4'h0; end
        9'd358: begin mag = 55'h461d337620d51; corr = 4'h0; end
        9'd359: begin mag = 55'h436ad8dde47e1; corr = 4'h0; end
        9'd360: begin mag = 55'h40b87e45a8272; corr = 4'h0; end
        9'd361: begin mag = 55'h3e0623ad6bd02; corr = 4'h0; end
        9'd362: begin mag = 55'h3b53c9152f793; corr = 4'h0; end
        9'd363: begin mag = 55'h38a16e7cf3224; corr = 4'h0; end
        9'd364: begin mag = 55'h35ef13e4b6cb4; corr = 4'h0; end
        9'd365: begin mag = 55'h333cb94c7a745; corr = 4'h0; end
        9'd366: begin mag = 55'h308a5eb43e1d5; corr = 4'h0; end
        9'd367: begin mag = 55'h2dd8041c01c66; corr = 4'h0; end
        9'd368: begin mag = 55'h2b25a983c56f6; corr = 4'h0; end
        9'd369: begin mag = 55'h28734eeb89187; corr = 4'h0; end
        9'd370: begin mag = 55'h25c0f4534cc18; corr = 4'h0; end
        9'd371: begin mag = 55'h230e99bb106a9; corr = 4'h0; end
        9'd372: begin mag = 55'h205c3f22d4139; corr = 4'h0; end
        9'd373: begin mag = 55'h1da9e48a97bc9; corr = 4'h0; end
        9'd374: begin mag = 55'h1af789f25b65a; corr = 4'h0; end
        9'd375: begin mag = 55'h18452f5a1f0eb; corr = 4'h0; end
        9'd376: begin mag = 55'h1592d4c1e2b7b; corr = 4'h0; end
        9'd377: begin mag = 55'h12e07a29a660c; corr = 4'h0; end
        9'd378: begin mag = 55'h102e1f916a09d; corr = 4'h0; end
        9'd379: begin mag = 55'hd7bc4f92db2d; corr = 4'h0; end
        9'd380: begin mag = 55'hac96a60f15bd; corr = 4'h0; end
        9'd381: begin mag = 55'h8170fc8b504e; corr = 4'h0; end
        9'd382: begin mag = 55'h564b53078adf; corr = 4'h0; end
        9'd383: begin mag = 55'h2b25a983c570; corr = 4'h0; end
        9'd384: begin mag = 55'h0; corr = 4'h0; end
        default: ;
      endcase
      default: ;
    endcase
  end
endmodule

// polar_node_rom: Fast-SSC node schedule (node_type_matrix): log2(size), type (0 R0, 1 R1, 2 REP, 3 TYPE-I).
// Node start indices are implicit (nodes are contiguous). nn = number of nodes of the set.
module polar_node_rom (
  input  logic [2:0] set,
  input  logic [7:0] ptr,
  output logic [2:0] lg,
  output logic [1:0] typ,
  output logic [7:0] nn
);
  logic [4:0] e;
  always_comb begin
    e = '0; nn = '0;
    case (set)
      3'd0, 3'd1: begin nn = 8'd47; case (ptr)
        8'd0: e = {3'd5, 2'd2};
        8'd1: e = {3'd4, 2'd2};
        8'd2: e = {3'd3, 2'd2};
        8'd3: e = {3'd2, 2'd2};
        8'd4: e = {3'd1, 2'd2};
        8'd5: e = {3'd1, 2'd1};
        8'd6: e = {3'd4, 2'd2};
        8'd7: e = {3'd3, 2'd2};
        8'd8: e = {3'd2, 2'd2};
        8'd9: e = {3'd2, 2'd1};
        8'd10: e = {3'd3, 2'd3};
        8'd11: e = {3'd1, 2'd2};
        8'd12: e = {3'd1, 2'd1};
        8'd13: e = {3'd2, 2'd1};
        8'd14: e = {3'd1, 2'd2};
        8'd15: e = {3'd1, 2'd1};
        8'd16: e = {3'd2, 2'd1};
        8'd17: e = {3'd3, 2'd1};
        8'd18: e = {3'd4, 2'd2};
        8'd19: e = {3'd3, 2'd2};
        8'd20: e = {3'd2, 2'd3};
        8'd21: e = {3'd2, 2'd1};
        8'd22: e = {3'd2, 2'd0};
        8'd23: e = {3'd1, 2'd2};
        8'd24: e = {3'd1, 2'd1};
        8'd25: e = {3'd1, 2'd2};
        8'd26: e = {3'd1, 2'd1};
        8'd27: e = {3'd2, 2'd1};
        8'd28: e = {3'd1, 2'd2};
        8'd29: e = {3'd1, 2'd1};
        8'd30: e = {3'd2, 2'd1};
        8'd31: e = {3'd3, 2'd1};
        8'd32: e = {3'd2, 2'd2};
        8'd33: e = {3'd1, 2'd2};
        8'd34: e = {3'd1, 2'd1};
        8'd35: e = {3'd1, 2'd2};
        8'd36: e = {3'd1, 2'd1};
        8'd37: e = {3'd2, 2'd1};
        8'd38: e = {3'd1, 2'd2};
        8'd39: e = {3'd1, 2'd1};
        8'd40: e = {3'd2, 2'd1};
        8'd41: e = {3'd3, 2'd1};
        8'd42: e = {3'd1, 2'd2};
        8'd43: e = {3'd1, 2'd1};
        8'd44: e = {3'd2, 2'd1};
        8'd45: e = {3'd3, 2'd1};
        8'd46: e = {3'd4, 2'd1};
        default: e = '0; endcase end
      3'd2: begin nn = 8'd126; case (ptr)
        8'd0: e = {3'd5, 2'd2};
        8'd1: e = {3'd4, 2'd2};
        8'd2: e = {3'd3, 2'd2};
        8'd3: e = {3'd2, 2'd2};
        8'd4: e = {3'd1, 2'd2};
        8'd5: e = {3'd1, 2'd1};
        8'd6: e = {3'd4, 2'd2};
        8'd7: e = {3'd3, 2'd2};
        8'd8: e = {3'd2, 2'd2};
        8'd9: e = {3'd1, 2'd2};
        8'd10: e = {3'd1, 2'd1};
        8'd11: e = {3'd3, 2'd2};
        8'd12: e = {3'd2, 2'd2};
        8'd13: e = {3'd1, 2'd2};
        8'd14: e = {3'd1, 2'd1};
        8'd15: e = {3'd2, 2'd2};
        8'd16: e = {3'd1, 2'd2};
        8'd17: e = {3'd1, 2'd1};
        8'd18: e = {3'd1, 2'd2};
        8'd19: e = {3'd1, 2'd1};
        8'd20: e = {3'd2, 2'd1};
        8'd21: e = {3'd4, 2'd2};
        8'd22: e = {3'd3, 2'd2};
        8'd23: e = {3'd2, 2'd2};
        8'd24: e = {3'd1, 2'd2};
        8'd25: e = {3'd1, 2'd1};
        8'd26: e = {3'd3, 2'd2};
        8'd27: e = {3'd2, 2'd2};
        8'd28: e = {3'd1, 2'd2};
        8'd29: e = {3'd1, 2'd1};
        8'd30: e = {3'd2, 2'd2};
        8'd31: e = {3'd1, 2'd2};
        8'd32: e = {3'd1, 2'd1};
        8'd33: e = {3'd1, 2'd2};
        8'd34: e = {3'd1, 2'd1};
        8'd35: e = {3'd2, 2'd1};
        8'd36: e = {3'd3, 2'd2};
        8'd37: e = {3'd2, 2'd2};
        8'd38: e = {3'd1, 2'd2};
        8'd39: e = {3'd1, 2'd1};
        8'd40: e = {3'd2, 2'd2};
        8'd41: e = {3'd1, 2'd2};
        8'd42: e = {3'd1, 2'd1};
        8'd43: e = {3'd1, 2'd2};
        8'd44: e = {3'd1, 2'd1};
        8'd45: e = {3'd2, 2'd1};
        8'd46: e = {3'd2, 2'd2};
        8'd47: e = {3'd1, 2'd2};
        8'd48: e = {3'd1, 2'd1};
        8'd49: e = {3'd1, 2'd2};
        8'd50: e = {3'd1, 2'd1};
        8'd51: e = {3'd2, 2'd1};
        8'd52: e = {3'd1, 2'd2};
        8'd53: e = {3'd1, 2'd1};
        8'd54: e = {3'd2, 2'd1};
        8'd55: e = {3'd3, 2'd1};
        8'd56: e = {3'd4, 2'd2};
        8'd57: e = {3'd3, 2'd2};
        8'd58: e = {3'd2, 2'd2};
        8'd59: e = {3'd1, 2'd2};
        8'd60: e = {3'd1, 2'd1};
        8'd61: e = {3'd3, 2'd2};
        8'd62: e = {3'd2, 2'd2};
        8'd63: e = {3'd1, 2'd2};
        8'd64: e = {3'd1, 2'd1};
        8'd65: e = {3'd2, 2'd2};
        8'd66: e = {3'd1, 2'd2};
        8'd67: e = {3'd1, 2'd1};
        8'd68: e = {3'd1, 2'd2};
        8'd69: e = {3'd1, 2'd1};
        8'd70: e = {3'd2, 2'd1};
        8'd71: e = {3'd3, 2'd2};
        8'd72: e = {3'd2, 2'd2};
        8'd73: e = {3'd1, 2'd2};
        8'd74: e = {3'd1, 2'd1};
        8'd75: e = {3'd2, 2'd2};
        8'd76: e = {3'd1, 2'd2};
        8'd77: e = {3'd1, 2'd1};
        8'd78: e = {3'd1, 2'd2};
        8'd79: e = {3'd1, 2'd1};
        8'd80: e = {3'd2, 2'd1};
        8'd81: e = {3'd2, 2'd2};
        8'd82: e = {3'd1, 2'd2};
        8'd83: e = {3'd1, 2'd1};
        8'd84: e = {3'd1, 2'd2};
        8'd85: e = {3'd1, 2'd1};
        8'd86: e = {3'd2, 2'd1};
        8'd87: e = {3'd1, 2'd2};
        8'd88: e = {3'd1, 2'd1};
        8'd89: e = {3'd2, 2'd1};
        8'd90: e = {3'd3, 2'd1};
        8'd91: e = {3'd3, 2'd2};
        8'd92: e = {3'd2, 2'd2};
        8'd93: e = {3'd1, 2'd2};
        8'd94: e = {3'd1, 2'd1};
        8'd95: e = {3'd2, 2'd2};
        8'd96: e = {3'd1, 2'd2};
        8'd97: e = {3'd1, 2'd1};
        8'd98: e = {3'd1, 2'd2};
        8'd99: e = {3'd1, 2'd1};
        8'd100: e = {3'd2, 2'd1};
        8'd101: e = {3'd2, 2'd2};
        8'd102: e = {3'd1, 2'd2};
        8'd103: e = {3'd1, 2'd1};
        8'd104: e = {3'd1, 2'd2};
        8'd105: e = {3'd1, 2'd1};
        8'd106: e = {3'd2, 2'd1};
        8'd107: e = {3'd1, 2'd2};
        8'd108: e = {3'd1, 2'd1};
        8'd109: e = {3'd2, 2'd1};
        8'd110: e = {3'd3, 2'd1};
        8'd111: e = {3'd2, 2'd2};
        8'd112: e = {3'd1, 2'd2};
        8'd113: e = {3'd1, 2'd1};
        8'd114: e = {3'd1, 2'd2};
        8'd115: e = {3'd1, 2'd1};
        8'd116: e = {3'd2, 2'd1};
        8'd117: e = {3'd1, 2'd2};
        8'd118: e = {3'd1, 2'd1};
        8'd119: e = {3'd2, 2'd1};
        8'd120: e = {3'd3, 2'd1};
        8'd121: e = {3'd1, 2'd2};
        8'd122: e = {3'd1, 2'd1};
        8'd123: e = {3'd2, 2'd1};
        8'd124: e = {3'd3, 2'd1};
        8'd125: e = {3'd4, 2'd1};
        default: e = '0; endcase end
      3'd3: begin nn = 8'd183; case (ptr)
        8'd0: e = {3'd6, 2'd2};
        8'd1: e = {3'd5, 2'd2};
        8'd2: e = {3'd4, 2'd2};
        8'd3: e = {3'd3, 2'd2};
        8'd4: e = {3'd2, 2'd2};
        8'd5: e = {3'd1, 2'd2};
        8'd6: e = {3'd1, 2'd1};
        8'd7: e = {3'd5, 2'd2};
        8'd8: e = {3'd4, 2'd2};
        8'd9: e = {3'd3, 2'd2};
        8'd10: e = {3'd2, 2'd2};
        8'd11: e = {3'd1, 2'd2};
        8'd12: e = {3'd1, 2'd1};
        8'd13: e = {3'd4, 2'd2};
        8'd14: e = {3'd3, 2'd2};
        8'd15: e = {3'd2, 2'd2};
        8'd16: e = {3'd1, 2'd2};
        8'd17: e = {3'd1, 2'd1};
        8'd18: e = {3'd3, 2'd2};
        8'd19: e = {3'd2, 2'd2};
        8'd20: e = {3'd1, 2'd2};
        8'd21: e = {3'd1, 2'd1};
        8'd22: e = {3'd2, 2'd2};
        8'd23: e = {3'd1, 2'd2};
        8'd24: e = {3'd1, 2'd1};
        8'd25: e = {3'd1, 2'd2};
        8'd26: e = {3'd1, 2'd1};
        8'd27: e = {3'd2, 2'd1};
        8'd28: e = {3'd5, 2'd2};
        8'd29: e = {3'd4, 2'd2};
        8'd30: e = {3'd3, 2'd2};
        8'd31: e = {3'd2, 2'd2};
        8'd32: e = {3'd1, 2'd2};
        8'd33: e = {3'd1, 2'd1};
        8'd34: e = {3'd4, 2'd2};
        8'd35: e = {3'd3, 2'd2};
        8'd36: e = {3'd2, 2'd2};
        8'd37: e = {3'd1, 2'd2};
        8'd38: e = {3'd1, 2'd1};
        8'd39: e = {3'd3, 2'd2};
        8'd40: e = {3'd2, 2'd2};
        8'd41: e = {3'd2, 2'd1};
        8'd42: e = {3'd1, 2'd2};
        8'd43: e = {3'd1, 2'd1};
        8'd44: e = {3'd2, 2'd1};
        8'd45: e = {3'd3, 2'd1};
        8'd46: e = {3'd4, 2'd2};
        8'd47: e = {3'd3, 2'd2};
        8'd48: e = {3'd2, 2'd3};
        8'd49: e = {3'd2, 2'd1};
        8'd50: e = {3'd2, 2'd0};
        8'd51: e = {3'd1, 2'd2};
        8'd52: e = {3'd1, 2'd1};
        8'd53: e = {3'd1, 2'd2};
        8'd54: e = {3'd1, 2'd1};
        8'd55: e = {3'd2, 2'd1};
        8'd56: e = {3'd1, 2'd2};
        8'd57: e = {3'd1, 2'd1};
        8'd58: e = {3'd2, 2'd1};
        8'd59: e = {3'd3, 2'd1};
        8'd60: e = {3'd2, 2'd2};
        8'd61: e = {3'd1, 2'd2};
        8'd62: e = {3'd1, 2'd1};
        8'd63: e = {3'd1, 2'd2};
        8'd64: e = {3'd1, 2'd1};
        8'd65: e = {3'd2, 2'd1};
        8'd66: e = {3'd1, 2'd2};
        8'd67: e = {3'd1, 2'd1};
        8'd68: e = {3'd2, 2'd1};
        8'd69: e = {3'd3, 2'd1};
        8'd70: e = {3'd1, 2'd2};
        8'd71: e = {3'd1, 2'd1};
        8'd72: e = {3'd2, 2'd1};
        8'd73: e = {3'd3, 2'd1};
        8'd74: e = {3'd4, 2'd1};
        8'd75: e = {3'd5, 2'd2};
        8'd76: e = {3'd4, 2'd2};
        8'd77: e = {3'd3, 2'd2};
        8'd78: e = {3'd2, 2'd2};
        8'd79: e = {3'd1, 2'd2};
        8'd80: e = {3'd1, 2'd1};
        8'd81: e = {3'd4, 2'd2};
        8'd82: e = {3'd3, 2'd2};
        8'd83: e = {3'd2, 2'd2};
        8'd84: e = {3'd2, 2'd1};
        8'd85: e = {3'd2, 2'd0};
        8'd86: e = {3'd1, 2'd2};
        8'd87: e = {3'd1, 2'd1};
        8'd88: e = {3'd1, 2'd2};
        8'd89: e = {3'd1, 2'd1};
        8'd90: e = {3'd2, 2'd1};
        8'd91: e = {3'd1, 2'd2};
        8'd92: e = {3'd1, 2'd1};
        8'd93: e = {3'd2, 2'd1};
        8'd94: e = {3'd3, 2'd1};
        8'd95: e = {3'd4, 2'd2};
        8'd96: e = {3'd2, 2'd0};
        8'd97: e = {3'd1, 2'd2};
        8'd98: e = {3'd1, 2'd1};
        8'd99: e = {3'd1, 2'd2};
        8'd100: e = {3'd1, 2'd1};
        8'd101: e = {3'd2, 2'd1};
        8'd102: e = {3'd2, 2'd2};
        8'd103: e = {3'd1, 2'd2};
        8'd104: e = {3'd1, 2'd1};
        8'd105: e = {3'd1, 2'd2};
        8'd106: e = {3'd1, 2'd1};
        8'd107: e = {3'd2, 2'd1};
        8'd108: e = {3'd1, 2'd2};
        8'd109: e = {3'd1, 2'd1};
        8'd110: e = {3'd2, 2'd1};
        8'd111: e = {3'd3, 2'd1};
        8'd112: e = {3'd2, 2'd2};
        8'd113: e = {3'd1, 2'd2};
        8'd114: e = {3'd1, 2'd1};
        8'd115: e = {3'd1, 2'd2};
        8'd116: e = {3'd1, 2'd1};
        8'd117: e = {3'd2, 2'd1};
        8'd118: e = {3'd1, 2'd2};
        8'd119: e = {3'd1, 2'd1};
        8'd120: e = {3'd2, 2'd1};
        8'd121: e = {3'd3, 2'd1};
        8'd122: e = {3'd1, 2'd2};
        8'd123: e = {3'd1, 2'd1};
        8'd124: e = {3'd2, 2'd1};
        8'd125: e = {3'd3, 2'd1};
        8'd126: e = {3'd4, 2'd1};
        8'd127: e = {3'd3, 2'd0};
        8'd128: e = {3'd2, 2'd2};
        8'd129: e = {3'd1, 2'd2};
        8'd130: e = {3'd1, 2'd1};
        8'd131: e = {3'd2, 2'd2};
        8'd132: e = {3'd1, 2'd2};
        8'd133: e = {3'd1, 2'd1};
        8'd134: e = {3'd1, 2'd2};
        8'd135: e = {3'd1, 2'd1};
        8'd136: e = {3'd2, 2'd1};
        8'd137: e = {3'd2, 2'd2};
        8'd138: e = {3'd1, 2'd2};
        8'd139: e = {3'd1, 2'd1};
        8'd140: e = {3'd1, 2'd2};
        8'd141: e = {3'd1, 2'd1};
        8'd142: e = {3'd2, 2'd1};
        8'd143: e = {3'd1, 2'd2};
        8'd144: e = {3'd1, 2'd1};
        8'd145: e = {3'd2, 2'd1};
        8'd146: e = {3'd3, 2'd1};
        8'd147: e = {3'd2, 2'd2};
        8'd148: e = {3'd1, 2'd2};
        8'd149: e = {3'd1, 2'd1};
        8'd150: e = {3'd1, 2'd2};
        8'd151: e = {3'd1, 2'd1};
        8'd152: e = {3'd2, 2'd1};
        8'd153: e = {3'd1, 2'd2};
        8'd154: e = {3'd1, 2'd1};
        8'd155: e = {3'd2, 2'd1};
        8'd156: e = {3'd3, 2'd1};
        8'd157: e = {3'd1, 2'd2};
        8'd158: e = {3'd1, 2'd1};
        8'd159: e = {3'd2, 2'd1};
        8'd160: e = {3'd3, 2'd1};
        8'd161: e = {3'd4, 2'd1};
        8'd162: e = {3'd2, 2'd2};
        8'd163: e = {3'd1, 2'd2};
        8'd164: e = {3'd1, 2'd1};
        8'd165: e = {3'd1, 2'd2};
        8'd166: e = {3'd1, 2'd1};
        8'd167: e = {3'd2, 2'd1};
        8'd168: e = {3'd1, 2'd2};
        8'd169: e = {3'd1, 2'd1};
        8'd170: e = {3'd2, 2'd1};
        8'd171: e = {3'd3, 2'd1};
        8'd172: e = {3'd1, 2'd2};
        8'd173: e = {3'd1, 2'd1};
        8'd174: e = {3'd2, 2'd1};
        8'd175: e = {3'd3, 2'd1};
        8'd176: e = {3'd4, 2'd1};
        8'd177: e = {3'd1, 2'd2};
        8'd178: e = {3'd1, 2'd1};
        8'd179: e = {3'd2, 2'd1};
        8'd180: e = {3'd3, 2'd1};
        8'd181: e = {3'd4, 2'd1};
        8'd182: e = {3'd5, 2'd1};
        default: e = '0; endcase end
      3'd4: begin nn = 8'd181; case (ptr)
        8'd0: e = {3'd6, 2'd2};
        8'd1: e = {3'd5, 2'd2};
        8'd2: e = {3'd4, 2'd2};
        8'd3: e = {3'd3, 2'd2};
        8'd4: e = {3'd2, 2'd2};
        8'd5: e = {3'd1, 2'd2};
        8'd6: e = {3'd1, 2'd1};
        8'd7: e = {3'd5, 2'd2};
        8'd8: e = {3'd4, 2'd2};
        8'd9: e = {3'd3, 2'd2};
        8'd10: e = {3'd2, 2'd2};
        8'd11: e = {3'd1, 2'd2};
        8'd12: e = {3'd1, 2'd1};
        8'd13: e = {3'd4, 2'd2};
        8'd14: e = {3'd3, 2'd2};
        8'd15: e = {3'd2, 2'd2};
        8'd16: e = {3'd1, 2'd2};
        8'd17: e = {3'd1, 2'd1};
        8'd18: e = {3'd3, 2'd2};
        8'd19: e = {3'd2, 2'd2};
        8'd20: e = {3'd1, 2'd2};
        8'd21: e = {3'd1, 2'd1};
        8'd22: e = {3'd2, 2'd2};
        8'd23: e = {3'd1, 2'd2};
        8'd24: e = {3'd1, 2'd1};
        8'd25: e = {3'd3, 2'd1};
        8'd26: e = {3'd5, 2'd2};
        8'd27: e = {3'd4, 2'd2};
        8'd28: e = {3'd3, 2'd2};
        8'd29: e = {3'd2, 2'd2};
        8'd30: e = {3'd1, 2'd2};
        8'd31: e = {3'd1, 2'd1};
        8'd32: e = {3'd4, 2'd2};
        8'd33: e = {3'd3, 2'd2};
        8'd34: e = {3'd2, 2'd2};
        8'd35: e = {3'd1, 2'd2};
        8'd36: e = {3'd1, 2'd1};
        8'd37: e = {3'd3, 2'd2};
        8'd38: e = {3'd2, 2'd2};
        8'd39: e = {3'd2, 2'd1};
        8'd40: e = {3'd1, 2'd2};
        8'd41: e = {3'd1, 2'd1};
        8'd42: e = {3'd2, 2'd1};
        8'd43: e = {3'd3, 2'd1};
        8'd44: e = {3'd4, 2'd2};
        8'd45: e = {3'd3, 2'd2};
        8'd46: e = {3'd1, 2'd2};
        8'd47: e = {3'd1, 2'd1};
        8'd48: e = {3'd2, 2'd1};
        8'd49: e = {3'd2, 2'd0};
        8'd50: e = {3'd1, 2'd2};
        8'd51: e = {3'd1, 2'd1};
        8'd52: e = {3'd1, 2'd2};
        8'd53: e = {3'd1, 2'd1};
        8'd54: e = {3'd2, 2'd1};
        8'd55: e = {3'd1, 2'd2};
        8'd56: e = {3'd1, 2'd1};
        8'd57: e = {3'd2, 2'd1};
        8'd58: e = {3'd3, 2'd1};
        8'd59: e = {3'd2, 2'd2};
        8'd60: e = {3'd1, 2'd2};
        8'd61: e = {3'd1, 2'd1};
        8'd62: e = {3'd1, 2'd2};
        8'd63: e = {3'd1, 2'd1};
        8'd64: e = {3'd2, 2'd1};
        8'd65: e = {3'd1, 2'd2};
        8'd66: e = {3'd1, 2'd1};
        8'd67: e = {3'd2, 2'd1};
        8'd68: e = {3'd3, 2'd1};
        8'd69: e = {3'd1, 2'd2};
        8'd70: e = {3'd1, 2'd1};
        8'd71: e = {3'd2, 2'd1};
        8'd72: e = {3'd3, 2'd1};
        8'd73: e = {3'd4, 2'd1};
        8'd74: e = {3'd5, 2'd2};
        8'd75: e = {3'd4, 2'd2};
        8'd76: e = {3'd3, 2'd2};
        8'd77: e = {3'd2, 2'd2};
        8'd78: e = {3'd1, 2'd2};
        8'd79: e = {3'd1, 2'd1};
        8'd80: e = {3'd4, 2'd2};
        8'd81: e = {3'd3, 2'd2};
        8'd82: e = {3'd2, 2'd2};
        8'd83: e = {3'd1, 2'd2};
        8'd84: e = {3'd1, 2'd1};
        8'd85: e = {3'd3, 2'd3};
        8'd86: e = {3'd1, 2'd2};
        8'd87: e = {3'd1, 2'd1};
        8'd88: e = {3'd2, 2'd1};
        8'd89: e = {3'd1, 2'd2};
        8'd90: e = {3'd1, 2'd1};
        8'd91: e = {3'd2, 2'd1};
        8'd92: e = {3'd3, 2'd1};
        8'd93: e = {3'd4, 2'd2};
        8'd94: e = {3'd2, 2'd0};
        8'd95: e = {3'd1, 2'd2};
        8'd96: e = {3'd1, 2'd1};
        8'd97: e = {3'd1, 2'd2};
        8'd98: e = {3'd1, 2'd1};
        8'd99: e = {3'd2, 2'd1};
        8'd100: e = {3'd2, 2'd2};
        8'd101: e = {3'd1, 2'd2};
        8'd102: e = {3'd1, 2'd1};
        8'd103: e = {3'd1, 2'd2};
        8'd104: e = {3'd1, 2'd1};
        8'd105: e = {3'd2, 2'd1};
        8'd106: e = {3'd1, 2'd2};
        8'd107: e = {3'd1, 2'd1};
        8'd108: e = {3'd2, 2'd1};
        8'd109: e = {3'd3, 2'd1};
        8'd110: e = {3'd2, 2'd2};
        8'd111: e = {3'd1, 2'd2};
        8'd112: e = {3'd1, 2'd1};
        8'd113: e = {3'd1, 2'd2};
        8'd114: e = {3'd1, 2'd1};
        8'd115: e = {3'd2, 2'd1};
        8'd116: e = {3'd1, 2'd2};
        8'd117: e = {3'd1, 2'd1};
        8'd118: e = {3'd2, 2'd1};
        8'd119: e = {3'd3, 2'd1};
        8'd120: e = {3'd1, 2'd2};
        8'd121: e = {3'd1, 2'd1};
        8'd122: e = {3'd2, 2'd1};
        8'd123: e = {3'd3, 2'd1};
        8'd124: e = {3'd4, 2'd1};
        8'd125: e = {3'd3, 2'd0};
        8'd126: e = {3'd2, 2'd2};
        8'd127: e = {3'd1, 2'd2};
        8'd128: e = {3'd1, 2'd1};
        8'd129: e = {3'd2, 2'd2};
        8'd130: e = {3'd1, 2'd2};
        8'd131: e = {3'd1, 2'd1};
        8'd132: e = {3'd1, 2'd2};
        8'd133: e = {3'd1, 2'd1};
        8'd134: e = {3'd2, 2'd1};
        8'd135: e = {3'd2, 2'd2};
        8'd136: e = {3'd1, 2'd2};
        8'd137: e = {3'd1, 2'd1};
        8'd138: e = {3'd1, 2'd2};
        8'd139: e = {3'd1, 2'd1};
        8'd140: e = {3'd2, 2'd1};
        8'd141: e = {3'd1, 2'd2};
        8'd142: e = {3'd1, 2'd1};
        8'd143: e = {3'd2, 2'd1};
        8'd144: e = {3'd3, 2'd1};
        8'd145: e = {3'd2, 2'd2};
        8'd146: e = {3'd1, 2'd2};
        8'd147: e = {3'd1, 2'd1};
        8'd148: e = {3'd1, 2'd2};
        8'd149: e = {3'd1, 2'd1};
        8'd150: e = {3'd2, 2'd1};
        8'd151: e = {3'd1, 2'd2};
        8'd152: e = {3'd1, 2'd1};
        8'd153: e = {3'd2, 2'd1};
        8'd154: e = {3'd3, 2'd1};
        8'd155: e = {3'd1, 2'd2};
        8'd156: e = {3'd1, 2'd1};
        8'd157: e = {3'd2, 2'd1};
        8'd158: e = {3'd3, 2'd1};
        8'd159: e = {3'd4, 2'd1};
        8'd160: e = {3'd2, 2'd2};
        8'd161: e = {3'd1, 2'd2};
        8'd162: e = {3'd1, 2'd1};
        8'd163: e = {3'd1, 2'd2};
        8'd164: e = {3'd1, 2'd1};
        8'd165: e = {3'd2, 2'd1};
        8'd166: e = {3'd1, 2'd2};
        8'd167: e = {3'd1, 2'd1};
        8'd168: e = {3'd2, 2'd1};
        8'd169: e = {3'd3, 2'd1};
        8'd170: e = {3'd1, 2'd2};
        8'd171: e = {3'd1, 2'd1};
        8'd172: e = {3'd2, 2'd1};
        8'd173: e = {3'd3, 2'd1};
        8'd174: e = {3'd4, 2'd1};
        8'd175: e = {3'd1, 2'd2};
        8'd176: e = {3'd1, 2'd1};
        8'd177: e = {3'd2, 2'd1};
        8'd178: e = {3'd3, 2'd1};
        8'd179: e = {3'd4, 2'd1};
        8'd180: e = {3'd5, 2'd1};
        default: e = '0; endcase end
      default: ;
    endcase
    lg = e[4:2]; typ = e[1:0];
  end
endmodule
