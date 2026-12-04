// Fixed original fold widths; purely combinational, no pipeline or range change.
// lo22 + signed_hi*22527, modulo the original output width.
// 22527=2^14+2^12+2^11-1. Compress six terms, then one prefix CPA.
module aigis_other_fold_22527_csa_prefix_trial_v1 #(
 parameter integer INPUT_WIDTH=32,OUTPUT_WIDTH=25
)(input wire signed[INPUT_WIDTH-1:0] x,
 output wire signed[OUTPUT_WIDTH-1:0] value);
 generate if(!((INPUT_WIDTH==32&&OUTPUT_WIDTH==25)||
               (INPUT_WIDTH==25&&OUTPUT_WIDTH==24)))begin:g_unsupported
  AIGIS_OTHER_FOLD_UNSUPPORTED_FIXED_WIDTHS must_not_elaborate();
 end endgenerate
 wire[OUTPUT_WIDTH-1:0] lo={{(OUTPUT_WIDTH-22){1'b0}},x[21:0]};
 wire[OUTPUT_WIDTH-1:0] hi={{(OUTPUT_WIDTH-(INPUT_WIDTH-22)){x[INPUT_WIDTH-1]}},x[INPUT_WIDTH-1:22]};
 wire[OUTPUT_WIDTH-1:0] h14=hi<<14,h12=hi<<12,h11=hi<<11,nh=~hi;
 wire[OUTPUT_WIDTH-1:0] one={{(OUTPUT_WIDTH-1){1'b0}},1'b1};
 wire[OUTPUT_WIDTH-1:0] s1=lo^h14^h12;
 wire[OUTPUT_WIDTH-1:0] c1=((lo&h14)|(lo&h12)|(h14&h12))<<1;
 wire[OUTPUT_WIDTH-1:0] s2=h11^nh^one;
 wire[OUTPUT_WIDTH-1:0] c2=((h11&nh)|(h11&one)|(nh&one))<<1;
 wire[OUTPUT_WIDTH-1:0] s3=s1^c1^s2;
 wire[OUTPUT_WIDTH-1:0] c3=((s1&c1)|(s1&s2)|(c1&s2))<<1;
 wire[OUTPUT_WIDTH-1:0] s4=s3^c3^c2;
 wire[OUTPUT_WIDTH-1:0] c4=((s3&c3)|(s3&c2)|(c3&c2))<<1;
 wire[OUTPUT_WIDTH-1:0] p[0:5],g[0:5];
 assign p[0]=s4^c4;assign g[0]=s4&c4;
 genvar stage,bit_index;
 generate for(stage=0;stage<5;stage=stage+1)begin:g_prefix
  localparam integer DISTANCE=1<<stage;
  for(bit_index=0;bit_index<OUTPUT_WIDTH;bit_index=bit_index+1)begin:g_bit
   if(bit_index>=DISTANCE)begin:g_join
    assign g[stage+1][bit_index]=g[stage][bit_index]|(p[stage][bit_index]&g[stage][bit_index-DISTANCE]);
    assign p[stage+1][bit_index]=p[stage][bit_index]&p[stage][bit_index-DISTANCE];
   end else begin:g_copy
    assign g[stage+1][bit_index]=g[stage][bit_index];
    assign p[stage+1][bit_index]=p[stage][bit_index];
   end
  end
 end endgenerate
 // Original arithmetic yields a whole unknown word if either split contains
 // X/Z. This is zero for every binary input, not a simulation-only condition.
 wire unknown_word=(^x)^(^x);
 assign value=(p[0]^{g[5][OUTPUT_WIDTH-2:0],1'b0})^{OUTPUT_WIDTH{unknown_word}};
endmodule
