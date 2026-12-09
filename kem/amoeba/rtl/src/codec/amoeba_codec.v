// Amoeba coefficient serialization and shortened extended Hamming (523,512,4).
// Each memory request is held through backpressure. Read responses are consumed
// only after acceptance. Coefficient slots have the parent engine's 2304 stride.
module amoeba_codec(
 input clk,input rst_n,
 input cmd_valid,output cmd_ready,input [2:0] cmd_op,input [2:0] cmd_slot,
 input [11:0] cmd_count,input [3:0] cmd_d,input [13:0] cmd_base,
 input cmd_compare,input [511:0] cmd_message,
 output busy,output reg done,output reg ecc_fail,
 output reg [511:0] message_out,output reg compare_mismatch,
 output io_valid,input io_ready,output io_write,output [13:0] io_addr,
 output [7:0] io_wdata,input io_rvalid,input [7:0] io_rdata,
 output coef_valid,input coef_ready,output coef_write,output [13:0] coef_addr,
 output [15:0] coef_wdata,input coef_rvalid,input [15:0] coef_rdata
);
 localparam [3:0] IDLE=0,PACK=1,UNPACK=2,ECC_SCAN=3,ECC_ENC_FINISH=4,
 MSG_READ=5,MSG_WAIT=6,MSG_WRITE=7,ECC_DECIDE=8,ECC_COMMIT=9;
 reg [3:0] state,d;
 reg [2:0] op;
 reg [11:0] count,index,pack_consumed,unpack_extracted;
 reg [13:0] object_base,coefficient_base,byte_index,total_bytes;
 reg compare_mode,code_valid;
 reg [23:0] bit_buffer;
 reg [4:0] bit_count;
 // Credits include accepted reads and arithmetic stages, reserving FIFO space.
 reg [15:0] value_fifo[0:15];
 reg [3:0] fifo_write,fifo_read;
 reg [4:0] fifo_count,reserved;
 reg [3:0] pack_valid;
 reg [1:0] unpack_valid,pending_bytes;
 reg [23:0] n0,n1,n2,qproduct2,up_product;
 reg [36:0] reciprocal1;
 reg [12:0] quotient2;
 reg [11:0] raw0,raw1,raw2;
 reg [15:0] transformed3,up_result;
 reg [15:0] coefficient_value;
 reg [7:0] compare_expected;
 reg compare_selected,compare_last,compare_pending;
 reg [522:0] codeword;
 reg [9:0] syndrome;
 reg total_parity;
 reg [5:0] scan_byte;
 integer k;
 // Columns are the first 512 positive non-power-of-two 10-bit vectors.
 // This arithmetic form is checked against every normative A_trunc entry.
 function [9:0] ecc_column;
  input [8:0] position;
  begin
   if(position<1) ecc_column={1'b0,position}+10'd3;
   else if(position<4) ecc_column={1'b0,position}+10'd4;
   else if(position<11) ecc_column={1'b0,position}+10'd5;
   else if(position<26) ecc_column={1'b0,position}+10'd6;
   else if(position<57) ecc_column={1'b0,position}+10'd7;
   else if(position<120) ecc_column={1'b0,position}+10'd8;
   else if(position<247) ecc_column={1'b0,position}+10'd9;
   else if(position<502) ecc_column={1'b0,position}+10'd10;
   else ecc_column={1'b0,position}+10'd11;
  end
 endfunction
 // 1023 means an omitted mother-code coordinate: it must be rejected.
 function [9:0] ecc_location;
  input [9:0] s;
  begin
   case(s)
    1:ecc_location=512;2:ecc_location=513;4:ecc_location=514;
    8:ecc_location=515;16:ecc_location=516;32:ecc_location=517;
    64:ecc_location=518;128:ecc_location=519;256:ecc_location=520;
    512:ecc_location=521;
    default: begin
     if(s<3 || s>522) ecc_location=1023;
     else if(s<4)ecc_location=s-10'd3;
     else if(s<8)ecc_location=s-10'd4;
     else if(s<16)ecc_location=s-10'd5;
     else if(s<32)ecc_location=s-10'd6;
     else if(s<64)ecc_location=s-10'd7;
     else if(s<128)ecc_location=s-10'd8;
     else if(s<256)ecc_location=s-10'd9;
     else if(s<512)ecc_location=s-10'd10;
     else ecc_location=s-10'd11;
    end
   endcase
  end
 endfunction
 wire [9:0] error_location=ecc_location(syndrome);
 wire [7:0] scan_data=codeword[{scan_byte,3'b0} +: 8];
 reg [9:0] scan_syndrome;
 integer j;
 always @* begin
  scan_syndrome=0;
  for(j=0;j<8;j=j+1)
   if(scan_data[j])scan_syndrome=scan_syndrome^ecc_column({scan_byte,3'b0}|j[8:0]);
 end
 wire decoded_bit=(coef_rdata>=16'd865)&&(coef_rdata<16'd2593);
 wire [12:0] message_sum={1'b0,coef_rdata[11:0]}+(codeword[index]?13'd1728:13'd0);
 wire [23:0] value_mask=(24'd1<<d)-1'b1;
 wire [11:0] unpacked_value=(bit_buffer>>(bit_count-d))&value_mask;
 wire has_pack_byte=(bit_count>=8)||((pack_consumed==count)&&(bit_count!=0));
 wire [7:0] pack_byte=(bit_count>=8)?(bit_buffer>>(bit_count-8)):(bit_buffer<<(8-bit_count));
 wire unpack_extract=(state==UNPACK)&&(unpack_extracted<count)&&(bit_count>=d)&&(reserved<16);
 wire [6:0] reserved_bits={2'b0,bit_count}+{2'b0,pending_bytes,3'b0};
 assign busy=state!=IDLE;
 assign cmd_ready=!busy&&((cmd_op!=3)||code_valid);
 assign io_valid=((state==PACK)&&has_pack_byte)||((state==UNPACK)&&(byte_index<total_bytes)&&(reserved_bits <= (7'd16+(unpack_extract?{3'b0,d}:7'd0))));
 assign io_write=(state==PACK)&&!compare_mode;
 assign io_addr=object_base+byte_index;
 assign io_wdata=(state==PACK)?pack_byte:8'b0;
 assign coef_valid=((state==PACK)&&(index<count)&&(reserved<16))||((state==UNPACK)&&(fifo_count!=0))||(state==MSG_READ)||(state==MSG_WRITE);
 assign coef_write=(state==UNPACK)||(state==MSG_WRITE);
 assign coef_addr=coefficient_base+index;
 assign coef_wdata=(state==UNPACK)?value_fifo[fifo_read]:coefficient_value;
 wire io_accept=io_valid&&io_ready;
 wire coef_accept=coef_valid&&coef_ready;
 wire [4:0] after_emit_bits=io_accept?((bit_count>=8)?bit_count-8:5'd0):bit_count;
 wire pack_pop=(state==PACK)&&(fifo_count!=0)&&(({1'b0,after_emit_bits}+{2'b0,d})<=24);
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin
   state<=IDLE;op<=0;d<=0;count<=0;index<=0;pack_consumed<=0;unpack_extracted<=0;
   object_base<=0;coefficient_base<=0;byte_index<=0;total_bytes<=0;
   compare_mode<=0;code_valid<=0;bit_buffer<=0;bit_count<=0;
   fifo_write<=0;fifo_read<=0;fifo_count<=0;reserved<=0;pack_valid<=0;unpack_valid<=0;pending_bytes<=0;
   n0<=0;n1<=0;n2<=0;qproduct2<=0;up_product<=0;reciprocal1<=0;quotient2<=0;
   raw0<=0;raw1<=0;raw2<=0;transformed3<=0;up_result<=0;coefficient_value<=0;
   compare_expected<=0;compare_selected<=0;compare_last<=0;compare_pending<=0;
   codeword<=0;syndrome<=0;total_parity<=0;scan_byte<=0;
   done<=0;ecc_fail<=0;message_out<=0;compare_mismatch<=0;
  end else begin
   done<=0;
   case(state)
    IDLE:if(cmd_valid&&cmd_ready)begin
     op<=cmd_op;d<=cmd_d;count<=cmd_count;index<=0;pack_consumed<=0;unpack_extracted<=0;
     object_base<=cmd_base;coefficient_base<=({11'b0,cmd_slot}<<11)+({11'b0,cmd_slot}<<8);
     byte_index<=0;total_bytes<=({4'b0,cmd_count}*cmd_d+16'd7)>>3;
     compare_mode<=cmd_compare;compare_mismatch<=0;compare_pending<=0;
     bit_buffer<=0;bit_count<=0;syndrome<=0;total_parity<=0;scan_byte<=0;ecc_fail<=0;
     fifo_write<=0;fifo_read<=0;fifo_count<=0;reserved<=0;pack_valid<=0;unpack_valid<=0;pending_bytes<=0;
     case(cmd_op)
      0:if(cmd_count==0)done<=1;else state<=PACK;
      1:if(cmd_count==0)done<=1;else state<=UNPACK;
      2:begin
       for(k=0;k<64;k=k+1)codeword[k*8 +:8]<=cmd_message[511-k*8 -:8];
       codeword[522:512]<=0;code_valid<=0;state<=ECC_SCAN;
      end
      3:state<=MSG_READ;
      4:begin state<=MSG_READ;code_valid<=0;end
      default:done<=1;
     endcase
    end
    PACK:begin
     // A fixed-latency divider and FIFO decouple coefficient reads from bytes.
     pack_valid<={pack_valid[2:0],coef_rvalid};
     if(coef_rvalid)begin n0<=({12'b0,coef_rdata[11:0]}<<d)+24'd1728;raw0<=coef_rdata[11:0];end
     if(pack_valid[0])begin reciprocal1<=n0*13'd4853;n1<=n0;raw1<=raw0;end
     if(pack_valid[1])begin quotient2<=reciprocal1[36:24];qproduct2<=reciprocal1[36:24]*12'd3457;n2<=n1;raw2<=raw1;end
     if(pack_valid[2])begin
      if(d==12)transformed3<={4'b0,raw2};
      else transformed3<=((n2-qproduct2)>=24'd3457)?((quotient2+1'b1)&value_mask):(quotient2&value_mask);
     end
     if(coef_accept)index<=index+1'b1;
     case({coef_accept,pack_pop})2'b10:reserved<=reserved+1'b1;2'b01:reserved<=reserved-1'b1;default:begin end endcase
     if(pack_valid[3])begin value_fifo[fifo_write]<=transformed3;fifo_write<=fifo_write+1'b1;end
     if(pack_pop)begin fifo_read<=fifo_read+1'b1;pack_consumed<=pack_consumed+1'b1;end
     case({pack_valid[3],pack_pop})2'b10:fifo_count<=fifo_count+1'b1;2'b01:fifo_count<=fifo_count-1'b1;default:begin end endcase
     if(pack_pop)begin bit_buffer<=(bit_buffer<<d)|({8'b0,value_fifo[fifo_read]}&value_mask);bit_count<=after_emit_bits+d;end
     else bit_count<=after_emit_bits;
     compare_pending<=io_accept&&compare_mode;
     if(io_accept)begin
      byte_index<=byte_index+1'b1;compare_expected<=pack_byte;compare_selected<=io_addr[1:0]==0;
      compare_last<=(pack_consumed==count)&&(bit_count<=8);
      if(!compare_mode&&(pack_consumed==count)&&(bit_count<=8))begin state<=IDLE;done<=1;end
     end
     if(compare_mode&&compare_pending&&io_rvalid)begin
      if(compare_selected&&(io_rdata!=compare_expected))compare_mismatch<=1;
      if(compare_last)begin state<=IDLE;done<=1;end
     end
    end
    UNPACK:begin
     // Reserve byte-buffer capacity at request acceptance, including in-flight
     // responses, and reserve FIFO capacity when extracting a coefficient.
     if(io_accept)byte_index<=byte_index+1'b1;
     case({io_accept,io_rvalid})2'b10:pending_bytes<=pending_bytes+1'b1;2'b01:pending_bytes<=pending_bytes-1'b1;default:begin end endcase
     if(io_rvalid)bit_buffer<=(bit_buffer<<8)|{16'b0,io_rdata};
     case({io_rvalid,unpack_extract})
      2'b10:bit_count<=bit_count+8;
      2'b01:bit_count<=bit_count-d;
      2'b11:bit_count<=bit_count+8-d;
      default:begin end
     endcase
     unpack_valid<={unpack_valid[0],unpack_extract};
     if(unpack_extract)begin
      up_product<=unpacked_value*12'd3457+(24'd1<<(d-1'b1));raw0<=unpacked_value;
      unpack_extracted<=unpack_extracted+1'b1;
     end
     if(unpack_valid[0])up_result<=(d==12)?{4'b0,raw0}:(up_product>>d);
     if(unpack_valid[1])begin value_fifo[fifo_write]<=up_result;fifo_write<=fifo_write+1'b1;end
     if(coef_accept)begin
      fifo_read<=fifo_read+1'b1;index<=index+1'b1;
      if(index+1'b1==count)begin done<=1;state<=IDLE;end
     end
     case({unpack_valid[1],coef_accept})2'b10:fifo_count<=fifo_count+1'b1;2'b01:fifo_count<=fifo_count-1'b1;default:begin end endcase
     case({unpack_extract,coef_accept})2'b10:reserved<=reserved+1'b1;2'b01:reserved<=reserved-1'b1;default:begin end endcase
    end
    ECC_SCAN:begin
     syndrome<=syndrome^scan_syndrome;total_parity<=total_parity^(^scan_data);
     if(scan_byte==63)state<=ECC_ENC_FINISH;else scan_byte<=scan_byte+1'b1;
    end
    ECC_ENC_FINISH:begin
     codeword[521:512]<=syndrome;codeword[522]<=total_parity^(^syndrome);
     code_valid<=1;state<=IDLE;done<=1;
    end
    MSG_READ:if(coef_ready)state<=MSG_WAIT;
    MSG_WAIT:if(coef_rvalid)begin
     if(op==3)begin coefficient_value<=(message_sum>=13'd3457)?message_sum-13'd3457:message_sum;state<=MSG_WRITE;end
     else begin
      codeword[index]<=decoded_bit;total_parity<=total_parity^decoded_bit;
      if(decoded_bit)begin
       if(index<512)syndrome<=syndrome^ecc_column(index[8:0]);
       else if(index<522)syndrome<=syndrome^(10'd1<<(index-512));
      end
      if(index==522)state<=ECC_DECIDE;else begin index<=index+1'b1;state<=MSG_READ;end
     end
    end
    MSG_WRITE:if(coef_ready)begin
     if(index==522)begin done<=1;state<=IDLE;end else begin index<=index+1'b1;state<=MSG_READ;end
    end
    ECC_DECIDE:begin
     if((syndrome==0)&&total_parity)codeword[522]<=~codeword[522];
     else if(syndrome!=0)begin
      if(!total_parity||(error_location>=523))ecc_fail<=1;
      else codeword[error_location]<=~codeword[error_location];
     end
     state<=ECC_COMMIT;
    end
    ECC_COMMIT:begin
     for(k=0;k<64;k=k+1)message_out[511-k*8 -:8]<=ecc_fail?8'b0:codeword[k*8 +:8];
     done<=1;state<=IDLE;
    end
    default:begin state<=IDLE;code_valid<=0;end
   endcase
  end
 end
endmodule
