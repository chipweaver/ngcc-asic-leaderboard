// uval: IRS SamplerU + ApproxLog -> W_k = floor(-u_q44 / 2^44) for k < TAU.
//
// Consumes the xof_farm block bus for context CTX_ID (IRS nonce 0x09||seedY, ONE Generate of
// TAU*18 bytes, started by the sequencer). Credits: one outstanding block at a time (credit_inc
// pulse at start and whenever the 32-byte block buffer has been drained and more blocks are
// needed); ctx_stop pulses once after the last block of the Generate has been received.
//
// Per 18-byte record (bytes 0..9 = rho_a, 10..17 = rho_b, MSB-first):
//   a = clz80(rho_a) + 1, m = be64(rho_b) >> 7, j = m >> 55, x = (m mod 2^55) << 9,
//   frac = ApproxLog Horner (approx_log_poly.h: acc = c[k] + ((acc*x + 2^63) >> 64)),
//   W = floor((QF * (a*2^62 - frac) + 2^61 - 1) / 2^106)   (== floor(-u_q44 / 2^44)).
// One 62x17 signed multiplier, 4 passes (16-bit chunks of x, LSB first) per Horner step,
// 5 cycles per step, 13 steps; u step = QF/8 x ((a*2^62 - frac) << 3), 5 passes.
// ~75 cycles per W value (record assembly, 1 byte/cycle, overlaps the previous computation).
//
// W store: sram_1rw_128x32 (W_k at address k, bits [26:0]). External read port: w_rd_en with
// w_rd_addr is granted (w_rd_gnt=1) in any cycle in which uval does not write; data on
// w_rd_data the cycle after a grant (holds until the next granted read). w_count = number of
// W values written so far (W_k is readable once w_count > k).
module uval #(
  parameter logic [2:0] CTX_ID = 3'd7
) (
  input  logic         clk,
  input  logic         rst_n,
  input  logic [1:0]   lvl,          // 0/1/2 = SHUTTLE-128/256/512, sampled at start
  input  logic         start,        // pulse: farm context CTX_ID has been started
  // xof_farm block bus
  input  logic         blk_valid,
  input  logic [2:0]   blk_ctx,
  input  logic [255:0] blk_data,     // stream byte 0 at bits [7:0]
  input  logic [5:0]   blk_nbytes,
  input  logic         blk_gen_last,   // checked in simulation only
  output logic         credit_inc,   // -> xof_farm credit_inc[CTX_ID]
  output logic         ctx_stop,     // -> xof_farm ctx_stop[CTX_ID]
  // W store read port
  input  logic         w_rd_en,
  input  logic [6:0]   w_rd_addr,
  output logic         w_rd_gnt,
  output logic [26:0]  w_rd_data,
  output logic [7:0]   w_count,
  output logic         busy,
  output logic         done          // pulse: all TAU values written
);
  // ------------------------------------------------------------------
  // constants
  // ------------------------------------------------------------------
  localparam logic signed [61:0] QF8 = 62'sd2074880915079368951;  // (2 r^2 ln2 * 2^44) / 8

  logic [1:0] lvl_r;
  logic [6:0] tau;
  logic [6:0] nblk;        // ceil(18 TAU / 32)
  always_comb begin
    case (lvl_r)
      2'd0:    begin tau = 7'd42;  nblk = 7'd24; end
      2'd1:    begin tau = 7'd58;  nblk = 7'd33; end
      default: begin tau = 7'd115; nblk = 7'd65; end
    endcase
  end

  // ------------------------------------------------------------------
  // control state
  // ------------------------------------------------------------------
  logic       active;          // between start and done
  logic [6:0] blk_granted, blk_rcvd;
  logic       stop_sent;
  logic       credit_pend;     // first credit after start

  // block buffer (shift register, byte 0 in [7:0])
  logic [255:0] bbuf;
  logic [5:0]   bcnt;          // bytes left in the buffer
  wire          blk_take = blk_valid && (blk_ctx == CTX_ID) && active;

  // record assembler
  logic [4:0]  bi;             // byte index within the record 0..17
  logic [6:0]  clz;
  logic        seen;
  logic [63:0] msh;            // mantissa shift register (bytes 10..17)
  logic        rec_full;       // complete record waiting for the compute engine
  wire         byte_take = (bcnt != 6'd0) && !rec_full;
  wire  [7:0]  byte_in   = bbuf[7:0];

  // compute engine
  typedef enum logic [2:0] {C_IDLE, C_HORNER, C_USET, C_UMUL, C_WRITE} cst_t;
  cst_t        cst;
  logic        rec_take;
  logic [6:0]  kidx;           // index of the W value being computed
  logic [6:0]  a_r;
  logic [1:0]  j_r;
  logic [3:0]  hk;             // Horner coefficient index (12..0)
  logic [2:0]  pass;           // 0..4
  logic [71:0] xreg;
  logic signed [61:0] mcand;
  logic signed [79:0] acc;
  logic signed [62:0] crom;
  logic        wr_now;

  // ------------------------------------------------------------------
  // block intake, byte feed, credits, stop
  // ------------------------------------------------------------------
  wire buf_drained = byte_take && (bcnt == 6'd1);
  wire need_more   = (blk_granted != nblk);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      active      <= 1'b0;
      lvl_r       <= 2'd2;
      blk_granted <= 7'd0;
      blk_rcvd    <= 7'd0;
      bcnt        <= 6'd0;
      credit_inc  <= 1'b0;
      credit_pend <= 1'b0;
      ctx_stop    <= 1'b0;
      stop_sent   <= 1'b0;
    end else begin
      credit_inc <= 1'b0;
      ctx_stop   <= 1'b0;
      if (start && !active) begin
        active      <= 1'b1;
        lvl_r       <= lvl;
        blk_granted <= 7'd0;
        blk_rcvd    <= 7'd0;
        bcnt        <= 6'd0;
        credit_pend <= 1'b1;
        stop_sent   <= 1'b0;
      end else begin
        if (credit_pend || (buf_drained && need_more)) begin
          credit_inc  <= 1'b1;
          credit_pend <= 1'b0;
          blk_granted <= blk_granted + 7'd1;
        end
        if (blk_take) begin
          bcnt     <= blk_nbytes;
          blk_rcvd <= blk_rcvd + 7'd1;
        end else if (byte_take) begin
          bcnt <= bcnt - 6'd1;
        end
        if (active && !stop_sent && (blk_rcvd == nblk)) begin
          ctx_stop  <= 1'b1;
          stop_sent <= 1'b1;
        end
        if (done) active <= 1'b0;
      end
    end
  end

  always_ff @(posedge clk) begin
    if (blk_take)       bbuf <= blk_data;
    else if (byte_take) bbuf <= {8'h00, bbuf[255:8]};
  end

  // ------------------------------------------------------------------
  // record assembler (1 byte / cycle)
  // ------------------------------------------------------------------
  function automatic logic [2:0] lzc8(input logic [7:0] v);
    casez (v)
      8'b1???????: lzc8 = 3'd0;
      8'b01??????: lzc8 = 3'd1;
      8'b001?????: lzc8 = 3'd2;
      8'b0001????: lzc8 = 3'd3;
      8'b00001???: lzc8 = 3'd4;
      8'b000001??: lzc8 = 3'd5;
      8'b0000001?: lzc8 = 3'd6;
      default:     lzc8 = 3'd7;
    endcase
  endfunction

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      bi       <= 5'd0;
      rec_full <= 1'b0;
    end else if (start && !active) begin
      bi       <= 5'd0;
      rec_full <= 1'b0;
    end else if (rec_take) begin
      rec_full <= 1'b0;
      bi       <= 5'd0;
    end else if (byte_take) begin
      if (bi == 5'd17) rec_full <= 1'b1;
      bi <= bi + 5'd1;
    end
  end

  always_ff @(posedge clk) begin
    if (byte_take) begin
      if (bi == 5'd0) begin
        // first byte of a record
        seen <= (byte_in != 8'h00);
        clz  <= (byte_in == 8'h00) ? 7'd8 : {4'd0, lzc8(byte_in)};
      end else if (bi < 5'd10) begin
        if (!seen) begin
          seen <= (byte_in != 8'h00);
          clz  <= clz + ((byte_in == 8'h00) ? 7'd8 : {4'd0, lzc8(byte_in)});
        end
      end else begin
        msh <= {msh[55:0], byte_in};
      end
    end
  end

  // ------------------------------------------------------------------
  // compute engine
  // ------------------------------------------------------------------
  uval_logrom u_rom (.j(j_r), .k(hk), .c(crom));

  // multiplier issue stage
  logic [15:0]        chunk;
  logic               issue;
  logic               p_v, p_first, p_hinj, p_uinj;
  logic signed [78:0] prod_r;
  logic signed [62:0] cinj_r;

  always_comb begin
    case (pass)
      3'd0:    chunk = xreg[15:0];
      3'd1:    chunk = xreg[31:16];
      3'd2:    chunk = xreg[47:32];
      3'd3:    chunk = xreg[63:48];
      default: chunk = xreg[71:64];
    endcase
    issue = ((cst == C_HORNER) && (pass != 3'd4)) || ((cst == C_UMUL) && (pass != 3'd5));
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) p_v <= 1'b0;
    else        p_v <= issue;
  end
  always_ff @(posedge clk) begin
    prod_r  <= mcand * $signed({1'b0, chunk});
    p_first <= (pass == 3'd0);
    p_hinj  <= (cst == C_HORNER) && (pass == 3'd3);
    p_uinj  <= (cst == C_UMUL) && (pass == 3'd0);
    cinj_r  <= crom;
  end

  // accumulate stage
  logic signed [79:0] acc_base, inj, acc_next;
  always_comb begin
    acc_base = p_first ? 80'sd0 : (acc >>> 16);
    if (p_hinj)      inj = {{1{cinj_r[62]}}, cinj_r, 16'h8000};           // c[k] 2^16 + 2^15
    else if (p_uinj) inj = 80'sd2305843009213693951;                       // 2^61 - 1
    else             inj = 80'sd0;
    acc_next = acc_base + prod_r + inj;
  end
  always_ff @(posedge clk) begin
    if (p_v) acc <= acc_next;
  end

  // sequencing
  assign rec_take = (cst == C_IDLE) && rec_full && active;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      cst  <= C_IDLE;
      kidx <= 7'd0;
      pass <= 3'd0;
      hk   <= 4'd0;
      done <= 1'b0;
    end else begin
      done <= 1'b0;
      if (start && !active) begin
        cst  <= C_IDLE;
        kidx <= 7'd0;
      end else begin
        case (cst)
          C_IDLE: if (rec_take) begin
            cst  <= C_HORNER;
            pass <= 3'd0;
            hk   <= 4'd12;
          end
          C_HORNER: begin
            if (pass == 3'd4) begin
              pass <= 3'd0;
              if (hk == 4'd0) cst <= C_USET;
              else            hk  <= hk - 4'd1;
            end else begin
              pass <= pass + 3'd1;
            end
          end
          C_USET: begin
            cst  <= C_UMUL;
            pass <= 3'd0;
          end
          C_UMUL: begin
            // passes 0..4 issue; pass 5 = accumulate of the last pass
            if (pass == 3'd5) cst <= C_WRITE;
            pass <= pass + 3'd1;
          end
          default: begin                          // C_WRITE: acc holds the final value
            cst  <= C_IDLE;
            kidx <= kidx + 7'd1;
            if (kidx + 7'd1 == tau) done <= 1'b1;
          end
        endcase
      end
    end
  end

  // datapath registers of the compute engine
  logic [56:0] m57;
  assign m57 = msh[63:7];
  always_ff @(posedge clk) begin
    if (rec_take) begin
      a_r   <= clz + 7'd1;
      j_r   <= m57[56:55];
      xreg  <= {8'h00, m57[54:0], 9'h000};
    end else if (cst == C_USET) begin
      // M = a 2^62 - frac  (frac = mcand >= 0), x = M << 3 (72 bits)
      xreg  <= ({a_r, 62'b0} - {7'b0, mcand}) << 3;
    end
    // multiplicand
    if (rec_take)
      mcand <= 62'(crom_c13(m57[56:55]));
    else if ((cst == C_HORNER) && (pass == 3'd4))
      mcand <= acc_next[77:16];                 // floor((P + c 2^64 + 2^63) / 2^64)
    else if (cst == C_USET)
      mcand <= QF8;
  end

  // c[j][13] for the Horner start (independent of hk)
  function automatic logic signed [61:0] crom_c13(input logic [1:0] jj);
    case (jj)
      2'd0:    crom_c13 = 62'sd1717255301;
      2'd1:    crom_c13 = 62'sd124985134;
      2'd2:    crom_c13 = 62'sd14130118;
      default: crom_c13 = 62'sd2187745;
    endcase
  endfunction

  // ------------------------------------------------------------------
  // W store
  // ------------------------------------------------------------------
  logic [31:0] ram_rdata;
  logic [26:0] w_val;
  assign w_val  = acc[68:42];
  assign wr_now = (cst == C_WRITE);
  assign w_rd_gnt = w_rd_en && !wr_now;

  sram_1rw_128x32 u_wram (
    .clk   (clk),
    .en    (wr_now || w_rd_en),
    .we    (wr_now),
    .wmask (32'hFFFF_FFFF),
    .addr  (wr_now ? kidx : w_rd_addr),
    .wdata ({5'b0, w_val}),
    .rdata (ram_rdata)
  );
  assign w_rd_data = ram_rdata[26:0];

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) w_count <= 8'd0;
    else if (start && !active) w_count <= 8'd0;
    else if (wr_now) w_count <= w_count + 8'd1;
  end
  assign busy = active;

`ifndef SYNTHESIS
  // credit discipline: a block must only arrive into an empty buffer
  always_ff @(posedge clk)
    if (rst_n && blk_take && (bcnt != 6'd0))
      $error("uval: block received while buffer not empty");
  always_ff @(posedge clk)
    if (rst_n && blk_take && (blk_gen_last != (blk_rcvd + 7'd1 == nblk)))
      $error("uval: blk_gen_last mismatch");
`endif
endmodule
