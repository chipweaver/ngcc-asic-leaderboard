module bag_loong_top(
 input wire clk,rst_n,cmd_valid,input wire [1:0] cmd_op,cmd_level,
 output wire cmd_ready,output reg busy,result_valid,input wire result_ready,
 output reg signed [31:0] status,
 input wire host_valid,host_write,input wire [11:0] host_addr,
 input wire [127:0] host_wdata,input wire [15:0] host_wstrb,
 output wire host_ready,output reg host_rvalid,input wire host_rready,
 output reg [127:0] host_rdata,
 output wire rnd_ready,input wire rnd_valid,output wire [4:0] rnd_nbytes,
 input wire [127:0] rnd_data);
 localparam IDLE=0, INIT=1, RANDOM=2, AFTER_RANDOM=3,
 OBJ_R=10,OBJ_WAIT=11,OBJ_W=12,SCR_R=13,SCR_WAIT=14,SCR_W=15,
 CT_R=16,CT_WAIT=17,CT_W=18,
 HASH_BUILD=20,HASH_BYTE=21,HASH_WRITE=22,HASH_START=23,HASH_WAIT=24,
 READER=30,READER_REFILL=31,READER_COPY=32,
 PUB_INIT=40,PUB_ELEMENT=41,PUB_BYTE=42,PUB_STORE=43,PUB_RANK_INIT=44,
 PUB_RANK_READ=45,PUB_RANK_GOT=46,PUB_RANK_STEP=47,PUB_RANK_NEXT=48,
 PUB_H=49,PUB_END=50,
 SAMPLE_INIT=60,SAMPLE_ZERO=61,SAMPLE_POS1=62,SAMPLE_POS2=63,
 SAMPLE_POS3=64,SAMPLE_PLACE=65,SAMPLE_COMBO=66,SAMPLE_COMBO_GOT=67,SAMPLE_NEXT=68,
 MUL=70,MUL_END=71,MAT_INIT=72,MAT_A=73,MAT_B=74,MAT_PRODUCT=75,MAT_ACC=76,MAT_WRITE=77,
 DECODE_INIT=80,DECODE_ELEM=81,DECODE_BYTE=82,DECODE_GOT=83,DECODE_STORE=84,DECODE_END=85,
 ENCODE_INIT=90,ENCODE_BYTE=91,ENCODE_FIELD=92,ENCODE_GOT=93,ENCODE_OUT=94,ENCODE_NEXT=95,
 KG_SEED=100,KG_SEED_WRITE=101,KG_PUBLIC=102,KG_SAMPLE_X=103,KG_SAMPLE_Y=104,KG_MAT=105,KG_SUM=106,KG_SUM_A=107,KG_SUM_B=108,KG_SUM_W=109,KG_ENCX=110,KG_ENCS=111,KG_XI=112,
 LOAD_SEED=120,LOAD_SEED_GOT=121,LOAD_SEED_DONE=122,
 ID_START=125,ID_DONE=126,G_START=127,G_DONE=128,
 ENC_PUBLIC=130,ENC_LOADS=131,ENC_SAMPLE_R2=132,ENC_SAMPLE_R1=133,ENC_SAMPLE_E=134,ENC_MAT1=135,ENC_ADD1=136,ENC_MAT2=137,ENC_ADD2=138,
 ADD_INIT=140,ADD_A=141,ADD_B=142,ADD_W=143,
 MG_INIT=150,MG_G=151,MG_GOT=152,MG_COEF=153,MG_ACC=154,MG_SQ=155,MG_NEXT=156,MG_WRITE=157,MG_DONE=158,
 ENC_PACK=160,ENC_PACK2=161,ENC_FINISH=162,ENC_SALT=163,ENC_COMPARE=164,ENC_COMPARE_GOT=165,ENC_SELECT=166,KDF_START=167,KDF_DONE=168,SS_WRITE=169,
 DEC_PUBLIC=180,DEC_LOADX=181,DEC_LOADC=182,DEC_LOADC2=183,DEC_MAT=184,DEC_WORD=185,DEC_COPYWORD=186,DEC_WORD_GOT=187,DEC_RUN=188,DEC_WAIT=189,DEC_MESSAGE=190,DEC_MESSAGE_BYTE=191,
 ERROR_CLEAR=200,ERROR_WRITE=201,FINISH=210,SAMPLE_MOD=330;
 reg [8:0] state,pret,hret,rret,pubret,samret,matret,addret,deret,enret,mulret,mgret,seedret;
 reg [1:0] op,level;
 integer n,m,np,n1,n2,k,seedbytes,xbytes,pkbytes,skbytes,corebytes,ctbytes,ssbytes,msgbytes;
 integer xrank,yrank,xyint,rrank,r2rank,rint;
 integer pkbase,ctbase,ssbase,idx,jdx,kdx,limit;
 localparam H=0,X=10816,Y=12376,S=13936,R2=15496,R1=17056,E=18616,C1=18841,C2=20401;
 // One64-byte job buffer holds ID32, then G64, then the selected KDF key.
 // Each previous value is dead before the next phase; all meaningful bits remain stored.
 reg [7:0] random_bytes[0:319],seed[0:127],message[0:72],salt[0:15],gsecret[0:63];
 localparam STREAM_BYTES=256,STREAM_COUNTERS=8;
 reg [7:0] hash_result[0:255],cache[0:255];
 reg [96:0] msgfield[0:5];
 // A stored pivot is nonzero by construction; validity replaces clearing SRAM.
 reg [96:0] rank_basis_valid;
 reg [96:0] rank_value;
 reg signed [7:0] rank_bit; // exactly -1..96 for all four legal fields
 reg rank_basis_en,rank_basis_we;
 reg [6:0] rank_basis_addr;
 wire [127:0] rank_basis_rd;
 bag_sram #(.AW(7),.DW(128)) rank_basis_store(
  clk,rank_basis_en,rank_basis_we,rank_basis_addr,
  {31'b0,rank_value},16'hffff,rank_basis_rd);
 always @* begin
  rank_basis_en=0;rank_basis_we=0;rank_basis_addr=0;
  if(state==PUB_RANK_GOT)begin
   rank_basis_en=1;rank_basis_addr=m[6:0]-7'd1;
  end else if(state==PUB_RANK_STEP && rank_bit>=0)begin
   if(rank_value[rank_bit] && !rank_basis_valid[rank_bit])begin
    rank_basis_en=1;rank_basis_we=1;rank_basis_addr=rank_bit[6:0];
   end else if(rank_bit>0)begin
    // Consume the registered current pivot while fetching the next one.
    rank_basis_en=1;rank_basis_addr=rank_bit[6:0]-7'd1;
   end
  end
 end
 reg [2:0] message_field_index,message_field_index_next,message_selected_field;
 reg [6:0] message_field_bit;
 reg [7:0] message_field_bit_next,message_selected_bit,message_serialized_byte;
 integer message_bit_lane;
 always_comb begin
  message_serialized_byte=0;message_selected_field=message_field_index;message_selected_bit=0;
  message_field_index_next=message_field_index;
  message_field_bit_next={1'b0,message_field_bit}+8'd8;
  if(message_field_bit_next>={1'b0,m[6:0]})begin
   message_field_bit_next=message_field_bit_next-{1'b0,m[6:0]};
   message_field_index_next=message_field_index+1'b1;
  end
  for(message_bit_lane=0;message_bit_lane<8;message_bit_lane=message_bit_lane+1)begin
   message_selected_bit={1'b0,message_field_bit}+message_bit_lane;
   message_selected_field=message_field_index;
   if(message_selected_bit>={1'b0,m[6:0]})begin
    message_selected_bit=message_selected_bit-{1'b0,m[6:0]};
    message_selected_field=message_field_index+1'b1;
   end
   if(idx*8+message_bit_lane<k*m)
    message_serialized_byte[7-message_bit_lane]=msgfield[message_selected_field][message_selected_bit[6:0]];
  end
 end
 reg [1559:0] occupied;
 reg [8:0] random_count,random_total;reg [4:0] random_take; //0..320 and0..16
 integer oa,sa,ca; reg [7:0] ob,cb;reg [127:0] sv;reg [127:0] sr;
 reg [7:0] rb;reg [127:0] object_word_capture,ct_word_capture;
 reg [14:0] scalar_port_addr; // physical scalar-port address, held until acceptance
 reg [1:0] mul_level; // operation descriptor captured with every multiply launch
 localparam STREAM_CURSOR_W=$clog2(STREAM_BYTES+1);
 reg signed [STREAM_CURSOR_W:0] reader_cursor; // includes positive end sentinel
 wire [7:0] reader_next_byte=reader_cursor[7:0]+8'd1;
 reg [15:0] reader_counter;
 // Bounded public-reader window: two aligned128-bit words cover any
 // <=13-byte field. Crossing the256-byte batch uses the next firstword.
 wire [127:0] public_cache_words[0:15];
 wire [127:0] public_next_word;
 genvar pw_i,pb_i;
 generate for(pw_i=0;pw_i<16;pw_i=pw_i+1)begin:public_word_view
  for(pb_i=0;pb_i<16;pb_i=pb_i+1)begin:public_byte_view
   assign public_cache_words[pw_i][pb_i*8+:8]=cache[pw_i*16+pb_i];
  end
 end
 for(pb_i=0;pb_i<16;pb_i=pb_i+1)begin:public_next_view
  assign public_next_word[pb_i*8+:8]=hash_result[pb_i];
 end endgenerate
 wire [127:0] public_window_word0=reader_cursor==STREAM_BYTES?public_next_word:public_cache_words[reader_cursor[7:4]];
 wire [127:0] public_window_word1=reader_cursor[7:4]==4'd15 ? public_next_word : public_cache_words[reader_cursor[7:4]+4'd1];
 wire [255:0] public_byte_window={public_window_word1,public_window_word0}>>{reader_cursor[3:0],3'b0};
 wire [96:0] public_field_value=unpack_limit(public_byte_window[96:0],level);
 reg signed [2:0] reader_kind; // seed kinds0..2
 reg signed [3:0] hash_kind; // controller kinds0..5
 reg signed [15:0] hpos,hlen; // buildcursor<=21744, messagebytes<=21738
 reg signed [5:0] htlen; // tagbytes14..23
 reg [7:0] hb;reg signed [15:0] hash_byte_position;reg hash_byte_tag;reg [4:0] hash_byte_tag_index;
 reg hash_start;wire hash_busy,hash_done,hash_we;wire [31:0] hash_ra,hash_wa;wire [7:0] hash_wd;
 wire generic_busy,generic_done,generic_we;
 wire [14:0] generic_ra;wire [6:0] generic_wa;wire [7:0] generic_wd;
 wire bulk_ready,bulk_busy,bulk_done,bulk_unsupported,bulk_rd_en;
 wire [7:0] bulk_rd_addr;wire [3:0] bulk_packet_valid;
 wire bulk_packet_pair;wire [1023:0] bulk_packet_data;
 reg hash_active_bulk;reg [2:0] hash_active_kind;
 reg [14:0] hash_inbytes; // full21738-byte maximum
 reg [12:0] hash_outbits; // all streamoptions<=4096bits, generic<=512
 reg [15:0] hash_counter; // all cold/retry/prefetch counters<44800
 reg [1:0] hash_mode;
 wire [7:0] hm_rd;wire[127:0] hm_word_rd,hm_wide_rd;
 reg bg_enable,bg_inflight,bg_have;
 reg [1:0] mac_outstanding;
 wire mac_accept;
 reg[3:0] hm_lane_q;reg[2:0] context_valid;reg hash_prefix_reuse;reg[1:0] hash_context;
 assign hm_rd=hm_word_rd[8*hm_lane_q+:8];
 genvar hb_lane;generate for(hb_lane=0;hb_lane<16;hb_lane=hb_lane+1)begin:hash_byte_order
 assign hm_wide_rd[127-hb_lane*8-:8]=hm_word_rd[hb_lane*8+:8];end endgenerate

 reg[7:0] public_cache[0:511];reg signed [STREAM_CURSOR_W:0] public_cursor;
 reg [15:0] public_counter;
 integer hstream_ret;
 reg signed [11:0] h_matrix_index; //0..1559
reg[1:0] h_mode;reg x_narrow;
 wire h_ready,h_done,field_ready,field_idle,scalar_rvalid;
 assign mac_accept=(state==241 && h_ready);
 reg[6:0]h_row_index,h_col_index;
 wire[6:0] h_row_wire=h_row_index;
 wire[6:0] h_col_wire=h_col_index;
 reg signed [14:0] public_index; //0..10815
 reg [9:0] public_attempt; //0..1023, checked before increment
 reg signed [4:0] public_byte; //0..12
 reg public_phase;
 reg signed [7:0] rank_count,rank_i; //0..97/96
 reg [96:0] element;
 reg [7:0] hash_build_byte;
 integer sample_base;
 reg [10:0] sample_size,sample_i,sample_pos; //legal sizes/indices0..1560
 reg [12:0] sample_attempt; //includes4096 before rejection check
 reg [2:0] sample_rank,sample_inter,sample_first_rank; //all metadata0..7
 reg sample_force,sample_support;
 reg sample_combo_occupied;
 wire sample_next_occupied=(sample_i+11'd1<sample_size)?occupied[sample_i+11'd1]:1'b0;
 reg [10:0] sample_support_table[0:6]; //monomials0..10 captured at SAMPLE_INIT
 reg [15:0] sample_position;reg [96:0] sample_value;
 // Two unsigned restoring steps per clock; the divisor is captured once.
 reg [15:0] sample_mod_input,sample_mod_input_next; //all16 original random bits
 reg [10:0] sample_mod_divisor,sample_mod_remainder,sample_mod_remainder_next;
 reg [11:0] sample_mod_shift; //2*(divisor-1)+bit <=3119
 reg [2:0] sample_mod_round;
 integer sample_mod_bit;
 always_comb begin
  sample_mod_input_next=sample_mod_input;
  sample_mod_remainder_next=sample_mod_remainder;
  for(sample_mod_bit=0;sample_mod_bit<2;sample_mod_bit=sample_mod_bit+1)begin
   sample_mod_shift={sample_mod_remainder_next,sample_mod_input_next[15]};
   sample_mod_input_next={sample_mod_input_next[14:0],1'b0};
   if(sample_mod_shift>={1'b0,sample_mod_divisor})
    sample_mod_shift=sample_mod_shift-{1'b0,sample_mod_divisor};
   sample_mod_remainder_next=sample_mod_shift[10:0];
  end
 end
 reg [14:0] ma,mb,mo;reg [3:0] mrows,mbcols,mi,mj;reg [6:0] mcols,mk;
 reg [14:0] mat_a_row,mat_a_ptr,mat_b_ptr,mat_o_ptr;
 reg [96:0] av,bv,acc,mul_a,mul_b,mul_acc,mul_result;reg [3:0] mul_block;wire [6:0] mul_count={mul_block,3'b0};
 wire [96:0] mul_na,mul_nb,mul_nacc;wire mul_step_done;reg mul_stop_q;reg [3:0] mul_last_block;
 bag_scalar_mul8 scalar_mul8(.level(mul_level),.block(mul_block),.a(mul_a),.b(mul_b),.acc(mul_acc),
   .next_a(mul_na),.next_b(mul_nb),.next_acc(mul_nacc),.done(mul_step_done));
 reg [14:0] add_a,add_b,add_out;reg [10:0] add_size,add_i;
 integer de_base,de_obj,de_bit,de_j,de_dest;
 reg [10:0] de_count,de_index; // 0..1560, including terminal count
 reg [18:0] de_cursor; // absolute object bit position, always below2^19
 reg [96:0] de_value;
 reg [14:0] en_base;reg [10:0] en_count; //base<=20401,count<=1560
 reg [14:0] en_obj;reg [17:0] en_bit,ct_c1_bits;reg [2:0] ct_padding_bits;reg [15:0] en_byte;reg en_dest;integer en_end;reg [7:0] en_value;
 // Eight reserved scalar-response slots. A batch drains before its consumer
 // starts, so CT word writes never compete with an in-flight scalar access.
 reg [96:0] scalar_batch_data[0:7];
 reg [3:0] scalar_batch_total,scalar_batch_issued,scalar_batch_received,scalar_batch_used;
 reg scalar_batch_add;
 reg [14:0] scalar_batch_addr_a,scalar_batch_addr_b;
 reg [10:0] scalar_batch_return;
 reg encoder_write_q;reg [127:0] encoder_data_q;reg [15:0] encoder_mask_q;
 reg [223:0] encode_buffer;reg [7:0] encode_bits;reg [10:0] encode_index;
 reg [127:0] decode_cache0,decode_cache1;reg [11:0] decode_tag0,decode_tag1;reg decode_valid0,decode_valid1;
 reg [11:0] decode_need0,decode_need1;
 wire [18:0] decode_last_bit=de_cursor+{12'b0,m[6:0]}-19'd1;
 wire [255:0] decode_serial_bits;
 wire [583:0] message_serial_bits;
 genvar unpack_bit;
 generate for(unpack_bit=0;unpack_bit<128;unpack_bit=unpack_bit+1)begin:decode_bit_order
  assign decode_serial_bits[unpack_bit]=decode_cache0[(unpack_bit/8)*8+7-unpack_bit%8];
  assign decode_serial_bits[128+unpack_bit]=decode_cache1[(unpack_bit/8)*8+7-unpack_bit%8];
 end
 for(unpack_bit=0;unpack_bit<584;unpack_bit=unpack_bit+1)begin:message_bit_order
  assign message_serial_bits[unpack_bit]=message[unpack_bit/8][7-unpack_bit%8];
 end endgenerate
 wire [255:0] decode_aligned_bits=decode_serial_bits>>de_cursor[6:0];
 wire [583:0] message_aligned_bits=message_serial_bits>>de_cursor[9:0];
 function automatic [96:0] unpack_limit(input [96:0] value,input [1:0] lev);
  begin case(lev)
   0:unpack_limit={50'b0,value[46:0]};
   1:unpack_limit={30'b0,value[66:0]};
   2:unpack_limit={14'b0,value[82:0]};
   default:unpack_limit=value;
  endcase end
 endfunction
 function automatic[96:0] reverse_field(input[96:0] v,input [1:0] lev);
 integer r;begin
  reverse_field=0;
  case(lev)
   0:for(r=0;r<47;r=r+1)reverse_field[46-r]=v[r];
   1:for(r=0;r<67;r=r+1)reverse_field[66-r]=v[r];
   2:for(r=0;r<83;r=r+1)reverse_field[82-r]=v[r];
   3:for(r=0;r<97;r=r+1)reverse_field[96-r]=v[r];
   default:reverse_field=0;
  endcase
 end endfunction
 integer mg_i,mg_j;reg [96:0] mg_power,mg_acc;
 integer seed_source;
 reg is_decrypt;reg ct_equal;reg signed [31:0] pke_status,decoder_status;
 reg [96:0] pke_message[0:5]; // verification-only hierarchical pre-normalization outputs
 wire dec_busy,dec_done,dec_mwe;wire signed[31:0] dec_status;
 wire [11:0] dec_ga,dec_wa;wire dec_ge,dec_we;wire [4:0] dec_ma;wire [96:0] dec_md;
 reg g_en,g_we,w_en,w_we;reg [7:0] g_a,w_a;reg [127:0] g_wd,w_wd;wire [127:0] g_rd,w_rd;
 reg obj_en,obj_we;reg [11:0] obj_addr;reg [127:0] obj_wd;reg [15:0] obj_mask;wire[127:0] obj_rd;
 reg scr_en,scr_we;reg[14:0] scr_addr;reg[127:0] scr_wd;wire[127:0] scr_rd;
 reg ct_en,ct_we,ct_wide;reg[14:0] ct_addr;reg[7:0] ct_wd;reg[127:0]ct_word_wd;reg[15:0]ct_write_mask;
 reg[127:0]copy_word;reg [4:0] copy_count;
 reg [3:0] copy_offset;
 reg [15:0] copy_first_mask,copy_spill_mask;
 reg [11:0] copy_obj_addr,copy_obj_next_addr;
 wire [4:0] copy_take=(corebytes-idx>=16)?5'd16:(corebytes-idx);
 wire [5:0] copy_span={1'b0,copy_take}+{2'b0,ctbase[3:0]};
 reg[127:0]encode_word;reg[15:0]encode_write_mask;
 function automatic[127:0]reverse_bytes(input[127:0]v);integer r;begin for(r=0;r<16;r=r+1)reverse_bytes[r*8+:8]=v[127-r*8-:8];end endfunction
 wire[7:0] ct_rd;wire[127:0]ct_word_rd;
 reg[127:0] hash_build_word,hash_cache0,hash_cache1;
 wire[511:0]hash_word_secret;wire[127:0]hash_word_built;
 reg hash_word_is_kdf,hash_is_bulk;
 reg[15:0]hash_live_bytes;wire[16:0]hash_tail_mask=(17'd1<<hlen[3:0])-17'd1;
 wire[15:0]hash_live_next=hpos[14:4]<hlen[14:4]?16'hffff:hpos[14:4]==hlen[14:4]?hash_tail_mask[15:0]:16'd0;
 wire[127:0]hash_word_masked;genvar hwm;
 generate for(hwm=0;hwm<16;hwm=hwm+1)begin:hash_word_mask
  assign hash_word_masked[hwm*8+:8]=hash_word_built[hwm*8+:8]&{8{hash_live_bytes[hwm]}};
 end endgenerate
 genvar secret_byte;
 generate for(secret_byte=0;secret_byte<64;secret_byte=secret_byte+1)begin:g_hash_secret_word
  assign hash_word_secret[secret_byte*8+:8]=gsecret[secret_byte];
 end endgenerate
 bag_hash_word_builder #(.APPLY_MASK(0)) hash_word_builder(.is_kdf(hash_word_is_kdf),.word_index(hpos[14:4]),
  .hlen(hlen[14:0]),.pkbytes(pkbytes[14:0]),.corebytes(corebytes[14:0]),.pkbase_low(pkbase[3:0]),
  .secret(hash_word_secret),.cache0(hash_cache0),.cache1(hash_cache1),.word_data(hash_word_built));
 reg [11:0] hash_tag0,hash_tag1,hash_need0,hash_need1;reg hash_valid0,hash_valid1;
 reg [11:0] hash_read_a,hash_read_b,hash_read_last;
 reg [2:0] hash_header_words;
 reg hm_en,hm_we;reg[14:0] hm_addr;reg[7:0] hm_wd;
 always@(posedge clk)if(hm_en&&!hm_we)hm_lane_q<=hm_addr[3:0];
 bag_sram #(.AW(12)) object_store(clk,obj_en,obj_we,obj_addr,obj_wd,obj_mask,obj_rd);
 bag_field_store field_store(.clk(clk),.rst_n(rst_n),.op(op),.level(level),.is_decrypt(is_decrypt),.en(scr_en),.we(scr_we),.addr(scr_addr),.wdata(scr_wd),.rdata(scr_rd),.ready(field_ready),.port_idle(field_idle),.scalar_rvalid(scalar_rvalid),.h_mode(h_mode),.h_valid(state==241),.h_ready(h_ready),.h_data(element),.h_row(h_row_wire),.h_col(h_col_wire),.h_done(h_done),.ct_en(ct_en),.ct_we(ct_we),.ct_addr(ct_addr),.ct_wdata(ct_wd),.ct_wide(ct_wide),.ct_word_wdata(ct_word_wd),.ct_wmask(ct_write_mask),.ct_rdata(ct_rd),.ct_word_rdata(ct_word_rd));
 bag_sram #(.AW(8)) g_store(clk,g_en,g_we,g_a,g_wd,16'hffff,g_rd);
 bag_sram #(.AW(8)) word_store(clk,w_en,w_we,w_a,w_wd,16'hffff,w_rd);

 // Only write position selects a write lane; service read addresses never drive write payload.
 wire[127:0] hm_write_word=state==307?hash_build_word:({120'b0,hm_wd}<<(8*hpos[3:0]));
 wire[15:0] hm_write_mask=state==307?16'hffff:(16'b1<<hpos[3:0]);
 bag_sram #(.AW(11),.DW(128)) hash_message_store(clk,hm_en,hm_we,hm_addr[14:4],hm_write_word,hm_write_mask,hm_word_rd);
 // Requests are serialized. Ownership is latched at start, independent of
 // a later foreground hash_kind change while a background job drains.
 assign hash_busy=generic_busy|bulk_busy;
 assign hash_done=hash_active_bulk?bulk_done:generic_done;
 assign hash_we=generic_we;assign hash_wa={25'd0,generic_wa};assign hash_wd=generic_wd;
 assign hash_ra=hash_active_bulk?{24'd0,bulk_rd_addr}:{17'd0,generic_ra};
 generic_service generic_hash(.clk(clk),.rst_n(rst_n),
  .start(hash_start&&!hash_is_bulk),.context_clear(cmd_valid&&cmd_ready),
  .mode(hash_mode),.input_bytes(hash_inbytes[14:0]),.output_bits(hash_outbits[9:0]),
  .rd_wide_data(hm_wide_rd),.rd_data(hm_rd),.busy(generic_busy),.done(generic_done),
  .wr_en(generic_we),.rd_addr(generic_ra),.wr_addr(generic_wa),.wr_data(generic_wd));
 bulk_xof_pipeline #(.LANES(4)) bulk_hash(.clk(clk),.rst_n(rst_n),
  .start(hash_start&&hash_is_bulk),.context_clear(cmd_valid&&cmd_ready),
  .prefix_reuse(hash_prefix_reuse),.context_id(hash_context),
  .input_bytes(hash_inbytes[7:0]),.counter_base({16'd0,hash_counter}),
  .ready(bulk_ready),.busy(bulk_busy),.done(bulk_done),.unsupported(bulk_unsupported),
  .rd_en(bulk_rd_en),.rd_addr(bulk_rd_addr),.rd_data(hm_wide_rd),
  .packet_valid(bulk_packet_valid),.packet_pair(bulk_packet_pair),.packet_data(bulk_packet_data));

 reg dec_start_q;
 bag_decoder decoder_unit(.clk(clk),.rst_n(rst_n),.start(dec_start_q),.level(level),.busy(dec_busy),.done(dec_done),.status(dec_status),.g_addr(dec_ga),.word_addr(dec_wa),.g_rd_en(dec_ge),.word_rd_en(dec_we),.g_data(g_rd[96:0]),.word_data(w_rd[96:0]),.m_wr_en(dec_mwe),.m_wr_addr(dec_ma),.m_wr_data(dec_md));
 reg host_pending;
 assign host_ready=!busy&&!host_rvalid&&!host_pending&&(!host_write||!result_valid);
 // Reads remain allowed while a completed result is held; writes do not.
 wire host_read_ready=!busy&&!host_rvalid;
 assign cmd_ready=!busy&&!result_valid&&!host_rvalid&&!host_pending&&!host_valid;
 assign rnd_ready=state==RANDOM;
 assign rnd_nbytes=state==RANDOM ? random_take : 0;
 function automatic[96:0] poly(input[1:0] l);
 case(l)0:poly=97'h21;1:poly=97'h27;2:poly=97'h95;default:poly=97'h41;endcase endfunction
 function automatic integer taglen(input integer kind);
 case(kind)0:taglen=23;1:taglen=23;2:taglen=20;3:taglen=15;4:taglen=14;default:taglen=14;endcase endfunction
 function automatic[7:0] tagbyte(input integer kind,input integer pos);
 reg[191:0] t;integer l;begin
 case(kind)0:t="BAG-Loong/PKE-public/v1";1:t="BAG-Loong/PKE-keygen/v1";2:t="BAG-Loong/PKE-enc/v1";3:t="BAG-Loong/ID/v1";4:t="BAG-Loong/G/v1";default:t="BAG-Loong/K/v1";endcase
 l=taglen(kind);tagbyte=t>>((l-1-pos)*8);end endfunction
 function automatic[7:0] lenbyte(input integer length,input integer pos);
 reg[63:0] bits;begin bits=length*8;lenbyte=bits>>((7-pos)*8);end endfunction
 function automatic[96:0] support(input integer which,input integer pos);
 integer power;begin power=pos;if(which&&pos>=sample_inter)power=sample_first_rank+pos-sample_inter;support=97'b1<<power;end endfunction
 task automatic objread(input integer address,input [8:0] nextstate);begin oa<=address;pret<=nextstate;state<=OBJ_R;end endtask
 task automatic objwrite(input integer address,input[7:0] value,input [8:0] nextstate);begin oa<=address;ob<=value;pret<=nextstate;state<=OBJ_W;end endtask
 task automatic sread(input integer address,input [8:0] nextstate);begin sa<=address;scalar_port_addr<=address[14:0];pret<=nextstate;state<=SCR_R;end endtask
 task automatic swrite(input integer address,input[127:0] value,input [8:0] nextstate);begin sa<=address;scalar_port_addr<=address[14:0];sv<=value;pret<=nextstate;state<=SCR_W;end endtask
 task automatic hashcall(input integer kind,input [8:0] nextstate);begin hash_kind<=kind;hash_is_bulk<=($signed(kind[3:0])<=4'sd2);hret<=nextstate;hpos<=0;state<=HASH_BUILD;end endtask
 task automatic getbyte(input [8:0] nextstate);begin rret<=nextstate;state<=READER;end endtask
 task automatic publiccall(input [8:0] nextstate);begin pubret<=nextstate;state<=PUB_INIT;end endtask
 task automatic hstream(input integer mode,input [8:0] nextstate);begin h_mode<=mode;hstream_ret<=nextstate;state<=240;end endtask
 task automatic samplecall(input integer base,input integer size,input integer rank,input integer which,input integer force_last,input [8:0] nextstate);begin sample_base<=base;sample_size<=size;sample_rank<=rank;sample_support<=which;sample_force<=force_last;samret<=nextstate;state<=SAMPLE_INIT;end endtask
 task automatic matcall(input integer aa,input integer bb,input integer oo,input integer rows,input integer cols,input integer bcols,input [8:0] nextstate);begin ma<=aa;mb<=bb;mo<=oo;mrows<=rows;mcols<=cols;mbcols<=bcols;matret<=nextstate;state<=MAT_INIT;end endtask
 task automatic multiply(input[96:0] a,input[96:0] b,input [8:0] nextstate);begin
  mul_level<=level;
  if((a>>10)==0)begin mul_a<=b;mul_b<=a;mul_stop_q<=((a>>8)==0);end
  else begin mul_a<=a;mul_b<=b;mul_stop_q<=((b>>8)==0);end
  case(level)0:mul_last_block<=4'd5;1:mul_last_block<=4'd8;2:mul_last_block<=4'd10;default:mul_last_block<=4'd12;endcase
  mul_acc<=0;mul_block<=0;mulret<=nextstate;state<=MUL;
 end endtask
 task automatic addcall(input integer aa,input integer bb,input integer oo,input integer size,input [8:0] nextstate);begin add_a<=aa;add_b<=bb;add_out<=oo;add_size<=size;add_i<=0;addret<=nextstate;state<=ADD_INIT;end endtask
 task automatic decodecall(input integer base,input integer count,input integer objectaddr,input integer bitoffset,input integer destination,input [8:0] nextstate);begin de_base<=base;de_count<=count;de_obj<=objectaddr;de_bit<=bitoffset;de_dest<=destination;deret<=nextstate;state<=230;end endtask
 task automatic encodecall(input integer base,input integer count,input integer objectaddr,input integer bitoffset,input integer destination,input [8:0] nextstate);begin en_base<=base;en_count<=count;en_obj<=objectaddr;en_bit<=bitoffset;en_dest<=destination;enret<=nextstate;state<=220;end endtask
 always @* begin
  obj_en=0;obj_we=0;obj_addr=oa>>4;obj_wd=0;obj_mask=0;
  scr_en=0;scr_we=0;scr_addr=scalar_port_addr;scr_wd=sv;
  ct_en=0;ct_we=0;ct_addr=ca;ct_wd=cb;ct_wide=0;ct_word_wd=0;ct_write_mask=0;encode_word=0;encode_write_mask=0;
  g_en=0;g_we=0;g_a=public_index;g_wd={31'b0,element};
  w_en=0;w_we=0;w_a=idx;w_wd=sr;
  hm_en=0;hm_we=0;hm_addr=hpos;hm_wd=hb;
  if(random_total-random_count>9'd16)random_take=5'd16;else random_take=random_total-random_count;
  if(state==323)begin
   obj_en=1;obj_we=1;obj_addr=copy_obj_addr;obj_wd=copy_word<<{copy_offset,3'b000};obj_mask=copy_first_mask;
  end
  if(state==324)begin
   obj_en=1;obj_we=1;obj_addr=copy_obj_next_addr;obj_wd=copy_word>>{(5'd16-{1'b0,copy_offset}),3'b000};obj_mask=copy_spill_mask;
  end
  if(state==OBJ_R) obj_en=1;
  if(state==OBJ_W) begin obj_en=1;obj_we=1;obj_mask=16'b1<<oa[3:0];obj_wd[oa[3:0]*8+:8]=ob;end
  if(state==332 && scalar_batch_issued<scalar_batch_total)begin
   scr_en=1;
  end
  if(state==SCR_R)scr_en=1;
  if(state==SCR_W)begin scr_en=1;scr_we=1;end
  if(state==221)begin
   if(encode_bits>=128)begin encode_word=reverse_bytes(encode_buffer>>(encode_bits-128));encode_write_mask=16'hffff;end
   else begin encode_word=reverse_bytes(encode_buffer<<(128-encode_bits));encode_write_mask=(17'b1<<((encode_bits+7)/8))-1;end
  end
  if(encoder_write_q)begin
   if(en_dest==0)begin obj_en=1;obj_we=1;obj_addr=en_byte>>4;obj_mask=encoder_mask_q;obj_wd=encoder_data_q;end
   else begin ct_en=1;ct_we=1;ct_wide=1;ct_addr=en_byte;ct_word_wd=encoder_data_q;ct_write_mask=encoder_mask_q;end
  end
  if(state==CT_R)ct_en=1;
  if(state==CT_W)begin ct_en=1;ct_we=1;end
  if(state==PUB_STORE&&public_phase==0)begin g_en=1;g_we=1;end
  if(state==PUB_RANK_READ)begin g_en=1;g_a=rank_i;end
  if(state==PUB_H&&public_index< n1*n2)begin g_en=1;g_we=1;g_wd=0;end
  if(state==DEC_COPYWORD)begin w_en=1;w_we=1;w_a=idx;w_wd=sr;end
  if(state==MG_G)begin g_en=1;g_a=mg_i;end
  if(state==DEC_RUN||state==DEC_WAIT)begin g_en=dec_ge;g_a=dec_ga;w_en=dec_we;w_a=dec_wa;end
  if(generic_busy||bulk_rd_en)begin hm_en=1;hm_addr=hash_ra;end
  if(state==HASH_WRITE||state==307)begin hm_en=1;hm_we=1;hm_addr=hpos;hm_wd=hb;end
  if(host_valid&&host_ready)begin
   obj_en=1;obj_we=host_write;obj_addr=host_addr;obj_wd=host_wdata;obj_mask=host_wstrb;
  end
 end

 integer a,b,t,q,off,lens,sourcepos;
 always @(posedge clk or negedge rst_n) begin
 if(!rst_n)begin
  mac_outstanding<=0;state<=IDLE;busy<=0;result_valid<=0;status<=0;host_rvalid<=0;host_rdata<=0;host_pending<=0;hash_start<=0;op<=0;level<=0;
  pke_status<=0;decoder_status<=0;hash_active_bulk<=0;hash_active_kind<=0;context_valid<=0;bg_enable<=0;bg_inflight<=0;bg_have<=0;
  sample_mod_input<=0;sample_mod_divisor<=1;sample_mod_remainder<=0;sample_mod_round<=0;
  message_field_index<=0;message_field_bit<=0;rank_basis_valid<=0;
  encoder_write_q<=0;hash_word_is_kdf<=0;hash_is_bulk<=0;dec_start_q<=0;hash_live_bytes<=0;mul_stop_q<=0;mul_last_block<=0;sample_combo_occupied<=0;hash_byte_position<=0;hash_byte_tag<=0;hash_byte_tag_index<=0;
  scalar_batch_total<=0;scalar_batch_issued<=0;scalar_batch_received<=0;
  scalar_batch_used<=0;scalar_batch_add<=0;scalar_batch_return<=0;
  scalar_batch_addr_a<=0;scalar_batch_addr_b<=0;scalar_port_addr<=0;mul_level<=0;
  copy_first_mask<=0;copy_spill_mask<=0;copy_offset<=0;
  for(a=0;a<7;a=a+1)sample_support_table[a]<=0;
 end else begin
  encoder_write_q<=0;
  dec_start_q<=(state==DEC_RUN);
  hash_start<=0;
  // Only the dedicated collection states can consume these ordered responses.
  // Data flops need no reset: reset clears every index and their consumer state.
  if((state==332 || state==333) && scalar_rvalid)begin
   scalar_batch_data[scalar_batch_received[2:0]]<=scr_rd[96:0];
   scalar_batch_received<=scalar_batch_received+1'b1;
  end
  case({mac_accept,h_done})
   2'b10:mac_outstanding<=mac_outstanding+1'b1;
   2'b01:mac_outstanding<=mac_outstanding-1'b1;
   default:begin end
  endcase
  if(hash_start)begin hash_active_bulk<=hash_is_bulk;hash_active_kind<=hash_kind[2:0];end
  if(hash_done&&bg_inflight)begin bg_inflight<=0;bg_have<=1;end
  if(host_rvalid&&host_rready)host_rvalid<=0;
  if(host_pending)begin host_rdata<=obj_rd;host_rvalid<=1;host_pending<=0;end
  if(host_valid&&host_ready&&!host_write)host_pending<=1;
  if(result_valid&&result_ready)result_valid<=0;
  if(hash_we&&hash_wa<64)hash_result[hash_wa]<=hash_wd;
  // Physical packet lanes write a register bank, never a multiport SRAM.
  // Pair0 carries base..base+3; pair1 carries base+4..base+7.
  for(a=0;a<4;a=a+1)if(bulk_packet_valid[a])begin
   for(b=0;b<32;b=b+1)
    if(bulk_packet_pair)hash_result[(4+a)*32+b]<=bulk_packet_data[1023-a*256-b*8-:8];
    else hash_result[a*32+b]<=bulk_packet_data[1023-a*256-b*8-:8];
  end
  if(dec_mwe)begin msgfield[dec_ma]<=dec_md;pke_message[dec_ma]<=dec_md;end
  case(state)
  IDLE:if(cmd_valid&&cmd_ready)begin
   mac_outstanding<=0;busy<=1;rank_basis_valid<=0;context_valid<=0;bg_enable<=0;bg_inflight<=0;bg_have<=0;is_decrypt<=0;op<=cmd_op;level<=cmd_level;status<=0;pke_status<=0;decoder_status<=0;ct_equal<=1;
   for(a=0;a<6;a=a+1)begin msgfield[a]<=0;pke_message[a]<=0;end
   state<=INIT;
  end
  INIT:begin
   case(level)
   0:begin ct_c1_bits<=18'd19740;ct_padding_bits<=3'd0;n<=42;m<=47;np<=46;n1<=10;n2<=10;k<=3;seedbytes<=32;xbytes<=2468;pkbytes<=2500;skbytes<=5064;corebytes<=3055;ctbytes<=3071;ssbytes<=16;msgbytes<=18;xrank<=5;yrank<=5;xyint<=4;rrank<=5;r2rank<=5;rint<=3;end
   1:begin ct_c1_bits<=18'd56615;ct_padding_bits<=3'd5;n<=65;m<=67;np<=67;n1<=12;n2<=13;k<=4;seedbytes<=64;xbytes<=6533;pkbytes<=6597;skbytes<=13258;corebytes<=8384;ctbytes<=8400;ssbytes<=32;msgbytes<=34;xrank<=5;yrank<=6;xyint<=3;rrank<=6;r2rank<=6;rint<=3;end
   2:begin ct_c1_bits<=18'd103335;ct_padding_bits<=3'd3;n<=83;m<=83;np<=83;n1<=14;n2<=15;k<=5;seedbytes<=96;xbytes<=12056;pkbytes<=12152;skbytes<=24368;corebytes<=15096;ctbytes<=15112;ssbytes<=48;msgbytes<=52;xrank<=6;yrank<=6;xyint<=3;rrank<=7;r2rank<=7;rint<=4;end
   3:begin ct_c1_bits<=18'd151320;ct_padding_bits<=3'd7;n<=104;m<=97;np<=97;n1<=15;n2<=15;k<=6;seedbytes<=128;xbytes<=18915;pkbytes<=19043;skbytes<=38150;corebytes<=21644;ctbytes<=21660;ssbytes<=64;msgbytes<=73;xrank<=7;yrank<=7;xyint<=4;rrank<=7;r2rank<=7;rint<=4;end
   endcase
   random_count<=0;idx<=0;state<=AFTER_RANDOM;
  end
  AFTER_RANDOM:begin
   pkbase<=op==0||op==2?pkbytes:0;ctbase<=op==2?skbytes:pkbytes;ssbase<=op==2?skbytes+ctbytes:pkbytes+ctbytes;
   if(op==3)begin status<=-3;state<=FINISH;end
   else if(op==2)begin seed_source<=0;seedret<=DEC_PUBLIC;state<=LOAD_SEED;end
   else begin random_total<=op==0?2*seedbytes+64:msgbytes+16;state<=RANDOM;end
  end
  RANDOM:if(rnd_valid)begin
   // Every active raw-random beat begins at a16-byte boundary. A partial
   // beat is final; maximum KeyGen total is2*128+64=320bytes.
   for(a=0;a<20;a=a+1)if(random_count[8:4]==a)
    for(b=0;b<16;b=b+1)if(b<random_take)random_bytes[a*16+b]<=rnd_data[b*8+:8];
   random_count<=random_count+random_take;
   if(random_count+random_take==random_total)begin idx<=0;state<=op==0?KG_SEED:ID_START;end
  end
  OBJ_R:state<=OBJ_WAIT;
  OBJ_WAIT:begin object_word_capture<=obj_rd;ob<=obj_rd[oa[3:0]*8+:8];state<=pret;end
  OBJ_W:state<=pret;
  SCR_R:if(field_ready)state<=SCR_WAIT;
  SCR_WAIT:if(scalar_rvalid)begin sr<=scr_rd;state<=pret;end
  SCR_W:if(field_ready)state<=pret;
  CT_R:if(field_idle)state<=CT_WAIT;
  CT_WAIT:begin ct_word_capture<=ct_word_rd;cb<=ct_rd;state<=pret;end
  CT_W:if(field_idle)state<=pret;
  HASH_BUILD:if(!hash_busy&&!bg_inflight)begin
   hash_prefix_reuse<=hash_kind<=2?context_valid[hash_kind]:0;hash_context<=hash_kind<=2?hash_kind:3;
   htlen<=taglen(hash_kind);hpos<=0;
   case(hash_kind)
   0,1:hlen<=taglen(hash_kind)+8+seedbytes;
   2:hlen<=taglen(hash_kind)+8+64;
   3:hlen<=taglen(hash_kind)+8+pkbytes;
   4:hlen<=taglen(hash_kind)+24+32+msgbytes+16;
   default:hlen<=taglen(hash_kind)+16+64+corebytes;
   endcase
   state<=HASH_BYTE;
  end
  HASH_BYTE:begin
   if(hash_kind<=2&&hash_prefix_reuse)begin
    hash_inbytes<=hlen;hash_mode<=2;hash_outbits<=2048;hash_counter<=reader_counter;state<=HASH_START;
   end else if((hash_kind==3||hash_kind==5)&&hpos==0)state<=300;
   else if(hpos>=hlen)begin
    hash_inbytes<=hlen;hash_mode<=hash_kind==3?0:hash_kind==4?1:2;
    hash_outbits<=hash_kind<=2?2048:hash_kind==5?ssbytes*8:256;hash_counter<=hash_kind==5?1:reader_counter;state<=HASH_START;
   end else begin
    hash_byte_position<=hpos-htlen;hash_byte_tag<=hpos<htlen;hash_byte_tag_index<=hpos[4:0];state<=334;
   end
  end
  334:begin
   t=hash_byte_position;
   if(hash_byte_tag)begin hb<=tagbyte(hash_kind,hash_byte_tag_index);state<=HASH_WRITE;end
   else case(hash_kind)
    0,1,2:begin
     lens=hash_kind==2?64:seedbytes;
     if(t<8)hb<=lenbyte(lens,t);
     else if(hash_kind==0)hb<=seed[t-8];
     else if(hash_kind==1)hb<=random_bytes[seedbytes+t-8];
     else hb<=gsecret[t-8];
     state<=HASH_WRITE;
    end
    3:begin
     if(t<8)begin hb<=lenbyte(pkbytes,t);state<=HASH_WRITE;end
     else objread(pkbase+t-8,25);
    end
    4:begin
     if(t<8)hb<=lenbyte(32,t);
     else if(t<40)hb<=gsecret[t-8];
     else if(t<48)hb<=lenbyte(msgbytes,t-40);
     else if(t<48+msgbytes)hb<=message[t-48];
     else if(t<56+msgbytes)hb<=lenbyte(16,t-48-msgbytes);
     else hb<=salt[t-56-msgbytes];
     state<=HASH_WRITE;
    end
    default:begin
     if(t<8)begin hb<=lenbyte(64,t);state<=HASH_WRITE;end
     else if(t<72)begin hb<=gsecret[t-8];state<=HASH_WRITE;end
     else if(t<80)begin hb<=lenbyte(corebytes,t-72);state<=HASH_WRITE;end
     else begin ca<=t-80;pret<=26;state<=CT_R;end
    end
   endcase
  end
  25:begin hb<=ob;state<=HASH_WRITE;end
  26:begin hb<=cb;state<=HASH_WRITE;end
  HASH_WRITE:begin hpos<=hpos+1;state<=HASH_BYTE;end
  HASH_START:if(!hash_busy&&(hash_kind>=3||bulk_ready))begin if(hash_kind<=2)context_valid[hash_kind]<=1;hash_start<=1;state<=HASH_WAIT;end
  HASH_WAIT:if(hash_done)state<=hret;
  READER:begin
   if(reader_cursor==STREAM_BYTES)begin
    if(!bg_enable)hashcall(reader_kind,READER_REFILL);
    else if(bg_have)begin
     for(a=0;a<STREAM_BYTES;a=a+1)cache[a]<=hash_result[a];
     reader_cursor<=0;bg_have<=0;hash_counter<=reader_counter;reader_counter<=reader_counter+STREAM_COUNTERS;hash_start<=1;bg_inflight<=1;state<=READER_COPY;
    end
   end
   else begin rb<=cache[reader_cursor[7:0]];reader_cursor<=reader_cursor+1;state<=rret;end
  end
  READER_REFILL:begin
   for(a=0;a<STREAM_BYTES;a=a+1)cache[a]<=hash_result[a];
   reader_cursor<=0;reader_counter<=reader_counter+STREAM_COUNTERS;state<=READER_COPY;
  end
  READER_COPY:state<=READER;
  PUB_INIT:begin
   context_valid[0]<=0;public_index<=0;public_attempt<=0;public_phase<=0;public_byte<=0;element<=0;
   reader_cursor<=STREAM_BYTES;reader_counter<=1;reader_kind<=0;state<=PUB_ELEMENT;
  end
  PUB_ELEMENT:begin
   if(reader_cursor+(m+7)/8<=STREAM_BYTES)begin
    element<=public_field_value;reader_cursor<=reader_cursor+(m+7)/8;state<=PUB_STORE;
   end else if(bg_enable)begin
    if(bg_have)begin
     element<=public_field_value;
     for(a=0;a<STREAM_BYTES;a=a+1)cache[a]<=hash_result[a];
     reader_cursor<=reader_cursor+(m+7)/8-STREAM_BYTES;bg_have<=0;hash_counter<=reader_counter;reader_counter<=reader_counter+STREAM_COUNTERS;hash_start<=1;bg_inflight<=1;state<=PUB_STORE;
    end
   end else begin public_byte<=0;element<=0;getbyte(PUB_BYTE);end
  end
  PUB_BYTE:begin
   element<=element|(({89'b0,rb}<<(8*public_byte))&((97'b1<<m)-1));
   if(public_byte+1==(m+7)/8)state<=PUB_STORE;
   else begin public_byte<=public_byte+1;getbyte(PUB_BYTE);end
  end
  PUB_STORE:begin
   if(public_phase==0)begin
    if(public_index+1==np)state<=PUB_RANK_INIT;
    else begin public_index<=public_index+1;state<=PUB_ELEMENT;end
   end else state<=241;
  end
  PUB_RANK_INIT:begin
   rank_basis_valid<=0;
   rank_count<=0;rank_i<=0;state<=PUB_RANK_READ;
  end
  PUB_RANK_READ:state<=PUB_RANK_GOT;
  PUB_RANK_GOT:begin rank_value<=g_rd[96:0];rank_bit<=m-1;state<=PUB_RANK_STEP;end
  PUB_RANK_STEP:begin
   if(rank_bit<0)state<=PUB_RANK_NEXT;
   else if(rank_value[rank_bit])begin
    if(rank_basis_valid[rank_bit])begin rank_value<=rank_value^rank_basis_rd[96:0];rank_bit<=rank_bit-1;end
    else begin rank_basis_valid[rank_bit]<=1;rank_count<=rank_count+1;state<=PUB_RANK_NEXT;end
   end else rank_bit<=rank_bit-1;
  end
  PUB_RANK_NEXT:begin
   if(rank_i+1<np)begin rank_i<=rank_i+1;state<=PUB_RANK_READ;end
   else if(rank_count==np)begin public_index<=np;state<=PUB_H;end
   else if(public_attempt==1023)begin
    if(is_decrypt)begin pke_status<=-7;decoder_status<=-7;for(a=0;a<6;a=a+1)msgfield[a]<=0;state<=DEC_MESSAGE;end
    else begin status<=-7;idx<=0;state<=ERROR_CLEAR;end
   end
   else begin public_attempt<=public_attempt+1;public_index<=0;state<=PUB_ELEMENT;end
  end
  PUB_H:begin
   if(public_index+1>=n1*n2)begin
    for(a=0;a<STREAM_BYTES;a=a+1)public_cache[a]<=cache[a];
    public_cursor<=reader_cursor;public_counter<=reader_counter;
    state<=PUB_END;
   end
   else public_index<=public_index+1;
  end
  PUB_END:state<=pubret;
  SAMPLE_INIT:begin
   occupied<=0;sample_i<=0;sample_attempt<=0;
   for(a=0;a<7;a=a+1)sample_support_table[a]<=support(sample_support,a);
   state<=SAMPLE_POS1;
  end
  SAMPLE_ZERO:begin
   if(sample_i==sample_size)begin sample_i<=0;sample_attempt<=0;state<=SAMPLE_POS1;end
   else swrite(sample_base+sample_i,0,69);
  end
  69:begin sample_i<=sample_i+1;state<=SAMPLE_ZERO;end
  SAMPLE_POS1:begin
   if(reader_cursor<=STREAM_BYTES-2)begin
    sample_mod_input<={cache[reader_next_byte],cache[reader_cursor[7:0]]};
    sample_mod_divisor<=sample_size;sample_mod_remainder<=0;sample_mod_round<=0;
    reader_cursor<=reader_cursor+2;sample_attempt<=sample_attempt+1;state<=SAMPLE_MOD;
   end else getbyte(SAMPLE_POS2);
  end
  SAMPLE_POS2:begin sample_position[7:0]<=rb;getbyte(SAMPLE_POS3);end
  SAMPLE_POS3:begin
   sample_mod_input<={rb,sample_position[7:0]};
   sample_mod_divisor<=sample_size;sample_mod_remainder<=0;sample_mod_round<=0;
   sample_attempt<=sample_attempt+1;state<=SAMPLE_MOD;
  end
  SAMPLE_MOD:begin
   sample_mod_input<=sample_mod_input_next;sample_mod_remainder<=sample_mod_remainder_next;
   if(sample_mod_round==3'd7)begin sample_pos<=sample_mod_remainder_next;state<=SAMPLE_PLACE;end
   else sample_mod_round<=sample_mod_round+1'b1;
  end
  SAMPLE_PLACE:begin
   if(occupied[sample_pos]||(sample_force&&sample_pos==sample_size-1))begin
    if(sample_attempt==4096)begin status<=-7;idx<=0;state<=ERROR_CLEAR;end
    else state<=SAMPLE_POS1;
   end else begin
    occupied[sample_pos]<=1;swrite(sample_base+sample_pos,{31'b0,{86'b0,sample_support_table[sample_i[2:0]]}},59);
   end
  end
  59:begin
   sample_attempt<=0;
   if(sample_i+1==sample_rank)begin sample_i<=0;sample_combo_occupied<=occupied[0];state<=SAMPLE_COMBO;end
   else begin sample_i<=sample_i+1;state<=SAMPLE_POS1;end
  end
  SAMPLE_COMBO:begin
   if(sample_i==sample_size)begin
    if(sample_force)swrite(sample_base+sample_size-1,128'b1,samret);else state<=samret;
   end else if(sample_combo_occupied||(sample_force&&sample_i==sample_size-1))begin sample_i<=sample_i+1;sample_combo_occupied<=sample_next_occupied;end
   else if(reader_cursor<STREAM_BYTES)begin
    sample_value=0;
    for(a=0;a<7;a=a+1)if(a<sample_rank&&cache[reader_cursor[7:0]][a])sample_value=sample_value^{86'b0,sample_support_table[a]};
    reader_cursor<=reader_cursor+1;sample_i<=sample_i+1;sample_combo_occupied<=sample_next_occupied;
    swrite(sample_base+sample_i,{31'b0,sample_value},SAMPLE_COMBO);
   end else getbyte(SAMPLE_COMBO_GOT);
  end
  SAMPLE_COMBO_GOT:begin
   sample_value=0;
   for(a=0;a<7;a=a+1)if(a<sample_rank&&rb[a])sample_value=sample_value^{86'b0,sample_support_table[a]};
   swrite(sample_base+sample_i,{31'b0,sample_value},SAMPLE_NEXT);
  end
  SAMPLE_NEXT:begin sample_i<=sample_i+1;sample_combo_occupied<=sample_next_occupied;state<=SAMPLE_COMBO;end
  MUL:begin
   mul_a<=mul_na;mul_b<=mul_nb;mul_acc<=mul_nacc;mul_block<=mul_block+1'b1;
   mul_stop_q<=(({1'b0,mul_block}+5'd1)>={1'b0,mul_last_block})||(mul_b[96:16]==0);
   if(mul_stop_q)begin mul_result<=mul_nacc;state<=mulret;end
  end
  MAT_INIT:begin mi<=0;mj<=0;mk<=0;acc<=0;mat_a_row<=ma;mat_a_ptr<=ma;mat_b_ptr<=mb;mat_o_ptr<=mo;state<=MAT_A;end
  MAT_A:sread(mat_a_ptr,MAT_B);
  MAT_B:begin av<=sr[96:0];sread(mat_b_ptr,MAT_PRODUCT);end
  MAT_PRODUCT:multiply(av,sr[96:0],MAT_ACC);
  MAT_ACC:begin
   acc<=acc^mul_result;
   if(mk+1==mcols)state<=MAT_WRITE;
   else begin mk<=mk+1;mat_a_ptr<=mat_a_ptr+1'b1;mat_b_ptr<=mat_b_ptr+mbcols;state<=MAT_A;end
  end
  MAT_WRITE:swrite(mat_o_ptr,{31'b0,acc},78);
  78:begin
   mk<=0;acc<=0;
   if(mj+1<mbcols)begin mj<=mj+1;mat_a_ptr<=mat_a_row;mat_b_ptr<=mb+mj+1'b1;mat_o_ptr<=mat_o_ptr+1'b1;state<=MAT_A;end
   else if(mi+1<mrows)begin mi<=mi+1;mj<=0;mat_a_row<=mat_a_row+mcols;mat_a_ptr<=mat_a_row+mcols;mat_b_ptr<=mb;mat_o_ptr<=mat_o_ptr+1'b1;state<=MAT_A;end
   else state<=matret;
  end
  ADD_INIT:if(add_i==add_size)state<=addret;else begin
   scalar_batch_add<=1;scalar_batch_return<=ADD_A;
   scalar_batch_addr_a<=add_a+add_i;scalar_batch_addr_b<=add_b+add_i;
   scalar_port_addr<=add_a+add_i;
   scalar_batch_total<=add_size-add_i>=4 ? 4'd8 : ((add_size-add_i)<<1);
   scalar_batch_issued<=0;scalar_batch_received<=0;scalar_batch_used<=0;state<=332;
  end
  ADD_A:swrite(add_out+add_i,{31'b0,scalar_batch_data[scalar_batch_used[2:0]]^
                           scalar_batch_data[scalar_batch_used[2:0]+3'd1]},ADD_W);
  ADD_B:state<=ADD_A;
  ADD_W:begin
   add_i<=add_i+1;scalar_batch_used<=scalar_batch_used+2;
   state<=scalar_batch_used+2<scalar_batch_total ? ADD_A : ADD_INIT;
  end
  332:if(field_ready && scalar_batch_issued<scalar_batch_total)begin
   scalar_batch_issued<=scalar_batch_issued+1'b1;
   // Prepare the next ordered request on this actual acceptance edge.
   // Unaccepted requests leave both the physical address and pointers stable.
   if(scalar_batch_add)begin
    if(scalar_batch_issued[0])begin
     scalar_batch_addr_b<=scalar_batch_addr_b+1'b1;
     scalar_port_addr<=scalar_batch_addr_a;
    end else begin
     scalar_batch_addr_a<=scalar_batch_addr_a+1'b1;
     scalar_port_addr<=scalar_batch_addr_b;
    end
   end else begin
    scalar_batch_addr_a<=scalar_batch_addr_a+1'b1;
    scalar_port_addr<=scalar_batch_addr_a+1'b1;
   end
   if(scalar_batch_issued+1'b1==scalar_batch_total)state<=333;
  end
  333:if(scalar_batch_received==scalar_batch_total && field_idle)state<=scalar_batch_return;
  DECODE_END:begin
   // Legal serialized objects must have zero unused low bits.
   if(de_dest==0&&(de_base==X||de_base==S)&&de_cursor[2:0]!=0)objread((de_cursor-19'd1)>>3,87);
   else state<=deret;
  end
  87:begin
   if((ob&((1<<(4'd8-{1'b0,de_cursor[2:0]}))-1))!=0)begin
    if(is_decrypt)begin pke_status<=-3;decoder_status<=-3;for(a=0;a<6;a=a+1)msgfield[a]<=0;state<=DEC_MESSAGE;end
    else begin status<=-3;idx<=0;state<=ERROR_CLEAR;end
   end else state<=deret;
  end
  KG_SEED:begin
   if(idx==seedbytes)begin idx<=0;state<=KG_PUBLIC;end
   else begin seed[idx]<=random_bytes[idx];objwrite(idx,random_bytes[idx],KG_SEED_WRITE);end
  end
  KG_SEED_WRITE:objwrite(pkbase+idx,random_bytes[idx],113);
  113:begin idx<=idx+1;state<=KG_SEED;end
  KG_PUBLIC:publiccall(KG_SAMPLE_X);
  KG_SAMPLE_X:begin
   context_valid[1]<=0;reader_cursor<=STREAM_BYTES;reader_counter<=1;reader_kind<=1;
   sample_first_rank<=xrank;sample_inter<=xyint;
   samplecall(X,n*n1,xrank,0,0,KG_SAMPLE_Y);
  end
  KG_SAMPLE_Y:samplecall(Y,n*n1,yrank,1,1,KG_MAT);
  KG_MAT:hstream(0,KG_SUM);
  KG_SUM:addcall(S,Y,S,n*n1,KG_ENCX);
  KG_ENCX:encodecall(X,n*n1,seedbytes,0,0,KG_ENCS);
  KG_ENCS:encodecall(S,n*n1,pkbase+seedbytes,0,0,KG_XI);
  KG_XI:begin idx<=0;state<=114;end
  114:begin
   if(idx==64)state<=FINISH;
   else objwrite(2*pkbytes+idx,random_bytes[2*seedbytes+idx],115);
  end
  115:begin idx<=idx+1;state<=114;end
  LOAD_SEED:begin idx<=0;state<=123;end
  123:if(idx==seedbytes)state<=seedret;else objread(seed_source+idx,LOAD_SEED_GOT);
  LOAD_SEED_GOT:begin seed[idx]<=ob;idx<=idx+1;state<=123;end
  ID_START:begin
   if(op==1)begin
    for(a=0;a<73;a=a+1)if(a<msgbytes)begin
     if(a==msgbytes-1&&(k*m)%8!=0)message[a]<=random_bytes[a]&(8'hff<<(8-(k*m)%8));
     else message[a]<=random_bytes[a];
    end
    for(a=0;a<16;a=a+1)salt[a]<=random_bytes[msgbytes+a];
    hashcall(3,ID_DONE);
   end else begin idx<=0;state<=124;end
  end
  124:if(idx==16)hashcall(3,ID_DONE);else objread(ctbase+corebytes+idx,129);
  129:begin salt[idx]<=ob;idx<=idx+1;state<=124;end
  ID_DONE:begin for(a=0;a<32;a=a+1)gsecret[a]<=hash_result[a];state<=G_START;end
  G_START:hashcall(4,G_DONE);
  G_DONE:begin
   for(a=0;a<64;a=a+1)gsecret[a]<=hash_result[a];
   seed_source<=pkbase;seedret<=ENC_PUBLIC;state<=LOAD_SEED;
  end
  ENC_PUBLIC:begin is_decrypt<=0;publiccall(ENC_LOADS);end
  ENC_LOADS:decodecall(S,n*n1,pkbase+seedbytes,0,0,171);
  171:decodecall(0,k,0,0,1,ENC_SAMPLE_R2);
  ENC_SAMPLE_R2:begin
   context_valid[2]<=0;reader_cursor<=STREAM_BYTES;reader_counter<=1;reader_kind<=2;
   sample_first_rank<=rrank;sample_inter<=rint;
   samplecall(R2,n2*n,r2rank,1,0,ENC_SAMPLE_R1);
  end
  ENC_SAMPLE_R1:samplecall(R1,n2*n,rrank,0,0,ENC_SAMPLE_E);
  ENC_SAMPLE_E:samplecall(E,n2*n1,rrank,0,0,ENC_MAT1);
  ENC_MAT1:hstream(0,ENC_ADD1);
  ENC_ADD1:addcall(C1,R1,C1,n2*n,ENC_MAT2);
  ENC_MAT2:hstream(1,ENC_ADD2);
  ENC_ADD2:addcall(C2,E,C2,n2*n1,MG_INIT);
  MG_INIT:begin mg_i<=0;state<=MG_G;end
  MG_G:if(mg_i==np)state<=ENC_PACK;else state<=MG_GOT;
  MG_GOT:begin mg_power<=g_rd[96:0];mg_j<=0;mg_acc<=0;state<=MG_COEF;end
  MG_COEF:multiply(mg_power,msgfield[mg_j],MG_ACC);
  MG_ACC:begin
   mg_acc<=mg_acc^mul_result;
   if(mg_j+1==k)state<=MG_WRITE;else multiply(mg_power,mg_power,MG_SQ);
  end
  MG_SQ:begin mg_power<=mul_result;mg_j<=mg_j+1;state<=MG_COEF;end
  MG_WRITE:sread(C2+mg_i,MG_DONE);
  MG_DONE:swrite(C2+mg_i,{31'b0,sr[96:0]^mg_acc},159);
  159:begin mg_i<=mg_i+1;state<=MG_G;end
  ENC_PACK:encodecall(C1,n2*n,0,0,1,ENC_PACK2);
  ENC_PACK2:encodecall(C2,n2*n1,0,ct_c1_bits,1,ENC_FINISH);
  ENC_FINISH:begin idx<=0;ct_equal<=pke_status==0;state<=321;end
  ENC_SALT:if(idx==16)begin idx<=0;state<=ENC_SELECT;end else objwrite(ctbase+corebytes+idx,salt[idx],175);
  175:begin idx<=idx+1;state<=ENC_SALT;end
  ENC_SELECT:begin
   if(idx==64)begin if(op==2&&!ct_equal)status<=-1;state<=KDF_START;end
   else if(op==2&&!ct_equal)objread(2*pkbytes+idx,176);
   else begin idx<=idx+1;end
  end
  176:begin gsecret[idx]<=ob;idx<=idx+1;state<=ENC_SELECT;end
  KDF_START:hashcall(5,KDF_DONE);
  KDF_DONE:begin idx<=0;state<=SS_WRITE;end
  SS_WRITE:if(idx==ssbytes)state<=FINISH;else objwrite(ssbase+idx,hash_result[idx[5:0]],177);
  177:begin idx<=idx+1;state<=SS_WRITE;end
  DEC_PUBLIC:begin is_decrypt<=1;publiccall(DEC_LOADX);end
  DEC_LOADX:begin x_narrow<=1;decodecall(X,n*n1,seedbytes,0,0,DEC_LOADC);end
  DEC_LOADC:decodecall(C1,n*n2,ctbase,0,0,DEC_LOADC2);
  DEC_LOADC2:decodecall(C2,n1*n2,ctbase,ct_c1_bits,0,178);
  178:begin
   if(ct_padding_bits!=0)objread(ctbase+corebytes-1,179);else state<=DEC_MAT;
  end
  179:begin
   if((ob&((8'd1<<ct_padding_bits)-8'd1))!=0)begin pke_status<=-3;decoder_status<=-3;state<=DEC_MESSAGE;end
   else state<=DEC_MAT;
  end
  DEC_MAT:if(x_narrow)hstream(2,DEC_WORD);else matcall(C1,X,C2+256,n2,n,n1,DEC_WORD);
  DEC_WORD:addcall(C2,C2+256,C2,n1*n2,192);
  192:begin idx<=0;state<=193;end
  193:if(idx==n1*n2)state<=DEC_RUN;else sread(C2+idx,DEC_WORD_GOT);
  DEC_WORD_GOT:state<=DEC_COPYWORD;
  DEC_COPYWORD:begin idx<=idx+1;state<=193;end
  DEC_RUN:state<=DEC_WAIT;
  DEC_WAIT:if(dec_done)begin
   pke_status<=dec_status;decoder_status<=dec_status;
   if(dec_status!=0)for(a=0;a<6;a=a+1)begin msgfield[a]<=0;pke_message[a]<=0;end
   state<=DEC_MESSAGE;
  end
  DEC_MESSAGE:begin idx<=0;message_field_index<=0;message_field_bit<=0;state<=DEC_MESSAGE_BYTE;end
  DEC_MESSAGE_BYTE:begin
   if(idx==msgbytes)state<=ID_START;
   else begin
    message[idx]<=message_serialized_byte;
    message_field_index<=message_field_index_next;message_field_bit<=message_field_bit_next[6:0];
    idx<=idx+1;
   end
  end

  // Buffered serializers fetch each field/physical object word once.
  220:begin
   encode_buffer<=0;encode_bits<=(en_obj*8+en_bit)%128;encode_index<=0;en_byte<=((en_obj*8+en_bit)/128)*16;
   scalar_batch_total<=0;scalar_batch_used<=0;
   if((en_obj*8+en_bit)%128==0)state<=221;
   else if(en_dest==0)objread(((en_obj*8+en_bit)/128)*16,226);
   else begin ca<=(en_bit/128)*16;pret<=227;state<=CT_R;end
  end
  226:begin encode_buffer<=reverse_bytes(object_word_capture)>>(128-(en_obj*8+en_bit)%128);state<=221;end
  227:begin encode_buffer<=reverse_bytes(ct_word_capture)>>(128-en_bit%128);state<=221;end
  221:begin
   if(encode_bits>=128 || (encode_index==en_count&&encode_bits!=0))begin
    encoder_data_q<=encode_word;encoder_mask_q<=encode_write_mask;encoder_write_q<=1;state<=335;
   end else if(encode_index<en_count)begin
    if(scalar_batch_used<scalar_batch_total)begin
     sr<={31'b0,scalar_batch_data[scalar_batch_used[2:0]]};
     scalar_batch_used<=scalar_batch_used+1'b1;state<=222;
    end else begin
     scalar_batch_add<=0;scalar_batch_return<=221;scalar_batch_addr_a<=en_base+encode_index;scalar_port_addr<=en_base+encode_index;
     scalar_batch_total<=en_count-encode_index>=8 ? 4'd8 : en_count-encode_index;
     scalar_batch_issued<=0;scalar_batch_received<=0;scalar_batch_used<=0;state<=332;
    end
   end else state<=enret;
  end
  335:begin
   en_byte<=en_byte+16;
   if(encode_bits>=128)begin
    encode_buffer<=encode_buffer&((224'b1<<(encode_bits-128))-1);encode_bits<=encode_bits-128;
    if(encode_index<en_count)begin
    if(scalar_batch_used<scalar_batch_total)begin
     sr<={31'b0,scalar_batch_data[scalar_batch_used[2:0]]};
     scalar_batch_used<=scalar_batch_used+1'b1;state<=222;
    end else begin
     scalar_batch_add<=0;scalar_batch_return<=221;scalar_batch_addr_a<=en_base+encode_index;scalar_port_addr<=en_base+encode_index;
     scalar_batch_total<=en_count-encode_index>=8 ? 4'd8 : en_count-encode_index;
     scalar_batch_issued<=0;scalar_batch_received<=0;scalar_batch_used<=0;state<=332;
    end
    end else if(encode_bits>128)begin
     encoder_data_q<=reverse_bytes(encode_buffer<<(9'd256-{1'b0,encode_bits}));
     encoder_mask_q<=(17'd1<<((({1'b0,encode_bits}-9'd128)+9'd7)>>3))-17'd1;
     encoder_write_q<=1;state<=335;
    end else state<=enret;
   end else begin encode_bits<=0;encode_buffer<=0;state<=enret;end
  end
  222:begin
   case(level)
    0:encode_buffer<=(encode_buffer<<47)|reverse_field(sr[96:0],2'd0);
    1:encode_buffer<=(encode_buffer<<67)|reverse_field(sr[96:0],2'd1);
    2:encode_buffer<=(encode_buffer<<83)|reverse_field(sr[96:0],2'd2);
    3:encode_buffer<=(encode_buffer<<97)|reverse_field(sr[96:0],2'd3);
   endcase
   encode_bits<=encode_bits+m;encode_index<=encode_index+1;state<=221;
  end
  230:begin de_index<=0;de_cursor<=de_dest==1?de_bit:(de_obj*8+de_bit);decode_valid0<=0;decode_valid1<=0;state<=231;end
  231:begin
   if(de_index==de_count)state<=DECODE_END;
   else if(de_dest==1)begin
    de_value=unpack_limit(message_aligned_bits[96:0],level);
    msgfield[de_index]<=de_value;de_index<=de_index+1;de_cursor<=de_cursor+m[6:0];
   end else begin
    a=de_cursor[18:7];
    b=decode_last_bit[18:7];
    if(!decode_valid0||decode_tag0!=a)begin
     if(decode_valid1&&decode_tag1==a)begin decode_cache0<=decode_cache1;decode_tag0<=decode_tag1;decode_valid0<=1;end
     else begin decode_need0<=a;objread(a*16,232);end
    end else if(b!=a&&(!decode_valid1||decode_tag1!=b))begin decode_need1<=b;objread(b*16,233);end
    else begin
     de_value=unpack_limit(decode_aligned_bits[96:0],level);
     if(de_base==X&&(de_value>>10)!=0)x_narrow<=0;swrite(de_base+de_index,{31'b0,de_value},234);
    end
   end
  end
  232:begin decode_cache0<=object_word_capture;decode_tag0<=decode_need0;decode_valid0<=1;state<=231;end
  233:begin decode_cache1<=object_word_capture;decode_tag1<=decode_need1;decode_valid1<=1;state<=231;end
  234:begin de_index<=de_index+1;de_cursor<=de_cursor+m[6:0];state<=231;end
  240:if(!hash_busy&&!bg_inflight && mac_outstanding==0 && field_idle)begin
   mac_outstanding<=0;
   for(a=0;a<STREAM_BYTES;a=a+1)cache[a]<=public_cache[a];
   reader_cursor<=public_cursor;reader_counter<=public_counter;reader_kind<=0;
   public_phase<=1;public_index<=0;h_matrix_index<=0;h_row_index<=0;h_col_index<=0;state<=h_mode==0?PUB_ELEMENT:243;
   if(h_mode==0)begin
    bg_enable<=1;bg_have<=0;bg_inflight<=1;hash_start<=1;
    hash_counter<=public_counter;reader_counter<=public_counter+STREAM_COUNTERS;hash_mode<=2;hash_kind<=0;hash_is_bulk<=1;hash_context<=0;hash_prefix_reuse<=1;
    hash_inbytes<=23+8+seedbytes;hash_outbits<=2048;
   end
  end
  241:if(h_ready)begin
   if(h_mode==0&&public_index+1<n*n)begin
    public_index<=public_index+1;
    if(h_col_index+1==n)begin h_col_index<=0;h_row_index<=h_row_index+1;end else h_col_index<=h_col_index+1;
    state<=PUB_ELEMENT;
   end else state<=242;
  end
  242:if(mac_outstanding==0 || (mac_outstanding==1 && h_done))begin
   if(h_mode==0)begin bg_enable<=0;state<=hstream_ret;end
   else if(h_matrix_index+1==n*n1)state<=hstream_ret;
   else begin
    h_matrix_index<=h_matrix_index+1;
    if(h_col_index+1==n1)begin h_col_index<=0;h_row_index<=h_row_index+1;end else h_col_index<=h_col_index+1;
    state<=243;
   end
  end
  243:sread((h_mode==1?S:X)+h_matrix_index,244);
  244:begin element<=sr[96:0];state<=241;end

  300:begin
   hash_word_is_kdf<=(hash_kind==5);
   hpos<=0;hash_valid0<=0;hash_valid1<=0;state<=301;
   hash_header_words<=hash_kind==3 ? 3'd1 : 3'd5;
   case(level)
    0:begin
     hash_read_a<=hash_kind==3&&op!=1 ? 12'd156 : 12'd0;
     hash_read_b<=hash_kind==3&&op!=1 ? 12'd156 : 12'd0;
     hash_read_last<=hash_kind==3 ? (op==1 ? 12'd156 : 12'd312) : 12'd190;
    end
    1:begin
     hash_read_a<=hash_kind==3&&op!=1 ? 12'd412 : 12'd0;
     hash_read_b<=hash_kind==3&&op!=1 ? 12'd412 : 12'd0;
     hash_read_last<=hash_kind==3 ? (op==1 ? 12'd412 : 12'd824) : 12'd523;
    end
    2:begin
     hash_read_a<=hash_kind==3&&op!=1 ? 12'd759 : 12'd0;
     hash_read_b<=hash_kind==3&&op!=1 ? 12'd760 : 12'd0;
     hash_read_last<=hash_kind==3 ? (op==1 ? 12'd759 : 12'd1518) : 12'd943;
    end
    3:begin
     hash_read_a<=hash_kind==3&&op!=1 ? 12'd1190 : 12'd0;
     hash_read_b<=hash_kind==3&&op!=1 ? 12'd1190 : 12'd0;
     hash_read_last<=hash_kind==3 ? (op==1 ? 12'd1190 : 12'd2380) : 12'd1352;
    end
   endcase
  end
  301:begin
   hash_live_bytes<=hash_live_next;
   if(hpos>=hlen)begin
    hash_inbytes<=hlen;hash_mode<=hash_kind==3?0:2;hash_outbits<=hash_kind==3?256:ssbytes*8;hash_counter<=1;state<=HASH_START;
   end else if(hash_header_words!=0)state<=306;
   else if(!hash_valid0||hash_tag0!=hash_read_a)begin
    if(hash_valid1&&hash_tag1==hash_read_a)begin hash_cache0<=hash_cache1;hash_tag0<=hash_read_a;hash_valid0<=1;end
    else begin
     hash_need0<=hash_read_a;
     if(hash_kind==3)objread({16'd0,hash_read_a,4'd0},302);
     else begin ca<={16'd0,hash_read_a,4'd0};pret<=304;state<=CT_R;end
    end
   end else if(hash_read_b!=hash_read_a&&(!hash_valid1||hash_tag1!=hash_read_b))begin
    hash_need1<=hash_read_b;
    if(hash_kind==3)objread({16'd0,hash_read_b,4'd0},303);
    else begin ca<={16'd0,hash_read_b,4'd0};pret<=305;state<=CT_R;end
   end else state<=306;
  end
  302:begin hash_cache0<=object_word_capture;hash_tag0<=hash_need0;hash_valid0<=1;state<=301;end
  303:begin hash_cache1<=object_word_capture;hash_tag1<=hash_need1;hash_valid1<=1;state<=301;end
  304:begin hash_cache0<=ct_word_capture;hash_tag0<=hash_need0;hash_valid0<=1;state<=301;end
  305:begin hash_cache1<=ct_word_capture;hash_tag1<=hash_need1;hash_valid1<=1;state<=301;end
  306:begin
   hash_build_word<=hash_word_masked;state<=307;
  end
  307:begin
   hpos<=hpos+16;state<=301;
   if(hash_header_words!=0)hash_header_words<=hash_header_words-1'b1;
   else begin
    hash_read_a<=hash_read_b;
    if(hash_read_b!=hash_read_last)hash_read_b<=hash_read_b+1'b1;
   end
  end

  321:begin
   if(idx>=corebytes)begin idx<=0;state<=op==1?ENC_SALT:ENC_SELECT;end
   else begin ca<=idx;pret<=322;state<=CT_R;end
  end
  322:begin
   copy_word<=ct_word_capture;copy_count<=copy_take;copy_offset<=ctbase[3:0];
   copy_obj_addr<=(ctbase+idx)>>4;copy_obj_next_addr<=((ctbase+idx)>>4)+1;
   copy_first_mask<=((17'd1<<copy_take)-17'd1)<<ctbase[3:0];
   copy_spill_mask<=copy_span>6'd16 ? ((17'd1<<(copy_span-6'd16))-17'd1):16'd0;
   if(op==1)state<=323;else objread(ctbase+idx,326);
  end
  323:if(ctbase%16!=0&&copy_count>16-ctbase%16)state<=324;else state<=325;
  324:state<=325;
  325:begin idx<=idx+16;state<=321;end
  326:begin
   for(a=0;a<16;a=a+1)if(a<copy_count&&a<16-ctbase%16)begin
    if(object_word_capture[(a+ctbase%16)*8+:8]!=copy_word[a*8+:8])ct_equal<=0;
   end
   if(copy_count>16-ctbase%16)objread(((ctbase+idx)/16+1)*16,327);else state<=325;
  end
  327:begin
   for(a=0;a<16;a=a+1)if(a<copy_count&&a>=16-ctbase%16)begin
    if(object_word_capture[(a-16+ctbase%16)*8+:8]!=copy_word[a*8+:8])ct_equal<=0;
   end
   state<=325;
  end
  ERROR_CLEAR:begin
   if(op==0)begin limit<=skbytes;idx<=0;state<=ERROR_WRITE;end
   else if(op==1)begin limit<=ctbytes+ssbytes;idx<=0;state<=ERROR_WRITE;end
   else begin limit<=ssbytes;idx<=0;state<=ERROR_WRITE;end
  end
  ERROR_WRITE:if(idx==limit)state<=FINISH;else objwrite((op==0?0:op==1?ctbase:ssbase)+idx,0,202);
  202:begin idx<=idx+1;state<=ERROR_WRITE;end
  FINISH:if(field_idle&&!hash_busy&&!bg_inflight)begin busy<=0;result_valid<=1;state<=IDLE;end
  default:begin status<=-3;state<=FINISH;end
  endcase
 end
 end
endmodule
