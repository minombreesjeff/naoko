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
# Chrome-family v10/v11 cookie values are decrypted locally (PBKDF2-HMAC-SHA1 + AES-128-CBC
# via openssl, key material never printed or logged); v20 App-Bound is refused with a warning.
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

# PBKDF2-HMAC-SHA1 key blocks for the Linux/Chrome derivation path: 64-byte key block XOR 0x36 (ipad)
# and XOR 0x5c (opad). Pure POSIX awk with a manual 8-bit XOR (zero bitwise extensions, mawk-safe).
readonly _NAOKO_COOK_AWK_HMAC_KEY='
function _ck_bx(a, b,   r, f, i) {
  r = 0
  for (i = 0; i < 8; i++) {
    f = 2 ^ i
    if (int(a / f) % 2 != int(b / f) % 2) { r += f }
  }
  return r
}
BEGIN {
  for (i = 1; i <= 255; i++) { ord[sprintf("%c", i)] = i }
  pw = ENVIRON["_NCK_PW"]; n = length(pw)
  ip = ""; op = ""
  for (i = 0; i < 64; i++) {
    c = 0
    if (i < n) { ch = substr(pw, i + 1, 1); if (ch in ord) { c = ord[ch] } }
    ip = ip sprintf("\\0%03o", _ck_bx(c, 54))
    op = op sprintf("\\0%03o", _ck_bx(c, 92))
  }
  printf "%s", ip > f1
  printf "%s", op > f2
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

# Single-iteration PBKDF2-HMAC-SHA1 via two openssl dgst calls over 0600 temp files:
# key never touches argv (asuka S4). Args: password, salt. Prints first 16 bytes as 32 hex chars.
naoko_cook_pbkdf2_sha1_16() {
  local pw="$1" msghex="73616c747973616c7400000001"
  command -v openssl >/dev/null 2>&1 || { printf 'ERR\tENOSYS\topenssl_missing\n' >&2; return 1; }
  local td="" inner_hex="" outer_hex=""
  td="$(naoko_core_mktemp_dir)" || return 1
  _NCK_PW="${pw}" LC_ALL=C awk -v f1="${td}/ipad.esc" -v f2="${td}/opad.esc" \
    "${_NAOKO_COOK_AWK_HMAC_KEY}" </dev/null || { naoko_core_cleanup_dir "${td}"; return 1; }
  printf '%b' "$(cat "${td}/ipad.esc")" > "${td}/ipad.bin" 2>/dev/null || { naoko_core_cleanup_dir "${td}"; return 1; }
  printf '%b' "$(cat "${td}/opad.esc")" > "${td}/opad.bin" 2>/dev/null || { naoko_core_cleanup_dir "${td}"; return 1; }
  naoko_cook_hex_to_file "${msghex}" "${td}/msg.bin" || { naoko_core_cleanup_dir "${td}"; return 1; }
  inner_hex="$(cat "${td}/ipad.bin" "${td}/msg.bin" | LC_ALL=C openssl dgst -sha1 2>/dev/null | LC_ALL=C awk '{print $NF}')" || {
    naoko_core_cleanup_dir "${td}"; return 1
  }
  naoko_cook_hex_to_file "${inner_hex}" "${td}/inner.bin" || { naoko_core_cleanup_dir "${td}"; return 1; }
  outer_hex="$(cat "${td}/opad.bin" "${td}/inner.bin" | LC_ALL=C openssl dgst -sha1 2>/dev/null | LC_ALL=C awk '{print $NF}')" || {
    naoko_core_cleanup_dir "${td}"; return 1
  }
  naoko_core_cleanup_dir "${td}"
  case "${outer_hex}" in ''|*[!0-9a-f]*) printf 'ERR\tEDECRYPT\tpbkdf2_failed\n' >&2; return 1 ;; esac
  [[ "${#outer_hex}" -ge 32 ]] || { printf 'ERR\tEDECRYPT\tpbkdf2_failed\n' >&2; return 1; }
  printf '%s' "$(printf '%s' "${outer_hex}" | LC_ALL=C cut -c1-32)"
}

naoko_cook_chrome_key() {
  local browser="$1" svc="" app="" pw="" hex=""
  case "${browser}" in
    chrome)   svc="Chrome Safe Storage"; app="chrome" ;;
    chromium) svc="Chromium Safe Storage"; app="chromium" ;;
    brave)    svc="Brave Safe Storage"; app="brave" ;;
    edge)     svc="Microsoft Edge Safe Storage"; app="microsoft-edge" ;;
    vivaldi)  svc="Vivaldi Safe Storage"; app="vivaldi" ;;
    opera)    svc="Opera Safe Storage"; app="opera" ;;
    *) return 1 ;;
  esac
  if [[ "$(LC_ALL=C uname -s 2>/dev/null)" == "Darwin" ]]; then
    if command -v security >/dev/null 2>&1; then
      pw="$(security find-generic-password -w -s "${svc}" 2>/dev/null || true)"
      if [[ -n "${pw}" ]]; then
        hex="$(printf '%s' "${pw}" | LC_ALL=C od -An -tx1 | LC_ALL=C tr -d '[:space:]')"
      fi
    fi
  else
    if command -v secret-tool >/dev/null 2>&1; then
      pw="$(secret-tool lookup application "${app}" 2>/dev/null || true)"
      if [[ -n "${pw}" ]]; then
        hex="$(naoko_cook_pbkdf2_sha1_16 "${pw}" "saltysalt" 2>/dev/null || true)"
      fi
    fi
    [[ -n "${hex}" ]] || hex="$(naoko_cook_pbkdf2_sha1_16 "peanuts" "saltysalt" 2>/dev/null)" || return 1
  fi
  [[ -n "${hex}" ]] || hex="$(naoko_cook_pbkdf2_sha1_16 "peanuts" "saltysalt" 2>/dev/null)" || return 1
  [[ "${#hex}" -eq 32 ]] || { printf 'ERR\tEDECRYPT\tbad_key_length\n' >&2; return 1; }
  printf '%s' "${hex}"
}

naoko_cook_decrypt_blob() {
  local hex="$1" key_hex="$2" ver="" body="" tmpf="" out=""
  [[ "${#hex}" -ge 16 && "${#hex}" -le 65536 && $((${#hex} % 2)) -eq 0 ]] || return 1
  case "${hex}" in *[!0-9a-f]*) return 1 ;; esac
  ver="$(printf '%s' "${hex}" | LC_ALL=C cut -c1-6)"
  case "${ver}" in
    763130|763131) ;;
    763230) printf 'WARN\tEDECRYPT\tchrome_v20_appbound_not_supported\n' >&2; return 1 ;;
    *) return 1 ;;
  esac
  body="$(printf '%s' "${hex}" | LC_ALL=C cut -c7-)"
  [[ -n "${body}" ]] || return 1
  command -v openssl >/dev/null 2>&1 || { printf 'ERR\tENOSYS\topenssl_missing\n' >&2; return 1; }
  tmpf="$(umask 077 && LC_ALL=C mktemp "${TMPDIR:-/tmp}/naoko_ck.XXXXXXXXXX")" || return 1
  if ! naoko_cook_hex_to_file "${body}" "${tmpf}"; then rm -f -- "${tmpf}"; return 1; fi
  if ! out="$(LC_ALL=C openssl enc -d -aes-128-cbc -K "${key_hex}" -iv "${NAOKO_COOK_AES_IV_HEX}" -in "${tmpf}" 2>/dev/null | LC_ALL=C tr -d '\000-\037\177')" ; then
    rm -f -- "${tmpf}"
    return 1
  fi
  rm -f -- "${tmpf}"
  printf '%s' "${out}"
}

naoko_cook_dump_sqlite() {
  local db="$1" table="$2" fsize=""
  [[ -n "${table}" ]] || return 1
  [[ -f "${db}" && -r "${db}" && ! -L "${db}" ]] || return 1
  fsize="$(LC_ALL=C wc -c < "${db}" | tr -d '[:space:]')"
  [[ "${fsize}" -le "${NAOKO_COOK_MAX_DB_BYTES}" ]] || {
    printf 'ERR\tES5\tcookie_db_exceeds_cap\n' >&2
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
    printf 'ERR\tES5\tcookie_db_exceeds_cap\n' >&2
    return 1
  }
  LC_ALL=C od -An -v -tx1 "${store}" 2>/dev/null | LC_ALL=C awk "${_NAOKO_COOK_AWK_SAFARI}"
}

naoko_cook_parse_netscape() {
  local src="$1" fsize=""
  [[ -f "${src}" && -r "${src}" && ! -L "${src}" ]] || return 1
  fsize="$(LC_ALL=C wc -c < "${src}" | tr -d '[:space:]')"
  [[ "${fsize}" -le "${NAOKO_COOK_MAX_DB_BYTES}" ]] || {
    printf 'ERR\tES5\tcookie_db_exceeds_cap\n' >&2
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
  printf 'ERR\tENOENT\tcookie_store_not_found_for_%s\n' "${browser}" >&2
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
  local raw="${stage}.raw"
  naoko_cook_dump_sqlite "${store}" "cookies" | LC_ALL=C awk "${_NAOKO_COOK_AWK_CH_MAP}" > "${raw}" || {
    rm -f -- "${raw}"; return 1
  }
  naoko_cook_chrome_finalize "${raw}" "${stage}" "${browser}" || { rm -f -- "${raw}"; return 1; }
  rm -f -- "${raw}"
  return 0
}

naoko_cook_chrome_finalize() {
  local raw="$1" stage="$2" browser="$3"
  local key_hex="" line="" dom="" fl="" path="" sec="" exp="" nm="" val="" enchex=""
  key_hex="$(naoko_cook_chrome_key "${browser}")" || return 1
  : > "${stage}"
  while IFS= read -r line || [[ -n "${line}" ]]; do
    [[ -n "${line}" ]] || continue
    line="${line//$'\t'/$'\037'}"
    IFS=$'\037' read -r dom fl path sec exp nm val enchex <<EOF_ROW
${line}
EOF_ROW
    [[ -n "${dom}" || -n "${nm}" ]] || continue
    if [[ -n "${enchex}" ]]; then
      val="$(naoko_cook_decrypt_blob "${enchex}" "${key_hex}" 2>/dev/null || true)"
    fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "${dom}" "${fl}" "${path}" "${sec}" "${exp}" "${nm}" "${val}" >> "${stage}"
  done < "${raw}"
  return 0
}

naoko_cook_export_live_from_path() {
  local browser="$1" store="$2" out_file="$3"
  naoko_cook_valid_id "${browser}" || {
    printf 'ERR\tEINVAL\tunsupported_browser_id:%s\n' "${browser}" >&2
    return 1
  }
  [[ -n "${store}" && -f "${store}" && -r "${store}" && ! -L "${store}" ]] || {
    printf 'ERR\tENOENT\tbrowser_cookie_store_missing:%s\n' "${browser}" >&2
    return 1
  }
  local sdir="" stage="" rc=0
  sdir="$(naoko_core_mktemp_dir)" || return 1
  stage="${sdir}/stage.rows"
  naoko_cook_extract_family "${browser}" "${store}" "${stage}" || rc=$?
  if [[ "${rc}" -ne 0 ]]; then
    naoko_core_cleanup_dir "${sdir}"
    return "${rc}"
  fi
  [[ -s "${stage}" ]] || naoko_core_log_warn "no cookies extracted from ${browser} store"
  naoko_core_atomic_write "${out_file}" 0600 < "${stage}" || { naoko_core_cleanup_dir "${sdir}"; return 1; }
  naoko_core_cleanup_dir "${sdir}"
  return 0
}

naoko_cook_export_live() {
  local browser="$1" out_file="$2" stores="" store="" sdir="" merged="" one="" ok=0
  naoko_cook_valid_id "${browser}" || {
    printf 'ERR\tEINVAL\tunsupported_browser_id:%s\n' "${browser}" >&2
    return 1
  }
  stores="$(naoko_cook_resolve_stores "${browser}")" || return 1
  sdir="$(naoko_core_mktemp_dir)" || return 1
  merged="${sdir}/merged.rows"; one="${sdir}/one.rows"
  : > "${merged}"
  while IFS= read -r store || [[ -n "${store}" ]]; do
    [[ -n "${store}" ]] || continue
    if naoko_cook_extract_family "${browser}" "${store}" "${one}"; then
      ok=$((ok + 1))
      cat "${one}" >> "${merged}"
    fi
  done <<EOF_STORES
${stores}
EOF_STORES
  if [[ "${ok}" -eq 0 ]]; then
    naoko_core_cleanup_dir "${sdir}"
    return 1
  fi
  [[ -s "${merged}" ]] || naoko_core_log_warn "no cookies extracted from ${browser} store"
  naoko_core_atomic_write "${out_file}" 0600 < "${merged}" || { naoko_core_cleanup_dir "${sdir}"; return 1; }
  naoko_core_cleanup_dir "${sdir}"
  return 0
}

naoko_cook_wire() {
  local browser="$1" tmp_dir="$2" quiet="$3" existing_ck="$4"
  local jar_path="${tmp_dir}/live_cookies.txt"
  if [[ -n "${existing_ck}" ]]; then
    naoko_core_log_err "--from-browser and --cookie-file are mutually exclusive."
    return "${NAOKO_EXIT_USAGE}"
  fi
  if ! naoko_cook_export_live "${browser}" "${jar_path}"; then
    naoko_core_log_err "Live browser cookie import failed for: ${browser}"
    return "${NAOKO_EXIT_RUNTIME}"
  fi
  [[ "${quiet}" == "1" ]] || naoko_core_log_info "Imported live browser cookies (read-only): ${browser}"
  printf '%s\n' "${jar_path}"
}
