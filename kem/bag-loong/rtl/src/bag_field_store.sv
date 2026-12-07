// Bounded scalar scratch and an eight-output broadcast matrix MAC. Physical
// storage is eight 512x128 field banks plus eight 512x16 support-mask banks.
// All bank access uses the same synchronous single-port bag_sram contract.
module bag_field_store (
 input wire clk, input wire rst_n,
 input wire [1:0] op, input wire [1:0] level, input wire is_decrypt,
 input wire en, input wire we, input wire [14:0] addr,
 input wire [127:0] wdata, output wire [127:0] rdata, output wire ready,
 output reg scalar_rvalid, output wire port_idle,
 input wire ct_en, input wire ct_we, input wire [14:0] ct_addr,
 input wire [7:0] ct_wdata, output wire [7:0] ct_rdata,
 output wire [127:0] ct_word_rdata,
 input wire ct_wide, input wire [127:0] ct_word_wdata,
 input wire [15:0] ct_wmask,
 input wire h_valid, output wire h_ready, input wire [1:0] h_mode,
 input wire [96:0] h_data, input wire [6:0] h_row, input wire [6:0] h_col,
 output reg h_done
);
 localparam X=10816, Y=12376, S=13936, R2=15496, R1=17056,
            E=18616, C1=18841, C2=20401;
 localparam IDLE=0, READ_BANKS=1, READ_ACC=2, WRITE_BANKS=3, COMPLETE=4,
            PREPARE=5,CAPTURE=6,PRODUCT=7,
            OVER_READ0=8,OVER_READ1=9,OVER_CAPTURE1=10,OVER_WRITE0=11,OVER_WRITE1=12;
 reg [3:0] state;
 reg [1:0] context_level, context_mode;
 reg context_keygen;
 reg [96:0] broadcast_data;
 reg [6:0] matrix_row, matrix_col;
 reg [4:0] group_start;
 reg [96:0] source_fields [0:7];
 reg [7:0] full_en, full_we, mask_en, mask_we;
 reg [8:0] full_addr [0:7], mask_addr [0:7];
 reg [127:0] full_wdata [0:7];
 reg [15:0] full_wmask [0:7];
 reg [15:0] mask_wdata [0:7];
 wire [127:0] full_rdata [0:7];
 wire [15:0] mask_rdata [0:7];
 wire scalar_mapped, scalar_narrow, scalar_valid, scalar_we;
 wire [11:0] scalar_index;
 wire [127:0] scalar_wdata;
 reg [3:0] scalar_pending;
 wire scalar_accept=en && ready;
 bag_scalar_mapper scalar_mapper(.clk(clk),.rst_n(rst_n),
   .in_valid(scalar_accept),.in_we(we),.in_addr(addr),.in_data(wdata),
   .in_op(op),.in_level(level),.in_decrypt(is_decrypt),
   .out_valid(scalar_valid),.out_we(scalar_we),.out_mapped(scalar_mapped),
   .out_narrow(scalar_narrow),.out_index(scalar_index),.out_data(scalar_wdata));
 reg saved_mapped, saved_narrow;
 reg [2:0] saved_bank;
 reg saved_ct_valid;
 reg [2:0] saved_ct_bank;
 reg [3:0] saved_ct_byte;
 reg [11:0] output_index [0:7], operand_index [0:7];
 reg [7:0] active_lanes;
 reg initialize_acc;
 reg [4:0] output_count;
 integer index_lane, port_lane, capture_lane, offset;
 reg [11:0] first_output,first_operand;
 reg [9:0] source_masks [0:7];
 reg [96:0] accumulators [0:7], products [0:7];
 integer datapath_lane;
 reg late_write;
 reg [11:0] capture_output_first, captured_output_first, write_output_first;
 reg [2:0] capture_operand_bank;
 reg [7:0] capture_active, captured_active, write_active;
 wire overlap_capture=(state==OVER_READ1 || state==OVER_CAPTURE1);
 wire overlap_product=(state==OVER_CAPTURE1 || state==OVER_WRITE0);
 wire overlap_write=(state==OVER_WRITE0 || state==OVER_WRITE1 || late_write);
 reg [11:0] read_operand_base,read_output_base,write_base;
 reg [2:0] read_operand_lane,read_output_lane,write_bank_lane;
 reg [2:0] capture_source_bank,capture_acc_bank;


 // Scalar requests are accepted independently of their physical commit.
 // Drain all mapper stages and the synchronous read response before another
 // owner can touch the banks. The replicated valid shift has no data storage.
 assign port_idle=(state==IDLE) && !late_write && !(|scalar_pending) && !scalar_rvalid && rst_n;
 assign h_ready=((state==IDLE && !late_write) || (state==COMPLETE) ||
                 (state==OVER_WRITE0 && h_mode==0)) &&
                !(|scalar_pending) && !scalar_rvalid && rst_n;
 // Acceptance of an accelerator beat reserves the scalar port that edge.
 assign ready=(state==IDLE) && !late_write && !(h_valid && h_ready) && rst_n;
 assign rdata=!saved_mapped ? 128'b0 : saved_narrow ?
              {112'b0,mask_rdata[saved_bank]} : full_rdata[saved_bank];
 assign ct_rdata=saved_ct_valid ?
                 full_rdata[saved_ct_bank][saved_ct_byte*8+:8] : 8'b0;
 assign ct_word_rdata=saved_ct_valid ? full_rdata[saved_ct_bank] : 128'b0;

 genvar bank;
 generate for(bank=0;bank<8;bank=bank+1) begin: banks
   bag_sram #(.AW(9),.DW(128),.BW(8)) fields (
     .clk(clk),.en(full_en[bank]),.we(full_we[bank]),.addr(full_addr[bank]),
     .wdata(full_wdata[bank]),.wmask(full_wmask[bank]),.rdata(full_rdata[bank]));
   bag_sram #(.AW(9),.DW(16),.BW(8)) masks (
     .clk(clk),.en(mask_en[bank]),.we(mask_we[bank]),.addr(mask_addr[bank]),
     .wdata(mask_wdata[bank]),.wmask(2'b11),.rdata(mask_rdata[bank]));
 end endgenerate

 // Constant stride selection preserves every legal matrix coordinate.
 function automatic [11:0] matrix_stride(input [6:0] coordinate,
                                          input [1:0] l,input use_n1);
  begin
   if(use_n1)case(l)
    0:matrix_stride=coordinate*10;1:matrix_stride=coordinate*12;
    2:matrix_stride=coordinate*14;default:matrix_stride=coordinate*15;
   endcase
   else case(l)
    0:matrix_stride=coordinate*10;1:matrix_stride=coordinate*13;
    default:matrix_stride=coordinate*15;
   endcase
  end
 endfunction
 task automatic accept_broadcast;
  begin
   context_level<=level;context_mode<=h_mode;context_keygen<=(op==0);
   matrix_row<=h_row;matrix_col<=h_col;broadcast_data<=field_limit(h_data,level);
   group_start<=0;state<=PREPARE;
   initialize_acc<=(h_mode==0&&op==0)?(h_col==0):(h_row==0);
   if(h_mode==0&&op==0)begin
    first_output<=matrix_stride(h_row,level,1'b1);
    first_operand<=matrix_stride(h_col,level,1'b1);
    case(level)0:output_count<=10;1:output_count<=12;2:output_count<=14;default:output_count<=15;endcase
   end else begin
    case(level)0:output_count<=10;1:output_count<=13;default:output_count<=15;endcase
    first_operand<=matrix_stride(h_row,level,1'b0)+(h_mode>=2?12'd1560:12'd0);
    case(h_mode)
     0:first_output<=12'd1560+matrix_stride(h_col,level,1'b0);
     1:first_output<=12'd3120+matrix_stride(h_col,level,1'b0);
     default:first_output<=12'd3376+matrix_stride(h_col,level,1'b0);
    endcase
   end
  end
 endtask
 function automatic [96:0] field_limit(input [96:0] v,input [1:0] l);
  begin
   case(l)
    0:field_limit={50'b0,v[46:0]};
    1:field_limit={30'b0,v[66:0]};
    2:field_limit={14'b0,v[82:0]};
    default:field_limit=v;
   endcase
  end
 endfunction
 // A genuine 97x10 carryless product: the full operand retains every field
 // bit, while fixed-support internal masks need at most ten bits.
 function automatic [96:0] narrow_product(input [96:0] a,
                                         input [9:0] b,input [1:0] l);
  reg [105:0] t;
  integer i;
  begin
   t=0;
   for(i=0;i<10;i=i+1) t=t ^ (({9'b0,a}<<i)&{106{b[i]}});
   case(l)
    0:begin
     for(i=55;i>=47;i=i-1) begin
      t[i-47]=t[i-47]^t[i];t[i-42]=t[i-42]^t[i];t[i]=0;
     end
     narrow_product={50'b0,t[46:0]};
    end
    1:begin
     for(i=75;i>=67;i=i-1) begin
      t[i-67]=t[i-67]^t[i];t[i-66]=t[i-66]^t[i];
      t[i-65]=t[i-65]^t[i];t[i-62]=t[i-62]^t[i];t[i]=0;
     end
     narrow_product={30'b0,t[66:0]};
    end
    2:begin
     for(i=91;i>=83;i=i-1) begin
      t[i-83]=t[i-83]^t[i];t[i-81]=t[i-81]^t[i];
      t[i-79]=t[i-79]^t[i];t[i-76]=t[i-76]^t[i];t[i]=0;
     end
     narrow_product={14'b0,t[82:0]};
    end
    default:begin
     for(i=105;i>=97;i=i-1) begin
      t[i-97]=t[i-97]^t[i];t[i-91]=t[i-91]^t[i];t[i]=0;
     end
     narrow_product=t[96:0];
    end
   endcase
  end
 endfunction

 // Index arithmetic is completed before a bank access. All lanes in one
 // eight-wide group are consecutive and therefore select distinct banks.
 always @(posedge clk)begin
  if(state==PREPARE || state==OVER_READ0 || (state==WRITE_BANKS && group_start+8<output_count))begin
   for(datapath_lane=0;datapath_lane<8;datapath_lane=datapath_lane+1)begin
    active_lanes[datapath_lane]<=({1'b0,group_start}+((state==WRITE_BANKS || state==OVER_READ0)?6'd8:6'd0)+datapath_lane)<output_count;
    output_index[datapath_lane]<=first_output+group_start+((state==WRITE_BANKS || state==OVER_READ0)?12'd8:12'd0)+datapath_lane;
    operand_index[datapath_lane]<=first_operand+group_start+((state==WRITE_BANKS || state==OVER_READ0)?12'd8:12'd0)+datapath_lane;
   end
  end
  // A read's bank tags describe the synchronous Q observed one edge later.
  if(state==OVER_READ0 || state==OVER_READ1)begin
   capture_output_first<=output_index[0];
   capture_operand_bank<=operand_index[0][2:0];capture_active<=active_lanes;
  end
  if(overlap_capture)begin
   captured_output_first<=capture_output_first;captured_active<=capture_active;
  end
  if(state==CAPTURE || overlap_capture)begin
   for(datapath_lane=0;datapath_lane<8;datapath_lane=datapath_lane+1)
    if(overlap_capture?capture_active[datapath_lane]:active_lanes[datapath_lane])begin
     capture_source_bank=(overlap_capture?capture_operand_bank:operand_index[0][2:0])+datapath_lane;
     capture_acc_bank=(overlap_capture?capture_output_first[2:0]:output_index[0][2:0])+datapath_lane;
     source_masks[datapath_lane]<=mask_rdata[capture_source_bank][9:0];
     accumulators[datapath_lane]<=initialize_acc?97'b0:full_rdata[capture_acc_bank][96:0];
    end
  end
  if(overlap_product)begin
   write_output_first<=captured_output_first;write_active<=captured_active;
  end
  if(state==PRODUCT || overlap_product)begin
   for(datapath_lane=0;datapath_lane<8;datapath_lane=datapath_lane+1)if(overlap_product?captured_active[datapath_lane]:active_lanes[datapath_lane])begin
    // Select operands before one exact full97x10 product per lane.
    // Capture the complete MAC result before the next group replaces its accumulator.
    products[datapath_lane]<=accumulators[datapath_lane]^narrow_product(
      context_mode==2?source_fields[datapath_lane]:broadcast_data,
      context_mode==2?broadcast_data[9:0]:source_masks[datapath_lane],context_level);
   end
  end
 end

 always @* begin
  full_en=0;full_we=0;mask_en=0;mask_we=0;
  for(port_lane=0;port_lane<8;port_lane=port_lane+1) begin
   full_addr[port_lane]=0;mask_addr[port_lane]=0;
   full_wdata[port_lane]=0;mask_wdata[port_lane]=0;full_wmask[port_lane]=16'hffff;
  end
  if(state==IDLE && scalar_valid && scalar_mapped) begin
   if(scalar_narrow) begin
    mask_en[scalar_index[2:0]]=1;mask_we[scalar_index[2:0]]=scalar_we;
    mask_addr[scalar_index[2:0]]=scalar_index[11:3];
    mask_wdata[scalar_index[2:0]]=scalar_wdata[15:0];
   end else begin
    full_en[scalar_index[2:0]]=1;full_we[scalar_index[2:0]]=scalar_we;
    full_addr[scalar_index[2:0]]=scalar_index[11:3];
    full_wdata[scalar_index[2:0]]=scalar_wdata;
   end
  end
  // Ciphertext bytes reuse dead S storage. Scalar requests have priority;
  // accelerator acceptance blocks both scalar interfaces through ready.
  if(port_idle && ready && !en && ct_en) begin
   full_en[ct_addr[6:4]]=1;full_we[ct_addr[6:4]]=ct_we;
   full_addr[ct_addr[6:4]]={1'b0,ct_addr[14:7]};
   full_wdata[ct_addr[6:4]][ct_addr[3:0]*8+:8]=ct_wdata;
   full_wmask[ct_addr[6:4]]=16'b1<<ct_addr[3:0];
   if(ct_we && ct_wide) begin
    full_wdata[ct_addr[6:4]]=ct_word_wdata;
    full_wmask[ct_addr[6:4]]=ct_wmask;
   end
  end
  // A group occupies consecutive indices, so each fixed bank has exactly
  // one possible lane. Express the lane rotation directly; do not infer eight
  // priority-selected writes to every physical bank.
  read_operand_base=operand_index[0];read_output_base=output_index[0];
  write_base=overlap_write?write_output_first:output_index[0];
  read_operand_lane=0;read_output_lane=0;write_bank_lane=0;
  for(port_lane=0;port_lane<8;port_lane=port_lane+1)begin
   read_operand_lane=port_lane[2:0]-read_operand_base[2:0];
   read_output_lane=port_lane[2:0]-read_output_base[2:0];
   write_bank_lane=port_lane[2:0]-write_base[2:0];
   if(state==READ_BANKS || state==OVER_READ0 || state==OVER_READ1)begin
    if(context_mode==2)begin
     if(active_lanes[read_operand_lane])begin
      full_en[port_lane]=1;
      full_addr[port_lane]=read_operand_base[11:3]+(port_lane[2:0]<read_operand_base[2:0]);
     end
    end else begin
     if(active_lanes[read_operand_lane])begin
      mask_en[port_lane]=1;
      mask_addr[port_lane]=read_operand_base[11:3]+(port_lane[2:0]<read_operand_base[2:0]);
     end
     if(!initialize_acc && active_lanes[read_output_lane])begin
      full_en[port_lane]=1;
      full_addr[port_lane]=read_output_base[11:3]+(port_lane[2:0]<read_output_base[2:0]);
     end
    end
   end
   if(state==READ_ACC && !initialize_acc && active_lanes[read_output_lane])begin
    full_en[port_lane]=1;
    full_addr[port_lane]=read_output_base[11:3]+(port_lane[2:0]<read_output_base[2:0]);
   end
   if((state==WRITE_BANKS || overlap_write) && (overlap_write?write_active[write_bank_lane]:active_lanes[write_bank_lane]))begin
    full_en[port_lane]=1;full_we[port_lane]=1;
    full_addr[port_lane]=write_base[11:3]+(port_lane[2:0]<write_base[2:0]);
    full_wdata[port_lane]={31'b0,products[write_bank_lane]};
   end
  end
 end

 always @(posedge clk or negedge rst_n) begin
  if(!rst_n) begin
   state<=IDLE;late_write<=0;h_done<=0;scalar_pending<=0;scalar_rvalid<=0;saved_mapped<=0;saved_narrow<=0;saved_bank<=0;
   saved_ct_valid<=0;saved_ct_bank<=0;saved_ct_byte<=0;
   context_level<=0;context_mode<=0;context_keygen<=0;
   matrix_row<=0;matrix_col<=0;broadcast_data<=0;group_start<=0;
  end else begin
   h_done<=0;late_write<=0;
   if(late_write)h_done<=1;
   scalar_pending<={scalar_pending[2:0],scalar_accept};
   scalar_rvalid<=scalar_valid && !scalar_we;
   if(scalar_valid && !scalar_we) begin
    saved_mapped<=scalar_mapped;saved_narrow<=scalar_narrow;saved_bank<=scalar_index[2:0];
   end
   if(port_idle && ready && !en && ct_en && !ct_we) begin
    saved_ct_valid<=1;saved_ct_bank<=ct_addr[6:4];saved_ct_byte<=ct_addr[3:0];
   end
   case(state)
    IDLE:if(h_valid && h_ready) accept_broadcast;
    PREPARE:state<=context_mode==0?OVER_READ0:READ_BANKS;
    OVER_READ0:state<=OVER_READ1;
    OVER_READ1:state<=OVER_CAPTURE1;
    OVER_CAPTURE1:state<=OVER_WRITE0;
    OVER_WRITE0:begin
     if(h_valid && h_ready)begin accept_broadcast;late_write<=1;end
     else state<=OVER_WRITE1;
    end
    OVER_WRITE1:begin h_done<=1;state<=IDLE;end
    READ_BANKS:state<=(context_mode==2)?READ_ACC:CAPTURE;
    CAPTURE:state<=PRODUCT;
    PRODUCT:state<=WRITE_BANKS;
    READ_ACC:begin
      for(capture_lane=0;capture_lane<8;capture_lane=capture_lane+1) if(active_lanes[capture_lane])
       source_fields[capture_lane]<=full_rdata[operand_index[capture_lane][2:0]][96:0];
      state<=CAPTURE;
     end
    WRITE_BANKS:if(group_start+8>=output_count) state<=COMPLETE;
                else begin group_start<=group_start+8;state<=READ_BANKS;end
    COMPLETE:begin
      // The previous beat's final bank write committed on the preceding edge.
      // Its completion pulse and acceptance of the next context can coincide.
      h_done<=1;
      if(h_valid && h_ready) accept_broadcast;
      else state<=IDLE;
     end
    default:state<=IDLE;
   endcase
  end
 end
endmodule
