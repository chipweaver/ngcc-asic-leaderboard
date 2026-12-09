// copier: word copies between the rng stream, the object memories and the farm seed slots.
//  src: 0 objmem0, 1 objmem1, 2 rng stream;  dst: 0 objmem0, 1 objmem1, 2 farm seed slot dslot.
// One word at a time (read -> data -> write); nw <= 16 words per job.
module copier (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        go,
  input  logic [1:0]  src,
  input  logic [9:0]  saddr,
  input  logic [1:0]  dst,
  input  logic [9:0]  daddr,
  input  logic [1:0]  dslot,
  input  logic [4:0]  nw,
  output logic        busy,
  // rng
  input  logic        rng_valid,
  output logic        rng_ready,
  input  logic [63:0] rng_data,
  // objmem0 / objmem1 clients
  output logic        o0_req,
  output logic        o0_we,
  output logic [9:0]  o0_addr,
  input  logic        o0_gnt,
  input  logic        o0_rvalid,
  input  logic [63:0] o0_rdata,
  output logic        o1_req,
  output logic        o1_we,
  output logic [9:0]  o1_addr,
  input  logic        o1_gnt,
  input  logic        o1_rvalid,
  input  logic [63:0] o1_rdata,
  output logic [63:0] wdata,
  // seed slot write (stalled while seed_block)
  input  logic        seed_block,
  output logic        seed_we,
  output logic [1:0]  seed_slot,
  output logic [3:0]  seed_word
);
  typedef enum logic [1:0] {C_IDLE, C_RD, C_DAT, C_WR} st_t;
  st_t st;
  logic [1:0] s_q, d_q, sl_q;
  logic [9:0] sa, da;
  logic [4:0] left;
  logic [3:0] wcnt;

  assign busy      = (st != C_IDLE);
  assign rng_ready = (st == C_RD) && (s_q == 2'd2);
  assign o0_req  = ((st == C_RD) && (s_q == 2'd0)) || ((st == C_WR) && (d_q == 2'd0));
  assign o0_we   = (st == C_WR);
  assign o0_addr = (st == C_WR) ? da : sa;
  assign o1_req  = ((st == C_RD) && (s_q == 2'd1)) || ((st == C_WR) && (d_q == 2'd1));
  assign o1_we   = (st == C_WR);
  assign o1_addr = (st == C_WR) ? da : sa;
  assign seed_we   = (st == C_WR) && (d_q == 2'd2) && !seed_block;
  assign seed_slot = sl_q;
  assign seed_word = wcnt;

  logic wgnt;
  assign wgnt = (d_q == 2'd0) ? o0_gnt : (d_q == 2'd1) ? o1_gnt : !seed_block;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st <= C_IDLE; s_q <= '0; d_q <= '0; sl_q <= '0; sa <= '0; da <= '0; left <= '0; wcnt <= '0;
      wdata <= '0;
    end else begin
      case (st)
        C_IDLE: if (go && nw != 5'd0) begin
          st <= C_RD; s_q <= src; d_q <= dst; sl_q <= dslot; sa <= saddr; da <= daddr; left <= nw;
          wcnt <= '0;
        end
        C_RD: begin
          if (s_q == 2'd2) begin
            if (rng_valid) begin wdata <= rng_data; st <= C_WR; end
          end else if ((s_q == 2'd0) ? o0_gnt : o1_gnt) st <= C_DAT;
        end
        C_DAT: begin
          if (o0_rvalid || o1_rvalid) begin
            wdata <= (s_q == 2'd0) ? o0_rdata : o1_rdata; st <= C_WR;
          end
        end
        C_WR: if (wgnt) begin
          sa <= sa + 10'd1; da <= da + 10'd1; wcnt <= wcnt + 4'd1;
          left <= left - 5'd1;
          st <= (left == 5'd1) ? C_IDLE : C_RD;
        end
        default: st <= C_IDLE;
      endcase
    end
  end
endmodule
