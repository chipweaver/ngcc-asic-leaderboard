// Private four-stage implementation of the original scratch-bank mapping.
// One ordered request per edge, fixed four-edge latency. No SRAM is included.
module bag_scalar_mapper(
 input wire clk,rst_n,in_valid,in_we,
 input wire [14:0] in_addr,input wire [127:0] in_data,
 input wire [1:0] in_op,in_level,input wire in_decrypt,
 output wire out_valid,output reg out_we,out_mapped,out_narrow,
 output reg [11:0] out_index,output reg [127:0] out_data);
 localparam X=10816,Y=12376,S=13936,R2=15496,R1=17056,
            E=18616,C1=18841,C2=20401;
 reg [3:0] valid;
 reg c_mapped,c_narrow,c_trans,c_short;
 reg [10:0] c_offset;
 reg [11:0] c_base,c_index;
 always @* begin
  c_mapped=1;c_narrow=0;c_trans=0;c_short=0;
  c_offset=0;c_base=0;c_index=0;
  if(in_addr>=X && in_addr<Y)begin c_index=in_addr-X;c_narrow=!(in_op==2&&in_decrypt);end
  else if(in_addr>=Y && in_addr<S)begin c_index=1560+in_addr-Y;c_narrow=1;end
  else if(in_addr>=S && in_addr<R2)c_index=in_addr-S;
  else if(in_addr>=R2 && in_addr<R1)begin c_offset=in_addr-R2;c_trans=1;c_narrow=1;end
  else if(in_addr>=R1 && in_addr<E)begin c_offset=in_addr-R1;c_trans=1;c_narrow=1;c_base=1560;end
  else if(in_addr>=E && in_addr<C1)begin c_offset=in_addr-E;c_trans=1;c_short=1;c_narrow=1;c_base=3120;end
  else if(in_addr>=C1 && in_addr<C2)begin c_offset=in_addr-C1;c_trans=1;c_base=1560;end
  else if(in_addr>=C2 && in_addr<C2+225)begin c_offset=in_addr-C2;c_trans=1;c_short=1;c_base=3120;end
  else if(in_addr>=C2+256 && in_addr<C2+481)begin c_offset=in_addr-C2-256;c_trans=1;c_short=1;c_base=3376;end
  else c_mapped=0;
 end
 // Parallel constant comparisons and a one-hot reduction avoid a serial
 // priority encoder. All11-bit N inputs have quotient<=48; short inputs use
 // exactly the original9-bit truncation and have quotient<=51.
 function automatic [5:0] quotient(input [10:0] value,
                                  input short_dimension,input [1:0] level);
  reg [64:0] ge;
  reg [63:0] hit [0:5];
  integer q,b;
  begin
   ge=0;ge[0]=1;
   for(q=1;q<64;q=q+1)begin
    if(short_dimension)begin
     case(level)
      0:ge[q]=(value[8:0]>=q*10);
      1:ge[q]=(value[8:0]>=q*12);
      2:ge[q]=(value[8:0]>=q*14);
      default:ge[q]=(value[8:0]>=q*15);
     endcase
    end else begin
     case(level)
      0:ge[q]=(value>=q*42);
      1:ge[q]=(value>=q*65);
      2:ge[q]=(value>=q*83);
      default:ge[q]=(value>=q*104);
     endcase
    end
   end
   quotient=0;
   for(b=0;b<6;b=b+1)begin
    hit[b]=0;
    for(q=1;q<64;q=q+1)if(q[b])hit[b][q]=ge[q]&&!ge[q+1];
    quotient[b]=|hit[b];
   end
  end
 endfunction
 function automatic [12:0] multiple(input [5:0] q,
                                   input short_dimension,input [1:0] level);
  begin
   if(short_dimension)case(level)
    0:multiple=q*10;1:multiple=q*12;2:multiple=q*14;default:multiple=q*15;
   endcase
   else case(level)
    0:multiple=q*42;1:multiple=q*65;2:multiple=q*83;default:multiple=q*104;
   endcase
  end
 endfunction
 function automatic [11:0] strided(input [6:0] rem,input [1:0] level);
  begin case(level)
   0:strided=rem*10;1:strided=rem*13;default:strided=rem*15;
  endcase end
 endfunction
 reg s1_we,s1_mapped,s1_narrow,s1_trans,s1_short;
 reg [1:0] s1_level;
 reg [10:0] s1_offset;
 reg [11:0] s1_base,s1_index;
 reg [127:0] s1_data;
 reg s2_we,s2_mapped,s2_narrow,s2_trans,s2_short;
 reg [1:0] s2_level;
 reg [10:0] s2_offset;
 reg [11:0] s2_base,s2_index;
 reg [5:0] s2_q;
 reg [127:0] s2_data;
 reg s3_we,s3_mapped,s3_narrow,s3_trans;
 reg [1:0] s3_level;
 reg [11:0] s3_base,s3_index;
 reg [5:0] s3_q;
 reg [6:0] s3_rem;
 reg [127:0] s3_data;
 wire [12:0] remainder_value=(s2_short?{4'b0,s2_offset[8:0]}:{2'b0,s2_offset})-
                            multiple(s2_q,s2_short,s2_level);
 assign out_valid=valid[3]&&rst_n;
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)valid<=0;
  else valid<={valid[2:0],in_valid};
 end
 // Unreset data is consumed only with its pipelined validity bit.
 always @(posedge clk)begin
  s1_we<=in_we;s1_mapped<=c_mapped;s1_narrow<=c_narrow;
  s1_trans<=c_trans;s1_short<=c_short;s1_level<=in_level;
  s1_offset<=c_offset;s1_base<=c_base;s1_index<=c_index;s1_data<=in_data;
  s2_we<=s1_we;s2_mapped<=s1_mapped;s2_narrow<=s1_narrow;
  s2_trans<=s1_trans;s2_short<=s1_short;s2_level<=s1_level;
  s2_offset<=s1_offset;s2_base<=s1_base;s2_index<=s1_index;s2_data<=s1_data;
  s2_q<=quotient(s1_offset,s1_short,s1_level);
  s3_we<=s2_we;s3_mapped<=s2_mapped;s3_narrow<=s2_narrow;
  s3_trans<=s2_trans;s3_level<=s2_level;
  s3_base<=s2_base;s3_index<=s2_index;s3_data<=s2_data;
  s3_q<=s2_q;s3_rem<=remainder_value[6:0];
  out_we<=s3_we;out_mapped<=s3_mapped;out_narrow<=s3_narrow;out_data<=s3_data;
  out_index<=s3_trans?s3_base+strided(s3_rem,s3_level)+s3_q:s3_index;
 end
endmodule
