// Bounded streaming service. All memories are external synchronous 1r1w SRAM.
module bra_stream_frontend_lowrank #(parameter [11:0] META_FD=12'd224)(
 input clk,rst_n,input cmd_valid,output cmd_ready,input [2:0] cmd_kind,input [1:0] cmd_level,
 input [11:0] arg_f0,arg_f1,arg_fd,input [15:0] arg_b0,arg_b1,arg_len,input [1:0] arg_ctx,output reg done,
 output reg b_re,b_we,output reg [12:0] b_ra,b_wa,output reg [63:0] b_wd,output reg [7:0] b_wm,input [63:0] b_rd,
 output reg f_re,f_we,output reg [11:0] f_ra,f_wa,output reg [127:0] f_wd,input [127:0] f_rd,
 output rnd_req_valid,input rnd_req_ready,output [1:0] rnd_req_ctx,output [15:0] rnd_req_bytes,
 input rnd_valid,output rnd_ready,input [63:0] rnd_data,input rnd_done,
 output reg [2158:0] mul_a,mul_b,input [2158:0] mul_z,
 output meta_begin,output [1:0] meta_level,output [7:0] meta_n,output [3:0] meta_rank,
 output meta_basis_we,output [2:0] meta_basis_index,output [126:0] meta_basis_data,
 output meta_mask_we,output [7:0] meta_mask_index,output reg [7:0] meta_mask_data,
 output meta_commit);
`include "bra_stream_frob.svh"
localparam IDLE=0,START=1,REQ=2,VR=3,SP_LOAD=4,SP_ZERO=5,SP_POS=6,SP_NEXT=7,SP_COMB=8,
 COPY=9,ADD=10,EC_LOAD=11,EC_RUN=12,EN_LOW=13,EN_LFLUSH=14,EN_HIGH=15,EN_HFLUSH=16,
 DE_LOW=17,DE_HIGH=18,BC_RUN=19,BC_FLUSH=20,FINISH=21,WAIT_RND=22;
reg [5:0] state,req_return;
reg [2:0] kind;reg [1:0] level,ctx;
reg [11:0] f0,f1,fd;reg [15:0] b0,b1,len;
reg [7:0] n;reg [3:0] blo;reg [4:0] rawbytes;reg [2:0] bhi,k;
reg [127:0] mask;
reg [15:0] idx,outidx;reg fp;reg [15:0] ftag;
reg [127:0] aval;
reg add_phase;
reg [127:0] support[0:7];reg [127:0] message[0:4];reg [220:0] occupied;
reg [3:0] placed;reg [7:0] position;reg [15:0] req_len;
// SAMPLE rank is 1..8 at every public-top call; keep generic len for other services.
reg [3:0] sample_weight;
wire [7:0] sample_remaining=n-{4'b0,sample_weight};
wire [11:0] sample_product=sample_weight*sample_remaining;
reg [127:0] combvalue;integer j;
// Random request reservoir: at most 32 bytes; final padding never enters it.
reg [255:0] rbuf,rbuf_next;reg [8:0] rcnt,rcnt_next;reg [15:0] rleft;reg rcommitted;
reg [7:0] rpop;wire rfire=rnd_valid&&rnd_ready;wire [6:0] rbits=rleft>=8?7'd64:{rleft[3:0],3'b0};
assign rnd_req_valid=state==REQ;assign rnd_req_ctx=ctx;assign rnd_req_bytes=req_len;
assign rnd_ready=(state!=IDLE && state!=REQ && !rcommitted && rleft!=0 && rcnt<=192);
always @* begin
 rbuf_next=rbuf>>rpop;rcnt_next=rcnt-rpop;
 if(rfire) begin rbuf_next=rbuf_next|(({192'b0,rnd_data}&((256'b1<<rbits)-1))<<(rcnt-rpop));rcnt_next=rcnt_next+rbits;end
end
wire [7:0] posbyte=rbuf[7:0];wire [7:0] posmod=posbyte>=n?posbyte-n:posbyte;
wire posok=(posbyte < (level==0?9'd242:{1'b0,n})) && !occupied[posmod];
// Sequential byte read reservoir. One outstanding pipelined read each cycle.
reg br_active,br_pending,br_first;reg [12:0] br_addr;reg [13:0] br_words;reg [2:0] br_skip;
reg [255:0] br_buf,br_next;reg [8:0] br_cnt,br_count_next;reg [7:0] br_pop;
reg br_init;reg [15:0] br_start,br_length;
wire [6:0] br_receive_bits=br_first?(7'd64-{br_skip,3'b0}):7'd64;
always @* begin
 br_next=br_buf>>br_pop;br_count_next=br_cnt-br_pop;
 if(br_pending) begin br_next=br_next|({192'b0,(b_rd>>(br_first?{br_skip,3'b0}:6'b0))}<<(br_cnt-br_pop));br_count_next=br_count_next+br_receive_bits;end
end
// Sequential byte write reservoir. Leading/trailing bytes use real lane masks.
reg bw_active,bw_first;reg [12:0] bw_addr;reg [2:0] bw_skip;
reg [255:0] bw_buf,bw_next;reg [8:0] bw_cnt,bw_count_next;
reg bw_init,bw_finish;reg [15:0] bw_start;reg [127:0] bw_push;reg [7:0] bw_pushbits;
wire bw_flush=bw_active && (bw_cnt>=64 || (bw_finish&&bw_cnt!=0));
wire [8:0] bw_take=bw_cnt>=64?9'd64:bw_cnt;
wire bw_empty=bw_cnt==0;
always @* begin
 bw_next=bw_flush?bw_buf>>64:bw_buf;bw_count_next=bw_cnt-(bw_flush?bw_take:0);
 if(bw_pushbits!=0) begin bw_next=bw_next|({128'b0,bw_push}<<bw_count_next);bw_count_next=bw_count_next+bw_pushbits;end
end
reg [2:0] ev;reg [11:0] etag0,etag1,etag2;
reg [126:0] products;reg [127:0] highpart;reg [7:0] reversed;
assign cmd_ready=state==IDLE;
// Passive producer events. The consumer owns storage and validity lifecycle.
wire meta_target=(kind==3'd1 && fd==META_FD);
assign meta_begin=rst_n && cmd_valid && cmd_ready && cmd_kind==3'd1 && arg_fd==META_FD;
assign meta_level=meta_begin?cmd_level:level;
assign meta_n=meta_begin?(cmd_level==0?8'd121:cmd_level==1?8'd161:8'd221):n;
assign meta_rank=meta_begin?arg_len[3:0]:len[3:0];
assign meta_basis_we=rst_n && meta_target && state==SP_LOAD && fp;
assign meta_basis_index=ftag[2:0];
assign meta_basis_data=f_rd[126:0];
assign meta_mask_we=rst_n && meta_target && f_we && (state==SP_ZERO || state==SP_POS || state==SP_COMB);
assign meta_mask_index=f_wa-fd;
assign meta_commit=rst_n && meta_target && state==FINISH;
integer mj;
always @* begin
 meta_mask_data=0;
 if(state==SP_POS) meta_mask_data=8'b1<<placed;
 if(state==SP_COMB) for(mj=0;mj<8;mj=mj+1) if(mj<len)meta_mask_data[mj]=rbuf[mj];
end

always @* begin
 b_re=br_active&&br_words!=0&&br_count_next<=192;b_ra=br_addr;
 b_we=bw_flush;b_wa=bw_addr;b_wd=bw_buf[63:0];
 b_wm=(bw_cnt>=64?8'hff:((9'b1<<((bw_cnt+7)>>3))-1)) & (bw_first?(8'hff<<bw_skip):8'hff);
 f_re=0;f_ra=0;f_we=0;f_wa=0;f_wd=0;
 br_init=0;br_start=0;br_length=0;br_pop=0;
 bw_init=0;bw_start=0;bw_finish=0;bw_push=0;bw_pushbits=0;rpop=0;
 mul_a=0;mul_b=0;combvalue=0;products=0;highpart=0;reversed=0;
 for(j=0;j<8;j=j+1) if(j<len && rbuf[j])combvalue=combvalue^support[j];
 for(j=0;j<5;j=j+1) products=products^mul_z[j*127+:127];
 for(j=0;j<7;j=j+1)if(j<bhi)begin reversed[j]=f_rd[(level==0?66:level==1?82:126)-j];highpart[(level==0?66:level==1?82:126)-j]=aval[j];end
 case(state)
 START:begin
  if(kind==2)begin bw_init=1;bw_start=b1;end
  if(kind==3)begin br_init=1;br_start=b0;br_length=len*blo;end
  if(kind==7)begin br_init=1;br_start=b0;br_length=len;bw_init=1;bw_start=b1;end
 end
 VR:if(rcnt>=rawbytes*8 && idx<len) begin f_we=1;f_wa=fd+idx;f_wd=rbuf[127:0]&mask;rpop=rawbytes*8;end
 SP_LOAD:begin f_re=idx<len;f_ra=f0+idx;end
 SP_ZERO:begin f_we=1;f_wa=fd+idx;end
 SP_POS:if(rcnt>=8 && placed<len) begin rpop=8;if(posok)begin f_we=1;f_wa=fd+posmod;f_wd=support[placed];end end
 SP_COMB:if(idx<n && !occupied[idx] && rcnt>=len)begin f_we=1;f_wa=fd+idx;f_wd=combvalue;rpop=len;end
 COPY:begin f_re=idx<len;f_ra=f0+idx;if(fp)begin f_we=1;f_wa=fd+ftag;f_wd=f_rd;end end
 ADD:begin f_re=idx<len;f_ra=(add_phase?f1:f0)+idx;if(fp && !add_phase)begin f_we=1;f_wa=fd+ftag;f_wd=aval^f_rd;end end
 EC_LOAD:begin f_re=idx<k;f_ra=f1+idx;end
 EC_RUN:begin
  f_re=idx<n;f_ra=f0+idx;
  if(fp)begin
   mul_a[0+:127]=message[0][126:0];mul_b[0+:127]=f_rd[126:0];
   mul_a[127+:127]=message[1][126:0];mul_b[127+:127]=sf_frob1(f_rd[126:0],level);
   mul_a[254+:127]=message[2][126:0];mul_b[254+:127]=sf_frob2(f_rd[126:0],level);
   mul_a[381+:127]=message[3][126:0];mul_b[381+:127]=sf_frob3(f_rd[126:0],level);
   if(k==5)begin mul_a[508+:127]=message[4][126:0];mul_b[508+:127]=sf_frob4(f_rd[126:0],level);end
  end
  if(ev[2])begin f_we=1;f_wa=etag2;f_wd={1'b0,products};end
 end
 EN_LOW,EN_HIGH:begin
  f_re=idx<len && bw_count_next<=192;f_ra=f0+idx;
  if(fp)begin bw_push=state==EN_LOW?(f_rd&((128'b1<<(blo*8))-1)):{120'b0,reversed};bw_pushbits=state==EN_LOW?blo*8:bhi;end
 end
 EN_LFLUSH:begin bw_finish=1;if(bw_empty)begin bw_init=1;bw_start=b1+len*blo;end end
 EN_HFLUSH:bw_finish=1;
 DE_LOW:begin if(idx<len && br_cnt>=blo*8)begin br_pop=blo*8;f_we=1;f_wa=fd+idx;f_wd=br_buf[127:0]&((128'b1<<(blo*8))-1);end
  if(idx==len)begin br_init=1;br_start=b0+len*blo;br_length=(len*bhi+7)>>3;end
 end
 DE_HIGH:begin f_re=idx<len && br_cnt>=bhi;f_ra=fd+idx;if(f_re)br_pop=bhi;if(fp)begin f_we=1;f_wa=fd+ftag;f_wd=f_rd|highpart;end end
 BC_RUN:if(idx<len && br_cnt>=((len-idx>=8)?64:(len-idx)*8) && bw_cnt<=128)begin
  br_pop=(len-idx>=8)?64:(len-idx)*8;bw_push=br_buf[127:0]&((128'b1<<br_pop)-1);bw_pushbits=br_pop;
 end
 BC_FLUSH:bw_finish=1;
 default:begin end
 endcase
end
always @(posedge clk or negedge rst_n)begin
 if(!rst_n)begin
  state<=IDLE;done<=0;sample_weight<=0;kind<=0;level<=0;ctx<=0;f0<=0;f1<=0;fd<=0;b0<=0;b1<=0;len<=0;n<=0;blo<=0;rawbytes<=0;bhi<=0;k<=0;mask<=0;
  idx<=0;outidx<=0;fp<=0;ftag<=0;aval<=0;add_phase<=0;occupied<=0;placed<=0;position<=0;req_len<=0;req_return<=0;
  rbuf<=0;rcnt<=0;rleft<=0;rcommitted<=0;
  br_active<=0;br_pending<=0;br_first<=0;br_addr<=0;br_words<=0;br_skip<=0;br_buf<=0;br_cnt<=0;
  bw_active<=0;bw_first<=0;bw_addr<=0;bw_skip<=0;bw_buf<=0;bw_cnt<=0;ev<=0;etag0<=0;etag1<=0;etag2<=0;
  for(integer q=0;q<8;q=q+1)support[q]<=0;
  for(integer q=0;q<5;q=q+1)message[q]<=0;
 end else begin
  done<=0;fp<=f_re; if(f_re)ftag<=idx;
  rbuf<=rbuf_next;rcnt<=rcnt_next;if(rfire)rleft<=rleft-(rleft>=8?8:rleft);if(rnd_done)rcommitted<=1;
  br_buf<=br_next;br_cnt<=br_count_next;br_pending<=b_re;
  if(b_re)begin br_addr<=br_addr+1;br_words<=br_words-1;end
  if(br_pending)br_first<=0;
  if(br_init)begin br_active<=1;br_pending<=0;br_first<=1;br_addr<=br_start>>3;br_words<=(br_length+br_start[2:0]+7)>>3;br_skip<=br_start[2:0];br_buf<=0;br_cnt<=0;end
  bw_buf<=bw_next;bw_cnt<=bw_count_next;
  if(bw_flush)begin bw_addr<=bw_addr+1;bw_first<=0;end
  if(bw_init)begin bw_active<=1;bw_first<=1;bw_addr<=bw_start>>3;bw_skip<=bw_start[2:0];bw_buf<=0;bw_cnt<=bw_start[2:0]*8;end
  ev<={ev[1:0],state==EC_RUN&&fp};etag0<=fd+ftag;etag1<=etag0;etag2<=etag1;
  case(state)
  IDLE:if(cmd_valid)begin
   if(cmd_kind==3'd1)sample_weight<=arg_len[3:0];
   kind<=cmd_kind;level<=cmd_level;ctx<=arg_ctx;f0<=arg_f0;f1<=arg_f1;fd<=arg_fd;b0<=arg_b0;b1<=arg_b1;len<=arg_len;
   n<=cmd_level==0?121:cmd_level==1?161:221;blo<=cmd_level==0?8:cmd_level==1?10:15;rawbytes<=cmd_level==0?9:cmd_level==1?11:16;bhi<=cmd_level==2?7:3;k<=cmd_level==2?5:4;
   mask<=cmd_level==0?((128'b1<<67)-1):cmd_level==1?((128'b1<<83)-1):((128'b1<<127)-1);
   idx<=0;outidx<=0;fp<=0;ev<=0;add_phase<=0;occupied<=0;placed<=0;br_active<=0;bw_active<=0;state<=START;
  end
  START:case(kind)
   0:begin req_len<=len*rawbytes;req_return<=VR;state<=REQ;end
   1:state<=SP_LOAD;
   2:state<=EN_LOW;
   3:state<=DE_LOW;
   4:state<=EC_LOAD;
   5:state<=ADD;
   6:state<=COPY;
   7:state<=BC_RUN;
  endcase
  REQ:if(rnd_req_ready)begin rbuf<=0;rcnt<=0;rleft<=req_len;rcommitted<=0;state<=req_return;end
  VR:begin if(f_we)idx<=idx+1;if(idx==len && rcommitted)state<=FINISH;end
  SP_LOAD:begin if(f_re)idx<=idx+1;if(fp)support[ftag]<=f_rd;if(idx==len && !fp)begin idx<=0;state<=SP_ZERO;end end
  SP_ZERO:begin idx<=idx+1;if(idx+1==n)begin idx<=0;req_len<=len*2;req_return<=SP_POS;state<=REQ;end end
  SP_POS:begin
   if(rpop!=0)begin if(posok)begin occupied[posmod]<=1;placed<=placed+1;end
    if(posok && placed+1==len)state<=SP_NEXT;
   end
   if(rcnt==0 && rleft==0 && rcommitted)begin req_len<=len*2;req_return<=SP_POS;state<=REQ;end
  end
  SP_NEXT:if(rcommitted)begin req_len<={7'b0,sample_product[11:3]}+16'd1;req_return<=SP_COMB;idx<=0;state<=REQ;end
  SP_COMB:begin if(idx<n && (occupied[idx]||f_we))idx<=idx+1;if(idx==n && rcommitted)state<=FINISH;end
  COPY:begin if(f_re)idx<=idx+1;if(fp && ftag+1==len)state<=FINISH;end
  ADD:begin
   if(f_re)begin add_phase<=!add_phase;if(add_phase)idx<=idx+1;end
   if(fp && add_phase)aval<=f_rd;
   if(f_we && ftag+1==len)state<=FINISH;
  end
  EC_LOAD:begin if(f_re)idx<=idx+1;if(fp)message[ftag]<=f_rd;if(idx==k && !fp)begin idx<=0;state<=EC_RUN;end end
  EC_RUN:begin if(f_re)idx<=idx+1;if(f_we && etag2==fd+n-1)state<=FINISH;end
  EN_LOW,EN_HIGH:begin if(f_re)idx<=idx+1;if(idx==len && !fp)state<=state==EN_LOW?EN_LFLUSH:EN_HFLUSH;end
  EN_LFLUSH:if(bw_empty)begin idx<=0;state<=EN_HIGH;end
  EN_HFLUSH:if(bw_empty)state<=FINISH;
  DE_LOW:begin if(f_we)idx<=idx+1;if(idx==len)begin idx<=0;state<=DE_HIGH;end end
  DE_HIGH:begin if(f_re)begin idx<=idx+1;aval<=br_buf[127:0];end if(f_we && ftag+1==len)state<=FINISH;end
  BC_RUN:begin if(br_pop!=0)idx<=idx+(br_pop>>3);if(idx==len)state<=BC_FLUSH;end
  BC_FLUSH:if(bw_empty)state<=FINISH;
  FINISH:begin done<=1;state<=IDLE;br_active<=0;bw_active<=0;br_pending<=0;end
  default:state<=IDLE;
  endcase
 end
end
endmodule
