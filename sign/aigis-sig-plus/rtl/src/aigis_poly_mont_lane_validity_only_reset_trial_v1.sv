// Engineering E: D state/pipeline, hierarchical closed-form 8bit-block carry lookahead; default full signed32.
module aigis_poly_mont_lane_validity_only_reset_trial_v1 #(parameter integer B_BITS=32)(input wire clk,rst_n,input wire in_valid, input wire signed[31:0]a,b,output wire out_valid,output reg signed[31:0]result);
reg[10:0]valid; reg signed[31:0]a0,b0;
reg signed[16:0]pp1[0:15]; reg[63:0]csa2[0:5],csa3[0:1];
reg[63:0]product4; reg[31:0]qi5[0:1],phi5; reg signed[31:0]t6; reg[31:0]phi6;
reg[63:0]tq7[0:1];reg[31:0]phi7,phi8,tqhi8,reduced9;
// Hierarchical combinational adders; registers/owners remain exactly the D pipeline.
wire[63:0] add_product4;
wire[31:0] add_t6,add_reduce9;
aigis_mont_block_cla64 u_add_product4(.x(csa3[0]),.y(csa3[1]),.sum(add_product4));
aigis_mont_block_cla32 u_add_t6(.x(qi5[0]),.y(qi5[1]),.sum(add_t6));
aigis_mont_block_cla32 u_add_reduce9(.x(~phi8),.y(tqhi8),.sum(add_reduce9));
generate if(B_BITS!=26 && B_BITS!=32)begin:g_illegal_B_BITS
 AIGIS_MONT_E_UNSUPPORTED_B_BITS_MUST_NOT_ELABORATE unsupported_configuration();
end endgenerate
wire signed[17:0] mul0=$signed({1'b0,a0[0+:8]})*$signed({1'b0,b0[0+:8]});
wire[63:0] term0={{47{pp1[0][16]}},pp1[0]}<<0;
wire signed[17:0] mul1=$signed({1'b0,a0[0+:8]})*$signed({1'b0,b0[8+:8]});
wire[63:0] term1={{47{pp1[1][16]}},pp1[1]}<<8;
wire signed[17:0] mul2=$signed({1'b0,a0[0+:8]})*$signed({1'b0,b0[16+:8]});
wire[63:0] term2={{47{pp1[2][16]}},pp1[2]}<<16;
wire signed[17:0] mul3=$signed({1'b0,a0[0+:8]})*$signed({b0[31],b0[24+:8]});
wire[63:0] term3={{47{pp1[3][16]}},pp1[3]}<<24;
wire signed[17:0] mul4=$signed({1'b0,a0[8+:8]})*$signed({1'b0,b0[0+:8]});
wire[63:0] term4={{47{pp1[4][16]}},pp1[4]}<<8;
wire signed[17:0] mul5=$signed({1'b0,a0[8+:8]})*$signed({1'b0,b0[8+:8]});
wire[63:0] term5={{47{pp1[5][16]}},pp1[5]}<<16;
wire signed[17:0] mul6=$signed({1'b0,a0[8+:8]})*$signed({1'b0,b0[16+:8]});
wire[63:0] term6={{47{pp1[6][16]}},pp1[6]}<<24;
wire signed[17:0] mul7=$signed({1'b0,a0[8+:8]})*$signed({b0[31],b0[24+:8]});
wire[63:0] term7={{47{pp1[7][16]}},pp1[7]}<<32;
wire signed[17:0] mul8=$signed({1'b0,a0[16+:8]})*$signed({1'b0,b0[0+:8]});
wire[63:0] term8={{47{pp1[8][16]}},pp1[8]}<<16;
wire signed[17:0] mul9=$signed({1'b0,a0[16+:8]})*$signed({1'b0,b0[8+:8]});
wire[63:0] term9={{47{pp1[9][16]}},pp1[9]}<<24;
wire signed[17:0] mul10=$signed({1'b0,a0[16+:8]})*$signed({1'b0,b0[16+:8]});
wire[63:0] term10={{47{pp1[10][16]}},pp1[10]}<<32;
wire signed[17:0] mul11=$signed({1'b0,a0[16+:8]})*$signed({b0[31],b0[24+:8]});
wire[63:0] term11={{47{pp1[11][16]}},pp1[11]}<<40;
wire signed[17:0] mul12=$signed({a0[31],a0[24+:8]})*$signed({1'b0,b0[0+:8]});
wire[63:0] term12={{47{pp1[12][16]}},pp1[12]}<<24;
wire signed[17:0] mul13=$signed({a0[31],a0[24+:8]})*$signed({1'b0,b0[8+:8]});
wire[63:0] term13={{47{pp1[13][16]}},pp1[13]}<<32;
wire signed[17:0] mul14=$signed({a0[31],a0[24+:8]})*$signed({1'b0,b0[16+:8]});
wire[63:0] term14={{47{pp1[14][16]}},pp1[14]}<<40;
wire signed[17:0] mul15=$signed({a0[31],a0[24+:8]})*$signed({b0[31],b0[24+:8]});
wire[63:0] term15={{47{pp1[15][16]}},pp1[15]}<<48;
wire[63:0] mul_l0_0_s=term0^term1^term2;
wire[63:0] mul_l0_0_c=((term0&term1)|(term0&term2)|(term1&term2))<<1;
wire[63:0] mul_l0_1_s=term3^term4^term5;
wire[63:0] mul_l0_1_c=((term3&term4)|(term3&term5)|(term4&term5))<<1;
wire[63:0] mul_l0_2_s=term6^term7^term8;
wire[63:0] mul_l0_2_c=((term6&term7)|(term6&term8)|(term7&term8))<<1;
wire[63:0] mul_l0_3_s=term9^term10^term11;
wire[63:0] mul_l0_3_c=((term9&term10)|(term9&term11)|(term10&term11))<<1;
wire[63:0] mul_l0_4_s=term12^term13^term14;
wire[63:0] mul_l0_4_c=((term12&term13)|(term12&term14)|(term13&term14))<<1;
wire[63:0] mul_l1_0_s=mul_l0_0_s^mul_l0_0_c^mul_l0_1_s;
wire[63:0] mul_l1_0_c=((mul_l0_0_s&mul_l0_0_c)|(mul_l0_0_s&mul_l0_1_s)|(mul_l0_0_c&mul_l0_1_s))<<1;
wire[63:0] mul_l1_1_s=mul_l0_1_c^mul_l0_2_s^mul_l0_2_c;
wire[63:0] mul_l1_1_c=((mul_l0_1_c&mul_l0_2_s)|(mul_l0_1_c&mul_l0_2_c)|(mul_l0_2_s&mul_l0_2_c))<<1;
wire[63:0] mul_l1_2_s=mul_l0_3_s^mul_l0_3_c^mul_l0_4_s;
wire[63:0] mul_l1_2_c=((mul_l0_3_s&mul_l0_3_c)|(mul_l0_3_s&mul_l0_4_s)|(mul_l0_3_c&mul_l0_4_s))<<1;
wire[63:0] mul_l2_0_s=mul_l1_0_s^mul_l1_0_c^mul_l1_1_s;
wire[63:0] mul_l2_0_c=((mul_l1_0_s&mul_l1_0_c)|(mul_l1_0_s&mul_l1_1_s)|(mul_l1_0_c&mul_l1_1_s))<<1;
wire[63:0] mul_l2_1_s=mul_l1_1_c^mul_l1_2_s^mul_l1_2_c;
wire[63:0] mul_l2_1_c=((mul_l1_1_c&mul_l1_2_s)|(mul_l1_1_c&mul_l1_2_c)|(mul_l1_2_s&mul_l1_2_c))<<1;
wire[63:0] prod_l0_0_s=csa2[0]^csa2[1]^csa2[2];
wire[63:0] prod_l0_0_c=((csa2[0]&csa2[1])|(csa2[0]&csa2[2])|(csa2[1]&csa2[2]))<<1;
wire[63:0] prod_l0_1_s=csa2[3]^csa2[4]^csa2[5];
wire[63:0] prod_l0_1_c=((csa2[3]&csa2[4])|(csa2[3]&csa2[5])|(csa2[4]&csa2[5]))<<1;
wire[63:0] prod_l1_0_s=prod_l0_0_s^prod_l0_0_c^prod_l0_1_s;
wire[63:0] prod_l1_0_c=((prod_l0_0_s&prod_l0_0_c)|(prod_l0_0_s&prod_l0_1_s)|(prod_l0_0_c&prod_l0_1_s))<<1;
wire[63:0] prod_l2_0_s=prod_l1_0_s^prod_l1_0_c^prod_l0_1_c;
wire[63:0] prod_l2_0_c=((prod_l1_0_s&prod_l1_0_c)|(prod_l1_0_s&prod_l0_1_c)|(prod_l1_0_c&prod_l0_1_c))<<1;
wire[31:0] qi_l0_0_s=product4[31:0]^(product4[31:0]<<29)^~(product4[31:0]<<25);
wire[31:0] qi_l0_0_c=((product4[31:0]&(product4[31:0]<<29))|(product4[31:0]&~(product4[31:0]<<25))|((product4[31:0]<<29)&~(product4[31:0]<<25)))<<1;
wire[31:0] qi_l0_1_s=(product4[31:0]<<14)^(product4[31:0]<<12)^(product4[31:0]<<11);
wire[31:0] qi_l0_1_c=(((product4[31:0]<<14)&(product4[31:0]<<12))|((product4[31:0]<<14)&(product4[31:0]<<11))|((product4[31:0]<<12)&(product4[31:0]<<11)))<<1;
wire[31:0] qi_l1_0_s=qi_l0_0_s^qi_l0_0_c^qi_l0_1_s;
wire[31:0] qi_l1_0_c=((qi_l0_0_s&qi_l0_0_c)|(qi_l0_0_s&qi_l0_1_s)|(qi_l0_0_c&qi_l0_1_s))<<1;
wire[31:0] qi_l2_0_s=qi_l1_0_s^qi_l1_0_c^qi_l0_1_c;
wire[31:0] qi_l2_0_c=((qi_l1_0_s&qi_l1_0_c)|(qi_l1_0_s&qi_l0_1_c)|(qi_l1_0_c&qi_l0_1_c))<<1;
wire[31:0] qi_l3_0_s=qi_l2_0_s^qi_l2_0_c^32'd1;
wire[31:0] qi_l3_0_c=((qi_l2_0_s&qi_l2_0_c)|(qi_l2_0_s&32'd1)|(qi_l2_0_c&32'd1))<<1;
wire[63:0] signed_t={{32{t6[31]}},t6};
wire[63:0] tq_l0_0_s=signed_t^(signed_t<<22)^~(signed_t<<14);
wire[63:0] tq_l0_0_c=((signed_t&(signed_t<<22))|(signed_t&~(signed_t<<14))|((signed_t<<22)&~(signed_t<<14)))<<1;
wire[63:0] tq_l0_1_s=~(signed_t<<12)^~(signed_t<<11)^64'd3;
wire[63:0] tq_l0_1_c=((~(signed_t<<12)&~(signed_t<<11))|(~(signed_t<<12)&64'd3)|(~(signed_t<<11)&64'd3))<<1;
wire[63:0] tq_l1_0_s=tq_l0_0_s^tq_l0_0_c^tq_l0_1_s;
wire[63:0] tq_l1_0_c=((tq_l0_0_s&tq_l0_0_c)|(tq_l0_0_s&tq_l0_1_s)|(tq_l0_0_c&tq_l0_1_s))<<1;
wire[63:0] tq_l2_0_s=tq_l1_0_s^tq_l1_0_c^tq_l0_1_c;
wire[63:0] tq_l2_0_c=((tq_l1_0_s&tq_l1_0_c)|(tq_l1_0_s&tq_l0_1_c)|(tq_l1_0_c&tq_l0_1_c))<<1;
wire[63:0] tq_value8;
aigis_mont_block_cla64 u_add_tq8(.x(tq7[0]),.y(tq7[1]),.sum(tq_value8));
assign out_valid=valid[10];
// Only validity owners and the externally visible held result retain async reset.
always @(posedge clk or negedge rst_n)begin
 if(!rst_n)begin valid<=0;result<=0;end
 else begin
  valid<={valid[9:0],in_valid};
  if(valid[9])result<=reduced9;
 end
end
// Internal feed-forward payload is fully overwritten before each valid consumer.
// No rst_n data/enable gate: harmless captures while reset is held have no owner.
always @(posedge clk)begin
if(in_valid)begin a0<=a;b0<=(B_BITS==26)?$signed({{6{b[25]}},b[25:0]}):b;end
if(valid[0])begin
pp1[0]<=mul0[16:0];
pp1[1]<=mul1[16:0];
pp1[2]<=mul2[16:0];
pp1[3]<=mul3[16:0];
pp1[4]<=mul4[16:0];
pp1[5]<=mul5[16:0];
pp1[6]<=mul6[16:0];
pp1[7]<=mul7[16:0];
pp1[8]<=mul8[16:0];
pp1[9]<=mul9[16:0];
pp1[10]<=mul10[16:0];
pp1[11]<=mul11[16:0];
pp1[12]<=mul12[16:0];
pp1[13]<=mul13[16:0];
pp1[14]<=mul14[16:0];
pp1[15]<=mul15[16:0];
end if(valid[1])begin
csa2[0]<=mul_l2_0_s;
csa2[1]<=mul_l2_0_c;
csa2[2]<=mul_l2_1_s;
csa2[3]<=mul_l2_1_c;
csa2[4]<=mul_l0_4_c;
csa2[5]<=term15;
end if(valid[2])begin
csa3[0]<=prod_l2_0_s;
csa3[1]<=prod_l2_0_c;
end if(valid[3])product4<=add_product4;
if(valid[4])begin phi5<=product4[63:32];qi5[0]<=qi_l3_0_s;qi5[1]<=qi_l3_0_c;end
if(valid[5])begin phi6<=phi5;t6<=add_t6;end
if(valid[6])begin phi7<=phi6;tq7[0]<=tq_l2_0_s;tq7[1]<=tq_l2_0_c;end
if(valid[7])begin phi8<=phi7;tqhi8<=tq_value8[63:32];end
if(valid[8])reduced9<=~add_reduce9;
end
endmodule
