// Reference-compatible SM3hash256 and pseudohash512 for byte aligned messages.
// Only original message bytes cross byte_req; synthetic material is local.
module bike_hash (
    input wire clk, rst_n, start, mode_512,
    input wire [18:0] msg_len,
    output wire busy,
    output reg done,
    output reg [511:0] digest,
    output reg byte_req,
    output reg [18:0] byte_addr,
    input wire byte_valid,
    input wire [7:0] byte_data
);
    localparam [255:0] IV=256'h7380166f4914b2b9172442d7da8a0600a96f30bc163138aae38dee4db0fb0e4e;
    // The published auxfunc.c key, byte 0 at the most significant end.
    localparam [511:0] KEY=512'h5307f6d5eb6a3ced3d24c53cc9c82cce2f8936397023f0695c26c80c1ab182a71db02ba92f544018115a96e719662ca32b7c7efc0a6d2482150766ba6f655b8e;
    localparam [1:0] IDLE=0,FILL=1,LAUNCH=2,WAIT_CORE=3;
    reg [1:0] state;
    // Pass 0: msg; 1: ipad||0200||msg; 2: opad||inner;
    // 3: msg||0200; 4: k1||h1. Each pass starts with the actual SM3 IV.
    reg [2:0] pass;
    reg [18:0] length_latched;
    reg [19:0] position,total_length,padded_length;
    reg [511:0] block_buffer;
    reg [255:0] chain,inner,k1,h1;
    wire compress_done;
    wire [255:0] compress_result;
    wire [63:0] bit_length={41'b0,total_length,3'b0};
    reg [7:0] selected_byte;
    wire take_byte=!byte_req || byte_valid;
    assign busy=(state!=IDLE);
    function automatic [255:0] byte_order(input [255:0] words);
        integer j;
        begin
            for(j=0;j<32;j=j+1) byte_order[8*j+:8]=words[255-8*j-:8];
        end
    endfunction
    bike_sm3_compress u_compress(.clk(clk),.rst_n(rst_n),.start(state==LAUNCH),
        .block_data(block_buffer),.state_in(chain),.done(compress_done),.state_out(compress_result));
    always @* begin
        byte_req=0;byte_addr=0;selected_byte=0;
        if(state==FILL) begin
            if(position<total_length) begin
                case(pass)
                    0: begin byte_req=1;byte_addr=position[18:0];selected_byte=byte_data;end
                    1: begin
                        if(position<64) selected_byte=KEY[511-8*position[5:0]-:8]^8'h36;
                        else if(position==64) selected_byte=8'h02;
                        else if(position==65) selected_byte=0;
                        else begin byte_req=1;byte_addr=position-20'd66;selected_byte=byte_data;end
                    end
                    2: begin
                        if(position<64) selected_byte=KEY[511-8*position[5:0]-:8]^8'h5c;
                        else selected_byte=inner[255-8*(position-20'd64)-:8];
                    end
                    3: begin
                        if(position<{1'b0,length_latched}) begin
                            byte_req=1;byte_addr=position[18:0];selected_byte=byte_data;
                        end else if(position=={1'b0,length_latched}) selected_byte=8'h02;
                        else selected_byte=0;
                    end
                    4: begin
                        if(position<32) selected_byte=k1[255-8*position[4:0]-:8];
                        else selected_byte=h1[255-8*position[4:0]-:8];
                    end
                    default:selected_byte=0;
                endcase
            end else if(position==total_length) selected_byte=8'h80;
            else if(position>=padded_length-20'd8)
                selected_byte=bit_length >> (8*(padded_length-20'd1-position));
        end
    end
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            state<=IDLE;done<=0;digest<=0;pass<=0;length_latched<=0;
            position<=0;total_length<=0;padded_length<=0;block_buffer<=0;
            chain<=0;inner<=0;k1<=0;h1<=0;
        end else begin
            done<=0;
            case(state)
                IDLE: if(start) begin
                    state<=FILL;length_latched<=msg_len;pass<=mode_512 ? 3'd1 : 3'd0;
                    position<=0;chain<=IV;digest<=0;
                    total_length<={1'b0,msg_len}+(mode_512 ? 20'd66 : 20'd0);
                    padded_length<=({1'b0,msg_len}+(mode_512 ? 20'd138 : 20'd72))&20'hfffc0;
                end
                FILL: if(take_byte) begin
                    block_buffer[8*position[5:0]+:8]<=selected_byte;
                    position<=position+1'b1;
                    if(position[5:0]==63) state<=LAUNCH;
                end
                LAUNCH: state<=WAIT_CORE;
                WAIT_CORE: if(compress_done) begin
                    chain<=compress_result;
                    if(position<padded_length) state<=FILL;
                    else begin
                        position<=0;chain<=IV;state<=FILL;
                        case(pass)
                            0: begin digest<={256'b0,byte_order(compress_result)};done<=1;state<=IDLE;end
                            1: begin inner<=compress_result;pass<=2;total_length<=96;padded_length<=128;end
                            2: begin
                                k1<=compress_result;pass<=3;
                                total_length<={1'b0,length_latched}+20'd2;
                                padded_length<=({1'b0,length_latched}+20'd74)&20'hfffc0;
                            end
                            3: begin h1<=compress_result;pass<=4;total_length<=64;padded_length<=128;end
                            4: begin digest<={byte_order(compress_result),byte_order(h1)};done<=1;state<=IDLE;end
                            default:state<=IDLE;
                        endcase
                    end
                end
                default:state<=IDLE;
            endcase
        end
    end
endmodule
