// Byte-stream writer: packs a stream of byte fields (1..8 bytes each) starting at an arbitrary byte
// address into aligned 64-bit memory words with byte masks (one word per cycle, registered).
// Bytes below the start address in the first word and above the end in the last word are masked off,
// so neighbouring data in a shared word is never overwritten.
// A field is accepted every cycle (no backpressure). After a field with in_last, at most one extra
// flush word is emitted in the next cycle (busy stays high until then).
module codec_wr (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        init,        // load start address, clear buffer
  input  logic [11:0] base,        // start byte address
  input  logic        in_valid,
  input  logic [63:0] in_data,     // byte j at [8j+7:8j]
  input  logic [3:0]  in_nb,       // 1..8 valid bytes
  input  logic        in_last,
  output logic        busy,        // flush pending or word in output register
  output logic        wo_valid,
  output logic [8:0]  wo_word,
  output logic [63:0] wo_data,
  output logic [7:0]  wo_bmask
);
  logic [127:0] buf_q;              // byte i at [8i+7:8i]
  logic [15:0]  val_q;
  logic [2:0]   wp_q;               // next free byte position in buf (0..7)
  logic [8:0]   word_q;             // word address of buf bytes 0..7
  logic         flush_q;

  logic [127:0] shifted, nbuf;
  logic [15:0]  vm, nval;
  logic [3:0]   np;
  assign shifted = {64'd0, in_data} << {wp_q, 3'b000};
  assign vm      = in_valid ? (16'((16'd1 << in_nb) - 16'd1) << wp_q) : 16'd0;
  always_comb
    for (int i = 0; i < 16; i++) nbuf[8*i +: 8] = vm[i] ? shifted[8*i +: 8] : buf_q[8*i +: 8];
  assign nval = val_q | vm;
  assign np   = in_valid ? ({1'b0, wp_q} + in_nb) : {1'b0, wp_q};

  logic emit_now, last_now, rem_now;
  assign emit_now = in_valid && (np >= 4'd8);
  // remaining bytes after a last field: written immediately if nothing else is emitted, else flushed next cycle
  assign rem_now  = emit_now ? (np != 4'd8) : (np != 4'd0);
  assign last_now = in_valid && in_last;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      wo_valid <= 1'b0;
      flush_q  <= 1'b0;
      val_q    <= '0;
      wp_q     <= '0;
      word_q   <= '0;
    end else if (init) begin
      wo_valid <= 1'b0;
      flush_q  <= 1'b0;
      val_q    <= '0;
      wp_q     <= base[2:0];
      word_q   <= base[11:3];
    end else if (flush_q) begin
      wo_valid <= 1'b1;
      flush_q  <= 1'b0;
      val_q    <= '0;
      word_q   <= word_q + 9'd1;
    end else if (emit_now) begin
      wo_valid <= 1'b1;
      flush_q  <= last_now && rem_now;
      val_q    <= {8'h00, nval[15:8]};
      wp_q     <= 3'(np - 4'd8);
      word_q   <= word_q + 9'd1;
    end else if (last_now && rem_now) begin
      wo_valid <= 1'b1;
      val_q    <= '0;
      wp_q     <= np[2:0];
      word_q   <= word_q + 9'd1;
    end else begin
      wo_valid <= 1'b0;
      val_q    <= nval;
      wp_q     <= np[2:0];
    end
  end

  always_ff @(posedge clk) begin
    wo_data  <= flush_q ? buf_q[63:0] : nbuf[63:0];
    wo_bmask <= flush_q ? val_q[7:0]  : nval[7:0];
    wo_word  <= word_q;
    if (!flush_q) buf_q <= emit_now ? {64'd0, nbuf[127:64]} : nbuf;
  end

  assign busy = flush_q | wo_valid;
endmodule
