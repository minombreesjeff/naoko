#!/usr/bin/env bash
# src/lib/json.sh - Pure Bash 3.2 + POSIX awk RFC 8259 streaming JSON parser, query engine & builder
# Keep only function and readonly constant definitions here (zero top-level execution).

[[ -n "${_NAOKO_JSON_SH_LOADED:-}" ]] && return 0
readonly _NAOKO_JSON_SH_LOADED=1

readonly NAOKO_JSON_MAX_BYTES=8388608
readonly NAOKO_JSON_MAX_DEPTH=32
readonly NAOKO_JSON_MAX_UNTRUSTED_CHARS=24576

# Pure POSIX awk RFC 8259 streaming FSM lexer/parser (BSD bwk/nawk, Debian mawk, GNU gawk).
# Emits 3-column TSV: PATH <TAB> TYPE <TAB> ESCAPED_VALUE
# Exit codes: 0=ok, 2=max_bytes_exceeded, 3=max_depth_exceeded, 4=syntax_error
readonly _NAOKO_JSON_AWK_FSM='
function _nj_hex4(s,    i, c, v) {
  if (length(s) != 4) { return -1 }
  v = 0
  for (i = 1; i <= 4; i++) {
    c = index("0123456789abcdef", tolower(substr(s, i, 1)))
    if (c == 0) { return -1 }
    v = v * 16 + (c - 1)
  }
  return v
}

function _nj_utf8_from_cp(cp,    b1, b2, b3, b4) {
  if (cp <= 0 || cp == 127) { return " " }
  if (cp == 9)  { return "\\t" }
  if (cp == 10) { return "\\n" }
  if (cp == 13) { return "\\r" }
  if (cp < 32)  { return " " }
  if (cp == 92) { return "\\\\" }
  if (cp < 128) { return sprintf("%c", cp) }
  if (cp < 2048) {
    b2 = cp % 64; b1 = 192 + ((cp - b2) / 64)
    return sprintf("%c%c", b1, 128 + b2)
  }
  if (cp < 65536) {
    b3 = cp % 64; cp = (cp - b3) / 64; b2 = cp % 64; b1 = 224 + ((cp - b2) / 64)
    return sprintf("%c%c%c", b1, 128 + b2, 128 + b3)
  }
  b4 = cp % 64; cp = (cp - b4) / 64; b3 = cp % 64; cp = (cp - b3) / 64
  b2 = cp % 64; b1 = 240 + ((cp - b2) / 64)
  return sprintf("%c%c%c%c", b1, 128 + b2, 128 + b3, 128 + b4)
}

function _nj_cur_path(    d, p) {
  if (depth == 0) { return "." }
  p = ""
  for (d = 1; d <= depth; d++) {
    p = (st_kind[d] == "O") ? (p "." st_key[d]) : (p "[" st_idx[d] "]")
  }
  return p
}

function _nj_emit(vtype, vval) {
  if (!validate_only) { printf "%s\t%s\t%s\n", _nj_cur_path(), vtype, vval }
}

function _nj_after_value() {
  if (depth == 0) { expect = "END"; root_done = 1 }
  else if (st_kind[depth] == "O") { expect = "OBJ_COMMA_OR_END" }
  else { expect = "ARR_COMMA_OR_END" }
}

function _nj_fail(code) { err_code = code; exit code }

function _nj_feed_line(line,    len, pos, ch, sbuf, closed, sc, ec, cp, cp2, rest, ntok, nxt) {
  len = length(line)
  pos = 1
  while (pos <= len) {
    ch = substr(line, pos, 1)
    if (ch == " " || ch == "\t" || ch == "\r") { pos++; continue }
    if (expect == "END") { _nj_fail(4) }

    if (ch == "{") {
      if (expect != "VALUE" && expect != "ARR_VAL_OR_END") { _nj_fail(4) }
      depth++
      if (depth > max_depth) { _nj_fail(3) }
      st_kind[depth] = "O"; st_key[depth] = ""; st_cnt[depth] = 0
      expect = "OBJ_KEY_OR_END"; pos++; continue
    }
    if (ch == "}") {
      if (depth <= 0 || st_kind[depth] != "O") { _nj_fail(4) }
      if (expect != "OBJ_KEY_OR_END" && expect != "OBJ_COMMA_OR_END") { _nj_fail(4) }
      if (st_cnt[depth] == 0) { depth--; _nj_emit("object_empty", "{}") } else { depth-- }
      _nj_after_value(); pos++; continue
    }
    if (ch == "[") {
      if (expect != "VALUE" && expect != "ARR_VAL_OR_END") { _nj_fail(4) }
      depth++
      if (depth > max_depth) { _nj_fail(3) }
      st_kind[depth] = "A"; st_idx[depth] = 0; st_cnt[depth] = 0
      expect = "ARR_VAL_OR_END"; pos++; continue
    }
    if (ch == "]") {
      if (depth <= 0 || st_kind[depth] != "A") { _nj_fail(4) }
      if (expect != "ARR_VAL_OR_END" && expect != "ARR_COMMA_OR_END") { _nj_fail(4) }
      if (st_cnt[depth] == 0) { depth--; _nj_emit("array_empty", "[]") } else { depth-- }
      _nj_after_value(); pos++; continue
    }
    if (ch == ":") {
      if (expect != "COLON") { _nj_fail(4) }
      expect = "VALUE"; pos++; continue
    }
    if (ch == ",") {
      if (expect == "OBJ_COMMA_OR_END") { expect = "OBJ_KEY"; pos++; continue }
      if (expect == "ARR_COMMA_OR_END") { st_idx[depth]++; expect = "VALUE"; pos++; continue }
      _nj_fail(4)
    }
    if (ch == "\"") {
      if (expect != "VALUE" && expect != "ARR_VAL_OR_END" && expect != "OBJ_KEY_OR_END" && expect != "OBJ_KEY") {
        _nj_fail(4)
      }
      pos++; sbuf = ""; closed = 0
      while (pos <= len) {
        sc = substr(line, pos, 1)
        if (sc in _nj_ctrl) { _nj_fail(4) }
        if (sc == "\"") { closed = 1; pos++; break }
        if (sc == "\\") {
          pos++
          if (pos > len) { _nj_fail(4) }
          ec = substr(line, pos, 1)
          if (ec == "\"")      { sbuf = sbuf "\""; pos++ }
          else if (ec == "\\") { sbuf = sbuf "\\\\"; pos++ }
          else if (ec == "/")  { sbuf = sbuf "/"; pos++ }
          else if (ec == "b" || ec == "f") { sbuf = sbuf " "; pos++ }
          else if (ec == "n")  { sbuf = sbuf "\\n"; pos++ }
          else if (ec == "r")  { sbuf = sbuf "\\r"; pos++ }
          else if (ec == "t")  { sbuf = sbuf "\\t"; pos++ }
          else if (ec == "u") {
            cp = _nj_hex4(substr(line, pos + 1, 4))
            if (cp < 0) { _nj_fail(4) }
            pos += 5
            if (cp >= 55296 && cp <= 56319) {
              if (substr(line, pos, 2) == "\\u") {
                cp2 = _nj_hex4(substr(line, pos + 2, 4))
                if (cp2 >= 56320 && cp2 <= 57343) {
                  cp = 65536 + (cp - 55296) * 1024 + (cp2 - 56320); pos += 6
                } else { cp = 65533 }
              } else { cp = 65533 }
            } else if (cp >= 56320 && cp <= 57343) { cp = 65533 }
            sbuf = sbuf _nj_utf8_from_cp(cp)
          } else { _nj_fail(4) }
        } else { sbuf = sbuf sc; pos++ }
      }
      if (!closed) { _nj_fail(4) }
      if (expect == "OBJ_KEY_OR_END" || expect == "OBJ_KEY") {
        gsub(/\[/, "\\\\[", sbuf); gsub(/\]/, "\\\\]", sbuf)
        st_key[depth] = sbuf; st_cnt[depth]++; expect = "COLON"
      } else {
        if (depth > 0 && st_kind[depth] == "A") { st_cnt[depth]++ }
        _nj_emit("string", sbuf); _nj_after_value()
      }
      continue
    }

    if (expect != "VALUE" && expect != "ARR_VAL_OR_END") { _nj_fail(4) }
    rest = substr(line, pos, 64)
    if (substr(rest, 1, 4) == "true" && substr(rest, 5, 1) !~ /[a-zA-Z0-9_+-]/) {
      if (depth > 0 && st_kind[depth] == "A") { st_cnt[depth]++ }
      _nj_emit("boolean", "true"); _nj_after_value(); pos += 4; continue
    }
    if (substr(rest, 1, 5) == "false" && substr(rest, 6, 1) !~ /[a-zA-Z0-9_+-]/) {
      if (depth > 0 && st_kind[depth] == "A") { st_cnt[depth]++ }
      _nj_emit("boolean", "false"); _nj_after_value(); pos += 5; continue
    }
    if (substr(rest, 1, 4) == "null" && substr(rest, 5, 1) !~ /[a-zA-Z0-9_+-]/) {
      if (depth > 0 && st_kind[depth] == "A") { st_cnt[depth]++ }
      _nj_emit("null", "null"); _nj_after_value(); pos += 4; continue
    }
    if (length(rest) == 64 && rest ~ /^[-0-9.eE+]+$/) { rest = substr(line, pos, 512) }
    if (match(rest, /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/)) {
      ntok = substr(rest, 1, RLENGTH); nxt = substr(line, pos + RLENGTH, 1)
      if (nxt != "" && nxt !~ /^[ \t\r,\]\}]$/) { _nj_fail(4) }
      if (depth > 0 && st_kind[depth] == "A") { st_cnt[depth]++ }
      _nj_emit("number", ntok); _nj_after_value(); pos += RLENGTH; continue
    }
    _nj_fail(4)
  }
}

BEGIN {
  for (i = 1; i <= 31; i++) { _nj_ctrl[sprintf("%c", i)] = i }
  for (i = 1; i <= 255; i++) { _nj_hmap[sprintf("%02x", i)] = sprintf("%c", i) }
  depth = 0; expect = "VALUE"; root_done = 0; total_bytes = 0; err_code = 0
  lbuf = ""; sbuf_in = ""; in_str = 0; esc_b = 0
}

{
  raw_h = tolower($0); gsub(/[[:space:]]/, "", raw_h)
  hlen = length(raw_h)
  if ((hlen % 2) != 0) { _nj_fail(4) }
  total_bytes += hlen / 2
  if (total_bytes > max_bytes) { _nj_fail(2) }
  row_b = ""
  for (hi = 1; hi < hlen; hi += 2) {
    hx = substr(raw_h, hi, 2)
    if (hx == "00" || !(hx in _nj_hmap)) { _nj_fail(4) }
    if (in_str) {
      if (esc_b) { esc_b = 0 }
      else if (hx == "5c") { esc_b = 1 }
      else if (hx == "22") { in_str = 0 }
      row_b = row_b _nj_hmap[hx]
    } else {
      if (hx == "22") { in_str = 1; row_b = row_b "\"" }
      else if (hx == "0a") {
        lbuf = lbuf sbuf_in row_b; sbuf_in = ""; row_b = ""
        _nj_feed_line(lbuf); lbuf = ""
      } else {
        row_b = row_b _nj_hmap[hx]
        if ((length(lbuf) + length(sbuf_in) + length(row_b)) >= 4096 && (hx == "2c" || hx == "7d" || hx == "5d" || hx == "20" || hx == "09" || hx == "0d")) {
          lbuf = lbuf sbuf_in row_b; sbuf_in = ""; row_b = ""
          _nj_feed_line(lbuf); lbuf = ""
        }
      }
    }
  }
  sbuf_in = sbuf_in row_b
  if (length(sbuf_in) >= 2048) { lbuf = lbuf sbuf_in; sbuf_in = "" }
}

END {
  if (err_code != 0) { exit err_code }
  lbuf = lbuf sbuf_in; sbuf_in = ""
  if (lbuf != "") { _nj_feed_line(lbuf); lbuf = "" }
  if (err_code != 0) { exit err_code }
  if (!root_done || depth != 0 || expect != "END") { exit 4 }
}
'

readonly _NAOKO_JSON_AWK_UNESCAPE='
function _nj_unesc(s,    out, p, n, c, n2) {
  out = ""; p = 1; n = length(s)
  while (p <= n) {
    c = substr(s, p, 1)
    if (c == "\\" && p < n) {
      n2 = substr(s, p + 1, 1)
      if (n2 == "n")      { out = out "\n"; p += 2; continue }
      else if (n2 == "t") { out = out "\t"; p += 2; continue }
      else if (n2 == "r") { out = out "\r"; p += 2; continue }
      else if (n2 == "\\"){ out = out "\\"; p += 2; continue }
    }
    out = out c; p++
  }
  return out
}
'

readonly _NAOKO_JSON_AWK_ESCAPE='
BEGIN {
  for (i = 1; i <= 31; i++) { ctrl[sprintf("%c", i)] = i }
  raw = ENVIRON["_NJ_RAW"]
  if (quoted == 1) { printf "\"" }
  out = ""; n = length(raw)
  for (i = 1; i <= n; i++) {
    c = substr(raw, i, 1)
    if (c == "\\")      { out = out "\\\\" }
    else if (c == "\"") { out = out "\\\"" }
    else if (c == "\n") { out = out "\\n" }
    else if (c == "\r") { out = out "\\r" }
    else if (c == "\t") { out = out "\\t" }
    else if (c == "\b") { out = out "\\b" }
    else if (c == "\f") { out = out "\\f" }
    else if (c in ctrl) { out = out sprintf("\\u%04x", ctrl[c]) }
    else                { out = out c }
    if (length(out) >= 2048) { printf "%s", out; out = "" }
  }
  if (quoted == 1) { printf "%s\"\n", out } else { printf "%s\n", out }
}
'

readonly _NAOKO_JSON_AWK_SELECT_TABLE='
function _nj_unesc_tsv(s,    out, p, n, c, n2) {
  out = ""; p = 1; n = length(s)
  while (p <= n) {
    c = substr(s, p, 1)
    if (c == "\\" && p < n) {
      n2 = substr(s, p + 1, 1)
      if (n2 == "n" || n2 == "t" || n2 == "r") { out = out " "; p += 2; continue }
      if (n2 == "\\") { out = out "\\"; p += 2; continue }
    }
    out = out c; p++
  }
  return out
}
BEGIN {
  pref = ENVIRON["_NJ_PREF"]; plen = length(pref)
  ncols = split(ENVIRON["_NJ_COLS"], cols, ",")
  n_rows = 0
}
NF >= 3 {
  path = $1; vtype = $2
  val = substr($0, length(path) + length(vtype) + 3)
  if (substr(path, 1, plen + 1) != (pref "[")) { next }
  rest = substr(path, plen + 2); rb = index(rest, "]")
  if (rb <= 1) { next }
  idx_str = substr(rest, 1, rb - 1)
  if (idx_str !~ /^[0-9]+$/ || length(idx_str) > 5) { next }
  idx = idx_str + 0
  if (!(idx in present)) {
    present[idx] = 1; n_rows++; j = n_rows
    while (j > 1 && ord[j - 1] > idx) { ord[j] = ord[j - 1]; j-- }
    ord[j] = idx
  }
  subpath = substr(rest, rb + 1)
  if (subpath ~ /^\./) { subpath = substr(subpath, 2) }
  val = (vtype == "null") ? "" : _nj_unesc_tsv(val)
  cell[idx SUBSEP subpath] = val
}
END {
  for (i = 1; i <= n_rows; i++) {
    r = ord[i]
    row = ""
    for (c = 1; c <= ncols; c++) {
      k = cols[c]
      v = ((r SUBSEP k) in cell) ? cell[r SUBSEP k] : ""
      row = (c == 1) ? v : (row "\t" v)
    }
    print row
  }
}
'

# Enforces config/prompts.json candidate_enrichment_v1 enums (mawk/BSD-awk string-regex safe).
readonly _NAOKO_JSON_AWK_LLM_TEXT='
BEGIN {
  mode = ENVIRON["_NJ_MODE"]
  op = ".output["; oplen = length(op)
  gp = ".candidates[0].content.parts["; gplen = length(gp)
  max_o = -1; max_p = -1; has_top = 0
}
NF >= 3 {
  p = $1; vt = $2
  rv = substr($0, length(p) + length(vt) + 3)
  if (mode == ".output[].content[].text") {
    if (p == ".output_text" && vt == "string") { top_txt = _nj_unesc(rv); has_top = 1; next }
    if (substr(p, 1, oplen) != op) { next }
    rest = substr(p, oplen + 1); rb = index(rest, "]")
    if (rb <= 1) { next }
    ois = substr(rest, 1, rb - 1)
    if (ois !~ /^[0-9]+$/ || length(ois) > 4) { next }
    oi = ois + 0; if (oi >= 256) { next }
    if (oi > max_o) { max_o = oi }
    osub = substr(rest, rb + 2)
    if (osub == "type" && vt == "string") { O_TY[oi] = _nj_unesc(rv); next }
    if (substr(osub, 1, 8) != "content[") { next }
    crest = substr(osub, 9); crb = index(crest, "]")
    if (crb <= 1) { next }
    cis = substr(crest, 1, crb - 1)
    if (cis !~ /^[0-9]+$/ || length(cis) > 4) { next }
    ci = cis + 0; if (ci >= 256) { next }
    if (ci > C_MAX[oi] + 0 || !((oi) in C_MAX)) { C_MAX[oi] = ci }
    csub = substr(crest, crb + 2)
    if (csub == "type" && vt == "string") { C_TY[oi SUBSEP ci] = _nj_unesc(rv) }
    else if (csub == "text" && vt == "string") { C_TX[oi SUBSEP ci] = _nj_unesc(rv); C_HAS[oi SUBSEP ci] = 1 }
  } else if (mode == ".candidates[0].content.parts[].text") {
    if (substr(p, 1, gplen) != gp) { next }
    rest = substr(p, gplen + 1); rb = index(rest, "]")
    if (rb <= 1) { next }
    pis = substr(rest, 1, rb - 1)
    if (pis !~ /^[0-9]+$/ || length(pis) > 4) { next }
    pi = pis + 0; if (pi >= 256) { next }
    if (pi > max_p) { max_p = pi }
    psub = substr(rest, rb + 2)
    if (psub == "thought" && vt == "boolean" && rv == "true") { P_TH[pi] = 1 }
    else if (psub == "text" && vt == "string") { P_TX[pi] = _nj_unesc(rv); P_HAS[pi] = 1 }
  }
}
END {
  out = ""; found = 0
  if (mode == ".output[].content[].text") {
    for (i = 0; i <= max_o; i++) {
      if (O_TY[i] != "" && O_TY[i] != "message") { continue }
      cmax = (i in C_MAX) ? C_MAX[i] : -1
      for (k = 0; k <= cmax; k++) {
        if (!((i SUBSEP k) in C_HAS)) { continue }
        ct = C_TY[i SUBSEP k]
        if (ct != "" && ct != "output_text" && ct != "text") { continue }
        out = found ? (out "\n" C_TX[i SUBSEP k]) : C_TX[i SUBSEP k]
        found++
      }
    }
    if (!found && has_top) { out = top_txt; found = 1 }
  } else if (mode == ".candidates[0].content.parts[].text") {
    for (k = 0; k <= max_p; k++) {
      if ((k in P_HAS) && !P_TH[k]) { out = out P_TX[k]; found++ }
    }
  }
  if (!found || out == "") { exit 1 }
  printf "%s\n", out
}
'

readonly _NAOKO_JSON_AWK_AID_NORM='
function _nj_is_unk(val,    v) {
  v = tolower(val); gsub(/^[[:space:]]+|[[:space:]]+$/, "", v)
  return (v == "" || v == "unknown" || v == "none" || v == "null" || v == "n/a" || v == "openalex_id_or_unknown") ? 1 : 0
}
function _nj_norm_aid(val,    v) {
  if (_nj_is_unk(val)) { return "unknown" }
  v = val; gsub(/^[[:space:]]+|[[:space:]]+$/, "", v)
  sub("^https?://(api\\.)?openalex\\.org/(authors/)?", "", v)
  sub("^[Oo][Pp][Ee][Nn][Aa][Ll][Ee][Xx]:", "", v)
  if (v ~ /^[Aa][0-9]+$/) { return toupper(v) }
  if (v ~ /^[Ss]2:[0-9]+$/) { return "S2:" substr(v, 4) }
  if (v ~ /^[Gg][Ss]:[A-Za-z0-9_-]+$/) { return "GS:" substr(v, 4) }
  return v
}
'

readonly _NAOKO_JSON_AWK_ENRICHMENT_NORM='
function _nj_orcid(val,    s, d, i, tot, res, chk) {
  s = toupper(val); gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
  sub("^HTTPS?://(WWW\\.)?ORCID\\.ORG/", "", s)
  sub("^ORCID:", "", s)
  if (s !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9X]$/) { return "unknown" }
  d = s; gsub(/-/, "", d); tot = 0
  for (i = 1; i <= 15; i++) { tot = (tot + (substr(d, i, 1) + 0)) * 2 }
  res = (12 - (tot % 11)) % 11
  chk = (res == 10) ? "X" : (res "")
  return (substr(d, 16, 1) == chk) ? s : "unknown"
}
function _nj_enum(val, allowed_re, fallback) {
  return (val ~ allowed_re) ? val : fallback
}
function _nj_field(val,    v) {
  v = tolower(val); gsub(/^[[:space:]]+|[[:space:]]+$/, "", v)
  if (v == "" || v == "unknown" || v == "auto" || v == "default_general") { return "unknown" }
  if (has_af) { return (v in af_ok) ? v : "unknown" }
  return (v ~ /^[a-z0-9_]+$/) ? v : "unknown"
}
BEGIN {
  FS = "\t"; has_af = 0
  if (ENVIRON["_NJ_ALLOWED_FIELDS"] != "") {
    has_af = 1; naf = split(ENVIRON["_NJ_ALLOWED_FIELDS"], af_a, ",")
    for (i = 1; i <= naf; i++) {
      fk = tolower(af_a[i]); gsub(/^[[:space:]]+|[[:space:]]+$/, "", fk)
      if (fk != "" && fk != "unknown" && fk != "auto" && fk != "default_general") { af_ok[fk] = 1 }
    }
  }
}
{
  mid  = _nj_norm_aid($1)
  fn   = ($2 != "") ? $2 : "unknown"
  orc  = _nj_orcid($3)
  aff  = ($4 != "") ? $4 : "unknown"
  cc   = ($5 ~ /^[A-Za-z][A-Za-z]$/) ? toupper($5) : "unknown"
  fc   = _nj_field($6)
  sec  = ($7 != "") ? $7 : "unknown"
  deg  = _nj_enum($8, "^(PhD|MD_PhD|Professional_Doctorate|MSc|BSc|unknown)$", "unknown")
  pdoc = _nj_enum($9, "^(MD|DVM|JD|PharmD|DDS|none|unknown)$", "unknown")
  hon  = _nj_enum($10, "^(summa_cum_laude|cum_laude|first_class_honors|standard|unknown)$", "unknown")
  py   = ($11 ~ /^-?[0-9]+$/ && ($11 + 0) >= 1940 && ($11 + 0) <= 2100) ? ($11 + 0) : -1
  brd  = ($12 != "") ? $12 : "none"
  rnk  = _nj_enum($13, "^(full_professor|associate_professor|assistant_professor|fixed_term_researcher|postdoc|doctoral_candidate|clinical_fellow|industry_researcher|emeritus|unknown)$", "unknown")
  gr   = ($14 ~ /^[0-9]+$/ && ($14 + 0) <= 500) ? ($14 + 0) : 0
  conf = ($15 ~ /^[0-9]+(\.[0-9]+)?$/) ? sprintf("%.2f", $15 + 0.0) : "0.50"
  printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%d\t%s\t%s\t%d\t%s\n",
    mid, fn, orc, aff, cc, fc, sec, deg, pdoc, hon, py, brd, rnk, gr, conf
}
'

naoko_json_validate() {
  local src="${1:--}"
  local max_b="${2:-${NAOKO_JSON_MAX_BYTES}}"
  local max_d="${3:-${NAOKO_JSON_MAX_DEPTH}}"
  case "${max_b}" in ''|*[!0-9]*) return 1 ;; esac
  case "${max_d}" in ''|*[!0-9]*) return 1 ;; esac
  if [[ "${src}" != "-" ]]; then
    [[ -f "${src}" && -r "${src}" ]] || { printf 'ERR\tENOENT\tmissing_json_file\n' >&2; return 1; }
    LC_ALL=C od -An -v -tx1 < "${src}" 2>/dev/null | LC_ALL=C awk -v max_bytes="${max_b}" -v max_depth="${max_d}" \
      -v validate_only=1 "${_NAOKO_JSON_AWK_FSM}"
    return $?
  fi
  LC_ALL=C od -An -v -tx1 2>/dev/null | LC_ALL=C awk -v max_bytes="${max_b}" -v max_depth="${max_d}" \
    -v validate_only=1 "${_NAOKO_JSON_AWK_FSM}"
}

naoko_json_flatten() {
  local src="${1:--}"
  local max_b="${2:-${NAOKO_JSON_MAX_BYTES}}"
  local max_d="${3:-${NAOKO_JSON_MAX_DEPTH}}"
  case "${max_b}" in ''|*[!0-9]*) return 1 ;; esac
  case "${max_d}" in ''|*[!0-9]*) return 1 ;; esac
  local rc=0
  if [[ "${src}" != "-" ]]; then
    [[ -f "${src}" && -r "${src}" ]] || { printf 'ERR\tENOENT\tmissing_json_file\n' >&2; return 1; }
    LC_ALL=C od -An -v -tx1 < "${src}" 2>/dev/null | LC_ALL=C awk -v max_bytes="${max_b}" -v max_depth="${max_d}" \
      -v validate_only=0 "${_NAOKO_JSON_AWK_FSM}" || rc=$?
  else
    LC_ALL=C od -An -v -tx1 2>/dev/null | LC_ALL=C awk -v max_bytes="${max_b}" -v max_depth="${max_d}" \
      -v validate_only=0 "${_NAOKO_JSON_AWK_FSM}" || rc=$?
  fi
  if [[ "${rc}" -ne 0 ]]; then
    printf 'ERR\tEJSON\tjson_parse_failed_code_%d\n' "${rc}" >&2
    return "${rc}"
  fi
  return 0
}

naoko_json_get_flat() {
  local target_path="${1:-}"
  [[ -n "${target_path}" ]] || { printf 'ERR\tEINVAL\tempty_json_path\n' >&2; return 1; }
  _NJ_PATH="${target_path}" LC_ALL=C awk -F '\t' "${_NAOKO_JSON_AWK_UNESCAPE}"'
  BEGIN { tp = ENVIRON["_NJ_PATH"]; found = 0 }
  !found && $1 == tp {
    found = 1
    if ($2 == "null") { printf ""; next }
    raw_v = substr($0, length($1) + length($2) + 3)
    printf "%s\n", _nj_unesc(raw_v)
  }
  END { if (!found) { exit 1 } }'
}

naoko_json_get() {
  local target_path="${1:-}"
  local src="${2:--}"
  local flat=""
  flat="$(naoko_json_flatten "${src}")" || return $?
  printf '%s\n' "${flat}" | naoko_json_get_flat "${target_path}"
}

naoko_json_table_flat() {
  local array_prefix="${1:-}"
  local cols_csv="${2:-}"
  [[ -n "${array_prefix}" && -n "${cols_csv}" ]] || {
    printf 'ERR\tEINVAL\tmissing_table_query_args\n' >&2
    return 1
  }
  _NJ_PREF="${array_prefix}" _NJ_COLS="${cols_csv}" LC_ALL=C awk -F '\t' \
    "${_NAOKO_JSON_AWK_SELECT_TABLE}"
}

naoko_json_query_table() {
  local array_prefix="${1:-}"
  local cols_csv="${2:-}"
  local src="${3:--}"
  local flat=""
  flat="$(naoko_json_flatten "${src}")" || return $?
  printf '%s\n' "${flat}" | naoko_json_table_flat "${array_prefix}" "${cols_csv}"
}

naoko_json_escape_string() {
  local raw="${1:-}"
  _NJ_RAW="${raw}" LC_ALL=C awk -v quoted=0 "${_NAOKO_JSON_AWK_ESCAPE}" </dev/null
}

naoko_json_quote_string() {
  local raw="${1:-}"
  _NJ_RAW="${raw}" LC_ALL=C awk -v quoted=1 "${_NAOKO_JSON_AWK_ESCAPE}" </dev/null
}

naoko_json_sanitize_untrusted() {
  local raw="${1:-}"
  local max_chars="${2:-${NAOKO_JSON_MAX_UNTRUSTED_CHARS}}"
  case "${max_chars}" in ''|*[!0-9]*) return 1 ;; esac
  _NJ_RAW="${raw}" LC_ALL=C awk -v cap="${max_chars}" '
  BEGIN {
    for (i = 1; i <= 31; i++) {
      if (i != 9 && i != 10 && i != 13) { ctrl[sprintf("%c", i)] = 1 }
    }
    ctrl[sprintf("%c", 127)] = 1
    s = ENVIRON["_NJ_RAW"]; n = length(s)
    if (n > (cap + 0)) { n = cap + 0 }
    out = ""
    for (i = 1; i <= n; i++) {
      c = substr(s, i, 1)
      if (c == "&")       { out = out "&amp;" }
      else if (c == "<")  { out = out "&lt;" }
      else if (c == ">")  { out = out "&gt;" }
      else if (c in ctrl) { out = out " " }
      else                { out = out c }
      if (length(out) >= 2048) { printf "%s", out; out = "" }
    }
    printf "%s", out
  }' </dev/null
}

naoko_json_extract_embedded_object() {
  local raw="${1:-}"
  local extracted=""
  extracted="$(_NJ_RAW="${raw}" LC_ALL=C awk '
  BEGIN {
    s = ENVIRON["_NJ_RAW"]; n = length(s)
    start = 0; depth = 0; in_s = 0; esc = 0; end_pos = 0
    for (i = 1; i <= n; i++) {
      c = substr(s, i, 1)
      if (start == 0) {
        if (c == "{") { start = i; depth = 1 }
        continue
      }
      if (in_s) {
        if (esc) { esc = 0 }
        else if (c == "\\") { esc = 1 }
        else if (c == "\"") { in_s = 0 }
        continue
      }
      if (c == "\"") { in_s = 1 }
      else if (c == "{") { depth++ }
      else if (c == "}") {
        depth--
        if (depth == 0) { end_pos = i; break }
      }
    }
    if (start == 0 || end_pos == 0) { exit 1 }
    printf "%s\n", substr(s, start, end_pos - start + 1)
  }' </dev/null)" || { printf 'ERR\tEJSON\tno_balanced_json_object\n' >&2; return 1; }
  printf '%s\n' "${extracted}" | naoko_json_validate - || return 1
  printf '%s\n' "${extracted}"
}

naoko_json_extract_llm_text() {
  local extract_path="${1:-}"
  local src="${2:--}"
  [[ -n "${extract_path}" ]] || { printf 'ERR\tEINVAL\tempty_llm_extract_path\n' >&2; return 1; }
  case "${extract_path}" in
    ".output[].content[].text"|".candidates[0].content.parts[].text")
      local flat=""
      flat="$(naoko_json_flatten "${src}")" || return $?
      printf '%s\n' "${flat}" | _NJ_MODE="${extract_path}" LC_ALL=C awk -F '\t' \
        "${_NAOKO_JSON_AWK_UNESCAPE}${_NAOKO_JSON_AWK_LLM_TEXT}"
      ;;
    *)
      naoko_json_get "${extract_path}" "${src}"
      ;;
  esac
}

naoko_json_parse_enrichment_tsv() {
  local raw_llm_text="${1:-}"
  local allowed_flds="${2:-}"
  local clean_json="" inj_flag="" raw_rows=""
  clean_json="$(naoko_json_extract_embedded_object "${raw_llm_text}" 2>/dev/null)" || return 1
  inj_flag="$(printf '%s\n' "${clean_json}" | naoko_json_get ".prompt_injection_suspected" - 2>/dev/null || printf 'false')"
  if [[ "${inj_flag}" == "true" ]]; then
    if [[ -n "${_NAOKO_CORE_SH_LOADED:-}" ]]; then
      naoko_core_log_warn "Suspected prompt injection flagged in untrusted external data (OC2)."
    else
      printf '[WARN] Suspected prompt injection flagged in untrusted external data (OC2).\n' >&2
    fi
  fi
  raw_rows="$(printf '%s\n' "${clean_json}" | naoko_json_query_table ".candidates" \
    "matched_author_id,full_name,orcid,primary_affiliation,country_code,field_code,national_sector_code,highest_degree,professional_doctorate,degree_honors,phd_year,board_certification,academic_rank,pi_grants_count,disambiguation_confidence" - 2>/dev/null)" || return 1
  [[ -n "${raw_rows}" ]] || return 0
  printf '%s\n' "${raw_rows}" | _NJ_ALLOWED_FIELDS="${allowed_flds}" LC_ALL=C awk "${_NAOKO_JSON_AWK_AID_NORM}${_NAOKO_JSON_AWK_ENRICHMENT_NORM}"
}

naoko_json_match_enrichment_row() {
  local aid="${1:-}" s_orc="${2:-}" idx="${3:-1}" stubs_tsv="${4:-}" enr_tsv="${5:-}"
  [[ -n "${aid}" && -n "${enr_tsv}" ]] || return 0
  case "${idx}" in ''|*[!0-9]*) return 1 ;; esac
  printf '%s\n' "${enr_tsv}" | _NJ_ID="${aid}" _NJ_ORC="${s_orc}" _NJ_IDX="${idx}" _NJ_STUBS="${stubs_tsv}" \
    LC_ALL=C awk -F '\t' "${_NAOKO_JSON_AWK_AID_NORM}"'
  function _nj_clean_orc(o,    u) {
    if (_nj_is_unk(o)) { return "" }
    u = toupper(o); gsub(/^[[:space:]]+|[[:space:]]+$/, "", u)
    sub("^HTTPS?://ORCID\\.ORG/", "", u)
    return u
  }
  BEGIN {
    tid = _nj_norm_aid(ENVIRON["_NJ_ID"])
    torc = _nj_clean_orc(ENVIRON["_NJ_ORC"])
    tidx = ENVIRON["_NJ_IDX"] + 0
    ns = split(ENVIRON["_NJ_STUBS"], S, "\n")
    for (i = 1; i <= ns; i++) {
      if (split(S[i], F, "\t") >= 3) {
        so = _nj_clean_orc(F[3])
        if (so != "") { st_orc[so] = 1 }
      }
    }
  }
  NF >= 3 {
    eid = _nj_norm_aid($1)
    if (tid != "unknown" && (eid == tid || (tid ~ /^S2:[0-9]+$/ && eid ~ /^[0-9]+$/ && ("S2:" eid) == tid))) {
      print; found = 1; exit 0
    }
    if (eid != "unknown") { next }
    eorc = _nj_clean_orc($3)
    if (torc != "" && eorc != "" && eorc == torc && orc_fb == "") { orc_fb = $0 }
    if (NR == tidx && pos_fb == "") {
      if (torc != "" && eorc != "" && eorc != torc) { next }
      if (torc == "" && eorc != "" && (eorc in st_orc)) { next }
      pos_fb = $0
    }
  }
  END {
    if (found) { exit 0 }
    if (orc_fb != "") { print orc_fb }
    else if (pos_fb != "") { print pos_fb }
  }'
}

naoko_json_build_llm_payload() {
  local engine_id="${1:-}"
  local model_name="${2:-}"
  local sys_prompt="${3:-}"
  local usr_prompt="${4:-}"
  local temp="${5:-0.0}"
  local max_toks="${6:-1536}"
  case "${max_toks}" in ''|*[!0-9]*) return 1 ;; esac
  case "${temp}" in ''|*[!0-9.]*) return 1 ;; esac
  local q_mod="" q_sys="" q_usr=""
  q_mod="$(naoko_json_quote_string "${model_name}")" || return 1
  q_sys="$(naoko_json_quote_string "${sys_prompt}")" || return 1
  q_usr="$(naoko_json_quote_string "${usr_prompt}")" || return 1
  case "${engine_id}" in
    openrouter_online|perplexity_sonar)
      printf '{"model":%s,"temperature":%s,"max_tokens":%s,"messages":[{"role":"system","content":%s},{"role":"user","content":%s}]}\n' \
        "${q_mod}" "${temp}" "${max_toks}" "${q_sys}" "${q_usr}"
      ;;
    gemini_grounded)
      local g_cfg=""
      g_cfg="$(printf '{"temperature":%s,"maxOutputTokens":%s}' "${temp}" "${max_toks}")"
      case "${model_name}" in
        gemini-2.5-flash|gemini-2.5-flash-*)
          g_cfg="$(printf '{"temperature":%s,"maxOutputTokens":%s,"thinkingConfig":{"thinkingBudget":0}}' "${temp}" "${max_toks}")"
          ;;
      esac
      printf '{"systemInstruction":{"parts":[{"text":%s}]},"contents":[{"role":"user","parts":[{"text":%s}]}],"tools":[{"google_search":{}}],"generationConfig":%s}\n' \
        "${q_sys}" "${q_usr}" "${g_cfg}"
      ;;
    openai_responses_search)
      printf '{"model":%s,"instructions":%s,"input":%s,"tools":[{"type":"web_search_preview"}],"temperature":%s,"max_output_tokens":%s}\n' \
        "${q_mod}" "${q_sys}" "${q_usr}" "${temp}" "${max_toks}"
      ;;
    tavily_search)
      printf '{"query":%s,"search_depth":"advanced","max_results":%s,"include_answer":true}\n' \
        "${q_usr}" "${max_toks}"
      ;;
    exa_search)
      printf '{"query":%s,"numResults":%s,"type":"auto","contents":{"text":{"maxCharacters":4000}}}\n' \
        "${q_usr}" "${max_toks}"
      ;;
    *)
      printf 'ERR\tEINVAL\tunsupported_payload_engine:%s\n' "${engine_id}" >&2
      return 1
      ;;
  esac
}
