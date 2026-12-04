// E combinational helpers: explicit closed-form byte/local and block carries. No state.
module aigis_mont_byte_cla8(input wire[7:0]x,y,input wire cin,output wire[7:0]sum,output wire group_p,group_g);
 wire[7:0]p=x^y,g=x&y;wire[7:0]c;
 assign c[0]=cin;
 assign c[1]=(g[0]) | (p[0] & cin);
 assign c[2]=(g[1]) | (p[1] & g[0]) | (p[1] & p[0] & cin);
 assign c[3]=(g[2]) | (p[2] & g[1]) | (p[2] & p[1] & g[0]) | (p[2] & p[1] & p[0] & cin);
 assign c[4]=(g[3]) | (p[3] & g[2]) | (p[3] & p[2] & g[1]) | (p[3] & p[2] & p[1] & g[0]) | (p[3] & p[2] & p[1] & p[0] & cin);
 assign c[5]=(g[4]) | (p[4] & g[3]) | (p[4] & p[3] & g[2]) | (p[4] & p[3] & p[2] & g[1]) | (p[4] & p[3] & p[2] & p[1] & g[0]) | (p[4] & p[3] & p[2] & p[1] & p[0] & cin);
 assign c[6]=(g[5]) | (p[5] & g[4]) | (p[5] & p[4] & g[3]) | (p[5] & p[4] & p[3] & g[2]) | (p[5] & p[4] & p[3] & p[2] & g[1]) | (p[5] & p[4] & p[3] & p[2] & p[1] & g[0]) | (p[5] & p[4] & p[3] & p[2] & p[1] & p[0] & cin);
 assign c[7]=(g[6]) | (p[6] & g[5]) | (p[6] & p[5] & g[4]) | (p[6] & p[5] & p[4] & g[3]) | (p[6] & p[5] & p[4] & p[3] & g[2]) | (p[6] & p[5] & p[4] & p[3] & p[2] & g[1]) | (p[6] & p[5] & p[4] & p[3] & p[2] & p[1] & g[0]) | (p[6] & p[5] & p[4] & p[3] & p[2] & p[1] & p[0] & cin);
 assign group_p=&p;
 assign group_g=(g[7]) | (p[7] & g[6]) | (p[7] & p[6] & g[5]) | (p[7] & p[6] & p[5] & g[4]) | (p[7] & p[6] & p[5] & p[4] & g[3]) | (p[7] & p[6] & p[5] & p[4] & p[3] & g[2]) | (p[7] & p[6] & p[5] & p[4] & p[3] & p[2] & g[1]) | (p[7] & p[6] & p[5] & p[4] & p[3] & p[2] & p[1] & g[0]);
 assign sum=p^c;
endmodule
module aigis_mont_block_cla32(input wire[31:0]x,y,output wire[31:0]sum);
 wire[3:0]gp,gg;wire[4:0]c;
 assign c[0]=1'b0;
 assign c[1]=(gg[0]);
 assign c[2]=(gg[1]) | (gp[1] & gg[0]);
 assign c[3]=(gg[2]) | (gp[2] & gg[1]) | (gp[2] & gp[1] & gg[0]);
 assign c[4]=(gg[3]) | (gp[3] & gg[2]) | (gp[3] & gp[2] & gg[1]) | (gp[3] & gp[2] & gp[1] & gg[0]);
 aigis_mont_byte_cla8 u_byte0(.x(x[0+:8]),.y(y[0+:8]),.cin(c[0]),.sum(sum[0+:8]),.group_p(gp[0]),.group_g(gg[0]));
 aigis_mont_byte_cla8 u_byte1(.x(x[8+:8]),.y(y[8+:8]),.cin(c[1]),.sum(sum[8+:8]),.group_p(gp[1]),.group_g(gg[1]));
 aigis_mont_byte_cla8 u_byte2(.x(x[16+:8]),.y(y[16+:8]),.cin(c[2]),.sum(sum[16+:8]),.group_p(gp[2]),.group_g(gg[2]));
 aigis_mont_byte_cla8 u_byte3(.x(x[24+:8]),.y(y[24+:8]),.cin(c[3]),.sum(sum[24+:8]),.group_p(gp[3]),.group_g(gg[3]));
endmodule
module aigis_mont_block_cla64(input wire[63:0]x,y,output wire[63:0]sum);
 wire[7:0]gp,gg;wire[8:0]c;
 assign c[0]=1'b0;
 assign c[1]=(gg[0]);
 assign c[2]=(gg[1]) | (gp[1] & gg[0]);
 assign c[3]=(gg[2]) | (gp[2] & gg[1]) | (gp[2] & gp[1] & gg[0]);
 assign c[4]=(gg[3]) | (gp[3] & gg[2]) | (gp[3] & gp[2] & gg[1]) | (gp[3] & gp[2] & gp[1] & gg[0]);
 assign c[5]=(gg[4]) | (gp[4] & gg[3]) | (gp[4] & gp[3] & gg[2]) | (gp[4] & gp[3] & gp[2] & gg[1]) | (gp[4] & gp[3] & gp[2] & gp[1] & gg[0]);
 assign c[6]=(gg[5]) | (gp[5] & gg[4]) | (gp[5] & gp[4] & gg[3]) | (gp[5] & gp[4] & gp[3] & gg[2]) | (gp[5] & gp[4] & gp[3] & gp[2] & gg[1]) | (gp[5] & gp[4] & gp[3] & gp[2] & gp[1] & gg[0]);
 assign c[7]=(gg[6]) | (gp[6] & gg[5]) | (gp[6] & gp[5] & gg[4]) | (gp[6] & gp[5] & gp[4] & gg[3]) | (gp[6] & gp[5] & gp[4] & gp[3] & gg[2]) | (gp[6] & gp[5] & gp[4] & gp[3] & gp[2] & gg[1]) | (gp[6] & gp[5] & gp[4] & gp[3] & gp[2] & gp[1] & gg[0]);
 assign c[8]=(gg[7]) | (gp[7] & gg[6]) | (gp[7] & gp[6] & gg[5]) | (gp[7] & gp[6] & gp[5] & gg[4]) | (gp[7] & gp[6] & gp[5] & gp[4] & gg[3]) | (gp[7] & gp[6] & gp[5] & gp[4] & gp[3] & gg[2]) | (gp[7] & gp[6] & gp[5] & gp[4] & gp[3] & gp[2] & gg[1]) | (gp[7] & gp[6] & gp[5] & gp[4] & gp[3] & gp[2] & gp[1] & gg[0]);
 aigis_mont_byte_cla8 u_byte0(.x(x[0+:8]),.y(y[0+:8]),.cin(c[0]),.sum(sum[0+:8]),.group_p(gp[0]),.group_g(gg[0]));
 aigis_mont_byte_cla8 u_byte1(.x(x[8+:8]),.y(y[8+:8]),.cin(c[1]),.sum(sum[8+:8]),.group_p(gp[1]),.group_g(gg[1]));
 aigis_mont_byte_cla8 u_byte2(.x(x[16+:8]),.y(y[16+:8]),.cin(c[2]),.sum(sum[16+:8]),.group_p(gp[2]),.group_g(gg[2]));
 aigis_mont_byte_cla8 u_byte3(.x(x[24+:8]),.y(y[24+:8]),.cin(c[3]),.sum(sum[24+:8]),.group_p(gp[3]),.group_g(gg[3]));
 aigis_mont_byte_cla8 u_byte4(.x(x[32+:8]),.y(y[32+:8]),.cin(c[4]),.sum(sum[32+:8]),.group_p(gp[4]),.group_g(gg[4]));
 aigis_mont_byte_cla8 u_byte5(.x(x[40+:8]),.y(y[40+:8]),.cin(c[5]),.sum(sum[40+:8]),.group_p(gp[5]),.group_g(gg[5]));
 aigis_mont_byte_cla8 u_byte6(.x(x[48+:8]),.y(y[48+:8]),.cin(c[6]),.sum(sum[48+:8]),.group_p(gp[6]),.group_g(gg[6]));
 aigis_mont_byte_cla8 u_byte7(.x(x[56+:8]),.y(y[56+:8]),.cin(c[7]),.sum(sum[56+:8]),.group_p(gp[7]),.group_g(gg[7]));
endmodule
