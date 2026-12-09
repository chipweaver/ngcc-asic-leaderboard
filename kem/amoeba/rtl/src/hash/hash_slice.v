module hash_slice #(parameter U=1)(input clk, input rst_n, input load,input [255:0] state_in,input [511:0] msg_in,input [5:0] round_in,output [255:0] state_out,output [511:0] window_out);
reg [255:0] st; reg [511:0] win; reg [5:0] rnd;
wire [255:0] ss[0:U]; wire [511:0] ww[0:U];
assign ss[0]=st; assign ww[0]=win;
function [31:0] rol(input [31:0] x,input integer n); begin rol=(x<<n)|(x>>(32-n));end endfunction
// Carry-save reduction: each bit uses x+y+z = xor +2*majority.
// All intermediates are32bits; discarding bit32 implements modulo2^32.
function [31:0] sum3(input [31:0] x,y,z);
 reg [31:0] s,c;
 begin s=x^y^z;c=((x&y)|(x&z)|(y&z))<<1;sum3=s+c;end
endfunction
function [31:0] sum4(input [31:0] a,b,c,d);
 reg [31:0] s0,c0,s1,c1;
 begin
 s0=a^b^c;c0=((a&b)|(a&c)|(b&c))<<1;
 s1=s0^c0^d;c1=((s0&c0)|(s0&d)|(c0&d))<<1;
 sum4=s1+c1;
 end
endfunction
genvar j;
generate for(j=0;j<U;j=j+1) begin:R
 wire [31:0] a,b,c,d,e,f,g,h;assign {a,b,c,d,e,f,g,h}=ss[j];
 wire [31:0] w0=ww[j][511:480],w4=ww[j][383:352];
 wire [31:0] xn=ww[j][511:480]^ww[j][287:256]^rol(ww[j][95:64],15);
 wire [31:0] wn=xn^rol(xn,15)^rol(xn,23)^rol(ww[j][415:384],7)^ww[j][191:160];
 wire [5:0] r=rnd+j; wire [31:0] t=(r<16)?32'h79cc4519:32'h7a879d8a;
 wire [31:0] t1=rol(sum3(rol(a,12),e,rol(t,r&31)),7), t2=t1^rol(a,12);
 wire [31:0] ff=(r<16)?(a^b^c):((a&b)|(a&c)|(b&c));
 wire [31:0] gg=(r<16)?(e^f^g):((e&f)|(~e&g));
 wire [31:0] aa=sum4(ff,d,t2,w0^w4),ee=sum4(gg,h,t1,w0);
 assign ss[j+1]={aa,a,rol(b,9),c,ee^rol(ee,9)^rol(ee,17),e,rol(f,19),g};
 assign ww[j+1]={ww[j][479:0],wn};
end endgenerate
always @(posedge clk or negedge rst_n) if(!rst_n) begin st<=0;win<=0;rnd<=0;end else if(load) begin st<=state_in;win<=msg_in;rnd<=round_in;end else begin st<=ss[U];win<=ww[U];rnd<=rnd+U;end
assign state_out=st;assign window_out=win;
endmodule
