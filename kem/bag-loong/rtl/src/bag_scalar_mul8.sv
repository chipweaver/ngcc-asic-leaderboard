// Exact combinational replacement for one top scalar MUL edge.
// Runtime fields are GF(2^47/67/83/97); all raw97-bit A/B/ACC are retained.
module bag_scalar_mul8(
 input wire [1:0] level,input wire [3:0] block,
 input wire [96:0] a,b,acc,
 output wire [96:0] next_a,next_b,next_acc,output wire done);
 reg [3:0] last_block,final_k;
 reg [96:0] limited_a;
 always @* begin
  case(level)
   0:begin last_block=5;final_k=7;limited_a={50'b0,a[46:0]};end
   1:begin last_block=8;final_k=3;limited_a={30'b0,a[66:0]};end
   2:begin last_block=10;final_k=3;limited_a={14'b0,a[82:0]};end
   default:begin last_block=12;final_k=1;limited_a=a;end
  endcase
 end
 wire active=(block<=last_block);
 wire final_step=(block==last_block);
 reg [7:0] selected_b;
 reg [104:0] advanced;
 reg [96:0] shifted_b;
 always @* begin
  selected_b=b[7:0];advanced={8'b0,limited_a}<<8;shifted_b=b>>8;
  if(final_step)begin
   case(level)
    0:begin selected_b={1'b0,b[6:0]};advanced={8'b0,limited_a}<<7;shifted_b=b>>7;end
    1,2:begin selected_b={5'b0,b[2:0]};advanced={8'b0,limited_a}<<3;shifted_b=b>>3;end
    default:begin selected_b={7'b0,b[0]};advanced={8'b0,limited_a}<<1;shifted_b=b>>1;end
   endcase
  end
 end
 // Balanced8-leaf carryless product. Each leaf includes every97 field bit.
 wire [104:0] leaf [0:7];
 wire [104:0] pair [0:3];
 genvar i;
 generate for(i=0;i<8;i=i+1)begin:g_leaf
  assign leaf[i]=({8'b0,limited_a}<<i)&{105{selected_b[i]}};
 end
 for(i=0;i<4;i=i+1)begin:g_pair
  assign pair[i]=leaf[2*i]^leaf[2*i+1];
 end endgenerate
 wire [104:0] raw_product=(pair[0]^pair[1])^(pair[2]^pair[3]);
 function automatic [96:0] reduce(input [104:0] value,input [1:0] l);
  reg [104:0] t;integer j;
  begin
   t=value;
   case(l)
    0:begin
     for(j=54;j>=47;j=j-1)begin t[j-47]=t[j-47]^t[j];t[j-42]=t[j-42]^t[j];t[j]=0;end
     reduce={50'b0,t[46:0]};
    end
    1:begin
     for(j=74;j>=67;j=j-1)begin
      t[j-67]=t[j-67]^t[j];t[j-66]=t[j-66]^t[j];t[j-65]=t[j-65]^t[j];t[j-62]=t[j-62]^t[j];t[j]=0;
     end
     reduce={30'b0,t[66:0]};
    end
    2:begin
     for(j=90;j>=83;j=j-1)begin
      t[j-83]=t[j-83]^t[j];t[j-81]=t[j-81]^t[j];t[j-79]=t[j-79]^t[j];t[j-76]=t[j-76]^t[j];t[j]=0;
     end
     reduce={14'b0,t[82:0]};
    end
    default:begin
     for(j=104;j>=97;j=j-1)begin t[j-97]=t[j-97]^t[j];t[j-91]=t[j-91]^t[j];t[j]=0;end
     reduce=t[96:0];
    end
   endcase
  end
 endfunction
 // The original first accumulator update sees raw A before xtime masks it.
 // Every later step sees limited A; preserve that first high-bit contribution.
 wire [96:0] high_correction=(a^limited_a)&{97{b[0]}};
 // Constant-field advance cones precede the single final runtime-field mux.
 // Inactive blocks retain the complete raw97-bit A, including high bits.
 wire [96:0] a47={50'b0,a[46:0]};
 wire [96:0] a67={30'b0,a[66:0]};
 wire [96:0] a83={14'b0,a[82:0]};
 wire [96:0] advance47=block<=4'd5 ?
   reduce(block==4'd5 ? ({8'b0,a47}<<7):({8'b0,a47}<<8),2'd0):a;
 wire [96:0] advance67=block<=4'd8 ?
   reduce(block==4'd8 ? ({8'b0,a67}<<3):({8'b0,a67}<<8),2'd1):a;
 wire [96:0] advance83=block<=4'd10 ?
   reduce(block==4'd10 ? ({8'b0,a83}<<3):({8'b0,a83}<<8),2'd2):a;
 wire [96:0] advance97=block<=4'd12 ?
   reduce(block==4'd12 ? ({8'b0,a}<<1):({8'b0,a}<<8),2'd3):a;
 reg [96:0] selected_advance;
 always @* begin
  case(level)
   0:selected_advance=advance47;
   1:selected_advance=advance67;
   2:selected_advance=advance83;
   default:selected_advance=advance97;
  endcase
 end
 assign next_a=selected_advance;
 assign next_b=active?shifted_b:b;
 assign next_acc=active?(acc^reduce(raw_product,level)^high_correction):acc;
 assign done=!active || final_step || (shifted_b==0);
endmodule
