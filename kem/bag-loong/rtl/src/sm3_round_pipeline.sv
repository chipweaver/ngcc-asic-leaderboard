// Datapath-only SM3 round, two real pipeline stages. W0 is in_w[511:480].
// Pre-rotated T, j<16, input formatting, feed-forward and global clock closure
// belong to the caller; none is included in this isolated measurement.
// Accepts a token every clock; out_valid follows in_valid by two clock edges.
// Async reset aborts validity. Data registers deliberately have no reset.
module sm3_round_pipeline (
    input wire clk,
    input wire rst_n,
    input wire in_valid,
    input wire [255:0] in_state,
    input wire [511:0] in_w,
    input wire in_early,
    input wire [31:0] in_t,
    output reg out_valid,
    output reg [255:0] out_state,
    output reg [511:0] out_w
);
    reg stage_valid;
    reg [31:0] s_a,s_b,s_c,s_e,s_f,s_g;
    reg [31:0] s_ss1,s_fd,s_gh,s_w0,s_wx;
    reg [511:0] s_w;
    wire [31:0] a=in_state[255:224], b=in_state[223:192];
    wire [31:0] c=in_state[191:160], d=in_state[159:128];
    wire [31:0] e=in_state[127:96], f=in_state[95:64];
    wire [31:0] g=in_state[63:32], h=in_state[31:0];
    wire [31:0] w0=in_w[511:480], w3=in_w[415:384];
    wire [31:0] w4=in_w[383:352], w7=in_w[287:256];
    wire [31:0] w10=in_w[191:160], w13=in_w[95:64];
    function automatic [31:0] rol(input [31:0] v,input [4:0] n);
        begin rol=(v<<n)|(v>>((6'd32-{1'b0,n})&6'd31)); end
    endfunction
    function automatic [31:0] p0(input [31:0] v);
        begin p0=v^rol(v,5'd9)^rol(v,5'd17); end
    endfunction
    function automatic [31:0] p1(input [31:0] v);
        begin p1=v^rol(v,5'd15)^rol(v,5'd23); end
    endfunction
    function automatic [31:0] csa3(input [31:0] x,input [31:0] y,input [31:0] z);
        reg [31:0] sum,carry;
        begin
            sum=x^y^z;
            carry=((x&y)|(x&z)|(y&z))<<1;
            csa3=sum+carry;
        end
    endfunction
    wire [31:0] ff=in_early?(a^b^c):((a&b)|(a&c)|(b&c));
    wire [31:0] gg=in_early?(e^f^g):(((f^g)&e)^g);
    wire [31:0] w_next=p1(w0^w7^rol(w13,5'd15))^rol(w3,5'd7)^w10;
    wire [31:0] tt1=csa3(s_fd,s_ss1^rol(s_a,5'd12),s_wx);
    wire [31:0] tt2=csa3(s_gh,s_ss1,s_w0);

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin stage_valid<=0;out_valid<=0;end
        else begin stage_valid<=in_valid;out_valid<=stage_valid;end
    end
    always @(posedge clk) begin
        s_a<=a;s_b<=b;s_c<=c;s_e<=e;s_f<=f;s_g<=g;
        s_ss1<=rol(csa3(rol(a,5'd12),e,in_t),5'd7);
        s_fd<=ff+d;s_gh<=gg+h;
        s_w0<=w0;s_wx<=w0^w4;
        s_w<={in_w[479:0],w_next};
        out_state<={tt1,s_a,rol(s_b,5'd9),s_c,p0(tt2),s_e,rol(s_f,5'd19),s_g};
        out_w<=s_w;
    end
endmodule
