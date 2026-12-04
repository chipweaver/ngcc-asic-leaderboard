// Exact norm-carry graph cut after original prefix distances1,2.
// No latency in these combinational helpers; lane owns the16 async-reset bits.
module aigis_other_norm_prefix_front_trial_v1(
 input wire[31:0]a,bound,output wire[6:0]group_p,
 output wire[7:0]group_g,output wire msb_xor);
 wire negative=a[31];
 wire[32:0] x={1'b0,(a ^ {32{negative}})};
 wire[32:0] y={1'b0,~bound};
 wire[32:0] z=negative ? 33'd2 : 33'd0;
 wire[32:0] csa_s=x^y^z;
 wire[32:0] majority=(x&y)|(x&z)|(y&z);
 wire[32:0] csa_c={majority[31:0],1'b0};
 wire[31:0] prefix_p[0:2],prefix_g[0:2];
 assign prefix_p[0]=csa_s[31:0]^csa_c[31:0];
 assign prefix_g[0]=csa_s[31:0]&csa_c[31:0];
 genvar stage,bit_index,group_index;
 generate for(stage=0;stage<2;stage=stage+1)begin:gen_prefix_stage
  for(bit_index=0;bit_index<32;bit_index=bit_index+1)begin:gen_prefix_bit
   if(bit_index >= (1<<stage))begin:gen_combine
    assign prefix_g[stage+1][bit_index]=prefix_g[stage][bit_index] |
      (prefix_p[stage][bit_index] & prefix_g[stage][bit_index-(1<<stage)]);
    assign prefix_p[stage+1][bit_index]=prefix_p[stage][bit_index] &
      prefix_p[stage][bit_index-(1<<stage)];
   end else begin:gen_copy
    assign prefix_g[stage+1][bit_index]=prefix_g[stage][bit_index];
    assign prefix_p[stage+1][bit_index]=prefix_p[stage][bit_index];
   end
  end
 end
 for(group_index=0;group_index<8;group_index=group_index+1)begin:gen_group_g
  assign group_g[group_index]=prefix_g[2][4*group_index+3];
 end
 for(group_index=1;group_index<8;group_index=group_index+1)begin:gen_group_p
  assign group_p[group_index-1]=prefix_p[2][4*group_index+3];
 end endgenerate
 assign msb_xor=csa_s[32]^csa_c[32];
endmodule
module aigis_other_norm_prefix_back_trial_v1(
 input wire[6:0]group_p,input wire[7:0]group_g,
 input wire msb_xor,output wire flag);
 wire[7:0] prefix_p[0:3],prefix_g[0:3];
 // Group0 propagate is outside the carry32 dependency cone (initial carry0).
 assign prefix_p[0]={group_p,1'b0};assign prefix_g[0]=group_g;
 genvar stage,bit_index;
 generate for(stage=0;stage<3;stage=stage+1)begin:gen_prefix_stage
  for(bit_index=0;bit_index<8;bit_index=bit_index+1)begin:gen_prefix_bit
   if(bit_index >= (1<<stage))begin:gen_combine
    assign prefix_g[stage+1][bit_index]=prefix_g[stage][bit_index] |
      (prefix_p[stage][bit_index] & prefix_g[stage][bit_index-(1<<stage)]);
    assign prefix_p[stage+1][bit_index]=prefix_p[stage][bit_index] &
      prefix_p[stage][bit_index-(1<<stage)];
   end else begin:gen_copy
    assign prefix_g[stage+1][bit_index]=prefix_g[stage][bit_index];
    assign prefix_p[stage+1][bit_index]=prefix_p[stage][bit_index];
   end
  end
 end endgenerate
 assign flag=msb_xor^prefix_g[3][7];
endmodule
