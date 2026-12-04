// Private native-field UPDATE front: selected runtime words -> three CSA34 levels.
// Storage/atomic control stays in each owner. No engine or full-context capture.
module aigis_drng_update_word32(input wire[439:0]v,cvalue,reseed,input wire[255:0]hd,
 input wire[3:0]index,input wire[1:0]carry,output wire[33:0]next_s,next_k,output wire[31:0]selected_rw);
 function automatic[31:0]word440(input[439:0]x,input[3:0]i);
  case(i)
   0:word440=x[31:0];1:word440=x[63:32];2:word440=x[95:64];3:word440=x[127:96];
   4:word440=x[159:128];5:word440=x[191:160];6:word440=x[223:192];7:word440=x[255:224];
   8:word440=x[287:256];9:word440=x[319:288];10:word440=x[351:320];11:word440=x[383:352];
   12:word440=x[415:384];13:word440={8'd0,x[439:416]};default:word440=0;
  endcase
 endfunction
 wire[31:0]vw=word440(v,index),cw=word440(cvalue,index),rw=word440(reseed,index),hw=word440({184'd0,hd},index);
 wire[33:0]a={2'b0,vw};
 wire[33:0]b={2'b0,cw};
 wire[33:0]c={2'b0,rw};
 wire[33:0]d={2'b0,hw};
 wire[33:0]q={32'd0,carry};
 wire[33:0]s1=a^b^c,k1=((a&b)|(a&c)|(b&c))<<1;
 wire[33:0]s2=s1^k1^d,k2=((s1&k1)|(s1&d)|(k1&d))<<1;
 wire[33:0]s3=s2^k2^q,k3=((s2&k2)|(s2&q)|(k2&q))<<1;
 assign next_s=s3;assign next_k=k3;assign selected_rw=rw;
endmodule
