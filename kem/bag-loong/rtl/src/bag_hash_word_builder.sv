// Pure word builder for the proven kind3(ID)/kind5(KDF) word-build states.
// Cache0 is the word containing the first needed payload byte; cache1 is its
// successor when needed. Every output byte is little-byte ordered in the word.
module bag_hash_word_builder #(parameter integer APPLY_MASK=1) (
 input wire is_kdf,input wire[10:0]word_index,
 input wire[14:0]hlen,pkbytes,corebytes,input wire[3:0]pkbase_low,
 input wire[511:0]secret,input wire[127:0]cache0,cache1,
 output wire[127:0]word_data);
 function automatic[63:0] reverse64(input[63:0]v);
  integer i;begin for(i=0;i<8;i=i+1)reverse64[i*8+:8]=v[(7-i)*8+:8];end
 endfunction
 wire[63:0]pk_length=reverse64({46'b0,pkbytes,3'b0});
 wire[63:0]ct_length=reverse64({46'b0,corebytes,3'b0});
 // Fixed literals are the original tag bytes in increasing byte addresses.
 wire[255:0]id_header={72'b0,pk_length,120'h31762f44492f676e6f6f4c2d474142};
 wire[767:0]kdf_header={16'b0,ct_length,secret,64'h0002000000000000,112'h31762f4b2f676e6f6f4c2d474142};
 reg[127:0]header_word;
 always@*begin
  header_word=0;
  if(is_kdf)case(word_index)
   0:header_word=kdf_header[0+:128];1:header_word=kdf_header[128+:128];
   2:header_word=kdf_header[256+:128];3:header_word=kdf_header[384+:128];
   4:header_word=kdf_header[512+:128];5:header_word=kdf_header[640+:128];
   default:header_word=0;
  endcase
  else case(word_index)
   0:header_word=id_header[0+:128];1:header_word=id_header[128+:128];
   default:header_word=0;
  endcase
 end
 wire[3:0]payload_offset=is_kdf?(word_index>=6?4'd2:4'd0):
                              (word_index>=2?pkbase_low-4'd7:pkbase_low);
 wire[255:0]aligned_pair={cache1,cache0}>>{payload_offset,3'b0};
 reg[127:0]payload_word;
 always@*begin
  payload_word=0;
  if(is_kdf)begin
   if(word_index==5)payload_word=aligned_pair[127:0]<<112;
   else if(word_index>5)payload_word=aligned_pair[127:0];
  end else begin
   if(word_index==1)payload_word=aligned_pair[127:0]<<56;
   else if(word_index>1)payload_word=aligned_pair[127:0];
  end
 end
 wire[16:0]tail_mask=(17'b1<<hlen[3:0])-1'b1;
 wire[15:0]live_bytes=(APPLY_MASK==0)?16'hffff:word_index<hlen[14:4]?16'hffff:
                      word_index==hlen[14:4]?tail_mask[15:0]:16'b0;
 wire[127:0]unmasked_word=header_word|payload_word;
 genvar q;
 generate for(q=0;q<16;q=q+1)begin:g_mask
  assign word_data[q*8+:8]=unmasked_word[q*8+:8]&{8{live_bytes[q]}};
 end endgenerate
endmodule
