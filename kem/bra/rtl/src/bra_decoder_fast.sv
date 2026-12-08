// Parallel projective augmented Gabidulin decoder. All GF multipliers and the
// triangular rank engine are supplied by the enclosing shared resource pool.
// Two NV banks and four actual 1r1w banks per coordinate array; no SRAM content is reset or read invalid.
module bra_decoder_fast(
 input wire clk,rst_n,start,input wire [1:0] level,
 input wire load_valid,output wire load_ready,input wire [1:0] load_kind,
 input wire [7:0] load_index,input wire [127:0] load_data,
 output wire out_valid,input wire out_ready,output wire [2:0] out_index,
 output wire [127:0] out_data,output reg done,explicit_fail,
 output reg [2158:0] mul_a,mul_b,input wire [2158:0] mul_z,
 output wire rank_start,output wire [8:0] rank_length,
 output wire rank_in_valid,output wire [126:0] rank_in_data,
 input wire rank_in_ready,rank_done,input wire [6:0] rank_result
);
`include "bra_field_functions.svh"
`include "bra_decoder_frob4.svh"
localparam IDLE=0,LOAD=1,CLEAR=2,AI_R=3,AI_C=4,AI_A=5,AI_I=6,AI_W=7,AI_CA=8,AI_CI=9,
 AI_RATIO=10,AI_RW1=11,AI_RW2=12,AI_RC=13,AI_UP=14,AI_UW1=15,AI_UW2=16,AI_UC=17,
 INV_SHIFT=20,INV_FROB=21,INV_DBL=22,INV_EXTRA=23,INV_W1=24,INV_W2=25,INV_CAP=26,INV_DONE=27,
 D_R=30,D_C=31,D_EVAL=32,D_W=33,SCAN_R=34,SCAN_C=35,SCAN_CHOOSE=36,SWAP_I=37,SWAP_P=38,
 U_PRIME=40,U_CAPTURE=41,U_RUN=42,P_R=43,P_C=44,P_SELECT=45,T_CLEAR=46,C_R=47,C_C=48,C_ISSUE=49,C_W1=50,C_W2=51,C_WRITE=52,
 T_R=53,T_C=54,T_SELECT=55,V_R=56,V_C=57,DIV_SELECT=58,L_R=59,L_C=60,L_MUL=61,L_W1=62,L_W2=63,L_CAP=64,ROOT=65,
 S_R=66,S_C=67,S_ISSUE=68,S_W1=69,S_W2=70,S_WRITE=71,CANDIDATE=72,CHECK_START=73,E_R=74,E_C=75,E_MUL=76,E_FEED=77,RANK_WAIT=78,OUTPUT=79,U_PRIME_SECOND=80,P_C_FIRST=81,C_C_FIRST=82,S_C_FIRST=83;
reg [6:0] state,inv_return;
reg [1:0] mode;
reg [8:0] n;reg [7:0] m,cap,radius;reg [2:0] k;
wire [127:0] field_mask=mode==0?((128'b1<<67)-1):mode==1?((128'b1<<83)-1):((128'b1<<127)-1);
reg [9:0] accepted;reg [7:0] init_i,round_i;reg [5:0] group_idx,groups,nv_groups;
reg [2:0] output_i;
reg [127:0] A[0:5],I[0:5],message[0:4];
reg [127:0] point_g,point_z,aval,bval,ratio;
reg [127:0] point_power[0:5];
reg [127:0] inv_x,inv_beta,inv_tmp,inv_result;
reg [7:0] inv_target,inv_len,inv_rem;reg signed [3:0] inv_bit;reg inv_extra;
reg [127:0] zbuf[0:3],power[0:3],acc0[0:3],acc1[0:3];
reg [3:0] eval_tick;
reg [5:0] scan_group;reg [7:0] pivot_index;reg pivot_found;
reg [127:0] pivot_a,pivot_b,old_a,old_b;
reg nv_active,du_active,nv_done,du_done;
reg nv_retire_valid;reg [5:0] nv_retire_group;
reg [5:0] nv_group,du_group;reg [1:0] nv_phase;reg du_phase;
reg [511:0] nv_buf[0:3];reg [255:0] du_buf[0:3];
reg [127:0] carry_n,carry_v;
reg [2:0] nt_valid,dt_valid;
reg [1:0] nt_phase[0:2];reg dt_phase[0:2];reg [5:0] nt_group[0:2],dt_group[0:2];
// NV groups issue every three cycles: their square word lives until t+3.
// DU groups issue every two cycles: parity slots live until t+3 before reuse t+4.
reg [1023:0] nt_square;reg [511:0] dt_square[0:1];
reg [127:0] nv_b_n[0:3],nv_b_v[0:3],nv_a_n[0:3],nv_a_v[0:3];
reg [127:0] du_new0[0:3],du_a[0:3];
reg signed [8:0] degree_n,degree_v,degree_r;
reg [7:0] term_i,term_limit,qindex;reg [2:0] term_j;
reg [127:0] term_power,coeff[0:3],old_temp[0:3],lead,inv_lead,slead;
reg [7:0] root_rem;reg [2:0] feed_lane;
wire [127:0] packed_frob_input=state==ROOT?slead:inv_tmp;
wire [127:0] packed_frob_output=decoder_frob4(packed_frob_input,mode);
wire [511:0] nv_rd[0:1];wire [255:0] gz_rd[0:3],du_rd[0:3];
reg [1:0] nv_re,nv_we;reg [3:0] gz_re,gz_we,du_re,du_we;
reg [5:0] nv_ra[0:1],nv_wa[0:1];reg [5:0] gz_ra[0:3],gz_wa[0:3],du_ra[0:3],du_wa[0:3];
reg [511:0] nv_wd[0:1];reg [255:0] gz_wd[0:3],du_wd[0:3];reg [31:0] gz_wm[0:3],du_wm[0:3];
genvar bank;
generate for(bank=0;bank<4;bank=bank+1)begin: banks
 if(bank<2)begin: nv_bank
  bra_sram_1r1w #(.WIDTH(512),.AW(6)) polynomials(clk,nv_re[bank],nv_ra[bank],nv_rd[bank],nv_we[bank],nv_wa[bank],nv_wd[bank],64'hffffffffffffffff);
 end
 bra_sram_1r1w #(.WIDTH(256),.AW(6)) input_points(clk,gz_re[bank],gz_ra[bank],gz_rd[bank],gz_we[bank],gz_wa[bank],gz_wd[bank],gz_wm[bank]);
 bra_sram_1r1w #(.WIDTH(256),.AW(6)) discrepancies_temp(clk,du_re[bank],du_ra[bank],du_rd[bank],du_we[bank],du_wa[bank],du_wd[bank],du_wm[bank]);
end endgenerate
assign load_ready=state==LOAD;
assign out_valid=state==OUTPUT;
assign out_index=output_i;
assign out_data=message[output_i];
assign rank_start=state==CHECK_START;
assign rank_length=n;
assign rank_in_valid=state==E_FEED && ({group_idx,2'b00}+feed_lane)<n;
assign rank_in_data=(acc0[feed_lane]^zbuf[feed_lane]) & field_mask;
wire [511:0] nv_current[0:3];
assign nv_current[0]=nv_buf[0];assign nv_current[1]=nv_buf[1];
assign nv_current[2]=nv_phase==0?nv_rd[0]:nv_buf[2];
assign nv_current[3]=nv_phase==0?nv_rd[1]:nv_buf[3];
integer b,j,t,idx,dest,sel;
reg [127:0] pp[0:3];
reg [127:0] xor_a,xor_i;
always @* begin
 point_power[0]=point_g;
 for(j=1;j<6;j=j+1)point_power[j]=field_square(point_power[j-1],mode);
 pp[0]=term_power;
 for(j=1;j<4;j=j+1)pp[j]=field_square(pp[j-1],mode);
 xor_a=0;xor_i=0;
 for(j=0;j<6;j=j+1)if(j<=k)begin xor_a=xor_a^{1'b0,mul_z[127*j+:127]};xor_i=xor_i^{1'b0,mul_z[127*j+:127]};end
end
// Each bank has at most one physical read and one physical write per edge.
always @* begin
 nv_re=0;nv_we=0;gz_re=0;gz_we=0;du_re=0;du_we=0;mul_a=0;mul_b=0;idx=0;dest=0;sel=0;
 for(b=0;b<2;b=b+1)begin nv_ra[b]=0;nv_wa[b]=0;nv_wd[b]=0;end
 for(b=0;b<4;b=b+1)begin gz_ra[b]=0;gz_wa[b]=0;gz_wd[b]=0;gz_wm[b]=0;du_ra[b]=0;du_wa[b]=0;du_wd[b]=0;du_wm[b]=32'hffffffff;end
 if(state==LOAD && load_valid && load_index<n && load_kind<2)begin
  gz_we[load_index[1:0]]=1;gz_wa[load_index[1:0]]=load_index[7:2];
  gz_wd[load_index[1:0]]={load_data&field_mask,load_data&field_mask};
  gz_wm[load_index[1:0]]=load_kind==0?32'h0000ffff:32'hffff0000;
 end
 if(state==CLEAR)for(b=0;b<2;b=b+1)begin nv_we[b]=1;nv_wa[b]=group_idx;if(group_idx==0 && b==0)nv_wd[b]={128'b1,128'b0,128'b0,128'b1};end
 if(state==AI_R)for(b=0;b<4;b=b+1)begin gz_re[b]=1;gz_ra[b]=init_i[7:2];end
 if(state==AI_A || state==AI_I)for(b=0;b<6;b=b+1)begin
  mul_a[127*b+:127]=(state==AI_A?A[b]:I[b]);mul_b[127*b+:127]=point_power[b];
 end
 if(state==AI_RATIO)begin mul_a[2032+:127]=bval;mul_b[2032+:127]=inv_result;end
 if(state==AI_UP)for(b=0;b<6;b=b+1)begin
  mul_a[127*b+:127]=ratio;mul_b[127*b+:127]=A[b];
  mul_a[127*(b+8)+:127]=aval;mul_b[127*(b+8)+:127]=A[b];
 end
 if(state==INV_DBL || state==INV_EXTRA)begin
  mul_a[2032+:127]=state==INV_DBL?inv_tmp:field_square(inv_beta,mode);
  mul_b[2032+:127]=state==INV_DBL?inv_beta:inv_x;
 end
 if(state==D_R || state==E_R)for(b=0;b<4;b=b+1)begin gz_re[b]=1;gz_ra[b]=group_idx;end
 if(state==D_EVAL && eval_tick<=k)for(b=0;b<4;b=b+1)begin
  mul_a[127*(8+2*b)+:127]=A[eval_tick];mul_b[127*(8+2*b)+:127]=power[b];
  mul_a[127*(9+2*b)+:127]=I[eval_tick];mul_b[127*(9+2*b)+:127]=power[b];
 end
 if(state==D_W)for(b=0;b<4;b=b+1)if(({group_idx,2'b00}+b)<n)begin du_we[b]=1;du_wa[b]=group_idx;du_wd[b]={acc1[b]^zbuf[b],acc0[b]};end
 if(state==SCAN_R)for(b=0;b<4;b=b+1)begin du_re[b]=1;du_ra[b]=scan_group;end
 if(state==SWAP_I)begin du_we[round_i[1:0]]=1;du_wa[round_i[1:0]]=round_i[7:2];du_wd[round_i[1:0]]={pivot_b,pivot_a};end
 if(state==SWAP_P && pivot_index!=round_i)begin du_we[pivot_index[1:0]]=1;du_wa[pivot_index[1:0]]=pivot_index[7:2];du_wd[pivot_index[1:0]]={old_b,old_a};end
 if(state==U_PRIME || state==U_PRIME_SECOND)for(b=0;b<2;b=b+1)begin nv_re[b]=1;nv_ra[b]=state==U_PRIME?0:1;end
 if(state==U_PRIME)for(b=0;b<4;b=b+1)if(round_i+1<n)begin du_re[b]=1;du_ra[b]=(round_i+1)>>2;end
 if(state==U_RUN)begin
  if(nv_active)begin
   if(nv_phase!=0 && nv_group+1<nv_groups)for(b=0;b<2;b=b+1)begin nv_re[b]=1;nv_ra[b]=2*(nv_group+1)+(nv_phase==2);end
   for(b=0;b<4;b=b+1)begin
    mul_b[127*(2*b)+:127]=nv_phase==1?pivot_a:pivot_b;
    mul_b[127*(2*b+1)+:127]=nv_phase==1?pivot_a:pivot_b;
    mul_a[127*(2*b)+:127]=nv_phase==2?nv_current[b][127:0]:nv_current[b][255:128];
    mul_a[127*(2*b+1)+:127]=nv_phase==2?nv_current[b][383:256]:nv_current[b][511:384];
   end
  end
  if(du_active)begin
   if(!du_phase && du_group+1<groups)for(b=0;b<4;b=b+1)begin du_re[b]=1;du_ra[b]=du_group+1;end
   for(b=0;b<4;b=b+1)begin
    if(!du_phase)begin mul_a[127*(8+2*b)+:127]=du_buf[b][255:128];mul_b[127*(8+2*b)+:127]=pivot_b;mul_a[127*(9+2*b)+:127]=du_buf[b][255:128];mul_b[127*(9+2*b)+:127]=pivot_a;end
    else begin mul_a[127*(8+b)+:127]=du_buf[b][127:0];mul_b[127*(8+b)+:127]=pivot_b;end
   end
  end
  // Result phase2: retire first half now. Q0 and folded Q1 of the
  // second half remain in existing b/a holding registers until next edge.
  if(nt_valid[2] && nt_phase[2]==2)for(b=0;b<2;b=b+1)begin
   idx=4*nt_group[2]+b;nv_we[b]=1;nv_wa[b]=2*nt_group[2];
   if(idx<=cap+k)begin nv_wd[b][127:0]=nv_b_n[b];nv_wd[b][255:128]=nv_a_n[b]^{1'b0,mul_z[127*(2*b)+:127]};end
   if(idx<=cap)begin nv_wd[b][383:256]=nv_b_v[b];nv_wd[b][511:384]=nv_a_v[b]^{1'b0,mul_z[127*(2*b+1)+:127]};end
  end
  if(nv_retire_valid)for(b=0;b<2;b=b+1)begin
   idx=4*nv_retire_group+b+2;nv_we[b]=1;nv_wa[b]=2*nv_retire_group+1;
   if(idx<=cap+k)begin nv_wd[b][127:0]=nv_b_n[b+2];nv_wd[b][255:128]=nv_a_n[b+2];end
   if(idx<=cap)begin nv_wd[b][383:256]=nv_b_v[b+2];nv_wd[b][511:384]=nv_a_v[b+2];end
  end
  if(dt_valid[2] && dt_phase[2])for(b=0;b<4;b=b+1)if((4*dt_group[2]+b)>round_i && (4*dt_group[2]+b)<n)begin
   du_we[b]=1;du_wa[b]=dt_group[2];du_wd[b]={du_a[b]^{1'b0,mul_z[127*(8+b)+:127]},du_new0[b]};
  end
 end
 if(state==P_R || state==P_C_FIRST)for(b=0;b<2;b=b+1)begin nv_re[b]=1;nv_ra[b]=2*group_idx+(state==P_C_FIRST);end
 if(state==T_CLEAR)for(b=0;b<4;b=b+1)begin du_we[b]=1;du_wa[b]=group_idx;end
 if(state==C_R || state==S_R || state==C_C_FIRST || state==S_C_FIRST)for(b=0;b<2;b=b+1)begin
  nv_re[b]=1;nv_ra[b]=(term_i>>1)+(state==C_C_FIRST || state==S_C_FIRST);
 end
 if(state==C_R || state==S_R)for(b=0;b<4;b=b+1)begin
  dest=term_i+b+(state==C_R?term_j:qindex);du_re[dest%4]=1;du_ra[dest%4]=dest/4;
 end
 if(state==C_ISSUE || state==S_ISSUE)for(b=0;b<4;b=b+1)begin mul_a[127*b+:127]=coeff[b];mul_b[127*b+:127]=pp[b];end
 if(state==C_WRITE || state==S_WRITE)for(b=0;b<4;b=b+1)if(term_i+b<=term_limit)begin
  dest=term_i+b+(state==C_WRITE?term_j:qindex);du_we[dest%4]=1;du_wa[dest%4]=dest/4;du_wd[dest%4]={128'b0,old_temp[b]^{1'b0,mul_z[127*b+:127]}};
 end
 if(state==T_R)for(b=0;b<4;b=b+1)begin du_re[b]=1;du_ra[b]=group_idx;end
 if(state==V_R)begin nv_re[degree_v[0]]=1;nv_ra[degree_v[0]]=degree_v>>1;end
 if(state==L_R)begin du_re[degree_r[1:0]]=1;du_ra[degree_r[1:0]]=degree_r>>2;end
 if(state==L_MUL)begin mul_a[2032+:127]=lead;mul_b[2032+:127]=inv_lead;end
 if(state==E_MUL && eval_tick<k)for(b=0;b<4;b=b+1)begin mul_a[127*b+:127]=message[eval_tick];mul_b[127*b+:127]=power[b];end
end
integer x,l;
reg found_now;reg [7:0] found_index;reg [127:0] found_a,found_b;
always @* begin
 found_now=0;found_index=0;found_a=0;found_b=0;
 for(l=0;l<4;l=l+1)if(!found_now && (4*scan_group+l)>=round_i && (4*scan_group+l)<n && du_rd[l][255:128]!=0)begin found_now=1;found_index=4*scan_group+l;found_a=du_rd[l][127:0];found_b=du_rd[l][255:128];end
end
always @(posedge clk or negedge rst_n)begin
 if(!rst_n)begin
  state<=IDLE;mode<=0;n<=0;m<=0;k<=0;cap<=0;radius<=0;done<=0;explicit_fail<=0;accepted<=0;
  nt_valid<=0;dt_valid<=0;nv_active<=0;du_active<=0;nv_done<=0;du_done<=0;nv_retire_valid<=0;output_i<=0;
 end else begin
  done<=0;
  // Only tags are reset. Data registers and SRAM become meaningful through tags.
  nt_valid<={nt_valid[1:0],state==U_RUN && nv_active};dt_valid<={dt_valid[1:0],state==U_RUN && du_active};
  for(x=2;x>0;x=x-1)begin nt_phase[x]<=nt_phase[x-1];nt_group[x]<=nt_group[x-1];dt_phase[x]<=dt_phase[x-1];dt_group[x]<=dt_group[x-1];end
  if(state==U_RUN)begin
   if(nv_retire_valid)begin nv_retire_valid<=0;if(nv_retire_group+1==nv_groups)nv_done<=1;end
   if(nv_active)begin
    nt_phase[0]<=nv_phase;nt_group[0]<=nv_group;
    if(nv_phase==0)begin
     for(x=0;x<4;x=x+1)begin nt_square[256*x+:128]<=field_square(x==0?carry_n:nv_current[x-1][255:128],mode);nt_square[256*x+128+:128]<=field_square(x==0?carry_v:nv_current[x-1][511:384],mode);end
     carry_n<=nv_current[3][255:128];carry_v<=nv_current[3][511:384];
     nv_buf[2]<=nv_rd[0];nv_buf[3]<=nv_rd[1];
    end
    if(nv_phase==2)begin nv_phase<=0;nv_group<=nv_group+1;nv_buf[0]<=nv_rd[0];nv_buf[1]<=nv_rd[1];if(nv_group+1==nv_groups)nv_active<=0;end else nv_phase<=nv_phase+1;
   end
   if(du_active)begin
    dt_phase[0]<=du_phase;dt_group[0]<=du_group;
    if(!du_phase)for(x=0;x<4;x=x+1)dt_square[du_group[0]][128*x+:128]<=field_square(du_buf[x][255:128],mode);
    if(du_phase)begin du_phase<=0;du_group<=du_group+1;for(x=0;x<4;x=x+1)du_buf[x]<=du_rd[x];if(du_group+1==groups)du_active<=0;end else du_phase<=1;
   end
   if(nt_valid[2])begin
    if(nt_phase[2]==0)for(x=0;x<4;x=x+1)begin nv_b_n[x]<=nt_square[256*x+:128]^{1'b0,mul_z[127*(2*x)+:127]};nv_b_v[x]<=nt_square[256*x+128+:128]^{1'b0,mul_z[127*(2*x+1)+:127]};end
    if(nt_phase[2]==1)for(x=0;x<4;x=x+1)begin nv_a_n[x]<={1'b0,mul_z[127*(2*x)+:127]};nv_a_v[x]<={1'b0,mul_z[127*(2*x+1)+:127]};end
    if(nt_phase[2]==2)begin
     nv_retire_valid<=1;nv_retire_group<=nt_group[2];
     for(x=2;x<4;x=x+1)begin nv_a_n[x]<=nv_a_n[x]^{1'b0,mul_z[127*(2*x)+:127]};nv_a_v[x]<=nv_a_v[x]^{1'b0,mul_z[127*(2*x+1)+:127]};end
    end
   end
   if(dt_valid[2])begin
    if(!dt_phase[2])for(x=0;x<4;x=x+1)begin du_new0[x]<=dt_square[dt_group[2][0]][128*x+:128]^{1'b0,mul_z[127*(8+2*x)+:127]};du_a[x]<={1'b0,mul_z[127*(9+2*x)+:127]};end
    if(dt_phase[2] && dt_group[2]+1==groups)du_done<=1;
   end
  end
  case(state)
   IDLE:if(start && level!=3)begin
    mode<=level;state<=LOAD;accepted<=0;explicit_fail<=0;output_i<=0;
    case(level)0:begin n<=121;m<=67;k<=4;cap<=58;radius<=53;groups<=31;nv_groups<=16;end
     1:begin n<=161;m<=83;k<=4;cap<=78;radius<=68;groups<=41;nv_groups<=21;end
     2:begin n<=221;m<=127;k<=5;cap<=108;radius<=98;groups<=56;nv_groups<=29;end endcase
   end
   LOAD:if(load_valid && load_kind<3 && load_index<n)begin accepted<=accepted+1;if(accepted+1==3*n)begin state<=CLEAR;group_idx<=0;for(x=0;x<6;x=x+1)begin A[x]<=x==0?128'b1:128'b0;I[x]<=0;end for(x=0;x<5;x=x+1)message[x]<=0;end end
   CLEAR:if(group_idx==63)begin init_i<=0;state<=AI_R;end else group_idx<=group_idx+1;
   AI_R:state<=AI_C;
   AI_C:begin point_g<=gz_rd[init_i[1:0]][127:0];point_z<=gz_rd[init_i[1:0]][255:128];state<=AI_A;end
   AI_A:state<=AI_I;
   AI_I:state<=AI_W;
   AI_W:state<=AI_CA;
   AI_CA:begin aval<=xor_a;state<=AI_CI;end
   AI_CI:begin bval<=xor_i^point_z;inv_x<=aval;inv_beta<=aval;inv_len<=1;inv_bit<=5;inv_target<=m-1;inv_return<=AI_RATIO;state<=INV_SHIFT;end
   INV_SHIFT:begin inv_tmp<=inv_beta;inv_rem<=inv_len;state<=INV_FROB;end
   INV_FROB:if(inv_rem==0)state<=INV_DBL;else if(inv_rem>=4)begin inv_tmp<=packed_frob_output;inv_rem<=inv_rem-4;end else begin inv_tmp<=field_square(inv_tmp,mode);inv_rem<=inv_rem-1;end
   INV_DBL:begin inv_extra<=0;state<=INV_W1;end
   INV_EXTRA:begin inv_extra<=1;state<=INV_W1;end
   INV_W1:state<=INV_W2;
   INV_W2:state<=INV_CAP;
   INV_CAP:begin
    inv_beta<={1'b0,mul_z[2032+:127]};
    if(!inv_extra)begin inv_len<=2*inv_len;if(inv_target[inv_bit])state<=INV_EXTRA;else begin inv_bit<=inv_bit-1;state<=inv_bit==0?INV_DONE:INV_SHIFT;end end
    else begin inv_len<=inv_len+1;inv_bit<=inv_bit-1;state<=inv_bit==0?INV_DONE:INV_SHIFT;end
   end
   INV_DONE:begin inv_result<=field_square(inv_beta,mode);state<=inv_return;end
   AI_RATIO:state<=AI_RW1;
   AI_RW1:state<=AI_RW2;
   AI_RW2:state<=AI_RC;
   AI_RC:begin ratio<={1'b0,mul_z[2032+:127]};state<=AI_UP;end
   AI_UP:state<=AI_UW1;
   AI_UW1:state<=AI_UW2;
   AI_UW2:state<=AI_UC;
   AI_UC:begin
    for(x=0;x<6;x=x+1)begin I[x]<=I[x]^{1'b0,mul_z[127*x+:127]};A[x]<=field_square(x==0?128'b0:A[x-1],mode)^{1'b0,mul_z[127*(x+8)+:127]};end
    if(init_i+1==k)begin group_idx<=0;state<=D_R;end else begin init_i<=init_i+1;state<=AI_R;end
   end
   D_R:state<=D_C;
   D_C:begin for(x=0;x<4;x=x+1)begin zbuf[x]<=gz_rd[x][255:128];power[x]<=gz_rd[x][127:0];acc0[x]<=0;acc1[x]<=0;end eval_tick<=0;state<=D_EVAL;end
   D_EVAL:begin
    if(eval_tick<=k)for(x=0;x<4;x=x+1)power[x]<=field_square(power[x],mode);
    if(eval_tick>=3)for(x=0;x<4;x=x+1)begin acc0[x]<=acc0[x]^{1'b0,mul_z[127*(8+2*x)+:127]};acc1[x]<=acc1[x]^{1'b0,mul_z[127*(9+2*x)+:127]};end
    if(eval_tick==k+3)state<=D_W;else eval_tick<=eval_tick+1;
   end
   D_W:if(group_idx+1==groups)begin round_i<=k;scan_group<=k>>2;state<=SCAN_R;end else begin group_idx<=group_idx+1;state<=D_R;end
   SCAN_R:state<=SCAN_C;
   SCAN_C:begin
    if(scan_group==(round_i>>2))begin old_a<=du_rd[round_i[1:0]][127:0];old_b<=du_rd[round_i[1:0]][255:128];end
    if(found_now)begin pivot_index<=found_index;pivot_a<=found_a;pivot_b<=found_b;state<=SWAP_I;end
    else if(scan_group+1==groups)begin group_idx<=0;degree_n<=-1;degree_v<=-1;state<=P_R;end
    else begin scan_group<=scan_group+1;state<=SCAN_R;end
   end
   SWAP_I:state<=SWAP_P;
   SWAP_P:state<=U_PRIME;
   U_PRIME:state<=U_PRIME_SECOND;
   U_PRIME_SECOND:begin nv_buf[0]<=nv_rd[0];nv_buf[1]<=nv_rd[1];for(x=0;x<4;x=x+1)du_buf[x]<=du_rd[x];state<=U_CAPTURE;end
   U_CAPTURE:begin
    nv_buf[2]<=nv_rd[0];nv_buf[3]<=nv_rd[1];
    carry_n<=0;carry_v<=0;nv_phase<=0;du_phase<=0;nv_group<=0;du_group<=(round_i+1)>>2;nv_active<=1;du_active<=round_i+1<n;nv_done<=0;du_done<=round_i+1>=n;nv_retire_valid<=0;nt_valid<=0;dt_valid<=0;state<=U_RUN;
   end
   U_RUN:if(nv_done && du_done)begin
    if(round_i+1==n)begin group_idx<=0;degree_n<=-1;degree_v<=-1;state<=P_R;end
    else begin round_i<=round_i+1;scan_group<=(round_i+1)>>2;state<=SCAN_R;end
   end
   P_R:state<=P_C_FIRST;
   P_C_FIRST:begin
    for(x=0;x<2;x=x+1)begin if(nv_rd[x][255:128]!=0 && 4*group_idx+x<=cap+k)degree_n<=4*group_idx+x;if(nv_rd[x][511:384]!=0 && 4*group_idx+x<=cap)degree_v<=4*group_idx+x;end
    state<=P_C;
   end
   P_C:begin
    for(x=0;x<2;x=x+1)begin if(nv_rd[x][255:128]!=0 && 4*group_idx+x+2<=cap+k)degree_n<=4*group_idx+x+2;if(nv_rd[x][511:384]!=0 && 4*group_idx+x+2<=cap)degree_v<=4*group_idx+x+2;end
    if(group_idx+1==nv_groups)state<=P_SELECT;else begin group_idx<=group_idx+1;state<=P_R;end
   end
   P_SELECT:if(degree_n==-1 && degree_v==0)begin for(x=0;x<5;x=x+1)message[x]<=I[x];if(I[5]!=0 || (k==4 && I[4]!=0))explicit_fail<=1;state<=CHECK_START;end
    else begin group_idx<=0;state<=T_CLEAR;end
   T_CLEAR:if(group_idx==31)begin
    term_i<=0;term_j<=0;term_power<=A[0];term_limit<=degree_n<cap?degree_n:cap-1;
    if(degree_n<0)begin group_idx<=0;degree_r<=-1;state<=T_R;end else state<=C_R;
   end else group_idx<=group_idx+1;
   C_R:state<=C_C_FIRST;
   C_C_FIRST:begin for(x=0;x<2;x=x+1)coeff[x]<=nv_rd[x][255:128];for(x=0;x<4;x=x+1)old_temp[x]<=du_rd[(term_i+x+term_j)%4][127:0];state<=C_C;end
   C_C:begin for(x=0;x<2;x=x+1)coeff[x+2]<=nv_rd[x][255:128];state<=C_ISSUE;end
   C_ISSUE:state<=C_W1;
   C_W1:state<=C_W2;
   C_W2:state<=C_WRITE;
   C_WRITE:if(term_i+4>term_limit)begin if(term_j==k)begin group_idx<=0;degree_r<=-1;state<=T_R;end else begin term_i<=0;term_j<=term_j+1;term_power<=A[term_j+1];state<=C_R;end end
    else begin term_i<=term_i+4;term_power<=field_square(pp[3],mode);state<=C_R;end
   T_R:state<=T_C;
   T_C:begin for(x=0;x<4;x=x+1)if(du_rd[x][127:0]!=0)degree_r<=4*group_idx+x;if(group_idx==31)state<=T_SELECT;else begin group_idx<=group_idx+1;state<=T_R;end end
   T_SELECT:if(degree_v<0)begin explicit_fail<=1;state<=CANDIDATE;end else state<=V_R;
   V_R:state<=V_C;
   V_C:begin inv_x<=nv_rd[degree_v[0]][511:384];inv_beta<=nv_rd[degree_v[0]][511:384];inv_len<=1;inv_bit<=5;inv_target<=m-1;inv_return<=DIV_SELECT;state<=INV_SHIFT;end
   DIV_SELECT:begin inv_lead<=inv_result;if(degree_r<degree_v)begin if(degree_r>=0)explicit_fail<=1;state<=CANDIDATE;end else begin qindex<=degree_r-degree_v;state<=L_R;end end
   L_R:state<=L_C;
   L_C:begin lead<=du_rd[degree_r[1:0]][127:0];state<=L_MUL;end
   L_MUL:state<=L_W1;
   L_W1:state<=L_W2;
   L_W2:state<=L_CAP;
   L_CAP:begin slead<={1'b0,mul_z[2032+:127]};root_rem<=degree_v==0?0:m-degree_v;state<=ROOT;end
   ROOT:if(root_rem==0)begin if(qindex>=k)explicit_fail<=1;else message[qindex]<=message[qindex]^slead;term_i<=0;term_limit<=degree_v;term_power<=slead;state<=S_R;end
    else if(root_rem>=4)begin slead<=packed_frob_output;root_rem<=root_rem-4;end else begin slead<=field_square(slead,mode);root_rem<=root_rem-1;end
   S_R:state<=S_C_FIRST;
   S_C_FIRST:begin for(x=0;x<2;x=x+1)coeff[x]<=nv_rd[x][511:384];for(x=0;x<4;x=x+1)old_temp[x]<=du_rd[(term_i+x+qindex)%4][127:0];state<=S_C;end
   S_C:begin for(x=0;x<2;x=x+1)coeff[x+2]<=nv_rd[x][511:384];state<=S_ISSUE;end
   S_ISSUE:state<=S_W1;
   S_W1:state<=S_W2;
   S_W2:state<=S_WRITE;
   S_WRITE:if(term_i+4>term_limit)begin group_idx<=0;degree_r<=-1;state<=T_R;end else begin term_i<=term_i+4;term_power<=field_square(pp[3],mode);state<=S_R;end
   CANDIDATE:begin for(x=0;x<5;x=x+1)message[x]<=message[x]^I[x];if(I[5]!=0 || (k==4 && I[4]!=0))explicit_fail<=1;state<=CHECK_START;end
   CHECK_START:begin group_idx<=0;state<=E_R;end
   E_R:state<=E_C;
   E_C:begin for(x=0;x<4;x=x+1)begin zbuf[x]<=gz_rd[x][255:128];power[x]<=gz_rd[x][127:0];acc0[x]<=0;end eval_tick<=0;state<=E_MUL;end
   E_MUL:begin
    if(eval_tick<k)for(x=0;x<4;x=x+1)power[x]<=field_square(power[x],mode);
    if(eval_tick>=3)for(x=0;x<4;x=x+1)acc0[x]<=acc0[x]^{1'b0,mul_z[127*x+:127]};
    if(eval_tick==k+2)begin feed_lane<=0;state<=E_FEED;end else eval_tick<=eval_tick+1;
   end
   E_FEED:if(rank_in_ready)begin if(feed_lane==3 || 4*group_idx+feed_lane+1==n)begin if(group_idx+1==groups)state<=RANK_WAIT;else begin group_idx<=group_idx+1;state<=E_R;end end else feed_lane<=feed_lane+1;end
   RANK_WAIT:if(rank_done)begin if(rank_result>radius)explicit_fail<=1;output_i<=0;state<=OUTPUT;end
   OUTPUT:if(out_ready)begin if(output_i+1==k)begin done<=1;state<=IDLE;end else output_i<=output_i+1;end
   default:state<=IDLE;
  endcase
 end
end
endmodule
