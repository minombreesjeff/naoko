#!/usr/bin/env bash
# src/lib/compress.sh - Pure-awk + od PKZIP reader, RFC 1951 DEFLATE/INFLATE, CRC-32 & Base85
# Target baseline: GNU bash 3.2.57 + awk 20070501 (bwk/mawk/gawk) + BSD od (zero unzip/zlib).
# Keep only function and readonly constant definitions here (zero top-level execution).

[[ -n "${_NAOKO_COMPRESS_SH_LOADED:-}" ]] && return 0
readonly _NAOKO_COMPRESS_SH_LOADED=1

readonly NAOKO_COMPRESS_MAX_ZIP_BYTES=8388608
readonly NAOKO_COMPRESS_MAX_OUT_BYTES=16777216

# Shared IEEE 802.3 CRC-32, RFC 1951 tables, Canonical Huffman + INFLATE kernel (uses _NAOKO_CRYPTO_AWK_KERNEL).
readonly _NAOKO_COMPRESS_AWK_INFLATE_CORE='
function _zc_fail(code) { err_code = code; exit code }
function _zc_init_common(   i, c, k, lo, b85, _lb, _le, _db, _de, _co) {
  _cx_init_xor()
  for (i = 1; i <= 255; i++) { CHR[i] = sprintf("%c", i) }
  CHR[0] = ""
  for (i = 0; i < 256; i++) {
    c = i
    for (k = 0; k < 8; k++) {
      lo = c % 2; c = (c - lo) / 2
      if (lo == 1) { c = _cx_xor32(c, 3988292384) }
    }
    CRCTAB[i] = c
  }
  b85 = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz!#%&()*+,-./:;<=>?@[]^_"
  for (i = 0; i < 85; i++) {
    B85E[i] = substr(b85, i + 1, 1)
    B85D[B85E[i]] = i
  }
  split("3 4 5 6 7 8 9 10 11 13 15 17 19 23 27 31 35 43 51 59 67 83 99 115 131 163 195 227 258", _lb, " ")
  split("0 0 0 0 0 0 0 0 1 1 1 1 2 2 2 2 3 3 3 3 4 4 4 4 5 5 5 5 0", _le, " ")
  for (i = 0; i < 29; i++) { LBASE[257 + i] = _lb[i + 1] + 0; LEXT[257 + i] = _le[i + 1] + 0 }
  split("1 2 3 4 5 7 9 13 17 25 33 49 65 97 129 193 257 385 513 769 1025 1537 2049 3073 4097 6145 8193 12289 16385 24577", _db, " ")
  split("0 0 0 0 1 1 2 2 3 3 4 4 5 5 6 6 7 7 8 8 9 9 10 10 11 11 12 12 13 13", _de, " ")
  for (i = 0; i < 30; i++) { DBASE[i] = _db[i + 1] + 0; DEXT[i] = _de[i + 1] + 0 }
  split("16 17 18 0 8 7 9 6 10 5 11 4 12 3 13 2 14 1 15", _co, " ")
  for (i = 0; i < 19; i++) { CLORD[i] = _co[i + 1] + 0 }
}
function _zc_ibyte(   ci, bi) {
  if (BPOS >= DATA_END) { _zc_fail(4) }
  if (IN_MODE == "arr") { return INB[BPOS++] }
  ci = (BPOS - (BPOS % 4096)) / 4096
  bi = (BPOS % 4096) * 2 + 1
  BPOS++
  return _cx_hd(substr(CH[ci], bi, 2))
}
function _zc_ibits(k,   p, v) {
  while (BC < k) { BB = BB + _zc_ibyte() * P2[BC]; BC += 8 }
  p = P2[k]; v = BB % p; BB = (BB - v) / p; BC -= k
  return v
}
function _zc_ialign() { BB = 0; BC = 0 }
function _zc_huff_build(L, nsym, tbase,   len, cnt, left, offs, s) {
  for (len = 0; len <= 15; len++) { cnt[len] = 0 }
  for (s = 0; s < nsym; s++) { cnt[L[s]]++ }
  if (cnt[0] == nsym) {
    for (len = 1; len <= 15; len++) { TCNT[tbase + len] = 0 }
    return
  }
  left = 1
  for (len = 1; len <= 15; len++) {
    left = left * 2 - cnt[len]
    if (left < 0) { _zc_fail(4) }
    TCNT[tbase + len] = cnt[len]
  }
  offs[1] = 0
  for (len = 1; len < 15; len++) { offs[len + 1] = offs[len] + cnt[len] }
  for (s = 0; s < nsym; s++) {
    if (L[s] != 0) { TSYM[tbase + offs[L[s]]] = s; offs[L[s]]++ }
  }
}
function _zc_huff_sym(tbase,   code, first, idx, len, c) {
  code = 0; first = 0; idx = 0
  for (len = 1; len <= 15; len++) {
    code = code * 2 + _zc_ibits(1)
    c = TCNT[tbase + len]
    if (code - first < c) { return TSYM[tbase + idx + (code - first)] }
    idx += c; first = (first + c) * 2
  }
  _zc_fail(4)
}
function _zc_emit_byte(b,   lo) {
  OUT_N++
  if (OUT_N > BYTE_CAP) { _zc_fail(65) }
  WIN[WPOS] = b; WPOS = (WPOS + 1) % 32768
  lo = CRC % 256
  CRC = _cx_xor32((CRC - lo) / 256, CRCTAB[BX[lo * 256 + b]])
  if (b == 0 && !STRIP_NUL) { _zc_fail(4) }
  if (b != 0) {
    OBUF = OBUF CHR[b]
    if (length(OBUF) >= 4096) { printf "%s", OBUF; OBUF = "" }
  }
}
function _zc_inflate_stream(   bfinal, btype, blen, nlen, i, FL, FD, hlit, hdist, hclen, CL, tot, s, rep, prev, sym, ml, md, src) {
  BB = 0; BC = 0; WPOS = 0; OUT_N = 0; CRC = 4294967295; OBUF = ""
  bfinal = 0
  while (!bfinal) {
    bfinal = _zc_ibits(1); btype = _zc_ibits(2)
    if (btype == 0) {
      _zc_ialign()
      blen = _zc_ibyte() + _zc_ibyte() * 256
      nlen = _zc_ibyte() + _zc_ibyte() * 256
      if (blen + nlen != 65535) { _zc_fail(4) }
      for (i = 0; i < blen; i++) { _zc_emit_byte(_zc_ibyte()) }
    } else if (btype == 1 || btype == 2) {
      if (btype == 1) {
        for (i = 0; i <= 143; i++) { FL[i] = 8 }
        for (i = 144; i <= 255; i++) { FL[i] = 9 }
        for (i = 256; i <= 279; i++) { FL[i] = 7 }
        for (i = 280; i <= 287; i++) { FL[i] = 8 }
        for (i = 0; i < 32; i++) { FD[i] = 5 }
        _zc_huff_build(FL, 288, 0); _zc_huff_build(FD, 32, 512)
      } else {
        hlit = _zc_ibits(5) + 257; hdist = _zc_ibits(5) + 1; hclen = _zc_ibits(4) + 4
        if (hlit > 286 || hdist > 30) { _zc_fail(4) }
        for (i = 0; i < 19; i++) { CL[i] = 0 }
        for (i = 0; i < hclen; i++) { CL[CLORD[i]] = _zc_ibits(3) }
        _zc_huff_build(CL, 19, 1024)
        tot = hlit + hdist; i = 0
        while (i < tot) {
          s = _zc_huff_sym(1024)
          if (s < 16) { FL[i++] = s }
          else {
            prev = 0
            if (s == 16) {
              if (i == 0) { _zc_fail(4) }
              prev = FL[i - 1]; rep = 3 + _zc_ibits(2)
            } else if (s == 17) { rep = 3 + _zc_ibits(3) }
            else { rep = 11 + _zc_ibits(7) }
            if (i + rep > tot) { _zc_fail(4) }
            while (rep-- > 0) { FL[i++] = prev }
          }
        }
        for (i = 0; i < hdist; i++) { FD[i] = FL[hlit + i] }
        _zc_huff_build(FL, hlit, 0); _zc_huff_build(FD, hdist, 512)
      }
      while (1) {
        sym = _zc_huff_sym(0)
        if (sym < 256) { _zc_emit_byte(sym) }
        else if (sym == 256) { break }
        else {
          if (sym > 285) { _zc_fail(4) }
          ml = LBASE[sym] + (LEXT[sym] > 0 ? _zc_ibits(LEXT[sym]) : 0)
          sym = _zc_huff_sym(512)
          if (sym > 29) { _zc_fail(4) }
          md = DBASE[sym] + (DEXT[sym] > 0 ? _zc_ibits(DEXT[sym]) : 0)
          if (md > OUT_N) { _zc_fail(4) }
          for (i = 0; i < ml; i++) {
            src = (WPOS - md + 32768) % 32768
            _zc_emit_byte(WIN[src])
          }
        }
      }
    } else { _zc_fail(4) }
  }
  CRC = _cx_xor32(CRC, 4294967295)
  if (OBUF != "") { printf "%s", OBUF; OBUF = "" }
}
'

# PKZIP Central Directory + Local Header extractor (stdin: od -An -v -tx1).
readonly _NAOKO_COMPRESS_AWK_UNZIP='
function _zb(i,   ci, bi) {
  if (i < 0 || i >= TOT_B) { return 0 }
  ci = (i - (i % 4096)) / 4096
  bi = (i % 4096) * 2 + 1
  return _cx_hd(substr(CH[ci], bi, 2))
}
function _zle16(o) { return _zb(o) + _zb(o + 1) * 256 }
function _zle32(o) { return _zle16(o) + _zle16(o + 2) * 65536 }
function _zstr(o, n,   s, i, b) {
  s = ""
  for (i = 0; i < n; i++) {
    b = _zb(o + i)
    if (b > 0) { s = s CHR[b] }
  }
  return s
}
BEGIN {
  _zc_init_common()
  HBUF = ""; NCH = 0; TOT_HEX = 0; err_code = 0
}
{
  line = tolower($0); gsub(/[[:space:]]/, "", line)
  if (line !~ /^[0-9a-f]*$/) { _zc_fail(4) }
  HBUF = HBUF line
  while (length(HBUF) >= 8192) {
    TOT_HEX += 8192
    if (TOT_HEX > max_zip_b * 2) { _zc_fail(2) }
    CH[NCH++] = substr(HBUF, 1, 8192)
    HBUF = substr(HBUF, 8193)
  }
}
END {
  if (err_code != 0) { exit err_code }
  if (length(HBUF) > 0) {
    TOT_HEX += length(HBUF)
    if (TOT_HEX > max_zip_b * 2 || (TOT_HEX % 2) != 0) { _zc_fail(4) }
    CH[NCH++] = HBUF; HBUF = ""
  }
  TOT_B = TOT_HEX / 2
  if (TOT_B < 22 || _zb(0) != 80 || _zb(1) != 75) { _zc_fail(4) }
  min_p = TOT_B - 65557; if (min_p < 0) { min_p = 0 }
  eocd = -1
  for (p = TOT_B - 22; p >= min_p; p--) {
    if (_zb(p) == 80 && _zb(p + 1) == 75 && _zb(p + 2) == 5 && _zb(p + 3) == 6) {
      if (p + 22 + _zle16(p + 20) <= TOT_B) { eocd = p; break }
    }
  }
  if (eocd < 0) { _zc_fail(4) }
  cd_cnt = _zle16(eocd + 10); cd_off = _zle32(eocd + 16)
  if (cd_off >= TOT_B && cd_cnt > 0) { _zc_fail(4) }
  target = ENVIRON["_NCZ_MEMBER"]
  found = 0; cp = cd_off
  for (idx = 0; idx < cd_cnt && idx < 16384; idx++) {
    if (cp + 46 > TOT_B || _zle32(cp) != 33639248) { _zc_fail(4) }
    fn_len = _zle16(cp + 28); ex_len = _zle16(cp + 30); cm_len = _zle16(cp + 32)
    name = _zstr(cp + 46, fn_len)
    if (name == target) {
      found = 1
      m_meth = _zle16(cp + 10); m_crc = _zle32(cp + 16)
      m_csz = _zle32(cp + 20);  m_usz = _zle32(cp + 24); m_lfh = _zle32(cp + 42)
      ep = cp + 46 + fn_len; eend = ep + ex_len
      while (ep + 4 <= eend && ep + 4 <= TOT_B) {
        eid = _zle16(ep); esz = _zle16(ep + 2); ep += 4
        if (eid == 1) {
          eo = ep
          if (m_usz == 4294967295 && eo + 8 <= ep + esz) { m_usz = _zle32(eo) + _zle32(eo + 4) * 4294967296; eo += 8 }
          if (m_csz == 4294967295 && eo + 8 <= ep + esz) { m_csz = _zle32(eo) + _zle32(eo + 4) * 4294967296; eo += 8 }
          if (m_lfh == 4294967295 && eo + 8 <= ep + esz) { m_lfh = _zle32(eo) + _zle32(eo + 4) * 4294967296; eo += 8 }
        }
        ep += esz
      }
      break
    }
    cp += 46 + fn_len + ex_len + cm_len
  }
  if (!found) {
    if ((allow_missing + 0) == 1) { exit 0 }
    _zc_fail(3)
  }
  BYTE_CAP = TOT_B * 25 + 65536
  if (BYTE_CAP > max_out_b) { BYTE_CAP = max_out_b }
  if (m_usz > BYTE_CAP) { _zc_fail(65) }
  if (m_lfh + 30 > TOT_B || _zle32(m_lfh) != 67324752) { _zc_fail(4) }
  DATA_START = m_lfh + 30 + _zle16(m_lfh + 26) + _zle16(m_lfh + 28)
  DATA_END = DATA_START + m_csz
  if (DATA_END > TOT_B) { _zc_fail(4) }
  IN_MODE = "chunk"; STRIP_NUL = 1; BPOS = DATA_START
  if (m_meth == 0) {
    if (m_csz != m_usz) { _zc_fail(4) }
    WPOS = 0; OUT_N = 0; CRC = 4294967295; OBUF = ""
    while (BPOS < DATA_END) { _zc_emit_byte(_zc_ibyte()) }
    CRC = _cx_xor32(CRC, 4294967295)
    if (OBUF != "") { printf "%s", OBUF; OBUF = "" }
  } else if (m_meth == 8) {
    _zc_inflate_stream()
  } else { _zc_fail(4) }
  if (OUT_N != m_usz || CRC != m_crc) { _zc_fail(4) }
}
'

# Reset-window 8 KiB RFC 1951 Fixed-Huffman LZ77 DEFLATE + Base85 frame packer & unpacker.
readonly _NAOKO_COMPRESS_AWK_FRAMES='
function _zf_rev(v, n,   r, i, b) {
  r = 0
  for (i = 0; i < n; i++) { b = v % 2; v = (v - b) / 2; r = r * 2 + b }
  return r
}
function _zf_init_enc(   i, code) {
  code = 0
  for (i = 256; i <= 279; i++) { FCODE[i] = _zf_rev(code++, 7); FLEN[i] = 7 }
  code *= 2
  for (i = 0; i <= 143; i++)   { FCODE[i] = _zf_rev(code++, 8); FLEN[i] = 8 }
  for (i = 280; i <= 287; i++) { FCODE[i] = _zf_rev(code++, 8); FLEN[i] = 8 }
  code *= 2
  for (i = 144; i <= 255; i++) { FCODE[i] = _zf_rev(code++, 9); FLEN[i] = 9 }
  for (i = 0; i < 30; i++)     { DCODE[i] = _zf_rev(i, 5) }
}
function _zf_obits(v, k,   b) {
  OBB = OBB + v * P2[OBC]; OBC += k
  while (OBC >= 8) {
    b = OBB % 256; OBB = (OBB - b) / 256; OBC -= 8
    CB[NCB++] = b
  }
}
function _zf_len_sym(ml,   i) {
  if (ml == 258) { return 285 }
  for (i = 257; i < 285; i++) {
    if (ml >= LBASE[i] && ml < LBASE[i + 1]) { return i }
  }
  return 285
}
function _zf_dist_sym(md,   lo, hi, mid) {
  lo = 0; hi = 29
  while (lo < hi) {
    mid = lo + ((hi - lo + 1 - ((hi - lo + 1) % 2)) / 2)
    if (DBASE[mid] <= md) { lo = mid } else { hi = mid - 1 }
  }
  return lo
}
function _zf_b85_enc(B, n,   out, i, rem, w, d0, d1, d2, d3, d4) {
  out = ""; i = 0
  while (i + 4 <= n) {
    w = ((B[i] * 256 + B[i + 1]) * 256 + B[i + 2]) * 256 + B[i + 3]
    d0 = w % 85; w = (w - d0) / 85; d1 = w % 85; w = (w - d1) / 85
    d2 = w % 85; w = (w - d2) / 85; d3 = w % 85; d4 = (w - d3) / 85
    out = out B85E[d4] B85E[d3] B85E[d2] B85E[d1] B85E[d0]
    i += 4
  }
  rem = n - i
  if (rem > 0) {
    w = B[i] * 16777216 + ((rem > 1 ? B[i + 1] : 0) * 65536) + ((rem > 2 ? B[i + 2] : 0) * 256)
    d0 = w % 85; w = (w - d0) / 85; d1 = w % 85; w = (w - d1) / 85
    d2 = w % 85; w = (w - d2) / 85; d3 = w % 85; d4 = (w - d3) / 85
    out = out B85E[d4] B85E[d3]
    if (rem >= 2) { out = out B85E[d2] }
    if (rem >= 3) { out = out B85E[d1] }
  }
  return out
}
function _zf_b85_dec(s,   n, i, k, rem, w, b0, b1, b2, b3, c) {
  n = length(s); NIN = 0; i = 1
  while (i + 4 <= n) {
    w = 0
    for (k = 0; k < 5; k++) {
      c = substr(s, i + k, 1)
      if (!(c in B85D)) { _zc_fail(4) }
      w = w * 85 + B85D[c]
    }
    if (w >= 4294967296) { _zc_fail(4) }
    b3 = w % 256; w = (w - b3) / 256; b2 = w % 256; w = (w - b2) / 256
    b1 = w % 256; b0 = (w - b1) / 256
    INB[NIN++] = b0; INB[NIN++] = b1; INB[NIN++] = b2; INB[NIN++] = b3
    i += 5
  }
  rem = n - i + 1
  if (rem == 1) { _zc_fail(4) }
  if (rem >= 2) {
    w = 0
    for (k = 0; k < rem; k++) {
      c = substr(s, i + k, 1)
      if (!(c in B85D)) { _zc_fail(4) }
      w = w * 85 + B85D[c]
    }
    for (k = rem; k < 5; k++) { w = w * 85 + 84 }
    if (w >= 4294967296) { _zc_fail(4) }
    b3 = w % 256; w = (w - b3) / 256; b2 = w % 256; w = (w - b2) / 256
    b1 = w % 256; b0 = (w - b1) / 256
    INB[NIN++] = b0
    if (rem >= 3) { INB[NIN++] = b1 }
    if (rem >= 4) { INB[NIN++] = b2 }
  }
}
function _zf_pack_frame(cid, fidx, n,   i, crc, lo, h, p, cur, steps, lim, ml, best_l, best_d, ls, ds) {
  crc = 4294967295
  for (i = 0; i < n; i++) {
    lo = crc % 256
    crc = _cx_xor32((crc - lo) / 256, CRCTAB[BX[lo * 256 + FB[i]]])
  }
  crc = _cx_xor32(crc, 4294967295)
  delete HEAD; delete PREV
  OBB = 0; OBC = 0; NCB = 0
  _zf_obits(1, 1); _zf_obits(1, 2)
  p = 0
  while (p < n) {
    best_l = 2; best_d = 0
    if (p + 2 < n) {
      h = ((FB[p] * 33 + FB[p + 1]) * 33 + FB[p + 2]) % 4096
      cur = (h in HEAD) ? HEAD[h] : -1
      PREV[p] = cur; HEAD[h] = p
      steps = 0; lim = (n - p < 258) ? (n - p) : 258
      while (cur >= 0 && (p - cur) <= 8192 && steps < 48) {
        steps++
        if (FB[cur + best_l] == FB[p + best_l] && FB[cur] == FB[p]) {
          ml = 0
          while (ml < lim && FB[cur + ml] == FB[p + ml]) { ml++ }
          if (ml > best_l) { best_l = ml; best_d = p - cur; if (ml == lim) break }
        }
        cur = PREV[cur]
      }
    }
    if (best_l >= 3) {
      ls = _zf_len_sym(best_l); _zf_obits(FCODE[ls], FLEN[ls])
      if (LEXT[ls] > 0) { _zf_obits(best_l - LBASE[ls], LEXT[ls]) }
      ds = _zf_dist_sym(best_d); _zf_obits(DCODE[ds], 5)
      if (DEXT[ds] > 0) { _zf_obits(best_d - DBASE[ds], DEXT[ds]) }
      for (i = 1; i < best_l; i++) {
        if (p + i + 2 < n) {
          h = ((FB[p + i] * 33 + FB[p + i + 1]) * 33 + FB[p + i + 2]) % 4096
          PREV[p + i] = (h in HEAD) ? HEAD[h] : -1; HEAD[h] = p + i
        }
      }
      p += best_l
    } else {
      _zf_obits(FCODE[FB[p]], FLEN[FB[p]])
      p++
    }
  }
  _zf_obits(FCODE[256], FLEN[256])
  if (OBC > 0) { CB[NCB++] = OBB; OBB = 0; OBC = 0 }
  printf "%s|%d|%d|%s|%s\n", cid, fidx, n, _cx_fmt32(crc), _zf_b85_enc(CB, NCB)
}
BEGIN {
  _zc_init_common()
  err_code = 0
  if (fmode == "pack") {
    _zf_init_enc()
    cid = ENVIRON["_NCZ_CID"]; fidx = (base_idx + 0); nf = 0; HBUF = ""
  } else {
    FS = "|"; target_cid = ENVIRON["_NCZ_CID"]; cur_stg = 0
    n_bcids = split(ENVIRON["_NCZ_BUNDLE_CIDS"], BCID, ",")
    for (i = 1; i <= n_bcids; i++) { BCID_ORD[BCID[i]] = i }
  }
}
fmode == "pack" {
  line = tolower($0); gsub(/[[:space:]]/, "", line)
  if (line !~ /^[0-9a-f]*$/) { _zc_fail(4) }
  HBUF = HBUF line
  while (length(HBUF) >= 16384) {
    for (i = 0; i < 8192; i++) { FB[i] = _cx_hd(substr(HBUF, 2 * i + 1, 2)); if (FB[i] == 0) _zc_fail(4) }
    HBUF = substr(HBUF, 16385)
    fidx++; _zf_pack_frame(cid, fidx, 8192)
  }
}
fmode == "unpack_bundle" {
  if (NF != 5 || n_bcids < 1) { _zc_fail(4) }
  cid = $1; fidx = $2 + 0; exp_len = $3 + 0; exp_crc = _cx_hex32(tolower($4))
  if (!(cid in BCID_ORD)) { _zc_fail(4) }
  stg = BCID_ORD[cid]
  if (stg < cur_stg) { _zc_fail(4) }
  if (stg > cur_stg) {
    if (stg != cur_stg + 1) { _zc_fail(4) }
    if (cur_stg >= 1) { printf "\n__NAOKO_CFG_SEP_%d__\n", cur_stg }
    cur_stg = stg
  }
  SEEN_CNT[stg]++
  if (fidx != SEEN_CNT[stg]) { _zc_fail(4) }
  if (exp_len <= 0 || exp_len > 1048576 || $4 !~ /^[0-9a-fA-F]+$/ || length($4) != 8) { _zc_fail(4) }
  _zf_b85_dec($5)
  IN_MODE = "arr"; STRIP_NUL = 0; BPOS = 0; DATA_END = NIN; BYTE_CAP = exp_len
  _zc_inflate_stream()
  if (OUT_N != exp_len || CRC != exp_crc) { _zc_fail(4) }
}
fmode == "unpack" {
  if (NF != 5) { next }
  if (target_cid != "" && $1 != target_cid) { next }
  exp_len = $3 + 0; exp_crc = _cx_hex32(tolower($4))
  if (exp_len < 0 || exp_len > 1048576) { _zc_fail(2) }
  _zf_b85_dec($5)
  IN_MODE = "arr"; STRIP_NUL = 0; BPOS = 0; DATA_END = NIN; BYTE_CAP = exp_len
  if (exp_len == 0) { next }
  _zc_inflate_stream()
  if (OUT_N != exp_len || CRC != exp_crc) { _zc_fail(4) }
}
END {
  if (err_code != 0) { exit err_code }
  if (fmode == "unpack_bundle") {
    if (n_bcids < 1 || cur_stg != n_bcids) { _zc_fail(4) }
    for (i = 1; i <= n_bcids; i++) { if (SEEN_CNT[i] < 1) _zc_fail(4) }
  }
  if (fmode == "pack" && length(HBUF) > 0) {
    if ((length(HBUF) % 2) != 0) { _zc_fail(4) }
    nf = length(HBUF) / 2
    for (i = 0; i < nf; i++) { FB[i] = _cx_hd(substr(HBUF, 2 * i + 1, 2)); if (FB[i] == 0) _zc_fail(4) }
    fidx++; _zf_pack_frame(cid, fidx, nf)
  }
}
'

naoko_compress_require_deps() {
  if [[ -z "${_NAOKO_CRYPTO_SH_LOADED:-}" ]]; then
    printf 'ERR\tESTATE\tlib_crypto_sh_not_loaded\n' >&2
    return 1
  fi
  return 0
}

naoko_compress_unzip_member() {
  local archive="${1:-}" member="${2:-}" allow_missing="${3:-0}"
  local max_zip="${4:-${NAOKO_COMPRESS_MAX_ZIP_BYTES}}"
  local max_out="${5:-${NAOKO_COMPRESS_MAX_OUT_BYTES}}"
  naoko_compress_require_deps || return 1
  case "${archive}" in ''|*..*|*[[:cntrl:]]*) printf 'ERR\tEACCES\tunsafe_archive_path\n' >&2; return 1 ;; esac
  [[ -f "${archive}" && -r "${archive}" && ! -L "${archive}" ]] || {
    printf 'ERR\tENOENT\tunreadable_or_symlink_archive\n' >&2; return 1
  }
  case "${member}" in ''|*..*|/*|*[!A-Za-z0-9_./-]*) return 1 ;; esac
  local rc=0
  LC_ALL=C od -An -v -tx1 < "${archive}" 2>/dev/null \
    | _NCZ_MEMBER="${member}" LC_ALL=C awk \
      -v allow_missing="${allow_missing}" -v max_zip_b="${max_zip}" -v max_out_b="${max_out}" \
      "${_NAOKO_CRYPTO_AWK_KERNEL}${_NAOKO_COMPRESS_AWK_INFLATE_CORE}${_NAOKO_COMPRESS_AWK_UNZIP}" || rc=$?
  [[ "${rc}" -eq 0 ]] && return 0
  if [[ "${rc}" -eq 65 ]]; then
    printf 'ERR\tE2BIG\tzip_decompression_ratio_cap_exceeded\n' >&2
    return 1
  fi
  if [[ "${rc}" -eq 2 ]]; then
    printf 'ERR\tE2BIG\tarchive_exceeds_%d_bytes\n' "${max_zip}" >&2
    return 1
  fi
  printf 'ERR\tEZIP\tzip_member_extract_failed:%s\n' "${member}" >&2
  return 1
}

naoko_compress_pack_file() {
  local config_id="${1:-}" fpath="${2:-}"
  naoko_compress_require_deps || return 1
  case "${config_id}" in ''|*[!A-Za-z0-9_.-]*) return 1 ;; esac
  [[ -f "${fpath}" && -r "${fpath}" && ! -L "${fpath}" ]] || return 1
  LC_ALL=C od -An -v -tx1 < "${fpath}" 2>/dev/null \
    | _NCZ_CID="${config_id}" LC_ALL=C awk -v fmode="pack" \
      "${_NAOKO_CRYPTO_AWK_KERNEL}${_NAOKO_COMPRESS_AWK_INFLATE_CORE}${_NAOKO_COMPRESS_AWK_FRAMES}"
}

naoko_compress_unpack_frames() {
  local config_id="${1:-}"
  naoko_compress_require_deps || return 1
  _NCZ_CID="${config_id}" LC_ALL=C awk -v fmode="unpack" \
    "${_NAOKO_CRYPTO_AWK_KERNEL}${_NAOKO_COMPRESS_AWK_INFLATE_CORE}${_NAOKO_COMPRESS_AWK_FRAMES}"
}

readonly _NAOKO_COMPRESS_AWK_LINK_MAIN='
function _lk_fail(c) { err_code = c; exit c }
function _lk_inline(rel,   inc, n_ln, iln) {
  if (rel == "" || rel ~ /\.\./ || substr(rel, 1, 1) == "/" || rel !~ /^[A-Za-z0-9_.\/-]+$/) { _lk_fail(3) }
  inc = root "/src/" rel; n_ln = 0
  while ((getline iln < inc) > 0) {
    n_ln++; if (n_ln > 50000) { close(inc); _lk_fail(3) }
    if (n_ln == 1 && iln ~ /^#!/) { continue }
    if (iln ~ /^\[\[ -n "\$\{_NAOKO_[A-Z0-9_]+_SH_LOADED:-\}" \]\] && return 0$/) { continue }
    print iln
  }
  close(inc)
  if (n_ln < 1) { _lk_fail(3) }
  print ""
}
function _lk_emit_hydrate(   k, sep) {
  printf "readonly _NAOKO_EMBEDDED_CFG_FRAMES=%s%s%s\n", SQ, ENVIRON["_NCZ_FRAMES"], SQ
  printf "readonly _NAOKO_EMBEDDED_CFG_CIDS=\"%s\"\n", ENVIRON["_NCZ_CIDS"]
  for (k = 1; k <= n_vars; k++) { printf "%s=\"\"\n", VARS[k] }
  print ""; print "naoko_boot_hydrate_ram() {"
  print "  local arg=\"\" q=0 raw=\"\" part=\"\""
  print "  for arg in \"$@\"; do"
  print "    case \"${arg}\" in -h|--help|--version|--cookie-help) return 0 ;; -q|--quiet) q=1 ;; esac"
  print "  done"
  print "  if [[ \"${q}\" -eq 0 && \"${TERM:-dumb}\" != \"dumb\" && -t 2 ]]; then"
  printf "    naoko_ui_init 0; naoko_ui_phase \"Unpacking embedded scientometric priors (%s)\"\n", ENVIRON["_NCZ_LABELS"]
  print "  fi"
  printf "  raw=\"$(printf %s%%s%sn%s \"${_NAOKO_EMBEDDED_CFG_FRAMES}\" | naoko_compress_unpack_bundle \"${_NAOKO_EMBEDDED_CFG_CIDS}\")\" || {\n", SQ, BS, SQ
  print "    naoko_core_log_err \"Embedded configuration integrity check failed (CRC-32 mismatch).\"; return 1"
  print "  }"
  for (k = 1; k < n_vars; k++) {
    sep = "$" SQ BS "n" SQ "__NAOKO_CFG_SEP_" k "__$" SQ BS "n" SQ
    printf "  part=\"${raw%%%%%s*}\"; while [[ \"${part}\" == *$%s%sn%s ]]; do part=\"${part%%$%s%sn%s}\"; done; %s=\"${part}\"; raw=\"${raw#*%s}\"\n", sep, SQ, BS, SQ, SQ, BS, SQ, VARS[k], sep
  }
  if (n_vars >= 1) { printf "  %s=\"${raw}\"\n", VARS[n_vars] }
  print "}"; print ""; print "naoko_boot_hydrate_ram \"$@\""
}
BEGIN {
  SQ = sprintf("%c", 39); BS = sprintf("%c", 92); err_code = 0; skip_fn = 0; hydrated = 0; inlined = 0
  root = ENVIRON["_NCZ_ROOT"]; n_vars = split(ENVIRON["_NCZ_VARS"], VARS, ",")
}
lmode == "scan" {
  if ($0 ~ /^readonly NAOKO_CONFIG_[A-Z0-9_]+="\$\{NAOKO_SRC_DIR\}\/[^"]+"$/) {
    k = $0; sub(/^readonly /, "", k); sub(/=.*$/, "", k)
    r = $0; sub(/^.*\$\{NAOKO_SRC_DIR\}\//, "", r); sub(/"$/, "", r)
    CFG_REL[k] = r; next
  }
  if ($0 ~ /^_NAOKO_CFG_[A-Z0-9_]+="\$\(cat < "\$\{NAOKO_CONFIG_[A-Z0-9_]+\}"\)"$/) {
    v = $0; sub(/=.*$/, "", v)
    p = $0; sub(/^.*\$\{/, "", p); sub(/\}.*$/, "", p)
    cid = p; sub(/^NAOKO_CONFIG_/, "", cid)
    if (!(p in CFG_REL)) { _lk_fail(3) }
    printf "%s\t%s\t%s\n", cid, v, CFG_REL[p]
  }
  next
}
NR == 1 && /^#!/ { print $0; print "# Generated deterministically from src/main.sh by Makefile. Do not edit by hand."; next }
skip_fn { if ($0 ~ /^\}/) skip_fn = 0; next }
/^naoko_resolve_src_dir\(\)[[:space:]]*\{/ { skip_fn = 1; next }
/^NAOKO_SRC_DIR=/ || /^readonly NAOKO_SRC_DIR$/ { next }
/^set -euo pipefail$/ { print $0; print "readonly _NAOKO_MONOLITHIC=1"; next }
/^source "\$\{NAOKO_SRC_DIR\}\/[^"]+"$/ {
  rel = $0; sub(/^source "\$\{NAOKO_SRC_DIR\}\//, "", rel); sub(/"$/, "", rel)
  _lk_inline(rel); inlined++; next
}
/^readonly NAOKO_CONFIG_[A-Z0-9_]+="\$\{NAOKO_SRC_DIR\}\/[^"]+"$/ {
  k = $0; sub(/=.*$/, "", k); print k "=\"@ram\""; next
}
/^_NAOKO_CFG_[A-Z0-9_]+="\$\(cat < "\$\{NAOKO_CONFIG_[A-Z0-9_]+\}"\)"$/ {
  if (!hydrated) { hydrated = 1; _lk_emit_hydrate() }
  next
}
{ print }
END {
  if (err_code != 0) { exit err_code }
  if (lmode == "link" && (!hydrated || inlined < 1)) { exit 3 }
}
'

_NCZ_SL_CID=()
_NCZ_SL_IDX=()
_NCZ_SL_HEX=()
naoko_compress_slice_task() {
  local t="$1"
  printf '%s\n' "${_NCZ_SL_HEX[${t}]}" \
    | _NCZ_CID="${_NCZ_SL_CID[${t}]}" LC_ALL=C awk -v fmode="pack" -v base_idx="${_NCZ_SL_IDX[${t}]}" \
      "${_NAOKO_CRYPTO_AWK_KERNEL}${_NAOKO_COMPRESS_AWK_INFLATE_CORE}${_NAOKO_COMPRESS_AWK_FRAMES}"
}

naoko_compress_pack_parallel() {
  local jobs="${1:-1}" spec="" cid="" fpath="" slices="" rem="" sl="" sidx=0 n_tasks=0 i=1
  shift || return 1
  naoko_compress_require_deps || return 1
  _NCZ_SL_CID=(); _NCZ_SL_IDX=(); _NCZ_SL_HEX=()
  if [[ -n "${_NAOKO_PARALLEL_SH_LOADED:-}" ]]; then naoko_parallel_reset; fi
  for spec in "$@"; do
    cid="${spec%%:*}"; fpath="${spec#*:}"
    case "${cid}" in ''|*[!A-Za-z0-9_.-]*) return 1 ;; esac
    [[ -f "${fpath}" && -r "${fpath}" && ! -L "${fpath}" ]] || return 1
    slices="$(LC_ALL=C od -An -v -tx1 < "${fpath}" 2>/dev/null | LC_ALL=C awk '
      { h = tolower($0); gsub(/[[:space:]]/, "", h); b = b h
        while (length(b) >= 16384) { print substr(b, 1, 16384); b = substr(b, 16385) } }
      END { if ((length(b) % 2) != 0 || (length(b) == 0 && NR == 0)) exit 4; if (length(b) > 0) print b }')" || return 1
    sidx=0; rem="${slices}"
    while [[ -n "${rem}" ]]; do
      case "${rem}" in *$'\n'*) sl="${rem%%$'\n'*}"; rem="${rem#*$'\n'}" ;; *) sl="${rem}"; rem="" ;; esac
      [[ -n "${sl}" ]] || continue
      n_tasks=$((n_tasks + 1))
      _NCZ_SL_CID[${n_tasks}]="${cid}"; _NCZ_SL_IDX[${n_tasks}]="${sidx}"; _NCZ_SL_HEX[${n_tasks}]="${sl}"
      if [[ -n "${_NAOKO_PARALLEL_SH_LOADED:-}" ]]; then _NP_TASK_WEIGHT[${n_tasks}]="${#sl}"; fi
      sidx=$((sidx + 1))
    done
  done
  [[ "${n_tasks}" -gt 0 ]] || return 1
  if [[ -n "${_NAOKO_PARALLEL_SH_LOADED:-}" && "${jobs}" -gt 1 && "${n_tasks}" -gt 1 ]]; then
    naoko_parallel_run_pool "${jobs}" "${n_tasks}" naoko_compress_slice_task 0 0 0 || return 1
    [[ "${_NP_FIRST_ERR_RC}" -eq 0 ]] || return 1
    while [[ "${i}" -le "${n_tasks}" ]]; do printf '%s\n' "${_NP_OUT[${i}]}"; i=$((i + 1)); done
    return 0
  fi
  while [[ "${i}" -le "${n_tasks}" ]]; do naoko_compress_slice_task "${i}" || return 1; i=$((i + 1)); done
}

naoko_compress_unpack_bundle() {
  local cids_csv="${1:-ENGINES,PROMPTS,FIELDS}"
  naoko_compress_require_deps || return 1
  _NCZ_CID="" _NCZ_BUNDLE_CIDS="${cids_csv}" LC_ALL=C awk -v fmode="unpack_bundle" \
    "${_NAOKO_CRYPTO_AWK_KERNEL}${_NAOKO_COMPRESS_AWK_INFLATE_CORE}${_NAOKO_COMPRESS_AWK_FRAMES}"
}

naoko_compress_compile_main() {
  local root="${1:-.}" jobs="${2:-1}" main_f="" cfg_map="" rem="" ln=""
  local cid="" vname="" rel="" bname="" cids_csv="" vars_csv="" lbls_csv="" frames="" specs=()
  naoko_compress_require_deps || return 1
  main_f="${root%/}/src/main.sh"
  [[ -f "${main_f}" && -r "${main_f}" && ! -L "${main_f}" ]] || return 1
  cfg_map="$(LC_ALL=C awk -v lmode="scan" "${_NAOKO_COMPRESS_AWK_LINK_MAIN}" < "${main_f}")" || return 1
  [[ -n "${cfg_map}" ]] || return 1
  rem="${cfg_map}"
  while [[ -n "${rem}" ]]; do
    case "${rem}" in *$'\n'*) ln="${rem%%$'\n'*}"; rem="${rem#*$'\n'}" ;; *) ln="${rem}"; rem="" ;; esac
    [[ -n "${ln}" ]] || continue
    cid="${ln%%$'\t'*}"; ln="${ln#*$'\t'}"; vname="${ln%%$'\t'*}"; rel="${ln#*$'\t'}"
    bname="${rel##*/}"
    cids_csv="${cids_csv:+${cids_csv},}${cid}"
    vars_csv="${vars_csv:+${vars_csv},}${vname}"
    lbls_csv="${lbls_csv:+${lbls_csv}, }${bname}"
    specs=( ${specs[@]+"${specs[@]}"} "${cid}:${root%/}/src/${rel}" )
  done
  frames="$(naoko_compress_pack_parallel "${jobs}" "${specs[@]}")" || return 1
  printf '%s\n' "${frames}" | naoko_compress_unpack_bundle "${cids_csv}" >/dev/null || return 1
  _NCZ_ROOT="${root%/}" _NCZ_FRAMES="${frames}" _NCZ_CIDS="${cids_csv}" \
    _NCZ_VARS="${vars_csv}" _NCZ_LABELS="${lbls_csv}" \
    LC_ALL=C awk -v lmode="link" "${_NAOKO_COMPRESS_AWK_LINK_MAIN}" < "${main_f}"
}
