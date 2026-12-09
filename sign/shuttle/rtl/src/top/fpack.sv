// fpack: ystore rows -> D-bit LSB-first fields (PolyToBytes / pack_sig_zlow) -> objmem1.
// A row (16 coefficients) is exactly 2D bytes, so every row lands at byte off + r*2D and is written
// with byte masks (no bit accumulator across rows).
//  kind 0 (KeyGen sk): b_i >> lg(alpha_b) (DB bits, slot ELL+EM+i), s_j + BS_ENC (5 bits, slot j),
//                      e'_i + BE_ENC (5 bits, slot ELL+i); also sum of squares of s and e'.
//  kind 1 (Sign low bits): z_ELL..z_1 (BS bits), then z_0 (2 bits), each when rdy[slot] is set.
//
// Serial packer: a row is read four times (one read per 4-coefficient group, used in the cycle the
// data returns), the 4 fields (<= 60 bits) are appended to a 3-word bit accumulator that starts at
// the row's byte offset inside its first word; full words are written as they complete, the last
// partial word with a byte mask. About 6-7 cycles per row.
module fpack
  import shuttle_pkg::*;
  import top_pkg::*;
(
  input  logic          clk,
  input  logic          rst_n,
  input  logic [1:0]    lvl,
  input  logic          go,
  input  logic          kind,
  input  logic [15:0]   rdy,
  input  logic [6:0]    z0_cnt,       // Sign: z_0 rows written back so far (descending from R-1)
  output logic          busy,
  output logic [31:0]   sq_s,
  output logic [31:0]   sq_e,
  // ystore read client
  output logic          ys_req,
  output logic [8:0]    ys_addr,
  input  logic          ys_gnt,
  input  logic          ys_rvalid,
  input  logic [255:0]  ys_rdata,
  // objmem1 write client
  output logic          om_req,
  output logic [9:0]    om_addr,
  output logic [63:0]   om_wdata,
  output logic [7:0]    om_wmask,
  input  logic          om_gnt
);
  function automatic logic [8:0] sbase(input logic [3:0] s, input logic [1:0] l);
    case (l)
      2'd0:    return {1'b0, s, 4'd0};
      2'd1:    return {s, 5'd0};
      default: return {s[2:0], 6'd0};
    endcase
  endfunction

  typedef struct packed {
    logic [3:0]  slot;
    logic [3:0]  d;
    logic [1:0]  sh;
    logic [4:0]  add;
    logic [1:0]  sq;      // 0 none, 1 s, 2 e
  } pd_t;

  function automatic pd_t pdesc(input logic k, input logic [3:0] p, input logic [1:0] l);
    pd_t o;
    int em;
    em = f_em(l);
    o = '0;
    if (!k) begin
      if (p < em) begin
        o.slot = 4'(ELL + em + p); o.d = 4'(f_db(l)); o.sh = 2'(f_lgab(l));
      end else if (p < em + ELL) begin
        o.slot = 4'(p - em); o.d = 4'(DS_BITS); o.add = 5'(f_bs_enc(l)); o.sq = 2'd1;
      end else begin
        o.slot = 4'(ELL + (p - em - ELL)); o.d = 4'(DE_BITS); o.add = 5'(f_be_enc(l)); o.sq = 2'd2;
      end
    end else begin
      if (p < ELL) begin
        o.slot = 4'(ELL - p); o.d = 4'(f_rans_bs(l));
      end else begin
        o.slot = 4'd0; o.d = 4'(RANS_B0);
      end
    end
    return o;
  endfunction

  typedef enum logic [1:0] {S_IDLE, S_RDY, S_ROW, S_FL} st_t;
  st_t st;
  logic        knd;
  logic [3:0]  p, np;
  logic [6:0]  r;
  pd_t         pd;
  logic [12:0] a;          // byte address of the current row (incremental, no multiplies)
  logic [12:0] rb2;        // 2D bytes per row
  assign rb2 = {8'd0, pd.d, 1'b0};
  logic        z0p, rowok;
  logic [6:0]  rm1;
  assign rm1   = 7'(f_rows(lvl) - 1);
  assign z0p   = knd && (pd.slot == 4'd0);          // z_0: rows descending, row-level readiness
  assign rowok = !knd || rdy[pd.slot] || (z0p && ((rm1 - r) < z0_cnt));
  assign np    = 4'(knd ? (ELL + 1) : (2 * f_em(lvl) + ELL));
  assign pd    = pdesc(knd, p, lvl);
  assign busy  = (st != S_IDLE);

  // ---------------- group reads ----------------
  logic [2:0]  gi;         // groups requested for this row (0..4)
  logic [1:0]  go_i;       // group of the read in flight / returning
  logic        infl;
  logic [7:0]  acc_n;      // valid bits in the accumulator
  logic [191:0] acc;
  logic [9:0]  wa;         // word address of acc word 0
  logic        first;      // next written word is the first of the row
  logic [2:0]  ng;         // groups appended for this row
  logic [2:0]  b0;         // byte offset of the row start inside its first word

  // ---------------- word writes ----------------
  logic        wfull, wlast;
  assign wfull = (acc_n >= 8'd64);
  assign wlast = (st == S_FL) && !wfull && (acc_n != 8'd0);
  assign om_req   = (st == S_ROW || st == S_FL) && (wfull || wlast);
  assign om_addr  = wa;
  assign om_wdata = acc[63:0];
  always_comb begin
    logic [7:0] lo, hi;
    lo = first ? (8'hFF << b0) : 8'hFF;
    hi = wfull ? 8'hFF : 8'((9'd1 << acc_n[5:3]) - 9'd1);
    om_wmask = lo & hi;
  end
  logic wr;
  assign wr = om_req && om_gnt;

  // ---------------- append ----------------
  logic        app;
  assign app = ys_rvalid && infl;
  logic [59:0] fv;
  logic [6:0]  fbits;
  assign fbits = {1'b0, pd.d, 2'b00};
  always_comb begin
    logic [14:0] f [4];
    for (int i = 0; i < 4; i++) begin
      logic [15:0] v;
      v = ys_rdata[16*(4*go_i + 2'(i)) +: 16];
      f[i] = 15'(v >> pd.sh);
      f[i][4:0] = f[i][4:0] + pd.add;     // add != 0 only for 5-bit fields
    end
    fv = '0;
    case (pd.d)
      4'd2:  for (int i = 0; i < 4; i++) fv[2*i  +: 2]  = f[i][1:0];
      4'd5:  for (int i = 0; i < 4; i++) fv[5*i  +: 5]  = f[i][4:0];
      4'd6:  for (int i = 0; i < 4; i++) fv[6*i  +: 6]  = f[i][5:0];
      4'd7:  for (int i = 0; i < 4; i++) fv[7*i  +: 7]  = f[i][6:0];
      4'd13: for (int i = 0; i < 4; i++) fv[13*i +: 13] = f[i][12:0];
      4'd14: for (int i = 0; i < 4; i++) fv[14*i +: 14] = f[i][13:0];
      default: for (int i = 0; i < 4; i++) fv[15*i +: 15] = f[i][14:0];
    endcase
  end
  logic [7:0]  pos;        // append position after this cycle's word write
  assign pos = !wr ? acc_n : wfull ? acc_n - 8'd64 : 8'd0;
  logic [191:0] placed;
  always_comb begin
    logic [123:0] s1;
    s1 = 124'(fv) << pos[5:0];
    placed = pos[6] ? {4'd0, s1, 64'd0} : {68'd0, s1};
  end
  logic [7:0] acc_n_nx;
  assign acc_n_nx = pos + (app ? {1'b0, fbits} : 8'd0);

  assign ys_req  = (st == S_ROW) && (gi != 3'd4) && (acc_n_nx <= 8'd127);
  assign ys_addr = sbase(pd.slot, lvl) + {2'd0, r};

  // sum of squares of 4 signed coefficients (|v| >= 128 saturates to a value above any bound)
  logic [31:0] gsq;
  always_comb begin
    gsq = '0;
    for (int i = 0; i < 4; i++) begin
      logic signed [15:0] v;
      logic [6:0] m;
      v = $signed(ys_rdata[16*(4*go_i + 2'(i)) +: 16]);
      if (v > 16'sd127 || v < -16'sd127) gsq = gsq + 32'h0010_0000;
      else begin
        m = (v < 0) ? 7'(-v) : 7'(v);
        gsq = gsq + 32'(m * m);
      end
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st <= S_IDLE; knd <= 1'b0; p <= '0; r <= '0; sq_s <= '0; sq_e <= '0;
      gi <= '0; go_i <= '0; infl <= 1'b0; acc_n <= '0; wa <= '0; first <= 1'b0; ng <= '0; b0 <= '0;
      a <= '0;
    end else begin
      if (ys_req && ys_gnt) begin gi <= gi + 3'd1; go_i <= gi[1:0]; end
      infl <= ys_req && ys_gnt;
      if (wr) begin wa <= wa + 10'd1; first <= 1'b0; end
      if (st == S_ROW || st == S_FL) acc_n <= acc_n_nx;
      if (app) begin
        ng <= ng + 3'd1;
        if (pd.sq == 2'd1) sq_s <= sq_s + gsq;
        if (pd.sq == 2'd2) sq_e <= sq_e + gsq;
      end
      case (st)
        S_IDLE: if (go) begin
          st <= S_RDY; knd <= kind; p <= '0; r <= '0; sq_s <= '0; sq_e <= '0;
          a  <= kind ? 13'(f_off_low(lvl) + f_z0lo_bytes(lvl) + (ELL - 1) * f_zs_lo_bytes(lvl))
                     : 13'(f_off_b(lvl, 0));
        end
        S_RDY: if (rowok) begin
          st <= S_ROW; gi <= '0; ng <= '0; first <= 1'b1;
          wa <= a[12:3]; b0 <= a[2:0]; acc_n <= {2'b0, a[2:0], 3'b000};
        end
        S_ROW: if (app && ng == 3'd3) st <= S_FL;
        S_FL: if (acc_n_nx == 8'd0) begin
          if (z0p) begin
            if (r != 7'd0) begin r <= r - 7'd1; st <= S_RDY; a <= a - 13'd4; end
            else st <= S_IDLE;                      // z_0 is the last poly of kind 1
          end else if (r != rm1) begin r <= r + 7'd1; st <= S_RDY; a <= a + rb2; end
          else begin
            if (p + 4'd1 == np) begin r <= '0; st <= S_IDLE; end
            else begin
              p <= p + 4'd1; st <= S_RDY;
              r <= (knd && p + 4'd1 == 4'(ELL)) ? rm1 : 7'd0;
              if (!knd) a <= (p + 4'd1 == 4'(f_em(lvl))) ? 13'(f_off_s(lvl)) : a + rb2;
              else if (p + 4'd1 == 4'(ELL)) a <= 13'(f_off_low(lvl) + 4 * (f_rows(lvl) - 1));
              else a <= a + rb2 - 13'(2 * f_zs_lo_bytes(lvl));
            end
          end
        end
        default: st <= S_IDLE;
      endcase
    end
  end

  always_ff @(posedge clk) begin
    if (st == S_RDY) acc <= '0;
    else if (wr || app) acc <= (wr ? {64'd0, acc[191:64]} : acc) | (app ? placed : 192'd0);
  end
endmodule
