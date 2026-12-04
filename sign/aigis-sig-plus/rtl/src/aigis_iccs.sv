// ICCS byte-message pseudoXOF, SM3/pseudohash512 and Hash_DRBG.
// DRNG Generate call boundaries are preserved, including zero-length calls.
// Derived from the selected ICCS reference auxfunc.c/drng.c algorithms.
module aigis_iccs_scalar #(parameter integer OUT_BYTES=1,parameter integer WITH_HMAC=1) (
 input wire clk,input wire rst_n,
 input wire cmd_valid,output wire cmd_ready,input wire [1:0] cmd_mode,
 input wire [63:0] cmd_inlen,input wire [31:0] cmd_outlen,
 input wire in_valid,output wire in_ready,input wire [7:0] in_data,
 output wire out_valid,input wire out_ready,output reg [8*OUT_BYTES-1:0] out_data,output wire out_last,
 output wire [2:0] out_count,output wire [OUT_BYTES-1:0] out_keep,
 output wire busy,output reg done,output reg error,
 output wire [439:0] context_v,output wire context_valid
);
 localparam [5:0] IDLE=0,BEGIN_JOB=1,PREFIX=2,INPUT=3,SAVE_PREFIX=4,COUNTER=5,
 FINISH=6,WAIT_HASH=7,EMIT=8,RESTORE=9,SEED_INPUT=10,DF_BEGIN=11,
 INTERNAL_FEED=12,DRNG_BEGIN=13,PH_FINISH=14,PH_WAIT=15,PH_OUTER=16,
 PH_COMBINE=17,COMPLETE=18,UPDATE_CSA=19,UPDATE_ADD=20,UPDATE_COMMIT=21;
 localparam [3:0] J_XOF=0,J_RAW=1,J_DF_V=2,J_DF_C=3,J_GENERATE=4,J_UPDATE=5,
 J_PH_INNER=6,J_PH_OUTER=7,J_PH_COMBINE=8;
 reg [5:0] state;
 reg [3:0] job;
 reg [1:0] mode;
 reg [63:0] inlen,received;
 reg [31:0] remaining,counter;
 reg [7:0] seed[0:65];
 reg [439:0] v,cvalue,reseed,data_value;
 reg[1:0]update_carry;reg reseed_carry;
 reg drng_valid,df_second,df_c;
 reg [8:0] feed_pos,feed_len;
 reg [6:0] emit_pos,emit_len;
 reg [511:0] output_buffer;
 reg [255:0] ph_h1,ph_inner;
 reg [1:0] suffix_pos;
 reg ph512;
 wire [255:0] hd,hd2;
 wire hr,hr2,hv,hv2;
 reg hs,hsv,hsr,hi,hf,hs2,hi2,hf2;
 reg hdirect55;
 reg [7:0] hb,hb2;
 wire unused_busy,unused_busy2;
 // Live only during UPDATE. High440 buffer bits hold Rnext, low68 hold S/K;
 // ph_h1 low32 holds selected Rword. PH/emit owners are inactive in these states.
 wire[33:0]update_s,update_k;
 wire[31:0]update_rw;
 wire[33:0]update_sum=output_buffer[33:0]+output_buffer[67:34];
 wire[32:0]reseed_sum={1'b0,ph_h1[31:0]}+{32'd0,reseed_carry};
 aigis_drng_update_word32 update_front(.v(v),.cvalue(cvalue),.reseed(reseed),.hd(hd),
  .index(feed_pos[3:0]),.carry(update_carry),.next_s(update_s),.next_k(update_k),.selected_rw(update_rw));

 localparam [511:0] HMAC_KEY=512'h5307f6d5eb6a3ced3d24c53cc9c82cce2f8936397023f0695c26c80c1ab182a71db02ba92f544018115a96e719662ca32b7c7efc0a6d2482150766ba6f655b8e;
 aigis_sm3 #(.ENABLE_DIRECT55(1)) u_sm3(.clk(clk),.rst_n(rst_n),.start(hs),.save(hsv),.restore(hsr),
  .direct55(hdirect55),.direct_data(data_value),
  .in_valid(hi),.in_ready(hr),.in_data(hb),.finish(hf),.digest_valid(hv),.digest(hd),.busy(unused_busy));
 generate if(WITH_HMAC!=0)begin:g_hmac
  aigis_sm3 u_sm3_hmac(.clk(clk),.rst_n(rst_n),.start(hs2),.save(1'b0),.restore(1'b0),
   .direct55(1'b0),.direct_data(440'd0),
   .in_valid(hi2),.in_ready(hr2),.in_data(hb2),.finish(hf2),.digest_valid(hv2),.digest(hd2),.busy(unused_busy2));
 end else begin:g_no_hmac
  assign hr2=1'b1;assign hv2=1'b0;assign hd2=256'b0;assign unused_busy2=1'b0;
 end endgenerate
 assign context_v=v;
 assign context_valid=drng_valid;
 assign cmd_ready=(state==IDLE);
 assign busy=(state!=IDLE);
 assign in_ready=(state==SEED_INPUT) || ((state==INPUT)&&hr&&(!ph512||hr2));
 assign out_valid=(state==EMIT);
 wire [6:0] emit_available=emit_len-emit_pos;
 wire [2:0] emit_count=(emit_available>=OUT_BYTES)?OUT_BYTES:emit_available[2:0];
 assign out_count=out_valid?emit_count:3'd0;
 assign out_keep=out_valid?((1<<emit_count)-1):0;
 assign out_last=out_valid&&(emit_pos+emit_count==emit_len)&&(remaining==emit_len);
 integer ob;
 always @* begin
  out_data=0;
  if(out_valid)for(ob=0;ob<OUT_BYTES;ob=ob+1)
   if(ob<emit_count)out_data[ob*8+:8]=output_buffer >> ((63-emit_pos-ob)*8);
 end
 // One feeder explicitly serializes all accesses to the two register contexts.
 always @* begin
  hs=0;hsv=0;hsr=0;hi=0;hf=0;hb=0;hs2=0;hi2=0;hf2=0;hb2=0;hdirect55=0;
  case(state)
   BEGIN_JOB: begin hs=1;hs2=ph512;end
   PREFIX: begin
    hi2=1;
    if(feed_pos<64) hb2=(HMAC_KEY >> ((63-feed_pos)*8))^8'h36;
    else hb2=(feed_pos==64)?8'h02:8'h00;
   end
   INPUT: begin hi=in_valid&&(!ph512||hr2);hb=in_data;hi2=ph512&&in_valid&&hr;hb2=in_data;end
   SAVE_PREFIX: hsv=hr;
   COUNTER: begin hi=1;hb=counter >> ((3-suffix_pos)*8);end
   FINISH: hf=hr;
   RESTORE: hsr=1;
   DF_BEGIN,PH_OUTER,PH_COMBINE: hs=1;
   DRNG_BEGIN: begin
    if(job==J_GENERATE)hdirect55=1'b1;
    else hs=1;
   end
   INTERNAL_FEED: begin
    hi=1;
    case(job)
     J_DF_V,J_DF_C: begin
      if(feed_pos==0) hb=df_second?8'h02:8'h01;
      else if(feed_pos<3) hb=0;
      else if(feed_pos==3) hb=8'h01;
      else if(feed_pos==4) hb=8'hb8;
      else if(job==J_DF_V) hb=seed[feed_pos-5];
      else if(feed_pos==5) hb=0;
      else hb=v >> ((60-feed_pos)*8);
     end
     J_UPDATE: hb=(feed_pos==0)?8'h03:(v >> ((55-feed_pos)*8));
     J_PH_OUTER: hb=(feed_pos<64)?((HMAC_KEY >> ((63-feed_pos)*8))^8'h5c):(ph_inner >> ((95-feed_pos)*8));
     J_PH_COMBINE: hb=(feed_pos<32)?(ph_inner >> ((31-feed_pos)*8)):(ph_h1 >> ((63-feed_pos)*8));
     default: hb=0;
    endcase
   end
   PH_FINISH: begin
    if(suffix_pos<2) begin hi=1;hb=(suffix_pos==0)?8'h02:8'h00;end
    else begin hf=hr&&hr2;hf2=hr&&hr2;end
   end
   default: begin end
  endcase
 end
 integer i;
 always @(posedge clk or negedge rst_n) begin
  if(!rst_n) begin
   state<=IDLE;job<=J_XOF;mode<=0;inlen<=0;received<=0;remaining<=0;counter<=1;
   v<=0;cvalue<=0;reseed<=0;data_value<=0;update_carry<=0;reseed_carry<=0;drng_valid<=0;df_second<=0;df_c<=0;
   feed_pos<=0;feed_len<=0;emit_pos<=0;emit_len<=0;output_buffer<=0;
   ph_h1<=0;ph_inner<=0;suffix_pos<=0;ph512<=0;done<=0;error<=0;
   for(i=0;i<66;i=i+1) seed[i]<=0;
  end else begin
   case(state)
    IDLE: if(cmd_valid) begin
     done<=0;error<=0;mode<=cmd_mode;inlen<=cmd_inlen;received<=0;remaining<=cmd_outlen;
     counter<=1;suffix_pos<=0;feed_pos<=0;ph512<=(cmd_mode==3&&cmd_outlen==64);
     if((cmd_mode==1&&cmd_inlen>66)||(cmd_mode==2&&!drng_valid)||
        (cmd_mode==3&&cmd_outlen!=32&&cmd_outlen!=64)||
        (WITH_HMAC==0&&cmd_mode==3&&cmd_outlen==64)||
        ((cmd_mode==0)&&cmd_inlen>64'h1ffffffffffffffb)||
        ((cmd_mode==3&&cmd_outlen==32)&&cmd_inlen>64'h1fffffffffffffff)||
        ((cmd_mode==3&&cmd_outlen==64)&&cmd_inlen>64'h1fffffffffffffbd)) begin error<=1;state<=COMPLETE;end
     else if(cmd_mode==1) begin drng_valid<=0;state<=(cmd_inlen==0)?DF_BEGIN:SEED_INPUT;df_second<=0;df_c<=0;end
     else if(cmd_mode==2) begin data_value<=v;job<=(cmd_outlen==0)?J_UPDATE:J_GENERATE;state<=DRNG_BEGIN;end
     else begin job<=(cmd_mode==0)?J_XOF:J_RAW;state<=BEGIN_JOB;end
    end
    BEGIN_JOB: begin
     if(ph512) begin state<=PREFIX;feed_pos<=0;end
     else if(inlen==0) state<=(mode==0)?SAVE_PREFIX:FINISH;
     else state<=INPUT;
    end
    PREFIX: if(hr2) begin
     if(feed_pos==65) begin state<=(inlen==0)?PH_FINISH:INPUT;suffix_pos<=0;end
     else feed_pos<=feed_pos+1'b1;
    end
    INPUT: if(in_valid&&in_ready) begin
     received<=received+1'b1;
     if(received+1==inlen) begin
      if(ph512) begin state<=PH_FINISH;suffix_pos<=0;end
      else state<=(mode==0)?SAVE_PREFIX:FINISH;
     end
    end
    SAVE_PREFIX: if(hr) begin state<=(remaining==0)?COMPLETE:COUNTER;suffix_pos<=0;end
    COUNTER: if(hr) begin
     if(suffix_pos==3) state<=FINISH;
     else suffix_pos<=suffix_pos+1'b1;
    end
    FINISH: if(hr) state<=WAIT_HASH;
    WAIT_HASH: if(hv) begin
     case(job)
      J_XOF,J_RAW,J_GENERATE: begin
       output_buffer<={hd,256'b0};emit_pos<=0;emit_len<=(remaining<32)?remaining[6:0]:7'd32;state<=EMIT;
      end
      J_DF_V: begin
       if(!df_second) begin v[439:184]<=hd;df_second<=1;state<=DF_BEGIN;end
       else begin v[183:0]<=hd[255:72];df_second<=0;df_c<=1;state<=DF_BEGIN;end
      end
      J_DF_C: begin
       if(!df_second) begin cvalue[439:184]<=hd;df_second<=1;state<=DF_BEGIN;end
       else begin cvalue[183:0]<=hd[255:72];reseed<=440'd1;drng_valid<=1;state<=COMPLETE;end
      end
      J_UPDATE: begin feed_pos<=0;update_carry<=0;reseed_carry<=1;state<=UPDATE_CSA;end
      J_PH_OUTER: begin ph_inner<=hd;state<=PH_COMBINE;end
      J_PH_COMBINE: begin output_buffer<={ph_h1,hd};emit_pos<=0;emit_len<=64;state<=EMIT;end
      default: begin error<=1;state<=COMPLETE;end
     endcase
    end
    // Original V/C/R and sticky owned hd remain unchanged until atomic commit.
    UPDATE_CSA: begin
     output_buffer[33:0]<=update_s;output_buffer[67:34]<=update_k;
     ph_h1[31:0]<=update_rw;state<=UPDATE_ADD;
    end
    UPDATE_ADD: begin
     if(feed_pos==13)begin
      data_value[439:416]<=update_sum[23:0];output_buffer[511:488]<=reseed_sum[23:0];
     end else begin
      data_value[feed_pos[3:0]*32+:32]<=update_sum[31:0];
      output_buffer[72+feed_pos[3:0]*32+:32]<=reseed_sum[31:0];
     end
     update_carry<=update_sum[33:32];reseed_carry<=reseed_sum[32];
     if(feed_pos==13)state<=UPDATE_COMMIT;
     else begin feed_pos<=feed_pos+9'd1;state<=UPDATE_CSA;end
    end
    UPDATE_COMMIT: begin v<=data_value;reseed<=output_buffer[511:72];state<=COMPLETE;end
    EMIT: if(out_ready) begin
     if(emit_pos+emit_count==emit_len) begin
      remaining<=remaining-emit_len;emit_pos<=0;
      if(job==J_GENERATE) begin
       if(remaining==emit_len) begin job<=J_UPDATE;state<=DRNG_BEGIN;end
       else begin data_value<=data_value+1'b1;state<=DRNG_BEGIN;end
      end else if(job==J_XOF&&remaining!=emit_len) begin counter<=counter+1'b1;state<=RESTORE;end
      else state<=COMPLETE;
     end else emit_pos<=emit_pos+emit_count;
    end
    RESTORE: begin state<=COUNTER;suffix_pos<=0;end
    SEED_INPUT: if(in_valid) begin
     seed[received[6:0]]<=in_data;received<=received+1'b1;
     if(received+1==inlen) state<=DF_BEGIN;
    end
    DF_BEGIN: begin job<=df_c?J_DF_C:J_DF_V;feed_pos<=0;feed_len<=df_c?9'd61:(inlen[8:0]+9'd5);state<=INTERNAL_FEED;end
    DRNG_BEGIN: begin
     feed_pos<=0;feed_len<=9'd56;
     // data_value was captured at command acceptance or prior EMIT retirement.
     state<=(job==J_GENERATE)?WAIT_HASH:INTERNAL_FEED;
    end
    INTERNAL_FEED: if(hr) begin
     if(feed_pos+1==feed_len) state<=FINISH;
     else feed_pos<=feed_pos+1'b1;
    end
    PH_FINISH: begin
     if(suffix_pos<2) begin if(hr) suffix_pos<=suffix_pos+1'b1;end
     else if(hr&&hr2) state<=PH_WAIT;
    end
    PH_WAIT: if(hv&&hv2) begin ph_h1<=hd;ph_inner<=hd2;state<=PH_OUTER;end
    PH_OUTER: begin job<=J_PH_OUTER;feed_pos<=0;feed_len<=96;state<=INTERNAL_FEED;end
    PH_COMBINE: begin job<=J_PH_COMBINE;feed_pos<=0;feed_len<=64;state<=INTERNAL_FEED;end
    COMPLETE: begin done<=1;state<=IDLE;end
    default: state<=IDLE;
   endcase
  end
 end
endmodule

// H8 parallel pseudoXOF / DRNG Hashgen. Eight independent, finite SM3
// contexts expose their true register/round hardware. The scalar context owns
// Instantiate and Generate state updates; parallel Hashgen never changes V.
module aigis_iccs #(parameter integer OUT_BYTES=1,parameter integer WITH_HMAC=1,parameter integer OVERLAP_UPDATE=0) (
 input wire clk,input wire rst_n,
 input wire cmd_valid,output wire cmd_ready,input wire [1:0] cmd_mode,
 input wire [63:0] cmd_inlen,input wire [31:0] cmd_outlen,
 input wire in_valid,output wire in_ready,input wire [7:0] in_data,
 output wire out_valid,input wire out_ready,output reg [8*OUT_BYTES-1:0] out_data,output wire out_last,
 output wire [2:0] out_count,output wire [OUT_BYTES-1:0] out_keep,
 output wire busy,output reg done,output reg error
);
 localparam [4:0] IDLE=0,SUB_START=1,SUB_WAIT=2,X_START=3,X_INPUT=4,
 X_SAVE=5,X_COUNTER=6,H_FINISH=7,H_WAIT=8,EMIT=9,X_RESTORE=10,
 D_START=11,UPDATE_START=13,UPDATE_WAIT=14,COMPLETE=15,WAIT_BOTH=16;
 reg [4:0] state;
 reg [1:0] mode;
 reg [63:0] input_length,input_count;
 reg [31:0] output_length,remaining,counter_base;
 reg [7:0] batch_length;
 reg [8:0] emitted;
 reg [1:0] suffix_pos;
 reg [439:0] lane_value[0:7];
 reg update_pending,update_waiting,update_done;
 wire scalar_ready,scalar_in_ready,scalar_out_valid,scalar_out_last;
 wire scalar_busy,scalar_done,scalar_error,context_valid;
 wire [8*OUT_BYTES-1:0] scalar_out_data;
 wire [2:0] scalar_out_count;
 wire [OUT_BYTES-1:0] scalar_out_keep;
 wire [439:0] context_v;
 wire updating=(state==UPDATE_START)||(state==UPDATE_WAIT)||
     ((OVERLAP_UPDATE!=0)&&(update_pending||update_waiting));
 aigis_iccs_scalar #(.OUT_BYTES(OUT_BYTES),.WITH_HMAC(WITH_HMAC)) u_scalar(
  .clk(clk),.rst_n(rst_n),
  .cmd_valid((state==SUB_START)||(state==UPDATE_START)||((OVERLAP_UPDATE!=0)&&update_pending)),.cmd_ready(scalar_ready),
  .cmd_mode(updating?2'd2:mode),.cmd_inlen(updating?64'd0:input_length),
  .cmd_outlen(updating?32'd0:output_length),
  .in_valid((state==SUB_WAIT)&&in_valid),.in_ready(scalar_in_ready),.in_data(in_data),
  .out_valid(scalar_out_valid),.out_ready((state==SUB_WAIT)&&out_ready),
  .out_data(scalar_out_data),.out_last(scalar_out_last),
  .out_count(scalar_out_count),.out_keep(scalar_out_keep),
  .busy(scalar_busy),.done(scalar_done),.error(scalar_error),
  .context_v(context_v),.context_valid(context_valid));
 wire [7:0] lane_ready,lane_valid;
 wire [255:0] lane_digest[0:7];
 wire all_ready=&lane_ready;
 wire all_valid=&lane_valid;
 wire lane_start=(state==X_START);
 wire lane_direct55=(state==D_START);
 wire lane_save=(state==X_SAVE)&&all_ready;
 wire lane_restore=(state==X_RESTORE);
 wire lane_finish=(state==H_FINISH)&&all_ready;
 wire lane_send=((state==X_INPUT)&&in_valid&&all_ready)||
                ((state==X_COUNTER)&&all_ready);
 genvar k;
 generate for(k=0;k<8;k=k+1)begin: g_hash_lane
  wire [31:0] lane_counter=counter_base+k;
  wire [7:0] byte_value=(state==X_INPUT)?in_data:
      (lane_counter >> ((3-suffix_pos)*8));
  wire unused_busy;
  aigis_sm3 #(.ENABLE_DIRECT55(1)) u_hash(.clk(clk),.rst_n(rst_n),.start(lane_start),
   .direct55(lane_direct55),.direct_data(lane_value[k]),
   .save(lane_save),.restore(lane_restore),.in_valid(lane_send),
   .in_ready(lane_ready[k]),.in_data(byte_value),.finish(lane_finish),
   .digest_valid(lane_valid[k]),.digest(lane_digest[k]),.busy(unused_busy));
 end endgenerate
 assign cmd_ready=(state==IDLE);
 assign busy=(state!=IDLE);
 assign in_ready=(state==SUB_WAIT)?scalar_in_ready:((state==X_INPUT)&&all_ready);
 assign out_valid=(state==SUB_WAIT)?scalar_out_valid:(state==EMIT);
 wire [8:0] batch_available={1'b0,batch_length}+9'd1-emitted;
 wire [2:0] parallel_count=(batch_available>=OUT_BYTES)?OUT_BYTES:batch_available[2:0];
 assign out_count=(state==SUB_WAIT)?scalar_out_count:((state==EMIT)?parallel_count:3'd0);
 assign out_keep=(state==SUB_WAIT)?scalar_out_keep:((state==EMIT)?((1<<parallel_count)-1):0);
 assign out_last=(state==SUB_WAIT)?scalar_out_last:
     ((state==EMIT)&&(remaining==parallel_count));
 integer ob;
 always @*begin
  out_data=0;
  if(state==SUB_WAIT)out_data=scalar_out_data;
  else if(state==EMIT)for(ob=0;ob<OUT_BYTES;ob=ob+1)
   if(ob<parallel_count)out_data[ob*8+:8]=lane_digest[emitted[7:5]] >> ((31-emitted[4:0]-ob)*8);
 end
 integer j;
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin
   state<=IDLE;mode<=0;input_length<=0;input_count<=0;
   output_length<=0;remaining<=0;counter_base<=1;
   batch_length<=0;emitted<=0;suffix_pos<=0;done<=0;error<=0;
   update_pending<=0;update_waiting<=0;update_done<=0;
   for(j=0;j<8;j=j+1)lane_value[j]<=0;
  end else begin
   // Original V is captured into lane_value at command acceptance. Only on
   // the following cycle can this independent exactly-once update launch.
   if(OVERLAP_UPDATE!=0)begin
    if(update_pending&&scalar_ready)begin update_pending<=0;update_waiting<=1;end
    if(update_waiting&&scalar_done)begin update_waiting<=0;update_done<=1;error<=scalar_error;end
   end
   case(state)
    IDLE: if(cmd_valid)begin
     mode<=cmd_mode;input_length<=cmd_inlen;input_count<=0;
     output_length<=cmd_outlen;remaining<=cmd_outlen;
     done<=0;error<=0;counter_base<=1;emitted<=0;
     update_pending<=0;update_waiting<=0;update_done<=0;
     if(cmd_mode==0&&cmd_inlen<=64'h1ffffffffffffffb)state<=X_START;
     else if(cmd_mode==2&&cmd_outlen!=0&&context_valid)begin
      for(j=0;j<8;j=j+1)lane_value[j]<=context_v+j;
      update_pending<=(OVERLAP_UPDATE!=0);
      state<=D_START;
     end else state<=SUB_START;
    end
    SUB_START: if(scalar_ready)state<=SUB_WAIT;
    SUB_WAIT: if(scalar_done)begin error<=scalar_error;state<=COMPLETE;end
    X_START: state<=(input_length==0)?X_SAVE:X_INPUT;
    X_INPUT: if(in_valid&&all_ready)begin
     input_count<=input_count+1'b1;
     if(input_count+1==input_length)state<=X_SAVE;
    end
    X_SAVE: if(all_ready)begin
     suffix_pos<=0;state<=(remaining==0)?COMPLETE:X_COUNTER;
    end
    X_COUNTER: if(all_ready)begin
     if(suffix_pos==3)state<=H_FINISH;
     else suffix_pos<=suffix_pos+1'b1;
    end
    X_RESTORE: begin suffix_pos<=0;state<=X_COUNTER;end
    // lane_value was registered on acceptance / prior batch retirement.
    // All eight wrappers latch their runtime contexts on this edge.
    D_START: state<=H_WAIT;
    H_FINISH: if(all_ready)state<=H_WAIT;
    H_WAIT: if(all_valid)begin
     batch_length<=(remaining>=256)?8'd255:(remaining[7:0]-1'b1);
     emitted<=0;state<=EMIT;
    end
    EMIT: if(out_ready)begin
     remaining<=remaining-parallel_count;
     if(remaining==parallel_count)begin
      if(mode==2)begin
       if(OVERLAP_UPDATE!=0)state<=(update_done||(update_waiting&&scalar_done))?COMPLETE:WAIT_BOTH;
       else state<=UPDATE_START;
      end else state<=COMPLETE;
     end
     else if(emitted+parallel_count=={1'b0,batch_length}+9'd1)begin
      emitted<=0;
      if(mode==2)begin
       for(j=0;j<8;j=j+1)lane_value[j]<=lane_value[j]+440'd8;
       state<=D_START;
      end else begin counter_base<=counter_base+32'd8;state<=X_RESTORE;end
     end else emitted<=emitted+parallel_count;
    end
    UPDATE_START: if(scalar_ready)state<=UPDATE_WAIT;
    UPDATE_WAIT: if(scalar_done)begin error<=scalar_error;state<=COMPLETE;end
    WAIT_BOTH: if(update_done||(update_waiting&&scalar_done))state<=COMPLETE;
    COMPLETE: begin done<=1;state<=IDLE;end
    default: state<=IDLE;
   endcase
  end
 end
endmodule
