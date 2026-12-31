#!/usr/bin/env bash
# src/lib/crypto.sh - Pure-awk carry-free FIPS 180-4 SHA-256, PBKDF2-HMAC-SHA1 & GF(2^8) AES-128-CBC
# Target baseline: GNU bash 3.2.57 + awk 20070501 (bwk/mawk/gawk) + BSD od (zero openssl/shasum).
# Keep only function and readonly constant definitions here (zero top-level execution).

[[ -n "${_NAOKO_CRYPTO_SH_LOADED:-}" ]] && return 0
readonly _NAOKO_CRYPTO_SH_LOADED=1

# Shared 53-bit carry-free 32-bit unsigned algebra & 256x256 byte-XOR kernel (zero BA/BO tables).
readonly _NAOKO_CRYPTO_AWK_KERNEL='
function _cx_init_xor(   a, b, r, x, y, f, i) {
  P2[0] = 1
  for (i = 1; i <= 32; i++) { P2[i] = P2[i - 1] * 2 }
  for (i = 1; i <= 255; i++) { ORD[sprintf("%c", i)] = i }
  for (i = 0; i < 16; i++) { HXV[substr("0123456789abcdef", i + 1, 1)] = i }
  for (a = 0; a < 16; a++) {
    for (b = 0; b < 16; b++) {
      r = 0; x = a; y = b; f = 1
      for (i = 0; i < 4; i++) {
        if ((x % 2) != (y % 2)) { r += f }
        x = (x - (x % 2)) / 2; y = (y - (y % 2)) / 2; f *= 2
      }
      NX[a * 16 + b] = r
    }
  }
  for (a = 0; a < 256; a++) {
    for (b = 0; b < 256; b++) {
      BX[a * 256 + b] = NX[((a - (a % 16)) / 16) * 16 + ((b - (b % 16)) / 16)] * 16 + NX[(a % 16) * 16 + (b % 16)]
    }
  }
}
function _cx_hd(h) {
  return HXV[substr(h, 1, 1)] * 16 + HXV[substr(h, 2, 1)]
}
function _cx_hex32(h,   i, v) {
  v = 0
  for (i = 1; i <= 8; i += 2) { v = v * 256 + _cx_hd(substr(h, i, 2)) }
  return v
}
function _cx_fmt32(w,   lo) {
  lo = w % 65536
  return sprintf("%04x%04x", (w - lo) / 65536, lo)
}
function _cx_xor32(x, y,   x0, x1, x2, x3, y0, y1, y2, y3) {
  x0 = x % 256; x = (x - x0) / 256; x1 = x % 256; x = (x - x1) / 256; x2 = x % 256; x3 = (x - x2) / 256
  y0 = y % 256; y = (y - y0) / 256; y1 = y % 256; y = (y - y1) / 256; y2 = y % 256; y3 = (y - y2) / 256
  return ((BX[x3 * 256 + y3] * 256 + BX[x2 * 256 + y2]) * 256 + BX[x1 * 256 + y1]) * 256 + BX[x0 * 256 + y0]
}
function _cx_ch(e, f, g,   fg) {
  fg = _cx_xor32(f, g)
  return _cx_xor32(g, (e + fg - _cx_xor32(e, fg)) / 2)
}
function _cx_maj(a, b, c) {
  return (a + b + c - _cx_xor32(_cx_xor32(a, b), c)) / 2
}
function _cx_shr(x, r,   p) {
  p = P2[r]; return (x - (x % p)) / p
}
function _cx_rotr(x, r,   p, lo) {
  p = P2[r]; lo = x % p; return lo * P2[32 - r] + (x - lo) / p
}
function _cx_rotl(x, k,   d, lo) {
  d = P2[32 - k]; lo = x % d; return lo * P2[k] + (x - lo) / d
}
'

# Streaming FIPS 180-4 SHA-256 (mode="hex" reads od -tx1 stream; mode="str" hashes ENVIRON["_NCX_STR"]).
readonly _NAOKO_CRYPTO_AWK_SHA256='
function _cs2_init(   kh, hh, i) {
  _cx_init_xor()
  hh = "6a09e667bb67ae853c6ef372a54ff53a510e527f9b05688c1f83d9ab5be0cd19"
  for (i = 0; i < 8; i++) { H[i] = _cx_hex32(substr(hh, i * 8 + 1, 8)) }
  kh = "428a2f9871374491b5c0fbcfe9b5dba53956c25b59f111f1923f82a4ab1c5ed5" \
       "d807aa9812835b01243185be550c7dc372be5d7480deb1fe9bdc06a7c19bf174" \
       "e49b69c1efbe47860fc19dc6240ca1cc2de92c6f4a7484aa5cb0a9dc76f988da" \
       "983e5152a831c66db00327c8bf597fc7c6e00bf3d5a7914706ca635114292967" \
       "27b70a852e1b21384d2c6dfc53380d13650a7354766a0abb81c2c92e92722c85" \
       "a2bfe8a1a81a664bc24b8b70c76c51a3d192e819d6990624f40e3585106aa070" \
       "19a4c1161e376c082748774c34b0bcb5391c0cb34ed8aa4a5b9cca4f682e6ff3" \
       "748f82ee78a5636f84c878148cc7020890befffaa4506cebbef9a3f7c67178f2"
  for (i = 0; i < 64; i++) { K[i] = _cx_hex32(substr(kh, i * 8 + 1, 8)) }
}
function _cs2_blk(   t, s0, s1, a, b, c, d, e, f, g, h, t1, t2) {
  for (t = 16; t < 64; t++) {
    s0 = _cx_xor32(_cx_xor32(_cx_rotr(W[t - 15], 7), _cx_rotr(W[t - 15], 18)), _cx_shr(W[t - 15], 3))
    s1 = _cx_xor32(_cx_xor32(_cx_rotr(W[t - 2], 17), _cx_rotr(W[t - 2], 19)), _cx_shr(W[t - 2], 10))
    W[t] = (W[t - 16] + s0 + W[t - 7] + s1) % 4294967296
  }
  a = H[0]; b = H[1]; c = H[2]; d = H[3]; e = H[4]; f = H[5]; g = H[6]; h = H[7]
  for (t = 0; t < 64; t++) {
    s1 = _cx_xor32(_cx_xor32(_cx_rotr(e, 6), _cx_rotr(e, 11)), _cx_rotr(e, 25))
    t1 = (h + s1 + _cx_ch(e, f, g) + K[t] + W[t]) % 4294967296
    s0 = _cx_xor32(_cx_xor32(_cx_rotr(a, 2), _cx_rotr(a, 13)), _cx_rotr(a, 22))
    t2 = (s0 + _cx_maj(a, b, c)) % 4294967296
    h = g; g = f; f = e; e = (d + t1) % 4294967296
    d = c; c = b; b = a; a = (t1 + t2) % 4294967296
  }
  H[0] = (H[0] + a) % 4294967296; H[1] = (H[1] + b) % 4294967296
  H[2] = (H[2] + c) % 4294967296; H[3] = (H[3] + d) % 4294967296
  H[4] = (H[4] + e) % 4294967296; H[5] = (H[5] + f) % 4294967296
  H[6] = (H[6] + g) % 4294967296; H[7] = (H[7] + h) % 4294967296
}
function _cs2_feed_hex(   t) {
  while (length(HB) >= 128) {
    for (t = 0; t < 16; t++) { W[t] = _cx_hex32(substr(HB, t * 8 + 1, 8)) }
    HB = substr(HB, 129); TOT_B += 64
    _cs2_blk()
  }
}
function _cs2_finish(   rem_b, i, B, n_pad, tot_bits, hi_bits, lo_bits, off, t) {
  if ((length(HB) % 2) != 0) { err_code = 2; exit 2 }
  rem_b = length(HB) / 2
  for (i = 0; i < rem_b; i++) { B[i] = _cx_hd(substr(HB, 2 * i + 1, 2)) }
  tot_bits = (TOT_B + rem_b) * 8
  B[rem_b] = 128; n_pad = rem_b + 1
  while ((n_pad % 64) != 56) { B[n_pad++] = 0 }
  lo_bits = tot_bits % 4294967296
  hi_bits = (tot_bits - lo_bits) / 4294967296
  for (i = 3; i >= 0; i--) { B[n_pad + i] = hi_bits % 256; hi_bits = (hi_bits - B[n_pad + i]) / 256 }
  for (i = 7; i >= 4; i--) { B[n_pad + i] = lo_bits % 256; lo_bits = (lo_bits - B[n_pad + i]) / 256 }
  n_pad += 8
  for (off = 0; off < n_pad; off += 64) {
    for (t = 0; t < 16; t++) {
      W[t] = ((B[off + 4 * t] * 256 + B[off + 4 * t + 1]) * 256 + B[off + 4 * t + 2]) * 256 + B[off + 4 * t + 3]
    }
    _cs2_blk()
  }
  printf "%s%s%s%s%s%s%s%s%s\n", _cx_fmt32(H[0]), _cx_fmt32(H[1]), _cx_fmt32(H[2]), _cx_fmt32(H[3]), _cx_fmt32(H[4]), _cx_fmt32(H[5]), _cx_fmt32(H[6]), _cx_fmt32(H[7]), (cur_rel != "" ? ("  " cur_rel) : "")
}
BEGIN {
  _cs2_init()
  HB = ""; TOT_B = 0; err_code = 0; done_str = 0; cur_rel = ""
  if (mode == "str") {
    s = ENVIRON["_NCX_STR"]; slen = length(s)
    for (i = 1; i <= slen; i++) {
      c = substr(s, i, 1)
      HB = HB sprintf("%02x", (c in ORD) ? ORD[c] : 0)
      if (length(HB) >= 128) { _cs2_feed_hex() }
    }
    _cs2_finish()
    done_str = 1; exit 0
  }
}
mode == "hex" {
  line = tolower($0); gsub(/[[:space:]]/, "", line)
  if (line !~ /^[0-9a-f]*$/) { err_code = 2; exit 2 }
  HB = HB line
  if (length(HB) >= 128) { _cs2_feed_hex() }
}
mode == "attest" {
  if (substr($0, 1, 6) == "@FILE\t") {
    if (cur_rel != "") { _cs2_finish() }
    cur_rel = substr($0, 7)
    hh = "6a09e667bb67ae853c6ef372a54ff53a510e527f9b05688c1f83d9ab5be0cd19"
    for (i = 0; i < 8; i++) { H[i] = _cx_hex32(substr(hh, i * 8 + 1, 8)) }
    HB = ""; TOT_B = 0; next
  }
  line = tolower($0); gsub(/[[:space:]]/, "", line)
  if (line !~ /^[0-9a-f]*$/) { err_code = 2; exit 2 }
  HB = HB line
  if (length(HB) >= 128) { _cs2_feed_hex() }
}
END {
  if (err_code != 0) { exit err_code }
  if (!done_str && mode == "hex") { _cs2_finish() }
  if (mode == "attest") { if (cur_rel == "") exit 2; _cs2_finish() }
}
'

# Word-pipelined carry-free PBKDF2-HMAC-SHA1 (dkLen=16, 1..20000 iters, RFC 2104 >64B key pre-hash).
readonly _NAOKO_CRYPTO_AWK_PBKDF2='
function _cp_sha1_core(H, W,   t, a, b, c, d, e, f, k, tmp) {
  for (t = 16; t < 80; t++) {
    W[t] = _cx_rotl(_cx_xor32(_cx_xor32(W[t - 3], W[t - 8]), _cx_xor32(W[t - 14], W[t - 16])), 1)
  }
  a = H[0]; b = H[1]; c = H[2]; d = H[3]; e = H[4]
  for (t = 0; t < 80; t++) {
    if (t < 20)      { f = _cx_ch(b, c, d); k = 1518500249 }
    else if (t < 40) { f = _cx_xor32(_cx_xor32(b, c), d); k = 1859775393 }
    else if (t < 60) { f = _cx_maj(b, c, d); k = 2400959708 }
    else             { f = _cx_xor32(_cx_xor32(b, c), d); k = 3395469782 }
    tmp = (_cx_rotl(a, 5) + f + e + k + W[t]) % 4294967296
    e = d; d = c; c = _cx_rotl(b, 30); b = a; a = tmp
  }
  H[0] = (H[0] + a) % 4294967296; H[1] = (H[1] + b) % 4294967296
  H[2] = (H[2] + c) % 4294967296; H[3] = (H[3] + d) % 4294967296
  H[4] = (H[4] + e) % 4294967296
}
function _cp_sha1_bytes(IN, nlen, pre_bits, H_IN, H_OUT,   tot, i, bit_len, lo_b, hi_b, M, W, t) {
  for (i = 0; i < 5; i++) { H_OUT[i] = H_IN[i] }
  for (i = 0; i < nlen; i++) { M[i] = IN[i] }
  M[nlen] = 128; tot = nlen + 1
  while ((tot % 64) != 56) { M[tot++] = 0 }
  bit_len = pre_bits + nlen * 8
  lo_b = bit_len % 4294967296; hi_b = (bit_len - lo_b) / 4294967296
  for (i = 3; i >= 0; i--) { M[tot + i] = hi_b % 256; hi_b = (hi_b - M[tot + i]) / 256 }
  for (i = 7; i >= 4; i--) { M[tot + i] = lo_b % 256; lo_b = (lo_b - M[tot + i]) / 256 }
  tot += 8
  for (i = 0; i < tot; i += 64) {
    for (t = 0; t < 16; t++) {
      W[t] = ((M[i + 4 * t] * 256 + M[i + 4 * t + 1]) * 256 + M[i + 4 * t + 2]) * 256 + M[i + 4 * t + 3]
    }
    _cp_sha1_core(H_OUT, W)
  }
}
function _cp_sha1_w20(H_PAD, u0, u1, u2, u3, u4, H_OUT,   i, W) {
  for (i = 0; i < 5; i++) { H_OUT[i] = H_PAD[i] }
  W[0] = u0; W[1] = u1; W[2] = u2; W[3] = u3; W[4] = u4; W[5] = 2147483648
  for (i = 6; i < 15; i++) { W[i] = 0 }
  W[15] = 672
  _cp_sha1_core(H_OUT, W)
}
BEGIN {
  _cx_init_xor()
  pw = ENVIRON["_NCX_PW"]; salt = ENVIRON["_NCX_SALT"]
  it = iters + 0
  if (it < 1 || it > 20000) { exit 2 }
  H0[0] = 1732584193; H0[1] = 4023233417; H0[2] = 2562383102; H0[3] = 271733878; H0[4] = 3285377520
  n = length(pw)
  if (n > 64) {
    for (i = 0; i < n; i++) { c = substr(pw, i + 1, 1); MSG[i] = (c in ORD) ? ORD[c] : 0 }
    _cp_sha1_bytes(MSG, n, 0, H0, HK)
    for (i = 0; i < 5; i++) {
      w = HK[i]
      KB[4 * i + 3] = w % 256; w = (w - KB[4 * i + 3]) / 256
      KB[4 * i + 2] = w % 256; w = (w - KB[4 * i + 2]) / 256
      KB[4 * i + 1] = w % 256; KB[4 * i] = (w - KB[4 * i + 1]) / 256
    }
    for (i = 20; i < 64; i++) { KB[i] = 0 }
  } else {
    for (i = 0; i < 64; i++) {
      if (i < n) { c = substr(pw, i + 1, 1); KB[i] = (c in ORD) ? ORD[c] : 0 } else { KB[i] = 0 }
    }
  }
  for (t = 0; t < 16; t++) {
    WI[t] = ((BX[KB[4*t]*256+54]*256 + BX[KB[4*t+1]*256+54])*256 + BX[KB[4*t+2]*256+54])*256 + BX[KB[4*t+3]*256+54]
    WO[t] = ((BX[KB[4*t]*256+92]*256 + BX[KB[4*t+1]*256+92])*256 + BX[KB[4*t+2]*256+92])*256 + BX[KB[4*t+3]*256+92]
  }
  for (i = 0; i < 5; i++) { HI[i] = H0[i]; HO[i] = H0[i] }
  _cp_sha1_core(HI, WI); _cp_sha1_core(HO, WO)
  sn = length(salt)
  for (i = 0; i < sn; i++) { c = substr(salt, i + 1, 1); SM[i] = (c in ORD) ? ORD[c] : 0 }
  SM[sn] = 0; SM[sn + 1] = 0; SM[sn + 2] = 0; SM[sn + 3] = 1
  _cp_sha1_bytes(SM, sn + 4, 512, HI, U)
  _cp_sha1_w20(HO, U[0], U[1], U[2], U[3], U[4], U)
  T0 = U[0]; T1 = U[1]; T2 = U[2]; T3 = U[3]
  for (n = 2; n <= it; n++) {
    _cp_sha1_w20(HI, U[0], U[1], U[2], U[3], U[4], U)
    _cp_sha1_w20(HO, U[0], U[1], U[2], U[3], U[4], U)
    T0 = _cx_xor32(T0, U[0]); T1 = _cx_xor32(T1, U[1])
    T2 = _cx_xor32(T2, U[2]); T3 = _cx_xor32(T3, U[3])
  }
  printf "%s%s%s%s", _cx_fmt32(T0), _cx_fmt32(T1), _cx_fmt32(T2), _cx_fmt32(T3)
}
'

# Algebraic GF(2^8) AES-128-CBC decryptor (IV = 16x 0x20, PKCS#7 + Chromium v24 >=32B domain strip).
readonly _NAOKO_CRYPTO_AWK_AES_CBC='
function _ca_init(   i, p, xt, x, inv, s, r) {
  _cx_init_xor()
  p = 1
  for (i = 0; i < 255; i++) {
    EXP[i] = p; LOG[p] = i
    xt = (p * 2) % 256; if (p >= 128) { xt = BX[xt * 256 + 27] }
    p = BX[p * 256 + xt]
  }
  SBOX[0] = 99; ISBOX[99] = 0
  for (x = 1; x < 256; x++) {
    inv = EXP[(255 - LOG[x]) % 255]
    s = inv; r = inv
    for (i = 0; i < 4; i++) {
      r = ((r * 2) % 256) + ((r >= 128) ? 1 : 0)
      s = BX[s * 256 + r]
    }
    s = BX[s * 256 + 99]
    SBOX[x] = s; ISBOX[s] = x
  }
  GM9[0] = 0; GM11[0] = 0; GM13[0] = 0; GM14[0] = 0
  for (x = 1; x < 256; x++) {
    GM9[x]  = EXP[(LOG[x] + LOG[9])  % 255]
    GM11[x] = EXP[(LOG[x] + LOG[11]) % 255]
    GM13[x] = EXP[(LOG[x] + LOG[13]) % 255]
    GM14[x] = EXP[(LOG[x] + LOG[14]) % 255]
  }
  RCON[1]=1; RCON[2]=2; RCON[3]=4; RCON[4]=8; RCON[5]=16; RCON[6]=32; RCON[7]=64; RCON[8]=128; RCON[9]=27; RCON[10]=54
}
function _ca_expand_key(khex, RK,   i, r, t0, t1, t2, t3, base) {
  if (length(khex) != 32 || khex !~ /^[0-9a-f]+$/) { return 0 }
  for (i = 0; i < 16; i++) { RK[i] = _cx_hd(substr(khex, 2 * i + 1, 2)) }
  for (i = 4; i < 44; i++) {
    base = (i - 1) * 4
    t0 = RK[base]; t1 = RK[base + 1]; t2 = RK[base + 2]; t3 = RK[base + 3]
    if ((i % 4) == 0) {
      r = t0
      t0 = BX[SBOX[t1] * 256 + RCON[i / 4]]
      t1 = SBOX[t2]; t2 = SBOX[t3]; t3 = SBOX[r]
    }
    base = (i - 4) * 4
    RK[i * 4]     = BX[RK[base]     * 256 + t0]
    RK[i * 4 + 1] = BX[RK[base + 1] * 256 + t1]
    RK[i * 4 + 2] = BX[RK[base + 2] * 256 + t2]
    RK[i * 4 + 3] = BX[RK[base + 3] * 256 + t3]
  }
  return 1
}
function _ca_inv_shift_sub(S,   t) {
  t = S[13]; S[13] = S[9]; S[9] = S[5]; S[5] = S[1]; S[1] = t
  t = S[2];  S[2] = S[10]; S[10] = t; t = S[6]; S[6] = S[14]; S[14] = t
  t = S[3];  S[3] = S[7];  S[7] = S[11]; S[11] = S[15]; S[15] = t
  for (t = 0; t < 16; t++) { S[t] = ISBOX[S[t]] }
}
function _ca_cbc_dec(body, RK, strip_n,   nb, blk, i, rnd, ro, c, a0, a1, a2, a3, PREV, C, S, P, plen, pad, st, out) {
  if ((length(body) % 2) != 0 || body !~ /^[0-9a-f]+$/) { _CA_OK = 0; return "" }
  nb = length(body) / 2
  if (nb < 16 || (nb % 16) != 0) { _CA_OK = 0; return "" }
  for (i = 0; i < 16; i++) { PREV[i] = 32 }
  plen = 0
  for (blk = 0; blk < nb; blk += 16) {
    for (i = 0; i < 16; i++) {
      C[i] = _cx_hd(substr(body, 2 * (blk + i) + 1, 2))
      S[i] = BX[C[i] * 256 + RK[160 + i]]
    }
    for (rnd = 9; rnd >= 1; rnd--) {
      _ca_inv_shift_sub(S)
      ro = rnd * 16
      for (i = 0; i < 16; i++) { S[i] = BX[S[i] * 256 + RK[ro + i]] }
      for (c = 0; c < 16; c += 4) {
        a0 = S[c]; a1 = S[c + 1]; a2 = S[c + 2]; a3 = S[c + 3]
        S[c]     = BX[BX[GM14[a0] * 256 + GM11[a1]] * 256 + BX[GM13[a2] * 256 + GM9[a3]]]
        S[c + 1] = BX[BX[GM9[a0]  * 256 + GM14[a1]] * 256 + BX[GM11[a2] * 256 + GM13[a3]]]
        S[c + 2] = BX[BX[GM13[a0] * 256 + GM9[a1]]  * 256 + BX[GM14[a2] * 256 + GM11[a3]]]
        S[c + 3] = BX[BX[GM11[a0] * 256 + GM13[a1]] * 256 + BX[GM9[a2]  * 256 + GM14[a3]]]
      }
    }
    _ca_inv_shift_sub(S)
    for (i = 0; i < 16; i++) {
      P[plen++] = BX[BX[S[i] * 256 + RK[i]] * 256 + PREV[i]]
      PREV[i] = C[i]
    }
  }
  pad = P[plen - 1]
  if (pad < 1 || pad > 16 || pad > plen) { _CA_OK = 0; return "" }
  for (i = plen - pad; i < plen; i++) {
    if (P[i] != pad) { _CA_OK = 0; return "" }
  }
  plen -= pad
  if (strip_n > 0 && plen < strip_n) { _CA_OK = 0; return "" }
  st = (strip_n > 0) ? strip_n : 0
  out = ""
  for (i = st; i < plen; i++) {
    if (P[i] >= 32 && P[i] != 127) { out = out sprintf("%c", P[i]) }
  }
  _CA_OK = 1
  return out
}
function _ca_dec_blob(hx,   ver, body, pt) {
  _CA_OK = 0; _CA_V20 = 0
  if (length(hx) < 38 || length(hx) > 65536 || (length(hx) % 2) != 0) { return "" }
  ver = substr(hx, 1, 6)
  if (ver == "763230") { _CA_V20 = 1; return "" }
  if (ver != "763130" && ver != "763131") { return "" }
  body = substr(hx, 7)
  if (HAS_K1) { pt = _ca_cbc_dec(body, RK1, STRIP_N) }
  if (!_CA_OK && HAS_K2) { pt = _ca_cbc_dec(body, RK2, STRIP_N) }
  return _CA_OK ? pt : ""
}
BEGIN {
  FS = "\t"; exit_c = 0
  _ca_init()
  k1 = tolower(ENVIRON["_NCX_K1"]); k2 = tolower(ENVIRON["_NCX_K2"])
  HAS_K1 = _ca_expand_key(k1, RK1)
  HAS_K2 = (k2 != "" && k2 != k1) ? _ca_expand_key(k2, RK2) : 0
  STRIP_N = ((db_ver + 0) >= 24) ? 32 : 0
  SAW_V20 = 0
  if (mode == "single") {
    res = _ca_dec_blob(tolower(ENVIRON["_NCX_HEXBLOB"]))
    if (_CA_V20) { exit_c = 8; exit 8 }
    if (!_CA_OK) { exit_c = 1; exit 1 }
    printf "%s", res
    done_single = 1; exit 0
  }
}
mode == "batch" {
  dom = $1; fl = $2; pa = $3; sec = $4; exv = $5; nm = $6; val = $7; enc = tolower($8)
  if (dom == "" && nm == "") { next }
  if (enc != "") {
    val = _ca_dec_blob(enc)
    if (_CA_V20) { SAW_V20 = 1 }
    if (!_CA_OK) { next }
  }
  printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\n", dom, fl, pa, sec, exv, nm, val
}
END {
  if (exit_c != 0) { exit exit_c }
  if (!done_single && mode == "batch" && SAW_V20) { exit 9 }
}
'

naoko_crypto_verify_hex64() {
  local out="${1:-}"
  case "${out}" in ''|*[!0-9a-f]*) printf 'ERR\tECRYPTO\tinvalid_sha256_digest\n' >&2; return 1 ;; esac
  [[ "${#out}" -eq 64 ]] || { printf 'ERR\tECRYPTO\tbad_sha256_length\n' >&2; return 1; }
  printf '%s\n' "${out}"
}

naoko_crypto_sha256_str() {
  local raw="${1:-}" out=""
  out="$(_NCX_STR="${raw}" LC_ALL=C awk -v mode="str" \
    "${_NAOKO_CRYPTO_AWK_KERNEL}${_NAOKO_CRYPTO_AWK_SHA256}" </dev/null)" || return 1
  naoko_crypto_verify_hex64 "${out}"
}

naoko_crypto_sha256_file() {
  local fpath="${1:-}" out=""
  [[ -f "${fpath}" && -r "${fpath}" && ! -L "${fpath}" ]] || {
    printf 'ERR\tENOENT\tmissing_or_unsafe_hash_file\n' >&2
    return 1
  }
  out="$(LC_ALL=C od -An -v -tx1 < "${fpath}" 2>/dev/null \
    | LC_ALL=C awk -v mode="hex" "${_NAOKO_CRYPTO_AWK_KERNEL}${_NAOKO_CRYPTO_AWK_SHA256}")" || return 1
  naoko_crypto_verify_hex64 "${out}"
}

naoko_crypto_sha256() {
  if [[ $# -ge 1 && -n "${1:-}" && "${1:-}" != "-" ]]; then
    naoko_crypto_sha256_file "$1"
    return $?
  fi
  local out=""
  out="$(LC_ALL=C od -An -v -tx1 2>/dev/null \
    | LC_ALL=C awk -v mode="hex" "${_NAOKO_CRYPTO_AWK_KERNEL}${_NAOKO_CRYPTO_AWK_SHA256}")" || return 1
  naoko_crypto_verify_hex64 "${out}"
}

naoko_crypto_pbkdf2_sha1_16() {
  local pw="${1:-}" salt="${2:-saltysalt}" iters="${3:-1}" out=""
  case "${iters}" in ''|*[!0-9]*) return 1 ;; esac
  [[ "${iters}" -ge 1 && "${iters}" -le 20000 ]] || return 1
  out="$(_NCX_PW="${pw}" _NCX_SALT="${salt}" LC_ALL=C awk -v iters="${iters}" \
    "${_NAOKO_CRYPTO_AWK_KERNEL}${_NAOKO_CRYPTO_AWK_PBKDF2}" </dev/null)" || {
    if [[ -n "${_NAOKO_CORE_SH_LOADED:-}" ]]; then naoko_core_log_err "pbkdf2_failed"; fi
    return 1
  }
  case "${out}" in ''|*[!0-9a-f]*)
    if [[ -n "${_NAOKO_CORE_SH_LOADED:-}" ]]; then naoko_core_log_err "pbkdf2_failed"; fi
    return 1 ;;
  esac
  [[ "${#out}" -eq 32 ]] || {
    if [[ -n "${_NAOKO_CORE_SH_LOADED:-}" ]]; then naoko_core_log_err "pbkdf2_failed"; fi
    return 1
  }
  printf '%s' "${out}"
}

naoko_crypto_aes128_cbc_blob() {
  local hex="${1:-}" key_hex="${2:-}" db_ver="${3:-0}" out="" rc=0
  [[ "${#hex}" -ge 16 && "${#hex}" -le 65536 && $((${#hex} % 2)) -eq 0 ]] || return 1
  case "${hex}" in *[!0-9a-fA-F]*) return 1 ;; esac
  out="$(_NCX_HEXBLOB="${hex}" _NCX_K1="${key_hex}" _NCX_K2="" LC_ALL=C awk \
    -v mode="single" -v db_ver="${db_ver}" \
    "${_NAOKO_CRYPTO_AWK_KERNEL}${_NAOKO_CRYPTO_AWK_AES_CBC}" </dev/null)" || rc=$?
  if [[ "${rc}" -eq 8 ]]; then
    if [[ -n "${_NAOKO_CORE_SH_LOADED:-}" ]]; then
      naoko_core_log_warn "chrome_v20_appbound_not_supported"
    else
      printf '[WARN] chrome_v20_appbound_not_supported\n' >&2
    fi
    return 1
  fi
  [[ "${rc}" -eq 0 ]] || return 1
  printf '%s' "${out}"
}

naoko_crypto_aes128_cbc_batch() {
  local key_hex="${1:-}" fb_hex="${2:-}" db_ver="${3:-0}" rc=0
  _NCX_K1="${key_hex}" _NCX_K2="${fb_hex}" LC_ALL=C awk \
    -v mode="batch" -v db_ver="${db_ver}" \
    "${_NAOKO_CRYPTO_AWK_KERNEL}${_NAOKO_CRYPTO_AWK_AES_CBC}" || rc=$?
  if [[ "${rc}" -eq 9 ]]; then
    if [[ -n "${_NAOKO_CORE_SH_LOADED:-}" ]]; then
      naoko_core_log_warn "chrome_v20_appbound_not_supported"
    else
      printf '[WARN] chrome_v20_appbound_not_supported\n' >&2
    fi
    return 0
  fi
  return "${rc}"
}

naoko_crypto_list_src_rel() {
  local root="${1:-.}" f="" rel="" raw=""
  [[ -f "${root}/src/main.sh" && -f "${root}/src/frontend.sh" ]] || return 1
  for f in "${root}"/src/*.sh "${root}"/src/lib/* "${root}"/src/config/*; do
    [[ -e "${f}" || -L "${f}" ]] || continue
    [[ -f "${f}" && -r "${f}" && ! -L "${f}" ]] || return 1
    rel="${f#"${root%/}/"}"
    raw="${raw:+${raw}$'\n'}${rel}"
  done
  [[ -n "${raw}" ]] || return 1
  printf '%s\n' "${raw}" | LC_ALL=C awk '
    NF > 0 && !seen[$0]++ {
      n++; j = n
      while (j > 1 && ord[j - 1] > $0) { ord[j] = ord[j - 1]; j-- }
      ord[j] = $0
    }
    END { if (n < 1) exit 1; for (i = 1; i <= n; i++) print ord[i] }'
}

naoko_crypto_attest_tree() {
  local root="${1:-.}" rel_list="" rem="" rel=""
  rel_list="$(naoko_crypto_list_src_rel "${root}")" || return 1
  rem="${rel_list}"
  {
    while [[ -n "${rem}" ]]; do
      case "${rem}" in *$'\n'*) rel="${rem%%$'\n'*}"; rem="${rem#*$'\n'}" ;; *) rel="${rem}"; rem="" ;; esac
      [[ -n "${rel}" ]] || continue
      printf '@FILE\t%s\n' "${rel}"
      LC_ALL=C od -An -v -tx1 < "${root%/}/${rel}" 2>/dev/null || exit 1
    done
  } | LC_ALL=C awk -v mode="attest" "${_NAOKO_CRYPTO_AWK_KERNEL}${_NAOKO_CRYPTO_AWK_SHA256}"
}
