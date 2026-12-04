// Fixed16-lane return route; full four-bit batch is an owned descriptor.
module aigis_poly_read_route_pe16_draft(input wire[1023:0]words,input wire[6:0]slot,
 input wire is_nt,input wire[3:0]stage_shift,batch,input wire[4:0]block_index,
 output wire[511:0]value_a,value_b);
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
 wire parity=is_nt?(^hi):(^block_index[4:1]);
 wire[1023:0]logical_words;
 aigis_poly_xor_route_pe16_draft route(.words(words),.key(slot[4:0]^{4'd0,parity}),.routed(logical_words));
 genvar l;generate for(l=0;l<16;l=l+1)begin:lane
  reg[31:0]na,nb;
  always @*begin
   na=0;nb=0;
   case(stage_shift)
    0:begin na=logical_words[32*((l&0)|((l>>0)<<1))+:32];nb=logical_words[32*(((l&0)|((l>>0)<<1))+1)+:32];end
    1:begin na=logical_words[32*((l&1)|((l>>1)<<2))+:32];nb=logical_words[32*(((l&1)|((l>>1)<<2))+2)+:32];end
    2:begin na=logical_words[32*((l&3)|((l>>2)<<3))+:32];nb=logical_words[32*(((l&3)|((l>>2)<<3))+4)+:32];end
    3:begin na=logical_words[32*((l&7)|((l>>3)<<4))+:32];nb=logical_words[32*(((l&7)|((l>>3)<<4))+8)+:32];end
    4:begin na=logical_words[32*((l&15)|((l>>4)<<5))+:32];nb=logical_words[32*(((l&15)|((l>>4)<<5))+16)+:32];end
    5,6,7,8:begin na=batch[3]?logical_words[32*(2*l+1)+:32]:logical_words[32*(2*l)+:32];nb=batch[3]?logical_words[32*(2*l)+:32]:logical_words[32*(2*l+1)+:32];end
    default:begin end
   endcase
  end
  wire[31:0]aligned=block_index[0]?logical_words[32*(l+16)+:32]:logical_words[32*l+:32];
  assign value_a[l*32+:32]=is_nt?na:aligned;
  assign value_b[l*32+:32]=is_nt?nb:aligned;
 end endgenerate
endmodule
