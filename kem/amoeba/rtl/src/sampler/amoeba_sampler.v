// Runtime Parse/CBD. All hash messages are generated from raw command seed.
module amoeba_sampler (
 input wire clk, input wire rst_n,
 input wire cmd_valid, output wire cmd_ready,
 input wire cmd_cbd, input wire [3:0] cmd_k, input wire [1:0] cmd_eta,
 input wire [7:0] cmd_label, input wire [511:0] cmd_seed, input wire [2:0] cmd_dst,
 output wire busy, output reg done,
 output reg coef_valid, input wire coef_ready,
 output reg [13:0] coef_addr, output reg [15:0] coef_wdata,
 output reg hash_req_valid, input wire hash_req_ready,
 output reg [511:0] hash_req_block, output reg [255:0] hash_req_chain,
 input wire hash_rsp_valid, input wire [255:0] hash_rsp_chain
);
 localparam [255:0] IV = 256'h7380166f4914b2b9172442d7da8a0600a96f30bc163138aae38dee4db0fb0e4e;
 localparam [4:0] IDLE=0, PREFIX_REQ=1, PREFIX_WAIT=2, TAIL_REQ=3, TAIL_WAIT=4,
   P_STORE=5, P_SCAN=6, P_READ=7, P_FILL=8, P_X1=9, P_X2=10,
   C_READ=11, C_WRITE=12, F_READ0=13, F_READ1=14, F_READ2=15,
   F_CAPTURE=16, F_OUTPUT=17, FINISH=18;
 reg [4:0] state;
 reg mode_cbd;
 reg [1:0] eta;
 reg [7:0] label_r, parse_count;
 reg [2:0] dst;
 reg [11:0] total_n; // 288*K, max2304
 reg [8:0] f_words; // 54*K, max432, one byte's8 F entries/word
 reg [7:0] third_words; // 18*K, max144
 reg [255:0] prefix_chain, digest0, digest1;
 reg [5:0] digest_index; // zero based XOF block index
 reg pair_side, eta_iteration;
 reg [5:0] byte_index;
 reg [2:0] word_index;
 reg [8:0] f_index;
 reg [8:0] read_word;
 reg [55:0] byte_fifo;
 reg [3:0] fifo_bytes;
 reg [7:0] consumed_bytes;
 reg [15:0] candidate1, candidate2;
 reg [11:0] output_index;
 reg [7:0] fold_word;
 reg [3:0] fold_lane;
 reg mem_en,mem_we;
 reg [8:0] mem_addr;
 reg [31:0] mem_wdata;
 wire [31:0] mem_rdata;
 wire legal_k = cmd_k==2 || cmd_k==3 || cmd_k==4 || cmd_k==6 || cmd_k==8;
 assign cmd_ready = rst_n && state==IDLE && legal_k && cmd_dst<=6 && (!cmd_cbd || cmd_eta==1 || cmd_eta==2);
 assign busy = state!=IDLE;
 amoeba_cbd_sram_512x32 u_fmem(.clk(clk),.en(mem_en),.we(mem_we),.addr(mem_addr),.wdata(mem_wdata),.rdata(mem_rdata));

 function [31:0] reverse_bytes;
 input [31:0] x;
 begin reverse_bytes={x[7:0],x[15:8],x[23:16],x[31:24]}; end
 endfunction
 function [15:0] canonical;
 input signed [5:0] x;
 begin if(x<0) canonical=16'd3457+{{10{x[5]}},x}; else canonical=x; end
 endfunction
 reg [511:0] tail;
 reg [7:0] a_byte,b_byte;
 reg signed [4:0] previous;
 reg signed [5:0] delta;
 reg [31:0] updated_word;
 reg signed [5:0] fold_a,fold_b;
 reg [3:0] nibble_a,nibble_b,nibble_e;
 integer j;
 always @* begin
   // SM3 prefix contains exactly seed64. Tail preserves original message length.
   tail=512'b0;
   if(mode_cbd) begin
     tail[511:504]=label_r;
     tail[503:496]={6'b0,eta_iteration,1'b0}+{7'b0,pair_side};
     tail[495:464]={26'b0,digest_index}+32'd1;
     tail[463:456]=8'h80;
     tail[63:0]=64'd560; // (64+label+count+BE32counter)*8
   end else begin
     tail[511:504]=parse_count;
     tail[503:472]={26'b0,digest_index}+32'd1;
     tail[471:464]=8'h80;
     tail[63:0]=64'd552;
   end
   hash_req_valid=state==PREFIX_REQ || state==TAIL_REQ;
   hash_req_block=state==PREFIX_REQ ? {digest0,digest1} : tail;
   hash_req_chain=state==PREFIX_REQ ? IV : prefix_chain;
   mem_en=0; mem_we=0; mem_addr=0; mem_wdata=0;
   a_byte=digest0[255-byte_index[4:0]*8 -: 8];
   b_byte=digest1[255-byte_index[4:0]*8 -: 8];
   updated_word=0;
   previous=0;delta=0;
   for(j=0;j<8;j=j+1) begin
     previous=eta_iteration ? $signed(mem_rdata[j*4 +:4]) : 5'sd0;
     delta=previous+$signed({1'b0,a_byte[j]})-$signed({1'b0,b_byte[j]});
     updated_word[j*4 +:4]=delta[3:0];
   end
   nibble_a=digest0[fold_lane[2:0]*4 +:4];
   nibble_b=digest0[32+fold_lane[2:0]*4 +:4];
   nibble_e=digest0[64+fold_lane[2:0]*4 +:4];
   fold_a=$signed(nibble_a)-$signed(nibble_e);
   fold_b=$signed(nibble_b)+$signed(nibble_e);
   coef_valid=0; coef_addr=0;coef_wdata=0;
   case(state)
     P_STORE: begin
       mem_en=1;mem_we=1;
       mem_addr={digest_index[2:0],3'b0}+word_index;
       mem_wdata=digest0[255-word_index*32 -:32];
     end
     P_READ: begin mem_en=1;mem_addr=read_word;end
     P_X1: begin
       coef_valid=1;coef_addr=dst*14'd2304+output_index;coef_wdata=candidate1;
     end
     P_X2: begin
       coef_valid=1;coef_addr=dst*14'd2304+output_index;coef_wdata=candidate2;
     end
     C_READ: begin mem_en=eta_iteration;mem_addr=f_index;end
     C_WRITE: begin mem_en=1;mem_we=1;mem_addr=f_index;mem_wdata=updated_word;end
     F_READ0: begin mem_en=1;mem_addr=fold_word;end
     F_READ1: begin mem_en=1;mem_addr={1'b0,third_words}+fold_word;end
     F_READ2: begin mem_en=1;mem_addr=({1'b0,third_words}<<1)+fold_word;end
     F_OUTPUT: begin
       coef_valid=1;
       coef_addr=dst*14'd2304+({6'b0,fold_word}<<3)+{11'b0,fold_lane[2:0]}+
         (fold_lane[3] ? ({6'b0,third_words}<<3) : 14'd0);
       coef_wdata=canonical(fold_lane[3] ? fold_b : fold_a);
     end
     default: begin end
   endcase
   // Asynchronous assertion suppresses transactions immediately even before an edge.
   if(!rst_n) begin hash_req_valid=0;coef_valid=0;mem_en=0;mem_we=0;end
 end
 always @(posedge clk or negedge rst_n) begin
   if(!rst_n) begin
     state<=IDLE;done<=0;mode_cbd<=0;eta<=0;label_r<=0;parse_count<=0;
     dst<=0;total_n<=0;f_words<=0;third_words<=0;prefix_chain<=0;
     digest0<=0;digest1<=0;digest_index<=0;pair_side<=0;eta_iteration<=0;
     byte_index<=0;word_index<=0;f_index<=0;read_word<=0;byte_fifo<=0;
     fifo_bytes<=0;consumed_bytes<=0;candidate1<=0;candidate2<=0;
     output_index<=0;fold_word<=0;fold_lane<=0;
   end else begin
     done<=0;
     case(state)
       IDLE: if(cmd_valid && cmd_ready) begin
         mode_cbd<=cmd_cbd;eta<=cmd_eta;label_r<=cmd_label;digest0<=cmd_seed[511:256];digest1<=cmd_seed[255:0];
         dst<=cmd_dst;total_n<=cmd_k*12'd288;f_words<=cmd_k*9'd54;third_words<=cmd_k*8'd18;
         parse_count<=0;digest_index<=0;pair_side<=0;eta_iteration<=0;output_index<=0;
         f_index<=0;state<=PREFIX_REQ;
       end
       PREFIX_REQ: if(hash_req_ready) state<=PREFIX_WAIT;
       PREFIX_WAIT: if(hash_rsp_valid) begin prefix_chain<=hash_rsp_chain;state<=TAIL_REQ;end
       TAIL_REQ: if(hash_req_ready) state<=TAIL_WAIT;
       TAIL_WAIT: if(hash_rsp_valid) begin
         if(!mode_cbd) begin digest0<=hash_rsp_chain;word_index<=0;state<=P_STORE;end
         else if(!pair_side) begin digest0<=hash_rsp_chain;pair_side<=1;state<=TAIL_REQ;end
         else begin digest1<=hash_rsp_chain;byte_index<=0;state<=C_READ;end
       end
       P_STORE: if(word_index==7) begin
         if(digest_index==5) begin
           read_word<=0;fifo_bytes<=0;byte_fifo<=0;consumed_bytes<=0;state<=P_READ;
         end else begin digest_index<=digest_index+1'b1;state<=TAIL_REQ;end
       end else word_index<=word_index+1'b1;
       P_READ: state<=P_FILL;
       P_FILL: begin
         byte_fifo<=byte_fifo | ({24'b0,reverse_bytes(mem_rdata)}<<(fifo_bytes*8));
         fifo_bytes<=fifo_bytes+4;read_word<=read_word+1'b1;state<=P_SCAN;
       end
       P_SCAN: if(fifo_bytes<3) state<=P_READ;
         else begin
           candidate1<={4'b0,byte_fifo[11:8],byte_fifo[7:0]};
           candidate2<={byte_fifo[23:16],4'b0,byte_fifo[15:12]};
           byte_fifo<=byte_fifo>>24;fifo_bytes<=fifo_bytes-3;consumed_bytes<=consumed_bytes+3;
           if({4'b0,byte_fifo[11:8],byte_fifo[7:0]}<16'd3457) state<=P_X1;
           else if({byte_fifo[23:16],4'b0,byte_fifo[15:12]}<16'd3457) state<=P_X2;
           else if(consumed_bytes==189) begin parse_count<=parse_count+1'b1;digest_index<=0;state<=TAIL_REQ;end
           else state<=P_SCAN;
         end
       P_X1: if(coef_ready) begin
         output_index<=output_index+1'b1;
         if(output_index+1'b1==total_n) state<=FINISH;
         else if(candidate2<3457) state<=P_X2;
         else if(consumed_bytes==192) begin parse_count<=parse_count+1'b1;digest_index<=0;state<=TAIL_REQ;end
         else state<=P_SCAN;
       end
       P_X2: if(coef_ready) begin
         output_index<=output_index+1'b1;
         if(output_index+1'b1==total_n) state<=FINISH;
         else if(consumed_bytes==192) begin parse_count<=parse_count+1'b1;digest_index<=0;state<=TAIL_REQ;end
         else state<=P_SCAN;
       end
       C_READ: state<=C_WRITE;
       C_WRITE: begin
         f_index<=f_index+1'b1;
         if(f_index+1'b1==f_words) begin
           if(eta_iteration || eta==1) begin fold_word<=0;state<=F_READ0;end
           else begin eta_iteration<=1;pair_side<=0;digest_index<=0;f_index<=0;state<=TAIL_REQ;end
         end else if(byte_index==31) begin
           digest_index<=digest_index+1'b1;pair_side<=0;state<=TAIL_REQ;
         end else begin byte_index<=byte_index+1'b1;state<=C_READ;end
       end
       F_READ0: state<=F_READ1;
       F_READ1: begin digest0[31:0]<=mem_rdata;state<=F_READ2;end
       F_READ2: begin digest0[63:32]<=mem_rdata;state<=F_CAPTURE;end
       F_CAPTURE: begin digest0[95:64]<=mem_rdata;fold_lane<=0;state<=F_OUTPUT;end
       F_OUTPUT: if(coef_ready) begin
         if(fold_lane==15) begin
           if(fold_word+1'b1==third_words) state<=FINISH;
           else begin fold_word<=fold_word+1'b1;state<=F_READ0;end
         end else fold_lane<=fold_lane+1'b1;
       end
       FINISH: begin done<=1;state<=IDLE;end
       default: state<=IDLE;
     endcase
   end
 end
endmodule
