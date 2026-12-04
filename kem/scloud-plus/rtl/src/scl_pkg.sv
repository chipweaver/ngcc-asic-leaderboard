`timescale 1ns/1ps
// Scloud+ level parameters (runtime-selected, SHAKE family) and shared constants.
package scl_pkg;
  // level index: 0 = Scloudplus-128, 1 = Scloudplus-192, 2 = Scloudplus-256
  localparam int FAM_SHAKE = 1;
  localparam int OP_KEYGEN = 0, OP_ENC = 1, OP_DEC = 2;

  function automatic [11:0] p_n(input [2:0] l);       // m = n
    case (l) 3'd0: p_n = 12'd608; 3'd1: p_n = 12'd832; default: p_n = 12'd1184; endcase
  endfunction
  function automatic [4:0] p_mbar(input [2:0] l);
    p_mbar = (l == 3'd0) ? 5'd8 : 5'd12;
  endfunction
  function automatic [4:0] p_nbar(input [2:0] l);
    p_nbar = (l == 3'd0) ? 5'd8 : 5'd11;
  endfunction
  function automatic [11:0] p_rb(input [2:0] l);      // row bytes n*10/8
    case (l) 3'd0: p_rb = 12'd760; 3'd1: p_rb = 12'd1040; default: p_rb = 12'd1480; endcase
  endfunction
  function automatic [15:0] p_pkesk(input [2:0] l);   // pke_sk bytes = PKOFF
    case (l) 3'd0: p_pkesk = 16'd1216; 3'd1: p_pkesk = 16'd2288; default: p_pkesk = 16'd3256; endcase
  endfunction
  function automatic [15:0] p_pkb(input [2:0] l);     // packed B bytes = pk - 16
    case (l) 3'd0: p_pkb = 16'd6080; 3'd1: p_pkb = 16'd11440; default: p_pkb = 16'd16280; endcase
  endfunction
  function automatic [7:0] p_hb(input [2:0] l);       // hash/z/coins bytes
    p_hb = 8'd64;
  endfunction
  function automatic [6:0] p_ss(input [2:0] l);       // l/8
    case (l) 3'd0: p_ss = 7'd16; 3'd1: p_ss = 7'd24; default: p_ss = 7'd32; endcase
  endfunction
  function automatic [8:0] p_c2b(input [2:0] l);      // C2 bytes
    p_c2b = (l == 3'd0) ? 9'd80 : 9'd165;
  endfunction
  function automatic [3:0] p_sbd(input [2:0] l);      // secret bd
    case (l) 3'd0: p_sbd = 4'd4; 3'd1: p_sbd = 4'd2; default: p_sbd = 4'd6; endcase
  endfunction
  function automatic [3:0] p_ebd(input [2:0] l);      // error bd
    p_ebd = (l == 3'd2) ? 4'd6 : 4'd2;
  endfunction
  // sampler XOF: 1 = SHAKE256, 0 = SHAKE128
  function automatic p_samp256(input [2:0] l);
    p_samp256 = (l == 3'd2);
  endfunction
  function automatic [2:0] p_tau(input [2:0] l);
    p_tau = (l == 3'd2) ? 3'd4 : 3'd3;
  endfunction
  function automatic p_rbw(input [2:0] l);            // RBW128 code
    p_rbw = (l == 3'd2);
  endfunction
  function automatic p_bw32(input [2:0] l);
    p_bw32 = (l == 3'd0);
  endfunction
  function automatic [1:0] p_subm(input [2:0] l);     // message blocks
    p_subm = (l == 3'd0) ? 2'd2 : 2'd1;
  endfunction
  // derived
  function automatic [15:0] p_pk(input [2:0] l);  p_pk = p_pkb(l) + 16'd16; endfunction
  function automatic [15:0] p_c1b(input [2:0] l); p_c1b = p_mbar(l) * p_rb(l); endfunction
  function automatic [15:0] p_sk(input [2:0] l);
    p_sk = p_pkesk(l) + p_pk(l) + {7'd0, p_hb(l), 1'b0};
  endfunction

  // lockstep rows of the matrix pass (every m is a multiple of NR)
  localparam int NR = 32;
  // E words per row group in the CT memory (NR rows x nbar x 2 bits)
  localparam int EGW = 6;
  // KEY memory: 2560 x 128-bit words (2048 + 512 macros); largest sk (19680 B) + Decaps ct copy
  // (17925 B) end at word 2351; scratch from word 2400
  localparam logic [11:0] KW_SEEDA = 12'd2400;  // 1 word  seedA (KeyGen F output starts here)
  localparam logic [11:0] KW_R1    = 12'd2401;  // r1 (KeyGen) / F(r) output r1||r2 (Enc/Dec)
  localparam logic [11:0] KW_R2    = 12'd2409;  // 8 words
  localparam logic [11:0] KW_COINS = 12'd2417;  // 8 words alpha
  localparam logic [11:0] KW_M     = 12'd2425;  // 4 words m / m'
  localparam logic [11:0] KW_HPK   = 12'd2429;  // 8 words H(pk) (Encaps)
  localparam logic [11:0] KW_RK    = 12'd2437;  // 16 words G output r||k
  localparam logic [11:0] KW_KK    = 12'd2453;  // 4 words K(k||ct)
  localparam logic [11:0] KW_KZ    = 12'd2457;  // 4 words K(z||ct)
  localparam logic [11:0] KW_E2    = 12'd2461;  // 4 words E2 (2-bit packed)
  localparam logic [11:0] KW_D     = 12'd2465;  // 32 words D = C1*S, word 2p + k/8, 16-bit fields
  // CT memory bank word map (banks 0..11 256 words, banks 12..15 128 words: addr[6:0])
  localparam logic [7:0] CW_C2    = 8'd192;     // bank 0: C2 bytes (<=165 B)
  localparam logic [7:0] CW_SS    = 8'd192;     // bank 1: ss (<=32 B)
  localparam logic [7:0] CW_C2ACC = 8'd212;     // bank p: C2 accumulation row p (2 words)
  localparam logic [7:0] CW_SP    = 8'd216;     // bank p: S' row p (2-bit packed, <=19 words)
  localparam logic [7:0] CW_S     = 8'd0;       // KeyGen: bank k: S row k (2-bit packed)
  localparam logic [7:0] CW_E     = 8'd64;      // KeyGen: bank g%16: E group g (EGW words at CW_E + EGW*(g/16))
  localparam logic [7:0] CW_E1    = 8'd96;      // Encaps/Decaps: bank p: E1 row p (2-bit packed, <=19 words)
endpackage
