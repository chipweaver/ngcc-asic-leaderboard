// Byte-stream SM3 with a direct-block compression engine. Word0 and byte0
// are most significant. Padding and prefix checkpoints are hardware state.
module aigis_matrix_sm3_mode12_count7_trial_v1 #(parameter integer ENABLE_DIRECT55=0,parameter integer ENABLE_CHECKPOINT=1) (
 input wire clk,input wire rst_n,
 input wire start,input wire save,input wire restore,
 // Enabled only by internal Hashgen clients. Byte-stream clients remain compatible.
 input wire direct55,input wire [439:0] direct_data,
 input wire in_valid,output wire in_ready,input wire [7:0] in_data,
 input wire finish,output reg digest_valid,output reg [255:0] digest,
 output wire busy
);
 localparam [2:0] IDLE=0,LOAD=1,ISSUE=2,WAIT_REPLY=3,HOLD=4;
 localparam [1:0] RESUME_INPUT=0,FINAL_BLOCK=1,SECOND_PAD=2;
 localparam [255:0] IV=256'h7380166f4914b2b9172442d7da8a0600a96f30bc163138aae38dee4db0fb0e4e;
 reg [2:0] state;
 reg [1:0] continuation;
 reg [255:0] chain,saved_chain;
 reg [511:0] partial,saved_partial;
 reg [6:0] byte_count,saved_count;
 reg [5:0] pos,saved_pos;
 // Exactly one compression can be owned. Abort clears ownership rather than
 // recycling a wrapping epoch tag. Replies of aborted work always drain.
 reg pending_owned;
 wire block_ready,block_valid,block_busy;
 wire [255:0] block_result;
 wire direct_start=(ENABLE_DIRECT55!=0)&&direct55;
 wire block_request=(state==ISSUE)&&!start&&!direct_start&&!restore&&rst_n;
 aigis_sm3_block u_block(.clk(clk),.rst_n(rst_n),
  .req_valid(block_request),.req_ready(block_ready),
  .req_state(chain),.req_block(partial),
  .rsp_valid(block_valid),.rsp_ready(1'b1),.rsp_state(block_result),.busy(block_busy));
 wire [63:0] bit_count={57'd0,byte_count}<<3;
 reg [511:0] padding_block;
 integer b;
 always @* begin
  padding_block=512'd0;
  for(b=0;b<64;b=b+1)begin
   if(b<pos)padding_block[511-b*8-:8]=partial[511-b*8-:8];
   else if(b==pos)padding_block[511-b*8-:8]=8'h80;
  end
  if(pos<=55)padding_block[63:0]=bit_count;
 end
 assign in_ready=(state==LOAD);
 assign busy=(state!=IDLE)&&(state!=HOLD);
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin
   state<=IDLE;continuation<=RESUME_INPUT;chain<=0;saved_chain<=0;
   partial<=0;saved_partial<=0;
   byte_count<=0;saved_count<=0;pos<=0;saved_pos<=0;
   pending_owned<=0;digest_valid<=0;digest<=0;
  end else if(start||direct_start)begin
   // 55 bytes fill exactly one padded SM3 block: 440 data bits, 0x80,
   // and the big-endian 64-bit length. The runtime context is sampled here.
   chain<=IV;
   partial<=direct_start?{direct_data,8'h80,64'd440}:512'd0;
   byte_count<=direct_start?7'd55:7'd0;pos<=direct_start?6'd55:6'd0;
   if(direct_start)continuation<=FINAL_BLOCK;
   state<=direct_start?ISSUE:LOAD;pending_owned<=0;digest_valid<=0;digest<=0;
  end else if(ENABLE_CHECKPOINT&&restore)begin
   chain<=saved_chain;partial<=saved_partial;byte_count<=saved_count;pos<=saved_pos;
   state<=LOAD;pending_owned<=0;digest_valid<=0;
  end else begin
   case(state)
    LOAD:begin
     if(ENABLE_CHECKPOINT&&save)begin
      saved_chain<=chain;saved_partial<=partial;saved_count<=byte_count;saved_pos<=pos;
     end else if(finish)begin
      partial<=padding_block;
      continuation<=(pos<=55)?FINAL_BLOCK:SECOND_PAD;
      state<=ISSUE;
     end else if(in_valid)begin
      byte_count<=byte_count+1'b1;pos<=pos+1'b1;
      if(pos==63)begin
       partial[7:0]<=in_data;
       continuation<=RESUME_INPUT;state<=ISSUE;
      end else partial[511-pos*8-:8]<=in_data;
     end
    end
    ISSUE:if(block_ready)begin pending_owned<=1;state<=WAIT_REPLY;end
    WAIT_REPLY:if(block_valid&&pending_owned)begin
     pending_owned<=0;chain<=block_result;
     case(continuation)
      RESUME_INPUT:begin partial<=0;state<=LOAD;end
      SECOND_PAD:begin
       partial<={448'd0,bit_count};continuation<=FINAL_BLOCK;state<=ISSUE;
      end
      default:begin digest<=block_result;digest_valid<=1;state<=HOLD;end
     endcase
    end
    default:begin end
   endcase
  end
 end
endmodule
