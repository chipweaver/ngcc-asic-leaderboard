`timescale 1ns/1ps
// Scloud+ KEM accelerator top (Scloudplus-128/192/256 x SHAKE, selected at runtime).
// Boundary: see the specification top-io.json.
module scloud_kem_top (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        cmd_valid,
    output wire        cmd_ready,
    input  wire [1:0]  cmd_op,
    input  wire [2:0]  cmd_level,
    input  wire [1:0]  cmd_family,
    output reg         busy,
    output reg         done,
    output reg         result_valid,
    output reg         cmd_err,
    input  wire        rnd_valid,
    output wire        rnd_ready,
    input  wire [63:0] rnd_data,
    input  wire        host_en,
    input  wire        host_we,
    input  wire        host_sel,
    input  wire [12:0] host_addr,
    input  wire [63:0] host_wdata,
    output wire [63:0] host_rdata
);
  assign cmd_ready = !busy;
  wire accept  = cmd_valid && !busy;
  wire illegal = (cmd_op == 2'd3) || (cmd_level > 3'd2) || (cmd_family != 2'd1);

  // ---------------- core ----------------
  reg         core_go;
  reg  [1:0]  r_op; reg [2:0] r_lvl;
  wire        core_fin;
  wire        ck_en, ck_we; wire [1:0] ck_hwe; wire [11:0] ck_a; wire [127:0] ck_d;
  wire [15:0] cc_en, cc_we; wire [127:0] cc_a; wire [2047:0] cc_d;
  wire [127:0] key_q; wire [2047:0] ct_q;
  wire        core_rnd_ready;
  scl_core u_core (.clk(clk), .rst_n(rst_n), .go(core_go), .op(r_op), .lvl(r_lvl), .fin(core_fin),
    .rnd_ready(core_rnd_ready), .rnd_valid(rnd_valid), .rnd_data(rnd_data),
    .k_en(ck_en), .k_we(ck_we), .k_hwe(ck_hwe), .k_addr(ck_a), .k_wdata(ck_d), .k_rdata(key_q),
    .c_en(cc_en), .c_we(cc_we), .c_addr(cc_a), .c_wdata(cc_d), .c_rdata(ct_q));
  assign rnd_ready = core_rnd_ready && busy;

  // ---------------- control / status ----------------
  reg rej_pend;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      busy <= 1'b0; done <= 1'b0; result_valid <= 1'b0; cmd_err <= 1'b0; core_go <= 1'b0; rej_pend <= 1'b0;
      r_op <= 2'd0; r_lvl <= 3'd0;
    end else begin
      done <= 1'b0; core_go <= 1'b0;
      if (accept) begin
        busy <= 1'b1; result_valid <= 1'b0; cmd_err <= 1'b0;
        r_op <= cmd_op; r_lvl <= cmd_level;
        if (illegal) rej_pend <= 1'b1; else core_go <= 1'b1;
      end else if (busy && rej_pend) begin
        rej_pend <= 1'b0; busy <= 1'b0; done <= 1'b1; cmd_err <= 1'b1;
      end else if (busy && core_fin) begin
        busy <= 1'b0; done <= 1'b1; result_valid <= 1'b1;
      end
    end
  end

  // ---------------- memories with host access while idle ----------------
  wire        h_k  = !busy && host_en && !host_sel;
  wire        h_c  = !busy && host_en && host_sel;
  wire [3:0]  h_bk = host_addr[12:9];
  wire [7:0]  h_wa = host_addr[8:1];
  wire        h_hf = host_addr[0];
  // KEY: host 64-bit word w = macro word w>>1, half w&1
  scl_sram_key u_key (.clk(clk), .en(busy ? ck_en : h_k), .we(busy ? ck_we : host_we),
                      .hwe(busy ? ck_hwe : (h_hf ? 2'b10 : 2'b01)), .addr(busy ? ck_a : host_addr[12:1]),
                      .wdata(busy ? ck_d : {host_wdata, host_wdata}), .rdata(key_q));
  // CT banks: the host writes one 64-bit half of a 128-bit word (half write enables)
  genvar gb;
  generate
    for (gb = 0; gb < 16; gb = gb + 1) begin : g_ct
      wire hsel = h_c && (h_bk == gb);
      wire         m_en  = busy ? cc_en[gb] : hsel;
      wire         m_we  = busy ? cc_we[gb] : host_we;
      wire [1:0]   m_hwe = busy ? 2'b11 : (h_hf ? 2'b10 : 2'b01);
      wire [7:0]   m_a   = busy ? cc_a[8*gb +: 8] : h_wa;
      wire [127:0] m_d   = busy ? cc_d[128*gb +: 128] : {host_wdata, host_wdata};
      if (gb < 12) begin : g_l
        scl_sram_ct u_ct (.clk(clk), .en(m_en), .we(m_we), .hwe(m_hwe), .addr(m_a), .wdata(m_d), .rdata(ct_q[128*gb +: 128]));
      end else begin : g_s
        scl_sram_cts u_ct (.clk(clk), .en(m_en), .we(m_we), .hwe(m_hwe), .addr(m_a), .wdata(m_d), .rdata(ct_q[128*gb +: 128]));
      end
    end
  endgenerate
  reg        hr_sel; reg [3:0] hr_bk; reg hr_hf;
  always @(posedge clk) if (!busy && host_en && !host_we) begin hr_sel <= host_sel; hr_bk <= h_bk; hr_hf <= h_hf; end
  wire [127:0] hr_ct = ct_q[128*hr_bk +: 128];
  wire [63:0]  hr_live = hr_sel ? (hr_hf ? hr_ct[127:64] : hr_ct[63:0]) : (hr_hf ? key_q[127:64] : key_q[63:0]);
  // the read word is shown in the cycle after the read edge and held until the next host read
  // (core accesses during a command change the macro outputs)
  reg          hr_pend;
  reg  [63:0]  hr_hold;
  always @(posedge clk or negedge rst_n)
    if (!rst_n) hr_pend <= 1'b0; else hr_pend <= !busy && host_en && !host_we;
  always @(posedge clk) if (hr_pend) hr_hold <= hr_live;
  assign host_rdata = hr_pend ? hr_live : hr_hold;
endmodule
