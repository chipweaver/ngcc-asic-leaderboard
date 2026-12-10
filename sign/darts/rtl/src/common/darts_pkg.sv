// Parameter-set constants (reference params.h). mode: 0=DARTS128, 1=DARTS256, 2=DARTS512.
package darts_pkg;
  typedef logic [1:0] mode_t;
  localparam mode_t M128 = 2'd0, M256 = 2'd1, M512 = 2'd2;
  function automatic int unsigned n_of  (mode_t m); return (m == M512) ? 1024 : 512; endfunction
  function automatic int unsigned q_of  (mode_t m); return (m == M512) ? 260609 : 130817; endfunction
  function automatic int unsigned k_of  (mode_t m); return (m == M128) ? 1 : 2; endfunction
  function automatic int unsigned l_of  (mode_t m); return (m == M128) ? 2 : 3; endfunction
  function automatic int unsigned tau_of(mode_t m); return (m == M128) ? 30 : (m == M256) ? 59 : 115; endfunction
  function automatic int unsigned d_of  (mode_t m); return (m == M256) ? 9 : 10; endfunction
  function automatic int unsigned seedbytes_of(mode_t m); return (m == M512) ? 64 : 32; endfunction
  function automatic int unsigned pkbytes_of (mode_t m); return (m == M128) ? 1120 : (m == M256) ? 2208 : 4672; endfunction
  function automatic int unsigned skbytes_of (mode_t m); return (m == M128) ? 1536 : (m == M256) ? 2880 : 6016; endfunction
  function automatic int unsigned sigbytes_of(mode_t m); return (m == M128) ? 1449 : (m == M256) ? 2489 : 5851; endfunction
  localparam int unsigned CRHBYTES = 64;
  localparam int unsigned SIG_OFF  = 6016;   // host byte offset of the signature
endpackage
