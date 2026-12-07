// SM3 compression. State is {H0,...,H7}, each word in numeric order.
// Block byte i is block_data[8*i+:8]. One dependent round per clock.
module bike_sm3_compress (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         start,
    input  wire [511:0] block_data,
    input  wire [255:0] state_in,
    output reg          done,
    output reg  [255:0] state_out
);
    reg active;
    reg [5:0] round_index;
    reg [255:0] saved_state;
    reg [31:0] a,b,c,d,e,f,g,h;
    reg [31:0] w[0:15];
    wire [31:0] t = round_index < 16 ? 32'h79cc4519 : 32'h7a879d8a;
    function automatic [31:0] rol(input [31:0] x,input [4:0] n);
        begin rol = (x << n) | (x >> ((6'd32-{1'b0,n}) & 6'd31)); end
    endfunction
    function automatic [31:0] p0(input [31:0] x);
        begin p0=x^rol(x,5'd9)^rol(x,5'd17); end
    endfunction
    function automatic [31:0] p1(input [31:0] x);
        begin p1=x^rol(x,5'd15)^rol(x,5'd23); end
    endfunction
    wire [31:0] ss1=rol(rol(a,5'd12)+e+rol(t,round_index[4:0]),5'd7);
    wire [31:0] ss2=ss1^rol(a,5'd12);
    wire [31:0] ff=round_index<16 ? a^b^c : (a&b)|(a&c)|(b&c);
    wire [31:0] gg=round_index<16 ? e^f^g : ((f^g)&e)^g;
    wire [31:0] tt1=ff+d+ss2+(w[0]^w[4]);
    wire [31:0] tt2=gg+h+ss1+w[0];
    wire [31:0] next_w=p1(w[0]^w[7]^rol(w[13],5'd15))^rol(w[3],5'd7)^w[10];
    integer i;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            active<=0;done<=0;round_index<=0;state_out<=0;saved_state<=0;
            a<=0;b<=0;c<=0;d<=0;e<=0;f<=0;g<=0;h<=0;
            for(i=0;i<16;i=i+1) w[i]<=0;
        end else begin
            done<=0;
            if(start && !active) begin
                active<=1;round_index<=0;saved_state<=state_in;
                {a,b,c,d,e,f,g,h}<=state_in;
                for(i=0;i<16;i=i+1)
                    w[i]<={block_data[32*i+:8],block_data[32*i+8+:8],
                           block_data[32*i+16+:8],block_data[32*i+24+:8]};
            end else if(active) begin
                a<=tt1;b<=a;c<=rol(b,5'd9);d<=c;
                e<=p0(tt2);f<=e;g<=rol(f,5'd19);h<=g;
                for(i=0;i<15;i=i+1) w[i]<=w[i+1];
                w[15]<=next_w;
                if(round_index==63) begin
                    state_out<=saved_state^{tt1,a,rol(b,5'd9),c,p0(tt2),e,rol(f,5'd19),g};
                    active<=0;done<=1;
                end else round_index<=round_index+1'b1;
            end
        end
    end
endmodule
