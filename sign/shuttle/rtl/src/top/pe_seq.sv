// pe_seq: PE microcode engine with two threads sharing the poly_engine.
//  Thread A (pe_ucode_a) and thread B (pe_ucode_b) each step through a straight-line program from
//  their entry address, wait for the instruction's event, then issue PE commands (LOAD/STORE also
//  start the matching stream source / sink) or perform the pseudo op. Thread A has issue priority;
//  the programs use disjoint PE buffers and synchronise through events (EV_TDONE: thread B ended).
//  Instructions are fetched into a register (one cycle after every pc change), events are
//  registered by the caller. While a UO_TREAD runs (thread A only, thread B has ended) the PE
//  command port belongs to irs_glue (READ commands).
module pe_seq
  import shuttle_pkg::*;
  import top_pkg::*;
  import pe_ucode_pkg::*;
(
  input  logic        clk,
  input  logic        rst_n,
  input  logic [1:0]  lvl,
  // control
  input  logic        start,          // pulse: run both threads from their entries
  input  logic [9:0]  entry_a,
  input  logic [9:0]  entry_b,
  input  logic        redirect,       // pulse: thread A continues at entry_a, thread B stops
  input  logic        halt,           // level: both threads stop at the next instruction boundary
  output logic        running,        // a program is active
  output logic        idle,           // not running and PE, source and sink idle
  // events
  input  logic [15:0] ev_ast,
  input  logic [15:0] ev_ys,
  input  logic [15:0] ev_bh,
  input  logic        ev_crdy,
  input  logic        ev_fdone,
  input  logic        ev_gdone,
  output logic        sig_valdone,
  output logic        sig_gstream,
  // PE command port
  output logic        cmd_valid,
  input  logic        cmd_ready,
  output logic [3:0]  cmd_op,
  output logic [1:0]  cmd_nsel,
  output logic [1:0]  cmd_pa,
  output logic [1:0]  cmd_pb,
  output logic [4:0]  cmd_bufa,
  output logic [4:0]  cmd_bufb,
  output logic [4:0]  cmd_bufd,
  output logic        cmd_a_ast,
  output logic        cmd_acc,
  output logic        cmd_neg,
  output logic        cmd_rev,
  output logic [8:0]  cmd_ast_base,
  output logic [9:0]  cmd_idx,
  // TREAD hand-off (irs_glue)
  output logic        tread_go,
  output logic [4:0]  tread_b1,
  output logic [4:0]  tread_b2,
  input  logic        tread_busy,
  input  logic        irs_cmd_valid,
  input  logic [4:0]  irs_cmd_buf,
  input  logic [1:0]  irs_cmd_pc,
  input  logic [9:0]  irs_cmd_idx,
  output logic        irs_cmd_ready,
  // stream source / sink control
  output logic        ld_go,
  output logic [2:0]  ld_src,
  output logic [3:0]  ld_sarg,
  input  logic        ld_busy,
  output logic        sk_go,
  output logic [2:0]  sk_snk,
  output logic [3:0]  sk_sarg,
  input  logic        sk_busy
);
  // ---------------- thread state ----------------
  logic [9:0] pc_a, pc_b, pf_a, pf_b;     // pc and pc of the fetched instruction
  logic       run_a, run_b, tr_q, tr_wait;
  uop_t       u_a, u_b;
  logic       fa, fb;                     // fetched instruction is current
  assign fa = (pf_a == pc_a);
  assign fb = (pf_b == pc_b);

  function automatic logic [1:0] pcode(input logic [1:0] ps, input logic [1:0] l);
    case (ps)
      PS_P1:   return 2'd2;
      PS_P2:   return 2'd1;
      default: return l;
    endcase
  endfunction

  function automatic logic evok_f(input uop_t u, input logic [15:0] ast, input logic [15:0] ys,
                                  input logic [15:0] bh, input logic crdy, input logic fdone,
                                  input logic gdone, input logic tdone);
    case (u.wt)
      EV_AST:   return ast[u.warg];
      EV_YS:    return ys[u.warg];
      EV_CRDY:  return crdy;
      EV_FDONE: return fdone;
      EV_GDONE: return gdone;
      EV_BH:    return bh[u.warg];
      EV_TDONE: return tdone;
      default:  return 1'b1;
    endcase
  endfunction

  function automatic logic is_pe_f(input uop_t u); return (u.op >= 4'd1) && (u.op <= 4'd9); endfunction
  function automatic logic is_ld_f(input uop_t u); return u.op == 4'd5; endfunction
  function automatic logic is_st_f(input uop_t u); return (u.op == 4'd6) || (u.op == 4'd7); endfunction

  logic quiet;       // PE, source and sink idle
  assign quiet = cmd_ready && !ld_busy && !sk_busy;

  // a PE command may issue when the PE is idle and the source / sink it needs are free
  logic rdy_a, rdy_b, pe_a, pe_b, res_a, res_b, go_a, go_b;
  assign rdy_a = run_a && fa && !tr_q && !halt && !redirect &&
                 evok_f(u_a, ev_ast, ev_ys, ev_bh, ev_crdy, ev_fdone, ev_gdone, !run_b);
  assign rdy_b = run_b && fb && !tr_q && !halt && !redirect &&
                 evok_f(u_b, ev_ast, ev_ys, ev_bh, ev_crdy, ev_fdone, ev_gdone, !run_b);
  assign pe_a  = is_pe_f(u_a);
  assign pe_b  = is_pe_f(u_b);
  assign res_a = cmd_ready && !(is_ld_f(u_a) && ld_busy) && !sk_busy;
  assign res_b = cmd_ready && !(is_ld_f(u_b) && ld_busy) && !sk_busy;
  always_comb begin
    go_a = 1'b0;
    if (rdy_a) begin
      if (pe_a) go_a = res_a;
      else if (u_a.op == UO_WAIT || u_a.op == UO_JMP) go_a = 1'b1;
      else go_a = quiet;                             // END, SIG, TREAD
    end
    go_b = 1'b0;
    if (rdy_b) begin
      if (pe_b) go_b = res_b && !(go_a && pe_a);     // thread A has priority on the PE
      else if (u_b.op == UO_WAIT || u_b.op == UO_JMP) go_b = 1'b1;
      else go_b = quiet && !(go_a && pe_a);          // END, SIG
    end
  end

  // ---------------- PE command mux ----------------
  logic ua, ub;                 // a PE command issues this cycle from thread A / B
  assign ua = go_a && pe_a;
  assign ub = go_b && pe_b;
  uop_t u;
  assign u = ub ? u_b : u_a;
  logic [8:0] ast_base;
  always_comb begin
    case (lvl)
      2'd0:    ast_base = {1'b0, u.aslot, 4'd0};
      2'd1:    ast_base = {u.aslot, 5'd0};
      default: ast_base = {u.aslot[2:0], 6'd0};
    endcase
  end
  always_comb begin
    cmd_valid    = 1'b0;
    cmd_op       = u.op;
    cmd_nsel     = lvl;
    cmd_pa       = pcode(u.pa, lvl);
    cmd_pb       = pcode(u.pb, lvl);
    cmd_bufa     = u.ba;
    cmd_bufb     = u.bb;
    cmd_bufd     = u.bd;
    cmd_a_ast    = u.ast;
    cmd_acc      = u.acc;
    cmd_neg      = u.neg;
    cmd_rev      = u.rev;
    cmd_ast_base = ast_base;
    cmd_idx      = '0;
    irs_cmd_ready = 1'b0;
    if (tr_q) begin
      cmd_valid     = irs_cmd_valid;
      cmd_op        = 4'd9;
      cmd_pa        = irs_cmd_pc;
      cmd_bufa      = irs_cmd_buf;
      cmd_idx       = irs_cmd_idx;
      cmd_a_ast     = 1'b0;
      cmd_acc       = 1'b0;
      cmd_neg       = 1'b0;
      cmd_rev       = 1'b0;
      irs_cmd_ready = cmd_ready;
    end else begin
      cmd_valid = ua || ub;
    end
  end

  assign ld_go   = (ua || ub) && is_ld_f(u);
  assign ld_src  = u.src;
  assign ld_sarg = u.sarg;
  assign sk_go   = (ua || ub) && is_st_f(u);
  assign sk_snk  = u.snk;
  assign sk_sarg = u.sarg;
  assign tread_b1 = u_a.ba;
  assign tread_b2 = u_a.bb;

  assign sig_valdone = (go_a && (u_a.op == UO_SIG) && (u_a.sig == SG_VALDONE)) ||
                       (go_b && (u_b.op == UO_SIG) && (u_b.sig == SG_VALDONE));
  assign sig_gstream = (go_a && (u_a.op == UO_SIG) && (u_a.sig == SG_GSTREAM)) ||
                       (go_b && (u_b.op == UO_SIG) && (u_b.sig == SG_GSTREAM));
  assign tread_go    = go_a && (u_a.op == UO_TREAD);

  // ---------------- fetch ----------------
  always_ff @(posedge clk) begin
    u_a <= pe_ucode_a(pc_a);
    u_b <= pe_ucode_b(pc_b);
  end

  // ---------------- sequencing ----------------
  // start / entries are registered (timing: start comes from the top-level attempt control);
  // the program begins one cycle later and running / idle cover the pending start.
  logic       st_q;
  logic [9:0] ea_q, eb_q;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) st_q <= 1'b0;
    else        st_q <= start;
  end
  always_ff @(posedge clk) begin
    if (start) begin ea_q <= entry_a; eb_q <= entry_b; end
  end
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      pc_a <= '0; pc_b <= '0; pf_a <= 10'h3FF; pf_b <= 10'h3FF;
      run_a <= 1'b0; run_b <= 1'b0; tr_q <= 1'b0; tr_wait <= 1'b0;
    end else begin
      pf_a <= pc_a;
      pf_b <= pc_b;
      if (st_q) begin
        pc_a <= ea_q; pc_b <= eb_q; run_a <= 1'b1; run_b <= 1'b1;
        pf_a <= ~ea_q; pf_b <= ~eb_q;
        tr_q <= 1'b0; tr_wait <= 1'b0;
      end else begin
        // thread A
        if (run_a) begin
          if (tr_q) begin
            // wait for irs_glue to start (tread_busy) and finish
            if (tread_busy) tr_wait <= 1'b1;
            else if (tr_wait && cmd_ready) begin tr_q <= 1'b0; tr_wait <= 1'b0; pc_a <= pc_a + 10'd1; end
          end else if (redirect) begin
            pc_a <= entry_a; pf_a <= ~entry_a;
          end else if (halt) begin
            run_a <= 1'b0;
          end else if (go_a) begin
            case (u_a.op)
              UO_END:   run_a <= 1'b0;
              UO_JMP:   pc_a <= u_a.jt;
              UO_TREAD: tr_q <= 1'b1;
              default:  pc_a <= pc_a + 10'd1;
            endcase
          end
        end
        // thread B
        if (run_b) begin
          if (redirect || halt) begin
            run_b <= 1'b0;
          end else if (go_b) begin
            case (u_b.op)
              UO_END:  run_b <= 1'b0;
              UO_JMP:  pc_b <= u_b.jt;
              default: pc_b <= pc_b + 10'd1;
            endcase
          end
        end
      end
    end
  end

  assign running = run_a || run_b || st_q;
  assign idle    = !run_a && !run_b && !st_q && quiet;

  logic unused;
  assign unused = ^{u_b.ba, u_b.bb, tread_busy};
endmodule
