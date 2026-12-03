`timescale 1ns/1ps
// RV64IM control core of yy_dsa_top: 5-stage in-order pipeline (IF ID EX MEM WB).
// - Instruction port: synchronous ROM, address presented one cycle ahead (imem_addr), 64-bit data.
// - Data port: request launched from EX at the EX->MEM edge (dreq_go), response in MEM.
//   The bus may hold the MEM stage with mem_wait.
// - Branches/jumps resolve in EX (2-cycle redirect penalty); load-use costs one bubble;
//   MUL* takes 2 EX cycles; DIV*/REM* use a radix-2 iterative divider.
// - run=0 holds the core at its reset state (PC 0, empty pipeline).
module yy_rv64_core (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        run,
    // instruction ROM
    output wire [31:0] imem_addr,
    input  wire [63:0] imem_rdata,
    // data port
    output wire        dreq_go,      // launch access this edge
    output wire        dreq_we,
    output wire [63:0] dreq_addr,
    output wire [63:0] dreq_wdata,   // already lane-aligned to addr[2:0]
    output wire [7:0]  dreq_be,
    input  wire [63:0] drsp_rdata,   // 64-bit aligned word for the access in MEM
    input  wire        mem_wait
);
  // ---------------- opcodes ----------------
  localparam [6:0] OP_LUI = 7'h37, OP_AUIPC = 7'h17, OP_JAL = 7'h6f, OP_JALR = 7'h67, OP_BR = 7'h63,
                   OP_LD = 7'h03, OP_ST = 7'h23, OP_IMM = 7'h13, OP_IMM32 = 7'h1b, OP_REG = 7'h33,
                   OP_REG32 = 7'h3b, OP_FENCE = 7'h0f;

  // ---------------- pipeline control ----------------
  wire stall_mem;            // MEM cannot complete
  wire ex_hold;              // EX multicycle op not finished
  wire ld_use;               // ID needs a load result still in EX
  wire ex_redirect;          // taken branch/jump in EX
  wire [63:0] ex_target;

  wire adv_mem = ~stall_mem;                 // MEM -> WB
  wire adv_ex  = adv_mem & ~ex_hold;         // EX -> MEM
  wire adv_id  = adv_ex & ~ld_use;           // ID -> EX
  wire adv_if  = adv_id;                     // IF -> ID

  // ---------------- IF ----------------
  reg  [63:0] pc_f;          // address whose instruction word arrives from the ROM this cycle
  reg         f_valid;
  reg  [63:0] pc_next;
  always @* begin
    if (ex_redirect & adv_ex) pc_next = ex_target;
    else if (adv_if)          pc_next = pc_f + 64'd4;
    else                      pc_next = pc_f;
  end
  assign imem_addr = run ? pc_next[31:0] : 32'd0;   // idle: keep address 0 captured for the next start
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin pc_f <= 64'd0; f_valid <= 1'b0; end
    else if (!run) begin pc_f <= 64'd0; f_valid <= 1'b1; end
    else begin
      pc_f <= pc_next;
      f_valid <= 1'b1;
    end
  end
  // The ROM address of cycle 0 after run rises must be 0: pc_f = 0 while !run, and the ROM
  // captured address 0 (imem_addr = pc_next = pc_f = 0 when idle).
  wire [31:0] f_instr = pc_f[2] ? imem_rdata[63:32] : imem_rdata[31:0];

  // ---------------- IF/ID ----------------
  reg        d_valid;
  reg [63:0] d_pc;
  reg [31:0] d_ins;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin d_valid <= 1'b0; d_pc <= 64'd0; d_ins <= 32'h13; end
    else if (!run) begin d_valid <= 1'b0; end
    else if (ex_redirect & adv_ex) begin d_valid <= 1'b0; end
    else if (adv_if) begin d_valid <= f_valid; d_pc <= pc_f; d_ins <= f_instr; end
  end

  // ---------------- ID ----------------
  wire [6:0] d_op  = d_ins[6:0];
  wire [4:0] d_rd  = d_ins[11:7];
  wire [2:0] d_f3  = d_ins[14:12];
  wire [4:0] d_rs1 = d_ins[19:15];
  wire [4:0] d_rs2 = d_ins[24:20];
  wire [6:0] d_f7  = d_ins[31:25];
  wire [63:0] imm_i = {{52{d_ins[31]}}, d_ins[31:20]};
  wire [63:0] imm_s = {{52{d_ins[31]}}, d_ins[31:25], d_ins[11:7]};
  wire [63:0] imm_b = {{51{d_ins[31]}}, d_ins[31], d_ins[7], d_ins[30:25], d_ins[11:8], 1'b0};
  wire [63:0] imm_u = {{32{d_ins[31]}}, d_ins[31:12], 12'd0};
  wire [63:0] imm_j = {{43{d_ins[31]}}, d_ins[31], d_ins[19:12], d_ins[20], d_ins[30:21], 1'b0};

  wire d_uses_rs1 = (d_op == OP_JALR) | (d_op == OP_BR) | (d_op == OP_LD) | (d_op == OP_ST) |
                    (d_op == OP_IMM) | (d_op == OP_IMM32) | (d_op == OP_REG) | (d_op == OP_REG32);
  wire d_uses_rs2 = (d_op == OP_BR) | (d_op == OP_ST) | (d_op == OP_REG) | (d_op == OP_REG32);
  wire d_writes   = (d_op == OP_LUI) | (d_op == OP_AUIPC) | (d_op == OP_JAL) | (d_op == OP_JALR) |
                    (d_op == OP_LD) | (d_op == OP_IMM) | (d_op == OP_IMM32) | (d_op == OP_REG) |
                    (d_op == OP_REG32);
  wire d_is_md    = ((d_op == OP_REG) | (d_op == OP_REG32)) & (d_f7 == 7'd1);

  // register file (x0 hard-wired)
  reg  [63:0] rf [1:31];
  wire        w_we;
  wire [4:0]  w_rd;
  wire [63:0] w_data;
  wire [63:0] rf_a = (d_rs1 == 5'd0) ? 64'd0 : (w_we && w_rd == d_rs1) ? w_data : rf[d_rs1];
  wire [63:0] rf_b = (d_rs2 == 5'd0) ? 64'd0 : (w_we && w_rd == d_rs2) ? w_data : rf[d_rs2];
  always @(posedge clk) begin
    if (w_we && w_rd != 5'd0) rf[w_rd] <= w_data;
  end

  // ---------------- ID/EX ----------------
  wire [63:0] xa, xb;          // forwarded EX operands (defined in EX)
  reg        e_valid;
  reg [63:0] e_pc, e_a, e_b, e_imm;
  reg [6:0]  e_op;
  reg [2:0]  e_f3;
  reg [6:0]  e_f7;
  reg [4:0]  e_rd, e_rs1, e_rs2;
  reg        e_writes, e_uses_rs1, e_uses_rs2, e_is_md;
  reg [5:0]  e_shamt;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      e_valid <= 1'b0; e_pc <= 64'd0; e_a <= 64'd0; e_b <= 64'd0; e_imm <= 64'd0; e_op <= 7'd0;
      e_f3 <= 3'd0; e_f7 <= 7'd0; e_rd <= 5'd0; e_rs1 <= 5'd0; e_rs2 <= 5'd0; e_writes <= 1'b0;
      e_uses_rs1 <= 1'b0; e_uses_rs2 <= 1'b0; e_is_md <= 1'b0; e_shamt <= 6'd0;
    end else if (!run) begin
      e_valid <= 1'b0; e_writes <= 1'b0;
    end else if (adv_ex) begin
      if (ex_redirect | ~adv_id | ~d_valid) begin
        e_valid <= 1'b0; e_writes <= 1'b0; e_op <= 7'd0;
      end else begin
        e_valid <= 1'b1; e_pc <= d_pc; e_a <= rf_a; e_b <= rf_b; e_op <= d_op; e_f3 <= d_f3; e_f7 <= d_f7;
        e_rd <= d_rd; e_rs1 <= d_rs1; e_rs2 <= d_rs2; e_writes <= d_writes & (d_rd != 5'd0);
        e_uses_rs1 <= d_uses_rs1; e_uses_rs2 <= d_uses_rs2; e_is_md <= d_is_md;
        e_shamt <= d_ins[25:20];
        case (d_op)
          OP_ST:              e_imm <= imm_s;
          OP_BR:              e_imm <= imm_b;
          OP_LUI, OP_AUIPC:   e_imm <= imm_u;
          OP_JAL:             e_imm <= imm_j;
          default:            e_imm <= imm_i;
        endcase
      end
    end else begin
      // EX held: keep operands current while their forwarding sources drain
      e_a <= xa;
      e_b <= xb;
    end
  end

  // ---------------- EX ----------------
  // forwarding sources: MEM stage result (non-load) and WB stage result
  reg        m_valid, m_writes, m_load;
  reg [4:0]  m_rd;
  reg [63:0] m_res;
  wire fwd_m_a = m_valid & m_writes & ~m_load & (m_rd == e_rs1);
  wire fwd_m_b = m_valid & m_writes & ~m_load & (m_rd == e_rs2);
  wire fwd_w_a = w_we & (w_rd == e_rs1) & (e_rs1 != 5'd0);
  wire fwd_w_b = w_we & (w_rd == e_rs2) & (e_rs2 != 5'd0);
  assign xa = (e_rs1 == 5'd0) ? 64'd0 : fwd_m_a ? m_res : fwd_w_a ? w_data : e_a;
  assign xb = (e_rs2 == 5'd0) ? 64'd0 : fwd_m_b ? m_res : fwd_w_b ? w_data : e_b;

  wire is_imm   = (e_op == OP_IMM) | (e_op == OP_IMM32);
  wire is_w     = (e_op == OP_IMM32) | (e_op == OP_REG32);
  wire [63:0] opb = is_imm ? e_imm : xb;
  wire sub      = ((e_op == OP_REG) | (e_op == OP_REG32)) & e_f7[5] & (e_f3 == 3'd0);
  wire sra      = e_f7[5] | (is_imm & e_imm[10]);
  wire [5:0] sh = is_imm ? e_shamt : xb[5:0];
  wire [63:0] addsub = sub ? (xa - opb) : (xa + opb);
  wire [31:0] a32 = xa[31:0];
  wire [63:0] sll64 = xa << sh;
  wire [63:0] srl64 = xa >> sh;
  wire [63:0] sra64 = $signed(xa) >>> sh;
  wire [31:0] sll32 = a32 << sh[4:0];
  wire [31:0] srl32 = a32 >> sh[4:0];
  wire [31:0] sra32 = $signed(a32) >>> sh[4:0];
  reg  [63:0] alu;
  always @* begin
    case (e_f3)
      3'd0: alu = addsub;
      3'd1: alu = is_w ? {{32{sll32[31]}}, sll32} : sll64;
      3'd2: alu = {63'd0, $signed(xa) < $signed(opb)};
      3'd3: alu = {63'd0, xa < opb};
      3'd4: alu = xa ^ opb;
      3'd5: alu = is_w ? (sra ? {{32{sra32[31]}}, sra32} : {{32{srl32[31]}}, srl32})
                       : (sra ? sra64 : srl64);
      3'd6: alu = xa | opb;
      default: alu = xa & opb;
    endcase
    if (is_w && e_f3 == 3'd0) alu = {{32{addsub[31]}}, addsub[31:0]};
  end

  // branch
  reg br_t;
  always @* begin
    case (e_f3)
      3'd0: br_t = (xa == xb);
      3'd1: br_t = (xa != xb);
      3'd4: br_t = ($signed(xa) < $signed(xb));
      3'd5: br_t = ($signed(xa) >= $signed(xb));
      3'd6: br_t = (xa < xb);
      default: br_t = (xa >= xb);
    endcase
  end
  assign ex_redirect = e_valid & ((e_op == OP_JAL) | (e_op == OP_JALR) | ((e_op == OP_BR) & br_t));
  assign ex_target = (e_op == OP_JALR) ? ((xa + e_imm) & ~64'd1) : (e_pc + e_imm);

  // multiply (2 cycles: operands captured, then product) and divide (iterative)
  wire is_mul = e_valid & e_is_md & ~e_f3[2];
  wire is_div = e_valid & e_is_md &  e_f3[2];
  reg        mul_phase;            // 1: operands captured, product this cycle
  reg [64:0] mul_a, mul_b;
  wire signed [129:0] mul_p = $signed(mul_a) * $signed(mul_b);
  reg  [63:0] mul_res;
  reg  [2:0]  mul_f3;
  reg         mul_w;
  always @* begin
    case (mul_f3[1:0])
      2'd0: mul_res = mul_w ? {{32{mul_p[31]}}, mul_p[31:0]} : mul_p[63:0];
      default: mul_res = mul_p[127:64];
    endcase
  end
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin mul_phase <= 1'b0; mul_a <= 65'd0; mul_b <= 65'd0; mul_f3 <= 3'd0; mul_w <= 1'b0; end
    else if (!run) mul_phase <= 1'b0;
    else if (is_mul & ~mul_phase) begin
      mul_phase <= 1'b1;
      mul_f3 <= e_f3; mul_w <= is_w;
      // MULH: s x s, MULHSU: s x u, MULHU: u x u, MUL/MULW: low bits (sign irrelevant)
      mul_a <= {(e_f3[1:0] == 2'd1 || e_f3[1:0] == 2'd2) ? xa[63] : 1'b0, xa};
      mul_b <= {(e_f3[1:0] == 2'd1) ? xb[63] : 1'b0, xb};
    end else if (adv_ex) mul_phase <= 1'b0;
  end

  // divider: |a| / |b| restoring, 64 iterations
  reg        div_busy, div_done;
  reg [6:0]  div_cnt;
  reg [63:0] div_q, div_r, div_d;
  reg        div_negq, div_negr, div_rem, div_w, div_by0, div_ovf;
  reg [63:0] div_dividend;
  wire div_signed = ~e_f3[0];
  wire [63:0] dv_a = is_w ? (div_signed ? {{32{xa[31]}}, xa[31:0]} : {32'd0, xa[31:0]}) : xa;
  wire [63:0] dv_b = is_w ? (div_signed ? {{32{xb[31]}}, xb[31:0]} : {32'd0, xb[31:0]}) : xb;
  wire [64:0] div_trial = {div_r[62:0], div_q[63]} - {1'b0, div_d};
  reg  [63:0] div_res;
  always @* begin
    reg [63:0] q, r;
    q = div_negq ? (~div_q + 64'd1) : div_q;
    r = div_negr ? (~div_r + 64'd1) : div_r;
    if (div_by0) begin q = 64'hFFFF_FFFF_FFFF_FFFF; r = div_dividend; end
    else if (div_ovf) begin q = div_dividend; r = 64'd0; end
    div_res = div_rem ? r : q;
    if (div_w) div_res = {{32{div_res[31]}}, div_res[31:0]};
  end
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      div_busy <= 1'b0; div_done <= 1'b0; div_cnt <= 7'd0; div_q <= 64'd0; div_r <= 64'd0; div_d <= 64'd0;
      div_negq <= 1'b0; div_negr <= 1'b0; div_rem <= 1'b0; div_w <= 1'b0; div_by0 <= 1'b0; div_ovf <= 1'b0;
      div_dividend <= 64'd0;
    end else if (!run) begin
      div_busy <= 1'b0; div_done <= 1'b0;
    end else if (is_div & ~div_busy & ~div_done) begin
      div_busy <= 1'b1; div_cnt <= 7'd0;
      div_rem <= e_f3[1]; div_w <= is_w;
      div_dividend <= dv_a;
      div_by0 <= (dv_b == 64'd0);
      div_ovf <= div_signed & (dv_a == 64'h8000_0000_0000_0000) & (dv_b == 64'hFFFF_FFFF_FFFF_FFFF);
      div_negq <= div_signed & (dv_a[63] ^ dv_b[63]);
      div_negr <= div_signed & dv_a[63];
      div_q <= (div_signed & dv_a[63]) ? (~dv_a + 64'd1) : dv_a;
      div_d <= (div_signed & dv_b[63]) ? (~dv_b + 64'd1) : dv_b;
      div_r <= 64'd0;
    end else if (div_busy) begin
      if (div_trial[64]) begin
        div_r <= {div_r[62:0], div_q[63]};
        div_q <= {div_q[62:0], 1'b0};
      end else begin
        div_r <= div_trial[63:0];
        div_q <= {div_q[62:0], 1'b1};
      end
      div_cnt <= div_cnt + 7'd1;
      if (div_cnt == 7'd63) begin div_busy <= 1'b0; div_done <= 1'b1; end
    end else if (div_done & adv_ex) div_done <= 1'b0;
  end

  assign ex_hold = (is_mul & ~mul_phase) | (is_div & ~div_done);

  // memory request from EX
  wire e_load  = e_valid & (e_op == OP_LD);
  wire e_store = e_valid & (e_op == OP_ST);
  wire [63:0] maddr = xa + e_imm;
  reg  [7:0]  be;
  reg  [63:0] wdat;
  always @* begin
    case (e_f3[1:0])
      2'd0: begin be = 8'h01 << maddr[2:0]; wdat = {8{xb[7:0]}}; end
      2'd1: begin be = 8'h03 << maddr[2:0]; wdat = {4{xb[15:0]}}; end
      2'd2: begin be = 8'h0F << maddr[2:0]; wdat = {2{xb[31:0]}}; end
      default: begin be = 8'hFF; wdat = xb; end
    endcase
  end
  assign dreq_go    = (e_load | e_store) & adv_ex & run;
  assign dreq_we    = e_store;
  assign dreq_addr  = maddr;
  assign dreq_wdata = wdat;
  assign dreq_be    = be;

  reg [63:0] e_res;
  always @* begin
    case (e_op)
      OP_LUI:            e_res = e_imm;
      OP_AUIPC:          e_res = e_pc + e_imm;
      OP_JAL, OP_JALR:   e_res = e_pc + 64'd4;
      default:           e_res = e_is_md ? (e_f3[2] ? div_res : mul_res) : alu;
    endcase
  end

  // ---------------- EX/MEM ----------------
  reg [2:0] m_f3;
  reg [2:0] m_off;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      m_valid <= 1'b0; m_writes <= 1'b0; m_load <= 1'b0; m_rd <= 5'd0; m_res <= 64'd0; m_f3 <= 3'd0; m_off <= 3'd0;
    end else if (!run) begin
      m_valid <= 1'b0; m_writes <= 1'b0; m_load <= 1'b0;
    end else if (adv_mem) begin
      if (adv_ex) begin
        m_valid <= e_valid; m_writes <= e_writes; m_load <= e_load; m_rd <= e_rd; m_res <= e_res;
        m_f3 <= e_f3; m_off <= maddr[2:0];
      end else begin
        m_valid <= 1'b0; m_writes <= 1'b0; m_load <= 1'b0;
      end
    end
  end

  // ---------------- MEM ----------------
  assign stall_mem = m_valid & mem_wait;
  wire [63:0] lw = drsp_rdata >> {m_off, 3'b000};
  reg  [63:0] ldata;
  always @* begin
    case (m_f3)
      3'd0: ldata = {{56{lw[7]}}, lw[7:0]};
      3'd1: ldata = {{48{lw[15]}}, lw[15:0]};
      3'd2: ldata = {{32{lw[31]}}, lw[31:0]};
      3'd4: ldata = {56'd0, lw[7:0]};
      3'd5: ldata = {48'd0, lw[15:0]};
      3'd6: ldata = {32'd0, lw[31:0]};
      default: ldata = lw;
    endcase
  end

  // load-use hazard: instruction in ID needs the result of a load currently in EX
  assign ld_use = d_valid & e_load & e_writes &
                  ((d_uses_rs1 & (d_rs1 == e_rd)) | (d_uses_rs2 & (d_rs2 == e_rd)));

  // ---------------- MEM/WB ----------------
  reg        wb_v;
  reg [4:0]  wb_rd;
  reg [63:0] wb_data;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin wb_v <= 1'b0; wb_rd <= 5'd0; wb_data <= 64'd0; end
    else if (!run) wb_v <= 1'b0;
    else begin
      wb_v <= m_valid & m_writes & adv_mem;
      wb_rd <= m_rd;
      wb_data <= m_load ? ldata : m_res;
    end
  end
  assign w_we = wb_v;
  assign w_rd = wb_rd;
  assign w_data = wb_data;
endmodule
