// Isolated validity-owned payload reset candidate; only private mode1/2 4/0/7 contract.
// PRIVATE MATRIX mode1/2 specialization; modes0/3 intentionally reject.
// OUT_BYTES4/RECEIVED_BITS7 match the current matrix-thread integration.
// ICCS byte-message pseudoXOF, SM3/pseudohash512 and Hash_DRBG.
// DRNG Generate call boundaries are preserved, including zero-length calls.
// Derived from the selected ICCS reference auxfunc.c/drng.c algorithms.
module aigis_matrix_drng_mode12_payload_reset_count7_trial_v1 #(parameter integer OUT_BYTES=1,parameter integer WITH_HMAC=1,parameter integer RECEIVED_BITS=64) (
 input wire clk,input wire rst_n,input wire cancel,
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
 reg [63:0] inlen;
 reg [RECEIVED_BITS-1:0] received;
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
 aigis_matrix_sm3_mode12_count7_trial_v1 #(.ENABLE_DIRECT55(1),.ENABLE_CHECKPOINT(0)) u_sm3(.clk(clk),.rst_n(rst_n),.start(hs),.save(hsv),.restore(hsr),
  .direct55(hdirect55),.direct_data(data_value),
  .in_valid(hi),.in_ready(hr),.in_data(hb),.finish(hf),.digest_valid(hv),.digest(hd),.busy(unused_busy));
 // Private mode1/2 path has no pseudohash/HMAC owner.
 assign hr2=1'b1;assign hv2=1'b0;assign hd2=256'b0;assign unused_busy2=1'b0;
 assign context_v=v;
 assign context_valid=drng_valid;
 assign cmd_ready=(state==IDLE)&&!cancel;
 assign busy=(state!=IDLE);
 assign in_ready=(state==SEED_INPUT);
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
   FINISH: hf=hr;
   DF_BEGIN: hs=1;
   DRNG_BEGIN: begin
    if(job==J_GENERATE)hdirect55=!cancel;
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
     default: hb=0;
    endcase
   end
   default: begin end
  endcase
 end
 always @(posedge clk or negedge rst_n) begin
  if(!rst_n) begin
   state<=IDLE;job<=J_XOF;mode<=0;inlen<=0;received<=0;remaining<=0;counter<=1;
   v<=0;update_carry<=0;reseed_carry<=0;drng_valid<=0;df_second<=0;df_c<=0;
   feed_pos<=0;feed_len<=0;emit_pos<=0;emit_len<=0;
   ph_h1<=0;ph_inner<=0;suffix_pos<=0;ph512<=0;done<=0;error<=0;
  end else if(cancel)begin state<=IDLE;drng_valid<=0;done<=0;error<=0;update_carry<=0;reseed_carry<=0;feed_pos<=0;end else begin
   case(state)
    IDLE: if(cmd_valid) begin
     done<=0;error<=0;mode<=cmd_mode;inlen<=cmd_inlen;received<=0;remaining<=cmd_outlen;
     counter<=1;suffix_pos<=0;feed_pos<=0;ph512<=(cmd_mode==3&&cmd_outlen==64);
     if((cmd_mode!=1&&cmd_mode!=2)||(cmd_mode==1&&cmd_inlen>66)||(cmd_mode==2&&!drng_valid)) begin error<=1;state<=COMPLETE;end
     else if(cmd_mode==1) begin drng_valid<=0;state<=(cmd_inlen==0)?DF_BEGIN:SEED_INPUT;df_second<=0;df_c<=0;end
     else if(cmd_mode==2) begin job<=(cmd_outlen==0)?J_UPDATE:J_GENERATE;state<=DRNG_BEGIN;end
     else begin error<=1;state<=COMPLETE;end
    end
    FINISH: if(hr) state<=WAIT_HASH;
    WAIT_HASH: if(hv) begin
     case(job)
      J_GENERATE: begin
       emit_pos<=0;emit_len<=(remaining<32)?remaining[6:0]:7'd32;state<=EMIT;
      end
      J_DF_V: begin
       if(!df_second) begin v[439:184]<=hd;df_second<=1;state<=DF_BEGIN;end
       else begin v[183:0]<=hd[255:72];df_second<=0;df_c<=1;state<=DF_BEGIN;end
      end
      J_DF_C: begin
       if(!df_second) begin df_second<=1;state<=DF_BEGIN;end
       else begin drng_valid<=1;state<=COMPLETE;end
      end
      J_UPDATE: begin feed_pos<=0;update_carry<=0;reseed_carry<=1;state<=UPDATE_CSA;end
      default: begin error<=1;state<=COMPLETE;end
     endcase
    end
    // Original V/C/R and sticky owned hd remain unchanged until atomic commit.
    UPDATE_CSA: begin
     ph_h1[31:0]<=update_rw;state<=UPDATE_ADD;
    end
    UPDATE_ADD: begin
     update_carry<=update_sum[33:32];reseed_carry<=reseed_sum[32];
     if(feed_pos==13)state<=UPDATE_COMMIT;
     else begin feed_pos<=feed_pos+9'd1;state<=UPDATE_CSA;end
    end
    UPDATE_COMMIT: begin v<=data_value;state<=COMPLETE;end
    EMIT: if(out_ready) begin
     if(emit_pos+emit_count==emit_len) begin
      remaining<=remaining-emit_len;emit_pos<=0;
      if(job==J_GENERATE) begin
       if(remaining==emit_len) begin job<=J_UPDATE;state<=DRNG_BEGIN;end
       else begin state<=DRNG_BEGIN;end
      end
      else state<=COMPLETE;
     end else emit_pos<=emit_pos+emit_count;
    end
    SEED_INPUT: if(in_valid) begin
     received<=received+1'b1;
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
    COMPLETE: begin done<=1;state<=IDLE;end
    default: state<=IDLE;
   endcase
  end
 end

 // Payload ownership: seed is accepted completely before DF_V feeds; C/R are
 // initialized atomically with drng_valid, before its read owners; data_value and output_buffer each
 // receive all consumed bits before their state owner reads them. Reset/cancel
 // invalidate those owners; unowned storage is intentionally not initialized.
 // No rst_n data enable. Preserve cancel's original if/else four-state priority.
 always @(posedge clk) begin
  if(cancel) begin end else begin
   case(state)
    IDLE: if(cmd_valid) begin
     if((cmd_mode!=1&&cmd_mode!=2)||(cmd_mode==1&&cmd_inlen>66)||(cmd_mode==2&&!drng_valid)) begin end
     else if(cmd_mode==1) begin end
     else if(cmd_mode==2) data_value<=v;
    end
    WAIT_HASH: if(hv) begin
     case(job)
      J_GENERATE: output_buffer<={hd,256'b0};
      J_DF_C: begin
       if(!df_second) cvalue[439:184]<=hd;
       else begin cvalue[183:0]<=hd[255:72];reseed<=440'd1;end
      end
      default: begin end
     endcase
    end
    UPDATE_CSA: begin
     output_buffer[33:0]<=update_s;output_buffer[67:34]<=update_k;
    end
    UPDATE_ADD: begin
     if(feed_pos==13)begin
      data_value[439:416]<=update_sum[23:0];output_buffer[511:488]<=reseed_sum[23:0];
     end else begin
      data_value[feed_pos[3:0]*32+:32]<=update_sum[31:0];
      output_buffer[72+feed_pos[3:0]*32+:32]<=reseed_sum[31:0];
     end
    end
    UPDATE_COMMIT: reseed<=output_buffer[511:72];
    EMIT: if(out_ready) begin
     if(emit_pos+emit_count==emit_len) begin
      if(job==J_GENERATE) begin
       if(remaining==emit_len) begin end
       else data_value<=data_value+1'b1;
      end
     end
    end
    SEED_INPUT: if(in_valid) seed[received[6:0]]<=in_data;
    default: begin end
   endcase
  end
 end
endmodule
