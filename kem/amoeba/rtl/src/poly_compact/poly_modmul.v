// Four registered stages, II=1. Exact for canonical inputs 0..3456.
module amoeba_poly_modmul_compact(input clk,rst_n,input valid,input [11:0] a,b,output reg out_valid,output reg [11:0] y);
reg [11:0] a_hold,b_hold;reg input_valid;
reg [23:0] p,p_delay;reg [36:0] estimate;reg v0,v1;
wire [12:0] quotient=estimate[36:24];
wire [25:0] residue={2'b0,p_delay}-quotient*13'd3457;
always @(posedge clk or negedge rst_n) begin
 if(!rst_n) begin input_valid<=0;a_hold<=0;b_hold<=0;v0<=0;v1<=0;out_valid<=0;p<=0;p_delay<=0;estimate<=0;y<=0;end
 else begin input_valid<=valid;a_hold<=a;b_hold<=b;v0<=input_valid;v1<=v0;out_valid<=v1;
 p<=a_hold*b_hold;estimate<=p*13'd4853;p_delay<=p;
 y<=residue>=3457?residue-3457:residue;
 end
end
endmodule
