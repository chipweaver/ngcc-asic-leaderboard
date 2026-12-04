module aigis_iccs_boundary_fifo2_trial_v1 #(parameter integer OUT_BYTES=1,parameter integer WITH_HMAC=1,parameter integer OVERLAP_UPDATE=0,parameter integer SHADOW_WORD=64) (
 input wire clk,input wire rst_n,
 input wire cmd_valid,output wire cmd_ready,input wire [1:0] cmd_mode,
 input wire [63:0] cmd_inlen,input wire [31:0] cmd_outlen,
 input wire in_valid,output wire in_ready,input wire [7:0] in_data,
 output wire out_valid,input wire out_ready,output reg [8*OUT_BYTES-1:0] out_data,output wire out_last,
 output wire [2:0] out_count,output wire [OUT_BYTES-1:0] out_keep,
 output wire busy,output reg done,output reg error
);
 // Two-entry registered output boundary. Producer ready depends only on the
 // registered occupancy; downstream ready never propagates into the engine.
 wire bf_raw_cmd_valid, bf_raw_cmd_ready, bf_raw_out_valid, bf_raw_out_ready;
 wire bf_raw_out_last, bf_raw_busy;
 wire [2:0] bf_raw_out_count;
 wire [OUT_BYTES-1:0] bf_raw_out_keep;
 reg [8*OUT_BYTES-1:0] bf_raw_out_data;
 reg bf_raw_done, bf_raw_error;
 reg [1:0] bf_count;
 reg bf_read_pointer, bf_write_pointer, bf_active, bf_engine_finished;
 reg [8*OUT_BYTES-1:0] bf_data [0:1];
 reg [2:0] bf_sizes [0:1];
 reg [OUT_BYTES-1:0] bf_keeps [0:1];
 reg bf_lasts [0:1];
 wire bf_push=bf_raw_out_valid&&bf_raw_out_ready;
 wire bf_pop=out_valid&&out_ready;
 wire bf_accept=cmd_valid&&cmd_ready;
 assign bf_raw_cmd_valid=cmd_valid&&cmd_ready;
 assign cmd_ready=bf_raw_cmd_ready&&!bf_active&&(bf_count==0);
 assign bf_raw_out_ready=(bf_count<2);
 assign busy=bf_active||bf_raw_busy||(bf_count!=0);
 assign out_valid=(bf_count!=0);
 assign out_count=(bf_count!=0)?bf_sizes[bf_read_pointer]:3'd0;
 assign out_keep=(bf_count!=0)?bf_keeps[bf_read_pointer]:{OUT_BYTES{1'b0}};
 assign out_last=(bf_count!=0)&&bf_lasts[bf_read_pointer];
 always @* out_data=(bf_count!=0)?bf_data[bf_read_pointer]:{(8*OUT_BYTES){1'b0}};

 localparam [4:0] IDLE=0,SUB_START=1,SUB_WAIT=2,X_START=3,X_INPUT=4,
 X_SAVE=5,X_COUNTER=6,H_FINISH=7,H_WAIT=8,EMIT=9,X_RESTORE=10,
 D_START=11,UPDATE_START=13,UPDATE_WAIT=14,COMPLETE=15,WAIT_BOTH=16,INIT_CONTEXT=12,NEXT_CONTEXT=17;
 reg [4:0] state;
 reg [1:0] mode;
 reg [63:0] input_length,input_count;
function automatic [63:0] iccs_inc64_prefix(input logic [63:0] value);
  logic all_unknown;
  begin
    all_unknown=(^value)^(^value);
    iccs_inc64_prefix[0]=(~value[0])^all_unknown;
    iccs_inc64_prefix[1]=(value[1]^(&value[0:0]))^all_unknown;
    iccs_inc64_prefix[2]=(value[2]^(&value[1:0]))^all_unknown;
    iccs_inc64_prefix[3]=(value[3]^(&value[2:0]))^all_unknown;
    iccs_inc64_prefix[4]=(value[4]^(&value[3:0]))^all_unknown;
    iccs_inc64_prefix[5]=(value[5]^(&value[4:0]))^all_unknown;
    iccs_inc64_prefix[6]=(value[6]^(&value[5:0]))^all_unknown;
    iccs_inc64_prefix[7]=(value[7]^(&value[6:0]))^all_unknown;
    iccs_inc64_prefix[8]=(value[8]^(&value[7:0]))^all_unknown;
    iccs_inc64_prefix[9]=(value[9]^(&value[8:0]))^all_unknown;
    iccs_inc64_prefix[10]=(value[10]^(&value[9:0]))^all_unknown;
    iccs_inc64_prefix[11]=(value[11]^(&value[10:0]))^all_unknown;
    iccs_inc64_prefix[12]=(value[12]^(&value[11:0]))^all_unknown;
    iccs_inc64_prefix[13]=(value[13]^(&value[12:0]))^all_unknown;
    iccs_inc64_prefix[14]=(value[14]^(&value[13:0]))^all_unknown;
    iccs_inc64_prefix[15]=(value[15]^(&value[14:0]))^all_unknown;
    iccs_inc64_prefix[16]=(value[16]^(&value[15:0]))^all_unknown;
    iccs_inc64_prefix[17]=(value[17]^(&value[16:0]))^all_unknown;
    iccs_inc64_prefix[18]=(value[18]^(&value[17:0]))^all_unknown;
    iccs_inc64_prefix[19]=(value[19]^(&value[18:0]))^all_unknown;
    iccs_inc64_prefix[20]=(value[20]^(&value[19:0]))^all_unknown;
    iccs_inc64_prefix[21]=(value[21]^(&value[20:0]))^all_unknown;
    iccs_inc64_prefix[22]=(value[22]^(&value[21:0]))^all_unknown;
    iccs_inc64_prefix[23]=(value[23]^(&value[22:0]))^all_unknown;
    iccs_inc64_prefix[24]=(value[24]^(&value[23:0]))^all_unknown;
    iccs_inc64_prefix[25]=(value[25]^(&value[24:0]))^all_unknown;
    iccs_inc64_prefix[26]=(value[26]^(&value[25:0]))^all_unknown;
    iccs_inc64_prefix[27]=(value[27]^(&value[26:0]))^all_unknown;
    iccs_inc64_prefix[28]=(value[28]^(&value[27:0]))^all_unknown;
    iccs_inc64_prefix[29]=(value[29]^(&value[28:0]))^all_unknown;
    iccs_inc64_prefix[30]=(value[30]^(&value[29:0]))^all_unknown;
    iccs_inc64_prefix[31]=(value[31]^(&value[30:0]))^all_unknown;
    iccs_inc64_prefix[32]=(value[32]^(&value[31:0]))^all_unknown;
    iccs_inc64_prefix[33]=(value[33]^(&value[32:0]))^all_unknown;
    iccs_inc64_prefix[34]=(value[34]^(&value[33:0]))^all_unknown;
    iccs_inc64_prefix[35]=(value[35]^(&value[34:0]))^all_unknown;
    iccs_inc64_prefix[36]=(value[36]^(&value[35:0]))^all_unknown;
    iccs_inc64_prefix[37]=(value[37]^(&value[36:0]))^all_unknown;
    iccs_inc64_prefix[38]=(value[38]^(&value[37:0]))^all_unknown;
    iccs_inc64_prefix[39]=(value[39]^(&value[38:0]))^all_unknown;
    iccs_inc64_prefix[40]=(value[40]^(&value[39:0]))^all_unknown;
    iccs_inc64_prefix[41]=(value[41]^(&value[40:0]))^all_unknown;
    iccs_inc64_prefix[42]=(value[42]^(&value[41:0]))^all_unknown;
    iccs_inc64_prefix[43]=(value[43]^(&value[42:0]))^all_unknown;
    iccs_inc64_prefix[44]=(value[44]^(&value[43:0]))^all_unknown;
    iccs_inc64_prefix[45]=(value[45]^(&value[44:0]))^all_unknown;
    iccs_inc64_prefix[46]=(value[46]^(&value[45:0]))^all_unknown;
    iccs_inc64_prefix[47]=(value[47]^(&value[46:0]))^all_unknown;
    iccs_inc64_prefix[48]=(value[48]^(&value[47:0]))^all_unknown;
    iccs_inc64_prefix[49]=(value[49]^(&value[48:0]))^all_unknown;
    iccs_inc64_prefix[50]=(value[50]^(&value[49:0]))^all_unknown;
    iccs_inc64_prefix[51]=(value[51]^(&value[50:0]))^all_unknown;
    iccs_inc64_prefix[52]=(value[52]^(&value[51:0]))^all_unknown;
    iccs_inc64_prefix[53]=(value[53]^(&value[52:0]))^all_unknown;
    iccs_inc64_prefix[54]=(value[54]^(&value[53:0]))^all_unknown;
    iccs_inc64_prefix[55]=(value[55]^(&value[54:0]))^all_unknown;
    iccs_inc64_prefix[56]=(value[56]^(&value[55:0]))^all_unknown;
    iccs_inc64_prefix[57]=(value[57]^(&value[56:0]))^all_unknown;
    iccs_inc64_prefix[58]=(value[58]^(&value[57:0]))^all_unknown;
    iccs_inc64_prefix[59]=(value[59]^(&value[58:0]))^all_unknown;
    iccs_inc64_prefix[60]=(value[60]^(&value[59:0]))^all_unknown;
    iccs_inc64_prefix[61]=(value[61]^(&value[60:0]))^all_unknown;
    iccs_inc64_prefix[62]=(value[62]^(&value[61:0]))^all_unknown;
    iccs_inc64_prefix[63]=(value[63]^(&value[62:0]))^all_unknown;
  end
endfunction
 wire [63:0] input_count_next_prefix=iccs_inc64_prefix(input_count);
 reg [31:0] output_length,remaining,counter_base;
 reg [7:0] batch_length;
 // OUT4 advances only full words; final partial beats never advance this owner.
 localparam integer EMIT_INDEX_BITS=(OUT_BYTES==4)?6:9;
 reg [EMIT_INDEX_BITS-1:0] emit_index;
 // Read-only byte-position view retains the old passive-observer name.
 wire [8:0] emitted;
 generate if(OUT_BYTES==4)begin:g_emit4_position
  assign emitted={1'b0,emit_index,2'b00};
 end else begin:g_emit_generic_position
  assign emitted=emit_index;
 end endgenerate
 reg [1:0] suffix_pos;
 wire [439:0] lane_value[0:7];
 wire [3519:0] context_values;
 wire context_ready,context_finish,context_busy;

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
  .out_valid(scalar_out_valid),.out_ready((state==SUB_WAIT)&&bf_raw_out_ready),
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
 assign bf_raw_cmd_ready=(state==IDLE);
 assign bf_raw_busy=(state!=IDLE);
 assign in_ready=(state==SUB_WAIT)?scalar_in_ready:((state==X_INPUT)&&all_ready);
 assign bf_raw_out_valid=(state==SUB_WAIT)?scalar_out_valid:(state==EMIT);
 wire [2:0] parallel_count;
 wire emit_batch_end;
 generate if(OUT_BYTES==4)begin:g_emit4_count
  aigis_iccs_emit4_count_trial_v1 count_decode(.word_index(emit_index),
   .batch_length(batch_length),.count(parallel_count),.batch_end(emit_batch_end));
 end else begin:g_emit_generic_count
  wire [8:0] batch_available={1'b0,batch_length}+9'd1-emitted;
  assign parallel_count=(batch_available>=OUT_BYTES)?OUT_BYTES:batch_available[2:0];
  assign emit_batch_end=(emitted+parallel_count=={1'b0,batch_length}+9'd1);
 end endgenerate
 wire context_load=(state==IDLE)&&bf_raw_cmd_valid&&(cmd_mode==2)&&(cmd_outlen!=0)&&context_valid;
 wire context_prepare=(state==D_START)&&rst_n&&(remaining>32'd256);
 wire context_cancel=((state==IDLE)&&bf_raw_cmd_valid)||((state==EMIT)&&bf_raw_out_ready&&(remaining==parallel_count));
 hashgen440_shadow_context #(.WORD(SHADOW_WORD)) u_context(
  .clk(clk),.rst_n(rst_n),.load(context_load),.prepare(context_prepare),.cancel(context_cancel),
  .context_v(context_v),.values(context_values),.result_ready(context_ready),.finish_this_edge(context_finish),.busy(context_busy));
 genvar context_lane;
 generate for(context_lane=0;context_lane<8;context_lane=context_lane+1)begin:context_alias
  assign lane_value[context_lane]=context_values[context_lane*440+:440];
 end endgenerate
 assign bf_raw_out_count=(state==SUB_WAIT)?scalar_out_count:((state==EMIT)?parallel_count:3'd0);
 assign bf_raw_out_keep=(state==SUB_WAIT)?scalar_out_keep:((state==EMIT)?((1<<parallel_count)-1):0);
 assign bf_raw_out_last=(state==SUB_WAIT)?scalar_out_last:
     ((state==EMIT)&&(remaining==parallel_count));
 integer ob;
 always @*begin
  bf_raw_out_data=0;
  if(state==SUB_WAIT)bf_raw_out_data=scalar_out_data;
  else if(state==EMIT)for(ob=0;ob<OUT_BYTES;ob=ob+1)
   if(ob<parallel_count)bf_raw_out_data[ob*8+:8]=lane_digest[emitted[7:5]] >> ((31-emitted[4:0]-ob)*8);
 end
 integer j;
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin
   state<=IDLE;mode<=0;input_length<=0;input_count<=0;
   output_length<=0;remaining<=0;counter_base<=1;
   batch_length<=0;emit_index<=0;suffix_pos<=0;bf_raw_done<=0;bf_raw_error<=0;
   update_pending<=0;update_waiting<=0;update_done<=0;
  end else begin
   // Original V is captured into lane_value at command acceptance. Only on
   // the following cycle can this independent exactly-once update launch.
   if(OVERLAP_UPDATE!=0)begin
    if(update_pending&&scalar_ready)begin update_pending<=0;update_waiting<=1;end
    if(update_waiting&&scalar_done)begin update_waiting<=0;update_done<=1;bf_raw_error<=scalar_error;end
   end
   case(state)
    IDLE: if(bf_raw_cmd_valid)begin
     mode<=cmd_mode;input_length<=cmd_inlen;input_count<=0;
     output_length<=cmd_outlen;remaining<=cmd_outlen;
     bf_raw_done<=0;bf_raw_error<=0;counter_base<=1;emit_index<=0;
     update_pending<=0;update_waiting<=0;update_done<=0;
     if(cmd_mode==0&&cmd_inlen<=64'h1ffffffffffffffb)state<=X_START;
     else if(cmd_mode==2&&cmd_outlen!=0&&context_valid)begin
      update_pending<=(OVERLAP_UPDATE!=0);
      state<=INIT_CONTEXT;
     end else state<=SUB_START;
    end
    SUB_START: if(scalar_ready)state<=SUB_WAIT;
    SUB_WAIT: if(scalar_done)begin bf_raw_error<=scalar_error;state<=COMPLETE;end
    X_START: state<=(input_length==0)?X_SAVE:X_INPUT;
    X_INPUT: if(in_valid&&all_ready)begin
     input_count<=input_count_next_prefix;
     if(input_count_next_prefix==input_length)state<=X_SAVE;
    end
    X_SAVE: if(all_ready)begin
     suffix_pos<=0;state<=(remaining==0)?COMPLETE:X_COUNTER;
    end
    X_COUNTER: if(all_ready)begin
     if(suffix_pos==3)state<=H_FINISH;
     else suffix_pos<=suffix_pos+1'b1;
    end
    X_RESTORE: begin suffix_pos<=0;state<=X_COUNTER;end
    // Initialization or previous next-context preparation has fully registered.
    // All eight hashes latch current contexts before in-place NBA writes.
    // finish_this_edge advances only control. Direct sampling is NEXT edge,
    // after the final chunk NBA is registered; no same-edge late data use.
    INIT_CONTEXT: if(context_ready||context_finish)state<=D_START;
    NEXT_CONTEXT: if(context_ready||context_finish)state<=D_START;
    D_START: state<=H_WAIT;
    H_FINISH: if(all_ready)state<=H_WAIT;
    H_WAIT: if(all_valid)begin
     batch_length<=(remaining>=256)?8'd255:(remaining[7:0]-1'b1);
     emit_index<=0;state<=EMIT;
    end
    EMIT: if(bf_raw_out_ready)begin
     remaining<=remaining-parallel_count;
     if(remaining==parallel_count)begin
      if(mode==2)begin
       if(OVERLAP_UPDATE!=0)state<=(update_done||(update_waiting&&scalar_done))?COMPLETE:WAIT_BOTH;
       else state<=UPDATE_START;
      end else state<=COMPLETE;
     end
     else if(emit_batch_end)begin
      emit_index<=0;
      if(mode==2)begin
       state<=(context_ready||context_finish)?D_START:NEXT_CONTEXT;
      end else begin counter_base<=counter_base+32'd8;state<=X_RESTORE;end
     end else if(OUT_BYTES==4)emit_index<=emit_index+6'd1;
     else emit_index<=emitted+parallel_count;
    end
    UPDATE_START: if(scalar_ready)state<=UPDATE_WAIT;
    UPDATE_WAIT: if(scalar_done)begin bf_raw_error<=scalar_error;state<=COMPLETE;end
    WAIT_BOTH: if(update_done||(update_waiting&&scalar_done))state<=COMPLETE;
    COMPLETE: begin bf_raw_done<=1;state<=IDLE;end
    default: state<=IDLE;
   endcase
  end
 end
 // Payload has no reset. Reset clears ownership/valid state, so old words are
 // never visible or consumed after asynchronous abort.
 always @(posedge clk)begin
  if(bf_push)begin
   bf_data[bf_write_pointer]<=bf_raw_out_data;
   bf_sizes[bf_write_pointer]<=bf_raw_out_count;
   bf_keeps[bf_write_pointer]<=bf_raw_out_keep;
   bf_lasts[bf_write_pointer]<=bf_raw_out_last;
  end
 end
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin
   bf_count<=0;bf_read_pointer<=0;bf_write_pointer<=0;
   bf_active<=0;bf_engine_finished<=0;done<=0;error<=0;
  end else begin
   if(bf_push)bf_write_pointer<=~bf_write_pointer;
   if(bf_pop)bf_read_pointer<=~bf_read_pointer;
   // Nested if has the same unknown-ready non-acceptance as the original FSM.
   // A case over {push,pop} would lose a push when pop is X; do not use it.
   if(bf_push)begin
    if(bf_pop)bf_count<=bf_count;
    else bf_count<=bf_count+1'b1;
   end else if(bf_pop)bf_count<=bf_count-1'b1;
   if(bf_accept)begin
    bf_active<=1;bf_engine_finished<=0;done<=0;error<=0;
   end else if(bf_active)begin
    // Raw done is sticky until its next command, not a pulse. Ignore old raw
    // done at acceptance; sample the new completion only while active.
    if(bf_raw_done)bf_engine_finished<=1;
    if((bf_engine_finished||bf_raw_done)&&(bf_count==0))begin
     bf_active<=0;done<=1;error<=bf_raw_error;
    end
   end
  end
 end

endmodule
