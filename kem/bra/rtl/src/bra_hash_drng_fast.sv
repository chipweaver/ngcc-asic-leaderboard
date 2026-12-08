// Eight physical SM3 cores, runtime pseudohash512 and official NGCC DRNG.
// A command is indivisible. FIFO reservations include in-flight compressions.
module bra_hash_drng_fast(
 input wire clk,rst_n,input wire cmd_valid,output wire cmd_ready,
 input wire [1:0] cmd_kind,cmd_ctx,input wire [15:0] cmd_bytes,input wire [511:0] cmd_seed,
 input wire in_valid,output wire in_ready,input wire [63:0] in_data,
 output wire out_valid,input wire out_ready,output reg [63:0] out_data,output reg done
);
 localparam [255:0] IV=256'h7380166f4914b2b9172442d7da8a0600a96f30bc163138aae38dee4db0fb0e4e;
 localparam [255:0] IPAD_CV=256'h313eb6a448bef2d536e50983d44b6bab9f2008548371a799073ed128d0a8dd79;
 localparam [255:0] OPAD_CV=256'h747cc75de966127aa24ac00f62ab5c3f1dd5568d84c3306505fff7c2b97f411a;
 localparam IDLE=0,H_START=1,H_STREAM=2,H_OUT_START=3,H_OUT_WAIT=4,H2_START=5,H2_WAIT=6,H2_PAD=7,H2_FINISH=8,H_OUTPUT=9,
 I_START=10,I_WAIT=11,I_NEXT=12,I_WAIT2=13,G_RUN=14,G_FINISH=15;
 reg [3:0] state;
 reg [1:0] ctx;
 reg [2:0] ctx_valid;
 reg [439:0] vctx[0:2],cctx[0:2],rctx[0:2];
 reg [511:0] seed;
 reg [15:0] message_len,gen_remaining;
 reg [439:0] original_v,data_v;
 reg [255:0] h1,inner,k1,h2;
 reg got_a,got_b;
 reg [5:0] output_ix;
 reg init_c;
 reg [255:0] init_cv0,init_cv1;
 reg [7:0] core_start;
 wire [7:0] core_ready,core_done;
 reg [511:0] core_block[0:7];
 reg [255:0] core_cv[0:7];
 wire [255:0] core_digest[0:7];
 wire [1:0] word_ready,word_start,word_done;
 wire [511:0] word_block[0:1];
 wire [255:0] word_cv[0:1],word_digest[0:1];
 wire word_fire=in_valid && in_ready;
 genvar g;
 generate for(g=0;g<8;g=g+1)begin:cores
  bra_sm3_block_fast u_core(.clk(clk),.rst_n(rst_n),.start(core_start[g]),.block_data(core_block[g]),.initial_cv(core_cv[g]),.ready(core_ready[g]),.done(core_done[g]),.digest(core_digest[g]));
 end endgenerate
 bra_sm3_word_fast word_a(.clk(clk),.rst_n(rst_n),.start(state==H_START),.msg_bytes(message_len),.prefix_mode(1'b0),.initial_cv(IV),
 .word_valid(word_fire),.word_ready(word_ready[0]),.word_data(in_data),.block_start(word_start[0]),.block_data(word_block[0]),.block_cv(word_cv[0]),.block_done(core_done[0]),.block_digest(core_digest[0]),.done(word_done[0]),.digest(word_digest[0]));
 bra_sm3_word_fast word_b(.clk(clk),.rst_n(rst_n),.start(state==H_START),.msg_bytes(message_len),.prefix_mode(1'b1),.initial_cv(IPAD_CV),
 .word_valid(word_fire),.word_ready(word_ready[1]),.word_data(in_data),.block_start(word_start[1]),.block_data(word_block[1]),.block_cv(word_cv[1]),.block_done(core_done[1]),.block_digest(core_digest[1]),.done(word_done[1]),.digest(word_digest[1]));
 // Sixteen actual digest slots, with ordered reservation and retirement.
 reg [255:0] queue_data[0:15];
 reg [15:0] queue_valid;
 reg [3:0] queue_head,queue_tail;
 reg [4:0] queue_count;
 reg [3:0] core_slot[0:6];
 reg [6:0] busy;
 reg [2:0] issue_core;
 reg [11:0] blocks_left;
 reg [1:0] gen_word;
 wire gen_valid=state==G_RUN && queue_valid[queue_head];
 wire retire_digest=gen_valid && out_ready && (gen_word==3 || gen_remaining<=8);
 wire issue=state==G_RUN && blocks_left!=0 && queue_count<16 && (!busy[issue_core] || core_done[issue_core]) && core_ready[issue_core];
 reg [2:0] update_state;
 reg [255:0] update_h;
 reg update_ready;
 reg [3:0] update_limb;
 reg [447:0] update_v,update_r;
 wire [447:0] padded_v={8'b0,vctx[ctx]};
 wire [447:0] padded_c={8'b0,cctx[ctx]};
 wire [447:0] padded_r={8'b0,rctx[ctx]};
 wire [447:0] padded_h={192'b0,update_h};
 reg [1:0] update_carry;
 reg counter_carry;
 reg [33:0] update_sum;
 reg [32:0] counter_sum;
 integer i,j,k;
 reg [511:0] init_block0,init_block1,init_last;
 assign cmd_ready=rst_n && state==IDLE && (cmd_kind==0 || (cmd_ctx<3 && (cmd_kind==1 || (cmd_kind==2 && ctx_valid[cmd_ctx]))));
 assign in_ready=state==H_STREAM && (&word_ready);
 assign out_valid=rst_n && (state==H_OUTPUT || gen_valid);
 always @*begin
  init_block0=0;init_block1=0;init_last=0;
  init_block0[511-:40]=40'h01000001b8;init_block1[511-:40]=40'h02000001b8;
  if(!init_c)begin
   for(j=0;j<59;j=j+1)begin init_block0[471-8*j-:8]=seed[8*j+:8];init_block1[471-8*j-:8]=seed[8*j+:8];end
   for(j=0;j<5;j=j+1)init_last[511-8*j-:8]=seed[8*(j+59)+:8];
   init_last[471-:8]=8'h80;init_last[63:0]=64'd552;
  end else begin
   for(j=0;j<55;j=j+1)begin init_block0[463-8*j-:8]=original_v[439-8*j-:8];init_block1[463-8*j-:8]=original_v[439-8*j-:8];end
   init_block0[23-:8]=8'h80;init_block1[23-:8]=8'h80;init_last[63:0]=64'd488;
  end
  core_start=0;
  for(i=0;i<8;i=i+1)begin core_block[i]=0;core_cv[i]=IV;end
  if(state==H_START || state==H_STREAM)begin
   core_start[1:0]=word_start;
   core_block[0]=word_block[0];core_cv[0]=word_cv[0];core_block[1]=word_block[1];core_cv[1]=word_cv[1];
  end
  if(state==H_OUT_START)begin
   core_start[1]=1;core_cv[1]=OPAD_CV;core_block[1]={inner,8'h80,184'b0,64'd768};
  end
  if(state==H2_START)begin core_start[1]=1;core_block[1]={k1,h1};end
  if(state==H2_PAD)begin core_start[1]=1;core_cv[1]=init_cv1;core_block[1]={8'h80,440'b0,64'd512};end
  if(state==I_START)begin core_start[1:0]=2'b11;core_block[0]=init_block0;core_block[1]=init_block1;end
  if(state==I_NEXT)begin core_start[1:0]=2'b11;core_block[0]=init_last;core_block[1]=init_last;core_cv[0]=init_cv0;core_cv[1]=init_cv1;end
  if(issue)begin core_start[issue_core]=1;core_block[issue_core]={data_v,8'h80,64'd440};end
  if(update_state==1)begin core_start[7]=1;core_block[7]={8'h03,original_v,8'h80,56'b0};end
  if(update_state==3)begin core_start[7]=1;core_cv[7]=update_h;core_block[7]={448'b0,64'd448};end
  update_sum={2'b0,padded_v[32*update_limb+:32]}+{2'b0,padded_c[32*update_limb+:32]}+
   {2'b0,padded_r[32*update_limb+:32]}+{2'b0,padded_h[32*update_limb+:32]}+update_carry;
  counter_sum={1'b0,padded_r[32*update_limb+:32]}+counter_carry;
  out_data=0;
  for(j=0;j<8;j=j+1)begin
   if(state==H_OUTPUT)begin
    if(output_ix+j<32)out_data[8*j+:8]=h1[255-8*(output_ix+j)-:8];
    else out_data[8*j+:8]=h2[255-8*(output_ix+j-32)-:8];
   end else if(gen_valid && j<gen_remaining)out_data[8*j+:8]=queue_data[queue_head][255-8*(8*gen_word+j)-:8];
  end
 end
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin
   state<=IDLE;ctx<=0;ctx_valid<=0;seed<=0;message_len<=0;gen_remaining<=0;original_v<=0;data_v<=0;
   h1<=0;inner<=0;k1<=0;h2<=0;got_a<=0;got_b<=0;output_ix<=0;init_c<=0;init_cv0<=0;init_cv1<=0;done<=0;
   queue_valid<=0;queue_head<=0;queue_tail<=0;queue_count<=0;busy<=0;issue_core<=0;blocks_left<=0;gen_word<=0;
   update_state<=0;update_h<=0;update_ready<=0;update_limb<=0;update_v<=0;update_r<=0;update_carry<=0;counter_carry<=0;
  end else begin
   done<=0;
   if(state==H_STREAM)begin
    if(word_done[0])begin h1<=word_digest[0];got_a<=1;end
    if(word_done[1])begin inner<=word_digest[1];got_b<=1;end
   end
   if(state==G_RUN)begin
    for(k=0;k<7;k=k+1)if(core_done[k] && busy[k])begin queue_data[core_slot[k]]<=core_digest[k];queue_valid[core_slot[k]]<=1;busy[k]<=0;end
    if(issue)begin
     busy[issue_core]<=1;core_slot[issue_core]<=queue_tail;queue_tail<=queue_tail+1'b1;
     issue_core<=issue_core==6?0:issue_core+1'b1;blocks_left<=blocks_left-1'b1;data_v<=data_v+440'd1;
    end
    case({issue,retire_digest})2'b10:queue_count<=queue_count+1'b1;2'b01:queue_count<=queue_count-1'b1;default:begin end endcase
    if(gen_valid && out_ready)begin
     gen_remaining<=gen_remaining>8?gen_remaining-8:0;
     if(retire_digest)begin queue_valid[queue_head]<=0;queue_head<=queue_head+1'b1;gen_word<=0;end
     else gen_word<=gen_word+1'b1;
    end
   end
   case(update_state)
    1:update_state<=2;
    2:if(core_done[7])begin update_h<=core_digest[7];update_state<=3;end
    3:update_state<=4;
    4:if(core_done[7])begin update_h<=core_digest[7];update_limb<=0;update_carry<=0;counter_carry<=1;update_state<=5;end
    5:begin
     update_v[32*update_limb+:32]<=update_sum[31:0];update_r[32*update_limb+:32]<=counter_sum[31:0];
     update_carry<=update_sum[33:32];counter_carry<=counter_sum[32];
     if(update_limb==13)update_state<=6;else update_limb<=update_limb+1'b1;
    end
    6:begin vctx[ctx]<=update_v[439:0];rctx[ctx]<=update_r[439:0];update_ready<=1;update_state<=0;end
    default:begin end
   endcase
   case(state)
    IDLE:if(cmd_valid && cmd_ready)begin
     ctx<=cmd_ctx;
     if(cmd_kind==0)begin message_len<=cmd_bytes;got_a<=0;got_b<=0;state<=H_START;end
     else if(cmd_kind==1)begin seed<=cmd_seed;init_c<=0;ctx_valid[cmd_ctx]<=0;state<=I_START;end
     else begin
      original_v<=vctx[cmd_ctx];data_v<=vctx[cmd_ctx];gen_remaining<=cmd_bytes;blocks_left<=({1'b0,cmd_bytes}+17'd31)>>5;
      queue_valid<=0;queue_head<=0;queue_tail<=0;queue_count<=0;gen_word<=0;busy<=0;issue_core<=0;
      update_ready<=0;update_state<=1;state<=G_RUN;
     end
    end
    H_START:state<=H_STREAM;
    H_STREAM:if(got_a && got_b)state<=H_OUT_START;
    H_OUT_START:state<=H_OUT_WAIT;
    H_OUT_WAIT:if(core_done[1])begin k1<=core_digest[1];state<=H2_START;end
    H2_START:state<=H2_WAIT;
    H2_WAIT:if(core_done[1])begin init_cv1<=core_digest[1];state<=H2_PAD;end
    H2_PAD:state<=H2_FINISH;
    H2_FINISH:if(core_done[1])begin h2<=core_digest[1];output_ix<=0;state<=H_OUTPUT;end
    H_OUTPUT:if(out_ready)begin output_ix<=output_ix+8;if(output_ix==56)begin done<=1;state<=IDLE;end end
    I_START:begin got_a<=0;got_b<=0;state<=I_WAIT;end
    I_WAIT:begin
     if(core_done[0])begin init_cv0<=core_digest[0];got_a<=1;end
     if(core_done[1])begin init_cv1<=core_digest[1];got_b<=1;end
     if(got_a && got_b)state<=I_NEXT;
    end
    I_NEXT:begin got_a<=0;got_b<=0;state<=I_WAIT2;end
    I_WAIT2:begin
     if(core_done[0])begin init_cv0<=core_digest[0];got_a<=1;end
     if(core_done[1])begin init_cv1<=core_digest[1];got_b<=1;end
     if(got_a && got_b)begin
      if(!init_c)begin original_v<={init_cv0,init_cv1[255:72]};vctx[ctx]<={init_cv0,init_cv1[255:72]};init_c<=1;state<=I_START;end
      else begin cctx[ctx]<={init_cv0,init_cv1[255:72]};rctx[ctx]<=440'd1;ctx_valid[ctx]<=1;done<=1;state<=IDLE;end
     end
    end
    G_RUN:if(gen_remaining==0 && blocks_left==0 && queue_count==0 && update_ready)begin state<=IDLE;done<=1;end
    default:state<=IDLE;
   endcase
  end
 end
endmodule
