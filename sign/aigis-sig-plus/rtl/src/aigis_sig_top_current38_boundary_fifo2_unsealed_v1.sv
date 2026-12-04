// Aigis-Sig+ shared ICCS controller. Algorithm derived from supplied reference C.
module aigis_sig_top_current38_boundary_fifo2_unsealed_v1(
  input logic clk,
  input logic rst_n,
  input logic cmd_valid,
  output logic cmd_ready,
  input logic [1:0] cmd_op,
  input logic [1:0] cmd_level,
  input logic [63:0] cmd_mlen,
  input logic [15:0] cmd_siglen,
  output logic busy,
  output logic done,
  output logic [1:0] status,
  output logic [15:0] pk_len,
  output logic [15:0] sk_len,
  output logic [15:0] sig_len,
  output logic [63:0] retry_count,
  output logic in_req_valid,
  input logic in_req_ready,
  output logic [1:0] in_req_kind,
  output logic [63:0] in_req_offset,
  input logic in_rsp_valid,
  output logic in_rsp_ready,
  input logic [31:0] in_rsp_data,
  input logic random_valid,
  output logic random_ready,
  input logic [31:0] random_data,
  input logic result_rd_en,
  input logic [1:0] result_kind,
  input logic [15:0] result_word,
  output logic result_valid,
  output logic [31:0] result_data
);

localparam integer BP=0,BS=5000,BG=15000,BR=25000,BK=25064,BMU=25128,BC=25224,BI=25400,BO=28000;
localparam integer S1=56,S2=63,T0=71,Y=79,Z=86,W=93,W1=101,W0=109,C=117,T=118,T2=119,T3=120;
// Full 4384B virtual work store: 288B metadata registers + 4096B banked SRAM.
// Canonical objects remain in the separate 32KiB object SRAM.
typedef logic [14:0] work_addr_t;
// Work data lives ONLY in authoritative288B metadata + four1024x8 SRAMs.
logic [2303:0] ws_metadata;
logic ws_req_valid,ws_req_ready,ws_req_write,ws_rsp_valid,ws_rsp_ready,ws_rsp_error;
logic [14:0] ws_req_addr;logic [31:0]ws_req_data,ws_rsp_data;logic[3:0]ws_req_keep;
logic[2:0]ws_issue_kind,ws_owner;
localparam[2:0]WS_NONE=0,WS_CODEC_READ=1,WS_OTHER_READ=2,WS_WRITE=3;
logic[14:0]w_addr,wc_src,wc_dst;logic[31:0]w_data,w_read_word;
logic[3:0]w_keep;logic[7:0]w_return,wc_return;logic[13:0]wc_length,wc_offset;
logic[9:0]ws_tail_count;logic[4:0]ws_sign_offset;
logic[31:0]h_flush_word,hash_cache_word;logic[14:0]hash_cache_addr;logic hash_cache_valid;

logic signed [1:0] cv[0:511];
logic [3:0] hc[0:63]; logic [5:0] hpos[0:175];
logic [119:0] signs;
logic [1:0] op,lev; logic [63:0] mlen; logic [15:0] slen,nonce;
logic [3:0] k,l;logic [6:0] seed,crh;logic [4:0] d,zb;logic [3:0] eta2;logic [19:0] gamma1,gamma2,gamma3;logic [7:0] omega;logic [6:0] weight;logic [13:0] pkbytes,skbytes,sigmin,sigmax;
logic [7:0] i;logic [8:0] j;integer r;logic [7:0] pc,ret,hret,cret,sret; logic [14:0] base;logic [13:0] lim,off;logic [5:0] idx;integer cnt,tmp,blockn;logic [7:0] maxblock;logic [9:0] nh;logic [7:0] posn;
logic [15:0] cp_base;logic [6:0] cp_slot;logic [4:0] cp_width;integer cp_bias,cp_idx,cp_bit,cp_next; logic cp_pack;
logic [63:0] packacc; logic [5:0] packbits;logic [14:0] packoff; logic [31:0] rawcoef;
logic [13:0] pending_sig_len;logic [1:0] samp_group;logic samp_partial;
logic [1:0] samp_kind;logic [6:0] samp_slot;logic [7:0] samp_nonce;logic [9:0] samp_i;logic [11:0] samp_bit;logic [9:0] samp_len;integer samp_call,samp_next;logic [21:0] samp_v;logic [4:0] samp_width;logic [3:0] samp_bias;
logic [8:0] chal_i,chal_pos,chal_len,chal_b;logic [2:0] chal_shift;logic [6:0] chal_k;
logic [31:0] msgword; logic msgcached; logic [63:0] msgbase;
logic [1:0] hm; logic [63:0] hinlen,hp; logic [31:0] houtlen,hop; logic [14:0] hib,hob; logic hmsg;
function automatic [63:0] hp_inc64_prefix(input logic [63:0] value);
  logic all_unknown;
  begin
    all_unknown=(^value)^(^value);
    hp_inc64_prefix[0]=(~value[0])^all_unknown;
    hp_inc64_prefix[1]=(value[1]^(&value[0:0]))^all_unknown;
    hp_inc64_prefix[2]=(value[2]^(&value[1:0]))^all_unknown;
    hp_inc64_prefix[3]=(value[3]^(&value[2:0]))^all_unknown;
    hp_inc64_prefix[4]=(value[4]^(&value[3:0]))^all_unknown;
    hp_inc64_prefix[5]=(value[5]^(&value[4:0]))^all_unknown;
    hp_inc64_prefix[6]=(value[6]^(&value[5:0]))^all_unknown;
    hp_inc64_prefix[7]=(value[7]^(&value[6:0]))^all_unknown;
    hp_inc64_prefix[8]=(value[8]^(&value[7:0]))^all_unknown;
    hp_inc64_prefix[9]=(value[9]^(&value[8:0]))^all_unknown;
    hp_inc64_prefix[10]=(value[10]^(&value[9:0]))^all_unknown;
    hp_inc64_prefix[11]=(value[11]^(&value[10:0]))^all_unknown;
    hp_inc64_prefix[12]=(value[12]^(&value[11:0]))^all_unknown;
    hp_inc64_prefix[13]=(value[13]^(&value[12:0]))^all_unknown;
    hp_inc64_prefix[14]=(value[14]^(&value[13:0]))^all_unknown;
    hp_inc64_prefix[15]=(value[15]^(&value[14:0]))^all_unknown;
    hp_inc64_prefix[16]=(value[16]^(&value[15:0]))^all_unknown;
    hp_inc64_prefix[17]=(value[17]^(&value[16:0]))^all_unknown;
    hp_inc64_prefix[18]=(value[18]^(&value[17:0]))^all_unknown;
    hp_inc64_prefix[19]=(value[19]^(&value[18:0]))^all_unknown;
    hp_inc64_prefix[20]=(value[20]^(&value[19:0]))^all_unknown;
    hp_inc64_prefix[21]=(value[21]^(&value[20:0]))^all_unknown;
    hp_inc64_prefix[22]=(value[22]^(&value[21:0]))^all_unknown;
    hp_inc64_prefix[23]=(value[23]^(&value[22:0]))^all_unknown;
    hp_inc64_prefix[24]=(value[24]^(&value[23:0]))^all_unknown;
    hp_inc64_prefix[25]=(value[25]^(&value[24:0]))^all_unknown;
    hp_inc64_prefix[26]=(value[26]^(&value[25:0]))^all_unknown;
    hp_inc64_prefix[27]=(value[27]^(&value[26:0]))^all_unknown;
    hp_inc64_prefix[28]=(value[28]^(&value[27:0]))^all_unknown;
    hp_inc64_prefix[29]=(value[29]^(&value[28:0]))^all_unknown;
    hp_inc64_prefix[30]=(value[30]^(&value[29:0]))^all_unknown;
    hp_inc64_prefix[31]=(value[31]^(&value[30:0]))^all_unknown;
    hp_inc64_prefix[32]=(value[32]^(&value[31:0]))^all_unknown;
    hp_inc64_prefix[33]=(value[33]^(&value[32:0]))^all_unknown;
    hp_inc64_prefix[34]=(value[34]^(&value[33:0]))^all_unknown;
    hp_inc64_prefix[35]=(value[35]^(&value[34:0]))^all_unknown;
    hp_inc64_prefix[36]=(value[36]^(&value[35:0]))^all_unknown;
    hp_inc64_prefix[37]=(value[37]^(&value[36:0]))^all_unknown;
    hp_inc64_prefix[38]=(value[38]^(&value[37:0]))^all_unknown;
    hp_inc64_prefix[39]=(value[39]^(&value[38:0]))^all_unknown;
    hp_inc64_prefix[40]=(value[40]^(&value[39:0]))^all_unknown;
    hp_inc64_prefix[41]=(value[41]^(&value[40:0]))^all_unknown;
    hp_inc64_prefix[42]=(value[42]^(&value[41:0]))^all_unknown;
    hp_inc64_prefix[43]=(value[43]^(&value[42:0]))^all_unknown;
    hp_inc64_prefix[44]=(value[44]^(&value[43:0]))^all_unknown;
    hp_inc64_prefix[45]=(value[45]^(&value[44:0]))^all_unknown;
    hp_inc64_prefix[46]=(value[46]^(&value[45:0]))^all_unknown;
    hp_inc64_prefix[47]=(value[47]^(&value[46:0]))^all_unknown;
    hp_inc64_prefix[48]=(value[48]^(&value[47:0]))^all_unknown;
    hp_inc64_prefix[49]=(value[49]^(&value[48:0]))^all_unknown;
    hp_inc64_prefix[50]=(value[50]^(&value[49:0]))^all_unknown;
    hp_inc64_prefix[51]=(value[51]^(&value[50:0]))^all_unknown;
    hp_inc64_prefix[52]=(value[52]^(&value[51:0]))^all_unknown;
    hp_inc64_prefix[53]=(value[53]^(&value[52:0]))^all_unknown;
    hp_inc64_prefix[54]=(value[54]^(&value[53:0]))^all_unknown;
    hp_inc64_prefix[55]=(value[55]^(&value[54:0]))^all_unknown;
    hp_inc64_prefix[56]=(value[56]^(&value[55:0]))^all_unknown;
    hp_inc64_prefix[57]=(value[57]^(&value[56:0]))^all_unknown;
    hp_inc64_prefix[58]=(value[58]^(&value[57:0]))^all_unknown;
    hp_inc64_prefix[59]=(value[59]^(&value[58:0]))^all_unknown;
    hp_inc64_prefix[60]=(value[60]^(&value[59:0]))^all_unknown;
    hp_inc64_prefix[61]=(value[61]^(&value[60:0]))^all_unknown;
    hp_inc64_prefix[62]=(value[62]^(&value[61:0]))^all_unknown;
    hp_inc64_prefix[63]=(value[63]^(&value[62:0]))^all_unknown;
  end
endfunction
wire [63:0] hp_next_prefix=hp_inc64_prefix(hp);
logic hcv,hcr,hiv,hir,hov,hor,hbusy,hdone,herr,hlast; logic [7:0] hid;logic [31:0] hod;logic [2:0] hash_out_count;logic [3:0]hash_out_keep;
logic pvalid,pready,pdone,perror,pnorm; logic [3:0] pop,pcount; logic [6:0] pdst,pa,pb,paux; logic [31:0] pbound; logic [15:0] phints;
// One accepted Core NTT may outlive the producer PC. Payload tags are owned
// only by yntt_owned, and all lifecycle resets revoke this private token.
logic yntt_owned,yntt_finished,yntt_bad;
logic[31:0] yntt_index;logic[15:0]yntt_nonce;logic[63:0]yntt_attempt;
logic[1:0]yntt_level;logic[6:0]yntt_slot;
wire yntt_terminal=yntt_owned&&!yntt_finished&&pdone;
wire yntt_complete=yntt_owned&&(yntt_finished||yntt_terminal);
wire yntt_wait=yntt_owned&&!yntt_complete;
wire yntt_fault,yntt_binding_good,yntt_check_boundary,yntt_launch_intent;
logic hostv,hostready,hostwe,hostrv; logic [6:0] hostslot; logic [8:0] hostidx; logic signed [31:0] hostwd,hostrd;
wire [7:0] matrix_valid_bus,matrix_ready_bus;
wire [55:0] matrix_slot_bus;wire [71:0] matrix_index_bus;wire [255:0] matrix_value_bus;
wire matrix_command_ready,matrix_busy,matrix_done,matrix_error;
wire [511:0] matrix_seed_bus;
logic matrix_command_valid,matrix_cancel;
logic ch_v,ch_we,ch_rv;logic[6:0]ch_slot;logic[5:0]ch_chunk;logic[255:0]ch_wd,ch_rd;logic ch_ready;
aigis_iccs_boundary_fifo2_trial_v1 #(.OUT_BYTES(4),.OVERLAP_UPDATE(1),.SHADOW_WORD(32)) hash(.clk(clk),.rst_n(rst_n),.cmd_valid(hcv),.cmd_ready(hcr),.cmd_mode(hm),.cmd_inlen(hinlen),.cmd_outlen(houtlen),.in_valid(hiv),.in_ready(hir),.in_data(hid),.out_valid(hov),.out_ready(hor),.out_data(hod),.out_last(hlast),.out_count(hash_out_count),.out_keep(hash_out_keep),.busy(hbusy),.done(hdone),.error(herr));
aigis_poly_core_ntt_full16_burst_trial_v1 u_poly(.bulk_valid(ch_v),.bulk_ready(ch_ready),.bulk_we(ch_we),.bulk_slot(ch_slot),.bulk_chunk(ch_chunk),.bulk_wdata(ch_wd),.bulk_rvalid(ch_rv),.bulk_rdata(ch_rd),.clk(clk),.rst_n(rst_n),.cmd_valid(pvalid),.cmd_ready(pready),.cmd_op(pop),.cmd_level(lev),.cmd_dst(pdst),.cmd_src_a(pa),.cmd_src_b(pb),.cmd_aux(paux),.cmd_count(pcount),.cmd_bound(pbound),.done(pdone),.error(perror),.norm_bad(pnorm),.hint_count(phints),.host_valid(hostv),.host_ready(hostready),.host_we(hostwe),.host_slot(hostslot),.host_index(hostidx),.host_wdata(hostwd),.host_rvalid(hostrv),.host_rdata(hostrd),.matrix_valid(matrix_valid_bus),.matrix_ready(matrix_ready_bus),.matrix_slot(matrix_slot_bus),.matrix_index(matrix_index_bus),.matrix_value(matrix_value_bus));

logic cc_valid,cc_ready,cc_done,cc_error,cp_work;
logic cm_rv,cm_rr,cm_sv,cm_sr,cm_wv,cm_wr;logic[15:0] cm_ra,cm_wa;logic[31:0]cm_sd,cm_wd;
// Private Y owner only. All other commands use the original memory codec path.
wire y_active,y_codec_pending,y_hash_owned,y_codec_owned;
wire y_codec_cmd,y_hash_admit,y_codec_cancel,y_stream_cancel,y_fault,y_joined,y_failure_drained,y_drain_hash,y_drain_input_needed;
wire y_hash_finished,y_codec_finished,y_abort_input_pending;wire[7:0] y_abort_input_data;
wire y_adapter_active,y_stream_done,y_stream_error,y_ticket,y_read_ready,y_rsp_valid,y_hash_ready,y_stream_complete;
wire[8:0] y_input_accepted;wire[31:0] y_rsp_data;wire[9:0] y_issued_words,y_received_words;
wire y_start;
wire y_release;
aigis_y_stream_owner_trial_v1 u_y_owner(.clk(clk),.rst_n(rst_n),.start(y_start),.release_owner(y_release),
 .cfg_input_bytes({2'd0,seed}+{2'd0,crh}+9'd2),.input_accepted(y_input_accepted),.external_abort((ws_rsp_valid&&ws_rsp_error)||yntt_fault),.codec_ready(cc_ready),.codec_done(cc_done),.codec_error(cc_error),
 .hash_cmd_fire(y_active&&hcv&&hcr),.hash_done(hdone),.hash_error(herr),
 .stream_complete(y_stream_done),.stream_error(y_stream_error),.adapter_active(y_adapter_active),.adapter_ticket(y_ticket),
 .input_valid(hiv),.input_ready(hir),.input_data(hid),.abort_input_pending(y_abort_input_pending),.abort_input_data(y_abort_input_data),
 .active(y_active),.codec_pending(y_codec_pending),.hash_owned(y_hash_owned),.codec_owned(y_codec_owned),
 .codec_cmd_valid(y_codec_cmd),.hash_admit_enable(y_hash_admit),.codec_cancel(y_codec_cancel),.stream_cancel(y_stream_cancel),
 .fault(y_fault),.joined(y_joined),.failure_drained(y_failure_drained),.drain_hash(y_drain_hash),.drain_input_needed(y_drain_input_needed),
 .hash_finished(y_hash_finished),.codec_finished(y_codec_finished));
aigis_y_stream_adapter_trial_v1 u_y_stream(.clk(clk),.rst_n(rst_n),.start(y_start),.cancel(y_stream_cancel),
 .cfg_base(16'd28000),.cfg_words({1'b0,zb,4'd0}),.active(y_adapter_active),.stream_done(y_stream_done),.error(y_stream_error),
 .read_valid(y_active&&cm_rv),.read_ready(y_read_ready),.read_addr(cm_ra),
 .rsp_valid(y_rsp_valid),.rsp_ready(cm_sr),.rsp_data(y_rsp_data),
 .stream_valid(y_active&&hov),.stream_ready(y_hash_ready),.stream_data(hod),.stream_count(hash_out_count),.stream_keep(hash_out_keep),.stream_last(hlast),
 .ticket(y_ticket),.issued_words(y_issued_words),.received_words(y_received_words),.complete_this_edge(y_stream_complete));

logic obj_ren,obj_rvalid,obj_wen;logic[12:0]obj_ra,obj_wa;logic[31:0]obj_rdata,obj_wdata;
logic work_rvalid;logic[31:0]work_rdata;
logic [7:0] expected_cseed[0:63];
logic hobj,hcached;logic[31:0]hword;logic [14:0] osrc,odst;logic [13:0] olen,ooff;logic [7:0] oret;
integer hint_bytes;logic[3:0]result_mask;integer result_base,result_length;
logic accept_result;
aigis_object_store u_objects(.clk(clk),.rst_n(rst_n),.rd_en(obj_ren),.rd_addr(obj_ra),.rd_valid(obj_rvalid),.rd_data(obj_rdata),.wr_en(obj_wen),.wr_addr(obj_wa),.wr_data(obj_wdata));
aigis_codec8_y_owner_cancel_trial_v1 u_codec(.clk(clk),.rst_n(rst_n),.cancel(y_codec_cancel),.cmd_valid(cc_valid),.cmd_ready(cc_ready),.cmd_pack(cp_pack),.cmd_slot(cp_slot[6:0]),.cmd_width(cp_width[4:0]),.cmd_bias(cp_bias),.cmd_base(cp_base[15:0]),.done(cc_done),.error(cc_error),.mem_read_valid(cm_rv),.mem_read_ready(cm_rr),.mem_read_addr(cm_ra),.mem_rsp_valid(cm_sv),.mem_rsp_ready(cm_sr),.mem_rsp_data(cm_sd),.mem_write_valid(cm_wv),.mem_write_ready(cm_wr),.mem_write_addr(cm_wa),.mem_write_data(cm_wd),.host_valid(ch_v),.host_ready(ch_ready),.host_we(ch_we),.host_slot(ch_slot),.host_chunk(ch_chunk),.host_wdata(ch_wd),.host_rvalid(ch_rv),.host_rdata(ch_rd));

genvar ms;
generate for(ms=0;ms<64;ms=ms+1)begin:gen_matrix_seed
assign matrix_seed_bus[8*ms+:8]=ws_metadata[8*ms+:8];
end endgenerate
aigis_matrix8_stream_b_received7_draft u_matrix(.clk(clk),.rst_n(rst_n),.cancel(matrix_cancel),.cmd_valid(matrix_command_valid),.cmd_ready(matrix_command_ready),.cmd_level(lev),.cmd_seed(matrix_seed_bus),.busy(matrix_busy),.done(matrix_done),.error(matrix_error),.matrix_valid(matrix_valid_bus),.matrix_ready(matrix_ready_bus),.matrix_slot(matrix_slot_bus),.matrix_index(matrix_index_bus),.matrix_value(matrix_value_bus));
logic [6:0] prod_dst;logic [7:0] prod_return;
logic matrix_request,matrix_started;

localparam integer IDLE=0, FAIL=1, REJECT=2, COMMIT=3, START=4, RAND=5, KG_KDF=6, KG_S1=7, KG_S1_NEXT=8, KG_S2=9, KG_S2_NEXT=10, MATRIX=11, MATRIX_NEXT=12, KG_NTT_INIT=13, KG_ENC_S1=14, KG_ENC_S1_NEXT=15, KG_ENC_S2=16, KG_ENC_S2_NEXT=17, KG_NTT=18, KG_NTT_NEXT=19, KG_MUL=20, KG_INV=21, KG_ADD=22, KG_MOD=23, KG_ROUND=24, KG_ENC_T1=25, KG_ENC_T0=26, KG_ROW_NEXT=27, KG_HEADERS=28, KG_HASH_PK=29, FETCH_REQ=30, FETCH_WAIT=31, SIGN_LOAD=32, SIGN_S1=33, SIGN_S1_NEXT=34, SIGN_S2=35, SIGN_S2_NEXT=36, SIGN_T0=37, SIGN_T0_NEXT=38, MU_HASH=39, MU_READY=40, AFTER_MATRIX=41, SIGN_Y=42, SIGN_Y_HASH=43, SIGN_Y_UNPACK=44, SIGN_Y_COPY=45, SIGN_Y_NEXT=46, SIGN_Y_NTT=47, SIGN_Y_NTT_NEXT=48, SIGN_W=49, SIGN_W_INV=50, SIGN_W_MOD=51, SIGN_W_DECOMP=52, SIGN_W_NEXT=53, CHALLENGE_PACK=54, CHALLENGE_PACK_NEXT=55, CHALLENGE_HASH=56, CHALLENGE_READY=57, CHAL_CLEAR=58, CHAL_INIT=59, CHAL_FIRST=60, CHAL_PICK=61, CHAL_REFILL=62, CHAL_ACCEPT=63, CHAL_STORE=64, SIGN_Z=65, SIGN_Z_ADD=66, SIGN_Z_NORM=67, SIGN_Z_CHECK=68, SIGN_HINT=69, SIGN_CS2_SUB=70, SIGN_CS2_NORM=71, SIGN_CS2_CHECK=72, SIGN_CT0_ADD=73, SIGN_CT0_NORM=74, SIGN_CT0_CHECK=75, SIGN_HINT_MAKE=76, SIGN_HINT_CHECK=77, RETRY=78, SIGN_ENCODE_Z=79, SIGN_ENCODE_Z_NEXT=80, HINT_COLLECT=81, HINT_COLLECT_WAIT=82, HINT_ENCODE=83, HINT_COUNTS=84, HINT_POS=85, VERIFY_PK=86, VERIFY_SIG=87, VERIFY_T1=88, VERIFY_T1_NEXT=89, VERIFY_Z=90, VERIFY_Z_NORM=91, VERIFY_Z_CHECK=92, VERIFY_HINT_ZERO=93, VERIFY_HINT_HEADER=94, VERIFY_HINT_COUNTS=95, VERIFY_HINT_POS=96, VERIFY_HINT_WRITE=97, VERIFY_NTT=98, VERIFY_NTT_NEXT=99, VERIFY_ROW=100, VERIFY_INV=101, VERIFY_CT1=102, VERIFY_SHIFT=103, VERIFY_SUB=104, VERIFY_MOD=105, VERIFY_HINT=106, VERIFY_SUBW=107, VERIFY_CENTER=108, VERIFY_NORM=109, VERIFY_NORM_CHECK=110, VERIFY_COMPARE=111, PCMD=112, PWAIT=113, HCMD=114, HFEED=115, HREQ=116, HWAIT=117, HOUT=118, CSTART=119, CUNPACK=120, CREAD=121, CREAD_WAIT=122, CACCUM=123, CDRAIN=124, SSTART=125, SINIT=126, SFIRST=127, SPARSE=128, SWRITE=129, CWAIT=130, SIGN_LOAD_KEY=131, SIGN_LOAD_MU=132, SIGN_LOAD_READY=133, VERIFY_CSEED=134, VERIFY_HEADERS_READY=135, OCOPY_REQ=136, OCOPY_WAIT=137, KG_PK_HEADER=138, KG_SK_RHO=139, KG_SK_KEY=140, SIGN_CSEED_WRITE=141, HINT_FLUSH=142, VERIFY_HINT_HEADER_READ=143, HOBJ_REQ=144, HOBJ_WAIT=145, MATRIX_POOL_WAIT=146, SIGN_PREP_S1=147, SIGN_PREP_S1_NEXT=148, SIGN_PREP_S2=149, SIGN_PREP_S2_NEXT=150, SIGN_PREP_T0=151, SIGN_PREP_T0_NEXT=152, VERIFY_PREP_T1=153, VERIFY_PREP_T1_NEXT=154, CHAL_NTT=155, CHAL_NTT_READY=156, PRODUCT_INV=157, PRODUCT_CENTER=158;

wire[14:0]hash_work_addr=work_addr_t'(hib+hp);
wire hash_work_is_meta=(hash_work_addr>=BR&&hash_work_addr<BR+288);
wire hash_work_is_scratch=!hobj&&!(hmsg&&hp>=crh)&&!hash_work_is_meta;
wire hash_cache_hit=hash_cache_valid&&(hash_cache_addr=={hash_work_addr[14:2],2'b00});
wire ws_cancel;
aigis_wstore_4bank_ungated_write_turnover_trial_v1 u_work(.clk(clk),.rst_n(rst_n),.cancel(ws_cancel),
 .req_valid(ws_req_valid),.req_ready(ws_req_ready),.req_write(ws_req_write),.req_addr(ws_req_addr),.req_wdata(ws_req_data),.req_wmask(ws_req_keep),
 .rsp_valid(ws_rsp_valid),.rsp_ready(ws_rsp_ready),.rsp_rdata(ws_rsp_data),.rsp_error(ws_rsp_error),.metadata_flat(ws_metadata));

localparam integer W_READ_REQ=159,W_READ_WAIT=160,W_WRITE_REQ=161,W_WRITE_WAIT=162,
 WCOPY_READ=163,WCOPY_WRITE=164,WCOPY_NEXT=165,KG_KDF_SECOND=166,KG_KDF_READY=167,
 SIGN_Y_SECOND=168,SIGN_Y_NONCE=169,SSTART_NONCE=170,CHAL_SIGN_READ=171,CHAL_SIGN_LATCH=172,
 CHAL_PICK_LATCH=173,SAMPLE_LATCH=174,VERIFY_HINT_HEADER_LATCH=175,VERIFY_HINT_COUNT_LATCH=176,
 VERIFY_HINT_POS_LATCH=177,HINT_FLUSH_LATCH=178,HINT_FLUSH_WRITE=179,HASH_CACHE_FILL=180,
 SPARSE_REFILL=181,OCOPY_ADVANCE=182,SAMPLE_CACHE_FILL=183,Y_ABORT=184,
 SIGN_Y_BG_LAUNCH=185,SIGN_Y_BG_ACCEPT=186,SIGN_Y_BG_JOIN=187,Y_BG_DRAIN_FAIL=188;
assign yntt_launch_intent=(pc==PCMD)&&(ret==SIGN_Y_BG_ACCEPT);
assign yntt_check_boundary=(pc==SIGN_Y_COPY)||(pc==SIGN_Y_BG_JOIN);
assign yntt_binding_good=(yntt_level==lev)&&(yntt_slot==Z+yntt_index)&&
 (yntt_attempt==retry_count)&&(yntt_index+32'd1==i)&&
 ((yntt_nonce+16'd1)==nonce);
assign yntt_fault=yntt_owned&&(yntt_bad||(yntt_terminal&&perror)||
 (yntt_check_boundary&&!yntt_binding_good));
// Reference state constants only after their localparam declarations.
assign y_start=(pc==SIGN_Y_HASH)&&!(ws_rsp_valid&&ws_rsp_error);
assign y_release=y_active&&((pc==SIGN_Y_UNPACK&&y_joined)||(pc==Y_ABORT&&y_failure_drained&&!yntt_wait));
assign ws_cancel=(pc==FAIL||pc==REJECT||pc==Y_ABORT||pc==Y_BG_DRAIN_FAIL);
// Cache only2/4-bit raw candidates. Uniform22-bit/group-tail path stays original.
wire[14:0]sample_byte_addr=work_addr_t'(BO+samp_bit/8);
wire sample_cache_enable=(samp_kind!=0)&&((samp_width==5'd2)||(samp_width==5'd4));
wire sample_cache_fit,sample_cache_read4_valid,sample_cache_hit;
wire[31:0]sample_cache_value;
wire work_cache_invalidate=(ws_req_valid&&ws_req_ready&&ws_req_write)||
 (cmd_valid&&cmd_ready)||(pc==FAIL)||(pc==REJECT)||(ws_rsp_valid&&ws_rsp_error);
wire sample_cache_read_accept=(pc==W_READ_REQ)&&ws_req_valid&&ws_req_ready&&
 !ws_req_write&&(ws_issue_kind==WS_OTHER_READ)&&(w_return==SAMPLE_CACHE_FILL);
aigis_work_read_cache_line u_work_cache(.clk(clk),.rst_n(rst_n),.invalidate(work_cache_invalidate),
 .hash_fill(pc==HASH_CACHE_FILL),.hash_fill_tag({hash_work_addr[14:2],2'b00}),.hash_fill_word(w_read_word),
 .sampler_read_accept(sample_cache_read_accept),.sampler_request_addr(ws_req_addr),
 .sampler_fill(pc==SAMPLE_CACHE_FILL),.sampler_fill_word(w_read_word),
 .query_enable(sample_cache_enable),.query_byte_addr(sample_byte_addr),
 .query_bit_offset(samp_bit[4:0]),.query_width(samp_width),
 .line_valid(hash_cache_valid),.line_tag(hash_cache_addr),.line_word(hash_cache_word),
 .query_fits(sample_cache_fit),.query_read4_valid(sample_cache_read4_valid),
 .query_hit(sample_cache_hit),.query_value(sample_cache_value));
function automatic[7:0]meta_byte(input integer address);
 begin meta_byte=0;if(address>=BR&&address<BR+288)meta_byte=ws_metadata[(address-BR)*8+:8];end
endfunction
function automatic[3:0]word_keep(input integer remaining);
 begin word_keep=remaining>=4?4'b1111:(remaining==3?4'b0111:(remaining==2?4'b0011:(remaining==1?4'b0001:4'b0000)));end
endfunction
task automatic work_read(input integer address,nx);begin w_addr<=address;w_return<=nx;pc<=W_READ_REQ;end endtask
task automatic work_write(input integer address,input logic[31:0]data,input logic[3:0]keep,input integer nx);begin w_addr<=address;w_data<=data;w_keep<=keep;w_return<=nx;pc<=W_WRITE_REQ;end endtask
task automatic work_copy(input integer src,dst,len,nx);begin wc_src<=src;wc_dst<=dst;wc_length<=len;wc_offset<=0;wc_return<=nx;pc<=WCOPY_READ;end endtask
always_comb begin
 ws_req_valid=0;ws_req_write=0;ws_req_addr=0;ws_req_data=0;ws_req_keep=0;ws_issue_kind=WS_NONE;
 if((pc==CSTART||pc==CWAIT)&&cp_work)begin
  ws_req_addr=cm_wv?cm_wa[14:0]:cm_ra[14:0];
  if(cm_wv)begin ws_req_valid=1;ws_req_write=1;ws_req_addr=cm_wa[14:0];ws_req_data=cm_wd;ws_req_keep=15;ws_issue_kind=WS_WRITE;end
  else if(cm_rv&&(!work_rvalid||cm_sr))begin ws_req_valid=1;ws_req_addr=cm_ra[14:0];ws_issue_kind=WS_CODEC_READ;end
 end else if(pc==HOUT&&hov&&!y_active)begin ws_req_valid=1;ws_req_write=1;ws_req_addr=work_addr_t'(hob+hop);ws_req_data=hod;ws_req_keep=hash_out_keep;ws_issue_kind=WS_WRITE;end
 else if(pc==RAND&&random_valid)begin ws_req_valid=1;ws_req_write=1;ws_req_addr=work_addr_t'(BI+i);ws_req_data=random_data;ws_req_keep=15;ws_issue_kind=WS_WRITE;end
 else if(pc==W_READ_REQ)begin ws_req_valid=1;ws_req_addr=w_addr;ws_issue_kind=WS_OTHER_READ;end
 else if(pc==W_WRITE_REQ)begin ws_req_valid=1;ws_req_write=1;ws_req_addr=w_addr;ws_req_data=w_data;ws_req_keep=w_keep;ws_issue_kind=WS_WRITE;end
 ws_rsp_ready=(ws_owner!=WS_CODEC_READ)||!work_rvalid||cm_sr;
end
always_ff @(posedge clk or negedge rst_n)begin
 if(!rst_n)begin ws_owner<=WS_NONE;work_rvalid<=0;work_rdata<=0;end
 else begin
  if(work_rvalid&&cm_sr)work_rvalid<=0;
  if(ws_rsp_valid&&ws_rsp_ready&&ws_owner==WS_CODEC_READ)begin work_rvalid<=1;work_rdata<=ws_rsp_data;end
  if(ws_req_valid&&ws_req_ready)begin ws_owner<=ws_issue_kind;end
  else if(ws_rsp_valid&&ws_rsp_ready)ws_owner<=WS_NONE;
  if((cmd_valid&&cmd_ready)||pc==FAIL||pc==REJECT||pc==Y_ABORT)begin work_rvalid<=0;ws_owner<=WS_NONE;end
 end
end

task automatic ntt_product(input integer aa,bb,dd,nx);begin prod_dst<=dd;prod_return<=nx;polycall(2,dd,aa,bb,0,1,0,PRODUCT_INV);end endtask
task automatic ocopy(input integer src,dst,len,nx);begin osrc<=src;odst<=dst;olen<=len;ooff<=0;oret<=nx;pc<=OCOPY_REQ;end endtask
task automatic polycall(input integer o,dd,aa,bb,ax,cc,bd,nx);begin pop<=o;pdst<=dd;pa<=aa;pb<=bb;paux<=ax;pcount<=cc;pbound<=bd;ret<=nx;pc<=PCMD;end endtask
task automatic hashcall(input integer mode,ib,input logic [63:0] il,input integer ol,ob,msg,nx);begin hm<=mode;hib<=ib;hinlen<=il;houtlen<=ol;hob<=ob;hmsg<=msg;hret<=nx;hobj<=(ib==BP&&il!=0&&!msg);hcached<=0;msgcached<=0;pc<=HCMD;end endtask
task automatic codecall(input integer pk,sl,ba,wi,bi,nx);begin cp_work<=(pc==SIGN_Y_UNPACK||pc==CHALLENGE_PACK);cp_pack<=pk;cp_slot<=sl;cp_base<=ba;cp_width<=wi;cp_bias<=bi;cret<=nx;pc<=CSTART;end endtask
task automatic samplecall(input integer ki,sl,no,nx);begin samp_kind<=ki;samp_slot<=sl;samp_nonce<=no;sret<=nx;samp_width<=ki==0?22:(ki==2?4:2);samp_bias<=ki==2?5:1;pc<=SSTART;end endtask
logic [31:0] unpackword;logic [31:0] unpackvalue;
always_comb begin
matrix_cancel=(pc==REJECT||pc==FAIL)&&(matrix_request||matrix_started||matrix_busy);matrix_command_valid=matrix_request&&!matrix_started&&!matrix_cancel;cmd_ready=!busy; random_ready=(pc==RAND)&&ws_req_ready;pvalid=(pc==PCMD)&&!yntt_fault&&!(yntt_launch_intent&&ws_rsp_valid&&ws_rsp_error);hcv=(pc==HCMD)&&(!y_active||y_hash_admit);hiv=0;hid=0;
hor=y_active?(y_drain_hash?1'b1:((pc==HOUT)&&y_hash_ready)):((pc==HOUT)&&ws_req_ready);
in_req_valid=(pc==FETCH_REQ||pc==HREQ);in_rsp_ready=(pc==FETCH_WAIT||pc==HWAIT);
in_req_offset=pc==HREQ?((hp-crh)&64'hfffffffffffffffc):off;
if(pc==HFEED) begin hiv=!(hobj&&!hcached)&&!(hmsg&&hp>=crh&&!msgcached)&&(!hash_work_is_scratch||hash_cache_hit);hid=hobj?(hword>>(8*hp[1:0])):hmsg&&hp>=crh?(msgword>>(8*((hp-crh)%4))):hash_work_is_meta?meta_byte(hash_work_addr):(hash_cache_word>>(8*hash_work_addr[1:0]));end
if(pc==Y_ABORT&&y_drain_input_needed)begin hiv=1;hid=y_abort_input_pending?y_abort_input_data:8'd0;end
hostv=0;hostwe=0;hostslot=0;hostidx=0;hostwd=0;
unpackword=0;unpackvalue=0;
case(pc)
SWRITE:begin hostv=((samp_kind==0&&samp_v<4171777)||(samp_kind!=0&&samp_v<=2*samp_bias));hostwe=1;hostslot=samp_slot;hostidx=samp_i;hostwd=samp_kind==0?samp_v:samp_bias-samp_v;end
CHAL_STORE:begin hostv=1;hostwe=1;hostslot=C;hostidx=chal_i;hostwd=$signed(cv[chal_i]);end
HINT_COLLECT:begin hostv=1;hostslot=W+i;hostidx=j;end
VERIFY_HINT_ZERO:begin hostv=1;hostwe=1;hostslot=W+i;hostidx=j;hostwd=0;end
VERIFY_HINT_WRITE:begin hostv=1;hostwe=1;hostslot=W+i/8;hostidx=(i%8)*64+idx;hostwd=1;end
default:begin end
endcase
cc_valid=pc==CSTART;cm_rr=cp_work?((pc==CSTART||pc==CWAIT)&&!cm_wv&&ws_req_ready&&(!work_rvalid||cm_sr)):1;cm_wr=cp_work?((pc==CSTART||pc==CWAIT)&&ws_req_ready):1;cm_sv=cp_work?work_rvalid:obj_rvalid;cm_sd=cp_work?work_rdata:obj_rdata;
if(y_active)begin cc_valid=y_codec_cmd;cm_rr=y_read_ready;cm_wr=0;cm_sv=y_rsp_valid;cm_sd=y_rsp_data;end
obj_ren=0;obj_ra=0;obj_wen=0;obj_wa=0;obj_wdata=0;
result_base=result_kind==0?BP:(result_kind==1?BS:BG);result_length=result_kind==0?pk_len:(result_kind==1?sk_len:(result_kind==2?sig_len:0));
accept_result=result_rd_en&&done&&status==0&&!(cmd_valid&&cmd_ready);
result_data=0;for(integer x=0;x<4;x=x+1)if(result_valid&&result_mask[x])result_data[8*x+:8]=obj_rdata[8*x+:8];
if((pc==CSTART||pc==CWAIT)&&!cp_work&&cm_rv)begin obj_ren=1;obj_ra=cm_ra[14:2];end
else if(pc==OCOPY_REQ)begin obj_ren=1;obj_ra=(osrc+ooff)>>2;end
else if(pc==HOBJ_REQ)begin obj_ren=1;obj_ra=(hib+hp)>>2;end
else if(accept_result&&result_kind!=3&&4*result_word<result_length)begin obj_ren=1;obj_ra=(result_base+4*result_word)>>2;end
if(pc==FETCH_WAIT&&in_rsp_valid)begin obj_wen=1;obj_wa=(base+off)>>2;for(integer x=0;x<4;x=x+1)if(off+x<lim)obj_wdata[8*x+:8]=in_rsp_data[8*x+:8];end
else if((pc==CSTART||pc==CWAIT)&&!cp_work&&cm_wv)begin obj_wen=1;obj_wa=cm_wa[14:2];obj_wdata=cm_wd;end
else if(pc==KG_PK_HEADER||pc==KG_SK_RHO||pc==KG_SK_KEY||pc==KG_HASH_PK||pc==SIGN_CSEED_WRITE||pc==HINT_FLUSH_WRITE)begin
obj_wen=1;
if(pc==KG_PK_HEADER)obj_wa=(BP+i)>>2;
else if(pc==KG_SK_RHO)obj_wa=(BS+i)>>2;
else if(pc==KG_SK_KEY)obj_wa=(BS+seed+i)>>2;
else if(pc==KG_HASH_PK)obj_wa=(BS+2*seed+i)>>2;
else if(pc==SIGN_CSEED_WRITE)obj_wa=(BG+l*zb*64+i)>>2;
else obj_wa=(BG+l*zb*64+seed+i)>>2;
for(integer x=0;x<4;x=x+1)begin
if(pc==KG_PK_HEADER||pc==KG_SK_RHO)obj_wdata[8*x+:8]=meta_byte(BR+i+x);
else if(pc==KG_SK_KEY)obj_wdata[8*x+:8]=meta_byte(BK+i+x);
else if(pc==KG_HASH_PK)obj_wdata[8*x+:8]=meta_byte(BMU+i+x);
else if(pc==SIGN_CSEED_WRITE)obj_wdata[8*x+:8]=meta_byte(BC+i+x);
else if(i+x<hint_bytes)obj_wdata[8*x+:8]=h_flush_word[8*x+:8];end
end
end
// Capture a real pDone even while producer PC is in work/hash/codec states.
// Ordinary commands still use original ret/PWAIT. There is no Core cancellation.
always_ff @(posedge clk or negedge rst_n)begin
 if(!rst_n)begin
  yntt_owned<=0;yntt_finished<=0;yntt_bad<=0;yntt_index<=0;
  yntt_nonce<=0;yntt_attempt<=0;yntt_level<=0;yntt_slot<=0;
 end else if((cmd_valid&&cmd_ready)||pc==RETRY||pc==FAIL||pc==REJECT||pc==COMMIT)begin
  yntt_owned<=0;yntt_finished<=0;yntt_bad<=0;yntt_index<=0;
  yntt_nonce<=0;yntt_attempt<=0;yntt_level<=0;yntt_slot<=0;
 end else begin
  if(yntt_terminal)begin yntt_finished<=1;yntt_bad<=perror;end
  if(yntt_owned&&yntt_check_boundary&&!yntt_binding_good)yntt_bad<=1;
  if(yntt_check_boundary&&yntt_complete&&!yntt_fault)begin
   yntt_owned<=0;yntt_finished<=0;yntt_bad<=0;
  end
  if(yntt_launch_intent&&pvalid&&pready)begin
   yntt_owned<=1;yntt_finished<=0;yntt_bad<=0;
   yntt_index<=i;yntt_nonce<=nonce;yntt_attempt<=retry_count;
   yntt_level<=lev;yntt_slot<=pa;
  end
 end
end
always_ff @(posedge clk or negedge rst_n) begin
if(!rst_n) begin pc<=IDLE;matrix_request<=0;matrix_started<=0;busy<=0;done<=0;status<=0;pk_len<=0;sk_len<=0;sig_len<=0;retry_count<=0;result_valid<=0;result_mask<=0;in_req_kind<=0;off<=0;hmsg<=0;hobj<=0;hcached<=0;hp<=0;hinlen<=0;houtlen<=0;hm<=0;msgcached<=0;pop<=0;pdst<=0;pa<=0;pb<=0;paux<=0;pcount<=0;pbound<=0;lev<=0;op<=0;w_addr<=0;w_data<=0;w_keep<=0;w_return<=0;w_read_word<=0;wc_src<=0;wc_dst<=0;wc_length<=0;wc_offset<=0;wc_return<=0;ws_tail_count<=0;ws_sign_offset<=0;h_flush_word<=0;end
else begin
result_valid<=0;result_mask<=0;

if(matrix_command_valid&&matrix_command_ready)begin matrix_request<=0;matrix_started<=1;end
if(cmd_valid&&cmd_ready) begin
matrix_request<=0;matrix_started<=0;op<=cmd_op;lev<=cmd_level;mlen<=cmd_mlen;slen<=cmd_siglen;done<=0;busy<=1;status<=0;pk_len<=0;sk_len<=0;sig_len<=0;retry_count<=0;result_valid<=0;msgcached<=0;
seed<=cmd_level==3?64:32;crh<=cmd_level==3?96:48;d<=cmd_level==3?13:15;zb<=cmd_level==1?15:(cmd_level==2?17:20);
k<=cmd_level==1?2:(cmd_level==2?4:8);l<=cmd_level==1?2:(cmd_level==2?4:7);eta2<=cmd_level==1?5:1;
gamma1<=cmd_level==1?16384:(cmd_level==2?65536:524288);gamma2<=cmd_level==3?521472:347648;gamma3<=cmd_level==1?504000:(cmd_level==2?575000:612000);
omega<=cmd_level==1?72:(cmd_level==2?176:102);weight<=cmd_level==1?24:(cmd_level==2?44:118);
case(cmd_level)
1:begin pkbytes<=928;skbytes<=2800;sigmin<=1953;sigmax<=2015;end
2:begin pkbytes<=1824;skbytes<=4976;sigmin<=4385;sigmax<=4533;end
3:begin pkbytes<=4672;skbytes<=8800;sigmin<=9025;sigmax<=9134;end
endcase
if(cmd_op==3||cmd_level==0||(cmd_op!=0&&cmd_mlen>(64'h1fffffffffffffff-(cmd_level==3?96:48)-4))) begin status<=2;done<=1;busy<=0;pc<=IDLE;end else pc<=START;
end else begin
if(accept_result)begin result_valid<=1;for(integer x=0;x<4;x=x+1)result_mask[x]<=result_kind!=3&&(4*result_word+x<result_length);end

if(y_active&&pc!=Y_ABORT&&(y_fault||yntt_fault))pc<=Y_ABORT;
else if(!y_active&&yntt_fault&&pc!=Y_BG_DRAIN_FAIL)pc<=Y_BG_DRAIN_FAIL;
else if(!y_active&&ws_rsp_valid&&ws_rsp_error)begin
 if(yntt_wait)pc<=Y_BG_DRAIN_FAIL;else pc<=FAIL;
end else case(pc)
IDLE:begin  end
FAIL:begin matrix_request<=0;matrix_started<=0;status<=3; busy<=0; done<=1; pc<=IDLE; end
REJECT:begin matrix_request<=0;matrix_started<=0;status<=1; busy<=0; done<=1; pc<=IDLE; end
COMMIT:begin status<=0; busy<=0; done<=1;if(op==0)begin pk_len<=pkbytes;sk_len<=skbytes;end else if(op==1)sig_len<=pending_sig_len;pc<=IDLE; end
START:begin i<=0; j<=0; nonce<=0;
if(op==0) pc<=RAND; else if(op==1) begin in_req_kind<=1; base<=BS; lim<=skbytes; off<=0; ret<=SIGN_LOAD; pc<=FETCH_REQ; end
else if(slen<sigmin||slen>sigmax) pc<=REJECT;
else begin in_req_kind<=0; base<=BP; lim<=pkbytes; off<=0; ret<=VERIFY_PK; pc<=FETCH_REQ; end end
RAND:begin if(random_valid&&random_ready) begin
if(i+4==seed) begin i<=0; hashcall(0,BI,seed,3*seed,BI,0,KG_KDF); end else i<=i+4; end end
KG_KDF:begin work_copy(BI+seed,BR,seed,KG_KDF_SECOND);end
KG_S1:begin if(i<l) samplecall(1,S1+i,i,KG_S1_NEXT);else begin i<=0;pc<=KG_S2;end end
KG_S1_NEXT:begin i<=i+1;pc<=KG_S1; end
KG_S2:begin if(i<k) samplecall(eta2==5?2:1,S2+i,l+i,KG_S2_NEXT);else begin i<=0;pc<=MATRIX;ret<=KG_NTT_INIT;end end
KG_S2_NEXT:begin i<=i+1;pc<=KG_S2; end
MATRIX:begin if(matrix_started&&matrix_done)begin if(matrix_error)pc<=FAIL;else begin i<=0;pc<=ret;end end else pc<=MATRIX_POOL_WAIT; end
MATRIX_NEXT:begin i<=i+1;pc<=MATRIX; end
KG_NTT_INIT:begin i<=0;pc<=KG_ENC_S1; end
KG_ENC_S1:begin if(i<l) codecall(1,S1+i,BS+2*seed+crh+i*128,2,1,KG_ENC_S1_NEXT);else begin i<=0;pc<=KG_ENC_S2;end end
KG_ENC_S1_NEXT:begin i<=i+1;pc<=KG_ENC_S1; end
KG_ENC_S2:begin if(i<k) codecall(1,S2+i,BS+2*seed+crh+l*128+i*(eta2==5?256:128),eta2==5?4:2,eta2,KG_ENC_S2_NEXT);else begin i<=0;pc<=KG_NTT;end end
KG_ENC_S2_NEXT:begin i<=i+1;pc<=KG_ENC_S2; end
KG_NTT:begin if(i<l) polycall(0,0,S1+i,0,0,0,0,KG_NTT_NEXT);else begin i<=0;pc<=KG_MUL;end end
KG_NTT_NEXT:begin i<=i+1;pc<=KG_NTT; end
KG_MUL:begin if(i<k) polycall(2,W+i,i*l,S1,0,l,0,KG_INV);else begin i<=0;pc<=KG_HEADERS;end end
KG_INV:begin polycall(1,0,W+i,0,0,0,0,KG_ADD); end
KG_ADD:begin polycall(4,W+i,W+i,S2+i,0,0,0,KG_MOD); end
KG_MOD:begin polycall(6,W+i,W+i,0,0,0,0,KG_ROUND); end
KG_ROUND:begin polycall(8,W1+i,W+i,0,T0+i,0,0,KG_ENC_T1); end
KG_ENC_T1:begin codecall(1,W1+i,BP+seed+i*(22-d)*64,22-d,0,KG_ENC_T0); end
KG_ENC_T0:begin codecall(1,T0+i,BS+2*seed+crh+l*128+k*(eta2==5?256:128)+i*d*64,d,1<<(d-1),KG_ROW_NEXT); end
KG_ROW_NEXT:begin i<=i+1;pc<=KG_MUL; end
KG_HEADERS:begin i<=0;pc<=KG_PK_HEADER; end
KG_HASH_PK:begin if(i+4>=crh)pc<=COMMIT;else i<=i+4; end
FETCH_REQ:begin if(in_req_ready) pc<=FETCH_WAIT; end
FETCH_WAIT:begin if(in_rsp_valid) begin 
if(off+4>=lim) pc<=ret;else begin off<=off+4;pc<=FETCH_REQ;end end end
SIGN_LOAD:begin ocopy(BS,BR,seed,SIGN_LOAD_KEY); end
SIGN_S1:begin if(i<l) codecall(0,S1+i,BS+2*seed+crh+i*128,2,1,SIGN_S1_NEXT);else begin i<=0;pc<=SIGN_S2;end end
SIGN_S1_NEXT:begin i<=i+1;pc<=SIGN_S1; end
SIGN_S2:begin if(i<k) codecall(0,S2+i,BS+2*seed+crh+l*128+i*(eta2==5?256:128),eta2==5?4:2,eta2,SIGN_S2_NEXT);else begin i<=0;pc<=SIGN_T0;end end
SIGN_S2_NEXT:begin i<=i+1;pc<=SIGN_S2; end
SIGN_T0:begin if(i<k) codecall(0,T0+i,BS+2*seed+crh+l*128+k*(eta2==5?256:128)+i*d*64,d,1<<(d-1),SIGN_T0_NEXT);else begin i<=0;pc<=SIGN_PREP_S1;end end
SIGN_T0_NEXT:begin i<=i+1;pc<=SIGN_T0; end
MU_HASH:begin in_req_kind<=2;hashcall(0,BMU,mlen+crh,crh,BMU,1,MU_READY); end
MU_READY:begin i<=0;pc<=MATRIX;ret<=AFTER_MATRIX; end
AFTER_MATRIX:begin i<=0;if(op==1) pc<=SIGN_Y;else pc<=VERIFY_NTT; end
SIGN_Y:begin if(i<l)work_copy(BK,BI,seed,SIGN_Y_SECOND);else pc<=SIGN_Y_BG_JOIN;end
SIGN_Y_HASH:begin
cp_work<=1;cp_pack<=0;cp_slot<=Y+i;cp_base<=BO;cp_width<=zb;cp_bias<=gamma1;cret<=SIGN_Y_COPY;
hashcall(0,BI,seed+crh+2,zb*64,BO,0,SIGN_Y_UNPACK); end
SIGN_Y_UNPACK:begin if(y_active)begin if(y_joined)pc<=SIGN_Y_COPY;end
else codecall(0,Y+i,BO,zb,gamma1,SIGN_Y_COPY); end
Y_ABORT:begin if(y_failure_drained&&!yntt_wait)pc<=FAIL;end
SIGN_Y_COPY:begin
 if(yntt_fault)pc<=Y_BG_DRAIN_FAIL;
 else if(!yntt_owned||yntt_complete)polycall(3,Z+i,Y+i,0,0,0,0,SIGN_Y_BG_LAUNCH);
end
SIGN_Y_BG_LAUNCH:begin
 if(yntt_owned)pc<=Y_BG_DRAIN_FAIL;
 else polycall(0,0,Z+i,0,0,0,0,SIGN_Y_BG_ACCEPT);
end
SIGN_Y_BG_JOIN:begin
 if(yntt_fault||!yntt_owned)pc<=Y_BG_DRAIN_FAIL;
 else if(yntt_complete)begin i<=0;pc<=SIGN_W;end
end
Y_BG_DRAIN_FAIL:begin if(!yntt_wait)pc<=FAIL;end
SIGN_Y_NEXT:begin nonce<=nonce+1;i<=i+1;pc<=SIGN_Y; end
SIGN_Y_NTT:begin if(i<l) polycall(0,0,Z+i,0,0,0,0,SIGN_Y_NTT_NEXT);else begin i<=0;pc<=SIGN_W;end end
SIGN_Y_NTT_NEXT:begin i<=i+1;pc<=SIGN_Y_NTT; end
SIGN_W:begin if(i<k) polycall(2,W+i,i*l,Z,0,l,0,SIGN_W_INV);else begin i<=0;pc<=CHALLENGE_PACK;end end
SIGN_W_INV:begin polycall(1,0,W+i,0,0,0,0,SIGN_W_MOD); end
SIGN_W_MOD:begin polycall(6,W+i,W+i,0,0,0,0,SIGN_W_DECOMP); end
SIGN_W_DECOMP:begin polycall(9,W1+i,W+i,0,W0+i,0,0,SIGN_W_NEXT); end
SIGN_W_NEXT:begin i<=i+1;pc<=SIGN_W; end
CHALLENGE_PACK:begin if(i<k) codecall(1,W1+i,BI+crh+i*(lev==3?128:192),lev==3?2:3,0,CHALLENGE_PACK_NEXT);
else work_copy(BMU,BI,crh,CHALLENGE_HASH);end
CHALLENGE_PACK_NEXT:begin i<=i+1;pc<=CHALLENGE_PACK; end
CHALLENGE_HASH:begin hashcall(3,BI,crh+k*(lev==3?128:192),seed,BC,0,CHALLENGE_READY); end
CHALLENGE_READY:begin if(op==2) begin i<=0;pc<=VERIFY_COMPARE;end else begin chal_i<=0;pc<=CHAL_CLEAR;end end
CHAL_CLEAR:begin cv[chal_i]<=0;if(chal_i==511) hashcall(1,BC,seed,0,BO,0,CHAL_INIT);else chal_i<=chal_i+1; end
CHAL_INIT:begin chal_len<=lev==3?256:128;hashcall(2,0,0,lev==3?256:128,BO,0,CHAL_FIRST); end
CHAL_FIRST:begin ws_sign_offset<=0;pc<=CHAL_SIGN_READ;end
CHAL_PICK:begin if(chal_pos>=chal_len-2)begin chal_len<=32;hashcall(2,0,0,32,BO,0,CHAL_REFILL);end else work_read(BO+chal_pos,CHAL_PICK_LATCH);end
CHAL_REFILL:begin chal_pos<=0;pc<=CHAL_PICK; end
CHAL_ACCEPT:begin if(chal_b>chal_i) pc<=CHAL_PICK;else begin cv[chal_i]<=cv[chal_b];
cv[chal_b]<=(lev==3?signs[chal_k]:(chal_k==0?signs[0]:1'b0))?-1:1;
if(chal_i==511) begin chal_i<=0;pc<=CHAL_STORE;end else begin chal_i<=chal_i+1;chal_k<=chal_k+1;pc<=CHAL_PICK;end end end
CHAL_STORE:begin if(hostready) begin if(chal_i==511) begin i<=0;pc<=CHAL_NTT;end else chal_i<=chal_i+1;end end
SIGN_Z:begin if(i<l) ntt_product(S1+i,C,T,SIGN_Z_ADD);else begin i<=0;nh<=0;pc<=SIGN_HINT;end end
SIGN_Z_ADD:begin polycall(4,Z+i,Y+i,T,0,0,0,SIGN_Z_NORM); end
SIGN_Z_NORM:begin polycall(11,0,Z+i,0,0,0,gamma1-weight,SIGN_Z_CHECK); end
SIGN_Z_CHECK:begin if(pnorm) pc<=RETRY;else begin i<=i+1;pc<=SIGN_Z;end end
SIGN_HINT:begin if(i<k) ntt_product(S2+i,C,T,SIGN_CS2_SUB);else begin i<=0;pc<=SIGN_ENCODE_Z;end end
SIGN_CS2_SUB:begin polycall(5,T2,W0+i,T,0,0,0,SIGN_CS2_NORM); end
SIGN_CS2_NORM:begin polycall(11,0,T2,0,0,0,gamma2-eta2*weight-1,SIGN_CS2_CHECK); end
SIGN_CS2_CHECK:begin if(pnorm) pc<=RETRY;else ntt_product(T0+i,C,T,SIGN_CT0_ADD); end
SIGN_CT0_ADD:begin polycall(4,T2,T2,T,0,0,0,SIGN_CT0_NORM); end
SIGN_CT0_NORM:begin polycall(11,0,T2,0,0,0,gamma3,SIGN_CT0_CHECK); end
SIGN_CT0_CHECK:begin if(pnorm) pc<=RETRY;else polycall(6,T2,T2,0,0,0,0,SIGN_HINT_MAKE); end
SIGN_HINT_MAKE:begin polycall(13,W+i,T2,W1+i,0,0,0,SIGN_HINT_CHECK); end
SIGN_HINT_CHECK:begin if(pnorm||nh+phints>omega) pc<=RETRY;else begin nh<=nh+phints;i<=i+1;pc<=SIGN_HINT;end end
RETRY:begin retry_count<=retry_count+1;i<=0;pc<=SIGN_Y; end
SIGN_ENCODE_Z:begin if(i<l)codecall(1,Z+i,BG+i*zb*64,zb,gamma1,SIGN_ENCODE_Z_NEXT);else begin i<=0;pc<=SIGN_CSEED_WRITE;end end
SIGN_ENCODE_Z_NEXT:begin i<=i+1;pc<=SIGN_ENCODE_Z; end
HINT_COLLECT:begin if(hostready) pc<=HINT_COLLECT_WAIT; end
HINT_COLLECT_WAIT:begin if(hostrv) begin if(hostrd!=0) begin hpos[nh]<=j%64;nh<=nh+1;hc[i*8+j/64]<=hc[i*8+j/64]+1;maxblock<=i*8+j/64+1;end
if(j==511) begin j<=0;if(i+1==k) begin i<=0;pc<=HINT_ENCODE;end else begin i<=i+1;pc<=HINT_COLLECT;end end
else begin j<=j+1;pc<=HINT_COLLECT;end end end
HINT_ENCODE:begin i<=0;work_write(BO,maxblock,1,HINT_COUNTS);end
HINT_COUNTS:begin if(i<(maxblock+1)/2)begin work_write(BO+1+i,hc[2*i]|((2*i+1<maxblock?hc[2*i+1]:0)<<4),1,HINT_COUNTS);i<=i+1;end else begin i<=0;packacc<=0;packbits<=0;packoff<=BO+1+(maxblock+1)/2;pc<=HINT_POS;end end
HINT_POS:begin if(packbits>=8||(i==nh&&packbits>0))begin work_write(packoff,{24'd0,packacc[7:0]},1,HINT_POS);packoff<=packoff+1;packacc<=packacc>>8;packbits<=packbits>=8?packbits-8:0;end else if(i<nh)begin packacc<=packacc|({58'b0,hpos[i]}<<packbits);packbits<=packbits+6;i<=i+1;end else begin hint_bytes<=packoff-BO;pending_sig_len<=l*zb*64+seed+packoff-BO;i<=0;pc<=HINT_FLUSH;end end
VERIFY_PK:begin in_req_kind<=3;base<=BG;lim<=slen;off<=0;ret<=VERIFY_SIG;pc<=FETCH_REQ; end
VERIFY_SIG:begin ocopy(BP,BR,seed,VERIFY_CSEED); end
VERIFY_T1:begin if(i<k) codecall(0,T0+i,BP+seed+i*(22-d)*64,22-d,0,VERIFY_T1_NEXT);else begin i<=0;pc<=VERIFY_PREP_T1;end end
VERIFY_T1_NEXT:begin i<=i+1;pc<=VERIFY_T1; end
VERIFY_Z:begin if(i<l) codecall(0,Z+i,BG+i*zb*64,zb,gamma1,VERIFY_Z_NORM);else begin i<=0;j<=0;pc<=VERIFY_HINT_ZERO;end end
VERIFY_Z_NORM:begin polycall(11,0,Z+i,0,0,0,gamma1-weight,VERIFY_Z_CHECK); end
VERIFY_Z_CHECK:begin if(pnorm) pc<=REJECT;else begin i<=i+1;pc<=VERIFY_Z;end end
VERIFY_HINT_ZERO:begin if(hostready) begin if(j==511) begin j<=0;if(i+1==k) pc<=VERIFY_HINT_HEADER;else i<=i+1;end else j<=j+1;end end
VERIFY_HINT_HEADER:begin ocopy(BG+l*zb*64+seed,BO,slen-(l*zb*64+seed),VERIFY_HINT_HEADER_READ); end
VERIFY_HINT_COUNTS:begin if(maxblock>k*8||l*zb*64+seed+1+(maxblock+1)/2>slen)pc<=REJECT;
else if(i<maxblock)work_read(BO+1+i/2,VERIFY_HINT_COUNT_LATCH);
else if(nh>omega||l*zb*64+seed+1+(maxblock+1)/2+(nh*6+7)/8>slen)pc<=REJECT;
else begin i<=0;j<=0;posn<=0;pc<=VERIFY_HINT_POS;end end
VERIFY_HINT_POS:begin if(i==maxblock)hashcall(0,BP,pkbytes,crh,BMU,0,MU_HASH);
else if(j==hc[i])begin i<=i+1;j<=0;end else work_read(BO+1+(maxblock+1)/2+(posn*6)/8,VERIFY_HINT_POS_LATCH);end
VERIFY_HINT_WRITE:begin if(hostready) begin posn<=posn+1;j<=j+1;pc<=VERIFY_HINT_POS;end end
VERIFY_NTT:begin if(i<l) polycall(0,0,Z+i,0,0,0,0,VERIFY_NTT_NEXT);else begin chal_i<=0;pc<=CHAL_CLEAR;end end
VERIFY_NTT_NEXT:begin i<=i+1;pc<=VERIFY_NTT; end
VERIFY_ROW:begin if(i<k) polycall(2,T,i*l,Z,0,l,0,VERIFY_INV);else begin i<=0;pc<=CHALLENGE_PACK;end end
VERIFY_INV:begin polycall(1,0,T,0,0,0,0,VERIFY_CT1); end
VERIFY_CT1:begin ntt_product(T0+i,C,T2,VERIFY_SHIFT); end
VERIFY_SHIFT:begin polycall(14,T2,T2,0,0,0,0,VERIFY_SUB); end
VERIFY_SUB:begin polycall(5,T,T,T2,0,0,0,VERIFY_MOD); end
VERIFY_MOD:begin polycall(6,T,T,0,0,0,0,VERIFY_HINT); end
VERIFY_HINT:begin polycall(10,W1+i,T,W+i,0,0,0,VERIFY_SUBW); end
VERIFY_SUBW:begin polycall(15,T2,T,W1+i,0,0,0,VERIFY_CENTER); end
VERIFY_CENTER:begin polycall(7,T2,T2,0,0,0,0,VERIFY_NORM); end
VERIFY_NORM:begin polycall(11,0,T2,0,0,0,gamma3,VERIFY_NORM_CHECK); end
VERIFY_NORM_CHECK:begin if(pnorm) pc<=REJECT;else begin i<=i+1;pc<=VERIFY_ROW;end end
VERIFY_COMPARE:begin if(i<seed) begin if(meta_byte(BC+i)!=expected_cseed[i]) pc<=REJECT;else i<=i+1;end else pc<=COMMIT; end
PCMD:begin if(pvalid&&pready)begin
 if(ret==SIGN_Y_BG_ACCEPT)pc<=SIGN_Y_NEXT;else pc<=PWAIT;
end end
PWAIT:begin if(pdone) begin if(perror) pc<=FAIL;else pc<=ret;end end
HCMD:begin if(hcv&&hcr) begin hp<=0;hop<=0;pc<=hinlen==0?HOUT:HFEED;end end
HFEED:begin if(hobj&&!hcached)pc<=HOBJ_REQ;else if(hmsg&&hp>=crh&&!msgcached)pc<=HREQ;else if(hash_work_is_scratch&&!hash_cache_hit)work_read({hash_work_addr[14:2],2'b00},HASH_CACHE_FILL);
else if(hir) begin hp<=hp_next_prefix;if(hobj&&hp[1:0]==3)hcached<=0;if(hmsg&&hp>=crh&&((hp-crh)%4==3)) msgcached<=0;
if(hp_next_prefix==hinlen) pc<=HOUT;end end
HREQ:begin if(in_req_ready) pc<=HWAIT; end
HWAIT:begin if(in_rsp_valid) begin msgword<=in_rsp_data;msgcached<=1;pc<=HFEED;end end
HOUT:begin if(hov&&hor)begin hop<=hop+hash_out_count;end
if(hdone) begin if(herr)pc<=y_active?Y_ABORT:FAIL;else pc<=hret;end end
CSTART:begin if(cc_ready)pc<=CWAIT; end
CUNPACK:begin pc<=FAIL; end
CREAD:begin pc<=FAIL; end
CREAD_WAIT:begin pc<=FAIL; end
CACCUM:begin pc<=FAIL; end
CDRAIN:begin pc<=FAIL; end
SSTART:begin if(samp_kind==0)work_copy(BR,BI,seed,SSTART_NONCE);else work_copy(BI,BI,seed,SSTART_NONCE);end
SINIT:begin hashcall(1,BI,seed+1,0,BO,0,SFIRST); end
SFIRST:begin samp_i<=0;samp_bit<=0;samp_group<=0;samp_partial<=0;samp_call<=0;samp_len<=samp_kind==0?352:(samp_kind==2?384:192);
hashcall(2,0,0,samp_kind==0?352:(samp_kind==2?384:192),BO,0,SPARSE); end
SPARSE:begin if(samp_i==512) pc<=sret;
else if((samp_kind==0&&samp_group==0&&samp_bit+88>samp_len*8)||(samp_kind!=0&&samp_bit+samp_width>samp_len*8)) begin
if(samp_kind==0&&samp_call<3) begin samp_call<=samp_call+1;samp_bit<=0;hashcall(2,0,0,352,BO,0,SPARSE);end
else if(samp_kind==0&&samp_bit/8>samp_len)begin samp_bit<=0;samp_len<=32;hashcall(2,0,0,32,BO,0,SPARSE);end else if(samp_kind==0)begin ws_tail_count<=samp_len-samp_bit/8;work_copy(BO+samp_bit/8,BO,samp_len-samp_bit/8,SPARSE_REFILL);end else begin samp_bit<=0;samp_len<=32;hashcall(2,0,0,32,BO,0,SPARSE);end end
else if(sample_cache_hit)begin samp_v<=sample_cache_value[21:0];samp_bit<=samp_bit+samp_width;pc<=SWRITE;end
else if(sample_cache_enable&&sample_cache_fit&&sample_cache_read4_valid)
 work_read({sample_byte_addr[14:2],2'b00},SAMPLE_CACHE_FILL);
else work_read(BO+samp_bit/8,SAMPLE_LATCH);end
SWRITE:begin if((samp_kind==0&&samp_v>=4171777)||(samp_kind!=0&&samp_v>2*samp_bias)) pc<=SPARSE;
else if(hostready) begin samp_i<=samp_i+1;pc<=SPARSE;end end
CWAIT:begin if(cc_done)begin if(cc_error)pc<=FAIL;else pc<=cret;end end
SIGN_LOAD_KEY:begin ocopy(BS+seed,BK,seed,SIGN_LOAD_MU);matrix_request<=1; end
SIGN_LOAD_MU:begin ocopy(BS+2*seed,BMU,crh,SIGN_LOAD_READY); end
SIGN_LOAD_READY:begin i<=0;pc<=SIGN_S1; end
VERIFY_CSEED:begin ocopy(BG+l*zb*64,BC,seed,VERIFY_HEADERS_READY);matrix_request<=1; end
VERIFY_HEADERS_READY:begin for(integer x=0;x<64;x=x+1)if(x<seed)expected_cseed[x]<=meta_byte(BC+x);i<=0;pc<=VERIFY_T1; end
OCOPY_REQ:begin pc<=OCOPY_WAIT; end
OCOPY_WAIT:begin if(obj_rvalid)work_write(odst+ooff,obj_rdata,word_keep(olen-ooff),OCOPY_ADVANCE);end
KG_PK_HEADER:begin if(i+4>=seed)begin i<=0;pc<=KG_SK_RHO;end else i<=i+4; end
KG_SK_RHO:begin if(i+4>=seed)begin i<=0;pc<=KG_SK_KEY;end else i<=i+4; end
KG_SK_KEY:begin if(i+4>=seed)begin i<=0;hashcall(0,BP,pkbytes,crh,BMU,0,KG_HASH_PK);end else i<=i+4; end
SIGN_CSEED_WRITE:begin if(i+4>=seed)begin i<=0;j<=0;nh<=0;maxblock<=0;for(integer x=0;x<64;x=x+1)hc[x]<=0;pc<=HINT_COLLECT;end else i<=i+4; end
HINT_FLUSH:begin work_read(BO+i,HINT_FLUSH_LATCH);end
VERIFY_HINT_HEADER_READ:begin work_read(BO,VERIFY_HINT_HEADER_LATCH);end
HOBJ_REQ:begin pc<=HOBJ_WAIT; end
HOBJ_WAIT:begin if(obj_rvalid)begin hword<=obj_rdata;hcached<=1;pc<=HFEED;end end
MATRIX_POOL_WAIT:begin if(matrix_started&&matrix_done)begin if(matrix_error)pc<=FAIL;else begin i<=0;pc<=ret;end end end
SIGN_PREP_S1:begin if(i<l)polycall(0,0,S1+i,0,0,0,0,SIGN_PREP_S1_NEXT);else begin i<=0;pc<=SIGN_PREP_S2;end end
SIGN_PREP_S1_NEXT:begin i<=i+1;pc<=SIGN_PREP_S1; end
SIGN_PREP_S2:begin if(i<k)polycall(0,0,S2+i,0,0,0,0,SIGN_PREP_S2_NEXT);else begin i<=0;pc<=SIGN_PREP_T0;end end
SIGN_PREP_S2_NEXT:begin i<=i+1;pc<=SIGN_PREP_S2; end
SIGN_PREP_T0:begin if(i<k)polycall(0,0,T0+i,0,0,0,0,SIGN_PREP_T0_NEXT);else begin i<=0;pc<=MU_HASH;end end
SIGN_PREP_T0_NEXT:begin i<=i+1;pc<=SIGN_PREP_T0; end
VERIFY_PREP_T1:begin if(i<k)polycall(0,0,T0+i,0,0,0,0,VERIFY_PREP_T1_NEXT);else begin i<=0;pc<=VERIFY_Z;end end
VERIFY_PREP_T1_NEXT:begin i<=i+1;pc<=VERIFY_PREP_T1; end
CHAL_NTT:begin polycall(0,0,C,0,0,0,0,CHAL_NTT_READY); end
CHAL_NTT_READY:begin i<=0;pc<=op==1?SIGN_Z:VERIFY_ROW; end
PRODUCT_INV:begin polycall(1,0,prod_dst,0,0,0,0,PRODUCT_CENTER); end
PRODUCT_CENTER:begin polycall(7,prod_dst,prod_dst,0,0,0,0,prod_return); end
W_READ_REQ:if(ws_req_valid&&ws_req_ready)pc<=W_READ_WAIT;
W_READ_WAIT:if(ws_rsp_valid&&ws_rsp_ready&&ws_owner==WS_OTHER_READ)begin w_read_word<=ws_rsp_data;pc<=w_return;end
W_WRITE_REQ:if(ws_req_valid&&ws_req_ready)pc<=W_WRITE_WAIT;
W_WRITE_WAIT:if(ws_rsp_valid&&ws_rsp_ready&&ws_owner==WS_WRITE)pc<=w_return;
WCOPY_READ:if(wc_offset<wc_length)work_read(wc_src+wc_offset,WCOPY_WRITE);else pc<=wc_return;
WCOPY_WRITE:work_write(wc_dst+wc_offset,w_read_word,word_keep(wc_length-wc_offset),WCOPY_NEXT);
WCOPY_NEXT:if(wc_offset+4>=wc_length)pc<=wc_return;else begin wc_offset<=wc_offset+4;pc<=WCOPY_READ;end
KG_KDF_SECOND:work_copy(BI+2*seed,BK,seed,KG_KDF_READY);
KG_KDF_READY:begin i<=0;pc<=KG_S1;matrix_request<=1;end
SIGN_Y_SECOND:work_copy(BMU,BI+seed,crh,SIGN_Y_NONCE);
SIGN_Y_NONCE:work_write(BI+seed+crh,{16'd0,nonce},3,SIGN_Y_HASH);
SSTART_NONCE:work_write(BI+seed,{24'd0,samp_nonce},1,SINIT);
CHAL_SIGN_READ:work_read(BO+ws_sign_offset,CHAL_SIGN_LATCH);
CHAL_SIGN_LATCH:begin
 for(integer x=0;x<4;x=x+1)if(ws_sign_offset+x<15)signs[8*(ws_sign_offset+x)+:8]<=w_read_word[8*x+:8];
 if(ws_sign_offset+4>=15)begin chal_i<=512-weight;chal_k<=0;chal_pos<=(weight+7)/8;chal_shift<=0;pc<=CHAL_PICK;end
 else begin ws_sign_offset<=ws_sign_offset+4;pc<=CHAL_SIGN_READ;end end
CHAL_PICK_LATCH:begin chal_b<=((w_read_word[7:0]>>chal_shift)|((w_read_word[15:8]&((1<<(chal_shift+1))-1))<<(8-chal_shift)));chal_pos<=chal_pos+1+(chal_shift==7);chal_shift<=(chal_shift+1)%8;pc<=CHAL_ACCEPT;end
SAMPLE_LATCH:begin samp_v<=(w_read_word>>(samp_bit%8))&((1<<samp_width)-1);
 if(samp_kind==0)begin if(samp_group==0)samp_partial<=samp_i>508;samp_bit<=samp_bit+samp_width+((samp_group==3&&samp_partial)?16:0);samp_group<=(samp_group+1)%4;end else samp_bit<=samp_bit+samp_width;pc<=SWRITE;end
VERIFY_HINT_HEADER_LATCH:begin maxblock<=w_read_word[7:0];nh<=0;i<=0;pc<=VERIFY_HINT_COUNTS;end
VERIFY_HINT_COUNT_LATCH:begin hc[i]<=((w_read_word[7:0]>>(4*(i%2)))&15);nh<=nh+((w_read_word[7:0]>>(4*(i%2)))&15);i<=i+1;pc<=VERIFY_HINT_COUNTS;end
VERIFY_HINT_POS_LATCH:begin idx<=((w_read_word[7:0]|(w_read_word[15:8]<<8))>>((posn*6)%8))&63;pc<=VERIFY_HINT_WRITE;end
HINT_FLUSH_LATCH:begin h_flush_word<=w_read_word;pc<=HINT_FLUSH_WRITE;end
HINT_FLUSH_WRITE:begin if(i+4>=hint_bytes)pc<=COMMIT;else begin i<=i+4;pc<=HINT_FLUSH;end end
HASH_CACHE_FILL:pc<=HFEED;
SAMPLE_CACHE_FILL:pc<=SPARSE;
SPARSE_REFILL:begin samp_len<=ws_tail_count+32;samp_bit<=0;hashcall(2,0,0,32,BO+ws_tail_count,0,SPARSE);end
OCOPY_ADVANCE:if(ooff+4>=olen)pc<=oret;else begin ooff<=ooff+4;pc<=OCOPY_REQ;end
default:pc<=FAIL;
endcase
end
end
end
endmodule
