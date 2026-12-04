// SM3 compression only. Direct block/IV interface for an internal hash task pool.
// State word0/byte0 are most significant. No host/sample-dependent constants.
module aigis_sm3_block(
 input wire clk,input wire rst_n,
 input wire req_valid,output wire req_ready,
 input wire [255:0] req_state,input wire [511:0] req_block,
 output reg rsp_valid,input wire rsp_ready,output reg [255:0] rsp_state,
 output wire busy
);
 reg running;
 reg [5:0] round_index;
 reg [255:0] chain;
 reg [31:0] a,b,c,d,e,f,g,h;
 reg [31:0] t_rot,d_plus_w,h_plus_w;
 reg low_rounds;
 reg [31:0] words[0:15];
 wire accept=req_valid&&req_ready;
 wire payload_accept=req_valid&&!running&&(!rsp_valid||rsp_ready);
 assign req_ready=rst_n&&!running&&(!rsp_valid||rsp_ready);
 assign busy=running;
 function automatic [31:0] rol(input [31:0] x,input [4:0] n);
  begin rol=(n==0)?x:((x<<n)|(x>>(6'd32-{1'b0,n})));end
 endfunction
 function automatic [31:0] p0(input [31:0] x);
  begin p0=x^rol(x,5'd9)^rol(x,5'd17);end
 endfunction
 function automatic [31:0] p1(input [31:0] x);
  begin p1=x^rol(x,5'd15)^rol(x,5'd23);end
 endfunction
 function automatic [31:0] add3(input [31:0] x,input [31:0] y,input [31:0] z);
  begin add3=(x^y^z)+(((x&y)|(x&z)|(y&z))<<1);end
 endfunction
 wire [31:0] a12=rol(a,5'd12);
 wire [31:0] ss1=rol(add3(a12,e,t_rot),5'd7);
 wire [31:0] ss2=ss1^a12;
 wire [31:0] ff=low_rounds?(a^b^c):((a&b)|(a&c)|(b&c));
 wire [31:0] gg=low_rounds?(e^f^g):((e&f)|((~e)&g));
 wire [31:0] next_a=add3(ff,d_plus_w,ss2);
 wire [31:0] next_e=p0(add3(gg,h_plus_w,ss1));
 wire [31:0] expanded=p1(words[0]^words[7]^rol(words[13],5'd15))^rol(words[3],5'd7)^words[10];
 always @(posedge clk or negedge rst_n) begin
  if(!rst_n) begin running<=0;round_index<=0;rsp_valid<=0;end
  else begin
   if(rsp_valid&&rsp_ready) rsp_valid<=0;
   if(accept) begin running<=1;round_index<=0;rsp_valid<=0;end
   else if(running) begin
    if(round_index==63) begin running<=0;rsp_valid<=1;end
    else round_index<=round_index+1'b1;
   end
  end
 end
 integer i;
 // Payload flops need no reset: asynchronous control abort invalidates ownership.
 always @(posedge clk) begin
  if(payload_accept) begin
   {a,b,c,d,e,f,g,h}<=req_state;chain<=req_state;
   t_rot<=32'h79cc4519;low_rounds<=1;
   d_plus_w<=req_state[159:128]+(req_block[511:480]^req_block[383:352]);
   h_plus_w<=req_state[31:0]+req_block[511:480];
   for(i=0;i<16;i=i+1) words[i]<=req_block[511-32*i-:32];
  end else if(running) begin
   a<=next_a;b<=a;c<=rol(b,5'd9);d<=c;
   // D/H of the next round are current C/G; prepare these independent sums.
   d_plus_w<=c+(words[1]^words[5]);h_plus_w<=g+words[1];
   if(round_index==15) begin t_rot<=rol(32'h7a879d8a,5'd16);low_rounds<=0;end
   else t_rot<=rol(t_rot,5'd1);
   e<=next_e;f<=e;g<=rol(f,5'd19);h<=g;
   for(i=0;i<15;i=i+1) words[i]<=words[i+1];
   words[15]<=expanded;
   if(round_index==63) rsp_state<=chain^{next_a,a,rol(b,5'd9),c,next_e,e,rol(f,5'd19),g};
  end
 end
endmodule
