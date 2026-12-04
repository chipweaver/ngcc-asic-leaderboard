// Fixed32-bank write/read-address route; every NTT packet uses32 distinct 1RW banks.
module aigis_poly_write_route_pe16_draft(input wire[511:0]value_a,value_b,input wire[6:0]slot,
 input wire is_nt,input wire[3:0]stage_shift,batch,input wire[4:0]block_index,
 output wire[31:0]enables,output wire[351:0]addresses,output wire[1023:0]words);
 reg[3:0]hi,hi_b;
 always @*begin
  hi=batch;hi_b=batch;
  case(stage_shift)
   5:begin hi={batch[2:0],1'b0};hi_b={batch[2:0],1'b1};end
   6:begin hi={batch[2:1],1'b0,batch[0]};hi_b={batch[2:1],1'b1,batch[0]};end
   7:begin hi={batch[2],1'b0,batch[1:0]};hi_b={batch[2],1'b1,batch[1:0]};end
   8:begin hi={1'b0,batch[2:0]};hi_b={1'b1,batch[2:0]};end
   default:begin end
  endcase
 end
 wire[3:0]base_hi=is_nt?hi:block_index[4:1];
 wire[4:0]key=slot[4:0]^{4'd0,(^base_hi)};
 wire[1023:0]logical_words;
 genvar j;generate for(j=0;j<32;j=j+1)begin:logical_word
  reg[31:0]nword;
  always @*begin
   nword=0;
   case(stage_shift)
    0:nword=((j>>0)&1)?value_b[32*((j&0)|((j>>1)<<0))+:32]:value_a[32*((j&0)|((j>>1)<<0))+:32];
    1:nword=((j>>1)&1)?value_b[32*((j&1)|((j>>2)<<1))+:32]:value_a[32*((j&1)|((j>>2)<<1))+:32];
    2:nword=((j>>2)&1)?value_b[32*((j&3)|((j>>3)<<2))+:32]:value_a[32*((j&3)|((j>>3)<<2))+:32];
    3:nword=((j>>3)&1)?value_b[32*((j&7)|((j>>4)<<3))+:32]:value_a[32*((j&7)|((j>>4)<<3))+:32];
    4:nword=((j>>4)&1)?value_b[32*((j&15)|((j>>5)<<4))+:32]:value_a[32*((j&15)|((j>>5)<<4))+:32];
    5,6,7,8:nword=((j&1)==batch[3])?value_a[32*(j/2)+:32]:value_b[32*(j/2)+:32];
    default:begin end
   endcase
  end
  assign logical_words[32*j+:32]=is_nt?nword:value_a[32*(j%16)+:32];
  wire[4:0]logical_bank=j^key;
  assign enables[j]=is_nt?1'b1:(logical_bank[4]==block_index[0]);
  wire role_b=logical_bank[0]^batch[3];
  wire[3:0]bank_hi=(is_nt&&stage_shift>=5&&role_b)?hi_b:base_hi;
  assign addresses[11*j+:11]={slot,bank_hi};
 end endgenerate
 aigis_poly_xor_route_pe16_draft route(.words(logical_words),.key(key),.routed(words));
endmodule
