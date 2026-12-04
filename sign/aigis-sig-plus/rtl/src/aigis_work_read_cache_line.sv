// One shared hash/sampler aligned32bit line. Extra sampler ownership is16bits.
// Storage remains in the authoritative4384B WStore. No dirty RAM reset/prefill.
module aigis_work_read_cache_line(
 input logic clk,rst_n,invalidate,
 input logic hash_fill,
 input logic [14:0] hash_fill_tag,
 input logic [31:0] hash_fill_word,
 input logic sampler_read_accept,
 input logic [14:0] sampler_request_addr,
 input logic sampler_fill,
 input logic [31:0] sampler_fill_word,
 input logic query_enable,
 input logic [14:0] query_byte_addr,
 input logic [4:0] query_bit_offset,query_width,
 output logic line_valid,
 output logic [14:0] line_tag,
 output logic [31:0] line_word,
 output logic query_fits,query_read4_valid,query_hit,
 output logic [31:0] query_value
);
 logic sampler_pending;
 logic [14:0] sampler_tag;
 logic [5:0] query_end_bit;
 logic [15:0] query_end_byte;
 always_comb begin
  query_end_bit={1'b0,query_bit_offset}+{1'b0,query_width};
  query_end_byte={1'b0,query_byte_addr}+16'd3;
  query_fits=(query_end_bit<=6'd32);
  // Retain original atomic4-byte failure semantics even at physical endpoints.
  query_read4_valid=(query_byte_addr>=15'd25000)&&(query_end_byte<=16'd29383);
  query_hit=query_enable&&query_read4_valid&&query_fits&&line_valid&&
            (line_tag=={query_byte_addr[14:2],2'b00});
  query_value=(line_word>>query_bit_offset)&((32'd1<<query_width)-32'd1);
 end
 always_ff @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin
   line_valid<=0;line_tag<=0;line_word<=0;sampler_pending<=0;sampler_tag<=0;
  end else begin
   if(sampler_read_accept)begin
    sampler_pending<=1;sampler_tag<={sampler_request_addr[14:2],2'b00};
   end
   // Top pc serializes hash and sampler fills. Hash wins if a test drives both.
   if(hash_fill)begin
    line_word<=hash_fill_word;line_tag<=hash_fill_tag;line_valid<=1;sampler_pending<=0;
   end else if(sampler_fill)begin
    if(sampler_pending)begin line_word<=sampler_fill_word;line_tag<=sampler_tag;line_valid<=1;end
    sampler_pending<=0;
   end
   // Accepted writes (even mask0/error) and lifecycle kills dominate every fill.
   if(invalidate)begin line_valid<=0;sampler_pending<=0;end
  end
 end
endmodule
