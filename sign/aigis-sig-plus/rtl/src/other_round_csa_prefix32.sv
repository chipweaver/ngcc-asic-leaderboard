// Top-private arithmetic experiment. Every datapath vector is exactly32 bits.
// Three3:2 compressors reduce five operands in Z/(2^32); five prefix levels
// implement the sole final carry-propagating add. No behavioral datapath '+'.
module aigis_other_round_csa_prefix_trial_v1(
 input wire signed[31:0] x,input wire[1:0] level,
 output wire signed[31:0] value
);
 wire[31:0] t0=x;
 reg[31:0] t1,t2,t3,round_value;
 // Preserve the original procedural if(level==3) unknown-level else behavior.
 always @*begin
  if(level==2'd3)begin
   t1=x<<1;t2=x<<3;t3=x<<11;round_value=32'h00800000;
  end else begin
   t1=x<<5;t2=x<<11;t3=x<<12;round_value=32'h01000000;
  end
 end
 wire[31:0] s1=t0^t1^t2;
 wire[31:0] c1=((t0&t1)|(t0&t2)|(t1&t2))<<1;
 wire[31:0] s2=s1^c1^t3;
 wire[31:0] c2=((s1&c1)|(s1&t3)|(c1&t3))<<1;
 wire[31:0] s3=s2^c2^round_value;
 wire[31:0] c3=((s2&c2)|(s2&round_value)|(c2&round_value))<<1;
 wire[31:0] propagate[0:5],generate_carry[0:5];
 assign propagate[0]=s3^c3;assign generate_carry[0]=s3&c3;
 genvar stage,bit_index;
 generate for(stage=0;stage<5;stage=stage+1)begin:prefix_stage
  for(bit_index=0;bit_index<32;bit_index=bit_index+1)begin:prefix_bit
   if(bit_index>=(1<<stage))begin:combine
    assign generate_carry[stage+1][bit_index]=generate_carry[stage][bit_index]|
      (propagate[stage][bit_index]&generate_carry[stage][bit_index-(1<<stage)]);
    assign propagate[stage+1][bit_index]=propagate[stage][bit_index]&propagate[stage][bit_index-(1<<stage)];
   end else begin:copy
    assign generate_carry[stage+1][bit_index]=generate_carry[stage][bit_index];
    assign propagate[stage+1][bit_index]=propagate[stage][bit_index];
   end
  end
 end endgenerate
 wire[31:0] sum32=propagate[0]^{generate_carry[5][30:0],1'b0};
 reg signed[31:0] shifted;
 always @*begin
  if(level==2'd3)shifted=$signed(sum32)>>>24;
  else shifted=$signed(sum32)>>>25;
 end
 // A binary input contributes0. Any X/Z operand bit makes the original
 // multiply/add arithmetic wholly unknown, including after the signed shift.
 // This preserves that RTL behavior; it is not a hardware X detector.
 wire unknown_poison=(^x)^(^x);
 assign value=shifted^{32{unknown_poison}};
endmodule
