`timescale 1ns/1ps
// Message byte source for the hash engines: emits the concatenation of up to 4 segments
// as 16-byte words (byte i in data[8i+7:8i]; o_nb = 16 except for the final word).
// Segment kinds:
//   KIND_KEY  : nbytes (any length) from KEY memory starting at byte address addr
//               (multiple of 8); reads are issued only when k_gnt is high and, with
//               k_lim_en, only for word addresses below k_lim (reader behind a writer)
//   KIND_CT   : the ct object: C1 rows p = 0..mbar-1 (bank p from word 0, rb bytes each)
//               followed by C2 (bank 0 from word 192, c2b bytes)
//   KIND_CONST: 1..3 constant bytes (cval[7:0] first)
// Memory reads have one cycle latency.
module scl_msgsrc (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         start,
    input  wire [7:0]   kinds,      // 2 bits per segment, seg0 in [1:0]
    input  wire [63:0]  addrs,      // 16-bit byte address per segment
    input  wire [67:0]  lens,       // 17 bits per segment (bytes)
    input  wire [95:0]  cvals,      // 24 bits per segment
    input  wire [4:0]   mbar,
    input  wire [11:0]  rb,
    input  wire [8:0]   c2b,
    output wire         busy,
    // word stream
    output wire         o_valid,
    output wire [127:0] o_data,
    output wire [4:0]   o_nb,
    output wire         o_last,
    input  wire         o_ready,
    // KEY read port
    output wire         k_en,
    output wire [11:0]  k_addr,
    input  wire         k_gnt,
    input  wire         k_lim_en,
    input  wire [11:0]  k_lim,
    input  wire [127:0] k_rdata,
    // CT read port (one bank at a time)
    output wire         c_en,
    output wire [3:0]   c_bank,
    output wire [7:0]   c_addr,
    input  wire         c_gnt,      // the addressed bank is free this cycle
    input  wire [127:0] c_rdata
);
  localparam [1:0] KIND_NONE = 2'd0, KIND_KEY = 2'd1, KIND_CT = 2'd2, KIND_CONST = 2'd3;

  // ---------------- byte buffer (64 bytes) ----------------
  reg  [511:0] bb;
  reg  [6:0]   bn;
  reg          fin;          // all segment bytes have entered the buffer
  assign o_valid = (bn >= 7'd16) || (fin && bn != 7'd0);
  assign o_data  = bb[127:0];
  assign o_nb    = (bn >= 7'd16) ? 5'd16 : bn[4:0];
  assign o_last  = fin && (bn <= 7'd16);
  wire pop = o_valid && o_ready;
  wire [6:0] popn = pop ? ((bn >= 7'd16) ? 7'd16 : bn) : 7'd0;

  // ---------------- walker ----------------
  reg        run, st_load;
  reg [1:0]  seg, kind;
  reg [16:0] left;
  reg [11:0] kaddr;
  reg        khalf;          // current KEY word starts at its upper half
  reg [4:0]  crow;
  reg [11:0] cleft;
  reg [7:0]  cw;
  reg        last_seg;
  // in-flight read (arrives next cycle)
  reg        pv;             // read pending
  reg        pkey;           // from KEY (else CT)
  reg [3:0]  poff;           // first byte used within the 16-byte word
  reg [4:0]  pn;             // bytes used
  reg        plast;
  // arriving bytes this cycle
  reg  [127:0] arr_d; reg [4:0] arr_n; reg arr_last;
  wire [1:0] kd [0:3];
  assign kd[0] = kinds[1:0]; assign kd[1] = kinds[3:2]; assign kd[2] = kinds[5:4]; assign kd[3] = kinds[7:6];
  function automatic [2:0] next_seg(input [1:0] s, input [7:0] k);
    integer t; reg f; begin
      next_seg = 3'b100; f = 1'b0;
      for (t = 0; t < 4; t = t + 1)
        if (t > s && k[2*t +: 2] != KIND_NONE && !f) begin f = 1'b1; next_seg = {1'b0, t[1:0]}; end
    end
  endfunction
  wire [2:0] nxt = next_seg(seg, kinds);

  // buffer level after this cycle's pop and arrival; a read issued now arrives next cycle
  // a read issued now arrives next cycle; the decision ignores this cycle's pop (no combinational
  // dependence on the consumer) and keeps 16 bytes of room: bn + pending arrival <= 48
  wire [6:0] bn_next = bn + (pv ? {2'b0, pn} : 7'd0);
  wire       room    = (bn_next <= 7'd48);
  wire [4:0] key_n   = (left >= 17'd16 && !khalf) ? 5'd16 : (khalf ? ((left >= 17'd8) ? 5'd8 : left[4:0]) : left[4:0]);
  wire       do_key  = run && !st_load && (kind == KIND_KEY) && room && k_gnt && (!k_lim_en || kaddr < k_lim);
  wire       do_ct   = run && !st_load && (kind == KIND_CT) && room && c_gnt;
  wire       do_cst  = run && !st_load && (kind == KIND_CONST) && room && !pv;
  assign k_en   = do_key;
  assign k_addr = kaddr;
  assign c_en   = do_ct;
  assign c_bank = (crow == mbar) ? 4'd0 : crow[3:0];
  assign c_addr = (crow == mbar) ? (8'd192 + cw) : cw;
  wire [4:0] ct_n = (cleft >= 12'd16) ? 5'd16 : cleft[4:0];
  assign busy = run || pv || (bn != 7'd0);

  always @(*) begin
    arr_d = 128'd0; arr_n = 5'd0; arr_last = 1'b0;
    if (pv) begin
      arr_d = (pkey ? k_rdata : c_rdata) >> {poff, 3'b000};
      arr_n = pn; arr_last = plast;
    end else if (do_cst) begin
      arr_d = {104'd0, cvals[24*seg +: 24]}; arr_n = left[4:0]; arr_last = last_seg;
    end
  end

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      run <= 1'b0; st_load <= 1'b0; pv <= 1'b0; bn <= 7'd0; fin <= 1'b0; seg <= 2'd0;
    end else begin : body
      reg [511:0] t; reg [6:0] n;
      // ---- buffer ----
      t = bb >> {popn, 3'b000}; n = bn - popn;
      t = t & ~({512{1'b1}} << {n, 3'b000});
      if (arr_n != 5'd0) t = t | ({384'd0, arr_d & ~({128{1'b1}} << {arr_n, 3'b000})} << {n, 3'b000});
      n = n + {2'b0, arr_n};
      bb <= t; bn <= n;
      if (arr_last && arr_n != 5'd0) fin <= 1'b1;
      if (pop && o_last) fin <= 1'b0;
      pv <= 1'b0;
      // ---- walker ----
      if (start && !run) begin
        run <= 1'b1; seg <= 2'd0; st_load <= 1'b1; fin <= 1'b0;
      end else if (run && st_load) begin
        st_load <= 1'b0;
        kind <= kd[seg]; left <= lens[17*seg +: 17];
        kaddr <= addrs[16*seg + 4 +: 12]; khalf <= addrs[16*seg + 3];
        crow <= 5'd0; cleft <= rb; cw <= 8'd0; last_seg <= nxt[2];
        if (kd[seg] == KIND_NONE) begin
          if (nxt[2]) run <= 1'b0; else begin seg <= nxt[1:0]; st_load <= 1'b1; end
        end
      end else if (run) begin
        if (do_cst) begin
          if (last_seg) run <= 1'b0; else begin seg <= nxt[1:0]; st_load <= 1'b1; end
        end
        if (do_key) begin
          pv <= 1'b1; pkey <= 1'b1; poff <= khalf ? 4'd8 : 4'd0; pn <= key_n;
          plast <= last_seg && (left == {12'd0, key_n});
          kaddr <= kaddr + 12'd1; khalf <= 1'b0;
          left <= left - {12'd0, key_n};
          if (left == {12'd0, key_n}) begin
            if (last_seg) run <= 1'b0; else begin seg <= nxt[1:0]; st_load <= 1'b1; end
          end
        end
        if (do_ct) begin
          pv <= 1'b1; pkey <= 1'b0; poff <= 4'd0; pn <= ct_n;
          plast <= 1'b0;
          if (cleft > 12'd16) begin
            cleft <= cleft - 12'd16; cw <= cw + 8'd1;
          end else if (crow == mbar) begin
            plast <= last_seg;
            if (last_seg) run <= 1'b0; else begin seg <= nxt[1:0]; st_load <= 1'b1; end
          end else begin
            crow <= crow + 5'd1; cw <= 8'd0;
            cleft <= (crow + 5'd1 == mbar) ? {3'd0, c2b} : rb;
          end
        end
      end
    end
  end
endmodule
