module amoeba_poly_engine4 #(parameter WORKERS=4)(
 input clk,rst_n,input cmd_valid,output cmd_ready,input [2:0] cmd_op,input [3:0] cmd_k,
 input [2:0] cmd_src0,cmd_src1,cmd_dst,input [11:0] cmd_len,
 output busy,output reg done,
 input coef_valid,output coef_ready,input coef_write,input [13:0] coef_addr,input [15:0] coef_wdata,
 output reg coef_rvalid,output [15:0] coef_rdata);
`include "poly_math.vh"
localparam IDLE=0,LOAD=1,LDRAIN=2,SETUP=3,BSTART=4,BWAIT=5,FLUSH=6,FDRAIN=7,
 RELOADR=8,RELOADW=9,MLOAD=10,MDRAIN=11,MSTART=12,MWAIT=13,MFLUSH=14,
 VREADA=15,VWAITA=16,VREADB=17,VWAITB=18,VWRITE=19,FINISH=20,SHREAD=21,SHWRITE=22;
reg [4:0] state;
reg [2:0] op,src0,src1,dst;reg [3:0] k;reg [11:0] length;
reg [3:0] lane;reg [8:0] index;reg [2:0] worker;reg [3:0] batch_base;reg [11:0] shadow_index;
reg [3:0] active;
reg [2:0] stage;reg [8:0] bs,offset,block_count,block_index,bf_index;reg [9:0] root_index;
reg [2:0] butterfly_op;wire [11:0] z,zz,omega;
wire [9:0] requested_root[0:WORKERS-1];
wire [9:0] selected_root=butterfly_op>=6?requested_root[0]:root_index;
amoeba_poly_roots roots(.inverse(op==1),.p(selected_root),.z(z),.zz(zz),.omega(omega));
reg [3:0] gb_en,gb_we;reg [11:0] gb_addr[0:3];reg [15:0] gb_data[0:3];
reg gen, gwe;reg [13:0] ga;reg [15:0] gd;wire [15:0] gr[0:3];reg [1:0] global_read_bank;
wire [15:0] global_data=gr[global_read_bank];assign coef_rdata=global_data;
assign busy=state!=IDLE;assign coef_ready=rst_n && state==IDLE && !cmd_valid;
assign cmd_ready=rst_n && state==IDLE && !coef_valid && !coef_rvalid && cmd_op<=6 && cmd_src0<=5 && cmd_src1<=5 && cmd_dst<=5 && WORKERS>=1 && WORKERS<=4 && (cmd_k==2 || cmd_k==3 || cmd_k==4 || cmd_k==6 || cmd_k==8);
function [13:0] base;input [2:0] slot;begin base=({11'b0,slot}<<11)+({11'b0,slot}<<8);end endfunction
reg [WORKERS-1:0] hen,hwe,hquad,ab_valid,ab_select,bf_start,mul_start;
reg [63:0] hqd[0:WORKERS-1];wire [63:0] hqr[0:WORKERS-1];
reg [8:0] ha[0:WORKERS-1];reg [15:0] hd[0:WORKERS-1];wire [15:0] hr[0:WORKERS-1];
reg [2:0] ab_index[0:WORKERS-1];reg [11:0] ab_data[0:WORKERS-1];
wire [WORKERS-1:0] complete;wire [11:0] result[0:WORKERS-1];
wire [2:0] bf_count=offset>=4?3'd4:offset[2:0];
wire [8:0] bf_a0=block_index*bs+bf_index;
wire [8:0] bf_a1=bf_a0+offset;
wire [8:0] bf_a2=bf_a1+offset;
reg [8:0] mul_n;
// Every batch worker has its own root index; no broadcast assumption across PolyMul tasks.
wire [11:0] worker_root[0:WORKERS-1];
genvar b;generate for(b=0;b<4;b=b+1)begin:global_bank
 amoeba_poly_sram_4096x16 ram(.clk(clk),.en(gb_en[b]),.we(gb_we[b]),.addr(gb_addr[b]),.wdata(gb_data[b]),.rdata(gr[b]));
end
for(b=0;b<WORKERS;b=b+1)begin:workers
 wire [8:0] root_n=mul_n+b;
 amoeba_poly_yroot yr(.index(root_n),.y(worker_root[b]));
 amoeba_poly_worker4 unit(.clk(clk),.rst_n(rst_n),.host_en(hen[b]),.host_we(hwe[b]),.host_quad(hquad[b]),.host_qwdata(hqd[b]),.host_qrdata(hqr[b]),.host_addr(ha[b]),.host_wdata(hd[b]),.host_rdata(hr[b]),
 .ab_valid(ab_valid[b]),.ab_select(ab_select[b]),.ab_index(ab_index[b]),.ab_data(ab_data[b]),
 .bf_start(bf_start[b]),.bf_op(butterfly_op),.bf_count(bf_count),.bf_a0(bf_a0),.bf_a1(bf_a1),.bf_a2(bf_a2),.bf_z(z),.bf_zz(zz),.bf_omega(omega),
 .mul_start(mul_start[b]),.mul_k(k),.mul_root(worker_root[b]),.result_index(lane[2:0]),.result_data(result[b]),.complete(complete[b]),.root_request(requested_root[b]));
end endgenerate
reg read_pending;reg [2:0] tag_worker;reg [8:0] tag_addr;reg tag_ab,tag_select;reg [2:0] tag_index;
reg [2:0] load_worker;reg [8:0] load_addr;reg [2:0] load_index;reg load_select;
reg [11:0] vec_index;reg [11:0] va,vb;reg [11:0] vqa[0:3];
reg all_complete;integer i,c;
reg [2:0] burst_count;
reg [2:0] tag_w[0:3],next_w[0:3];reg [8:0] tag_a[0:3],next_a[0:3];reg [1:0] tag_b[0:3],next_b[0:3];
reg [13:0] tag_g[0:3],next_g[0:3];reg [2:0] tag_count;reg [13:0] burst_address;
always @* begin
 gen=0;gwe=0;ga=0;gd=0;hen=0;hwe=0;hquad=0;ab_valid=0;ab_select=0;bf_start=0;mul_start=0;
 load_worker=0;load_addr=0;load_index=0;load_select=0;all_complete=1;
 burst_count=0;burst_address=0;gb_en=0;gb_we=0;
 for(c=0;c<4;c=c+1)begin gb_addr[c]=0;gb_data[c]=0;next_w[c]=0;next_a[c]=0;next_b[c]=0;next_g[c]=0;end
 for(c=0;c<WORKERS;c=c+1)begin ha[c]=0;hd[c]=0;hqd[c]=0;ab_index[c]=0;ab_data[c]=0;if(c<active && !complete[c])all_complete=0;end
 if(state==IDLE && coef_valid && coef_ready)begin gen=1;gwe=coef_write;ga=coef_addr;gd=coef_wdata;end
 if(state==BSTART)for(c=0;c<WORKERS;c=c+1)if(c<active)bf_start[c]=1;
 // MLOAD uses lane as input coefficient lane, worker as task number, and tag_select as A/B phase.
 if(state==MLOAD)begin
 burst_count=active-worker>=4?4:active-worker;
 load_index=lane[2:0];load_select=tag_select;
 for(c=0;c<4;c=c+1)if(c<burst_count)begin
 burst_address=base(tag_select?src1:src0)+lane*288+mul_n+worker+c;
 gb_en[burst_address[1:0]]=1;gb_addr[burst_address[1:0]]=burst_address[13:2];next_w[c]=worker+c;next_b[c]=burst_address[1:0];
 end
 end
 if((state==MLOAD || state==MDRAIN) && read_pending)begin
 for(c=0;c<4;c=c+1)if(c<tag_count)begin ab_valid[tag_w[c]]=1;ab_select[tag_w[c]]=tag_ab;ab_index[tag_w[c]]=tag_index;ab_data[tag_w[c]]=canon(gr[tag_b[c]]);end
 end
 if(state==MSTART)for(c=0;c<WORKERS;c=c+1)if(c<active)mul_start[c]=1;
 if(state==MFLUSH)begin
 burst_count=active-worker>=4?4:active-worker;
 for(c=0;c<4;c=c+1)if(c<burst_count)begin
 burst_address=base(dst)+lane*288+mul_n+worker+c;
 gb_en[burst_address[1:0]]=1;gb_we[burst_address[1:0]]=1;gb_addr[burst_address[1:0]]=burst_address[13:2];gb_data[burst_address[1:0]]={4'b0,result[worker+c]};
 end
 end
 if(state==VREADA || state==VREADB || state==VWRITE)begin
 burst_count=length-vec_index>=4?4:length-vec_index;
 burst_address=base(state==VREADA?src0:(state==VREADB?src1:dst))+vec_index;
 for(c=0;c<4;c=c+1)if(c<burst_count)begin
 gb_en[c]=1;gb_we[c]=state==VWRITE;gb_addr[c]=burst_address[13:2];
 gb_data[c]={4'b0,(op==3?addq(vqa[c],canon(gr[c])):(op==4?subq(vqa[c],canon(gr[c])):canon(gr[c])))};
 end
 end
 // Four physical global banks may each accept one independent request per edge.
 if(gen)begin gb_en[ga[1:0]]=1;gb_we[ga[1:0]]=gwe;gb_addr[ga[1:0]]=ga[13:2];gb_data[ga[1:0]]=gd;end
 if(state==SHREAD || state==SHWRITE)begin
 burst_address=base(state==SHREAD?src0:3'd6)+shadow_index;
 for(c=0;c<4;c=c+1)begin
 gb_en[c]=1;gb_we[c]=state==SHWRITE;gb_addr[c]=burst_address[13:2];gb_data[c]=gr[c];
 end
 end
 if(state==LOAD)begin
 if(op==0)begin
 burst_count=active;
 for(c=0;c<4;c=c+1)if(c<active)begin
 burst_address=base(3'd6)+index*k+batch_base+c;
 gb_en[burst_address[1:0]]=1;gb_addr[burst_address[1:0]]=burst_address[13:2];
 next_b[c]=burst_address[1:0];next_w[c]=c;next_a[c]=index;
 end
 end else begin
 burst_count=4;burst_address=base(3'd6)+(batch_base+lane)*288+index;
 for(c=0;c<4;c=c+1)begin gb_en[c]=1;gb_addr[c]=burst_address[13:2];end
 load_worker=lane;load_addr=index;
 end
 end
 if((state==LOAD || state==LDRAIN) && read_pending)begin
 if(op==0)begin
 for(c=0;c<4;c=c+1)if(c<tag_count)begin hen[tag_w[c]]=1;hwe[tag_w[c]]=1;ha[tag_w[c]]=tag_a[c];hd[tag_w[c]]={4'b0,canon(gr[tag_b[c]])};end
 end else begin
 hen[tag_worker]=1;hwe[tag_worker]=1;hquad[tag_worker]=1;ha[tag_worker]=tag_addr;
 for(c=0;c<4;c=c+1)hqd[tag_worker][c*16+:16]={4'b0,canon(gr[c])};
 end
 end
 if(state==FLUSH)begin
 if(op==0)begin burst_count=4;hen[worker]=1;hquad[worker]=1;ha[worker]=index;end
 else begin
 burst_count=active-worker>=4?4:active-worker;
 for(c=0;c<4;c=c+1)if(c<burst_count)begin
 hen[worker+c]=1;ha[worker+c]=index;next_w[c]=worker+c;
 next_g[c]=base(dst)+index*k+worker+c+batch_base;
 end
 end
 end
 if((state==FLUSH || state==FDRAIN) && read_pending)begin
 if(op==0)begin
 burst_address=base(dst)+(tag_worker+batch_base)*288+tag_addr;
 for(c=0;c<4;c=c+1)begin gb_en[c]=1;gb_we[c]=1;gb_addr[c]=burst_address[13:2];gb_data[c]=hqr[tag_worker][c*16+:16];end
 end else begin
 for(c=0;c<4;c=c+1)if(c<tag_count)begin
 gb_en[tag_g[c][1:0]]=1;gb_we[tag_g[c][1:0]]=1;gb_addr[tag_g[c][1:0]]=tag_g[c][13:2];gb_data[tag_g[c][1:0]]=hr[tag_w[c]];
 end
 end
 end

end
always @(posedge clk)if(gen && !gwe)global_read_bank<=ga[1:0];
always @(posedge clk or negedge rst_n)begin
 if(!rst_n)begin
 state<=IDLE;done<=0;coef_rvalid<=0;op<=0;src0<=0;src1<=0;dst<=0;k<=0;length<=0;lane<=0;index<=0;worker<=0;batch_base<=0;shadow_index<=0;active<=0;
 stage<=0;bs<=0;offset<=0;block_count<=0;block_index<=0;bf_index<=0;root_index<=0;butterfly_op<=0;
 read_pending<=0;tag_count<=0;for(i=0;i<4;i=i+1)begin vqa[i]<=0;tag_w[i]<=0;tag_a[i]<=0;tag_b[i]<=0;tag_g[i]<=0;end tag_worker<=0;tag_addr<=0;tag_ab<=0;tag_select<=0;tag_index<=0;mul_n<=0;vec_index<=0;va<=0;vb<=0;
 end else begin
 done<=0;coef_rvalid<=state==IDLE && coef_valid && coef_ready && !coef_write;
 read_pending<=0;
 if(state==LOAD)begin read_pending<=1;tag_worker<=load_worker;tag_addr<=load_addr;tag_count<=burst_count;
 for(i=0;i<4;i=i+1)begin tag_w[i]<=next_w[i];tag_a[i]<=next_a[i];tag_b[i]<=next_b[i];end end
 if(state==FLUSH)begin read_pending<=1;tag_worker<=worker;tag_addr<=index;tag_count<=burst_count;
 for(i=0;i<4;i=i+1)begin tag_w[i]<=next_w[i];tag_g[i]<=next_g[i];end end
 if(state==MLOAD)begin read_pending<=1;tag_count<=burst_count;tag_index<=load_index;tag_ab<=load_select;
 for(i=0;i<4;i=i+1)begin tag_w[i]<=next_w[i];tag_b[i]<=next_b[i];end end
 case(state)
 IDLE:if(cmd_valid && cmd_ready)begin
 op<=cmd_op;src0<=cmd_src0;src1<=cmd_src1;dst<=cmd_dst;k<=cmd_k;length<=cmd_len;
 lane<=0;index<=0;worker<=0;batch_base<=0;shadow_index<=0;active<=cmd_k<WORKERS?cmd_k:WORKERS;
 vec_index<=0;mul_n<=0;tag_select<=0;
 if(cmd_op<=1)state<=SHREAD;else if(cmd_op==2)begin active<=WORKERS;state<=MLOAD;end
 else if(cmd_len==0)state<=FINISH;else state<=VREADA;
 end
 SHREAD:state<=SHWRITE;
 SHWRITE:begin
 if(shadow_index+4==k*288)begin shadow_index<=0;index<=0;lane<=0;state<=LOAD;end
 else begin shadow_index<=shadow_index+4;state<=SHREAD;end
 end
 LOAD:begin
 if(op==0)begin if(index==287)state<=LDRAIN;else index<=index+1;end
 else begin
 if(index+4==288)begin index<=0;lane<=lane+1;if(lane+1==active)state<=LDRAIN;end else index<=index+4;
 end
 end
 LDRAIN:state<=SETUP;
 SETUP:begin
 stage<=0;bf_index<=0;root_index<=op==0?0:1;
 if(op==0)begin bs<=288;offset<=144;block_count<=1;block_index<=0;butterfly_op<=0;end
 else begin bs<=16;offset<=1;block_count<=18;block_index<=17;butterfly_op<=7;end
 state<=BSTART;
 end
 BSTART:state<=BWAIT;
 BWAIT:if(all_complete)begin
 if(bf_index+bf_count<offset)begin bf_index<=bf_index+bf_count;state<=BSTART;end
 else begin
 bf_index<=0;
 if(butterfly_op>=6)begin
 if(op==0 && block_index+1<block_count)begin block_index<=block_index+1;state<=BSTART;end
 else if(op==1 && block_index!=0)begin block_index<=block_index-1;state<=BSTART;end
 else if(op==0)begin worker<=0;index<=0;state<=FLUSH;end
 else begin stage<=4;bs<=48;offset<=16;block_count<=6;block_index<=5;butterfly_op<=4;root_index<=542;state<=BSTART;end
 end else if(op==0)begin
 if(block_index+1<block_count)begin block_index<=block_index+1;root_index<=root_index+(butterfly_op==1?3:2);state<=BSTART;end
 else if(stage==6)begin worker<=0;index<=0;state<=FLUSH;end
 else begin
 stage<=stage+1;block_index<=0;root_index<=root_index+(butterfly_op==1?3:2);state<=BSTART;
 case(stage)
 0:begin bs<=144;offset<=48;block_count<=2;butterfly_op<=1;end
 1:begin bs<=48;offset<=16;block_count<=6;end
 2:begin bs<=16;offset<=1;block_count<=18;butterfly_op<=6;end
 3:begin bs<=8;offset<=4;block_count<=36;end
 4:begin bs<=4;offset<=2;block_count<=72;end
 5:begin bs<=2;offset<=1;block_count<=144;end
 default:begin end
 endcase
 end
 end else begin
 if(block_index!=0)begin block_index<=block_index-1;root_index<=root_index+(butterfly_op==4?3:2);state<=BSTART;end
 else if(stage==6)begin worker<=0;index<=0;state<=FLUSH;end
 else begin
 stage<=stage+1;state<=BSTART;
 case(stage)
 0:begin bs<=4;offset<=2;block_count<=72;block_index<=71;root_index<=root_index+2;end
 1:begin bs<=8;offset<=4;block_count<=36;block_index<=35;root_index<=root_index+2;end
 2:begin bs<=16;offset<=8;block_count<=18;block_index<=17;root_index<=root_index+2;end
 3:begin bs<=48;offset<=16;block_count<=6;block_index<=5;butterfly_op<=4;root_index<=root_index+3;end
 4:begin bs<=144;offset<=48;block_count<=2;block_index<=1;root_index<=root_index+3;end
 5:begin bs<=288;offset<=144;block_count<=1;block_index<=0;butterfly_op<=5;root_index<=565;end
 default:begin end
 endcase
 end
 end
 end
 end
 FLUSH:begin
 if(op==0)begin if(index+4==288)begin index<=0;worker<=worker+1;if(worker+1==active)state<=FDRAIN;end else index<=index+4;end
 else begin if(worker+burst_count==active)begin worker<=0;if(index==287)state<=FDRAIN;else index<=index+1;end else worker<=worker+burst_count;end
 end
 FDRAIN:begin
 if(batch_base+active<k)begin
 batch_base<=batch_base+active;active<=k-(batch_base+active)<WORKERS?k-(batch_base+active):WORKERS;
 worker<=0;index<=0;lane<=0;state<=LOAD;
 end else state<=FINISH;
 end
 MLOAD:begin
 if(worker+burst_count==active)begin worker<=0;
 if(lane+1==k)begin lane<=0;if(!tag_select)tag_select<=1;else begin tag_select<=0;state<=MDRAIN;end end
 else lane<=lane+1;
 end else worker<=worker+burst_count;
 end
 MDRAIN:begin lane<=0;worker<=0;state<=MSTART;end
 MSTART:state<=MWAIT;
 MWAIT:if(all_complete)begin worker<=0;lane<=0;state<=MFLUSH;end
 MFLUSH:begin
 if(worker+burst_count==active)begin worker<=0;
 if(lane+1==k)begin lane<=0;
 if(mul_n+active==288)state<=FINISH;
 else begin mul_n<=mul_n+active;active<=288-(mul_n+active)<WORKERS?288-(mul_n+active):WORKERS;tag_select<=0;state<=MLOAD;end
 end else lane<=lane+1;
 end else worker<=worker+burst_count;
 end
 VREADA:state<=op==3 || op==4?VREADB:VWRITE;
 VWAITA:begin va<=canon(global_data);state<=op==3 || op==4?VREADB:VWRITE;end
 VREADB:begin for(i=0;i<4;i=i+1)if(i<burst_count)vqa[i]<=canon(gr[i]);state<=VWRITE;end
 VWAITB:begin vb<=canon(global_data);state<=VWRITE;end
 VWRITE:if(vec_index+burst_count==length)state<=FINISH;else begin vec_index<=vec_index+burst_count;state<=VREADA;end
 FINISH:begin done<=1;state<=IDLE;end
 default:state<=IDLE;
 endcase
 end
end
endmodule
