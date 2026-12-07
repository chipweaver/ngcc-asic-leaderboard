// Combinational carryless multiplication. Power-of-two WIDTH >= 32.
module bike_clmul #(parameter integer WIDTH=1024)(
  input wire [WIDTH-1:0] a, b,
  output wire [2*WIDTH-1:0] product
);
  generate
    if (WIDTH <= 32) begin : g_leaf
      reg [2*WIDTH-1:0] p;
      integer k;
      always @* begin
        p = {2*WIDTH{1'b0}};
        for (k=0; k<WIDTH; k=k+1)
          p = p ^ (({{WIDTH{1'b0}},a} << k) & {2*WIDTH{b[k]}});
      end
      assign product=p;
    end else begin : g_kara
      localparam integer HALF=WIDTH/2;
      wire [WIDTH-1:0] lo, hi, mid;
      bike_clmul #(.WIDTH(HALF)) u_lo(a[HALF-1:0],b[HALF-1:0],lo);
      bike_clmul #(.WIDTH(HALF)) u_hi(a[WIDTH-1:HALF],b[WIDTH-1:HALF],hi);
      bike_clmul #(.WIDTH(HALF)) u_mid(a[HALF-1:0]^a[WIDTH-1:HALF],
                                    b[HALF-1:0]^b[WIDTH-1:HALF],mid);
      assign product = {{WIDTH{1'b0}},lo} ^ {hi,{WIDTH{1'b0}}} ^
                       ({{WIDTH{1'b0}},(mid^lo^hi)} << HALF);
    end
  endgenerate
endmodule
