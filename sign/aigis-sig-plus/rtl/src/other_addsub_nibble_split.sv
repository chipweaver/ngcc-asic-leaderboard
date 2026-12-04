// 32bit modulo add/sub split into two cycles; no latency change in owner lane.
// No input-range narrowing. Shared state is owned by one stable operation batch.
module aigis_other_addsub_nibble_front_trial_v1(
 input wire[31:0] a,b,input wire subtract,
 output wire[31:0] sum0,output wire[7:0] carry0,output wire unknown_word);
 // This binary-zero identity preserves the original arithmetic all-X word
 // behavior for any X/Z operand in RTL, without a simulation-only branch.
 wire parity=(^a)^(^b);
 assign unknown_word=parity^parity;
 genvar k;
 generate for(k=0;k<8;k=k+1)begin:grp
  wire[3:0] rhs=b[4*k+:4]^{4{subtract}};
  wire[4:0] raw={1'b0,a[4*k+:4]}+{1'b0,rhs};
  assign sum0[4*k+:4]=raw[3:0];assign carry0[k]=raw[4];
 end endgenerate
endmodule
module aigis_other_addsub_nibble_back_trial_v1(
 input wire[31:0] sum0,input wire[7:0] carry0,
 input wire subtract,unknown_word,output wire[31:0] value);
 wire[7:0] gp[0:3],gg[0:3];wire[31:0] result_binary;
 assign gg[0]=carry0;
 genvar i,d;
 generate for(i=0;i<8;i=i+1)begin:prop
  assign gp[0][i]=&sum0[4*i+:4];
 end
 for(d=0;d<3;d=d+1)begin:prefix
  for(i=0;i<8;i=i+1)begin:bitp
   if(i>=(1<<d))begin:merge
    assign gg[d+1][i]=gg[d][i]|(gp[d][i]&gg[d][i-(1<<d)]);
    assign gp[d+1][i]=gp[d][i]&gp[d][i-(1<<d)];
   end else begin:pass
    assign gg[d+1][i]=gg[d][i];assign gp[d+1][i]=gp[d][i];
   end
  end
 end
 for(i=0;i<8;i=i+1)begin:finish_group
  wire cin;
  if(i==0)assign cin=subtract;
  else assign cin=gg[3][i-1]|(gp[3][i-1]&subtract);
  assign result_binary[4*i+:4]=sum0[4*i+:4]+{3'd0,cin};
 end endgenerate
 assign value=result_binary^{32{unknown_word}};
endmodule
