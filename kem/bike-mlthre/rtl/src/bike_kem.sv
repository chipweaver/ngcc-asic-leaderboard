// Runtime-selectable BIKE-MLThre controller. All algorithm work starts at command acceptance.
module bike_kem(
 input wire clk,rst_n,
 input wire cmd_valid,
 output wire cmd_ready,
 input wire [1:0] cmd_op,cmd_level,
 input wire host_valid,
 output wire host_ready,
 input wire host_write,
 input wire [18:0] host_addr,
 input wire [63:0] host_wdata,
 input wire [7:0] host_wstrb,
 output reg host_rvalid,
 output reg [63:0] host_rdata,
 input wire rng_valid,
 output wire rng_ready,
 input wire [63:0] rng_data,
 output reg busy,done,
 output reg [2:0] status,
 output reg result_valid,
 output reg [63:0] core_cycles
);
 localparam [7:0] IDLE=0, FINISH=1, RNG=2,
 KG0=3,KG1=4,KG2=5,KG3=6,KG4=7,KG_CHAIN=8,KG_PMUL=9,KG_PCOPY=10,KG_NEXT=11,
 KG_FINAL=12,KG_VERIFY=13,KG_VSCAN=14,KG_VWAIT=15,KG_VDONE=16,KG_PUB=17,KG_PACK=18,KG_SIGMA=19,
 EN0=20,EN1=21,EN_SAMPLE=22,EN_MUL=23,EN_XOR=24,EN_L=25,EN_LDONE=26,EN_PACK=27,EN_K=28,K_DONE=29,
 DE0=30,DE1=31,DE_COPY0=32,DE_COPY1=33,DE_SIGMA=34,DE_C1=35,DE_WEIGHT=36,
 WT_READ=37,WT_WAIT=38,WT_BITS=39,DE_SYN=40,DE_RAW=41,DE_DEC=42,DE_L=43,DE_LDONE=44,
 DE_H0=45,DE_H1=46,DE_HSAMPLE=47,DE_COMPARE0=48,DE_COMPARE1=49,DE_SELECT=50,DE_K=51,
 POLY_WAIT=52,DEC_WAIT=53,HASH_WAIT=54,
 WORD_AR=55,WORD_AW=56,WORD_BR=57,WORD_BW=58,WORD_WRITE=59,
 BYTE_SR=60,BYTE_SW=61,BYTE_DR=62,BYTE_DW=63,BYTE_WRITE=64,BYTE_NEXT=65,
 REG_READ=66,REG_WAIT=67,
 SAMPLE_NEED=68,SAMPLE_HAVE=69,SAMPLE_READ=70,SAMPLE_WAIT=71,SAMPLE_FREAD=72,SAMPLE_FWAIT=73,SAMPLE_WRITE=74,KG_SAVE=75;
 localparam [1:0] H_IDLE=0,H_WAIT=1,H_WRITE=2;
 localparam [1:0] HASH_XOF=0,HASH_L=1,HASH_K=2;
 localparam [1:0] WORD_COPY=0,WORD_ZERO=1,WORD_XOR=2,WORD_COMPARE=3;
 reg [7:0] state,return_state;
 reg [1:0] operation_q,level_q;
 reg [17:0] r_q;
 reg [14:0] rsize_q;
 reg [6:0] ell_q;
 reg [8:0] dv_q,nwords_q;
 reg [9:0] t1_q;
 reg [63:0] running_cycles;
 reg [511:0] seed_q,sigma_q,message_q,c1_q,ss_q,k_seed_q;
 reg [7:0] random_offset;
 reg [2:0] finish_status;

 // Host RMW transaction. A request launches its one real read on acceptance.
 reg [1:0] host_state;
 reg host_bad_q,host_write_q,host_ss_q;
 reg [18:0] host_addr_q;
 reg [63:0] host_data_q;
 reg [7:0] host_strobe_q;
 reg [1023:0] host_word_q,host_write_word;
 wire host_ss=(host_addr>=19'h60000)&&(host_addr<19'h60040);
 wire host_bad=(host_addr[2:0]!=0)||((host_addr>=19'h60000)&&!host_ss)||(host_ss&&host_write);
 wire host_accept=host_valid&&host_ready;
 wire command_accept=cmd_valid&&cmd_ready;
 assign host_ready=rst_n&&!busy&&(host_state==H_IDLE)&&(state==IDLE);
 assign cmd_ready=rst_n&&!busy&&(host_state==H_IDLE)&&(state==IDLE)&&!host_valid;
 assign rng_ready=rst_n&&busy&&(state==RNG);

 // Shared vector memory and physical index SRAM.
 reg c_req,c_we;
 reg [3:0] c_bank;
 reg [7:0] c_addr;
 reg [1023:0] c_wdata;
 wire memory_rvalid;
 wire [1023:0] memory_rdata;
 wire p_req,p_we,p_busy,p_done,d_req,d_we,d_busy,d_done,d_failed;
 wire [3:0] p_bank,d_bank;
 wire [7:0] p_addr,d_addr;
 wire [1023:0] p_wdata,d_wdata;
 wire fabric_req=p_busy?p_req:(d_busy?d_req:c_req);
 wire fabric_we=p_busy?p_we:(d_busy?d_we:c_we);
 wire [3:0] fabric_bank=p_busy?p_bank:(d_busy?d_bank:c_bank);
 wire [7:0] fabric_addr=p_busy?p_addr:(d_busy?d_addr:c_addr);
 wire [1023:0] fabric_wdata=p_busy?p_wdata:(d_busy?d_wdata:c_wdata);
 bike_sram_vectors u_vectors(.clk(clk),.rst_n(rst_n),.req(fabric_req),.we(fabric_we),
   .bank(fabric_bank),.addr(fabric_addr),.wdata(fabric_wdata),.rvalid(memory_rvalid),.rdata(memory_rdata));
 reg index_req,index_we;
 reg [9:0] index_addr;
 reg [31:0] index_wdata;
 wire [31:0] index_rdata;
 reg index_rvalid;
 wire decoder_index_req;
 wire [9:0] decoder_index_addr;
 wire physical_index_req=rst_n&&(d_busy?decoder_index_req:index_req);
 wire physical_index_we=d_busy?1'b0:index_we;
 wire [9:0] physical_index_addr=d_busy?decoder_index_addr:index_addr;
 bike_sram_1024x32_1rw u_indices(.clk(clk),.cs(physical_index_req),.we(physical_index_we),
   .addr(physical_index_addr),.d(index_wdata),.q(index_rdata));
 always @(posedge clk or negedge rst_n) begin
   if(!rst_n) index_rvalid<=0;
   else index_rvalid<=physical_index_req&&!physical_index_we;
 end

 // Arithmetic clients capture descriptors on their registered start pulse.
 reg poly_start,poly_op,poly_raw_tail;
 reg [3:0] poly_a,poly_b,poly_d;
 reg [17:0] poly_abits,poly_bbits,poly_factor;
 bike_poly_engine u_poly(.clk(clk),.rst_n(rst_n),.start(poly_start),.op(poly_op),.raw_tail_reduction(poly_raw_tail),.r_bits(r_q),
   .a_bits(poly_abits),.b_bits(poly_bbits),.a_bank(poly_a),.b_bank(poly_b),.d_bank(poly_d),
   .perm_inv_factor(poly_factor),.busy(p_busy),.done(p_done),.mem_req(p_req),.mem_we(p_we),
   .mem_bank(p_bank),.mem_addr(p_addr),.mem_wdata(p_wdata),.mem_rvalid(memory_rvalid),.mem_rdata(memory_rdata));
 reg decoder_start;
 bike_decoder u_decoder(.clk(clk),.rst_n(rst_n),.start(decoder_start),.level(level_q),.r_bits(r_q),.dv(dv_q),
   .busy(d_busy),.done(d_done),.failed(d_failed),.mem_req(d_req),.mem_we(d_we),.mem_bank(d_bank),
   .mem_addr(d_addr),.mem_wdata(d_wdata),.mem_rvalid(memory_rvalid),.mem_rdata(memory_rdata),
   .idx_req(decoder_index_req),.idx_addr(decoder_index_addr),.idx_rvalid(index_rvalid),.idx_rdata(index_rdata[17:0]));

 // Hash feeder: synthetic fields are registers, vectors use one cached SRAM word.
 reg hash_start,hash_mode;
 reg [18:0] hash_len;
 wire hash_busy,hash_done,hash_byte_req;
 wire [18:0] hash_byte_addr;
 wire [511:0] hash_digest;
 reg hash_byte_valid;
 reg [7:0] hash_byte_data;
 reg [1:0] hash_kind;
 reg [7:0] hash_return;
 reg [3:0] hash_e0,hash_e1,hash_c0;
 reg hash_cache_valid,hash_read_pending;
 reg [3:0] hash_cache_bank,hash_pending_bank;
 reg [7:0] hash_cache_addr,hash_pending_addr;
 reg [1023:0] hash_cache_word;
 reg hash_from_memory;
 reg [18:0] hash_memory_byte;
 reg [3:0] hash_memory_bank;
 reg [31:0] xof_counter;
 reg [255:0] xof_buffer;
 reg [3:0] xof_position;
 bike_hash u_hash(.clk(clk),.rst_n(rst_n),.start(hash_start),.mode_512(hash_mode),.msg_len(hash_len),
   .busy(hash_busy),.done(hash_done),.digest(hash_digest),.byte_req(hash_byte_req),.byte_addr(hash_byte_addr),
   .byte_valid(hash_byte_valid),.byte_data(hash_byte_data));
 always @* begin
   hash_byte_valid=0;hash_byte_data=0;hash_from_memory=0;hash_memory_byte=0;hash_memory_bank=0;
   if(rst_n&&(state==HASH_WAIT)&&hash_byte_req) begin
     case(hash_kind)
       HASH_XOF: begin
         hash_byte_valid=1;
         if(hash_byte_addr<ell_q) hash_byte_data=seed_q[hash_byte_addr*8+:8];
         else case(hash_byte_addr-ell_q)
           0:hash_byte_data=xof_counter[31:24];1:hash_byte_data=xof_counter[23:16];
           2:hash_byte_data=xof_counter[15:8];default:hash_byte_data=xof_counter[7:0];
         endcase
       end
       HASH_L: begin
         hash_from_memory=1;
         if(hash_byte_addr<rsize_q) begin hash_memory_bank=hash_e0;hash_memory_byte=hash_byte_addr;end
         else begin hash_memory_bank=hash_e1;hash_memory_byte=hash_byte_addr-rsize_q;end
       end
       HASH_K: begin
         if(hash_byte_addr<ell_q) begin hash_byte_valid=1;hash_byte_data=k_seed_q[hash_byte_addr*8+:8];end
         else if(hash_byte_addr<({12'd0,ell_q}+{4'd0,rsize_q})) begin
           hash_from_memory=1;hash_memory_bank=hash_c0;hash_memory_byte=hash_byte_addr-ell_q;
         end else begin
           hash_byte_valid=1;hash_byte_data=c1_q[(hash_byte_addr-ell_q-rsize_q)*8+:8];
         end
       end
       default:begin end
     endcase
     if(hash_from_memory&&hash_cache_valid&&hash_cache_bank==hash_memory_bank&&hash_cache_addr==hash_memory_byte[14:7]) begin
       hash_byte_valid=1;hash_byte_data=hash_cache_word[hash_memory_byte[6:0]*8+:8];
     end
   end
 end

 // Finite reusable controller datapaths; each action exposes its memory cycles.
 reg [1:0] word_mode;
 reg [3:0] word_a,word_b,word_d;
 reg [8:0] word_count,word_index;
 reg [1023:0] word_a_data,word_result;
 reg [7:0] word_return;
 reg compare_equal;
 reg [18:0] byte_source,byte_destination,byte_count,byte_index;
 reg byte_is_register,byte_mask_last;
 reg [511:0] byte_register;
 reg [7:0] byte_value,byte_return;
 reg [1023:0] byte_destination_word;
 wire [18:0] byte_source_address=byte_source+byte_index;
 wire [18:0] byte_destination_address=byte_destination+byte_index;
 reg [18:0] reg_source;
 reg [6:0] reg_count,reg_index;
 reg reg_target_c1;
 reg [7:0] reg_return;
 wire [18:0] reg_source_address=reg_source+reg_index;
 reg [5:0] inverse_step;
 wire [18:0] inverse_desc=inverse_descriptor(level_q,inverse_step);
 reg inverse_valid;
 reg [8:0] inverse_word;
 reg [3:0] weight_bank;
 reg weight_half;
 reg [8:0] weight_word;
 reg [9:0] weight_bit;
 reg [18:0] weight_count;
 reg [1023:0] weight_data;
 wire [18:0] weight_position=({10'd0,weight_word}<<10)+{9'd0,weight_bit};
 wire [18:0] weight_after=weight_count+weight_data[weight_bit];
 reg [18:0] sample_length,sample_candidate,sample_accepted;
 reg [9:0] sample_i;
 reg [3:0] sample_a,sample_b;
 reg sample_split;
 reg [7:0] sample_return;
 reg [1023:0] sample_word;
 wire [18:0] sample_range=sample_length-{9'd0,sample_i};
 wire [50:0] sample_product=xof_buffer[xof_position*32+:32]*sample_range;
 wire [19:0] sample_position={1'b0,sample_product[50:32]}+{10'd0,sample_i};
 wire candidate_upper=sample_split&&(sample_candidate>={1'b0,r_q});
 wire [18:0] candidate_local=candidate_upper?sample_candidate-{1'b0,r_q}:sample_candidate;
 wire [3:0] candidate_bank=candidate_upper?sample_b:sample_a;
 wire accepted_upper=sample_split&&(sample_accepted>={1'b0,r_q});
 wire [18:0] accepted_local=accepted_upper?sample_accepted-{1'b0,r_q}:sample_accepted;
 wire [3:0] accepted_bank=accepted_upper?sample_b:sample_a;
 integer host_lane;
 reg [1023:0] assembled_byte_word;

`include "bike_inverse_schedule.svh"

 function automatic [1023:0] canonical_word(input [1023:0] value,input [8:0] wi);
   reg [18:0] rem_bits;
   begin
     rem_bits={1'b0,r_q}-({10'd0,wi}<<10);
     if(rem_bits>=1024) canonical_word=value;
     else canonical_word=value&({1024{1'b1}}>>(19'd1024-rem_bits));
   end
 endfunction
 task automatic call_poly(input po,input [3:0] aa,bb,dd,input [17:0] al,bl,fac,input [7:0] ret);
   begin poly_raw_tail<=0;poly_op<=po;poly_a<=aa;poly_b<=bb;poly_d<=dd;poly_abits<=al;poly_bbits<=bl;
     poly_factor<=fac;poly_start<=1;return_state<=ret;state<=POLY_WAIT;end
 endtask
 task automatic call_hash(input [1:0] kind,input [18:0] len,input mode512,input [7:0] ret);
   begin hash_kind<=kind;hash_len<=len;hash_mode<=mode512;hash_return<=ret;hash_start<=1;
     hash_cache_valid<=0;hash_read_pending<=0;state<=HASH_WAIT;end
 endtask
 task automatic call_words(input [1:0] mode,input [3:0] aa,bb,dd,input [7:0] ret);
   begin word_mode<=mode;word_a<=aa;word_b<=bb;word_d<=dd;word_count<=nwords_q;word_index<=0;word_return<=ret;
     if(mode==WORD_ZERO) begin word_result<=0;state<=WORD_WRITE;end else state<=WORD_AR;end
 endtask
 task automatic call_bytes(input [18:0] src,dst,count,input mask_last,input [7:0] ret);
   begin byte_source<=src;byte_destination<=dst;byte_count<=count;byte_index<=0;byte_is_register<=0;
     byte_mask_last<=mask_last;byte_return<=ret;state<=BYTE_SR;end
 endtask
 task automatic write_register(input [18:0] dst,input [511:0] value,input [7:0] ret);
   begin byte_destination<=dst;byte_count<={12'd0,ell_q};byte_index<=0;byte_is_register<=1;
     byte_mask_last<=0;byte_register<=value;byte_value<=value[7:0];byte_return<=ret;state<=BYTE_DR;end
 endtask
 task automatic read_register(input [18:0] src,input target_c1,input [7:0] ret);
   begin reg_source<=src;reg_index<=0;reg_count<=ell_q;reg_target_c1<=target_c1;reg_return<=ret;
     if(target_c1)c1_q<=0;else sigma_q<=0;state<=REG_READ;end
 endtask
 task automatic begin_sample(input [3:0] aa,bb,input split,input [18:0] length,input [9:0] weight,input fresh,input [7:0] ret);
   begin sample_a<=aa;sample_b<=bb;sample_split<=split;sample_length<=length;sample_i<=weight-10'd1;sample_return<=ret;
     if(fresh)begin xof_counter<=1;xof_position<=8;end
     state<=SAMPLE_NEED;end
 endtask

 always @* begin
   host_write_word=host_word_q;
   for(host_lane=0;host_lane<8;host_lane=host_lane+1)
     if(host_strobe_q[host_lane])host_write_word[(host_addr_q[6:0]+host_lane)*8+:8]=host_data_q[host_lane*8+:8];
   assembled_byte_word=byte_destination_word;
   assembled_byte_word[byte_destination_address[6:0]*8+:8]=byte_value;
   c_req=0;c_we=0;c_bank=0;c_addr=0;c_wdata=0;
   index_req=0;index_we=0;index_addr=0;index_wdata=0;
   if(rst_n)begin
     if(host_state==H_WRITE)begin
       c_req=1;c_we=1;c_bank=host_addr_q[18:15];c_addr=host_addr_q[14:7];c_wdata=host_write_word;
     end else if(host_accept&&!host_bad&&!host_ss)begin
       c_req=1;c_bank=host_addr[18:15];c_addr=host_addr[14:7];
     end else case(state)
       KG_VSCAN:begin c_req=1;c_bank=6;c_addr=inverse_word[7:0];end
       WT_READ:begin c_req=1;c_bank=weight_bank;c_addr=weight_word[7:0];end
       WT_BITS:begin
         if(weight_data[weight_bit]&&(weight_count<{10'd0,dv_q}))begin
           index_req=1;index_we=1;index_addr=(weight_half?10'd512:10'd0)+weight_count[9:0];index_wdata={13'd0,weight_position};
         end
       end
       HASH_WAIT:if(hash_byte_req&&hash_from_memory&&!hash_byte_valid&&!hash_read_pending)begin
         c_req=1;c_bank=hash_memory_bank;c_addr=hash_memory_byte[14:7];
       end
       WORD_AR:begin c_req=1;c_bank=word_a;c_addr=word_index[7:0];end
       WORD_BR:begin c_req=1;c_bank=word_b;c_addr=word_index[7:0];end
       WORD_WRITE:begin c_req=1;c_we=1;c_bank=word_d;c_addr=word_index[7:0];c_wdata=word_result;end
       BYTE_SR:begin c_req=1;c_bank=byte_source_address[18:15];c_addr=byte_source_address[14:7];end
       BYTE_DR:begin c_req=1;c_bank=byte_destination_address[18:15];c_addr=byte_destination_address[14:7];end
       BYTE_WRITE:begin c_req=1;c_we=1;c_bank=byte_destination_address[18:15];c_addr=byte_destination_address[14:7];c_wdata=assembled_byte_word;end
       REG_READ:begin c_req=1;c_bank=reg_source_address[18:15];c_addr=reg_source_address[14:7];end
       SAMPLE_READ:begin c_req=1;c_bank=candidate_bank;c_addr=candidate_local[17:10];end
       SAMPLE_FREAD:begin c_req=1;c_bank=sample_a;c_addr=sample_i[9:0]>>10;end
       SAMPLE_WRITE:begin c_req=1;c_we=1;c_bank=accepted_bank;c_addr=accepted_local[17:10];c_wdata=sample_word;end
       default:begin end
     endcase
   end
 end

 always @(posedge clk or negedge rst_n)begin
   if(!rst_n)begin
     state<=IDLE;return_state<=IDLE;operation_q<=0;level_q<=0;r_q<=12323;rsize_q<=1541;ell_q<=32;dv_q<=71;t1_q<=134;nwords_q<=13;
     busy<=0;done<=0;status<=0;result_valid<=0;core_cycles<=0;running_cycles<=0;finish_status<=0;
     seed_q<=0;sigma_q<=0;message_q<=0;c1_q<=0;ss_q<=0;k_seed_q<=0;random_offset<=0;
     host_state<=H_IDLE;host_bad_q<=0;host_write_q<=0;host_ss_q<=0;host_addr_q<=0;host_data_q<=0;host_strobe_q<=0;host_word_q<=0;
     host_rvalid<=0;host_rdata<=0;
     poly_start<=0;poly_op<=0;poly_raw_tail<=0;poly_a<=0;poly_b<=0;poly_d<=0;poly_abits<=0;poly_bbits<=0;poly_factor<=0;decoder_start<=0;
     hash_start<=0;hash_mode<=0;hash_len<=0;hash_kind<=0;hash_return<=0;hash_e0<=0;hash_e1<=0;hash_c0<=0;
     hash_cache_valid<=0;hash_read_pending<=0;hash_cache_bank<=0;hash_pending_bank<=0;hash_cache_addr<=0;hash_pending_addr<=0;hash_cache_word<=0;
     xof_counter<=1;xof_buffer<=0;xof_position<=8;
     word_mode<=0;word_a<=0;word_b<=0;word_d<=0;word_count<=0;word_index<=0;word_a_data<=0;word_result<=0;word_return<=0;compare_equal<=0;
     byte_source<=0;byte_destination<=0;byte_count<=0;byte_index<=0;byte_is_register<=0;byte_mask_last<=0;byte_register<=0;byte_value<=0;byte_return<=0;byte_destination_word<=0;
     reg_source<=0;reg_count<=0;reg_index<=0;reg_target_c1<=0;reg_return<=0;
     inverse_step<=0;inverse_valid<=0;inverse_word<=0;weight_bank<=0;weight_half<=0;weight_word<=0;weight_bit<=0;weight_count<=0;weight_data<=0;
     sample_length<=0;sample_candidate<=0;sample_accepted<=0;sample_i<=0;sample_a<=0;sample_b<=0;sample_split<=0;sample_return<=0;sample_word<=0;
   end else begin
     host_rvalid<=0;poly_start<=0;decoder_start<=0;hash_start<=0;
     if(busy)running_cycles<=running_cycles+64'd1;
     // Host retirement is independent of command FSM; arbitration excludes overlap.
     if(host_accept)begin
       host_bad_q<=host_bad;host_ss_q<=host_ss;host_write_q<=host_write;host_addr_q<=host_addr;host_data_q<=host_wdata;host_strobe_q<=host_wstrb;host_state<=H_WAIT;
       if(host_write)begin done<=0;result_valid<=0;if(!host_bad)status<=0;end
     end
     case(host_state)
       H_WAIT:begin
         if(host_bad_q)begin
           status<=3;done<=0;result_valid<=0;
           if(!host_write_q)begin host_rvalid<=1;host_rdata<=0;end
           host_state<=H_IDLE;
         end else if(host_ss_q)begin
           host_rvalid<=1;
           if(host_addr_q[5:0]>=ell_q)host_rdata<=0;else host_rdata<=ss_q>>(host_addr_q[5:0]*8);
           host_state<=H_IDLE;
         end else if(memory_rvalid)begin
           if(host_write_q)begin host_word_q<=memory_rdata;host_state<=H_WRITE;end
           else begin host_rvalid<=1;host_rdata<=memory_rdata>>(host_addr_q[6:0]*8);host_state<=H_IDLE;end
         end
       end
       H_WRITE:host_state<=H_IDLE;
       default:begin end
     endcase
     case(state)
       IDLE:if(command_accept)begin
         operation_q<=cmd_op;level_q<=cmd_level;busy<=1;done<=0;result_valid<=0;status<=0;running_cycles<=0;finish_status<=0;
         seed_q<=0;sigma_q<=0;message_q<=0;c1_q<=0;k_seed_q<=0;random_offset<=0;hash_cache_valid<=0;hash_read_pending<=0;xof_position<=8;xof_counter<=1;
         case(cmd_level)
           0:begin r_q<=12323;rsize_q<=1541;ell_q<=32;dv_q<=71;t1_q<=134;nwords_q<=13;end
           1:begin r_q<=40973;rsize_q<=5122;ell_q<=32;dv_q<=137;t1_q<=264;nwords_q<=41;end
           2:begin r_q<=150001;rsize_q<=18751;ell_q<=64;dv_q<=273;t1_q<=524;nwords_q<=147;end
           default:begin end
         endcase
         if(cmd_op==3||cmd_level==3)begin finish_status<=1;state<=FINISH;end
         else if(cmd_op==2)state<=DE0;else state<=RNG;
       end
       FINISH:begin
         busy<=0;done<=1;status<=finish_status;result_valid<=(finish_status==0);core_cycles<=running_cycles+64'd1;state<=IDLE;
       end
       RNG:if(rng_valid&&rng_ready)begin
         if(random_offset<ell_q)begin seed_q[random_offset*8+:64]<=rng_data;message_q[random_offset*8+:64]<=rng_data;end
         else sigma_q[(random_offset-ell_q)*8+:64]<=rng_data;
         if({1'b0,random_offset}+9'd8==({2'd0,ell_q}<<1))begin
           if(operation_q==0)state<=KG0;else state<=EN0;
         end else random_offset<=random_offset+8'd8;
       end
       // Key generation: one uninterrupted sampler stream for h0 then h1.
       KG0:call_words(WORD_ZERO,0,0,1,KG1);
       KG1:call_words(WORD_ZERO,0,0,2,KG2);
       KG2:begin_sample(1,1,0,{1'b0,r_q},{1'b0,dv_q},1,KG3);
       KG3:begin_sample(2,2,0,{1'b0,r_q},{1'b0,dv_q},0,KG4);
       KG4:begin inverse_step<=0;call_words(WORD_COPY,1,0,4,KG_CHAIN);end
       KG_CHAIN:begin
         if(inverse_step<inverse_steps(level_q))call_poly(1,inverse_permutation_bank(level_q,inverse_step),0,5,r_q,r_q,inverse_desc[17:0],KG_PMUL);
         else state<=KG_FINAL;
       end
       KG_PMUL:call_poly(0,inverse_desc[18]?4'd1:4'd4,5,6,r_q,r_q,0,KG_PCOPY);
       KG_PCOPY:call_words(WORD_COPY,6,0,4,inverse_save_bank(level_q,inverse_step)!=0?KG_SAVE:KG_NEXT);
       KG_SAVE:call_words(WORD_COPY,4,0,inverse_save_bank(level_q,inverse_step),KG_NEXT);
       KG_NEXT:begin inverse_step<=inverse_step+6'd1;state<=KG_CHAIN;end
       KG_FINAL:call_poly(1,4,0,5,r_q,r_q,({1'b0,r_q}+19'd1)>>1,KG_VERIFY);
       KG_VERIFY:call_poly(0,1,5,6,r_q,r_q,0,KG_VDONE);
       KG_VDONE:begin inverse_valid<=1;inverse_word<=0;state<=KG_VSCAN;end
       KG_VSCAN:state<=KG_VWAIT;
       KG_VWAIT:if(memory_rvalid)begin
         if(memory_rdata!=(inverse_word==0?1024'd1:1024'd0))inverse_valid<=0;
         if(inverse_word+9'd1==nwords_q)state<=KG_PUB;else begin inverse_word<=inverse_word+9'd1;state<=KG_VSCAN;end
       end
       KG_PUB:begin
         if(inverse_valid)call_poly(0,2,5,0,r_q,r_q,0,KG_PACK);
         else call_words(WORD_ZERO,0,0,0,KG_PACK);
       end
       KG_PACK:call_bytes(19'h10000,19'h08000+{4'd0,rsize_q},{4'd0,rsize_q},0,KG_SIGMA);
       KG_SIGMA:write_register(19'h08000+({4'd0,rsize_q}<<1),sigma_q,FINISH);
       // Encapsulation: canonical independent halves preserve the input PK.
       EN0:call_words(WORD_ZERO,0,0,4,EN1);
       EN1:call_words(WORD_ZERO,0,0,5,EN_SAMPLE);
       EN_SAMPLE:begin_sample(4,5,1,{r_q,1'b0},t1_q,1,EN_MUL);
       EN_MUL:call_poly(0,5,0,6,r_q,r_q,0,EN_XOR);
       EN_XOR:call_words(WORD_XOR,6,4,3,EN_L);
       EN_L:begin hash_e0<=4;hash_e1<=5;call_hash(HASH_L,{rsize_q,1'b0},level_q==2,EN_LDONE);end
       EN_LDONE:begin c1_q<=hash_digest^message_q;state<=EN_PACK;end
       EN_PACK:write_register(19'h18000+{4'd0,rsize_q},c1_q,EN_K);
       EN_K:begin k_seed_q<=message_q;hash_c0<=3;call_hash(HASH_K,({12'd0,ell_q}<<1)+{4'd0,rsize_q},level_q==2,K_DONE);end
       K_DONE:begin ss_q<=hash_digest;state<=FINISH;end
       // Decapsulation snapshots compact objects before decoder storage reuse.
       DE0:call_words(WORD_ZERO,0,0,4,DE1);
       DE1:call_words(WORD_ZERO,0,0,5,DE_COPY0);
       DE_COPY0:call_bytes(19'h08000,19'h20000,{4'd0,rsize_q},1,DE_COPY1);
       DE_COPY1:call_bytes(19'h08000+{4'd0,rsize_q},19'h28000,{4'd0,rsize_q},1,DE_SIGMA);
       DE_SIGMA:read_register(19'h08000+({4'd0,rsize_q}<<1),0,DE_C1);
       DE_C1:read_register(19'h18000+{4'd0,rsize_q},1,DE_WEIGHT);
       DE_WEIGHT:begin weight_bank<=4;weight_half<=0;weight_word<=0;weight_bit<=0;weight_count<=0;state<=WT_READ;end
       WT_READ:state<=WT_WAIT;
       WT_WAIT:if(memory_rvalid)begin weight_data<=memory_rdata;weight_bit<=0;state<=WT_BITS;end
       WT_BITS:begin
         weight_count<=weight_after;
         if(weight_position+19'd1=={1'b0,r_q})begin
           if(weight_after!={10'd0,dv_q})begin finish_status<=2;state<=FINISH;end
           else if(!weight_half)begin weight_half<=1;weight_bank<=5;weight_word<=0;weight_count<=0;state<=WT_READ;end
           else state<=DE_SYN;
         end else if(weight_bit==1023)begin weight_word<=weight_word+9'd1;state<=WT_READ;end
         else weight_bit<=weight_bit+10'd1;
       end
       DE_SYN:begin call_poly(0,4,3,8,r_q,{rsize_q,3'b0},0,DE_RAW);poly_raw_tail<=1;end
       DE_RAW:call_words(WORD_COPY,3,0,11,DE_DEC);
       DE_DEC:begin decoder_start<=1;state<=DEC_WAIT;end
       DEC_WAIT:if(d_done)state<=DE_L;
       DE_L:begin hash_e0<=0;hash_e1<=1;call_hash(HASH_L,{rsize_q,1'b0},level_q==2,DE_LDONE);end
       DE_LDONE:begin message_q<=c1_q^hash_digest;seed_q<=c1_q^hash_digest;state<=DE_H0;end
       DE_H0:call_words(WORD_ZERO,0,0,6,DE_H1);
       DE_H1:call_words(WORD_ZERO,0,0,7,DE_HSAMPLE);
       DE_HSAMPLE:begin_sample(6,7,1,{r_q,1'b0},t1_q,1,DE_COMPARE0);
       DE_COMPARE0:begin compare_equal<=1;call_words(WORD_COMPARE,0,6,0,DE_COMPARE1);end
       DE_COMPARE1:call_words(WORD_COMPARE,1,7,0,DE_SELECT);
       DE_SELECT:begin if(compare_equal)k_seed_q<=message_q;else k_seed_q<=sigma_q;state<=DE_K;end
       DE_K:begin hash_c0<=11;call_hash(HASH_K,({12'd0,ell_q}<<1)+{4'd0,rsize_q},level_q==2,K_DONE);end
       POLY_WAIT:if(p_done)state<=return_state;
       HASH_WAIT:begin
         if(hash_byte_req&&hash_from_memory&&!hash_byte_valid&&!hash_read_pending)begin
           hash_read_pending<=1;hash_pending_bank<=hash_memory_bank;hash_pending_addr<=hash_memory_byte[14:7];
         end
         if(hash_read_pending&&memory_rvalid)begin
           hash_cache_word<=memory_rdata;hash_cache_bank<=hash_pending_bank;hash_cache_addr<=hash_pending_addr;hash_cache_valid<=1;hash_read_pending<=0;
         end
         if(hash_done)state<=hash_return;
       end
       // Registered full-word routines.
       WORD_AR:state<=WORD_AW;
       WORD_AW:if(memory_rvalid)begin
         word_a_data<=memory_rdata;
         if(word_mode==WORD_COPY)begin word_result<=memory_rdata;state<=WORD_WRITE;end else state<=WORD_BR;
       end
       WORD_BR:state<=WORD_BW;
       WORD_BW:if(memory_rvalid)begin
         if(word_mode==WORD_COMPARE)begin
           if(canonical_word(word_a_data,word_index)!=canonical_word(memory_rdata,word_index))compare_equal<=0;
           if(word_index+9'd1==word_count)state<=word_return;
           else begin word_index<=word_index+9'd1;state<=WORD_AR;end
         end else begin word_result<=word_a_data^memory_rdata;state<=WORD_WRITE;end
       end
       WORD_WRITE:begin
         if(word_index+9'd1==word_count)state<=word_return;
         else begin word_index<=word_index+9'd1;if(word_mode!=WORD_ZERO)state<=WORD_AR;end
       end
       // Byte copies preserve all adjacent compact fields, including overlapping SK packing.
       BYTE_SR:state<=BYTE_SW;
       BYTE_SW:if(memory_rvalid)begin
         if(byte_mask_last&&(byte_index+19'd1==byte_count)&&(r_q[2:0]!=0))
           byte_value<=memory_rdata[byte_source_address[6:0]*8+:8]& (8'hff>>(4'd8-{1'b0,r_q[2:0]}));
         else byte_value<=memory_rdata[byte_source_address[6:0]*8+:8];
         state<=BYTE_DR;
       end
       BYTE_DR:state<=BYTE_DW;
       BYTE_DW:if(memory_rvalid)begin byte_destination_word<=memory_rdata;state<=BYTE_WRITE;end
       BYTE_WRITE:state<=BYTE_NEXT;
       BYTE_NEXT:begin
         if(byte_index+19'd1==byte_count)state<=byte_return;
         else begin
           byte_index<=byte_index+19'd1;
           if(byte_is_register)begin byte_value<=byte_register[(byte_index+19'd1)*8+:8];state<=BYTE_DR;end
           else state<=BYTE_SR;
         end
       end
       REG_READ:state<=REG_WAIT;
       REG_WAIT:if(memory_rvalid)begin
         if(reg_target_c1)c1_q[reg_index*8+:8]<=memory_rdata[reg_source_address[6:0]*8+:8];
         else sigma_q[reg_index*8+:8]<=memory_rdata[reg_source_address[6:0]*8+:8];
         if(reg_index+7'd1==reg_count)state<=reg_return;else begin reg_index<=reg_index+7'd1;state<=REG_READ;end
       end
       // Exact reference multiply-high descending sampler with collision fallback to i.
       SAMPLE_NEED:begin
         if(xof_position==8)call_hash(HASH_XOF,{12'd0,ell_q}+19'd4,0,SAMPLE_HAVE);
         else begin sample_candidate<=sample_position[18:0];xof_position<=xof_position+4'd1;state<=SAMPLE_READ;end
       end
       SAMPLE_HAVE:begin xof_buffer<=hash_digest[255:0];xof_position<=0;xof_counter<=xof_counter+32'd1;state<=SAMPLE_NEED;end
       SAMPLE_READ:state<=SAMPLE_WAIT;
       SAMPLE_WAIT:if(memory_rvalid)begin
         if(memory_rdata[candidate_local[9:0]])begin sample_accepted<={9'd0,sample_i};state<=SAMPLE_FREAD;end
         else begin sample_accepted<=sample_candidate;sample_word<=memory_rdata|({1023'd0,1'b1}<<candidate_local[9:0]);state<=SAMPLE_WRITE;end
       end
       SAMPLE_FREAD:state<=SAMPLE_FWAIT;
       SAMPLE_FWAIT:if(memory_rvalid)begin sample_word<=memory_rdata|({1023'd0,1'b1}<<sample_i);state<=SAMPLE_WRITE;end
       SAMPLE_WRITE:begin
         if(sample_i==0)state<=sample_return;else begin sample_i<=sample_i-10'd1;state<=SAMPLE_NEED;end
       end
       default:begin finish_status<=1;state<=FINISH;end
     endcase
   end
 end
endmodule
