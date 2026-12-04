// One Y epoch joins independently pulsed codec/hash completion.
// Failure cancels codec once, then drains only an actually admitted hash command.
// stream_complete MUST be registered completion, never a cancel-gated handshake.
// cfg_input_bytes is stable at start; normal and abort bytes share one accept count.
module aigis_y_stream_owner_trial_v1(
 input wire clk,rst_n,start,release_owner,external_abort,
 input wire[8:0] cfg_input_bytes,output reg[8:0] input_accepted,
 input wire codec_ready,codec_done,codec_error,hash_cmd_fire,hash_done,hash_error,
 input wire stream_complete,stream_error,adapter_active,adapter_ticket,
 input wire input_valid,input_ready,input wire[7:0] input_data,
 output reg abort_input_pending,output reg[7:0] abort_input_data,
 output reg active,codec_pending,hash_owned,codec_owned,
 output wire codec_cmd_valid,hash_admit_enable,codec_cancel,stream_cancel,
 output wire fault,joined,failure_drained,drain_hash,drain_input_needed,
 output reg hash_finished,codec_finished
);
 reg failed,cancel_sent;reg[8:0] input_bytes;
 wire hash_terminal=hash_owned&&hash_done;
 wire codec_terminal=codec_owned&&codec_done;
 assign fault=active&&(failed||external_abort||stream_error||
             (hash_terminal&&(hash_error||!stream_complete))||
             (codec_terminal&&codec_error));
 assign codec_cmd_valid=active&&codec_pending&&!fault;
 assign hash_admit_enable=active&&!hash_owned&&!fault&&(!codec_pending||codec_ready);
 assign codec_cancel=fault&&!cancel_sent;
 assign stream_cancel=fault;
 assign drain_hash=fault&&hash_owned&&!hash_finished&&!hash_terminal;
 assign drain_input_needed=drain_hash&&(input_accepted<input_bytes);
 assign joined=active&&!fault&&!codec_pending&&(hash_finished||hash_terminal)&&
        (codec_finished||codec_terminal)&&stream_complete&&!adapter_active&&!adapter_ticket&&codec_ready;
 assign failure_drained=active&&fault&&(!hash_owned||hash_finished||hash_terminal)&&
        cancel_sent&&codec_ready&&!adapter_active&&!adapter_ticket;
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin active<=0;codec_pending<=0;hash_owned<=0;codec_owned<=0;hash_finished<=0;codec_finished<=0;failed<=0;cancel_sent<=0;abort_input_pending<=0;abort_input_data<=0;input_accepted<=0;input_bytes<=0;end
  else if(release_owner)begin active<=0;codec_pending<=0;hash_owned<=0;codec_owned<=0;hash_finished<=0;codec_finished<=0;failed<=0;cancel_sent<=0;abort_input_pending<=0;abort_input_data<=0;input_accepted<=0;input_bytes<=0;end
  else if(start)begin active<=1;codec_pending<=1;hash_owned<=0;codec_owned<=0;hash_finished<=0;codec_finished<=0;failed<=0;cancel_sent<=0;abort_input_pending<=0;abort_input_data<=0;input_accepted<=0;input_bytes<=cfg_input_bytes;end
  else if(active)begin
   if(codec_cmd_valid&&codec_ready)begin codec_pending<=0;codec_owned<=1;end
   if(hash_cmd_fire)hash_owned<=1;
   if(hash_owned&&input_valid&&input_ready&&(input_accepted<input_bytes))input_accepted<=input_accepted+1'b1;
   if(hash_terminal)hash_finished<=1;
   if(codec_terminal)codec_finished<=1;
   if(fault)begin failed<=1;codec_pending<=0;end
   // A hash has no cancel: preserve an already offered stalled byte through abort.
   if(fault&&!failed)begin abort_input_pending<=input_valid&&!input_ready&&(input_accepted<input_bytes);abort_input_data<=input_data;end
   else if(failed&&input_valid&&input_ready)abort_input_pending<=0;
   if(codec_cancel)cancel_sent<=1;
  end
 end
endmodule
