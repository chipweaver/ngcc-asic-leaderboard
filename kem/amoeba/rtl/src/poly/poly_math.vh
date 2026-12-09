function [11:0] addq;
 input [11:0] a,b;reg [12:0] sum;reg [13:0] difference;
 begin
 sum={1'b0,a}+{1'b0,b};difference={1'b0,sum}-14'd3457;
 addq=difference[13]?sum[11:0]:difference[11:0];
 end
endfunction
function [11:0] subq;
 input [11:0] a,b;reg [12:0] difference;
 begin difference={1'b0,a}-{1'b0,b};subq=difference[11:0]+(difference[12]?12'd3457:12'd0);end
endfunction
function [11:0] canon;
 input [15:0] a;reg [16:0] t;
 begin t=a;if(t>=55312)t=t-55312;if(t>=27656)t=t-27656;if(t>=13828)t=t-13828;if(t>=6914)t=t-6914;if(t>=3457)t=t-3457;canon=t[11:0];end
endfunction
