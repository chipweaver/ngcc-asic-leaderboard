// Two rounds, explicit CSA reduction, static Tj.
// 34-cycle block service and physical16-word schedule.
module bra_sm3_block_fast(
 input wire clk,rst_n,start,input wire [511:0] block_data,
 input wire [255:0] initial_cv,output wire ready,
 output reg done,output reg [255:0] digest
);
 reg [1:0] phase;
 reg [511:0] words;
 reg [255:0] cv,work_state;
 reg [5:0] round;
 reg [511:0] ww;
 reg [31:0] a,b,c,d,e,f,g,h,t,ss1,ss2,tt1,tt2,nw,ff,gg;
 integer i,jj;
 function automatic [31:0] rol(input [31:0] x,input integer n);
  begin rol=(x << (n%32)) | (x >> ((32-(n%32))%32));end
 endfunction
 function automatic [31:0] p0(input [31:0] x);
  begin p0=x^rol(x,9)^rol(x,17);end
 endfunction
 function automatic [31:0] p1(input [31:0] x);
  begin p1=x^rol(x,15)^rol(x,23);end
 endfunction
 function automatic [31:0] sum3(input [31:0] x,y,z);
  reg [31:0] s,c;
  begin s=x^y^z;c=((x&y)|(x&z)|(y&z))<<1;sum3=s+c;end
 endfunction
 function automatic [31:0] sum4(input [31:0] x,y,z,w);
  reg [31:0] s,c,s2,c2;
  begin
   s=x^y^z;c=((x&y)|(x&z)|(y&z))<<1;
   s2=s^c^w;c2=((s&c)|(s&w)|(c&w))<<1;
   sum4=s2+c2;
  end
 endfunction
 // These are algorithm-public rol(T_j,j) constants, not message-derived CVs.
 function automatic [31:0] round_constant(input [5:0] index);
  begin case(index)
   6'd0:round_constant=32'h79cc4519;
   6'd1:round_constant=32'hf3988a32;
   6'd2:round_constant=32'he7311465;
   6'd3:round_constant=32'hce6228cb;
   6'd4:round_constant=32'h9cc45197;
   6'd5:round_constant=32'h3988a32f;
   6'd6:round_constant=32'h7311465e;
   6'd7:round_constant=32'he6228cbc;
   6'd8:round_constant=32'hcc451979;
   6'd9:round_constant=32'h988a32f3;
   6'd10:round_constant=32'h311465e7;
   6'd11:round_constant=32'h6228cbce;
   6'd12:round_constant=32'hc451979c;
   6'd13:round_constant=32'h88a32f39;
   6'd14:round_constant=32'h11465e73;
   6'd15:round_constant=32'h228cbce6;
   6'd16:round_constant=32'h9d8a7a87;
   6'd17:round_constant=32'h3b14f50f;
   6'd18:round_constant=32'h7629ea1e;
   6'd19:round_constant=32'hec53d43c;
   6'd20:round_constant=32'hd8a7a879;
   6'd21:round_constant=32'hb14f50f3;
   6'd22:round_constant=32'h629ea1e7;
   6'd23:round_constant=32'hc53d43ce;
   6'd24:round_constant=32'h8a7a879d;
   6'd25:round_constant=32'h14f50f3b;
   6'd26:round_constant=32'h29ea1e76;
   6'd27:round_constant=32'h53d43cec;
   6'd28:round_constant=32'ha7a879d8;
   6'd29:round_constant=32'h4f50f3b1;
   6'd30:round_constant=32'h9ea1e762;
   6'd31:round_constant=32'h3d43cec5;
   6'd32:round_constant=32'h7a879d8a;
   6'd33:round_constant=32'hf50f3b14;
   6'd34:round_constant=32'hea1e7629;
   6'd35:round_constant=32'hd43cec53;
   6'd36:round_constant=32'ha879d8a7;
   6'd37:round_constant=32'h50f3b14f;
   6'd38:round_constant=32'ha1e7629e;
   6'd39:round_constant=32'h43cec53d;
   6'd40:round_constant=32'h879d8a7a;
   6'd41:round_constant=32'h0f3b14f5;
   6'd42:round_constant=32'h1e7629ea;
   6'd43:round_constant=32'h3cec53d4;
   6'd44:round_constant=32'h79d8a7a8;
   6'd45:round_constant=32'hf3b14f50;
   6'd46:round_constant=32'he7629ea1;
   6'd47:round_constant=32'hcec53d43;
   6'd48:round_constant=32'h9d8a7a87;
   6'd49:round_constant=32'h3b14f50f;
   6'd50:round_constant=32'h7629ea1e;
   6'd51:round_constant=32'hec53d43c;
   6'd52:round_constant=32'hd8a7a879;
   6'd53:round_constant=32'hb14f50f3;
   6'd54:round_constant=32'h629ea1e7;
   6'd55:round_constant=32'hc53d43ce;
   6'd56:round_constant=32'h8a7a879d;
   6'd57:round_constant=32'h14f50f3b;
   6'd58:round_constant=32'h29ea1e76;
   6'd59:round_constant=32'h53d43cec;
   6'd60:round_constant=32'ha7a879d8;
   6'd61:round_constant=32'h4f50f3b1;
   6'd62:round_constant=32'h9ea1e762;
   6'd63:round_constant=32'h3d43cec5;
   default:round_constant=0;
  endcase end
 endfunction
 always @* begin
  ww=words;{a,b,c,d,e,f,g,h}=work_state;
  for(i=0;i<2;i=i+1) begin
   jj={26'b0,round}+i;t=round_constant(jj[5:0]);
   ff=jj<16?(a^b^c):((a&b)|(a&c)|(b&c));
   gg=jj<16?(e^f^g):((e&f)|((~e)&g));
   ss1=rol(sum3(rol(a,12),e,t),7);ss2=ss1^rol(a,12);
   tt1=sum4(ff,d,ss2,(ww[511-:32]^ww[383-:32]));
   tt2=sum4(gg,h,ss1,ww[511-:32]);
   nw=p1(ww[511-:32]^ww[287-:32]^rol(ww[95-:32],15))^rol(ww[415-:32],7)^ww[191-:32];
   d=c;c=rol(b,9);b=a;a=tt1;h=g;g=rol(f,19);f=e;e=p0(tt2);
   ww={ww[479:0],nw};
  end
 end
 assign ready=phase==0;
 always @(posedge clk or negedge rst_n) begin
  if(!rst_n) begin phase<=0;done<=0;digest<=0;words<=0;cv<=0;work_state<=0;round<=0;end
  else begin
   done<=0;
   case(phase)
    0:if(start)begin words<=block_data;cv<=initial_cv;work_state<=initial_cv;round<=0;phase<=1;end
    1:begin words<=ww;work_state<={a,b,c,d,e,f,g,h};round<=round+2;if(round==62)phase<=2;end
    2:begin digest<=cv^work_state;done<=1;phase<=0;end
    default:phase<=0;
   endcase
  end
 end
endmodule


// Offset-aware word ingress. Both offsets process the same accepted word once.
// A crossing word retains its at most seven bytes while the full block runs.
module bra_sm3_word_fast(
 input wire clk,rst_n,start,input wire [15:0] msg_bytes,
 input wire prefix_mode,input wire [255:0] initial_cv,
 input wire word_valid,output wire word_ready,input wire [63:0] word_data,
 output wire block_start,output wire [511:0] block_data,
 output wire [255:0] block_cv,input wire block_done,input wire [255:0] block_digest,
 output reg done,output reg [255:0] digest
);
 localparam IDLE=0,FILL=1,PAD=2,SEND=3,WAIT_BLOCK=4;
 reg [2:0] state;
 reg [511:0] fill,spill;
 reg [6:0] pos,spill_count;
 reg [15:0] remaining;
 reg [19:0] total_bits;
 reg mode,final_block,pad_second;
 reg [255:0] cv;
 reg [1023:0] appended,padded;
 reg [63:0] packed_word;
 integer n,j,p;
 assign word_ready=state==FILL;
 assign block_start=state==SEND;
 assign block_data=fill;
 assign block_cv=cv;
 always @* begin
  n=remaining>=8?8:remaining;
  // Every offered message word starts at byte offset0 (plain) or2
  // (HMAC prefix). Mask the last word before a single word insertion.
  packed_word=0;
  for(j=0;j<8;j=j+1)if(j<n)packed_word[63-8*j-:8]=word_data[8*j+:8];
  appended={fill,512'b0};
  if(!mode)appended[1023-64*pos[5:3]-:64]=packed_word;
  else begin
   appended[1007-64*pos[5:3]-:48]=packed_word[63:16];
   appended[959-64*pos[5:3]-:16]=packed_word[15:0];
  end
  // Constant destinations avoid cascaded wide dynamic byte-write muxes.
  padded={fill,512'b0};p=pos+(mode?0:2);
  for(j=0;j<128;j=j+1)begin
   if(!mode && j==pos)padded[1023-8*j-:8]=8'h02;
   if(!mode && j==pos+1)padded[1023-8*j-:8]=0;
   if(j==p)padded[1023-8*j-:8]=8'h80;
  end
  if(p<56)padded[575:512]={44'b0,total_bits};
  else padded[63:0]={44'b0,total_bits};
 end
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin state<=IDLE;fill<=0;spill<=0;pos<=0;spill_count<=0;remaining<=0;total_bits<=0;mode<=0;final_block<=0;pad_second<=0;cv<=0;done<=0;digest<=0;end
  else begin
   done<=0;
   if(start)begin
    fill<=prefix_mode?{16'h0200,496'b0}:512'b0;pos<=prefix_mode?2:0;
    spill<=0;spill_count<=0;remaining<=msg_bytes;total_bits<=({4'b0,msg_bytes}+20'd2+(prefix_mode?20'd64:20'd0))<<3;
    mode<=prefix_mode;cv<=initial_cv;final_block<=0;pad_second<=0;state<=msg_bytes==0?PAD:FILL;
   end else case(state)
    FILL:if(word_valid)begin
     remaining<=remaining-n;
     if(pos+n>=64)begin fill<=appended[1023:512];spill<=appended[511:0];spill_count<=pos+n-64;state<=SEND;end
     else begin fill<=appended[1023:512];pos<=pos+n;if(remaining==n)state<=PAD;end
    end
    PAD:begin
     fill<=padded[1023:512];spill<=padded[511:0];spill_count<=0;
     final_block<=p<56;pad_second<=p>=56;state<=SEND;
    end
    SEND:state<=WAIT_BLOCK;
    WAIT_BLOCK:if(block_done)begin
     cv<=block_digest;
     if(final_block)begin digest<=block_digest;done<=1;state<=IDLE;end
     else begin
      fill<=spill;pos<=spill_count;spill<=0;spill_count<=0;
      if(pad_second)begin final_block<=1;pad_second<=0;state<=SEND;end
      else state<=remaining==0?PAD:FILL;
     end
    end
    default:state<=IDLE;
   endcase
  end
 end
endmodule
