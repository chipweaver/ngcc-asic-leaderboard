// Eight independent matrix polynomial expansion threads. Rho is raw seed input;
// every Instantiate/Generate and rejection-sampling operation happens in RTL.
module aigis_matrix8_stream_b_received7_draft(
 input wire clk,input wire rst_n,input wire cancel,input wire cmd_valid,output wire cmd_ready,
 input wire[1:0]cmd_level,input wire[511:0]cmd_seed,
 output wire busy,output reg done,output reg error,
 output wire[7:0]matrix_valid,input wire[7:0]matrix_ready,
 output wire[55:0]matrix_slot,output wire[71:0]matrix_index,output wire[255:0]matrix_value
);
 localparam[1:0]IDLE=0,START=1,WAIT_ALL=2;
 reg[1:0]state,level;reg[511:0]seed;
 wire[7:0]thread_done,thread_error,thread_valid;
 assign cmd_ready=(state==IDLE)&&!cancel;assign busy=state!=IDLE;
 assign matrix_valid=(!cancel&&state==WAIT_ALL)?thread_valid:8'd0;
 genvar t;
 generate for(t=0;t<8;t=t+1)begin:gen_thread
  aigis_matrix_thread_stream_b_received7_draft #(.THREAD_ID(t))u_thread(.clk(clk),.rst_n(rst_n),.cancel(cancel),.start(state==START),.level(level),.seed(seed),
   .finished(thread_done[t]),.error(thread_error[t]),.out_valid(thread_valid[t]),.out_ready(matrix_ready[t]),
   .out_slot(matrix_slot[t*7+:7]),.out_index(matrix_index[t*9+:9]),.out_value(matrix_value[t*32+:32]));
 end endgenerate
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin state<=IDLE;level<=0;seed<=0;done<=0;error<=0;end
  else if(cancel)begin state<=IDLE;done<=0;error<=0;end else case(state)
   IDLE:if(cmd_valid)begin
    level<=cmd_level;seed<=cmd_seed;done<=0;error<=0;
    if(cmd_level==0)begin done<=1;error<=1;end else state<=START;
   end
   START:state<=WAIT_ALL;
   WAIT_ALL:if(&thread_done)begin done<=1;error<=|thread_error;state<=IDLE;end
   default:begin state<=IDLE;done<=1;error<=1;end
  endcase
 end
endmodule

