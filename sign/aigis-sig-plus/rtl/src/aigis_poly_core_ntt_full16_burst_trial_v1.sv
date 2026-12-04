// PRIVATE fixedPE16 draft: HDL/physical UNRUN. Same512 coefficients×128slots.
// Native run2 private ABI: op12 is retired (error, zero bank writes).
// NT full-stage16 burst: A3 and NT-only B3; other modes retain A2 / paired B1.
// B-bearing writes require occupancy; concurrent pop/push consumes pre-edge B.
module aigis_poly_core_ntt_full16_burst_trial_v1 #(parameter integer SLOTS=128)(
 input wire clk,rst_n,input wire host_valid,output wire host_ready,input wire host_we,
 input wire[6:0]host_slot,input wire[8:0]host_index,input wire signed[31:0]host_wdata,
 output reg host_rvalid,output wire signed[31:0]host_rdata,
 input wire bulk_valid,output wire bulk_ready,input wire bulk_we,
 input wire[6:0]bulk_slot,input wire[5:0]bulk_chunk,input wire[255:0]bulk_wdata,
 output reg bulk_rvalid,output wire[255:0]bulk_rdata,
 input wire cmd_valid,output wire cmd_ready,input wire[3:0]cmd_op,input wire[1:0]cmd_level,
 input wire[6:0]cmd_dst,cmd_src_a,cmd_src_b,cmd_aux,input wire[3:0]cmd_count,input wire[31:0]cmd_bound,
 input wire[7:0]matrix_valid,output reg[7:0]matrix_ready,input wire[55:0]matrix_slot,input wire[71:0]matrix_index,input wire[255:0]matrix_value,
 output reg done,error,norm_bad,output reg[15:0]hint_count);
 import aigis_matrix_poly_math_pe16_draft::*;
 localparam[2:0] IDLE=0,SETUP=1,RUN=2,MAC_FINAL=3,DRAIN=4,FINISH=5;
 localparam[2:0] MODE_NT=0,MODE_SC=1,MODE_M1=2,MODE_MN=3,MODE_OTHER=4,MODE_U=5;
 localparam integer ML=11,NL=8,QDEPTH=3;
 reg[2:0]state,mode;reg[3:0]op,count;reg[1:0]level;reg[6:0]dst,sa,sb,aux;
 reg[31:0]bound;reg[3:0]stage_shift;reg[4:0]base_block;reg nt_outer;reg[7:0]read_ctr,read_len;
 reg[4:0]expected_packets,committed;reg[6:0]mont_retired;reg[2:0]final_ctr;
 reg[6:0]block_hints;reg[4:0]host_read_bank;
 reg[31:0]bank_en,bank_we;reg[10:0]bank_addr[0:31];reg signed[31:0]bank_wdata[0:31];wire signed[31:0]bank_rdata[0:31];
 wire[1023:0]bank_words;genvar l,b;
 generate for(b=0;b<32;b=b+1)begin:gen_bank
 assign bank_words[32*b+:32]=bank_rdata[b];
 aigis_matrix_sram_1rw_pe16_draft #(.DEPTH(SLOTS*16),.WIDTH(32),.AW(11))u_sram(.clk(clk),.en(bank_en[b]),.we(bank_we[b]),.addr(bank_addr[b]),.wdata(bank_wdata[b]),.rdata(bank_rdata[b]));
 end endgenerate
 function automatic[4:0]bankof(input[6:0]slot,input[8:0]i);bankof=i[4:0]^{4'd0,(^i[8:5])}^slot[4:0];endfunction
 function automatic[10:0]rowof(input[6:0]slot,input[8:0]i);rowof={slot,i[8:5]};endfunction
 assign cmd_ready=state==IDLE;assign host_ready=(state==IDLE)&&!cmd_valid;
 assign host_rdata=host_rvalid?bank_rdata[host_read_bank]:32'sd0;
 // Private codec chunks contain original indices {chunk,3'b000}+lane.
 // The eight bank low-bit permutations are a bijection, so no 1rw collision.
 wire[1:0]bulk_group=bulk_chunk[1:0]^bulk_slot[4:3];
 wire[2:0]bulk_swizzle=bulk_slot[2:0]^{2'd0,(^bulk_chunk[5:2])};
 reg[1:0]bulk_read_group;reg[2:0]bulk_read_swizzle;
 assign bulk_ready=(state==IDLE)&&!cmd_valid&&!host_valid;
 generate for(b=0;b<8;b=b+1)begin:gen_bulk_read
  localparam[2:0]LANE=b;
  assign bulk_rdata[32*b+:32]=bulk_rvalid?
      bank_rdata[{bulk_read_group,(LANE^bulk_read_swizzle)}]:32'd0;
 end endgenerate
 // Read issuer. B roles issue arithmetic only after synchronous bank return.
 wire read_fire=(state==RUN)&&(read_ctr<read_len);
 wire read_nt=mode==MODE_NT;
 wire read_b=(mode==MODE_M1||mode==MODE_MN||mode==MODE_OTHER)&&read_ctr[0];
 wire[3:0]read_vec=(mode==MODE_MN)?read_ctr[6:3]:4'd0;
 wire[4:0]read_block=(mode==MODE_NT)?5'd0:(mode==MODE_SC||mode==MODE_U)?base_block+read_ctr[2:0]:
 (mode==MODE_M1)?base_block+read_ctr[3:1]:base_block+{2'd0,read_ctr[2:1]};
 wire[6:0]read_slot=read_b?(sb+read_vec):(sa+read_vec);
 // Same block, opposite physical bank halves: one real read from each of32 1RW ports.
 wire[6:0]mn_a_slot=sa+read_vec,mn_b_slot=sb+read_vec;
 wire read_dual=(mode==MODE_MN)&&!read_ctr[0]&&(mn_a_slot[4]!=mn_b_slot[4]);
 wire[31:0]mn_b_rd_en;wire[351:0]mn_b_rd_addr;wire[1023:0]mn_b_rd_unused;
 aigis_poly_write_route_pe16_draft mn_b_read_address(.value_a(512'd0),.value_b(512'd0),.slot(mn_b_slot),.is_nt(1'b0),
 .stage_shift(stage_shift),.batch({nt_outer,read_ctr[2:0]}),.block_index(read_block),.enables(mn_b_rd_en),.addresses(mn_b_rd_addr),.words(mn_b_rd_unused));
 wire[31:0]rd_en;wire[351:0]rd_addr;wire[1023:0]rd_unused;
 aigis_poly_write_route_pe16_draft read_address(.value_a(512'd0),.value_b(512'd0),.slot(read_slot),.is_nt(read_nt),
 .stage_shift(stage_shift),.batch((mode==MODE_NT)?read_ctr[3:0]:{nt_outer,read_ctr[2:0]}),.block_index(read_block),.enables(rd_en),.addresses(rd_addr),.words(rd_unused));
 reg pending_dual,data_dual;
 reg pending_valid,pending_b;reg[6:0]pending_slot;reg[4:0]pending_block;reg[3:0]pending_vec,pending_batch;
 wire[511:0]read_a,read_b_data;
 aigis_poly_read_route_pe16_draft read_return(.words(bank_words),.slot(pending_slot),.is_nt(read_nt),.stage_shift(stage_shift),
 .batch(pending_batch),.block_index(pending_block),.value_a(read_a),.value_b(read_b_data));
 // Separate B route consumes the SAME pre-edge bank_words as A. The descriptor
 // is the registered pending vector, never the newly issued read on this edge.
 wire[511:0]read_b_dual_data,read_b_dual_unused;
 aigis_poly_read_route_pe16_draft mn_b_read_return(.words(bank_words),.slot(sb+pending_vec),.is_nt(1'b0),.stage_shift(stage_shift),
 .batch(pending_batch),.block_index(pending_block),.value_a(read_b_dual_data),.value_b(read_b_dual_unused));
 // One additional routed-data owner after the synchronous SRAM return.
 // mode/op/stage remain stable through last_packet, including this new stage.
 reg[511:0]qa_return,qb_return;
 reg data_valid,data_b;reg[6:0]data_slot;
 reg[4:0]data_block;reg[3:0]data_vec,data_batch;
 reg signed[31:0]a_hold[0:15];
 wire mont_issue=data_valid&&((mode==MODE_NT)||(mode==MODE_SC)||((mode==MODE_M1||mode==MODE_MN)&&data_b));
 wire other_issue=data_valid&&((mode==MODE_OTHER&&data_b)||(mode==MODE_U));
 wire[15:0]mont_valid,other_valid,norm_flags,hint_flags;
 wire signed[31:0]mont_result[0:15],other_result[0:15],other_low[0:15],lane_zeta[0:15];
 reg[ML-1:0]mt_valid;reg[4:0]mt_block[0:ML-1];reg[3:0]mt_vec[0:ML-1],mt_batch[0:ML-1];
 reg[NL-1:0]nt_valid;reg[4:0]nt_block[0:NL-1];
 reg signed[31:0]sideband[0:ML-1][0:15];
 generate for(l=0;l<16;l=l+1)begin:gen_lane
 if(l==0)begin:tz_0 assign lane_zeta[l]=lane_zeta_0({(op==1),stage_shift,data_batch});end
 if(l==1)begin:tz_1 assign lane_zeta[l]=lane_zeta_1({(op==1),stage_shift,data_batch});end
 if(l==2)begin:tz_2 assign lane_zeta[l]=lane_zeta_2({(op==1),stage_shift,data_batch});end
 if(l==3)begin:tz_3 assign lane_zeta[l]=lane_zeta_3({(op==1),stage_shift,data_batch});end
 if(l==4)begin:tz_4 assign lane_zeta[l]=lane_zeta_4({(op==1),stage_shift,data_batch});end
 if(l==5)begin:tz_5 assign lane_zeta[l]=lane_zeta_5({(op==1),stage_shift,data_batch});end
 if(l==6)begin:tz_6 assign lane_zeta[l]=lane_zeta_6({(op==1),stage_shift,data_batch});end
 if(l==7)begin:tz_7 assign lane_zeta[l]=lane_zeta_7({(op==1),stage_shift,data_batch});end
 if(l==8)begin:tz_8 assign lane_zeta[l]=lane_zeta_8({(op==1),stage_shift,data_batch});end
 if(l==9)begin:tz_9 assign lane_zeta[l]=lane_zeta_9({(op==1),stage_shift,data_batch});end
 if(l==10)begin:tz_10 assign lane_zeta[l]=lane_zeta_10({(op==1),stage_shift,data_batch});end
 if(l==11)begin:tz_11 assign lane_zeta[l]=lane_zeta_11({(op==1),stage_shift,data_batch});end
 if(l==12)begin:tz_12 assign lane_zeta[l]=lane_zeta_12({(op==1),stage_shift,data_batch});end
 if(l==13)begin:tz_13 assign lane_zeta[l]=lane_zeta_13({(op==1),stage_shift,data_batch});end
 if(l==14)begin:tz_14 assign lane_zeta[l]=lane_zeta_14({(op==1),stage_shift,data_batch});end
 if(l==15)begin:tz_15 assign lane_zeta[l]=lane_zeta_15({(op==1),stage_shift,data_batch});end
 wire signed[31:0]qa=qa_return[32*l+:32],qb=qb_return[32*l+:32];
 wire signed[31:0]ma=(mode==MODE_NT)?((op==1)?qa-qb:qb):(mode==MODE_SC)?qa:data_dual?qa:a_hold[l];
 wire signed[31:0]mb=(mode==MODE_NT)?((op==1)?-lane_zeta[l]:lane_zeta[l]):(mode==MODE_SC)?32'sd39644:data_dual?qb:qa;
 aigis_poly_mont_lane_top_private_B26_trial_v1 mont_pipe(.clk(clk),.rst_n(rst_n),.in_valid(mont_issue),.a(ma),.b(mb),.out_valid(mont_valid[l]),.result(mont_result[l]));
 aigis_poly_other_lane_hint_byte_retime_trial_v1 other_pipe(.clk(clk),.rst_n(rst_n),.in_valid(other_issue),.op(op),.level(level),.bound(bound),.a((mode==MODE_U)?qa:a_hold[l]),.b(qa),
 .out_valid(other_valid[l]),.result(other_result[l]),.low_result(other_low[l]),.norm_flag(norm_flags[l]),.hint_flag(hint_flags[l]));
 end endgenerate
 // Four independent modulo2^32 carry-save recurrence contexts.
 reg[31:0]cs_sum[0:3][0:15],cs_carry[0:3][0:15];
 reg[3:0]cs_next_vec[0:3];
 reg signed[31:0]fifo_a[0:QDEPTH-1][0:15];
 reg signed[31:0]fifo_nt_b[0:QDEPTH-1][0:15];
 reg signed[31:0]b_head[0:15];reg b_occupied; // independent depth-one B queue, pointer is constant0
 reg[4:0]fifo_block[0:QDEPTH-1];reg[3:0]fifo_batch[0:QDEPTH-1];
 reg[1:0]qwr,qrd;reg[1:0]qcount;reg second_write;
 wire all_reads_issued=read_ctr==read_len;
 wire paired=(mode==MODE_OTHER)&&(op==8||op==9);
 wire b_bearing=(mode==MODE_NT)||paired;
 wire write_event=(state==RUN||state==MAC_FINAL||state==DRAIN)&&all_reads_issued&&(qcount!=0)&&(!b_bearing||mode==MODE_NT||b_occupied);
 wire pop=write_event&&(!paired||second_write);
 wire last_packet=pop&&(committed+1==expected_packets);
 wire push_mont=mont_valid[0]&&(mode!=MODE_MN);
 wire push_other=other_valid[0];
 wire push_final=(state==MAC_FINAL)&&(final_ctr<4);
 wire push=push_mont||push_other||push_final;
 wire b_push=push&&b_bearing;wire b_pop=pop&&b_bearing;
 reg signed[31:0]push_a[0:15],push_b[0:15];reg[4:0]push_block;reg[3:0]push_batch;
 integer x,y,z;
 always @*begin
 push_block=0;push_batch=0;
 for(x=0;x<16;x=x+1)begin
 push_a[x]=0;push_b[x]=0;
 if(push_mont)begin
 push_block=mt_block[ML-1];push_batch=mt_batch[ML-1];
 if(mode==MODE_NT)begin
 if(op==0)begin push_a[x]=sideband[ML-1][x]+mont_result[x];push_b[x]=sideband[ML-1][x]-mont_result[x];end
 else begin push_a[x]=sideband[ML-1][x];push_b[x]=mont_result[x];end
 end else push_a[x]=mont_result[x];
 end
 if(push_other)begin push_a[x]=other_result[x];push_b[x]=other_low[x];push_block=nt_block[NL-1];end
 if(push_final)begin push_a[x]=cs_sum[final_ctr[1:0]][x]+cs_carry[final_ctr[1:0]][x];push_block=base_block+final_ctr[1:0];end
 end
 end
 wire[511:0]write_a,write_b;
 generate for(l=0;l<16;l=l+1)begin:queue_head
 assign write_a[l*32+:32]=(second_write)?b_head[l]:fifo_a[qrd][l];
 assign write_b[l*32+:32]=(mode==MODE_NT)?fifo_nt_b[qrd][l]:b_head[l];
 end endgenerate
 wire[6:0]write_slot=(mode==MODE_NT||mode==MODE_SC)?sa:second_write?aux:dst;
 wire[31:0]wr_en;wire[351:0]wr_addr;wire[1023:0]wr_words;
 aigis_poly_write_route_pe16_draft write_address(.value_a(write_a),.value_b(write_b),.slot(write_slot),.is_nt(mode==MODE_NT),.stage_shift(stage_shift),
 .batch(fifo_batch[qrd]),.block_index(fifo_block[qrd]),.enables(wr_en),.addresses(wr_addr),.words(wr_words));
 // Bank-centric arbitration also bounds each matrix client to the real 1rw port.
 integer bank,thread;reg[4:0]mbank;reg taken;
 always @*begin
 bank_en=0;bank_we=0;matrix_ready=0;mbank=0;taken=0;
 for(bank=0;bank<32;bank=bank+1)begin bank_addr[bank]=0;bank_wdata[bank]=0;end
 if(state==IDLE)begin
  if(host_valid&&host_ready&&host_slot<SLOTS)begin
   for(bank=0;bank<32;bank=bank+1)if(bankof(host_slot,host_index)==bank)begin
    bank_en[bank]=1;bank_we[bank]=host_we;bank_addr[bank]=rowof(host_slot,host_index);bank_wdata[bank]=host_wdata;
   end
  end else if(bulk_valid&&bulk_ready&&bulk_slot<SLOTS)begin
   for(bank=0;bank<32;bank=bank+1)if(bank[4:3]==bulk_group)begin
    bank_en[bank]=1;bank_we[bank]=bulk_we;
    bank_addr[bank]={bulk_slot,bulk_chunk[5:2]};
    bank_wdata[bank]=bulk_wdata[32*(bank[2:0]^bulk_swizzle)+:32];
   end
  end else if(!cmd_valid&&!host_valid&&!bulk_valid)begin
   for(bank=0;bank<32;bank=bank+1)begin
    taken=0;
    for(thread=0;thread<8;thread=thread+1)begin
     mbank=bankof(matrix_slot[thread*7+:7],matrix_index[thread*9+:9]);
     if(!taken&&matrix_valid[thread]&&matrix_slot[thread*7+:7]<SLOTS&&mbank==bank)begin
      taken=1;matrix_ready[thread]=1;bank_en[bank]=1;bank_we[bank]=1;
      bank_addr[bank]=rowof(matrix_slot[thread*7+:7],matrix_index[thread*9+:9]);bank_wdata[bank]=matrix_value[thread*32+:32];
     end
    end
   end
  end
 end else if(read_fire)begin
  bank_en=rd_en|({32{read_dual}}&mn_b_rd_en);
  for(bank=0;bank<32;bank=bank+1)bank_addr[bank]=(read_dual&&mn_b_rd_en[bank])?mn_b_rd_addr[11*bank+:11]:rd_addr[11*bank+:11];
 end else if(write_event&&!((mode==MODE_OTHER||mode==MODE_U)&&op==11))begin
  bank_en=wr_en;bank_we=wr_en;
  for(bank=0;bank<32;bank=bank+1)begin bank_addr[bank]=wr_addr[11*bank+:11];bank_wdata[bank]=wr_words[32*bank+:32];end
 end
 end
 reg[5:0]hint_popcount;
 always @*begin hint_popcount=0;for(integer h=0;h<16;h=h+1)hint_popcount=hint_popcount+hint_flags[h];end
 // Validity-owned payload only: no asynchronous reset and no reset data gate.
 // Every consumer below remains guarded by the original resettable owner.
 // SETUP initializes all four carry-save contexts before the first recurrence.
 integer payload_i,payload_j;
 always @(posedge clk)begin
 if(pending_valid)begin qa_return<=read_a;qb_return<=pending_dual?read_b_dual_data:read_b_data;end
 if(data_valid&&!data_b&&mode!=MODE_NT&&mode!=MODE_SC)
 for(payload_j=0;payload_j<16;payload_j=payload_j+1)a_hold[payload_j]<=qa_return[payload_j*32+:32];
 if(mont_issue)
 for(payload_j=0;payload_j<16;payload_j=payload_j+1)sideband[0][payload_j]<=(op==1)?$signed(qa_return[32*payload_j+:32])+$signed(qb_return[32*payload_j+:32]):$signed(qa_return[32*payload_j+:32]);
 for(payload_i=1;payload_i<ML;payload_i=payload_i+1)if(mt_valid[payload_i-1])
 for(payload_j=0;payload_j<16;payload_j=payload_j+1)sideband[payload_i][payload_j]<=sideband[payload_i-1][payload_j];
 if(mont_valid[0]&&mode==MODE_MN)begin
 for(payload_j=0;payload_j<16;payload_j=payload_j+1)begin
 cs_sum[mt_block[ML-1][1:0]][payload_j]<=cs_sum[mt_block[ML-1][1:0]][payload_j]^cs_carry[mt_block[ML-1][1:0]][payload_j]^mont_result[payload_j];
 cs_carry[mt_block[ML-1][1:0]][payload_j]<=((cs_sum[mt_block[ML-1][1:0]][payload_j]&cs_carry[mt_block[ML-1][1:0]][payload_j])|(cs_sum[mt_block[ML-1][1:0]][payload_j]&mont_result[payload_j])|(cs_carry[mt_block[ML-1][1:0]][payload_j]&mont_result[payload_j]))<<1;
 end end
 if(push)for(payload_j=0;payload_j<16;payload_j=payload_j+1)fifo_a[qwr][payload_j]<=push_a[payload_j];
 if(b_push)for(payload_j=0;payload_j<16;payload_j=payload_j+1)begin
 if(mode==MODE_NT)fifo_nt_b[qwr][payload_j]<=push_b[payload_j];
 else b_head[payload_j]<=push_b[payload_j];
 end
 // Original sequential last-assignment priority is retained even for unowned data.
 if(state==SETUP)for(payload_i=0;payload_i<4;payload_i=payload_i+1)
 for(payload_j=0;payload_j<16;payload_j=payload_j+1)begin cs_sum[payload_i][payload_j]<=0;cs_carry[payload_i][payload_j]<=0;end
 end
 integer i,j,k;
 always @(posedge clk or negedge rst_n)begin
 if(!rst_n)begin
 state<=IDLE;mode<=0;op<=0;count<=0;level<=0;dst<=0;sa<=0;sb<=0;aux<=0;bound<=0;stage_shift<=0;base_block<=0;nt_outer<=0;
 read_ctr<=0;read_len<=0;expected_packets<=0;committed<=0;mont_retired<=0;final_ctr<=0;
 bulk_read_group<=0;bulk_read_swizzle<=0;bulk_rvalid<=0;
 block_hints<=0;host_read_bank<=0;host_rvalid<=0;done<=0;error<=0;norm_bad<=0;hint_count<=0;
 pending_dual<=0;data_dual<=0;
 pending_valid<=0;pending_b<=0;pending_slot<=0;pending_block<=0;pending_vec<=0;pending_batch<=0;
 data_valid<=0;data_b<=0;data_slot<=0;data_block<=0;data_vec<=0;data_batch<=0;
 mt_valid<=0;nt_valid<=0;qwr<=0;qrd<=0;qcount<=0;second_write<=0;b_occupied<=0;
 for(i=0;i<ML;i=i+1)begin mt_block[i]<=0;mt_vec[i]<=0;mt_batch[i]<=0;end
 for(i=0;i<NL;i=i+1)nt_block[i]<=0;
 for(i=0;i<4;i=i+1)begin cs_next_vec[i]<=0;end
 for(i=0;i<QDEPTH;i=i+1)begin fifo_block[i]<=0;fifo_batch[i]<=0;end
 end else begin
 done<=0;host_rvalid<=0;bulk_rvalid<=0;pending_valid<=read_fire;
 data_valid<=pending_valid;
 if(pending_valid)begin
 data_dual<=pending_dual;
  data_b<=pending_b;data_slot<=pending_slot;data_block<=pending_block;data_vec<=pending_vec;data_batch<=pending_batch;
 end
 if(read_fire)begin
 read_ctr<=read_ctr+(read_dual?8'd2:8'd1);pending_dual<=read_dual;pending_b<=read_b||read_dual;pending_slot<=read_slot;pending_block<=read_block;pending_vec<=read_vec;pending_batch<=(mode==MODE_NT)?read_ctr[3:0]:{nt_outer,read_ctr[2:0]};
 end
  mt_valid<={mt_valid[ML-2:0],mont_issue};nt_valid<={nt_valid[NL-2:0],other_issue};
 if(mont_issue)begin
 mt_block[0]<=data_block;mt_vec[0]<=data_vec;mt_batch[0]<=data_batch;
  end
 for(i=1;i<ML;i=i+1)if(mt_valid[i-1])begin mt_block[i]<=mt_block[i-1];mt_vec[i]<=mt_vec[i-1];mt_batch[i]<=mt_batch[i-1];end
 if(other_issue)nt_block[0]<=data_block;
 for(i=1;i<NL;i=i+1)if(nt_valid[i-1])nt_block[i]<=nt_block[i-1];
 if(mont_valid[0])begin
 mont_retired<=mont_retired+1'b1;
 if(mode==MODE_MN)begin
 cs_next_vec[mt_block[ML-1][1:0]]<=cs_next_vec[mt_block[ML-1][1:0]]+1'b1;
  if(mont_retired+1==({3'd0,count}<<2))begin final_ctr<=0;state<=MAC_FINAL;end
 end
 end
 if(push_other)begin
 if(op==11&&|norm_flags)norm_bad<=1;
 if(op==13)begin
 hint_count<=hint_count+hint_popcount;
 if(nt_block[NL-1][1:0]==2'b11)begin if(block_hints+hint_popcount>15)norm_bad<=1;block_hints<=0;end
 else block_hints<=block_hints+hint_popcount;
 end
 end
 if(push)begin
 fifo_block[qwr]<=push_block;fifo_batch[qwr]<=push_batch;
  qwr<=(qwr==((mode==MODE_NT)?QDEPTH-1:1))?0:qwr+1'b1;
 end
  case({b_push,b_pop})2'b10:b_occupied<=1;2'b01:b_occupied<=0;default:begin end endcase
 if(write_event)begin
 if(paired&&!second_write)second_write<=1;else begin second_write<=0;qrd<=(qrd==((mode==MODE_NT)?QDEPTH-1:1))?0:qrd+1'b1;committed<=committed+1'b1;end
 end
 case({push,pop})2'b10:qcount<=qcount+1'b1;2'b01:qcount<=qcount-1'b1;default:begin end endcase
 case(state)
 IDLE:begin
 if(bulk_valid&&bulk_ready&&!bulk_we&&bulk_slot<SLOTS)begin
  bulk_rvalid<=1;bulk_read_group<=bulk_group;bulk_read_swizzle<=bulk_swizzle;
 end
 if(host_valid&&host_ready&&!host_we&&host_slot<SLOTS)begin host_rvalid<=1;host_read_bank<=bankof(host_slot,host_index);end
 if(cmd_valid)begin
 op<=cmd_op;level<=cmd_level;dst<=cmd_dst;sa<=cmd_src_a;sb<=cmd_src_b;aux<=cmd_aux;count<=cmd_count;bound<=cmd_bound;
 error<=0;norm_bad<=0;hint_count<=0;block_hints<=0;base_block<=0;nt_outer<=0;
 if(cmd_src_a>=SLOTS||cmd_src_b>=SLOTS||cmd_dst>=SLOTS||cmd_aux>=SLOTS||cmd_level==0||cmd_op==12||
 (cmd_op==2&&(cmd_count==0||({1'b0,cmd_src_a}+cmd_count)>SLOTS||({1'b0,cmd_src_b}+cmd_count)>SLOTS)))begin error<=1;state<=FINISH;end
 else begin
 if(cmd_op==0||cmd_op==1)begin mode<=MODE_NT;stage_shift<=(cmd_op==0)?8:0;end
 else if(cmd_op==2)mode<=(cmd_count==1)?MODE_M1:MODE_MN;
 else if(cmd_op==3||cmd_op==6||cmd_op==7||cmd_op==11||cmd_op==14)mode<=MODE_U;
 else mode<=MODE_OTHER;
 state<=SETUP;
 end
 end
 end
 SETUP:begin
 read_ctr<=0;committed<=0;mont_retired<=0;final_ctr<=0;qwr<=0;qrd<=0;qcount<=0;second_write<=0;b_occupied<=0;
 if(mode==MODE_NT)begin read_len<=16;expected_packets<=16;end
 else if(mode==MODE_SC||mode==MODE_U)begin read_len<=8;expected_packets<=8;end
 else if(mode==MODE_M1)begin read_len<=16;expected_packets<=8;end
 else if(mode==MODE_MN)begin read_len<={1'b0,count,3'b0};expected_packets<=4;end
 else begin read_len<=8;expected_packets<=4;end
 for(i=0;i<4;i=i+1)begin cs_next_vec[i]<=0;end
 state<=RUN;
 end
 MAC_FINAL:if(final_ctr<4)final_ctr<=final_ctr+1'b1;else state<=DRAIN;
 FINISH:begin done<=1;state<=IDLE;end
 default:begin end
 endcase
 if(last_packet)begin
 if(mode==MODE_NT)begin
 // All sixteen packet A/B pairs commit before the next stage reads.
 nt_outer<=0;
 if((op==0&&stage_shift==0)||(op==1&&stage_shift==8))begin
 if(op==1)begin mode<=MODE_SC;base_block<=0;state<=SETUP;end else state<=FINISH;
 end else begin stage_shift<=(op==0)?stage_shift-1'b1:stage_shift+1'b1;state<=SETUP;end
 end else if(mode==MODE_SC||mode==MODE_M1||mode==MODE_U)begin
 if(base_block==24)state<=FINISH;else begin base_block<=base_block+8;state<=SETUP;end
 end else begin
 if(base_block==28)state<=FINISH;else begin base_block<=base_block+4;state<=SETUP;end
 end
 end
 end end
endmodule
