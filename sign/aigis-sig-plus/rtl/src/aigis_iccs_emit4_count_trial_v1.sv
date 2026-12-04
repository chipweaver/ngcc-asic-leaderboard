// Four-byte emission decode. No state, clock or external length restriction.
// Internal EMIT invariant: word_index<=batch_length[7:2].
module aigis_iccs_emit4_count_trial_v1(
 input wire[5:0] word_index,input wire[7:0] batch_length,
 output wire[2:0] count,output wire batch_end
);
 // batch_length is the original byte-count-minus-one (0..255).
 wire same_word=(word_index==batch_length[7:2]);
 reg[2:0] tail_count;
 always @*begin
  case(batch_length[1:0])
   2'd0:tail_count=3'd1;
   2'd1:tail_count=3'd2;
   2'd2:tail_count=3'd3;
   2'd3:tail_count=3'd4;
   default:tail_count=3'bxxx;
  endcase
 end
 // Original arithmetic makes all count bits X for any X/Z operand bit.
 // Synthesizable poison preserves that four-state behavior without ifdef.
 wire unknown_operand=((^word_index)^(^word_index))^
                      ((^batch_length)^(^batch_length));
 assign count=(same_word?tail_count:3'd4)^{3{unknown_operand}};
 assign batch_end=same_word^unknown_operand;
endmodule
