// Complete-candidate binary triangular rank pipeline. Each column owns its
// basis row until the entire candidate drains. Physical bit storage is
// sum(1..127) bits basis and sum(0..126) bits forward data, with real flags.
// No candidate interleaving and no bound on caller rejection retries.
module bra_rank_engine(
 input wire clk,rst_n,input wire start,input wire [8:0] length,
 input wire in_valid,output wire in_ready,input wire [126:0] in_data,
 output reg done,output reg [6:0] rank
);
 reg active;reg [8:0] size,accepted,retired;
 wire [127:0] valid;wire [126:0] occupied;
 assign valid[0]=in_valid && in_ready;
 assign in_ready=active && accepted<size && !start;
 genvar g;
 generate for(g=0;g<127;g=g+1)begin: columns
 localparam BIT=126-g;
 wire [BIT:0] input_data;
 reg [BIT:0] basis;
 reg basis_valid,output_valid;
 if(g==0)begin: first assign input_data=in_data;end
 else begin: follow assign input_data=columns[g-1].output_data;end
 if(BIT>0)begin: has_tail
  reg [BIT-1:0] tail;
  always @(posedge clk)if(valid[g])begin
   if(input_data[BIT])tail<=basis_valid?(input_data[BIT-1:0]^basis[BIT-1:0]):{BIT{1'b0}};
   else tail<=input_data[BIT-1:0];
  end
 end
 // Non-final stages expose their narrowed registered tail to the next column.
 wire [(BIT>0?BIT:1)-1:0] output_data;
 if(BIT>0)assign output_data=has_tail.tail;
 else assign output_data=1'b0;
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin basis_valid<=0;output_valid<=0;end
  else if(start)begin basis_valid<=0;output_valid<=0;end
  else begin
   output_valid<=valid[g];
   if(valid[g] && input_data[BIT] && !basis_valid)basis_valid<=1;
  end
 end
 always @(posedge clk)if(valid[g] && input_data[BIT] && !basis_valid)basis<=input_data;
 assign valid[g+1]=output_valid;
 assign occupied[g]=basis_valid;
 end endgenerate
 // Balanced population count; no long accumulation chain.
 wire [6:0] sum[0:254];
 generate for(g=0;g<128;g=g+1)begin: leaves
  if(g<127)assign sum[127+g]={6'b0,occupied[g]};
  else assign sum[127+g]=0;
 end
 for(g=0;g<127;g=g+1)begin: tree
  assign sum[g]=sum[2*g+1]+sum[2*g+2];
 end endgenerate
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin active<=0;done<=0;rank<=0;size<=0;accepted<=0;retired<=0;end
  else begin
   done<=0;
   if(start)begin active<=1;size<=length;accepted<=0;retired<=0;rank<=0;end
   else if(active)begin
    if(in_valid && in_ready)accepted<=accepted+1;
    if(valid[127])begin retired<=retired+1;if(retired+1==size)begin rank<=sum[0];done<=1;active<=0;end end
   end
  end
 end
endmodule
