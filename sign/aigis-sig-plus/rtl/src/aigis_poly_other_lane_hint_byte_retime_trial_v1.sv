// Eight registered stages. Arithmetic widths match the private signed32 ABI.
// Descriptor op/level/bound are stable until every pipeline item retires.
module aigis_poly_other_lane_hint_byte_retime_trial_v1(input wire clk,rst_n,input wire in_valid,
 input wire[3:0] op,input wire[1:0] level,input wire[31:0] bound,
 input wire signed[31:0] a,b,output wire out_valid,
 output reg signed[31:0] result,low_result,output reg norm_flag,hint_flag);
 reg[7:0] valid;reg signed[31:0] av[0:6],hv[1:6],b0,bprod2;
 reg[6:0] bnz;reg signed[24:0] fold1;reg signed[23:0] fold2;
 reg signed[31:0] can3,lp4,lr5,lf6;
 integer j;
 wire signed[31:0] gamma=(level==3)?32'sd521472:32'sd347648;
 wire signed[31:0] factor=(level==3)?32'sd1042944:32'sd695296;
 wire signed[31:0] rconst=(level==3)?32'sd4095:32'sd16383;
 wire[4:0] rshift=(level==3)?5'd13:5'd15;
 wire signed[31:0] maxh=(level==3)?32'sd3:32'sd5;
 reg[6:0] norm_p2;reg[7:0] norm_g2;reg norm_msb2;
 wire[6:0] norm_front_p;wire[7:0] norm_front_g;wire norm_front_msb,norm_stage2;
 wire signed[31:0] rounded_hv2;
 aigis_other_round_csa_prefix_trial_v1 u_round_hv2(.x(hv[1]),.level(level),.value(rounded_hv2));
 aigis_other_norm_prefix_front_trial_v1 u_norm_front(.a(av[0]),.bound(bound),.group_p(norm_front_p),.group_g(norm_front_g),.msb_xor(norm_front_msb));
 aigis_other_norm_prefix_back_trial_v1 u_norm_back(.group_p(norm_p2),.group_g(norm_g2),.msb_xor(norm_msb2),.flag(norm_stage2));
 wire[31:0] add_partial,add_value;wire[7:0] add_carry;wire add_unknown;
 aigis_other_addsub_nibble_front_trial_v1 u_add_front(.a(av[0]),.b(b0),.subtract(op==4'd5),.sum0(add_partial),.carry0(add_carry),.unknown_word(add_unknown));
 aigis_other_addsub_nibble_back_trial_v1 u_add_back(.sum0(av[1]),.carry0(norm_g2),.subtract(op==4'd5),.unknown_word(norm_p2[0]),.value(add_value));
 wire signed[24:0] fold1_next;wire signed[23:0] fold2_next;
 aigis_other_fold_22527_csa_prefix_trial_v1 #(.INPUT_WIDTH(32),.OUTPUT_WIDTH(25)) u_fold1(.x(av[0]),.value(fold1_next));
 aigis_other_fold_22527_csa_prefix_trial_v1 #(.INPUT_WIDTH(25),.OUTPUT_WIDTH(24)) u_fold2(.x(fold1),.value(fold2_next));
 wire[16:0] hint_front_partial;wire hint_retimed_flag;
 aigis_other_hint_byte_front_trial_v1 u_hint_front(.x(av[0]),.level(level),.partial(hint_front_partial));
 aigis_other_hint_byte_back_trial_v1 u_hint_back(.partial(av[1][16:0]),.b_nonzero(bnz[1]),.flag(hint_retimed_flag));
 wire signed[23:0] fold2_pos=(fold2<0)?fold2+24'sd4171777:fold2;
 // Binary signed32 product in Z/(2^32):347648*(level3?3:2).
 function automatic signed[31:0] mul_factor32(input signed[31:0] x,input[1:0] lev);
  reg[31:0] p;
  begin
   p=x*32'd347648;
   mul_factor32=(lev==2'd3)?(p+(p<<1)):(p<<1);
  end
 endfunction
 assign out_valid=valid[7];
 always @(posedge clk or negedge rst_n)begin
 if(!rst_n)begin
 norm_p2<=0;norm_g2<=0;norm_msb2<=0;
 valid<=0;bnz<=0;b0<=0;fold1<=0;fold2<=0;can3<=0;lp4<=0;lr5<=0;lf6<=0;result<=0;low_result<=0;norm_flag<=0;hint_flag<=0;
 for(j=0;j<7;j=j+1)av[j]<=0;for(j=1;j<7;j=j+1)hv[j]<=0;
 end else begin
 valid<={valid[6:0],in_valid};
 if(in_valid)begin av[0]<=a;b0<=b;bnz[0]<=b!=0;end
 for(j=1;j<7;j=j+1)if(valid[j-1])begin av[j]<=av[j-1];bnz[j]<=bnz[j-1];end
 for(j=3;j<7;j=j+1)if(valid[j-1])hv[j]<=hv[j-1];
 if(valid[0])begin
 fold1<=fold1_next;
 hv[1]<=(op==8)?((av[0]+rconst)>>>rshift):((av[0]+32'sd127)>>>7);
 case(op)
 // For op4/5 av[1] is an unowned partial word until valid[1].
 // Reuse norm partial storage: operations are mutually exclusive and stable
 // until drain. No simultaneous norm/add owner or new reset state is added.
 4,5:begin av[1]<=add_partial;norm_g2<=add_carry;norm_p2[0]<=add_unknown;end
 14:av[1]<=av[0]<<<rshift;
 11:begin norm_p2<=norm_front_p;norm_g2<=norm_front_g;norm_msb2<=norm_front_msb;end
 13:av[1]<={15'd0,hint_front_partial};
 default:begin end
 endcase
 end
 if(valid[1])begin
 if(op==4||op==5)av[2]<=add_value;
 if(op==11)av[2]<={31'd0,norm_stage2};
 if(op==13)av[2]<={31'd0,hint_retimed_flag};
 fold2<=fold2_next;
 if(op==8)begin hv[2]<=hv[1];av[2]<=av[1]-(hv[1]<<<rshift);end
 else hv[2]<=rounded_hv2;
 // b0 is overwritten by following issues; op15's B product must be bound at stage1.
 end
 if(valid[2])begin
 can3<=(fold2_pos>=24'sd4171777)?fold2_pos-24'sd4171777:fold2_pos;
 if(op!=8)hv[3]<=(hv[2]>maxh)?32'sd0:hv[2];
 if(op==15)av[3]<=av[2]-bprod2;
 end
 if(valid[3])begin
 lp4<=mul_factor32(hv[3],level);
 if(op==6)av[4]<=can3;
 if(op==7)av[4]<=(can3>32'sd2085888)?can3-32'sd4171777:can3;
 end
 if(valid[4])lr5<=av[4]-lp4;
 if(valid[5])lf6<=(lr5>32'sd2085888)?lr5-32'sd4171777:lr5;
 if(valid[6])begin
 result<=av[6];low_result<=0;norm_flag<=0;hint_flag<=0;
 case(op)
 8:begin result<=hv[6];low_result<=av[6];end
 9:begin result<=hv[6];low_result<=lf6;end
 10:begin
 if(!bnz[6])result<=hv[6];
 else if(lf6>0)result<=(hv[6]==maxh)?32'sd0:hv[6]+32'sd1;
 else result<=(hv[6]==0)?maxh:hv[6]-32'sd1;
 end
 11:begin result<=0;norm_flag<=av[6][0];end
 13:hint_flag<=av[6][0];
 default:begin end
 endcase
 end
 end end
 // Separate two-stage B constant product keeps each item's B association.
 reg signed[31:0] bp1;
 always @(posedge clk or negedge rst_n)begin
 if(!rst_n)begin bp1<=0;bprod2<=0;end
 else begin if(valid[0])bp1<=mul_factor32(b0,level);if(valid[1])bprod2<=bp1;end
 end
endmodule
