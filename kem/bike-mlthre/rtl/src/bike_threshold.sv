// Sequential, exact exporter fixed-point inference. All ROMs are case constants.
module bike_threshold (
 input logic clk, rst_n, start,
 input logic [1:0] level,
 input logic [17:0] initial_weight, current_weight,
 input logic [2:0] iteration,
 output logic busy, done,
 output logic [8:0] threshold,
 output logic signed [31:0] predicted_delta
);
 `include "bike_model_constants.svh"
 `include "bike_threshold512.svh"
 localparam IDLE=0,NORM=1,BIAS=2,MAC_PRODUCT=3,COMMIT=4,FINISH=5,
  PRODUCT=6,QVALUES=7,DIFFERENCE=8,DIVIDE=9,LOWER=10,FEATURES=11,MAC_ACC=12;
 logic [3:0] state;
 logic [1:0] lev;
 logic [5:0] neuron,term;
 logic [1:0] layer;
 logic [8:0] base_latched, dv_latched;
 logic signed [31:0] feature [0:10];
 logic signed [31:0] x [0:10];
 logic signed [31:0] h1 [0:31];
 logic signed [31:0] h2 [0:15];
 logic signed [63:0] accumulator;
 logic signed [31:0] best_logit,best_label;
 logic signed [32:0] multiply_a;
 logic signed [31:0] multiply_b;
 logic signed [64:0] multiply_product;
 logic signed [31:0] down_term, current_logit;
 logic signed [31:0] term_product;
 logic [9:0] coefficient_address;
 logic [5:0] input_count,output_count;
 logic [31:0] var_q,t0_q,min_q,difference_q,transition_q,lower_q,var_th,lower_th,base_th;
 logic [63:0] var_product,t0_product;
 logic [17:0] current_q,initial_q;
 logic [2:0] iteration_q;
 logic [31:0] var_a,var_b,margin;
 logic signed [32:0] adjusted;
 integer j;
 function automatic [8:0] clamp(input [31:0] v,input [8:0] d);
 begin
  if (v < ((d+1)>>1)) clamp=(d+1)>>1;
  else if (v>d) clamp=d;
  else clamp=v[8:0];
 end
 endfunction
 always_comb begin
  var_a=(lev==0)?32'd2842:32'd3950;
  var_b=(lev==0)?32'd1679028:32'd968615;
  margin=(lev==0)?32'd768:32'd1536;
  var_th=(var_q+32'd255)/32'd256;
  lower_th=(lower_q+32'd255)/32'd256;
  if(lev==2) begin
   var_th={23'b0,th512(current_q)};
   lower_th={23'b0,th512(initial_q)};
   base_th=var_th;
  end else begin
   // The official optimized x86 secure_l32_mask uses signed setl. Preserve
   // that source behavior outside the explicitly corrected MLP comparator.
   base_th=clamp((($signed(var_q)>$signed(lower_q)?var_q:lower_q)+32'd255)/32'd256,dv_latched);
  end
  input_count=(layer==0)?6'd11:((layer==1)?6'd32:6'd16);
  output_count=(layer==0)?6'd32:((layer==1)?6'd16:((lev==0)?6'd8:((lev==1)?6'd11:6'd5)));
  coefficient_address=neuron*input_count+term;
  multiply_a=33'sd0;
  multiply_b=32'sd0;
  if(state==NORM) begin
   multiply_a=$signed(feature[term])-$signed(model_constant(lev,0,{4'b0,term}));
   multiply_b=model_constant(lev,1,{4'b0,term});
  end else if(state==MAC_PRODUCT) begin
   if(layer==0) multiply_a=$signed(x[term]);
   else if(layer==1) multiply_a=$signed(h1[term]);
   else multiply_a=$signed(h2[term]);
   multiply_b=model_constant(lev,3+{layer,1'b0},coefficient_address);
  end
  multiply_product=multiply_a*multiply_b;
  down_term=multiply_product>>>14;
  current_logit=accumulator[31:0];
  adjusted=$signed({1'b0,base_latched})+$signed(best_label);
 end
 always_ff @(posedge clk or negedge rst_n) begin
  if(!rst_n) begin
   state<=IDLE;busy<=0;done<=0;threshold<=0;predicted_delta<=0;
   lev<=0;neuron<=0;term<=0;layer<=0;accumulator<=0;
   base_latched<=0;dv_latched<=0;best_logit<=0;best_label<=0;
   current_q<=0;initial_q<=0;iteration_q<=0;var_product<=0;t0_product<=0;
   var_q<=0;t0_q<=0;min_q<=0;difference_q<=0;transition_q<=0;lower_q<=0;
   term_product<=0;
  end else begin
   done<=0;
   case(state)
    IDLE: if(start) begin
     busy<=1;lev<=level;term<=0;neuron<=0;layer<=0;
     current_q<=current_weight;initial_q<=initial_weight;iteration_q<=iteration;
     dv_latched<=(level==0)?9'd71:((level==1)?9'd137:9'd273);
     best_logit<=32'sh80000000;best_label<=0;
     state<=PRODUCT;
    end
    PRODUCT:begin
     var_product<=var_b*{14'b0,current_q};
     t0_product<=var_b*{14'b0,initial_q};
     state<=QVALUES;
    end
    QVALUES:begin
     var_q<=var_a+(var_product>>20);t0_q<=var_a+(t0_product>>20);
     min_q<=(({23'b0,dv_latched}+32'd1)*32'd256)/32'd2;
     state<=DIFFERENCE;
    end
    DIFFERENCE:begin difference_q<=t0_q-min_q;state<=DIVIDE;end
    DIVIDE:begin transition_q<=difference_q/32'd3;state<=LOWER;end
    LOWER:begin
     // uint32 subtraction/multiplication wraps exactly as the source does.
     case(iteration_q)
      1:lower_q<=t0_q+margin;
      2:lower_q<=t0_q+margin-transition_q;
      3:lower_q<=t0_q+margin-(32'd2*transition_q);
      default:lower_q<=min_q+margin;
     endcase
     state<=FEATURES;
    end
    FEATURES:begin
     base_latched<=base_th[8:0];
     feature[0]<=((lev==0)?32'd1:((lev==1)?32'd5:32'd7))*32'd256;
     feature[1]<={21'b0,iteration_q,8'b0};
     feature[2]<={6'b0,initial_q,8'b0};
     feature[3]<={6'b0,current_q,8'b0};
     feature[4]<={6'b0,current_q,8'b0};
     feature[5]<=0;feature[6]<=0;
     feature[7]<={6'b0,current_q,8'b0};
     feature[8]<=var_th*32'd256;feature[9]<=lower_th*32'd256;
     feature[10]<=base_th*32'd256;
     if((current_q==0)||((lev!=2)&&(iteration_q>2))) state<=FINISH;
     else state<=NORM;
    end
    NORM: begin
     x[term]<=down_term;
     if(term==10) begin term<=0;state<=BIAS;end else term<=term+1'b1;
    end
    BIAS: begin
     accumulator<=$signed(model_constant(lev,4+{layer,1'b0},{4'b0,neuron}));
     term<=0;state<=MAC_PRODUCT;
    end
    MAC_PRODUCT:begin
     // Preserve source per-product arithmetic shift and int32 truncation
     // before the separate signed64 accumulation edge. Term stays fixed.
     term_product<=down_term;state<=MAC_ACC;
    end
    MAC_ACC: begin
     accumulator<=accumulator+$signed(term_product);
     if(term+1==input_count) state<=COMMIT;
     else begin term<=term+1'b1;state<=MAC_PRODUCT;end
    end
    COMMIT: begin
     if(layer==0) h1[neuron]<=current_logit[31]?32'sd0:current_logit;
     else if(layer==1) h2[neuron]<=current_logit[31]?32'sd0:current_logit;
     else if(current_logit>best_logit) begin
      best_logit<=current_logit;best_label<=model_constant(lev,2,{4'b0,neuron});
     end
     if(neuron+1==output_count) begin
      neuron<=0;
      if(layer==2) state<=FINISH;
      else begin layer<=layer+1'b1;state<=BIAS;end
     end else begin neuron<=neuron+1'b1;state<=BIAS;end
    end
    FINISH: begin
     // Match the source uint32 clamp (negative signed values cast unsigned).
     threshold<=clamp(adjusted[31:0],dv_latched);
     predicted_delta<=best_label;busy<=0;done<=1;state<=IDLE;
    end
    default:state<=IDLE;
   endcase
  end
 end
endmodule
