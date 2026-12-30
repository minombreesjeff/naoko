#!/usr/bin/env bash
# src/lib/cookies_live.sh - Opt-in READ-ONLY live browser cookie importer for naoko
# asuka amendment (user-approved, default-deny): the OC4 hard-block on live browser stores
# remains in force for every code path EXCEPT this module, which is reachable only through
# the explicit CLI flag --from-browser <id> (naoko_main -> naoko_cook_export_live).
# Scope is strictly cookie stores - nothing more (never passwords, history, cache, or
# local state) and nothing less (all profiles of the chosen store are exported). Reads
# are byte-stream only; nothing is ever written back to a browser profile. Extracted
# rows stay strictly in unexported RAM consumed by lib/session.sh host-pinning.
# Supported ids: safari chrome chromium brave edge vivaldi opera firefox librewolf waterfox lynx
# Chrome-family v10/v11 cookie values are decrypted locally in pure POSIX awk memory
# (PBKDF2-HMAC-SHA1 + AES-128-CBC + Chromium v24 32-byte domain-hash strip; zero argv or
# temp-file key exposure); v20 App-Bound is refused with a warning.
# Keep only function and readonly constant definitions here (zero top-level execution).

[[ -n "${_NAOKO_COOKIES_LIVE_SH_LOADED:-}" ]] && return 0
readonly _NAOKO_COOKIES_LIVE_SH_LOADED=1

readonly NAOKO_COOK_MAX_DB_BYTES=8388608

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
  ci = (i - (i % 4096)) / 4096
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
    ci = (off - (off % 4096)) / 4096; bo = off % 4096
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
  if (st >= 12) { return ((st - 12) - ((st - 12) % 2)) / 2 }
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
  if (st % 2 == 1) { return _cq_clean(_cq_bytes(hx, off, (st - 13) / 2)) }
  return "hex:" substr(hx, 2 * off + 1, st - 12)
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
    M = (((USABLE - 12) * 32 - (((USABLE - 12) * 32) % 255)) / 255) - 23
    K = M + ((plen - M) % (USABLE - 4))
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
BEGIN { HBUF = ""; NCH = 0; TOT_HEX = 0; err_c = 0; max_hex = (max_b + 0) * 2 }
{
  gsub(/[[:space:]]/, "")
  HBUF = HBUF $0
  while (length(HBUF) >= 8192) {
    TOT_HEX += 8192
    if (TOT_HEX > max_hex) { err_c = 2; exit 2 }
    CH[NCH++] = substr(HBUF, 1, 8192)
    HBUF = substr(HBUF, 8193)
  }
}
END {
  if (err_c != 0) { exit err_c }
  if (TOT_HEX > max_hex) { exit 2 }
  if (length(HBUF) > 0) {
    TOT_HEX += length(HBUF)
    if (TOT_HEX > max_hex) { err_c = 2; exit 2 }
    CH[NCH++] = HBUF
    HBUF = ""
  }
  TOT_B = (TOT_HEX - (TOT_HEX % 2)) / 2
  if (TOT_B < 100) { exit 2 }
  if (_cq_slice(0, 16) != "53514c69746520666f726d6174203300") { exit 4 }
  PSIZE = _cq_db_be(16, 2)
  if (PSIZE == 1) { PSIZE = 65536 }
  if (PSIZE < 512 || PSIZE > 65536 || PSIZE % 2 != 0) { exit 4 }
  USABLE = PSIZE - _cq_db_b(20)
  if (USABLE < 480) { exit 4 }
  if (_cq_db_be(56, 4) != 1) { exit 4 }
  NPAGES = (TOT_B - (TOT_B % PSIZE)) / PSIZE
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
  if (exv > 100000000000.0) { exv = (exv - (exv % 1000.0)) / 1000.0 }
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
    exv = (((exv + 500000.0) - ((exv + 500000.0) % 1000000.0)) / 1000000.0) - 11644473600.0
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
  ci = (i - (i % 4096)) / 4096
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
  raw_e = ((b6 - (b6 % 16)) / 16) + (b7 % 128) * 16
  if (raw_e == 0 && m == 0) { return 0 }
  if (raw_e >= 2047) { return 0 }
  v = (raw_e == 0) ? (m / 4503599627370496.0) : (1.0 + m / 4503599627370496.0)
  e = (raw_e == 0) ? -1022 : (raw_e - 1023)
  if (e > 62) { e = 62 }
  if (e < -62) { v = 0.0; e = 0 }
  while (e > 0) { v = v * 2.0; e-- }
  while (e < 0) { v = v / 2.0; e++ }
  ux = sign * v + 978307200.0
  return (ux < 1.0) ? 1 : (ux - (ux % 1))
}
BEGIN { HBUF = ""; NCH = 0; TOT_HEX = 0; err_c = 0; max_hex = (max_b + 0) * 2 }
{
  gsub(/[[:space:]]/, "")
  HBUF = HBUF $0
  while (length(HBUF) >= 8192) {
    TOT_HEX += 8192
    if (TOT_HEX > max_hex) { err_c = 2; exit 2 }
    CH[NCH++] = substr(HBUF, 1, 8192)
    HBUF = substr(HBUF, 8193)
  }
}
END {
  if (err_c != 0) { exit err_c }
  if (TOT_HEX > max_hex) { exit 2 }
  if (length(HBUF) > 0) {
    TOT_HEX += length(HBUF)
    if (TOT_HEX > max_hex) { err_c = 2; exit 2 }
    CH[NCH++] = HBUF
    HBUF = ""
  }
  TOT_B = (TOT_HEX - (TOT_HEX % 2)) / 2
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

naoko_cook_valid_id() {
  local id="${1:-}"
  case "${id}" in
    safari|chrome|chromium|brave|edge|vivaldi|opera|firefox|librewolf|waterfox|lynx) return 0 ;;
    *) return 1 ;;
  esac
}

# Pure-awk in-memory PBKDF2-HMAC-SHA1: secrets never touch argv or temp files (asuka S4).
# Args: password, [salt="saltysalt"], [iterations=1]. Prints first 16 bytes as 32 lowercase hex chars.
naoko_cook_pbkdf2_sha1_16() {
  if [[ -z "${_NAOKO_CRYPTO_SH_LOADED:-}" ]]; then
    naoko_core_log_err "lib_crypto_sh_not_loaded"
    return 1
  fi
  naoko_crypto_pbkdf2_sha1_16 "$@"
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
  if [[ -z "${_NAOKO_CRYPTO_SH_LOADED:-}" ]]; then
    naoko_core_log_err "lib_crypto_sh_not_loaded"
    return 1
  fi
  naoko_crypto_aes128_cbc_blob "$@"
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
  local db="$1" table="$2" rc=0
  [[ -n "${table}" ]] || return 1
  [[ -f "${db}" && -r "${db}" && ! -L "${db}" ]] || return 1
  LC_ALL=C od -An -v -tx1 < "${db}" 2>/dev/null \
    | _NCK_TABLE="${table}" LC_ALL=C awk -v max_b="${NAOKO_COOK_MAX_DB_BYTES}" "${_NAOKO_COOK_AWK_SQLITE}" || rc=$?
  if [[ "${rc}" -eq 2 ]]; then
    naoko_core_log_err "cookie_db_exceeds_cap"
    return 1
  fi
  return "${rc}"
}

naoko_cook_dump_safari() {
  local store="$1" rc=0
  [[ -f "${store}" && -r "${store}" && ! -L "${store}" ]] || return 1
  LC_ALL=C od -An -v -tx1 < "${store}" 2>/dev/null \
    | LC_ALL=C awk -v max_b="${NAOKO_COOK_MAX_DB_BYTES}" "${_NAOKO_COOK_AWK_SAFARI}" || rc=$?
  if [[ "${rc}" -eq 2 ]]; then
    naoko_core_log_err "cookie_db_exceeds_cap"
    return 1
  fi
  return "${rc}"
}

naoko_cook_parse_netscape() {
  local src="$1" rc=0
  [[ -f "${src}" && -r "${src}" && ! -L "${src}" ]] || return 1
  LC_ALL=C od -An -v -tx1 < "${src}" 2>/dev/null | LC_ALL=C awk -v max_b="${NAOKO_COOK_MAX_DB_BYTES}" '
    function _np_line(line,   nf, F) {
      sub(/\r$/, "", line)
      if (line ~ /^[[:space:]]*$/) { return }
      if (substr(line, 1, 10) == "#HttpOnly_") {
        nf = split(substr(line, 11), F, "\t")
        if (nf >= 7 && F[1] != "") { print line } else { bad = 1 }
        return
      }
      if (line ~ /^[[:space:]]*#/) { return }
      nf = split(line, F, "\t")
      if (nf < 7) { bad = 1; return }
      if (F[1] != "") { print line }
    }
    BEGIN { err = 0; bad = 0; max_hex = (max_b + 0) * 2; for (i = 1; i <= 255; i++) m[sprintf("%02x", i)] = sprintf("%c", i) }
    {
      h = tolower($0); gsub(/[[:space:]]/, "", h)
      tot += length(h)
      if (tot > max_hex) { err = 2; exit 2 }
      for (k = 1; k < length(h); k += 2) {
        x = substr(h, k, 2)
        if (x == "00") continue
        if (x == "0a") { _np_line(lb); lb = "" } else if (x in m) { lb = lb m[x] }
      }
    }
    END {
      if (err != 0) { exit err }
      if (lb != "") { _np_line(lb) }
      if (bad) { exit 1 }
    }' || rc=$?
  if [[ "${rc}" -eq 2 ]]; then
    naoko_core_log_err "cookie_db_exceeds_cap"
    return 1
  fi
  return "${rc}"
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
  local rem="$1" base="" cand="" p="" rel_list="" cnt=0 rcnt=0
  while [[ -n "${rem}" ]]; do
    case "${rem}" in
      *$'\n'*) base="${rem%%$'\n'*}"; rem="${rem#*$'\n'}" ;;
      *) base="${rem}"; rem="" ;;
    esac
    [[ -n "${base}" && -d "${base}" ]] || continue
    for cand in "${base}"/Profiles/*/cookies.sqlite \
                "${base}"/profiles/*/cookies.sqlite "${base}"/*/cookies.sqlite; do
      p="$(naoko_cook_try_path "${cand}")" || continue
      case "${p}" in
        *.default-release*/cookies.sqlite)
          rcnt=$((rcnt + 1))
          [[ "${rcnt}" -le 16 ]] && rel_list="${rel_list}${p}"$'\n' ;;
        *) cnt=$((cnt + 1)); [[ "${cnt}" -le 16 ]] && printf '%s\n' "${p}" ;;
      esac
    done
  done
  [[ -n "${rel_list}" ]] && printf '%s' "${rel_list}"
  return 0
}

naoko_cook_collect_chrome_stores() {
  local rem="$1" base="" cand="" p="" def_list="" cnt=0 dcnt=0
  while [[ -n "${rem}" ]]; do
    case "${rem}" in
      *$'\n'*) base="${rem%%$'\n'*}"; rem="${rem#*$'\n'}" ;;
      *) base="${rem}"; rem="" ;;
    esac
    [[ -n "${base}" && -d "${base}" ]] || continue
    for cand in "${base}"/Profile\ */Cookies "${base}"/Profile\ */Network/Cookies \
                "${base}/Default/Cookies" "${base}/Default/Network/Cookies"; do
      p="$(naoko_cook_try_path "${cand}")" || continue
      case "${p}" in
        */Default/*)
          dcnt=$((dcnt + 1))
          [[ "${dcnt}" -le 16 ]] && def_list="${def_list}${p}"$'\n' ;;
        *) cnt=$((cnt + 1)); [[ "${cnt}" -le 16 ]] && printf '%s\n' "${p}" ;;
      esac
    done
  done
  [[ -n "${def_list}" ]] && printf '%s' "${def_list}"
  return 0
}

naoko_cook_resolve_stores() {
  local browser="$1" p="" list="" h_chk="${HOME:-}"
  if [[ -z "${h_chk}" || "${h_chk}" == "/" || "${h_chk#/}" == "${h_chk}" ]]; then
    naoko_core_log_err "cookie_store_not_found_for_${browser}"
    return 1
  fi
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
    printf '%s\n' "${list}" | LC_ALL=C awk 'NF > 0 && !seen[$0]++ { a[++n] = $0 } END { st = (n > 16) ? (n - 15) : 1; for (i = st; i <= n; i++) print a[i] }'
    return 0
  fi
  naoko_core_log_err "cookie_store_not_found_for_${browser}"
  return 1
}

naoko_cook_extract_family() {
  local browser="$1" store="$2" stage="${3:--}"
  if [[ "${stage}" != "-" ]]; then
    naoko_cook_extract_family "${browser}" "${store}" "-" > "${stage}"
    return $?
  fi
  case "${browser}" in
    lynx)   naoko_cook_parse_netscape "${store}" || return 1 ;;
    safari) naoko_cook_dump_safari "${store}" || return 1 ;;
    firefox|librewolf|waterfox)
      naoko_cook_dump_sqlite "${store}" "moz_cookies" | LC_ALL=C awk "${_NAOKO_COOK_AWK_FF_MAP}" || return 1 ;;
    chrome|chromium|brave|edge|vivaldi|opera)
      naoko_cook_export_chrome "${browser}" "${store}" "-" || return 1 ;;
  esac
  return 0
}

naoko_cook_export_chrome() {
  local browser="$1" store="$2" stage="${3:--}" raw_rows="" db_ver="0"
  raw_rows="$(naoko_cook_dump_sqlite "${store}" "cookies" | LC_ALL=C awk "${_NAOKO_COOK_AWK_CH_MAP}")" || return 1
  db_ver="$(naoko_cook_chrome_db_version "${store}")"
  { [[ -z "${raw_rows}" ]] || printf '%s\n' "${raw_rows}"; } \
    | naoko_cook_chrome_finalize "-" "${stage}" "${browser}" "${db_ver}"
}

naoko_cook_chrome_finalize() {
  local raw="${1:--}" stage="${2:--}" browser="$3" db_ver="${4:-0}"
  local key_hex="${_NAOKO_COOK_CACHED_K1:-}" fb_hex="${_NAOKO_COOK_CACHED_K2:-}"
  [[ -n "${key_hex}" ]] || key_hex="$(naoko_cook_chrome_key "${browser}")" || return 1
  [[ -n "${fb_hex}" ]] || fb_hex="$(naoko_cook_pbkdf2_sha1_16 "peanuts" "saltysalt" 1)" || return 1
  if [[ "${raw}" == "-" && "${stage}" == "-" ]]; then
    naoko_crypto_aes128_cbc_batch "${key_hex}" "${fb_hex}" "${db_ver}"
  elif [[ "${raw}" == "-" ]]; then
    naoko_crypto_aes128_cbc_batch "${key_hex}" "${fb_hex}" "${db_ver}" > "${stage}"
  elif [[ "${stage}" == "-" ]]; then
    naoko_crypto_aes128_cbc_batch "${key_hex}" "${fb_hex}" "${db_ver}" < "${raw}"
  else
    naoko_crypto_aes128_cbc_batch "${key_hex}" "${fb_hex}" "${db_ver}" < "${raw}" > "${stage}"
  fi
}

_NCK_CAP_OUT=""
_NCK_CAP_ERR=""
naoko_cook_capture_ram() {
  local comb="" rc=0 out_x="" err_x=""
  _NCK_CAP_OUT=""; _NCK_CAP_ERR=""
  comb="$({ { "$@" | LC_ALL=C awk '{ print "O:" $0 }' >&3; } 2>&1 \
    | LC_ALL=C awk '{ print "E:" $0 }'; } 3>&1)" || rc=$?
  if [[ -n "${comb}" ]]; then
    out_x="$(printf '%s\n' "${comb}" | LC_ALL=C awk '/^O:/{ print substr($0, 3) } END { printf "X" }')"
    err_x="$(printf '%s\n' "${comb}" | LC_ALL=C awk '/^E:/{ print substr($0, 3) } END { printf "X" }')"
    _NCK_CAP_OUT="${out_x%X}"; _NCK_CAP_ERR="${err_x%X}"
  fi
  return "${rc}"
}

naoko_cook_export_live() {
  local browser="$1" out_file="${2:--}" quiet="${3:-0}"
  local stores="" rem="" store="" merged="" wlog="" ok=0
  local _NAOKO_COOK_CACHED_K1="" _NAOKO_COOK_CACHED_K2=""
  naoko_cook_valid_id "${browser}" || { naoko_core_log_err "unsupported_browser_id:${browser}"; return 1; }
  stores="$(naoko_cook_resolve_stores "${browser}")" || return 1
  case "${browser}" in
    chrome|chromium|brave|edge|vivaldi|opera)
      _NAOKO_COOK_CACHED_K1="$(naoko_cook_chrome_key "${browser}" 2>/dev/null || true)"
      _NAOKO_COOK_CACHED_K2="$(naoko_cook_pbkdf2_sha1_16 "peanuts" "saltysalt" 1 2>/dev/null || true)" ;;
  esac
  rem="${stores}"
  while [[ -n "${rem}" ]]; do
    case "${rem}" in *$'\n'*) store="${rem%%$'\n'*}"; rem="${rem#*$'\n'}" ;; *) store="${rem}"; rem="" ;; esac
    [[ -n "${store}" ]] || continue
    if naoko_cook_capture_ram naoko_cook_extract_family "${browser}" "${store}" "-"; then
      ok=$((ok + 1)); merged="${merged}${_NCK_CAP_OUT}"
    fi
    wlog="${wlog}${_NCK_CAP_ERR}"
  done
  if [[ "${ok}" -eq 0 ]]; then
    [[ -n "${wlog}" ]] && printf '%s' "${wlog}" >&2
    return 1
  fi
  if [[ "${quiet}" != "1" ]]; then
    [[ -n "${wlog}" ]] && printf '%s' "${wlog}" | LC_ALL=C awk '/^\[WARN\] / && !seen[$0]++ { print }' >&2
    [[ -n "${merged}" ]] || naoko_core_log_warn "no cookies extracted from ${browser} store"
  fi
  if [[ "${out_file}" == "-" ]]; then [[ -z "${merged}" ]] || printf '%s' "${merged}"; return 0; fi
  { [[ -z "${merged}" ]] || printf '%s' "${merged}"; } | naoko_core_write_export_file "${out_file}" 0600 2>/dev/null || {
    naoko_core_log_err "cookie_scratch_write_failed"; return 1
  }
  return 0
}

naoko_cook_wire() {
  local browser="$1" _unused_tmp="${2:--}" quiet="$3" existing_ck="$4" rem="" line=""
  if [[ -n "${existing_ck}" ]]; then
    naoko_core_log_err "--from-browser and --cookie-file are mutually exclusive."
    return "${NAOKO_EXIT_USAGE}"
  fi
  if ! naoko_cook_capture_ram naoko_cook_export_live "${browser}" "-" "${quiet}"; then
    rem="${_NCK_CAP_ERR}"
    while [[ -n "${rem}" ]]; do
      case "${rem}" in *$'\n'*) line="${rem%%$'\n'*}"; rem="${rem#*$'\n'}" ;; *) line="${rem}"; rem="" ;; esac
      [[ -n "${line}" ]] && naoko_core_log_debug "${line#\[ERROR\] }"
    done
    naoko_core_log_err "Live browser cookie import failed for: ${browser}"
    return "${NAOKO_EXIT_RUNTIME}"
  fi
  if [[ "${quiet}" != "1" && -n "${_NCK_CAP_ERR}" ]]; then printf '%s' "${_NCK_CAP_ERR}" >&2; fi
  [[ "${quiet}" == "1" ]] || naoko_core_log_info "Imported live browser cookies (read-only): ${browser}"
  [[ -z "${_NCK_CAP_OUT}" ]] || printf '%s' "${_NCK_CAP_OUT}"
}

# Pure-awk XML & Apple bplist00 Info.plist version string reader (zero plutil/defaults).
readonly _NAOKO_COOK_AWK_PLIST='
function _pl_b(i,   ci, bi) {
  if (i < 0 || i >= TOT_B) { return 0 }
  ci = (i - (i % 4096)) / 4096; bi = (i % 4096) * 2 + 1
  return HXV[substr(CH[ci], bi, 1)] * 16 + HXV[substr(CH[ci], bi + 1, 1)]
}
function _pl_be(o, n,   v, i) {
  v = 0; for (i = 0; i < n; i++) { v = v * 256 + _pl_b(o + i) }; return v
}
function _pl_int_obj(off,   m, nb) {
  m = _pl_b(off)
  if ((m - (m % 16)) / 16 != 1) { _PL_SK = 1; return 0 }
  nb = 1; m = m % 16; while (m > 0) { nb *= 2; m-- }
  _PL_SK = 1 + nb; return _pl_be(off + 1, nb)
}
function _pl_str_obj(off,   m, tp, ln, p, s, i, c) {
  m = _pl_b(off); tp = (m - (m % 16)) / 16; ln = m % 16; p = off + 1
  if (tp != 5 && tp != 6) { return "" }
  if (ln == 15) { ln = _pl_int_obj(p); p += _PL_SK }
  if (ln < 1 || ln > 256) { return "" }
  s = ""
  if (tp == 5) {
    if (p + ln > TOT_B) { return "" }
    for (i = 0; i < ln; i++) { c = _pl_b(p + i); if (c >= 32 && c < 127) s = s CHR[c] }
  } else {
    if (p + 2 * ln > TOT_B) { return "" }
    for (i = 0; i < ln; i++) {
      if (_pl_b(p + 2 * i) == 0) { c = _pl_b(p + 2 * i + 1); if (c >= 32 && c < 127) s = s CHR[c] }
    }
  }
  return s
}
BEGIN {
  for (i = 0; i < 16; i++) HXV[substr("0123456789abcdef", i + 1, 1)] = i
  for (i = 1; i <= 127; i++) CHR[i] = sprintf("%c", i)
  HBUF = ""; NCH = 0; TOT_HEX = 0; err_code = 0; tkey = ENVIRON["_NCK_PKEY"]
}
{
  h = tolower($0); gsub(/[[:space:]]/, "", h); HBUF = HBUF h
  while (length(HBUF) >= 8192) {
    TOT_HEX += 8192; if (TOT_HEX > 524288) { err_code = 1; exit 1 }
    CH[NCH++] = substr(HBUF, 1, 8192); HBUF = substr(HBUF, 8193)
  }
}
END {
  if (err_code != 0) { exit err_code }
  if (length(HBUF) > 0) { TOT_HEX += length(HBUF); CH[NCH++] = HBUF; HBUF = "" }
  TOT_B = (TOT_HEX - (TOT_HEX % 2)) / 2
  if (TOT_B < 16) { exit 1 }
  if (TOT_B >= 40 && substr(CH[0], 1, 16) == "62706c6973743030") {
    ois = _pl_b(TOT_B - 26); ors = _pl_b(TOT_B - 25)
    nobj = _pl_be(TOT_B - 24, 8); top = _pl_be(TOT_B - 16, 8); oto = _pl_be(TOT_B - 8, 8)
    if (ois < 1 || ois > 4 || ors < 1 || ors > 4 || nobj < 1 || nobj > 4096 || oto + nobj * ois > TOT_B - 32) { exit 1 }
    ro = _pl_be(oto + top * ois, ois); rm = _pl_b(ro)
    if ((rm - (rm % 16)) / 16 != 13) { exit 1 }
    dn = rm % 16; dp = ro + 1
    if (dn == 15) { dn = _pl_int_obj(dp); dp += _PL_SK }
    for (k = 0; k < dn && k < 512; k++) {
      kr = _pl_be(dp + k * ors, ors); vr = _pl_be(dp + (dn + k) * ors, ors)
      if (kr < nobj && vr < nobj && _pl_str_obj(_pl_be(oto + kr * ois, ois)) == tkey) {
        val = _pl_str_obj(_pl_be(oto + vr * ois, ois))
        if (val ~ /^[0-9]+(\.[0-9]+)*$/) { print val; exit 0 }
      }
    }
    exit 1
  }
  txt = ""
  for (i = 0; i < TOT_B && i < 131072; i++) {
    b = _pl_b(i); if (b >= 32 && b < 127) txt = txt CHR[b]; else if (b == 9 || b == 10 || b == 13) txt = txt " "
    if (length(txt) >= 2048) { big = big txt; txt = "" }
  }
  big = big txt
  pat = "<key>" tkey "</key>[[:space:]]*<string>[^<]+</string>"
  if (match(big, pat)) {
    seg = substr(big, RSTART, RLENGTH)
    sub(/^.*<string>/, "", seg); sub(/<\/string>.*$/, "", seg)
    gsub(/^[[:space:]]+|[[:space:]]+$/, "", seg)
    if (seg ~ /^[0-9]+(\.[0-9]+)*$/) { print seg; exit 0 }
  }
  exit 1
}
'

readonly _NAOKO_COOK_AWK_FMT_UA='
BEGIN {
  id = ENVIRON["_NCU_ID"]; os = ENVIRON["_NCU_OS"]; rel = ENVIRON["_NCU_REL"]
  arch = ENVIRON["_NCU_ARCH"]; mver = ENVIRON["_NCU_MVER"]; ver = ENVIRON["_NCU_VER"]
  dmaj = 17; if (match(rel, /^[0-9]+/)) { dmaj = substr(rel, RSTART, RLENGTH) + 0 }
  if (os == "Darwin" && mver !~ /^[0-9]+\.[0-9]+/) {
    if (dmaj <= 19) { mver = "10." ((dmaj > 4) ? (dmaj - 4) : 9) ".6" }
    else { mver = "10.15.7" }
  }
  split(mver, M, "."); mmaj = M[1] + 0; mmin = M[2] + 0
  if (os == "Darwin") {
    if (mmaj == 10 && mmin < 15) {
      mv_u = mver; gsub(/\./, "_", mv_u)
      saf_p = "Macintosh; Intel Mac OS X " mv_u; ff_p = "Macintosh; Intel Mac OS X 10." mmin
    } else {
      saf_p = "Macintosh; Intel Mac OS X 10_15_7"; ff_p = "Macintosh; Intel Mac OS X 10.15"
    }
    chr_p = "Macintosh; Intel Mac OS X 10_15_7"
  } else if (os == "Linux") {
    if (arch == "") { arch = "x86_64" }
    chr_p = "X11; Linux x86_64"; ff_p = "X11; Linux " arch; saf_p = "Macintosh; Intel Mac OS X 10_15_7"
  } else {
    if (arch == "") { arch = "amd64" }
    chr_p = "X11; " os " " arch; ff_p = chr_p; saf_p = "Macintosh; Intel Mac OS X 10_15_7"
  }
  split(ver, V, "."); vmaj = (ver != "") ? (V[1] + 0) : 0
  if (id == "safari") {
    if (ver == "") { ver = (os == "Darwin" && dmaj <= 17) ? "13.1.2" : "17.6" }
    printf "Mozilla/5.0 (%s) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/%s Safari/605.1.15\n", saf_p, ver
  } else if (id == "lynx") {
    if (ver == "") { ver = "2.9.2" }
    printf "Lynx/%s libwww-FM/2.14 SSL-MM/1.4.1\n", ver
  } else if (id == "firefox" || id == "librewolf" || id == "waterfox") {
    if (vmaj <= 0) { fver = (os == "Darwin" && dmaj <= 18) ? "115.0" : "133.0" }
    else { fver = vmaj "." ((V[2] != "") ? (V[2] + 0) : 0) }
    printf "Mozilla/5.0 (%s; rv:%s) Gecko/20100101 Firefox/%s\n", ff_p, fver, fver
  } else if (id == "opera") {
    if (vmaj <= 0) { vmaj = 116 }
    cmaj = vmaj + 15
    printf "Mozilla/5.0 (%s) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/%d.0.0.0 Safari/537.36 OPR/%d.0.0.0\n", chr_p, cmaj, vmaj
  } else if (id == "edge") {
    if (vmaj <= 0) { cver = "131.0.0.0" } else { cver = (vmaj >= 110) ? (vmaj ".0.0.0") : ver }
    printf "Mozilla/5.0 (%s) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/%s Safari/537.36 Edg/%s\n", chr_p, cver, cver
  } else {
    if (vmaj <= 0) { cver = (os == "Darwin" && dmaj <= 17) ? "116.0.0.0" : "131.0.0.0" }
    else { cver = (vmaj >= 110) ? (vmaj ".0.0.0") : ver }
    if (os == "Darwin" && vmaj > 0 && vmaj < 110 && mmaj == 10 && mmin < 15) { chr_p = saf_p }
    printf "Mozilla/5.0 (%s) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/%s Safari/537.36\n", chr_p, cver
  }
}
'

naoko_cook_read_plist_ver() {
  local ppath="${1:-}" key="${2:-CFBundleShortVersionString}"
  [[ -n "${ppath}" && -f "${ppath}" && -r "${ppath}" && ! -L "${ppath}" ]] || return 1
  LC_ALL=C od -An -v -tx1 < "${ppath}" 2>/dev/null \
    | _NCK_PKEY="${key}" LC_ALL=C awk "${_NAOKO_COOK_AWK_PLIST}"
}

naoko_cook_probe_ver() {
  local browser="$1" os_s="$2" app_nm="" bins="" vflag="--version" aroot="" p="" b="" raw="" ver=""
  case "${browser}" in
    safari)    app_nm="Safari.app"; bins="" ;;
    chrome)    app_nm="Google Chrome.app"; bins="google-chrome google-chrome-stable" ;;
    chromium)  app_nm="Chromium.app"; bins="chromium chromium-browser" ;;
    brave)     app_nm="Brave Browser.app"; bins="brave-browser brave" ;;
    edge)      app_nm="Microsoft Edge.app"; bins="microsoft-edge microsoft-edge-stable" ;;
    vivaldi)   app_nm="Vivaldi.app"; bins="vivaldi vivaldi-stable" ;;
    opera)     app_nm="Opera.app"; bins="opera" ;;
    firefox)   app_nm="Firefox.app"; bins="firefox firefox-esr" ;;
    librewolf) app_nm="LibreWolf.app"; bins="librewolf" ;;
    waterfox)  app_nm="Waterfox.app"; bins="waterfox" ;;
    lynx)      app_nm=""; bins="lynx"; vflag="-version" ;;
  esac
  if [[ -n "${app_nm}" && ( "${os_s}" == "Darwin" || -n "${NAOKO_COOK_APP_ROOT_OVERRIDE:-}" ) ]]; then
    aroot="${NAOKO_COOK_APP_ROOT_OVERRIDE:-/Applications}"
    for p in "${aroot%/}/${app_nm}/Contents/Info.plist" "${HOME:-}/Applications/${app_nm}/Contents/Info.plist"; do
      case "${p}" in /*) ;; *) continue ;; esac
      if ver="$(naoko_cook_read_plist_ver "${p}" "CFBundleShortVersionString" 2>/dev/null)" && [[ -n "${ver}" ]]; then
        printf '%s\n' "${ver}"; return 0
      fi
    done
  fi
  for b in ${bins}; do
    if command -v "${b}" >/dev/null 2>&1; then
      raw="$(DISPLAY="" WAYLAND_DISPLAY="" LC_ALL=C "${b}" "${vflag}" </dev/null 2>/dev/null || true)"
      ver="$(printf '%s\n' "${raw}" | LC_ALL=C awk '!f && match($0, /[0-9]+(\.[0-9]+)+/) { print substr($0, RSTART, RLENGTH); f=1 }')"
      if [[ -n "${ver}" ]]; then printf '%s\n' "${ver}"; return 0; fi
    fi
  done
  return 1
}

naoko_cook_detect_ua() {
  local browser="${1:-}" os_s="" os_r="" os_m="" mver="" ver="" sysv=""
  naoko_cook_valid_id "${browser}" || return 1
  os_s="${NAOKO_COOK_OS_OVERRIDE:-$(LC_ALL=C uname -s 2>/dev/null || printf 'Linux')}"
  os_r="${NAOKO_COOK_REL_OVERRIDE:-$(LC_ALL=C uname -r 2>/dev/null || printf '17.7.0')}"
  os_m="${NAOKO_COOK_ARCH_OVERRIDE:-$(LC_ALL=C uname -m 2>/dev/null || printf 'x86_64')}"
  if [[ "${os_s}" == "Darwin" ]]; then
    sysv="${NAOKO_COOK_SYSV_OVERRIDE:-/System/Library/CoreServices/SystemVersion.plist}"
    mver="$(naoko_cook_read_plist_ver "${sysv}" "ProductVersion" 2>/dev/null || true)"
  fi
  ver="$(naoko_cook_probe_ver "${browser}" "${os_s}" 2>/dev/null || true)"
  _NCU_ID="${browser}" _NCU_OS="${os_s}" _NCU_REL="${os_r}" \
    _NCU_ARCH="${os_m}" _NCU_MVER="${mver}" _NCU_VER="${ver}" \
    LC_ALL=C awk "${_NAOKO_COOK_AWK_FMT_UA}" </dev/null
}
