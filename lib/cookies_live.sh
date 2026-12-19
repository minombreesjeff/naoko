#!/usr/bin/env bash
# lib/cookies_live.sh - Opt-in READ-ONLY live browser cookie importer for naoko
# asuka amendment (user-approved, default-deny): the OC4 hard-block on live browser stores
# remains in force for every code path EXCEPT this module, which is reachable only through
# the explicit CLI flag --from-browser <id> (naoko_main -> naoko_cook_export_live).
# Scope is strictly cookie stores - nothing more (never passwords, history, cache, or
# local state) and nothing less (all profiles of the chosen store are exported). Reads
# are byte-stream only; nothing is ever written back to a browser profile. Extracted
# rows land in a 0600 scratch Netscape jar that the standard session host-pinning layer
# (lib/session.sh) consumes; the jar dies with the EXIT INT TERM trap.
# Supported ids: safari chrome chromium brave edge vivaldi opera firefox librewolf waterfox lynx
# Chrome-family v10/v11 cookie values are decrypted locally in pure POSIX awk memory
# (PBKDF2-HMAC-SHA1 + AES-128-CBC + Chromium v24 32-byte domain-hash strip; zero argv or
# temp-file key exposure); v20 App-Bound is refused with a warning.
# Keep only function and readonly constant definitions here (zero top-level execution).

[[ -n "${_NAOKO_COOKIES_LIVE_SH_LOADED:-}" ]] && return 0
readonly _NAOKO_COOKIES_LIVE_SH_LOADED=1

readonly NAOKO_COOK_MAX_DB_BYTES=8388608
readonly NAOKO_COOK_AES_IV_HEX="20202020202020202020202020202020"

# Minimal read-only SQLite 3 table dumper in pure POSIX awk (BSD bwk/nawk, Debian mawk, GNU gawk).
# Uses O(N) 4 KiB page-chunked hex indexing (CH[]) to avoid quadratic string concatenation on large DBs.
# stdin: hex dump (od -An -v -tx1). ENVIRON["_NCK_TABLE"] = table name.
# stdout: line 1 = TAB-separated column names (recovered from CREATE TABLE), then data rows.
# Blob values are emitted as "hex:"-prefixed lowercase hex. Exit: 2 size, 4 format, 6 walk bound, 7 table error.
readonly _NAOKO_COOK_AWK_SQLITE='
function _cq_hd(h) {
  return (index("0123456789abcdef", substr(h, 1, 1)) - 1) * 16 + (index("0123456789abcdef", substr(h, 2, 1)) - 1)
}
function _cq_db_b(i,   ci, bi) {
  if (i < 0 || i >= TOT_B) { return 0 }
  ci = int(i / 4096)
  bi = (i % 4096) * 2 + 1
  return _cq_hd(substr(CH[ci], bi, 2))
}
function _cq_db_be(off, n,   v, i) {
  v = 0
  for (i = 0; i < n; i++) { v = v * 256 + _cq_db_b(off + i) }
  return v
}
function _cq_db_varint(off,   v, i, c) {
  v = 0
  for (i = 0; i < 8; i++) {
    c = _cq_db_b(off + i)
    v = v * 128 + (c % 128)
    if (c < 128) { _CQ_VN = i + 1; return v }
  }
  _CQ_VN = 9
  return v * 256 + _cq_db_b(off + 8)
}
function _cq_slice(off, n,   out, rem, ci, bo, take) {
  out = ""; rem = n
  while (rem > 0 && off < TOT_B) {
    ci = int(off / 4096); bo = off % 4096
    take = 4096 - bo
    if (take > rem) { take = rem }
    out = out substr(CH[ci], 2 * bo + 1, 2 * take)
    off += take; rem -= take
  }
  return out
}
function _cqb(hx, i) {
  if (i < 0 || 2 * i + 1 > length(hx)) { return 0 }
  return _cq_hd(substr(hx, 2 * i + 1, 2))
}
function _cq_varint(hx, off,   v, i, c) {
  v = 0
  for (i = 0; i < 8; i++) {
    c = _cqb(hx, off + i)
    v = v * 128 + (c % 128)
    if (c < 128) { _CQ_VN = i + 1; return v }
  }
  _CQ_VN = 9
  return v * 256 + _cqb(hx, off + 8)
}
function _cq_serial_len(st) {
  if (st == 0 || st == 8 || st == 9) { return 0 }
  if (st == 1) { return 1 }
  if (st == 2) { return 2 }
  if (st == 3) { return 3 }
  if (st == 4) { return 4 }
  if (st == 5) { return 6 }
  if (st == 6 || st == 7) { return 8 }
  if (st >= 12) { return int((st - 12) / 2) }
  return 0
}
function _cq_int(hx, off, n,   v, i, lim) {
  v = 0
  for (i = 0; i < n; i++) { v = v * 256 + _cqb(hx, off + i) }
  lim = 1
  for (i = 0; i < 8 * n - 1; i++) { lim = lim * 2 }
  if (v >= lim) { v = v - 2 * lim }
  return v
}
function _cq_clean(s) {
  gsub(/[\t\r\n]/, " ", s)
  return s
}
function _cq_bytes(hx, off, n,   s, i) {
  s = ""
  for (i = 0; i < n; i++) { s = s sprintf("%c", _cqb(hx, off + i)) }
  return s
}
function _cq_cellval(hx, off, st) {
  if (st == 0) { return "" }
  if (st >= 1 && st <= 6) { return sprintf("%.0f", _cq_int(hx, off, _cq_serial_len(st))) }
  if (st == 7) { return "" }
  if (st == 8) { return "0" }
  if (st == 9) { return "1" }
  if (st == 10 || st == 11) { exit 4 }
  if (st % 2 == 1) { return _cq_clean(_cq_bytes(hx, off, int((st - 13) / 2))) }
  return "hex:" substr(hx, 2 * off + 1, 2 * int((st - 12) / 2))
}
function _cq_parse_record(hx,   hlen, cur, st, n) {
  hlen = _cq_varint(hx, 0)
  cur = _CQ_VN
  RC = 0
  while (cur < hlen && RC < 256) {
    st = _cq_varint(hx, cur)
    cur += _CQ_VN
    RC++
    QRT[RC] = st
  }
  cur = hlen
  for (n = 1; n <= RC; n++) {
    QRV[n] = _cq_cellval(hx, cur, QRT[n])
    cur += _cq_serial_len(QRT[n])
  }
}
function _cq_add_col(seg,   t, c1, bt, sq) {
  gsub(/^[[:space:]]+|[[:space:]]+$/, "", seg)
  if (seg == "") { return }
  t = seg
  sub(/[[:space:]].*$/, "", t)
  if (t == "") { return }
  c1 = toupper(t)
  if (c1 == "PRIMARY" || c1 == "UNIQUE" || c1 == "CHECK" || c1 == "FOREIGN" || c1 == "CONSTRAINT") { return }
  bt = sprintf("%c", 96)
  sq = sprintf("%c", 39)
  while (length(t) > 1) {
    c1 = substr(t, 1, 1)
    if (c1 == "[") { c1 = "]" }
    if (c1 == "\"" || c1 == bt || c1 == sq || c1 == "]") {
      if (substr(t, length(t), 1) == c1) { t = substr(t, 2, length(t) - 2) } else { break }
    } else { break }
  }
  COLS[++NCOLS] = t
}
function _cq_parse_cols(sql,   i, n, depth, seg, c) {
  NCOLS = 0
  n = length(sql)
  i = 1
  depth = 0
  seg = ""
  while (i <= n && substr(sql, i, 1) != "(") { i++ }
  if (i > n) { return }
  i++
  while (i <= n) {
    c = substr(sql, i, 1)
    if (c == "(") { depth++; seg = seg c }
    else if (c == ")") {
      if (depth == 0) { break }
      depth--
      seg = seg c
    }
    else if (c == "," && depth == 0) { _cq_add_col(seg); seg = "" }
    else { seg = seg c }
    i++
  }
  if (seg != "") { _cq_add_col(seg) }
}
function _cq_emit_row(   i, v, out) {
  ROWS++
  if (ROWS > 20000) { exit 2 }
  out = ""
  for (i = 1; i <= NCOLS; i++) {
    v = (i <= RC) ? QRV[i] : ""
    out = (i == 1) ? v : (out "\t" v)
  }
  print out
}
function _cq_dispatch() {
  if (MODE == "master") {
    if (RC >= 5 && QRV[1] == "table" && tolower(QRV[2]) == tolower(TABLE)) {
      ROOT = QRV[4] + 0
      SQLTXT = QRV[5]
    }
    return
  }
  _cq_emit_row()
}
function _cq_walk(pgno, depth,   bo, hoff, pt, ncell, i, cptr, cp, plen, rid, X, M, K, loc, pay, ovf, need, obo, chunk) {
  if (depth > 24 || pgno < 1 || pgno > NPAGES) { exit 6 }
  VIS++
  if (VIS > 8192) { exit 6 }
  bo = (pgno - 1) * PSIZE
  hoff = (pgno == 1) ? 100 : 0
  pt = _cq_db_b(bo + hoff)
  if (pt == 5) {
    ncell = _cq_db_be(bo + hoff + 3, 2)
    for (i = 0; i < ncell; i++) {
      cptr = _cq_db_be(bo + hoff + 12 + 2 * i, 2)
      if (cptr == 0 && PSIZE == 65536) { cptr = 65536 }
      cp = bo + cptr
      _cq_walk(_cq_db_be(cp, 4), depth + 1)
    }
    _cq_walk(_cq_db_be(bo + hoff + 8, 4), depth + 1)
    return
  }
  if (pt != 13) { return }
  ncell = _cq_db_be(bo + hoff + 3, 2)
  for (i = 0; i < ncell; i++) {
    cptr = _cq_db_be(bo + hoff + 8 + 2 * i, 2)
    if (cptr == 0 && PSIZE == 65536) { cptr = 65536 }
    cp = bo + cptr
    plen = _cq_db_varint(cp)
    cp += _CQ_VN
    rid = _cq_db_varint(cp)
    cp += _CQ_VN
    if (plen < 0 || plen > 1048576) { exit 6 }
    X = USABLE - 35
    if (plen <= X) {
      _cq_parse_record(_cq_slice(cp, plen))
      _cq_dispatch()
      continue
    }
    M = int((USABLE - 12) * 32 / 255) - 23
    K = M + int((plen - M) % (USABLE - 4))
    loc = (K <= X) ? K : M
    pay = _cq_slice(cp, loc)
    ovf = _cq_db_be(cp + loc, 4)
    need = plen - loc
    while (need > 0 && ovf >= 1 && ovf <= NPAGES) {
      obo = (ovf - 1) * PSIZE
      chunk = (need > USABLE - 4) ? USABLE - 4 : need
      pay = pay _cq_slice(obo + 4, chunk)
      need -= chunk
      ovf = _cq_db_be(obo, 4)
      OFW++
      if (OFW > 100000) { exit 6 }
    }
    if (need > 0) { exit 6 }
    _cq_parse_record(pay)
    _cq_dispatch()
  }
}
BEGIN { HBUF = ""; NCH = 0; TOT_HEX = 0 }
{
  gsub(/[[:space:]]/, "")
  HBUF = HBUF $0
  while (length(HBUF) >= 8192) {
    TOT_HEX += 8192
    if (TOT_HEX > 16777216) { exit 2 }
    CH[NCH++] = substr(HBUF, 1, 8192)
    HBUF = substr(HBUF, 8193)
  }
}
END {
  if (TOT_HEX > 16777216) { exit 2 }
  if (length(HBUF) > 0) {
    TOT_HEX += length(HBUF)
    if (TOT_HEX > 16777216) { exit 2 }
    CH[NCH++] = HBUF
    HBUF = ""
  }
  TOT_B = int(TOT_HEX / 2)
  if (TOT_B < 100) { exit 2 }
  if (_cq_slice(0, 16) != "53514c69746520666f726d6174203300") { exit 4 }
  PSIZE = _cq_db_be(16, 2)
  if (PSIZE == 1) { PSIZE = 65536 }
  if (PSIZE < 512 || PSIZE > 65536 || PSIZE % 2 != 0) { exit 4 }
  USABLE = PSIZE - _cq_db_b(20)
  if (USABLE < 480) { exit 4 }
  if (_cq_db_be(56, 4) != 1) { exit 4 }
  NPAGES = int(TOT_B / PSIZE)
  if (NPAGES < 1) { exit 4 }
  TABLE = ENVIRON["_NCK_TABLE"]
  if (TABLE == "") { exit 7 }
  MODE = "master"
  ROOT = 0
  SQLTXT = ""
  VIS = 0
  OFW = 0
  ROWS = 0
  _cq_walk(1, 0)
  if (ROOT < 1) { exit 7 }
  _cq_parse_cols(SQLTXT)
  if (NCOLS < 1) { exit 7 }
  out = COLS[1]
  for (i = 2; i <= NCOLS; i++) { out = out "\t" COLS[i] }
  print out
  MODE = "data"
  _cq_walk(ROOT, 0)
}
'

# Firefox family (moz_cookies): dump rows -> Netscape 7-column lines (domain|sub|path|secure|expiry|name|value).
readonly _NAOKO_COOK_AWK_FF_MAP='
BEGIN { FS = "\t" }
NR == 1 {
  n = split($0, C, "\t")
  for (i = 1; i <= n; i++) {
    lc = tolower(C[i]); gsub(/^ +| +$/, "", lc)
    if (lc == "host") { hh = i }
    else if (lc == "name") { hn = i }
    else if (lc == "value") { hv = i }
    else if (lc == "path") { hp = i }
    else if (lc == "expiry") { hx = i }
    else if (lc == "issecure") { hs = i }
  }
  if (!hh || !hn || !hv || !hp || !hx) { exit 3 }
  next
}
{
  host = (hh <= NF) ? $hh : ""
  if (host == "") { next }
  nm = (hn <= NF) ? $hn : ""
  val = (hv <= NF) ? $hv : ""
  pa = (hp <= NF) ? $hp : ""
  if (pa == "") { pa = "/" }
  exs = (hx <= NF) ? $hx : "0"
  gsub(/^[[:space:]]+|[[:space:]]+$/, "", exs)
  exv = (exs ~ /^[0-9]+$/) ? (exs + 0.0) : 0
  if (exv > 100000000000.0) { exv = int(exv / 1000.0) }
  sec = (hs && hs <= NF && ($hs + 0) == 1) ? "TRUE" : "FALSE"
  fl = (substr(host, 1, 1) == ".") ? "TRUE" : "FALSE"
  printf "%s\t%s\t%s\t%s\t%.0f\t%s\t%s\n", host, fl, pa, sec, exv, nm, val
}
'

# Chrome family (cookies): dump rows -> 8 columns; encrypted_value hex blob passed through for decrypt.
readonly _NAOKO_COOK_AWK_CH_MAP='
BEGIN { FS = "\t" }
NR == 1 {
  n = split($0, C, "\t")
  for (i = 1; i <= n; i++) {
    lc = tolower(C[i]); gsub(/^ +| +$/, "", lc)
    if (lc == "host_key" || lc == "host") { ih = i }
    else if (lc == "name") { inn = i }
    else if (lc == "value") { iv = i }
    else if (lc == "path") { ip = i }
    else if (lc == "expires_utc" || lc == "expiry") { ix = i }
    else if (lc == "is_secure" || lc == "secure") { is = i }
    else if (lc == "encrypted_value") { ie = i }
  }
  if (!ih || !inn || !iv || !ip || !ix) { exit 3 }
  next
}
{
  host = (ih <= NF) ? $ih : ""
  if (host == "") { next }
  nm = (inn <= NF) ? $inn : ""
  val = (iv <= NF) ? $iv : ""
  pa = (ip <= NF) ? $ip : ""
  if (pa == "") { pa = "/" }
  exs = (ix <= NF) ? $ix : "0"
  gsub(/^[[:space:]]+|[[:space:]]+$/, "", exs)
  exv = (exs ~ /^[0-9]+$/) ? (exs + 0.0) : 0
  if (exv > 0) {
    exv = int((exv + 500000.0) / 1000000.0) - 11644473600.0
    if (exv <= 0) { exv = 1 }
  }
  sec = (is && is <= NF && ($is + 0) == 1) ? "TRUE" : "FALSE"
  fl = (substr(host, 1, 1) == ".") ? "TRUE" : "FALSE"
  enc = (ie && ie <= NF) ? $ie : ""
  sub(/^hex:/, "", enc)
  printf "%s\t%s\t%s\t%s\t%.0f\t%s\t%s\t%s\n", host, fl, pa, sec, exv, nm, val, enc
}
'

# Safari Cookies.binarycookies parser: O(N) 4 KiB page-chunked hex dump -> Netscape 7-column lines.
# Page-offset table is big-endian; page headers/cookie records are little-endian; dates are signed
# little-endian IEEE-754 doubles in Mac-epoch seconds (2001-01-01 = 978307200 unix; 0.0 = session).
readonly _NAOKO_COOK_AWK_SAFARI='
function _csb(i,   ci, bi, h) {
  if (i < 0 || i >= TOT_B) { return 0 }
  ci = int(i / 4096)
  bi = (i % 4096) * 2 + 1
  h = substr(CH[ci], bi, 2)
  return (index("0123456789abcdef", substr(h, 1, 1)) - 1) * 16 + (index("0123456789abcdef", substr(h, 2, 1)) - 1)
}
function _csb_be32(o,   v, i) {
  v = 0
  for (i = 0; i < 4; i++) { v = v * 256 + _csb(o + i) }
  return v
}
function _csb_le32(o,   v, i) {
  v = 0
  for (i = 3; i >= 0; i--) { v = v * 256 + _csb(o + i) }
  return v
}
function _csb_str(o,   s, n, c) {
  s = ""
  for (n = 0; n < 2048; n++) {
    c = _csb(o + n)
    if (c == 0) { break }
    if (c < 32 || c == 127) { s = s " " }
    else { s = s sprintf("%c", c) }
  }
  return s
}
function _csb_unix_exp(o,   m, raw_e, sign, i, b6, b7, v, e, ux) {
  m = 0
  for (i = 5; i >= 0; i--) { m = m * 256 + _csb(o + i) }
  b6 = _csb(o + 6)
  b7 = _csb(o + 7)
  sign = (b7 >= 128) ? -1.0 : 1.0
  m = m + (b6 % 16) * 281474976710656.0
  raw_e = int(b6 / 16) + (b7 % 128) * 16
  if (raw_e == 0 && m == 0) { return 0 }
  if (raw_e >= 2047) { return 0 }
  v = (raw_e == 0) ? (m / 4503599627370496.0) : (1.0 + m / 4503599627370496.0)
  e = (raw_e == 0) ? -1022 : (raw_e - 1023)
  if (e > 62) { e = 62 }
  if (e < -62) { v = 0.0; e = 0 }
  while (e > 0) { v = v * 2.0; e-- }
  while (e < 0) { v = v / 2.0; e++ }
  ux = int(sign * v + 978307200.0)
  return (ux <= 0) ? 1 : ux
}
BEGIN { HBUF = ""; NCH = 0; TOT_HEX = 0 }
{
  gsub(/[[:space:]]/, "")
  HBUF = HBUF $0
  while (length(HBUF) >= 8192) {
    TOT_HEX += 8192
    if (TOT_HEX > 16777216) { exit 2 }
    CH[NCH++] = substr(HBUF, 1, 8192)
    HBUF = substr(HBUF, 8193)
  }
}
END {
  if (TOT_HEX > 16777216) { exit 2 }
  if (length(HBUF) > 0) {
    TOT_HEX += length(HBUF)
    if (TOT_HEX > 16777216) { exit 2 }
    CH[NCH++] = HBUF
    HBUF = ""
  }
  TOT_B = int(TOT_HEX / 2)
  if (TOT_B < 12 || substr(CH[0], 1, 8) != "636f6f6b") { exit 4 }
  npg = _csb_be32(4)
  if (npg < 1 || npg > 4096) { exit 4 }
  rows = 0
  for (pg = 1; pg <= npg; pg++) {
    po = _csb_be32(8 + 4 * (pg - 1))
    if (po < 1 || po >= TOT_B) { continue }
    if (_csb_le32(po) != 256) { continue }
    nck = _csb_le32(po + 4)
    if (nck < 1 || nck > 4096) { continue }
    for (ci = 0; ci < nck; ci++) {
      co = _csb_le32(po + 8 + 4 * ci)
      if (co < 1) { continue }
      cb = po + co
      flg = _csb_le32(cb + 4)
      uo = _csb_le32(cb + 12)
      no = _csb_le32(cb + 16)
      pa = _csb_le32(cb + 20)
      vo = _csb_le32(cb + 24)
      expm = _csb_unix_exp(cb + 28)
      url = _csb_str(cb + uo)
      nmm = _csb_str(cb + no)
      pth = _csb_str(cb + pa)
      val = _csb_str(cb + vo)
      if (nmm == "") { continue }
      host = url
      sub("^https?://", "", host)
      sub("/.*$", "", host)
      sub(":[0-9]+$", "", host)
      gsub(/[[:space:]]/, "", host)
      if (host == "") { continue }
      if (pth == "") { pth = "/" }
      sub_fl = (substr(host, 1, 1) == ".") ? "TRUE" : "FALSE"
      sec_fl = (flg % 2 == 1) ? "TRUE" : "FALSE"
      rows++
      if (rows > 20000) { exit 2 }
      printf "%s\t%s\t%s\t%s\t%.0f\t%s\t%s\n", host, sub_fl, pth, sec_fl, expm, nmm, val
    }
  }
}
'

# Pure POSIX awk PBKDF2-HMAC-SHA1 (dkLen = 16 bytes, 1..20000 iterations, RFC 2104 >64B key hash).
# Zero bitwise awk extensions (BSD bwk/nawk, Debian mawk, GNU gawk safe); secrets via ENVIRON only.
readonly _NAOKO_COOK_AWK_PBKDF2='
function _cp_init(   a, b, r, ra, ro, x, y, f, i) {
  P2[0] = 1
  for (i = 1; i <= 32; i++) { P2[i] = P2[i - 1] * 2 }
  for (i = 0; i <= 255; i++) { ORD[sprintf("%c", i)] = i }
  for (a = 0; a < 16; a++) {
    for (b = 0; b < 16; b++) {
      r = 0; ra = 0; ro = 0; x = a; y = b; f = 1
      for (i = 0; i < 4; i++) {
        if ((x % 2) != (y % 2)) { r += f }
        if ((x % 2) == 1 && (y % 2) == 1) { ra += f }
        if ((x % 2) == 1 || (y % 2) == 1) { ro += f }
        x = int(x / 2); y = int(y / 2); f *= 2
      }
      NX[a * 16 + b] = r; NA[a * 16 + b] = ra; NO[a * 16 + b] = ro
    }
  }
  for (a = 0; a < 256; a++) {
    for (b = 0; b < 256; b++) {
      BX[a * 256 + b] = NX[int(a / 16) * 16 + int(b / 16)] * 16 + NX[(a % 16) * 16 + (b % 16)]
      BA[a * 256 + b] = NA[int(a / 16) * 16 + int(b / 16)] * 16 + NA[(a % 16) * 16 + (b % 16)]
      BO[a * 256 + b] = NO[int(a / 16) * 16 + int(b / 16)] * 16 + NO[(a % 16) * 16 + (b % 16)]
    }
  }
}
function _cp_xor32(x, y,   x0, x1, x2, x3, y0, y1, y2, y3) {
  x0 = x % 256; x = int(x / 256); x1 = x % 256; x = int(x / 256); x2 = x % 256; x3 = int(x / 256)
  y0 = y % 256; y = int(y / 256); y1 = y % 256; y = int(y / 256); y2 = y % 256; y3 = int(y / 256)
  return ((BX[x3 * 256 + y3] * 256 + BX[x2 * 256 + y2]) * 256 + BX[x1 * 256 + y1]) * 256 + BX[x0 * 256 + y0]
}
function _cp_and32(x, y,   x0, x1, x2, x3, y0, y1, y2, y3) {
  x0 = x % 256; x = int(x / 256); x1 = x % 256; x = int(x / 256); x2 = x % 256; x3 = int(x / 256)
  y0 = y % 256; y = int(y / 256); y1 = y % 256; y = int(y / 256); y2 = y % 256; y3 = int(y / 256)
  return ((BA[x3 * 256 + y3] * 256 + BA[x2 * 256 + y2]) * 256 + BA[x1 * 256 + y1]) * 256 + BA[x0 * 256 + y0]
}
function _cp_or32(x, y,   x0, x1, x2, x3, y0, y1, y2, y3) {
  x0 = x % 256; x = int(x / 256); x1 = x % 256; x = int(x / 256); x2 = x % 256; x3 = int(x / 256)
  y0 = y % 256; y = int(y / 256); y1 = y % 256; y = int(y / 256); y2 = y % 256; y3 = int(y / 256)
  return ((BO[x3 * 256 + y3] * 256 + BO[x2 * 256 + y2]) * 256 + BO[x1 * 256 + y1]) * 256 + BO[x0 * 256 + y0]
}
function _cp_rotl(x, k,   d, hi) {
  d = P2[32 - k]; hi = int(x / d)
  return (x - hi * d) * P2[k] + hi
}
function _cp_sha1_blk(H, B, off,   t, a, b, c, d, e, f, k, tmp, W) {
  for (t = 0; t < 16; t++) {
    W[t] = ((B[off + 4 * t] * 256 + B[off + 4 * t + 1]) * 256 + B[off + 4 * t + 2]) * 256 + B[off + 4 * t + 3]
  }
  for (t = 16; t < 80; t++) {
    W[t] = _cp_rotl(_cp_xor32(_cp_xor32(W[t - 3], W[t - 8]), _cp_xor32(W[t - 14], W[t - 16])), 1)
  }
  a = H[0]; b = H[1]; c = H[2]; d = H[3]; e = H[4]
  for (t = 0; t < 80; t++) {
    if (t < 20)      { f = _cp_xor32(d, _cp_and32(b, _cp_xor32(c, d))); k = 1518500249 }
    else if (t < 40) { f = _cp_xor32(_cp_xor32(b, c), d); k = 1859775393 }
    else if (t < 60) { f = _cp_or32(_cp_and32(b, c), _cp_and32(d, _cp_xor32(b, c))); k = 2400959708 }
    else             { f = _cp_xor32(_cp_xor32(b, c), d); k = 3395469782 }
    tmp = (_cp_rotl(a, 5) + f + e + k + W[t]) % 4294967296
    e = d; d = c; c = _cp_rotl(b, 30); b = a; a = tmp
  }
  H[0] = (H[0] + a) % 4294967296; H[1] = (H[1] + b) % 4294967296
  H[2] = (H[2] + c) % 4294967296; H[3] = (H[3] + d) % 4294967296
  H[4] = (H[4] + e) % 4294967296
}
function _cp_sha1_fin(IN, nlen, OUT20, pre_bits, H_IN,   tot, i, bit_len, H, M, w) {
  for (i = 0; i < 5; i++) { H[i] = H_IN[i] }
  for (i = 0; i < nlen; i++) { M[i] = IN[i] }
  M[nlen] = 128; tot = nlen + 1
  while ((tot % 64) != 56) { M[tot++] = 0 }
  bit_len = pre_bits + nlen * 8
  for (i = 7; i >= 0; i--) { M[tot + i] = bit_len % 256; bit_len = int(bit_len / 256) }
  tot += 8
  for (i = 0; i < tot; i += 64) { _cp_sha1_blk(H, M, i) }
  for (i = 0; i < 5; i++) {
    w = H[i]
    OUT20[4 * i + 3] = w % 256; w = int(w / 256)
    OUT20[4 * i + 2] = w % 256; w = int(w / 256)
    OUT20[4 * i + 1] = w % 256; OUT20[4 * i] = int(w / 256)
  }
}
BEGIN {
  _cp_init()
  pw = ENVIRON["_NCK_PW"]; salt = ENVIRON["_NCK_SALT"]
  it = iters + 0
  if (it < 1 || it > 20000) { exit 2 }
  H0[0] = 1732584193; H0[1] = 4023233417; H0[2] = 2562383102; H0[3] = 271733878; H0[4] = 3285377520
  n = length(pw)
  if (n > 64) {
    for (i = 0; i < n; i++) { MSG[i] = ORD[substr(pw, i + 1, 1)] + 0 }
    _cp_sha1_fin(MSG, n, KB, 0, H0)
    for (i = 20; i < 64; i++) { KB[i] = 0 }
  } else {
    for (i = 0; i < 64; i++) { KB[i] = (i < n) ? (ORD[substr(pw, i + 1, 1)] + 0) : 0 }
  }
  for (i = 0; i < 64; i++) { IP[i] = BX[KB[i] * 256 + 54]; OP[i] = BX[KB[i] * 256 + 92] }
  for (i = 0; i < 5; i++) { HI[i] = H0[i]; HO[i] = H0[i] }
  _cp_sha1_blk(HI, IP, 0); _cp_sha1_blk(HO, OP, 0)
  sn = length(salt)
  for (i = 0; i < sn; i++) { MSG[i] = ORD[substr(salt, i + 1, 1)] + 0 }
  MSG[sn] = 0; MSG[sn + 1] = 0; MSG[sn + 2] = 0; MSG[sn + 3] = 1
  _cp_sha1_fin(MSG, sn + 4, U, 512, HI)
  _cp_sha1_fin(U, 20, U, 512, HO)
  for (i = 0; i < 16; i++) { T[i] = U[i] }
  for (n = 2; n <= it; n++) {
    _cp_sha1_fin(U, 20, U, 512, HI)
    _cp_sha1_fin(U, 20, U, 512, HO)
    for (i = 0; i < 16; i++) { T[i] = BX[T[i] * 256 + U[i]] }
  }
  for (i = 0; i < 16; i++) { printf "%02x", T[i] }
}
'

# Pure POSIX awk algebraic GF(2^8) AES-128-CBC decryptor (IV = 16 ASCII spaces 0x20, PKCS#7 verified).
# Supports batch 8-col Chrome TSV mode and single-blob mode, primary->peanuts key fallback, and
# Chromium DB meta.version >= 24 32-byte SHA-256(host_key) domain-binding prefix stripping.
readonly _NAOKO_COOK_AWK_AES_CBC='
function _ca_init(   a, b, r, x, y, f, i, p, xt, inv, s) {
  for (a = 0; a < 16; a++) {
    for (b = 0; b < 16; b++) {
      r = 0; x = a; y = b; f = 1
      for (i = 0; i < 4; i++) {
        if ((x % 2) != (y % 2)) { r += f }
        x = int(x / 2); y = int(y / 2); f *= 2
      }
      NX[a * 16 + b] = r
    }
  }
  for (a = 0; a < 256; a++) {
    for (b = 0; b < 256; b++) {
      BX[a * 256 + b] = NX[int(a / 16) * 16 + int(b / 16)] * 16 + NX[(a % 16) * 16 + (b % 16)]
    }
  }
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
      r = ((r * 2) % 256) + int(r / 128)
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
function _ca_hd(h) {
  return (index("0123456789abcdef", substr(h, 1, 1)) - 1) * 16 + (index("0123456789abcdef", substr(h, 2, 1)) - 1)
}
function _ca_expand_key(khex, RK,   i, r, t0, t1, t2, t3, base) {
  if (length(khex) != 32 || khex !~ /^[0-9a-f]+$/) { return 0 }
  for (i = 0; i < 16; i++) { RK[i] = _ca_hd(substr(khex, 2 * i + 1, 2)) }
  for (i = 4; i < 44; i++) {
    base = (i - 1) * 4
    t0 = RK[base]; t1 = RK[base + 1]; t2 = RK[base + 2]; t3 = RK[base + 3]
    if ((i % 4) == 0) {
      r = t0
      t0 = BX[SBOX[t1] * 256 + RCON[int(i / 4)]]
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
  nb = int(length(body) / 2)
  if (nb < 16 || (nb % 16) != 0 || body !~ /^[0-9a-f]+$/) { _CA_OK = 0; return "" }
  for (i = 0; i < 16; i++) { PREV[i] = 32 }
  plen = 0
  for (blk = 0; blk < nb; blk += 16) {
    for (i = 0; i < 16; i++) {
      C[i] = _ca_hd(substr(body, 2 * (blk + i) + 1, 2))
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
  st = (strip_n > 0 && plen >= strip_n) ? strip_n : 0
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
  FS = "\t"
  _ca_init()
  k1 = tolower(ENVIRON["_NCK_K1"]); k2 = tolower(ENVIRON["_NCK_K2"])
  HAS_K1 = _ca_expand_key(k1, RK1)
  HAS_K2 = (k2 != "" && k2 != k1) ? _ca_expand_key(k2, RK2) : 0
  STRIP_N = ((db_ver + 0) >= 24) ? 32 : 0
  SAW_V20 = 0
  if (mode == "single") {
    res = _ca_dec_blob(tolower(ENVIRON["_NCK_HEXBLOB"]))
    if (_CA_V20) { exit_c = 8; exit 8 }
    if (!_CA_OK) { exit_c = 1; exit 1 }
    printf "%s", res
    exit 0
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
  if (mode == "batch" && SAW_V20 && v20_f != "") {
    print "1" > v20_f
    close(v20_f)
  }
}
'

naoko_cook_valid_id() {
  local id="${1:-}"
  case "${id}" in
    safari|chrome|chromium|brave|edge|vivaldi|opera|firefox|librewolf|waterfox|lynx) return 0 ;;
    *) return 1 ;;
  esac
}

# hex -> binary file via POSIX awk octal escapes + bash printf %b (NUL-safe on every awk flavor).
naoko_cook_hex_to_file() {
  local hex="$1" dest="$2"
  [[ -n "${hex}" && "${#hex}" -le 200000 && $((${#hex} % 2)) -eq 0 ]] || return 1
  case "${hex}" in *[!0-9a-f]*) return 1 ;; esac
  _NCK_HEXBLOB="${hex}" LC_ALL=C awk 'BEGIN {
    s = ENVIRON["_NCK_HEXBLOB"]
    for (i = 1; i + 1 <= length(s); i += 2) {
      hi = index("0123456789abcdef", substr(s, i, 1)) - 1
      lo = index("0123456789abcdef", substr(s, i + 1, 1)) - 1
      printf "\\0%03o", hi * 16 + lo
    }
  }' </dev/null > "${dest}.oct" || { rm -f -- "${dest}.oct"; return 1; }
  printf '%b' "$(cat "${dest}.oct")" > "${dest}" 2>/dev/null || { rm -f -- "${dest}.oct"; return 1; }
  rm -f -- "${dest}.oct"
  return 0
}

# Pure-awk in-memory PBKDF2-HMAC-SHA1: secrets never touch argv or temp files (asuka S4).
# Args: password, [salt="saltysalt"], [iterations=1]. Prints first 16 bytes as 32 lowercase hex chars.
naoko_cook_pbkdf2_sha1_16() {
  local pw="${1:-}" salt="${2:-saltysalt}" iters="${3:-1}" out=""
  case "${iters}" in ''|*[!0-9]*) return 1 ;; esac
  [[ "${iters}" -ge 1 && "${iters}" -le 20000 ]] || return 1
  out="$(_NCK_PW="${pw}" _NCK_SALT="${salt}" LC_ALL=C awk -v iters="${iters}" \
    "${_NAOKO_COOK_AWK_PBKDF2}" </dev/null)" || {
    naoko_core_log_err "pbkdf2_failed"
    return 1
  }
  case "${out}" in ''|*[!0-9a-f]*) naoko_core_log_err "pbkdf2_failed"; return 1 ;; esac
  [[ "${#out}" -eq 32 ]] || { naoko_core_log_err "pbkdf2_failed"; return 1; }
  printf '%s' "${out}"
}

naoko_cook_chrome_key() {
  local browser="$1" svc="" app="" pw="" hex="" os_s=""
  case "${browser}" in
    chrome)   svc="Chrome Safe Storage"; app="chrome" ;;
    chromium) svc="Chromium Safe Storage"; app="chromium" ;;
    brave)    svc="Brave Safe Storage"; app="brave" ;;
    edge)     svc="Microsoft Edge Safe Storage"; app="microsoft-edge" ;;
    vivaldi)  svc="Vivaldi Safe Storage"; app="vivaldi" ;;
    opera)    svc="Opera Safe Storage"; app="opera" ;;
    *) return 1 ;;
  esac
  os_s="${NAOKO_COOK_OS_OVERRIDE:-$(LC_ALL=C uname -s 2>/dev/null || true)}"
  if [[ "${os_s}" == "Darwin" ]]; then
    if command -v security >/dev/null 2>&1; then
      pw="$(security find-generic-password -w -s "${svc}" 2>/dev/null || true)"
      if [[ -n "${pw}" ]]; then
        hex="$(naoko_cook_pbkdf2_sha1_16 "${pw}" "saltysalt" 1003 2>/dev/null || true)"
      fi
    fi
  elif command -v secret-tool >/dev/null 2>&1; then
    pw="$(secret-tool lookup application "${app}" 2>/dev/null || true)"
    if [[ -n "${pw}" ]]; then
      hex="$(naoko_cook_pbkdf2_sha1_16 "${pw}" "saltysalt" 1 2>/dev/null || true)"
    fi
  fi
  [[ -n "${hex}" ]] || hex="$(naoko_cook_pbkdf2_sha1_16 "peanuts" "saltysalt" 1)" || return 1
  [[ "${#hex}" -eq 32 ]] || { naoko_core_log_err "bad_key_length"; return 1; }
  printf '%s' "${hex}"
}

naoko_cook_decrypt_blob() {
  local hex="${1:-}" key_hex="${2:-}" db_ver="${3:-0}" out="" rc=0
  [[ "${#hex}" -ge 16 && "${#hex}" -le 65536 && $((${#hex} % 2)) -eq 0 ]] || return 1
  case "${hex}" in *[!0-9a-fA-F]*) return 1 ;; esac
  out="$(_NCK_HEXBLOB="${hex}" _NCK_K1="${key_hex}" _NCK_K2="" LC_ALL=C awk \
    -v mode="single" -v db_ver="${db_ver}" "${_NAOKO_COOK_AWK_AES_CBC}" </dev/null)" || rc=$?
  if [[ "${rc}" -eq 8 ]]; then
    naoko_core_log_warn "chrome_v20_appbound_not_supported"
    return 1
  fi
  [[ "${rc}" -eq 0 ]] || return 1
  printf '%s' "${out}"
}

naoko_cook_chrome_db_version() {
  local store="$1"
  naoko_cook_dump_sqlite "${store}" "meta" 2>/dev/null | LC_ALL=C awk -F '\t' '
    NR == 1 {
      for (i = 1; i <= NF; i++) {
        c = tolower($i); gsub(/^ +| +$/, "", c)
        if (c == "key") { ik = i } else if (c == "value") { iv = i }
      }
      next
    }
    ik && iv && tolower($ik) == "version" && $iv ~ /^[0-9]+$/ {
      print ($iv + 0); found = 1; exit 0
    }
    END { if (!found) { print 0 } }' || printf '0\n'
}

naoko_cook_dump_sqlite() {
  local db="$1" table="$2" fsize=""
  [[ -n "${table}" ]] || return 1
  [[ -f "${db}" && -r "${db}" && ! -L "${db}" ]] || return 1
  fsize="$(LC_ALL=C wc -c < "${db}" | tr -d '[:space:]')"
  [[ "${fsize}" -le "${NAOKO_COOK_MAX_DB_BYTES}" ]] || {
    naoko_core_log_err "cookie_db_exceeds_cap"
    return 1
  }
  LC_ALL=C od -An -v -tx1 "${db}" 2>/dev/null \
    | _NCK_TABLE="${table}" LC_ALL=C awk "${_NAOKO_COOK_AWK_SQLITE}"
}

naoko_cook_dump_safari() {
  local store="$1" fsize=""
  [[ -f "${store}" && -r "${store}" && ! -L "${store}" ]] || return 1
  fsize="$(LC_ALL=C wc -c < "${store}" | tr -d '[:space:]')"
  [[ "${fsize}" -le "${NAOKO_COOK_MAX_DB_BYTES}" ]] || {
    naoko_core_log_err "cookie_db_exceeds_cap"
    return 1
  }
  LC_ALL=C od -An -v -tx1 "${store}" 2>/dev/null | LC_ALL=C awk "${_NAOKO_COOK_AWK_SAFARI}"
}

naoko_cook_parse_netscape() {
  local src="$1" fsize=""
  [[ -f "${src}" && -r "${src}" && ! -L "${src}" ]] || return 1
  fsize="$(LC_ALL=C wc -c < "${src}" | tr -d '[:space:]')"
  [[ "${fsize}" -le "${NAOKO_COOK_MAX_DB_BYTES}" ]] || {
    naoko_core_log_err "cookie_db_exceeds_cap"
    return 1
  }
  LC_ALL=C tr -d '\000' < "${src}" | LC_ALL=C awk -F '\t' '
    {
      line = $0; sub(/\r$/, "", line)
      if (line ~ /^[[:space:]]*$/) { next }
      if (substr(line, 1, 10) == "#HttpOnly_") {
        nf = split(substr(line, 11), F, "\t")
        if (nf >= 7 && F[1] != "") { print line } else { bad = 1 }
        next
      }
      if (line ~ /^[[:space:]]*#/) { next }
      nf = split(line, F, "\t")
      if (nf < 7) { bad = 1; next }
      if (F[1] != "") { print line }
    }
    END { if (bad) { exit 1 } }'
}

naoko_cook_try_path() {
  local p="${1:-}"
  [[ -n "${p}" && -f "${p}" && -r "${p}" && ! -L "${p}" ]] || return 1
  printf '%s\n' "${p}"
}

naoko_cook_ff_roots() {
  local home="${HOME:-}"
  case "$1" in
    firefox)
      printf '%s\n' "${home}/.mozilla/firefox" \
        "${home}/Library/Application Support/Firefox" \
        "${home}/snap/firefox/common/.mozilla/firefox" \
        "${home}/.var/app/org.mozilla.firefox/.mozilla/firefox"
      ;;
    librewolf)
      printf '%s\n' "${home}/.librewolf" \
        "${home}/Library/Application Support/LibreWolf" \
        "${home}/.var/app/io.gitlab.librewolf-community/.librewolf"
      ;;
    waterfox)
      printf '%s\n' "${home}/.waterfox" \
        "${home}/Library/Application Support/Waterfox" \
        "${home}/.var/app/net.waterfox.waterfox/.waterfox"
      ;;
  esac
}

naoko_cook_chrome_dirs() {
  local home="${HOME:-}"
  case "$1" in
    chrome)
      printf '%s\n' "${home}/.config/google-chrome" \
        "${home}/Library/Application Support/Google/Chrome" \
        "${home}/.var/app/com.google.Chrome/config/google-chrome"
      ;;
    chromium)
      printf '%s\n' "${home}/.config/chromium" \
        "${home}/Library/Application Support/Chromium" \
        "${home}/snap/chromium/common/chromium" \
        "${home}/.var/app/org.chromium.Chromium/config/chromium"
      ;;
    brave)
      printf '%s\n' "${home}/.config/BraveSoftware/Brave-Browser" \
        "${home}/Library/Application Support/BraveSoftware/Brave-Browser" \
        "${home}/.var/app/com.brave.Browser/config/BraveSoftware/Brave-Browser"
      ;;
    edge)
      printf '%s\n' "${home}/.config/microsoft-edge" \
        "${home}/Library/Application Support/Microsoft Edge" \
        "${home}/.var/app/com.microsoft.Edge/config/microsoft-edge"
      ;;
    vivaldi)
      printf '%s\n' "${home}/.config/vivaldi" \
        "${home}/Library/Application Support/Vivaldi" \
        "${home}/.var/app/com.vivaldi.Vivaldi/config/vivaldi"
      ;;
    opera)
      printf '%s\n' "${home}/.config/opera" \
        "${home}/Library/Application Support/com.operasoftware.Opera" \
        "${home}/.var/app/com.opera.Opera/config/opera"
      ;;
  esac
}

naoko_cook_collect_ff_stores() {
  local roots="$1" base="" cand="" p="" rel_list="" cnt=0
  while IFS= read -r base || [[ -n "${base}" ]]; do
    [[ -n "${base}" && -d "${base}" ]] || continue
    for cand in "${base}"/Profiles/*/cookies.sqlite "${base}"/profiles/*/cookies.sqlite "${base}"/*/cookies.sqlite; do
      p="$(naoko_cook_try_path "${cand}")" || continue
      case "${p}" in
        *.default-release*/cookies.sqlite) rel_list="${rel_list}${p}"$'\n' ;;
        *) cnt=$((cnt + 1)); [[ "${cnt}" -le 16 ]] && printf '%s\n' "${p}" ;;
      esac
    done
  done <<EOF_FFR
${roots}
EOF_FFR
  [[ -n "${rel_list}" ]] && printf '%s' "${rel_list}"
  return 0
}

naoko_cook_collect_chrome_stores() {
  local roots="$1" base="" cand="" p="" def_list="" cnt=0
  while IFS= read -r base || [[ -n "${base}" ]]; do
    [[ -n "${base}" && -d "${base}" ]] || continue
    for cand in "${base}"/Profile\ */Cookies "${base}"/Profile\ */Network/Cookies \
                "${base}/Default/Cookies" "${base}/Default/Network/Cookies"; do
      p="$(naoko_cook_try_path "${cand}")" || continue
      case "${p}" in
        */Default/*) def_list="${def_list}${p}"$'\n' ;;
        *) cnt=$((cnt + 1)); [[ "${cnt}" -le 16 ]] && printf '%s\n' "${p}" ;;
      esac
    done
  done <<EOF_CHR
${roots}
EOF_CHR
  [[ -n "${def_list}" ]] && printf '%s' "${def_list}"
  return 0
}

naoko_cook_resolve_stores() {
  local browser="$1" p="" list=""
  case "${browser}" in
    lynx)
      for p in "${HOME:-}/.lynx_cookies" "${HOME:-}/lynx_cookies"; do
        if p="$(naoko_cook_try_path "${p}")"; then list="${list}${p}"$'\n'; fi
      done
      ;;
    safari)
      for p in "${HOME:-}/Library/Cookies/Cookies.binarycookies" \
               "${HOME:-}/Library/Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies"; do
        if p="$(naoko_cook_try_path "${p}")"; then list="${list}${p}"$'\n'; fi
      done
      ;;
    firefox|librewolf|waterfox)
      list="$(naoko_cook_collect_ff_stores "$(naoko_cook_ff_roots "${browser}")")"
      ;;
    chrome|chromium|brave|edge|vivaldi|opera)
      list="$(naoko_cook_collect_chrome_stores "$(naoko_cook_chrome_dirs "${browser}")")"
      ;;
  esac
  if [[ -n "${list}" ]]; then
    printf '%s\n' "${list}" | LC_ALL=C awk 'NF > 0 && !seen[$0]++ && ++n <= 16 { print }'
    return 0
  fi
  naoko_core_log_err "cookie_store_not_found_for_${browser}"
  return 1
}

naoko_cook_resolve_store() {
  local stores=""
  stores="$(naoko_cook_resolve_stores "$1")" || return 1
  printf '%s\n' "${stores}" | LC_ALL=C head -n 1
}

naoko_cook_extract_family() {
  local browser="$1" store="$2" stage="$3"
  case "${browser}" in
    lynx)
      naoko_cook_parse_netscape "${store}" > "${stage}" || return 1
      ;;
    safari)
      naoko_cook_dump_safari "${store}" > "${stage}" || return 1
      ;;
    firefox|librewolf|waterfox)
      naoko_cook_dump_sqlite "${store}" "moz_cookies" | LC_ALL=C awk "${_NAOKO_COOK_AWK_FF_MAP}" > "${stage}" || return 1
      ;;
    chrome|chromium|brave|edge|vivaldi|opera)
      naoko_cook_export_chrome "${browser}" "${store}" "${stage}" || return 1
      ;;
  esac
  return 0
}

naoko_cook_export_chrome() {
  local browser="$1" store="$2" stage="$3"
  local raw="${stage}.raw" db_ver="0"
  naoko_cook_dump_sqlite "${store}" "cookies" | LC_ALL=C awk "${_NAOKO_COOK_AWK_CH_MAP}" > "${raw}" || {
    rm -f -- "${raw}"; return 1
  }
  db_ver="$(naoko_cook_chrome_db_version "${store}")"
  naoko_cook_chrome_finalize "${raw}" "${stage}" "${browser}" "${db_ver}" || { rm -f -- "${raw}"; return 1; }
  rm -f -- "${raw}"
  return 0
}

naoko_cook_chrome_finalize() {
  local raw="$1" stage="$2" browser="$3" db_ver="${4:-0}"
  local key_hex="" fb_hex="" v20_f="${raw}.v20" rc=0
  key_hex="$(naoko_cook_chrome_key "${browser}")" || return 1
  fb_hex="$(naoko_cook_pbkdf2_sha1_16 "peanuts" "saltysalt" 1)" || return 1
  rm -f -- "${v20_f}"
  _NCK_K1="${key_hex}" _NCK_K2="${fb_hex}" LC_ALL=C awk \
    -v mode="batch" -v db_ver="${db_ver}" -v v20_f="${v20_f}" \
    "${_NAOKO_COOK_AWK_AES_CBC}" < "${raw}" > "${stage}" || rc=$?
  if [[ -f "${v20_f}" ]]; then
    rm -f -- "${v20_f}"
    naoko_core_log_warn "chrome_v20_appbound_not_supported"
  fi
  return "${rc}"
}

naoko_cook_export_live_from_path() {
  local browser="$1" store="$2" out_file="$3" quiet="${4:-0}"
  naoko_cook_valid_id "${browser}" || {
    naoko_core_log_err "unsupported_browser_id:${browser}"
    return 1
  }
  [[ -n "${store}" && -f "${store}" && -r "${store}" && ! -L "${store}" ]] || {
    naoko_core_log_err "browser_cookie_store_missing:${browser}"
    return 1
  }
  local sdir="" stage="" wlog="" rc=0
  sdir="$(naoko_core_mktemp_dir)" || return 1
  stage="${sdir}/stage.rows"; wlog="${sdir}/warn.log"
  naoko_cook_extract_family "${browser}" "${store}" "${stage}" 2>"${wlog}" || rc=$?
  if [[ "${rc}" -ne 0 ]]; then
    [[ -s "${wlog}" ]] && cat "${wlog}" >&2
    naoko_core_cleanup_dir "${sdir}"
    return "${rc}"
  fi
  if [[ "${quiet}" != "1" ]]; then
    LC_ALL=C awk '/^\[WARN\] / && !seen[$0]++ { print }' "${wlog}" >&2
    [[ -s "${stage}" ]] || naoko_core_log_warn "no cookies extracted from ${browser} store"
  fi
  naoko_core_atomic_write "${out_file}" 0600 < "${stage}" 2>/dev/null || {
    naoko_core_log_err "cookie_scratch_write_failed"
    naoko_core_cleanup_dir "${sdir}"
    return 1
  }
  naoko_core_cleanup_dir "${sdir}"
  return 0
}

naoko_cook_export_live() {
  local browser="$1" out_file="$2" quiet="${3:-0}"
  local stores="" store="" sdir="" merged="" one="" wlog="" ok=0
  naoko_cook_valid_id "${browser}" || {
    naoko_core_log_err "unsupported_browser_id:${browser}"
    return 1
  }
  stores="$(naoko_cook_resolve_stores "${browser}")" || return 1
  sdir="$(naoko_core_mktemp_dir)" || return 1
  merged="${sdir}/merged.rows"; one="${sdir}/one.rows"; wlog="${sdir}/warn.log"
  : > "${merged}"; : > "${wlog}"
  while IFS= read -r store || [[ -n "${store}" ]]; do
    [[ -n "${store}" ]] || continue
    if naoko_cook_extract_family "${browser}" "${store}" "${one}" 2>>"${wlog}"; then
      ok=$((ok + 1))
      cat "${one}" >> "${merged}"
    fi
  done <<EOF_STORES
${stores}
EOF_STORES
  if [[ "${ok}" -eq 0 ]]; then
    [[ -s "${wlog}" ]] && cat "${wlog}" >&2
    naoko_core_cleanup_dir "${sdir}"
    return 1
  fi
  if [[ "${quiet}" != "1" ]]; then
    LC_ALL=C awk '/^\[WARN\] / && !seen[$0]++ { print }' "${wlog}" >&2
    [[ -s "${merged}" ]] || naoko_core_log_warn "no cookies extracted from ${browser} store"
  fi
  naoko_core_atomic_write "${out_file}" 0600 < "${merged}" 2>/dev/null || {
    naoko_core_log_err "cookie_scratch_write_failed"
    naoko_core_cleanup_dir "${sdir}"
    return 1
  }
  naoko_core_cleanup_dir "${sdir}"
  return 0
}

naoko_cook_wire() {
  local browser="$1" tmp_dir="$2" quiet="$3" existing_ck="$4"
  local jar_path="${tmp_dir}/live_cookies.txt" err_f="${tmp_dir}/live_cookies.err" line=""
  if [[ -n "${existing_ck}" ]]; then
    naoko_core_log_err "--from-browser and --cookie-file are mutually exclusive."
    return "${NAOKO_EXIT_USAGE}"
  fi
  if ! naoko_cook_export_live "${browser}" "${jar_path}" "${quiet}" 2>"${err_f}"; then
    while IFS= read -r line || [[ -n "${line}" ]]; do
      [[ -n "${line}" ]] && naoko_core_log_debug "${line#\[ERROR\] }"
    done < "${err_f}"
    rm -f -- "${err_f}"
    naoko_core_log_err "Live browser cookie import failed for: ${browser}"
    return "${NAOKO_EXIT_RUNTIME}"
  fi
  if [[ "${quiet}" != "1" && -s "${err_f}" ]]; then
    cat "${err_f}" >&2
  fi
  rm -f -- "${err_f}"
  [[ "${quiet}" == "1" ]] || naoko_core_log_info "Imported live browser cookies (read-only): ${browser}"
  printf '%s\n' "${jar_path}"
}
