// Fixed32-bank five-stage XOR permutation. No arithmetic payload changes.
module aigis_poly_xor_route_pe16_draft(input wire[1023:0] words,input wire[4:0] key,output wire[1023:0] routed);
 wire[1023:0] stage_words[0:5];assign stage_words[0]=words;
 genvar s,j;generate for(s=0;s<5;s=s+1)begin:stage_mux
  for(j=0;j<32;j=j+1)begin:word_mux
   assign stage_words[s+1][32*j+:32]=key[s]?stage_words[s][32*(j^(1<<s))+:32]:stage_words[s][32*j+:32];
  end
 end endgenerate
 assign routed=stage_words[5];
endmodule
