// Eight complete440bit contexts. WORD32/64 are proposed experiments.
// After direct55 samples the current contexts, these same payload registers
// own next contexts. No pre-start computation and no timing exceptions.
module hashgen440_shadow_context #(parameter integer WORD=64)(
 input wire clk,rst_n,load,prepare,cancel,
 input wire [439:0] context_v,
 output wire [3519:0] values,
 output wire result_ready,finish_this_edge,busy
);
 localparam integer STEPS=(440+WORD-1)/WORD;
 localparam integer IW=(STEPS>1)?$clog2(STEPS):1;
 reg [439:0] value[0:7];
 reg [7:0] carry;
 reg [IW-1:0] step;
 reg active,ready;
 wire [WORD:0] initial_sum[0:7],advance_sum[0:7],word_sum[0:7];
 genvar k;
 generate for(k=0;k<8;k=k+1)begin:lane
  wire [2:0] lane_id=k;
  wire [WORD-1:0] selected_word=(value[k]>>(step*WORD));
  assign initial_sum[k]={1'b0,context_v[WORD-1:0]}+{{(WORD-2){1'b0}},lane_id};
  assign advance_sum[k]={1'b0,value[k][WORD-1:0]}+{{(WORD-3){1'b0}},4'd8};
  assign word_sum[k]={1'b0,selected_word}+{{WORD{1'b0}},carry[k]};
  assign values[k*440+:440]=value[k];
 end endgenerate
 assign result_ready=ready;
 assign finish_this_edge=active&&(step==STEPS-1);
 assign busy=active;
 integer j,w,b;
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin
   carry<=0;step<=0;active<=0;ready<=0;
   for(j=0;j<8;j=j+1)value[j]<=0;
  end else if(load)begin
   // This edge is command acceptance: capture ALL original440bits now.
   // Only low WORD+j is computed here; no scalar update can alter the snapshot.
   for(j=0;j<8;j=j+1)begin
    value[j]<={context_v[439:WORD],initial_sum[j][WORD-1:0]};
    carry[j]<=initial_sum[j][WORD];
   end
   step<=1;active<=1;ready<=0;
  end else if(cancel)begin
   // Final batch retirement or a new unrelated command revokes next ownership.
   // Payload is invalid until the next load; no late partial write survives.
   carry<=0;step<=0;active<=0;ready<=0;
  end else if(prepare)begin
   // The real aigis_sm3 direct55 frontend samples OLD value on this edge.
   // NBA writes below occur only after that capture, even if compression stalls.
   for(j=0;j<8;j=j+1)begin
    value[j][WORD-1:0]<=advance_sum[j][WORD-1:0];
    carry[j]<=advance_sum[j][WORD];
   end
   step<=1;active<=1;ready<=0;
  end else if(active)begin
   for(j=0;j<8;j=j+1)begin
    // Constant bit selects for each chunk; only the selected chunk writes.
    // A single WORD-wide source mux/add per lane supplies every chunk.
    for(w=1;w<STEPS;w=w+1)if(step==w)
     for(b=0;b<WORD;b=b+1)if(w*WORD+b<440)value[j][w*WORD+b]<=word_sum[j][b];
    carry[j]<=word_sum[j][WORD];
   end
   if(step==STEPS-1)begin active<=0;ready<=1;end
   else step<=step+1'b1;
  end
 end
endmodule
