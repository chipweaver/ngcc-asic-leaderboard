module amoeba_kem(
 input clk,input rst_n,input cmd_valid,output cmd_ready,input [1:0] cmd_op,input [2:0] cmd_set,input cmd_rng_init,
 output reg busy,output reg done,output reg [1:0] status,
 input load_valid,output load_ready,input [1:0] load_object,input [13:0] load_addr,input [7:0] load_data,
 input read_valid,output read_ready,input [1:0] read_object,input [13:0] read_addr,
 output reg read_data_valid,input read_data_ready,output reg [7:0] read_data
);
localparam [13:0] PKBASE=14'd0,SKBASE=14'd4096,CTBASE=14'd11264,SEEDBASE=14'd15232,KEYBASE=14'd15360;
localparam S_IDLE=0,S_EXEC=1,S_RNG_REQ=2,S_RNG_WAIT=3,S_LOAD_REQ=4,S_LOAD_WAIT=5,S_STORE=6,S_SAMPLE_REQ=7,S_SAMPLE_WAIT=8,S_POLY_REQ=9,S_POLY_WAIT=10,S_CODEC_REQ=11,S_CODEC_WAIT=12,S_COPY_REQ=13,S_COPY_WAIT=14,S_PREFIX_REQ=16,S_PREFIX_WAIT=17,S_XOF_REQ=18,S_XOF_WAIT=19,S_G1_REQ=20,S_G1_WAIT=21,S_G2_REQ=22,S_G2_WAIT=23,S_KDF_BYTE=24,S_KDF_IO_REQ=25,S_KDF_IO_WAIT=26,S_KDF_COMP_REQ=27,S_KDF_COMP_WAIT=28,S_KDF_PAD=29,S_ZERO=30;
reg [5:0] state;
reg [7:0] pc;
reg [1:0] op_latched;
reg [3:0] k,d0,d1,d2;
reg [1:0] eta1,eta2;
reg [11:0] ncoeff;
reg [13:0] pk_len,sk_cpa_len,ct_u_len,ct_len;
// Lifetime-shared banks: rawseed/KGseed/z, KGnoise/prekey, coin/finalkey, ID/pkseed.
reg [511:0] seed_bank,identity_seed_bank,secret_bank,message_buf,coin_key_bank;
reg [3:0] buf_select;
reg [13:0] buf_base;
reg [12:0] byte_index;
reg init_pending;
reg [1:0] rng_kind;
reg compare_bad,ecc_bad;
wire [47:0] ins;
wire [7:0] uop=ins[47:40],arg0=ins[39:32],arg1=ins[31:24],arg2=ins[23:16];
wire [15:0] arg3=ins[15:0];
`include "amoeba_program.vh"
assign ins=microcode(pc);
reg [511:0] selected_buffer;
always @* begin
 case(buf_select)
 0:selected_buffer=seed_bank;1:selected_buffer=seed_bank;2:selected_buffer=identity_seed_bank;3:selected_buffer=secret_bank;
 4:selected_buffer=message_buf;5:selected_buffer=identity_seed_bank;6:selected_buffer=secret_bank;7:selected_buffer=coin_key_bank;8:selected_buffer=seed_bank;default:selected_buffer=coin_key_bank;
 endcase
end
wire [7:0] selected_byte=selected_buffer[511-(byte_index[5:0]*8)-:8];
wire [13:0] active_pk_base=(op_latched==2)?(SKBASE+sk_cpa_len):PKBASE;
function [13:0] descriptor_base;
 input [7:0] descriptor;
 begin case(descriptor)
 0:descriptor_base=SEEDBASE;1:descriptor_base=active_pk_base;2:descriptor_base=active_pk_base+14'd64;
 3:descriptor_base=SKBASE+sk_cpa_len+pk_len;default:descriptor_base=KEYBASE;
 endcase end
endfunction
function [13:0] host_base;
 input [1:0] object;
 begin case(object)0:host_base=PKBASE;1:host_base=SKBASE;2:host_base=CTBASE;default:host_base=SEEDBASE;endcase end
endfunction
wire read_legal=((read_object==0 && op_latched==0 && read_addr<pk_len) ||
 (read_object==1 && op_latched==0 && read_addr<(sk_cpa_len+pk_len+14'd64)) ||
 (read_object==2 && op_latched==1 && read_addr<ct_len) ||
 (read_object==3 && op_latched!=0 && read_addr<64));
wire load_legal=(load_object==0)?(load_addr<3520):(load_object==1)?(load_addr<7040):(load_object==2)?(load_addr<3914):(load_addr<64);
reg host_read_pending;
wire context_valid;
assign cmd_ready=rst_n && !busy && !host_read_pending && !read_data_valid && !read_valid && cmd_op<3 && cmd_set<5 && (cmd_op==2 || cmd_rng_init || context_valid);
assign read_ready=rst_n && done && !busy && !host_read_pending && !read_data_valid && read_legal;
assign load_ready=rst_n && !busy && !host_read_pending && !read_data_valid && !read_valid && !cmd_valid && load_legal;

// Standard byte SRAM. Every internal and host access passes this one physical port.
reg io_en,io_we;
reg [13:0] io_addr;
reg [7:0] io_wdata;
wire [7:0] io_rdata;
amoeba_object_sram_16384x8 u_objects(.clk(clk),.en(io_en && rst_n),.we(io_we && rst_n),.addr(io_addr),.wdata(io_wdata),.rdata(io_rdata));
wire codec_io_valid,codec_io_write;
wire [13:0] codec_io_addr;
wire [7:0] codec_io_wdata;
wire codec_io_ready=(state==S_CODEC_WAIT);
reg codec_io_rvalid;

// Coefficient operations share the same SRAM-backed arithmetic engine.
wire poly_ready,poly_busy,poly_done,coef_ready,coef_rvalid;
wire [15:0] coef_rdata;
wire sample_coef_valid;
wire [13:0] sample_coef_addr;
wire [15:0] sample_coef_wdata;
wire codec_coef_valid,codec_coef_write;
wire [13:0] codec_coef_addr;
wire [15:0] codec_coef_wdata;
wire coef_valid=(state==S_SAMPLE_WAIT)?sample_coef_valid:(state==S_CODEC_WAIT)?codec_coef_valid:1'b0;
wire coef_write=(state==S_SAMPLE_WAIT)?1'b1:codec_coef_write;
wire [13:0] coef_addr=(state==S_SAMPLE_WAIT)?sample_coef_addr:codec_coef_addr;
wire [15:0] coef_wdata=(state==S_SAMPLE_WAIT)?sample_coef_wdata:codec_coef_wdata;
amoeba_poly_engine u_poly(.clk(clk),.rst_n(rst_n),.cmd_valid(state==S_POLY_REQ),.cmd_ready(poly_ready),
 .cmd_op(arg0[2:0]),.cmd_k(k),.cmd_src0(arg1[2:0]),.cmd_src1(arg2[2:0]),.cmd_dst(arg3[2:0]),.cmd_len(arg3[15]?12'd523:ncoeff),
 .busy(poly_busy),.done(poly_done),.coef_valid(coef_valid),.coef_ready(coef_ready),.coef_write(coef_write),.coef_addr(coef_addr),.coef_wdata(coef_wdata),.coef_rvalid(coef_rvalid),.coef_rdata(coef_rdata));

// A sole two-round SM3 compressor is time-shared by the three real requesters.
wire hash_ready,hash_rsp,hash_busy;
wire [255:0] hash_result;
wire rng_busy,rng_ready,rng_done;
wire [511:0] random_bytes;
wire rng_hvalid;
wire [511:0] rng_hblock;
wire [255:0] rng_hchain;
wire sample_ready,sample_busy,sample_done,sample_hvalid;
wire [511:0] sample_hblock;
wire [255:0] sample_hchain;
reg [511:0] kdf_block;
reg [255:0] kdf_chain,kdf_prefix;
reg [511:0] main_hblock;
reg [255:0] main_hchain;
wire main_hvalid=state==S_PREFIX_REQ || state==S_XOF_REQ || state==S_G1_REQ || state==S_G2_REQ || state==S_KDF_COMP_REQ;
wire chosen_hvalid=rng_busy?rng_hvalid:sample_busy?sample_hvalid:main_hvalid;
wire [511:0] parent_hblock=(state==S_KDF_COMP_REQ || state==S_KDF_COMP_WAIT)?kdf_block:main_hblock;
wire [255:0] parent_hchain=(state==S_KDF_COMP_REQ || state==S_KDF_COMP_WAIT)?kdf_chain:main_hchain;
wire [511:0] chosen_hblock=rng_busy?rng_hblock:sample_busy?sample_hblock:parent_hblock;
wire [255:0] chosen_hchain=rng_busy?rng_hchain:sample_busy?sample_hchain:parent_hchain;
amoeba_sm3_compress u_sm3(.clk(clk),.rst_n(rst_n),.req_valid(chosen_hvalid),.req_ready(hash_ready),.req_block(chosen_hblock),.req_chain(chosen_hchain),.rsp_valid(hash_rsp),.rsp_chain(hash_result),.busy(hash_busy));
amoeba_drng u_drng(.clk(clk),.rst_n(rst_n),.cmd_valid(state==S_RNG_REQ),.cmd_ready(rng_ready),.cmd_init(rng_kind==0),.seed(seed_bank),.busy(rng_busy),.done(rng_done),.valid_context(context_valid),.random_bytes(random_bytes),
 .hash_req_valid(rng_hvalid),.hash_req_ready(hash_ready && rng_busy),.hash_req_block(rng_hblock),.hash_req_chain(rng_hchain),.hash_rsp_valid(hash_rsp && rng_busy),.hash_rsp_chain(hash_result));
amoeba_sampler u_sampler(.clk(clk),.rst_n(rst_n),.cmd_valid(state==S_SAMPLE_REQ),.cmd_ready(sample_ready),.cmd_cbd(uop==7),.cmd_k(k),.cmd_eta(arg2[0]?eta2:eta1),.cmd_label(arg1),.cmd_seed(uop==6?identity_seed_bank:(op_latched==0?secret_bank:coin_key_bank)),.cmd_dst(arg0[2:0]),.busy(sample_busy),.done(sample_done),
 .coef_valid(sample_coef_valid),.coef_ready(coef_ready && state==S_SAMPLE_WAIT),.coef_addr(sample_coef_addr),.coef_wdata(sample_coef_wdata),
 .hash_req_valid(sample_hvalid),.hash_req_ready(hash_ready && sample_busy && !rng_busy),.hash_req_block(sample_hblock),.hash_req_chain(sample_hchain),.hash_rsp_valid(hash_rsp && sample_busy && !rng_busy),.hash_rsp_chain(hash_result));
wire codec_ready,codec_busy,codec_done,codec_ecc_fail,codec_mismatch;
wire [511:0] codec_message;
reg [3:0] codec_d;
reg [13:0] codec_base;
reg [11:0] codec_count;
always @* begin
 codec_d=12;codec_base=SKBASE;codec_count=ncoeff;
 case(arg1[1:0])
 0:begin codec_d=12;codec_base=SKBASE;end
 1:begin codec_d=d0;codec_base=active_pk_base+14'd64;end
 2:begin codec_d=d1;codec_base=CTBASE;end
 3:begin codec_d=d2;codec_base=CTBASE+ct_u_len;codec_count=523;end
 endcase
end
amoeba_codec u_codec(.clk(clk),.rst_n(rst_n),.cmd_valid(state==S_CODEC_REQ),.cmd_ready(codec_ready),.cmd_op(arg0[2:0]),.cmd_slot(arg2[2:0]),.cmd_count(codec_count),.cmd_d(codec_d),.cmd_base(codec_base),.cmd_compare(arg3[0]),.cmd_message(message_buf),.busy(codec_busy),.done(codec_done),.ecc_fail(codec_ecc_fail),.message_out(codec_message),.compare_mismatch(codec_mismatch),
 .io_valid(codec_io_valid),.io_ready(codec_io_ready),.io_write(codec_io_write),.io_addr(codec_io_addr),.io_wdata(codec_io_wdata),.io_rvalid(codec_io_rvalid),.io_rdata(io_rdata),
 .coef_valid(codec_coef_valid),.coef_ready(coef_ready && state==S_CODEC_WAIT),.coef_write(codec_coef_write),.coef_addr(codec_coef_addr),.coef_wdata(codec_coef_wdata),.coef_rvalid(coef_rvalid && state==S_CODEC_WAIT),.coef_rdata(coef_rdata));

localparam [255:0] IV=256'h7380166f4914b2b9172442d7da8a0600a96f30bc163138aae38dee4db0fb0e4e;
reg [1:0] hash_mode;
reg [2:0] hash_counter;
reg hash_label;
reg [255:0] prefix_chain;
reg [12:0] hash_index,hash_length,kdf_common;
reg [5:0] block_index;
reg [1:0] pad_phase;
reg kdf_first;
wire [511:0] kdf_secret=(op_latched==2 && compare_bad)?seed_bank:secret_bank;
reg [7:0] hash_byte;
always @* begin
 hash_byte=0;
 if(hash_index>=ct_len && hash_index<ct_len+14'd64) hash_byte=kdf_secret[511-((hash_index-ct_len)*8)-:8];
 else if(hash_index>=ct_len+14'd64) begin
  case(hash_index-ct_len-14'd64)0,1,2:hash_byte=0;default:hash_byte={5'b0,hash_counter};endcase
 end
end
always @* begin
 io_en=0;io_we=0;io_addr=0;io_wdata=0;
 if(!busy) begin
  if(read_valid && read_ready) begin io_en=1;io_addr=(read_object==3?KEYBASE:host_base(read_object))+read_addr;end
  else if(load_valid && load_ready) begin io_en=1;io_we=1;io_addr=host_base(load_object)+load_addr;io_wdata=load_data;end
 end else begin
  case(state)
   S_LOAD_REQ:begin io_en=1;io_addr=buf_base+byte_index;end
   S_LOAD_WAIT:if(byte_index!=63)begin io_en=1;io_addr=buf_base+byte_index+1'b1;end
   S_STORE:begin io_en=1;io_we=1;io_addr=buf_base+byte_index;io_wdata=selected_byte;end
   S_COPY_REQ:begin io_en=1;io_addr=PKBASE+byte_index;end
   S_COPY_WAIT:begin io_en=1;io_we=1;io_addr=SKBASE+sk_cpa_len+byte_index;io_wdata=io_rdata;end
   S_KDF_IO_REQ:begin io_en=1;io_addr=CTBASE+hash_index;end
   S_KDF_IO_WAIT:if(block_index!=63 && hash_index+1'b1<ct_len)begin io_en=1;io_addr=CTBASE+hash_index+1'b1;end
   S_CODEC_WAIT:begin io_en=codec_io_valid;io_we=codec_io_write;io_addr=codec_io_addr;io_wdata=codec_io_wdata;end
   S_ZERO:begin io_en=1;io_we=1;io_addr=KEYBASE+byte_index;io_wdata=0;end
   default:begin end
  endcase
 end
end

always @(posedge clk or negedge rst_n) begin
 if(!rst_n) begin
  state<=S_IDLE;pc<=0;busy<=0;done<=0;status<=0;op_latched<=0;
  host_read_pending<=0;read_data_valid<=0;read_data<=0;codec_io_rvalid<=0;
  init_pending<=0;rng_kind<=0;compare_bad<=0;ecc_bad<=0;
  k<=2;d0<=10;d1<=10;d2<=5;eta1<=2;eta2<=2;ncoeff<=576;
  pk_len<=784;sk_cpa_len<=864;ct_u_len<=720;ct_len<=1047;
  buf_select<=0;buf_base<=0;byte_index<=0;
  hash_mode<=0;hash_counter<=0;hash_label<=0;main_hblock<=0;main_hchain<=IV;prefix_chain<=IV;
  kdf_block<=0;kdf_chain<=IV;kdf_prefix<=IV;hash_index<=0;hash_length<=0;kdf_common<=0;block_index<=0;pad_phase<=0;kdf_first<=0;
 end else begin
  codec_io_rvalid<=state==S_CODEC_WAIT && codec_io_valid && codec_io_ready && !codec_io_write;
  host_read_pending<=!busy && read_valid && read_ready;
  if(host_read_pending) begin read_data<=io_rdata;read_data_valid<=1;end
  else if(read_data_valid && read_data_ready) read_data_valid<=0;
  if(load_valid && load_ready) done<=0;
  case(state)
   S_IDLE:if(cmd_valid && cmd_ready) begin
    busy<=1;done<=0;status<=0;op_latched<=cmd_op;pc<=cmd_op==0?8'd0:cmd_op==1?8'd64:8'd128;
    compare_bad<=0;ecc_bad<=0;init_pending<=cmd_rng_init;
    case(cmd_set)
     0:begin k<=2;ncoeff<=576;d0<=10;d1<=10;d2<=5;eta1<=2;eta2<=2;pk_len<=784;sk_cpa_len<=864;ct_u_len<=720;ct_len<=1047;end
     1:begin k<=3;ncoeff<=864;d0<=10;d1<=11;d2<=6;eta1<=1;eta2<=2;pk_len<=1144;sk_cpa_len<=1296;ct_u_len<=1188;ct_len<=1581;end
     2:begin k<=4;ncoeff<=1152;d0<=11;d1<=10;d2<=6;eta1<=1;eta2<=1;pk_len<=1648;sk_cpa_len<=1728;ct_u_len<=1440;ct_len<=1833;end
     3:begin k<=6;ncoeff<=1728;d0<=11;d1<=11;d2<=6;eta1<=1;eta2<=1;pk_len<=2440;sk_cpa_len<=2592;ct_u_len<=2376;ct_len<=2769;end
     default:begin k<=8;ncoeff<=2304;d0<=12;d1<=12;d2<=7;eta1<=1;eta2<=1;pk_len<=3520;sk_cpa_len<=3456;ct_u_len<=3456;ct_len<=3914;end
    endcase
    if(cmd_rng_init) begin buf_select<=0;buf_base<=SEEDBASE;byte_index<=0;state<=S_LOAD_REQ;end else state<=S_EXEC;
   end
   S_EXEC:begin
    case(uop)
     0:begin busy<=0;done<=1;status<=0;state<=S_IDLE;end
     1:begin buf_select<=arg0[3:0];buf_base<=descriptor_base(arg1);byte_index<=0;state<=S_LOAD_REQ;end
     2:begin buf_select<=arg0[3:0];buf_base<=descriptor_base(arg1);byte_index<=0;state<=S_STORE;end
     3:begin buf_select<=arg0[3:0];rng_kind<=1;state<=S_RNG_REQ;end
     4:begin hash_mode<=0;hash_label<=arg0[0];main_hblock<=seed_bank;main_hchain<=IV;state<=S_PREFIX_REQ;end
     5:begin hash_mode<=1;main_hblock<=message_buf;main_hchain<=IV;state<=S_PREFIX_REQ;end
     6,7:state<=S_SAMPLE_REQ;
     8:state<=S_POLY_REQ;
     9:state<=S_CODEC_REQ;
     10:begin byte_index<=0;state<=S_COPY_REQ;end
     11:begin
      hash_counter<=1;hash_index<=0;hash_length<=ct_len+14'd68;block_index<=0;kdf_block<=0;kdf_chain<=IV;kdf_prefix<=IV;kdf_common<={ct_len[12:6],6'b0};pad_phase<=0;kdf_first<=1;state<=S_KDF_BYTE;
     end
     12:if(ecc_bad) begin byte_index<=0;state<=S_ZERO;end else pc<=pc+1;
     default:begin busy<=0;done<=1;status<=1;state<=S_IDLE;end
    endcase
   end
   S_LOAD_REQ:state<=S_LOAD_WAIT;
   S_LOAD_WAIT:begin
    case(buf_select)
     0:seed_bank[511-(byte_index[5:0]*8)-:8]<=io_rdata;
     1:seed_bank[511-(byte_index[5:0]*8)-:8]<=io_rdata;
     2:identity_seed_bank[511-(byte_index[5:0]*8)-:8]<=io_rdata;
     3:secret_bank[511-(byte_index[5:0]*8)-:8]<=io_rdata;
     4:message_buf[511-(byte_index[5:0]*8)-:8]<=io_rdata;
     5:identity_seed_bank[511-(byte_index[5:0]*8)-:8]<=io_rdata;
     6:secret_bank[511-(byte_index[5:0]*8)-:8]<=io_rdata;
     7:coin_key_bank[511-(byte_index[5:0]*8)-:8]<=io_rdata;
     8:seed_bank[511-(byte_index[5:0]*8)-:8]<=io_rdata;
     default:coin_key_bank[511-(byte_index[5:0]*8)-:8]<=io_rdata;
    endcase
    if(byte_index==63) begin
     if(init_pending) begin rng_kind<=0;state<=S_RNG_REQ;end else begin pc<=pc+1;state<=S_EXEC;end
    end else begin byte_index<=byte_index+1;state<=S_LOAD_WAIT;end
   end
   S_STORE:if(byte_index==63) begin pc<=pc+1;state<=S_EXEC;end else byte_index<=byte_index+1;
   S_RNG_REQ:if(rng_ready) state<=S_RNG_WAIT;
   S_RNG_WAIT:if(rng_done) begin
    if(rng_kind==0) begin init_pending<=0;state<=S_EXEC;end else begin
     case(buf_select)1:seed_bank<=random_bytes;4:message_buf<=random_bytes;default:seed_bank<=random_bytes;endcase
     pc<=pc+1;state<=S_EXEC;
    end
   end
   S_SAMPLE_REQ:if(sample_ready) state<=S_SAMPLE_WAIT;
   S_SAMPLE_WAIT:if(sample_done) begin pc<=pc+1;state<=S_EXEC;end
   S_POLY_REQ:if(poly_ready) state<=S_POLY_WAIT;
   S_POLY_WAIT:if(poly_done) begin pc<=pc+1;state<=S_EXEC;end
   S_CODEC_REQ:if(codec_ready) state<=S_CODEC_WAIT;
   S_CODEC_WAIT:if(codec_done) begin
    if(arg0==4) begin message_buf<=codec_message;ecc_bad<=codec_ecc_fail;end
    if(arg0==0 && arg3[0]) compare_bad<=compare_bad || codec_mismatch;
    pc<=pc+1;state<=S_EXEC;
   end
   S_COPY_REQ:state<=S_COPY_WAIT;
   S_COPY_WAIT:if(byte_index+1==pk_len) begin pc<=pc+1;state<=S_EXEC;end else begin byte_index<=byte_index+1;state<=S_COPY_REQ;end
   S_ZERO:if(byte_index==63) begin busy<=0;done<=1;status<=1;state<=S_IDLE;end else byte_index<=byte_index+1;
   S_PREFIX_REQ:if(hash_ready) state<=S_PREFIX_WAIT;
   S_PREFIX_WAIT:if(hash_rsp) begin
    prefix_chain<=hash_result;hash_counter<=hash_mode==0?1:0;
    if(hash_mode==0) begin main_hblock<={hash_label?8'h01:8'h00,32'd1,8'h80,400'b0,64'd552};main_hchain<=hash_result;state<=S_XOF_REQ;end
    else begin main_hblock<={8'd0,identity_seed_bank[511:8]};main_hchain<=hash_result;state<=S_G1_REQ;end
   end
   S_XOF_REQ:if(hash_ready) state<=S_XOF_WAIT;
   S_XOF_WAIT:if(hash_rsp) begin
    if(hash_label) begin if(hash_counter==1) secret_bank[511:256]<=hash_result;else secret_bank[255:0]<=hash_result;end
    else begin if(hash_counter==1) identity_seed_bank[511:256]<=hash_result;else identity_seed_bank[255:0]<=hash_result;end
    if(hash_counter==1) begin hash_counter<=2;main_hblock<={hash_label?8'h01:8'h00,32'd2,8'h80,400'b0,64'd552};main_hchain<=prefix_chain;state<=S_XOF_REQ;end
    else begin pc<=pc+1;state<=S_EXEC;end
   end
   S_G1_REQ:if(hash_ready) state<=S_G1_WAIT;
   S_G1_WAIT:if(hash_rsp) begin main_hchain<=hash_result;main_hblock<={identity_seed_bank[7:0],8'h80,432'b0,64'd1032};state<=S_G2_REQ;end
   S_G2_REQ:if(hash_ready) state<=S_G2_WAIT;
   S_G2_WAIT:if(hash_rsp) begin
    case(hash_counter)0:secret_bank[511:256]<=hash_result;1:secret_bank[255:0]<=hash_result;2:coin_key_bank[511:256]<=hash_result;3:coin_key_bank[255:0]<=hash_result;endcase
    if(hash_counter==3) begin pc<=pc+1;state<=S_EXEC;end
    else begin hash_counter<=hash_counter+1;main_hchain<=prefix_chain;main_hblock<={5'b0,hash_counter+3'd1,identity_seed_bank[511:8]};state<=S_G1_REQ;end
   end
   S_KDF_BYTE:begin
    if(hash_index==kdf_common && kdf_first) begin kdf_prefix<=kdf_chain;kdf_first<=0;end
    if(hash_index<hash_length) begin
     if(hash_index<ct_len) state<=S_KDF_IO_REQ;
     else begin
      kdf_block[511-(block_index*8)-:8]<=hash_byte;hash_index<=hash_index+1;
      if(block_index==63) begin block_index<=0;state<=S_KDF_COMP_REQ;end else block_index<=block_index+1;
     end
    end else begin pad_phase<=0;state<=S_KDF_PAD;end
   end
   S_KDF_IO_REQ:state<=S_KDF_IO_WAIT;
   S_KDF_IO_WAIT:begin
    kdf_block[511-(block_index*8)-:8]<=io_rdata;hash_index<=hash_index+1;
    if(block_index==63) begin block_index<=0;state<=S_KDF_COMP_REQ;end else begin
     block_index<=block_index+1;state<=(hash_index+1'b1<ct_len)?S_KDF_IO_WAIT:S_KDF_BYTE;
    end
   end
   S_KDF_PAD:begin
    if(pad_phase==0) begin
     kdf_block[511-(block_index*8)-:8]<=8'h80;
     if(block_index==63) begin block_index<=0;pad_phase<=1;state<=S_KDF_COMP_REQ;end
     else begin block_index<=block_index+1;pad_phase<=1;end
    end else if(block_index==56) begin
     kdf_block[63:0]<={48'd0,hash_length,3'b0};pad_phase<=2;block_index<=0;state<=S_KDF_COMP_REQ;
    end else begin
     kdf_block[511-(block_index*8)-:8]<=0;
     if(block_index==63) begin block_index<=0;state<=S_KDF_COMP_REQ;end else block_index<=block_index+1;
    end
   end
   S_KDF_COMP_REQ:begin
    // kdf_block and kdf_chain remain stable while the compressor accepts.
    if(hash_ready) state<=S_KDF_COMP_WAIT;
   end
   S_KDF_COMP_WAIT:if(hash_rsp) begin
    kdf_chain<=hash_result;kdf_block<=0;
    if(pad_phase==2) begin
     if(hash_counter==1) begin
      coin_key_bank[511:256]<=hash_result;hash_counter<=2;hash_index<=kdf_common;block_index<=0;kdf_chain<=kdf_prefix;pad_phase<=0;state<=S_KDF_BYTE;
     end else begin coin_key_bank[255:0]<=hash_result;buf_select<=9;buf_base<=KEYBASE;byte_index<=0;state<=S_STORE;end
    end else if(hash_index==hash_length && pad_phase!=0) state<=S_KDF_PAD;
    else if(hash_index==hash_length) begin pad_phase<=0;state<=S_KDF_PAD;end
    else state<=S_KDF_BYTE;
   end
   default:begin state<=S_IDLE;busy<=0;done<=0;end
  endcase
 end
end
endmodule
