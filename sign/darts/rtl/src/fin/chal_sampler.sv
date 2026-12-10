// chal_sampler: poly_challenge (poly.c) from the challenge XOF stream.
// Input: farm words of 32 bytes (byte i at [255-8i -: 8]); a 128-byte squeeze block = 4 words.
// One two-byte draw per cycle: b = (buf[pos] | buf[pos+1] << 8) & (N-1); accepted if b <= i:
// c[i] = c[b]; c[b] = 1; i = N-TAU .. N-1.  When pos reaches 128 and another draw is needed,
// need_block pulses (the reference squeezes the next block) and the 4-word buffer is recycled.
// Flow control: the controller issues the 4 tokens of block 0 after start, and 4 more tokens
// per need_block pulse, never more words than `credit` (free word slots, in-flight tokens
// counted by the controller). Words arriving after done are ignored.
module chal_sampler (
  input  logic          clk,
  input  logic          rst_n,
  input  logic          abort,
  input  logic          start,
  input  logic [1:0]    mode,
  input  logic          in_valid,
  input  logic [255:0]  in_data,
  output logic [4:0]    credit,
  output logic          need_block,
  output logic          busy,
  output logic          done,
  output logic [1023:0] c_vec
);
  logic         act;          // sampling in progress
  logic         m2;
  logic [255:0] wb [4];
  logic [2:0]   wcnt;         // words of the current block received
  logic [6:0]   dcnt;         // draws fetched from the current block (0..64)
  logic [9:0]   i;
  logic         bv;           // draw in the update stage
  logic [15:0]  braw;
  logic         fetch;
  logic [15:0]  b16;
  logic [9:0]   bm;
  logic         acc, last;

  assign busy   = act;
  assign credit = act ? (5'd4 - {2'd0, wcnt}) : 5'd0;

  // fetch stage
  always_comb begin
    logic [255:0] w;
    logic [15:0]  t;
    w     = wb[dcnt[5:4]];
    t     = w[255 - 16*dcnt[3:0] -: 16];      // {byte pos, byte pos+1}
    b16   = {t[7:0], t[15:8]};
    fetch = act && !dcnt[6] && ({1'b0, dcnt[5:4]} < wcnt) && !(bv && last);
  end
  assign need_block = act && dcnt[6] && !bv;

  // update stage
  assign bm   = m2 ? braw[9:0] : {1'b0, braw[8:0]};
  assign acc  = act && bv && (bm <= i);
  assign last = m2 ? (i == 10'd1023) : (i == 10'd511);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      act <= 1'b0; wcnt <= '0; dcnt <= '0; i <= '0; bv <= 1'b0; done <= 1'b0; m2 <= 1'b0;
    end else if (abort) begin
      act <= 1'b0; bv <= 1'b0; done <= 1'b0;
    end else begin
      done <= 1'b0;
      if (start && !act) begin
        act  <= 1'b1;
        m2   <= (mode == 2'd2);
        wcnt <= '0; dcnt <= '0; bv <= 1'b0;
        i    <= (mode == 2'd0) ? 10'd482 : (mode == 2'd1) ? 10'd453 : 10'd909;   // N - TAU
      end else if (act) begin
        if (in_valid && wcnt != 3'd4) wcnt <= wcnt + 3'd1;
        bv <= fetch;
        if (fetch) dcnt <= dcnt + 7'd1;
        if (need_block) begin
          dcnt <= '0;
          wcnt <= '0;
        end
        if (acc) begin
          i <= i + 10'd1;
          if (last) begin
            act  <= 1'b0;
            done <= 1'b1;
          end
        end
      end
    end
  end

  always_ff @(posedge clk) begin
    if (act && in_valid && wcnt != 3'd4) wb[wcnt[1:0]] <= in_data;
    braw <= b16;
  end

  // challenge vector: c[i] <- c[b]; c[b] <- 1 (b wins when b == i)
  logic cb;
  assign cb = c_vec[bm];
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) c_vec <= '0;
    else if (start && !act && !abort) c_vec <= '0;
    else if (acc) begin
      c_vec[i]  <= cb;
      c_vec[bm] <= 1'b1;
    end
  end
endmodule
