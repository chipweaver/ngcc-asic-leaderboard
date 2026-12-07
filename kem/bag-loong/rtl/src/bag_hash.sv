// Optional register bounds for the top generic service: MSG_W15 permits
// <=32767 raw bytes; COUNTER_W3 with counter_start1 and <=1023 output bits
// permits every reached XOF counter1..4. Default32 retains arbitrary counters.
// Optional static bounds: ADDR_W16 and OUTPUT_W10 support this top's
// raw messages <=32767 bytes and XOF outputs <=1023 bits. Counter remains
// full32 including wrap. NO_CACHE1 requires caller context3/no prefix reuse.
// Default parameters retain the general API and original cache semantics.
// Exact SM3 / pseudohash-512 / pseudoXOF service. One clk, async active-low reset.
// Synchronous input SRAM: ISSUE presents rd_addr, LOAD consumes the registered
// response. Wide reads use aligned addresses and big-endian 128-bit packing.
// One round uses two real pipeline stages, with one token fed back every
// other clock. The original message transport and all hash modes are retained.
// XOF contexts 0..2 cache the chain after complete message blocks and <=63 tail
// bytes. Context 3 and messages >192 bytes use uncached execution. prefix_reuse
// asserts caller identity of the named message; false replaces that slot.
// context_clear invalidates all slots at command boundaries. Reset aborts work.
// BULK_XOF fixes the service to XOF, synchronous wide input, 256 output bits
// and one packed result. Default0 retains the full generic byte/packed API.
// For tail63 messages, an extension cache also retains compression of the
// tail plus counter_full[31:24]. Length/base-cache identity and high8 guard reuse;
// first fill and every key change still execute the actual compression.
module bag_hash #(parameter integer BULK_XOF=0, parameter integer ADDR_W=33, parameter integer OUTPUT_W=32, parameter integer NO_CACHE=0, parameter integer MSG_W=32, parameter integer COUNTER_W=32) (
    input wire clk,
    input wire rst_n,
    input wire start,
    input wire [1:0] mode,
    input wire [31:0] input_bytes,
    input wire [31:0] output_bits,
    input wire [31:0] xof_counter_start,
    input wire context_clear,
    input wire prefix_reuse,
    input wire [1:0] context_id,
    input wire wide_input,
    // Optional one-beat result for exactly one 256-bit XOF counter job.
    // All other jobs retain the ordinary byte-write interface.
    input wire packed_xof,
    output wire [255:0] packed_data,
    output wire packed_valid,
    input wire [127:0] rd_wide_data,
    output reg busy,
    output reg done,
    output reg [31:0] rd_addr,
    input wire [7:0] rd_data,
    output reg wr_en,
    output reg [31:0] wr_addr,
    output reg [7:0] wr_data
);
    localparam [3:0] IDLE=0, INIT=1, LOAD=2,
        ROUND_INIT=4, ROUND=5, FEED=6, RESULT=7, WRITE=8, ISSUE=9, LOAD_COMMIT=3;
    localparam [2:0] DIRECT=0, INNER=1, OUTER=2, FIRST=3,
        SECOND=4, XOF=5;
    localparam [511:0] FIXED_KEY = 512'h5307f6d5eb6a3ced3d24c53cc9c82cce2f8936397023f0695c26c80c1ab182a71db02ba92f544018115a96e719662ca32b7c7efc0a6d2482150766ba6f655b8e;
    reg [3:0] state;
    reg [2:0] phase;
    reg [MSG_W-1:0] msg_len;
    reg [COUNTER_W-1:0] counter;
    wire [31:0] counter_full=counter;
    reg [OUTPUT_W-1:0] bits_left;
    reg [ADDR_W-1:0] total_len, padded_len, block_base;
    reg [5:0] load_index, round_index;
    reg [5:0] out_index;
    reg [OUTPUT_W-1:0] out_base;
    reg [31:0] W [0:15];
    reg [31:0] digest [0:7];
    reg [31:0] A,B,C,D,E,F,G,H;
    reg [255:0] inner_value, k_value, first_value;
    reg [2:0] cache_valid;
    reg [2:0] ext_valid;
    reg [7:0] ext_high [0:2];
    reg [31:0] ext_chain [0:23];
    reg [31:0] cache_length [0:2];
    reg [31:0] cache_chain [0:23];
    reg [7:0] cache_tail [0:191];
    reg [1:0] cache_context;
    reg cache_job_enabled, cache_reuse_allowed, active_cache, use_wide, use_packed;
    wire bulk_load=(BULK_XOF!=0) || ((phase!=INNER) && (use_wide || (NO_CACHE==0 && phase==XOF && active_cache)));
    reg [ADDR_W-1:0] position, byte_position;
    reg [63:0] bit_length;
    reg [127:0] assembled,assembled_q,finalized;
    reg [7:0] source_byte;
    reg [7:0] digest_byte;
    reg [31:0] round_t;
    reg round_early,last_issued;
    wire round_valid;
    wire [255:0] round_state;
    wire [511:0] round_words;
    wire round_issue=(state==ROUND_INIT) ||
                     (state==ROUND && round_valid && !last_issued);
    wire [255:0] initial_state={digest[0],digest[1],digest[2],digest[3],digest[4],digest[5],digest[6],digest[7]};
    wire [511:0] initial_words={W[0],W[1],W[2],W[3],W[4],W[5],W[6],W[7],W[8],W[9],W[10],W[11],W[12],W[13],W[14],W[15]};
    sm3_round_pipeline round_unit(.clk(clk),.rst_n(rst_n),.in_valid(round_issue),
      .in_state(state==ROUND_INIT ? initial_state : round_state),
      .in_w(state==ROUND_INIT ? initial_words : round_words),
      .in_early(state==ROUND_INIT ? 1'b1 : round_early),
      .in_t(state==ROUND_INIT ? 32'h79cc4519 : round_t),
      .out_valid(round_valid),.out_state(round_state),.out_w(round_words));
    integer i,j;

    function automatic [31:0] rol(input [31:0] value, input [4:0] amount);
        begin rol=(value << amount) | (value >> ((6'd32-{1'b0,amount}) & 6'd31)); end
    endfunction
    function automatic [31:0] p0(input [31:0] value);
        begin p0=value ^ rol(value,5'd9) ^ rol(value,5'd17); end
    endfunction
    function automatic [31:0] p1(input [31:0] value);
        begin p1=value ^ rol(value,5'd15) ^ rol(value,5'd23); end
    endfunction

    function automatic [7:0] virtual_payload_byte(input [ADDR_W-1:0] p, input [7:0] source);
        reg [7:0] value;
        begin
            value=0;
            if(BULK_XOF!=0) begin
                if(p<{1'b0,msg_len}) value=source;
                else case(p-{1'b0,msg_len})
                    0:value=counter_full[31:24]; 1:value=counter_full[23:16];
                    2:value=counter_full[15:8]; 3:value=counter_full[7:0];
                    default:value=0;
                endcase
            end else begin
            case(phase)
                INNER: begin
                    if(p<33'd64) value=FIXED_KEY[511-p[5:0]*8 -:8]^8'h36;
                    else if(p==33'd64) value=8'h02;
                    else if(p==33'd65) value=8'h00;
                    else if(p<total_len) value=source;
                end
                OUTER: begin
                    if(p<33'd64) value=FIXED_KEY[511-p[5:0]*8 -:8]^8'h5c;
                    else value=inner_value[255-p[4:0]*8 -:8];
                end
                FIRST: begin
                    if(p<{1'b0,msg_len}) value=source;
                    else if(p=={1'b0,msg_len}) value=8'h02;
                end
                SECOND: begin
                    if(p<33'd32) value=k_value[255-p[4:0]*8 -:8];
                    else value=first_value[255-p[4:0]*8 -:8];
                end
                XOF: begin
                    if(p<{1'b0,msg_len}) value=source;
                    else case(p-{1'b0,msg_len})
                        0:value=counter_full[31:24]; 1:value=counter_full[23:16];
                        2:value=counter_full[15:8]; 3:value=counter_full[7:0];
                        default:value=0;
                    endcase
                end
                default:value=source;
            endcase
            end
            virtual_payload_byte=value;
        end
    endfunction

    // Padding selection is applied after the registered payload, in COMMIT.
    // Position/length/index are held throughout ISSUE/LOAD/COMMIT.
    function automatic [7:0] pad_byte(input [ADDR_W-1:0] p, input [7:0] payload);
        begin
            if(p<total_len) pad_byte=payload;
            else if(p==total_len) pad_byte=8'h80;
            else if(p>=padded_len-33'd8) pad_byte=bit_length[63-p[2:0]*8 -:8];
            else pad_byte=0;
        end
    endfunction

    assign packed_data={digest[0],digest[1],digest[2],digest[3],digest[4],digest[5],digest[6],digest[7]};
    assign packed_valid=(state==WRITE) && ((BULK_XOF!=0) || use_packed);

    always_comb begin
        position=block_base+{27'd0,load_index};
        bit_length={28'd0,total_len,3'd0};
        rd_addr=0;
        if(state==ISSUE || state==LOAD) begin
            if(BULK_XOF!=0) begin
                if(position<{1'b0,msg_len}) rd_addr=position;
            end else if(phase==INNER) begin
                if(position>=33'd66 && position<total_len) rd_addr=position-33'd66;
            end else if((phase==DIRECT || phase==FIRST || phase==XOF) && position<{1'b0,msg_len})
                rd_addr=position;
        end
        assembled=0;finalized=0;
        byte_position=position;
        source_byte=rd_data;
        for(j=0;j<16;j=j+1) begin
            byte_position=bulk_load ? {position[ADDR_W-1:4],4'b0000}+j : position+j;
            if(bulk_load) source_byte=rd_wide_data[127-j*8 -:8];
            else source_byte=rd_data;
            if(NO_CACHE==0 && phase==XOF && active_cache)
                source_byte=cache_tail[{cache_context,6'b0}+byte_position[5:0]];
            assembled[127-j*8 -:8]=virtual_payload_byte(byte_position,source_byte);
            finalized[127-j*8 -:8]=pad_byte(byte_position,assembled_q[127-j*8 -:8]);
        end
    end

    always @* begin
        digest_byte=digest[out_index[4:2]][31-out_index[1:0]*8 -: 8];
        wr_en=(state==WRITE) && (BULK_XOF==0) && !use_packed;
        wr_addr=out_base+{26'd0,out_index};
        if(phase==SECOND && out_index<6'd32)
            wr_data=first_value[255-out_index[4:0]*8 -: 8];
        else wr_data=digest_byte;
        if(phase==XOF && bits_left<32'd8)
            wr_data=digest_byte & (8'hff << (4'd8-bits_left[3:0]));
    end

    // Immutable command metadata is captured on every accepted start before INIT.
    // It is never consumed in IDLE or before that capture after an async abort.
    always @(posedge clk) if(rst_n && state==IDLE && start) msg_len<=input_bytes;

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            state<=IDLE; phase<=(BULK_XOF!=0)?XOF:DIRECT; busy<=0; done<=0;
            cache_valid<=0; ext_valid<=0; cache_context<=0; cache_job_enabled<=0;
            cache_reuse_allowed<=0; active_cache<=0; use_wide<=0; use_packed<=0;
            bits_left<=0; counter<=1; total_len<=0;
            padded_len<=0; block_base<=0; load_index<=0;
            round_index<=0; round_t<=32'h79cc4519; round_early<=1; last_issued<=0; out_index<=0; out_base<=0;
            A<=0; B<=0; C<=0; D<=0; E<=0; F<=0; G<=0; H<=0;
            inner_value<=0; k_value<=0; first_value<=0;
            for(i=0;i<8;i=i+1) digest[i]<=0;
        end else begin
            // Static XOF helpers do not use the generic two-pass intermediates.
            // Give them clocked constant assignments rather than reset-only storage.
            if(BULK_XOF!=0) begin
                inner_value<=0; k_value<=0; first_value<=0;
            end
            done<=0;
            case(state)
                IDLE: if(start) begin
                    busy<=1;
                    bits_left<=(BULK_XOF!=0)?32'd256:output_bits;
                    counter<=xof_counter_start; out_base<=0;
                    use_wide<=(BULK_XOF!=0)?1'b1:wide_input;
                    use_packed<=(BULK_XOF!=0)?1'b1:(packed_xof && mode==2 && output_bits==256);
                    cache_context<=context_id;
                    cache_job_enabled<=(NO_CACHE==0) && ((BULK_XOF!=0)||mode==2) && input_bytes<=192 && context_id<3;
                    cache_reuse_allowed<=prefix_reuse;
                    // prefix_reuse=false replaces this message identity even
                    // when its byte length is unchanged.
                    if(NO_CACHE==0 && ((BULK_XOF!=0)||mode==2) && context_id<3 && !prefix_reuse) begin
                        cache_valid[context_id]<=0; ext_valid[context_id]<=0;
                    end
                    if(BULK_XOF!=0) begin
                        phase<=XOF; total_len<={1'b0,input_bytes}+33'd4; state<=INIT;
                    end else if(mode==2 && output_bits==0) begin busy<=0; done<=1; end
                    else begin
                        case(mode)
                            1: begin phase<=INNER; total_len<={1'b0,input_bytes}+33'd66; end
                            2: begin phase<=XOF; total_len<={1'b0,input_bytes}+33'd4; end
                            default: begin phase<=DIRECT; total_len<={1'b0,input_bytes}; end
                        endcase
                        state<=INIT;
                    end
                end
                INIT: begin
                    digest[0]<=32'h7380166f; digest[1]<=32'h4914b2b9;
                    digest[2]<=32'h172442d7; digest[3]<=32'hda8a0600;
                    digest[4]<=32'ha96f30bc; digest[5]<=32'h163138aa;
                    digest[6]<=32'he38dee4d; digest[7]<=32'hb0fb0e4e;
                    padded_len<=((total_len+33'd72)>>6)<<6;
                    active_cache<=0;
                    if(NO_CACHE==0 && phase==XOF && cache_job_enabled && cache_valid[cache_context] &&
                       cache_length[cache_context]==msg_len && (cache_reuse_allowed || out_base!=0)) begin
                        active_cache<=1;
                        if(msg_len[5:0]==6'd63 && ext_valid[cache_context] &&
                           ext_high[cache_context]==counter_full[31:24]) begin
                            for(i=0;i<8;i=i+1) digest[i]<=ext_chain[{cache_context,3'b0}+i];
                            block_base<=(msg_len & 32'hffffffc0)+33'd64;
                        end else begin
                            for(i=0;i<8;i=i+1) digest[i]<=cache_chain[{cache_context,3'b0}+i];
                            block_base<=(msg_len & 32'hffffffc0);
                        end
                    end else begin
                        block_base<=0;
                        // A base-cache miss establishes a new identity/length.
                        if(NO_CACHE==0 && phase==XOF && cache_job_enabled) ext_valid[cache_context]<=0;
                        if(NO_CACHE==0 && phase==XOF && cache_job_enabled && msg_len<64) begin
                            cache_chain[{cache_context,3'b0}+0]<=32'h7380166f;
                            cache_chain[{cache_context,3'b0}+1]<=32'h4914b2b9;
                            cache_chain[{cache_context,3'b0}+2]<=32'h172442d7;
                            cache_chain[{cache_context,3'b0}+3]<=32'hda8a0600;
                            cache_chain[{cache_context,3'b0}+4]<=32'ha96f30bc;
                            cache_chain[{cache_context,3'b0}+5]<=32'h163138aa;
                            cache_chain[{cache_context,3'b0}+6]<=32'he38dee4d;
                            cache_chain[{cache_context,3'b0}+7]<=32'hb0fb0e4e;
                        end
                    end
                    load_index<=0; state<=ISSUE;
                end
                ISSUE: state<=LOAD;
                LOAD: begin
                    // SRAM response is valid on this edge; preserve the complete
                    // assembled beat before the W-register selection/mux stage.
                    if(bulk_load) assembled_q<=assembled;
                    else assembled_q[127:120]<=assembled[127:120];
                    if(bulk_load) begin
                        if(NO_CACHE==0 && phase==XOF && cache_job_enabled && !active_cache &&
                           block_base==(msg_len & 32'hffffffc0)) begin
                            for(i=0;i<16;i=i+1)
                                if(position+i<{1'b0,msg_len})
                                    cache_tail[{cache_context,load_index[5:4],i[3:0]}]<=rd_wide_data[127-i*8 -:8];
                        end
                    end else begin
                        if(NO_CACHE==0 && phase==XOF && cache_job_enabled && !active_cache &&
                           block_base==(msg_len & 32'hffffffc0) && position<{1'b0,msg_len})
                            cache_tail[{cache_context,6'b0}+load_index]<=rd_data;
                    end
                    state<=LOAD_COMMIT;
                end
                LOAD_COMMIT: begin
                    if(bulk_load) begin
                        for(i=0;i<4;i=i+1) W[{load_index[5:4],i[1:0]}]<=finalized[127-i*32 -:32];
                        if(load_index==6'd48) state<=ROUND_INIT;
                        else begin load_index<=load_index+6'd16; state<=ISSUE; end
                    end else begin
                        W[load_index[5:2]][31-load_index[1:0]*8 -:8]<=finalized[127:120];
                        if(load_index==6'd63) state<=ROUND_INIT;
                        else begin load_index<=load_index+6'd1; state<=ISSUE; end
                    end
                end
                ROUND_INIT: begin
                    // Round zero is accepted by the unit on this very edge.
                    round_index<=6'd1; round_t<=rol(32'h79cc4519,5'd1);
                    round_early<=1; last_issued<=0; state<=ROUND;
                end
                ROUND: begin
                    if(round_issue) begin
                        if(round_index==6'd63) last_issued<=1;
                        else round_index<=round_index+6'd1;
                        if(round_index==6'd15) round_t<=rol(32'h7a879d8a,5'd16);
                        else round_t<=rol(round_t,5'd1);
                        round_early<=(round_index<6'd15);
                    end
                    if(round_valid && last_issued) begin
                        // Unit data changes on invalid bubbles, so retire into
                        // architectural feed-forward registers before FEED.
                        {A,B,C,D,E,F,G,H}<=round_state;
                        state<=FEED;
                    end
                end
                FEED: begin
                    // Exactly the full tail63 || high-counter-byte block.
                    // It precedes padding and is independent of counter[23:0].
                    if(NO_CACHE==0 && phase==XOF && cache_job_enabled && msg_len[5:0]==6'd63 &&
                       block_base==(msg_len & 32'hffffffc0)) begin
                        ext_chain[{cache_context,3'b0}+0]<=digest[0]^A;
                        ext_chain[{cache_context,3'b0}+1]<=digest[1]^B;
                        ext_chain[{cache_context,3'b0}+2]<=digest[2]^C;
                        ext_chain[{cache_context,3'b0}+3]<=digest[3]^D;
                        ext_chain[{cache_context,3'b0}+4]<=digest[4]^E;
                        ext_chain[{cache_context,3'b0}+5]<=digest[5]^F;
                        ext_chain[{cache_context,3'b0}+6]<=digest[6]^G;
                        ext_chain[{cache_context,3'b0}+7]<=digest[7]^H;
                        ext_high[cache_context]<=counter_full[31:24];
                        ext_valid[cache_context]<=1;
                    end
                    if(NO_CACHE==0 && phase==XOF && cache_job_enabled && !active_cache &&
                       block_base+33'd64==(msg_len & 32'hffffffc0)) begin
                        cache_chain[{cache_context,3'b0}+0]<=digest[0]^A;
                        cache_chain[{cache_context,3'b0}+1]<=digest[1]^B;
                        cache_chain[{cache_context,3'b0}+2]<=digest[2]^C;
                        cache_chain[{cache_context,3'b0}+3]<=digest[3]^D;
                        cache_chain[{cache_context,3'b0}+4]<=digest[4]^E;
                        cache_chain[{cache_context,3'b0}+5]<=digest[5]^F;
                        cache_chain[{cache_context,3'b0}+6]<=digest[6]^G;
                        cache_chain[{cache_context,3'b0}+7]<=digest[7]^H;
                    end
                    digest[0]<=digest[0]^A; digest[1]<=digest[1]^B;
                    digest[2]<=digest[2]^C; digest[3]<=digest[3]^D;
                    digest[4]<=digest[4]^E; digest[5]<=digest[5]^F;
                    digest[6]<=digest[6]^G; digest[7]<=digest[7]^H;
                    if(block_base+33'd64==padded_len) state<=RESULT;
                    else begin block_base<=block_base+33'd64; load_index<=0; state<=ISSUE; end
                end
                RESULT: begin
                    if(NO_CACHE==0 && phase==XOF && cache_job_enabled && !active_cache) begin
                        cache_valid[cache_context]<=1; cache_length[cache_context]<=msg_len;
                    end
                    if(BULK_XOF!=0) begin out_index<=0; state<=WRITE; end
                    else case(phase)
                        INNER: begin
                            for(i=0;i<8;i=i+1) inner_value[255-i*32 -:32]<=digest[i];
                            phase<=OUTER; total_len<=33'd96; state<=INIT;
                        end
                        OUTER: begin
                            for(i=0;i<8;i=i+1) k_value[255-i*32 -:32]<=digest[i];
                            phase<=FIRST; total_len<={1'b0,msg_len}+33'd2; state<=INIT;
                        end
                        FIRST: begin
                            for(i=0;i<8;i=i+1) first_value[255-i*32 -:32]<=digest[i];
                            phase<=SECOND; total_len<=33'd64; state<=INIT;
                        end
                        default: begin out_index<=0; state<=WRITE; end
                    endcase
                end
                WRITE: begin
                    if((BULK_XOF!=0) || use_packed) begin busy<=0; done<=1; state<=IDLE; end
                    else if(phase==XOF) begin
                        if(bits_left<=32'd8) begin busy<=0; done<=1; state<=IDLE; end
                        else begin
                            bits_left<=bits_left-32'd8;
                            if(out_index==6'd31) begin
                                counter<=counter+32'd1; out_base<=out_base+32'd32; state<=INIT;
                            end else out_index<=out_index+6'd1;
                        end
                    end else if((phase==SECOND && out_index==6'd63) || (phase!=SECOND && out_index==6'd31)) begin
                        busy<=0; done<=1; state<=IDLE;
                    end else out_index<=out_index+6'd1;
                end
                default: begin state<=IDLE; busy<=0; end
            endcase
            if(context_clear) begin
                cache_valid<=0; ext_valid<=0;
                if(!(state==IDLE && start)) cache_job_enabled<=0;
            end
        end
    end
endmodule
