// Exclusive synchronous single-port vector-memory client.
// Scratch product is linear: words [0,255] bank10, [256,511] bank11.
module bike_poly_engine(
  input wire clk, rst_n, start, op,
  input wire raw_tail_reduction,
  input wire [17:0] r_bits, a_bits, b_bits,
  input wire [3:0] a_bank, b_bank, d_bank,
  input wire [17:0] perm_inv_factor,
  output reg busy, done,
  output reg mem_req, mem_we,
  output reg [3:0] mem_bank,
  output reg [7:0] mem_addr,
  output reg [1023:0] mem_wdata,
  input wire mem_rvalid,
  input wire [1023:0] mem_rdata
);
  localparam [4:0] IDLE=0, CLEAR=1, AR=2, AW=3, BR=4, BW=5,
    CALC=6, LR=7, LW=8, LX=9, HR=10, HW=11, HX=12,
    RPREP=13, RLO=14, RLOW=15, RHI=16, RHIW=17, RACC=18,
    RWRITE=19, PRUN=20, PFLUSH=21, CALCHI=22, CALCMID=23;
  reg [4:0] state;
  reg raw_tail_q;
  reg [17:0] r_q, abits_q, bbits_q, factor_q;
  reg [3:0] abank_q, bbank_q, dbank_q;
  reg [8:0] na, nb, nout, nscratch, i, j, clear_idx, out_idx;
  reg [18:0] product_bits;
  reg [1023:0] av, bv, scratch_old, reduce_acc, gather_low;
  reg [2047:0] leaf_q;
  wire [1023:0] leaf_half_product;
  wire [511:0] leaf_a=(state==CALC)?av[511:0]:
    ((state==CALCHI)?av[1023:512]:(av[511:0]^av[1023:512]));
  wire [511:0] leaf_b=(state==CALC)?bv[511:0]:
    ((state==CALCHI)?bv[1023:512]:(bv[511:0]^bv[1023:512]));
  reg [1:0] fold;
  reg [18:0] gather_start;
  reg [1023:0] gather_value;
  wire [8:0] scratch_idx=i+j;
  wire [8:0] high_idx=scratch_idx+9'd1;
  wire [8:0] gather_idx=gather_start[18:10];
  wire [9:0] gather_shift=gather_start[9:0];
  wire [18:0] gather_next_base=({10'd0,gather_idx}+19'd1)<<10;
  wire need_high=(gather_shift!=0) && (gather_next_base<product_bits);
  // Permutation tags travel with the one-cycle memory response.
  reg [17:0] source_bit;
  reg [10:0] issued, block_bits;
  reg [9:0] pending_source, pending_dest;
  reg [1023:0] perm_word;
  reg [1023:0] flush_word;
  wire [18:0] next_source={1'b0,source_bit}+{1'b0,factor_q};
  wire [18:0] out_base={10'd0,out_idx}<<10;
  wire [18:0] remaining={1'b0,r_q}-out_base;
  bike_clmul #(.WIDTH(512)) u_leaf(.a(leaf_a),.b(leaf_b),.product(leaf_half_product));

  function automatic [1023:0] trim_word;
    input [1023:0] word_in;
    input [17:0] bit_count;
    input [8:0] word_index;
    reg [18:0] base, rem_bits;
    begin
      base={10'd0,word_index}<<10;
      if (base >= {1'b0,bit_count}) trim_word=1024'd0;
      else begin
        rem_bits={1'b0,bit_count}-base;
        if (rem_bits>=1024) trim_word=word_in;
        else trim_word=word_in & ({1024{1'b1}} >> (19'd1024-rem_bits));
      end
    end
  endfunction

  always @* begin
    mem_req=1'b0; mem_we=1'b0; mem_bank=4'd0; mem_addr=8'd0; mem_wdata=1024'd0;
    flush_word=perm_word;
    flush_word[pending_dest]=mem_rdata[pending_source];
    if (rst_n) begin
      case(state)
        CLEAR: begin mem_req=1; mem_we=1; mem_bank=clear_idx[8]?4'd11:4'd10;
          mem_addr=clear_idx[7:0]; end
        AR: begin mem_req=1; mem_bank=abank_q; mem_addr=i[7:0]; end
        BR: begin mem_req=1; mem_bank=bbank_q; mem_addr=j[7:0]; end
        LR: begin mem_req=1; mem_bank=scratch_idx[8]?4'd11:4'd10; mem_addr=scratch_idx[7:0]; end
        LX: begin mem_req=1; mem_we=1; mem_bank=scratch_idx[8]?4'd11:4'd10;
          mem_addr=scratch_idx[7:0]; mem_wdata=scratch_old^leaf_q[1023:0]; end
        HR: begin mem_req=1; mem_bank=high_idx[8]?4'd11:4'd10; mem_addr=high_idx[7:0]; end
        HX: begin mem_req=1; mem_we=1; mem_bank=high_idx[8]?4'd11:4'd10;
          mem_addr=high_idx[7:0]; mem_wdata=scratch_old^leaf_q[2047:1024]; end
        RLO: begin mem_req=1; mem_bank=gather_idx[8]?4'd11:4'd10; mem_addr=gather_idx[7:0]; end
        RHI: begin mem_req=1; mem_bank=(gather_idx+9'd1)>=256?4'd11:4'd10;
          mem_addr=gather_idx[7:0]+8'd1; end
        RWRITE: begin mem_req=1; mem_we=1; mem_bank=dbank_q; mem_addr=out_idx[7:0];
          mem_wdata=trim_word(reduce_acc,r_q,out_idx); end
        PRUN: begin
          mem_req=1; mem_bank=abank_q; mem_addr=source_bit[17:10];
        end
        PFLUSH: begin mem_req=mem_rvalid; mem_we=1; mem_bank=dbank_q; mem_addr=out_idx[7:0];
          mem_wdata=trim_word(flush_word,r_q,out_idx); end
        default: begin end
      endcase
    end
  end

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state<=IDLE; busy<=0; done<=0; raw_tail_q<=0;
      r_q<=0; abits_q<=0; bbits_q<=0; factor_q<=0;
      abank_q<=0; bbank_q<=0; dbank_q<=0;
      na<=0; nb<=0; nout<=0; nscratch<=0; i<=0; j<=0; clear_idx<=0; out_idx<=0;
      product_bits<=0; av<=0; bv<=0; scratch_old<=0; leaf_q<=0;
      reduce_acc<=0; gather_low<=0; gather_value<=0; fold<=0; gather_start<=0;
      source_bit<=0; issued<=0; block_bits<=0; pending_source<=0; pending_dest<=0; perm_word<=0;
    end else begin
      done<=0;
      case(state)
        IDLE: if(start) begin
          busy<=1; raw_tail_q<=raw_tail_reduction; r_q<=r_bits; abits_q<=a_bits; bbits_q<=b_bits;
          abank_q<=a_bank; bbank_q<=b_bank; dbank_q<=d_bank; factor_q<=perm_inv_factor;
          na<=({1'b0,a_bits}+19'd1023)>>10; nb<=({1'b0,b_bits}+19'd1023)>>10;
          nout<=({1'b0,r_bits}+19'd1023)>>10;
          nscratch<=(({1'b0,a_bits}+19'd1023)>>10)+(({1'b0,b_bits}+19'd1023)>>10);
          product_bits<={1'b0,a_bits}+{1'b0,b_bits}-19'd1;
          i<=0; j<=0; clear_idx<=0; out_idx<=0; source_bit<=0; issued<=0; perm_word<=0;
          block_bits<=r_bits>=1024 ? 11'd1024 : {1'b0,r_bits[9:0]};
          if(op) state<=PRUN; else state<=CLEAR;
        end
        CLEAR: if(clear_idx+9'd1==nscratch) state<=AR; else clear_idx<=clear_idx+9'd1;
        AR: state<=AW;
        AW: if(mem_rvalid) begin av<=trim_word(mem_rdata,abits_q,i); state<=BR; end
        BR: state<=BW;
        BW: if(mem_rvalid) begin bv<=trim_word(mem_rdata,bbits_q,j); state<=CALC; end
        CALC: begin leaf_q[1023:0]<=leaf_half_product; state<=CALCHI; end
        CALCHI: begin leaf_q[2047:1024]<=leaf_half_product; state<=CALCMID; end
        CALCMID: begin
          leaf_q<=leaf_q ^ ({1024'd0,(leaf_half_product^leaf_q[1023:0]^leaf_q[2047:1024])}<<512);
          state<=LR;
        end
        LR: state<=LW;
        LW: if(mem_rvalid) begin scratch_old<=mem_rdata; state<=LX; end
        LX: state<=HR;
        HR: state<=HW;
        HW: if(mem_rvalid) begin scratch_old<=mem_rdata; state<=HX; end
        HX: begin
          if(j+9'd1<nb) begin j<=j+9'd1; state<=BR; end
          else if(i+9'd1<na) begin i<=i+9'd1; j<=0; state<=AR; end
          else begin out_idx<=0; fold<=0; reduce_acc<=0; gather_start<=0; state<=RPREP; end
        end
        RPREP: begin
          if(gather_start>=product_bits) begin gather_value<=0; state<=RACC; end
          else state<=RLO;
        end
        RLO: state<=RLOW;
        RLOW: if(mem_rvalid) begin
          gather_low<=mem_rdata;
          if(need_high) state<=RHI;
          else begin gather_value<=mem_rdata >> gather_shift; state<=RACC; end
        end
        RHI: state<=RHIW;
        RHIW: if(mem_rvalid) begin
          gather_value<=({mem_rdata,gather_low} >> gather_shift); state<=RACC;
        end
        RACC: begin
          reduce_acc<=reduce_acc^gather_value;
          // As in the official optimized code, raw c0 folds once and masks; terms >=2r are dropped.
          if(fold==2 || (raw_tail_q && fold==1)) state<=RWRITE;
          else begin fold<=fold+2'd1; gather_start<=gather_start+{1'b0,r_q}; state<=RPREP; end
        end
        RWRITE: begin
          if(out_idx+9'd1==nout) begin busy<=0; done<=1; state<=IDLE; end
          else begin out_idx<=out_idx+9'd1; fold<=0; reduce_acc<=0;
            gather_start<=({10'd0,out_idx}+19'd1)<<10; state<=RPREP; end
        end
        PRUN: begin
          if(mem_rvalid) perm_word[pending_dest]<=mem_rdata[pending_source];
          pending_source<=source_bit[9:0]; pending_dest<=issued[9:0];
          if(next_source>={1'b0,r_q}) source_bit<=next_source-{1'b0,r_q};
          else source_bit<=next_source[17:0];
          issued<=issued+11'd1;
          if(issued+11'd1==block_bits) state<=PFLUSH;
        end
        PFLUSH: if(mem_rvalid) begin
          if(out_idx+9'd1==nout) begin busy<=0; done<=1; state<=IDLE; end
          else begin
            out_idx<=out_idx+9'd1; issued<=0; perm_word<=0;
            if(remaining>2048) block_bits<=11'd1024; else block_bits<=remaining-19'd1024;
            state<=PRUN;
          end
        end
        default: begin busy<=0; state<=IDLE; end
      endcase
    end
  end
endmodule
