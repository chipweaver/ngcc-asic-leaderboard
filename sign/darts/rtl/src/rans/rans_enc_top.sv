// rANS encoder subsystem for Sign: encode_hb_z1 + encode_h + the size checks of
// pack_sig, then a copy command streams the signature tail.
//   rans_enc_logic : all logic, SRAM ports exposed (used for module-level synthesis)
//   rans_enc_top   : rans_enc_logic + its three SRAMs (hb symbol FIFO, h symbol FIFO, staging)
module rans_enc_logic import rans_tab_pkg::*; #(
  parameter int HB_FD = 512,     // hb symbol FIFO depth (x32: 4 symbols/word)
  parameter int H_FD  = 256,     // h symbol FIFO depth
  localparam int HAW = $clog2(HB_FD),
  localparam int ZAW = $clog2(H_FD)
) (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        abort,
  input  logic        start,          // new try (clears all state)
  input  logic [1:0]  mode,           // sampled at start
  // symbols from fin_unit, flattened index L*N-1 .. 0 (hb) and K*N-1 .. 0 (h)
  input  logic        hb_valid,
  output logic        hb_ready,
  input  logic [9:0]  hb_val,
  input  logic        h_valid,
  output logic        h_ready,
  input  logic [10:0] h_val,          // signed
  // result
  output logic        busy,
  output logic        done,           // pulse: result known
  output logic        fail,           // valid from done until the next start
  output logic [11:0] len_hb,
  output logic [11:0] len_h,
  // tail copy
  input  logic        copy,
  output logic        copy_done,
  output logic        tail_valid,
  input  logic        tail_ready,
  output logic [9:0]  tail_waddr,
  output logic [63:0] tail_data,
  output logic [7:0]  tail_be,
  // SRAM ports
  output logic           fb_ce, fb_we, output logic [HAW-1:0] fb_addr, output logic [31:0] fb_wdata, input logic [31:0] fb_rdata,
  output logic           fh_ce, fh_we, output logic [ZAW-1:0] fh_addr, output logic [31:0] fh_wdata, input logic [31:0] fh_rdata,
  output logic           sg_ce, sg_we, output logic [8:0]     sg_addr, output logic [63:0] sg_wdata, input logic [63:0] sg_rdata
);
  logic [1:0] md;
  logic       run, dgiven, fail_r, kill;
  logic [11:0] rcv0, rcv1;
  wire clr = start | abort;

  // per-mode constants
  logic [11:0] nsym0, nsym1, bhb, bh, emax;
  always_comb begin
    case (md)
      2'd0:    begin nsym0 = 12'd1024; nsym1 = 12'd512;  bhb = 12'd220;  bh = 12'd80;   emax = 12'd471;  end
      2'd1:    begin nsym0 = 12'd1536; nsym1 = 12'd1024; bhb = 12'd400;  bh = 12'd300;  emax = 12'd863;  end
      default: begin nsym0 = 12'd3072; nsym1 = 12'd2048; bhb = 12'd1500; bh = 12'd1000; emax = 12'd2649; end
    endcase
  end

  // ---------------- value -> symbol index (encode_* mapping) ----------------
  logic [7:0] hb_sym, h_sym;
  logic       hb_inv, h_inv;
  always_comb begin
    int hp, hpos;
    hp = hb_pos_start(md); hpos = hb_pos(md);
    hb_inv = 1'b0; hb_sym = 8'd0;
    if ({22'd0, hb_val} < hp)                                  hb_sym = 8'(hb_val);
    else if ({22'd0, hb_val} >= hpos && {22'd0, hb_val} < hpos + hp - 1) hb_sym = 8'({22'd0, hb_val} - hpos + hp);
    else                                                       hb_inv = 1'b1;
  end
  always_comb begin
    int v, c, e, ng, ps, ns, pst;
    v = {{21{h_val[10]}}, h_val};
    c = h_center(md); e = h_edge(md); ng = h_neg(md); ps = h_pos(md); ns = h_neg_start(md); pst = h_pos_start(md);
    h_inv = 1'b0; h_sym = 8'd0;
    if (v >= -c && v <= c)              h_sym = 8'(v + c);
    else if (v >= -ng && v < -ng + e)   h_sym = 8'(v + ng + ns);
    else if (v >= ps && v < ps + e)     h_sym = 8'(v - ps + pst);
    else                                h_inv = 1'b1;
  end

  // ---------------- input side ----------------
  logic f0_rdy, f1_rdy;
  wire  want0 = run && (rcv0 != nsym0);
  wire  want1 = run && (rcv1 != nsym1);
  assign hb_ready = want0 && (kill || f0_rdy);
  assign h_ready  = want1 && (kill || f1_rdy);
  wire  acc0 = hb_valid & hb_ready;
  wire  acc1 = h_valid & h_ready;

  logic sv0, sv1, pop0, pop1;
  logic [7:0] sym0, sym1;
  rans_sym_fifo #(.DEPTH(HB_FD)) u_fb (
    .clk, .rst_n, .clr, .in_valid(acc0 & ~kill), .in_ready(f0_rdy), .in_sym(hb_sym),
    .out_valid(sv0), .out_pop(pop0), .out_sym(sym0),
    .ce(fb_ce), .we(fb_we), .addr(fb_addr), .wdata(fb_wdata), .rdata(fb_rdata));
  rans_sym_fifo #(.DEPTH(H_FD)) u_fh (
    .clk, .rst_n, .clr, .in_valid(acc1 & ~kill), .in_ready(f1_rdy), .in_sym(h_sym),
    .out_valid(sv1), .out_pop(pop1), .out_sym(sym1),
    .ce(fh_ce), .we(fh_we), .addr(fh_addr), .wdata(fh_wdata), .rdata(fh_rdata));

  // ---------------- encoder core ----------------
  logic        thr_done, ovf;
  logic [12:0] ptr_hb, ptr_h;
  logic        sw_en;
  logic [8:0]  sw_addr;
  logic [63:0] sw_data;
  rans_enc_core u_core (
    .clk, .rst_n, .clr, .go(start), .mode(md),
    .sv0, .sv1, .pop0, .pop1, .sym0, .sym1,
    .thr_done, .ovf, .ptr_hb, .ptr_h, .kill,
    .sw_en, .sw_addr, .sw_data);

  assign len_hb = 12'(13'd2048 - ptr_hb);
  assign len_h  = 12'(13'd4096 - ptr_h);
  wire chk_fail = (len_hb < bhb) || (len_hb > bhb + 12'd255) ||
                  (len_h  < bh)  || (len_h  > bh  + 12'd255) ||
                  ({1'b0, len_hb} + {1'b0, len_h} > {1'b0, emax});
  wire inv_now  = (acc0 & hb_inv) | (acc1 & h_inv);

  // ---------------- copy ----------------
  logic cp_busy, sr_en;
  logic [8:0] sr_addr;
  rans_copy u_copy (
    .clk, .rst_n, .clr, .go(copy), .mode(md), .len_hb, .len_h,
    .busy(cp_busy), .done(copy_done),
    .sr_en, .sr_addr, .sr_data(sg_rdata),
    .tail_valid, .tail_ready, .tail_waddr, .tail_data, .tail_be);

  assign sg_ce    = sw_en | sr_en;
  assign sg_we    = sw_en;
  assign sg_addr  = sw_en ? sw_addr : sr_addr;
  assign sg_wdata = sw_data;

  assign busy = run | cp_busy;
  assign fail = fail_r;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      md <= '0; run <= 1'b0; dgiven <= 1'b0; fail_r <= 1'b0; kill <= 1'b0; done <= 1'b0;
      rcv0 <= '0; rcv1 <= '0;
    end else if (clr) begin
      if (start) md <= mode;
      run <= start; dgiven <= 1'b0; fail_r <= 1'b0; kill <= 1'b0; done <= 1'b0;
      rcv0 <= '0; rcv1 <= '0;
    end else begin
      done <= 1'b0;
      if (acc0) rcv0 <= rcv0 + 1'b1;
      if (acc1) rcv1 <= rcv1 + 1'b1;
      if (inv_now | ovf) begin
        kill <= 1'b1;
        fail_r <= 1'b1;
      end
      if (run && !dgiven) begin
        if (inv_now | ovf | kill) begin
          dgiven <= 1'b1; done <= 1'b1; fail_r <= 1'b1;
        end else if (thr_done) begin
          dgiven <= 1'b1; done <= 1'b1; fail_r <= chk_fail;
        end
      end
      // the try ends once the result is known and every input symbol was taken
      if (run && dgiven && rcv0 == nsym0 && rcv1 == nsym1) run <= 1'b0;
    end
  end
endmodule

module rans_enc_top #(
  parameter int HB_FD = 512,
  parameter int H_FD  = 256
) (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        abort,
  input  logic        start,
  input  logic [1:0]  mode,
  input  logic        hb_valid,
  output logic        hb_ready,
  input  logic [9:0]  hb_val,
  input  logic        h_valid,
  output logic        h_ready,
  input  logic [10:0] h_val,
  output logic        busy,
  output logic        done,
  output logic        fail,
  output logic [11:0] len_hb,
  output logic [11:0] len_h,
  input  logic        copy,
  output logic        copy_done,
  output logic        tail_valid,
  input  logic        tail_ready,
  output logic [9:0]  tail_waddr,
  output logic [63:0] tail_data,
  output logic [7:0]  tail_be
);
  localparam int HAW = $clog2(HB_FD), ZAW = $clog2(H_FD);
  logic fb_ce, fb_we, fh_ce, fh_we, sg_ce, sg_we;
  logic [HAW-1:0] fb_addr; logic [ZAW-1:0] fh_addr; logic [8:0] sg_addr;
  logic [31:0] fb_wdata, fb_rdata, fh_wdata, fh_rdata;
  logic [63:0] sg_wdata, sg_rdata;

  rans_enc_logic #(.HB_FD(HB_FD), .H_FD(H_FD)) u_logic (.*);

  sram_1rw #(.DEPTH(HB_FD), .WIDTH(32)) u_fb_ram (
    .clk, .ce(fb_ce), .we(fb_we), .addr(fb_addr), .wdata(fb_wdata), .wmask('1), .rdata(fb_rdata));
  sram_1rw #(.DEPTH(H_FD), .WIDTH(32)) u_fh_ram (
    .clk, .ce(fh_ce), .we(fh_we), .addr(fh_addr), .wdata(fh_wdata), .wmask('1), .rdata(fh_rdata));
  sram_1rw #(.DEPTH(512), .WIDTH(64)) u_sg_ram (
    .clk, .ce(sg_ce), .we(sg_we), .addr(sg_addr), .wdata(sg_wdata), .wmask('1), .rdata(sg_rdata));
endmodule
