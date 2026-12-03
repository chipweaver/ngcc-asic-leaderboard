`timescale 1ns/1ps
// Command/status controller of yy_dsa_top: accepts one command, starts the KeyGen control core or the
// Sign/Verify engine, completes on the program's DONE write or the engine's done pulse (or immediately
// for an illegal command), holds the result until the next acceptance. Also holds the profile phase
// register written by the control program.
module yy_ctrl (
    input  wire        clk,
    input  wire        rst_n,
    // command / status ports
    input  wire        cmd_valid,
    output reg         cmd_ready,
    input  wire [1:0]  cmd_op,
    input  wire [1:0]  cmd_param,
    input  wire [31:0] cmd_mlen,
    output reg         busy,
    output reg         rslt_valid,
    output reg  [3:0]  rslt_code,
    // to the core / bus
    output reg         core_run,
    output reg         eng_start,    // one-cycle pulse: start the engine for lat_cmd
    input  wire        eng_done,
    input  wire [3:0]  eng_code,
    output reg  [3:0]  lat_cmd,      // {param, op} captured at acceptance
    output reg  [31:0] lat_mlen,
    input  wire        done_we,      // program wrote DONE
    input  wire [3:0]  done_code,
    input  wire        phase_we,
    input  wire [3:0]  phase_wdata
);
  reg [3:0] phase_q;                 // profile phase id (observed by the testbench; no functional use)
  wire accept = cmd_valid & cmd_ready;
  wire illegal = (cmd_op == 2'd3) | (cmd_param == 2'd3);
  reg  ill_pend, eng_run;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      cmd_ready <= 1'b0; busy <= 1'b0; rslt_valid <= 1'b0; rslt_code <= 4'd0; core_run <= 1'b0;
      lat_cmd <= 4'd0; lat_mlen <= 32'd0; phase_q <= 4'd0; ill_pend <= 1'b0; eng_run <= 1'b0; eng_start <= 1'b0;
    end else begin
      eng_start <= 1'b0;
      if (accept) begin
        cmd_ready <= 1'b0; busy <= 1'b1; rslt_valid <= 1'b0; rslt_code <= 4'd0;
        lat_cmd <= {cmd_param, cmd_op}; lat_mlen <= cmd_mlen;
        phase_q <= 4'd0;
        if (illegal) ill_pend <= 1'b1;
        else if (cmd_op == 2'd0) core_run <= 1'b1;
        else begin eng_run <= 1'b1; eng_start <= 1'b1; end
      end else if (ill_pend) begin
        ill_pend <= 1'b0; busy <= 1'b0; rslt_valid <= 1'b1; rslt_code <= 4'd15; cmd_ready <= 1'b1;
      end else if (core_run & done_we) begin
        core_run <= 1'b0; busy <= 1'b0; rslt_valid <= 1'b1; rslt_code <= done_code; cmd_ready <= 1'b1;
        phase_q <= 4'd0;
      end else if (eng_run & eng_done) begin
        eng_run <= 1'b0; busy <= 1'b0; rslt_valid <= 1'b1; rslt_code <= eng_code; cmd_ready <= 1'b1;
      end else if (!busy) begin
        cmd_ready <= 1'b1;
      end
      if (core_run & phase_we & ~done_we) phase_q <= phase_wdata;
    end
  end
endmodule

// Reset synchronizer: asynchronous assertion, synchronous release.
module yy_rst_sync (
    input  wire clk,
    input  wire rst_n_in,
    output wire rst_n_out
);
  reg r1, r2;
  always @(posedge clk or negedge rst_n_in) begin
    if (!rst_n_in) begin r1 <= 1'b0; r2 <= 1'b0; end
    else begin r1 <= 1'b1; r2 <= r1; end
  end
  assign rst_n_out = r2;
endmodule
