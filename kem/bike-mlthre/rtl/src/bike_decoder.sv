// Natural-coordinate BGF decoder. The only vector storage is the shared 1rw fabric.
module bike_decoder (
 input logic clk,rst_n,start,
 input logic [1:0] level,
 input logic [17:0] r_bits,
 input logic [8:0] dv,
 output logic busy,done,failed,
 output logic mem_req,mem_we,
 output logic [3:0] mem_bank,
 output logic [7:0] mem_addr,
 output logic [1023:0] mem_wdata,
 input logic mem_rvalid,
 input logic [1023:0] mem_rdata,
 output logic idx_req,
 output logic [9:0] idx_addr,
 input logic idx_rvalid,
 input logic [17:0] idx_rdata
);
 typedef enum logic [5:0] {
  IDLE,CLEAR_MEMORY,INITIAL_READ,INITIAL_WAIT,INITIAL_SNAPSHOT,
  THRESHOLD_START,THRESHOLD_WAIT,WORD_START,MASK_READ,MASK_WAIT,
  COUNTER_CLEAR,TAP_READ,TAP_WAIT,WINDOW_READ,WINDOW_WAIT,UPC_ADD,
  DECIDE,ERROR_READ,ERROR_WAIT,ERROR_WRITE,FLIP_WRITE,BLACK_WRITE,GRAY_WRITE,
  WORD_NEXT,UPDATE_READ,UPDATE_WAIT,UPDATE_TAP_READ,UPDATE_TAP_WAIT,
  UPDATE_XOR,UPDATE_WRITE,UPDATE_NEXT,COPY_READ,COPY_WAIT,COPY_CURRENT,
  COPY_SNAPSHOT,COPY_NEXT,PHASE_END,COMPLETE
 } state_t;
 state_t state,window_return;
 logic [1:0] level_q,phase;
 logic [17:0] ring_bits,initial_weight,current_weight,weight_sum;
 logic [8:0] degree,tap;
 logic [7:0] words,word_address;
 logic [3:0] clear_bank;
 logic half;
 logic [2:0] iteration;
 logic [8:0] main_threshold,phase_threshold;
 logic threshold_start,threshold_busy,threshold_done;
 logic [8:0] threshold_value;
 logic signed [31:0] predicted_delta;
 logic [8:0] upc [0:1023];
 logic [1023:0] mask_word,flip_word,black_word,gray_word,error_word;
 logic [1023:0] syndrome_accumulator,copy_word;
 logic [10:0] valid_bits;
 logic [17:0] output_base;
 logic [3:0] window_bank;
 logic [17:0] window_position;
 logic [17:0] window_next_position;
 logic [10:0] window_remaining,window_filled,window_chunk;
 logic [1023:0] window_word,window_piece,window_mask;
 logic [17:0] chunk_to_end;
 logic [10:0] chunk_to_word;
 logic [1023:0] calculated_flip,calculated_black,calculated_gray;
 logic [18:0] plus_tap;
 logic [17:0] minus_tap;
 logic [17:0] selected_index,next_index;
 logic prefetch_pending,prefetch_valid,prefetch_request;
 integer b;
 integer k;
 bike_threshold u_threshold(.clk(clk),.rst_n(rst_n),.start(threshold_start),
  .level(level_q),.initial_weight(initial_weight),.current_weight(current_weight),
  .iteration(iteration),.busy(threshold_busy),.done(threshold_done),
  .threshold(threshold_value),.predicted_delta(predicted_delta));
 function automatic [10:0] popcount(input [1023:0] value);
  reg [10:0] tree [1:2047];integer n;
  begin
   for(n=0;n<1024;n=n+1) tree[1024+n]={10'b0,value[n]};
   for(n=1023;n>0;n=n-1) tree[n]=tree[n*2]+tree[n*2+1];
   popcount=tree[1];
  end
 endfunction
 always_comb begin
  output_base={word_address,10'b0};
  valid_bits=((ring_bits-output_base)>=18'd1024)?11'd1024:(ring_bits-output_base);
  selected_index=((state==UPC_ADD)||(state==UPDATE_XOR))?next_index:idx_rdata;
  plus_tap={1'b0,output_base}+{1'b0,selected_index};
  minus_tap=(output_base>=selected_index)?(output_base-selected_index):(ring_bits-selected_index+output_base);
  phase_threshold=(phase==0)?main_threshold:(((degree+9'd1)>>1)+9'd1);
  chunk_to_word=11'd1024-{1'b0,window_position[9:0]};
  chunk_to_end=ring_bits-window_position;
  window_chunk=window_remaining;
  if(chunk_to_word<window_chunk) window_chunk=chunk_to_word;
  if(chunk_to_end<window_chunk) window_chunk=chunk_to_end[10:0];
  window_next_position=(window_position+window_chunk==ring_bits)?18'd0:(window_position+window_chunk);
  window_mask={1024{1'b1}}>>(11'd1024-window_chunk);
  window_piece=((mem_rdata>>window_position[9:0])&window_mask)<<window_filled;
  calculated_flip=0;calculated_black=0;calculated_gray=0;
  for(b=0;b<1024;b=b+1) begin
   if(b<valid_bits) begin
    if(upc[b]>=phase_threshold) begin
     calculated_black[b]=1;
     calculated_flip[b]=(phase==0)||mask_word[b];
    end else if(upc[b]>=(phase_threshold-9'd3)) calculated_gray[b]=1;
   end
  end
  threshold_start=(state==THRESHOLD_START)&&(current_weight!=0);
  idx_req=(state==TAP_READ)||(state==UPDATE_TAP_READ);
  idx_addr={half,9'b0}+{1'b0,tap};
  prefetch_request=0;
  // Index and vector SRAMs are independent physical 1rw ports. Read the
  // following tap while the current tap's circular vector window is built.
  if(((state==TAP_WAIT)||(state==UPDATE_TAP_WAIT))&&idx_rvalid&&(tap+1<degree)) begin
   idx_req=1;idx_addr={half,9'b0}+{1'b0,tap}+10'd1;prefetch_request=1;
  end else if(((state==UPC_ADD)||(state==UPDATE_XOR))&&prefetch_valid&&(tap+2<degree)) begin
   idx_req=1;idx_addr={half,9'b0}+{1'b0,tap}+10'd2;prefetch_request=1;
  end
  mem_req=0;mem_we=0;mem_bank=0;mem_addr=word_address;mem_wdata=0;
  case(state)
   CLEAR_MEMORY:begin mem_req=1;mem_we=1;mem_bank=clear_bank;end
   INITIAL_READ:begin mem_req=1;mem_bank=8;end
   INITIAL_SNAPSHOT:begin mem_req=1;mem_we=1;mem_bank=10;mem_wdata=copy_word;end
   MASK_READ:begin mem_req=1;mem_bank=((phase==1)?4'd2:4'd4)+half;end
   WINDOW_READ:begin mem_req=1;mem_bank=window_bank;mem_addr=window_position[17:10];end
   WINDOW_WAIT:if(mem_rvalid&&(window_remaining>window_chunk)) begin
    // Consume the tagged current chunk and issue the following chunk on
    // this same edge. Its response uses next_position/remaining after edge.
    mem_req=1;mem_bank=window_bank;mem_addr=window_next_position[17:10];
   end
   ERROR_READ:begin mem_req=1;mem_bank={3'b0,half};end
   ERROR_WRITE:begin mem_req=1;mem_we=1;mem_bank={3'b0,half};mem_wdata=error_word^flip_word;end
   FLIP_WRITE:begin mem_req=1;mem_we=1;mem_bank=4'd6+half;mem_wdata=flip_word;end
   BLACK_WRITE:begin mem_req=1;mem_we=1;mem_bank=4'd2+half;mem_wdata=black_word;end
   GRAY_WRITE:begin mem_req=1;mem_we=1;mem_bank=4'd4+half;mem_wdata=gray_word;end
   UPDATE_READ:begin mem_req=1;mem_bank=8;end
   UPDATE_WRITE:begin mem_req=1;mem_we=1;mem_bank=9;mem_wdata=syndrome_accumulator;end
   COPY_READ:begin mem_req=1;mem_bank=9;end
   COPY_CURRENT:begin mem_req=1;mem_we=1;mem_bank=8;mem_wdata=copy_word;end
   COPY_SNAPSHOT:begin mem_req=1;mem_we=1;mem_bank=10;mem_wdata=copy_word;end
   default:begin end
  endcase
  // Reset prevents even a pending combinational write from reaching the fabric.
  if(!rst_n) begin mem_req=0;idx_req=0;threshold_start=0;end
 end
 always_ff @(posedge clk or negedge rst_n) begin
  if(!rst_n) begin
   state<=IDLE;window_return<=IDLE;busy<=0;done<=0;failed<=0;
   level_q<=0;phase<=0;ring_bits<=0;initial_weight<=0;current_weight<=0;
   weight_sum<=0;degree<=0;tap<=0;words<=0;word_address<=0;clear_bank<=0;
   half<=0;iteration<=0;main_threshold<=0;mask_word<=0;flip_word<=0;
   black_word<=0;gray_word<=0;error_word<=0;syndrome_accumulator<=0;copy_word<=0;
   window_bank<=0;window_position<=0;window_remaining<=0;window_filled<=0;window_word<=0;
   next_index<=0;prefetch_pending<=0;prefetch_valid<=0;
  end else begin
   done<=0;
   if(prefetch_pending&&idx_rvalid) begin
    next_index<=idx_rdata;prefetch_pending<=0;prefetch_valid<=1;
   end
   if(prefetch_request) begin prefetch_pending<=1;prefetch_valid<=0;end
   case(state)
    IDLE:if(start) begin
     busy<=1;failed<=0;level_q<=level;ring_bits<=r_bits;degree<=dv;
     words<=(r_bits+18'd1023)>>10;clear_bank<=0;word_address<=0;
     half<=0;iteration<=1;phase<=0;weight_sum<=0;state<=CLEAR_MEMORY;
     prefetch_pending<=0;prefetch_valid<=0;
    end
    CLEAR_MEMORY:begin
     if(word_address+1==words) begin
      word_address<=0;
      if(clear_bank==7) state<=INITIAL_READ;else clear_bank<=clear_bank+1'b1;
     end else word_address<=word_address+1'b1;
    end
    INITIAL_READ:state<=INITIAL_WAIT;
    INITIAL_WAIT:if(mem_rvalid) begin
     copy_word<=mem_rdata & ({1024{1'b1}}>>(11'd1024-valid_bits));
     weight_sum<=weight_sum+popcount(mem_rdata & ({1024{1'b1}}>>(11'd1024-valid_bits)));
     state<=INITIAL_SNAPSHOT;
    end
    INITIAL_SNAPSHOT:begin
     if(word_address+1==words) begin
      initial_weight<=weight_sum;current_weight<=weight_sum;
      word_address<=0;state<=THRESHOLD_START;
     end else begin word_address<=word_address+1'b1;state<=INITIAL_READ;end
    end
    THRESHOLD_START:begin
     if(current_weight==0) state<=COMPLETE;else state<=THRESHOLD_WAIT;
    end
    THRESHOLD_WAIT:if(threshold_done) begin main_threshold<=threshold_value;state<=WORD_START;end
    WORD_START:begin
     prefetch_pending<=0;prefetch_valid<=0;
     if(phase==0) begin mask_word<={1024{1'b1}};state<=COUNTER_CLEAR;end
     else state<=MASK_READ;
    end
    MASK_READ:state<=MASK_WAIT;
    MASK_WAIT:if(mem_rvalid) begin
     mask_word<=mem_rdata;
     if(mem_rdata==0) begin flip_word<=0;state<=FLIP_WRITE;end
     else state<=COUNTER_CLEAR;
    end
    COUNTER_CLEAR:begin
     for(k=0;k<1024;k=k+1) upc[k]<=0;
     tap<=0;state<=TAP_READ;
     prefetch_pending<=0;prefetch_valid<=0;
    end
    TAP_READ:state<=TAP_WAIT;
    TAP_WAIT:if(idx_rvalid) begin
     window_bank<=10;
     window_position<=(plus_tap>=ring_bits)?(plus_tap-ring_bits):plus_tap[17:0];
     window_remaining<=valid_bits;window_filled<=0;window_word<=0;
     window_return<=UPC_ADD;state<=WINDOW_READ;
    end
    WINDOW_READ:state<=WINDOW_WAIT;
    WINDOW_WAIT:if(mem_rvalid) begin
     window_word<=window_word|window_piece;
     if(window_remaining==window_chunk) state<=window_return;
     else begin
      window_remaining<=window_remaining-window_chunk;
      window_filled<=window_filled+window_chunk;
      window_position<=window_next_position;
      // The next physical read was accepted with this chunk; stay waiting
      // and advance all tags together instead of inserting an issue bubble.
      state<=WINDOW_WAIT;
     end
    end
    UPC_ADD:begin
     for(k=0;k<1024;k=k+1) upc[k]<=upc[k]+window_word[k];
     if(tap+1==degree) begin
      state<=DECIDE;prefetch_pending<=0;prefetch_valid<=0;
     end else begin
      tap<=tap+1'b1;prefetch_valid<=0;
      window_position<=(plus_tap>=ring_bits)?(plus_tap-ring_bits):plus_tap[17:0];
      window_remaining<=valid_bits;window_filled<=0;window_word<=0;
      state<=WINDOW_READ;
     end
    end
    DECIDE:begin
     flip_word<=calculated_flip;black_word<=calculated_black;gray_word<=calculated_gray;
     state<=ERROR_READ;
    end
    ERROR_READ:state<=ERROR_WAIT;
    ERROR_WAIT:if(mem_rvalid) begin error_word<=mem_rdata;state<=ERROR_WRITE;end
    ERROR_WRITE:state<=FLIP_WRITE;
    FLIP_WRITE:begin if(phase==0) state<=BLACK_WRITE;else state<=WORD_NEXT;end
    BLACK_WRITE:state<=GRAY_WRITE;
    GRAY_WRITE:state<=WORD_NEXT;
    WORD_NEXT:begin
     if(word_address+1==words) begin
      word_address<=0;
      if(half) begin half<=0;state<=UPDATE_READ;end
      else begin half<=1;state<=WORD_START;end
     end else begin word_address<=word_address+1'b1;state<=WORD_START;end
    end
    UPDATE_READ:state<=UPDATE_WAIT;
    UPDATE_WAIT:if(mem_rvalid) begin
     syndrome_accumulator<=mem_rdata&({1024{1'b1}}>>(11'd1024-valid_bits));
     tap<=0;half<=0;state<=UPDATE_TAP_READ;
     prefetch_pending<=0;prefetch_valid<=0;
    end
    UPDATE_TAP_READ:state<=UPDATE_TAP_WAIT;
    UPDATE_TAP_WAIT:if(idx_rvalid) begin
     window_bank<=4'd6+half;window_position<=minus_tap;
     window_remaining<=valid_bits;window_filled<=0;window_word<=0;
     window_return<=UPDATE_XOR;state<=WINDOW_READ;
    end
    UPDATE_XOR:begin
     syndrome_accumulator<=syndrome_accumulator^window_word;
     if(tap+1==degree) begin
      tap<=0;prefetch_pending<=0;prefetch_valid<=0;
      if(half) state<=UPDATE_WRITE;
      else begin half<=1;state<=UPDATE_TAP_READ;end
     end else begin
      tap<=tap+1'b1;prefetch_valid<=0;
      window_position<=minus_tap;
      window_remaining<=valid_bits;window_filled<=0;window_word<=0;
      state<=WINDOW_READ;
     end
    end
    UPDATE_WRITE:state<=UPDATE_NEXT;
    UPDATE_NEXT:begin
     if(word_address+1==words) begin word_address<=0;weight_sum<=0;state<=COPY_READ;end
     else begin word_address<=word_address+1'b1;state<=UPDATE_READ;end
    end
    COPY_READ:state<=COPY_WAIT;
    COPY_WAIT:if(mem_rvalid) begin
     copy_word<=mem_rdata;weight_sum<=weight_sum+popcount(mem_rdata);state<=COPY_CURRENT;
    end
    COPY_CURRENT:state<=COPY_SNAPSHOT;
    COPY_SNAPSHOT:state<=COPY_NEXT;
    COPY_NEXT:begin
     if(word_address+1==words) begin
      current_weight<=weight_sum;word_address<=0;half<=0;state<=PHASE_END;
     end else begin word_address<=word_address+1'b1;state<=COPY_READ;end
    end
    PHASE_END:begin
     if(current_weight==0) state<=COMPLETE;
     else if((iteration==1)&&(phase<2)) begin phase<=phase+1'b1;state<=WORD_START;end
     else if(iteration==5) state<=COMPLETE;
     else begin iteration<=iteration+1'b1;phase<=0;state<=THRESHOLD_START;end
    end
    COMPLETE:begin failed<=(current_weight!=0);busy<=0;done<=1;state<=IDLE;end
    default:state<=IDLE;
   endcase
  end
 end
endmodule
