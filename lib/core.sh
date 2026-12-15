#!/usr/bin/env bash
# lib/core.sh - Cross-OS platform primitives, ISO-7064 validators, atomic I/O, adapters & renderer
# Keep only function and readonly constant definitions here (zero top-level execution).

[[ -n "${_NAOKO_CORE_SH_LOADED:-}" ]] && return 0
readonly _NAOKO_CORE_SH_LOADED=1

readonly NAOKO_VERSION="1.1.0"
readonly NAOKO_EXIT_OK=0
readonly NAOKO_EXIT_RUNTIME=1
readonly NAOKO_EXIT_USAGE=2
readonly NAOKO_CORE_MAX_WRITE_BYTES=16777216

# OpenAlex /authors flattened TSV -> 10-col candidate stub TSV:
# 1:author_id 2:full_name 3:orcid 4:affiliation 5:country 6:works_count 7:cited_by 8:h_index 9:asjc_id 10:topic
readonly _NAOKO_CORE_AWK_OA_AUTHORS='
function _nc_clean_id(u) {
    sub("^https?://openalex\\.org/", "", u)
    sub("^https?://orcid\\.org/", "", u)
    return u
}
BEGIN { FS = "\t"; max_i = -1 }
NF >= 3 {
    p = $1; v = ($2 == "null") ? "" : substr($0, length($1) + length($2) + 3)
    gsub(/\\[ntr]/, " ", v); gsub(/\\\\/, "\\", v)
    idx = -1; subp = ""
    if (substr(p, 1, 9) == ".results[") {
        rest = substr(p, 10); rb = index(rest, "]")
        if (rb > 1) { idx = substr(rest, 1, rb - 1) + 0; subp = substr(rest, rb + 2) }
    } else if (substr(p, 1, 1) == ".") {
        idx = 0; subp = substr(p, 2)
    }
    if (idx < 0) { next }
    if (subp == "id" && v != "") { A_ID[idx] = _nc_clean_id(v); if (idx > max_i) max_i = idx }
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
    for (i = 0; i <= max_i; i++) {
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
BEGIN {
    FS = "\t"; tid = toupper(ENVIRON["_NC_AID"]); sub("^HTTPS?://OPENALEX\\.ORG/", "", tid)
    max_i = -1
}
NF >= 3 {
    p = $1; v = ($2 == "null") ? "" : substr($0, length($1) + length($2) + 3)
    gsub(/\\[ntr]/, " ", v); gsub(/\\\\/, "\\", v)
    if (substr(p, 1, 9) != ".results[") { next }
    rest = substr(p, 10); rb = index(rest, "]")
    if (rb <= 1) { next }
    idx = substr(rest, 1, rb - 1) + 0; subp = substr(rest, rb + 2)
    if (idx > max_i) { max_i = idx }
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
        if (arb > 1) {
            ak = substr(arest, 1, arb - 1) + 0; asub = substr(arest, arb + 2)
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
    for (i = 0; i <= max_i; i++) {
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
BEGIN { FS = "\t"; max_i = -1 }
NF >= 3 {
    p = $1; v = ($2 == "null") ? "" : substr($0, length($1) + length($2) + 3)
    gsub(/\\[ntr]/, " ", v); gsub(/\\\\/, "\\", v)
    if (substr(p, 1, 6) != ".data[") { next }
    rest = substr(p, 7); rb = index(rest, "]")
    if (rb <= 1) { next }
    idx = substr(rest, 1, rb - 1) + 0; subp = substr(rest, rb + 2)
    if (idx > max_i) { max_i = idx }
    if (subp == "authorId") { A_ID[idx] = "S2:" v }
    else if (subp == "name") { A_NM[idx] = v }
    else if (subp == "externalIds.ORCID") { A_OR[idx] = v }
    else if (subp == "affiliations[0]") { A_AF[idx] = v }
    else if (subp == "paperCount") { A_WC[idx] = v + 0 }
    else if (subp == "citationCount") { A_CB[idx] = v + 0 }
    else if (subp == "hIndex") { A_HI[idx] = v + 0 }
}
END {
    for (i = 0; i <= max_i; i++) {
        if (A_ID[i] == "") { continue }
        printf "%s\t%s\t%s\t%s\tunknown\t%d\t%d\t%d\t0\tgeneral\n",
            A_ID[i], (A_NM[i] != "" ? A_NM[i] : "unknown"),
            (A_OR[i] != "" ? A_OR[i] : "unknown"), (A_AF[i] != "" ? A_AF[i] : "unknown"),
            A_WC[i] + 0, A_CB[i] + 0, A_HI[i] + 0
    }
}
'

readonly _NAOKO_CORE_AWK_S2_PAPERS='
BEGIN { FS = "\t"; tid = ENVIRON["_NC_AID"]; sub(/^S2:/, "", tid); max_i = -1 }
NF >= 3 {
    p = $1; v = ($2 == "null") ? "" : substr($0, length($1) + length($2) + 3)
    gsub(/\\[ntr]/, " ", v); gsub(/\\\\/, "\\", v)
    if (substr(p, 1, 6) != ".data[") { next }
    rest = substr(p, 7); rb = index(rest, "]")
    if (rb <= 1) { next }
    idx = substr(rest, 1, rb - 1) + 0; subp = substr(rest, rb + 2)
    if (idx > max_i) { max_i = idx }
    if (subp == "paperId") { W_ID[idx] = v }
    else if (subp == "year") { W_YR[idx] = v + 0 }
    else if (subp == "citationCount") { W_CT[idx] = v + 0 }
    else if (subp == "venue") { W_VN[idx] = v }
    else if (subp == "title") { W_TI[idx] = v }
    else if (subp == "publicationTypes[0]") { W_TY[idx] = tolower(v) }
    else if (substr(subp, 1, 8) == "authors[") {
        arest = substr(subp, 9); arb = index(arest, "]")
        if (arb > 1) {
            ak = substr(arest, 1, arb - 1) + 0; asub = substr(arest, arb + 2)
            if (ak > W_AMAX[idx]) { W_AMAX[idx] = ak }
            if (asub == "authorId") { AU_ID[idx SUBSEP ak] = v }
            else if (asub == "name") { AU_NM[idx SUBSEP ak] = v }
        }
    }
}
END {
    for (i = 0; i <= max_i; i++) {
        if (W_YR[i] < 1900) { continue }
        amax = W_AMAX[i] + 0; lead = 0; coa = ""
        for (k = 0; k <= amax; k++) {
            if (tid != "" && AU_ID[i SUBSEP k] == tid && (k == 0 || k == amax)) { lead = 1 }
            anm = AU_NM[i SUBSEP k]
            if (anm != "" && k < 12) { gsub(/\|/, " ", anm); coa = (coa == "") ? anm : (coa "|" anm) }
        }
        printf "%s\t%d\t%d\t%s\t%s\t%d\t0\t%s\t%s\n",
            (W_ID[i] != "" ? W_ID[i] : "s2_" i), W_YR[i], W_CT[i] + 0,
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
    t = _r(t, "{source_author_id}", ENVIRON["_NC_SID"])
    t = _r(t, "{allowed_field_codes}", ENVIRON["_NC_AL"])
    t = _r(t, "{deterministic_stubs_tsv}", ENVIRON["_NC_ST"])
    t = _r(t, "{search_snippets_block}", ENVIRON["_NC_SP"])
    t = _r(t, "{cluster_works_tsv}", ENVIRON["_NC_ST"])
    printf "%s", t
}
'

# Terminal human-readable dossier renderer for EVALUATION_REPORT_TSV streams (NO_COLOR aware).
readonly _NAOKO_CORE_AWK_RENDER_TEXT='
function _nr_commit() {
    if (cid == "") { return }
    n++
    C_ID[n]=cid; C_NM[n]=nm; C_OR[n]=orc; C_AF[n]=aff
    F_CD[n]=fcd; F_NM[n]=fnm; F_MH[n]=fmh
    B_NT[n]=bnt; B_NP[n]=bnp; B_CT[n]=bct; B_HN[n]=bhn; B_GN[n]=bgn; B_I10[n]=bi10
    B_YN[n]=byn; B_MN[n]=bmn; B_JN[n]=bjn; B_QF[n]=bqf; B_LD[n]=bld; B_VL[n]=bvl; B_QV[n]=bqv
    P_HR[n]=phr; P_HM[n]=phm; P_HS[n]=phs; P_P10[n]=pp10; P_P50[n]=pp50; P_P90[n]=pp90
    P_GM[n]=pgm; P_I10[n]=pi10; P_CM[n]=pcm; P_NM[n]=pnm; P_AC[n]=pac; P_MF[n]=pmf
    G_WZN[n]=gwzn; G_WPN[n]=gwpn; G_FMF[n]=gfmf; G_WZF[n]=gwzf; G_WPF[n]=gwpf
    G_PMN[n]=gpmn; G_PSN[n]=gpsn; G_PZN[n]=gpzn; G_PPN[n]=gppn
    G_PMF[n]=gpmf; G_PSF[n]=gpsf; G_PZF[n]=gpzf; G_PPF[n]=gppf
    Q_IM[n]=qim; Q_IS[n]=qis; Q_IP[n]=qip; Q_68L[n]=q68l; Q_68H[n]=q68h; Q_95L[n]=q95l; Q_95H[n]=q95h; Q_EZ[n]=qez; Q_EP[n]=qep
    cid = ""
}
BEGIN {
    FS = "\t"
    if (use_color == 1) {
        B = sprintf("%c[1m", 27); C = sprintf("%c[36m", 27); G = sprintf("%c[32m", 27); Y = sprintf("%c[33m", 27); R = sprintf("%c[0m", 27)
    } else { B = ""; C = ""; G = ""; Y = ""; R = "" }
    n = 0; cid = ""
}
$1 == "=== BEGIN_REPORT" || $1 == "=== END_REPORT" { _nr_commit(); next }
$1 == "CANDIDATE" { _nr_commit(); cid=$2; nm=$3; orc=$4; aff=$5; next }
$1 == "FIELD"     { fcd=$2; fnm=$4; fmh=$5; next }
$1 == "BASELINE"  { bnt=$2; bnp=$3; bct=$4; bhn=$5; bgn=$6; bi10=$7; byn=$8; bmn=$10; bjn=$11; bqf=$13; bld=$14; bvl=$15; bqv=$17; next }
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
        printf "   Velocity & Q    : Career = %sy | m = %s/yr | 3yr-Rate = %s/yr | Sinatra Q = %s\n", B_YN[i], B_MN[i], B_VL[i], B_QV[i]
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
        printf "@@BELL\t%s\t%s\t%s\t%s\t%s\n\n", P_HM[i], P_HS[i], G_FMF[i], G_PMF[i], P_HR[i]
    }
}
'

naoko_core_use_color() {
    [[ -z "${NO_COLOR:-}" && "${TERM:-dumb}" != "dumb" && -t 2 ]]
}

naoko_core_redact_msg() {
    local msg="${1:-}"
    _NC_MSG="${msg}" LC_ALL=C awk 'BEGIN {
        sq = sprintf("%c", 39)
        s = ENVIRON["_NC_MSG"]
        gsub(/Bearer [A-Za-z0-9._~+\/=-]+/, "Bearer [REDACTED]", s)
        gsub(/sk-[A-Za-z0-9._-]+/, "sk-[REDACTED]", s)
        gsub("[Aa][Pp][Ii][_-]?[Kk][Ee][Yy][=:][^&[:space:]\"" sq "]+", "api_key=[REDACTED]", s)
        gsub(/[Cc][Oo][Oo][Kk][Ii][Ee][[:space:]]*[=:][^\r\n"]+/, "cookie=[REDACTED]", s)
        printf "%s\n", s
    }' </dev/null
}

naoko_core_log_info() {
    local clean=""
    clean="$(naoko_core_redact_msg "${1:-}")"
    printf '[INFO] %s: %s\n' "$(LC_ALL=C date +'%H:%M:%S' 2>/dev/null || printf '00:00:00')" "${clean}" >&2
}

naoko_core_log_warn() {
    local clean=""
    clean="$(naoko_core_redact_msg "${1:-}")"
    printf '[WARN] %s: %s\n' "$(LC_ALL=C date +'%H:%M:%S' 2>/dev/null || printf '00:00:00')" "${clean}" >&2
}

naoko_core_log_err() {
    local clean=""
    clean="$(naoko_core_redact_msg "${1:-}")"
    printf '[ERROR] %s: %s\n' "$(LC_ALL=C date +'%H:%M:%S' 2>/dev/null || printf '00:00:00')" "${clean}" >&2
}

naoko_core_log_debug() {
    [[ "${NAOKO_VERBOSE:-0}" == "1" ]] || return 0
    local clean=""
    clean="$(naoko_core_redact_msg "${1:-}")"
    printf '[DEBUG] %s: %s\n' "$(LC_ALL=C date +'%H:%M:%S' 2>/dev/null || printf '00:00:00')" "${clean}" >&2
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
    local out=""
    if command -v sha256sum >/dev/null 2>&1; then
        out="$(LC_ALL=C sha256sum | awk '{print tolower($1)}')"
    elif command -v shasum >/dev/null 2>&1; then
        out="$(LC_ALL=C shasum -a 256 | awk '{print tolower($1)}')"
    elif command -v sha256 >/dev/null 2>&1; then
        out="$(LC_ALL=C sha256 -q 2>/dev/null || LC_ALL=C sha256 | awk '{print tolower($NF)}')"
    elif command -v cksum >/dev/null 2>&1 && cksum -a sha256 </dev/null >/dev/null 2>&1; then
        out="$(LC_ALL=C cksum -a sha256 | awk '{print tolower($NF)}')"
    elif command -v openssl >/dev/null 2>&1; then
        out="$(LC_ALL=C openssl dgst -sha256 | awk '{print tolower($NF)}')"
    else
        printf 'ERR\tENOSYS\tno_sha256_utility_found\n' >&2
        return 1
    fi
    case "${out}" in
        ''|*[!0-9a-f]*) printf 'ERR\tECRYPTO\tinvalid_sha256_digest\n' >&2; return 1 ;;
    esac
    [[ "${#out}" -eq 64 ]] || { printf 'ERR\tECRYPTO\tbad_sha256_length\n' >&2; return 1; }
    printf '%s\n' "${out}"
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

naoko_core_mktemp_dir() {
    local base_tmp="${TMPDIR:-/tmp}"
    base_tmp="${base_tmp%/}"
    [[ -d "${base_tmp}" && ! -L "${base_tmp}" ]] || base_tmp="/tmp"
    local d=""
    d="$(umask 077 && LC_ALL=C mktemp -d "${base_tmp}/naoko.XXXXXXXXXX" 2>/dev/null)" || {
        printf 'ERR\tEIO\tmktemp_dir_failed\n' >&2
        return 1
    }
    if [[ ! -d "${d}" || -L "${d}" ]]; then
        printf 'ERR\tES3\tmktemp_dir_not_secure_directory\n' >&2
        return 1
    fi
    chmod 700 "${d}" || return 1
    printf '%s\n' "${d}"
}

naoko_core_cleanup_dir() {
    local dir="${1:-}"
    [[ -n "${dir}" ]] || return 0
    case "${dir}" in
        /|.|..|"${HOME:-/}"|*/../*) return 1 ;;
        */naoko.*)
            if [[ -d "${dir}" && ! -L "${dir}" ]]; then
                rm -rf -- "${dir}"
            fi
            ;;
    esac
    return 0
}

naoko_core_atomic_write() {
    local dest="${1:-}"
    local mode="${2:-0600}"
    case "${dest}" in
        ''|..|../*|*/../*|*/..|*[[:cntrl:]]*)
            printf 'ERR\tES3\tunsafe_atomic_write_path\n' >&2
            return 1
            ;;
    esac
    if [[ -L "${dest}" ]]; then
        printf 'ERR\tES3\trefusing_to_overwrite_symlink\n' >&2
        return 1
    fi
    local parent_dir="" base_name="" phys_parent="" tmp_f="" rc=0
    parent_dir="$(dirname -- "${dest}")"
    base_name="$(basename -- "${dest}")"
    [[ -d "${parent_dir}" ]] || { printf 'ERR\tENOENT\tmissing_parent_directory\n' >&2; return 1; }
    phys_parent="$(cd -P -- "${parent_dir}" 2>/dev/null && pwd -P)" || return 1
    tmp_f="$(umask 077 && LC_ALL=C mktemp "${phys_parent}/.naoko_tmp.XXXXXXXXXX" 2>/dev/null)" || return 1
    LC_ALL=C awk -v cap="${NAOKO_CORE_MAX_WRITE_BYTES}" '{
        tot += length($0) + 1
        if (tot > (cap + 0)) { exit 2 }
        print
    }' > "${tmp_f}" || rc=$?
    if [[ "${rc}" -ne 0 ]]; then
        rm -f -- "${tmp_f}"
        printf 'ERR\tES5\tatomic_write_exceeded_cap_or_failed\n' >&2
        return 1
    fi
    chmod "${mode}" "${tmp_f}" 2>/dev/null || { rm -f -- "${tmp_f}"; return 1; }
    mv -f -- "${tmp_f}" "${phys_parent}/${base_name}" || { rm -f -- "${tmp_f}"; return 1; }
    return 0
}

naoko_core_openalex_authors_to_stubs() {
    local json_file="${1:-}"
    naoko_json_flatten "${json_file}" | LC_ALL=C awk "${_NAOKO_CORE_AWK_OA_AUTHORS}"
}

naoko_core_openalex_works_to_tsv() {
    local json_file="${1:-}"
    local target_author_id="${2:-}"
    naoko_json_flatten "${json_file}" | _NC_AID="${target_author_id}" LC_ALL=C awk "${_NAOKO_CORE_AWK_OA_WORKS}"
}

naoko_core_s2_authors_to_stubs() {
    local json_file="${1:-}"
    naoko_json_flatten "${json_file}" | LC_ALL=C awk "${_NAOKO_CORE_AWK_S2_AUTHORS}"
}

naoko_core_s2_papers_to_tsv() {
    local json_file="${1:-}"
    local target_author_id="${2:-}"
    naoko_json_flatten "${json_file}" | _NC_AID="${target_author_id}" LC_ALL=C awk "${_NAOKO_CORE_AWK_S2_PAPERS}"
}

naoko_core_interpolate_prompt() {
    local prompts_json="${1:-}" tmpl_id="${2:-}" out_dir="${3:-}" subj_name="${4:-}"
    local max_cands="${5:-5}" orc_hint="${6:-}" aff_hint="${7:-}" fld_hint="${8:-}"
    local allowed_flds="${9:-default_general}" raw_stubs="${10:-}" raw_snips="${11:-}" src_aid="${12:-}"
    [[ -f "${prompts_json}" && -d "${out_dir}" ]] || return 1

    local flat_f="${out_dir}/.prompts_flat.tsv" idx="" temp="" max_toks="" sys_i="" usr_t="" san_stubs="" san_snips=""
    naoko_json_flatten "${prompts_json}" > "${flat_f}" || { rm -f -- "${flat_f}"; return 1; }
    idx="$(_NC_TID="${tmpl_id}" LC_ALL=C awk -F '\t' '
        $1 ~ /^\.templates\[[0-9]+\]\.id$/ && $3 == ENVIRON["_NC_TID"] {
            s = $1; sub(/^\.templates\[/, "", s); sub(/\].*$/, "", s); print s; exit 0
        }' "${flat_f}")"
    if [[ -z "${idx}" ]]; then
        rm -f -- "${flat_f}"
        printf 'ERR\tENOENT\tunknown_prompt_template:%s\n' "${tmpl_id}" >&2
        return 1
    fi
    temp="$(naoko_json_get_flat ".templates[${idx}].temperature" < "${flat_f}")" || temp="0.0"
    max_toks="$(naoko_json_get_flat ".templates[${idx}].max_output_tokens" < "${flat_f}")" || max_toks="1536"
    sys_i="$(naoko_json_get_flat ".templates[${idx}].system_instruction" < "${flat_f}")" || { rm -f -- "${flat_f}"; return 1; }
    usr_t="$(naoko_json_get_flat ".templates[${idx}].user_template" < "${flat_f}")" || { rm -f -- "${flat_f}"; return 1; }
    rm -f -- "${flat_f}"
    san_stubs="$(naoko_json_sanitize_untrusted "${raw_stubs}" 12000)" || return 1
    san_snips="$(naoko_json_sanitize_untrusted "${raw_snips}" 10000)" || return 1

    _NC_TXT="${sys_i}" _NC_SN="${subj_name}" _NC_MC="${max_cands}" _NC_OR="${orc_hint}" \
        _NC_AF="${aff_hint}" _NC_FL="${fld_hint}" _NC_SID="${src_aid}" _NC_AL="${allowed_flds}" \
        _NC_ST="${san_stubs}" _NC_SP="${san_snips}" \
        LC_ALL=C awk "${_NAOKO_CORE_AWK_INTERPOLATE}" </dev/null > "${out_dir}/prompt_sys.txt"
    _NC_TXT="${usr_t}" _NC_SN="${subj_name}" _NC_MC="${max_cands}" _NC_OR="${orc_hint}" \
        _NC_AF="${aff_hint}" _NC_FL="${fld_hint}" _NC_SID="${src_aid}" _NC_AL="${allowed_flds}" \
        _NC_ST="${san_stubs}" _NC_SP="${san_snips}" \
        LC_ALL=C awk "${_NAOKO_CORE_AWK_INTERPOLATE}" </dev/null > "${out_dir}/prompt_usr.txt"
    printf '%s\t%s\n' "${temp}" "${max_toks}"
}

naoko_core_render_text_reports() {
    local color_flag="${1:-0}"
    local rendered="" line="" hm="" hs="" fm="" pm="" hr=""
    rendered="$(LC_ALL=C awk -v use_color="${color_flag}" "${_NAOKO_CORE_AWK_RENDER_TEXT}")" || return 1
    while IFS= read -r line || [[ -n "${line}" ]]; do
        case "${line}" in
            @@BELL$'\t'*)
                hm="$(printf '%s\n' "${line}" | cut -f2)"
                hs="$(printf '%s\n' "${line}" | cut -f3)"
                fm="$(printf '%s\n' "${line}" | cut -f4)"
                pm="$(printf '%s\n' "${line}" | cut -f5)"
                hr="$(printf '%s\n' "${line}" | cut -f6)"
                if declare -F naoko_model_render_ascii_bell >/dev/null 2>&1; then
                    naoko_model_render_ascii_bell "${hm}" "${hs}" "${fm}" "${pm}" "${hr}"
                fi
                ;;
            *)
                printf '%s\n' "${line}"
                ;;
        esac
    done <<EOF_REN
${rendered}
EOF_REN
}
