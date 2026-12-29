#!/usr/bin/env bash
# src/lib/tabular.sh - Pure Bash 3.2 + POSIX awk spreadsheet & bibliographic processor
# Supports CSV, TSV, Excel .xlsx, OpenDocument .ods, SpreadsheetML .xml, BibTeX .bib, RIS .ris
# Keep only function and readonly constant definitions here (zero top-level execution).

[[ -n "${_NAOKO_TABULAR_SH_LOADED:-}" ]] && return 0
readonly _NAOKO_TABULAR_SH_LOADED=1

readonly NAOKO_TAB_MAX_BYTES=8388608
readonly NAOKO_TAB_MAX_UNZIP_BYTES=16777216
readonly NAOKO_TAB_MAX_ROWS=20000
readonly NAOKO_TAB_MAX_COLS=128
readonly NAOKO_TAB_MAX_COL_REPEAT=64

# RFC 4180 streaming DSV (CSV/TSV) FSM in POSIX awk (handles quoted multiline cells & "" escapes).
readonly _NAOKO_TAB_AWK_DSV='
function _nt_fail(code) { err_code = code; exit code }
function _nt_clean_cell(s) {
  gsub(/[\t\r\n]+/, " ", s)
  gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
  return s
}
function _nt_flush_row(    c, out) {
  if (col_idx == 1 && cur == "" && !row_quoted) { return }
  cells[col_idx] = _nt_clean_cell(cur)
  row_cnt++
  if (row_cnt > max_rows) { _nt_fail(2) }
  out = cells[1]
  for (c = 2; c <= col_idx; c++) { out = out "\t" cells[c] }
  print out
  delete cells
  col_idx = 1; cur = ""; row_quoted = 0
}
BEGIN {
  delim = ENVIRON["_NT_DELIM"]
  if (delim == "") { delim = "," }
  in_q = 0; col_idx = 1; cur = ""; row_cnt = 0; row_quoted = 0; tot_b = 0; err_code = 0
}
{
  line = $0
  sub(/\r$/, "", line)
  tot_b += length(line) + 1
  if (tot_b > max_bytes) { _nt_fail(2) }
  if (in_q) { cur = cur " " }
  n = length(line); i = 1
  while (i <= n) {
    ch = substr(line, i, 1)
    if (in_q) {
      if (ch == "\"") {
        if (i < n && substr(line, i + 1, 1) == "\"") {
          cur = cur "\""; i += 2; continue
        }
        in_q = 0; i++; continue
      }
      cur = cur ch; i++; continue
    }
    if (ch == "\"" && cur == "") {
      in_q = 1; row_quoted = 1; i++; continue
    }
    if (ch == delim) {
      if (col_idx < max_cols) {
        cells[col_idx] = _nt_clean_cell(cur)
        col_idx++
      }
      cur = ""; i++; continue
    }
    cur = cur ch; i++
  }
  if (!in_q) { _nt_flush_row() }
}
END {
  if (err_code != 0) { exit err_code }
  if (in_q) { _nt_fail(4) }
  if (col_idx > 1 || cur != "") { _nt_flush_row() }
}
'

# XML entity unescaper, base-26 column decoder, and anti-XXE guard (BSD/mawk/gawk safe).
readonly _NAOKO_TAB_AWK_XML_HELPERS='
function _nt_fail(code) { err_code = code; exit code }
function _nt_xml_unesc(s,    sq) {
  sq = sprintf("%c", 39)
  gsub(/&lt;/, "<", s); gsub(/&gt;/, ">", s)
  gsub(/&quot;/, "\"", s); gsub(/&apos;/, sq, s)
  gsub(/&#10;|&#13;|&#9;|&#x0*[aAdD9];/, " ", s)
  gsub(/&amp;/, "\\&", s)
  gsub(/[\t\r\n]+/, " ", s)
  gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
  return s
}
function _nt_col_to_idx(ref,    i, n, c, k, acc) {
  acc = 0; n = length(ref)
  for (i = 1; i <= n; i++) {
    c = toupper(substr(ref, i, 1))
    k = index("ABCDEFGHIJKLMNOPQRSTUVWXYZ", c)
    if (k == 0) { break }
    acc = acc * 26 + k
  }
  return (acc > 0) ? acc : 1
}
function _nt_check_xxe(ln,    u, s, dt, lb, gt, ce, dspan) {
  u = toupper(_NT_XTAIL ln)
  if (index(u, "<!ENTITY") > 0) { _nt_fail(5) }
  s = u
  if (!_NT_INDT) {
    dt = index(s, "<!DOCTYPE")
    if (dt > 0) { _NT_INDT = 1; _NT_DTSUB = 0; s = substr(s, dt + 9) }
  }
  if (_NT_INDT) {
    lb = index(s, "["); gt = index(s, ">")
    if (!_NT_DTSUB && lb > 0 && (gt == 0 || lb < gt)) { _NT_DTSUB = 1 }
    if (_NT_DTSUB) {
      ce = index(s, "]>")
      if (ce > 0) { dspan = substr(s, 1, ce - 1); _NT_INDT = 0; _NT_DTSUB = 0 } else { dspan = s }
    } else {
      if (gt > 0) { dspan = substr(s, 1, gt - 1); _NT_INDT = 0 } else { dspan = s }
    }
    if (index(dspan, "SYSTEM") > 0 || index(dspan, "PUBLIC") > 0) { _nt_fail(5) }
    if (_NT_INDT) { _NT_XTAIL = (length(s) > 64) ? substr(s, length(s) - 63) : s; return }
  }
  _NT_XTAIL = (length(ln) > 64) ? substr(ln, length(ln) - 63) : ln
}
function _nt_extract_t_runs(blk,    txt, ttag) {
  txt = ""
  while (match(blk, /<t(([[:space:]][^>]*)?|\/)>/)) {
    ttag = substr(blk, RSTART, RLENGTH)
    blk = substr(blk, RSTART + RLENGTH)
    if (substr(ttag, length(ttag) - 1, 2) == "/>") { continue }
    if (!match(blk, /<\/t[[:space:]]*>/)) { break }
    txt = txt substr(blk, 1, RSTART - 1)
    blk = substr(blk, RSTART + RLENGTH)
  }
  return _nt_xml_unesc(txt)
}
BEGIN { err_code = 0 }
'

readonly _NAOKO_TAB_AWK_XLSX='
function _nx_parse_row(rblk,    ctag, cbody, cur_c, max_c, cref, ctype, val, vtag, vrem, vt, rcells, out, c) {
  rows++
  if (rows > max_rows) { _nt_fail(2) }
  max_c = 0; cur_c = 0
  while (match(rblk, /<c(([[:space:]][^>]*)?|\/)>/)) {
    ctag = substr(rblk, RSTART, RLENGTH); rblk = substr(rblk, RSTART + RLENGTH)
    if (substr(ctag, length(ctag) - 1, 2) == "/>") { cbody = "" }
    else if (match(rblk, /<\/c[[:space:]]*>/)) {
      cbody = substr(rblk, 1, RSTART - 1); rblk = substr(rblk, RSTART + RLENGTH)
    } else { break }
    cur_c++
    if (match(ctag, /r="[A-Za-z]+[0-9]+"/)) {
      cref = substr(ctag, RSTART + 3, RLENGTH - 4); cur_c = _nt_col_to_idx(cref)
    }
    if (cur_c > max_cols) { continue }
    if (cur_c > max_c) { max_c = cur_c }
    ctype = ""
    if (match(ctag, /t="[a-zA-Z]+"/)) { ctype = substr(ctag, RSTART + 3, RLENGTH - 4) }
    val = ""
    if (ctype == "inlineStr") { val = _nt_extract_t_runs(cbody) }
    else if (match(cbody, /<v(([[:space:]][^>]*)?|\/)>/)) {
      vtag = substr(cbody, RSTART, RLENGTH); vrem = substr(cbody, RSTART + RLENGTH)
      if (substr(vtag, length(vtag) - 1, 2) != "/>" && match(vrem, /<\/v[[:space:]]*>/)) {
        vt = substr(vrem, 1, RSTART - 1)
        if (ctype == "s") { val = (vt ~ /^[0-9]+$/ && ((vt + 0) in shared)) ? shared[vt + 0] : "" }
        else { val = _nt_xml_unesc(vt) }
      }
    }
    rcells[cur_c] = val
  }
  if (max_c > 0) {
    out = (1 in rcells) ? rcells[1] : ""
    for (c = 2; c <= max_c; c++) { out = out "\t" ((c in rcells) ? rcells[c] : "") }
    OUT_ROW[++out_n] = out
  }
}
BEGIN { sent = ENVIRON["_NT_SENT"]; in_sh = ((has_ss + 0) == 1) ? 0 : 1; n_si = 0; rows = 0; out_n = 0; WBUF = "" }
!in_sh && $0 == sent { WBUF = ""; _NT_XTAIL = ""; _NT_INDT = 0; _NT_DTSUB = 0; in_sh = 1; next }
!in_sh {
  _nt_check_xxe($0); tot_ss += length($0) + 1
  if (tot_ss > max_bytes) { _nt_fail(2) }
  WBUF = WBUF " " $0
  while (match(WBUF, /<si(([[:space:]][^>]*)?|\/)>/)) {
    sp = RSTART; sl = RLENGTH; stag = substr(WBUF, sp, sl)
    if (substr(stag, sl - 1, 2) == "/>") { shared[n_si++] = ""; WBUF = substr(WBUF, sp + sl); continue }
    af = substr(WBUF, sp + sl)
    if (!match(af, /<\/si[[:space:]]*>/)) { WBUF = substr(WBUF, sp); break }
    shared[n_si++] = _nt_extract_t_runs(substr(af, 1, RSTART - 1))
    WBUF = substr(af, RSTART + RLENGTH)
  }
  if (!match(WBUF, /<si/) && length(WBUF) > 64) { WBUF = substr(WBUF, length(WBUF) - 63) }
  next
}
{
  _nt_check_xxe($0); tot_sh += length($0) + 1
  if (tot_sh > max_bytes) { _nt_fail(2) }
  WBUF = WBUF " " $0
  while (match(WBUF, /<row(([[:space:]][^>]*)?|\/)>/)) {
    rp = RSTART; rl = RLENGTH; rtag = substr(WBUF, rp, rl)
    if (substr(rtag, rl - 1, 2) == "/>") { WBUF = substr(WBUF, rp + rl); continue }
    af = substr(WBUF, rp + rl)
    if (!match(af, /<\/row[[:space:]]*>/)) { WBUF = substr(WBUF, rp); break }
    _nx_parse_row(substr(af, 1, RSTART - 1))
    WBUF = substr(af, RSTART + RLENGTH)
  }
  if (!match(WBUF, /<row/) && length(WBUF) > 64) { WBUF = substr(WBUF, length(WBUF) - 63) }
}
END {
  if (err_code != 0) { exit err_code }
  for (i = 1; i <= out_n; i++) { print OUT_ROW[i] }
}
'

readonly _NAOKO_TAB_AWK_SPREADSHEETML='
function _nsm_parse_row(rblk,    ctag, self_cl, cbody, idx_s, rep, rep_s, txt, val, r, cur_c, max_c, rcells, out, c) {
  rows++
  if (rows > max_rows) { _nt_fail(2) }
  cur_c = 0; max_c = 0
  while (match(rblk, cell_open_re)) {
    ctag = substr(rblk, RSTART, RLENGTH); rblk = substr(rblk, RSTART + RLENGTH)
    self_cl = (substr(ctag, length(ctag) - 1, 2) == "/>") ? 1 : 0
    if (self_cl) { cbody = "" }
    else if (match(rblk, cell_close_re)) {
      cbody = substr(rblk, 1, RSTART - 1); rblk = substr(rblk, RSTART + RLENGTH)
    } else { break }
    if (!is_ods && match(ctag, /Index="[0-9]+"/)) {
      idx_s = substr(ctag, RSTART + 7, RLENGTH - 8); cur_c = (idx_s + 0) - 1
    }
    rep = 1
    if (is_ods && match(ctag, /number-columns-repeated="[0-9]+"/)) {
      rep_s = substr(ctag, RSTART + 25, RLENGTH - 26); rep = rep_s + 0
      if (rep > max_rep) { rep = self_cl ? 1 : max_rep }
    }
    txt = cbody; gsub(/<[^>]+>/, " ", txt); val = _nt_xml_unesc(txt)
    for (r = 1; r <= rep; r++) {
      cur_c++
      if (cur_c <= max_cols) {
        rcells[cur_c] = val
        if (val != "" && cur_c > max_c) { max_c = cur_c }
      }
    }
  }
  if (max_c > 0) {
    out = (1 in rcells) ? rcells[1] : ""
    for (c = 2; c <= max_c; c++) { out = out "\t" ((c in rcells) ? rcells[c] : "") }
    OUT_ROW[++out_n] = out
  }
}
BEGIN { fmt_mode = 0; rows = 0; out_n = 0; WBUF = "" }
{
  _nt_check_xxe($0); tot_b += length($0) + 1
  if (tot_b > max_bytes) { _nt_fail(2) }
  WBUF = WBUF " " $0
  if (fmt_mode == 0) {
    if (match(WBUF, /<table:table-row(([[:space:]][^>]*)?|\/)>/)) {
      fmt_mode = 1; is_ods = 1
      row_open_re = "<table:table-row(([[:space:]][^>]*)?|/)>"; row_close_re = "</table:table-row[[:space:]]*>"
      cell_open_re = "<table:table-cell(([[:space:]][^>]*)?|/)>"; cell_close_re = "</table:table-cell[[:space:]]*>"
    } else if (match(WBUF, /<(ss:)?Row(([[:space:]][^>]*)?|\/)>/)) {
      fmt_mode = 2; is_ods = 0
      row_open_re = "<(ss:)?Row(([[:space:]][^>]*)?|/)>"; row_close_re = "</(ss:)?Row[[:space:]]*>"
      cell_open_re = "<(ss:)?Cell(([[:space:]][^>]*)?|/)>"; cell_close_re = "</(ss:)?Cell[[:space:]]*>"
    } else {
      if (length(WBUF) > 128) { WBUF = substr(WBUF, length(WBUF) - 127) }
      next
    }
  }
  while (match(WBUF, row_open_re)) {
    rp = RSTART; rl = RLENGTH; rtag = substr(WBUF, rp, rl)
    if (substr(rtag, rl - 1, 2) == "/>") { WBUF = substr(WBUF, rp + rl); continue }
    af = substr(WBUF, rp + rl)
    if (!match(af, row_close_re)) { WBUF = substr(WBUF, rp); break }
    _nsm_parse_row(substr(af, 1, RSTART - 1))
    WBUF = substr(af, RSTART + RLENGTH)
  }
  if (!match(WBUF, row_open_re) && length(WBUF) > 128) { WBUF = substr(WBUF, length(WBUF) - 127) }
}
END {
  if (err_code != 0) { exit err_code }
  for (i = 1; i <= out_n; i++) { print OUT_ROW[i] }
}
'

readonly _NAOKO_TAB_AWK_BIBTEX='
function _nt_bib_clean(s) {
  gsub(/[{}]/, "", s)
  gsub("\\\\" SQ, "", s)
  gsub(/\\["`^~=.uvHcdb]/, "", s)
  gsub(/\\&/, "\\&", s)
  gsub(/[\t\r\n]+/, " ", s)
  gsub(/^[[:space:],"]+|[[:space:],"]+$/, "", s)
  return s
}
function _nt_bib_emit(    au_n, n_a, i, coa, lead, wtype, yr, cit, ven, ttl, id) {
  if (b_type == "" || b_type == "comment" || b_type == "preamble" || b_type == "string") {
    b_type = ""; cur_f = ""; return
  }
  yr = "0"
  if (match(b_year, /[12][0-9][0-9][0-9]/)) { yr = substr(b_year, RSTART, 4) }
  if ((yr + 0) >= 1900) {
    cit = (b_cits ~ /^[0-9]+$/) ? (b_cits + 0) : 0
    ven = (b_jour != "") ? b_jour : b_book
    wtype = (b_type == "phdthesis" || b_type == "mastersthesis") ? "thesis" : ((b_type ~ /inproceedings|conference/) ? "proceedings" : "article")
    n_a = split(b_auth, raw_a, /[[:space:]]+and[[:space:]]+/)
    coa = ""; lead = 0
    for (i = 1; i <= n_a; i++) {
      au_n = _nt_bib_clean(raw_a[i])
      if (au_n == "") { continue }
      coa = (coa == "") ? au_n : (coa "|" au_n)
      if (surname != "" && (i == 1 || i == n_a) && index(tolower(au_n), surname) > 0) { lead = 1 }
    }
    if (surname == "" && n_a == 1) { lead = 1 }
    rec_idx++
    id = (b_key != "") ? b_key : ("bib_" rec_idx)
    ttl = _nt_bib_clean(b_title)
    printf "%s\t%s\t%d\t%s\t%s\t%d\t0\t%s\t%s\n", id, yr, cit, wtype, _nt_bib_clean(ven), lead, ttl, coa
  }
  b_type = ""; cur_f = ""
}
BEGIN { SQ = sprintf("%c", 39); surname = tolower(ENVIRON["_NT_SURNAME"]); b_type = ""; rec_idx = 0 }
{
  sub(/\r$/, "", $0)
  if (match($0, /^[[:space:]]*@[A-Za-z]+[[:space:]]*\{/)) {
    _nt_bib_emit()
    hdr = substr($0, RSTART, RLENGTH)
    sub(/^[[:space:]]*@/, "", hdr); sub(/[[:space:]]*\{$/, "", hdr)
    b_type = tolower(hdr)
    rest = substr($0, RSTART + RLENGTH)
    sub(/,.*$/, "", rest); gsub(/[[:space:]]+/, "", rest)
    b_key = rest; b_year = ""; b_cits = "0"; b_jour = ""; b_book = ""; b_auth = ""; b_title = ""; cur_f = ""
    next
  }
  if (b_type == "") { next }
  if ($0 ~ /^[[:space:]]*\}[[:space:]]*$/) { _nt_bib_emit(); next }
  if (match($0, /^[[:space:]]*[A-Za-z0-9_-]+[[:space:]]*=/)) {
    fk = substr($0, RSTART, RLENGTH)
    fv = substr($0, RSTART + RLENGTH)
    sub(/^[[:space:]]*/, "", fk); sub(/[[:space:]]*=$/, "", fk)
    cur_f = tolower(fk)
  } else {
    fv = $0
  }
  val = _nt_bib_clean(fv)
  if (val == "") { next }
  if (cur_f == "year" || cur_f == "date") { b_year = b_year " " val }
  else if (cur_f == "journal" || cur_f == "journaltitle") { b_jour = (b_jour == "") ? val : (b_jour " " val) }
  else if (cur_f == "booktitle") { b_book = (b_book == "") ? val : (b_book " " val) }
  else if (cur_f == "author") { b_auth = (b_auth == "") ? val : (b_auth " " val) }
  else if (cur_f == "title") { b_title = (b_title == "") ? val : (b_title " " val) }
  else if (cur_f == "citations" || cur_f == "cited_by" || cur_f == "times-cited") { b_cits = val }
}
END { _nt_bib_emit() }
'

readonly _NAOKO_TAB_AWK_RIS='
function _nt_ris_emit(    yr, cit, lead, wtype) {
  if (!in_rec) { return }
  yr = "0"
  if (match(r_yr, /[12][0-9][0-9][0-9]/)) { yr = substr(r_yr, RSTART, 4) }
  if ((yr + 0) >= 1900) {
    cit = (r_cit ~ /^[0-9]+$/) ? (r_cit + 0) : 0
    wtype = (r_ty == "THES") ? "thesis" : ((r_ty == "CONF" || r_ty == "CPAPER") ? "proceedings" : "article")
    lead = 0
    if (surname != "" && n_au > 0) {
      if (index(tolower(au_list[1]), surname) > 0 || index(tolower(au_list[n_au]), surname) > 0) { lead = 1 }
    }
    rec_idx++
    printf "%s\t%s\t%d\t%s\t%s\t%d\t0\t%s\t%s\n",
      (r_id != "" ? r_id : "ris_" rec_idx), yr, cit, wtype, (r_jo != "" ? r_jo : r_t2), lead, r_ti, r_coa
  }
  in_rec = 0
}
BEGIN { surname = tolower(ENVIRON["_NT_SURNAME"]); in_rec = 0; rec_idx = 0 }
{
  sub(/\r$/, "", $0)
  if ($0 ~ /^TY[[:space:]]+-/) {
    _nt_ris_emit()
    in_rec = 1; r_ty = $0; sub(/^TY[[:space:]]+-[[:space:]]*/, "", r_ty)
    r_id = ""; r_yr = ""; r_cit = "0"; r_jo = ""; r_t2 = ""; r_ti = ""; r_coa = ""; n_au = 0; delete au_list
    next
  }
  if (!in_rec) { next }
  if ($0 ~ /^ER[[:space:]]+-/) { _nt_ris_emit(); next }
  if (match($0, /^[A-Z0-9][A-Z0-9][[:space:]]+-[[:space:]]*/)) {
    tag = substr($0, 1, 2); val = substr($0, RLENGTH + 1)
    gsub(/[\t\r\n]+/, " ", val); gsub(/^[[:space:]]+|[[:space:]]+$/, "", val)
    if (tag == "ID" || tag == "AN" || tag == "DO") { if (r_id == "") r_id = val }
    else if (tag == "PY" || tag == "Y1" || tag == "DA") { if (r_yr == "") r_yr = val }
    else if (tag == "JO" || tag == "JF" || tag == "JA") { if (r_jo == "") r_jo = val }
    else if (tag == "T2" || tag == "BT") { if (r_t2 == "") r_t2 = val }
    else if (tag == "TI" || tag == "T1") { if (r_ti == "") r_ti = val }
    else if (tag == "AU" || tag == "A1") { n_au++; au_list[n_au] = val; r_coa = (r_coa == "") ? val : (r_coa "|" val) }
    else if (tag == "N1" && match(val, /Cited By:[[:space:]]*[0-9]+/)) {
      cb = substr(val, RSTART, RLENGTH); sub(/^[^0-9]+/, "", cb); r_cit = cb
    }
  }
}
END { _nt_ris_emit() }
'

readonly _NAOKO_TAB_AWK_MAP_WORKS='
BEGIN { FS = "\t"; surname = tolower(ENVIRON["_NT_SURNAME"]); out_n = 0 }
NR == 1 {
  if (NF == 9 && $2 ~ /^[12][0-9][0-9][0-9]$/ && $3 ~ /^[0-9]+$/ && $6 ~ /^[01]$/) {
    c_id=1; c_yr=2; c_cit=3; c_typ=4; c_ven=5; c_ld=6; c_asjc=7; c_top=8; c_coa=9
  } else {
    for (i = 1; i <= NF; i++) {
      h = tolower($i); gsub(/[^a-z0-9]+/, "_", h); gsub(/^_+|_+$/, "", h)
      if (h ~ /^(work_id|id|eid|doi|ut)$/)                        { if (!c_id) c_id = i }
      else if (h ~ /^(pub_year|year|py|publication_year|issued)$/) { if (!c_yr) c_yr = i }
      else if (h ~ /^(citations|cited_by|cited_by_count|times_cited|tc|citation_count)$/) { if (!c_cit) c_cit = i }
      else if (h ~ /^(work_type|type|document_type|dt|pub_type)$/) { if (!c_typ) c_typ = i }
      else if (h ~ /^(venue_name|venue|journal|source_title|source|publication|so|container_title)$/) { if (!c_ven) c_ven = i }
      else if (h ~ /^(is_lead_author|lead_author|first_author)$/)  { if (!c_ld) c_ld = i }
      else if (h ~ /^(openalex_field_id|asjc|field_id)$/)          { if (!c_asjc) c_asjc = i }
      else if (h ~ /^(topic_label|topic|keywords|title|ti|subject)$/) { if (!c_top) c_top = i }
      else if (h ~ /^(coauthors_pipe|authors|author|au|coauthors)$/)  { if (!c_coa) c_coa = i }
    }
    next
  }
}
{
  yr_raw = (c_yr > 0 && c_yr <= NF) ? $c_yr : ""
  if (!match(yr_raw, /[12][0-9][0-9][0-9]/)) { next }
  yr = substr(yr_raw, RSTART, 4)
  cit_raw = (c_cit > 0 && c_cit <= NF) ? $c_cit : "0"
  gsub(/[^0-9]/, "", cit_raw)
  cit = (cit_raw != "") ? (cit_raw + 0) : 0
  out_n++
  id  = (c_id > 0 && c_id <= NF && $c_id != "") ? $c_id : ("w_" out_n)
  typ = (c_typ > 0 && c_typ <= NF && $c_typ != "") ? $c_typ : "article"
  ven = (c_ven > 0 && c_ven <= NF) ? $c_ven : ""
  asj = (c_asjc > 0 && c_asjc <= NF && $c_asjc ~ /^[0-9]+$/) ? ($c_asjc + 0) : 0
  top = (c_top > 0 && c_top <= NF) ? $c_top : ""
  coa = (c_coa > 0 && c_coa <= NF) ? $c_coa : ""
  gsub(/[;,][[:space:]]*/, "|", coa)
  ld = 0
  if (c_ld > 0 && c_ld <= NF && $c_ld ~ /^(1|true|TRUE|yes|YES)$/) {
    ld = 1
  } else if (surname != "" && coa != "") {
    na = split(coa, a_arr, "|")
    if (na > 0 && (index(tolower(a_arr[1]), surname) > 0 || index(tolower(a_arr[na]), surname) > 0)) { ld = 1 }
  }
  printf "%s\t%s\t%d\t%s\t%s\t%d\t%d\t%s\t%s\n", id, yr, cit, typ, ven, ld, asj, top, coa
}
'

# Anti-formula-injection spreadsheet exporter for EVALUATION_REPORT_TSV streams (csv|tsv|xml|json).
readonly _NAOKO_TAB_AWK_EXPORT='
function _nt_is_safe_num(s) {
  return (s ~ /^[+-]?([0-9]+([.][0-9]*)?|[.][0-9]+)([eE][+-]?[0-9][0-9]?[0-9]?)?$/) ? 1 : 0
}
function _nt_guard_formula(s,    c1) {
  if (s == "" || _nt_is_safe_num(s)) { return s }
  c1 = substr(s, 1, 1)
  if (c1 == "=" || c1 == "+" || c1 == "-" || c1 == "@" || c1 == "\t" || c1 == "\r") {
    return SQ s
  }
  return s
}
function _nt_csv_q(s,    v) {
  v = _nt_guard_formula(s)
  if (index(v, "\"") > 0 || index(v, ",") > 0 || index(v, "\n") > 0 || index(v, "\r") > 0) {
    gsub(/"/, "\"\"", v)
    return "\"" v "\""
  }
  return v
}
function _nt_xml_esc(s,    i, n, c, out) {
  n = length(s); out = ""
  for (i = 1; i <= n; i++) {
    c = substr(s, i, 1)
    if (c == "&")      { out = out "&amp;" }
    else if (c == "<") { out = out "&lt;" }
    else if (c == ">") { out = out "&gt;" }
    else if (c == "\""){ out = out "&quot;" }
    else if (c == SQ)  { out = out "&apos;" }
    else               { out = out c }
  }
  return out
}
function _nt_json_q(s,    i, n, c, out) {
  n = length(s); out = ""
  for (i = 1; i <= n; i++) {
    c = substr(s, i, 1)
    if (c == "\\")       { out = out "\\\\" }
    else if (c == "\"")   { out = out "\\\"" }
    else if (c == "\t")   { out = out "\\t" }
    else if (c == "\r")   { out = out "\\r" }
    else if (c == "\n")   { out = out "\\n" }
    else if (c == "\b")   { out = out "\\b" }
    else if (c == "\f")   { out = out "\\f" }
    else if (c in _nt_ctl) { out = out sprintf("\\u%04x", _nt_ctl[c]) }
    else                   { out = out c }
  }
  return "\"" out "\""
}
function _nt_commit_rec() {
  if (cur_cid == "") { return }
  rec_n++
  R_CID[rec_n] = cur_cid; R_NAME[rec_n] = cur_name; R_ORC[rec_n] = cur_orc; R_AFF[rec_n] = cur_aff
  R_FC[rec_n]  = cur_fc;  R_FN[rec_n]   = cur_fn;   R_NP[rec_n]  = cur_np;  R_CIT[rec_n] = cur_cit
  R_HN[rec_n]  = cur_hn;  R_GN[rec_n]   = cur_gn;   R_YN[rec_n]  = cur_yn;  R_MN[rec_n]  = cur_mn
  R_HOR[rec_n] = cur_hor; R_HF[rec_n]   = cur_hf;   R_HSD[rec_n] = cur_hsd
  R_HP10[rec_n]= cur_hp10;R_HP90[rec_n] = cur_hp90; R_CF[rec_n]  = cur_cf;  R_NF[rec_n]  = cur_nf
  R_WFN[rec_n] = cur_wfn; R_WFF[rec_n]  = cur_wff;  R_PRN[rec_n] = cur_prn; R_PRF[rec_n] = cur_prf
  R_IQM[rec_n] = cur_iqm; R_IQS[rec_n]  = cur_iqs;  R_IQP[rec_n] = cur_iqp; R_EXZ[rec_n] = cur_exz
  cur_cid = ""
}
BEGIN {
  SQ = sprintf("%c", 39); FS = "\t"; fmt = ENVIRON["_NT_FMT"]; rec_n = 0; cur_cid = ""
  for (i = 1; i <= 31; i++) { _nt_ctl[sprintf("%c", i)] = i }
}
$1 == "=== BEGIN_REPORT" { _nt_commit_rec(); next }
$1 == "=== END_REPORT"   { _nt_commit_rec(); next }
$1 == "CANDIDATE" { _nt_commit_rec(); cur_cid = $2; cur_name = $3; cur_orc = $4; cur_aff = $5; next }
$1 == "FIELD"     { cur_fc = $2; cur_fn = $4; next }
$1 == "BASELINE"  { cur_np = $3; cur_cit = $4; cur_hn = $5; cur_gn = $6; cur_yn = $8; cur_mn = $10; next }
$1 == "PROJECTION"{ cur_hor = $2; cur_cf = $16; cur_nf = $20; cur_hf = $26; cur_hsd = $27; cur_hp10 = $29; cur_hp90 = $31; next }
$1 == "GAUSSIANS" { cur_wfn = $3; cur_wff = $8; cur_prn = $12; cur_prf = $16; next }
$1 == "PSYCHOMETRICS" { cur_iqm = $6; cur_iqs = $7; cur_iqp = $8; cur_exz = $13; next }
END {
  _nt_commit_rec()
  hdr_csv = "candidate_id,full_name,orcid,affiliation,field_code,field_name,papers_now,citations_now,h_now,g_now,career_yrs,m_now,horizon_yrs,h_proj_mean,h_proj_sd,h_proj_p10,h_proj_p90,citations_proj_mean,papers_proj_mean,field_pct_now,field_pct_fut,peer_pct_now,peer_pct_fut,synthetic_iq_mean,synthetic_iq_sd,synthetic_iq_pop_pct,shockley_exec_z"
  nh = split(hdr_csv, H, ",")
  if (fmt == "csv" || fmt == "tsv") {
    sep = (fmt == "csv") ? "," : "\t"
    hline = H[1]; for (j = 2; j <= nh; j++) { hline = hline sep H[j] }
    print hline
    for (i = 1; i <= rec_n; i++) {
      V[1]=R_CID[i]; V[2]=R_NAME[i]; V[3]=R_ORC[i]; V[4]=R_AFF[i]; V[5]=R_FC[i]; V[6]=R_FN[i]
      V[7]=R_NP[i]; V[8]=R_CIT[i]; V[9]=R_HN[i]; V[10]=R_GN[i]; V[11]=R_YN[i]; V[12]=R_MN[i]
      V[13]=R_HOR[i]; V[14]=R_HF[i]; V[15]=R_HSD[i]; V[16]=R_HP10[i]; V[17]=R_HP90[i]
      V[18]=R_CF[i]; V[19]=R_NF[i]; V[20]=R_WFN[i]; V[21]=R_WFF[i]; V[22]=R_PRN[i]; V[23]=R_PRF[i]
      V[24]=R_IQM[i]; V[25]=R_IQS[i]; V[26]=R_IQP[i]; V[27]=R_EXZ[i]
      line = (fmt == "csv") ? _nt_csv_q(V[1]) : _nt_guard_formula(V[1])
      for (j = 2; j <= nh; j++) {
        cell = (fmt == "csv") ? _nt_csv_q(V[j]) : _nt_guard_formula(V[j])
        line = line sep cell
      }
      print line
    }
  } else if (fmt == "xml") {
    print "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
    print "<Workbook xmlns=\"urn:schemas-microsoft-com:office:spreadsheet\" xmlns:ss=\"urn:schemas-microsoft-com:office:spreadsheet\">"
    print "  <Worksheet ss:Name=\"naoko_projections\"><Table>"
    printf "    <Row>"
    for (j = 1; j <= nh; j++) { printf "<Cell><Data ss:Type=\"String\">%s</Data></Cell>", H[j] }
    print "</Row>"
    for (i = 1; i <= rec_n; i++) {
      V[1]=R_CID[i]; V[2]=R_NAME[i]; V[3]=R_ORC[i]; V[4]=R_AFF[i]; V[5]=R_FC[i]; V[6]=R_FN[i]
      V[7]=R_NP[i]; V[8]=R_CIT[i]; V[9]=R_HN[i]; V[10]=R_GN[i]; V[11]=R_YN[i]; V[12]=R_MN[i]
      V[13]=R_HOR[i]; V[14]=R_HF[i]; V[15]=R_HSD[i]; V[16]=R_HP10[i]; V[17]=R_HP90[i]
      V[18]=R_CF[i]; V[19]=R_NF[i]; V[20]=R_WFN[i]; V[21]=R_WFF[i]; V[22]=R_PRN[i]; V[23]=R_PRF[i]
      V[24]=R_IQM[i]; V[25]=R_IQS[i]; V[26]=R_IQP[i]; V[27]=R_EXZ[i]
      printf "    <Row>"
      for (j = 1; j <= nh; j++) {
        if (j >= 7 && _nt_is_safe_num(V[j])) {
          printf "<Cell><Data ss:Type=\"Number\">%s</Data></Cell>", V[j]
        } else {
          printf "<Cell><Data ss:Type=\"String\">%s</Data></Cell>", _nt_xml_esc(_nt_guard_formula(V[j]))
        }
      }
      print "</Row>"
    }
    print "  </Table></Worksheet></Workbook>"
  } else if (fmt == "json") {
    printf "{\"count\":%d,\"candidates\":[", rec_n
    for (i = 1; i <= rec_n; i++) {
      if (i > 1) { printf "," }
      printf "{\"candidate_id\":%s,\"full_name\":%s,\"orcid\":%s,\"affiliation\":%s,\"field_code\":%s,\"field_name\":%s,\"papers_now\":%s,\"citations_now\":%s,\"h_now\":%s,\"g_now\":%s,\"career_yrs\":%s,\"m_now\":%s,\"horizon_yrs\":%s,\"h_proj_mean\":%s,\"h_proj_sd\":%s,\"h_proj_p10\":%s,\"h_proj_p90\":%s,\"citations_proj_mean\":%s,\"papers_proj_mean\":%s,\"field_pct_now\":%s,\"field_pct_fut\":%s,\"peer_pct_now\":%s,\"peer_pct_fut\":%s,\"synthetic_iq\":{\"mean\":%s,\"sd\":%s,\"pop_pct\":%s},\"shockley_exec_z\":%s}",
        _nt_json_q(R_CID[i]), _nt_json_q(R_NAME[i]), _nt_json_q(R_ORC[i]), _nt_json_q(R_AFF[i]),
        _nt_json_q(R_FC[i]), _nt_json_q(R_FN[i]),
        R_NP[i]+0, R_CIT[i]+0, R_HN[i]+0, R_GN[i]+0, R_YN[i]+0, R_MN[i]+0,
        R_HOR[i]+0, R_HF[i]+0, R_HSD[i]+0, R_HP10[i]+0, R_HP90[i]+0,
        R_CF[i]+0, R_NF[i]+0, R_WFN[i]+0, R_WFF[i]+0, R_PRN[i]+0, R_PRF[i]+0,
        R_IQM[i]+0, R_IQS[i]+0, R_IQP[i]+0, R_EXZ[i]+0
    }
    print "]}"
  } else { exit 3 }
}
'

naoko_tab_read_clean() {
  local fpath="${1:-}" max_b="${2:-${NAOKO_TAB_MAX_BYTES}}" max_ln="${3:-0}"
  LC_ALL=C od -An -v -tx1 < "${fpath}" 2>/dev/null \
    | LC_ALL=C awk -v cap="${max_b}" -v mln="${max_ln}" '
      BEGIN { for (i = 1; i <= 255; i++) m[sprintf("%02x", i)] = sprintf("%c", i) }
      {
        h = tolower($0); gsub(/[[:space:]]/, "", h); tot += length(h)
        if (tot > (cap + 0) * 2) exit 0
        for (k = 1; k < length(h); k += 2) {
          x = substr(h, k, 2)
          if (x == "00") continue
          if (x in m) {
            out = out m[x]
            if (x == "0a" && mln > 0) {
              ln++
              if (ln >= mln) { printf "%s", out; out = ""; exit 0 }
            }
            if (length(out) >= 4096) { printf "%s", out; out = "" }
          }
        }
      }
      END { if (out != "") printf "%s", out }'
}

naoko_tab_check_file_bounds() {
  local fpath="${1:-}"
  local max_b="${2:-${NAOKO_TAB_MAX_BYTES}}"
  case "${fpath}" in
    ''|*..*|*[[:cntrl:]]*) printf 'ERR\tEACCES\tunsafe_tabular_path\n' >&2; return 1 ;;
  esac
  [[ -f "${fpath}" && -r "${fpath}" && ! -L "${fpath}" ]] || {
    printf 'ERR\tENOENT\tunreadable_or_symlink_tabular_file\n' >&2
    return 1
  }
  local fsize=""
  fsize="$(LC_ALL=C od -An -v -tx1 < "${fpath}" 2>/dev/null | LC_ALL=C awk -v cap="${max_b}" '
    { gsub(/[[:space:]]/, ""); n += length($0); if (n > (cap + 0) * 2) exit 0 }
    END { printf "%.0f\n", (n - (n % 2)) / 2 }')"
  if [[ "${fsize}" -gt "${max_b}" ]]; then
    printf 'ERR\tE2BIG\ttabular_file_exceeds_%d_bytes\n' "${max_b}" >&2
    return 1
  fi
  return 0
}

naoko_tab_detect_format() {
  local fpath="${1:-}"
  naoko_tab_check_file_bounds "${fpath}" || return 1
  local ext="${fpath##*.}"
  ext="$(naoko_core_tolower "${ext}")"
  local magic_hex=""
  if command -v od >/dev/null 2>&1; then
    magic_hex="$(LC_ALL=C od -An -v -tx1 -N4 < "${fpath}" 2>/dev/null || true)"
    magic_hex="${magic_hex//[[:space:]]/}"
    magic_hex="$(naoko_core_tolower "${magic_hex}")"
  fi
  if [[ "${magic_hex}" == "504b0304" || "${magic_hex}" == "504b0506" ]]; then
    if [[ "${ext}" == "ods" ]]; then printf 'ods\n'; else printf 'xlsx\n'; fi
    return 0
  fi
  case "${ext}" in
    csv) printf 'csv\n'; return 0 ;;
    tsv|tab) printf 'tsv\n'; return 0 ;;
    xml) printf 'xml\n'; return 0 ;;
    bib|bibtex) printf 'bibtex\n'; return 0 ;;
    ris) printf 'ris\n'; return 0 ;;
  esac
  local head_sample=""
  head_sample="$(naoko_tab_read_clean "${fpath}" 4096 5 || true)"
  case "${head_sample}" in
    *'<?xml'*|*'<Workbook'*|*'<table:table'*) printf 'xml\n' ;;
    *'@article'*|*'@ARTICLE'*|*'@inproceedings'*) printf 'bibtex\n' ;;
    *'TY  -'*) printf 'ris\n' ;;
    *$'\t'*) printf 'tsv\n' ;;
    *) printf 'csv\n' ;;
  esac
}

naoko_tab_safe_unzip_member() {
  local archive="${1:-}" member="${2:-}" allow_missing="${3:-0}"
  naoko_tab_check_file_bounds "${archive}" || return 1
  if [[ -z "${_NAOKO_COMPRESS_SH_LOADED:-}" ]]; then
    printf 'ERR\tESTATE\tlib_compress_sh_not_loaded\n' >&2
    return 1
  fi
  naoko_compress_unzip_member "${archive}" "${member}" "${allow_missing}" \
    "${NAOKO_TAB_MAX_BYTES}" "${NAOKO_TAB_MAX_UNZIP_BYTES}"
}

naoko_tab_parse_dsv() {
  local fpath="${1:-}"
  local delim="${2:-,}"
  naoko_tab_check_file_bounds "${fpath}" || return 1
  naoko_tab_read_clean "${fpath}" "${NAOKO_TAB_MAX_BYTES}" 0 \
    | _NT_DELIM="${delim}" LC_ALL=C awk \
      -v max_bytes="${NAOKO_TAB_MAX_BYTES}" \
      -v max_rows="${NAOKO_TAB_MAX_ROWS}" \
      -v max_cols="${NAOKO_TAB_MAX_COLS}" \
      "${_NAOKO_TAB_AWK_DSV}" || {
    printf 'ERR\tETAB\tdsv_parse_failed\n' >&2
    return 1
  }
}

naoko_tab_parse_xml_stream() {
  LC_ALL=C awk \
    -v max_bytes="${NAOKO_TAB_MAX_UNZIP_BYTES}" \
    -v max_rows="${NAOKO_TAB_MAX_ROWS}" \
    -v max_cols="${NAOKO_TAB_MAX_COLS}" \
    -v max_rep="${NAOKO_TAB_MAX_COL_REPEAT}" \
    "${_NAOKO_TAB_AWK_XML_HELPERS}${_NAOKO_TAB_AWK_SPREADSHEETML}" || {
    printf 'ERR\tEXML\txml_sheet_parse_or_xxe_rejected\n' >&2
    return 1
  }
}

naoko_tab_parse_xml_sheet() {
  local fpath="${1:-}"
  naoko_tab_check_file_bounds "${fpath}" || return 1
  naoko_tab_read_clean "${fpath}" "${NAOKO_TAB_MAX_UNZIP_BYTES}" 0 | naoko_tab_parse_xml_stream
}

naoko_tab_parse_xlsx() {
  local fpath="${1:-}" ss_xml="" sh_xml="" has_ss=0 sent="===NAOKO_XLSX_SHEET==="
  naoko_tab_check_file_bounds "${fpath}" || return 1
  ss_xml="$(naoko_tab_safe_unzip_member "${fpath}" "xl/sharedStrings.xml" 1)" || return 1
  sh_xml="$(naoko_tab_safe_unzip_member "${fpath}" "xl/worksheets/sheet1.xml" 0)" || return 1
  [[ -n "${sh_xml}" ]] || { printf 'ERR\tEXML\tempty_xlsx_sheet1\n' >&2; return 1; }
  if [[ -n "${ss_xml}" ]]; then
    has_ss=1
    while [[ "${ss_xml}" == *"${sent}"* ]]; do sent="${sent}_X"; done
  fi
  { [[ "${has_ss}" -eq 0 ]] || printf '%s\n%s\n' "${ss_xml}" "${sent}"; printf '%s\n' "${sh_xml}"; } \
    | _NT_SENT="${sent}" LC_ALL=C awk -v has_ss="${has_ss}" -v max_bytes="${NAOKO_TAB_MAX_UNZIP_BYTES}" \
    -v max_rows="${NAOKO_TAB_MAX_ROWS}" -v max_cols="${NAOKO_TAB_MAX_COLS}" \
    "${_NAOKO_TAB_AWK_XML_HELPERS}${_NAOKO_TAB_AWK_XLSX}" || {
    printf 'ERR\tEXML\txlsx_parse_or_xxe_rejected\n' >&2; return 1
  }
}

naoko_tab_parse_ods() {
  local fpath="${1:-}" ods_xml=""
  naoko_tab_check_file_bounds "${fpath}" || return 1
  ods_xml="$(naoko_tab_safe_unzip_member "${fpath}" "content.xml" 0)" || return 1
  [[ -n "${ods_xml}" ]] || { printf 'ERR\tEXML\tempty_ods_content\n' >&2; return 1; }
  printf '%s\n' "${ods_xml}" | naoko_tab_parse_xml_stream
}

naoko_tab_ingest_works() {
  local fpath="${1:-}"
  local author_surname="${2:-}"
  local tmp_dir="${3:-}"
  local fmt="" raw_tsv=""
  fmt="$(naoko_tab_detect_format "${fpath}")" || return 1
  case "${fmt}" in
    bibtex)
      naoko_tab_check_file_bounds "${fpath}" || return 1
      naoko_tab_read_clean "${fpath}" "${NAOKO_TAB_MAX_BYTES}" 0 \
        | _NT_SURNAME="${author_surname}" LC_ALL=C awk "${_NAOKO_TAB_AWK_BIBTEX}"
      return $?
      ;;
    ris)
      naoko_tab_check_file_bounds "${fpath}" || return 1
      naoko_tab_read_clean "${fpath}" "${NAOKO_TAB_MAX_BYTES}" 0 \
        | _NT_SURNAME="${author_surname}" LC_ALL=C awk "${_NAOKO_TAB_AWK_RIS}"
      return $?
      ;;
    csv)  raw_tsv="$(naoko_tab_parse_dsv "${fpath}" ",")" || return 1 ;;
    tsv)  raw_tsv="$(naoko_tab_parse_dsv "${fpath}" $'\t')" || return 1 ;;
    xml)  raw_tsv="$(naoko_tab_parse_xml_sheet "${fpath}")" || return 1 ;;
    xlsx) raw_tsv="$(naoko_tab_parse_xlsx "${fpath}" "${tmp_dir}")" || return 1 ;;
    ods)  raw_tsv="$(naoko_tab_parse_ods "${fpath}" "${tmp_dir}")" || return 1 ;;
    *)    printf 'ERR\tEINVAL\tunsupported_format:%s\n' "${fmt}" >&2; return 1 ;;
  esac
  [[ -n "${raw_tsv}" ]] || return 0
  printf '%s\n' "${raw_tsv}" | _NT_SURNAME="${author_surname}" LC_ALL=C awk "${_NAOKO_TAB_AWK_MAP_WORKS}"
}

naoko_tab_sanitize_cell() {
  local cell="${1:-}"
  _NT_CELL="${cell}" LC_ALL=C awk 'BEGIN {
    sq = sprintf("%c", 39); s = ENVIRON["_NT_CELL"]
    if (s != "" && s !~ /^[+-]?([0-9]+([.][0-9]*)?|[.][0-9]+)([eE][+-]?[0-9][0-9]?[0-9]?)?$/) {
      c1 = substr(s, 1, 1)
      if (c1 == "=" || c1 == "+" || c1 == "-" || c1 == "@" || c1 == "\t" || c1 == "\r") { s = sq s }
    }
    printf "%s", s
  }' </dev/null
}

naoko_tab_export_reports() {
  local fmt="${1:-csv}"
  case "${fmt}" in
    csv|tsv|xml|json) ;;
    *) printf 'ERR\tEINVAL\tunsupported_export_format:%s\n' "${fmt}" >&2; return 1 ;;
  esac
  _NT_FMT="${fmt}" LC_ALL=C awk "${_NAOKO_TAB_AWK_EXPORT}"
}
