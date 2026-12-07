// Raw SM3 byte stream. A single 512-bit block and 16 schedule words are
// physically retained. Compression performs exactly one round each clock.
module bag_sm3_stream (
  input  wire         clk,
  input  wire         rst_n,
  input  wire         start,
  output wire         ready,
  input  wire [15:0]  msg_len,
  input  wire         in_valid,
  output wire         in_ready,
  input  wire [63:0]  in_data,
  input  wire [3:0]   in_count,
  output wire         out_valid,
  input  wire         out_ready,
  output reg  [255:0] digest
);
  localparam [2:0] IDLE=3'd0, FILL=3'd1, PAD=3'd2,
                   LOAD=3'd3, COMPRESS=3'd4, OUTPUT=3'd5;
  reg [2:0] state;
  reg [15:0] length_bytes, remaining;
  reg [511:0] block_data;
  reg [6:0] block_count;
  // A transport beat may cross a compression-block boundary. Its trailing
  // bytes stay here through compression and are never dropped or rerequested.
  reg [63:0] pending_data;
  reg [3:0] pending_count;
  reg padding_started, final_block;
  reg [31:0] chain [0:7];
  reg [31:0] schedule [0:15];
  reg [31:0] a,b,c,d,e,f,g,h;
  reg [5:0] round_index;
  reg [31:0] current_t;
  integer i;

  function automatic [31:0] rol(input [31:0] value, input [4:0] amount);
    begin rol=(value << amount) | (value >> (32-amount)); end
  endfunction
  function automatic [31:0] p0(input [31:0] value);
    begin p0=value ^ rol(value,5'd9) ^ rol(value,5'd17); end
  endfunction
  function automatic [31:0] p1(input [31:0] value);
    begin p1=value ^ rol(value,5'd15) ^ rol(value,5'd23); end
  endfunction
  // All intermediate values are explicitly 32 bits: carry bit32 is
  // discarded, so these sums are exactly addition modulo 2^32.
  function automatic [31:0] sum3(input [31:0] x,y,z);
    reg [31:0] sum_bits,carry_bits;
    begin
      sum_bits=x ^ y ^ z;
      carry_bits=((x & y) | (x & z) | (y & z)) << 1;
      sum3=sum_bits+carry_bits;
    end
  endfunction
  function automatic [31:0] sum4(input [31:0] x,y,z,last);
    reg [31:0] sum_first,carry_first,sum_last,carry_last;
    begin
      sum_first=x ^ y ^ z;
      carry_first=((x & y) | (x & z) | (y & z)) << 1;
      sum_last=sum_first ^ carry_first ^ last;
      carry_last=((sum_first & carry_first) | (sum_first & last)
                  | (carry_first & last)) << 1;
      sum4=sum_last+carry_last;
    end
  endfunction
  wire [3:0] wi=round_index[3:0];
  wire [3:0] wi3=wi+4'd3, wi4=wi+4'd4, wi7=wi+4'd7;
  wire [3:0] wi10=wi+4'd10, wi13=wi+4'd13;
  wire [31:0] wj=schedule[wi];
  wire [31:0] wprime=wj ^ schedule[wi4];
  wire [31:0] wnext=p1(wj ^ schedule[wi7] ^ rol(schedule[wi13],5'd15))
                     ^ rol(schedule[wi3],5'd7) ^ schedule[wi10];
  wire [31:0] ff=(round_index<16) ? (a ^ b ^ c)
                                            : ((a & b) | (a & c) | (b & c));
  wire [31:0] gg=(round_index<16) ? (e ^ f ^ g)
                                            : ((e & f) | ((~e) & g));
  // SM3 round constants after the specified j-bit rotation. Algorithm
  // constants only; case logic is synthesizable and has no initialization ROM.
  function automatic [31:0] round_t(input [5:0] round_number);
    begin case(round_number)
      6'd0:round_t=32'h79cc4519;
      6'd1:round_t=32'hf3988a32;
      6'd2:round_t=32'he7311465;
      6'd3:round_t=32'hce6228cb;
      6'd4:round_t=32'h9cc45197;
      6'd5:round_t=32'h3988a32f;
      6'd6:round_t=32'h7311465e;
      6'd7:round_t=32'he6228cbc;
      6'd8:round_t=32'hcc451979;
      6'd9:round_t=32'h988a32f3;
      6'd10:round_t=32'h311465e7;
      6'd11:round_t=32'h6228cbce;
      6'd12:round_t=32'hc451979c;
      6'd13:round_t=32'h88a32f39;
      6'd14:round_t=32'h11465e73;
      6'd15:round_t=32'h228cbce6;
      6'd16:round_t=32'h9d8a7a87;
      6'd17:round_t=32'h3b14f50f;
      6'd18:round_t=32'h7629ea1e;
      6'd19:round_t=32'hec53d43c;
      6'd20:round_t=32'hd8a7a879;
      6'd21:round_t=32'hb14f50f3;
      6'd22:round_t=32'h629ea1e7;
      6'd23:round_t=32'hc53d43ce;
      6'd24:round_t=32'h8a7a879d;
      6'd25:round_t=32'h14f50f3b;
      6'd26:round_t=32'h29ea1e76;
      6'd27:round_t=32'h53d43cec;
      6'd28:round_t=32'ha7a879d8;
      6'd29:round_t=32'h4f50f3b1;
      6'd30:round_t=32'h9ea1e762;
      6'd31:round_t=32'h3d43cec5;
      6'd32:round_t=32'h7a879d8a;
      6'd33:round_t=32'hf50f3b14;
      6'd34:round_t=32'hea1e7629;
      6'd35:round_t=32'hd43cec53;
      6'd36:round_t=32'ha879d8a7;
      6'd37:round_t=32'h50f3b14f;
      6'd38:round_t=32'ha1e7629e;
      6'd39:round_t=32'h43cec53d;
      6'd40:round_t=32'h879d8a7a;
      6'd41:round_t=32'h0f3b14f5;
      6'd42:round_t=32'h1e7629ea;
      6'd43:round_t=32'h3cec53d4;
      6'd44:round_t=32'h79d8a7a8;
      6'd45:round_t=32'hf3b14f50;
      6'd46:round_t=32'he7629ea1;
      6'd47:round_t=32'hcec53d43;
      6'd48:round_t=32'h9d8a7a87;
      6'd49:round_t=32'h3b14f50f;
      6'd50:round_t=32'h7629ea1e;
      6'd51:round_t=32'hec53d43c;
      6'd52:round_t=32'hd8a7a879;
      6'd53:round_t=32'hb14f50f3;
      6'd54:round_t=32'h629ea1e7;
      6'd55:round_t=32'hc53d43ce;
      6'd56:round_t=32'h8a7a879d;
      6'd57:round_t=32'h14f50f3b;
      6'd58:round_t=32'h29ea1e76;
      6'd59:round_t=32'h53d43cec;
      6'd60:round_t=32'ha7a879d8;
      6'd61:round_t=32'h4f50f3b1;
      6'd62:round_t=32'h9ea1e762;
      6'd63:round_t=32'h3d43cec5;
      default:round_t=32'b0;
    endcase end
  endfunction
  wire [31:0] ar12=rol(a,5'd12);
  wire [31:0] ss1=rol(sum3(ar12,e,current_t),5'd7);
  wire [31:0] ss2=ss1 ^ ar12;
  wire [31:0] tt1=sum4(ff,d,wprime,ss2);
  wire [31:0] tt2=sum4(gg,h,wj,ss1);
  wire [31:0] next_e=p0(tt2);
  wire [255:0] next_chain={chain[0]^tt1, chain[1]^a,
      chain[2]^rol(b,5'd9), chain[3]^c, chain[4]^next_e,
      chain[5]^e, chain[6]^rol(f,5'd19), chain[7]^g};
  wire [6:0] free_bytes=7'd64-block_count;
  wire [3:0] drain_count=(free_bytes < {3'd0,pending_count})
                          ? free_bytes[3:0] : pending_count;

  assign ready=rst_n && (state==IDLE);
  assign in_ready=rst_n && (state==FILL) && (pending_count==0)
                  && (block_count<64) && (remaining!=0);
  assign out_valid=rst_n && (state==OUTPUT);

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state<=IDLE;
      current_t<=0;
      length_bytes<=0; remaining<=0; block_data<=0; block_count<=0;
      pending_data<=0; pending_count<=0;
      padding_started<=0; final_block<=0; round_index<=0;
      digest<=0; a<=0; b<=0; c<=0; d<=0; e<=0; f<=0; g<=0; h<=0;
      for (i=0;i<8;i=i+1) chain[i]<=0;
      for (i=0;i<16;i=i+1) schedule[i]<=0;
    end else begin
      case (state)
        IDLE: if (start) begin
          length_bytes<=msg_len; remaining<=msg_len;
          block_data<=0; block_count<=0;
          pending_data<=0; pending_count<=0;
          padding_started<=0; final_block<=0;
          chain[0]<=32'h7380166f; chain[1]<=32'h4914b2b9;
          chain[2]<=32'h172442d7; chain[3]<=32'hda8a0600;
          chain[4]<=32'ha96f30bc; chain[5]<=32'h163138aa;
          chain[6]<=32'he38dee4d; chain[7]<=32'hb0fb0e4e;
          state<=FILL;
        end
        FILL: begin
          if (block_count==64) state<=LOAD;
          else if (pending_count!=0) begin
            for (i=0;i<8;i=i+1)
              if (i<drain_count)
                block_data[511-8*(block_count+i)-:8]<=pending_data[8*i+:8];
            block_count<=block_count+drain_count;
            pending_data<=pending_data >> (8*drain_count);
            pending_count<=pending_count-drain_count;
          end else if (remaining==0) state<=PAD;
          else if (in_valid && in_ready) begin
            // The environment offers only 1..8 bytes, at most remaining.
            pending_data<=in_data; pending_count<=in_count;
            remaining<=remaining-in_count;
          end
        end
        PAD: begin
          if (!padding_started) begin
            // This is a finite byte-wise insertion network, not a stream of
            // artificial input beats. Preserve all bytes before block_count.
            for (i=0;i<64;i=i+1) begin
              if (i==block_count) block_data[511-8*i-:8]<=8'h80;
              else if (i>block_count) block_data[511-8*i-:8]<=0;
            end
            if (block_count<56) begin
              block_data[63:0]<={45'd0,length_bytes,3'b000};
              final_block<=1'b1;
            end
            padding_started<=1'b1;
          end else begin
            // A second padding block contains only zeros and the bit length.
            block_data<={493'd0,length_bytes,3'b000};
            final_block<=1'b1;
          end
          block_count<=7'd64; state<=LOAD;
        end
        LOAD: begin
          for (i=0;i<16;i=i+1) schedule[i]<=block_data[511-32*i-:32];
          a<=chain[0]; b<=chain[1]; c<=chain[2]; d<=chain[3];
          e<=chain[4]; f<=chain[5]; g<=chain[6]; h<=chain[7];
          current_t<=round_t(6'd0);
          round_index<=0; state<=COMPRESS;
        end
        COMPRESS: begin
          if(round_index<63) current_t<=round_t(round_index+6'd1);
          a<=tt1; b<=a; c<=rol(b,5'd9); d<=c;
          e<=next_e; f<=e; g<=rol(f,5'd19); h<=g;
          if (round_index<52) schedule[wi]<=wnext;
          if (round_index==63) begin
            for (i=0;i<8;i=i+1) chain[i]<=next_chain[255-32*i-:32];
            block_data<=0; block_count<=0;
            if (final_block) begin digest<=next_chain; state<=OUTPUT; end
            else state<=FILL;
          end else round_index<=round_index+1'b1;
        end
        OUTPUT: if (out_ready) state<=IDLE;
        default: state<=IDLE;
      endcase
    end
  end
endmodule
