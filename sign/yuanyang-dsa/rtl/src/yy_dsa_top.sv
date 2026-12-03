`timescale 1ns/1ps
// yy_dsa_top: YuanYang.DSA KeyGen / Sign / Verify for yuanyang-512/1024/2048.
// Sign and Verify run on the microprogrammed engine (vector NTT lanes, sampler, SM3, codecs) over a
// banked SRAM pool. KeyGen runs as a control program on an RV64IM core with a binary64 unit and uses
// the same pool as its data RAM.
module yy_dsa_top (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         cmd_valid,
    output wire         cmd_ready,
    input  wire [1:0]   cmd_op,
    input  wire [1:0]   cmd_param,
    input  wire [31:0]  cmd_mlen,
    output wire         busy,
    output wire         rslt_valid,
    output wire [3:0]   rslt_code,
    input  wire         rnd_valid,
    output wire         rnd_ready,
    input  wire [127:0] rnd_data,
    output wire         in_rd_en,
    output wire [29:0]  in_rd_addr,
    input  wire [127:0] in_rd_data,
    output wire         out_wr_en,
    output wire [29:0]  out_wr_addr,
    output wire [127:0] out_wr_data,
    output wire [15:0]  out_wr_strb
);
  parameter integer NPAIR = 19;
  parameter integer NSM3  = 7;
  parameter integer WK    = 2;

  wire rst_n_s;
  yy_rst_sync u_rst (.clk(clk), .rst_n_in(rst_n), .rst_n_out(rst_n_s));

  wire        core_run, eng_start, eng_done;
  wire [3:0]  lat_cmd, eng_code;
  wire [31:0] lat_mlen;
  wire        done_we, phase_we;
  wire [3:0]  done_code, phase_wdata;

  yy_ctrl u_ctrl (
    .clk(clk), .rst_n(rst_n_s),
    .cmd_valid(cmd_valid), .cmd_ready(cmd_ready), .cmd_op(cmd_op), .cmd_param(cmd_param), .cmd_mlen(cmd_mlen),
    .busy(busy), .rslt_valid(rslt_valid), .rslt_code(rslt_code),
    .core_run(core_run), .eng_start(eng_start), .eng_done(eng_done), .eng_code(eng_code),
    .lat_cmd(lat_cmd), .lat_mlen(lat_mlen),
    .done_we(done_we), .done_code(done_code), .phase_we(phase_we), .phase_wdata(phase_wdata));

  // ---------------- code ROM: 8192 + 1024 words ----------------
  wire [31:0] imem_addr;
  wire [63:0] crom_q0, crom_q1;
  reg         ibank_q;
  always @(posedge clk or negedge rst_n_s) begin
    if (!rst_n_s) ibank_q <= 1'b0;
    else ibank_q <= imem_addr[16];
  end
  yy_rom_bank #(.TAB(0)) u_crom0 (
    .clk(clk), .ce(~imem_addr[16]), .addr(imem_addr[15:3]), .rdata(crom_q0));
  yy_rom_bank #(.TAB(1)) u_crom1 (
    .clk(clk), .ce(imem_addr[16]), .addr(imem_addr[12:3]), .rdata(crom_q1));
  wire [63:0] imem_rdata = ibank_q ? crom_q1 : crom_q0;

  // ---------------- KeyGen control core and bus ----------------
  wire        dreq_go, dreq_we, mem_wait;
  wire [63:0] dreq_addr, dreq_wdata, drsp_rdata;
  wire [7:0]  dreq_be;
  yy_rv64_core u_core (
    .clk(clk), .rst_n(rst_n_s), .run(core_run),
    .imem_addr(imem_addr), .imem_rdata(imem_rdata),
    .dreq_go(dreq_go), .dreq_we(dreq_we), .dreq_addr(dreq_addr), .dreq_wdata(dreq_wdata), .dreq_be(dreq_be),
    .drsp_rdata(drsp_rdata), .mem_wait(mem_wait));

  wire         cp_en, cp_we;
  wire [5:0]   cp_bank;
  wire [7:0]   cp_adr;
  wire [31:0]  cp_be;
  wire [255:0] cp_wd, cp_rd;
  wire         k_rnd_ready, k_in_rd_en, k_out_wr_en;
  wire [29:0]  k_in_rd_addr, k_out_wr_addr;
  wire [127:0] k_out_wr_data;
  wire [15:0]  k_out_wr_strb;
  yy_bus u_bus (
    .clk(clk), .rst_n(rst_n_s), .run(core_run),
    .dreq_go(dreq_go), .dreq_we(dreq_we), .dreq_addr(dreq_addr), .dreq_wdata(dreq_wdata), .dreq_be(dreq_be),
    .drsp_rdata(drsp_rdata), .mem_wait(mem_wait),
    .cp_en(cp_en), .cp_we(cp_we), .cp_bank(cp_bank), .cp_adr(cp_adr), .cp_be(cp_be), .cp_wd(cp_wd), .cp_rd(cp_rd),
    .lat_cmd(lat_cmd), .lat_mlen(lat_mlen), .done_we(done_we), .done_code(done_code),
    .phase_we(phase_we), .phase_wdata(phase_wdata),
    .rnd_valid(rnd_valid), .rnd_ready(k_rnd_ready), .rnd_data(rnd_data),
    .in_rd_en(k_in_rd_en), .in_rd_addr(k_in_rd_addr), .in_rd_data(in_rd_data),
    .out_wr_en(k_out_wr_en), .out_wr_addr(k_out_wr_addr), .out_wr_data(k_out_wr_data), .out_wr_strb(k_out_wr_strb));

  // ---------------- Sign / Verify engine ----------------
  wire         e_rnd_ready, e_in_rd_en, e_out_wr_en;
  wire [29:0]  e_in_rd_addr, e_out_wr_addr;
  wire [127:0] e_out_wr_data;
  wire [15:0]  e_out_wr_strb;
  yy_engine #(.NPAIR(NPAIR), .NSM3(NSM3), .WK(WK)) u_eng (
    .clk(clk), .rst_n(rst_n_s),
    .start(eng_start), .verify(lat_cmd[1]), .set(lat_cmd[3:2]), .mlen(lat_mlen), .done(eng_done), .code(eng_code),
    .rnd_valid(rnd_valid), .rnd_ready(e_rnd_ready), .rnd_data(rnd_data),
    .in_rd_en(e_in_rd_en), .in_rd_addr(e_in_rd_addr), .in_rd_data(in_rd_data),
    .out_wr_en(e_out_wr_en), .out_wr_addr(e_out_wr_addr), .out_wr_data(e_out_wr_data), .out_wr_strb(e_out_wr_strb),
    .cpu_mode(core_run), .cp_en(cp_en), .cp_we(cp_we), .cp_bank(cp_bank), .cp_adr(cp_adr), .cp_be(cp_be),
    .cp_wd(cp_wd), .cp_rd(cp_rd));

  assign rnd_ready   = core_run ? k_rnd_ready : e_rnd_ready;
  assign in_rd_en    = core_run ? k_in_rd_en : e_in_rd_en;
  assign in_rd_addr  = core_run ? k_in_rd_addr : e_in_rd_addr;
  assign out_wr_en   = core_run ? k_out_wr_en : e_out_wr_en;
  assign out_wr_addr = core_run ? k_out_wr_addr : e_out_wr_addr;
  assign out_wr_data = core_run ? k_out_wr_data : e_out_wr_data;
  assign out_wr_strb = core_run ? k_out_wr_strb : e_out_wr_strb;
endmodule
