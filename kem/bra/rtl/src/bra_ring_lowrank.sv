// Metadata describes B[j] = XOR_b W[b] & {127{masks[j][b]}}.
// One field read and one field write per cycle; GF lane zero has latency 3.
module bra_ring_lowrank (
 input wire clk,rst_n,invalidate,
 input wire meta_begin,input wire [1:0] meta_level,input wire [7:0] meta_n,
 input wire [3:0] meta_rank,
 input wire basis_we,input wire [2:0] basis_index,input wire [126:0] basis_data,
 input wire mask_we,input wire [7:0] mask_index,input wire [7:0] mask_data,
 input wire meta_commit,
 input wire start,input wire [1:0] level,input wire [7:0] n,
 input wire [11:0] a_base,c_base,
 output wire start_ready,output wire busy,output reg done,
 output wire f_re,output wire [11:0] f_ra,input wire [127:0] f_rd,
 output wire f_we,output wire [11:0] f_wa,output wire [127:0] f_wd,
 output wire [2158:0] mul_a,mul_b,input wire [2158:0] mul_z
);
 localparam IDLE=0,SETUP=1,A_STREAM=2,SCALE=3,DRAIN=4;
 localparam PURPOSE_NONE=0,PURPOSE_A=1,PURPOSE_OLD_R=2;
 reg [2:0] state;
 reg meta_valid,building;reg [1:0] meta_lv;reg [7:0] meta_size;
 reg [3:0] rank_q;reg [7:0] basis_seen;reg [220:0] rows_seen;
 reg [7:0] row_count;reg rows_complete;
 reg [126:0] weights[0:7];reg [7:0] masks[0:220];
 reg [1:0] lv;reg [7:0] size;reg [11:0] abase,cbase;
 reg [2:0] basis;reg [220:0] mask_work;
 reg [126:0] coeff[0:220];reg [7:0] a_issue,scale_issue;
 reg [1:0] read_purpose;reg [7:0] read_index;
 reg [2:0] vp,first_pipe;reg [7:0] tag[0:2];
 reg [126:0] old0,old1;
 wire legal_meta=(meta_level==0 && meta_n==121) ||
                 (meta_level==1 && meta_n==161) ||
                 (meta_level==2 && meta_n==221);
 wire [7:0] expected_basis=(9'b1<<rank_q)-1;
 wire ranges_disjoint=({1'b0,a_base}+n<={1'b0,c_base}) ||
                      ({1'b0,c_base}+n<={1'b0,a_base});
 wire ranges_fit=({1'b0,a_base}+n<=13'd2048) &&
                 ({1'b0,c_base}+n<=13'd2048);
 assign busy=state!=IDLE;
 assign start_ready=state==IDLE && meta_valid && !invalidate && !meta_begin &&
                    level==meta_lv && n==meta_size && ranges_disjoint && ranges_fit;
 wire issue=state==SCALE && scale_issue<size && !invalidate;
 assign f_re=!invalidate && ((state==A_STREAM && a_issue<size) ||
                            (issue && basis!=0));
 assign f_ra=state==A_STREAM?abase+a_issue:cbase+scale_issue;
 assign f_we=!invalidate && vp[2];
 assign f_wa=cbase+tag[2];
 assign f_wd={1'b0,(mul_z[126:0] ^ (first_pipe[2]?127'b0:old1))};
 assign mul_a={2032'b0,(issue?coeff[scale_issue]:127'b0)};
 assign mul_b={2032'b0,(issue?weights[basis]:127'b0)};
 wire [220:0] shifted_mask=mask_work<<1;
 wire high=mask_work[size-1];
 wire [220:0] reduced_mask=shifted_mask ^
          (high ? (lv==2?221'h145:221'h40001):221'b0);
 genvar j;
 generate for(j=0;j<221;j=j+1)begin: cells
  always @(posedge clk)begin
   // Fresh ownership, rather than reset of the large data array.
   if(state==SETUP)coeff[j]<=0;
   else if(read_purpose==PURPOSE_A && j<size && mask_work[j])
    coeff[j]<=coeff[j]^f_rd[126:0];
  end
 end endgenerate
 always @(posedge clk)begin
  if(building && !busy && !invalidate && !meta_begin)begin
   if(basis_we && basis_index<rank_q)weights[basis_index]<=basis_data;
   if(mask_we && mask_index<meta_size)masks[mask_index]<=mask_data&expected_basis;
  end
 end
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin
   state<=IDLE;meta_valid<=0;building<=0;meta_lv<=0;meta_size<=0;rank_q<=0;
   basis_seen<=0;rows_seen<=0;row_count<=0;rows_complete<=0;
   done<=0;lv<=0;size<=0;abase<=0;cbase<=0;
   basis<=0;mask_work<=0;a_issue<=0;scale_issue<=0;read_purpose<=PURPOSE_NONE;
   read_index<=0;vp<=0;first_pipe<=0;tag[0]<=0;tag[1]<=0;tag[2]<=0;
   old0<=0;old1<=0;
  end else if(invalidate)begin
   state<=IDLE;meta_valid<=0;building<=0;basis_seen<=0;rows_seen<=0;
   row_count<=0;rows_complete<=0;
   done<=0;vp<=0;read_purpose<=PURPOSE_NONE;first_pipe<=0;
  end else begin
   done<=0;
   vp<={vp[1:0],issue};first_pipe<={first_pipe[1:0],issue && basis==0};
   tag[0]<=scale_issue;tag[1]<=tag[0];tag[2]<=tag[1];
   read_purpose<=f_re?(state==A_STREAM?PURPOSE_A:PURPOSE_OLD_R):PURPOSE_NONE;
   read_index<=a_issue;
   if(read_purpose==PURPOSE_OLD_R)old0<=f_rd[126:0];
   old1<=old0;
   if(meta_begin && !busy)begin
    meta_valid<=0;building<=legal_meta && meta_rank>=1 && meta_rank<=8;
    meta_lv<=meta_level;meta_size<=meta_n;rank_q<=meta_rank;
    basis_seen<=0;rows_seen<=0;row_count<=0;rows_complete<=0;
   end else if(building && !busy)begin
    if(basis_we && basis_index<rank_q)basis_seen[basis_index]<=1;
    if(mask_we && mask_index<meta_size)begin
     rows_seen[mask_index]<=1;
     // Count unique valid rows, independent of their order and rewrites.
     if(!rows_seen[mask_index])begin
      row_count<=row_count+1;
      if(row_count+1==meta_size)rows_complete<=1;
     end
    end
    if(meta_commit)begin
     building<=0;
     meta_valid<=(basis_seen&expected_basis)==expected_basis && rows_complete;
    end
   end
   case(state)
    IDLE:if(start && start_ready)begin
     lv<=level;size<=n;abase<=a_base;cbase<=c_base;basis<=0;
     vp<=0;read_purpose<=PURPOSE_NONE;state<=SETUP;
    end
    SETUP:begin
     for(integer k=0;k<221;k=k+1)mask_work[k]<=k<size?masks[k][basis]:1'b0;
     a_issue<=0;state<=A_STREAM;
    end
    A_STREAM:begin
     if(f_re)a_issue<=a_issue+1;
     if(read_purpose==PURPOSE_A)begin
      mask_work<=reduced_mask & (lv==0?((221'b1<<121)-1):lv==1?((221'b1<<161)-1):{221{1'b1}});
      if(read_index+1==size)begin scale_issue<=0;state<=SCALE;end
     end
    end
    SCALE:if(issue)begin
     scale_issue<=scale_issue+1;
     if(scale_issue+1==size)state<=DRAIN;
    end
    DRAIN:if(f_we && tag[2]+1==size)begin
     if(basis+1==rank_q)begin done<=1;state<=IDLE;end
     else begin basis<=basis+1;state<=SETUP;end
    end
    default:state<=IDLE;
   endcase
  end
 end
endmodule
