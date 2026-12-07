// Sparse-support ring multiply with six explicitly instantiated digit units.
// Parameterized FF accumulator tile; every GF result broadcasts to all selected
// coefficients inside the tile. Each tile repeats the full dense/support walk. Dense coefficients
// and output live in separate single-port SRAMs, each one read OR write per clk.
module bag_ring_shared (
 input wire clk,rst_n,input wire [1:0] param,
 input wire load_valid,output wire load_ready,input wire [1:0] load_kind,
 input wire [7:0] load_index,input wire [130:0] load_data,
 input wire start,output wire ready,input wire [3:0] rank,output reg done,
 input wire read_en,input wire [7:0] read_index,
 output reg read_valid,output wire [130:0] read_data,
 output wire [5:0] ext_req_valid,input wire [5:0] ext_req_ready,
 output wire [11:0] ext_op,output wire [785:0] ext_a,ext_b,
 input wire [5:0] ext_rsp_valid,output wire [5:0] ext_rsp_ready,
 input wire [785:0] ext_result
);
localparam integer TILE_WORDS=32;
localparam integer TILE_AW=$clog2(TILE_WORDS);
localparam integer TILE_BITS=7-TILE_AW;
localparam IDLE=0,CLEAR=1,RUN=2,STORE=3;
reg [1:0] state,p;
reg [7:0] n,term_index,store_index;
reg [3:0] nr,support_index;
reg [TILE_BITS-1:0] tile;
wire [6:0] tile_base={tile,{TILE_AW{1'b0}}};
reg all_read,read_pending;
wire hold_valid;
reg [1:0] qhead,qtail;
reg [2:0] qcount;
reg [130:0] queued_a[0:3],queued_support[0:3];
reg [127:0] queued_mask[0:3];
reg [127:0] rolling,pending_mask;
wire [127:0] hold_mask=queued_mask[qhead];
reg [130:0] pending_support;
wire [130:0] hold_support=queued_support[qhead];
wire [130:0] hold_a=queued_a[qhead];
assign hold_valid=(qcount!=0);
reg [130:0] supports[0:7];
reg [127:0] masks[0:7];
reg [130:0] accum[0:TILE_WORDS-1];
reg [5:0] lane_busy;
reg [TILE_WORDS-1:0] lane_mask[0:5];
wire [5:0] req_ready,rsp_valid;
wire [130:0] lane_result[0:5];
reg [5:0] req_valid,rsp_ready;
integer issue_lane,return_lane,z;
wire [143:0] dense_rdata,out_rdata;
reg dense_en,dense_we,out_en,out_we;
reg [6:0] dense_addr,out_addr;
reg [143:0] dense_wdata,out_wdata;
assign ready=rst_n && state==IDLE;
assign load_ready=ready && !start;
assign read_data=out_rdata[130:0];
function automatic [7:0] get_n(input [1:0] pp);
begin case(pp) 0:get_n=43;1:get_n=78;2:get_n=106;3:get_n=125;endcase end
endfunction
function automatic [127:0] mask_n(input [127:0] a,input [1:0] pp);
begin case(pp)
 0:mask_n={{85{1'b0}},a[42:0]};
 1:mask_n={{50{1'b0}},a[77:0]};
 2:mask_n={{22{1'b0}},a[105:0]};
 3:mask_n={{3{1'b0}},a[124:0]};
endcase end endfunction
function automatic [127:0] step_x(input [127:0] a,input [1:0] pp);
reg [127:0] v;reg h;
begin
 case(pp) 0:h=a[42];1:h=a[77];2:h=a[105];3:h=a[124];endcase
 v=mask_n(a<<1,pp);
 if(h) begin
  case(pp)
   0:begin v[0]=~v[0];v[3]=~v[3];v[4]=~v[4];v[6]=~v[6];end
   1:begin v[0]=~v[0];v[3]=~v[3];v[5]=~v[5];v[6]=~v[6];end
   2:begin v[0]=~v[0];v[15]=~v[15];end
   3:begin v[0]=~v[0];v[5]=~v[5];v[6]=~v[6];v[7]=~v[7];end
  endcase
 end
 step_x=v;
end endfunction
bag_sram_sp #(.WIDTH(144),.DEPTH(128),.AW(7),.MASK_W(1)) dense_memory(
 .clk(clk),.en(dense_en),.we(dense_we),.addr(dense_addr),.wdata(dense_wdata),.wmask(1'b1),.rdata(dense_rdata));
bag_sram_sp #(.WIDTH(144),.DEPTH(128),.AW(7),.MASK_W(1)) result_memory(
 .clk(clk),.en(out_en),.we(out_we),.addr(out_addr),.wdata(out_wdata),.wmask(1'b1),.rdata(out_rdata));
assign ext_req_valid=req_valid;
assign req_ready=ext_req_ready;
assign rsp_valid=ext_rsp_valid;
assign ext_rsp_ready=rsp_ready;
assign ext_op=12'b0;
genvar g;
generate for(g=0;g<6;g=g+1)begin:external_lanes
 assign ext_a[131*g+:131]=hold_a;
 assign ext_b[131*g+:131]=hold_support;
 assign lane_result[g]=ext_result[131*g+:131];
end endgenerate
always @* begin
 issue_lane=-1;return_lane=-1;
 for(integer q=0;q<6;q=q+1) begin
  if(issue_lane<0 && !lane_busy[q] && req_ready[q]) issue_lane=q;
  if(return_lane<0 && lane_busy[q] && rsp_valid[q]) return_lane=q;
 end
 req_valid=0;rsp_ready=0;
 if(state==RUN && hold_valid && issue_lane>=0) req_valid[issue_lane]=1'b1;
 if(state==RUN && return_lane>=0) rsp_ready[return_lane]=1'b1;
 dense_en=0;dense_we=0;dense_addr=0;dense_wdata=0;
 out_en=0;out_we=0;out_addr=0;out_wdata=0;
 if(load_ready && load_valid && load_kind==0) begin
  dense_en=1;dense_we=1;dense_addr=load_index[6:0];dense_wdata={13'b0,load_data};
 end
 if(state==RUN && !all_read && qcount+read_pending<4) begin
  dense_en=1;dense_addr=term_index[6:0];
 end
 if(state==STORE) begin
  out_en=1;out_we=1;out_addr=tile_base+store_index[TILE_AW-1:0];out_wdata={13'b0,accum[store_index[TILE_AW-1:0]]};
 end else if(done && read_en && state==IDLE && !start) begin
  out_en=1;out_addr=read_index[6:0];
 end
end
always @(posedge clk or negedge rst_n) begin
 if(!rst_n) begin
  state<=IDLE;done<=0;read_valid<=0;p<=0;n<=43;nr<=0;tile<=0;
  term_index<=0;support_index<=0;store_index<=0;all_read<=0;
  read_pending<=0;qhead<=0;qtail<=0;qcount<=0;lane_busy<=0;
  rolling<=0;pending_mask<=0;
  pending_support<=0;
  // Payload registers are invalid while no command is active. Supports/masks
  // and accumulator are overwritten before use in each complete load/start.
 end else begin
  read_valid<=done && read_en && state==IDLE && !start;
  if(load_valid && load_ready) begin
   if(load_kind==1) supports[load_index[2:0]]<=load_data;
   if(load_kind==2) begin
    for(z=0;z<8;z=z+1) masks[z]<=(masks[z]&~(128'b1<<load_index[6:0]))|({127'b0,load_data[z]}<<load_index[6:0]);
   end
  end
  case(state)
   IDLE:if(start && ready) begin
    p<=param;n<=get_n(param);nr<=rank;tile<=0;done<=0;
    state<=CLEAR;lane_busy<=0;read_pending<=0;qhead<=0;qtail<=0;qcount<=0;
   end
   CLEAR:begin
    for(z=0;z<TILE_WORDS;z=z+1) accum[z]<=0;
    term_index<=0;support_index<=0;rolling<=mask_n(masks[0],p);
    all_read<=0;read_pending<=0;qhead<=0;qtail<=0;qcount<=0;lane_busy<=0;state<=RUN;
   end
   RUN:begin
    if(dense_en) begin
     pending_mask<=rolling;pending_support<=supports[support_index[2:0]];
     if(term_index==n-1) begin
      term_index<=0;
      if(support_index==nr-1) all_read<=1;
      else begin support_index<=support_index+1;rolling<=mask_n(masks[support_index+1],p);end
     end else begin term_index<=term_index+1;rolling<=step_x(rolling,p);end
    end
    read_pending<=dense_en;
    if(read_pending) begin
     queued_a[qtail]<=dense_rdata[130:0];queued_support[qtail]<=pending_support;queued_mask[qtail]<=pending_mask;
     qtail<=qtail+1'b1;
    end
    case({read_pending,(hold_valid && issue_lane>=0)})
     2'b10:qcount<=qcount+1'b1;
     2'b01:qcount<=qcount-1'b1;
     default:begin end
    endcase
    if(hold_valid && issue_lane>=0) begin
     qhead<=qhead+1'b1;lane_busy[issue_lane]<=1;lane_mask[issue_lane]<=hold_mask >> tile_base;
    end
    if(return_lane>=0) begin
     lane_busy[return_lane]<=0;
     for(z=0;z<TILE_WORDS;z=z+1)
      if(lane_mask[return_lane][z]) accum[z]<=accum[z]^lane_result[return_lane];
    end
    if(all_read && !read_pending && !hold_valid && lane_busy==0) begin
     store_index<=0;state<=STORE;
    end
   end
   STORE:begin
    if(store_index==TILE_WORDS-1 || {1'b0,tile_base}+store_index==n-1) begin
     if({1'b0,tile_base}+TILE_WORDS<n) begin tile<=tile+1'b1;state<=CLEAR;end
     else begin done<=1;state<=IDLE;end
    end else store_index<=store_index+1;
   end
  endcase
 end
end
endmodule
