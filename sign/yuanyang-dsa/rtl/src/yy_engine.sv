`timescale 1ns/1ps
// Sign / Verify engine: microprogram sequencer, vector unit, sampler, hash unit, loader, signature
// codec and the banked SRAM pool. The pool is handed to the processor port while cpu_mode is high.
module yy_engine #(
    parameter integer NPAIR = 19,
    parameter integer NSM3  = 7,
    parameter integer WK    = 2
) (
    input  wire         clk,
    input  wire         rst_n,
    // command
    input  wire         start,         // one-cycle pulse
    input  wire         verify,        // static from start to done
    input  wire [1:0]   set,
    input  wire [31:0]  mlen,
    output reg          done,          // one-cycle pulse
    output reg  [3:0]   code,
    // random stream
    input  wire         rnd_valid,
    output wire         rnd_ready,
    input  wire [127:0] rnd_data,
    // input object store
    output wire         in_rd_en,
    output wire [29:0]  in_rd_addr,
    input  wire [127:0] in_rd_data,
    // output object store
    output wire         out_wr_en,
    output wire [29:0]  out_wr_addr,
    output wire [127:0] out_wr_data,
    output wire [15:0]  out_wr_strb,
    // processor access to the pool
    input  wire         cpu_mode,
    input  wire         cp_en,
    input  wire         cp_we,
    input  wire [5:0]   cp_bank,
    input  wire [7:0]   cp_adr,
    input  wire [31:0]  cp_be,
    input  wire [255:0] cp_wd,
    output wire [255:0] cp_rd
);
  `include "yy_ucode.svh"
  localparam integer NR = 6, NW = 4;

  // ---------------- sequencer ----------------
  reg         run;
  reg  [11:0] pc;
  reg  [63:0] ins_q;
  reg         iv;
  reg  [7:0]  att;
  reg         vfin_pend, vf_bad_q;

  wire [63:0] rom_d;
  wire [11:0] rom_entry;
  yy_ucode_rom u_rom (.addr(pc), .data(rom_d), .verify(verify), .set(set), .entry(rom_entry));

  wire [4:0] opc = ins_q[63:59];
  wire is_v = (opc == OP_PASS) | (opc == OP_PASS2) | (opc == OP_PW) | (opc == OP_PW2) | (opc == OP_W) | (opc == OP_VFOLD);
  wire is_s = (opc == OP_SALT) | (opc == OP_SAMPZ) | (opc == OP_SAMPL) | (opc == OP_SAMPS) | (opc == OP_D1) | (opc == OP_DOTD2);
  wire is_h = (opc == OP_HASHMH) | (opc == OP_XOF);
  wire is_l = (opc == OP_LOADP);
  wire is_c = (opc == OP_SIGEO) | (opc == OP_SIGDX);

  wire act = run & iv;
  wire v_rdy, v_busy, vf_done, vf_bad;
  wire s_busy, h_busy, l_busy, c_busy;
  wire h_bad, h_done, s_d1, s_d2, c_ok, c_vbad;
  wire [38:0] c_s1norm;

  wire v_vld   = act & is_v;
  wire s_start = act & is_s & ~s_busy;
  wire h_start = act & is_h & ~h_busy;
  wire l_start = act & is_l & ~l_busy;
  wire c_start = act & is_c & ~c_busy;

  wire [5:0] w_busy = {~h_done, c_busy, l_busy, h_busy, s_busy, v_busy | vfin_pend};
  wire wait_ok = ((ins_q[F_WAIT_MASK_L +: 6] & w_busy) == 6'd0);

  reg flag;
  always @* begin
    case (ins_q[F_JF_FLAG_L +: 3])
      3'd0:    flag = s_d1;
      3'd1:    flag = s_d2;
      3'd2:    flag = c_ok;
      3'd3:    flag = h_bad & ~verify;
      default: flag = c_vbad | (h_bad & verify) | vf_bad_q;
    endcase
  end
  wire att_over = (att == 8'd128);
  wire jf_take = act & (opc == OP_JF) & (flag == ins_q[F_JF_SENSE_L]);
  wire jmp     = act & (opc == OP_JMP);
  // an operation ends only when every unit is idle
  wire all_idle = ~(v_busy | vfin_pend | s_busy | h_busy | l_busy | c_busy);
  wire at_end  = act & ((opc == OP_END) | ((opc == OP_ATT) & att_over));
  wire is_end  = at_end & all_idle;
  wire adv = (v_vld & v_rdy) | s_start | h_start | l_start | c_start |
             (act & (opc == OP_WAIT) & wait_ok) | (act & (opc == OP_JF)) | (act & (opc == OP_ATT) & ~att_over) |
             (act & (opc == OP_NOP));

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      run <= 1'b0; pc <= 12'd0; ins_q <= 64'd0; iv <= 1'b0; att <= 8'd0; done <= 1'b0; code <= 4'd0;
      vfin_pend <= 1'b0; vf_bad_q <= 1'b0;
    end else begin
      done <= 1'b0;
      if (vf_done) begin vfin_pend <= 1'b0; vf_bad_q <= vf_bad; end
      if (v_vld & v_rdy & (opc == OP_VFOLD)) vfin_pend <= 1'b1;
      if (start) begin
        run <= 1'b1; pc <= rom_entry; iv <= 1'b0; att <= 8'd0; vfin_pend <= 1'b0; vf_bad_q <= 1'b0;
      end else if (run) begin
        if (is_end) begin
          run <= 1'b0; iv <= 1'b0; done <= 1'b1;
          code <= (opc == OP_END) ? ins_q[F_END_CODE_L +: 4] : 4'd2;
        end else if (jf_take | jmp) begin
          pc <= jmp ? ins_q[F_JMP_TARGET_L +: 12] : ins_q[F_JF_TARGET_L +: 12];
          iv <= 1'b0;
        end else if (~iv | adv) begin
          ins_q <= rom_d; iv <= 1'b1; pc <= pc + 12'd1;
        end
        if (act & (opc == OP_ATT) & ~att_over) att <= att + 8'd1;
      end
    end
  end

  // Profile class of the cycle (observation only, no functional load): what the sequencer waits for.
  //   0 idle  1 vector unit  2 sampler  3 hash unit  4 loader  5 codec  6 sequencer progress
  // A WAIT on several units is attributed to the lowest-numbered waited unit that is busy.
  wire [5:0] w_blk = ins_q[F_WAIT_MASK_L +: 6] & w_busy;
  wire [2:0] prof_cls = ~run ? 3'd0 :
                        (v_vld & ~v_rdy) ? 3'd1 :
                        (act & is_s & s_busy) ? 3'd2 :
                        (act & is_h & h_busy) ? 3'd3 :
                        (act & is_l & l_busy) ? 3'd4 :
                        (act & is_c & c_busy) ? 3'd5 :
                        (act & (opc == OP_WAIT) & (w_blk != 6'd0)) ?
                          (w_blk[0] ? 3'd1 : w_blk[1] ? 3'd2 : (w_blk[2] | w_blk[5]) ? 3'd3 : w_blk[3] ? 3'd4 : 3'd5) :
                        at_end ? ((v_busy | vfin_pend) ? 3'd1 : s_busy ? 3'd2 : h_busy ? 3'd3 : l_busy ? 3'd4 : c_busy ? 3'd5 : 3'd6) :
                        3'd6;

  // ---------------- pool and vector unit ----------------
  wire [NR-1:0]     rp_en;
  wire [NR*5-1:0]   rp_pair;
  wire [NR*8-1:0]   rp_adr0, rp_adr1;
  wire [NR*256-1:0] rp_d0, rp_d1;
  wire [NW-1:0]     wp_en0, wp_en1;
  wire [NW*5-1:0]   wp_pair;
  wire [NW*8-1:0]   wp_adr0, wp_adr1;
  wire [NW*256-1:0] wp_d0, wp_d1;
  wire              ax_req, ax_we, ax_gnt;
  wire [5:0]        ax_bank;
  wire [7:0]        ax_adr;
  wire [255:0]      ax_wd, ax_rd;

  yy_vunit #(.NR(NR), .NW(NW), .WK(WK)) u_v (
    .clk(clk), .rst_n(rst_n), .set(set), .ins_vld(v_vld), .ins(ins_q), .ins_rdy(v_rdy), .busy(v_busy),
    .vf_done(vf_done), .vf_bad(vf_bad), .s1_norm(c_s1norm),
    .rp_en(rp_en), .rp_pair(rp_pair), .rp_adr0(rp_adr0), .rp_adr1(rp_adr1), .rp_d0(rp_d0), .rp_d1(rp_d1),
    .wp_en0(wp_en0), .wp_en1(wp_en1), .wp_pair(wp_pair), .wp_adr0(wp_adr0), .wp_adr1(wp_adr1),
    .wp_d0(wp_d0), .wp_d1(wp_d1));

  yy_pool #(.NPAIR(NPAIR), .NR(NR), .NW(NW)) u_pool (
    .clk(clk), .rst_n(rst_n),
    .rp_en(rp_en), .rp_pair(rp_pair), .rp_adr0(rp_adr0), .rp_adr1(rp_adr1), .rp_d0(rp_d0), .rp_d1(rp_d1),
    .wp_en0(wp_en0), .wp_en1(wp_en1), .wp_pair(wp_pair), .wp_adr0(wp_adr0), .wp_adr1(wp_adr1),
    .wp_d0(wp_d0), .wp_d1(wp_d1),
    .ax_req(ax_req), .ax_we(ax_we), .ax_bank(ax_bank), .ax_adr(ax_adr), .ax_wd(ax_wd), .ax_gnt(ax_gnt), .ax_rd(ax_rd),
    .cpu_mode(cpu_mode), .cp_en(cp_en), .cp_we(cp_we), .cp_bank(cp_bank), .cp_adr(cp_adr), .cp_be(cp_be),
    .cp_wd(cp_wd), .cp_rd(cp_rd));

  // ---------------- auxiliary port arbiter (rotating priority) ----------------
  wire [3:0]   u_req, u_we;
  wire [5:0]   u_bank [0:3];
  wire [7:0]   u_adr  [0:3];
  wire [255:0] u_wd   [0:3];
  reg  [1:0]   rot;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) rot <= 2'd0;
    else rot <= rot + 2'd1;
  end
  reg [1:0] sel;
  reg       any;
  integer k;
  always @* begin
    sel = 2'd0; any = 1'b0;
    for (k = 3; k >= 0; k = k - 1)
      if (u_req[(rot + k) & 3]) begin sel = (rot + k) & 3; any = 1'b1; end
  end
  assign ax_req  = any;
  assign ax_we   = u_we[sel];
  assign ax_bank = u_bank[sel];
  assign ax_adr  = u_adr[sel];
  assign ax_wd   = u_wd[sel];
  wire [3:0] u_gnt = {4{ax_gnt}} & (4'd1 << sel);

  // ---------------- input object port arbiter (fixed priority) ----------------
  wire [2:0]  i_req;
  wire [29:0] i_addr [0:2];
  wire [2:0]  i_gnt = {i_req[2] & ~i_req[1] & ~i_req[0], i_req[1] & ~i_req[0], i_req[0]};
  assign in_rd_en   = |i_req;
  assign in_rd_addr = i_req[0] ? i_addr[0] : i_req[1] ? i_addr[1] : i_addr[2];

  // ---------------- units ----------------
  wire [575:0] s_salt, c_vsalt;
  wire [255:0] h_seed;

  yy_sunit u_s (
    .clk(clk), .rst_n(rst_n), .set(set), .start(s_start), .ins(ins_q), .busy(s_busy), .sop_clr(start),
    .rnd_valid(rnd_valid), .rnd_ready(rnd_ready), .rnd_data(rnd_data),
    .ax_req(u_req[0]), .ax_we(u_we[0]), .ax_bank(u_bank[0]), .ax_adr(u_adr[0]), .ax_wd(u_wd[0]),
    .ax_gnt(u_gnt[0]), .ax_rd(ax_rd),
    .salt(s_salt), .d1(s_d1), .d2(s_d2));

  yy_hunit #(.NSM3(NSM3)) u_h (
    .clk(clk), .rst_n(rst_n), .set(set), .start(h_start), .ins(ins_q), .busy(h_busy),
    .mlen(mlen), .salt(verify ? c_vsalt : s_salt), .seed(h_seed), .bad(h_bad), .h_done(h_done),
    .in_req(i_req[0]), .in_addr(i_addr[0]), .in_gnt(i_gnt[0]), .in_data(in_rd_data),
    .ax_req(u_req[1]), .ax_we(u_we[1]), .ax_bank(u_bank[1]), .ax_adr(u_adr[1]), .ax_wd(u_wd[1]),
    .ax_gnt(u_gnt[1]), .ax_rd(ax_rd));

  yy_lunit u_l (
    .clk(clk), .rst_n(rst_n), .set(set), .start(l_start), .ins(ins_q), .busy(l_busy),
    .in_req(i_req[1]), .in_addr(i_addr[1]), .in_gnt(i_gnt[1]), .in_data(in_rd_data),
    .ax_req(u_req[2]), .ax_we(u_we[2]), .ax_bank(u_bank[2]), .ax_adr(u_adr[2]), .ax_wd(u_wd[2]),
    .ax_gnt(u_gnt[2]), .ax_rd(ax_rd));

  yy_cunit u_c (
    .clk(clk), .rst_n(rst_n), .set(set), .start(c_start), .ins(ins_q), .busy(c_busy),
    .ax_req(u_req[3]), .ax_we(u_we[3]), .ax_bank(u_bank[3]), .ax_adr(u_adr[3]), .ax_wd(u_wd[3]),
    .ax_gnt(u_gnt[3]), .ax_rd(ax_rd),
    .in_req(i_req[2]), .in_addr(i_addr[2]), .in_gnt(i_gnt[2]), .in_data(in_rd_data),
    .out_wr_en(out_wr_en), .out_wr_addr(out_wr_addr), .out_wr_data(out_wr_data), .out_wr_strb(out_wr_strb),
    .salt(s_salt), .vsalt(c_vsalt), .ok(c_ok), .vbad(c_vbad), .s1_norm(c_s1norm));
endmodule
