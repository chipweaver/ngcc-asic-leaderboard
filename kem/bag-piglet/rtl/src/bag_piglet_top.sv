// Source-derived sequential BAG-Piglet KEM. All sizeable arrays are real single-port SRAM.
// Context-word + support-sampler composition, with source-proved bounded address datapaths.
// No retry-stream address is narrowed. No software/DPI/KAT table.
module bag_piglet_top (
 input wire clk,rst_n, input wire cmd_valid, output wire cmd_ready,
 input wire [1:0] cmd_op,cmd_param, output reg busy,done,error,
 input wire load_valid, output wire load_ready, input wire [10:0] load_addr,
 input wire [63:0] load_data, input wire [7:0] load_strb,
 input wire rng_valid, output wire rng_ready, input wire [63:0] rng_data,
 input wire [3:0] rng_count, output wire [3:0] rng_need,
 input wire read_en, input wire [10:0] read_addr,
 output reg read_valid, output wire [63:0] read_data
);
localparam integer INIT_VALID = 1000;
localparam integer RESTORE_G_READ = 1001;
localparam integer RESTORE_G_WRITE = 1002;
localparam integer RESTORE_G_NEXT = 1003;
// Support sampler states
localparam integer SAMPLE_CACHE_READ = 1004;
localparam integer SAMPLE_CACHE_GOT = 1005;
localparam integer SAMPLE_MASK_TAKE = 1006;
localparam integer SAMPLE_MASK_SAVE = 1007;
localparam integer GH_H_PREFIX = 1008;

localparam integer FR = 0;
localparam integer FR_WAIT = 1;
localparam integer FW = 2;
localparam integer BR = 3;
localparam integer BR_WAIT = 4;
localparam integer BW = 5;
localparam integer GF = 6;
localparam integer GF_WAIT = 7;
localparam integer XB = 8;
localparam integer XB_RETURN = 9;
localparam integer HASH = 10;
localparam integer HASH_START = 11;
localparam integer HASH_BYTE = 12;
localparam integer HASH_WORD = 13;
localparam integer HASH_WORD_RETURN = 14;
localparam integer HASH_SEND = 15;
localparam integer HASH_WAIT = 16;
localparam integer DERIVE = 17;
localparam integer DERIVE_X = 18;
localparam integer DERIVE_BYTE = 19;
localparam integer PX = 20;
localparam integer PX_X = 21;
localparam integer PX_BYTE = 22;
localparam integer PX_END = 23;
localparam integer RANK = 24;
localparam integer RANK_GET = 25;
localparam integer RANK_ORIGINAL = 26;
localparam integer RANK_REDUCE_INIT = 27;
localparam integer RANK_REDUCE = 28;
localparam integer RANK_XOR = 29;
localparam integer RANK_NEXT = 30;
localparam integer SAMPLE = 31;
localparam integer SAMPLE_ZERO = 32;
localparam integer SAMPLE_ZERO_NEXT = 33;
localparam integer SAMPLE_POS = 34;
localparam integer SAMPLE_POS_GOT = 35;
localparam integer SAMPLE_POS_CHECK = 36;
localparam integer SAMPLE_PLACE = 37;
localparam integer SAMPLE_PLACED = 38;
localparam integer SAMPLE_FILL = 39;
localparam integer SAMPLE_FILL_CHECK = 40;
localparam integer SAMPLE_FILL_INIT = 41;
localparam integer SAMPLE_COMBO = 42;
localparam integer SAMPLE_COMBO_BIT = 43;
localparam integer SAMPLE_COMBO_XOR = 44;
localparam integer SAMPLE_COMBO_NEXT = 45;
localparam integer SAMPLE_SAVE = 46;
localparam integer SAMPLE_FALLBACK = 47;
localparam integer SAMPLE_FILL_NEXT = 48;
localparam integer RING = 49;
localparam integer RING_A = 50;
localparam integer RING_A_LOAD = 51;
localparam integer RING_SUPPORT = 52;
localparam integer RING_SUPPORT_LOAD = 53;
localparam integer RING_MASK = 54;
localparam integer RING_MASK_LOAD = 55;
localparam integer RING_START = 56;
localparam integer RING_WAIT = 57;
localparam integer RING_RESULT = 58;
localparam integer RING_RESULT_WAIT = 59;
localparam integer RING_NEXT_RESULT = 60;
localparam integer VADD = 61;
localparam integer VADD_A = 62;
localparam integer VADD_SAVE = 63;
localparam integer VADD_WRITE = 64;
localparam integer VADD_NEXT = 65;
localparam integer PACK = 66;
localparam integer PACK_READ = 67;
localparam integer PACK_FIELD = 68;
localparam integer PACK_SELECT = 69;
localparam integer PACK_WORD = 70;
localparam integer UNPACK = 71;
localparam integer UNPACK_READ = 72;
localparam integer UNPACK_LOADED = 73;
localparam integer UNPACK_SELECT = 74;
localparam integer UNPACK_FIELD = 75;
localparam integer ENCODE = 76;
localparam integer ENCODE_READ = 77;
localparam integer ENCODE_INIT = 78;
localparam integer ENCODE_MUL = 79;
localparam integer ENCODE_ACC = 80;
localparam integer ENCODE_SQUARE = 81;
localparam integer ENCODE_WRITE = 82;
localparam integer ENCODE_NEXT = 83;
localparam integer IDLE = 84;
localparam integer BEGIN = 85;
localparam integer RNG = 86;
localparam integer MESSAGE_RANDOM = 87;
localparam integer MASTER_READ = 88;
localparam integer MASTER_GOT = 89;
localparam integer MASTER_DERIVE = 90;
localparam integer MASTER_SPLIT = 91;
localparam integer MASTER_SPLIT_loop = 92;
localparam integer PKE_DERIVE = 93;
localparam integer PKE_SPLIT = 94;
localparam integer PKE_SPLIT_loop = 95;
localparam integer PUBLIC_SEED_READ = 96;
localparam integer PUBLIC_SEED_GOT = 97;
localparam integer GH_BEGIN = 98;
localparam integer GH_H_BEGIN = 99;
localparam integer GH_H_GET = 100;
localparam integer GH_H_WRITE = 101;
localparam integer GH_H_NEXT = 102;
localparam integer PRIVATE_BEGIN = 103;
localparam integer PRIVATE_SLOTS = 104;
localparam integer PRIVATE_SLOT = 105;
localparam integer PRIVATE_SLOT_NEXT = 106;
localparam integer KG_RING = 107;
localparam integer KG_ADD = 108;
localparam integer KG_ROW_NEXT = 109;
localparam integer PK_PREFIX = 110;
localparam integer PK_PREFIX_NEXT = 111;
localparam integer KG_PUBLIC_DONE = 112;
localparam integer KG_SECRET = 113;
localparam integer KG_SECRET_NEXT = 114;
localparam integer DECRYPT_U = 115;
localparam integer DECRYPT_U_COPY_BEGIN = 116;
localparam integer DECRYPT_U_COPY_READ = 117;
localparam integer DECRYPT_U_COPY_WRITE = 118;
localparam integer DECRYPT_U_COPY_NEXT = 119;
localparam integer DEC_RING = 120;
localparam integer DEC_ADD = 121;
localparam integer DEC_ROW_NEXT = 122;
localparam integer DECODER_G = 123;
localparam integer DECODER_G_LOAD = 124;
localparam integer DECODER_W = 125;
localparam integer DECODER_W_LOAD = 126;
localparam integer DECODER_START = 127;
localparam integer DECODER_WAIT = 128;
localparam integer DECODER_READ = 129;
localparam integer DECODED_MESSAGE = 130;
localparam integer SALT_READ = 131;
localparam integer SALT_GOT = 132;
localparam integer DERIVE_ID = 133;
localparam integer DERIVE_G = 134;
localparam integer MESSAGE_FIELDS = 135;
localparam integer MESSAGE_FIELD_BIT = 136;
localparam integer COIN_BEGIN = 137;
localparam integer COIN_SLOTS = 138;
localparam integer COIN_SLOT = 139;
localparam integer COIN_SLOT_NEXT = 140;
localparam integer ENCRYPT_RING0 = 141;
localparam integer ENCRYPT_RING1 = 142;
localparam integer ENCRYPT_ADD_RING = 143;
localparam integer ENCRYPT_ADD_ERROR = 144;
localparam integer ENCRYPT_ADD_SAMPLED = 145;
localparam integer ENCRYPT_NEXT = 146;
localparam integer CT_COPY_BEGIN = 147;
localparam integer CT_COPY_READ = 148;
localparam integer CT_COPY_WRITE = 149;
localparam integer CT_COPY_NEXT = 150;
localparam integer CIPHERTEXT_READY = 151;
localparam integer WRITE_SALT = 152;
localparam integer WRITE_SALT_NEXT = 153;
localparam integer COMPARE_INPUT = 154;
localparam integer COMPARE_WORD = 155;
localparam integer SECRET_SELECT = 156;
localparam integer FALLBACK_COPY = 157;
localparam integer SESSION_KEY = 158;
localparam integer SESSION_BYTE = 159;
localparam integer SESSION_WRITE = 160;
localparam integer SESSION_NEXT = 161;
localparam integer COMPLETE = 162;
localparam integer FAIL = 163;
localparam integer CTX_READ = 164;
localparam integer CTX_RETURN = 165;
localparam integer CTX_WRITE = 166;
localparam integer RAW_CTX_WRITE = 167;
localparam integer SEED_READ = 168;
localparam integer SEED_RETURN = 169;
localparam integer DERIVE_NEXT = 170;
localparam integer MASTER_GOT_NEXT = 171;
localparam integer MASTER_SPLIT_WRITE = 172;
localparam integer MASTER_SPLIT_NEXT = 173;
localparam integer PKE_SPLIT_WRITE = 174;
localparam integer PKE_SPLIT_NEXT = 175;
localparam integer PUBLIC_SEED_NEXT = 176;
localparam integer PK_PREFIX_GOT = 177;
localparam integer KG_SECRET_GOT = 178;
localparam integer FALLBACK_WRITE = 179;
localparam integer FALLBACK_NEXT = 180;

reg [1:0] param,operation;
reg [7:0] m,np;
reg [6:0] n,L,ptbytes;
reg [2:0] k,wr1,wr21,wr22,we;
reg [4:0] eb,wt1,wt2;
reg [3:0] wx;
reg [12:0] ctbytes,pkbytes;
reg [9:0] state;reg [1:0] sp;reg [9:0] returns[0:2];
reg [5:0] ci;
reg [12:0] idx;
reg [7:0] bitidx;
reg [6:0] raw_count,raw_total;
reg [2:0] slot;
// Context bytes occupy existing input_validity SRAM rows1040..1551.
// The nonrecursive byte helpers do not consume the general three-entry stack.
reg [8:0] ctx_addr;
reg [7:0] ctx_wbyte,ctx_rbyte;
reg [9:0] ctx_return;
reg [63:0] raw_hold_data;
reg [3:0] raw_hold_count;
reg [2:0] raw_hold_index;
reg [5:0] raw_hold_base;
// Exactly one64-byte seed cache. Only its first L bytes are valid after fill.
reg [511:0] seed_cache;
reg seed_cache_valid;
reg [2:0] seed_cache_kind;
reg [1:0] seed_cache_param;
reg [8:0] seed_cache_base;
reg [5:0] seed_fill_index;
reg [7:0] message[0:67]; reg [7:0] raw[0:83]; reg [7:0] salt[0:15];
reg [130:0] msgfield[0:3];
reg [543:0] compact_raw,compact_message;
always @* begin
 compact_raw=0;compact_message=0;
 case(param)
 0:begin
  compact_raw={403'b0,{raw[17][6:0],raw[16],raw[15],raw[14],raw[13],raw[12]},{raw[11][6:0],raw[10],raw[9],raw[8],raw[7],raw[6]},{raw[5][6:0],raw[4],raw[3],raw[2],raw[1],raw[0]}};
  compact_message={403'b0,msgfield[2][46:0],msgfield[1][46:0],msgfield[0][46:0]};
 end
 1:begin
  compact_raw={228'b0,{raw[39][6:0],raw[38],raw[37],raw[36],raw[35],raw[34],raw[33],raw[32],raw[31],raw[30]},{raw[29][6:0],raw[28],raw[27],raw[26],raw[25],raw[24],raw[23],raw[22],raw[21],raw[20]},{raw[19][6:0],raw[18],raw[17],raw[16],raw[15],raw[14],raw[13],raw[12],raw[11],raw[10]},{raw[9][6:0],raw[8],raw[7],raw[6],raw[5],raw[4],raw[3],raw[2],raw[1],raw[0]}};
  compact_message={228'b0,msgfield[3][78:0],msgfield[2][78:0],msgfield[1][78:0],msgfield[0][78:0]};
 end
 2:begin
  compact_raw={132'b0,{raw[51][6:0],raw[50],raw[49],raw[48],raw[47],raw[46],raw[45],raw[44],raw[43],raw[42],raw[41],raw[40],raw[39]},{raw[38][6:0],raw[37],raw[36],raw[35],raw[34],raw[33],raw[32],raw[31],raw[30],raw[29],raw[28],raw[27],raw[26]},{raw[25][6:0],raw[24],raw[23],raw[22],raw[21],raw[20],raw[19],raw[18],raw[17],raw[16],raw[15],raw[14],raw[13]},{raw[12][6:0],raw[11],raw[10],raw[9],raw[8],raw[7],raw[6],raw[5],raw[4],raw[3],raw[2],raw[1],raw[0]}};
  compact_message={132'b0,msgfield[3][102:0],msgfield[2][102:0],msgfield[1][102:0],msgfield[0][102:0]};
 end
 3:begin
  compact_raw={20'b0,{raw[67][2:0],raw[66],raw[65],raw[64],raw[63],raw[62],raw[61],raw[60],raw[59],raw[58],raw[57],raw[56],raw[55],raw[54],raw[53],raw[52],raw[51]},{raw[50][2:0],raw[49],raw[48],raw[47],raw[46],raw[45],raw[44],raw[43],raw[42],raw[41],raw[40],raw[39],raw[38],raw[37],raw[36],raw[35],raw[34]},{raw[33][2:0],raw[32],raw[31],raw[30],raw[29],raw[28],raw[27],raw[26],raw[25],raw[24],raw[23],raw[22],raw[21],raw[20],raw[19],raw[18],raw[17]},{raw[16][2:0],raw[15],raw[14],raw[13],raw[12],raw[11],raw[10],raw[9],raw[8],raw[7],raw[6],raw[5],raw[4],raw[3],raw[2],raw[1],raw[0]}};
  compact_message={20'b0,msgfield[3][130:0],msgfield[2][130:0],msgfield[1][130:0],msgfield[0][130:0]};
 end
 endcase
end
reg ien,iwe,oen,owe,fen,fwe;
reg [10:0] ia,oa;reg [10:0] fa;reg flat_cipher;
reg [63:0] iw,ow;reg [7:0] imask,omask;
reg [143:0] fwdata;
wire [63:0] ir,orr;wire [143:0] frr;
wire dmem_en,dmem_we;wire [10:0] dmem_addr;wire [143:0] dmem_wdata;
wire [10:0] dphysical=dmem_addr;
reg [1:0] gf_owner;
wire decoder_field_owner=(gf_owner==2 || state==DECODER_G_LOAD || state==DECODER_W_LOAD);
wire field_en=fen||dmem_en;
wire field_we=decoder_field_owner?dmem_we:fwe;
wire [10:0] field_addr=decoder_field_owner?dphysical:fa;
wire [143:0] field_wdata=decoder_field_owner?dmem_wdata:fwdata;

wire [5:0] ring_req,ring_ready,ring_valid,ring_take,dec_req,dec_ready,dec_valid,dec_take;
wire [11:0] ring_op,dec_op;wire [785:0] ring_a_bus,ring_b_bus,dec_a_bus,dec_b_bus;
reg [5:0] bank_req,bank_take;wire [5:0] bank_ready,bank_valid;
reg [11:0] bank_op;reg [785:0] bank_a,bank_b;wire [785:0] bank_result;
bag_kem_object_mem u_input (
 .clk(clk),.en(ien),.we(iwe),.addr(ia),.wdata(iw),.wmask(imask),.rdata(ir));
bag_kem_object_mem u_output (
 .clk(clk),.en(oen),.we(owe),.addr(oa),.wdata(ow),.wmask(omask),.rdata(orr));
bag_sram_sp #(.WIDTH(144),.DEPTH(2048),.AW(11),.MASK_W(1)) u_fields (
 .clk(clk),.en(field_en),.we(field_we),.addr(field_addr),.wdata(field_wdata),.wmask(1'b1),.rdata(frr));
assign read_data=orr;
assign cmd_ready=rst_n && !busy && state==IDLE && cmd_op!=3;
assign load_ready=rst_n && !busy && state==IDLE && !cmd_valid;
assign rng_need=(!rst_n || state!=RNG)?0:((raw_total-raw_count>8)?8:raw_total-raw_count);
assign rng_ready=rst_n && state==RNG && rng_count>=1 && rng_count<=rng_need;
reg [13:0] baddr;reg bmem;reg [7:0] bval;
reg [12:0] faddr;reg [130:0] fval;reg [7:0] fmask;
reg greq;wire gready,gresp;reg gaccept;reg [1:0] gop;reg [130:0] ga,gb;wire [130:0] gout;reg [130:0] gv;
// Scalar GF requests use lane0 of the explicitly owned shared bank.
reg hstart,hinvalid,haccept;wire hready,hinready,hvalid;reg [13:0] hlen;reg [3:0] hcount;reg [63:0] hdata;wire [255:0] hdigest;
bag_sm3_stream u_hash(.clk(clk),.rst_n(rst_n),.start(hstart),.ready(hready),.msg_len({2'b0,hlen}),.in_valid(hinvalid),.in_ready(hinready),.in_data(hdata),.in_count(hcount),.out_valid(hvalid),.out_ready(haccept),.digest(hdigest));
reg dload,dstart,dkind;wire dready,dloadready,ddone;reg [7:0] dindex;reg [130:0] ddata;reg [2:0] drindex;wire [130:0] drdata;
bag_decoder_shared u_decoder(.clk(clk),.rst_n(rst_n),.param(param),.load_valid(dload),.load_kind(dkind),.load_index(dindex),.load_data(ddata),.load_ready(dloadready),.start(dstart),.ready(dready),.done(ddone),.result_index(drindex),.result_data(drdata),
 .mem_en(dmem_en),.mem_we(dmem_we),.mem_addr(dmem_addr),.mem_wdata(dmem_wdata),.mem_rdata(frr),
 .ext_req_valid(dec_req),.ext_req_ready(dec_ready),.ext_op(dec_op),.ext_a(dec_a_bus),.ext_b(dec_b_bus),
 .ext_rsp_valid(dec_valid),.ext_rsp_ready(dec_take),.ext_result(bank_result));
reg rload,rstart,rread;wire rrvalid;reg [1:0] rlkind;reg [7:0] rlindex,rrindex;reg [130:0] rldata;wire [130:0] rrdata;wire rloadready,rready,rdone;reg [3:0] r_support;reg [3:0] r_rank;
bag_ring_shared u_ring(.clk(clk),.rst_n(rst_n),.param(param),.load_valid(rload),.load_kind(rlkind),.load_index(rlindex),.load_data(rldata),.load_ready(rloadready),.start(rstart),.ready(rready),.done(rdone),.rank(r_rank),.read_en(rread),.read_index(rrindex),.read_valid(rrvalid),.read_data(rrdata),
 .ext_req_valid(ring_req),.ext_req_ready(ring_ready),.ext_op(ring_op),.ext_a(ring_a_bus),.ext_b(ring_b_bus),
 .ext_rsp_valid(ring_valid),.ext_rsp_ready(ring_take),.ext_result(bank_result));
// XOF byte address and one physically held digest block.
reg [63:0] xa;reg [31:0] hcounter,cache_counter;wire [31:0] xcounter=(xa>>5)+1;wire [7:0] digest_byte_top=8'd255-{xa[4:0],3'b0};reg [2:0] xkind,cache_kind;reg [13:0] hpos,hprefix;reg [12:0] hmemaddr;
reg cache_valid;reg [255:0] cache_digest,hash_result;reg [7:0] xv;
reg [8:0] derive_dst;reg [7:0] derive_len;reg [6:0] derive_index;reg [9:0] derive_after;
// Sequential full-rank sampler and explicit pivot SRAM metadata.
reg [7:0] rank_size,rank_count,rank_row;reg [9:0] rank_dest,rank_after;
reg [63:0] rank_base,rank_end;
reg [130:0] piv_valid,rank_value;
// Compact XOF field reader.
reg [63:0] px_bit;reg [4:0] px_byte,px_count;reg [2:0] px_offset;reg [143:0] px_acc;reg [130:0] px_value;
// Vector sampler; positional and linear-combination streams both start at sample_base.
reg [10:0] sample_dest;reg [4:0] sample_support;reg [3:0] sample_weight;
reg [6:0] sample_pos,sample_i,sample_combo;reg [2:0] sample_placed;
reg [63:0] sample_base,sample_cursor;

// One original support subset, not echelon rows. Valid only in this SAMPLE call.
reg [130:0] sample_support_cache[0:7];
reg [127:0] sample_occupied;
reg [2:0] sample_cache_index,sample_fill_basis;reg [3:0] sample_partial_count;
reg [7:0] sample_partial_mask;
// Passive collision event qualification; no external interface change.
wire [8:0] sample_position_initial={1'b0,xv};
wire [8:0] sample_position_four_n={n,2'b0};
wire [8:0] sample_position_two_n={1'b0,n,1'b0};
wire [8:0] sample_position_one_n={2'b0,n};
wire [8:0] sample_position_rem4=sample_position_initial>=sample_position_four_n?
 sample_position_initial-sample_position_four_n:sample_position_initial;
wire [8:0] sample_position_rem2=sample_position_rem4>=sample_position_two_n?
 sample_position_rem4-sample_position_two_n:sample_position_rem4;
wire [8:0] sample_position_rem1=sample_position_rem2>=sample_position_one_n?
 sample_position_rem2-sample_position_one_n:sample_position_rem2;
wire sample_position_taken=rst_n && state==SAMPLE_POS_CHECK && sample_occupied[sample_pos];
wire [5:0] sample_digest_left=6'd32-{1'b0,xa[4:0]};
wire [3:0] sample_bits_needed=sample_weight[3:0]-sample_partial_count;
wire [3:0] sample_take=(sample_digest_left<{2'b0,sample_bits_needed})?
 sample_digest_left[3:0]:sample_bits_needed;
wire [31:0] sample_digest_lsb;
genvar sample_byte_lane;
generate for(sample_byte_lane=0;sample_byte_lane<32;sample_byte_lane=sample_byte_lane+1)begin: sample_lsb_map
 assign sample_digest_lsb[sample_byte_lane]=cache_digest[248-8*sample_byte_lane];
end endgenerate
wire [7:0] sample_lsb_take=(sample_digest_lsb>>xa[4:0]) & (8'hff>>(4'd8-sample_take));
wire [2:0] sample_basis_index=sample_fill_basis[2:0];
wire [9:0] sample_combo_offset=sample_combo[6:0]*sample_weight[3:0];
wire [7:0] sample_basis_mask=8'b1<<sample_basis_index;
wire [7:0] sample_combined_mask=sample_partial_mask^sample_basis_mask;
wire [130:0] sample_term[0:7];
genvar sample_support_lane;
generate for(sample_support_lane=0;sample_support_lane<8;sample_support_lane=sample_support_lane+1)begin: sample_parallel_xor
 assign sample_term[sample_support_lane]=sample_support_cache[sample_support_lane]&{131{sample_combined_mask[sample_support_lane]}};
end endgenerate
wire [130:0] sample_parallel_value=((sample_term[0]^sample_term[1])^(sample_term[2]^sample_term[3]))^
 ((sample_term[4]^sample_term[5])^(sample_term[6]^sample_term[7]));

// Ring convolution followed by descending sparse polynomial reduction.
reg [11:0] ra_base,rd_base;reg [10:0] rb_base;reg [6:0] ri;
reg [11:0] vabase,vbbase,vdbase;reg [6:0] vlen,vi;reg [130:0] vx;
// Compact packing and parsing against byte memories.
reg [11:0] pack_base;reg [8:0] pack_count,pack_i;reg [6:0] pack_bytebase;reg pack_mem;reg [13:0] pack_cursor;
reg [198:0] pack_reservoir;reg [7:0] pack_bits;reg [3:0] pack_take;reg [12:0] pack_remaining;
reg [7:0] enc_j;reg [1:0] enc_i;reg [130:0] enc_power,enc_value;
reg mulstage,mulrow;reg different;
// All local products are explicitly bounded BEFORE the64-bit stream-prefix add.
wire [7:0] two_n={n,1'b0};
wire [8:0] four_n={n,2'b0};
wire [7:0] vector_row_offset=mulrow?{1'b0,n}:8'd0;
wire [11:0] private_stride=param==0?12'd314:param==1?12'd874:param==2?12'd1499:12'd2204;
wire [11:0] coin_stride=param==0?12'd312:param==1?12'd866:param==2?12'd1489:12'd2192;
wire [2:0] delayed_slot={1'b0,mulstage,mulrow};
wire [14:0] private_slot_offset=private_stride*slot;
wire [14:0] coin_slot_offset=coin_stride*slot;
wire [14:0] delayed_slot_offset=coin_stride*delayed_slot;
wire [4:0] private_support_offset=slot==0?5'd0:slot==1?{1'b0,wx}:{wx,1'b0};
wire [7:0] px_extent_bits={5'b0,px_bit[2:0]}+m+8'd7;
wire [14:0] rank_candidate_bits=rank_size*m;
wire [11:0] rank_chunk_bytes=rank_candidate_bits[14:3]+12'd1;
wire [14:0] rank_row_bit_offset=rank_row*m;
wire [15:0] pack_total_bits=pack_count*m;
wire [15:0] pack_rounded_bits=pack_total_bits+16'd7;
wire [9:0] message_element_offset=m*idx[1:0];
wire [9:0] message_bit_address=message_element_offset+{2'b0,bitidx};
wire [10:0] sample_mask_byte_offset={1'b0,sample_combo_offset}+{7'b0,sample_partial_count};
// Virtual field lifetimes share an actual2048-word macro.
function [10:0] physical_field;
 input [12:0] address;
 reg [12:0] mapped;
 begin
 if(address>=13'd4096)mapped=address-13'd4096;
 else if(flat_cipher && address>=13'd2304+{5'b0,two_n} && address<13'd2304+{4'b0,four_n})
  mapped=13'd904+address-13'd2304-{5'b0,two_n};
 else if(address<13'd256)mapped=address;
 else if(address<13'd512)mapped=13'd130+address-13'd256;
 else if(address<13'd768)mapped=13'd380+address-13'd512;
 else if(address<13'd896)mapped=13'd630+address-13'd768;
 else if(address<13'd1024)mapped=13'd755+address-13'd896;
 else if(address<13'd1536)mapped=13'd779+address-13'd1024;
 else if(address<13'd2048)mapped=13'd904+address-13'd1536;
 else if(address<13'd2304)mapped=13'd1416+address-13'd2048;
 else if(address<13'd2560)mapped=13'd1666+address-13'd2304;
 else if(address<13'd2816)mapped=13'd1916+address-13'd2560;
 else mapped=13'd1666+address-13'd2816;
 physical_field=mapped[10:0];
 end
endfunction
// A HASH cache miss reads L real synchronous SRAM bytes before hash start.
function automatic [8:0] seed_base_for(input [2:0] kind,input [6:0] length);
begin case(kind)
 0:seed_base_for=9'd0;
 1:seed_base_for=9'd64;
 2:seed_base_for=9'd256;
 3:seed_base_for=9'd192;
 4:seed_base_for=9'd384+{2'b0,length};
 6:seed_base_for=9'd320;
 7:seed_base_for=9'd384;
 default:seed_base_for=9'd0;
endcase end endfunction
wire [511:0] context_seed=seed_cache;
reg [2047:0] context_g;
always @* begin
 context_g=0;
 case(param)
 0:context_g={1608'b0,{hcounter[7:0],hcounter[15:8],hcounter[23:16],hcounter[31:24],8'h03,salt[15],salt[14],salt[13],salt[12],salt[11],salt[10],salt[9],salt[8],salt[7],salt[6],salt[5],salt[4],salt[3],salt[2],salt[1],salt[0],message[17],message[16],message[15],message[14],message[13],message[12],message[11],message[10],message[9],message[8],message[7],message[6],message[5],message[4],message[3],message[2],message[1],message[0],seed_cache[127:0]}};
 1:context_g={1304'b0,{hcounter[7:0],hcounter[15:8],hcounter[23:16],hcounter[31:24],8'h03,salt[15],salt[14],salt[13],salt[12],salt[11],salt[10],salt[9],salt[8],salt[7],salt[6],salt[5],salt[4],salt[3],salt[2],salt[1],salt[0],message[39],message[38],message[37],message[36],message[35],message[34],message[33],message[32],message[31],message[30],message[29],message[28],message[27],message[26],message[25],message[24],message[23],message[22],message[21],message[20],message[19],message[18],message[17],message[16],message[15],message[14],message[13],message[12],message[11],message[10],message[9],message[8],message[7],message[6],message[5],message[4],message[3],message[2],message[1],message[0],seed_cache[255:0]}};
 2:context_g={1080'b0,{hcounter[7:0],hcounter[15:8],hcounter[23:16],hcounter[31:24],8'h03,salt[15],salt[14],salt[13],salt[12],salt[11],salt[10],salt[9],salt[8],salt[7],salt[6],salt[5],salt[4],salt[3],salt[2],salt[1],salt[0],message[51],message[50],message[49],message[48],message[47],message[46],message[45],message[44],message[43],message[42],message[41],message[40],message[39],message[38],message[37],message[36],message[35],message[34],message[33],message[32],message[31],message[30],message[29],message[28],message[27],message[26],message[25],message[24],message[23],message[22],message[21],message[20],message[19],message[18],message[17],message[16],message[15],message[14],message[13],message[12],message[11],message[10],message[9],message[8],message[7],message[6],message[5],message[4],message[3],message[2],message[1],message[0],seed_cache[383:0]}};
 3:context_g={840'b0,{hcounter[7:0],hcounter[15:8],hcounter[23:16],hcounter[31:24],8'h03,salt[15],salt[14],salt[13],salt[12],salt[11],salt[10],salt[9],salt[8],salt[7],salt[6],salt[5],salt[4],salt[3],salt[2],salt[1],salt[0],message[65],message[64],message[63],message[62],message[61],message[60],message[59],message[58],message[57],message[56],message[55],message[54],message[53],message[52],message[51],message[50],message[49],message[48],message[47],message[46],message[45],message[44],message[43],message[42],message[41],message[40],message[39],message[38],message[37],message[36],message[35],message[34],message[33],message[32],message[31],message[30],message[29],message[28],message[27],message[26],message[25],message[24],message[23],message[22],message[21],message[20],message[19],message[18],message[17],message[16],message[15],message[14],message[13],message[12],message[11],message[10],message[9],message[8],message[7],message[6],message[5],message[4],message[3],message[2],message[1],message[0],seed_cache[511:0]}};
 endcase
end
wire [11:0] context_h_rowbytes=param==0?12'd290:param==1?12'd838:param==2?12'd1457:12'd2156;
wire context_h_row=(idx[7:0]>={1'b0,n});
wire [7:0] context_h_element=context_h_row?(idx[7:0]-{1'b0,n}):idx[7:0];
reg [12:0] context_h_latched;
wire [12:0] context_h_offset=(context_h_row?{1'b0,context_h_rowbytes}:13'b0)+(context_h_element*eb[4:0]);
function [7:0] leading_one;
 input [130:0] value;
 integer pos;
 begin leading_one=0;for(pos=0;pos<131;pos=pos+1)if(value[pos])leading_one=pos;end
endfunction
function [63:0] byte_mask;
 input [13:0] count;
 begin byte_mask=count>=8?64'hffffffffffffffff:((64'h1<<{count[2:0],3'b0})-64'h1);end
endfunction
integer reset_i;
reg [10:0] validity_init;
wire [7:0] input_word_valid;
wire validity_initializing=(state==INIT_VALID);
// Low metadata and high context clients are mutually exclusive FSM states.
// One physical synchronous1RW port; no array or asynchronous context read exists.
wire metadata_req=rst_n && (validity_initializing || (ien && ia<11'd1040));
wire ctx_port_owner=(state==CTX_READ || state==CTX_WRITE || state==RAW_CTX_WRITE || state==SEED_READ || state==SEED_RETURN);
wire ctx_mem_en=rst_n && ctx_port_owner && (state!=SEED_RETURN || seed_fill_index+1<L);
wire ctx_mem_we=(state==CTX_WRITE || state==RAW_CTX_WRITE);
wire [8:0] ctx_port_addr=state==RAW_CTX_WRITE?({3'b0,raw_hold_base}+{6'b0,raw_hold_index}):
 state==SEED_READ?seed_cache_base:
 state==SEED_RETURN?(seed_cache_base+{3'b0,seed_fill_index}+9'd1):ctx_addr;
wire [7:0] ctx_port_wdata=state==RAW_CTX_WRITE?raw_hold_data[{raw_hold_index,3'b0}+:8]:ctx_wbyte;
wire [9:0] seed_cache_end={1'b0,seed_cache_base}+{3'b0,L};
wire ctx_cache_overlap=seed_cache_valid && {1'b0,ctx_port_addr}>={1'b0,seed_cache_base} &&
 {1'b0,ctx_port_addr}<seed_cache_end;
wire valid_en=ctx_mem_en || metadata_req;
wire valid_we=rst_n && (ctx_port_owner?ctx_mem_we:(validity_initializing || iwe));
wire [10:0] valid_addr=ctx_port_owner?(11'd1040+{2'b0,ctx_port_addr}):(validity_initializing?validity_init:ia);
wire [7:0] valid_wmask=ctx_port_owner?8'hff:(validity_initializing?8'hff:imask);
wire [7:0] valid_wdata=ctx_port_owner?ctx_port_wdata:(validity_initializing?8'h00:8'hff);
// Metadata SRAM is cleared after reset before any command/object write can be
// accepted. This only invalidates old raw input; it computes no KEM material.
bag_sram_sp #(.WIDTH(8),.DEPTH(2048),.AW(11),.MASK_W(8)) input_validity (
 .clk(clk),.en(valid_en),.we(valid_we),.addr(valid_addr),
 .wdata(valid_wdata),.wmask(valid_wmask),.rdata(input_word_valid));
function [130:0] field_mask;
 input [7:0] count;
 begin field_mask=({131{1'b1}}>>(8'd131-count));end
endfunction
function integer ring_tap;
 input [1:0] pp;input integer tt;
 begin
 case(pp)
 0:case(tt) 0:ring_tap=0;1:ring_tap=3;2:ring_tap=4;default:ring_tap=6;endcase
 1:case(tt) 0:ring_tap=0;1:ring_tap=3;2:ring_tap=5;default:ring_tap=6;endcase
 2:case(tt) 0:ring_tap=0;default:ring_tap=15;endcase
 3:case(tt) 0:ring_tap=0;1:ring_tap=5;2:ring_tap=6;default:ring_tap=7;endcase
 endcase
 end
endfunction
assign ring_ready=gf_owner==1?bank_ready:6'b0;
assign ring_valid=gf_owner==1?bank_valid:6'b0;
assign dec_ready=gf_owner==2?bank_ready:6'b0;
assign dec_valid=gf_owner==2?bank_valid:6'b0;
assign gready=gf_owner==0?bank_ready[0]:1'b0;
assign gresp=gf_owner==0?bank_valid[0]:1'b0;
assign gout=bank_result[130:0];
bag_gf_bank gf_bank(.clk(clk),.rst_n(rst_n),.param(param),
 .req_valid(bank_req),.req_ready(bank_ready),.op(bank_op),.a(bank_a),.b(bank_b),
 .rsp_valid(bank_valid),.rsp_ready(bank_take),.result(bank_result));
always @* begin
 bank_req=0;bank_take=0;bank_op=0;bank_a=0;bank_b=0;
 if(gf_owner==1)begin
  bank_req=ring_req;bank_take=ring_take;bank_op=ring_op;bank_a=ring_a_bus;bank_b=ring_b_bus;
 end else if(gf_owner==2)begin
  bank_req=dec_req;bank_take=dec_take;bank_op=dec_op;bank_a=dec_a_bus;bank_b=dec_b_bus;
 end else begin
  bank_req[0]=greq;bank_take[0]=gaccept;bank_op[1:0]=gop;bank_a[130:0]=ga;bank_b[130:0]=gb;
 end
end
always @(posedge clk or negedge rst_n)begin
 if(!rst_n)gf_owner<=0;
 else if(rstart&&rready)gf_owner<=1;
 else if(dstart&&dready)gf_owner<=2;
 else if((gf_owner==1&&rdone)||(gf_owner==2&&ddone))gf_owner<=0;
end
always @* begin
 ien=0;iwe=0;ia=0;iw=0;imask=0;oen=0;owe=0;oa=0;ow=0;omask=0;fen=0;fwe=0;fa=0;fwdata=0;
 greq=0;gaccept=0;hstart=0;hinvalid=0;haccept=0;dload=0;dstart=0;dkind=0;dindex=0;ddata=0;drindex=0;
 rload=0;rstart=0;rread=0;rlkind=0;rlindex=0;rldata=0;rrindex=0;
 if(load_valid && !busy && state==IDLE && !cmd_valid)begin ien=1;iwe=1;ia=load_addr;iw=load_data;imask=load_strb;end
 if(done && !busy && read_en && !cmd_valid)begin oen=1;oa=read_addr;end
 case(state)
FR:begin fen=1; fa=physical_field(faddr); end
FW:begin fen=1; fwe=1; fa=physical_field(faddr); fwdata={5'b0,fmask,fval}; end
BR:begin if(bmem==0) begin ien=1;ia=baddr[13:3];end else begin oen=1;oa=baddr[13:3];end end
BW:begin oen=1;owe=1;oa=baddr[13:3];ow={56'b0,bval}<<(8*(baddr[2:0]));omask=8'b1<<(baddr[2:0]); end
GF:begin greq=1; end
GF_WAIT:begin gaccept=1; end
HASH_START:begin hstart=1; end
HASH_WORD:begin if(xkind==5 && operation==1)begin ien=1;ia=hmemaddr/8;end else begin oen=1;oa=hmemaddr/8;end end
HASH_SEND:begin hinvalid=1; end
HASH_WAIT:begin haccept=1; end
RANK_REDUCE:begin if(rank_value!=0)begin fen=1;fa=physical_field(2816+leading_one(rank_value));if(!piv_valid[leading_one(rank_value)])begin fwe=1;fwdata={13'b0,rank_value};end end end
RING_A_LOAD:begin rload=1;rlkind=0;rlindex=ri;rldata=fval; end
RING_SUPPORT_LOAD:begin rload=1;rlkind=1;rlindex=ri;rldata=fval; end
RING_MASK_LOAD:begin rload=1;rlkind=2;rlindex=ri;rldata={123'b0,fmask}; end
RING_START:begin rstart=1; end
RING_RESULT:begin rread=1;rrindex=ri; end
PACK_WORD:begin oen=1;owe=1;oa=(pack_bytebase+pack_cursor)/8;ow=pack_reservoir[63:0];omask=pack_bits>=64?8'hff:((9'b1<<((pack_bits+7)/8))-1); end
UNPACK_READ:begin if(pack_mem==0)begin ien=1;ia=(pack_bytebase+pack_cursor)/8;end else begin oen=1;oa=(pack_bytebase+pack_cursor)/8;end end
UNPACK_FIELD:begin fen=1;fwe=1;fa=physical_field(pack_base+pack_i);fwdata={13'b0,(pack_reservoir[130:0]&field_mask(m))}; end
DECODER_G_LOAD:begin dload=1;dkind=0;dindex=idx;ddata=fval; end
DECODER_W_LOAD:begin dload=1;dkind=1;dindex=idx;ddata=fval; end
DECODER_START:begin dstart=1; end
DECODER_READ:begin drindex=idx; end
COMPARE_INPUT:begin ien=1;ia=(64+idx)/8;oen=1;oa=idx/8; end
default:begin end
 endcase
 // Inactive payload/address/index values need no reset mux. Actual command,
 // write/read and accept qualifiers still cancel directly on async assertion.
 if(!rst_n)begin
  ien=0;iwe=0;oen=0;owe=0;fen=0;fwe=0;greq=0;gaccept=0;
  hstart=0;hinvalid=0;haccept=0;dload=0;dstart=0;rload=0;rstart=0;rread=0;
 end
end
always @(posedge clk or negedge rst_n)begin
 if(!rst_n)begin
 state<=INIT_VALID;validity_init<=0;context_h_latched<=0;sp<=0;flat_cipher<=0;busy<=0;done<=0;error<=0;read_valid<=0;param<=0;operation<=0;
 m<=47;n<=43;np<=43;k<=3;L<=16;eb<=6;cache_valid<=0;
 raw_total<=0;raw_count<=0;gop<=0;ga<=0;gb<=0;hlen<=0;hdata<=0;hcounter<=0;
 xkind<=0;xa<=0;cache_kind<=0;cache_counter<=0;cache_digest<=0;xv<=0;
 ctx_addr<=0;ctx_wbyte<=0;ctx_rbyte<=0;ctx_return<=IDLE;
 raw_hold_data<=0;raw_hold_count<=0;raw_hold_index<=0;raw_hold_base<=0;
 seed_cache_valid<=0;seed_cache_kind<=0;seed_cache_param<=0;seed_cache_base<=0;seed_fill_index<=0;

 faddr<=0;fval<=0;fmask<=0;baddr<=0;bval<=0;bmem<=0;rank_base<=0;piv_valid<=0;different<=0;
 sample_occupied<=0;sample_cache_index<=0;sample_partial_count<=0;sample_partial_mask<=0;sample_fill_basis<=0;
 for(reset_i=0;reset_i<8;reset_i=reset_i+1)sample_support_cache[reset_i]<=0;

 end else begin

 read_valid<=done && !busy && read_en && !cmd_valid;
 // Invalidate only an actually overwritten cached seed region, not unrelated
 // DERIVE outputs. The digest cache must not bypass an invalidated seed.
 if(ctx_mem_en && ctx_mem_we && ctx_cache_overlap)begin seed_cache_valid<=0;cache_valid<=0;end
 case(state)
CTX_READ:begin state<=CTX_RETURN;end
CTX_RETURN:begin ctx_rbyte<=input_word_valid;state<=ctx_return;end
CTX_WRITE:begin state<=ctx_return;end
RAW_CTX_WRITE:begin
 if(raw_hold_index+1==raw_hold_count)begin
  if(raw_count==raw_total)state<=MASTER_DERIVE;else state<=RNG;
 end else raw_hold_index<=raw_hold_index+1'b1;
end
SEED_READ:begin state<=SEED_RETURN;end
SEED_RETURN:begin
 // The synchronous return belongs to seed_fill_index. At this same edge the
 // port may issue index+1, so after the first read fill sustains one byte/clk.
 seed_cache[{seed_fill_index,3'b0}+:8]<=input_word_valid;
 if(seed_fill_index+1==L)begin seed_cache_valid<=1;state<=HASH_START;end
 else seed_fill_index<=seed_fill_index+1'b1;
end
RESTORE_G_READ:begin
 faddr<=4096+1370+idx;returns[sp]<=RESTORE_G_WRITE;sp<=sp+1;state<=FR;
end
RESTORE_G_WRITE:begin
 faddr<=idx;fmask<=0;returns[sp]<=RESTORE_G_NEXT;sp<=sp+1;state<=FW;
end
RESTORE_G_NEXT:begin
 if(idx+1==np)begin idx<=0;state<=SALT_READ;end
 else begin idx<=idx+1;state<=RESTORE_G_READ;end
end
INIT_VALID:begin
 if(validity_init==1039)state<=IDLE;else validity_init<=validity_init+1'b1;
end
FR:begin
state <= FR_WAIT;
end
FR_WAIT:begin
fval<=frr[130:0]; fmask<=frr[138:131]; state <= returns[sp-1]; sp <= sp-1;
end
FW:begin
state <= returns[sp-1]; sp <= sp-1;
end
BR:begin
state <= BR_WAIT;
end
BR_WAIT:begin
if(bmem==0 && (baddr>=8320 || !input_word_valid[baddr[2:0]]))begin state<=FAIL;error<=1;end else begin bval<=bmem==0 ? (ir>>(8*(baddr[2:0]))) : (orr>>(8*(baddr[2:0]))); state <= returns[sp-1]; sp <= sp-1;end
end
BW:begin
state <= returns[sp-1]; sp <= sp-1;
end
GF:begin
if(gready) state <= GF_WAIT;
end
GF_WAIT:begin
if(gresp) begin gv<=gout; state <= returns[sp-1]; sp <= sp-1; end
end
XB:begin
if(cache_valid && cache_kind==xkind && cache_counter==xcounter) begin xv<=cache_digest[digest_byte_top-:8]; state <= returns[sp-1]; sp <= sp-1; end else begin hcounter<=xcounter; returns[sp] <= XB_RETURN; sp <= sp+1; state <= HASH; end
end
XB_RETURN:begin
cache_valid<=1;cache_kind<=xkind;cache_counter<=hcounter;cache_digest<=hash_result;xv<=hash_result[digest_byte_top-:8]; state <= returns[sp-1]; sp <= sp-1;
end
HASH:begin
hpos<=0; case(xkind) 0:begin hprefix<=L+1;hlen<=L+5;end 1,2,3,4:begin hprefix<=L;hlen<=L+4;end 5:begin hprefix<=pkbytes+1;hlen<=pkbytes+5;end 6:begin hprefix<=L+ptbytes+17;hlen<=L+ptbytes+21;end default:begin hprefix<=L+ctbytes+1;hlen<=L+ctbytes+5;end endcase
 if(xkind==5 || (seed_cache_valid && seed_cache_kind==xkind && seed_cache_param==param && seed_cache_base==seed_base_for(xkind,L)))state<=HASH_START;
 else begin
  seed_cache_valid<=0;seed_cache_kind<=xkind;seed_cache_param<=param;
  seed_cache_base<=seed_base_for(xkind,L);seed_fill_index<=0;state<=SEED_READ;
 end
end
HASH_START:begin
if(hready) state <= HASH_BYTE;
end
HASH_BYTE:begin
if(hpos==hlen)state<=HASH_WAIT;
 else if((xkind==5 && hpos<pkbytes) || (xkind==7 && hpos>=L && hpos<L+ctbytes))begin
 hmemaddr<=xkind==5?hpos:hpos-L;
 if(xkind==5)hcount<=pkbytes-hpos<8?pkbytes-hpos:8;
 else hcount<=L+ctbytes-hpos<8?L+ctbytes-hpos:8;
 state<=HASH_WORD;end
 else begin
  if((xkind<=4 || xkind==7) && hpos<L)begin
   hcount<=8;hdata<=context_seed[{hpos[5:3],6'b0}+:64];
  end else if(xkind==6)begin
   hcount<=hlen-hpos<8?hlen-hpos:8;
   hdata<=context_g[{hpos[7:3],6'b0}+:64];
  end else begin
   hcount<=hlen-hpos;
   case(xkind)
    0:hdata<={24'b0,hcounter[7:0],hcounter[15:8],hcounter[23:16],hcounter[31:24],8'h01};
    5:hdata<={24'b0,hcounter[7:0],hcounter[15:8],hcounter[23:16],hcounter[31:24],8'h02};
    7:hdata<={24'b0,hcounter[7:0],hcounter[15:8],hcounter[23:16],hcounter[31:24],8'h04};
    default:hdata<={32'b0,hcounter[7:0],hcounter[15:8],hcounter[23:16],hcounter[31:24]};
   endcase
  end
  state<=HASH_SEND;
 end
end
HASH_WORD:begin
state <= HASH_WORD_RETURN;
end
HASH_WORD_RETURN:begin
hdata<=xkind==5 && operation==1?ir:orr;
 state<=HASH_SEND;
 if(xkind==5 && operation==1)begin
 for(reset_i=0;reset_i<8;reset_i=reset_i+1)
 if(reset_i<hcount && !input_word_valid[reset_i])begin error<=1;state<=FAIL;end
 end
end
HASH_SEND:begin
if(hinready) begin hpos<=hpos+hcount; state <= HASH_BYTE; end
end
HASH_WAIT:begin
if(hvalid) begin hash_result<=hdigest; state <= returns[sp-1]; sp <= sp-1; end
end
DERIVE:begin
derive_index<=0; state <= DERIVE_X;
end
DERIVE_X:begin
xa <= derive_index; returns[sp] <= DERIVE_BYTE; sp <= sp+1; state <= XB;
end
DERIVE_BYTE:begin
ctx_addr<=derive_dst+{2'b0,derive_index};ctx_wbyte<=xv;ctx_return<=DERIVE_NEXT;state<=CTX_WRITE;
end
DERIVE_NEXT:begin
 if(derive_index+1==derive_len)begin state<=derive_after;end
 else begin derive_index<=derive_index+1;state<=DERIVE_X;end
end
PX:begin
px_acc<=0;px_byte<=0;px_offset<=px_bit[2:0];px_count<=px_extent_bits[7:3]; state <= PX_X;
end
PX_X:begin
xa <= px_bit/8+px_byte; returns[sp] <= PX_BYTE; sp <= sp+1; state <= XB;
end
PX_BYTE:begin
px_acc<=px_acc | ({136'b0,xv}<<({px_byte,3'b0})); if(px_byte+1==px_count) state <= PX_END; else begin px_byte<=px_byte+1;state<=PX_X;end
end
PX_END:begin
px_value<=(px_acc>>px_offset)&field_mask(m); state <= returns[sp-1]; sp <= sp-1;
end
RANK:begin
rank_count<=0;rank_row<=0;piv_valid<=0; state <= RANK_GET;
end
RANK_GET:begin
px_bit<=(rank_base<<3)+{49'b0,rank_row_bit_offset}; returns[sp] <= RANK_ORIGINAL; sp <= sp+1; state <= PX;
end
RANK_ORIGINAL:begin
faddr <= rank_dest+rank_row; fval <= px_value; fmask <= 8'b0; returns[sp] <= RANK_REDUCE_INIT; sp <= sp+1; state <= FW;
end
RANK_REDUCE_INIT:begin
rank_value<=px_value; state <= RANK_REDUCE;
end
RANK_REDUCE:begin
if(rank_value==0)state<=RANK_NEXT;
 else if(piv_valid[leading_one(rank_value)])state<=RANK_XOR;
 else begin piv_valid[leading_one(rank_value)]<=1;rank_count<=rank_count+1;state<=RANK_NEXT;end
end
RANK_XOR:begin
rank_value<=rank_value^frr[130:0]; state <= RANK_REDUCE;
end
RANK_NEXT:begin
if(rank_row+1==rank_size) begin
 if(rank_count==rank_size)begin rank_end<=rank_base+{52'b0,rank_chunk_bytes};state<=rank_after;end
 else begin rank_base<=rank_base+{52'b0,rank_chunk_bytes};state<=RANK;end
 end else begin rank_row<=rank_row+1;state<=RANK_GET;end
end
SAMPLE:begin
sample_i<=0;sample_placed<=0;sample_cursor<=sample_base;sample_combo<=0;
sample_cache_index<=0;sample_occupied<=0;sample_partial_count<=0;sample_partial_mask<=0;sample_fill_basis<=0;
state<=SAMPLE_CACHE_READ;
end
SAMPLE_CACHE_READ:begin
faddr<=896+sample_support+sample_cache_index;returns[sp]<=SAMPLE_CACHE_GOT;sp<=sp+1;state<=FR;
end
SAMPLE_CACHE_GOT:begin
sample_support_cache[sample_cache_index]<=fval;
if(sample_cache_index+1==sample_weight)state<=SAMPLE_POS;
else begin sample_cache_index<=sample_cache_index+1;state<=SAMPLE_CACHE_READ;end
end
SAMPLE_POS:begin
xa<=sample_cursor;returns[sp]<=SAMPLE_POS_GOT;sp<=sp+1;state<=XB;
end
SAMPLE_POS_GOT:begin
sample_cursor<=sample_cursor+1;sample_pos<=sample_position_rem1[6:0];state<=SAMPLE_POS_CHECK;
end
SAMPLE_POS_CHECK:begin
if(sample_position_taken)state<=SAMPLE_POS;
else begin sample_occupied[sample_pos]<=1;state<=SAMPLE_PLACE;end
end
SAMPLE_PLACE:begin
faddr<=sample_dest+sample_pos;fval<=sample_support_cache[sample_placed];fmask<=8'b1<<sample_placed;
returns[sp]<=SAMPLE_PLACED;sp<=sp+1;state<=FW;
end
SAMPLE_PLACED:begin
if(sample_placed+1==sample_weight)begin sample_i<=0;sample_fill_basis<=0;state<=SAMPLE_FILL;end
else begin sample_placed<=sample_placed+1;state<=SAMPLE_POS;end
end
SAMPLE_FILL:begin
if(sample_occupied[sample_i])state<=SAMPLE_FILL_NEXT;
else begin sample_partial_count<=0;sample_partial_mask<=0;state<=SAMPLE_COMBO;end
end
SAMPLE_COMBO:begin
// XB ensures this address's real SM3 digest is resident, including a rewind
// from the position view to the independent combination view of the stream.
xa<=sample_base+{53'b0,sample_mask_byte_offset};
returns[sp]<=SAMPLE_MASK_TAKE;sp<=sp+1;state<=XB;
end
SAMPLE_MASK_TAKE:begin
sample_partial_mask<=sample_partial_mask|(sample_lsb_take<<sample_partial_count);
sample_partial_count<=sample_partial_count+sample_take;
if(sample_partial_count+sample_take==sample_weight)state<=SAMPLE_MASK_SAVE;
else state<=SAMPLE_COMBO;
end
SAMPLE_MASK_SAVE:begin
// Every final coefficient is written once. The explicit value-zero fallback
// also preserves the reference behavior if a selected XOR is zero.
faddr<=sample_dest+sample_i;
fval<=sample_parallel_value==0?sample_support_cache[sample_basis_index]:sample_parallel_value;
fmask<=sample_parallel_value==0?sample_basis_mask:sample_combined_mask;
sample_combo<=sample_combo+1;sample_occupied[sample_i]<=1;
returns[sp]<=SAMPLE_FILL_NEXT;sp<=sp+1;state<=FW;
end
SAMPLE_FILL_NEXT:begin
// Absolute coefficient index modulo weight, including placed/occupied skips.
if(sample_fill_basis+4'd1==sample_weight[3:0])sample_fill_basis<=0;
else sample_fill_basis<=sample_fill_basis+4'd1;
if(sample_i+1==n)begin state<=returns[sp-1];sp<=sp-1;end
else begin sample_i<=sample_i+1;state<=SAMPLE_FILL;end
end
RING:begin
ri<=0; state <= RING_A;
end
RING_A:begin
faddr <= ra_base+ri; returns[sp] <= RING_A_LOAD; sp <= sp+1; state <= FR;
end
RING_A_LOAD:begin
if(rloadready)begin if(ri+1==n)begin ri<=0;state<=RING_SUPPORT;end else begin ri<=ri+1;state<=RING_A;end end
end
RING_SUPPORT:begin
faddr <= 896+r_support+ri; returns[sp] <= RING_SUPPORT_LOAD; sp <= sp+1; state <= FR;
end
RING_SUPPORT_LOAD:begin
if(rloadready)begin if(ri+1==r_rank)begin ri<=0;state<=RING_MASK;end else begin ri<=ri+1;state<=RING_SUPPORT;end end
end
RING_MASK:begin
faddr <= rb_base+ri; returns[sp] <= RING_MASK_LOAD; sp <= sp+1; state <= FR;
end
RING_MASK_LOAD:begin
if(rloadready)begin if(ri+1==n)begin state<=RING_START;end else begin ri<=ri+1;state<=RING_MASK;end end
end
RING_START:begin
if(rready)state<=RING_WAIT;
end
RING_WAIT:begin
if(rdone)begin ri<=0;state<=RING_RESULT;end
end
RING_RESULT:begin
state <= RING_RESULT_WAIT;
end
RING_RESULT_WAIT:begin
if(rrvalid)begin faddr<=rd_base+ri;fval<=rrdata;fmask<=0; returns[sp] <= RING_NEXT_RESULT; sp <= sp+1; state <= FW;end
end
RING_NEXT_RESULT:begin
if(ri+1==n)begin state <= returns[sp-1]; sp <= sp-1;end else begin ri<=ri+1;state<=RING_RESULT;end
end
VADD:begin
vi<=0; state <= VADD_A;
end
VADD_A:begin
faddr <= vabase+vi; returns[sp] <= VADD_SAVE; sp <= sp+1; state <= FR;
end
VADD_SAVE:begin
vx<=fval;faddr<=vbbase+vi; returns[sp] <= VADD_WRITE; sp <= sp+1; state <= FR;
end
VADD_WRITE:begin
faddr <= vdbase+vi; fval <= vx^fval; fmask <= 8'b0; returns[sp] <= VADD_NEXT; sp <= sp+1; state <= FW;
end
VADD_NEXT:begin
if(vi+1==vlen)begin state <= returns[sp-1]; sp <= sp-1;end else begin vi<=vi+1;state<=VADD_A;end
end
PACK:begin
pack_i<=0;pack_cursor<=0;pack_bits<=0;pack_reservoir<=0; state <= PACK_READ;
end
PACK_READ:begin
faddr <= pack_base+pack_i; returns[sp] <= PACK_FIELD; sp <= sp+1; state <= FR;
end
PACK_FIELD:begin
pack_reservoir<=pack_reservoir|({68'b0,fval}<<pack_bits);pack_bits<=pack_bits+m;pack_i<=pack_i+1; state <= PACK_SELECT;
end
PACK_SELECT:begin
if(pack_bits>=64 || pack_i==pack_count)state<=PACK_WORD;else state<=PACK_READ;
end
PACK_WORD:begin
pack_cursor<=pack_cursor+8;pack_reservoir<=pack_reservoir>>64;
 if(pack_bits<=64)begin pack_bits<=0;if(pack_i==pack_count)begin state <= returns[sp-1]; sp <= sp-1;end else state<=PACK_READ;end
 else begin pack_bits<=pack_bits-64;state<=PACK_SELECT;end
end
UNPACK:begin
pack_i<=0;pack_cursor<=0;pack_bits<=0;pack_reservoir<=0;pack_remaining<=pack_rounded_bits[15:3]; state <= UNPACK_READ;
end
UNPACK_READ:begin
pack_take<=pack_remaining<8?pack_remaining:8; state <= UNPACK_LOADED;
end
UNPACK_LOADED:begin
pack_reservoir<=pack_reservoir|({135'b0,(pack_mem==0?ir:orr)}<<pack_bits);
 pack_bits<=pack_bits+{pack_take,3'b0};pack_remaining<=pack_remaining-pack_take;pack_cursor<=pack_cursor+8;
 state<=UNPACK_SELECT;
 if(pack_mem==0)for(reset_i=0;reset_i<8;reset_i=reset_i+1)
 if(reset_i<pack_take && !input_word_valid[reset_i])begin error<=1;state<=FAIL;end
end
UNPACK_SELECT:begin
if(pack_bits>=m)state<=UNPACK_FIELD;else state<=UNPACK_READ;
end
UNPACK_FIELD:begin
pack_reservoir<=pack_reservoir>>m;pack_bits<=pack_bits-m;pack_i<=pack_i+1;
 if(pack_i+1==pack_count)begin state <= returns[sp-1]; sp <= sp-1;end else state<=UNPACK_SELECT;
end
ENCODE:begin
enc_j<=0; state <= ENCODE_READ;
end
ENCODE_READ:begin
faddr <= enc_j; returns[sp] <= ENCODE_INIT; sp <= sp+1; state <= FR;
end
ENCODE_INIT:begin
enc_power<=fval;enc_value<=0;enc_i<=0; state <= ENCODE_MUL;
end
ENCODE_MUL:begin
ga<=enc_power;gb<=msgfield[enc_i];gop<=0; returns[sp] <= ENCODE_ACC; sp <= sp+1; state <= GF;
end
ENCODE_ACC:begin
enc_value<=enc_value^gv;if(enc_i+1==k)begin faddr<=2304+enc_j; returns[sp] <= ENCODE_WRITE; sp <= sp+1; state <= FR;end else begin ga<=enc_power;gb<=0;gop<=1; returns[sp] <= ENCODE_SQUARE; sp <= sp+1; state <= GF;end
end
ENCODE_SQUARE:begin
enc_power<=gv;enc_i<=enc_i+1; state <= ENCODE_MUL;
end
ENCODE_WRITE:begin
faddr <= 2304+enc_j; fval <= fval^enc_value; fmask <= 8'b0; returns[sp] <= ENCODE_NEXT; sp <= sp+1; state <= FW;
end
ENCODE_NEXT:begin
if(enc_j+1==np)begin state <= returns[sp-1]; sp <= sp-1;end else begin enc_j<=enc_j+1;state<=ENCODE_READ;end
end
IDLE:begin
if(cmd_valid && cmd_ready) begin
 operation<=cmd_op;param<=cmd_param;flat_cipher<=0;busy<=1;done<=0;error<=0;cache_valid<=0;seed_cache_valid<=0;sp<=0;
 case(cmd_param)
 0:begin m<=47;n<=43;np<=43;k<=3;L<=16;eb<=6;wx<=4;wr1<=2;wr21<=3;wr22<=3;we<=3;wt1<=12;wt2<=11;end
 1:begin m<=79;n<=78;np<=78;k<=4;L<=32;eb<=10;wx<=6;wr1<=3;wr21<=3;wr22<=4;we<=4;wt1<=18;wt2<=14;end
 2:begin m<=103;n<=106;np<=103;k<=4;L<=48;eb<=13;wx<=7;wr1<=4;wr21<=4;wr22<=4;we<=4;wt1<=21;wt2<=16;end
 3:begin m<=131;n<=125;np<=130;k<=4;L<=64;eb<=17;wx<=8;wr1<=4;wr21<=4;wr22<=5;we<=5;wt1<=24;wt2<=18;end
 endcase
 state<=BEGIN;
 end
end
BEGIN:begin
case(param)
0:begin ctbytes<=13'd1011;pkbytes<=13'd522;ptbytes<=7'd18;end
1:begin ctbytes<=13'd3081;pkbytes<=13'd1573;ptbytes<=7'd40;end
2:begin ctbytes<=13'd5459;pkbytes<=13'd2778;ptbytes<=7'd52;end
3:begin ctbytes<=13'd8188;pkbytes<=13'd4158;ptbytes<=7'd66;end
endcase
raw_count<=0;
 if(operation==0)begin raw_total<=L;state<=RNG;end
 else if(operation==1)begin raw_total<=param==0?7'd34:param==1?7'd56:param==2?7'd68:7'd84;state<=RNG;end
 else begin idx<=0;state<=MASTER_READ;end
end
RNG:begin
if(rng_valid)begin
 if(rng_count<1 || rng_count>rng_need)begin error<=1;state<=FAIL;end
 else if(rng_ready)begin
 raw_count<=raw_count+rng_count;
 if(operation==0)begin
  raw_hold_data<=rng_data;raw_hold_count<=rng_count;raw_hold_index<=0;raw_hold_base<=raw_count[5:0];state<=RAW_CTX_WRITE;
 end else begin
  for(reset_i=0;reset_i<8;reset_i=reset_i+1)if(reset_i<rng_count)raw[raw_count+reset_i]<=rng_data[8*reset_i+:8];
  if(raw_count+rng_count==raw_total)state<=MESSAGE_RANDOM;
 end
 end end
end
MESSAGE_RANDOM:begin
for(reset_i=0;reset_i<68;reset_i=reset_i+1)
 if(reset_i<ptbytes)message[reset_i]<=reset_i==k-1 ? compact_raw[8*reset_i+:8]&8'h07 : compact_raw[8*reset_i+:8];
 for(reset_i=0;reset_i<16;reset_i=reset_i+1)salt[reset_i]<=raw[k*eb+reset_i];
 idx<=0;state<=PUBLIC_SEED_READ;
end
MASTER_READ:begin
baddr<=idx;bmem<=0; returns[sp] <= MASTER_GOT; sp <= sp+1; state <= BR;
end
MASTER_GOT:begin
ctx_addr<={3'b0,idx[5:0]};ctx_wbyte<=bval;ctx_return<=MASTER_GOT_NEXT;state<=CTX_WRITE;
end
MASTER_GOT_NEXT:begin
 if(idx+1==L)state<=MASTER_DERIVE;else begin idx<=idx+1;state<=MASTER_READ;end
end
MASTER_DERIVE:begin
xkind<=0;derive_dst<=64;derive_len<=2*L;derive_after<=MASTER_SPLIT; state <= DERIVE;
end
MASTER_SPLIT:begin
ci<=L-1; state <= MASTER_SPLIT_loop;
end
MASTER_SPLIT_loop:begin
ctx_addr<=9'd64+{2'b0,L}+{3'b0,ci};ctx_return<=MASTER_SPLIT_WRITE;state<=CTX_READ;
end
MASTER_SPLIT_WRITE:begin
 ctx_addr<=9'd128+{3'b0,ci};ctx_wbyte<=ctx_rbyte;ctx_return<=MASTER_SPLIT_NEXT;state<=CTX_WRITE;
end
MASTER_SPLIT_NEXT:begin
 if(ci==0)state<=PKE_DERIVE;else begin ci<=ci-1'b1;state<=MASTER_SPLIT_loop;end
end
PKE_DERIVE:begin
xkind<=1;derive_dst<=192;derive_len<=2*L;derive_after<=PKE_SPLIT;cache_valid<=0; state <= DERIVE;
end
PKE_SPLIT:begin
ci<=L-1; state <= PKE_SPLIT_loop;
end
PKE_SPLIT_loop:begin
ctx_addr<=9'd192+{2'b0,L}+{3'b0,ci};ctx_return<=PKE_SPLIT_WRITE;state<=CTX_READ;
end
PKE_SPLIT_WRITE:begin
 ctx_addr<=9'd256+{3'b0,ci};ctx_wbyte<=ctx_rbyte;ctx_return<=PKE_SPLIT_NEXT;state<=CTX_WRITE;
end
PKE_SPLIT_NEXT:begin
 if(ci==0)state<=GH_BEGIN;else begin ci<=ci-1'b1;state<=PKE_SPLIT_loop;end
end
PUBLIC_SEED_READ:begin
baddr<=idx;bmem<=0; returns[sp] <= PUBLIC_SEED_GOT; sp <= sp+1; state <= BR;
end
PUBLIC_SEED_GOT:begin
ctx_addr<=9'd256+{3'b0,idx[5:0]};ctx_wbyte<=bval;ctx_return<=PUBLIC_SEED_NEXT;state<=CTX_WRITE;
end
PUBLIC_SEED_NEXT:begin
 if(idx+1==L)begin pack_base<=512;pack_count<=two_n;pack_bytebase<=L;pack_mem<=0;returns[sp]<=GH_BEGIN;sp<=sp+1;state<=UNPACK;end
 else begin idx<=idx+1;state<=PUBLIC_SEED_READ;end
end
GH_BEGIN:begin
xkind<=2;rank_size<=np;rank_dest<=0;rank_base<=0;rank_after<=GH_H_BEGIN;cache_valid<=0; state <= RANK;
end
GH_H_BEGIN:begin
idx<=0; state <= GH_H_GET;
end
GH_H_GET:begin
context_h_latched<=context_h_offset;state<=GH_H_PREFIX;
end
GH_H_PREFIX:begin
px_bit<=(rank_end+{51'b0,context_h_latched})<<3; returns[sp] <= GH_H_WRITE; sp <= sp+1; state <= PX;
end
GH_H_WRITE:begin
faddr <= 256+idx; fval <= px_value; fmask <= 8'b0; returns[sp] <= GH_H_NEXT; sp <= sp+1; state <= FW;
end
GH_H_NEXT:begin
if(idx+1==two_n)begin if(operation==1)state<=DERIVE_ID;else state<=PRIVATE_BEGIN;end else begin idx<=idx+1;state<=GH_H_GET;end
end
PRIVATE_BEGIN:begin
xkind<=3;rank_size<=wt1;rank_dest<=896;rank_base<=0;rank_after<=PRIVATE_SLOTS;cache_valid<=0; state <= RANK;
end
PRIVATE_SLOTS:begin
slot<=0; state <= PRIVATE_SLOT;
end
PRIVATE_SLOT:begin
sample_base<=rank_end+{49'b0,private_slot_offset};sample_weight<=wx;sample_support<=private_support_offset;sample_dest<=slot==0?11'd768:slot==1?11'd1024:11'd1152; returns[sp] <= PRIVATE_SLOT_NEXT; sp <= sp+1; state <= SAMPLE;
end
PRIVATE_SLOT_NEXT:begin
if(slot==2)begin mulrow<=0;state<=KG_RING;end else begin slot<=slot+1;state<=PRIVATE_SLOT;end
end
KG_RING:begin
ra_base<=256+vector_row_offset;rb_base<=768;rd_base<=512+vector_row_offset;r_support<=0;r_rank<=wx; returns[sp] <= KG_ADD; sp <= sp+1; state <= RING;
end
KG_ADD:begin
vabase<=512+vector_row_offset;vbbase<=mulrow?12'd1152:12'd1024;vdbase<=512+vector_row_offset;vlen<=n; returns[sp] <= KG_ROW_NEXT; sp <= sp+1; state <= VADD;
end
KG_ROW_NEXT:begin
if(mulrow==0)begin mulrow<=1;state<=KG_RING;end else begin idx<=0;state<=PK_PREFIX;end
end
PK_PREFIX:begin
ctx_addr<=9'd256+{3'b0,idx[5:0]};ctx_return<=PK_PREFIX_GOT;state<=CTX_READ;
end
PK_PREFIX_GOT:begin
 baddr<=idx;bval<=ctx_rbyte;returns[sp]<=PK_PREFIX_NEXT;sp<=sp+1;state<=BW;
end
PK_PREFIX_NEXT:begin
if(idx+1==L)begin pack_base<=512;pack_count<=two_n;pack_bytebase<=L; returns[sp] <= KG_PUBLIC_DONE; sp <= sp+1; state <= PACK;end else begin idx<=idx+1;state<=PK_PREFIX;end
end
KG_PUBLIC_DONE:begin
if(operation==0)begin idx<=0;state<=KG_SECRET;end else state<=DECRYPT_U;
end
KG_SECRET:begin
ctx_addr<={3'b0,idx[5:0]};ctx_return<=KG_SECRET_GOT;state<=CTX_READ;
end
KG_SECRET_GOT:begin
 baddr<=8192+idx;bval<=ctx_rbyte;returns[sp]<=KG_SECRET_NEXT;sp<=sp+1;state<=BW;
end
KG_SECRET_NEXT:begin
if(idx+1==L)state<=COMPLETE;else begin idx<=idx+1;state<=KG_SECRET;end
end
DECRYPT_U:begin
flat_cipher<=1;pack_base<=2304;pack_count<=four_n;pack_bytebase<=64;pack_mem<=0; returns[sp] <= DECRYPT_U_COPY_BEGIN; sp <= sp+1; state <= UNPACK;
end
DECRYPT_U_COPY_BEGIN:begin
idx<=0; state <= DECRYPT_U_COPY_READ;
end
DECRYPT_U_COPY_READ:begin
faddr <= 2304+two_n+idx; returns[sp] <= DECRYPT_U_COPY_WRITE; sp <= sp+1; state <= FR;
end
DECRYPT_U_COPY_WRITE:begin
faddr <= 2048+idx; fval <= fval; fmask <= 8'b0; returns[sp] <= DECRYPT_U_COPY_NEXT; sp <= sp+1; state <= FW;
end
DECRYPT_U_COPY_NEXT:begin
if(idx+1==two_n)begin flat_cipher<=0;mulrow<=0;state<=DEC_RING;end else begin idx<=idx+1;state<=DECRYPT_U_COPY_READ;end
end
DEC_RING:begin
ra_base<=2048+vector_row_offset;rb_base<=768;rd_base<=1024;r_support<=0;r_rank<=wx; returns[sp] <= DEC_ADD; sp <= sp+1; state <= RING;
end
DEC_ADD:begin
vabase<=1024;vbbase<=2304+vector_row_offset;vdbase<=2304+vector_row_offset;vlen<=n; returns[sp] <= DEC_ROW_NEXT; sp <= sp+1; state <= VADD;
end
DEC_ROW_NEXT:begin
if(mulrow==0)begin mulrow<=1;state<=DEC_RING;end else begin idx<=0;state<=DECODER_G;end
end
DECODER_G:begin
faddr <= idx; returns[sp] <= DECODER_G_LOAD; sp <= sp+1; state <= FR;
end
DECODER_G_LOAD:begin
if(dloadready)begin if(idx+1==np)begin idx<=0;state<=DECODER_W;end else begin idx<=idx+1;state<=DECODER_G;end end
end
DECODER_W:begin
faddr <= 2304+idx; returns[sp] <= DECODER_W_LOAD; sp <= sp+1; state <= FR;
end
DECODER_W_LOAD:begin
if(dloadready)begin if(idx+1==two_n)state<=DECODER_START;else begin idx<=idx+1;state<=DECODER_W;end end
end
DECODER_START:begin
if(dready)state<=DECODER_WAIT;
end
DECODER_WAIT:begin
if(ddone)begin idx<=0;state<=DECODER_READ;end
end
DECODER_READ:begin
msgfield[idx[1:0]]<=drdata;if(idx+1==k)state<=DECODED_MESSAGE;else idx<=idx+1;
end
DECODED_MESSAGE:begin
for(reset_i=0;reset_i<68;reset_i=reset_i+1)if(reset_i<ptbytes)message[reset_i]<=compact_message[8*reset_i+:8];idx<=0; state <= RESTORE_G_READ;
end
SALT_READ:begin
baddr<=64+ctbytes+idx;bmem<=0; returns[sp] <= SALT_GOT; sp <= sp+1; state <= BR;
end
SALT_GOT:begin
salt[idx]<=bval;if(idx==15)state<=DERIVE_ID;else begin idx<=idx+1;state<=SALT_READ;end
end
DERIVE_ID:begin
xkind<=5;derive_dst<=320;derive_len<=L;derive_after<=DERIVE_G;cache_valid<=0; state <= DERIVE;
end
DERIVE_G:begin
xkind<=6;derive_dst<=384;derive_len<=2*L;derive_after<=MESSAGE_FIELDS;cache_valid<=0; state <= DERIVE;
end
MESSAGE_FIELDS:begin
idx<=0;bitidx<=0;for(reset_i=0;reset_i<4;reset_i=reset_i+1)msgfield[reset_i]<=0; state <= MESSAGE_FIELD_BIT;
end
MESSAGE_FIELD_BIT:begin
msgfield[idx[1:0]]<=(msgfield[idx[1:0]]&~(131'b1<<bitidx))|((({123'b0,message[message_bit_address[9:3]]}>>(message_bit_address[2:0]))&131'b1)<<bitidx);if(bitidx+1==m)begin bitidx<=0;if(idx+1==k)state<=COIN_BEGIN;else idx<=idx+1;end else bitidx<=bitidx+1;
end
COIN_BEGIN:begin
xkind<=4;rank_size<=wt2;rank_dest<=896;rank_base<=0;rank_after<=COIN_SLOTS;cache_valid<=0; state <= RANK;
end
COIN_SLOTS:begin
slot<=4; state <= COIN_SLOT;
end
COIN_SLOT:begin
sample_base<=rank_end+{49'b0,coin_slot_offset};sample_dest<={1'b1,slot,7'b0};
 if(slot<2)begin sample_support<=0;sample_weight<=wr1;end
 else if(slot<4)begin sample_support<=wr1+wr21+wr22;sample_weight<=we;end
 else if(slot<6)begin sample_support<=wr1;sample_weight<=wr21;end
 else begin sample_support<=wr1+wr21;sample_weight<=wr22;end
 returns[sp] <= COIN_SLOT_NEXT; sp <= sp+1; state <= SAMPLE;
end
COIN_SLOT_NEXT:begin
if(slot==7)begin mulrow<=0;mulstage<=0;state<=ENCRYPT_RING0;end else begin slot<=slot+1;state<=COIN_SLOT;end
end
ENCRYPT_RING0:begin
ra_base<=mulstage==0?256:512;rb_base<=mulrow?11'd1664:11'd1536;rd_base<=mulstage==0?2048+vector_row_offset:2304+vector_row_offset;r_support<=wr1;r_rank<=wr21; returns[sp] <= ENCRYPT_RING1; sp <= sp+1; state <= RING;
end
ENCRYPT_RING1:begin
ra_base<=(mulstage==0?256:512)+n;rb_base<=mulrow?11'd1920:11'd1792;rd_base<=2560;r_support<=wr1+wr21;r_rank<=wr22; returns[sp] <= ENCRYPT_ADD_RING; sp <= sp+1; state <= RING;
end
ENCRYPT_ADD_RING:begin
vabase<=mulstage==0?2048+vector_row_offset:2304+vector_row_offset;vbbase<=2560;vdbase<=mulstage==0?2048+vector_row_offset:2304+vector_row_offset;vlen<=n; returns[sp] <= ENCRYPT_ADD_ERROR; sp <= sp+1; state <= VADD;
end
ENCRYPT_ADD_ERROR:begin
sample_dest<=1024;sample_base<=rank_end+{49'b0,delayed_slot_offset};sample_support<=mulstage==0?0:wr1+wr21+wr22;sample_weight<=mulstage==0?wr1:we; returns[sp] <= ENCRYPT_ADD_SAMPLED; sp <= sp+1; state <= SAMPLE;
end
ENCRYPT_ADD_SAMPLED:begin
vabase<=mulstage==0?2048+vector_row_offset:2304+vector_row_offset;vbbase<=1024;vdbase<=mulstage==0?2048+vector_row_offset:2304+vector_row_offset;vlen<=n; returns[sp] <= ENCRYPT_NEXT; sp <= sp+1; state <= VADD;
end
ENCRYPT_NEXT:begin
if(mulrow==0)begin mulrow<=1;state<=ENCRYPT_RING0;end else if(mulstage==0)begin mulstage<=1;mulrow<=0;state<=ENCRYPT_RING0;end else begin returns[sp] <= CT_COPY_BEGIN; sp <= sp+1; state <= ENCODE;end
end
CT_COPY_BEGIN:begin
flat_cipher<=1;idx<=0; state <= CT_COPY_READ;
end
CT_COPY_READ:begin
faddr <= 2048+idx; returns[sp] <= CT_COPY_WRITE; sp <= sp+1; state <= FR;
end
CT_COPY_WRITE:begin
faddr <= 2304+two_n+idx; fval <= fval; fmask <= 8'b0; returns[sp] <= CT_COPY_NEXT; sp <= sp+1; state <= FW;
end
CT_COPY_NEXT:begin
if(idx+1==two_n)begin pack_base<=2304;pack_count<=four_n;pack_bytebase<=0; returns[sp] <= CIPHERTEXT_READY; sp <= sp+1; state <= PACK;end else begin idx<=idx+1;state<=CT_COPY_READ;end
end
CIPHERTEXT_READY:begin
idx<=0;different<=0;if(operation==1)state<=WRITE_SALT;else state<=COMPARE_INPUT;
end
WRITE_SALT:begin
baddr<=ctbytes+idx;bval<=salt[idx]; returns[sp] <= WRITE_SALT_NEXT; sp <= sp+1; state <= BW;
end
WRITE_SALT_NEXT:begin
if(idx==15)state<=SESSION_KEY;else begin idx<=idx+1;state<=WRITE_SALT;end
end
COMPARE_INPUT:begin
state <= COMPARE_WORD;
end
COMPARE_WORD:begin
different<=different | (|((ir^orr)&byte_mask(ctbytes-idx)));
 if(idx+8>=ctbytes)state<=SECRET_SELECT;else begin idx<=idx+8;state<=COMPARE_INPUT;end
 for(reset_i=0;reset_i<8;reset_i=reset_i+1)
 if(idx+reset_i<ctbytes && !input_word_valid[reset_i])begin error<=1;state<=FAIL;end
end
SECRET_SELECT:begin
if(different)begin ci<=0;state<=FALLBACK_COPY;end else state<=SESSION_KEY;
end
FALLBACK_COPY:begin
ctx_addr<=9'd128+{3'b0,ci};ctx_return<=FALLBACK_WRITE;state<=CTX_READ;
end
FALLBACK_WRITE:begin
 ctx_addr<=9'd384+{3'b0,ci};ctx_wbyte<=ctx_rbyte;ctx_return<=FALLBACK_NEXT;state<=CTX_WRITE;
end
FALLBACK_NEXT:begin
 if(ci+1==L)state<=SESSION_KEY;else begin ci<=ci+1'b1;state<=FALLBACK_COPY;end
end
SESSION_KEY:begin
xkind<=7;cache_valid<=0;idx<=0; state <= SESSION_BYTE;
end
SESSION_BYTE:begin
xa <= idx; returns[sp] <= SESSION_WRITE; sp <= sp+1; state <= XB;
end
SESSION_WRITE:begin
baddr<=8256+idx;bval<=xv; returns[sp] <= SESSION_NEXT; sp <= sp+1; state <= BW;
end
SESSION_NEXT:begin
if(idx+1==L)state<=COMPLETE;else begin idx<=idx+1;state<=SESSION_BYTE;end
end
COMPLETE:begin
busy<=0;done<=1; state <= IDLE;
end
FAIL:begin
busy<=0;done<=1;error<=1;cache_valid<=0;sp<=0; state <= IDLE;
end
default:begin state<=FAIL;error<=1;end
 endcase
 end
end
endmodule
