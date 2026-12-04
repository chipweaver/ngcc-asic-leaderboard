// Op13 private comparison. Binary values use signed-order byte prefixes.
// Whole-word unknown masking retains original SV relational X semantics.
module aigis_other_hint_byte_front_trial_v1(
 input wire signed[31:0] x,input wire[1:0] level,output wire[16:0] partial);
 wire signed[31:0] gamma=(level==2'd3)?32'sd521472:32'sd347648;
 wire signed[31:0] upper=32'sd4171777-gamma;
 wire[31:0] ux={~x[31],x[30:0]};
 wire[31:0] ul={~gamma[31],gamma[30:0]};
 wire[31:0] uu={~upper[31],upper[30:0]};
 genvar g;
 generate for(g=0;g<4;g=g+1)begin:gen_compare_byte
  assign partial[g]=(ux[8*g+:8]>ul[8*g+:8]);
  assign partial[4+g]=(ux[8*g+:8]==ul[8*g+:8]);
  assign partial[8+g]=(ux[8*g+:8]<uu[8*g+:8]);
  assign partial[12+g]=(ux[8*g+:8]==uu[8*g+:8]);
 end endgenerate
 assign partial[16]=((^x)^(^x))^((^gamma)^(^gamma));
endmodule

module aigis_other_hint_byte_back_trial_v1(
 input wire[16:0] partial,input wire b_nonzero,output wire flag);
 wire[3:0] lg=partial[3:0],le=partial[7:4];
 wire[3:0] ut=partial[11:8],ue=partial[15:12];
 wire above_lower=lg[3]|(le[3]&lg[2])|(le[3]&le[2]&lg[1])|(le[3]&le[2]&le[1]&lg[0]);
 wire below_upper=ut[3]|(ue[3]&ut[2])|(ue[3]&ue[2]&ut[1])|(ue[3]&ue[2]&ue[1]&ut[0]);
 assign flag=(above_lower&(below_upper|((&ue)&b_nonzero)))^partial[16];
endmodule
