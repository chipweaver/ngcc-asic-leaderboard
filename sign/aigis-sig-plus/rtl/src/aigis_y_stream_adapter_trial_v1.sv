// Top-private Y unpack transport. One registered codec read ticket; no data FIFO.
// Producer must obey ready/valid stability. Only full four-byte Y words are legal.
module aigis_y_stream_adapter_trial_v1(
 input wire clk,rst_n,start,cancel,
 input wire[15:0] cfg_base,input wire[9:0] cfg_words,
 output reg active,stream_done,error,
 input wire read_valid,output wire read_ready,input wire[15:0] read_addr,
 output wire rsp_valid,input wire rsp_ready,output wire[31:0] rsp_data,
 input wire stream_valid,output wire stream_ready,input wire[31:0] stream_data,
 input wire[2:0] stream_count,input wire[3:0] stream_keep,input wire stream_last,
 output reg ticket,output reg[9:0] issued_words,received_words,
 output wire complete_this_edge
);
 reg[15:0] base;reg[9:0] words;
 wire[16:0] expected_addr={1'b0,base}+{5'd0,issued_words,2'b00};
 wire address_good=({1'b0,read_addr}==expected_addr)&&!expected_addr[16];
 wire word_good=(stream_count==3'd4)&&(stream_keep==4'b1111)&&
                (stream_last==(received_words==words-1'b1));
 wire response_fire=rsp_valid&&rsp_ready;
 wire request_room=active&&!cancel&&!error&&(issued_words<words)&&(!ticket||response_fire);
 assign read_ready=request_room&&address_good;
 wire request_fire=read_valid&&read_ready;
 assign rsp_valid=active&&!cancel&&!error&&ticket&&stream_valid&&word_good;
 assign rsp_data=stream_data;
 assign stream_ready=active&&!cancel&&!error&&ticket&&rsp_ready&&word_good;
 assign complete_this_edge=stream_done||(response_fire&&(received_words==words-1'b1));
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin active<=0;stream_done<=0;error<=0;ticket<=0;issued_words<=0;received_words<=0;base<=0;words<=0;end
  else if(cancel)begin active<=0;stream_done<=0;error<=0;ticket<=0;issued_words<=0;received_words<=0;end
  else if(start)begin
   base<=cfg_base;words<=cfg_words;issued_words<=0;received_words<=0;ticket<=0;stream_done<=0;
   error<=(cfg_words==0||cfg_words>352||cfg_base[1:0]!=0||({1'b0,cfg_base}+{5'd0,cfg_words,2'b00})>17'd32768);
   active<=!(cfg_words==0||cfg_words>352||cfg_base[1:0]!=0||({1'b0,cfg_base}+{5'd0,cfg_words,2'b00})>17'd32768);
  end else begin
   if((request_room&&read_valid&&!address_good)||(active&&ticket&&stream_valid&&!word_good)||(stream_done&&stream_valid))begin error<=1;active<=0;ticket<=0;end
   else if(active)begin
    ticket<=(ticket&&!response_fire)||request_fire;
    if(request_fire)issued_words<=issued_words+1'b1;
    if(response_fire)begin
     received_words<=received_words+1'b1;
     if(received_words==words-1'b1)begin stream_done<=1;active<=0;ticket<=0;end
    end
   end
  end
 end
endmodule
