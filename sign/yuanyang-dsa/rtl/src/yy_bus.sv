`timescale 1ns/1ps
// Data-side bus of the KeyGen control core: address decode, data ROM, data RAM (the engine's SRAM pool
// through its processor port), MMIO registers (command, done, phase, random FIFO, binary64 unit),
// external in-object read port and result write port.
//   0x00_0000_0000 + : code ROM (instruction port only)
//   0x00_0008_0000 + : data ROM (rodata, .data image); stores are dropped
//   0x00_1000_0000 + : data RAM, 256 KiB: pool banks 0..31, 32 bytes per pool word
//   0x00_2000_0000 + : MMIO
//   0x40_0000_0000 + (region << 32) : in-object store (read)
//   0x80_0000_0000 + (region << 32) : result store (write)
module yy_bus (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         run,
    // core data port
    input  wire         dreq_go,
    input  wire         dreq_we,
    input  wire [63:0]  dreq_addr,
    input  wire [63:0]  dreq_wdata,
    input  wire [7:0]   dreq_be,
    output reg  [63:0]  drsp_rdata,
    output wire         mem_wait,
    // pool processor port
    output wire         cp_en,
    output wire         cp_we,
    output wire [5:0]   cp_bank,
    output wire [7:0]   cp_adr,
    output wire [31:0]  cp_be,
    output wire [255:0] cp_wd,
    input  wire [255:0] cp_rd,
    // controller
    input  wire [3:0]   lat_cmd,
    input  wire [31:0]  lat_mlen,
    output wire         done_we,
    output wire [3:0]   done_code,
    output wire         phase_we,
    output wire [3:0]   phase_wdata,
    // random stream
    input  wire         rnd_valid,
    output wire         rnd_ready,
    input  wire [127:0] rnd_data,
    // in-object store
    output reg          in_rd_en,
    output reg  [29:0]  in_rd_addr,
    input  wire [127:0] in_rd_data,
    // result store
    output reg          out_wr_en,
    output reg  [29:0]  out_wr_addr,
    output reg  [127:0] out_wr_data,
    output reg  [15:0]  out_wr_strb
);
  // ---------------- decode at launch ----------------
  wire a_ext_out = dreq_addr[39];
  wire a_ext_in  = ~dreq_addr[39] & dreq_addr[38];
  wire a_mmio    = ~dreq_addr[39] & ~dreq_addr[38] & dreq_addr[29];
  wire a_ram     = ~dreq_addr[39] & ~dreq_addr[38] & ~dreq_addr[29] & dreq_addr[28];
  wire a_drom    = ~dreq_addr[39] & ~dreq_addr[38] & ~dreq_addr[29] & ~dreq_addr[28] & dreq_addr[19];
  wire [12:0] a_word = dreq_addr[15:3];

  // ---------------- data RAM: pool processor port ----------------
  assign cp_en   = dreq_go & a_ram;
  assign cp_we   = dreq_we;
  assign cp_bank = {1'b0, dreq_addr[17:13]};
  assign cp_adr  = dreq_addr[12:5];
  assign cp_be   = {24'd0, dreq_be} << {dreq_addr[4:3], 3'd0};
  assign cp_wd   = {4{dreq_wdata}};

  // ---------------- data ROM ----------------
  wire [63:0] drom_q;
  yy_rom_bank #(.TAB(2)) u_drom (
    .clk(clk), .ce(dreq_go & ~dreq_we & a_drom), .addr(a_word), .rdata(drom_q));

  // ---------------- MEM-stage access record ----------------
  localparam [2:0] K_NONE = 3'd0, K_RAM = 3'd1, K_DROM = 3'd2, K_MMIO = 3'd3, K_EXTIN = 3'd4, K_EXTOUT = 3'd5;
  reg [2:0]  m_kind;
  reg [1:0]  m_lane;         // 64-bit lane of a pool word
  reg [7:0]  m_off;          // MMIO register offset
  reg        m_we;
  reg        m_hi;           // 64-bit half of a 128-bit external word
  reg        m_ext_ph;       // external read: request issued, data next cycle
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      m_kind <= K_NONE; m_lane <= 2'd0; m_off <= 8'd0; m_we <= 1'b0; m_hi <= 1'b0;
    end else if (!run) begin
      m_kind <= K_NONE;
    end else if (dreq_go) begin
      m_kind <= a_ram ? K_RAM : a_drom ? K_DROM : a_mmio ? K_MMIO : a_ext_in ? K_EXTIN : a_ext_out ? K_EXTOUT : K_NONE;
      m_lane <= dreq_addr[4:3];
      m_off <= dreq_addr[7:0];
      m_we <= dreq_we;
      m_hi <= dreq_addr[3];
    end else if (!mem_wait) begin
      m_kind <= K_NONE;
    end
  end

  // ---------------- MMIO writes (at launch) ----------------
  localparam [7:0] R_CMD = 8'h00, R_MLEN = 8'h08, R_DONE = 8'h10, R_PHASE = 8'h18, R_RND = 8'h20,
                   R_RNDREQ = 8'h28, R_FA = 8'h40, R_FADD = 8'h48, R_FSUB = 8'h50, R_FMUL = 8'h58,
                   R_FDIV = 8'h60, R_FRES = 8'h68;
  wire mmio_wr = dreq_go & dreq_we & a_mmio;
  wire [7:0] w_off = dreq_addr[7:0];
  assign done_we     = mmio_wr & (w_off == R_DONE);
  assign done_code   = dreq_wdata[3:0];
  assign phase_we    = mmio_wr & (w_off == R_PHASE);
  assign phase_wdata = dreq_wdata[3:0];

  // ---------------- binary64 unit ----------------
  // Operands and the start request are registered at launch; the unit starts one cycle later.
  reg  [63:0] fpu_a, fpu_b;
  reg  [1:0]  fpu_op;
  reg         fpu_start;
  wire        fpu_launch = mmio_wr & (w_off == R_FADD || w_off == R_FSUB || w_off == R_FMUL || w_off == R_FDIV);
  wire        fpu_busy_u;
  wire [63:0] fpu_res;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin fpu_a <= 64'd0; fpu_b <= 64'd0; fpu_op <= 2'd0; fpu_start <= 1'b0; end
    else begin
      fpu_start <= fpu_launch;
      if (mmio_wr && w_off == R_FA) fpu_a <= dreq_wdata;
      if (fpu_launch) begin
        fpu_b <= dreq_wdata;
        fpu_op <= (w_off == R_FADD) ? 2'd0 : (w_off == R_FSUB) ? 2'd1 : (w_off == R_FMUL) ? 2'd2 : 2'd3;
      end
    end
  end
  wire fpu_busy = fpu_start | fpu_busy_u;
  yy_fpu64 u_fpu (.clk(clk), .rst_n(rst_n), .start(fpu_start), .op(fpu_op), .a(fpu_a), .b(fpu_b),
                  .busy(fpu_busy_u), .res(fpu_res));

  // ---------------- random FIFO: two 128-bit entries, 64-bit pops, beat credit ----------------
  reg [127:0] rf_d0, rf_d1;
  reg [1:0]   rf_cnt;        // entries held
  reg         rf_half;       // next pop takes the upper half of the head entry
  reg [15:0]  rnd_credit;    // beats still to fetch for the program's requests
  wire rnd_take = rnd_valid & rnd_ready;
  assign rnd_ready = run & (rnd_credit != 16'd0) & (rf_cnt != 2'd2);
  wire rnd_pop = (m_kind == K_MMIO) & ~m_we & (m_off == R_RND) & (rf_cnt != 2'd0);
  wire rnd_req_wr = mmio_wr & (w_off == R_RNDREQ);
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rf_d0 <= 128'd0; rf_d1 <= 128'd0; rf_cnt <= 2'd0; rf_half <= 1'b0; rnd_credit <= 16'd0;
    end else if (!run) begin
      rf_cnt <= 2'd0; rf_half <= 1'b0; rnd_credit <= 16'd0;
    end else begin : fifo
      reg pop_entry;
      pop_entry = rnd_pop & rf_half;
      // credit: + requested beats, - fetched beats
      rnd_credit <= rnd_credit + (rnd_req_wr ? dreq_wdata[19:4] : 16'd0) - (rnd_take ? 16'd1 : 16'd0);
      if (rnd_pop) rf_half <= ~rf_half;
      case ({rnd_take, pop_entry})
        2'b10: begin
          if (rf_cnt == 2'd0) rf_d0 <= rnd_data; else rf_d1 <= rnd_data;
          rf_cnt <= rf_cnt + 2'd1;
        end
        2'b01: begin rf_d0 <= rf_d1; rf_cnt <= rf_cnt - 2'd1; end
        2'b11: begin
          if (rf_cnt == 2'd1) rf_d0 <= rnd_data; else begin rf_d0 <= rf_d1; rf_d1 <= rnd_data; end
        end
        default: ;
      endcase
    end
  end

  // ---------------- external in-object reads (two MEM cycles) ----------------
  reg [29:0] ext_addr_q;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      in_rd_en <= 1'b0; in_rd_addr <= 30'd0; m_ext_ph <= 1'b0; ext_addr_q <= 30'd0;
    end else if (!run) begin
      in_rd_en <= 1'b0; m_ext_ph <= 1'b0;
    end else begin
      in_rd_en <= 1'b0;
      if (dreq_go & a_ext_in & ~dreq_we) begin
        in_rd_en <= 1'b1;
        in_rd_addr <= {dreq_addr[33:32], dreq_addr[31:4]};
        m_ext_ph <= 1'b0;
      end else if (m_kind == K_EXTIN) begin
        m_ext_ph <= 1'b1;
      end
    end
  end
  // in_rd_en is high during the first MEM cycle; the store returns the word at the next edge,
  // i.e. during the second MEM cycle (m_ext_ph = 1).

  // ---------------- external result writes ----------------
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      out_wr_en <= 1'b0; out_wr_addr <= 30'd0; out_wr_data <= 128'd0; out_wr_strb <= 16'd0;
    end else if (!run) begin
      out_wr_en <= 1'b0;
    end else begin
      out_wr_en <= dreq_go & a_ext_out & dreq_we;
      if (dreq_go & a_ext_out & dreq_we) begin
        out_wr_addr <= {dreq_addr[33:32], dreq_addr[31:4]};
        out_wr_data <= {dreq_wdata, dreq_wdata};
        out_wr_strb <= dreq_addr[3] ? {dreq_be, 8'd0} : {8'd0, dreq_be};
      end
    end
  end

  // ---------------- response / wait ----------------
  wire ext_wait  = (m_kind == K_EXTIN) & ~m_ext_ph;
  wire rnd_wait  = (m_kind == K_MMIO) & ~m_we & (m_off == R_RND) & (rf_cnt == 2'd0);
  wire fpu_wait  = (m_kind == K_MMIO) & ~m_we & (m_off == R_FRES) & fpu_busy;
  assign mem_wait = ext_wait | rnd_wait | fpu_wait;

  always @* begin
    case (m_kind)
      K_RAM:   drsp_rdata = cp_rd[64*m_lane +: 64];
      K_DROM:  drsp_rdata = drom_q;
      K_EXTIN: drsp_rdata = m_hi ? in_rd_data[127:64] : in_rd_data[63:0];
      K_MMIO: begin
        case (m_off)
          R_CMD:  drsp_rdata = {60'd0, lat_cmd};
          R_MLEN: drsp_rdata = {32'd0, lat_mlen};
          R_RND:  drsp_rdata = rf_half ? rf_d0[127:64] : rf_d0[63:0];
          R_FRES: drsp_rdata = fpu_res;
          default: drsp_rdata = 64'd0;
        endcase
      end
      default: drsp_rdata = 64'd0;
    endcase
  end
endmodule
