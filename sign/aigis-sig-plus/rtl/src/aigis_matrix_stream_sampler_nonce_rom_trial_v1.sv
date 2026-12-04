// Isolated candidate: bounded 128-bit reservoir, never a whole-Generate cache.
// All Generate352/32 calls finish and update DRNG before advancing polynomial.
module aigis_matrix_stream_sampler_nonce_rom_trial_v1 #(parameter integer THREAD_ID=0)(
 input wire clk,input wire rst_n,input wire cancel,input wire start,input wire[1:0]level,input wire[511:0]seed,
 output reg finished,output reg error,output wire out_valid,input wire out_ready,
 output wire[6:0]out_slot,output wire[8:0]out_index,output wire[31:0]out_value,
 output wire dr_cmd_valid_o,input wire dr_cmd_ready_i,output wire[1:0]dr_cmd_mode_o,
 output wire[63:0]dr_cmd_inlen_o,output wire[31:0]dr_cmd_outlen_o,
 output wire dr_in_valid_o,input wire dr_in_ready_i,output wire[7:0]dr_in_data_o,
 input wire dr_out_valid_i,output wire dr_out_ready_o,input wire[31:0]dr_out_data_i,
 input wire dr_out_last_i,input wire[2:0]dr_out_count_i,input wire[3:0]dr_out_keep_i,
 input wire dr_done_i,input wire dr_error_i
);
 localparam[3:0]HALT=0,I_START=1,I_FEED=2,I_WAIT=3,G_START=4,STREAM=5,P_EVAL=6,P_WRITE=7,DRAIN=8,NEXT_POLY=9;
 reg[3:0]state;reg[6:0]slot,seed_pos;reg[9:0]coeff_count,byte_pos;
 reg[1:0]initial_call,group_index;reg partial_group;
 reg[8:0]buffer_len,generate_len,captured;reg[4:0]output_offset;
 reg[127:0]fifo_bits;reg[4:0]fifo_count;reg[1:0]skip_pending;
 reg[87:0]group_bits;reg[31:0]coefficient,generate_calls;
 reg generate_done,generate_active;
 wire[6:0]total_polys=(level==1)?7'd4:(level==2)?7'd16:7'd56;
 wire[3:0]columns=(level==1)?4'd2:(level==2)?4'd4:4'd7;
 wire[6:0]seed_bytes=(level==3)?7'd64:7'd32;
 wire[7:0]nonce;
 aigis_matrix_nonce_case_rom_trial_v1 u_nonce(.level(level),.slot(slot),.nonce(nonce));
 wire[9:0]tail=(byte_pos>buffer_len)?10'd0:({1'b0,buffer_len}-byte_pos);
 wire can_group=(skip_pending==0)&&(byte_pos+11<=buffer_len)&&(fifo_count>=11);
 wire can_skip=(skip_pending!=0)&&(fifo_count>=skip_pending);
 assign out_valid=state==P_WRITE;assign out_slot=slot;assign out_index=coeff_count[8:0];assign out_value=coefficient;
 assign dr_cmd_valid_o=(state==I_START)||(state==G_START);
 assign dr_cmd_mode_o=(state==I_START)?2'd1:2'd2;
 assign dr_cmd_inlen_o=(state==I_START)?({57'd0,seed_bytes}+64'd1):64'd0;
 assign dr_cmd_outlen_o=(state==I_START)?32'd0:{23'd0,generate_len};
 assign dr_in_valid_o=state==I_FEED;
 assign dr_in_data_o=(seed_pos<seed_bytes)?(seed>>(seed_pos*8)):nonce;
 // Consume and append are deliberately mutually exclusive; no implicit FIFO.
 assign dr_out_ready_o=generate_active&&((state==DRAIN)||((state==STREAM)&&!can_group&&!can_skip&&(fifo_count<=12)));
 wire take_word=dr_out_valid_i&&dr_out_ready_o;
 wire word_ok=(dr_out_count_i!=0)&&(captured+dr_out_count_i<=generate_len)&&({5'd0,output_offset}+captured+dr_out_count_i<=384);
 wire completion_bad=generate_active&&dr_done_i&&(dr_error_i||captured!=generate_len);
 reg[31:0]valid_word;
 always @*begin
  case(dr_out_count_i)
   1:valid_word={24'd0,dr_out_data_i[7:0]};
   2:valid_word={16'd0,dr_out_data_i[15:0]};
   3:valid_word={8'd0,dr_out_data_i[23:0]};
   default:valid_word=dr_out_data_i;
  endcase
 end
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin
   state<=HALT;finished<=0;error<=0;slot<=0;seed_pos<=0;coeff_count<=0;byte_pos<=0;
   initial_call<=0;group_index<=0;partial_group<=0;buffer_len<=0;generate_len<=0;captured<=0;output_offset<=0;
   fifo_bits<=0;fifo_count<=0;skip_pending<=0;group_bits<=0;coefficient<=0;generate_calls<=0;generate_done<=0;generate_active<=0;
  end else if(cancel)begin state<=HALT;finished<=0;error<=0;generate_active<=0;fifo_count<=0;skip_pending<=0;end
  else if(start)begin
   slot<=THREAD_ID;coeff_count<=0;seed_pos<=0;initial_call<=0;group_index<=0;partial_group<=0;
   buffer_len<=352;generate_len<=352;captured<=0;byte_pos<=0;output_offset<=0;generate_calls<=0;error<=0;
   fifo_bits<=0;fifo_count<=0;skip_pending<=0;generate_done<=0;generate_active<=0;
   if(THREAD_ID>=total_polys)begin finished<=1;state<=HALT;end else begin finished<=0;state<=I_START;end
  end else if((take_word&&!word_ok)||completion_bad)begin error<=1;finished<=1;state<=HALT;generate_active<=0;end
  else begin
   if(take_word)begin
    captured<=captured+dr_out_count_i;
    if(state==STREAM)begin fifo_bits<=fifo_bits|({96'd0,valid_word}<<(fifo_count*8));fifo_count<=fifo_count+dr_out_count_i;end
   end
   if(generate_active&&dr_done_i)begin generate_done<=1;generate_active<=0;end
   case(state)
    HALT:begin end
    I_START:if(dr_cmd_ready_i)begin seed_pos<=0;state<=I_FEED;end
    I_FEED:if(dr_in_ready_i)begin if(seed_pos==seed_bytes)state<=I_WAIT;else seed_pos<=seed_pos+1'b1;end
    I_WAIT:if(dr_done_i)begin
     if(dr_error_i)begin error<=1;finished<=1;state<=HALT;end
     else begin initial_call<=0;generate_len<=352;buffer_len<=352;byte_pos<=0;output_offset<=0;captured<=0;fifo_bits<=0;fifo_count<=0;skip_pending<=0;state<=G_START;end
    end
    G_START:if(dr_cmd_ready_i)begin captured<=0;generate_calls<=generate_calls+1'b1;generate_done<=0;generate_active<=1;state<=STREAM;end
    STREAM:begin
     if(can_skip)begin fifo_bits<=fifo_bits>>(skip_pending*8);fifo_count<=fifo_count-skip_pending;skip_pending<=0;end
     else if(can_group)begin
      group_bits<=fifo_bits[87:0];fifo_bits<=fifo_bits>>88;fifo_count<=fifo_count-11;
      byte_pos<=byte_pos+11;group_index<=0;partial_group<=coeff_count>508;state<=P_EVAL;
     end else if(generate_done&&(skip_pending==0))begin
      if(initial_call<3)begin
       initial_call<=initial_call+1'b1;generate_len<=352;buffer_len<=352;byte_pos<=0;output_offset<=0;fifo_bits<=0;fifo_count<=0;state<=G_START;
      end else begin
       // C partial branch advances13. Extra2 is discarded only within this
       // completed batch; an overshoot never consumes the next Generate.
       output_offset<=tail[4:0];buffer_len<=tail+32;generate_len<=32;byte_pos<=0;state<=G_START;
      end
     end
    end
    P_EVAL:begin
     group_bits<=group_bits>>22;group_index<=group_index+1'b1;
     if(group_index==3&&partial_group)begin
      byte_pos<=byte_pos+2;
      skip_pending<=(byte_pos>=buffer_len)?2'd0:((buffer_len-byte_pos>=2)?2'd2:2'd1);
     end
     if(group_bits[21:0]<22'd4171777)begin coefficient<={10'd0,group_bits[21:0]};state<=P_WRITE;end
     else state<=(group_index==3)?STREAM:P_EVAL;
    end
    P_WRITE:if(out_ready)begin
     coeff_count<=coeff_count+1'b1;
     if(coeff_count==511)begin fifo_bits<=0;fifo_count<=0;skip_pending<=0;state<=DRAIN;end
     else state<=(group_index==0)?STREAM:P_EVAL;
    end
    DRAIN:if(generate_done)state<=NEXT_POLY;
    NEXT_POLY:begin
     if(slot+8<total_polys)begin slot<=slot+8;coeff_count<=0;seed_pos<=0;state<=I_START;end
     else begin finished<=1;state<=HALT;end
    end
    default:begin error<=1;finished<=1;state<=HALT;end
   endcase
  end
 end
 // dr_out_last/keep remain the genuine DRNG qualifiers, unused as in A.
endmodule
