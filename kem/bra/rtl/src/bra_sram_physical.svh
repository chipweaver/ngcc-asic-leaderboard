// Include ONLY inside bra_sram_1r1w's SYNTHESIS branch.
// These named physical leaf cells link to the SRAM macro library.
// All clocks, controls, data, addresses and byte masks retain real library arcs.
generate
 if (WIDTH==64 && AW==11 && LANES==8) begin: physical_2048x64
  (* dont_touch = "true" *) vp_sram_2048x64_1r1w macro
   (.clk(clk),.re(re),.ra(ra),.rd(rd),.we(we),.wa(wa),.wd(wd),.wm(wm));
 end else if (WIDTH==128 && AW==9 && LANES==16) begin: physical_512x128
  (* dont_touch = "true" *) vp_sram_512x128_1r1w macro
   (.clk(clk),.re(re),.ra(ra),.rd(rd),.we(we),.wa(wa),.wd(wd),.wm(wm));
 end else if (WIDTH==512 && AW==5 && LANES==64) begin: physical_32x512
  (* dont_touch = "true" *) vp_sram_32x512_1r1w macro
   (.clk(clk),.re(re),.ra(ra),.rd(rd),.we(we),.wa(wa),.wd(wd),.wm(wm));
 end else if (WIDTH==512 && AW==6 && LANES==64) begin: physical_64x512
  (* dont_touch = "true" *) vp_sram_64x512_1r1w macro
   (.clk(clk),.re(re),.ra(ra),.rd(rd),.we(we),.wa(wa),.wd(wd),.wm(wm));
 end else if (WIDTH==256 && AW==6 && LANES==32) begin: physical_64x256
  (* dont_touch = "true" *) vp_sram_64x256_1r1w macro
   (.clk(clk),.re(re),.ra(ra),.rd(rd),.we(we),.wa(wa),.wd(wd),.wm(wm));
 end else begin: unsupported_physical_geometry
  // Intentionally unresolved: unsupported geometry must fail link/check_design.
  VP_UNSUPPORTED_SRAM_GEOMETRY unsupported();
 end
endgenerate
