// Runtime augmented Gabidulin decoder.  Coefficients are in the polynomial
// basis used by the four reference rbc.h files. Polynomial banks retain the
// entire field degree range, including for rejected/malformed words.
module bag_decoder (
    input wire clk, input wire rst_n, input wire start,
    input wire [1:0] level,
    output reg busy, output reg done, output reg signed [31:0] status,
    output wire [11:0] g_addr, output wire [11:0] word_addr,
    output wire g_rd_en, output wire word_rd_en,
    input wire [96:0] g_data, input wire [96:0] word_data,
    output reg m_wr_en, output reg [4:0] m_wr_addr,
    output reg [96:0] m_wr_data
);
  // Bank numbers: V2,A,interpolant,N0,N1,V0,V1,product,
  // quotient,remainder,numerator.
  // Eleven independent synchronous1RW polynomial banks. Each logical
  // operation issues at most one read per bank, then executes/writes on
  // the following clock. States without polynomial reads retain one cycle.
  wire [96:0] p_read[0:10];
  wire [127:0] p_sram_rdata[0:10];
  reg [10:0] p_en,p_we,read_mask;
  reg [6:0] p_addr[0:10],read_addr[0:10];
  reg [127:0] p_wdata[0:10];
  reg microphase;
  reg read_conflict,write_conflict;
  wire needs_p_read=|read_mask;
  integer read_port,write_port;
  genvar poly_bank;
  generate for(poly_bank=0;poly_bank<11;poly_bank=poly_bank+1)begin:polynomial_banks
    bag_sram #(.AW(7),.DW(128),.BW(8)) polynomial_store(
      .clk(clk),.en(p_en[poly_bank]),.we(p_we[poly_bank]),.addr(p_addr[poly_bank]),
      .wdata(p_wdata[poly_bank]),.wmask(16'hffff),.rdata(p_sram_rdata[poly_bank]));
    assign p_read[poly_bank]=p_sram_rdata[poly_bank][96:0];
  end endgenerate
  // All controller values/intermediates lie in[-2,225]. Signed9 preserves
  // degree -1 and comparisons, and covers two maximum degrees:96+96=192.
  // See range-proof.md. Field/vector data and all SRAM capacities are unchanged.
  reg signed [8:0] degree [0:10];
  // gv,yv,zv,basis,pivots,u0,u1: seven independent synchronous1RW banks.
  // Full logical capacity97 words x97 bits; unused high31 bits are zero.
  wire [96:0] v_read[0:6];
  wire [127:0] v_sram_rdata[0:6];
  reg [6:0] v_en,v_we,v_read_mask;
  reg [6:0] v_addr[0:6],v_read_addr[0:6];
  reg [127:0] v_wdata[0:6];
  reg v_write_conflict;
  integer vector_read_port,vector_write_port;
  wire needs_v_read=|v_read_mask;
  wire needs_read=needs_p_read || needs_v_read;
  reg [96:0] seek_u0,seek_u1,swap_u0,swap_u1;
  genvar vector_bank;
  generate for(vector_bank=0;vector_bank<7;vector_bank=vector_bank+1)begin:vector_banks
    bag_sram #(.AW(7),.DW(128),.BW(8)) vector_store(
      .clk(clk),.en(v_en[vector_bank]),.we(v_we[vector_bank]),.addr(v_addr[vector_bank]),
      .wdata(v_wdata[vector_bank]),.wmask(16'hffff),.rdata(v_sram_rdata[vector_bank]));
    assign v_read[vector_bank]=v_sram_rdata[vector_bank][96:0];
  end endgenerate
  reg [96:0] ann_previous, ann_new, old_n1_previous, old_v1_previous;
  reg signed [8:0] field_m, nprime, length_l, message_k, epsilon;
  reg [96:0] field_mask;
  reg signed [8:0] state, idx, bank_idx, coeff, rank_tail, pivot_bit;
  reg [96:0] candidate, original;
  reg signed [8:0] effective_k;
  reg signed [8:0] ip_ann, ip_int, ip_size, ip_idx, ip_ret;
  reg ip_zero;
  reg [96:0] ann_value, scale;
  reg signed [8:0] eval_bank, eval_idx, eval_ret;
  reg [96:0] eval_power, eval_acc, eval_value;
  reg [96:0] inv_base, inv_value;
  reg signed [8:0] inv_idx, inv_ret;
  reg signed [8:0] row, seek, update_type;
  reg [96:0] e1, e2;
  reg signed [8:0] mul_i, mul_j;
  reg [96:0] mul_power;
  reg signed [8:0] div_a, div_b, div_ret, div_guard, div_shift, root_left;
  reg [96:0] div_inv, div_lead, div_power;
  reg signed [8:0] scan_bank, scan_idx, scan_ret;
  reg [96:0] calc0, calc3;
  reg [96:0] row_hold0, row_hold1, row_hold2;

  localparam IDLE=0, CLEAR=1, ISSUE=2, CAPTURE=3, REDUCE=4,
    NEXT_LOAD=5, BUILD_V2=6, V2_READY=7, Z_NEXT=8, Z_STORE=9,
    START_IP=10, IP_READY=11, START_U=12, U_LEFT=13, U_RIGHT=14,
    ROW_START=15, ROW_SEEK=16, ROW_SWAP=17, ROW_SELECT=18,
    ROW_INVERTED=19, ROW_POLY=20, ROW_COPY=21, ROW_U=22,
    PRODUCT_START=23, PRODUCT_CLEAR=24, PRODUCT_J=25,
    PRODUCT_TERM=26, PRODUCT_DONE=27, FIRST_DIV_DONE=28,
    NUMERATOR=29, SECOND_DIV=30, SECOND_DIV_DONE=31, OUTPUT=32,
    FINISH=33,
    IP_INIT=40, IP_START=41, IP_ANN=42, IP_INTERP=43,
    IP_INVERTED=44, IP_UPDATE=45, IP_COPY=46,
    EV_START=50, EV_LOOP=51,
    INV_START=55, INV_SQUARE=56, INV_MULTIPLY=57,
    DIV_START=60, DIV_CLEAR=61, DIV_INVERTED=62,
    DIV_LOOP=63, DIV_ROOT=64, DIV_TERM_START=65, DIV_TERM=66,
    DIV_SCAN_DONE=67, SCAN=70, ROW_N1=71, ROW_V0=72, ROW_V1=73,
    IP_IC=74, ROW_U2=75, ROW_SWAP_COMMIT=76;

  assign g_addr = {3'b0,idx[8:0]};
  assign word_addr = {3'b0,idx[8:0]};
  assign g_rd_en = (state == ISSUE) && (idx < nprime);
  assign word_rd_en = (state == ISSUE);

  // One shared combinational multiplier and linear squarer. Carryless
  // products are reduced with constant taps before selecting the field.
  function automatic [96:0] fs47_full(input [96:0] a);
    reg [192:0] t; integer i;
    begin
      t=0;
      for(i=0;i<97;i=i+1)t[2*i]=a[i];
      for(i=92;i>=47;i=i-1)begin
        t[i-47]=t[i-47]^t[i]; t[i-42]=t[i-42]^t[i]; t[i]=0;
      end
      fs47_full=t[96:0];
    end
  endfunction
  function automatic [96:0] fs67_full(input [96:0] a);
    reg [192:0] t; integer i;
    begin
      t=0;
      for(i=0;i<97;i=i+1)t[2*i]=a[i];
      for(i=132;i>=67;i=i-1)begin
        t[i-67]=t[i-67]^t[i]; t[i-66]=t[i-66]^t[i]; t[i-65]=t[i-65]^t[i]; t[i-62]=t[i-62]^t[i]; t[i]=0;
      end
      fs67_full=t[96:0];
    end
  endfunction
  function automatic [96:0] fs83_full(input [96:0] a);
    reg [192:0] t; integer i;
    begin
      t=0;
      for(i=0;i<97;i=i+1)t[2*i]=a[i];
      for(i=164;i>=83;i=i-1)begin
        t[i-83]=t[i-83]^t[i]; t[i-81]=t[i-81]^t[i]; t[i-79]=t[i-79]^t[i]; t[i-76]=t[i-76]^t[i]; t[i]=0;
      end
      fs83_full=t[96:0];
    end
  endfunction
  function automatic [96:0] fs97_full(input [96:0] a);
    reg [192:0] t; integer i;
    begin
      t=0;
      for(i=0;i<97;i=i+1)t[2*i]=a[i];
      for(i=192;i>=97;i=i-1)begin
        t[i-97]=t[i-97]^t[i]; t[i-91]=t[i-91]^t[i]; t[i]=0;
      end
      fs97_full=t[96:0];
    end
  endfunction
  // Preserve the complete97-bit result of each original fixed-tap transform.
  // Upper input bits are intentionally retained before the final arbitrary mask.
  function automatic [96:0] fs(input [96:0] a);
    reg [96:0] s47,s67,s83,s97;
    begin
      s47=fs47_full(a);s67=fs67_full(a);
      s83=fs83_full(a);s97=fs97_full(a);
      case(field_m)
        47:fs=s47 & field_mask;
        67:fs=s67 & field_mask;
        83:fs=s83 & field_mask;
        default:fs=s97 & field_mask;
      endcase
    end
  endfunction
  reg [96:0] gf_a, gf_b;
  wire [96:0] gf_product;
  wire gf_valid;
  reg gf_pending,gf_consumes;
  wire read_phase=needs_read && !microphase;
  wire execute_commit=!read_phase && (!gf_consumes || (gf_pending && gf_valid));
  wire gf_start=rst_n && busy && !read_phase && gf_consumes && !gf_pending;
  bag_gf_pipeline gf_service(.clk(clk),.rst_n(rst_n),.start(gf_start),
    .operand_a(gf_a),.operand_b(gf_b),.field_m({23'b0,field_m[8:0]}),.field_mask(field_mask),
    .result(gf_product),.result_valid(gf_valid));
  always @* begin
    gf_consumes=0;
    case(state)
      ROW_INVERTED,ROW_N1,ROW_V0,ROW_V1,ROW_U2,PRODUCT_TERM,
      IP_INVERTED,IP_UPDATE,IP_IC,INV_MULTIPLY,DIV_TERM:gf_consumes=1;
      ROW_POLY:if(update_type==1)gf_consumes=1;
      ROW_U:if(idx<nprime && update_type==1)gf_consumes=1;
      EV_LOOP:if(degree[eval_bank]>=0 && eval_idx<=degree[eval_bank])gf_consumes=1;
      DIV_LOOP:if(degree[9]>=0 && degree[9]>=degree[div_b] && div_guard<=field_m)gf_consumes=1;
      default:begin end
    endcase
  end
  always @(posedge clk or negedge rst_n)begin
    if(!rst_n)gf_pending<=0;
    else begin
      if(gf_start)gf_pending<=1;
      if(gf_pending && gf_valid && execute_commit)gf_pending<=0;
    end
  end
  always @* begin
    gf_a=0; gf_b=0;
    case (state)
      ROW_INVERTED: begin gf_a=v_read[5]; gf_b=inv_value; end
      ROW_POLY: begin gf_a=e1; gf_b=p_read[4]; end
      ROW_N1: begin gf_a=e2; gf_b=p_read[4]; end
      ROW_V0: begin gf_a=e1; gf_b=p_read[6]; end
      ROW_V1: begin gf_a=e2; gf_b=p_read[6]; end
      ROW_U: begin gf_a=e1; gf_b=v_read[6]; end
      ROW_U2: begin gf_a=e2; gf_b=v_read[6]; end
      PRODUCT_TERM: begin gf_a=p_read[4]; gf_b=mul_power; end
      IP_INVERTED: begin gf_a=scale; gf_b=inv_value; end
      IP_UPDATE: begin gf_a=p_read[ip_ann]; gf_b=ann_value; end
      IP_IC: begin gf_a=p_read[ip_ann]; gf_b=scale; end
      EV_LOOP: begin gf_a=p_read[eval_bank]; gf_b=eval_power; end
      INV_MULTIPLY: begin gf_a=inv_value; gf_b=inv_base; end
      DIV_LOOP: begin
        if(degree[9]>=0) gf_a=p_read[9];
        gf_b=div_inv;
      end
      DIV_TERM: begin gf_a=p_read[div_b]; gf_b=div_power; end
      default: begin gf_a=0; gf_b=0; end
    endcase
  end

  task automatic store_row(input [96:0] c0,input [96:0] c1,
                           input [96:0] c2,input [96:0] c3);
    begin
      // Retain the old predecessor before overwriting it. qexp coefficient j
      // depends only on old coefficient j-1, so no temporary polynomial is needed.
      old_n1_previous<=p_read[4]; old_v1_previous<=p_read[6];
       
       
      if(c0!=0) degree[3]<=coeff;
      if(c1!=0) degree[4]<=coeff;
      if(c2!=0) degree[5]<=coeff;
      if(c3!=0) degree[6]<=coeff;
      if(coeff+1==field_m) begin idx<=row+1; state<=ROW_U; end
      else begin coeff<=coeff+1; state<=ROW_POLY; end
    end
  endtask

  task automatic evaluate(input integer b, input [96:0] x,
                           input integer destination);
    begin
      eval_bank<=b; eval_power<=x; eval_acc<=0;
      eval_idx<=0; eval_ret<=destination; state<=EV_START;
    end
  endtask
  task automatic invert(input [96:0] x, input integer destination);
    begin inv_base<=x; inv_ret<=destination; state<=INV_START; end
  endtask
  task automatic scan(input integer b, input integer destination);
    begin scan_bank<=b; scan_idx<=field_m-1;
      scan_ret<=destination; state<=SCAN; end
  endtask
  task automatic divide(input integer a, input integer b,
                        input integer destination);
    begin div_a<=a; div_b<=b; div_ret<=destination; state<=DIV_START; end
  endtask

  always @* begin
    read_mask=0;read_conflict=0;
    for(read_port=0;read_port<11;read_port=read_port+1)read_addr[read_port]=0;
    case(state)
    ROW_POLY:begin
      if(read_mask[3] && read_addr[3]!=(coeff))read_conflict=1;
      read_mask[3]=1;read_addr[3]=coeff;
      if(read_mask[4] && read_addr[4]!=(coeff))read_conflict=1;
      read_mask[4]=1;read_addr[4]=coeff;
      if(read_mask[5] && read_addr[5]!=(coeff))read_conflict=1;
      read_mask[5]=1;read_addr[5]=coeff;
      if(read_mask[6] && read_addr[6]!=(coeff))read_conflict=1;
      read_mask[6]=1;read_addr[6]=coeff;
    end
    ROW_N1:begin
      if(read_mask[3] && read_addr[3]!=(coeff))read_conflict=1;
      read_mask[3]=1;read_addr[3]=coeff;
      if(read_mask[4] && read_addr[4]!=(coeff))read_conflict=1;
      read_mask[4]=1;read_addr[4]=coeff;
    end
    ROW_V0:begin
      if(read_mask[6] && read_addr[6]!=(coeff))read_conflict=1;
      read_mask[6]=1;read_addr[6]=coeff;
    end
    ROW_V1:begin
      if(read_mask[4] && read_addr[4]!=(coeff))read_conflict=1;
      read_mask[4]=1;read_addr[4]=coeff;
      if(read_mask[5] && read_addr[5]!=(coeff))read_conflict=1;
      read_mask[5]=1;read_addr[5]=coeff;
      if(read_mask[6] && read_addr[6]!=(coeff))read_conflict=1;
      read_mask[6]=1;read_addr[6]=coeff;
    end
    PRODUCT_TERM:begin
      if(read_mask[4] && read_addr[4]!=(mul_i))read_conflict=1;
      read_mask[4]=1;read_addr[4]=mul_i;
      if(read_mask[7] && read_addr[7]!=(mul_i+mul_j))read_conflict=1;
      read_mask[7]=1;read_addr[7]=mul_i+mul_j;
    end
    NUMERATOR:begin
      if(read_mask[8] && read_addr[8]!=(coeff))read_conflict=1;
      read_mask[8]=1;read_addr[8]=coeff;
      if(read_mask[2] && read_addr[2]!=(coeff))read_conflict=1;
      read_mask[2]=1;read_addr[2]=coeff;
    end
    OUTPUT:begin
      if(read_mask[8] && read_addr[8]!=(idx))read_conflict=1;
      read_mask[8]=1;read_addr[8]=idx;
    end
    IP_UPDATE:begin
      if(read_mask[ip_ann] && read_addr[ip_ann]!=(coeff))read_conflict=1;
      read_mask[ip_ann]=1;read_addr[ip_ann]=coeff;
    end
    IP_IC:begin
      if(read_mask[ip_ann] && read_addr[ip_ann]!=(coeff))read_conflict=1;
      read_mask[ip_ann]=1;read_addr[ip_ann]=coeff;
      if(read_mask[ip_int] && read_addr[ip_int]!=(coeff))read_conflict=1;
      read_mask[ip_int]=1;read_addr[ip_int]=coeff;
    end
    EV_LOOP:begin
      if(read_mask[eval_bank] && read_addr[eval_bank]!=(eval_idx))read_conflict=1;
      read_mask[eval_bank]=1;read_addr[eval_bank]=eval_idx;
    end
    DIV_TERM_START:begin
      if(read_mask[8] && read_addr[8]!=(div_shift))read_conflict=1;
      read_mask[8]=1;read_addr[8]=div_shift;
    end
    DIV_TERM:begin
      if(read_mask[div_b] && read_addr[div_b]!=(coeff))read_conflict=1;
      read_mask[div_b]=1;read_addr[div_b]=coeff;
      if(read_mask[9] && read_addr[9]!=(coeff+div_shift))read_conflict=1;
      read_mask[9]=1;read_addr[9]=coeff+div_shift;
    end
    SCAN:begin
      if(read_mask[scan_bank] && read_addr[scan_bank]!=(scan_idx))read_conflict=1;
      read_mask[scan_bank]=1;read_addr[scan_bank]=scan_idx;
    end
    PRODUCT_J:if(degree[4]>=0 && mul_j<=degree[1])begin
      if(read_mask[1] && read_addr[1]!=(mul_j))read_conflict=1;
      read_mask[1]=1;read_addr[1]=mul_j;
    end
    DIV_CLEAR:begin
      if(read_mask[div_a] && read_addr[div_a]!=(coeff))read_conflict=1;
      read_mask[div_a]=1;read_addr[div_a]=coeff;
      if(coeff+1==field_m)begin
        if(read_mask[div_b] && read_addr[div_b]!=(degree[div_b]))read_conflict=1;
        read_mask[div_b]=1;read_addr[div_b]=degree[div_b];
      end
    end
    DIV_LOOP:if(degree[9]>=0 && degree[9]>=degree[div_b] && div_guard<=field_m)begin
      if(read_mask[9] && read_addr[9]!=(degree[9]))read_conflict=1;
      read_mask[9]=1;read_addr[9]=degree[9];
    end
    default:begin end
    endcase
  end

  // Read requests share the polynomial read/execute microphase. No bank
  // has two addresses in a phase; ROW_SWAP serializes its two writes.
  always @* begin
    v_read_mask=0;
    for(vector_read_port=0;vector_read_port<7;vector_read_port=vector_read_port+1)
      v_read_addr[vector_read_port]=0;
    case(state)
      REDUCE:if(candidate!=0 && candidate[pivot_bit])begin
        v_read_mask[4]=1;v_read_addr[4]=pivot_bit;
      end
      Z_NEXT:if(idx<nprime)begin v_read_mask[1]=1;v_read_addr[1]=idx;end
      START_U:if(idx<nprime)begin v_read_mask[0]=1;v_read_addr[0]=idx;end
      U_LEFT:begin v_read_mask[0]=1;v_read_addr[0]=idx;end
      U_RIGHT:begin v_read_mask[2]=1;v_read_addr[2]=idx;end
      ROW_SEEK:if(seek<nprime)begin
        v_read_mask[5]=1;v_read_addr[5]=seek;
        v_read_mask[6]=1;v_read_addr[6]=seek;
      end
      ROW_SWAP:if(seek!=row)begin
        v_read_mask[5]=1;v_read_addr[5]=row;
        v_read_mask[6]=1;v_read_addr[6]=row;
      end
      ROW_SELECT:begin v_read_mask[6]=1;v_read_addr[6]=row;end
      ROW_INVERTED:begin v_read_mask[5]=1;v_read_addr[5]=row;end
      ROW_U:if(idx<nprime)begin
        v_read_mask[5]=1;v_read_addr[5]=idx;
        v_read_mask[6]=1;v_read_addr[6]=idx;
      end
      ROW_U2:begin v_read_mask[6]=1;v_read_addr[6]=idx;end
      IP_START:if(ip_idx!=ip_size)begin
        if(ip_zero)begin v_read_mask[3]=1;v_read_addr[3]=ip_idx;end
        else begin v_read_mask[0]=1;v_read_addr[0]=ip_idx;end
      end
      IP_ANN:if(eval_value!=0 && !ip_zero)begin v_read_mask[0]=1;v_read_addr[0]=ip_idx;end
      IP_INTERP:begin v_read_mask[2]=1;v_read_addr[2]=ip_idx;end
      default:begin end
    endcase
  end

  always_comb begin
    v_en=0;v_we=0;v_write_conflict=0;
    for(vector_write_port=0;vector_write_port<7;vector_write_port=vector_write_port+1)begin
      v_addr[vector_write_port]=0;v_wdata[vector_write_port]=0;
    end
    if(needs_read && !microphase)begin
      v_en=v_read_mask;
      for(vector_write_port=0;vector_write_port<7;vector_write_port=vector_write_port+1)
        v_addr[vector_write_port]=v_read_addr[vector_write_port];
    end else if(execute_commit)begin
      case(state)
        CLEAR:if(bank_idx==0)begin
          v_en[4]=1;v_we[4]=1;v_addr[4]=coeff;v_wdata[4]=0;
        end
        CAPTURE:if(idx<nprime)begin
          v_en[0]=1;v_we[0]=1;v_addr[0]=idx;v_wdata[0]={31'b0,(g_data & field_mask)};
          v_en[1]=1;v_we[1]=1;v_addr[1]=idx;v_wdata[1]={31'b0,(word_data & field_mask)};
        end
        REDUCE:if(candidate!=0 && candidate[pivot_bit] && v_read[4]==0)begin
          v_en[4]=1;v_we[4]=1;v_addr[4]=pivot_bit;v_wdata[4]={31'b0,candidate};
          v_en[3]=1;v_we[3]=1;v_addr[3]=rank_tail;v_wdata[3]={31'b0,original};
        end
        Z_STORE:begin
          v_en[2]=1;v_we[2]=1;v_addr[2]=idx;v_wdata[2]={31'b0,eval_value};
        end
        U_LEFT:begin
          v_en[5]=1;v_we[5]=1;v_addr[5]=idx;v_wdata[5]={31'b0,eval_value};
        end
        U_RIGHT:begin
          v_en[6]=1;v_we[6]=1;v_addr[6]=idx;v_wdata[6]={31'b0,(eval_value^v_read[2])};
        end
        ROW_SWAP:if(seek!=row)begin
          v_en[5]=1;v_we[5]=1;v_addr[5]=row;v_wdata[5]={31'b0,seek_u0};
          v_en[6]=1;v_we[6]=1;v_addr[6]=row;v_wdata[6]={31'b0,seek_u1};
        end
        ROW_SWAP_COMMIT:begin
          v_en[5]=1;v_we[5]=1;v_addr[5]=seek;v_wdata[5]={31'b0,swap_u0};
          v_en[6]=1;v_we[6]=1;v_addr[6]=seek;v_wdata[6]={31'b0,swap_u1};
        end
        ROW_U:begin
          case(idx<nprime)
          1'b1:begin
            case(update_type)
            32'd1:begin
              v_en[5]=1;v_we[5]=1;v_addr[5]=idx;v_wdata[5]={31'b0,(fs(v_read[6])^gf_product)};
            end
            32'd2:begin
              v_en[6]=1;v_we[6]=1;v_addr[6]=idx;v_wdata[6]={31'b0,fs(v_read[6])};
            end
            default:begin end
            endcase
          end
          default:begin end
          endcase
        end
        ROW_U2:begin
          v_en[6]=1;v_we[6]=1;v_addr[6]=idx;v_wdata[6]={31'b0,(row_hold0^gf_product)};
        end
        default:begin end
      endcase
    end
    if(!rst_n)begin v_en=0;v_we=0;end
  end

  always_comb begin
    p_en=0;p_we=0;write_conflict=0;
    for(write_port=0;write_port<11;write_port=write_port+1)begin p_addr[write_port]=0;p_wdata[write_port]=0;end
    if(needs_read && !microphase)begin
      p_en=read_mask;
      for(write_port=0;write_port<11;write_port=write_port+1)p_addr[write_port]=read_addr[write_port];
    end else if(execute_commit)begin
      case(state)
    CLEAR:begin
      if(p_en[bank_idx])write_conflict=1;
      p_en[bank_idx]=1;p_we[bank_idx]=1;p_addr[bank_idx]=coeff;p_wdata[bank_idx]={31'b0,(97'b0)};
    end
    IP_READY:begin
      if(p_en[3])write_conflict=1;
      p_en[3]=1;p_we[3]=1;p_addr[3]=0;p_wdata[3]={31'b0,(97'b1)};
      if(p_en[6])write_conflict=1;
      p_en[6]=1;p_we[6]=1;p_addr[6]=0;p_wdata[6]={31'b0,(97'b1)};
    end
    ROW_POLY:begin
      case(update_type)
      32'd2:begin
      if(p_en[3])write_conflict=1;
      p_en[3]=1;p_we[3]=1;p_addr[3]=coeff;p_wdata[3]={31'b0,((coeff==0)?97'b0:fs(old_n1_previous))};
      if(p_en[4])write_conflict=1;
      p_en[4]=1;p_we[4]=1;p_addr[4]=coeff;p_wdata[4]={31'b0,(p_read[3])};
      if(p_en[5])write_conflict=1;
      p_en[5]=1;p_we[5]=1;p_addr[5]=coeff;p_wdata[5]={31'b0,((coeff==0)?97'b0:fs(old_v1_previous))};
      if(p_en[6])write_conflict=1;
      p_en[6]=1;p_we[6]=1;p_addr[6]=coeff;p_wdata[6]={31'b0,(p_read[5])};
      end
      default:begin end
      endcase
    end
    ROW_V1:begin
      if(p_en[3])write_conflict=1;
      p_en[3]=1;p_we[3]=1;p_addr[3]=coeff;p_wdata[3]={31'b0,(row_hold0)};
      if(p_en[4])write_conflict=1;
      p_en[4]=1;p_we[4]=1;p_addr[4]=coeff;p_wdata[4]={31'b0,(row_hold1)};
      if(p_en[5])write_conflict=1;
      p_en[5]=1;p_we[5]=1;p_addr[5]=coeff;p_wdata[5]={31'b0,(row_hold2)};
      if(p_en[6])write_conflict=1;
      p_en[6]=1;p_we[6]=1;p_addr[6]=coeff;p_wdata[6]={31'b0,(p_read[5]^gf_product)};
    end
    PRODUCT_CLEAR:begin
      if(p_en[7])write_conflict=1;
      p_en[7]=1;p_we[7]=1;p_addr[7]=coeff;p_wdata[7]={31'b0,(97'b0)};
    end
    PRODUCT_TERM:begin
      if(p_en[7])write_conflict=1;
      p_en[7]=1;p_we[7]=1;p_addr[7]=mul_i+mul_j;p_wdata[7]={31'b0,(p_read[7]^gf_product)};
    end
    NUMERATOR:begin
      if(p_en[10])write_conflict=1;
      p_en[10]=1;p_we[10]=1;p_addr[10]=coeff;p_wdata[10]={31'b0,(p_read[8]^p_read[2])};
    end
    IP_INIT:begin
      if(p_en[ip_ann])write_conflict=1;
      p_en[ip_ann]=1;p_we[ip_ann]=1;p_addr[ip_ann]=coeff;p_wdata[ip_ann]={31'b0,((coeff==0)?97'b1:97'b0)};
      case(!ip_zero)
      1'b1:begin
        if(p_en[ip_int])write_conflict=1;
        p_en[ip_int]=1;p_we[ip_int]=1;p_addr[ip_int]=coeff;p_wdata[ip_int]={31'b0,(97'b0)};
      end
      default:begin end
      endcase
    end
    IP_UPDATE:begin
      case(ip_zero)
      1'b1:begin
      if(p_en[ip_ann])write_conflict=1;
      p_en[ip_ann]=1;p_we[ip_ann]=1;p_addr[ip_ann]=coeff;p_wdata[ip_ann]={31'b0,(gf_product^((coeff==0)?97'b0:fs(ann_previous)))};
      end
      default:begin end
      endcase
    end
    IP_IC:begin
      if(p_en[ip_int])write_conflict=1;
      p_en[ip_int]=1;p_we[ip_int]=1;p_addr[ip_int]=coeff;p_wdata[ip_int]={31'b0,(p_read[ip_int]^gf_product)};
      if(p_en[ip_ann])write_conflict=1;
      p_en[ip_ann]=1;p_we[ip_ann]=1;p_addr[ip_ann]=coeff;p_wdata[ip_ann]={31'b0,(ann_new)};
    end
    DIV_CLEAR:begin
      if(p_en[8])write_conflict=1;
      p_en[8]=1;p_we[8]=1;p_addr[8]=coeff;p_wdata[8]={31'b0,(97'b0)};
      if(p_en[9])write_conflict=1;
      p_en[9]=1;p_we[9]=1;p_addr[9]=coeff;p_wdata[9]={31'b0,(p_read[div_a])};
    end
    DIV_TERM_START:begin
      if(p_en[8])write_conflict=1;
      p_en[8]=1;p_we[8]=1;p_addr[8]=div_shift;p_wdata[8]={31'b0,(p_read[8]^div_lead)};
    end
    DIV_TERM:begin
      if(p_en[9])write_conflict=1;
      p_en[9]=1;p_we[9]=1;p_addr[9]=coeff+div_shift;p_wdata[9]={31'b0,(p_read[9]^gf_product)};
    end
    default:begin end
      endcase
    end
    if(!rst_n)begin p_en=0;p_we=0;end
  end
`ifndef SYNTHESIS
  reg [96:0] p_initialized[0:10],v_initialized[0:6];
  integer check_bank;
  always @(posedge clk or negedge rst_n) begin
    if(!rst_n)begin
      for(check_bank=0;check_bank<11;check_bank=check_bank+1)p_initialized[check_bank]<=0;
      for(check_bank=0;check_bank<7;check_bank=check_bank+1)v_initialized[check_bank]<=0;
    end else if(state==IDLE && start)begin
      for(check_bank=0;check_bank<11;check_bank=check_bank+1)p_initialized[check_bank]<=0;
      for(check_bank=0;check_bank<7;check_bank=check_bank+1)v_initialized[check_bank]<=0;
    end else begin
      if(gf_valid && !gf_pending)$fatal(1,"GF result without matching pending request");
      if(gf_pending && (!busy || !gf_consumes || !microphase))$fatal(1,"GF operation lost held execute context");
      if(!execute_commit && !read_phase && (p_en!=0 || v_en!=0))$fatal(1,"physical access during GF wait");
      if(state==ROW_POLY && update_type!==32'd1 && update_type!==32'd2)
        $fatal(1,"ROW_POLY requires ROW_SELECT update_type1 or2");
      if(read_conflict)$fatal(1,"two polynomial addresses in one physical read phase");
      if(write_conflict || v_write_conflict)$fatal(1,"two writes to one physical bank");
      for(check_bank=0;check_bank<11;check_bank=check_bank+1)begin
        if(p_en[check_bank])begin
          if(p_addr[check_bank]>=97)$fatal(1,"polynomial address exceeds capacity");
          if(p_we[check_bank])begin
            if(needs_read && !microphase)$fatal(1,"polynomial write in read phase");
            p_initialized[check_bank][p_addr[check_bank]]<=1;
          end else begin
            if(!needs_read || microphase)$fatal(1,"polynomial read outside read phase");
            if(!p_initialized[check_bank][p_addr[check_bank]])$fatal(1,"uninitialized polynomial read");
          end
        end
      end
      for(check_bank=0;check_bank<7;check_bank=check_bank+1)begin
        if(v_en[check_bank])begin
          if(v_addr[check_bank]>=97)$fatal(1,"vector address exceeds capacity bank%0d state%0d",check_bank,state);
          if(v_we[check_bank])begin
            if(needs_read && !microphase)$fatal(1,"vector write in read phase");
            v_initialized[check_bank][v_addr[check_bank]]<=1;
          end else begin
            if(!needs_read || microphase)$fatal(1,"vector read outside read phase");
            if(!v_initialized[check_bank][v_addr[check_bank]])$fatal(1,"uninitialized vector read bank%0d addr%0d state%0d",check_bank,v_addr[check_bank],state);
          end
        end
      end
    end
  end
`endif

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state<=IDLE; microphase<=0; busy<=0; done<=0; status<=0;
      m_wr_en<=0; m_wr_addr<=0; m_wr_data<=0;
      idx<=0; field_m<=47; nprime<=46; length_l<=100;
      message_k<=3; epsilon<=33;
      field_mask<=97'h7fffffffffff;
    end else begin
      done<=0; m_wr_en<=0;
      if(read_phase) microphase<=1;
      else if(execute_commit)begin
      microphase<=0;
      case (state)
        IDLE: if (start) begin
          busy<=1; status<=0; idx<=0; bank_idx<=0; coeff<=0;
          rank_tail<=0;
          case (level)
            0: begin field_m<=47; nprime<=46; length_l<=100;
              message_k<=3; epsilon<=33;
              field_mask<=(97'b1<<47)-1; end
            1: begin field_m<=67; nprime<=67; length_l<=156;
              message_k<=4; epsilon<=51;
              field_mask<=(97'b1<<67)-1; end
            2: begin field_m<=83; nprime<=83; length_l<=210;
              message_k<=5; epsilon<=66;
              field_mask<=(97'b1<<83)-1; end
            3: begin field_m<=97; nprime<=97; length_l<=225;
              message_k<=6; epsilon<=73;
              field_mask<={97{1'b1}}; end
          endcase
          state<=CLEAR;
        end
        CLEAR: begin
          

          if (coeff+1==field_m) begin
            degree[bank_idx]<=-1; coeff<=0;
            if (bank_idx==10) state<=ISSUE;
            else bank_idx<=bank_idx+1;
          end else coeff<=coeff+1;
        end
        ISSUE: state<=CAPTURE;
        CAPTURE: begin
          if (idx<nprime) begin

            state<=NEXT_LOAD;
          end else if ((word_data & field_mask)==0) state<=NEXT_LOAD;
          // The reference checks capacity BEFORE checking dependence.
          else if (rank_tail>=epsilon) begin status<=-3; state<=FINISH; end
          else begin
            candidate<=word_data & field_mask;
            original<=word_data & field_mask;
            pivot_bit<=field_m-1; state<=REDUCE;
          end
        end
        REDUCE: begin
          if (candidate==0) state<=NEXT_LOAD;
          else if (candidate[pivot_bit]) begin
            if (v_read[4]!=0) begin
              candidate<=candidate ^ v_read[4];
              if (pivot_bit==0) state<=NEXT_LOAD;
              else pivot_bit<=pivot_bit-1;
            end else begin
              rank_tail<=rank_tail+1;
              state<=NEXT_LOAD;
            end
          end else if (pivot_bit==0) state<=NEXT_LOAD;
          else pivot_bit<=pivot_bit-1;
        end
        NEXT_LOAD: if (idx+1==length_l) state<=BUILD_V2;
                   else begin idx<=idx+1; state<=ISSUE; end
        BUILD_V2: begin
          effective_k<=message_k+rank_tail;
          ip_ann<=0; ip_int<=2; ip_size<=rank_tail;
          ip_zero<=1; ip_ret<=V2_READY; coeff<=0; state<=IP_INIT;
        end
        V2_READY: begin idx<=0; state<=Z_NEXT; end
        Z_NEXT: if (idx==nprime) state<=START_IP;
                else evaluate(0,v_read[1],Z_STORE);
        Z_STORE: begin idx<=idx+1; state<=Z_NEXT; end
        START_IP: begin
          ip_ann<=1; ip_int<=2; ip_size<=effective_k;
          ip_zero<=0; ip_ret<=IP_READY; coeff<=0; state<=IP_INIT;
        end
        IP_READY: begin
           degree[3]<=0;
           degree[6]<=0;
          idx<=0; state<=START_U;
        end
        START_U: if (idx==nprime) begin row<=effective_k; state<=ROW_START; end
                 else evaluate(1,v_read[0],U_LEFT);
        U_LEFT: begin evaluate(2,v_read[0],U_RIGHT); end
        U_RIGHT: begin idx<=idx+1; state<=START_U; end
        ROW_START: if (row>=nprime) state<=PRODUCT_START;
                   else begin seek<=row; state<=ROW_SEEK; end
        ROW_SEEK: if (seek==nprime) state<=PRODUCT_START;
                  else if ((v_read[5]!=0)&&(v_read[6]==0)) seek<=seek+1;
                  else begin
                    seek_u0<=v_read[5];seek_u1<=v_read[6];state<=ROW_SWAP;
                  end
        ROW_SWAP: begin
          if (seek!=row) begin
            // Read row, write row<-seek. Commit the other address next edge.
            swap_u0<=v_read[5];swap_u1<=v_read[6];state<=ROW_SWAP_COMMIT;
          end else state<=ROW_SELECT;
        end
        ROW_SWAP_COMMIT: state<=ROW_SELECT;
        ROW_SELECT: begin
          if (v_read[6]!=0) begin
            update_type<=1; e1<=v_read[6]; invert(v_read[6],ROW_INVERTED);
          end else begin
            update_type<=2; coeff<=0;
            degree[3]<=-1; degree[4]<=-1;
            degree[5]<=-1; degree[6]<=-1;
            state<=ROW_POLY;
          end
        end
        ROW_INVERTED: begin
          e2<=gf_product; coeff<=0;
          degree[3]<=-1; degree[4]<=-1;
          degree[5]<=-1; degree[6]<=-1;
          state<=ROW_POLY;
        end
        ROW_POLY: begin
          case(update_type)
          1: begin
            row_hold0<=gf_product ^ ((coeff==0)?97'b0:fs(old_n1_previous));
            state<=ROW_N1;
          end
          default: begin
            store_row((coeff==0)?97'b0:fs(old_n1_previous),p_read[3],
                      (coeff==0)?97'b0:fs(old_v1_previous),p_read[5]);
          end
          endcase
        end
        ROW_N1: begin row_hold1<=p_read[3]^gf_product; state<=ROW_V0; end
        ROW_V0: begin
          row_hold2<=gf_product ^ ((coeff==0)?97'b0:fs(old_v1_previous));
          state<=ROW_V1;
        end
        ROW_V1: store_row(row_hold0,row_hold1,row_hold2,p_read[5]^gf_product);
        ROW_U: begin
          case(idx==nprime)
          1'b1: begin row<=row+1; state<=ROW_START; end
          default: begin
            case(update_type)
            1: begin
              row_hold0<=v_read[5];
              state<=ROW_U2;
            end
            default: begin idx<=idx+1; end
            endcase
          end
          endcase
        end
        ROW_U2: begin idx<=idx+1; state<=ROW_U; end
        PRODUCT_START: begin
          if ((degree[4]>=0)&&(degree[1]>=0)&&
              (degree[4]+degree[1]>=field_m)) begin status<=-3; state<=FINISH; end
          else begin coeff<=0; degree[7]<=-1; state<=PRODUCT_CLEAR; end
        end
        PRODUCT_CLEAR: begin
          
          if (coeff+1==field_m) begin mul_j<=0; state<=PRODUCT_J; end
          else coeff<=coeff+1;
        end
        PRODUCT_J: if ((degree[4]<0)||(mul_j>degree[1])) begin
            scan(7,PRODUCT_DONE);
          end else begin mul_i<=0; mul_power<=p_read[1]; state<=PRODUCT_TERM; end
        PRODUCT_TERM: begin
          
          if (mul_i==degree[4]) begin mul_j<=mul_j+1; state<=PRODUCT_J; end
          else begin mul_i<=mul_i+1; mul_power<=fs(mul_power); end
        end
        PRODUCT_DONE: divide(7,6,FIRST_DIV_DONE);
        FIRST_DIV_DONE: if (degree[9]>=0) begin status<=-1; state<=FINISH; end
                        else begin coeff<=0; degree[10]<=-1; state<=NUMERATOR; end
        NUMERATOR: begin
          calc0=p_read[8]^p_read[2]; 
          if (calc0!=0) degree[10]<=coeff;
          if (coeff+1==field_m) state<=SECOND_DIV;
          else coeff<=coeff+1;
        end
        SECOND_DIV: divide(10,0,SECOND_DIV_DONE);
        SECOND_DIV_DONE: if (degree[9]>=0) begin status<=-1; state<=FINISH; end
                         else begin idx<=0; state<=OUTPUT; end
        OUTPUT: begin
          m_wr_en<=1; m_wr_addr<=idx[4:0]; m_wr_data<=p_read[8];
          if (idx+1==message_k) state<=FINISH;
          else idx<=idx+1;
        end
        FINISH: begin busy<=0; done<=1; state<=IDLE; end

        // Shared interpolation engine. The original basis vectors are retained
        // in encounter order; elimination is used solely to decide independence.
        IP_INIT: begin
          

          if (coeff+1==field_m) begin
            degree[ip_ann]<=0;
            if (!ip_zero) degree[ip_int]<=-1;
            ip_idx<=0; state<=IP_START;
          end else coeff<=coeff+1;
        end
        IP_START: if (ip_idx==ip_size) state<=ip_ret;
          else if (ip_zero) evaluate(ip_ann,v_read[3],IP_ANN);
          else evaluate(ip_ann,v_read[0],IP_ANN);
        IP_ANN: if (eval_value==0) begin status<=-1; state<=FINISH; end
          else begin
            ann_value<=eval_value;
            if (ip_zero) begin coeff<=0; state<=IP_UPDATE; end
            else evaluate(ip_int,v_read[0],IP_INTERP);
          end
        IP_INTERP: begin scale<=eval_value^v_read[2]; invert(ann_value,IP_INVERTED); end
        IP_INVERTED: begin
          scale<=gf_product; coeff<=0;
          degree[ip_int]<=-1; state<=IP_UPDATE;
        end
        IP_UPDATE: begin
          calc3=gf_product;
          if(coeff!=0) calc3=calc3^fs(ann_previous);
          ann_new<=calc3; ann_previous<=p_read[ip_ann];
          if(!ip_zero) state<=IP_IC;
          else begin
            
            if(coeff==ip_idx+1) begin
              degree[ip_ann]<=ip_idx+1; ip_idx<=ip_idx+1; state<=IP_START;
            end else coeff<=coeff+1;
          end
        end
        IP_IC: begin
          calc3=p_read[ip_int]^gf_product;
           
          if(calc3!=0) degree[ip_int]<=coeff;
          if(coeff==ip_idx+1) begin
            degree[ip_ann]<=ip_idx+1; ip_idx<=ip_idx+1; state<=IP_START;
          end else begin coeff<=coeff+1; state<=IP_UPDATE; end
        end

        EV_START: if (degree[eval_bank]<0) begin eval_value<=0; state<=eval_ret; end
                  else state<=EV_LOOP;
        EV_LOOP: begin
          calc0=eval_acc^gf_product;
          if (eval_idx==degree[eval_bank]) begin eval_value<=calc0; state<=eval_ret; end
          else begin eval_acc<=calc0; eval_power<=fs(eval_power); eval_idx<=eval_idx+1; end
        end
        INV_START: begin
          // x^(2^m-2): m-1 multiply/square iterations and a final square.
          inv_value<=inv_base; inv_idx<=1; state<=INV_SQUARE;
        end
        INV_SQUARE: begin
          inv_value<=fs(inv_value);
          if (inv_idx==field_m-1) state<=inv_ret;
          else state<=INV_MULTIPLY;
        end
        INV_MULTIPLY: begin
          inv_value<=gf_product; inv_idx<=inv_idx+1; state<=INV_SQUARE;
        end

        // Left composition division: a = b o quotient + remainder. A lead
        // coefficient needs the b.degree-th Frobenius root before subtraction.
        DIV_START: if (degree[div_b]<0) begin status<=-3; state<=FINISH; end
          else begin coeff<=0; degree[8]<=-1; div_guard<=0; state<=DIV_CLEAR; end
        DIV_CLEAR: begin
           
          if (coeff+1==field_m) begin
            degree[9]<=degree[div_a];
            invert(p_read[div_b],DIV_INVERTED);
          end else coeff<=coeff+1;
        end
        DIV_INVERTED: begin div_inv<=inv_value; state<=DIV_LOOP; end
        DIV_LOOP: if ((degree[9]<0)||(degree[9]<degree[div_b])) scan(8,div_ret);
          else if (div_guard>field_m) begin status<=-7; state<=FINISH; end
          else begin
            div_shift<=degree[9]-degree[div_b];
            div_lead<=gf_product;
            root_left<=(degree[div_b]==0)?0:field_m-degree[div_b]; state<=DIV_ROOT;
          end
        DIV_ROOT: if (root_left==0) state<=DIV_TERM_START;
                  else begin div_lead<=fs(div_lead); root_left<=root_left-1; end
        DIV_TERM_START: begin
          
          coeff<=0; div_power<=div_lead; state<=DIV_TERM;
        end
        DIV_TERM: begin
          
          if (coeff==degree[div_b]) begin div_guard<=div_guard+1; scan(9,DIV_SCAN_DONE); end
          else begin coeff<=coeff+1; div_power<=fs(div_power); end
        end
        DIV_SCAN_DONE: if (div_guard>field_m) begin status<=-7; state<=FINISH; end
                       else state<=DIV_LOOP;
        SCAN: if (p_read[scan_bank]!=0) begin
            degree[scan_bank]<=scan_idx; state<=scan_ret;
          end else if (scan_idx==0) begin degree[scan_bank]<=-1; state<=scan_ret; end
          else scan_idx<=scan_idx-1;
        default: begin status<=-1; state<=FINISH; end
      endcase
      end else microphase<=1;
    end
  end
endmodule
