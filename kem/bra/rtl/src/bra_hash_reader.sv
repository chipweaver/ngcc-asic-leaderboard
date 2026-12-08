// Three byte views concatenated into one hash stream. Physical memory reads
// are pipelined 1r/clock; the bounded queue preserves partial boundary words.
module bra_hash_reader(
 input clk,rst_n,start,input [47:0] segment_bases,segment_lengths,
 output reg done,output b_re,output [12:0] b_ra,input [63:0] b_rd,
 output out_valid,input out_ready,output [63:0] out_data);
 reg active,all_issued;
 reg [47:0] bases,lengths;
 reg [1:0] segment;
 reg [15:0] remaining;
 reg [12:0] address;
 reg [2:0] skip;
 reg pending;reg [2:0] pending_skip;reg [3:0] pending_take;
 reg [255:0] words,words_next;
 reg [5:0] count,count_next;
 wire consume=out_valid&&out_ready;
 wire [3:0] available=4'd8-{1'b0,skip};
 wire [3:0] take=remaining<available?remaining[3:0]:available;
 wire [5:0] after_pop=count-(consume?(count>=8?6'd8:count):6'd0);
 wire [63:0] shifted=b_rd>>{pending_skip,3'b0};
 reg [63:0] payload;
 reg [127:0] insertion;
 integer j;
 assign out_valid=active && (count>=8 || (all_issued&&!pending&&count!=0));
 assign out_data=words[63:0];
 // Reserve a complete future read response, including any response arriving
 // this cycle. The queue therefore never depends on the consumer advancing.
 assign b_re=active&&!all_issued&&remaining!=0&&count_next<=24;
 assign b_ra=address;
 always @* begin
  payload=0;
  for(j=0;j<8;j=j+1)if(j<pending_take)payload[j*8+:8]=shifted[j*8+:8];
  words_next=consume?words>>64:words;
  count_next=after_pop;
  // Only a 64-bit append and 0..7 byte alignment shift. Whole-word position
  // is a four-way slot selection, rather than a wide generic barrel shifter.
  insertion={64'b0,payload}<<{after_pop[2:0],3'b0};
  if(pending)begin
   case(after_pop[5:3])
    0:words_next[127:0]=words_next[127:0]|insertion;
    1:words_next[191:64]=words_next[191:64]|insertion;
    2:words_next[255:128]=words_next[255:128]|insertion;
    3:words_next[255:192]=words_next[255:192]|insertion[63:0];
    default:begin end
   endcase
   count_next=after_pop+pending_take;
  end
 end
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin
   active<=0;all_issued<=0;bases<=0;lengths<=0;segment<=0;
   remaining<=0;address<=0;skip<=0;pending<=0;pending_skip<=0;pending_take<=0;
   words<=0;count<=0;done<=0;
  end else begin
   done<=0;pending<=b_re;words<=words_next;count<=count_next;
   if(start&&!active)begin
    active<=1;all_issued<=0;bases<=segment_bases;lengths<=segment_lengths;segment<=0;
    remaining<=segment_lengths[15:0];address<=segment_bases[15:3];skip<=segment_bases[2:0];
    pending<=0;words<=0;count<=0;
   end else if(active)begin
    if(b_re)begin
     pending_skip<=skip;pending_take<=take;
     remaining<=remaining-take;address<=address+1;skip<=0;
    end
    if(remaining==0&&!all_issued)begin
     if(segment==2)all_issued<=1;
     else begin
      segment<=segment+1;
      if(segment==0)begin remaining<=lengths[31:16];address<=bases[31:19];skip<=bases[18:16];end
      else begin remaining<=lengths[47:32];address<=bases[47:35];skip<=bases[34:32];end
     end
    end
    if(all_issued&&!pending&&count_next==0)begin active<=0;done<=1;end
   end
  end
 end
endmodule
