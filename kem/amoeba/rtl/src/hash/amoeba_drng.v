// NGCC reference SM3 DRNG: SEEDLEN=55 bytes, fixed 64-byte Instantiate
// and fixed 64-byte Generate. V, C and the full reseed counter persist.
// Four-operand V update uses a byte-serial carry (0..3), modulo 2^440.
module amoeba_drng(
 input clk, input rst_n,
 input cmd_valid, output cmd_ready, input cmd_init, input [511:0] seed,
 output busy, output reg done, output reg valid_context,
 output reg [511:0] random_bytes,
 output hash_req_valid, input hash_req_ready,
 output reg [511:0] hash_req_block, output [255:0] hash_req_chain,
 input hash_rsp_valid, input [255:0] hash_rsp_chain
);
 localparam [255:0] IV=256'h7380166f4914b2b9172442d7da8a0600a96f30bc163138aae38dee4db0fb0e4e;
 localparam [2:0] IDLE=0, REQUEST=1, RESPONSE=2, INC_DATA=3, UPDATE_V=4, INC_COUNTER=5;
 localparam [2:0] DF_SEED_1=0, DF_SEED_2=1, DF_C_1=2, DF_C_2=3, GEN_1=4, GEN_2=5, GEN_H=6;
 reg [2:0] state, job;
 reg second_block;
 // Instantiate input and Generate output have disjoint live ranges.
 // random_bytes retains the accepted seed until the two seed-df hashes finish.
 // Init df first-digest scratch and Generate H scratch are also disjoint.
 reg [439:0] v, c, reseed_counter, data;
 reg [255:0] chain, digest_tmp;
 reg [5:0] byte_count;
 reg [1:0] carry;
 wire [7:0] df_counter = ((job==DF_SEED_2)||(job==DF_C_2)) ? 8'd2 : 8'd1;
 wire [10:0] update_sum = {3'b0,v[7:0]} + {3'b0,c[7:0]} +
                           {3'b0,reseed_counter[7:0]} + {3'b0,digest_tmp[7:0]} + {9'b0,carry};
 wire [8:0] increment_data = {1'b0,data[7:0]} + {7'b0,carry};
 wire [8:0] increment_counter = {1'b0,reseed_counter[7:0]} + {7'b0,carry};
 assign busy = state != IDLE;
 assign cmd_ready = !busy && (cmd_init || valid_context);
 assign hash_req_valid = state == REQUEST;
 assign hash_req_chain = second_block ? chain : IV;
 always @* begin
  hash_req_block = 0;
  case (job)
   DF_SEED_1,DF_SEED_2: begin
    if (!second_block) hash_req_block={df_counter,32'd440,random_bytes[511:40]};
    else hash_req_block={random_bytes[39:0],8'h80,400'b0,64'd552};
   end
   DF_C_1,DF_C_2: begin
    if (!second_block) hash_req_block={df_counter,32'd440,8'h00,v,8'h80,16'b0};
    else hash_req_block={448'b0,64'd488};
   end
   GEN_1,GEN_2: hash_req_block={data,8'h80,64'd440};
   GEN_H: begin
    if (!second_block) hash_req_block={8'h03,v,8'h80,56'b0};
    else hash_req_block={448'b0,64'd448};
   end
   default: hash_req_block=0;
  endcase
 end
 always @(posedge clk or negedge rst_n) begin
  if (!rst_n) begin
   state<=IDLE; job<=DF_SEED_1; second_block<=0;
   v<=0; c<=0; reseed_counter<=0; data<=0;
   chain<=0; digest_tmp<=0; byte_count<=0; carry<=0;
   done<=0; valid_context<=0; random_bytes<=0;
  end else begin
   done<=0;
   case (state)
    IDLE: if (cmd_valid && cmd_ready) begin
     second_block<=0; state<=REQUEST;
     if (cmd_init) begin
      random_bytes<=seed; job<=DF_SEED_1; valid_context<=0;
     end else begin data<=v; job<=GEN_1; end
    end
    REQUEST: if (hash_req_ready) state<=RESPONSE;
    RESPONSE: if (hash_rsp_valid) begin
     if (!second_block && (job!=GEN_1) && (job!=GEN_2)) begin
      chain<=hash_rsp_chain; second_block<=1; state<=REQUEST;
     end else begin
      second_block<=0;
      case (job)
       DF_SEED_1: begin digest_tmp<=hash_rsp_chain; job<=DF_SEED_2; state<=REQUEST; end
       DF_SEED_2: begin v<={digest_tmp,hash_rsp_chain[255:72]}; job<=DF_C_1; state<=REQUEST; end
       DF_C_1: begin digest_tmp<=hash_rsp_chain; job<=DF_C_2; state<=REQUEST; end
       DF_C_2: begin
        c<={digest_tmp,hash_rsp_chain[255:72]}; reseed_counter<=440'd1;
        valid_context<=1; done<=1; state<=IDLE;
       end
       GEN_1: begin
        random_bytes[511:256]<=hash_rsp_chain;
        byte_count<=0; carry<=1; state<=INC_DATA;
       end
       GEN_2: begin random_bytes[255:0]<=hash_rsp_chain; job<=GEN_H; state<=REQUEST; end
       GEN_H: begin digest_tmp<=hash_rsp_chain; byte_count<=0; carry<=0; state<=UPDATE_V; end
       default: state<=IDLE;
      endcase
     end
    end
    INC_DATA: begin
     data<={increment_data[7:0],data[439:8]}; carry<={1'b0,increment_data[8]};
     if (byte_count==54) begin job<=GEN_2; state<=REQUEST; end
     else byte_count<=byte_count+1'b1;
    end
    UPDATE_V: begin
     v<={update_sum[7:0],v[439:8]};
     c<={c[7:0],c[439:8]}; reseed_counter<={reseed_counter[7:0],reseed_counter[439:8]};
     digest_tmp<={8'b0,digest_tmp[255:8]}; carry<=update_sum[9:8];
     if (byte_count==54) begin byte_count<=0; carry<=1; state<=INC_COUNTER; end
     else byte_count<=byte_count+1'b1;
    end
    INC_COUNTER: begin
     reseed_counter<={increment_counter[7:0],reseed_counter[439:8]}; carry<={1'b0,increment_counter[8]};
     if (byte_count==54) begin done<=1; state<=IDLE; end
     else byte_count<=byte_count+1'b1;
    end
    default: begin state<=IDLE; valid_context<=0; end
   endcase
  end
 end
endmodule
