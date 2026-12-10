// a1_gen: poly_uniform (sampler.c rej_uniform with the per-call buffer semantics of poly.c) from the
// farm outputs of one XOF stream, producing 4-coefficient beats for poly_engine's a_* port.
//
// Reference semantics reproduced: call 0 = 9 squeeze blocks (36 farm outputs, 1152 bytes), later calls
// = 1 block (4 outputs, 128 bytes; off = ((8*buflen)%16+7)/8 = 0, i.e. no carried bytes). Within a call
// the bytes form one little-endian bit stream cut into Q_BITS-bit chunks (17-byte/8-chunk or
// 9-byte/4-chunk groups, then the bit-accumulator tail), floor(8*buflen/Q_BITS) chunks per call
// (542/60 for Q_BITS=17, 512/56 for Q_BITS=18); leftover bits of a call are dropped. Chunk < q is
// accepted, until N coefficients.
//
// need_block: one-cycle pulse per additional 128-byte block the reference squeezes. Rule: with
// avail = accepted + not-yet-examined chunks of all calls requested so far, a pulse is issued (and
// avail += chunks per block) whenever avail < N. This never over-requests and requests a block no later
// than the moment the reference would (end of the previous call), usually much earlier.
// credit: number of further 32-byte words the input FIFO can accept beyond those already received
// (the controller subtracts tokens it has issued but whose outputs have not arrived). Max 31.
// After N coefficients the unit keeps accepting (and discarding) the remaining words of the stream that
// were requested; busy stays high until all 36 + 4*blocks words have arrived. Assert start only when
// !busy.
module a1_gen (
  input  logic         clk,
  input  logic         rst_n,
  input  logic         abort,
  input  logic         start,
  input  logic [1:0]   mode,
  input  logic         in_valid,
  input  logic [255:0] in_data,     // farm output, byte i at [255-8i -: 8]
  output logic [4:0]   credit,
  output logic         need_block,
  output logic         a_valid,
  input  logic         a_ready,
  output logic [71:0]  a_data,      // coeff 4b+k at [18k+17:18k]
  output logic         done,        // pulse with the last beat transfer
  output logic         busy
);
  logic        q2;
  logic [17:0] QV;
  assign q2 = (mode == 2'd2);
  assign QV = q2 ? 18'd260609 : 18'd130817;

  // ---------------------------------------------------------------- input FIFO (SRAM, 32 x 256)
  logic [255:0] in_le;
  always_comb for (int i = 0; i < 32; i++) in_le[8*i +: 8] = in_data[255 - 8*i -: 8];
  logic [4:0]  f_wp, f_rp;
  logic [5:0]  f_cnt;
  logic        f_rd, f_wr, f_rd_q;
  logic [255:0] f_rdata;
  logic        run, stop;          // run: started; stop: N coefficients accepted (drain mode)
  logic [8:0]  w_exp, w_rcv;       // words expected / received
  assign f_wr = in_valid && run && !stop;
  sram_1rw #(.DEPTH(32), .WIDTH(128)) u_f0 (.clk(clk), .ce(f_wr | f_rd), .we(f_wr), .addr(f_wr ? f_wp : f_rp),
    .wdata(in_le[127:0]),   .wmask({128{1'b1}}), .rdata(f_rdata[127:0]));
  sram_1rw #(.DEPTH(32), .WIDTH(128)) u_f1 (.clk(clk), .ce(f_wr | f_rd), .we(f_wr), .addr(f_wr ? f_wp : f_rp),
    .wdata(in_le[255:128]), .wmask({128{1'b1}}), .rdata(f_rdata[255:128]));
  logic [5:0] f_free;
  assign f_free = 6'd32 - f_cnt;
  assign credit = (f_free > 6'd31) ? 5'd31 : f_free[4:0];

  // ---------------------------------------------------------------- window {nxt, cur}, byte pointer
  logic [255:0] cur, nxt;
  logic         cur_v, nxt_v;
  logic [4:0]   bp;
  logic [10:0]  crem;              // bytes left in the current call
  logic [4:0]   G;                 // group bytes
  assign G = q2 ? 5'd9 : 5'd17;
  // group register
  logic [135:0] gr;
  logic [3:0]   gc;                // chunks in gr
  logic         gr_v;
  logic [2:0]   ei;                // next chunk index (0 or 4)
  // extraction decision
  logic [4:0]   g;                 // bytes taken by this extraction
  logic [3:0]   gcn;
  logic [5:0]   bpg;
  logic         ex_ok, ex_go, em_last, gr_free, em_go;
  function automatic logic [3:0] tail_chunks(input logic [4:0] c, input logic h);
    logic [7:0] bits; bits = {c, 3'b000};
    if (h) return (bits >= 8'd72) ? 4'd4 : (bits >= 8'd54) ? 4'd3 : (bits >= 8'd36) ? 4'd2 : (bits >= 8'd18) ? 4'd1 : 4'd0;
    else   return (bits >= 8'd119) ? 4'd7 : (bits >= 8'd102) ? 4'd6 : (bits >= 8'd85) ? 4'd5 : (bits >= 8'd68) ? 4'd4 :
                  (bits >= 8'd51) ? 4'd3 : (bits >= 8'd34) ? 4'd2 : (bits >= 8'd17) ? 4'd1 : 4'd0;
  endfunction
  always_comb begin
    if (crem < {6'd0, G}) begin g = crem[4:0]; gcn = tail_chunks(crem[4:0], q2); end
    else begin g = G; gcn = q2 ? 4'd4 : 4'd8; end
    bpg     = {1'b0, bp} + {1'b0, g};
    ex_ok   = run && !stop && cur_v && (bpg <= 6'd32 || nxt_v);
    em_last = gr_v && ({1'b0, ei} + 4'd4 >= gc);
    gr_free = !gr_v || (em_last && em_go);
    ex_go   = ex_ok && gr_free;
  end
  logic [511:0] win;
  logic [135:0] ext;
  assign win = {nxt, cur};
  assign ext = 136'(win >> {bp, 3'b000});

  // ---------------------------------------------------------------- emission / acceptance
  logic [7:0][17:0] ob;  logic [3:0] ob_cnt;
  logic [10:0] acc_cnt;            // accepted (appended) coefficients
  logic [10:0] NN;
  assign NN = q2 ? 11'd1024 : 11'd512;
  logic        beat_go;
  logic [3:0][17:0] ch;
  logic [3:0]  chv, acc_m;
  logic [2:0]  nacc;
  logic [2:0]  nrej;
  assign beat_go = a_valid && a_ready;
  assign em_go   = gr_v && run && !stop && ((ob_cnt < 4'd4) || beat_go);
  always_comb begin
    logic [10:0] room;
    room = NN - acc_cnt;
    nacc = '0; nrej = '0; acc_m = '0;
    for (int k = 0; k < 4; k++) begin
      ch[k]  = q2 ? gr[18*k +: 18] : (ei[2] ? {1'b0, gr[17*(4 + k) +: 17]} : {1'b0, gr[17*k +: 17]});
      chv[k] = ({1'b0, ei} + 4'(k)) < gc;
      if (chv[k] && {8'd0, nacc} < room) begin
        if (ch[k] < QV) begin acc_m[k] = 1'b1; nacc = nacc + 3'd1; end
        else nrej = nrej + 3'd1;
      end
    end
  end
  assign a_valid = (ob_cnt >= 4'd4);
  assign a_data  = {ob[3], ob[2], ob[1], ob[0]};

  // ---------------------------------------------------------------- need_block bookkeeping
  logic [11:0] avail;
  logic [11:0] avail_d;
  logic [8:0]  beats_out;
  always_comb begin
    avail_d    = avail - (em_go ? {9'd0, nrej} : 12'd0);
    need_block = run && !stop && (avail_d < {1'b0, NN});
  end

  // ---------------------------------------------------------------- sequential
  always_comb begin
    // fetch a word when the window has a free slot (accounting for a fetch in flight)
    f_rd = run && !stop && !f_wr && (f_cnt != 6'd0) && !f_rd_q && (!cur_v || !nxt_v);
  end
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      run <= 1'b0; stop <= 1'b0; f_wp <= '0; f_rp <= '0; f_cnt <= '0; f_rd_q <= 1'b0;
      cur_v <= 1'b0; nxt_v <= 1'b0; bp <= '0; crem <= '0; gr_v <= 1'b0; ei <= '0; gc <= '0;
      ob_cnt <= '0; acc_cnt <= '0; avail <= '0; w_exp <= '0; w_rcv <= '0; beats_out <= '0; done <= 1'b0;
    end else if (abort) begin
      run <= 1'b0; stop <= 1'b0; f_cnt <= '0; f_rd_q <= 1'b0; cur_v <= 1'b0; nxt_v <= 1'b0; gr_v <= 1'b0;
      ob_cnt <= '0; done <= 1'b0;
    end else if (start) begin
      run <= 1'b1; stop <= 1'b0; f_wp <= '0; f_rp <= '0; f_cnt <= '0; f_rd_q <= 1'b0;
      cur_v <= 1'b0; nxt_v <= 1'b0; bp <= '0; crem <= 11'd1152; gr_v <= 1'b0; ei <= '0;
      ob_cnt <= '0; acc_cnt <= '0; avail <= q2 ? 12'd512 : 12'd542; w_exp <= 9'd36; w_rcv <= '0;
      beats_out <= '0; done <= 1'b0;
    end else begin
      done <= 1'b0;
      if (in_valid && run) w_rcv <= w_rcv + 9'd1;
      if (need_block) begin avail <= avail_d + (q2 ? 12'd56 : 12'd60); w_exp <= w_exp + 9'd4; end
      else avail <= avail_d;
      // FIFO
      if (f_wr) f_wp <= f_wp + 5'd1;
      if (f_rd) f_rp <= f_rp + 5'd1;
      f_cnt <= f_cnt + {5'd0, f_wr} - {5'd0, f_rd};
      f_rd_q <= f_rd;
      // window update
      begin
        logic         c_v, n_v;
        logic [255:0] c_d, n_d;
        c_v = cur_v; n_v = nxt_v; c_d = cur; n_d = nxt;
        if (ex_go) begin
          if (bpg >= 6'd32) begin c_v = n_v; c_d = n_d; n_v = 1'b0; end
        end
        if (f_rd_q) begin
          if (!c_v) begin c_v = 1'b1; c_d = f_rdata; end
          else begin n_v = 1'b1; n_d = f_rdata; end
        end
        cur_v <= c_v; nxt_v <= n_v; cur <= c_d; nxt <= n_d;
      end
      if (ex_go) begin
        bp   <= bpg[4:0];
        crem <= (crem == {6'd0, g}) ? 11'd128 : crem - {6'd0, g};
      end
      // group register / emission
      if (ex_go) begin gr <= ext; gc <= gcn; gr_v <= 1'b1; ei <= '0; end
      else if (em_go) begin
        if (em_last) gr_v <= 1'b0;
        else ei <= ei + 3'd4;
      end
      // output buffer
      begin
        logic [7:0][17:0] o; logic [3:0] oc; logic [3:0] p;
        o = ob; oc = ob_cnt;
        if (beat_go) begin
          for (int i = 0; i < 4; i++) o[i] = o[i + 4];
          oc = oc - 4'd4;
        end
        if (em_go) begin
          p = oc;
          for (int k = 0; k < 4; k++) if (acc_m[k]) begin o[p[2:0]] = ch[k]; p = p + 4'd1; end
          oc = p;
          acc_cnt <= acc_cnt + {8'd0, nacc};
          if (acc_cnt + {8'd0, nacc} == NN) stop <= 1'b1;
        end
        ob <= o; ob_cnt <= oc;
      end
      if (beat_go) begin
        beats_out <= beats_out + 9'd1;
        if (beats_out == NN[10:2] - 9'd1) done <= 1'b1;
      end
      if (stop && (w_rcv == w_exp) && (ob_cnt == 4'd0) && !(in_valid && run)) run <= 1'b0;
    end
  end
  assign busy = run || (ob_cnt != 4'd0);
endmodule
