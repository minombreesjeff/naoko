#!/usr/bin/env bash
# src/lib/core.sh - Cross-OS platform primitives, ISO-7064 validators, I/O, adapters & renderer
# Keep only function and readonly constant definitions here (zero top-level execution).

[[ -n "${_NAOKO_CORE_SH_LOADED:-}" ]] && return 0
readonly _NAOKO_CORE_SH_LOADED=1

readonly NAOKO_VERSION="2.0.0"
readonly NAOKO_EXIT_OK=0
readonly NAOKO_EXIT_RUNTIME=1
readonly NAOKO_EXIT_USAGE=2
readonly NAOKO_DISC_NO_MATCH=3
readonly NAOKO_CORE_MAX_WRITE_BYTES=16777216

readonly _NAOKO_CORE_AWK_UNESC='
function _nc_unesc(s,    out, p, n, c, n2) {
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
'

# OpenAlex /authors flattened TSV -> 10-col candidate stub TSV:
# 1:author_id 2:full_name 3:orcid 4:affiliation 5:country 6:works_count 7:cited_by 8:h_index 9:asjc_id 10:topic
readonly _NAOKO_CORE_AWK_OA_AUTHORS='
function _nc_clean_id(u) {
  sub("^https?://openalex\\.org/", "", u)
  sub("^https?://orcid\\.org/", "", u)
  return u
}
function _nc_reg_idx(k,    j) {
  if (!(k in seen_i)) {
    seen_i[k] = 1; n_rows++; j = n_rows
    while (j > 1 && ord[j - 1] > k) { ord[j] = ord[j - 1]; j-- }
    ord[j] = k
  }
}
BEGIN { FS = "\t"; n_rows = 0 }
NF >= 3 {
  p = $1; v = ($2 == "null") ? "" : substr($0, length($1) + length($2) + 3)
  v = _nc_unesc(v)
  idx = -1; subp = ""
  if (substr(p, 1, 9) == ".results[") {
    rest = substr(p, 10); rb = index(rest, "]")
    idx_s = (rb > 1) ? substr(rest, 1, rb - 1) : ""
    if (idx_s ~ /^[0-9]+$/ && length(idx_s) <= 5) { idx = idx_s + 0; subp = substr(rest, rb + 2) }
  } else if (substr(p, 1, 1) == ".") {
    idx = 0; subp = substr(p, 2)
  }
  if (idx < 0) { next }
  if (subp == "id" && v != "") { A_ID[idx] = _nc_clean_id(v); _nc_reg_idx(idx) }
  else if (subp == "display_name") { A_NM[idx] = v }
  else if (subp == "orcid") { A_OR[idx] = _nc_clean_id(v) }
  else if (subp == "last_known_institutions[0].display_name" || (subp == "affiliations[0].institution.display_name" && A_AF[idx] == "")) { A_AF[idx] = v }
  else if (subp == "last_known_institutions[0].country_code" || (subp == "affiliations[0].institution.country_code" && A_CC[idx] == "")) { A_CC[idx] = v }
  else if (subp == "works_count") { A_WC[idx] = v + 0 }
  else if (subp == "cited_by_count") { A_CB[idx] = v + 0 }
  else if (subp == "summary_stats.h_index") { A_HI[idx] = v + 0 }
  else if (subp == "topics[0].field.id") {
    sub("^https?://openalex\\.org/fields/", "", v); A_FD[idx] = (v ~ /^[0-9]+$/) ? (v + 0) : 0
  }
  else if (subp == "topics[0].display_name") { A_TP[idx] = v }
}
END {
  for (r = 1; r <= n_rows; r++) {
    i = ord[r]
    if (A_ID[i] == "") { continue }
    printf "%s\t%s\t%s\t%s\t%s\t%d\t%d\t%d\t%d\t%s\n",
      A_ID[i], (A_NM[i] != "" ? A_NM[i] : "unknown"),
      (A_OR[i] != "" ? A_OR[i] : "unknown"), (A_AF[i] != "" ? A_AF[i] : "unknown"),
      (A_CC[i] != "" ? A_CC[i] : "unknown"), A_WC[i] + 0, A_CB[i] + 0, A_HI[i] + 0,
      A_FD[i] + 0, (A_TP[i] != "" ? A_TP[i] : "general")
  }
}
'

# OpenAlex /works flattened TSV -> canonical 9-col WORKS_TSV for lib/models.sh
readonly _NAOKO_CORE_AWK_OA_WORKS='
function _nc_reg_idx(k,    j) {
  if (!(k in seen_i)) {
    seen_i[k] = 1; n_rows++; j = n_rows
    while (j > 1 && ord[j - 1] > k) { ord[j] = ord[j - 1]; j-- }
    ord[j] = k
  }
}
BEGIN {
  FS = "\t"; tid = toupper(ENVIRON["_NC_AID"]); sub("^HTTPS?://OPENALEX\\.ORG/", "", tid)
  emeta = (ENVIRON["_NC_EMIT_META"] == "1") ? 1 : 0; n_rows = 0; meta_cnt = 0
}
NF >= 3 {
  p = $1; v = ($2 == "null") ? "" : substr($0, length($1) + length($2) + 3)
  v = _nc_unesc(v)
  if (p == ".meta.count") { meta_cnt = (v ~ /^[0-9]+$/) ? (v + 0) : 0; next }
  if (substr(p, 1, 9) != ".results[") { next }
  rest = substr(p, 10); rb = index(rest, "]")
  if (rb <= 1) { next }
  idx_s = substr(rest, 1, rb - 1)
  if (idx_s !~ /^[0-9]+$/ || length(idx_s) > 4) { next }
  idx = idx_s + 0; subp = substr(rest, rb + 2)
  _nc_reg_idx(idx)
  if (subp == "id") { sub("^https?://openalex\\.org/", "", v); W_ID[idx] = v }
  else if (subp == "publication_year") { W_YR[idx] = v + 0 }
  else if (subp == "cited_by_count") { W_CT[idx] = v + 0 }
  else if (subp == "type") { W_TY[idx] = v }
  else if (subp == "primary_location.source.display_name" || (subp == "host_venue.display_name" && W_VN[idx] == "")) { W_VN[idx] = v }
  else if (subp == "primary_topic.field.id" || (subp == "topics[0].field.id" && W_FD[idx] == "")) {
    sub("^https?://openalex\\.org/fields/", "", v); W_FD[idx] = (v ~ /^[0-9]+$/) ? (v + 0) : 0
  }
  else if (subp == "primary_topic.display_name") { W_TP1[idx] = v }
  else if (subp == "primary_topic.subfield.display_name") { W_TP2[idx] = v }
  else if (substr(subp, 1, 12) == "authorships[") {
    arest = substr(subp, 13); arb = index(arest, "]")
    ak_s = (arb > 1) ? substr(arest, 1, arb - 1) : ""
    if (ak_s ~ /^[0-9]+$/ && length(ak_s) <= 4) {
      ak = ak_s + 0; asub = substr(arest, arb + 2)
      if (ak > W_AMAX[idx]) { W_AMAX[idx] = ak }
      if (asub == "author.id") {
        sub("^https?://openalex\\.org/", "", v); AU_ID[idx SUBSEP ak] = toupper(v)
      } else if (asub == "author_position") {
        AU_POS[idx SUBSEP ak] = tolower(v)
      } else if (asub == "author.display_name") {
        AU_NM[idx SUBSEP ak] = v
      }
    }
  }
}
END {
  if (emeta) {
    raw_cnt = n_rows
    min_c = (n_rows > 0) ? (W_CT[ord[1]] + 0) : 0
    for (r = 2; r <= n_rows; r++) {
      i = ord[r]
      if ((W_CT[i] + 0) < min_c) { min_c = W_CT[i] + 0 }
    }
    printf "#META\t%d\t%d\t%d\n", raw_cnt, meta_cnt, min_c
  }
  for (r = 1; r <= n_rows; r++) {
    i = ord[r]
    if (W_ID[i] == "" || W_YR[i] < 1900) { continue }
    lead = 0; coa = ""; n_coa = 0
    for (k = 0; k <= W_AMAX[i] + 0; k++) {
      aid = AU_ID[i SUBSEP k]; apos = AU_POS[i SUBSEP k]; anm = AU_NM[i SUBSEP k]
      if (tid != "" && aid == tid && (apos == "first" || apos == "last")) { lead = 1 }
      if (anm != "" && n_coa < 12) {
        gsub(/\|/, " ", anm)
        coa = (coa == "") ? anm : (coa "|" anm); n_coa++
      }
    }
    top = W_TP1[i]
    if (W_TP2[i] != "") { top = (top != "") ? (top " " W_TP2[i]) : W_TP2[i] }
    printf "%s\t%d\t%d\t%s\t%s\t%d\t%d\t%s\t%s\n",
      W_ID[i], W_YR[i], W_CT[i] + 0, (W_TY[i] != "" ? W_TY[i] : "article"),
      W_VN[i], lead, W_FD[i] + 0, top, coa
  }
}
'

# Semantic Scholar fallback normalizers (author search -> 10-col stubs; papers -> 9-col WORKS_TSV).
readonly _NAOKO_CORE_AWK_S2_AUTHORS='
function _nc_reg_idx(k,    j) {
  if (!(k in seen_i)) {
    seen_i[k] = 1; n_rows++; j = n_rows
    while (j > 1 && ord[j - 1] > k) { ord[j] = ord[j - 1]; j-- }
    ord[j] = k
  }
}
BEGIN { FS = "\t"; n_rows = 0 }
NF >= 3 {
  p = $1; v = ($2 == "null") ? "" : substr($0, length($1) + length($2) + 3)
  v = _nc_unesc(v)
  if (substr(p, 1, 6) != ".data[") { next }
  rest = substr(p, 7); rb = index(rest, "]")
  if (rb <= 1) { next }
  idx_s = substr(rest, 1, rb - 1)
  if (idx_s !~ /^[0-9]+$/ || length(idx_s) > 5) { next }
  idx = idx_s + 0; subp = substr(rest, rb + 2)
  _nc_reg_idx(idx)
  if (subp == "authorId") { A_ID[idx] = "S2:" v }
  else if (subp == "name") { A_NM[idx] = v }
  else if (subp == "externalIds.ORCID") { A_OR[idx] = v }
  else if (subp == "affiliations[0]") { A_AF[idx] = v }
  else if (subp == "paperCount") { A_WC[idx] = v + 0 }
  else if (subp == "citationCount") { A_CB[idx] = v + 0 }
  else if (subp == "hIndex") { A_HI[idx] = v + 0 }
}
END {
  for (r = 1; r <= n_rows; r++) {
    i = ord[r]
    if (A_ID[i] == "") { continue }
    printf "%s\t%s\t%s\t%s\tunknown\t%d\t%d\t%d\t0\tgeneral\n",
      A_ID[i], (A_NM[i] != "" ? A_NM[i] : "unknown"),
      (A_OR[i] != "" ? A_OR[i] : "unknown"), (A_AF[i] != "" ? A_AF[i] : "unknown"),
      A_WC[i] + 0, A_CB[i] + 0, A_HI[i] + 0
  }
}
'

readonly _NAOKO_CORE_AWK_S2_PAPERS='
function _nc_reg_idx(k,    j) {
  if (!(k in seen_i)) {
    seen_i[k] = 1; n_rows++; j = n_rows
    while (j > 1 && ord[j - 1] > k) { ord[j] = ord[j - 1]; j-- }
    ord[j] = k
  }
}
BEGIN {
  FS = "\t"; tid = ENVIRON["_NC_AID"]; sub(/^S2:/, "", tid)
  emeta = (ENVIRON["_NC_EMIT_META"] == "1") ? 1 : 0
  pg = (ENVIRON["_NC_PG"] ~ /^[0-9]+$/) ? (ENVIRON["_NC_PG"] + 0) : 1
  n_rows = 0
}
NF >= 3 {
  p = $1; v = ($2 == "null") ? "" : substr($0, length($1) + length($2) + 3)
  v = _nc_unesc(v)
  if (substr(p, 1, 6) != ".data[") { next }
  rest = substr(p, 7); rb = index(rest, "]")
  if (rb <= 1) { next }
  idx_s = substr(rest, 1, rb - 1)
  if (idx_s !~ /^[0-9]+$/ || length(idx_s) > 4) { next }
  idx = idx_s + 0; subp = substr(rest, rb + 2)
  _nc_reg_idx(idx)
  if (subp == "paperId") { W_ID[idx] = v }
  else if (subp == "year") { W_YR[idx] = v + 0 }
  else if (subp == "citationCount") { W_CT[idx] = v + 0 }
  else if (subp == "venue") { W_VN[idx] = v }
  else if (subp == "title") { W_TI[idx] = v }
  else if (subp == "publicationTypes[0]") { W_TY[idx] = tolower(v) }
  else if (substr(subp, 1, 8) == "authors[") {
    arest = substr(subp, 9); arb = index(arest, "]")
    ak_s = (arb > 1) ? substr(arest, 1, arb - 1) : ""
    if (ak_s ~ /^[0-9]+$/ && length(ak_s) <= 4) {
      ak = ak_s + 0; asub = substr(arest, arb + 2)
      if (ak > W_AMAX[idx]) { W_AMAX[idx] = ak }
      if (asub == "authorId") { AU_ID[idx SUBSEP ak] = v }
      else if (asub == "name") { AU_NM[idx SUBSEP ak] = v }
    }
  }
}
END {
  if (emeta) { printf "#META\t%d\n", n_rows }
  for (r = 1; r <= n_rows; r++) {
    i = ord[r]
    if (W_YR[i] < 1900) { continue }
    amax = W_AMAX[i] + 0; lead = 0; coa = ""
    for (k = 0; k <= amax; k++) {
      if (tid != "" && AU_ID[i SUBSEP k] == tid && (k == 0 || k == amax)) { lead = 1 }
      anm = AU_NM[i SUBSEP k]
      if (anm != "" && k < 12) { gsub(/\|/, " ", anm); coa = (coa == "") ? anm : (coa "|" anm) }
    }
    printf "%s\t%d\t%d\t%s\t%s\t%d\t0\t%s\t%s\n",
      (W_ID[i] != "" ? W_ID[i] : ("s2_p" pg "_" i)), W_YR[i], W_CT[i] + 0,
      (W_TY[i] != "" ? W_TY[i] : "article"), W_VN[i], lead, W_TI[i], coa
  }
}
'

# Literal prompt placeholder interpolator (ENVIRON-bound, zero eval/regex backreference expansion).
readonly _NAOKO_CORE_AWK_INTERPOLATE='
function _r(s, k, v,    p) {
  while ((p = index(s, k)) > 0) {
    s = substr(s, 1, p - 1) v substr(s, p + length(k))
  }
  return s
}
BEGIN {
  t = ENVIRON["_NC_TXT"]
  or_v = ENVIRON["_NC_OR"]; af_v = ENVIRON["_NC_AF"]; fl_v = ENVIRON["_NC_FL"]
  or_c = (or_v != "" && or_v != "unknown") ? ("\"" or_v "\"") : ""
  af_c = (af_v != "" && af_v != "unknown") ? ("\"" af_v "\"") : ""
  fl_c = (fl_v != "" && fl_v != "unknown" && fl_v != "auto") ? ("\"" fl_v "\"") : ""
  t = _r(t, "{subject_name}", ENVIRON["_NC_SN"])
  t = _r(t, "{max_candidates}", ENVIRON["_NC_MC"])
  t = _r(t, "{orcid_hint}", or_v)
  t = _r(t, "{affiliation_hint}", af_v)
  t = _r(t, "{field_hint}", fl_v)
  t = _r(t, "{orcid_clause}", or_c)
  t = _r(t, "{affiliation_clause}", af_c)
  t = _r(t, "{field_clause}", fl_c)
  t = _r(t, "{allowed_field_codes}", ENVIRON["_NC_AL"])
  t = _r(t, "{deterministic_stubs_tsv}", ENVIRON["_NC_ST"])
  t = _r(t, "{search_snippets_block}", ENVIRON["_NC_SP"])
  printf "%s", t
}
'

# Terminal human-readable dossier renderer for EVALUATION_REPORT_TSV streams (NO_COLOR aware).
readonly _NAOKO_CORE_AWK_RENDER_TEXT='
function _nr_erfc(x,    neg, ax, t, y) {
  neg = (x < 0.0) ? 1 : 0; ax = neg ? -x : x
  if (ax > 26.0) { return neg ? 2.0 : 0.0 }
  t = 1.0 / (1.0 + 0.3275911 * ax)
  y = (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * exp(-ax * ax)
  return neg ? (2.0 - y) : y
}
function _nr_pct_exceed(thr, m, s,    p) {
  p = 50.0 * _nr_erfc(((thr + 0.0) - m) / (s * 1.4142135623730951))
  if (p > 99.9) { return ">99.9%" }
  if (p < 0.1)  { return " <0.1%" }
  return sprintf("%5.1f%%", p)
}
function _nr_put(buf, center, txt,    L, st) {
  L = length(txt); st = center - ((L - (L % 2)) / 2)
  if (st < 1) { st = 1 }
  if (st + L - 1 > length(buf)) { buf = buf sprintf("%*s", (st + L - 1) - length(buf), "") }
  return substr(buf, 1, st - 1) txt substr(buf, st + L)
}
function _nr_fmt_h(v) {
  if (v < 0.0) { v = 0.0 }
  return (v >= 100.0) ? sprintf("%.0f", v) : sprintf("%.1f", v)
}
function _nr_render_bench(tyr, m, s, h_base, f_nm, f_med_now, f_sig_ln, f_med_fut, p_mu_fut, p_y_fut,    fn_s, k, j, bv, bl, bt, tv, tl, tt) {
  fn_s = (length(f_nm) > 28) ? (substr(f_nm, 1, 25) "...") : f_nm
  bv[1] = h_base + 0.0;    bl[1] = "Current Verified Baseline Floor";                                     bt[1] = "probability of exceeding"
  bv[2] = p_mu_fut + 0.0;  bl[2] = sprintf("%d Career-Age Peer Cohort Mean (y = %.1f yrs)", tyr, p_y_fut); bt[2] = "probability of exceeding"
  bv[3] = f_med_now + 0.0; bl[3] = sprintf("Current %s Median (P50)", fn_s);                              bt[3] = "probability of exceeding"
  bv[4] = f_med_fut + 0.0; bl[4] = sprintf("%d Inflation-Adjusted Field Median (P50)", tyr);              bt[4] = "probability of exceeding"
  bv[5] = (f_med_fut + 0.0) * exp(0.67449 * (f_sig_ln + 0.0)); bl[5] = sprintf("%d Top-25%% Global Field Threshold (P75)", tyr); bt[5] = "probability (breakout tail)"
  for (k = 2; k <= 5; k++) {
    tv = bv[k]; tl = bl[k]; tt = bt[k]; j = k - 1
    while (j >= 1 && bv[j] > tv) {
      bv[j + 1] = bv[j]; bl[j + 1] = bl[j]; bt[j + 1] = bt[j]; j--
    }
    bv[j + 1] = tv; bl[j + 1] = tl; bt[j + 1] = tt
  }
  printf "  %sBenchmark Overlay on %d Curve:%s\n", B, tyr, R
  for (k = 1; k <= 5; k++) {
    printf "   [h = %5.1f] %-52s --> %s%s%s %s\n", bv[k], bl[k], G, _nr_pct_exceed(bv[k], m, s), R, bt[k]
  }
  print ""
}
function _nr_render_bell(subj, tyr, hor, mu, sd, h_base, f_nm, f_med_now, f_sig_ln, f_med_fut, p_mu_fut, p_y_fut,    m, s, fmax, yfmt, title, uline, k, yv, axis, blank, r_val, r_bar, r_lbl, r_pct, C_ROW) {
  m = mu + 0.0; s = (sd + 0.0 < 0.5) ? 0.5 : (sd + 0.0)
  fmax = 0.3989422804 / s
  yfmt = (fmax < 0.14) ? "%5.3f" : "%5.2f"
  title = sprintf("  %s%ss Predictive %d (+%d-Yr) h-index Normal Distribution: N(%.2f, %.2f^2)", subj, SQ, tyr, hor, m, s)
  uline = "  "; for (k = 3; k <= length(title); k++) { uline = uline "=" }
  printf "%s%s%s\n%s\n\n", B, title, R, uline
  print "  Prob. Density"
  print "        ^"
  C_ROW[7] = "                        .---***---."
  C_ROW[6] = "                     .-*     |     *-."
  C_ROW[5] = "                   .*        |        *."
  C_ROW[4] = "                 .*          |          *."
  C_ROW[3] = "               .*            |            *."
  C_ROW[2] = "            .-*              |              *-."
  C_ROW[1] = "       .--*                  |                  *--."
  for (k = 7; k >= 1; k--) {
    yv = fmax * (k / 7.0)
    printf "  " yfmt " |%s%s%s\n", yv, C, C_ROW[k], R
  }
  axis = "+----+----*----+----+----+----+----+----+----+----*----+---->"
  printf "  " yfmt " %s Projected h (%d)\n", 0.0, axis, tyr
  blank = sprintf("%76s", "")
  r_val = blank
  r_val = _nr_put(r_val, 11, _nr_fmt_h(m - 3.0 * s))
  r_val = _nr_put(r_val, 19, _nr_fmt_h(m - 2.0 * s))
  r_val = _nr_put(r_val, 29, _nr_fmt_h(m - 1.0 * s))
  r_val = _nr_put(r_val, 39, _nr_fmt_h(m))
  r_val = _nr_put(r_val, 49, _nr_fmt_h(m + 1.0 * s))
  r_val = _nr_put(r_val, 59, _nr_fmt_h(m + 2.0 * s))
  r_val = _nr_put(r_val, 68, _nr_fmt_h(m + 3.0 * s))
  r_bar = blank
  r_bar = _nr_put(r_bar, 19, "|"); r_bar = _nr_put(r_bar, 29, "|"); r_bar = _nr_put(r_bar, 39, "|")
  r_bar = _nr_put(r_bar, 49, "|"); r_bar = _nr_put(r_bar, 59, "|")
  r_lbl = blank
  r_lbl = _nr_put(r_lbl, 19, "-2s"); r_lbl = _nr_put(r_lbl, 29, "-1s"); r_lbl = _nr_put(r_lbl, 39, "Mean")
  r_lbl = _nr_put(r_lbl, 49, "+1s"); r_lbl = _nr_put(r_lbl, 59, "+2s")
  r_pct = blank
  r_pct = _nr_put(r_pct, 19, "(2.5%)"); r_pct = _nr_put(r_pct, 29, "(15.9%)"); r_pct = _nr_put(r_pct, 39, "(50%)")
  r_pct = _nr_put(r_pct, 49, "(84.1%)"); r_pct = _nr_put(r_pct, 59, "(97.5%)")
  sub(/[[:space:]]+$/, "", r_val); sub(/[[:space:]]+$/, "", r_bar)
  sub(/[[:space:]]+$/, "", r_lbl); sub(/[[:space:]]+$/, "", r_pct)
  print r_val; print r_bar; print r_lbl; print r_pct; print ""
  _nr_render_bench(tyr, m, s, h_base, f_nm, f_med_now, f_sig_ln, f_med_fut, p_mu_fut, p_y_fut)
}
function _nr_commit() {
  if (cid == "") { return }
  n++
  C_ID[n]=cid; C_NM[n]=nm; C_OR[n]=orc; C_AF[n]=aff
  F_CD[n]=fcd; F_NM[n]=fnm; F_MH[n]=fmh; F_SL[n]=fsl
  B_NT[n]=bnt; B_NP[n]=bnp; B_CT[n]=bct; B_HN[n]=bhn; B_GN[n]=bgn; B_I10[n]=bi10
  B_YN[n]=byn; B_PP[n]=bpp; B_MN[n]=bmn; B_JN[n]=bjn; B_QF[n]=bqf; B_LD[n]=bld; B_VL[n]=bvl; B_QV[n]=bqv
  P_HR[n]=phr; P_HM[n]=phm; P_HS[n]=phs; P_P10[n]=pp10; P_P50[n]=pp50; P_P90[n]=pp90
  P_GM[n]=pgm; P_I10[n]=pi10; P_CM[n]=pcm; P_NM[n]=pnm; P_AC[n]=pac; P_MF[n]=pmf
  G_WZN[n]=gwzn; G_WPN[n]=gwpn; G_FMF[n]=gfmf; G_WZF[n]=gwzf; G_WPF[n]=gwpf
  G_PMN[n]=gpmn; G_PSN[n]=gpsn; G_PZN[n]=gpzn; G_PPN[n]=gppn
  G_PMF[n]=gpmf; G_PSF[n]=gpsf; G_PZF[n]=gpzf; G_PPF[n]=gppf
  Q_IM[n]=qim; Q_IS[n]=qis; Q_IP[n]=qip; Q_68L[n]=q68l; Q_68H[n]=q68h; Q_95L[n]=q95l; Q_95H[n]=q95h; Q_EZ[n]=qez; Q_EP[n]=qep
  cid = ""
}
BEGIN {
  FS = "\t"; SQ = sprintf("%c", 39)
  if (use_color == 1) {
    B = sprintf("%c[1m", 27); C = sprintf("%c[36m", 27); G = sprintf("%c[32m", 27); Y = sprintf("%c[33m", 27); R = sprintf("%c[0m", 27)
  } else { B = ""; C = ""; G = ""; Y = ""; R = "" }
  n = 0; cid = ""
}
$1 == "=== BEGIN_REPORT" || $1 == "=== END_REPORT" { _nr_commit(); next }
$1 == "CANDIDATE" { _nr_commit(); cid=$2; nm=$3; orc=$4; aff=$5; next }
$1 == "FIELD"     { fcd=$2; fnm=$4; fmh=$5; fsl=$6; next }
$1 == "BASELINE"  { bnt=$2; bnp=$3; bct=$4; bhn=$5; bgn=$6; bi10=$7; byn=$8; bpp=$9; bmn=$10; bjn=$11; bqf=$13; bld=$14; bvl=$15; bqv=$17; next }
$1 == "PROJECTION"{ phr=$2; pgm=$12; pi10=$14; pcm=$16; pnm=$20; pac=$25; phm=$26; phs=$27; pp10=$29; pp50=$30; pp90=$31; pmf=$33; next }
$1 == "GAUSSIANS" { gwzn=$2; gwpn=$3; gfmf=$6; gwzf=$7; gwpf=$8; gpmn=$9; gpsn=$10; gpzn=$11; gppn=$12; gpmf=$13; gpsf=$14; gpzf=$15; gppf=$16; next }
$1 == "PSYCHOMETRICS" { qim=$6; qis=$7; qip=$8; q68l=$9; q68h=$10; q95l=$11; q95h=$12; qez=$13; qep=$14; next }
END {
  _nr_commit()
  if (n == 0) { print "No candidate profiles evaluated."; exit 0 }
  if (n > 1) {
    printf "%s=== HOMONYMY / PARALLEL CANDIDATE BATCH SUMMARY (%d profiles) ===%s\n", B, n, R
    printf "%-4s %-24s %-22s %-18s %5s %8s %7s\n", "#", "Name", "Affiliation", "Field", "h_now", "h_proj", "Syn_IQ"
    print "----------------------------------------------------------------------------------------------"
    for (i = 1; i <= n; i++) {
      printf "%-4d %-24.24s %-22.22s %-18.18s %5s %8s %7s\n", i, C_NM[i], C_AF[i], F_CD[i], B_HN[i], P_HM[i], Q_IM[i]
    }
    print ""
  }
  for (i = 1; i <= n; i++) {
    printf "%s======================================================================%s\n", C, R
    printf "%s[%d/%d] %s%s  (ID: %s | ORCID: %s)\n", B, i, n, C_NM[i], R, C_ID[i], C_OR[i]
    printf "Affiliation : %s\n", C_AF[i]
    printf "Discipline  : %s (%s | field median h = %s)\n", F_NM[i], F_CD[i], F_MH[i]
    printf "%s----------------------------------------------------------------------%s\n", C, R
    printf "%s1. Current Verified Baseline:%s\n", B, R
    printf "   Peer-Rev Papers : %-6s (Total works: %s | Lead-author: %s | Venues: %s | Flagship: %s)\n", B_NP[i], B_NT[i], B_LD[i], B_JN[i], B_QF[i]
    printf "   Impact Metrics  : h = %-3s | g = %-3s | i10 = %-3s | Citations = %-6s\n", B_HN[i], B_GN[i], B_I10[i], B_CT[i]
    c_lbl = ((B_PP[i] + 0.0) >= 0.0) ? sprintf("%sy (Post-PhD: %sy)", B_YN[i], B_PP[i]) : sprintf("%sy", B_YN[i])
    printf "   Velocity & Q    : Career = %s | m = %s/yr | 3yr-Rate = %s/yr | Sinatra Q = %s\n", c_lbl, B_MN[i], B_VL[i], B_QV[i]
    printf "\n%s2. +%s-Year Scientometric Projection (Seeded Q-MC + Field-Acuna Ensemble):%s\n", B, P_HR[i], R
    printf "   Projected h     : %s%s +/- %s%s (Median: %s | 80%% PI: [%s, %s] | Acuna-Field: %s)\n", G, P_HM[i], P_HS[i], R, P_P50[i], P_P10[i], P_P90[i], P_AC[i]
    printf "   Projected Other : g = %s | i10 = %s | Citations = %s | Papers = %s | Future m = %s/yr\n", P_GM[i], P_I10[i], P_CM[i], P_NM[i], P_MF[i]
    printf "\n%s3. Normal Distribution Placement (Current -> +%s Years):%s\n", B, P_HR[i], R
    printf "   Whole-Field Log-Gaussian : z = %s (%sth pct)  -->  z = %s (%sth pct vs infl-med h=%s)\n", G_WZN[i], G_WPN[i], G_WZF[i], G_WPF[i], G_FMF[i]
    printf "   Career-Age Peer Gaussian : z = %s (%sth pct, N(%s,%s^2))  -->  z = %s (%sth pct, N(%s,%s^2))\n", G_PZN[i], G_PPN[i], G_PMN[i], G_PSN[i], G_PZF[i], G_PPF[i], G_PMF[i], G_PSF[i]
    printf "\n%s4. Synthetic Psychometric Heuristic (Group-Conditional Statistical Prior):%s\n", B, R
    printf "   Synthetic IQ    : %s%s +/- %s%s (Pop. %sth pct | 68%% CI: [%s, %s] | 95%% CI: [%s, %s])\n", Y, Q_IM[i], Q_IS[i], R, Q_IP[i], Q_68L[i], Q_68H[i], Q_95L[i], Q_95H[i]
    printf "   Shockley Exec z : z = %s (%sth pct non-cognitive conscientiousness/stamina multiplier)\n", Q_EZ[i], Q_EP[i]
    printf "   Disclaimer      : Statistical credential/bibliometric group prior only; not a clinical test.\n\n"
    _nr_render_bell(C_NM[i], (cur_yr + 0) + (P_HR[i] + 0), P_HR[i] + 0, P_HM[i], P_HS[i], B_HN[i], F_NM[i], F_MH[i], (F_SL[i] != "" ? F_SL[i] : 0.680), G_FMF[i], G_PMF[i], (B_YN[i] + 0.0) + (P_HR[i] + 0.0))
  }
}
'

naoko_core_use_color() {
  [[ -z "${NO_COLOR:-}" && "${TERM:-dumb}" != "dumb" && -t 2 ]]
}

naoko_core_tolower() {
  local s="${1:-}" out="" i=0 n="${#1}" ch=""
  case "${s}" in
    *[A-Z]*)
      while [[ "${i}" -lt "${n}" ]]; do
        ch="${s:${i}:1}"
        case "${ch}" in
          A) ch=a ;; B) ch=b ;; C) ch=c ;; D) ch=d ;; E) ch=e ;; F) ch=f ;;
          G) ch=g ;; H) ch=h ;; I) ch=i ;; J) ch=j ;; K) ch=k ;; L) ch=l ;;
          M) ch=m ;; N) ch=n ;; O) ch=o ;; P) ch=p ;; Q) ch=q ;; R) ch=r ;;
          S) ch=s ;; T) ch=t ;; U) ch=u ;; V) ch=v ;; W) ch=w ;; X) ch=x ;;
          Y) ch=y ;; Z) ch=z ;;
        esac
        out="${out}${ch}"
        i=$((i + 1))
      done
      printf '%s\n' "${out}"
      ;;
    *) printf '%s\n' "${s}" ;;
  esac
}

naoko_core_dirname() {
  local p="${1:-.}"
  [[ -n "${p}" ]] || { printf '.\n'; return 0; }
  while [[ "${p}" == */ && "${p}" != "/" ]]; do p="${p%/}"; done
  [[ "${p}" != "/" ]] || { printf '/\n'; return 0; }
  case "${p}" in
    */*)
      p="${p%/*}"
      while [[ "${p}" == */ && "${p}" != "/" ]]; do p="${p%/}"; done
      [[ -n "${p}" ]] || p="/"
      printf '%s\n' "${p}"
      ;;
    *) printf '.\n' ;;
  esac
}

naoko_core_basename() {
  local p="${1:-}"
  [[ -n "${p}" ]] || { printf '\n'; return 0; }
  while [[ "${p}" == */ && "${p}" != "/" ]]; do p="${p%/}"; done
  [[ "${p}" != "/" ]] || { printf '/\n'; return 0; }
  printf '%s\n' "${p##*/}"
}

naoko_core_tsv_col() {
  local s="${1:-}" idx="${2:-1}" i=1
  while [[ "${i}" -lt "${idx}" ]]; do
    case "${s}" in
      *$'\t'*) s="${s#*$'\t'}" ;;
      *) printf ''; return 0 ;;
    esac
    i=$((i + 1))
  done
  printf '%s\n' "${s%%$'\t'*}"
}

naoko_core_tsv_split() {
  local rem="${1:-}" idx=1
  _NK_COLS=()
  while :; do
    case "${rem}" in
      *$'\t'*)
        _NK_COLS[${idx}]="${rem%%$'\t'*}"
        rem="${rem#*$'\t'}"
        idx=$((idx + 1))
        ;;
      *)
        _NK_COLS[${idx}]="${rem}"
        break
        ;;
    esac
  done
}

naoko_core_redact_msg() {
  local msg="${1:-}"
  _NC_MSG="${msg}" LC_ALL=C awk 'BEGIN {
    sq = sprintf("%c", 39)
    val_re = "(\"([^\"\\\\]|\\\\.)*\"|" sq "[^" sq "]*" sq "|(\\\\.|[^&[:space:]\"" sq "])+)"
    s = ENVIRON["_NC_MSG"]
    gsub(/Bearer [A-Za-z0-9._~+\/=-]+/, "Bearer [REDACTED]", s)
    gsub(/sk-[A-Za-z0-9._-]+/, "sk-[REDACTED]", s)
    gsub(/tvly-[A-Za-z0-9._-]+/, "tvly-[REDACTED]", s)
    gsub(/pplx-[A-Za-z0-9._-]+/, "pplx-[REDACTED]", s)
    gsub(/AIza[A-Za-z0-9_-]+/, "AIza[REDACTED]", s)
    gsub("[Aa][Pp][Ii][_-]?[Kk][Ee][Yy][[:space:]]*[=:][[:space:]]*" val_re, "api_key=[REDACTED]", s)
    gsub("[Xx]-[Ss][Uu][Bb][Ss][Cc][Rr][Ii][Pp][Tt][Ii][Oo][Nn]-[Tt][Oo][Kk][Ee][Nn][[:space:]]*[=:][[:space:]]*" val_re, "x-subscription-token=[REDACTED]", s)
    gsub(/[Cc][Oo][Oo][Kk][Ii][Ee][[:space:]]*[=:][[:space:]]*("([^"\\]|\\.)*"|[^\r\n"]+)/, "cookie=[REDACTED]", s)
    printf "%s\n", s
  }' </dev/null
}

naoko_core_log_info() {
  local clean=""
  clean="$(naoko_core_redact_msg "${1:-}")"
  printf '%s\n' "${clean}" >&2
}

naoko_core_log_warn() {
  local clean=""
  clean="$(naoko_core_redact_msg "${1:-}")"
  printf '[WARN] %s\n' "${clean}" >&2
}

naoko_core_log_err() {
  local clean=""
  clean="$(naoko_core_redact_msg "${1:-}")"
  printf '[ERROR] %s\n' "${clean}" >&2
}

naoko_core_log_debug() {
  [[ "${NAOKO_VERBOSE:-0}" == "1" ]] || return 0
  local clean=""
  clean="$(naoko_core_redact_msg "${1:-}")"
  printf '[DEBUG] %s\n' "${clean}" >&2
}

naoko_core_current_year() {
  if [[ -n "${NAOKO_CURRENT_YEAR:-}" ]]; then
    case "${NAOKO_CURRENT_YEAR}" in
      [12][0-9][0-9][0-9]) printf '%s\n' "${NAOKO_CURRENT_YEAR}"; return 0 ;;
    esac
  fi
  LC_ALL=C date -u +'%Y' 2>/dev/null || printf '2026\n'
}

naoko_core_sha256() {
  if [[ -z "${_NAOKO_CRYPTO_SH_LOADED:-}" ]]; then
    printf 'ERR\tESTATE\tlib_crypto_sh_not_loaded\n' >&2
    return 1
  fi
  naoko_crypto_sha256 "$@"
}

naoko_core_validate_uint_range() {
  local val="${1:-}" min_v="${2:-0}" max_v="${3:-100000}"
  case "${val}" in ''|*[!0-9]*) return 1 ;; esac
  [[ "${#val}" -le 12 && "${val}" -ge "${min_v}" && "${val}" -le "${max_v}" ]]
}

naoko_core_validate_orcid() {
  local raw="${1:-}"
  _NC_OR="${raw}" LC_ALL=C awk 'BEGIN {
    s = toupper(ENVIRON["_NC_OR"])
    gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
    sub("^HTTPS?://ORCID\\.ORG/", "", s)
    if (s !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9X]$/) {
      exit 1
    }
    d = s; gsub(/-/, "", d); tot = 0
    for (i = 1; i <= 15; i++) { tot = (tot + (substr(d, i, 1) + 0)) * 2 }
    res = (12 - (tot % 11)) % 11
    chk = (res == 10) ? "X" : (res "")
    if (substr(d, 16, 1) != chk) { exit 1 }
    printf "%s\n", s
  }' </dev/null || {
    printf 'ERR\tEINVAL\tinvalid_orcid_or_iso7064_checksum\n' >&2
    return 1
  }
}

naoko_core_validate_openalex_id() {
  local raw="${1:-}"
  _NC_OA="${raw}" LC_ALL=C awk 'BEGIN {
    s = toupper(ENVIRON["_NC_OA"])
    gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
    sub("^HTTPS?://OPENALEX\\.ORG/", "", s)
    if (s !~ /^A[0-9]+$/) { exit 1 }
    printf "%s\n", s
  }' </dev/null || {
    printf 'ERR\tEINVAL\tinvalid_openalex_author_id\n' >&2
    return 1
  }
}

naoko_core_sanitize_name_query() {
  local raw="${1:-}"
  [[ -n "${raw}" && "${#raw}" -le 160 ]] || {
    printf 'ERR\tEINVAL\tsubject_name_empty_or_too_long\n' >&2
    return 1
  }
  _NC_NM="${raw}" LC_ALL=C awk 'BEGIN {
    s = ENVIRON["_NC_NM"]
    for (i = 1; i <= 31; i++) { bad[sprintf("%c", i)] = 1 }
    bad[sprintf("%c", 127)] = 1
    n = length(s); out = ""
    for (i = 1; i <= n; i++) {
      c = substr(s, i, 1)
      out = out ((c in bad) ? " " : c)
    }
    gsub(/[[:space:]]+/, " ", out); gsub(/^ +| +$/, "", out)
    if (out == "" || out !~ /[A-Za-z]/) { exit 1 }
    printf "%s\n", out
  }' </dev/null || {
    printf 'ERR\tEINVAL\tinvalid_subject_name_query\n' >&2
    return 1
  }
}

naoko_core_sanitize_text_arg() {
  local raw="${1:-}" max_len="${2:-256}"
  case "${max_len}" in ''|*[!0-9]*) return 1 ;; esac
  [[ -n "${raw}" && "${#raw}" -le 1024 ]] || {
    printf 'ERR\tEINVAL\ttext_arg_empty_or_too_long\n' >&2
    return 1
  }
  _NC_TX="${raw}" LC_ALL=C awk -v cap="${max_len}" 'BEGIN {
    s = ENVIRON["_NC_TX"]
    for (i = 1; i <= 31; i++) { bad[sprintf("%c", i)] = 1 }
    bad[sprintf("%c", 127)] = 1
    n = length(s); out = ""
    for (i = 1; i <= n; i++) {
      c = substr(s, i, 1)
      out = out ((c in bad) ? " " : c)
    }
    gsub(/[[:space:]]+/, " ", out); gsub(/^ +| +$/, "", out)
    if (out == "" || length(out) > (cap + 0)) { exit 1 }
    printf "%s\n", out
  }' </dev/null || {
    printf 'ERR\tEINVAL\tinvalid_or_empty_text_arg\n' >&2
    return 1
  }
}

naoko_core_validate_country_code() {
  local raw="${1:-}"
  case "${raw}" in
    ''|*[[:cntrl:]]*) printf 'ERR\tEINVAL\tinvalid_country_code\n' >&2; return 1 ;;
  esac
  _NC_CC="${raw}" LC_ALL=C awk 'BEGIN {
    s = toupper(ENVIRON["_NC_CC"])
    gsub(/^ +| +$/, "", s)
    if (s !~ /^[A-Z][A-Z]$/) { exit 1 }
    printf "%s\n", s
  }' </dev/null || {
    printf 'ERR\tEINVAL\tinvalid_country_code\n' >&2
    return 1
  }
}

naoko_core_validate_cv_enum() {
  local kind="${1:-}" raw="${2:-}" lc=""
  case "${raw}" in
    ''|*[[:cntrl:][:space:]]*) printf 'ERR\tEINVAL\tinvalid_cv_enum\n' >&2; return 1 ;;
  esac
  lc="$(naoko_core_tolower "${raw}")"
  case "${kind}:${lc}" in
    degree:auto|prof_doc:auto|honors:auto) printf '\n' ;;
    degree:phd)                    printf 'PhD\n' ;;
    degree:md_phd)                 printf 'MD_PhD\n' ;;
    degree:professional_doctorate) printf 'Professional_Doctorate\n' ;;
    degree:msc)                    printf 'MSc\n' ;;
    degree:bsc)                    printf 'BSc\n' ;;
    degree:unknown)                printf 'unknown\n' ;;
    prof_doc:md)                   printf 'MD\n' ;;
    prof_doc:dvm)                  printf 'DVM\n' ;;
    prof_doc:jd)                   printf 'JD\n' ;;
    prof_doc:pharmd)               printf 'PharmD\n' ;;
    prof_doc:dds)                  printf 'DDS\n' ;;
    prof_doc:none|prof_doc:unknown) printf '%s\n' "${lc}" ;;
    honors:summa_cum_laude|honors:cum_laude|honors:first_class_honors|honors:standard|honors:unknown)
      printf '%s\n' "${lc}" ;;
    *) printf 'ERR\tEINVAL\tinvalid_cv_enum:%s\n' "${kind}" >&2; return 1 ;;
  esac
}

naoko_core_resolve_tmp_root() {
  local raw_tmp="${TMPDIR:-/tmp}" phys_tmp="" phys_home=""
  case "${raw_tmp}" in ''|*[[:cntrl:]]*|*../*|*/..|..) raw_tmp="/tmp" ;; esac
  while [[ "${raw_tmp}" == */ && "${raw_tmp}" != "/" ]]; do raw_tmp="${raw_tmp%/}"; done
  case "${raw_tmp}" in ''|/) raw_tmp="/tmp" ;; /*) ;; *) raw_tmp="/tmp" ;; esac
  [[ -d "${raw_tmp}" && ! -L "${raw_tmp}" ]] || raw_tmp="/tmp"
  phys_tmp="$(cd -P -- "${raw_tmp}" 2>/dev/null && pwd -P)" \
    || phys_tmp="$(cd -P -- "/tmp" 2>/dev/null && pwd -P)" || return 1
  if [[ -n "${HOME:-}" && -d "${HOME}" ]]; then
    phys_home="$(cd -P -- "${HOME}" 2>/dev/null && pwd -P || true)"
  fi
  if [[ -z "${phys_tmp}" || "${phys_tmp}" == "/" || "${phys_tmp}" == "${phys_home}" ]]; then
    phys_tmp="$(cd -P -- "/tmp" 2>/dev/null && pwd -P)" || return 1
  fi
  [[ -n "${phys_tmp}" && "${phys_tmp}" != "/" && "${phys_tmp}" != "${phys_home}" ]] || return 1
  printf '%s\n' "${phys_tmp}"
}

naoko_core_mktemp_dir() {
  local phys_tmp="" attempt=0 d="" canary=""
  phys_tmp="$(naoko_core_resolve_tmp_root)" || {
    printf 'ERR\tEIO\tunsafe_tmp_root\n' >&2
    return 1
  }
  while [[ "${attempt}" -lt 32 ]]; do
    attempt=$((attempt + 1))
    d="${phys_tmp}/naoko.$$.${RANDOM:-0}.${attempt}"
    if ( umask 077 && mkdir -- "${d}" ) 2>/dev/null; then
      canary="${d}/.naoko_scratch_canary"
      if [[ -d "${d}" && ! -L "${d}" && -O "${d}" ]] \
         && chmod 700 "${d}" 2>/dev/null \
         && ( set -C; umask 077; printf '%s\n' "$$" > "${canary}" ) 2>/dev/null; then
        printf '%s\n' "${d}"
        return 0
      fi
      [[ -f "${canary}" && ! -L "${canary}" ]] && rm -f -- "${canary:?}" 2>/dev/null || true
      rmdir -- "${d:?}" 2>/dev/null || true
    fi
  done
  printf 'ERR\tEIO\tmktemp_dir_failed\n' >&2
  return 1
}

naoko_core_cleanup_dir() {
  local dir="${1:-}" parent="" base="" phys_parent="" phys_home="" c_pid=""
  [[ -n "${dir}" ]] || return 0
  while [[ "${dir}" == */ && "${dir}" != "/" ]]; do dir="${dir%/}"; done
  case "${dir}" in
    ''|/|.|..|*[[:cntrl:]]*|../*|*/../*|*/..|*/.|*/./*) return 1 ;;
    /*/*) ;;
    *) return 1 ;;
  esac
  parent="${dir%/*}"
  base="${dir##*/}"
  case "${base}" in
    naoko.[0-9]*.[0-9]*.[0-9]*)
      case "${base#naoko.}" in *[!0-9.]*|*..*|.*|*.) return 1 ;; esac ;;
    *) return 1 ;;
  esac
  [[ -n "${parent}" && -d "${parent}" && ! -L "${parent}" ]] || return 1
  phys_parent="$(cd -P -- "${parent}" 2>/dev/null && pwd -P)" || return 1
  if [[ -n "${HOME:-}" && -d "${HOME}" ]]; then
    phys_home="$(cd -P -- "${HOME}" 2>/dev/null && pwd -P || true)"
  fi
  [[ "${phys_parent}" != "/" && "${phys_parent}" != "${phys_home}" ]] || return 1
  [[ "${dir}" == "${phys_parent}/${base}" ]] || return 1
  [[ -d "${dir}" && ! -L "${dir}" && -O "${dir}" ]] || return 1
  [[ -f "${dir}/.naoko_scratch_canary" && ! -L "${dir}/.naoko_scratch_canary" && -O "${dir}/.naoko_scratch_canary" ]] || return 1
  IFS= read -r c_pid < "${dir}/.naoko_scratch_canary" 2>/dev/null || return 1
  case "${c_pid}" in ''|*[!0-9]*) return 1 ;; esac
  rm -rf -- "${dir:?}"
}

naoko_core_atomic_write() {
  local dest="${1:-}" mode="${2:-0600}"
  case "${mode}" in [0-7][0-7][0-7]|[0-7][0-7][0-7][0-7]) ;; *) printf 'ERR\tEINVAL\tinvalid_chmod_mode\n' >&2; return 1 ;; esac
  case "${dest}" in
    ''|/|*/|.|..|../*|*/../*|*/..|*/.|*[[:cntrl:]]*)
      printf 'ERR\tES3\tunsafe_atomic_write_path\n' >&2; return 1 ;;
  esac
  if [[ -L "${dest}" || ( -e "${dest}" && ! -f "${dest}" ) ]]; then
    printf 'ERR\tES3\trefusing_to_overwrite_non_regular_file\n' >&2
    return 1
  fi
  local parent_dir="" base_name="" phys_parent="" target="" payload="" rc=0 tmp_t="" attempt=0
  parent_dir="$(naoko_core_dirname "${dest}")"
  base_name="$(naoko_core_basename "${dest}")"
  [[ -n "${base_name}" && "${base_name}" != "/" && "${base_name}" != "." && "${base_name}" != ".." ]] || return 1
  [[ -d "${parent_dir}" ]] || { printf 'ERR\tENOENT\tmissing_parent_directory\n' >&2; return 1; }
  phys_parent="$(cd -P -- "${parent_dir}" 2>/dev/null && pwd -P)" || return 1
  target="${phys_parent%/}/${base_name}"
  payload="$(LC_ALL=C awk -v cap="${NAOKO_CORE_MAX_WRITE_BYTES}" '
    BEGIN { err = 0 }
    {
      tot += length($0) + 1
      if (tot > (cap + 0)) { err = 2; exit 2 }
      printf "%s\n", $0
    }
    END {
      if (err != 0) { exit err }
      printf "X"
    }')" || rc=$?
  if [[ "${rc}" -ne 0 ]]; then
    printf 'ERR\tES5\tatomic_write_exceeded_cap_or_failed\n' >&2
    return 1
  fi
  payload="${payload%X}"
  if [[ -L "${target}" || ( -e "${target}" && ! -f "${target}" ) ]]; then
    printf 'ERR\tES3\trefusing_to_overwrite_non_regular_file\n' >&2
    return 1
  fi
  if [[ ! -e "${target}" && ! -L "${target}" ]] \
     && ( set -C; umask 077; printf '%s' "${payload}" > "${target}" ) 2>/dev/null; then
    chmod "${mode}" "${target}" 2>/dev/null || { rm -f -- "${target:?}"; return 1; }
    return 0
  fi
  while [[ "${attempt}" -lt 16 ]]; do
    attempt=$((attempt + 1)); tmp_t="${phys_parent%/}/.naoko_aw.$$.${RANDOM:-0}.${attempt}"
    if ( set -C; umask 077; printf '%s' "${payload}" > "${tmp_t}" ) 2>/dev/null; then
      if [[ ! -L "${target}" && ( ! -e "${target}" || -f "${target}" ) ]] \
         && chmod "${mode}" "${tmp_t}" 2>/dev/null && mv -f -- "${tmp_t}" "${target}" 2>/dev/null; then
        return 0
      fi
      rm -f -- "${tmp_t:?}" 2>/dev/null || true; break
    fi
  done
  printf 'ERR\tEIO\tatomic_write_open_failed\n' >&2
  return 1
}

naoko_core_write_export_file() {
  local dest="${1:-}" mode="${2:-0600}"
  case "${mode}" in [0-7][0-7][0-7]|[0-7][0-7][0-7][0-7]) ;; *) printf 'ERR\tEINVAL\tinvalid_chmod_mode\n' >&2; return 1 ;; esac
  case "${dest}" in
    ''|/|*/|.|..|../*|*/../*|*/..|*/.|*[[:cntrl:]]*)
      printf 'ERR\tES3\tunsafe_export_write_path\n' >&2; return 1 ;;
  esac
  if [[ -L "${dest}" || ( -e "${dest}" && ! -f "${dest}" ) ]]; then
    printf 'ERR\tES3\trefusing_to_overwrite_non_regular_file\n' >&2; return 1
  fi
  local parent_dir="" base_name="" phys_parent="" target="" payload="" rc=0
  parent_dir="$(naoko_core_dirname "${dest}")"
  base_name="$(naoko_core_basename "${dest}")"
  [[ -n "${base_name}" && "${base_name}" != "/" && "${base_name}" != "." && "${base_name}" != ".." ]] || return 1
  [[ -d "${parent_dir}" ]] || { printf 'ERR\tENOENT\tmissing_parent_directory\n' >&2; return 1; }
  phys_parent="$(cd -P -- "${parent_dir}" 2>/dev/null && pwd -P)" || return 1
  target="${phys_parent%/}/${base_name}"
  payload="$(LC_ALL=C awk -v cap="${NAOKO_CORE_MAX_WRITE_BYTES}" '
    BEGIN { err = 0 }
    { tot += length($0) + 1; if (tot > (cap + 0)) { err = 2; exit 2 }; printf "%s\n", $0 }
    END { if (err != 0) exit err; printf "X" }')" || rc=$?
  [[ "${rc}" -eq 0 ]] || { printf 'ERR\tES5\texport_write_exceeded_cap\n' >&2; return 1; }
  payload="${payload%X}"
  if [[ -L "${target}" || ( -e "${target}" && ! -f "${target}" ) ]]; then
    printf 'ERR\tES3\trefusing_to_overwrite_non_regular_file\n' >&2; return 1
  fi
  if [[ ! -e "${target}" && ! -L "${target}" ]]; then
    ( set -C; umask 077; printf '%s' "${payload}" > "${target}" ) 2>/dev/null || return 1
    chmod "${mode}" "${target}" 2>/dev/null || { rm -f -- "${target:?}"; return 1; }
    return 0
  fi
  chmod "${mode}" "${target}" 2>/dev/null || return 1
  ( umask 077; printf '%s' "${payload}" >| "${target}" ) 2>/dev/null
}

naoko_core_openalex_authors_to_stubs() {
  local json_file="${1:--}"
  naoko_json_flatten "${json_file}" | LC_ALL=C awk "${_NAOKO_CORE_AWK_UNESC}${_NAOKO_CORE_AWK_OA_AUTHORS}"
}

naoko_core_openalex_works_to_tsv() {
  local json_file="${1:--}"
  local target_author_id="${2:-}"
  local emit_meta="${3:-0}"
  naoko_json_flatten "${json_file}" \
    | _NC_AID="${target_author_id}" _NC_EMIT_META="${emit_meta}" LC_ALL=C awk "${_NAOKO_CORE_AWK_UNESC}${_NAOKO_CORE_AWK_OA_WORKS}"
}

naoko_core_s2_authors_to_stubs() {
  local json_file="${1:--}"
  naoko_json_flatten "${json_file}" | LC_ALL=C awk "${_NAOKO_CORE_AWK_UNESC}${_NAOKO_CORE_AWK_S2_AUTHORS}"
}

naoko_core_s2_papers_to_tsv() {
  local json_file="${1:--}"
  local target_author_id="${2:-}"
  local emit_meta="${3:-0}" page_idx="${4:-1}"
  naoko_json_flatten "${json_file}" \
    | _NC_AID="${target_author_id}" _NC_EMIT_META="${emit_meta}" _NC_PG="${page_idx}" LC_ALL=C awk "${_NAOKO_CORE_AWK_UNESC}${_NAOKO_CORE_AWK_S2_PAPERS}"
}

_NAOKO_CORE_PROMPTS_SRC=""
_NAOKO_PROMPTS_FLAT=""
_NK_PROMPT_TEMP=""
_NK_PROMPT_MAX_TOKS=""
_NK_PROMPT_SYS=""
_NK_PROMPT_USR=""
naoko_core_prime_prompts() {
  local prompts_json="${1:-@ram}"
  if [[ -n "${_NAOKO_CFG_PROMPTS:-}" && ( "${prompts_json}" == "@ram" || "${prompts_json}" == "${NAOKO_CONFIG_PROMPTS:-}" ) ]]; then
    if [[ "${_NAOKO_CORE_PROMPTS_SRC}" != "@ram" || -z "${_NAOKO_PROMPTS_FLAT}" ]]; then
      _NAOKO_PROMPTS_FLAT="$(printf '%s\n' "${_NAOKO_CFG_PROMPTS}" | naoko_json_flatten -)" || return 1
      _NAOKO_CORE_PROMPTS_SRC="@ram"
    fi
    return 0
  fi
  [[ -n "${prompts_json}" && -f "${prompts_json}" ]] || return 1
  if [[ "${_NAOKO_CORE_PROMPTS_SRC}" != "${prompts_json}" || -z "${_NAOKO_PROMPTS_FLAT}" ]]; then
    _NAOKO_PROMPTS_FLAT="$(naoko_json_flatten "${prompts_json}")" || return 1
    _NAOKO_CORE_PROMPTS_SRC="${prompts_json}"
  fi
  return 0
}

naoko_core_interpolate_prompt() {
  local prompts_json="${1:-@ram}" tmpl_id="${2:-}" out_dir="${3:--}" subj_name="${4:-}"
  local max_cands="${5:-5}" orc_hint="${6:-}" aff_hint="${7:-}" fld_hint="${8:-}"
  local allowed_flds="${9:-default_general}" raw_stubs="${10:-}" raw_snips="${11:-}"
  [[ "${out_dir}" == "-" || -d "${out_dir}" ]] || return 1
  local flat_p="" idx="" temp="" max_toks="" sys_i="" usr_t="" san_stubs="" san_snips=""
  naoko_core_prime_prompts "${prompts_json}" || return 1
  flat_p="${_NAOKO_PROMPTS_FLAT}"
  idx="$(printf '%s\n' "${flat_p}" | _NC_TID="${tmpl_id}" LC_ALL=C awk -F '\t' '
    $1 ~ /^\.templates\[[0-9]+\]\.id$/ && $3 == ENVIRON["_NC_TID"] {
      s = $1; sub(/^\.templates\[/, "", s); sub(/\].*$/, "", s); print s; exit 0
    }')"
  [[ -n "${idx}" ]] || { printf 'ERR\tENOENT\tunknown_prompt_template:%s\n' "${tmpl_id}" >&2; return 1; }
  temp="$(printf '%s\n' "${flat_p}" | naoko_json_get_flat ".templates[${idx}].temperature")" || temp="0.0"
  max_toks="$(printf '%s\n' "${flat_p}" | naoko_json_get_flat ".templates[${idx}].max_output_tokens")" || max_toks="1536"
  sys_i="$(printf '%s\n' "${flat_p}" | naoko_json_get_flat ".templates[${idx}].system_instruction")" || return 1
  usr_t="$(printf '%s\n' "${flat_p}" | naoko_json_get_flat ".templates[${idx}].user_template")" || return 1
  san_stubs="$(naoko_json_sanitize_untrusted "${raw_stubs}" 12000)" || return 1
  san_snips="$(naoko_json_sanitize_untrusted "${raw_snips}" 10000)" || return 1
  _NK_PROMPT_TEMP="${temp}"; _NK_PROMPT_MAX_TOKS="${max_toks}"
  _NK_PROMPT_SYS="$(_NC_TXT="${sys_i}" _NC_SN="${subj_name}" _NC_MC="${max_cands}" _NC_OR="${orc_hint}" \
    _NC_AF="${aff_hint}" _NC_FL="${fld_hint}" _NC_AL="${allowed_flds}" _NC_ST="${san_stubs}" _NC_SP="${san_snips}" \
    LC_ALL=C awk "${_NAOKO_CORE_AWK_INTERPOLATE}" </dev/null)"
  _NK_PROMPT_USR="$(_NC_TXT="${usr_t}" _NC_SN="${subj_name}" _NC_MC="${max_cands}" _NC_OR="${orc_hint}" \
    _NC_AF="${aff_hint}" _NC_FL="${fld_hint}" _NC_AL="${allowed_flds}" _NC_ST="${san_stubs}" _NC_SP="${san_snips}" \
    LC_ALL=C awk "${_NAOKO_CORE_AWK_INTERPOLATE}" </dev/null)"
  if [[ "${out_dir}" != "-" ]]; then
    printf '%s' "${_NK_PROMPT_SYS}" > "${out_dir}/prompt_sys.txt"
    printf '%s' "${_NK_PROMPT_USR}" > "${out_dir}/prompt_usr.txt"
  fi
  printf '%s\t%s\n' "${temp}" "${max_toks}"
}

naoko_core_render_text_reports() {
  local color_flag="${1:-0}"
  local cur_yr=""
  cur_yr="$(naoko_core_current_year)"
  LC_ALL=C awk -v use_color="${color_flag}" -v cur_yr="${cur_yr}" "${_NAOKO_CORE_AWK_RENDER_TEXT}"
}
