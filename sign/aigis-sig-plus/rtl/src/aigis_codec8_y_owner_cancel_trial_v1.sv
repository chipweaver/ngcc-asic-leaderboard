// UNADOPTED elastic two-stage byte-aligned codec.
// Eight fields per polynomial transfer; memory remains one 32-bit word port.
// Pipe A: pack bias / unpack field extraction. Pipe B: pack assembly / unpack bias.
module aigis_codec8_y_owner_cancel_trial_v1(
 input wire clk,rst_n,
 input wire cancel,
 input wire cmd_valid,output wire cmd_ready,input wire cmd_pack,
 input wire[6:0]cmd_slot,input wire[4:0]cmd_width,
 input wire signed[31:0]cmd_bias,input wire[15:0]cmd_base,
 output reg done,error,
 output wire mem_read_valid,input wire mem_read_ready,output wire[15:0]mem_read_addr,
 input wire mem_rsp_valid,output wire mem_rsp_ready,input wire[31:0]mem_rsp_data,
 output wire mem_write_valid,input wire mem_write_ready,
 output wire[15:0]mem_write_addr,output wire[31:0]mem_write_data,
 output wire host_valid,input wire host_ready,output wire host_we,
 output wire[6:0]host_slot,output wire[5:0]host_chunk,
 output wire[255:0]host_wdata,input wire host_rvalid,input wire[255:0]host_rdata
);
 reg active,pack_mode;
 reg[6:0]slot;reg[4:0]width;reg signed[31:0]bias;reg[15:0]base;
 reg[21:0]width_select;
 reg[255:0]fifo,fifo_next;reg[5:0]fifo_bytes,fifo_bytes_next;
 wire[8:0]fifo_bits={fifo_bytes,3'b000};
 reg[6:0]issued_chunks,retired_chunks;
 reg[9:0]issued_words,written_words,total_words;
 reg poly_pending,mem_pending,a_valid,b_valid;
 reg[175:0]pipe_a;
 reg[255:0]pipe_b;
 wire poly_response=active&&pack_mode&&poly_pending&&host_rvalid;
 wire word_response=mem_rsp_valid&&mem_rsp_ready;
 wire poly_issue=host_valid&&host_ready&&pack_mode;
 wire poly_write=host_valid&&host_ready&&!pack_mode;
 wire word_issue=mem_read_valid&&mem_read_ready;
 wire word_write=mem_write_valid&&mem_write_ready;
 wire[6:0]append_bytes={1'b0,fifo_bytes}+{2'd0,width};
 wire append_fire=active&&pack_mode&&b_valid&&
     (append_bytes<=(word_write?7'd36:7'd32));
 wire a_to_b=active&&a_valid&&(pack_mode?(!b_valid||append_fire):(!b_valid||poly_write));
 wire extract_fire=active&&!pack_mode&&(issued_chunks<64)&&
     (fifo_bytes>={1'b0,width})&&(!a_valid||a_to_b);
 wire[7:0]read_reservation={2'd0,fifo_bytes}+(mem_pending?8'd4:8'd0)+8'd4;
 wire[255:0]arithmetic_value;
 wire[175:0]packed_views[0:21],raw_views[0:21];
 reg[175:0]assembled,extracted;
 genvar lane,field_width;
 generate for(lane=0;lane<8;lane=lane+1)begin:gen_bias
  wire[31:0]operand=pack_mode?host_rdata[32*lane+:32]:{10'd0,pipe_a[22*lane+:22]};
  assign arithmetic_value[32*lane+:32]=(bias==0)?operand:(bias-$signed(operand));
 end endgenerate
 // One-hot registered width selects fixed wiring, not cascaded variable shifts.
 generate for(field_width=1;field_width<=22;field_width=field_width+1)begin:gen_width
  assign packed_views[field_width-1]={{(176-8*field_width){1'b0}},
      pipe_a[154+:field_width],pipe_a[132+:field_width],pipe_a[110+:field_width],pipe_a[88+:field_width],
      pipe_a[66+:field_width],pipe_a[44+:field_width],pipe_a[22+:field_width],pipe_a[0+:field_width]};
  for(lane=0;lane<8;lane=lane+1)begin:gen_raw
   assign raw_views[field_width-1][22*lane+:22]={{(22-field_width){1'b0}},fifo[lane*field_width+:field_width]};
  end
 end endgenerate
 integer select_width;
 always @*begin
  assembled=0;extracted=0;
  for(select_width=0;select_width<22;select_width=select_width+1)begin
   assembled=assembled|(packed_views[select_width]&{176{width_select[select_width]}});
   extracted=extracted|(raw_views[select_width]&{176{width_select[select_width]}});
  end
 end
 assign cmd_ready=!cancel&&!active;
 // An accepted scalar SRAM reply owns a free A slot until it returns. No
 // second read is offered while either that reservation or A is occupied.
 assign host_valid=!cancel&&active&&(pack_mode?
     ((issued_chunks<64)&&!poly_pending&&!a_valid):b_valid);
 assign host_we=!pack_mode;assign host_slot=slot;
 assign host_chunk=pack_mode?issued_chunks[5:0]:retired_chunks[5:0];
 assign host_wdata=(!pack_mode&&b_valid)?pipe_b:256'd0;
 assign mem_read_valid=!cancel&&active&&!pack_mode&&(issued_words<total_words)&&
     (!mem_pending||word_response)&&(read_reservation<=32);
 assign mem_read_addr=base+{4'd0,issued_words,2'd0};
 assign mem_rsp_ready=!cancel&&active&&!pack_mode&&mem_pending&&(fifo_bytes<=28);
 assign mem_write_valid=!cancel&&active&&pack_mode&&(fifo_bytes>=4)&&(written_words<total_words);
 assign mem_write_addr=base+{4'd0,written_words,2'd0};assign mem_write_data=fifo[31:0];
 always @*begin
  fifo_next=fifo;fifo_bytes_next=fifo_bytes;
  if(pack_mode)begin
   if(word_write)begin fifo_next=fifo_next>>32;fifo_bytes_next=fifo_bytes_next-4;end
   if(append_fire)begin
    fifo_next=fifo_next|({80'd0,pipe_b[175:0]}<<{fifo_bytes_next,3'b000});
    fifo_bytes_next=fifo_bytes_next+{1'b0,width};
   end
  end else begin
   if(extract_fire)begin fifo_next=fifo_next>>{width,3'b000};fifo_bytes_next=fifo_bytes_next-{1'b0,width};end
   if(word_response)begin
    fifo_next=fifo_next|({224'd0,mem_rsp_data}<<{fifo_bytes_next,3'b000});
    fifo_bytes_next=fifo_bytes_next+4;
   end
  end
 end
 integer reset_width,payload_lane;
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin
   active<=0;pack_mode<=0;slot<=0;width<=0;bias<=0;base<=0;width_select<=0;
   fifo<=0;fifo_bytes<=0;issued_chunks<=0;retired_chunks<=0;
   issued_words<=0;written_words<=0;total_words<=0;
   poly_pending<=0;mem_pending<=0;a_valid<=0;b_valid<=0;done<=0;error<=0;
   pipe_a<=0;pipe_b<=0;
  end else if(cancel)begin
   active<=0;pack_mode<=0;slot<=0;width<=0;bias<=0;base<=0;width_select<=0;
   fifo<=0;fifo_bytes<=0;issued_chunks<=0;retired_chunks<=0;
   issued_words<=0;written_words<=0;total_words<=0;
   poly_pending<=0;mem_pending<=0;a_valid<=0;b_valid<=0;done<=0;error<=0;
   pipe_a<=0;pipe_b<=0;
  end else begin
   done<=0;
   if(cmd_valid&&cmd_ready)begin
    pack_mode<=cmd_pack;slot<=cmd_slot;width<=cmd_width;bias<=cmd_bias;base<=cmd_base;
    for(reset_width=0;reset_width<22;reset_width=reset_width+1)width_select[reset_width]<=(cmd_width==reset_width+1);
    fifo<=0;fifo_bytes<=0;issued_chunks<=0;retired_chunks<=0;
    issued_words<=0;written_words<=0;total_words<={1'd0,cmd_width,4'd0};
    poly_pending<=0;mem_pending<=0;a_valid<=0;b_valid<=0;error<=0;
    if(cmd_width==0||cmd_width>22||cmd_base[1:0]!=0||({1'b0,cmd_base}+{6'd0,cmd_width,6'd0})>17'd32768)begin active<=0;error<=1;done<=1;end
    else active<=1;
   end else if(active)begin
    fifo<=fifo_next;fifo_bytes<=fifo_bytes_next;
    if(pack_mode)begin
     poly_pending<=(poly_pending&&!poly_response)||poly_issue;
     a_valid<=(a_valid&&!a_to_b)||poly_response;
     b_valid<=(b_valid&&!append_fire)||a_to_b;
     if(poly_issue)issued_chunks<=issued_chunks+1'b1;
     if(poly_response)for(payload_lane=0;payload_lane<8;payload_lane=payload_lane+1)pipe_a[22*payload_lane+:22]<=arithmetic_value[32*payload_lane+:22];
     if(a_to_b)pipe_b<={80'd0,assembled};
     if(append_fire)retired_chunks<=retired_chunks+1'b1;
     if(word_write)written_words<=written_words+1'b1;
     if(retired_chunks==64&&!poly_pending&&!a_valid&&!b_valid&&fifo_bytes==0&&written_words==total_words)begin active<=0;done<=1;end
    end else begin
     mem_pending<=(mem_pending&&!word_response)||word_issue;
     a_valid<=(a_valid&&!a_to_b)||extract_fire;
     b_valid<=(b_valid&&!poly_write)||a_to_b;
     if(extract_fire)begin pipe_a<=extracted;issued_chunks<=issued_chunks+1'b1;end
     if(a_to_b)pipe_b<=arithmetic_value;
     if(word_issue)issued_words<=issued_words+1'b1;
     if(poly_write)retired_chunks<=retired_chunks+1'b1;
     if(retired_chunks==64&&!mem_pending&&!a_valid&&!b_valid&&fifo_bytes==0&&issued_words==total_words)begin active<=0;done<=1;end
    end
   end
  end
 end
endmodule
