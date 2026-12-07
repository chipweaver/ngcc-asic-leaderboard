// Every field-vector access uses the physical synchronous single-port SRAM.
// Dead reference diagnostic evaluations have no consumers and are omitted.
module bag_decoder_shared(input wire clk,rst_n,input wire [1:0] param,
 input wire load_valid,load_kind,input wire [7:0] load_index,
 input wire [130:0] load_data,output wire load_ready,
 input wire start,output wire ready,output reg done,
 input wire [2:0] result_index,output wire [130:0] result_data,
 output reg mem_en,mem_we,output reg [10:0] mem_addr,
 output reg [143:0] mem_wdata,input wire [143:0] mem_rdata,
 output reg [5:0] ext_req_valid,input wire [5:0] ext_req_ready,
 output reg [11:0] ext_op,output reg [785:0] ext_a,ext_b,
 input wire [5:0] ext_rsp_valid,output reg [5:0] ext_rsp_ready,
 input wire [785:0] ext_result);
reg busy;
reg [1:0] p;
reg [15:0] pc,retpc[0:7];
reg [3:0] sp;
reg [130:0] retval,message[0:3];
reg signed [8:0] M,NP,N,K,KG,EPS;
reg signed [8:0] degree[0:10];
reg gf_valid,gf_take;
reg [1:0] gf_op;
reg [130:0] gf_a,gf_b;
reg [130:0] fast_square_a,fast_ann_prev;
reg signed [8:0] fast_sax_degree;
wire [130:0] fast_square_y=fast_square(fast_square_a,p);
wire gf_ready,gf_rsp;
wire [130:0] gf_result;
assign ready=rst_n && !busy;
assign load_ready=ready && !start;
assign result_data=(rst_n && done && result_index<4) ? message[result_index] : 131'b0;
assign gf_ready=ext_req_ready[0];
assign gf_rsp=ext_rsp_valid[0];
assign gf_result=ext_result[130:0];
function automatic signed [15:0] base(input signed [15:0] q);
begin case(q)
0:base=0;1:base=630;2:base=758;3:base=886;4:base=906;
5:base=926;6:base=946;7:base=966;8:base=1094;9:base=1222;10:base=1350;
default:base=0;
endcase end endfunction
function automatic signed [15:0] cap(input signed [15:0] q);
begin case(q) 3,4,5,6,10:cap=20;default:cap=128;endcase end endfunction
function automatic signed [15:0] lead(input [130:0] v);
integer k;
begin lead=0;for(k=0;k<131;k=k+1) if(v[k]) lead=k;end endfunction
function automatic [130:0] mask(input [130:0] v,input [1:0] pp);
begin case(pp)
0:mask={{84{1'b0}},v[46:0]};1:mask={{52{1'b0}},v[78:0]};
2:mask={{28{1'b0}},v[102:0]};3:mask=v;
endcase end endfunction

reg eval_active,eval_read_pending,eval_q_head,eval_q_tail;
reg [1:0] eval_q_count;
reg [7:0] eval_fetch,eval_total,eval_received,eval_read_index;
reg [130:0] eval_next_power,eval_read_power,eval_sum;
reg [130:0] eval_q_coeff[0:1],eval_q_power[0:1];
reg [7:0] eval_q_index[0:1],eval_lane_tag[0:5];
reg [5:0] eval_lane_busy;
reg eval_req_pick,eval_rsp_pick;
reg [2:0] eval_req_lane,eval_rsp_lane;
integer eval_scan;
wire eval_pop=eval_active && eval_req_pick;
wire eval_push=eval_active && eval_read_pending;
wire eval_take=eval_active && eval_rsp_pick;
// Reserve a queue slot for the synchronous read already in flight.
wire eval_fetch_issue=eval_active && eval_fetch<eval_total &&
 (({1'b0,eval_q_count}+eval_read_pending-eval_pop)<3'd2);
wire [130:0] eval_return=ext_result[131*eval_rsp_lane+:131];
function automatic [130:0] fast_square(input [130:0] x,input [1:0] pp);
begin
fast_square=0;
case(pp)
0:begin
 fast_square[0] = x[0];
 fast_square[1] = x[24] ^ x[45];
 fast_square[2] = x[1];
 fast_square[3] = x[25] ^ x[46];
 fast_square[4] = x[2];
 fast_square[5] = x[26];
 fast_square[6] = x[3] ^ x[24] ^ x[45];
 fast_square[7] = x[27];
 fast_square[8] = x[4] ^ x[25] ^ x[46];
 fast_square[9] = x[28];
 fast_square[10] = x[5] ^ x[26];
 fast_square[11] = x[29];
 fast_square[12] = x[6] ^ x[27];
 fast_square[13] = x[30];
 fast_square[14] = x[7] ^ x[28];
 fast_square[15] = x[31];
 fast_square[16] = x[8] ^ x[29];
 fast_square[17] = x[32];
 fast_square[18] = x[9] ^ x[30];
 fast_square[19] = x[33];
 fast_square[20] = x[10] ^ x[31];
 fast_square[21] = x[34];
 fast_square[22] = x[11] ^ x[32];
 fast_square[23] = x[35];
 fast_square[24] = x[12] ^ x[33];
 fast_square[25] = x[36];
 fast_square[26] = x[13] ^ x[34];
 fast_square[27] = x[37];
 fast_square[28] = x[14] ^ x[35];
 fast_square[29] = x[38];
 fast_square[30] = x[15] ^ x[36];
 fast_square[31] = x[39];
 fast_square[32] = x[16] ^ x[37];
 fast_square[33] = x[40];
 fast_square[34] = x[17] ^ x[38];
 fast_square[35] = x[41];
 fast_square[36] = x[18] ^ x[39];
 fast_square[37] = x[42];
 fast_square[38] = x[19] ^ x[40];
 fast_square[39] = x[43];
 fast_square[40] = x[20] ^ x[41];
 fast_square[41] = x[44];
 fast_square[42] = x[21] ^ x[42];
 fast_square[43] = x[45];
 fast_square[44] = x[22] ^ x[43];
 fast_square[45] = x[46];
 fast_square[46] = x[23] ^ x[44];
end
1:begin
 fast_square[0] = x[0];
 fast_square[1] = x[40] ^ x[75];
 fast_square[2] = x[1];
 fast_square[3] = x[41] ^ x[76];
 fast_square[4] = x[2];
 fast_square[5] = x[42] ^ x[77];
 fast_square[6] = x[3];
 fast_square[7] = x[43] ^ x[78];
 fast_square[8] = x[4];
 fast_square[9] = x[44];
 fast_square[10] = x[5] ^ x[40] ^ x[75];
 fast_square[11] = x[45];
 fast_square[12] = x[6] ^ x[41] ^ x[76];
 fast_square[13] = x[46];
 fast_square[14] = x[7] ^ x[42] ^ x[77];
 fast_square[15] = x[47];
 fast_square[16] = x[8] ^ x[43] ^ x[78];
 fast_square[17] = x[48];
 fast_square[18] = x[9] ^ x[44];
 fast_square[19] = x[49];
 fast_square[20] = x[10] ^ x[45];
 fast_square[21] = x[50];
 fast_square[22] = x[11] ^ x[46];
 fast_square[23] = x[51];
 fast_square[24] = x[12] ^ x[47];
 fast_square[25] = x[52];
 fast_square[26] = x[13] ^ x[48];
 fast_square[27] = x[53];
 fast_square[28] = x[14] ^ x[49];
 fast_square[29] = x[54];
 fast_square[30] = x[15] ^ x[50];
 fast_square[31] = x[55];
 fast_square[32] = x[16] ^ x[51];
 fast_square[33] = x[56];
 fast_square[34] = x[17] ^ x[52];
 fast_square[35] = x[57];
 fast_square[36] = x[18] ^ x[53];
 fast_square[37] = x[58];
 fast_square[38] = x[19] ^ x[54];
 fast_square[39] = x[59];
 fast_square[40] = x[20] ^ x[55];
 fast_square[41] = x[60];
 fast_square[42] = x[21] ^ x[56];
 fast_square[43] = x[61];
 fast_square[44] = x[22] ^ x[57];
 fast_square[45] = x[62];
 fast_square[46] = x[23] ^ x[58];
 fast_square[47] = x[63];
 fast_square[48] = x[24] ^ x[59];
 fast_square[49] = x[64];
 fast_square[50] = x[25] ^ x[60];
 fast_square[51] = x[65];
 fast_square[52] = x[26] ^ x[61];
 fast_square[53] = x[66];
 fast_square[54] = x[27] ^ x[62];
 fast_square[55] = x[67];
 fast_square[56] = x[28] ^ x[63];
 fast_square[57] = x[68];
 fast_square[58] = x[29] ^ x[64];
 fast_square[59] = x[69];
 fast_square[60] = x[30] ^ x[65];
 fast_square[61] = x[70];
 fast_square[62] = x[31] ^ x[66];
 fast_square[63] = x[71];
 fast_square[64] = x[32] ^ x[67];
 fast_square[65] = x[72];
 fast_square[66] = x[33] ^ x[68];
 fast_square[67] = x[73];
 fast_square[68] = x[34] ^ x[69];
 fast_square[69] = x[74];
 fast_square[70] = x[35] ^ x[70];
 fast_square[71] = x[75];
 fast_square[72] = x[36] ^ x[71];
 fast_square[73] = x[76];
 fast_square[74] = x[37] ^ x[72];
 fast_square[75] = x[77];
 fast_square[76] = x[38] ^ x[73];
 fast_square[77] = x[78];
 fast_square[78] = x[39] ^ x[74];
end
2:begin
 fast_square[0] = x[0];
 fast_square[1] = x[52] ^ x[99];
 fast_square[2] = x[1];
 fast_square[3] = x[53] ^ x[100];
 fast_square[4] = x[2];
 fast_square[5] = x[54] ^ x[101];
 fast_square[6] = x[3];
 fast_square[7] = x[55] ^ x[102];
 fast_square[8] = x[4];
 fast_square[9] = x[56];
 fast_square[10] = x[5] ^ x[52] ^ x[99];
 fast_square[11] = x[57];
 fast_square[12] = x[6] ^ x[53] ^ x[100];
 fast_square[13] = x[58];
 fast_square[14] = x[7] ^ x[54] ^ x[101];
 fast_square[15] = x[59];
 fast_square[16] = x[8] ^ x[55] ^ x[102];
 fast_square[17] = x[60];
 fast_square[18] = x[9] ^ x[56];
 fast_square[19] = x[61];
 fast_square[20] = x[10] ^ x[57];
 fast_square[21] = x[62];
 fast_square[22] = x[11] ^ x[58];
 fast_square[23] = x[63];
 fast_square[24] = x[12] ^ x[59];
 fast_square[25] = x[64];
 fast_square[26] = x[13] ^ x[60];
 fast_square[27] = x[65];
 fast_square[28] = x[14] ^ x[61];
 fast_square[29] = x[66];
 fast_square[30] = x[15] ^ x[62];
 fast_square[31] = x[67];
 fast_square[32] = x[16] ^ x[63];
 fast_square[33] = x[68];
 fast_square[34] = x[17] ^ x[64];
 fast_square[35] = x[69];
 fast_square[36] = x[18] ^ x[65];
 fast_square[37] = x[70];
 fast_square[38] = x[19] ^ x[66];
 fast_square[39] = x[71];
 fast_square[40] = x[20] ^ x[67];
 fast_square[41] = x[72];
 fast_square[42] = x[21] ^ x[68];
 fast_square[43] = x[73];
 fast_square[44] = x[22] ^ x[69];
 fast_square[45] = x[74];
 fast_square[46] = x[23] ^ x[70];
 fast_square[47] = x[75];
 fast_square[48] = x[24] ^ x[71];
 fast_square[49] = x[76];
 fast_square[50] = x[25] ^ x[72];
 fast_square[51] = x[77];
 fast_square[52] = x[26] ^ x[73];
 fast_square[53] = x[78];
 fast_square[54] = x[27] ^ x[74];
 fast_square[55] = x[79];
 fast_square[56] = x[28] ^ x[75];
 fast_square[57] = x[80];
 fast_square[58] = x[29] ^ x[76];
 fast_square[59] = x[81];
 fast_square[60] = x[30] ^ x[77];
 fast_square[61] = x[82];
 fast_square[62] = x[31] ^ x[78];
 fast_square[63] = x[83];
 fast_square[64] = x[32] ^ x[79];
 fast_square[65] = x[84];
 fast_square[66] = x[33] ^ x[80];
 fast_square[67] = x[85];
 fast_square[68] = x[34] ^ x[81];
 fast_square[69] = x[86];
 fast_square[70] = x[35] ^ x[82];
 fast_square[71] = x[87];
 fast_square[72] = x[36] ^ x[83];
 fast_square[73] = x[88];
 fast_square[74] = x[37] ^ x[84];
 fast_square[75] = x[89];
 fast_square[76] = x[38] ^ x[85];
 fast_square[77] = x[90];
 fast_square[78] = x[39] ^ x[86];
 fast_square[79] = x[91];
 fast_square[80] = x[40] ^ x[87];
 fast_square[81] = x[92];
 fast_square[82] = x[41] ^ x[88];
 fast_square[83] = x[93];
 fast_square[84] = x[42] ^ x[89];
 fast_square[85] = x[94];
 fast_square[86] = x[43] ^ x[90];
 fast_square[87] = x[95];
 fast_square[88] = x[44] ^ x[91];
 fast_square[89] = x[96];
 fast_square[90] = x[45] ^ x[92];
 fast_square[91] = x[97];
 fast_square[92] = x[46] ^ x[93];
 fast_square[93] = x[98];
 fast_square[94] = x[47] ^ x[94];
 fast_square[95] = x[99];
 fast_square[96] = x[48] ^ x[95];
 fast_square[97] = x[100];
 fast_square[98] = x[49] ^ x[96];
 fast_square[99] = x[101];
 fast_square[100] = x[50] ^ x[97];
 fast_square[101] = x[102];
 fast_square[102] = x[51] ^ x[98];
end
3:begin
 fast_square[0] = x[0] ^ x[127] ^ x[130];
 fast_square[1] = x[66] ^ x[130];
 fast_square[2] = x[1] ^ x[127] ^ x[128] ^ x[130];
 fast_square[3] = x[66] ^ x[67] ^ x[127];
 fast_square[4] = x[2] ^ x[66] ^ x[128] ^ x[129] ^ x[130];
 fast_square[5] = x[67] ^ x[68] ^ x[128];
 fast_square[6] = x[3] ^ x[67] ^ x[129] ^ x[130];
 fast_square[7] = x[68] ^ x[69] ^ x[129];
 fast_square[8] = x[4] ^ x[68] ^ x[127];
 fast_square[9] = x[66] ^ x[69] ^ x[70];
 fast_square[10] = x[5] ^ x[69] ^ x[128];
 fast_square[11] = x[67] ^ x[70] ^ x[71];
 fast_square[12] = x[6] ^ x[70] ^ x[129];
 fast_square[13] = x[68] ^ x[71] ^ x[72];
 fast_square[14] = x[7] ^ x[71] ^ x[130];
 fast_square[15] = x[69] ^ x[72] ^ x[73];
 fast_square[16] = x[8] ^ x[72];
 fast_square[17] = x[70] ^ x[73] ^ x[74];
 fast_square[18] = x[9] ^ x[73];
 fast_square[19] = x[71] ^ x[74] ^ x[75];
 fast_square[20] = x[10] ^ x[74];
 fast_square[21] = x[72] ^ x[75] ^ x[76];
 fast_square[22] = x[11] ^ x[75];
 fast_square[23] = x[73] ^ x[76] ^ x[77];
 fast_square[24] = x[12] ^ x[76];
 fast_square[25] = x[74] ^ x[77] ^ x[78];
 fast_square[26] = x[13] ^ x[77];
 fast_square[27] = x[75] ^ x[78] ^ x[79];
 fast_square[28] = x[14] ^ x[78];
 fast_square[29] = x[76] ^ x[79] ^ x[80];
 fast_square[30] = x[15] ^ x[79];
 fast_square[31] = x[77] ^ x[80] ^ x[81];
 fast_square[32] = x[16] ^ x[80];
 fast_square[33] = x[78] ^ x[81] ^ x[82];
 fast_square[34] = x[17] ^ x[81];
 fast_square[35] = x[79] ^ x[82] ^ x[83];
 fast_square[36] = x[18] ^ x[82];
 fast_square[37] = x[80] ^ x[83] ^ x[84];
 fast_square[38] = x[19] ^ x[83];
 fast_square[39] = x[81] ^ x[84] ^ x[85];
 fast_square[40] = x[20] ^ x[84];
 fast_square[41] = x[82] ^ x[85] ^ x[86];
 fast_square[42] = x[21] ^ x[85];
 fast_square[43] = x[83] ^ x[86] ^ x[87];
 fast_square[44] = x[22] ^ x[86];
 fast_square[45] = x[84] ^ x[87] ^ x[88];
 fast_square[46] = x[23] ^ x[87];
 fast_square[47] = x[85] ^ x[88] ^ x[89];
 fast_square[48] = x[24] ^ x[88];
 fast_square[49] = x[86] ^ x[89] ^ x[90];
 fast_square[50] = x[25] ^ x[89];
 fast_square[51] = x[87] ^ x[90] ^ x[91];
 fast_square[52] = x[26] ^ x[90];
 fast_square[53] = x[88] ^ x[91] ^ x[92];
 fast_square[54] = x[27] ^ x[91];
 fast_square[55] = x[89] ^ x[92] ^ x[93];
 fast_square[56] = x[28] ^ x[92];
 fast_square[57] = x[90] ^ x[93] ^ x[94];
 fast_square[58] = x[29] ^ x[93];
 fast_square[59] = x[91] ^ x[94] ^ x[95];
 fast_square[60] = x[30] ^ x[94];
 fast_square[61] = x[92] ^ x[95] ^ x[96];
 fast_square[62] = x[31] ^ x[95];
 fast_square[63] = x[93] ^ x[96] ^ x[97];
 fast_square[64] = x[32] ^ x[96];
 fast_square[65] = x[94] ^ x[97] ^ x[98];
 fast_square[66] = x[33] ^ x[97];
 fast_square[67] = x[95] ^ x[98] ^ x[99];
 fast_square[68] = x[34] ^ x[98];
 fast_square[69] = x[96] ^ x[99] ^ x[100];
 fast_square[70] = x[35] ^ x[99];
 fast_square[71] = x[97] ^ x[100] ^ x[101];
 fast_square[72] = x[36] ^ x[100];
 fast_square[73] = x[98] ^ x[101] ^ x[102];
 fast_square[74] = x[37] ^ x[101];
 fast_square[75] = x[99] ^ x[102] ^ x[103];
 fast_square[76] = x[38] ^ x[102];
 fast_square[77] = x[100] ^ x[103] ^ x[104];
 fast_square[78] = x[39] ^ x[103];
 fast_square[79] = x[101] ^ x[104] ^ x[105];
 fast_square[80] = x[40] ^ x[104];
 fast_square[81] = x[102] ^ x[105] ^ x[106];
 fast_square[82] = x[41] ^ x[105];
 fast_square[83] = x[103] ^ x[106] ^ x[107];
 fast_square[84] = x[42] ^ x[106];
 fast_square[85] = x[104] ^ x[107] ^ x[108];
 fast_square[86] = x[43] ^ x[107];
 fast_square[87] = x[105] ^ x[108] ^ x[109];
 fast_square[88] = x[44] ^ x[108];
 fast_square[89] = x[106] ^ x[109] ^ x[110];
 fast_square[90] = x[45] ^ x[109];
 fast_square[91] = x[107] ^ x[110] ^ x[111];
 fast_square[92] = x[46] ^ x[110];
 fast_square[93] = x[108] ^ x[111] ^ x[112];
 fast_square[94] = x[47] ^ x[111];
 fast_square[95] = x[109] ^ x[112] ^ x[113];
 fast_square[96] = x[48] ^ x[112];
 fast_square[97] = x[110] ^ x[113] ^ x[114];
 fast_square[98] = x[49] ^ x[113];
 fast_square[99] = x[111] ^ x[114] ^ x[115];
 fast_square[100] = x[50] ^ x[114];
 fast_square[101] = x[112] ^ x[115] ^ x[116];
 fast_square[102] = x[51] ^ x[115];
 fast_square[103] = x[113] ^ x[116] ^ x[117];
 fast_square[104] = x[52] ^ x[116];
 fast_square[105] = x[114] ^ x[117] ^ x[118];
 fast_square[106] = x[53] ^ x[117];
 fast_square[107] = x[115] ^ x[118] ^ x[119];
 fast_square[108] = x[54] ^ x[118];
 fast_square[109] = x[116] ^ x[119] ^ x[120];
 fast_square[110] = x[55] ^ x[119];
 fast_square[111] = x[117] ^ x[120] ^ x[121];
 fast_square[112] = x[56] ^ x[120];
 fast_square[113] = x[118] ^ x[121] ^ x[122];
 fast_square[114] = x[57] ^ x[121];
 fast_square[115] = x[119] ^ x[122] ^ x[123];
 fast_square[116] = x[58] ^ x[122];
 fast_square[117] = x[120] ^ x[123] ^ x[124];
 fast_square[118] = x[59] ^ x[123];
 fast_square[119] = x[121] ^ x[124] ^ x[125];
 fast_square[120] = x[60] ^ x[124];
 fast_square[121] = x[122] ^ x[125] ^ x[126];
 fast_square[122] = x[61] ^ x[125];
 fast_square[123] = x[123] ^ x[126] ^ x[127];
 fast_square[124] = x[62] ^ x[126];
 fast_square[125] = x[124] ^ x[127] ^ x[128];
 fast_square[126] = x[63] ^ x[127];
 fast_square[127] = x[125] ^ x[128] ^ x[129];
 fast_square[128] = x[64] ^ x[128];
 fast_square[129] = x[126] ^ x[129] ^ x[130];
 fast_square[130] = x[65] ^ x[129];
end
endcase
end endfunction
reg signed [8:0] main_count;
reg [130:0] main_f_a;
reg [130:0] main_f_b;
reg [130:0] main_f_c;
reg [130:0] main_f_candidate;
reg [130:0] main_f_e1;
reg [130:0] main_f_e2;
reg [130:0] main_f_factor;
reg [130:0] main_f_g;
reg [130:0] main_f_inverse;
reg [130:0] main_f_row;
reg [130:0] main_f_u0;
reg [130:0] main_f_u1;
reg [130:0] main_f_v;
reg [130:0] main_f_v0;
reg [130:0] main_f_v1;
reg [130:0] main_f_y;
reg [130:0] main_f_z;
reg signed [8:0] main_i;
reg signed [8:0] main_j;
reg signed [8:0] main_pivot;
reg signed [8:0] main_search;
reg signed [8:0] main_update;
reg [3:0] p_zero_p;
reg [130:0] clear_extent_f_v;
reg signed [8:0] clear_extent_i;
reg signed [8:0] clear_extent_length;
reg [3:0] clear_extent_p;
reg [130:0] p_one_f_v;
reg [3:0] p_one_p;
reg [130:0] degree_update_f_v;
reg signed [8:0] degree_update_j;
reg [3:0] degree_update_p;
reg signed [8:0] degree_update_position;
reg signed [8:0] degree_update_search;
reg [130:0] evaluate_f_c;
reg [130:0] evaluate_f_pow;
reg [130:0] evaluate_f_sum;
reg [130:0] evaluate_f_v;
reg [130:0] evaluate_f_x;
reg signed [8:0] evaluate_i;
reg [3:0] evaluate_p;
reg signed [8:0] annihilate_d;
reg [130:0] annihilate_f_c;
reg [130:0] annihilate_f_factor;
reg [130:0] annihilate_f_new;
reg signed [8:0] annihilate_j;
reg [3:0] annihilate_p;
reg signed [8:0] saxpy_d;
reg [130:0] saxpy_f_old;
reg [130:0] saxpy_f_s;
reg [130:0] saxpy_f_v;
reg signed [8:0] saxpy_j;
reg [3:0] saxpy_o;
reg [3:0] saxpy_p;
reg signed [8:0] scale_d;
reg [130:0] scale_f_c;
reg [130:0] scale_f_s;
reg signed [8:0] scale_i;
reg [3:0] scale_o;
reg [3:0] scale_p;
reg signed [8:0] qexp_d;
reg [130:0] qexp_f_c;
reg signed [8:0] qexp_i;
reg [3:0] qexp_o;
reg [3:0] qexp_p;
reg signed [8:0] qexp_pos;
reg signed [8:0] copy_d;
reg [130:0] copy_f_c;
reg signed [8:0] copy_i;
reg [3:0] copy_o;
reg [3:0] copy_p;
reg signed [8:0] add_d;
reg [130:0] add_f_a;
reg [130:0] add_f_b;
reg [130:0] add_f_c;
reg signed [8:0] add_i;
reg [3:0] add_o;
reg [3:0] add_p;
reg [3:0] add_q;
reg [130:0] compose_f_c;
reg [130:0] compose_f_old;
reg [130:0] compose_f_pow;
reg signed [8:0] compose_i;
reg signed [8:0] compose_j;
reg [3:0] compose_o;
reg [3:0] compose_p;
reg signed [8:0] compose_pd;
reg signed [8:0] compose_pos;
reg [3:0] compose_q;
reg signed [8:0] compose_qd;
reg [3:0] left_div_a;
reg [3:0] left_div_b;
reg signed [8:0] left_div_bd;
reg [130:0] left_div_f_binv;
reg [130:0] left_div_f_c;
reg [130:0] left_div_f_old;
reg [130:0] left_div_f_pow;
reg [130:0] left_div_f_s;
reg signed [8:0] left_div_j;
reg signed [8:0] left_div_pos;
reg [3:0] left_div_q;
reg signed [8:0] left_div_rd;
reg [3:0] left_div_rem;
reg signed [8:0] left_div_roots;
reg signed [8:0] left_div_shift;

// Scalar microinstructions own lane0 and drain their response before returning.
// Vector requests use only genuinely idle+ready lanes. A response stays in its
// actual GF core until this engine selects its owned tag for one XOR return.
always @* begin
 ext_req_valid=0;ext_op=0;ext_a=0;ext_b=0;ext_rsp_ready=0;
 eval_req_pick=0;eval_rsp_pick=0;eval_req_lane=0;eval_rsp_lane=0;
 if(rst_n && busy)begin
  if(eval_active)begin
   for(eval_scan=0;eval_scan<6;eval_scan=eval_scan+1)begin
    ext_a[131*eval_scan+:131]=eval_q_coeff[eval_q_head];
    ext_b[131*eval_scan+:131]=eval_q_power[eval_q_head];
    if(!eval_req_pick && eval_q_count!=0 && !eval_lane_busy[eval_scan] && ext_req_ready[eval_scan])begin
     eval_req_pick=1;eval_req_lane=eval_scan;ext_req_valid[eval_scan]=1;
    end
    if(!eval_rsp_pick && eval_lane_busy[eval_scan] && ext_rsp_valid[eval_scan])begin
     eval_rsp_pick=1;eval_rsp_lane=eval_scan;ext_rsp_ready[eval_scan]=1;
    end
   end
  end else begin
   ext_req_valid[0]=gf_valid;ext_op[1:0]=gf_op;
   ext_a[130:0]=gf_a;ext_b[130:0]=gf_b;ext_rsp_ready[0]=gf_take;
  end
 end
end
// Address/write data are meaningful only on enabled services. Keep them
// independent of reset/idle/control qualification; only en/we retire a service.
always @* begin
 mem_addr=(load_kind ? 1500 : 1370)+load_index;
 mem_wdata={13'b0,mask(load_data,param)};
 case(pc)
  4:begin mem_addr=(16'sd1500 + main_i); end
  6:begin mem_addr=(base(16'sd2) + main_count); mem_wdata={13'b0,main_f_v}; end
  10:begin mem_addr=(base(16'sd1) + main_j); end
  19:begin mem_addr=(base(16'sd1) + main_count); mem_wdata={13'b0,main_f_v}; end
  27:begin mem_addr=(base(16'sd2) + main_i); end
  36:begin mem_addr=(16'sd1500 + main_i); end
  40:begin mem_addr=(16'sd1500 + main_i); mem_wdata={13'b0,main_f_z}; end
  47:begin mem_addr=(16'sd1370 + main_i); end
  53:begin mem_addr=(16'sd1500 + main_i); end
  74:begin mem_addr=(16'sd1370 + main_i); end
  78:begin mem_addr=(16'sd1750 + main_i); mem_wdata={13'b0,main_f_v}; end
  81:begin mem_addr=(16'sd1500 + main_i); end
  84:begin mem_addr=(16'sd1880 + main_i); mem_wdata={13'b0,main_f_v}; end
  92:begin mem_addr=(16'sd1750 + main_j); end
  94:begin mem_addr=(16'sd1880 + main_j); end
  105:begin mem_addr=(16'sd1750 + main_i); end
  107:begin mem_addr=(16'sd1750 + main_i); mem_wdata={13'b0,main_f_u0}; end
  108:begin mem_addr=(16'sd1750 + main_j); mem_wdata={13'b0,main_f_v}; end
  109:begin mem_addr=(16'sd1880 + main_i); end
  111:begin mem_addr=(16'sd1880 + main_i); mem_wdata={13'b0,main_f_u1}; end
  112:begin mem_addr=(16'sd1880 + main_j); mem_wdata={13'b0,main_f_v}; end
  145:begin mem_addr=(16'sd1750 + main_j); end
  147:begin mem_addr=(16'sd1880 + main_j); end
  157:begin mem_addr=(16'sd1880 + main_j); mem_wdata={13'b0,main_f_c}; end
  158:begin mem_addr=(16'sd1750 + main_j); mem_wdata={13'b0,main_f_b}; end
  160:begin mem_addr=(16'sd1880 + main_j); end
  164:begin mem_addr=(16'sd1880 + main_j); mem_wdata={13'b0,main_f_v1}; end
  177:begin mem_addr=(base(16'sd9) + main_i); end
  187:begin mem_addr=base(clear_extent_p)+clear_extent_i; mem_wdata=0; end
  190:begin mem_addr=base(p_one_p); mem_wdata={13'b0,p_one_f_v}; end
  197:begin mem_addr=(base(degree_update_p) + degree_update_j); end
  208:begin mem_addr=base(annihilate_p)+degree[annihilate_p]; end
  209:begin mem_addr=base(annihilate_p)+annihilate_j-2; end
  210:begin mem_addr=base(annihilate_p)+annihilate_j; mem_wdata={13'b0,(gf_result^annihilate_f_new)}; end
  211:begin mem_addr=base(saxpy_p); end
  212:begin mem_addr=base(saxpy_o)+saxpy_j; end
  213:begin mem_addr=base(saxpy_o)+saxpy_j; mem_wdata={13'b0,(gf_result^((saxpy_j<=degree[saxpy_o])?mem_rdata[130:0]:131'b0))}; end
  214:begin mem_addr=base(saxpy_p)+saxpy_j; end
  221:begin mem_addr=(base(scale_p) + scale_i); end
  225:begin mem_addr=(base(scale_o) + scale_i); mem_wdata={13'b0,scale_f_c}; end
  236:begin mem_addr=base(qexp_o); mem_wdata={13'b0,qexp_f_c}; end
  239:begin mem_addr=(base(qexp_p) + qexp_i); end
  247:begin mem_addr=(base(qexp_o) + qexp_pos); mem_wdata={13'b0,qexp_f_c}; end
  255:begin mem_addr=(base(copy_p) + copy_i); end
  257:begin mem_addr=(base(copy_o) + copy_i); mem_wdata={13'b0,copy_f_c}; end
  267:begin mem_addr=(base(add_p) + add_i); end
  272:begin mem_addr=(base(add_q) + add_i); end
  276:begin mem_addr=(base(add_o) + add_i); mem_wdata={13'b0,add_f_c}; end
  288:begin mem_addr=(base(compose_q) + compose_j); end
  300:begin mem_addr=(base(compose_p) + compose_i); end
  304:begin mem_addr=(base(compose_o) + compose_pos); end
  307:begin mem_addr=(base(compose_o) + compose_pos); mem_wdata={13'b0,compose_f_c}; end
  321:begin mem_addr=(base(left_div_b) + left_div_bd); end
  328:begin mem_addr=(base(left_div_rem) + left_div_rd); end
  342:begin mem_addr=(base(left_div_q) + left_div_shift); end
  345:begin mem_addr=(base(left_div_q) + left_div_shift); mem_wdata={13'b0,left_div_f_old}; end
  358:begin mem_addr=(base(left_div_b) + left_div_j); end
  362:begin mem_addr=(base(left_div_rem) + left_div_pos); end
  365:begin mem_addr=(base(left_div_rem) + left_div_pos); mem_wdata={13'b0,left_div_f_c}; end
  default:begin end
 endcase
 if(eval_active)mem_addr=base(evaluate_p)+eval_fetch;
end
always @* begin
 mem_en=0;mem_we=0;
 gf_valid=0;gf_take=0;gf_op=0;gf_a=0;gf_b=0;fast_square_a=0;
 if(rst_n) begin
  if(!busy) begin
   if(load_valid && load_ready) begin
    mem_en=1;mem_we=1;
    
    
   end
  end else begin
   case(pc)
   4:begin mem_en=1; end
   6:begin mem_en=1;mem_we=1; end
   10:begin mem_en=1; end
   19:begin mem_en=1;mem_we=1; end
   27:begin mem_en=1; end
   36:begin mem_en=1; end
   40:begin mem_en=1;mem_we=1; end
   47:begin mem_en=1; end
   53:begin mem_en=1; end
   56:begin gf_valid=1;gf_op=2'd2;gf_a=main_f_a;gf_b=131'b0; end
   57:begin gf_take=1; end
   58:begin gf_valid=1;gf_op=2'd0;gf_a=main_f_b;gf_b=main_f_inverse; end
   59:begin gf_take=1; end
   74:begin mem_en=1; end
   78:begin mem_en=1;mem_we=1; end
   81:begin mem_en=1; end
   84:begin mem_en=1;mem_we=1; end
   92:begin mem_en=1; end
   94:begin mem_en=1; end
   105:begin mem_en=1; end
   107:begin mem_en=1;mem_we=1; end
   108:begin mem_en=1;mem_we=1; end
   109:begin mem_en=1; end
   111:begin mem_en=1;mem_we=1; end
   112:begin mem_en=1;mem_we=1; end
   116:begin gf_valid=1;gf_op=2'd2;gf_a=main_f_u1;gf_b=131'b0; end
   117:begin gf_take=1; end
   118:begin gf_valid=1;gf_op=2'd1;gf_a=main_f_u1;gf_b=131'b0; end
   119:begin gf_take=1; end
   120:begin gf_valid=1;gf_op=2'd0;gf_a=main_f_e1;gf_b=main_f_v; end
   121:begin gf_take=1; end
   122:begin gf_valid=1;gf_op=2'd0;gf_a=main_f_u0;gf_b=main_f_v; end
   123:begin gf_take=1; end
   145:begin mem_en=1; end
   147:begin mem_en=1; end
   149:begin gf_valid=1;gf_op=2'd0;gf_a=main_f_e1;gf_b=main_f_v1; end
   150:begin gf_take=1; end
   151:begin gf_valid=1;gf_op=2'd1;gf_a=main_f_v1;gf_b=131'b0; end
   152:begin gf_take=1; end
   154:begin gf_valid=1;gf_op=2'd0;gf_a=main_f_e2;gf_b=main_f_v1; end
   155:begin gf_take=1; end
   157:begin mem_en=1;mem_we=1; end
   158:begin mem_en=1;mem_we=1; end
   160:begin mem_en=1; end
   162:begin gf_valid=1;gf_op=2'd1;gf_a=main_f_v1;gf_b=131'b0; end
   163:begin gf_take=1; end
   164:begin mem_en=1;mem_we=1; end
   177:begin mem_en=1; end
   187:begin mem_en=1;mem_we=1; end
   190:begin mem_en=1;mem_we=1; end
   197:begin mem_en=1; end
   208:begin mem_en=1; end
   209:begin gf_valid=1;gf_op=0;gf_a=annihilate_f_c;gf_b=annihilate_f_factor;fast_square_a=(annihilate_j>0)?mem_rdata[130:0]:131'b0;if(gf_ready && annihilate_j>1)begin mem_en=1;end end
   210:begin gf_take=1;if(gf_rsp)begin mem_en=1;mem_we=1;end end
   211:begin if(((degree[saxpy_o]>degree[saxpy_p])?degree[saxpy_o]:degree[saxpy_p])>=0)begin mem_en=1;end end
   212:begin gf_valid=1;gf_op=0;gf_a=(saxpy_j<=degree[saxpy_p])?mem_rdata[130:0]:131'b0;gf_b=saxpy_f_s;if(gf_ready)begin mem_en=1;end end
   213:begin gf_take=1;if(gf_rsp)begin mem_en=1;mem_we=1;end end
   214:begin mem_en=1; end
   221:begin mem_en=1; end
   223:begin gf_valid=1;gf_op=2'd0;gf_a=scale_f_c;gf_b=scale_f_s; end
   224:begin gf_take=1; end
   225:begin mem_en=1;mem_we=1; end
   236:begin mem_en=1;mem_we=1; end
   239:begin mem_en=1; end
   241:begin gf_valid=1;gf_op=2'd1;gf_a=qexp_f_c;gf_b=131'b0; end
   242:begin gf_take=1; end
   247:begin mem_en=1;mem_we=1; end
   255:begin mem_en=1; end
   257:begin mem_en=1;mem_we=1; end
   267:begin mem_en=1; end
   272:begin mem_en=1; end
   276:begin mem_en=1;mem_we=1; end
   288:begin mem_en=1; end
   293:begin gf_valid=1;gf_op=2'd1;gf_a=compose_f_pow;gf_b=131'b0; end
   294:begin gf_take=1; end
   300:begin mem_en=1; end
   302:begin gf_valid=1;gf_op=2'd0;gf_a=compose_f_c;gf_b=compose_f_pow; end
   303:begin gf_take=1; end
   304:begin mem_en=1; end
   307:begin mem_en=1;mem_we=1; end
   321:begin mem_en=1; end
   323:begin gf_valid=1;gf_op=2'd2;gf_a=left_div_f_binv;gf_b=131'b0; end
   324:begin gf_take=1; end
   328:begin mem_en=1; end
   330:begin gf_valid=1;gf_op=2'd0;gf_a=left_div_f_s;gf_b=left_div_f_binv; end
   331:begin gf_take=1; end
   338:begin gf_valid=1;gf_op=2'd1;gf_a=left_div_f_s;gf_b=131'b0; end
   339:begin gf_take=1; end
   342:begin mem_en=1; end
   345:begin mem_en=1;mem_we=1; end
   351:begin gf_valid=1;gf_op=2'd1;gf_a=left_div_f_pow;gf_b=131'b0; end
   352:begin gf_take=1; end
   358:begin mem_en=1; end
   360:begin gf_valid=1;gf_op=2'd0;gf_a=left_div_f_c;gf_b=left_div_f_pow; end
   361:begin gf_take=1; end
   362:begin mem_en=1; end
   365:begin mem_en=1;mem_we=1; end
   default:begin end
   endcase

   if(eval_active)begin
    mem_en=eval_fetch_issue;mem_we=0;
    
    fast_square_a=eval_next_power;
   end
  end
 end
end
integer ri;
always @(posedge clk or negedge rst_n) begin
 if(!rst_n) begin
  busy<=0;done<=0;pc<=0;sp<=0;p<=0;M<=0;NP<=0;N<=0;K<=0;KG<=0;EPS<=0;
  retval<=0;fast_ann_prev<=0;fast_sax_degree<=-1;
  for(ri=0;ri<4;ri=ri+1) message[ri]<=0;
  for(ri=0;ri<8;ri=ri+1) retpc[ri]<=0;
  for(ri=0;ri<11;ri=ri+1) degree[ri]<=-1;

  eval_active<=0;eval_read_pending<=0;eval_q_head<=0;eval_q_tail<=0;eval_q_count<=0;
  eval_fetch<=0;eval_total<=0;eval_received<=0;eval_read_index<=0;
  eval_next_power<=0;eval_read_power<=0;eval_sum<=0;eval_lane_busy<=0;
  for(ri=0;ri<2;ri=ri+1)begin eval_q_coeff[ri]<=0;eval_q_power[ri]<=0;eval_q_index[ri]<=0;end
  for(ri=0;ri<6;ri=ri+1)eval_lane_tag[ri]<=0;
  main_count<=0;
  main_f_a<=0;
  main_f_b<=0;
  main_f_c<=0;
  main_f_candidate<=0;
  main_f_e1<=0;
  main_f_e2<=0;
  main_f_factor<=0;
  main_f_g<=0;
  main_f_inverse<=0;
  main_f_row<=0;
  main_f_u0<=0;
  main_f_u1<=0;
  main_f_v<=0;
  main_f_v0<=0;
  main_f_v1<=0;
  main_f_y<=0;
  main_f_z<=0;
  main_i<=0;
  main_j<=0;
  main_pivot<=0;
  main_search<=0;
  main_update<=0;
  p_zero_p<=0;
  clear_extent_f_v<=0;
  clear_extent_i<=0;
  clear_extent_length<=0;
  clear_extent_p<=0;
  p_one_f_v<=0;
  p_one_p<=0;
  degree_update_f_v<=0;
  degree_update_j<=0;
  degree_update_p<=0;
  degree_update_position<=0;
  degree_update_search<=0;
  evaluate_f_c<=0;
  evaluate_f_pow<=0;
  evaluate_f_sum<=0;
  evaluate_f_v<=0;
  evaluate_f_x<=0;
  evaluate_i<=0;
  evaluate_p<=0;
  annihilate_d<=0;
  annihilate_f_c<=0;
  annihilate_f_factor<=0;
  annihilate_f_new<=0;
  annihilate_j<=0;
  annihilate_p<=0;
  saxpy_d<=0;
  saxpy_f_old<=0;
  saxpy_f_s<=0;
  saxpy_f_v<=0;
  saxpy_j<=0;
  saxpy_o<=0;
  saxpy_p<=0;
  scale_d<=0;
  scale_f_c<=0;
  scale_f_s<=0;
  scale_i<=0;
  scale_o<=0;
  scale_p<=0;
  qexp_d<=0;
  qexp_f_c<=0;
  qexp_i<=0;
  qexp_o<=0;
  qexp_p<=0;
  qexp_pos<=0;
  copy_d<=0;
  copy_f_c<=0;
  copy_i<=0;
  copy_o<=0;
  copy_p<=0;
  add_d<=0;
  add_f_a<=0;
  add_f_b<=0;
  add_f_c<=0;
  add_i<=0;
  add_o<=0;
  add_p<=0;
  add_q<=0;
  compose_f_c<=0;
  compose_f_old<=0;
  compose_f_pow<=0;
  compose_i<=0;
  compose_j<=0;
  compose_o<=0;
  compose_p<=0;
  compose_pd<=0;
  compose_pos<=0;
  compose_q<=0;
  compose_qd<=0;
  left_div_a<=0;
  left_div_b<=0;
  left_div_bd<=0;
  left_div_f_binv<=0;
  left_div_f_c<=0;
  left_div_f_old<=0;
  left_div_f_pow<=0;
  left_div_f_s<=0;
  left_div_j<=0;
  left_div_pos<=0;
  left_div_q<=0;
  left_div_rd<=0;
  left_div_rem<=0;
  left_div_roots<=0;
  left_div_shift<=0;
 end else if(!busy) begin
  if(start) begin
   busy<=1;done<=0;p<=param;pc<=0;sp<=0;
   case(param)
   0:begin M<=47;NP<=43;N<=43;K<=3;EPS<=30;KG<=33;end
   1:begin M<=79;NP<=78;N<=78;K<=4;EPS<=54;KG<=58;end
   2:begin M<=103;NP<=103;N<=106;K<=4;EPS<=77;KG<=81;end
   3:begin M<=131;NP<=130;N<=125;K<=4;EPS<=92;KG<=96;end
   endcase
  end
 end else begin
  case(pc)
  0: begin clear_extent_p <= 16'sd2; clear_extent_length <= 16'sd128; retpc[sp] <= 1; sp <= sp+1; pc <= 186; end
  1: begin main_i <= NP; pc <= 2; end
  2: begin main_count <= 16'sd0; pc <= 3; end
  3: begin if (((main_i < (16'sd2 * N)) && (main_count < EPS))) pc <= 4; else pc <= 24; end
  4: begin pc <= 5; end
  5: begin main_f_v <= mem_rdata[130:0]; pc <= 6; end
  6: begin pc <= 7; end
  7: begin main_f_candidate <= main_f_v; pc <= 8; end
  8: begin main_j <= 16'sd0; pc <= 9; end
  9: begin if ((main_j < main_count)) pc <= 10; else pc <= 18; end
  10: begin pc <= 11; end
  11: begin main_f_row <= mem_rdata[130:0]; pc <= 12; end
  12: begin main_pivot <= lead(main_f_row); pc <= 13; end
  13: begin if (((main_f_v >> main_pivot) & 16'sd1)) pc <= 14; else pc <= 16; end
  14: begin main_f_v <= (main_f_v ^ main_f_row); pc <= 15; end
  15: begin pc <= 16; end
  16: begin main_j <= (main_j + 16'sd1); pc <= 17; end
  17: begin pc <= 9; end
  18: begin if ((main_f_v != 16'sd0)) pc <= 19; else pc <= 22; end
  19: begin pc <= 20; end
  20: begin main_count <= (main_count + 16'sd1); pc <= 21; end
  21: begin pc <= 22; end
  22: begin main_i <= (main_i + 16'sd1); pc <= 23; end
  23: begin pc <= 3; end
  24: begin p_one_p <= 16'sd0; retpc[sp] <= 25; sp <= sp+1; pc <= 188; end
  25: begin main_i <= 16'sd0; pc <= 26; end
  26: begin if ((main_i < EPS)) pc <= 27; else pc <= 34; end
  27: begin pc <= 28; end
  28: begin main_f_v <= mem_rdata[130:0]; pc <= 29; end
  29: begin evaluate_p <= 16'sd0; evaluate_f_x <= main_f_v; retpc[sp] <= 30; sp <= sp+1; pc <= 206; end
  30: begin main_f_factor <= retval; pc <= 31; end
  31: begin annihilate_p <= 16'sd0; annihilate_f_factor <= main_f_factor; retpc[sp] <= 32; sp <= sp+1; pc <= 208; end
  32: begin main_i <= (main_i + 16'sd1); pc <= 33; end
  33: begin pc <= 26; end
  34: begin main_i <= 16'sd0; pc <= 35; end
  35: begin if ((main_i < NP)) pc <= 36; else pc <= 43; end
  36: begin pc <= 37; end
  37: begin main_f_v <= mem_rdata[130:0]; pc <= 38; end
  38: begin evaluate_p <= 16'sd0; evaluate_f_x <= main_f_v; retpc[sp] <= 39; sp <= sp+1; pc <= 206; end
  39: begin main_f_z <= retval; pc <= 40; end
  40: begin pc <= 41; end
  41: begin main_i <= (main_i + 16'sd1); pc <= 42; end
  42: begin pc <= 35; end
  43: begin p_one_p <= 16'sd1; retpc[sp] <= 44; sp <= sp+1; pc <= 188; end
  44: begin p_zero_p <= 16'sd2; retpc[sp] <= 45; sp <= sp+1; pc <= 185; end
  45: begin main_i <= 16'sd0; pc <= 46; end
  46: begin if ((main_i < KG)) pc <= 47; else pc <= 64; end
  47: begin pc <= 48; end
  48: begin main_f_g <= mem_rdata[130:0]; pc <= 49; end
  49: begin evaluate_p <= 16'sd1; evaluate_f_x <= main_f_g; retpc[sp] <= 50; sp <= sp+1; pc <= 206; end
  50: begin main_f_a <= retval; pc <= 51; end
  51: begin evaluate_p <= 16'sd2; evaluate_f_x <= main_f_g; retpc[sp] <= 52; sp <= sp+1; pc <= 206; end
  52: begin main_f_b <= retval; pc <= 53; end
  53: begin pc <= 54; end
  54: begin main_f_y <= mem_rdata[130:0]; pc <= 55; end
  55: begin main_f_b <= (main_f_b ^ main_f_y); pc <= 56; end
  56: begin if(gf_ready) pc <= 57; end
  57: begin if(gf_rsp) begin main_f_inverse <= gf_result; pc <= 58; end end
  58: begin if(gf_ready) pc <= 59; end
  59: begin if(gf_rsp) begin main_f_b <= gf_result; pc <= 60; end end
  60: begin saxpy_o <= 16'sd2; saxpy_p <= 16'sd1; saxpy_f_s <= main_f_b; retpc[sp] <= 61; sp <= sp+1; pc <= 211; end
  61: begin annihilate_p <= 16'sd1; annihilate_f_factor <= main_f_a; retpc[sp] <= 62; sp <= sp+1; pc <= 208; end
  62: begin main_i <= (main_i + 16'sd1); pc <= 63; end
  63: begin pc <= 46; end
  64: begin p_one_p <= 16'sd3; retpc[sp] <= 65; sp <= sp+1; pc <= 188; end
  65: begin p_zero_p <= 16'sd4; retpc[sp] <= 66; sp <= sp+1; pc <= 185; end
  66: begin p_zero_p <= 16'sd5; retpc[sp] <= 67; sp <= sp+1; pc <= 185; end
  67: begin p_one_p <= 16'sd6; retpc[sp] <= 68; sp <= sp+1; pc <= 188; end
  68: begin p_zero_p <= 16'sd7; retpc[sp] <= 69; sp <= sp+1; pc <= 185; end
  69: begin p_zero_p <= 16'sd8; retpc[sp] <= 70; sp <= sp+1; pc <= 185; end
  70: begin p_zero_p <= 16'sd9; retpc[sp] <= 71; sp <= sp+1; pc <= 185; end
  71: begin p_zero_p <= 16'sd10; retpc[sp] <= 72; sp <= sp+1; pc <= 185; end
  72: begin main_i <= 16'sd0; pc <= 73; end
  73: begin if ((main_i < NP)) pc <= 74; else pc <= 87; end
  74: begin pc <= 75; end
  75: begin main_f_g <= mem_rdata[130:0]; pc <= 76; end
  76: begin evaluate_p <= 16'sd1; evaluate_f_x <= main_f_g; retpc[sp] <= 77; sp <= sp+1; pc <= 206; end
  77: begin main_f_v <= retval; pc <= 78; end
  78: begin pc <= 79; end
  79: begin evaluate_p <= 16'sd2; evaluate_f_x <= main_f_g; retpc[sp] <= 80; sp <= sp+1; pc <= 206; end
  80: begin main_f_v <= retval; pc <= 81; end
  81: begin pc <= 82; end
  82: begin main_f_y <= mem_rdata[130:0]; pc <= 83; end
  83: begin main_f_v <= (main_f_v ^ main_f_y); pc <= 84; end
  84: begin pc <= 85; end
  85: begin main_i <= (main_i + 16'sd1); pc <= 86; end
  86: begin pc <= 73; end
  87: begin main_i <= KG; pc <= 88; end
  88: begin if ((main_i < NP)) pc <= 89; else pc <= 169; end
  89: begin main_j <= main_i; pc <= 90; end
  90: begin main_search <= 16'sd1; pc <= 91; end
  91: begin if (((main_j < NP) && (main_search != 16'sd0))) pc <= 92; else pc <= 101; end
  92: begin pc <= 93; end
  93: begin main_f_u0 <= mem_rdata[130:0]; pc <= 94; end
  94: begin pc <= 95; end
  95: begin main_f_u1 <= mem_rdata[130:0]; pc <= 96; end
  96: begin if (((main_f_u0 != 16'sd0) && (main_f_u1 == 16'sd0))) pc <= 97; else pc <= 99; end
  97: begin main_j <= (main_j + 16'sd1); pc <= 98; end
  98: begin pc <= 100; end
  99: begin main_search <= 16'sd0; pc <= 100; end
  100: begin pc <= 91; end
  101: begin if ((main_j == NP)) pc <= 102; else pc <= 104; end
  102: begin main_i <= NP; pc <= 103; end
  103: begin pc <= 168; end
  104: begin if ((main_i != main_j)) pc <= 105; else pc <= 114; end
  105: begin pc <= 106; end
  106: begin main_f_v <= mem_rdata[130:0]; pc <= 107; end
  107: begin pc <= 108; end
  108: begin pc <= 109; end
  109: begin pc <= 110; end
  110: begin main_f_v <= mem_rdata[130:0]; pc <= 111; end
  111: begin pc <= 112; end
  112: begin pc <= 113; end
  113: begin pc <= 114; end
  114: begin if ((main_f_u1 != 16'sd0)) pc <= 115; else pc <= 135; end
  115: begin main_update <= 16'sd1; pc <= 116; end
  116: begin if(gf_ready) pc <= 117; end
  117: begin if(gf_rsp) begin main_f_v <= gf_result; pc <= 118; end end
  118: begin if(gf_ready) pc <= 119; end
  119: begin if(gf_rsp) begin main_f_e1 <= gf_result; pc <= 120; end end
  120: begin if(gf_ready) pc <= 121; end
  121: begin if(gf_rsp) begin main_f_e1 <= gf_result; pc <= 122; end end
  122: begin if(gf_ready) pc <= 123; end
  123: begin if(gf_rsp) begin main_f_e2 <= gf_result; pc <= 124; end end
  124: begin scale_o <= 16'sd7; scale_p <= 16'sd4; scale_f_s <= main_f_e1; retpc[sp] <= 125; sp <= sp+1; pc <= 215; end
  125: begin qexp_o <= 16'sd8; qexp_p <= 16'sd4; retpc[sp] <= 126; sp <= sp+1; pc <= 230; end
  126: begin scale_o <= 16'sd9; scale_p <= 16'sd6; scale_f_s <= main_f_e1; retpc[sp] <= 127; sp <= sp+1; pc <= 215; end
  127: begin qexp_o <= 16'sd10; qexp_p <= 16'sd6; retpc[sp] <= 128; sp <= sp+1; pc <= 230; end
  128: begin scale_o <= 16'sd4; scale_p <= 16'sd4; scale_f_s <= main_f_e2; retpc[sp] <= 129; sp <= sp+1; pc <= 215; end
  129: begin add_o <= 16'sd4; add_p <= 16'sd3; add_q <= 16'sd4; retpc[sp] <= 130; sp <= sp+1; pc <= 262; end
  130: begin scale_o <= 16'sd6; scale_p <= 16'sd6; scale_f_s <= main_f_e2; retpc[sp] <= 131; sp <= sp+1; pc <= 215; end
  131: begin add_o <= 16'sd6; add_p <= 16'sd5; add_q <= 16'sd6; retpc[sp] <= 132; sp <= sp+1; pc <= 262; end
  132: begin add_o <= 16'sd3; add_p <= 16'sd7; add_q <= 16'sd8; retpc[sp] <= 133; sp <= sp+1; pc <= 262; end
  133: begin add_o <= 16'sd5; add_p <= 16'sd9; add_q <= 16'sd10; retpc[sp] <= 134; sp <= sp+1; pc <= 262; end
  134: begin pc <= 142; end
  135: begin main_update <= 16'sd2; pc <= 136; end
  136: begin qexp_o <= 16'sd7; qexp_p <= 16'sd4; retpc[sp] <= 137; sp <= sp+1; pc <= 230; end
  137: begin qexp_o <= 16'sd8; qexp_p <= 16'sd6; retpc[sp] <= 138; sp <= sp+1; pc <= 230; end
  138: begin copy_o <= 16'sd4; copy_p <= 16'sd3; retpc[sp] <= 139; sp <= sp+1; pc <= 252; end
  139: begin copy_o <= 16'sd6; copy_p <= 16'sd5; retpc[sp] <= 140; sp <= sp+1; pc <= 252; end
  140: begin copy_o <= 16'sd3; copy_p <= 16'sd7; retpc[sp] <= 141; sp <= sp+1; pc <= 252; end
  141: begin copy_o <= 16'sd5; copy_p <= 16'sd8; retpc[sp] <= 142; sp <= sp+1; pc <= 252; end
  142: begin main_j <= (main_i + 16'sd1); pc <= 143; end
  143: begin if ((main_j < NP)) pc <= 144; else pc <= 167; end
  144: begin if ((main_update == 16'sd1)) pc <= 145; else pc <= 160; end
  145: begin pc <= 146; end
  146: begin main_f_v0 <= mem_rdata[130:0]; pc <= 147; end
  147: begin pc <= 148; end
  148: begin main_f_v1 <= mem_rdata[130:0]; pc <= 149; end
  149: begin if(gf_ready) pc <= 150; end
  150: begin if(gf_rsp) begin main_f_b <= gf_result; pc <= 151; end end
  151: begin if(gf_ready) pc <= 152; end
  152: begin if(gf_rsp) begin main_f_c <= gf_result; pc <= 153; end end
  153: begin main_f_b <= (main_f_b ^ main_f_c); pc <= 154; end
  154: begin if(gf_ready) pc <= 155; end
  155: begin if(gf_rsp) begin main_f_c <= gf_result; pc <= 156; end end
  156: begin main_f_c <= (main_f_c ^ main_f_v0); pc <= 157; end
  157: begin pc <= 158; end
  158: begin pc <= 159; end
  159: begin pc <= 165; end
  160: begin pc <= 161; end
  161: begin main_f_v1 <= mem_rdata[130:0]; pc <= 162; end
  162: begin if(gf_ready) pc <= 163; end
  163: begin if(gf_rsp) begin main_f_v1 <= gf_result; pc <= 164; end end
  164: begin pc <= 165; end
  165: begin main_j <= (main_j + 16'sd1); pc <= 166; end
  166: begin pc <= 143; end
  167: begin main_i <= (main_i + 16'sd1); pc <= 168; end
  168: begin pc <= 88; end
  169: begin compose_o <= 16'sd7; compose_p <= 16'sd4; compose_q <= 16'sd1; retpc[sp] <= 170; sp <= sp+1; pc <= 281; end
  170: begin left_div_q <= 16'sd9; left_div_rem <= 16'sd8; left_div_a <= 16'sd7; left_div_b <= 16'sd6; retpc[sp] <= 171; sp <= sp+1; pc <= 315; end
  171: begin add_o <= 16'sd7; add_p <= 16'sd9; add_q <= 16'sd2; retpc[sp] <= 172; sp <= sp+1; pc <= 262; end
  172: begin left_div_q <= 16'sd9; left_div_rem <= 16'sd8; left_div_a <= 16'sd7; left_div_b <= 16'sd0; retpc[sp] <= 173; sp <= sp+1; pc <= 315; end
  173: begin main_i <= 16'sd0; pc <= 174; end
  174: begin if ((main_i < 16'sd4)) pc <= 175; else pc <= 183; end
  175: begin main_f_v <= 16'sd0; pc <= 176; end
  176: begin if ((main_i <= degree[16'sd9])) pc <= 177; else pc <= 180; end
  177: begin pc <= 178; end
  178: begin main_f_v <= mem_rdata[130:0]; pc <= 179; end
  179: begin pc <= 180; end
  180: begin message[main_i] <= main_f_v;pc <= 181; end
  181: begin main_i <= (main_i + 16'sd1); pc <= 182; end
  182: begin pc <= 174; end
  183: begin busy <= 0; done <= 1; pc <= 0; end
  184: begin pc <= retpc[sp-1];sp <= sp-1; end
  185: begin degree[p_zero_p]<=-1;pc <= retpc[sp-1];sp <= sp-1; end
  186: begin clear_extent_i<=0;if(clear_extent_length<=0)begin degree[clear_extent_p]<=-1;pc <= retpc[sp-1];sp <= sp-1;end else pc<=187; end
  187: begin if(clear_extent_i+1==clear_extent_length)begin degree[clear_extent_p]<=-1;pc <= retpc[sp-1];sp <= sp-1;end else begin clear_extent_i<=clear_extent_i+1;pc<=187;end end
  188: begin p_zero_p <= p_one_p; retpc[sp] <= 189; sp <= sp+1; pc <= 185; end
  189: begin p_one_f_v <= 16'sd1; pc <= 190; end
  190: begin pc <= 191; end
  191: begin degree[p_one_p] <= 16'sd0; pc <= 192; end
  192: begin pc <= retpc[sp-1];sp <= sp-1; end
  193: begin degree[degree_update_p] <= -(16'sd1); pc <= 194; end
  194: begin degree_update_j <= degree_update_position; pc <= 195; end
  195: begin degree_update_search <= 16'sd1; pc <= 196; end
  196: begin if (((degree_update_j >= 16'sd0) && (degree_update_search != 16'sd0))) pc <= 197; else pc <= 205; end
  197: begin pc <= 198; end
  198: begin degree_update_f_v <= mem_rdata[130:0]; pc <= 199; end
  199: begin if ((degree_update_f_v != 16'sd0)) pc <= 200; else pc <= 203; end
  200: begin degree[degree_update_p] <= degree_update_j; pc <= 201; end
  201: begin degree_update_search <= 16'sd0; pc <= 202; end
  202: begin pc <= 204; end
  203: begin degree_update_j <= (degree_update_j - 16'sd1); pc <= 204; end
  204: begin pc <= 196; end
  205: begin pc <= retpc[sp-1];sp <= sp-1; end
  206: begin if(gf_ready && !gf_rsp)begin if(degree[evaluate_p]<0)begin retval<=0;pc <= retpc[sp-1];sp <= sp-1;end else begin eval_active<=1;eval_fetch<=0;eval_received<=0;eval_total<=degree[evaluate_p]+1;eval_next_power<=evaluate_f_x;eval_sum<=0;eval_read_pending<=0;eval_q_count<=0;eval_q_head<=0;eval_q_tail<=0;eval_lane_busy<=0;pc<=207;end end end
  207: begin pc<=pc; end
  208: begin annihilate_d<=degree[annihilate_p];annihilate_j<=degree[annihilate_p]+1;annihilate_f_c<=0;pc<=209; end
  209: begin if(gf_ready)begin annihilate_f_new<=fast_square_y;fast_ann_prev<=(annihilate_j>0)?mem_rdata[130:0]:131'b0;pc<=210;end end
  210: begin if(gf_rsp)begin if(annihilate_j==0)begin degree[annihilate_p]<=annihilate_d+1;pc <= retpc[sp-1];sp <= sp-1;end else begin annihilate_j<=annihilate_j-1;annihilate_f_c<=fast_ann_prev;pc<=209;end end end
  211: begin saxpy_d<=((degree[saxpy_o]>degree[saxpy_p])?degree[saxpy_o]:degree[saxpy_p]);saxpy_j<=0;fast_sax_degree<=-1;if(((degree[saxpy_o]>degree[saxpy_p])?degree[saxpy_o]:degree[saxpy_p])<0)begin degree[saxpy_o]<=-1;pc <= retpc[sp-1];sp <= sp-1;end else pc<=212; end
  212: begin if(gf_ready) pc<=213; end
  213: begin if(gf_rsp)begin if((gf_result^((saxpy_j<=degree[saxpy_o])?mem_rdata[130:0]:131'b0))!=0)fast_sax_degree<=saxpy_j;if(saxpy_j==saxpy_d)begin degree[saxpy_o]<=((gf_result^((saxpy_j<=degree[saxpy_o])?mem_rdata[130:0]:131'b0))!=0)?saxpy_j:fast_sax_degree;pc <= retpc[sp-1];sp <= sp-1;end else begin saxpy_j<=saxpy_j+1;pc<=214;end end end
  214: begin pc<=212; end
  215: begin scale_d <= degree[scale_p]; pc <= 216; end
  216: begin if (((scale_d < 16'sd0) || (scale_f_s == 16'sd0))) pc <= 217; else pc <= 219; end
  217: begin p_zero_p <= scale_o; retpc[sp] <= 218; sp <= sp+1; pc <= 185; end
  218: begin pc <= 229; end
  219: begin scale_i <= 16'sd0; pc <= 220; end
  220: begin if ((scale_i <= scale_d)) pc <= 221; else pc <= 228; end
  221: begin pc <= 222; end
  222: begin scale_f_c <= mem_rdata[130:0]; pc <= 223; end
  223: begin if(gf_ready) pc <= 224; end
  224: begin if(gf_rsp) begin scale_f_c <= gf_result; pc <= 225; end end
  225: begin pc <= 226; end
  226: begin scale_i <= (scale_i + 16'sd1); pc <= 227; end
  227: begin pc <= 220; end
  228: begin degree[scale_o] <= scale_d; pc <= 229; end
  229: begin pc <= retpc[sp-1];sp <= sp-1; end
  230: begin qexp_d <= degree[qexp_p]; pc <= 231; end
  231: begin if ((qexp_d < 16'sd0)) pc <= 232; else pc <= 234; end
  232: begin p_zero_p <= qexp_o; retpc[sp] <= 233; sp <= sp+1; pc <= 185; end
  233: begin pc <= 251; end
  234: begin p_zero_p <= qexp_o; retpc[sp] <= 235; sp <= sp+1; pc <= 185; end
  235: begin qexp_f_c <= 16'sd0; pc <= 236; end
  236: begin pc <= 237; end
  237: begin qexp_i <= 16'sd0; pc <= 238; end
  238: begin if ((qexp_i <= qexp_d)) pc <= 239; else pc <= 250; end
  239: begin pc <= 240; end
  240: begin qexp_f_c <= mem_rdata[130:0]; pc <= 241; end
  241: begin if(gf_ready) pc <= 242; end
  242: begin if(gf_rsp) begin qexp_f_c <= gf_result; pc <= 243; end end
  243: begin qexp_pos <= (qexp_i + 16'sd1); pc <= 244; end
  244: begin if ((qexp_pos >= M)) pc <= 245; else pc <= 247; end
  245: begin qexp_pos <= (qexp_pos - M); pc <= 246; end
  246: begin pc <= 247; end
  247: begin pc <= 248; end
  248: begin qexp_i <= (qexp_i + 16'sd1); pc <= 249; end
  249: begin pc <= 238; end
  250: begin degree_update_p <= qexp_o; degree_update_position <= (qexp_d + 16'sd1); retpc[sp] <= 251; sp <= sp+1; pc <= 193; end
  251: begin pc <= retpc[sp-1];sp <= sp-1; end
  252: begin copy_d <= degree[copy_p]; pc <= 253; end
  253: begin copy_i <= 16'sd0; pc <= 254; end
  254: begin if ((copy_i <= copy_d)) pc <= 255; else pc <= 260; end
  255: begin pc <= 256; end
  256: begin copy_f_c <= mem_rdata[130:0]; pc <= 257; end
  257: begin pc <= 258; end
  258: begin copy_i <= (copy_i + 16'sd1); pc <= 259; end
  259: begin pc <= 254; end
  260: begin degree[copy_o] <= copy_d; pc <= 261; end
  261: begin pc <= retpc[sp-1];sp <= sp-1; end
  262: begin add_d <= ((degree[add_p] > degree[add_q]) ? degree[add_p] : degree[add_q]); pc <= 263; end
  263: begin add_i <= 16'sd0; pc <= 264; end
  264: begin if ((add_i <= add_d)) pc <= 265; else pc <= 279; end
  265: begin add_f_a <= 16'sd0; pc <= 266; end
  266: begin if ((add_i <= degree[add_p])) pc <= 267; else pc <= 270; end
  267: begin pc <= 268; end
  268: begin add_f_a <= mem_rdata[130:0]; pc <= 269; end
  269: begin pc <= 270; end
  270: begin add_f_b <= 16'sd0; pc <= 271; end
  271: begin if ((add_i <= degree[add_q])) pc <= 272; else pc <= 275; end
  272: begin pc <= 273; end
  273: begin add_f_b <= mem_rdata[130:0]; pc <= 274; end
  274: begin pc <= 275; end
  275: begin add_f_c <= (add_f_a ^ add_f_b); pc <= 276; end
  276: begin pc <= 277; end
  277: begin add_i <= (add_i + 16'sd1); pc <= 278; end
  278: begin pc <= 264; end
  279: begin degree_update_p <= add_o; degree_update_position <= add_d; retpc[sp] <= 280; sp <= sp+1; pc <= 193; end
  280: begin pc <= retpc[sp-1];sp <= sp-1; end
  281: begin compose_pd <= degree[compose_p]; pc <= 282; end
  282: begin compose_qd <= degree[compose_q]; pc <= 283; end
  283: begin p_zero_p <= compose_o; retpc[sp] <= 284; sp <= sp+1; pc <= 185; end
  284: begin if (((compose_pd >= 16'sd0) && (compose_qd >= 16'sd0))) pc <= 285; else pc <= 314; end
  285: begin clear_extent_p <= compose_o; clear_extent_length <= ((compose_pd + compose_qd) + 16'sd1); retpc[sp] <= 286; sp <= sp+1; pc <= 186; end
  286: begin compose_j <= 16'sd0; pc <= 287; end
  287: begin if ((compose_j <= compose_qd)) pc <= 288; else pc <= 312; end
  288: begin pc <= 289; end
  289: begin compose_f_pow <= mem_rdata[130:0]; pc <= 290; end
  290: begin compose_i <= 16'sd0; pc <= 291; end
  291: begin if ((compose_i <= compose_pd)) pc <= 292; else pc <= 310; end
  292: begin if ((compose_i != 16'sd0)) pc <= 293; else pc <= 296; end
  293: begin if(gf_ready) pc <= 294; end
  294: begin if(gf_rsp) begin compose_f_pow <= gf_result; pc <= 295; end end
  295: begin pc <= 296; end
  296: begin compose_pos <= (compose_i + compose_j); pc <= 297; end
  297: begin if ((compose_pos >= M)) pc <= 298; else pc <= 300; end
  298: begin compose_pos <= (compose_pos - M); pc <= 299; end
  299: begin pc <= 300; end
  300: begin pc <= 301; end
  301: begin compose_f_c <= mem_rdata[130:0]; pc <= 302; end
  302: begin if(gf_ready) pc <= 303; end
  303: begin if(gf_rsp) begin compose_f_c <= gf_result; pc <= 304; end end
  304: begin pc <= 305; end
  305: begin compose_f_old <= mem_rdata[130:0]; pc <= 306; end
  306: begin compose_f_c <= (compose_f_c ^ compose_f_old); pc <= 307; end
  307: begin pc <= 308; end
  308: begin compose_i <= (compose_i + 16'sd1); pc <= 309; end
  309: begin pc <= 291; end
  310: begin compose_j <= (compose_j + 16'sd1); pc <= 311; end
  311: begin pc <= 287; end
  312: begin degree_update_p <= compose_o; degree_update_position <= (compose_pd + compose_qd); retpc[sp] <= 313; sp <= sp+1; pc <= 193; end
  313: begin pc <= 314; end
  314: begin pc <= retpc[sp-1];sp <= sp-1; end
  315: begin if ((degree[left_div_b] >= 16'sd0)) pc <= 316; else pc <= 372; end
  316: begin p_zero_p <= left_div_q; retpc[sp] <= 317; sp <= sp+1; pc <= 185; end
  317: begin copy_o <= left_div_rem; copy_p <= left_div_a; retpc[sp] <= 318; sp <= sp+1; pc <= 252; end
  318: begin if ((degree[left_div_a] >= degree[left_div_b])) pc <= 319; else pc <= 371; end
  319: begin clear_extent_p <= left_div_q; clear_extent_length <= ((degree[left_div_a] - degree[left_div_b]) + 16'sd1); retpc[sp] <= 320; sp <= sp+1; pc <= 186; end
  320: begin left_div_bd <= degree[left_div_b]; pc <= 321; end
  321: begin pc <= 322; end
  322: begin left_div_f_binv <= mem_rdata[130:0]; pc <= 323; end
  323: begin if(gf_ready) pc <= 324; end
  324: begin if(gf_rsp) begin left_div_f_binv <= gf_result; pc <= 325; end end
  325: begin if ((degree[left_div_rem] >= left_div_bd)) pc <= 326; else pc <= 370; end
  326: begin left_div_rd <= degree[left_div_rem]; pc <= 327; end
  327: begin left_div_shift <= (left_div_rd - left_div_bd); pc <= 328; end
  328: begin pc <= 329; end
  329: begin left_div_f_s <= mem_rdata[130:0]; pc <= 330; end
  330: begin if(gf_ready) pc <= 331; end
  331: begin if(gf_rsp) begin left_div_f_s <= gf_result; pc <= 332; end end
  332: begin left_div_roots <= (M - left_div_bd); pc <= 333; end
  333: begin if ((left_div_bd == 16'sd0)) pc <= 334; else pc <= 336; end
  334: begin left_div_roots <= 16'sd1; pc <= 335; end
  335: begin pc <= 336; end
  336: begin left_div_j <= 16'sd0; pc <= 337; end
  337: begin if ((left_div_j < left_div_roots)) pc <= 338; else pc <= 342; end
  338: begin if(gf_ready) pc <= 339; end
  339: begin if(gf_rsp) begin left_div_f_s <= gf_result; pc <= 340; end end
  340: begin left_div_j <= (left_div_j + 16'sd1); pc <= 341; end
  341: begin pc <= 337; end
  342: begin pc <= 343; end
  343: begin left_div_f_old <= mem_rdata[130:0]; pc <= 344; end
  344: begin left_div_f_old <= (left_div_f_old ^ left_div_f_s); pc <= 345; end
  345: begin pc <= 346; end
  346: begin degree_update_p <= left_div_q; degree_update_position <= ((degree[left_div_q] > left_div_shift) ? degree[left_div_q] : left_div_shift); retpc[sp] <= 347; sp <= sp+1; pc <= 193; end
  347: begin left_div_f_pow <= left_div_f_s; pc <= 348; end
  348: begin left_div_j <= 16'sd0; pc <= 349; end
  349: begin if ((left_div_j <= left_div_bd)) pc <= 350; else pc <= 368; end
  350: begin if ((left_div_j != 16'sd0)) pc <= 351; else pc <= 354; end
  351: begin if(gf_ready) pc <= 352; end
  352: begin if(gf_rsp) begin left_div_f_pow <= gf_result; pc <= 353; end end
  353: begin pc <= 354; end
  354: begin left_div_pos <= (left_div_shift + left_div_j); pc <= 355; end
  355: begin if ((left_div_pos >= M)) pc <= 356; else pc <= 358; end
  356: begin left_div_pos <= (left_div_pos - M); pc <= 357; end
  357: begin pc <= 358; end
  358: begin pc <= 359; end
  359: begin left_div_f_c <= mem_rdata[130:0]; pc <= 360; end
  360: begin if(gf_ready) pc <= 361; end
  361: begin if(gf_rsp) begin left_div_f_c <= gf_result; pc <= 362; end end
  362: begin pc <= 363; end
  363: begin left_div_f_old <= mem_rdata[130:0]; pc <= 364; end
  364: begin left_div_f_c <= (left_div_f_c ^ left_div_f_old); pc <= 365; end
  365: begin pc <= 366; end
  366: begin left_div_j <= (left_div_j + 16'sd1); pc <= 367; end
  367: begin pc <= 349; end
  368: begin degree_update_p <= left_div_rem; degree_update_position <= left_div_rd; retpc[sp] <= 369; sp <= sp+1; pc <= 193; end
  369: begin pc <= 325; end
  370: begin pc <= 371; end
  371: begin pc <= 372; end
  372: begin pc <= retpc[sp-1];sp <= sp-1; end
  default:begin busy<=0;done<=0;pc<=0;end
  endcase

  if(eval_active)begin
   eval_read_pending<=eval_fetch_issue;
   if(eval_fetch_issue)begin
    eval_read_power<=eval_next_power;eval_read_index<=eval_fetch;
    eval_next_power<=fast_square_y;eval_fetch<=eval_fetch+1;
   end
   if(eval_push)begin
    eval_q_coeff[eval_q_tail]<=mem_rdata[130:0];
    eval_q_power[eval_q_tail]<=eval_read_power;
    eval_q_index[eval_q_tail]<=eval_read_index;eval_q_tail<=!eval_q_tail;
   end
   if(eval_pop)begin
    eval_q_head<=!eval_q_head;eval_lane_busy[eval_req_lane]<=1;
    eval_lane_tag[eval_req_lane]<=eval_q_index[eval_q_head];
   end
   case({eval_push,eval_pop})
   2'b10:eval_q_count<=eval_q_count+1;
   2'b01:eval_q_count<=eval_q_count-1;
   default:begin end
   endcase
   if(eval_take)begin
    eval_lane_busy[eval_rsp_lane]<=0;eval_received<=eval_received+1;
    eval_sum<=eval_sum^eval_return;
    if(eval_received+1==eval_total)begin
     retval<=eval_sum^eval_return;eval_active<=0;
     pc<=retpc[sp-1];sp<=sp-1;
    end
   end
  end
 end
end
endmodule
