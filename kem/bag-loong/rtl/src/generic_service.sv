// Integration-specific service probe: generic ID/G/KDF uses context3,
// wide raw SRAM transport (INNER remains byte), byte output, counterstart1.
// Length<=32767 and outputbits<=1023; actual top bounds are21738 and512.
module generic_service(input wire clk,rst_n,start,context_clear,
 input wire[1:0] mode,input wire[14:0] input_bytes,input wire[9:0] output_bits,
 input wire[127:0]rd_wide_data,input wire[7:0]rd_data,
 output wire busy,done,wr_en,output wire[14:0]rd_addr,
 output wire[6:0]wr_addr,output wire[7:0]wr_data);
 wire[31:0]ra,wa;wire[255:0]pd;wire pv;
 bag_hash #(.BULK_XOF(0),.ADDR_W(16),.OUTPUT_W(10),.NO_CACHE(1),.MSG_W(15),.COUNTER_W(3)) service(.clk(clk),.rst_n(rst_n),.start(start),
 .mode(mode),.input_bytes({17'b0,input_bytes}),.output_bits({22'b0,output_bits}),
 .xof_counter_start(32'd1),.context_clear(context_clear),.prefix_reuse(1'b0),
 .context_id(2'd3),.wide_input(1'b1),.packed_xof(1'b0),
 .packed_data(pd),.packed_valid(pv),.rd_wide_data(rd_wide_data),.rd_data(rd_data),
 .busy(busy),.done(done),.rd_addr(ra),.wr_en(wr_en),.wr_addr(wa),.wr_data(wr_data));
 assign rd_addr=ra[14:0];assign wr_addr=wa[6:0];
endmodule
