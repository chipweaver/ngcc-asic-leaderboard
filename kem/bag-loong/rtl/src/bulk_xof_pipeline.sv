// Tested LANES options are3,4,8; emits2*LANES consecutive counters in two
// physical packet beats. Every round pipeline and output register is counted.
// PRIVATE bulk-XOF prototype. Supported byte lengths:63,95,127,159,92.
// Supported counter base:0..65520, so all16 counters fit16 bits/high8=0.
// All message bytes are fetched from a synchronous128-bit RAM on a cache miss.
// packet lane u carries counter base+u (pair0) or base+8+u (pair1).
// Every asserted packet_valid lane must be accepted; no output backpressure.
module bulk_xof_pipeline #(parameter integer LANES=8) (
    input wire clk,input wire rst_n,input wire start,
    input wire context_clear,input wire prefix_reuse,
    input wire [1:0] context_id,input wire [7:0] input_bytes,
    input wire [31:0] counter_base,
    output wire ready,output reg busy,output reg done,output reg unsupported,
    output wire rd_en,output wire [7:0] rd_addr,input wire [127:0] rd_data,
    output wire [LANES-1:0] packet_valid,output reg packet_pair,
    output reg [LANES*256-1:0] packet_data
);
    localparam [3:0] IDLE=0,CHECK=1,ISSUE=2,LOAD=3,PREPARE=4,
        SINGLE_SETUP=5,SINGLE_RUN=6,SINGLE_DRAIN=7,
        BATCH_SETUP=8,BATCH_RUN=9,BATCH_DRAIN=10;
    localparam [1:0] TAIL63=0,TAIL31=1,TAIL28=2;
    localparam [255:0] IV=256'h7380166f4914b2b9172442d7da8a0600a96f30bc163138aae38dee4db0fb0e4e;
    reg [3:0] state;
    reg [1:0] job_context,job_kind;
    reg [7:0] job_len;
    reg [15:0] job_base;
    reg reuse_job;
    reg [3:0] word_count,word_index;
    reg [1:0] prefix_count,prefix_left;
    reg single_ext;
    reg [6:0] tick;
    reg [31:0] t_rot;
    reg final_s1,final_s2,pair_s1,pair_s2;
    reg [LANES-1:0] valid_reg;
    reg [2:0] cache_valid,ext_valid;
    reg [7:0] cache_len [0:2];
    reg [7:0] ext_high [0:2];
    reg [255:0] base_chain [0:2],ext_chain [0:2];
    reg [503:0] tail_data [0:2];
    reg [127:0] cold_word [0:9];
    reg [255:0] anchor;
    reg [511:0] single_w,batch_template;
    reg [15:0] counter_a [0:LANES-1],counter_b [0:LANES-1];
    wire [511:0] cold0={cold_word[0],cold_word[1],cold_word[2],cold_word[3]};
    wire [511:0] cold1={cold_word[4],cold_word[5],cold_word[6],cold_word[7]};
    wire [511:0] cold2={cold_word[8],cold_word[9],256'd0};
    wire [8:0] total_bytes={1'b0,job_len}+9'd4;
    wire [63:0] bit_length={52'd0,total_bytes,3'd0};
    wire accepted_length=(input_bytes==8'd63)||(input_bytes==8'd95)||
        (input_bytes==8'd127)||(input_bytes==8'd159)||(input_bytes==8'd92);
    wire legal_job=accepted_length && context_id<3 && counter_base[31:16]==0 &&
        counter_base[15:0]<=(65536-2*LANES);
    wire hit=cache_valid[job_context] && cache_len[job_context]==job_len && reuse_job;
    wire ext_hit=ext_valid[job_context] && ext_high[job_context]==8'd0;
    wire single_running=(state==SINGLE_RUN);
    wire batch_running=(state==BATCH_RUN);
    wire issue_any=(batch_running || (single_running && !tick[0])) && !context_clear;
    wire initial_token=batch_running ? tick<7'd2 : tick==0;
    wire early_round=tick<7'd32;
    wire [LANES-1:0] core_valid;
    wire [255:0] core_state [0:LANES-1];
    wire [511:0] core_w [0:LANES-1];
    wire [255:0] final_chain=core_state[0]^anchor;
    wire retire_single=(state==SINGLE_DRAIN) && final_s2 && core_valid[0];
    wire retire_batch=(state==BATCH_DRAIN) && final_s2 && (&core_valid);
    assign ready=(state==IDLE) && rst_n && !context_clear;
    assign rd_en=(state==ISSUE) && rst_n && !context_clear;
    assign rd_addr={word_index,4'd0};
    assign packet_valid=valid_reg & {LANES{rst_n && !context_clear}};
    function automatic [31:0] rol1(input [31:0] v);
        begin rol1={v[30:0],v[31]};end
    endfunction
    genvar u;
    generate for(u=0;u<LANES;u=u+1)begin:round_units
        wire lane_issue=(batch_running || ((u==0) && single_running && !tick[0])) && !context_clear;
        wire [15:0] lane_counter=tick[0]?counter_b[u]:counter_a[u];
        reg [511:0] counter_mask;
        always @* begin
            case(job_kind)
                TAIL63:counter_mask={8'd0,lane_counter,488'd0};
                TAIL31:counter_mask={264'd0,lane_counter,232'd0};
                default:counter_mask={240'd0,lane_counter,256'd0};
            endcase
        end
        wire [511:0] seed_w=batch_running ? (batch_template|counter_mask) : single_w;
        sm3_round_pipeline unit(.clk(clk),.rst_n(rst_n),.in_valid(lane_issue),
            .in_state(initial_token?anchor:core_state[u]),
            .in_w(initial_token?seed_w:core_w[u]),.in_early(early_round),.in_t(t_rot),
            .out_valid(core_valid[u]),.out_state(core_state[u]),.out_w(core_w[u]));
    end endgenerate

    // Control and validity reset asynchronously. Derived data below has no reset.
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin
            state<=IDLE;busy<=0;done<=0;unsupported<=0;valid_reg<=0;
            cache_valid<=0;ext_valid<=0;word_index<=0;prefix_left<=0;
            single_ext<=0;tick<=0;final_s1<=0;final_s2<=0;pair_s1<=0;pair_s2<=0;
        end else if(context_clear)begin
            state<=IDLE;busy<=0;done<=0;unsupported<=0;valid_reg<=0;
            cache_valid<=0;ext_valid<=0;word_index<=0;prefix_left<=0;
            single_ext<=0;tick<=0;final_s1<=0;final_s2<=0;pair_s1<=0;pair_s2<=0;
        end else begin
            done<=0;valid_reg<=0;
            final_s1<=issue_any && tick[6:1]==6'd63;
            final_s2<=final_s1;pair_s1<=tick[0];pair_s2<=pair_s1;
            case(state)
                IDLE:if(start)begin
                    unsupported<=!legal_job;
                    if(!legal_job)begin done<=1;busy<=0;end
                    else begin
                        busy<=1;state<=CHECK;
                        if(!prefix_reuse)begin cache_valid[context_id]<=0;ext_valid[context_id]<=0;end
                    end
                end
                CHECK:begin
                    if(hit)begin
                        if(job_kind==TAIL63 && !ext_hit)begin single_ext<=1;state<=SINGLE_SETUP;end
                        else state<=BATCH_SETUP;
                    end else begin
                        cache_valid[job_context]<=0;ext_valid[job_context]<=0;
                        word_index<=0;prefix_left<=prefix_count;state<=ISSUE;
                    end
                end
                ISSUE:state<=LOAD;
                LOAD:if(word_index+4'd1==word_count)state<=PREPARE;
                     else begin word_index<=word_index+4'd1;state<=ISSUE;end
                PREPARE:begin
                    if(prefix_left==0)begin
                        cache_valid[job_context]<=1;single_ext<=1;
                    end else single_ext<=0;
                    state<=SINGLE_SETUP;
                end
                SINGLE_SETUP:begin tick<=0;state<=SINGLE_RUN;end
                SINGLE_RUN:if(tick==7'd127)state<=SINGLE_DRAIN;else tick<=tick+7'd1;
                SINGLE_DRAIN:if(retire_single)begin
                    if(single_ext)begin
                        ext_valid[job_context]<=1;state<=BATCH_SETUP;
                    end else if(prefix_left>1)begin
                        prefix_left<=prefix_left-2'd1;state<=SINGLE_SETUP;
                    end else begin
                        cache_valid[job_context]<=1;
                        if(job_kind==TAIL63)begin single_ext<=1;state<=SINGLE_SETUP;end
                        else state<=BATCH_SETUP;
                    end
                end
                BATCH_SETUP:begin tick<=0;state<=BATCH_RUN;end
                BATCH_RUN:if(tick==7'd127)state<=BATCH_DRAIN;else tick<=tick+7'd1;
                BATCH_DRAIN:if(retire_batch)begin
                    valid_reg<={LANES{1'b1}};
                    if(pair_s2)begin done<=1;busy<=0;state<=IDLE;end
                end
                default:begin state<=IDLE;busy<=0;end
            endcase
        end
    end

    integer i;
    always @(posedge clk)begin
        if(state==IDLE && start && legal_job && !context_clear)begin
            job_context<=context_id;job_len<=input_bytes;job_base<=counter_base[15:0];reuse_job<=prefix_reuse;
            case(input_bytes)
                8'd63:begin job_kind<=TAIL63;word_count<=4;prefix_count<=0;end
                8'd95:begin job_kind<=TAIL31;word_count<=6;prefix_count<=1;end
                8'd127:begin job_kind<=TAIL63;word_count<=8;prefix_count<=1;end
                8'd159:begin job_kind<=TAIL31;word_count<=10;prefix_count<=2;end
                default:begin job_kind<=TAIL28;word_count<=6;prefix_count<=1;end
            endcase
        end
        if(state==CHECK)begin
            if(hit)begin
                anchor<=(job_kind==TAIL63 && ext_hit)?ext_chain[job_context]:base_chain[job_context];
                single_w<={tail_data[job_context],8'd0};
            end else anchor<=IV;
        end
        if(state==LOAD)cold_word[word_index]<=rd_data;
        if(state==PREPARE)begin
            cache_len[job_context]<=job_len;
            case(job_len)
                8'd63:tail_data[job_context]<=cold0[511:8];
                8'd95:tail_data[job_context]<={cold1[511:264],256'd0};
                8'd127:tail_data[job_context]<=cold1[511:8];
                8'd159:tail_data[job_context]<={cold2[511:264],256'd0};
                default:tail_data[job_context]<={cold1[511:288],280'd0};
            endcase
            if(prefix_left==0)begin
                base_chain[job_context]<=IV;single_w<={cold0[511:8],8'd0};
            end else single_w<=cold0;
        end
        if(state==SINGLE_SETUP || state==BATCH_SETUP)t_rot<=32'h79cc4519;
        else if((single_running || batch_running) && tick[0])begin
            if(tick==7'd31)t_rot<=32'h9d8a7a87;else t_rot<=rol1(t_rot);
        end
        if(retire_single)begin
            anchor<=final_chain;
            if(single_ext)begin ext_chain[job_context]<=final_chain;ext_high[job_context]<=0;end
            else if(prefix_left>1)single_w<=cold1;
            else begin
                base_chain[job_context]<=final_chain;
                single_w<={tail_data[job_context],8'd0};
            end
        end
        if(state==BATCH_SETUP)begin
            case(job_kind)
                TAIL63:batch_template<={24'd0,8'h80,416'd0,bit_length};
                TAIL31:batch_template<={tail_data[job_context][503:256],32'd0,8'h80,160'd0,bit_length};
                default:batch_template<={tail_data[job_context][503:280],32'd0,8'h80,184'd0,bit_length};
            endcase
            for(i=0;i<LANES;i=i+1)begin counter_a[i]<=job_base+i;counter_b[i]<=job_base+LANES+i;end
        end
        if(retire_batch)begin
            for(i=0;i<LANES;i=i+1)packet_data[(LANES*256-1)-i*256-:256]<=core_state[i]^anchor;
            packet_pair<=pair_s2;
        end
    end
endmodule
