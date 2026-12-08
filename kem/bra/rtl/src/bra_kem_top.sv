// Fixed hardware FSM for complete BRA KEM.
`default_nettype none
module bra_kem_top(input wire clk,input wire rst_n,input wire cmd_valid,output wire cmd_ready,
input wire [1:0] cmd_op,input wire [1:0] cmd_level,output reg busy,output reg done,
input wire obj_valid,output reg obj_ready,input wire [63:0] obj_data,
output reg rng_req_valid,input wire rng_req_ready,output reg [15:0] rng_req_bytes,
input wire rng_valid,output reg rng_ready,input wire [63:0] rng_data,
output reg [15:0] result_bytes,input wire result_rd_en,input wire [10:0] result_rd_addr,
output reg result_rd_valid,output reg [63:0] result_rd_data);
reg [1:0] level,operation;
reg [15:0] pc;reg [3:0] sp;reg [15:0] ret_stack[0:15];
wire cmd_accept=cmd_valid && cmd_ready;
assign cmd_ready=!busy && cmd_op!=3 && cmd_level!=3;
wire [127:0] field_mask=(level==0)?((128'b1<<67)-1):((level==1)?((128'b1<<83)-1):((128'b1<<127)-1));
`include "bra_field_functions.svh"
reg [31:0] n;
reg [31:0] m;
reg [31:0] k;
reg [31:0] bpe;
reg [31:0] blo;
reg [31:0] bhi;
reg [31:0] vn;
reg [31:0] vk;
reg [31:0] pklen;
reg [31:0] sklen;
reg [31:0] ctlen;
reg [31:0] wx;
reg [31:0] wy;
reg [31:0] wr1;
reg [31:0] wr2;
reg [31:0] we;
reg [31:0] radius;
reg [31:0] cap;
reg [31:0] pkbase;
reg [31:0] ctbase;
reg [31:0] inlen;
reg [31:0] outlen;
reg [31:0] explicit_fail;
reg [31:0] mismatch;
reg [31:0] zc_base;
reg [31:0] zc_len;
reg [31:0] fc_src;
reg [31:0] fc_dst;
reg [31:0] fc_len;
reg [31:0] bc_src;
reg [31:0] bc_dst;
reg [31:0] bc_len;
reg [31:0] rnd_ctx;
reg [31:0] rnd_len;
reg [31:0] vec_dst;
reg [31:0] vec_len;
reg [31:0] vec_ctx;
reg [31:0] rank_base;
reg [31:0] rank_len;
reg [31:0] rank_value;
reg [31:0] sam_dst;
reg [31:0] sam_off;
reg [31:0] sam_len;
reg [31:0] sam_ctx;
reg [31:0] codec_vec;
reg [31:0] codec_bytes;
reg [31:0] codec_len;
reg [31:0] ring_a;
reg [31:0] ring_b;
reg [31:0] ring_c;
reg [31:0] add_a;
reg [31:0] add_b;
reg [31:0] add_c;
reg [31:0] add_len;
reg [31:0] enc_dst;
reg [31:0] degree_base;
reg [31:0] degree_limit;
reg [31:0] degree_value;
reg [31:0] ev_base;
reg [31:0] ev_degree;
reg [31:0] inv_count;
reg [31:0] hash_len;
reg [31:0] init_ctx;
reg [31:0] init_seed_base;
reg [127:0] ev_x;
reg [127:0] ev_out;
reg [127:0] inv_x;
reg [127:0] inv_out;
reg [0:0] fe_active;
reg [0:0] ring_active;
reg [0:0] dec_active;
reg [31:0] rnd_pos;
reg [511:0] seed_reg;
reg [31:0] seed_i;
reg [7:0] seed_v;
reg [31:0] hash_pos;
reg [63:0] hash_word;
reg [31:0] hash_opos;
reg [0:0] hash_pending;
reg [0:0] hashr_active;
reg [0:0] hash_variant;
reg [15:0] outbase;
reg [15:0] ctcanbase;
reg [0:0] vr_rank_mode;
reg [31:0] rank_i;
reg [31:0] rank_bit;
reg [127:0] rank_v;
reg [127:0] rank_b;
reg [31:0] full_dst;
reg [31:0] full_len;
reg [31:0] full_ctx;
reg [1:0] dec_issue_kind;
reg [7:0] dec_issue_index;
reg [1:0] dec_tag_kind;
reg [7:0] dec_tag_index;
reg [0:0] dec_load_pending;
reg [0:0] dec_issued_all;
reg [31:0] obj_pos;
reg [31:0] cmp_i;
reg [7:0] cmp_a;
reg [7:0] cmp_b;
reg [63:0] cmp_word_a;
reg [15:0] cmp_canon_base;
reg [63:0] cmp_word_lo;
reg [63:0] cmp_word_hi;
`include "bra_top_services.svh"
wire result_read_accept=done && !cmd_accept && result_rd_en && ({1'b0,result_rd_addr} < ((result_bytes+7)>>3));
reg [10:0] result_addr_q;integer lane;
always @* begin
 result_rd_data=0;
 for(lane=0;lane<8;lane=lane+1) if(result_rd_valid && (({result_addr_q,3'b0}+lane)<result_bytes))result_rd_data[lane*8+:8]=b_rd[lane*8+:8];
end
always @* begin
 f_re=0;f_we=0;f_ra=0;f_wa=0;f_wd=0;
 b_re=0;b_we=0;b_ra=0;b_wa=0;b_wd=0;b_wm=0;
 rank_start=0;rank_in_valid=0;rank_in_data=0;ring_start=0;mul_a=0;mul_b=0;obj_ready=0;rng_req_valid=0;rng_req_bytes=0;rng_ready=0;
 fe_cmd_valid=0;fe_kind=0;fe_f0=0;fe_f1=0;fe_fd=0;fe_b0=0;fe_b1=0;fe_length=0;fe_ctx=0;hashr_start=0;dec_start=0;dec_load_valid=0;dec_load_kind=0;dec_load_index=0;dec_load_data=0;dec_out_ready=0;h_cmd_valid=0;h_cmd_kind=0;h_cmd_ctx=0;h_cmd_bytes=0;h_cmd_seed=0;h_in_valid=0;h_in_data=0;h_out_ready=0;
 case(pc)
16'd0:begin fe_cmd_valid=1;fe_kind=3'd6;fe_f0=fc_src;fe_fd=fc_dst;fe_length=fc_len; end
16'd3:begin fe_cmd_valid=1;fe_kind=3'd7;fe_b0=bc_src;fe_b1=bc_dst;fe_length=bc_len; end
16'd8:begin h_cmd_valid=1;h_cmd_kind=2;h_cmd_ctx=rnd_ctx[1:0];h_cmd_bytes=rnd_len[15:0]; end
16'd9:begin h_out_ready=1;if(h_out_valid)begin b_we=1;b_wa=(11776+rnd_pos)>>3;b_wd=h_out_data;b_wm=(rnd_len-rnd_pos>=8)?8'hff:((9'b1<<(rnd_len-rnd_pos))-1);end end
16'd12:begin rng_req_valid=1;rng_req_bytes=rnd_len[15:0]; end
16'd13:begin rng_ready=1;if(rng_valid)begin b_we=1;b_wa=(11776+rnd_pos)>>3;b_wd=rng_data;b_wm=(rnd_len-rnd_pos>=8)?8'hff:((9'b1<<(rnd_len-rnd_pos))-1);end end
16'd18:begin b_re=1;b_ra=(init_seed_base>>3)+seed_i; end
16'd22:begin h_cmd_valid=1;h_cmd_kind=1;h_cmd_ctx=init_ctx[1:0];h_cmd_seed=seed_reg; end
16'd26:begin h_cmd_valid=1;h_cmd_kind=0;h_cmd_bytes=hash_len[15:0]; end
16'd27:begin hashr_start=1; end
16'd28:begin h_in_valid=hr_valid;h_in_data=hr_data; end
16'd29:begin h_out_ready=1;if(h_out_valid)begin b_we=1;b_wa=(11840+hash_opos)>>3;b_wd=h_out_data;b_wm=8'hff;end end
16'd32:begin fe_cmd_valid=1;fe_kind=3'd0;fe_fd=vec_dst;fe_length=vec_len;fe_ctx=vec_ctx; end
16'd35:begin rank_start=1; end
16'd37:begin f_re=1;f_ra=(rank_base+rank_i); end
16'd39:begin rank_in_valid=1;rank_in_data=rank_v[126:0]; end
16'd46:begin rank_start=1; end
16'd52:begin fe_cmd_valid=1;fe_kind=3'd1;fe_f0=1344+sam_off;fe_fd=sam_dst;fe_length=sam_len;fe_ctx=sam_ctx; end
16'd55:begin fe_cmd_valid=1;fe_kind=3'd2;fe_f0=codec_vec;fe_b1=codec_bytes;fe_length=codec_len; end
16'd58:begin fe_cmd_valid=1;fe_kind=3'd3;fe_b0=codec_bytes;fe_fd=codec_vec;fe_length=codec_len; end
16'd61:begin fe_cmd_valid=1;fe_kind=3'd5;fe_f0=add_a;fe_f1=add_b;fe_fd=add_c;fe_length=add_len; end
16'd64:begin ring_start=1; end
16'd67:begin fe_cmd_valid=1;fe_kind=3'd4;fe_f0=224;fe_f1=1376;fe_fd=enc_dst;fe_length=n; end
16'd72:begin dec_start=1; end
16'd73:begin dec_load_valid=dec_load_pending;dec_load_kind=dec_tag_kind;dec_load_index=dec_tag_index;dec_load_data=(dec_tag_kind==2)?128'b0:f_rd;if((!dec_load_pending || dec_load_ready) && !dec_issued_all)begin f_re=(dec_issue_kind<2);f_ra=((dec_issue_kind==0)?224:0)+dec_issue_index;end end
16'd74:begin dec_out_ready=1;if(dec_out_valid)begin f_we=1;f_wa=1376+dec_out_index;f_wd=dec_out_data;end end
16'd144:begin obj_ready=1;if(obj_valid)begin b_we=1;b_wa=obj_pos>>3;b_wd=obj_data;b_wm=(inlen-obj_pos>=8)?8'hff:((9'b1<<(inlen-obj_pos))-1);end end
16'd221:begin b_re=1;b_ra=(ctcanbase+0)>>3; end
16'd223:begin b_re=1;b_ra=cmp_canon_base>>3; end
16'd225:begin b_re=1;b_ra=((cmp_canon_base+cmp_i)>>3)+1; end
16'd227:begin b_re=1;b_ra=(outbase+cmp_i)>>3; end
16'd233:begin b_re=1;b_ra=(ctcanbase+vn)>>3; end
16'd235:begin b_re=1;b_ra=cmp_canon_base>>3; end
16'd237:begin b_re=1;b_ra=((cmp_canon_base+cmp_i)>>3)+1; end
16'd239:begin b_re=1;b_ra=(outbase+cmp_i)>>3; end
default:begin end
endcase
`include "bra_top_service_mux.svh"
if(result_read_accept)begin b_re=1;b_ra=(outbase>>3)+result_rd_addr;end
end
always @(posedge clk or negedge rst_n) begin
if(!rst_n)begin pc<=16'd247;sp<=0;busy<=0;done<=0;hashr_active<=0;vr_rank_mode<=0;fe_active<=0;ring_active<=0;dec_active<=0;hash_pending<=0;dec_load_pending<=0;result_bytes<=0;result_rd_valid<=0;result_addr_q<=0;operation<=0;level<=0;end
else begin
result_rd_valid<=result_read_accept;if(result_read_accept)result_addr_q<=result_rd_addr;
if(cmd_accept)begin pc<=16'd140;sp<=0;busy<=1;done<=0;hashr_active<=0;vr_rank_mode<=0;fe_active<=0;ring_active<=0;dec_active<=0;hash_pending<=0;result_bytes<=0;result_rd_valid<=0;operation<=cmd_op;level<=cmd_level;end
else begin
case(pc)
16'd0:begin
pc<=16'd1;
if(fe_cmd_ready)fe_active<=1;
if(!fe_cmd_ready)pc<=16'd0;
end
16'd1:begin
pc<=16'd2;
if(fe_done)fe_active<=0;
if(!fe_done)pc<=16'd1;
end
16'd2:begin
sp<=sp-1;pc<=ret_stack[sp-1];
end
16'd3:begin
pc<=16'd4;
if(fe_cmd_ready)fe_active<=1;
if(!fe_cmd_ready)pc<=16'd3;
end
16'd4:begin
pc<=16'd5;
if(fe_done)fe_active<=0;
if(!fe_done)pc<=16'd4;
end
16'd5:begin
sp<=sp-1;pc<=ret_stack[sp-1];
end
16'd6:begin
pc<=16'd7;
rnd_pos<=0;
end
16'd7:begin
pc<=16'd8;
if(rnd_ctx==3)pc<=16'd12;
end
16'd8:begin
pc<=16'd9;
if(!h_cmd_ready)pc<=16'd8;
end
16'd9:begin
pc<=16'd10;
if(h_out_valid)rnd_pos<=rnd_pos+8;
if(!h_out_valid || rnd_pos+8<rnd_len)pc<=16'd9;
end
16'd10:begin
pc<=16'd11;
if(!h_done)pc<=16'd10;
end
16'd11:begin
sp<=sp-1;pc<=ret_stack[sp-1];
end
16'd12:begin
pc<=16'd13;
if(!rng_req_ready)pc<=16'd12;
end
16'd13:begin
pc<=16'd14;
if(rng_valid)rnd_pos<=rnd_pos+8;
if(!rng_valid || rnd_pos+8<rnd_len)pc<=16'd13;
end
16'd14:begin
sp<=sp-1;pc<=ret_stack[sp-1];
end
16'd15:begin
pc<=16'd16;
seed_reg<=0;
end
16'd16:begin
pc<=16'd17;
seed_i<=0;
end
16'd17:begin
pc<=16'd18;
if(seed_i>=(8))pc<=16'd22;
end
16'd18:begin
pc<=16'd19;
end
16'd19:begin
pc<=16'd20;
seed_reg[seed_i*64+:64]<=b_rd;
end
16'd20:begin
pc<=16'd21;
seed_i<=seed_i+1;
end
16'd21:begin
pc<=16'd22;
pc<=16'd17;
end
16'd22:begin
pc<=16'd23;
if(!h_cmd_ready)pc<=16'd22;
end
16'd23:begin
pc<=16'd24;
if(!h_done)pc<=16'd23;
end
16'd24:begin
sp<=sp-1;pc<=ret_stack[sp-1];
end
16'd25:begin
pc<=16'd26;
hash_pos<=0;hash_opos<=0;hash_pending<=0;
end
16'd26:begin
pc<=16'd27;
if(!h_cmd_ready)pc<=16'd26;
end
16'd27:begin
pc<=16'd28;
hashr_active<=1;
end
16'd28:begin
pc<=16'd29;
if(hr_done)hashr_active<=0;
if(!hr_done)pc<=16'd28;
end
16'd29:begin
pc<=16'd30;
if(h_out_valid)hash_opos<=hash_opos+8;
if(!h_out_valid || hash_opos+8<64)pc<=16'd29;
end
16'd30:begin
pc<=16'd31;
if(!h_done)pc<=16'd30;
end
16'd31:begin
sp<=sp-1;pc<=ret_stack[sp-1];
end
16'd32:begin
pc<=16'd33;
if(fe_cmd_ready)fe_active<=1;
if(!fe_cmd_ready)pc<=16'd32;
end
16'd33:begin
pc<=16'd34;
if(fe_done)fe_active<=0;
if(!fe_done)pc<=16'd33;
end
16'd34:begin
sp<=sp-1;pc<=ret_stack[sp-1];
end
16'd35:begin
pc<=16'd36;
end
16'd36:begin
pc<=16'd37;
rank_i<=0;
end
16'd37:begin
pc<=16'd38;
end
16'd38:begin
pc<=16'd39;
rank_v<=f_rd;
end
16'd39:begin
pc<=16'd40;
if(!rank_in_ready)pc<=16'd39;
end
16'd40:begin
pc<=16'd41;
rank_i<=rank_i+1;
end
16'd41:begin
pc<=16'd42;
if(rank_i<rank_len)pc<=16'd37;
end
16'd42:begin
pc<=16'd43;
if(!rank_done)pc<=16'd42;
end
16'd43:begin
pc<=16'd44;
rank_value<={25'b0,rank_result};
end
16'd44:begin
sp<=sp-1;pc<=ret_stack[sp-1];
end
16'd45:begin
pc<=16'd46;
vec_dst<=full_dst;vec_len<=full_len;vec_ctx<=full_ctx;rank_len<=full_len;vr_rank_mode<=1;
end
16'd46:begin
pc<=16'd47;
end
16'd47:begin
pc<=16'd48;
ret_stack[sp]<=16'd48;sp<=sp+1;
pc<=16'd32;
end
16'd48:begin
pc<=16'd49;
if(!auto_rank_seen)pc<=16'd48;
end
16'd49:begin
pc<=16'd50;
rank_value<={25'b0,rank_result};vr_rank_mode<=0;
end
16'd50:begin
pc<=16'd51;
if(rank_value!=((full_len<m)?full_len:m))pc<=16'd45;
end
16'd51:begin
sp<=sp-1;pc<=ret_stack[sp-1];
end
16'd52:begin
pc<=16'd53;
if(fe_cmd_ready)fe_active<=1;
if(!fe_cmd_ready)pc<=16'd52;
end
16'd53:begin
pc<=16'd54;
if(fe_done)fe_active<=0;
if(!fe_done)pc<=16'd53;
end
16'd54:begin
sp<=sp-1;pc<=ret_stack[sp-1];
end
16'd55:begin
pc<=16'd56;
if(fe_cmd_ready)fe_active<=1;
if(!fe_cmd_ready)pc<=16'd55;
end
16'd56:begin
pc<=16'd57;
if(fe_done)fe_active<=0;
if(!fe_done)pc<=16'd56;
end
16'd57:begin
sp<=sp-1;pc<=ret_stack[sp-1];
end
16'd58:begin
pc<=16'd59;
if(fe_cmd_ready)fe_active<=1;
if(!fe_cmd_ready)pc<=16'd58;
end
16'd59:begin
pc<=16'd60;
if(fe_done)fe_active<=0;
if(!fe_done)pc<=16'd59;
end
16'd60:begin
sp<=sp-1;pc<=ret_stack[sp-1];
end
16'd61:begin
pc<=16'd62;
if(fe_cmd_ready)fe_active<=1;
if(!fe_cmd_ready)pc<=16'd61;
end
16'd62:begin
pc<=16'd63;
if(fe_done)fe_active<=0;
if(!fe_done)pc<=16'd62;
end
16'd63:begin
sp<=sp-1;pc<=ret_stack[sp-1];
end
16'd64:begin
pc<=16'd65;
if(ring_start_ready)ring_active<=1;
if(!ring_start_ready)pc<=16'd64;
end
16'd65:begin
pc<=16'd66;
if(ring_done)ring_active<=0;
if(!ring_done)pc<=16'd65;
end
16'd66:begin
sp<=sp-1;pc<=ret_stack[sp-1];
end
16'd67:begin
pc<=16'd68;
if(fe_cmd_ready)fe_active<=1;
if(!fe_cmd_ready)pc<=16'd67;
end
16'd68:begin
pc<=16'd69;
if(fe_done)fe_active<=0;
if(!fe_done)pc<=16'd68;
end
16'd69:begin
sp<=sp-1;pc<=ret_stack[sp-1];
end
16'd70:begin
pc<=16'd71;
vec_dst<=3840;vec_len<=n;vec_ctx<=3;explicit_fail<=0;
end
16'd71:begin
pc<=16'd72;
ret_stack[sp]<=16'd72;sp<=sp+1;
pc<=16'd32;
end
16'd72:begin
pc<=16'd73;
dec_active<=1;dec_issue_kind<=0;dec_issue_index<=0;dec_load_pending<=0;dec_issued_all<=0;
end
16'd73:begin
pc<=16'd74;
if(!dec_load_pending || dec_load_ready)begin dec_load_pending<=!dec_issued_all;if(!dec_issued_all)begin dec_tag_kind<=dec_issue_kind;dec_tag_index<=dec_issue_index;if(dec_issue_index+1==n)begin dec_issue_index<=0;if(dec_issue_kind==2)dec_issued_all<=1;else dec_issue_kind<=dec_issue_kind+1;end else dec_issue_index<=dec_issue_index+1;end end
if(!(dec_load_pending && dec_load_ready && dec_tag_kind==2 && dec_tag_index+1==n))pc<=16'd73;
end
16'd74:begin
pc<=16'd75;
if(dec_done)begin explicit_fail<=dec_explicit_fail;dec_active<=0;end
if(!dec_done)pc<=16'd74;
end
16'd75:begin
sp<=sp-1;pc<=ret_stack[sp-1];
end
16'd76:begin
pc<=16'd77;
init_ctx<=0;init_seed_base<=11584;
end
16'd77:begin
pc<=16'd78;
ret_stack[sp]<=16'd78;sp<=sp+1;
pc<=16'd15;
end
16'd78:begin
pc<=16'd79;
full_dst<=1344;full_len<=wx+wy;full_ctx<=0;
end
16'd79:begin
pc<=16'd80;
ret_stack[sp]<=16'd80;sp<=sp+1;
pc<=16'd45;
end
16'd80:begin
pc<=16'd81;
sam_dst<=0;sam_off<=0;sam_len<=wx;sam_ctx<=0;
end
16'd81:begin
pc<=16'd82;
ret_stack[sp]<=16'd82;sp<=sp+1;
pc<=16'd52;
end
16'd82:begin
pc<=16'd83;
sam_dst<=3840;sam_off<=wx;sam_len<=wy;sam_ctx<=0;
end
16'd83:begin
pc<=16'd84;
ret_stack[sp]<=16'd84;sp<=sp+1;
pc<=16'd52;
end
16'd84:begin
sp<=sp-1;pc<=ret_stack[sp-1];
end
16'd85:begin
pc<=16'd86;
init_ctx<=1;init_seed_base<=11520;
end
16'd86:begin
pc<=16'd87;
ret_stack[sp]<=16'd87;sp<=sp+1;
pc<=16'd15;
end
16'd87:begin
pc<=16'd88;
full_dst<=224;full_len<=n;full_ctx<=1;
end
16'd88:begin
pc<=16'd89;
ret_stack[sp]<=16'd89;sp<=sp+1;
pc<=16'd45;
end
16'd89:begin
pc<=16'd90;
vec_dst<=448;vec_len<=n;vec_ctx<=1;
end
16'd90:begin
pc<=16'd91;
ret_stack[sp]<=16'd91;sp<=sp+1;
pc<=16'd32;
end
16'd91:begin
sp<=sp-1;pc<=ret_stack[sp-1];
end
16'd92:begin
pc<=16'd93;
init_ctx<=2;init_seed_base<=11712;
end
16'd93:begin
pc<=16'd94;
ret_stack[sp]<=16'd94;sp<=sp+1;
pc<=16'd15;
end
16'd94:begin
pc<=16'd95;
full_dst<=1344;full_len<=wr1+wr2+we;full_ctx<=2;
end
16'd95:begin
pc<=16'd96;
ret_stack[sp]<=16'd96;sp<=sp+1;
pc<=16'd45;
end
16'd96:begin
pc<=16'd97;
sam_dst<=0;sam_off<=0;sam_len<=wr1;sam_ctx<=2;
end
16'd97:begin
pc<=16'd98;
ret_stack[sp]<=16'd98;sp<=sp+1;
pc<=16'd52;
end
16'd98:begin
pc<=16'd99;
sam_dst<=3840;sam_off<=wr1;sam_len<=wr2;sam_ctx<=2;
end
16'd99:begin
pc<=16'd100;
ret_stack[sp]<=16'd100;sp<=sp+1;
pc<=16'd52;
end
16'd100:begin
pc<=16'd101;
ring_a<=448;ring_b<=3840;ring_c<=896;
end
16'd101:begin
pc<=16'd102;
ret_stack[sp]<=16'd102;sp<=sp+1;
pc<=16'd64;
end
16'd102:begin
pc<=16'd103;
sam_dst<=448;sam_off<=wr1+wr2;sam_len<=we;sam_ctx<=2;
end
16'd103:begin
pc<=16'd104;
ret_stack[sp]<=16'd104;sp<=sp+1;
pc<=16'd52;
end
16'd104:begin
pc<=16'd105;
add_a<=896;add_b<=0;add_c<=896;add_len<=n;
end
16'd105:begin
pc<=16'd106;
ret_stack[sp]<=16'd106;sp<=sp+1;
pc<=16'd61;
end
16'd106:begin
pc<=16'd107;
enc_dst<=224;
end
16'd107:begin
pc<=16'd108;
ret_stack[sp]<=16'd108;sp<=sp+1;
pc<=16'd67;
end
16'd108:begin
pc<=16'd109;
ring_a<=672;ring_b<=3840;ring_c<=1120;
end
16'd109:begin
pc<=16'd110;
ret_stack[sp]<=16'd110;sp<=sp+1;
pc<=16'd64;
end
16'd110:begin
pc<=16'd111;
add_a<=1120;add_b<=448;add_c<=1120;add_len<=n;
end
16'd111:begin
pc<=16'd112;
ret_stack[sp]<=16'd112;sp<=sp+1;
pc<=16'd61;
end
16'd112:begin
pc<=16'd113;
add_a<=1120;add_b<=224;add_c<=1120;add_len<=n;
end
16'd113:begin
pc<=16'd114;
ret_stack[sp]<=16'd114;sp<=sp+1;
pc<=16'd61;
end
16'd114:begin
sp<=sp-1;pc<=ret_stack[sp-1];
end
16'd115:begin
pc<=16'd116;
codec_vec<=1376;codec_bytes<=11264;codec_len<=k;
end
16'd116:begin
pc<=16'd117;
ret_stack[sp]<=16'd117;sp<=sp+1;
pc<=16'd55;
end
16'd117:begin
pc<=16'd118;
hash_variant<=0;
end
16'd118:begin
pc<=16'd119;
hash_len<=pklen+vk+64;
end
16'd119:begin
pc<=16'd120;
ret_stack[sp]<=16'd120;sp<=sp+1;
pc<=16'd25;
end
16'd120:begin
pc<=16'd121;
bc_src<=11840;bc_dst<=11712;bc_len<=64;
end
16'd121:begin
pc<=16'd122;
ret_stack[sp]<=16'd122;sp<=sp+1;
pc<=16'd3;
end
16'd122:begin
sp<=sp-1;pc<=ret_stack[sp-1];
end
16'd123:begin
pc<=16'd124;
codec_vec<=896;codec_bytes<=ctcanbase;codec_len<=n;
end
16'd124:begin
pc<=16'd125;
ret_stack[sp]<=16'd125;sp<=sp+1;
pc<=16'd55;
end
16'd125:begin
pc<=16'd126;
codec_vec<=1120;codec_bytes<=ctcanbase+vn;codec_len<=n;
end
16'd126:begin
pc<=16'd127;
ret_stack[sp]<=16'd127;sp<=sp+1;
pc<=16'd55;
end
16'd127:begin
pc<=16'd128;
bc_src<=11648;bc_dst<=ctcanbase+2*vn;bc_len<=64;
end
16'd128:begin
pc<=16'd129;
ret_stack[sp]<=16'd129;sp<=sp+1;
pc<=16'd3;
end
16'd129:begin
sp<=sp-1;pc<=ret_stack[sp-1];
end
16'd130:begin
pc<=16'd131;
if(explicit_fail!=0 || mismatch!=0)pc<=16'd134;
end
16'd131:begin
pc<=16'd132;
codec_vec<=1376;codec_bytes<=11264;codec_len<=k;
end
16'd132:begin
pc<=16'd133;
ret_stack[sp]<=16'd133;sp<=sp+1;
pc<=16'd55;
end
16'd133:begin
pc<=16'd134;
pc<=16'd136;
end
16'd134:begin
pc<=16'd135;
codec_vec<=1392;codec_bytes<=11264;codec_len<=k;
end
16'd135:begin
pc<=16'd136;
ret_stack[sp]<=16'd136;sp<=sp+1;
pc<=16'd55;
end
16'd136:begin
pc<=16'd137;
hash_variant<=1;
end
16'd137:begin
pc<=16'd138;
hash_len<=pklen+vk+ctlen;
end
16'd138:begin
pc<=16'd139;
ret_stack[sp]<=16'd139;sp<=sp+1;
pc<=16'd25;
end
16'd139:begin
sp<=sp-1;pc<=ret_stack[sp-1];
end
16'd140:begin
pc<=16'd141;
explicit_fail<=0;mismatch<=0;obj_pos<=0;pkbase<=0;ctbase<=0;
end
16'd141:begin
pc<=16'd142;
case(level)
0:begin n<=121;m<=67;k<=4;bpe<=9;blo<=8;bhi<=3;vn<=1014;vk<=34;pklen<=1078;sklen<=1176;ctlen<=2092;wx<=4;wy<=5;wr1<=5;wr2<=5;we<=8;radius<=53;cap<=58;end
1:begin n<=161;m<=83;k<=4;bpe<=11;blo<=10;bhi<=3;vn<=1671;vk<=42;pklen<=1735;sklen<=1841;ctlen<=3406;wx<=5;wy<=5;wr1<=6;wr2<=6;we<=8;radius<=68;cap<=78;end
2:begin n<=221;m<=127;k<=5;bpe<=16;blo<=15;bhi<=7;vn<=3509;vk<=80;pklen<=3573;sklen<=3717;ctlen<=7082;wx<=6;wy<=6;wr1<=7;wr2<=8;we<=8;radius<=98;cap<=108;end
endcase
end
16'd142:begin
pc<=16'd143;
outbase<=(operation==0)?0:((operation==1)?4096:12288);ctcanbase<=(operation==1)?4096:sklen;inlen<=(operation==0)?0:((operation==1)?pklen:sklen+ctlen);outlen<=(operation==0)?pklen+sklen:((operation==1)?ctlen+64:64);
end
16'd143:begin
pc<=16'd144;
if(operation==0)pc<=16'd165;
end
16'd144:begin
pc<=16'd145;
if(obj_valid)obj_pos<=obj_pos+8;
if(!obj_valid || obj_pos+8<inlen)pc<=16'd144;
end
16'd145:begin
pc<=16'd146;
if(operation==2)pc<=16'd193;
end
16'd146:begin
pc<=16'd147;
pkbase<=0;
end
16'd147:begin
pc<=16'd148;
bc_src<=pkbase+vn;bc_dst<=11520;bc_len<=64;
end
16'd148:begin
pc<=16'd149;
ret_stack[sp]<=16'd149;sp<=sp+1;
pc<=16'd3;
end
16'd149:begin
pc<=16'd150;
codec_vec<=672;codec_bytes<=pkbase;codec_len<=n;
end
16'd150:begin
pc<=16'd151;
ret_stack[sp]<=16'd151;sp<=sp+1;
pc<=16'd58;
end
16'd151:begin
pc<=16'd152;
ret_stack[sp]<=16'd152;sp<=sp+1;
pc<=16'd85;
end
16'd152:begin
pc<=16'd153;
vec_dst<=1376;vec_len<=k;vec_ctx<=3;
end
16'd153:begin
pc<=16'd154;
ret_stack[sp]<=16'd154;sp<=sp+1;
pc<=16'd32;
end
16'd154:begin
pc<=16'd155;
rnd_ctx<=3;rnd_len<=64;
end
16'd155:begin
pc<=16'd156;
ret_stack[sp]<=16'd156;sp<=sp+1;
pc<=16'd6;
end
16'd156:begin
pc<=16'd157;
bc_src<=11776;bc_dst<=11648;bc_len<=64;
end
16'd157:begin
pc<=16'd158;
ret_stack[sp]<=16'd158;sp<=sp+1;
pc<=16'd3;
end
16'd158:begin
pc<=16'd159;
ret_stack[sp]<=16'd159;sp<=sp+1;
pc<=16'd115;
end
16'd159:begin
pc<=16'd160;
ret_stack[sp]<=16'd160;sp<=sp+1;
pc<=16'd92;
end
16'd160:begin
pc<=16'd161;
ret_stack[sp]<=16'd161;sp<=sp+1;
pc<=16'd123;
end
16'd161:begin
pc<=16'd162;
ret_stack[sp]<=16'd162;sp<=sp+1;
pc<=16'd130;
end
16'd162:begin
pc<=16'd163;
bc_src<=11840;bc_dst<=outbase+ctlen;bc_len<=64;
end
16'd163:begin
pc<=16'd164;
ret_stack[sp]<=16'd164;sp<=sp+1;
pc<=16'd3;
end
16'd164:begin
pc<=16'd165;
pc<=16'd246;
end
16'd165:begin
pc<=16'd166;
pkbase<=outbase;
end
16'd166:begin
pc<=16'd167;
rnd_ctx<=3;rnd_len<=64;
end
16'd167:begin
pc<=16'd168;
ret_stack[sp]<=16'd168;sp<=sp+1;
pc<=16'd6;
end
16'd168:begin
pc<=16'd169;
bc_src<=11776;bc_dst<=11584;bc_len<=64;
end
16'd169:begin
pc<=16'd170;
ret_stack[sp]<=16'd170;sp<=sp+1;
pc<=16'd3;
end
16'd170:begin
pc<=16'd171;
rnd_ctx<=3;rnd_len<=64;
end
16'd171:begin
pc<=16'd172;
ret_stack[sp]<=16'd172;sp<=sp+1;
pc<=16'd6;
end
16'd172:begin
pc<=16'd173;
bc_src<=11776;bc_dst<=11520;bc_len<=64;
end
16'd173:begin
pc<=16'd174;
ret_stack[sp]<=16'd174;sp<=sp+1;
pc<=16'd3;
end
16'd174:begin
pc<=16'd175;
ret_stack[sp]<=16'd175;sp<=sp+1;
pc<=16'd76;
end
16'd175:begin
pc<=16'd176;
ret_stack[sp]<=16'd176;sp<=sp+1;
pc<=16'd85;
end
16'd176:begin
pc<=16'd177;
ring_a<=448;ring_b<=3840;ring_c<=672;
end
16'd177:begin
pc<=16'd178;
ret_stack[sp]<=16'd178;sp<=sp+1;
pc<=16'd64;
end
16'd178:begin
pc<=16'd179;
add_a<=672;add_b<=0;add_c<=672;add_len<=n;
end
16'd179:begin
pc<=16'd180;
ret_stack[sp]<=16'd180;sp<=sp+1;
pc<=16'd61;
end
16'd180:begin
pc<=16'd181;
codec_vec<=672;codec_bytes<=pkbase;codec_len<=n;
end
16'd181:begin
pc<=16'd182;
ret_stack[sp]<=16'd182;sp<=sp+1;
pc<=16'd55;
end
16'd182:begin
pc<=16'd183;
bc_src<=11520;bc_dst<=pkbase+vn;bc_len<=64;
end
16'd183:begin
pc<=16'd184;
ret_stack[sp]<=16'd184;sp<=sp+1;
pc<=16'd3;
end
16'd184:begin
pc<=16'd185;
vec_dst<=1392;vec_len<=k;vec_ctx<=3;
end
16'd185:begin
pc<=16'd186;
ret_stack[sp]<=16'd186;sp<=sp+1;
pc<=16'd32;
end
16'd186:begin
pc<=16'd187;
bc_src<=11584;bc_dst<=outbase+pklen;bc_len<=64;
end
16'd187:begin
pc<=16'd188;
ret_stack[sp]<=16'd188;sp<=sp+1;
pc<=16'd3;
end
16'd188:begin
pc<=16'd189;
codec_vec<=1392;codec_bytes<=outbase+pklen+64;codec_len<=k;
end
16'd189:begin
pc<=16'd190;
ret_stack[sp]<=16'd190;sp<=sp+1;
pc<=16'd55;
end
16'd190:begin
pc<=16'd191;
bc_src<=outbase;bc_dst<=outbase+pklen+64+vk;bc_len<=pklen;
end
16'd191:begin
pc<=16'd192;
ret_stack[sp]<=16'd192;sp<=sp+1;
pc<=16'd3;
end
16'd192:begin
pc<=16'd193;
pc<=16'd246;
end
16'd193:begin
pc<=16'd194;
pkbase<=64+vk;ctbase<=sklen;
end
16'd194:begin
pc<=16'd195;
bc_src<=0;bc_dst<=11584;bc_len<=64;
end
16'd195:begin
pc<=16'd196;
ret_stack[sp]<=16'd196;sp<=sp+1;
pc<=16'd3;
end
16'd196:begin
pc<=16'd197;
bc_src<=pkbase+vn;bc_dst<=11520;bc_len<=64;
end
16'd197:begin
pc<=16'd198;
ret_stack[sp]<=16'd198;sp<=sp+1;
pc<=16'd3;
end
16'd198:begin
pc<=16'd199;
bc_src<=ctbase+2*vn;bc_dst<=11648;bc_len<=64;
end
16'd199:begin
pc<=16'd200;
ret_stack[sp]<=16'd200;sp<=sp+1;
pc<=16'd3;
end
16'd200:begin
pc<=16'd201;
codec_vec<=1392;codec_bytes<=64;codec_len<=k;
end
16'd201:begin
pc<=16'd202;
ret_stack[sp]<=16'd202;sp<=sp+1;
pc<=16'd58;
end
16'd202:begin
pc<=16'd203;
codec_vec<=672;codec_bytes<=pkbase;codec_len<=n;
end
16'd203:begin
pc<=16'd204;
ret_stack[sp]<=16'd204;sp<=sp+1;
pc<=16'd58;
end
16'd204:begin
pc<=16'd205;
codec_vec<=896;codec_bytes<=ctbase;codec_len<=n;
end
16'd205:begin
pc<=16'd206;
ret_stack[sp]<=16'd206;sp<=sp+1;
pc<=16'd58;
end
16'd206:begin
pc<=16'd207;
codec_vec<=1120;codec_bytes<=ctbase+vn;codec_len<=n;
end
16'd207:begin
pc<=16'd208;
ret_stack[sp]<=16'd208;sp<=sp+1;
pc<=16'd58;
end
16'd208:begin
pc<=16'd209;
ret_stack[sp]<=16'd209;sp<=sp+1;
pc<=16'd123;
end
16'd209:begin
pc<=16'd210;
ret_stack[sp]<=16'd210;sp<=sp+1;
pc<=16'd76;
end
16'd210:begin
pc<=16'd211;
ret_stack[sp]<=16'd211;sp<=sp+1;
pc<=16'd85;
end
16'd211:begin
pc<=16'd212;
ring_a<=896;ring_b<=3840;ring_c<=0;
end
16'd212:begin
pc<=16'd213;
ret_stack[sp]<=16'd213;sp<=sp+1;
pc<=16'd64;
end
16'd213:begin
pc<=16'd214;
add_a<=0;add_b<=1120;add_c<=0;add_len<=n;
end
16'd214:begin
pc<=16'd215;
ret_stack[sp]<=16'd215;sp<=sp+1;
pc<=16'd61;
end
16'd215:begin
pc<=16'd216;
ret_stack[sp]<=16'd216;sp<=sp+1;
pc<=16'd70;
end
16'd216:begin
pc<=16'd217;
ret_stack[sp]<=16'd217;sp<=sp+1;
pc<=16'd115;
end
16'd217:begin
pc<=16'd218;
ret_stack[sp]<=16'd218;sp<=sp+1;
pc<=16'd92;
end
16'd218:begin
pc<=16'd219;
codec_vec<=896;codec_bytes<=outbase;codec_len<=n;
end
16'd219:begin
pc<=16'd220;
ret_stack[sp]<=16'd220;sp<=sp+1;
pc<=16'd55;
end
16'd220:begin
pc<=16'd221;
cmp_i<=0;
end
16'd221:begin
pc<=16'd222;
end
16'd222:begin
pc<=16'd223;
cmp_canon_base<=ctcanbase+0;
end
16'd223:begin
pc<=16'd224;
end
16'd224:begin
pc<=16'd225;
cmp_word_lo<=b_rd;
end
16'd225:begin
pc<=16'd226;
end
16'd226:begin
pc<=16'd227;
cmp_word_hi<=b_rd;
end
16'd227:begin
pc<=16'd228;
end
16'd228:begin
pc<=16'd229;
if(((({cmp_word_hi,cmp_word_lo}>>((cmp_canon_base&7)*8))^b_rd)&((vn-cmp_i>=8)?64'hffffffffffffffff:((64'b1<<((vn-cmp_i)*8))-1)))!=0)mismatch<=1;cmp_word_lo<=cmp_word_hi;cmp_i<=cmp_i+8;
end
16'd229:begin
pc<=16'd230;
if(cmp_i<vn)pc<=16'd225;
end
16'd230:begin
pc<=16'd231;
codec_vec<=1120;codec_bytes<=outbase;codec_len<=n;
end
16'd231:begin
pc<=16'd232;
ret_stack[sp]<=16'd232;sp<=sp+1;
pc<=16'd55;
end
16'd232:begin
pc<=16'd233;
cmp_i<=0;
end
16'd233:begin
pc<=16'd234;
end
16'd234:begin
pc<=16'd235;
cmp_canon_base<=ctcanbase+vn;
end
16'd235:begin
pc<=16'd236;
end
16'd236:begin
pc<=16'd237;
cmp_word_lo<=b_rd;
end
16'd237:begin
pc<=16'd238;
end
16'd238:begin
pc<=16'd239;
cmp_word_hi<=b_rd;
end
16'd239:begin
pc<=16'd240;
end
16'd240:begin
pc<=16'd241;
if(((({cmp_word_hi,cmp_word_lo}>>((cmp_canon_base&7)*8))^b_rd)&((vn-cmp_i>=8)?64'hffffffffffffffff:((64'b1<<((vn-cmp_i)*8))-1)))!=0)mismatch<=1;cmp_word_lo<=cmp_word_hi;cmp_i<=cmp_i+8;
end
16'd241:begin
pc<=16'd242;
if(cmp_i<vn)pc<=16'd237;
end
16'd242:begin
pc<=16'd243;
ret_stack[sp]<=16'd243;sp<=sp+1;
pc<=16'd130;
end
16'd243:begin
pc<=16'd244;
bc_src<=11840;bc_dst<=outbase;bc_len<=64;
end
16'd244:begin
pc<=16'd245;
ret_stack[sp]<=16'd245;sp<=sp+1;
pc<=16'd3;
end
16'd245:begin
pc<=16'd246;
pc<=16'd246;
end
16'd246:begin
pc<=16'd247;
busy<=0;done<=1;result_bytes<=outlen[15:0];
pc<=16'd247;
end
16'd247:begin
pc<=16'd248;
pc<=16'd247;
end
default:begin busy<=0;done<=0;pc<=16'd247;end
endcase
end
end
end
endmodule
`default_nettype wire
