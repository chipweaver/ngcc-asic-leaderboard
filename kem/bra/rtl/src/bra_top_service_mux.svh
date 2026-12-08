// One owner controls both actual 1r1w memory ports. Data return latency is real.
if(fe_active)begin
 f_re=fe_f_re;f_ra=fe_f_ra;f_we=fe_f_we && !fe_discard_field;f_wa=fe_f_wa;f_wd=fe_f_wd;
 b_re=fe_b_re;b_ra=fe_b_ra;b_we=fe_b_we;b_wa=fe_b_wa;b_wd=fe_b_wd;b_wm=fe_b_wm;
 h_cmd_valid=(fe_route==0 && fe_rctx!=3)?fe_rqvalid:1'b0;h_cmd_kind=2;h_cmd_ctx=fe_rctx;h_cmd_bytes=fe_rbytes;h_cmd_seed=0;
 h_in_valid=0;h_in_data=0;h_out_ready=(fe_route==1)?fe_rready:1'b0;
 rng_req_valid=(fe_route==0 && fe_rctx==3)?fe_rqvalid:1'b0;rng_req_bytes=fe_rbytes;rng_ready=(fe_route==2)?fe_rready:1'b0;
end

if(hashr_active)begin b_re=hr_b_re;b_ra=hr_b_ra;end

if(ring_active)begin
 f_re=ring_f_re;f_ra=ring_f_ra;f_we=ring_f_we;f_wa=ring_f_wa;f_wd=ring_f_wd;
end
