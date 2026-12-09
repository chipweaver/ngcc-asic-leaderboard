// Alternative worker: schoolbook convolution and three physically shared modular
// ALUs. Four butterfly contexts and the pipelined16word radix2 tile are retained.
module amoeba_poly_worker_compact(
 input clk,rst_n,
 input host_en,host_we,host_quad,input [8:0] host_addr,input [15:0] host_wdata,input [63:0] host_qwdata,output [15:0] host_rdata,output [63:0] host_qrdata,
 input ab_valid,ab_select,input [2:0] ab_index,input [11:0] ab_data,
 input bf_start,input [2:0] bf_op,bf_count,input [8:0] bf_a0,bf_a1,bf_a2,input [11:0] bf_z,bf_zz,bf_omega,
 input mul_start,input [3:0] mul_k,input [11:0] mul_root,
 input [2:0] result_index,output [11:0] result_data,
 output reg complete,output reg [9:0] root_request);
localparam IDLE=0,R0=1,R1=2,R2=3,R3=4,BPRE0=5,BPRE1=6,BPRE2=7,BPRE3=8,
 BISSUE=9,BDRAIN=10,BPOST0=11,BPOST1=12,BPOST2=13,W0=14,W1=15,W2=16,
 KISSUE=17,KDRAIN=18,KFOLD=19,KFDRAIN=20,TLOAD=21,TDRAIN=22,TISSUE=23,TWAIT=24,TSTORE=25;
reg [4:0] state;
reg [2:0] op,count;
reg [8:0] a0,a1,a2;
reg [11:0] z,zz,omega;
reg [11:0] x[0:3],y[0:3],w[0:3],t[0:3],u[0:3],v[0:3];
reg [3:0] men,mwe;
reg [6:0] ma[0:3];reg [15:0] md[0:3];wire [15:0] mr[0:3];reg [1:0] host_read_bank;
assign host_rdata=mr[host_read_bank];assign host_qrdata={mr[3],mr[2],mr[1],mr[0]};
genvar b;generate for(b=0;b<4;b=b+1)begin:bank
 amoeba_poly_sram_128x16 ram(.clk(clk),.en(men[b]),.we(mwe[b]),.addr(ma[b]),.wdata(md[b]),.rdata(mr[b]));
end endgenerate
always @(posedge clk)if(state==IDLE&&host_en&&!host_we)host_read_bank<=host_addr[1:0];
reg mm_valid;reg [11:0] mm_a,mm_b;wire mm_out_valid;wire [11:0] mm_y;
amoeba_poly_modmul_compact multiplier(.clk(clk),.rst_n(rst_n),.valid(mm_valid),.a(mm_a),.b(mm_b),.out_valid(mm_out_valid),.y(mm_y));
reg [11:0] aa[0:7],bb[0:7],hh[0:14],rr[0:7];
reg [3:0] k;reg [11:0] root;
reg [6:0] issue,received;reg [2:0] ki,kj;
reg [3:0] htag0,htag1,htag2,htag3;
reg [3:0] fold_issue,fold_received;
reg phase;reg [3:0] bi,br;reg [3:0] btotal;reg [8:0] access_addr;
reg [11:0] tile[0:15];reg [1:0] tile_stage;reg [2:0] chunk;reg [3:0] ti,tr;
reg [3:0] tile_offset,tia,tib,tra,trb;
integer j,c;
wire [6:0] product_count=k*k;
assign result_data=rr[result_index];
function [3:0] tile_first;
 input [3:0] off;input [2:0] n;
 begin case(off)
 1:tile_first={n,1'b0};2:tile_first={n[2:1],1'b0,n[0]};
 4:tile_first={n[2],1'b0,n[1:0]};default:tile_first={1'b0,n};endcase end
endfunction
// One carry chain forms add/sub; one constant correction chain canonicalizes.
// Canonical operands guarantee raw range -3456..6912.
function [11:0] mod_alu;
 input [11:0] a,b;input subtract;
 reg [12:0] raw;reg [13:0] adjusted;
 begin
 raw={1'b0,a}+(subtract?{1'b1,~b}:{1'b0,b})+subtract;
 adjusted={subtract&raw[12],raw}+(subtract?14'd3457:14'd12927);
 mod_alu=subtract?(raw[12]?adjusted[11:0]:raw[11:0]):(adjusted[13]?raw[11:0]:adjusted[11:0]);
 end
endfunction
wire [3:0] issue_local=bi-{1'b0,count},return_local=br-{1'b0,count};
wire [1:0] issue_context=(bi<count)?bi[1:0]:issue_local[1:0];
wire [1:0] return_context=(br<count)?br[1:0]:return_local[1:0];
reg [11:0] alu0_a,alu0_b,alu1_a,alu1_b,alu2_a,alu2_b;reg alu0_sub,alu1_sub,alu2_sub;
wire [11:0] alu0_y=mod_alu(alu0_a,alu0_b,alu0_sub);
wire [11:0] alu1_y=mod_alu(alu1_a,alu1_b,alu1_sub);
wire [11:0] alu2_y=mod_alu(alu2_a,alu2_b,alu2_sub);
always @* begin
 alu0_a=0;alu0_b=0;alu1_a=0;alu1_b=0;alu2_a=0;alu2_b=0;alu0_sub=0;alu1_sub=0;alu2_sub=0;
 if(state==BISSUE)begin
  if(!phase)case(op)
   0:begin alu0_a=x[issue_context];alu0_b=y[issue_context];end
   3,5:begin alu0_a=x[issue_context];alu0_b=y[issue_context];alu0_sub=1;alu1_a=x[issue_context];alu1_b=y[issue_context];end
   4:begin alu0_a=y[issue_context];alu0_b=w[issue_context];alu0_sub=1;alu1_a=x[issue_context];alu1_b=y[issue_context];alu2_a=alu1_y;alu2_b=w[issue_context];end
   default:begin end
  endcase
  else case(op)
   4:begin alu0_a=x[issue_context];alu0_b=bi<count?w[issue_context]:y[issue_context];alu0_sub=1;alu1_a=alu0_y;alu1_b=v[issue_context];alu1_sub=bi>=count;end
   5:begin alu0_a=bi<count?u[issue_context]:v[issue_context];alu0_b=alu0_a;alu1_a=alu0_y;alu1_b=bi<count?v[issue_context]:u[issue_context];alu1_sub=1;end
   default:begin end
  endcase
 end
 if((state==BISSUE||state==BDRAIN)&&mm_out_valid)begin
  if(!phase)case(op)
   1:if(br<count)begin
     alu0_a=x[return_context];alu0_b=mm_y;alu0_sub=0;
     alu1_a=x[return_context];alu1_b=mm_y;alu1_sub=1;
    end else begin
     alu0_a=x[return_context];alu0_b=mm_y;alu0_sub=1;
     alu1_a=y[return_context];alu1_b=mm_y;alu1_sub=0;
     alu2_a=t[return_context];alu2_b=mm_y;alu2_sub=1;
    end
   0,2:begin
    alu1_a=x[return_context];alu1_b=mm_y;alu1_sub=0;
    alu2_a=op==0?u[return_context]:x[return_context];alu2_b=mm_y;alu2_sub=1;
   end
   5:begin alu2_a=mm_y;alu2_b=y[return_context];alu2_sub=0;end
   default:begin end
  endcase
  else if(op==1)begin
   alu1_a=w[return_context];alu1_b=mm_y;alu1_sub=0;
   alu2_a=u[return_context];alu2_b=mm_y;alu2_sub=1;
  end
 end
 if(state==KISSUE||state==KDRAIN)begin alu0_a=hh[htag3];alu0_b=mm_y;end
 if(state==KFOLD||state==KFDRAIN)begin alu0_a=hh[fold_received];alu0_b=mm_y;end
 if(state==TISSUE&&op==7)begin alu0_a=tile[tia];alu0_b=tile[tib];alu0_sub=1;end
 if((state==TISSUE||state==TWAIT)&&mm_out_valid)begin
  if(op==6)begin alu0_a=tile[tra];alu0_b=mm_y;alu0_sub=0;alu1_a=tile[tra];alu1_b=mm_y;alu1_sub=1;end
  else begin alu1_a=tile[tra];alu1_b=tile[trb];alu1_sub=0;end
 end
end
always @* begin
 men=0;mwe=0;mm_valid=0;mm_a=0;mm_b=0;access_addr=0;root_request=0;
 tile_offset=op==6?(4'd8>>tile_stage):(4'd1<<tile_stage);
 tia=tile_first(tile_offset,ti[2:0]);tib=tia+tile_offset;
 tra=tile_first(tile_offset,tr[2:0]);trb=tra+tile_offset;
 for(c=0;c<4;c=c+1)begin ma[c]=0;md[c]=0;end
 btotal=count;
 if((!phase&&op==1)||(phase&&(op==4||op==5)))btotal={count,1'b0};
 if(state==IDLE&&host_en)begin
  if(host_quad)for(c=0;c<4;c=c+1)begin men[c]=1;mwe[c]=host_we;ma[c]=host_addr[8:2];md[c]=host_qwdata[c*16+:16];end
  else begin men[host_addr[1:0]]=1;mwe[host_addr[1:0]]=host_we;ma[host_addr[1:0]]=host_addr[8:2];md[host_addr[1:0]]=host_wdata;end
 end
 if(state==R0||state==R1||(state==R2&&(op==1||op==4)))begin
  for(c=0;c<4;c=c+1)if(c<count)begin
   access_addr=(state==R0?a0:(state==R1?a1:a2))+c;men[access_addr[1:0]]=1;ma[access_addr[1:0]]=access_addr[8:2];
  end
 end
 if(state==W0||state==W1||state==W2)begin
  for(c=0;c<4;c=c+1)if(c<count)begin
   access_addr=(state==W0?a0:(state==W1?a1:a2))+c;men[access_addr[1:0]]=1;mwe[access_addr[1:0]]=1;
   ma[access_addr[1:0]]=access_addr[8:2];md[access_addr[1:0]]={4'b0,(state==W0?x[c]:(state==W1?y[c]:w[c]))};
  end
 end
 if(state==BISSUE)begin
  mm_valid=1;
  if(!phase)case(op)
   1:begin mm_a=bi<count?z:zz;mm_b=bi<count?y[issue_context]:w[issue_context];end
   4:begin mm_a=omega;mm_b=alu0_y;end
   3,5:begin mm_a=z;mm_b=alu0_y;end
   default:begin mm_a=z;mm_b=y[issue_context];end
  endcase
  else case(op)
   1:begin mm_a=omega;mm_b=v[issue_context];end
   4:begin mm_a=bi<count?z:zz;mm_b=alu1_y;end
   5:begin mm_a=12'd3449;mm_b=alu1_y;end
   default:begin end
  endcase
 end
 if(state==TLOAD||state==TSTORE)for(c=0;c<4;c=c+1)begin men[c]=1;mwe[c]=state==TSTORE;ma[c]=(a0>>2)+chunk;md[c]={4'b0,tile[chunk*4+c]};end
 if(state==TISSUE)begin
  mm_valid=1;mm_a=bf_z;mm_b=op==6?tile[tib]:alu0_y;
  if(op==6)case(tile_stage)
   0:root_request=26+(a0>>4)*2;
   1:root_request=62+(a0>>4)*4+(ti>>2)*2;
   2:root_request=134+(a0>>4)*8+(ti>>1)*2;
   3:root_request=278+(a0>>4)*16+ti*2;
  endcase
  else case(tile_stage)
   0:root_request=287-(a0>>4)*16-ti*2;
   1:root_request=431-(a0>>4)*8-(ti>>1)*2;
   2:root_request=503-(a0>>4)*4-(ti>>2)*2;
   3:root_request=539-(a0>>4)*2;
  endcase
 end
 if(state==KISSUE)begin mm_valid=1;mm_a=aa[ki];mm_b=bb[kj];end
 if(state==KFOLD)begin mm_valid=1;mm_a=root;mm_b=hh[fold_issue+k];end
end
always @(posedge clk or negedge rst_n)begin
 if(!rst_n)begin
  state<=IDLE;complete<=0;op<=0;count<=0;a0<=0;a1<=0;a2<=0;z<=0;zz<=0;omega<=0;
  phase<=0;bi<=0;br<=0;k<=0;root<=0;issue<=0;received<=0;ki<=0;kj<=0;
  htag0<=0;htag1<=0;htag2<=0;htag3<=0;fold_issue<=0;fold_received<=0;
  tile_stage<=0;chunk<=0;ti<=0;tr<=0;
  for(j=0;j<8;j=j+1)begin aa[j]<=0;bb[j]<=0;rr[j]<=0;end
  for(j=0;j<15;j=j+1)hh[j]<=0;
  for(j=0;j<16;j=j+1)tile[j]<=0;
  for(j=0;j<4;j=j+1)begin x[j]<=0;y[j]<=0;w[j]<=0;t[j]<=0;u[j]<=0;v[j]<=0;end
 end else begin
  if(ab_valid)begin if(ab_select)bb[ab_index]<=ab_data;else aa[ab_index]<=ab_data;end
  htag0<={1'b0,ki}+{1'b0,kj};htag1<=htag0;htag2<=htag1;htag3<=htag2;
  if((state==TISSUE||state==TWAIT)&&mm_out_valid)begin
   if(op==6)begin tile[tra]<=alu0_y;tile[trb]<=alu1_y;end
   else begin tile[tra]<=alu1_y;tile[trb]<=mm_y;end
   tr<=tr+1'b1;
   if(tr==7)begin
    if(tile_stage==3)begin chunk<=0;state<=TSTORE;end
    else begin tile_stage<=tile_stage+1'b1;ti<=0;tr<=0;state<=TISSUE;end
   end
  end
  if((state==KISSUE||state==KDRAIN)&&mm_out_valid)begin
   hh[htag3]<=alu0_y;received<=received+1'b1;
   if(received+1'b1==product_count)begin fold_issue<=0;fold_received<=0;state<=KFOLD;end
  end
  if((state==KFOLD||state==KFDRAIN)&&mm_out_valid)begin
   rr[fold_received]<=alu0_y;fold_received<=fold_received+1'b1;
   if(fold_received+1'b1==k-1'b1)begin complete<=1;state<=IDLE;end
  end
  if((state==BISSUE||state==BDRAIN)&&mm_out_valid)begin
   br<=br+1'b1;
   if(!phase)case(op)
    1:if(br<count)begin t[return_context]<=mm_y;y[return_context]<=alu0_y;u[return_context]<=alu1_y;end
      else begin w[return_context]<=alu0_y;x[return_context]<=alu1_y;v[return_context]<=alu2_y;end
    4:v[return_context]<=mm_y;
    5:v[return_context]<=alu2_y;
    3:y[return_context]<=mm_y;
    default:begin x[return_context]<=alu1_y;y[return_context]<=alu2_y;end
   endcase
   else case(op)
    1:begin y[return_context]<=alu1_y;w[return_context]<=alu2_y;end
    4:if(br<count)y[return_context]<=mm_y;else w[return_context]<=mm_y;
    5:if(br<count)x[return_context]<=mm_y;else y[return_context]<=mm_y;
    default:begin end
   endcase
   if(br+1'b1==btotal)begin
    bi<=0;br<=0;
    if(!phase&&(op==1||op==4||op==5))begin phase<=1;state<=BISSUE;end
    else state<=W0;
   end
  end
  case(state)
   IDLE:begin
    if(bf_start)begin complete<=0;op<=bf_op;count<=bf_count;a0<=bf_a0;a1<=bf_a1;a2<=bf_a2;z<=bf_z;zz<=bf_zz;omega<=bf_omega;chunk<=0;state<=bf_op>=6?TLOAD:R0;end
    else if(mul_start)begin complete<=0;k<=mul_k;root<=mul_root;issue<=0;received<=0;ki<=0;kj<=0;state<=KISSUE;for(j=0;j<15;j=j+1)hh[j]<=0;end
   end
   R0:state<=R1;
   R1:begin for(j=0;j<4;j=j+1)if(j<count)x[j]<=mr[(a0+j)&3][11:0];state<=R2;end
   R2:begin
    for(j=0;j<4;j=j+1)if(j<count)y[j]<=mr[(a1+j)&3][11:0];
    phase<=0;bi<=0;br<=0;
    if(op==1||op==4)state<=R3;else state<=BISSUE;
   end
   R3:begin for(j=0;j<4;j=j+1)if(j<count)w[j]<=mr[(a2+j)&3][11:0];phase<=0;bi<=0;br<=0;state<=BISSUE;end
   BISSUE:begin
    if(!phase)case(op)
     0:u[issue_context]<=alu0_y;
     3:x[issue_context]<=alu1_y;
     4:t[issue_context]<=alu2_y;
     5:u[issue_context]<=alu1_y;
     default:begin end
    endcase
    else if(op==4&&bi>=count)x[issue_context]<=t[issue_context];
    bi<=bi+1'b1;if(bi+1'b1==btotal)state<=BDRAIN;
   end
   BDRAIN:begin end
   W0:state<=W1;
   W1:if(op==1||op==4)state<=W2;else begin complete<=1;state<=IDLE;end
   W2:begin complete<=1;state<=IDLE;end
   KISSUE:begin
    issue<=issue+1'b1;
    if({1'b0,kj}+1'b1==k)begin kj<=0;ki<=ki+1'b1;end else kj<=kj+1'b1;
    if(issue+1'b1==product_count)state<=KDRAIN;
   end
   KDRAIN:begin end
   KFOLD:begin rr[k-1'b1]<=hh[k-1'b1];fold_issue<=fold_issue+1'b1;if(fold_issue+1'b1==k-1'b1)state<=KFDRAIN;end
   KFDRAIN:begin end
   TLOAD:begin if(chunk!=0)for(j=0;j<4;j=j+1)tile[(chunk-1)*4+j]<=mr[j][11:0];chunk<=chunk+1'b1;if(chunk==3)state<=TDRAIN;end
   TDRAIN:begin for(j=0;j<4;j=j+1)tile[12+j]<=mr[j][11:0];tile_stage<=0;ti<=0;tr<=0;state<=TISSUE;end
   TISSUE:begin ti<=ti+1'b1;if(ti==7)state<=TWAIT;end
   TWAIT:begin end
   TSTORE:begin chunk<=chunk+1'b1;if(chunk==3)begin complete<=1;state<=IDLE;end end
   default:state<=IDLE;
  endcase
 end
end
endmodule
