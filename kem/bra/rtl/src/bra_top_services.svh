reg fe_cmd_valid;wire fe_cmd_ready,fe_done;reg [2:0] fe_kind;reg [11:0] fe_f0,fe_f1,fe_fd;reg [15:0] fe_b0,fe_b1,fe_length;reg [1:0] fe_ctx;

localparam [11:0] B_META=12'hf00;
reg fe_discard_field;
wire fe_meta_begin,fe_meta_basis_we,fe_meta_mask_we,fe_meta_commit;
wire [1:0] fe_meta_level;wire [7:0] fe_meta_n;wire [3:0] fe_meta_rank;
wire [2:0] fe_meta_basis_index;wire [126:0] fe_meta_basis_data;
wire [7:0] fe_meta_mask_index,fe_meta_mask_data;
wire ring_f_re,ring_f_we,ring_start_ready,ring_busy;
wire [11:0] ring_f_ra,ring_f_wa;wire [127:0] ring_f_wd;
wire fe_b_re,fe_b_we,fe_f_re,fe_f_we;wire [12:0] fe_b_ra,fe_b_wa;wire [11:0] fe_f_ra,fe_f_wa;wire [63:0] fe_b_wd;wire [7:0] fe_b_wm;wire [127:0] fe_f_wd;
// Central memory and arithmetic service wiring. Ownership is latched by caller.
reg f_re,f_we;reg [11:0] f_ra,f_wa;reg [127:0] f_wd;wire [127:0] f_rd;
reg b_re,b_we;reg [12:0] b_ra,b_wa;reg [63:0] b_wd;reg [7:0] b_wm;wire [63:0] b_rd;
bra_field_sram_3bank u_fields(.clk(clk),.re(f_re),.ra(f_ra[10:0]),.rd(f_rd),.we(f_we),.wa(f_wa[10:0]),.wd(f_wd),.wm(16'hffff));
bra_sram_1r1w #(.WIDTH(64),.AW(11)) u_bytes(.clk(clk),.re(b_re),.ra(b_ra[10:0]),.rd(b_rd),.we(b_we),.wa(b_wa[10:0]),.wd(b_wd),.wm(b_wm));
reg rank_start,rank_in_valid;reg [126:0] rank_in_data;wire rank_in_ready,rank_done;wire [6:0] rank_result;
wire d_rank_start,d_rank_valid;wire [8:0] d_rank_length;wire [126:0] d_rank_data;
bra_rank_engine u_rank(.clk(clk),.rst_n(rst_n),.start(dec_active?d_rank_start:rank_start),.length(dec_active?d_rank_length:rank_len[8:0]),.in_valid(dec_active?d_rank_valid:((vr_rank_mode&&fe_active)?fe_f_we:rank_in_valid)),.in_ready(rank_in_ready),.in_data(dec_active?d_rank_data:((vr_rank_mode&&fe_active)?fe_f_wd[126:0]:rank_in_data)),.done(rank_done),.rank(rank_result));
wire [2158:0] pool_z,dec_ma,dec_mb,front_ma,front_mb,ring_ma,ring_mb;
wire [2158:0] pool_a=dec_active?dec_ma:(fe_active?front_ma:(ring_active?ring_ma:2159'b0));
wire [2158:0] pool_b=dec_active?dec_mb:(fe_active?front_mb:(ring_active?ring_mb:2159'b0));
bra_gf_pool #(.LANES(17)) u_pool(.clk(clk),.rst_n(rst_n),.level(level),.a(pool_a),.b(pool_b),.z(pool_z));
reg [126:0] mul_a,mul_b;wire [126:0] mul_z=pool_z[126:0];
reg ring_start;wire ring_done;
wire ring_invalidate=cmd_accept || (fe_cmd_valid && fe_cmd_ready && fe_kind==0 && fe_fd==B_META);
bra_ring_lowrank u_ring(.clk(clk),.rst_n(rst_n),.invalidate(ring_invalidate),
 .meta_begin(fe_meta_begin),.meta_level(fe_meta_level),.meta_n(fe_meta_n),.meta_rank(fe_meta_rank),
 .basis_we(fe_meta_basis_we),.basis_index(fe_meta_basis_index),.basis_data(fe_meta_basis_data),
 .mask_we(fe_meta_mask_we),.mask_index(fe_meta_mask_index),.mask_data(fe_meta_mask_data),.meta_commit(fe_meta_commit),
 .start(ring_start),.level(level),.n(n[7:0]),.a_base(ring_a[11:0]),.c_base(ring_c[11:0]),
 .start_ready(ring_start_ready),.busy(ring_busy),.done(ring_done),
 .f_re(ring_f_re),.f_ra(ring_f_ra),.f_rd(f_rd),.f_we(ring_f_we),.f_wa(ring_f_wa),.f_wd(ring_f_wd),
 .mul_a(ring_ma),.mul_b(ring_mb),.mul_z(pool_z));
reg h_cmd_valid;wire h_cmd_ready;reg [1:0] h_cmd_kind,h_cmd_ctx;reg [15:0] h_cmd_bytes;reg [511:0] h_cmd_seed;
reg h_in_valid;wire h_in_ready;reg [63:0] h_in_data;wire h_out_valid;reg h_out_ready;wire [63:0] h_out_data;wire h_done;
bra_hash_drng_fast u_hash(.clk(clk),.rst_n(rst_n),.cmd_valid(h_cmd_valid),.cmd_ready(h_cmd_ready),.cmd_kind(h_cmd_kind),.cmd_ctx(h_cmd_ctx),.cmd_bytes(h_cmd_bytes),.cmd_seed(h_cmd_seed),.in_valid(h_in_valid),.in_ready(h_in_ready),.in_data(h_in_data),.out_valid(h_out_valid),.out_ready(h_out_ready),.out_data(h_out_data),.done(h_done));


wire fe_rqvalid,fe_rqready,fe_rvalid,fe_rready,fe_rdone;wire [1:0] fe_rctx;wire [15:0] fe_rbytes;wire [63:0] fe_rdata;
bra_stream_frontend_lowrank #(.META_FD(B_META)) u_front(.clk(clk),.rst_n(rst_n),.cmd_valid(fe_cmd_valid),.cmd_ready(fe_cmd_ready),.cmd_kind(fe_kind),.cmd_level(level),.arg_f0(fe_f0),.arg_f1(fe_f1),.arg_fd(fe_fd),.arg_b0(fe_b0),.arg_b1(fe_b1),.arg_len(fe_length),.arg_ctx(fe_ctx),.done(fe_done),.b_re(fe_b_re),.b_we(fe_b_we),.b_ra(fe_b_ra),.b_wa(fe_b_wa),.b_wd(fe_b_wd),.b_wm(fe_b_wm),.b_rd(b_rd),.f_re(fe_f_re),.f_we(fe_f_we),.f_ra(fe_f_ra),.f_wa(fe_f_wa),.f_wd(fe_f_wd),.f_rd(f_rd),.rnd_req_valid(fe_rqvalid),.rnd_req_ready(fe_rqready),.rnd_req_ctx(fe_rctx),.rnd_req_bytes(fe_rbytes),.rnd_valid(fe_rvalid),.rnd_ready(fe_rready),.rnd_data(fe_rdata),.rnd_done(fe_rdone),.mul_a(front_ma),.mul_b(front_mb),.mul_z(pool_z),
 .meta_begin(fe_meta_begin),.meta_level(fe_meta_level),.meta_n(fe_meta_n),.meta_rank(fe_meta_rank),
 .meta_basis_we(fe_meta_basis_we),.meta_basis_index(fe_meta_basis_index),.meta_basis_data(fe_meta_basis_data),
 .meta_mask_we(fe_meta_mask_we),.meta_mask_index(fe_meta_mask_index),.meta_mask_data(fe_meta_mask_data),.meta_commit(fe_meta_commit));
always @(posedge clk or negedge rst_n)begin
 if(!rst_n)fe_discard_field<=0;
 else if(cmd_accept)fe_discard_field<=0;
 else if(fe_cmd_valid && fe_cmd_ready)fe_discard_field<=((fe_kind==0 || fe_kind==1) && fe_fd==B_META);
 else if(fe_done)fe_discard_field<=0;
end
// Source routing retains one complete semantic Generate at a time.
reg [1:0] fe_route;reg [15:0] fe_raw_remaining;reg fe_raw_done;
assign fe_rqready=fe_active && fe_route==0 && ((fe_rctx==3)?rng_req_ready:h_cmd_ready);
assign fe_rvalid=fe_active && ((fe_route==1 && h_out_valid)||(fe_route==2 && rng_valid));
assign fe_rdata=fe_route==2?rng_data:h_out_data;
assign fe_rdone=fe_active && (fe_raw_done || (fe_route==1 && h_done));
always @(posedge clk or negedge rst_n)begin
 if(!rst_n)begin fe_route<=0;fe_raw_remaining<=0;fe_raw_done<=0;end
 else begin
  fe_raw_done<=0;
  if(cmd_accept)begin fe_route<=0;fe_raw_remaining<=0;end
  else if(fe_active)begin
   if(fe_route==0 && fe_rqvalid && fe_rqready)begin
    fe_route<=(fe_rctx==3)?2:1;fe_raw_remaining<=fe_rbytes;
   end
   if(fe_route==1 && h_done)fe_route<=0;
   if(fe_route==2 && rng_valid && fe_rready)begin
    if(fe_raw_remaining<=8)begin fe_route<=0;fe_raw_remaining<=0;fe_raw_done<=1;end
    else fe_raw_remaining<=fe_raw_remaining-8;
   end
  end
 end
end
reg dec_start,dec_load_valid,dec_out_ready;reg [1:0] dec_load_kind;reg [7:0] dec_load_index;reg [127:0] dec_load_data;
wire dec_load_ready,dec_out_valid,dec_done,dec_explicit_fail;wire [2:0] dec_out_index;wire [127:0] dec_out_data;
bra_decoder_fast u_dec(.clk(clk),.rst_n(rst_n),.start(dec_start),.level(level),.load_valid(dec_load_valid),.load_ready(dec_load_ready),.load_kind(dec_load_kind),.load_index(dec_load_index),.load_data(dec_load_data),.out_valid(dec_out_valid),.out_ready(dec_out_ready),.out_index(dec_out_index),.out_data(dec_out_data),.done(dec_done),.explicit_fail(dec_explicit_fail),.mul_a(dec_ma),.mul_b(dec_mb),.mul_z(pool_z),.rank_start(d_rank_start),.rank_length(d_rank_length),.rank_in_valid(d_rank_valid),.rank_in_data(d_rank_data),.rank_in_ready(rank_in_ready),.rank_done(rank_done),.rank_result(rank_result));

reg auto_rank_seen;
always @(posedge clk or negedge rst_n)begin
 if(!rst_n)auto_rank_seen<=0;
 else if(rank_start && !dec_active)auto_rank_seen<=0;
 else if(rank_done && !dec_active)auto_rank_seen<=1;
end
reg hashr_start;wire hr_done,hr_valid,hr_b_re;wire [12:0] hr_b_ra;wire [63:0] hr_data;
wire [15:0] hash_view2=hash_variant?ctcanbase:16'd11648;
wire [15:0] hash_view2_len=hash_variant?ctlen[15:0]:16'd64;
bra_hash_reader u_hash_reader(.clk(clk),.rst_n(rst_n),.start(hashr_start),.segment_bases({hash_view2,16'd11264,pkbase[15:0]}),.segment_lengths({hash_view2_len,vk[15:0],pklen[15:0]}),.done(hr_done),.b_re(hr_b_re),.b_ra(hr_b_ra),.b_rd(b_rd),.out_valid(hr_valid),.out_ready(h_in_ready),.out_data(hr_data));
