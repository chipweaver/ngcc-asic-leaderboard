// Isolated work-store primitive, complete original virtual span25000..29383.
// Metadata25000..25287 is authoritative non-reset storage; four real1RW
// SRAMs hold25288..29383. No padding/BI/BO byte is removed or aliased.
// Single owner. Writes commit at request handshake (not response consumption).
// Cancel is synchronous, blocks acceptance, masks/drops pending responses;
// already committed writes survive cancel/reset. rst_n clears only ownership.
module aigis_wstore_4bank_ungated_write_turnover_trial_v1(
 input wire clk,rst_n,cancel,
 input wire req_valid,output wire req_ready,input wire req_write,
 input wire[14:0]req_addr,input wire[31:0]req_wdata,input wire[3:0]req_wmask,
 output wire rsp_valid,input wire rsp_ready,output wire[31:0]rsp_rdata,
 output wire rsp_error,output wire[2303:0]metadata_flat
);
 localparam[1:0]IDLE=0,READ_RETURN=1,RESPONSE=2;
 reg[1:0]state;
 // Deliberately NO initial/reset assignment to stored bytes.
 reg[7:0]metadata[0:287];
 reg[31:0]response_data,meta_snapshot;
 reg response_error;
 reg old_response_is_write;
 reg[3:0]read_from_ram;
 reg[1:0]read_bank[0:3];
 reg[15:0]lane_address[0:3],ram_offset[0:3];
 reg bad_request;
 reg[3:0]bank_en,bank_we;
 reg[9:0]bank_addr[0:3];reg[7:0]bank_wdata[0:3];
 wire[7:0]bank_rdata[0:3];
 wire accept=req_valid&&req_ready;
 // Old successful write retires atomically with one next write only.
 // No read, error, or held-response bypass; original commit edge is unchanged.
 wire write_turnover=(state==RESPONSE)&&old_response_is_write&&
     !response_error&&rsp_ready&&req_write;
 assign req_ready=rst_n&&!cancel&&((state==IDLE)||write_turnover);
 assign rsp_valid=rst_n&&!cancel&&(state==RESPONSE);
 assign rsp_rdata=rsp_valid?response_data:32'd0;
 assign rsp_error=rsp_valid?response_error:1'b0;
 genvar g;
 generate for(g=0;g<288;g=g+1)begin:gen_metadata
  assign metadata_flat[8*g+:8]=metadata[g];
 end endgenerate
 generate for(g=0;g<4;g=g+1)begin:gen_bank
  aigis_matrix_sram_1rw #(.DEPTH(1024),.WIDTH(8),.AW(10))u_bank(
   .clk(clk),.en(bank_en[g]),.we(bank_we[g]),.addr(bank_addr[g]),
   .wdata(bank_wdata[g]),.rdata(bank_rdata[g]));
 end endgenerate
 integer lane,bank;
 always @*begin
  bad_request=0;
  for(lane=0;lane<4;lane=lane+1)begin
   //16-bit addition is essential: never wrap32767+lane back into the span.
   lane_address[lane]={1'b0,req_addr}+lane;
   ram_offset[lane]=0;
   if(!req_write||req_wmask[lane])begin
    if(lane_address[lane]<16'd25000||lane_address[lane]>16'd29383)bad_request=1;
   end
   if(lane_address[lane]>=16'd25288&&lane_address[lane]<=16'd29383)
    ram_offset[lane]=lane_address[lane]-16'd25288;
  end
  // Inactive SRAM address/data may toggle; en/we preserve original gating.
  // Rows and byte muxes are unconditional; macro en qualifies every operation.
  bank_addr[0]=req_addr[11:2]-(req_addr[1:0]>2'd0 ? 10'd177:10'd178);
  case(req_addr[1:0])
   2'd0:bank_wdata[0]=req_wdata[0+:8];
   2'd1:bank_wdata[0]=req_wdata[24+:8];
   2'd2:bank_wdata[0]=req_wdata[16+:8];
   2'd3:bank_wdata[0]=req_wdata[8+:8];
  endcase
  bank_addr[1]=req_addr[11:2]-(req_addr[1:0]>2'd1 ? 10'd177:10'd178);
  case(req_addr[1:0])
   2'd0:bank_wdata[1]=req_wdata[8+:8];
   2'd1:bank_wdata[1]=req_wdata[0+:8];
   2'd2:bank_wdata[1]=req_wdata[24+:8];
   2'd3:bank_wdata[1]=req_wdata[16+:8];
  endcase
  bank_addr[2]=req_addr[11:2]-(req_addr[1:0]>2'd2 ? 10'd177:10'd178);
  case(req_addr[1:0])
   2'd0:bank_wdata[2]=req_wdata[16+:8];
   2'd1:bank_wdata[2]=req_wdata[8+:8];
   2'd2:bank_wdata[2]=req_wdata[0+:8];
   2'd3:bank_wdata[2]=req_wdata[24+:8];
  endcase
  bank_addr[3]=req_addr[11:2]-10'd178;
  case(req_addr[1:0])
   2'd0:bank_wdata[3]=req_wdata[24+:8];
   2'd1:bank_wdata[3]=req_wdata[16+:8];
   2'd2:bank_wdata[3]=req_wdata[8+:8];
   2'd3:bank_wdata[3]=req_wdata[0+:8];
  endcase
  bank_en=0;bank_we=0;
  if(accept&&!bad_request)begin
   // Fixed bank0: lane=(bank-req_addr[1:0])mod4; no dynamic bank index.
   case(req_addr[1:0])
    2'd0:if((!req_write||req_wmask[0])&&lane_address[0]>=16'd25288)begin
     bank_en[0]=1;
    end
    2'd1:if((!req_write||req_wmask[3])&&lane_address[3]>=16'd25288)begin
     bank_en[0]=1;
    end
    2'd2:if((!req_write||req_wmask[2])&&lane_address[2]>=16'd25288)begin
     bank_en[0]=1;
    end
    2'd3:if((!req_write||req_wmask[1])&&lane_address[1]>=16'd25288)begin
     bank_en[0]=1;
    end
   endcase
   if(bank_en[0])begin
    bank_we[0]=req_write;
   end
   // Fixed bank1: lane=(bank-req_addr[1:0])mod4; no dynamic bank index.
   case(req_addr[1:0])
    2'd0:if((!req_write||req_wmask[1])&&lane_address[1]>=16'd25288)begin
     bank_en[1]=1;
    end
    2'd1:if((!req_write||req_wmask[0])&&lane_address[0]>=16'd25288)begin
     bank_en[1]=1;
    end
    2'd2:if((!req_write||req_wmask[3])&&lane_address[3]>=16'd25288)begin
     bank_en[1]=1;
    end
    2'd3:if((!req_write||req_wmask[2])&&lane_address[2]>=16'd25288)begin
     bank_en[1]=1;
    end
   endcase
   if(bank_en[1])begin
    bank_we[1]=req_write;
   end
   // Fixed bank2: lane=(bank-req_addr[1:0])mod4; no dynamic bank index.
   case(req_addr[1:0])
    2'd0:if((!req_write||req_wmask[2])&&lane_address[2]>=16'd25288)begin
     bank_en[2]=1;
    end
    2'd1:if((!req_write||req_wmask[1])&&lane_address[1]>=16'd25288)begin
     bank_en[2]=1;
    end
    2'd2:if((!req_write||req_wmask[0])&&lane_address[0]>=16'd25288)begin
     bank_en[2]=1;
    end
    2'd3:if((!req_write||req_wmask[3])&&lane_address[3]>=16'd25288)begin
     bank_en[2]=1;
    end
   endcase
   if(bank_en[2])begin
    bank_we[2]=req_write;
   end
   // Fixed bank3: lane=(bank-req_addr[1:0])mod4; no dynamic bank index.
   case(req_addr[1:0])
    2'd0:if((!req_write||req_wmask[3])&&lane_address[3]>=16'd25288)begin
     bank_en[3]=1;
    end
    2'd1:if((!req_write||req_wmask[2])&&lane_address[2]>=16'd25288)begin
     bank_en[3]=1;
    end
    2'd2:if((!req_write||req_wmask[1])&&lane_address[1]>=16'd25288)begin
     bank_en[3]=1;
    end
    2'd3:if((!req_write||req_wmask[0])&&lane_address[0]>=16'd25288)begin
     bank_en[3]=1;
    end
   endcase
   if(bank_en[3])begin
    bank_we[3]=req_write;
   end
  end
 end
 integer mw;
 always @(posedge clk)begin
  if(rst_n&&!cancel&&accept&&req_write&&!bad_request)begin
   for(mw=0;mw<4;mw=mw+1)if(req_wmask[mw]&&lane_address[mw]<16'd25288)
    metadata[lane_address[mw]-16'd25000]<=req_wdata[8*mw+:8];
  end
 end
 integer x;
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin
   state<=IDLE;response_data<=0;response_error<=0;old_response_is_write<=0;meta_snapshot<=0;read_from_ram<=0;
   for(x=0;x<4;x=x+1)read_bank[x]<=0;
  end else if(cancel)begin
   state<=IDLE;response_data<=0;response_error<=0;old_response_is_write<=0;meta_snapshot<=0;read_from_ram<=0;
   for(x=0;x<4;x=x+1)read_bank[x]<=0;
  end else case(state)
   IDLE:if(accept)begin
    response_data<=0;response_error<=bad_request;old_response_is_write<=req_write;
    if(bad_request||req_write)state<=RESPONSE;
    else begin
     for(x=0;x<4;x=x+1)begin
      read_from_ram[x]<=lane_address[x]>=16'd25288;
      read_bank[x]<=ram_offset[x][1:0];
      if(lane_address[x]<16'd25288)meta_snapshot[8*x+:8]<=metadata[lane_address[x]-16'd25000];
      else meta_snapshot[8*x+:8]<=0;
     end
     state<=READ_RETURN;
    end
   end
   READ_RETURN:begin
    for(x=0;x<4;x=x+1)response_data[8*x+:8]<=read_from_ram[x]?bank_rdata[read_bank[x]]:meta_snapshot[8*x+:8];
    response_error<=0;old_response_is_write<=0;state<=RESPONSE;
   end
   RESPONSE:if(rsp_ready)begin
    if(accept)begin
     // Original metadata/SRAM accept guards commit this new write once.
     state<=RESPONSE;response_data<=0;response_error<=bad_request;
     old_response_is_write<=1'b1;
    end else begin
     state<=IDLE;response_data<=0;response_error<=0;old_response_is_write<=0;
    end
   end
   default:begin state<=IDLE;response_data<=0;response_error<=0;old_response_is_write<=0;end
  endcase
 end
endmodule
