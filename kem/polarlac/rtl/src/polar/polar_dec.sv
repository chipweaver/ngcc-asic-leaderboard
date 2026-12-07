// polar_dec: PolarLAC polar decoder (hardware equivalent of the reference Decode_m), all five parameter sets.
//
//  * channel LLRs stored as 10-bit llr_table indices (6 per 64-bit word) in the B-group SRAM banks
//  * internal LLRs in sign-magnitude {s, m[62:0]}; layers >= 3 in 16 SRAM banks (A: layers n-1, n-3, ...;
//    B: layers n-2, n-4, ...), layers 0..2 in registers
//  * 4 f/g PEs; channel layer (n-1) computed one output per cycle with two llr_table magnitude ROMs
//  * Fast-SSC node schedule from the reference node_type_matrix; R1 nodes by hard decision, split into two R1
//    halves (exact SC recursion) whenever a node LLR is zero
//  * partial sums ps[l] (layers 0..n-2) computed lazily while the g pass of layer t consumes them
//  * message bits produced per node (u = x*G of the node) and shifted into m_out
module polar_dec #(
  parameter bit EXT_MEM = 1'b0,     // 1: B banks are external (shared with fft_screen in polarlac_top)
  parameter bit EXT_A   = 1'b0      // 1: A banks are external (POLY half-macros in polarlac_top); words 0..84 used
) (
  // external A banks, used when EXT_A = 1 (1-cycle read latency: xa_rdata valid the cycle after en && !we)
  output logic [7:0]        xa_en,
  output logic [7:0]        xa_we,
  output logic [7:0][6:0]   xa_addr,
  output logic [7:0][63:0]  xa_wdata,
  input  logic [7:0][63:0]  xa_rdata,
  // external B banks, used when EXT_MEM = 1
  output logic [7:0]        xb_en,
  output logic [7:0]        xb_we,
  output logic [7:0][5:0]   xb_addr,
  output logic [7:0][63:0]  xb_wdata,
  output logic [7:0][63:0]  xb_wmask,
  input  logic [7:0][63:0]  xb_rdata,
  input  logic         clk,
  input  logic         rst_n,
  input  logic         start,
  input  logic [2:0]   set,
  output logic         idle,
  input  logic         hin_valid,
  output logic         hin_ready,
  input  logic [79:0]  hin_data,
  output logic         done,
  output logic [511:0] m_out,
  output logic         ev_r1_fallback
);
  localparam logic [1:0] T_R0 = 2'd0, T_R1 = 2'd1, T_REP = 2'd2, T_T1 = 2'd3;

  // ------------------------------------------------------------------ set constants
  typedef enum logic [1:0] {S_IDLE, S_LOAD, S_RUN, S_FIN} st_t;
  st_t        st;
  logic [2:0] set_r;
  logic [3:0] n_r;        // log2 N
  logic [9:0] nhalf_m1;   // N/2 - 1
  logic [6:0] nbeat_m1;   // N/8 - 1
  logic [5:0] hbeat;      // N/16 (beats per half)
  logic [3:0] wch;        // channel words per half per bank
  logic [5:0] chbase;     // channel area base in B banks
  logic       star;
  logic [9:0] qv, offv;
  always_comb begin
    case (set_r)
      3'd0, 3'd1: begin n_r = 4'd8;  nhalf_m1 = 10'd127; nbeat_m1 = 7'd31;  hbeat = 6'd16; wch = 4'd3;  chbase = 6'd10; end
      3'd2:       begin n_r = 4'd9;  nhalf_m1 = 10'd255; nbeat_m1 = 7'd63;  hbeat = 6'd32; wch = 4'd6;  chbase = 6'd21; end
      default:    begin n_r = 4'd10; nhalf_m1 = 10'd511; nbeat_m1 = 7'd127; hbeat = 6'd0;  wch = 4'd11; chbase = 6'd42; end
    endcase
    star = (set_r == 3'd4);
    qv   = star ? 10'd769 : 10'd257;
    offv = star ? 10'd191 : 10'd63;    // RATIO - 1 - half_2
  end

  // base address (within its bank group) of SRAM layer l (3 <= l <= n-1); A: (n-1-l) even, B: odd
  function automatic logic [6:0] lbase(input logic [3:0] n, input logic [3:0] l);
    logic [3:0] d;
    d = n - 4'd1 - l;
    case (n)
      4'd10: case (d) 4'd0: lbase = 7'd0; 4'd1: lbase = 7'd0; 4'd2: lbase = 7'd64; 4'd3: lbase = 7'd32;
                       4'd4: lbase = 7'd80; 4'd5: lbase = 7'd40; default: lbase = 7'd84; endcase
      4'd9:  case (d) 4'd0: lbase = 7'd0; 4'd1: lbase = 7'd0; 4'd2: lbase = 7'd32; 4'd3: lbase = 7'd16;
                       4'd4: lbase = 7'd40; default: lbase = 7'd20; endcase
      default: case (d) 4'd0: lbase = 7'd0; 4'd1: lbase = 7'd0; 4'd2: lbase = 7'd16; 4'd3: lbase = 7'd8;
                       default: lbase = 7'd20; endcase
    endcase
  endfunction
  function automatic logic grp_a(input logic [3:0] n, input logic [3:0] l);
    logic [3:0] d;
    d = n - 4'd1 - l;
    grp_a = ~d[0];
  endfunction
  function automatic logic [3:0] tz10(input logic [10:0] x);
    tz10 = 4'd10;
    for (int i = 10; i >= 0; i--) if (x[i]) tz10 = i[3:0];
  endfunction

  // ------------------------------------------------------------------ SRAM banks
  logic        a_en [8], a_we [8];
  logic [6:0]  a_addr [8];
  logic [63:0] a_wdata [8], a_rdata [8];
  logic        b_en [8], b_we [8];
  logic [5:0]  b_addr [8];
  logic [63:0] b_wdata [8], b_wmask [8], b_rdata [8];
  for (genvar i = 0; i < 8; i++) begin : g_bank
    assign xa_en[i] = a_en[i]; assign xa_we[i] = a_we[i]; assign xa_addr[i] = a_addr[i];
    assign xa_wdata[i] = a_wdata[i];
    if (EXT_A) begin : g_exta
      assign a_rdata[i] = xa_rdata[i];
    end else begin : g_inta
      sram_1rw #(.DEPTH(128), .WIDTH(64)) u_a (.clk(clk), .en(a_en[i]), .we(a_we[i]), .addr(a_addr[i]),
        .wdata(a_wdata[i]), .wmask({64{1'b1}}), .rdata(a_rdata[i]));
    end
    assign xb_en[i] = b_en[i]; assign xb_we[i] = b_we[i]; assign xb_addr[i] = b_addr[i];
    assign xb_wdata[i] = b_wdata[i]; assign xb_wmask[i] = b_wmask[i];
    if (EXT_MEM) begin : g_ext
      assign b_rdata[i] = xb_rdata[i];
    end else begin : g_int
      sram_1rw #(.DEPTH(64), .WIDTH(64)) u_b (.clk(clk), .en(b_en[i]), .we(b_we[i]), .addr(b_addr[i]),
        .wdata(b_wdata[i]), .wmask(b_wmask[i]), .rdata(b_rdata[i]));
    end
  end

  // ------------------------------------------------------------------ node schedule ROM
  logic [7:0] ptr, rom_ptr, nn;
  logic [2:0] rom_lg;
  logic [1:0] rom_typ;
  polar_node_rom u_nrom (.set(set_r), .ptr(rom_ptr), .lg(rom_lg), .typ(rom_typ), .nn(nn));

  // ------------------------------------------------------------------ input load
  logic [6:0] lbeat;
  logic       ld_fire;
  logic       ld_half;
  logic [5:0] ld_bb;
  logic [3:0] ld_word;
  logic [2:0] ld_slot;
  logic [9:0] ld_idx [8];
  assign hin_ready = (st == S_LOAD);
  assign ld_fire   = hin_valid && hin_ready;
  always_comb begin
    ld_half = (n_r == 4'd10) ? lbeat[6] : (n_r == 4'd9) ? lbeat[5] : lbeat[4];
    ld_bb   = (n_r == 4'd10) ? lbeat[5:0] : (n_r == 4'd9) ? {1'b0, lbeat[4:0]} : {2'b0, lbeat[3:0]};
    ld_word = ld_bb / 6;
    ld_slot = ld_bb - ld_word * 6;
    for (int j = 0; j < 8; j++) begin
      logic [10:0] t;
      t = {1'b0, hin_data[10*j +: 10]} + {1'b0, offv};
      ld_idx[j] = (t >= {1'b0, qv}) ? (t - {1'b0, qv}) : t;
    end
  end

  // ------------------------------------------------------------------ controller state
  typedef enum logic [1:0] {PH_NODE, PH_OP, PH_WAIT, PH_END} ph_t;
  ph_t         ph;
  logic [9:0]  nd_s;
  logic [2:0]  nd_red;
  logic [1:0]  nd_typ;
  logic        nd_fonly;
  logic        grp_act;
  logic [9:0]  grp_s0;
  logic [10:0] grp_end;
  logic [3:0]  op_l;
  logic        op_g;
  logic [8:0]  op_c;
  logic [2:0]  busy;
  logic [2:0]  xr_cnt;

  // current op
  logic [3:0] cur_l;
  logic       cur_g, cur_ch, cur_reg, cur_first, cur_last, cur_node;
  logic [8:0] cur_c, cur_last_c;
  logic [2:0] cur_d;
  logic       issue;
  // PE-loop pipeline register: PE output -> q_* -> SRAM write; SRAM-layer read/write turnaround 2 -> 3
  logic        q_v, q_grpa, q_h; logic [6:0] q_addr; logic [3:0] q_act; logic [63:0] q_wd [4];
  always_comb begin
    if (ph == PH_NODE) begin
      cur_c = '0;
      if (nd_fonly)          begin cur_l = {1'b0, nd_red}; cur_g = 1'b0; end
      else if (nd_s == '0)   begin cur_l = n_r - 4'd1;     cur_g = 1'b0; end
      else                   begin cur_l = tz10({1'b0, nd_s}); cur_g = 1'b1; end
    end else begin
      cur_l = op_l; cur_g = op_g; cur_c = op_c;
    end
    cur_ch     = (cur_l == n_r - 4'd1);
    cur_reg    = (cur_l <= 4'd1);
    cur_d      = cur_ch ? 3'd4 : 3'd1;   // PE cycle = issue + cur_d
    cur_last_c = cur_ch ? nhalf_m1[8:0] : ((cur_l >= 4'd2) ? ((9'd1 << (cur_l - 4'd2)) - 9'd1) : 9'd0);
    cur_first  = (cur_c == '0);
    cur_last   = (cur_c == cur_last_c);
    cur_node   = (cur_l == {1'b0, nd_red});
    // a new op may start when the previous op's results are written: SRAM sources need all writes done,
    // register sources only need the previous PE cycle to be the current one (written at its end)
    issue = (st == S_RUN) && (ph == PH_NODE || ph == PH_OP) &&
            (!cur_first || ((cur_reg ? (busy <= 3'd1) : (busy == 3'd0 && !(q_v && (cur_ch ? !q_grpa : (q_grpa == grp_a(n_r, cur_l + 4'd1)))))) && (!cur_g || xr_cnt <= cur_d)));
  end

  // issue-time decode of everything the PE stage needs (registered into the tags below)
  logic       iw_sram, iw_grpa, iw_h, iw_r2, iw_r1, iw_psw, iw_sela, iw_selb, iw_selr2;
  logic [6:0] iw_addr;
  logic [3:0] iw_act;
  logic [8:0] iw_c;
  always_comb begin
    logic [8:0] lo_mask;
    iw_c    = cur_ch ? {2'b0, cur_c[8:2]} : cur_c;       // chunk of 4 outputs
    lo_mask = (9'd1 << (cur_l - 4'd3)) - 9'd1;
    iw_sram = (cur_l >= 4'd3);
    iw_grpa = grp_a(n_r, cur_l);
    iw_h    = |(iw_c & ~lo_mask);
    iw_addr = lbase(n_r, cur_l) + 7'(iw_c & lo_mask);
    iw_r2   = (cur_l == 4'd2);
    iw_r1   = (cur_l == 4'd1);
    iw_psw  = cur_g && (cur_l <= n_r - 4'd2);
    iw_sela = !cur_reg && grp_a(n_r, cur_l + 4'd1);
    iw_selb = !cur_reg && !grp_a(n_r, cur_l + 4'd1);
    iw_selr2 = (cur_l == 4'd1);
    if (cur_ch)               iw_act = 4'b0001 << cur_c[1:0];
    else if (cur_l >= 4'd2)   iw_act = 4'b1111;
    else if (cur_l == 4'd1)   iw_act = 4'b0011;
    else                      iw_act = 4'b0001;
  end

  // ------------------------------------------------------------------ pipeline tags
  // SRAM- or register-source chunk: PE one cycle after issue
  logic       t1_v, t1_g, t1_node, t1_first, t1_last;
  logic [3:0] t1_l;
  logic [8:0] t1_c;
  logic [1:0] t1_typ;
  logic [2:0] t1_red;
  logic       t1_sram, t1_grpa, t1_h, t1_r2, t1_r1, t1_psw, t1_sela, t1_selb, t1_selr2;
  logic [6:0] t1_addr;
  logic [3:0] t1_act;
  // channel ops: c1 (rdata, fold) -> c2 (folded indices) -> c3 (ROM words) -> c4 (operands) -> PE
  logic       c1_v, c1_g, c2_v, c2_g, c3_v, c3_g, c4_v, c4_g;
  logic [8:0] c1_k, c2_k, c3_k, c4_k;
  logic       c1_h, c2_h, c3_h, c4_h;
  logic [6:0] c1_addr, c2_addr, c3_addr, c4_addr;
  logic [2:0] c1_slot;
  logic [8:0] c2_fa, c2_fb;
  logic       c2_na, c2_nb, c3_na, c3_nb, c4_sa, c4_sb;
  logic [54:0] c3_ma, c3_mb, c4_ma, c4_mb;
  logic [3:0]  c3_da, c3_db;

  // channel read address for the current op
  logic [5:0] ch_bi;
  logic [3:0] ch_word;
  logic [2:0] ch_slot, ch_j8;
  always_comb begin
    ch_bi   = cur_c[8:3];
    ch_word = ch_bi / 6;
    ch_slot = ch_bi - ch_word * 6;
    ch_j8   = cur_c[2:0];
  end

  // ------------------------------------------------------------------ PE stage
  // PE-stage control: only registered tags (t1 for SRAM/register sources, c4 for channel ops; never both)
  logic       pe_v, pe_g, pe_node, pe_first, pe_last, pe_chs;
  logic [3:0] pe_l;
  logic [8:0] pe_c;
  logic [1:0] pe_typ;
  logic [2:0] pe_red;
  logic [3:0] pe_act;
  logic       pw_sram, pw_grpa, pw_h;
  logic [6:0] pw_addr;
  always_comb begin
    pe_chs  = c4_v;
    pe_v    = t1_v || c4_v;
    pe_g = 1'b0; pe_l = '0; pe_c = '0; pe_node = 1'b0; pe_first = 1'b0; pe_last = 1'b0; pe_typ = '0; pe_red = '0;
    pe_act = '0; pw_sram = 1'b0; pw_grpa = 1'b0; pw_h = 1'b0; pw_addr = '0;
    if (t1_v) begin
      pe_g = t1_g; pe_l = t1_l; pe_c = t1_c; pe_node = t1_node; pe_first = t1_first; pe_last = t1_last;
      pe_typ = t1_typ; pe_red = t1_red; pe_act = t1_act;
      pw_sram = t1_sram; pw_grpa = t1_grpa; pw_h = t1_h; pw_addr = t1_addr;
    end else if (c4_v) begin
      pe_g = c4_g; pe_l = n_r - 4'd1; pe_c = {2'b0, c4_k[8:2]}; pe_act = 4'b0001 << c4_k[1:0];
      pw_sram = 1'b1; pw_grpa = 1'b1; pw_h = c4_h; pw_addr = c4_addr;
    end
  end

  // register layers 1..2 (layer 0 is never a source: its value only feeds the node decision)
  logic [63:0] r2 [4];
  logic [63:0] r1 [2];

  // partial sums: ps[l] (2^l bits) at ps_f[2^l-1 +: 2^l], l = 0..8
  logic [510:0] ps_f;
  logic [63:0]  x_last;
  logic [2:0]   red_last;
  logic [3:0]   ps_bit;
  always_comb begin
    for (int j = 0; j < 4; j++) begin
      logic [10:0] k;
      logic        b;
      k = {pe_c, j[1:0]};
      b = x_last[k[5:0] & ((6'd1 << red_last) - 6'd1)];
      for (int l = 0; l <= 8; l++) begin
        if (l >= red_last && l < pe_l && !k[l])
          b = b ^ ps_f[(1 << l) - 1 + (k & ((1 << l) - 1))];
      end
      ps_bit[j] = b;
    end
  end

  // PE operands and instances
  logic        pa_s [4], pb_s [4], po_s [4];
  logic [62:0] pa_m [4], pb_m [4], po_m [4];
  for (genvar j = 0; j < 4; j++) begin : g_pe
    always_comb begin
      logic [63:0] wa, wb;
      if (c4_v)          begin wa = {c4_sa, 8'd0, c4_ma}; wb = {c4_sb, 8'd0, c4_mb}; end
      else if (t1_sela)  begin wa = a_rdata[j];         wb = a_rdata[j + 4]; end
      else if (t1_selb)  begin wa = b_rdata[j];         wb = b_rdata[j + 4]; end
      else if (j >= 2)   begin wa = b_rdata[j];         wb = b_rdata[j + 4]; end  // layers 1/2 feed PEs 0/1 only
      else if (t1_selr2 || j == 1) begin wa = r2[j & 1]; wb = r2[(j & 1) + 2]; end    // layer 1 feeds PE 0 only
      else               begin wa = r1[0];              wb = r1[1]; end
      pa_s[j] = wa[63]; pa_m[j] = wa[62:0];
      pb_s[j] = wb[63]; pb_m[j] = wb[62:0];
    end
    polar_pe u_pe (.g(pe_g), .u(ps_bit[j]), .sa(pa_s[j]), .ma(pa_m[j]), .sb(pb_s[j]), .mb(pb_m[j]),
                   .so(po_s[j]), .mo(po_m[j]));
  end


  // ------------------------------------------------------------------ SRAM port muxing
  logic       rd_sram, rd_grpa;
  logic [6:0] rd_addr;
  always_comb begin
    rd_sram = issue && !cur_ch && !cur_reg;
    rd_grpa = grp_a(n_r, cur_l + 4'd1);
    rd_addr = lbase(n_r, cur_l + 4'd1) + 7'(cur_c);
  end
  always_comb begin
    for (int i = 0; i < 8; i++) begin
      a_en[i] = 1'b0; a_we[i] = 1'b0; a_addr[i] = '0; a_wdata[i] = q_wd[i & 3];
      b_en[i] = 1'b0; b_we[i] = 1'b0; b_addr[i] = '0; b_wdata[i] = q_wd[i & 3];
      b_wmask[i] = {64{1'b1}};
      // reads of the source layer
      if (rd_sram) begin
        if (rd_grpa) begin a_en[i] = 1'b1; a_addr[i] = rd_addr; end
        else         begin b_en[i] = 1'b1; b_addr[i] = rd_addr[5:0]; end
      end
      // channel index reads
      if (issue && cur_ch) begin
        if (i == ch_j8)              begin b_en[i] = 1'b1; b_addr[i] = chbase + 6'(ch_word); end
        if (i == (ch_j8 ^ 3'd4))     begin b_en[i] = 1'b1; b_addr[i] = chbase + 6'(wch) + 6'(ch_word); end
      end
      // PE result writes
      if (q_v && q_act[i & 3] && ((i >> 2) == q_h)) begin
        a_wdata[i] = q_wd[i & 3]; b_wdata[i] = q_wd[i & 3];
        if (q_grpa) begin a_en[i] = 1'b1; a_we[i] = 1'b1; a_addr[i] = q_addr; end
        else        begin b_en[i] = 1'b1; b_we[i] = 1'b1; b_addr[i] = q_addr[5:0]; end
      end
      // channel index loading
      if (ld_fire) begin
        b_en[i] = 1'b1; b_we[i] = 1'b1;
        b_addr[i]  = chbase + (ld_half ? 6'(wch) : 6'd0) + 6'(ld_word);
        b_wdata[i] = {4'd0, {6{ld_idx[i ^ (ld_half ? 4 : 0)]}}};   // slot chosen by the bit mask
        b_wmask[i] = 64'h3ff << (10 * ld_slot);
      end
    end
  end

  // ------------------------------------------------------------------ channel LLR lookups
  // c1: select the two 10-bit table indices and fold them: f = idx or q-1-idx, neg = idx > (q-1)/2
  logic [9:0]  c1_ia, c1_ib, qm1, hq;
  logic        c1_na, c1_nb;
  logic [8:0]  c1_fa, c1_fb;
  logic [54:0] rom_ma, rom_mb;
  logic [3:0]  rom_da, rom_db;
  always_comb begin
    logic [63:0] wa, wb;
    qm1 = qv - 10'd1;
    hq  = star ? 10'd384 : 10'd128;
    wa = b_rdata[c1_k[2:0]];
    wb = b_rdata[c1_k[2:0] ^ 3'd4];
    c1_ia = wa[10 * c1_slot +: 10];
    c1_ib = wb[10 * c1_slot +: 10];
    c1_na = c1_ia > hq;
    c1_nb = c1_ib > hq;
    c1_fa = c1_na ? 9'(qm1 - c1_ia) : c1_ia[8:0];
    c1_fb = c1_nb ? 9'(qm1 - c1_ib) : c1_ib[8:0];
  end
  polar_llr_rom u_rom_a (.set(set_r), .f(c2_fa), .mag(rom_ma), .corr(rom_da));
  polar_llr_rom u_rom_b (.set(set_r), .f(c2_fb), .mag(rom_mb), .corr(rom_db));

  // ------------------------------------------------------------------ node decision pipeline
  logic        n1_v, n1_first, n1_last;
  logic [3:0]  n1_c;
  logic [1:0]  n1_typ;
  logic [2:0]  n1_red;
  logic [3:0]  n1_act;
  logic        n1_s [4];
  logic [62:0] n1_m [4];
  logic        n2_v;
  logic [1:0]  n2_typ;
  logic [2:0]  n2_red;
  logic [63:0] acc_e, acc_o, x_acc;
  logic        zero_acc;
  // N1 combinational
  // signed value v = s ? -m : m = (m ^ {64{s}}) + s  (inactive lanes contribute 0)
  logic [63:0] n1_x [4];
  logic [3:0]  n1_z, n1_hd, n1_neg;
  logic [63:0] acc_e_n, acc_o_n;
  always_comb begin
    for (int j = 0; j < 4; j++) begin
      n1_z[j]   = n1_act[j] && (n1_m[j] == '0);
      n1_hd[j]  = n1_s[j] && (n1_m[j] != '0);
      n1_neg[j] = n1_act[j] && n1_s[j];
      n1_x[j]   = n1_act[j] ? ({1'b0, n1_m[j]} ^ {64{n1_s[j]}}) : 64'd0;
    end
    // one 3:2 carry-save level + one carry-propagate adder per accumulator; the two "+1"s of the negated lanes
    // enter as the free carry LSB and as the adder carry-in
    begin
      logic [63:0] p, t, cs, ct;
      p  = n1_first ? 64'd0 : acc_e;
      t  = n1_first ? 64'd0 : acc_o;
      cs = ((p & n1_x[0]) | (p & n1_x[2]) | (n1_x[0] & n1_x[2]));
      ct = ((t & n1_x[1]) | (t & n1_x[3]) | (n1_x[1] & n1_x[3]));
      acc_e_n = (p ^ n1_x[0] ^ n1_x[2]) + {cs[62:0], n1_neg[0]} + 64'(n1_neg[2]);
      acc_o_n = (t ^ n1_x[1] ^ n1_x[3]) + {ct[62:0], n1_neg[1]} + 64'(n1_neg[3]);
    end
  end
  // N2 combinational: decisions
  logic        rep_bit, be, bo, split, dec_ok;
  logic [63:0] rep_sum;
  logic [31:0] enc;
  logic [5:0]  ins_n;
  logic [31:0] ins;
  logic [63:0] x_new;
  always_comb begin
    rep_sum = acc_e + acc_o;
    rep_bit = rep_sum[63];
    be = acc_e[63];
    bo = acc_o[63];
    split  = n2_v && (n2_typ == T_R1) && zero_acc && (n2_red != 3'd0);
    dec_ok = n2_v && !split;
    // u = x G_M for the R1 node
    enc = x_acc[31:0];
    for (int sz = 1; sz < 32; sz = sz * 2)
      if (sz < (1 << n2_red))
        for (int b0 = 0; b0 < 32; b0 += 2 * sz)
          for (int o = 0; o < sz; o++) enc[b0 + o] = enc[b0 + o] ^ enc[b0 + o + sz];
    case (n2_typ)
      T_R0:    begin ins_n = 6'd0; ins = '0;                         x_new = '0; end
      T_REP:   begin ins_n = 6'd1; ins = {31'd0, rep_bit};           x_new = {64{rep_bit}}; end
      T_T1:    begin ins_n = 6'd2; ins = {30'd0, bo, be ^ bo};       x_new = {32{bo, be}}; end
      default: begin ins_n = 6'd1 << n2_red; ins = enc;              x_new = x_acc; end
    endcase
  end

  // ------------------------------------------------------------------ sequential: datapath
  always_ff @(posedge clk or negedge rst_n) if (!rst_n) q_v <= 1'b0; else q_v <= pw_sram;
  always_ff @(posedge clk) begin
    q_grpa <= pw_grpa; q_h <= pw_h; q_addr <= pw_addr; q_act <= pe_act;
    for (int j = 0; j < 4; j++) q_wd[j] <= {po_s[j], po_m[j]};
    // SRAM-source tag
    t1_g <= cur_g; t1_l <= cur_l; t1_c <= cur_c; t1_node <= cur_node; t1_first <= cur_first; t1_last <= cur_last;
    t1_typ <= nd_typ; t1_red <= nd_red;
    t1_sram <= iw_sram; t1_grpa <= iw_grpa; t1_h <= iw_h; t1_addr <= iw_addr; t1_act <= iw_act;
    t1_r2 <= iw_r2; t1_r1 <= iw_r1; t1_psw <= iw_psw;
    t1_sela <= iw_sela; t1_selb <= iw_selb; t1_selr2 <= iw_selr2;
    c1_h <= iw_h; c1_addr <= iw_addr; c2_h <= c1_h; c2_addr <= c1_addr;
    c3_h <= c2_h; c3_addr <= c2_addr; c4_h <= c3_h; c4_addr <= c3_addr;
    // channel pipeline
    c1_k <= cur_c; c1_g <= cur_g; c1_slot <= ch_slot;
    c2_k <= c1_k; c2_g <= c1_g; c2_fa <= c1_fa; c2_fb <= c1_fb; c2_na <= c1_na; c2_nb <= c1_nb;
    c3_k <= c2_k; c3_g <= c2_g; c3_ma <= rom_ma; c3_mb <= rom_mb; c3_na <= c2_na; c3_nb <= c2_nb;
    c3_da <= c2_na ? rom_da : 4'd0; c3_db <= c2_nb ? rom_db : 4'd0;
    c4_k <= c3_k; c4_g <= c3_g; c4_sa <= c3_na; c4_sb <= c3_nb;
    c4_ma <= c3_ma - {{51{c3_da[3]}}, c3_da};
    c4_mb <= c3_mb - {{51{c3_db[3]}}, c3_db};
    // register layers
    if (t1_v && t1_r2) for (int j = 0; j < 4; j++) r2[j] <= {po_s[j], po_m[j]};
    if (t1_v && t1_r1) for (int j = 0; j < 2; j++) r1[j] <= {po_s[j], po_m[j]};
    // partial sums of the g pass at layer t <= n-2 (ps[n-1] is never needed)
    if (t1_v && t1_psw) begin
      for (int l = 0; l <= 8; l++) begin
        if (pe_l == l) begin
          if (l >= 2) begin
            for (int j = 0; j < 4; j++) ps_f[(1 << l) - 1 + 4 * (pe_c & ((1 << (l - 2)) - 1)) + j] <= ps_bit[j];
          end else begin
            for (int j = 0; j < (1 << l); j++) ps_f[(1 << l) - 1 + j] <= ps_bit[j];
          end
        end
      end
    end
    // N1
    n1_first <= pe_first; n1_last <= pe_last; n1_c <= pe_c[3:0]; n1_typ <= pe_typ; n1_red <= pe_red;
    n1_act   <= pe_act;
    for (int j = 0; j < 4; j++) begin n1_s[j] <= po_s[j]; n1_m[j] <= po_m[j]; end
    if (n1_v) begin
      acc_e <= acc_e_n;
      acc_o <= acc_o_n;
      zero_acc <= (n1_first ? 1'b0 : zero_acc) | (|n1_z);
      for (int j = 0; j < 4; j++) if (n1_act[j]) x_acc[{n1_c, j[1:0]}] <= n1_hd[j];
    end
    n2_typ <= n1_typ; n2_red <= n1_red;
    // N2: decisions
    if (dec_ok) begin
      x_last   <= x_new;
      red_last <= n2_red;
    end
  end

  // m_out shift register (message bits enter at the top, oldest bit ends at bit 0 after alignment)
  always_ff @(posedge clk) begin
    if (st == S_FIN) begin
      case (set_r)
        3'd0, 3'd1: m_out <= m_out >> 384;
        3'd2:       m_out <= m_out >> 256;
        default:    m_out <= m_out;
      endcase
    end else if (dec_ok) begin
      case (ins_n)
        6'd1:  m_out <= {ins[0],    m_out[511:1]};
        6'd2:  m_out <= {ins[1:0],  m_out[511:2]};
        6'd4:  m_out <= {ins[3:0],  m_out[511:4]};
        6'd8:  m_out <= {ins[7:0],  m_out[511:8]};
        6'd16: m_out <= {ins[15:0], m_out[511:16]};
        6'd32: m_out <= {ins[31:0], m_out[511:32]};
        default: ;
      endcase
    end
  end

  // ------------------------------------------------------------------ sequential: control
  // next node after the current one (s advances by its size)
  logic [10:0] s2;
  logic        adv_grp;
  logic [3:0]  adv_red_grp;
  always_comb begin
    s2          = {1'b0, nd_s} + (11'd1 << nd_red);
    adv_grp     = grp_act && (s2 != grp_end);
    adv_red_grp = tz10(s2 - {1'b0, grp_s0});
    rom_ptr     = (st == S_RUN) ? ptr + 8'd1 : 8'd0;
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st <= S_IDLE; set_r <= '0; done <= 1'b0; ev_r1_fallback <= 1'b0;
      lbeat <= '0; ph <= PH_NODE; ptr <= '0;
      nd_s <= '0; nd_red <= '0; nd_typ <= '0; nd_fonly <= 1'b0; grp_act <= 1'b0; grp_s0 <= '0; grp_end <= '0;
      op_l <= '0; op_g <= 1'b0; op_c <= '0; busy <= '0; xr_cnt <= '0;
      t1_v <= 1'b0; c1_v <= 1'b0; c2_v <= 1'b0; c3_v <= 1'b0; c4_v <= 1'b0; n1_v <= 1'b0; n2_v <= 1'b0;
    end else begin
      done <= 1'b0;
      ev_r1_fallback <= split;
      t1_v <= issue && !cur_ch;
      c1_v <= issue && cur_ch;
      c2_v <= c1_v;
      c3_v <= c2_v;
      c4_v <= c3_v;
      n1_v <= pe_v && pe_node;
      n2_v <= n1_v && n1_last;
      busy   <= issue ? cur_d : ((busy != 3'd0) ? busy - 3'd1 : 3'd0);
      xr_cnt <= (xr_cnt != 3'd0) ? xr_cnt - 3'd1 : 3'd0;
      case (st)
        S_IDLE: if (start) begin
          set_r <= set; st <= S_LOAD; lbeat <= '0;
        end
        S_LOAD: if (ld_fire) begin
          lbeat <= lbeat + 7'd1;
          if (lbeat == nbeat_m1) begin
            st <= S_RUN; ph <= PH_NODE; ptr <= '0;
            nd_s <= '0; nd_red <= rom_lg; nd_typ <= rom_typ; nd_fonly <= 1'b0; grp_act <= 1'b0;
            busy <= '0; xr_cnt <= '0;
          end
        end
        S_RUN: begin
          // ---- op issue bookkeeping
          if (issue) begin
            if (!cur_last) begin
              op_l <= cur_l; op_g <= cur_g; op_c <= cur_c + 9'd1; ph <= PH_OP;
            end else if (!cur_node) begin
              op_l <= cur_l - 4'd1; op_g <= 1'b0; op_c <= '0; ph <= PH_OP;
            end else begin
              xr_cnt <= cur_d + 3'd2;
              if (nd_typ == T_R1) ph <= PH_WAIT;
              else begin
                // advance immediately (decision is pipelined; x_last readiness is tracked by xr_cnt)
                if (adv_grp) begin
                  nd_s <= s2[9:0]; nd_red <= adv_red_grp[2:0]; nd_typ <= T_R1; nd_fonly <= 1'b0; ph <= PH_NODE;
                end else if (ptr + 8'd1 == nn) begin
                  ph <= PH_END;
                end else begin
                  grp_act <= 1'b0; ptr <= ptr + 8'd1;
                  nd_s <= s2[9:0]; nd_red <= rom_lg; nd_typ <= rom_typ; nd_fonly <= 1'b0; ph <= PH_NODE;
                end
              end
            end
          end
          // ---- R1 node decision
          if (ph == PH_WAIT && n2_v) begin
            if (split) begin
              if (!grp_act) begin grp_act <= 1'b1; grp_s0 <= nd_s; grp_end <= s2; end
              nd_red <= nd_red - 3'd1; nd_fonly <= 1'b1; ph <= PH_NODE;
            end else if (adv_grp) begin
              nd_s <= s2[9:0]; nd_red <= adv_red_grp[2:0]; nd_typ <= T_R1; nd_fonly <= 1'b0; ph <= PH_NODE;
            end else if (ptr + 8'd1 == nn) begin
              st <= S_FIN;
            end else begin
              grp_act <= 1'b0; ptr <= ptr + 8'd1;
              nd_s <= s2[9:0]; nd_red <= rom_lg; nd_typ <= rom_typ; nd_fonly <= 1'b0; ph <= PH_NODE;
            end
          end
          if (ph == PH_END && n2_v) st <= S_FIN;
        end
        S_FIN: begin
          st <= S_IDLE; done <= 1'b1;
        end
        default: st <= S_IDLE;
      endcase
    end
  end
  assign idle = (st == S_IDLE);

`ifndef SYNTHESIS
  // bank conflict checks
  always_ff @(posedge clk) if (rst_n && st == S_RUN) begin
    if (rd_sram && q_v && (rd_grpa == q_grpa)) $error("polar_dec: read/write group conflict");
    if (issue && cur_ch && q_v && !q_grpa) $error("polar_dec: channel read vs B write conflict");
    if (t1_v && c4_v) $error("polar_dec: PE stage collision");
  end
`endif
endmodule
