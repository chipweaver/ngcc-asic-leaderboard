// Three registered product-service phases. E0 captures operands/metadata,
// E1 registers the balanced carryless product, E2 publishes reduced result.
// A synchronous consumer commits at E3. Only validity is reset; data is guarded.
module bag_gf_pipeline(
 input wire clk,input wire rst_n,input wire start,
 input wire [96:0] operand_a,input wire [96:0] operand_b,
 input wire [31:0] field_m,input wire [96:0] field_mask,
 output reg [96:0] result,output reg result_valid
);
 reg [96:0] a_q,b_q,mask_q,mask_product;
 reg [1:0] tag_q,tag_product;
 reg valid_operand,valid_product;
 reg [192:0] product_q;
 wire [192:0] tree[1:255];
 genvar leaf,node;
 generate
  for(leaf=0;leaf<128;leaf=leaf+1)begin:partial_products
   if(leaf<97)assign tree[128+leaf]=({96'b0,a_q}<<leaf)&{193{b_q[leaf]}};
   else assign tree[128+leaf]=193'b0;
  end
  for(node=1;node<128;node=node+1)begin:xor_tree
   assign tree[node]=tree[2*node]^tree[2*node+1];
  end
 endgenerate
 function automatic [96:0] reduce_product(input [192:0] value,input [1:0] tag,input [96:0] mask);
  reg [192:0] t;integer i;
  begin
   t=value;
   case(tag)
    0:for(i=92;i>=47;i=i-1)begin
     t[i-47]=t[i-47]^t[i];t[i-42]=t[i-42]^t[i];t[i]=0;
    end
    1:for(i=132;i>=67;i=i-1)begin
     t[i-67]=t[i-67]^t[i];t[i-66]=t[i-66]^t[i];
     t[i-65]=t[i-65]^t[i];t[i-62]=t[i-62]^t[i];t[i]=0;
    end
    2:for(i=164;i>=83;i=i-1)begin
     t[i-83]=t[i-83]^t[i];t[i-81]=t[i-81]^t[i];
     t[i-79]=t[i-79]^t[i];t[i-76]=t[i-76]^t[i];t[i]=0;
    end
    default:for(i=192;i>=97;i=i-1)begin
     t[i-97]=t[i-97]^t[i];t[i-91]=t[i-91]^t[i];t[i]=0;
    end
   endcase
   reduce_product=t[96:0]&mask;
  end
 endfunction
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin valid_operand<=0;valid_product<=0;result_valid<=0;end
  else begin valid_operand<=start;valid_product<=valid_operand;result_valid<=valid_product;end
 end
 always @(posedge clk)begin
  if(start && rst_n)begin
   a_q<=operand_a;b_q<=operand_b;mask_q<=field_mask;
   case(field_m)
    32'd47:tag_q<=0;
    32'd67:tag_q<=1;
    32'd83:tag_q<=2;
    default:tag_q<=3;
   endcase
  end
  if(valid_operand)begin product_q<=tree[1];mask_product<=mask_q;tag_product<=tag_q;end
  if(valid_product)result<=reduce_product(product_q,tag_product,mask_product);
 end
endmodule
