#!/usr/bin/env bash
# src/frontend.sh - CLI parser, discovery/enrichment orchestrator, snapshot manager & naoko_main
# Target baseline: GNU bash 3.2.57(1)-release (macOS/OS X Intel & ARM, BSDs, Debian, Slackware)
# Keep only function and variable definitions here (zero top-level execution).

[[ -n "${_NAOKO_FRONTEND_SH_LOADED:-}" ]] && return 0
readonly _NAOKO_FRONTEND_SH_LOADED=1

_NAOKO_RUNTIME_CLEANED=0
_NK_LIVE_COOKIE_JAR=""; _NK_LIVE_BROWSER_UA=""
_NAOKO_ALLOWED_FIELDS_CSV=""
_NK_CAND_COUNT=0
_NK_CAND_META=()
_NK_CAND_WORKS=()
_NK_CAND_HT=()
_NK_FETCHED_WORKS=""
_NK_FETCHED_HT="0:0"
_NK_T1_STUBS=""; _NK_T1_SNIPS=""; _NK_T1_SNIPS_DONE=0
_NK_P_NAME=""; _NK_P_ORC=""; _NK_P_OA=""; _NK_P_AFF=""; _NK_P_CC=""; _NK_P_FLD=""
_NK_P_MAXK=5; _NK_P_BRW=0; _NK_P_UA=""; _NK_P_CK=""; _NK_P_VDIR=""; _NK_P_JAR=""; _NK_P_FENG=""; _NK_P_QLBL=""
_NK_T2_N=0; _NK_T2_LLM_TID=0; _NK_OA_RAW=0; _NK_OA_META=0; _NK_OA_MINC=0
_NK_T2_KIND=(); _NK_T2_CAND=(); _NK_T2_PAGE=(); _NK_ST_AID=(); _NK_ST_NM=(); _NK_ST_WC=()
_NK_CLI_JOBS=""; _NK_ABORT_ON_ERR=0; _NK_T2_LLM_STUBS=""
_NK_W_POOL=(); _NK_W_POOL_N=0; _NK_W_SEEN=""; _NK_W_ENR=""; _NK_W_PRIMARY_SRC="oa"; _NK_WAVE_FAILED=0

naoko_cleanup_trap() {
  [[ "${_NAOKO_RUNTIME_CLEANED}" -eq 0 ]] || return 0
  _NAOKO_RUNTIME_CLEANED=1
  _NK_LIVE_COOKIE_JAR=""; _NK_LIVE_BROWSER_UA=""
  if [[ -n "${_NAOKO_UI_SH_LOADED:-}" ]]; then naoko_ui_cleanup; fi
}

naoko_reset_batch_ram() {
  _NK_CAND_COUNT=0; _NK_CAND_META=(); _NK_CAND_WORKS=(); _NK_CAND_HT=()
}

naoko_push_candidate_ram() {
  _NK_CAND_COUNT=$((_NK_CAND_COUNT + 1))
  _NK_CAND_META[${_NK_CAND_COUNT}]="$1"
  _NK_CAND_WORKS[${_NK_CAND_COUNT}]="$2"
  _NK_CAND_HT[${_NK_CAND_COUNT}]="${3:-0:0}"
}

naoko_usage() {
  printf '%s\n' \
    "Usage: naoko [OPTIONS] [FIRST_NAME LAST_NAME]" \
    "" \
    "Deterministic & LLM-assisted academic trajectory, field-Gaussian, and synthetic psychometric CLI." \
    "" \
    "Target & Disambiguation Options:" \
    "  -n, --name STR               Subject researcher full name (or pass positionally)" \
    "      --orcid ID               Deterministic targeted lookup by ORCID (ISO 7064 verified)" \
    "      --openalex ID            Deterministic targeted lookup by OpenAlex Author ID (A...)" \
    "  -a, --affiliation STR        Institution filter / disambiguation hint" \
    "  -f, --field CODE             Disciplinary code from config/fields.tsv (default: auto)" \
    "      --country ISO2           2-letter country filter / hint" \
    "" \
    "Offline Input, Snapshot & Credential Overrides:" \
    "      --from-file PATH         Evaluate local works (.csv|.tsv|.xlsx|.ods|.xml|.bib|.ris)" \
    "      --save-snapshot PATH     Atomically save resolved batch snapshot for offline replay" \
    "      --from-snapshot PATH     Deterministically replay a saved snapshot (zero network I/O)" \
    "      --degree ENUM            Override highest_degree (PhD|MD_PhD|Professional_Doctorate|MSc|BSc)" \
    "      --prof-doc ENUM          Override professional_doctorate (MD|DVM|JD|PharmD|DDS|none)" \
    "      --honors ENUM            Override degree_honors (summa_cum_laude|cum_laude|first_class_honors|standard)" \
    "      --phd-year YYYY          Override doctoral graduation year" \
    "      --board STR              Override specialist board certification code" \
    "      --grants INT             Override Principal Investigator grant count" \
    "" \
    "Projection & Engine Controls:" \
    "  -y, --years INT              Projection horizon in years [1..40] (default: 10)" \
    "  -k, --max-candidates INT     Maximum parallel homonym profiles [1..32] (default: 5)" \
    "  -j, --jobs INT               Worker thread concurrency [1..32] (default: auto heuristic)" \
    "      --mc-runs INT            Seeded Monte Carlo runs per profile [100..25000] (default: 3000)" \
    "      --seed UINT              Explicit deterministic integer seed override" \
    "      --engine ID              Force specific enrichment engine ID" \
    "      --no-llm                 Pure deterministic bibliometric mode (skip LLM/web enrichment)" \
    "      --abort-on-error         Abort batch if any candidate fails retrieval (default: replace/skip)" \
    "" \
    "Browser Session Import (asuka OC4/S4 compliant):" \
    "      --user-agent STR         Custom User-Agent for browser-capable web search engines" \
    "      --cookie-file PATH       Exported Netscape cookies.txt (host-pinned per engine)" \
    "      --from-browser ID        Opt-in read-only cookie import from local browser stores" \
    "      --session-dir DIR        Staged 0600 per-host session vault directory" \
    "      --enable-browser-engines Enable keyless HTML search fallbacks (DuckDuckGo/Scholar)" \
    "      --cookie-help            Print safe cookie/UA export & vault setup guide" \
    "" \
    "Output & Diagnostics:" \
    "      --format FMT             Output format: text|json|csv|tsv|xml (default: text)" \
    "      --json                   Alias for --format json" \
    "  -q, --quiet                  Suppress informational stderr progress logs" \
    "  -v, --verbose                Enable debug diagnostics on stderr" \
    "  -h, --help                   Show this help text and exit 0" \
    "      --version                Show version and exit 0"
}

naoko_allowed_fields_csv() {
  if [[ -n "${_NAOKO_ALLOWED_FIELDS_CSV}" ]]; then
    printf '%s\n' "${_NAOKO_ALLOWED_FIELDS_CSV}"; return 0
  fi
  _NAOKO_ALLOWED_FIELDS_CSV="$({
    if [[ -n "${_NAOKO_CFG_FIELDS:-}" ]]; then printf '%s\n' "${_NAOKO_CFG_FIELDS}"; else cat < "${NAOKO_CONFIG_FIELDS}"; fi
  } | LC_ALL=C awk -F '\t' '!/^[[:space:]]*(#|$)/ && NF == 17 {
    out = (out == "") ? $1 : (out "," $1)
  } END { printf "%s\n", out }')"
  printf '%s\n' "${_NAOKO_ALLOWED_FIELDS_CSV}"
}

naoko_validate_field_code() {
  local raw="${1:-}" lc=""
  case "${raw}" in
    ''|*[!A-Za-z0-9_]*) naoko_core_log_err "Invalid --field: ${raw}"; return 1 ;;
  esac
  lc="$(naoko_core_tolower "${raw}")"
  if [[ "${lc}" == "auto" ]]; then
    printf 'auto\n'
    return 0
  fi
  if {
    if [[ -n "${_NAOKO_CFG_FIELDS:-}" ]]; then printf '%s\n' "${_NAOKO_CFG_FIELDS}"; else cat < "${NAOKO_CONFIG_FIELDS}"; fi
  } | _NK_FLD="${lc}" LC_ALL=C awk -F '\t' '
    !/^[[:space:]]*(#|$)/ && NF == 17 && $1 == ENVIRON["_NK_FLD"] { ok = 1; exit 0 }
    END { exit (ok ? 0 : 1) }'; then
    printf '%s\n' "${lc}"
    return 0
  fi
  naoko_core_log_err "Invalid --field: ${raw}"
  return 1
}

naoko_validate_llm_engine() {
  local raw="${1:-}" lc="" flat="" tbl="" src="${NAOKO_CONFIG_ENGINES:-@ram}"
  case "${raw}" in
    ''|*[!A-Za-z0-9_]*) naoko_core_log_err "Invalid --engine: ${raw}"; return 1 ;;
  esac
  lc="$(naoko_core_tolower "${raw}")"
  flat="$(naoko_http_get_engines_flat "${src}" 2>/dev/null)" \
    && tbl="$(printf '%s\n' "${flat}" | naoko_json_table_flat ".engines" "id,kind" 2>/dev/null)" || {
    naoko_core_log_err "Failed to load engine registry: ${src}"
    return 1
  }
  if printf '%s\n' "${tbl}" | _NK_ENG="${lc}" LC_ALL=C awk -F '\t' '
    $1 == ENVIRON["_NK_ENG"] && $2 == "llm_search" { ok = 1; exit 0 }
    END { exit (ok ? 0 : 1) }'; then
    printf '%s\n' "${lc}"
    return 0
  fi
  naoko_core_log_err "Invalid --engine: ${raw}"
  return 1
}

naoko_compute_seed_hex() {
  local cid="$1" user_seed="$2" cname="${3:-}" ident="$1"
  case "${cid}" in
    local_[0-9]*) [[ -n "${cname}" ]] && ident="${cid}:${cname}" ;;
  esac
  if [[ -n "${user_seed}" ]]; then
    naoko_crypto_sha256_str "${ident}:${user_seed}"
  else
    naoko_crypto_sha256_str "${ident}"
  fi
}

naoko_filter_stubs() {
  local raw_stubs="$1" aff_q="$2" cc_q="$3" max_k="$4" excl_nl="${5:-}"
  printf '%s\n' "${raw_stubs}" | _NK_AFF="${aff_q}" _NK_CC="${cc_q}" _NK_EXCL="${excl_nl}" \
    LC_ALL=C awk -F '\t' -v lim="${max_k}" -v rc_empty="${NAOKO_DISC_NO_MATCH}" '
  BEGIN {
    af = tolower(ENVIRON["_NK_AFF"]); cc = toupper(ENVIRON["_NK_CC"]); kept = 0
    ne = split(ENVIRON["_NK_EXCL"], E, "\n")
    for (i = 1; i <= ne; i++) { if (E[i] != "") seen_id[E[i]] = 1 }
  }
  kept < (lim + 0) && NF >= 5 && $1 != "" && !seen_id[$1]++ {
    if (af != "" && (tolower($4) == "unknown" || index(tolower($4), af) == 0)) { next }
    if (cc != "" && toupper($5) != cc) { next }
    kept++; print $0
  }
  END { if (kept == 0) { exit rc_empty } }'
}

naoko_discover_by_id() {
  local orcid_q="$1" oa_q="$2" u_ua="$3" u_ck="$4" v_dir="$5" live_jar="${6:-}"
  local resp_body="" raw_stubs="" rc=0 ok_cnt=0 err_cnt=0 src="${NAOKO_CONFIG_ENGINES:-@ram}"
  if [[ -n "${oa_q}" ]]; then
    rc=0; resp_body="$(naoko_http_execute_engine "${src}" "openalex_author_by_id" "-" "" "${oa_q}" "" "" 1 "" "${u_ua}" "${u_ck}" "${v_dir}" "cited_by_count:desc" "${live_jar}" 2>/dev/null)" || rc=$?
    if [[ "${rc}" -eq 0 ]]; then
      if raw_stubs="$(printf '%s\n' "${resp_body}" | naoko_core_openalex_authors_to_stubs -)"; then ok_cnt=1; else err_cnt=1; fi
    elif [[ "${rc}" -eq "${NAOKO_HTTP_NOT_FOUND}" ]]; then
      ok_cnt=1
    else
      err_cnt=1
    fi
  elif [[ -n "${orcid_q}" ]]; then
    rc=0; resp_body="$(naoko_http_execute_engine "${src}" "openalex_author_by_id" "-" "" "orcid:${orcid_q}" "" "" 1 "" "${u_ua}" "${u_ck}" "${v_dir}" "cited_by_count:desc" "${live_jar}" 2>/dev/null)" || rc=$?
    if [[ "${rc}" -eq 0 ]]; then
      if raw_stubs="$(printf '%s\n' "${resp_body}" | naoko_core_openalex_authors_to_stubs -)"; then ok_cnt=1; else err_cnt=1; fi
    elif [[ "${rc}" -ne "${NAOKO_HTTP_NOT_FOUND}" ]]; then
      err_cnt=1
    fi
    if [[ -z "${raw_stubs}" ]]; then
      rc=0; resp_body="$(naoko_http_execute_engine "${src}" "openalex_authors" "-" "${orcid_q}" "" "" "" 1 "" "${u_ua}" "${u_ck}" "${v_dir}" "cited_by_count:desc" "${live_jar}" 2>/dev/null)" || rc=$?
      if [[ "${rc}" -eq 0 ]]; then
        if raw_stubs="$(printf '%s\n' "${resp_body}" | naoko_core_openalex_authors_to_stubs -)"; then ok_cnt=1; err_cnt=0; else err_cnt=1; fi
      else
        err_cnt=1
      fi
    fi
  fi
  if [[ -n "${raw_stubs}" ]]; then
    printf '%s\n' "${raw_stubs}"
    return 0
  fi
  [[ "${ok_cnt}" -gt 0 && "${err_cnt}" -eq 0 ]] && return "${NAOKO_DISC_NO_MATCH}"
  return 1
}

naoko_discover_paged_api() {
  local eng_id="$1" name_q="$2" aff_q="$3" cc_q="$4" max_k="$5" u_ua="$6" u_ck="$7" v_dir="$8" live_jar="${9:-}"
  local caps="" max_p=2 per_p=25 page=1 resp_body="" page_stubs="" acc="" raw_n=0 saw_raw=0 ok_p=0 src="${NAOKO_CONFIG_ENGINES:-@ram}"
  caps="$(naoko_engine_page_caps "${eng_id}")"
  max_p="${caps%%$'\t'*}"; per_p="${caps#*$'\t'}"
  while [[ "${page}" -le "${max_p}" ]]; do
    resp_body="$(naoko_http_execute_engine "${src}" "${eng_id}" "-" "${name_q}" "" "" "" "${page}" "" "${u_ua}" "${u_ck}" "${v_dir}" "cited_by_count:desc" "${live_jar}" 2>/dev/null)" || break
    if [[ "${eng_id}" == "openalex_authors" ]]; then
      page_stubs="$(printf '%s\n' "${resp_body}" | naoko_core_openalex_authors_to_stubs -)" || return 1
    else
      page_stubs="$(printf '%s\n' "${resp_body}" | naoko_core_s2_authors_to_stubs -)" || return 1
    fi
    ok_p=$((ok_p + 1))
    [[ -n "${page_stubs}" ]] || break
    saw_raw=1; acc="${acc:+${acc}$'\n'}${page_stubs}"
    if naoko_filter_stubs "${acc}" "${aff_q}" "${cc_q}" "${max_k}"; then return 0; fi
    raw_n="$(printf '%s\n' "${page_stubs}" | LC_ALL=C awk 'NF > 0 { c++ } END { print c + 0 }')"
    [[ "${raw_n}" -ge "${per_p}" ]] || break
    page=$((page + 1))
  done
  [[ "${saw_raw}" -eq 1 ]] && return 4
  [[ "${ok_p}" -gt 0 ]] && return "${NAOKO_DISC_NO_MATCH}"
  return 1
}

naoko_discover_stubs() {
  local name_q="$1" orcid_q="$2" oa_q="$3" aff_q="$4" cc_q="$5" max_k="$6" browser_on="$7" u_ua="$8" u_ck="$9" v_dir="${10}" live_jar="${11:-}"
  local resp_body="" raw_stubs="" gs_snips="" rc=0 ok_cnt=0 err_cnt=0 had_stubs=0 src="${NAOKO_CONFIG_ENGINES:-@ram}"
  if [[ -n "${oa_q}" || -n "${orcid_q}" ]]; then
    rc=0; raw_stubs="$(naoko_discover_by_id "${orcid_q}" "${oa_q}" "${u_ua}" "${u_ck}" "${v_dir}" "${live_jar}")" || rc=$?
    if [[ "${rc}" -eq 0 || "${rc}" -eq "${NAOKO_DISC_NO_MATCH}" ]]; then ok_cnt=1; else err_cnt=1; fi
    if [[ -n "${raw_stubs}" ]]; then
      had_stubs=1; naoko_filter_stubs "${raw_stubs}" "${aff_q}" "${cc_q}" "${max_k}" && return 0
      raw_stubs=""
    fi
    if [[ -z "${name_q}" ]]; then
      [[ "${had_stubs}" -eq 1 ]] && return "${NAOKO_DISC_NO_MATCH}"
      return "${rc}"
    fi
  fi
  if [[ -n "${name_q}" ]]; then
    rc=0; naoko_discover_paged_api "openalex_authors" "${name_q}" "${aff_q}" "${cc_q}" "${max_k}" "${u_ua}" "${u_ck}" "${v_dir}" "${live_jar}" || rc=$?
    [[ "${rc}" -eq 0 ]] && return 0
    if [[ "${rc}" -eq 4 ]]; then had_stubs=1; ok_cnt=$((ok_cnt + 1))
    elif [[ "${rc}" -eq "${NAOKO_DISC_NO_MATCH}" ]]; then ok_cnt=$((ok_cnt + 1))
    else err_cnt=$((err_cnt + 1)); fi

    rc=0; naoko_discover_paged_api "semanticscholar_author_search" "${name_q}" "${aff_q}" "${cc_q}" "${max_k}" "${u_ua}" "${u_ck}" "${v_dir}" "${live_jar}" || rc=$?
    [[ "${rc}" -eq 0 ]] && return 0
    if [[ "${rc}" -eq 4 ]]; then had_stubs=1; ok_cnt=$((ok_cnt + 1))
    elif [[ "${rc}" -eq "${NAOKO_DISC_NO_MATCH}" ]]; then ok_cnt=$((ok_cnt + 1))
    elif [[ "${ok_cnt}" -eq 0 || -n "${S2_API_KEY:-}" ]]; then err_cnt=$((err_cnt + 1)); fi
  fi
  if [[ "${browser_on}" == "1" && -n "${name_q}" ]]; then
    rc=0; resp_body="$(naoko_http_execute_engine "${src}" "google_scholar_profiles" "-" "${name_q}" "" "" "" 1 "" "${u_ua}" "${u_ck}" "${v_dir}" "cited_by_count:desc" "${live_jar}" 2>/dev/null)" || rc=$?
    if [[ "${rc}" -eq 0 ]]; then
      ok_cnt=$((ok_cnt + 1))
      gs_snips="$(printf '%s\n' "${resp_body}" | naoko_http_parse_html_snippets "html:gscholar_authors" "-" 2>/dev/null || true)"
      [[ -n "${gs_snips}" ]] && raw_stubs="$(printf '%s\n' "${gs_snips}" \
        | _NK_NM="${name_q}" LC_ALL=C awk -F '\t' '
          NF >= 3 && $2 ~ /^[A-Za-z0-9_-]+$/ && length($2) >= 6 && length($2) <= 32 {
            printf "GS:%s\t%s\tunknown\t%s\tunknown\t0\t0\t0\t0\tgeneral\n",
              $2, ($4 != "" ? $4 : ENVIRON["_NK_NM"]), ($3 != "" ? $3 : "unknown")
          }')"
      if [[ -n "${raw_stubs}" ]]; then
        had_stubs=1; naoko_filter_stubs "${raw_stubs}" "${aff_q}" "${cc_q}" "${max_k}" && return 0
      fi
    else
      err_cnt=$((err_cnt + 1))
    fi
  fi
  [[ "${had_stubs}" -eq 1 || ( "${ok_cnt}" -gt 0 && "${err_cnt}" -eq 0 ) ]] && return "${NAOKO_DISC_NO_MATCH}"
  return 1
}

naoko_fetch_gs_works() {
  local author_id="$1" u_ua="$2" u_ck="$3" v_dir="$4" author_name="${5:-}" live_jar="${6:-}"
  local gs_id="${author_id#GS:}" caps="" max_p=2 per_p=100 page=1 resp_body="" chunk="" raw_cnt=0 src="${NAOKO_CONFIG_ENGINES:-@ram}"
  case "${gs_id}" in ''|*[!A-Za-z0-9_-]*) return 1 ;; esac
  [[ "${#gs_id}" -ge 6 && "${#gs_id}" -le 32 ]] || return 1
  caps="$(naoko_engine_page_caps "google_scholar_works")"
  max_p="${caps%%$'\t'*}"; per_p="${caps#*$'\t'}"
  while [[ "${page}" -le "${max_p}" ]]; do
    resp_body="$(naoko_http_execute_engine "${src}" "google_scholar_works" \
      "-" "" "" "${gs_id}" "" "${page}" "" "${u_ua}" "${u_ck}" "${v_dir}" "cited_by_count:desc" "${live_jar}" 2>/dev/null)" || return 1
    chunk="$(printf '%s\n' "${resp_body}" | naoko_http_parse_html_snippets "html:gscholar_works" "-" "${author_name}" 2>/dev/null)" || return 1
    [[ -n "${chunk}" ]] && printf '%s\n' "${chunk}"
    raw_cnt="$(printf '%s\n' "${chunk}" | LC_ALL=C awk 'NF >= 6 { c++ } END { print c + 0 }')"
    [[ "${raw_cnt}" -ge "${per_p}" ]] || break
    page=$((page + 1))
  done
  return 0
}

naoko_fetch_works_for_author() {
  local author_id="$1" u_ua="$2" u_ck="$3" v_dir="$4" author_name="${5:-}" live_jar="${6:-}"
  local raw_stream="" dedup_out="" first_ln="" rc=0
  _NK_FETCHED_WORKS=""; _NK_FETCHED_HT="0:0"
  case "${author_id}" in
    GS:*) raw_stream="$(naoko_fetch_gs_works "${author_id}" "${u_ua}" "${u_ck}" "${v_dir}" "${author_name}" "${live_jar}")" || rc=$? ;;
    S2:*) raw_stream="$(naoko_fetch_s2_works "${author_id}" "${u_ua}" "${u_ck}" "${v_dir}" "${live_jar}")" || rc=$? ;;
    *)    raw_stream="$(naoko_fetch_oa_works "${author_id}" "${u_ua}" "${u_ck}" "${v_dir}" "${live_jar}")" || rc=$? ;;
  esac
  [[ "${rc}" -eq 0 ]] || return 1
  naoko_unpack_dedup_works "${raw_stream}"
}

naoko_unpack_dedup_works() {
  local raw_stream="${1:-}" dedup_out="" first_ln=""
  _NK_FETCHED_WORKS=""; _NK_FETCHED_HT="0:0"
  [[ -n "${raw_stream}" ]] || return 0
  dedup_out="$(printf '%s\n' "${raw_stream}" | naoko_dedup_works_tsv)"
  case "${dedup_out}" in
    '#HT_STRATA'$'\t'*)
      first_ln="${dedup_out%%$'\n'*}"; _NK_FETCHED_HT="${first_ln#*$'\t'}"
      case "${dedup_out}" in *$'\n'*) _NK_FETCHED_WORKS="${dedup_out#*$'\n'}" ;; *) _NK_FETCHED_WORKS="" ;; esac ;;
    *) _NK_FETCHED_WORKS="${dedup_out}" ;;
  esac
}

naoko_engine_page_caps() {
  local eng_id="$1" erow="" max_p="" per_p="" src="${NAOKO_CONFIG_ENGINES:-@ram}"
  erow="$(naoko_http_load_engine_row "${src}" "${eng_id}" 2>/dev/null || true)"
  naoko_core_tsv_split "${erow}"
  max_p="${_NK_COLS[21]:-}"; per_p="${_NK_COLS[22]:-}"
  naoko_core_validate_uint_range "${max_p}" 1 20 || max_p=5
  naoko_core_validate_uint_range "${per_p}" 1 1000 || per_p=100
  printf '%s\t%s\n' "${max_p}" "${per_p}"
}

naoko_dedup_works_tsv() {
  LC_ALL=C awk -F '\t' -v cap="${NAOKO_MODEL_MAX_WORKS}" '
    /^#HT_META\t/ { ht_tot = $2 + 0; next }
    /^#HT_TOP_END$/ { ht_top = n + 0; next }
    /^#META\t/ { next }
    NF >= 6 && $1 != "" && !seen[$1]++ {
      n++
      if (n <= (cap + 0)) { W[n] = $0 }
    }
    END {
      if (ht_tot > 0 && ht_top > 0) { printf "#HT_STRATA\t%d:%d\n", ht_tot, ht_top }
      lim = (n < (cap + 0)) ? n : (cap + 0)
      for (i = 1; i <= lim; i++) { print W[i] }
    }'
}

naoko_fetch_s2_works() {
  local author_id="$1" u_ua="$2" u_ck="$3" v_dir="$4" live_jar="${5:-}"
  local s2_id="${author_id#S2:}" caps="" max_p=5 per_p=100 page=1 resp_body="" chunk="" mline="" raw_cnt=0 src="${NAOKO_CONFIG_ENGINES:-@ram}"
  caps="$(naoko_engine_page_caps "semanticscholar_author_papers")"
  max_p="${caps%%$'\t'*}"; per_p="${caps#*$'\t'}"
  while [[ "${page}" -le "${max_p}" ]]; do
    resp_body="$(naoko_http_execute_engine "${src}" "semanticscholar_author_papers" \
      "-" "" "" "${s2_id}" "" "${page}" "" "${u_ua}" "${u_ck}" "${v_dir}" "cited_by_count:desc" "${live_jar}" 2>/dev/null)" || return 1
    chunk="$(printf '%s\n' "${resp_body}" | naoko_core_s2_papers_to_tsv - "${author_id}" 1 "${page}" 2>/dev/null)" || return 1
    mline="${chunk%%$'\n'*}"
    raw_cnt="${mline#*$'\t'}"
    printf '%s\n' "${chunk}"
    [[ "${raw_cnt}" -ge "${per_p}" ]] || break
    page=$((page + 1))
  done
  return 0
}

naoko_fetch_oa_page() {
  local author_id="$1" page="$2" sort_by="$3" u_ua="$4" u_ck="$5" v_dir="$6" live_jar="${7:-}" resp_body="" src="${NAOKO_CONFIG_ENGINES:-@ram}"
  resp_body="$(naoko_http_execute_engine "${src}" "openalex_works" "-" \
    "" "" "${author_id}" "" "${page}" "" "${u_ua}" "${u_ck}" "${v_dir}" "${sort_by}" "${live_jar}" 2>/dev/null)" || return 1
  printf '%s\n' "${resp_body}" | naoko_core_openalex_works_to_tsv - "${author_id}" 1 2>/dev/null
}

naoko_fetch_oa_works() {
  local author_id="$1" u_ua="$2" u_ck="$3" v_dir="$4" live_jar="${5:-}"
  local caps="" max_p=5 per_p=200 chunk="" mline="" rest="" raw_cnt=0 meta_cnt=0 min_c=0
  caps="$(naoko_engine_page_caps "openalex_works")"
  max_p="${caps%%$'\t'*}"; per_p="${caps#*$'\t'}"
  chunk="$(naoko_fetch_oa_page "${author_id}" 1 "cited_by_count:desc" "${u_ua}" "${u_ck}" "${v_dir}" "${live_jar}")" || return 1
  mline="${chunk%%$'\n'*}"; rest="${mline#*$'\t'}"
  raw_cnt="${rest%%$'\t'*}"; rest="${rest#*$'\t'}"
  meta_cnt="${rest%%$'\t'*}"; min_c="${rest#*$'\t'}"
  printf '%s\n' "${chunk}"
  [[ "${raw_cnt}" -ge "${per_p}" && "${max_p}" -ge 2 ]] || return 0

  local budget=$((max_p * per_p)) used_p=1 rpage=1 page=2 req_p=2 sort_mode=""
  if [[ "${meta_cnt}" -gt "${budget}" ]]; then
    printf '#HT_META\t%d\n' "${meta_cnt}"
    if [[ "${min_c}" -ge 10 && "${max_p}" -ge 4 ]]; then
      chunk="$(naoko_fetch_oa_page "${author_id}" 2 "cited_by_count:desc" "${u_ua}" "${u_ck}" "${v_dir}" "${live_jar}")" || return 1
      printf '%s\n' "${chunk}"; used_p=2
    fi
    printf '#HT_TOP_END\n'
    while [[ "${rpage}" -le $((max_p - used_p)) ]]; do
      chunk="$(naoko_fetch_oa_page "${author_id}" "${rpage}" "publication_year:desc" "${u_ua}" "${u_ck}" "${v_dir}" "${live_jar}")" || return 1
      mline="${chunk%%$'\n'*}"; rest="${mline#*$'\t'}"; raw_cnt="${rest%%$'\t'*}"
      printf '%s\n' "${chunk}"
      [[ "${raw_cnt}" -ge "${per_p}" ]] || break
      rpage=$((rpage + 1))
    done
    return 0
  fi

  while [[ "${page}" -le "${max_p}" ]]; do
    sort_mode="cited_by_count:desc"; req_p="${page}"
    if [[ "${meta_cnt}" -eq 0 && "${page}" -eq "${max_p}" ]]; then
      sort_mode="publication_year:desc"; req_p=1
    fi
    chunk="$(naoko_fetch_oa_page "${author_id}" "${req_p}" "${sort_mode}" "${u_ua}" "${u_ck}" "${v_dir}" "${live_jar}")" || return 1
    mline="${chunk%%$'\n'*}"; rest="${mline#*$'\t'}"; raw_cnt="${rest%%$'\t'*}"
    printf '%s\n' "${chunk}"
    [[ "${raw_cnt}" -ge "${per_p}" ]] || break
    page=$((page + 1))
  done
}

naoko_collect_web_snippets() {
  local subj_name="$1" orc_h="$2" aff_h="$3" fld_h="$4" browser_on="$5" u_ua="$6" u_ck="$7" v_dir="$8" live_jar="${9:-}"
  local p_src="${NAOKO_CONFIG_PROMPTS:-@ram}" e_src="${NAOKO_CONFIG_ENGINES:-@ram}"
  naoko_core_interpolate_prompt "${p_src}" "web_query_cv_v1" "-" \
    "${subj_name}" "5" "${orc_h}" "${aff_h}" "${fld_h}" "default_general" "" >/dev/null || return 1
  local q_str="${_NK_PROMPT_USR}" req_json="" resp_body="" eng="" cols="" caps="" per_p="" snips=""
  for eng in tavily_search exa_search; do
    cols="title,url,content"
    [[ "${eng}" == "exa_search" ]] && cols="title,url,text"
    caps="$(naoko_engine_page_caps "${eng}")"; per_p="${caps#*$'\t'}"
    req_json="$(naoko_json_build_llm_payload "${eng}" "" "" "${q_str}" "0.0" "${per_p}" 2>/dev/null)" || continue
    if resp_body="$(naoko_http_execute_engine "${e_src}" "${eng}" "-" "${q_str}" "" "" "" 1 "${req_json}" "${u_ua}" "${u_ck}" "${v_dir}" "cited_by_count:desc" "${live_jar}" 2>/dev/null)"; then
      snips="$(printf '%s\n' "${resp_body}" | naoko_json_query_table ".results" "${cols}" - 2>/dev/null | LC_ALL=C awk -F '\t' '$1 != "" || $2 != "" || $3 != ""' || true)"
      [[ -n "${snips}" ]] && { printf '%s\n' "${snips}"; return 0; }
    fi
  done
  if resp_body="$(naoko_http_execute_engine "${e_src}" "brave_web_search" "-" "${q_str}" "" "" "" 1 "" "${u_ua}" "${u_ck}" "${v_dir}" "cited_by_count:desc" "${live_jar}" 2>/dev/null)"; then
    snips="$(printf '%s\n' "${resp_body}" | naoko_json_query_table ".web.results" "title,url,description" - 2>/dev/null | LC_ALL=C awk -F '\t' '$1 != "" || $2 != "" || $3 != ""' || true)"
    [[ -n "${snips}" ]] && { printf '%s\n' "${snips}"; return 0; }
  fi
  if [[ "${browser_on}" == "1" ]]; then
    if resp_body="$(naoko_http_execute_engine "${e_src}" "duckduckgo_html" "-" "${q_str}" "" "" "" 1 "" "${u_ua}" "${u_ck}" "${v_dir}" "cited_by_count:desc" "${live_jar}" 2>/dev/null)"; then
      snips="$(printf '%s\n' "${resp_body}" | naoko_http_parse_html_snippets "html:ddg_results" "-" 2>/dev/null || true)"
      [[ -n "${snips}" ]] && { printf '%s\n' "${snips}"; return 0; }
    fi
  fi
  return 1
}

naoko_try_llm_enrichment() {
  local forced_eng="$1" subj_name="$2" max_k="$3" orc_h="$4" aff_h="$5" fld_h="$6" stubs_tsv="$7" browser_on="$8" u_ua="$9" u_ck="${10}" v_dir="${11}" live_jar="${12:-}"
  local allowed_flds="" snips="" tmpl_id="cv_disambiguate_v1" temp="0.0" max_toks="1536" sys_txt="" usr_txt=""
  local p_src="${NAOKO_CONFIG_PROMPTS:-@ram}" e_src="${NAOKO_CONFIG_ENGINES:-@ram}"
  naoko_core_prime_prompts "${p_src}" || return 1
  allowed_flds="$(naoko_allowed_fields_csv)"
  if [[ "${13:-0}" == "1" ]]; then snips="${14:-}"
  else snips="$(naoko_collect_web_snippets "${subj_name}" "${orc_h}" "${aff_h}" "${fld_h}" "${browser_on}" "${u_ua}" "${u_ck}" "${v_dir}" "${live_jar}" || true)"; fi
  [[ -n "${snips}" ]] && tmpl_id="snippet_to_profile_v1"

  naoko_core_interpolate_prompt "${p_src}" "${tmpl_id}" "-" \
    "${subj_name}" "${max_k}" "${orc_h}" "${aff_h}" "${fld_h}" "${allowed_flds}" "${stubs_tsv}" "${snips}" >/dev/null || return 1
  temp="${_NK_PROMPT_TEMP}"; max_toks="${_NK_PROMPT_MAX_TOKS}"
  sys_txt="${_NK_PROMPT_SYS}"; usr_txt="${_NK_PROMPT_USR}"

  local engines_list="openrouter_online perplexity_sonar gemini_grounded openai_responses_search"
  [[ -n "${forced_eng}" ]] && engines_list="${forced_eng}"
  local eng="" erow="" menv="" dmod="" mod_name="" x_path="" post_json="" resp_body="" rc=0 llm_txt=""
  for eng in ${engines_list}; do
    erow="$(naoko_http_load_engine_row "${e_src}" "${eng}" 2>/dev/null || true)"
    [[ -n "${erow}" ]] || continue
    naoko_core_tsv_split "${erow}"
    menv="${_NK_COLS[14]:-}"; dmod="${_NK_COLS[15]:-}"; x_path="${_NK_COLS[23]:-}"; mod_name="${dmod}"
    if naoko_http_is_env_ident "${menv}" && [[ -n "${!menv:-}" ]]; then mod_name="${!menv}"; fi
    post_json="$(naoko_json_build_llm_payload "${eng}" "${mod_name}" "${sys_txt}" "${usr_txt}" "${temp}" "${max_toks}")" || continue
    rc=0
    resp_body="$(naoko_http_execute_engine "${e_src}" "${eng}" "-" "${subj_name}" "" "" "" 1 "${post_json}" "${u_ua}" "${u_ck}" "${v_dir}" "cited_by_count:desc" "${live_jar}" 2>/dev/null)" || rc=$?
    [[ "${rc}" -eq "${NAOKO_HTTP_SKIP_NO_AUTH}" || "${rc}" -ne 0 ]] && continue
    llm_txt="$(printf '%s\n' "${resp_body}" | naoko_json_extract_llm_text "${x_path}" - 2>/dev/null || true)"
    if [[ -n "${llm_txt}" ]]; then
      naoko_json_parse_enrichment_tsv "${llm_txt}" "${allowed_flds}" && return 0
    fi
  done
  return 1
}

naoko_merge_candidate_meta() {
  local stub_row="$1" eline="$2" fld_opt="$3" deg_opt="$4" pdoc_opt="$5" hon_opt="$6" py_opt="$7" brd_opt="$8" gr_opt="$9"
  naoko_core_tsv_split "${stub_row}"
  local aid="${_NK_COLS[1]:-}" nm="${_NK_COLS[2]:-}" orc="${_NK_COLS[3]:-}"
  local aff="${_NK_COLS[4]:-}" cc="${_NK_COLS[5]:-}" f_asjc="${_NK_COLS[9]:-}"
  local top="${_NK_COLS[10]:-}" e_orc="" e_aff="" e_fld=""
  local fhint="${fld_opt}" deg="${deg_opt:-unknown}" pdoc="${pdoc_opt:-unknown}"
  local hon="${hon_opt:-unknown}" py="${py_opt:--1}" brd="${brd_opt:-none}"
  local rnk="unknown" gr="${gr_opt:-0}" conf="0.85" sec="unknown"
  if [[ -n "${eline}" ]]; then
    naoko_core_tsv_split "${eline}"
    e_orc="${_NK_COLS[3]:-}"; e_aff="${_NK_COLS[4]:-}"; e_fld="${_NK_COLS[6]:-}"
    [[ "${orc}" == "unknown" && -n "${e_orc}" && "${e_orc}" != "unknown" ]] && orc="${e_orc}"
    [[ "${aff}" == "unknown" && -n "${e_aff}" && "${e_aff}" != "unknown" ]] && aff="${e_aff}"
    if [[ "${fhint}" == "auto" && -n "${e_fld}" && "${e_fld}" != "unknown" \
       && "${e_fld}" != "default_general" && "${e_fld}" != "auto" ]]; then
      fhint="${e_fld}"
    fi
    sec="${_NK_COLS[7]:-}"
    [[ -z "${deg_opt}" ]]  && deg="${_NK_COLS[8]:-}"
    [[ -z "${pdoc_opt}" ]] && pdoc="${_NK_COLS[9]:-}"
    [[ -z "${hon_opt}" ]]  && hon="${_NK_COLS[10]:-}"
    [[ -z "${py_opt}" ]]   && py="${_NK_COLS[11]:-}"
    [[ -z "${brd_opt}" ]]  && brd="${_NK_COLS[12]:-}"
    rnk="${_NK_COLS[13]:-}"
    [[ -z "${gr_opt}" ]]   && gr="${_NK_COLS[14]:-}"
    conf="${_NK_COLS[15]:-}"
  fi
  if [[ "${fhint}" == "auto" ]]; then
    if [[ "${f_asjc}" != "0" && -n "${top}" && "${top}" != "general" ]]; then
      fhint="${f_asjc}:${top}"
    elif [[ "${f_asjc}" != "0" ]]; then
      fhint="${f_asjc}"
    elif [[ -n "${top}" && "${top}" != "general" ]]; then
      fhint="${top}"
    fi
  fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "${aid}" "${nm}" "${orc}" "${aff}" "${cc}" "${fhint}" "${sec}" \
    "${deg}" "${pdoc}" "${hon}" "${py}" "${brd}" "${rnk}" "${gr}" "${conf}"
}

naoko_has_snippet_provider() {
  local browser_on="${1:-0}"
  [[ -n "${TAVILY_API_KEY:-}" || -n "${EXA_API_KEY:-}" || -n "${BRAVE_API_KEY:-}" || "${browser_on}" == "1" ]]
}

naoko_has_llm_provider() {
  local no_llm="${1:-0}" forced_eng="${2:-}"
  [[ "${no_llm}" != "1" ]] || return 1
  [[ -n "${forced_eng}" || -n "${OPENROUTER_API_KEY:-}" || -n "${PERPLEXITY_API_KEY:-}" \
     || -n "${GEMINI_API_KEY:-}" || -n "${OPENAI_API_KEY:-}" ]]
}

naoko_tier1_pool_task() {
  local tid="$1" rc=0
  if [[ "${tid}" -eq 1 ]]; then
    _NAOKO_HTTP_UI_TID=1; _NAOKO_HTTP_UI_STAGE="OpenAlex / S2"
    naoko_parallel_status 1 10 "OpenAlex / S2"
    naoko_discover_stubs "${_NK_P_NAME}" "${_NK_P_ORC}" "${_NK_P_OA}" "${_NK_P_AFF}" \
      "${_NK_P_CC}" "${_NK_P_MAXK}" "${_NK_P_BRW}" "${_NK_P_UA}" "${_NK_P_CK}" "${_NK_P_VDIR}" "${_NK_P_JAR}" || rc=$?
    _NAOKO_HTTP_UI_TID=0
    if [[ "${rc}" -eq 0 ]]; then naoko_parallel_status 1 100 "done"; fi
    return "${rc}"
  fi
  _NAOKO_HTTP_UI_TID=2; _NAOKO_HTTP_UI_STAGE="web search"
  naoko_parallel_status 2 10 "web search"
  naoko_collect_web_snippets "${_NK_P_NAME}" "${_NK_P_ORC}" "${_NK_P_AFF}" "${_NK_P_FLD}" \
    "${_NK_P_BRW}" "${_NK_P_UA}" "${_NK_P_CK}" "${_NK_P_VDIR}" "${_NK_P_JAR}" || true
  _NAOKO_HTTP_UI_TID=0
  naoko_parallel_status 2 100 "done"
}

naoko_run_tier1_discovery() {
  local j_http="$1" pace_on="$2" no_llm="$3" forced_eng="$4" show_ui="${5:-0}" rc=0 n_t1=1
  _NK_T1_STUBS=""; _NK_T1_SNIPS=""; _NK_T1_SNIPS_DONE=0
  if [[ -n "${_NAOKO_PARALLEL_SH_LOADED:-}" ]]; then
    naoko_parallel_reset
    _NP_TASK_WEIGHT[1]=100; _NP_TASK_LABEL[1]="Bibliometric graph"; _NP_TASK_DET[1]=0
    if [[ "${j_http}" -ge 2 && -n "${_NK_P_NAME}" ]] \
       && naoko_has_llm_provider "${no_llm}" "${forced_eng}" \
       && naoko_has_snippet_provider "${_NK_P_BRW}"; then
      n_t1=2; _NP_TASK_WEIGHT[2]=80; _NP_TASK_LABEL[2]="Web CV snippets"; _NP_TASK_DET[2]=0
    fi
    if naoko_parallel_run_pool "${j_http}" "${n_t1}" naoko_tier1_pool_task "${pace_on}" "${show_ui}" 0; then
      _NK_T1_STUBS="${_NP_OUT[1]:-}"
      if [[ "${n_t1}" -eq 2 ]]; then _NK_T1_SNIPS="${_NP_OUT[2]:-}"; _NK_T1_SNIPS_DONE=1; fi
      return "${_NP_RC[1]:-1}"
    fi
  fi
  _NK_T1_STUBS="$(naoko_discover_stubs "${_NK_P_NAME}" "${_NK_P_ORC}" "${_NK_P_OA}" "${_NK_P_AFF}" \
    "${_NK_P_CC}" "${_NK_P_MAXK}" "${_NK_P_BRW}" "${_NK_P_UA}" "${_NK_P_CK}" "${_NK_P_VDIR}" "${_NK_P_JAR}")" || rc=$?
  return "${rc}"
}

naoko_parse_meta_line() {
  local chunk="${1:-}" mline=""
  _NK_OA_RAW=0; _NK_OA_META=0; _NK_OA_MINC=0
  mline="${chunk%%$'\n'*}"
  case "${mline}" in '#META'$'\t'*) ;; *) return 0 ;; esac
  naoko_core_tsv_split "${mline}"
  _NK_OA_RAW="${_NK_COLS[2]:-0}"; _NK_OA_META="${_NK_COLS[3]:-0}"; _NK_OA_MINC="${_NK_COLS[4]:-0}"
}

naoko_add_tier2_task() {
  _NK_T2_N=$((_NK_T2_N + 1))
  _NK_T2_KIND[${_NK_T2_N}]="$1"; _NK_T2_CAND[${_NK_T2_N}]="$2"; _NK_T2_PAGE[${_NK_T2_N}]="$3"
  _NP_TASK_WEIGHT[${_NK_T2_N}]="$4"; _NP_TASK_LABEL[${_NK_T2_N}]="$5"; _NP_TASK_SERIAL[${_NK_T2_N}]="${6:-}"; _NP_TASK_DET[${_NK_T2_N}]="${7:-1}"
}

naoko_schedule_tier2_tasks() {
  local n_stubs="$1" run_llm="$2" s=1 p=1 p_cnt=1 lbl=""
  local oa_caps="" oa_mp=5 oa_pp=200 oa_bud=1000 s2_caps="" s2_mp=5 s2_pp=100 aid="" nm="" wcnt=0
  oa_caps="$(naoko_engine_page_caps "openalex_works")"; oa_mp="${oa_caps%%$'\t'*}"; oa_pp="${oa_caps#*$'\t'}"
  oa_bud=$((oa_mp * oa_pp))
  s2_caps="$(naoko_engine_page_caps "semanticscholar_author_papers")"; s2_mp="${s2_caps%%$'\t'*}"; s2_pp="${s2_caps#*$'\t'}"
  naoko_parallel_reset
  _NK_T2_N=0; _NK_T2_LLM_TID=0; _NK_T2_KIND=(); _NK_T2_CAND=(); _NK_T2_PAGE=()
  while [[ "${s}" -le "${n_stubs}" ]]; do
    aid="${_NK_ST_AID[${s}]}"; nm="${_NK_ST_NM[${s}]}"; wcnt="${_NK_ST_WC[${s}]:-0}"
    case "${wcnt}" in ''|*[!0-9]*) wcnt=0 ;; esac
    case "${aid}" in
      GS:*) naoko_add_tier2_task "gs_full" "${s}" 1 200 "${nm}" "scholar.google.com" 0 ;;
      S2:*)
        if [[ "${wcnt}" -ge 1 ]]; then
          p_cnt=$(( (wcnt + s2_pp - 1) / s2_pp )); if [[ "${p_cnt}" -gt "${s2_mp}" ]]; then p_cnt="${s2_mp}"; fi
          p=1
          while [[ "${p}" -le "${p_cnt}" ]]; do
            lbl="${nm}"; if [[ "${p_cnt}" -gt 1 ]]; then lbl="${nm} p${p}/${p_cnt}"; fi
            naoko_add_tier2_task "s2_page" "${s}" "${p}" "${s2_pp}" "${lbl}"; p=$((p + 1))
          done
        else naoko_add_tier2_task "s2_full" "${s}" 1 150 "${nm}" "" 0; fi ;;
      *)
        if [[ "${wcnt}" -gt "${oa_bud}" ]]; then
          naoko_add_tier2_task "oa_cited" "${s}" 1 "${oa_pp}" "${nm} (cited)"
          naoko_add_tier2_task "oa_recent" "${s}" 1 "${oa_pp}" "${nm} (recent)"
        elif [[ "${wcnt}" -ge 1 ]]; then
          p_cnt=$(( (wcnt + oa_pp - 1) / oa_pp )); if [[ "${p_cnt}" -gt "${oa_mp}" ]]; then p_cnt="${oa_mp}"; fi
          p=1
          while [[ "${p}" -le "${p_cnt}" ]]; do
            lbl="${nm}"; if [[ "${p_cnt}" -gt 1 ]]; then lbl="${nm} p${p}/${p_cnt}"; fi
            naoko_add_tier2_task "oa_cited" "${s}" "${p}" "${oa_pp}" "${lbl}"; p=$((p + 1))
          done
        else naoko_add_tier2_task "oa_full" "${s}" 1 200 "${nm}" "" 0; fi ;;
    esac
    s=$((s + 1))
  done
  if [[ "${run_llm}" == "1" ]]; then
    naoko_add_tier2_task "llm_enr" 0 1 500 "CV credentials" "" 0; _NK_T2_LLM_TID="${_NK_T2_N}"
  fi
}

naoko_tier2_pool_task() {
  local tid="$1" kind="${_NK_T2_KIND[$1]}" c="${_NK_T2_CAND[$1]}" pg="${_NK_T2_PAGE[$1]}"
  local aid="" nm="" s2_id="" resp="" stg="" src="${NAOKO_CONFIG_ENGINES:-@ram}"
  if [[ "${c}" -gt 0 ]]; then aid="${_NK_ST_AID[${c}]}"; nm="${_NK_ST_NM[${c}]}"; fi
  _NAOKO_HTTP_UI_TID="${tid}"
  case "${kind}" in
    oa_cited)
      stg="OpenAlex p${pg}"; _NAOKO_HTTP_UI_STAGE="${stg}"; naoko_parallel_status "${tid}" 8 "${stg}"
      naoko_fetch_oa_page "${aid}" "${pg}" "cited_by_count:desc" "${_NK_P_UA}" "${_NK_P_CK}" "${_NK_P_VDIR}" "${_NK_P_JAR}" || return 1
      naoko_parallel_status "${tid}" 100 "${stg}" ;;
    oa_recent)
      stg="OpenAlex recent"; _NAOKO_HTTP_UI_STAGE="${stg}"; naoko_parallel_status "${tid}" 8 "${stg}"
      naoko_fetch_oa_page "${aid}" "${pg}" "publication_year:desc" "${_NK_P_UA}" "${_NK_P_CK}" "${_NK_P_VDIR}" "${_NK_P_JAR}" || return 1
      naoko_parallel_status "${tid}" 100 "${stg}" ;;
    oa_full)
      stg="OpenAlex works"; _NAOKO_HTTP_UI_STAGE="${stg}"; naoko_parallel_status "${tid}" 8 "${stg}"
      naoko_fetch_oa_works "${aid}" "${_NK_P_UA}" "${_NK_P_CK}" "${_NK_P_VDIR}" "${_NK_P_JAR}" || return 1
      naoko_parallel_status "${tid}" 100 "${stg}" ;;
    s2_page)
      s2_id="${aid#S2:}"; stg="S2 p${pg}"; _NAOKO_HTTP_UI_STAGE="${stg}"; naoko_parallel_status "${tid}" 8 "${stg}"
      resp="$(naoko_http_execute_engine "${src}" "semanticscholar_author_papers" "-" "" "" "${s2_id}" "" "${pg}" "" "${_NK_P_UA}" "${_NK_P_CK}" "${_NK_P_VDIR}" "cited_by_count:desc" "${_NK_P_JAR}" 2>/dev/null)" || return 1
      printf '%s\n' "${resp}" | naoko_core_s2_papers_to_tsv - "${aid}" 1 "${pg}" 2>/dev/null || return 1
      naoko_parallel_status "${tid}" 100 "${stg}" ;;
    s2_full)
      stg="S2 works"; _NAOKO_HTTP_UI_STAGE="${stg}"; naoko_parallel_status "${tid}" 8 "${stg}"
      naoko_fetch_s2_works "${aid}" "${_NK_P_UA}" "${_NK_P_CK}" "${_NK_P_VDIR}" "${_NK_P_JAR}" || return 1
      naoko_parallel_status "${tid}" 100 "${stg}" ;;
    gs_full)
      stg="Scholar works"; _NAOKO_HTTP_UI_STAGE="${stg}"; naoko_parallel_status "${tid}" 8 "${stg}"
      naoko_fetch_gs_works "${aid}" "${_NK_P_UA}" "${_NK_P_CK}" "${_NK_P_VDIR}" "${nm}" "${_NK_P_JAR}" || return 1
      naoko_parallel_status "${tid}" 100 "${stg}" ;;
    llm_enr)
      stg="CV search-LLM"; _NAOKO_HTTP_UI_STAGE="${stg}"; naoko_parallel_status "${tid}" 8 "${stg}"
      naoko_try_llm_enrichment "${_NK_P_FENG}" "${_NK_P_QLBL}" "${_NK_P_MAXK}" "${_NK_P_ORC}" "${_NK_P_AFF}" \
        "${_NK_P_FLD}" "${_NK_T2_LLM_STUBS:-${_NK_T1_STUBS}}" "${_NK_P_BRW}" "${_NK_P_UA}" "${_NK_P_CK}" "${_NK_P_VDIR}" "${_NK_P_JAR}" \
        "${_NK_T1_SNIPS_DONE}" "${_NK_T1_SNIPS}" || true
      naoko_parallel_status "${tid}" 100 "${stg}" ;;
  esac
  _NAOKO_HTTP_UI_TID=0
}

naoko_reassemble_oa_strat() {
  local aid="$1" c1_out="$2" c2_out="$3" r1_out="$4" has_r1="$5" max_p="$6" per_p="$7" wcnt="$8"
  local meta_c=0 min_c=0 used_p=1 rpage=1 raw_r=0 chunk=""
  naoko_parse_meta_line "${c1_out}"; meta_c="${_NK_OA_META}"; min_c="${_NK_OA_MINC}"
  if [[ "${meta_c}" -le $((max_p * per_p)) ]]; then meta_c="${wcnt}"; fi
  printf '#HT_META\t%d\n%s\n' "${meta_c}" "${c1_out}"
  if [[ "${min_c}" -ge 10 && "${max_p}" -ge 4 ]]; then
    if [[ -n "${c2_out}" ]]; then chunk="${c2_out}"
    else chunk="$(naoko_fetch_oa_page "${aid}" 2 "cited_by_count:desc" "${_NK_P_UA}" "${_NK_P_CK}" "${_NK_P_VDIR}" "${_NK_P_JAR}")" || return 1; fi
    printf '%s\n' "${chunk}"; used_p=2
  fi
  printf '#HT_TOP_END\n'
  if [[ "${has_r1}" == "1" ]]; then
    printf '%s\n' "${r1_out}"
    naoko_parse_meta_line "${r1_out}"; raw_r="${_NK_OA_RAW}"
    [[ "${raw_r}" -ge "${per_p}" ]] || return 0
    rpage=2
  fi
  while [[ "${rpage}" -le $((max_p - used_p)) ]]; do
    chunk="$(naoko_fetch_oa_page "${aid}" "${rpage}" "publication_year:desc" "${_NK_P_UA}" "${_NK_P_CK}" "${_NK_P_VDIR}" "${_NK_P_JAR}")" || return 1
    naoko_parse_meta_line "${chunk}"; raw_r="${_NK_OA_RAW}"
    printf '%s\n' "${chunk}"
    [[ "${raw_r}" -ge "${per_p}" ]] || break
    rpage=$((rpage + 1))
  done
}

naoko_reassemble_cand_raw() {
  local s="$1" aid="${_NK_ST_AID[$1]}" wcnt="${_NK_ST_WC[$1]:-0}" t=1
  local c_p1="" c_p2="" r_p1="" has_r1=0 max_pg=0 last_raw=0 meta1=0 chunk=""
  while [[ "${t}" -le "${_NK_T2_N}" ]]; do
    if [[ "${_NK_T2_CAND[${t}]}" -eq "${s}" ]]; then
      [[ "${_NP_RC[${t}]:-1}" -eq 0 ]] || return 1
      case "${_NK_T2_KIND[${t}]}" in
        oa_full|s2_full|gs_full) printf '%s\n' "${_NP_OUT[${t}]:-}"; return 0 ;;
        oa_recent) r_p1="${_NP_OUT[${t}]:-}"; has_r1=1 ;;
        oa_cited|s2_page)
          if [[ "${_NK_T2_PAGE[${t}]}" -eq 1 ]]; then c_p1="${_NP_OUT[${t}]:-}"
          elif [[ "${_NK_T2_PAGE[${t}]}" -eq 2 ]]; then c_p2="${_NP_OUT[${t}]:-}"; fi
          max_pg="${_NK_T2_PAGE[${t}]}" ;;
      esac
    fi
    t=$((t + 1))
  done
  local caps="" mp=5 pp=200 p=1 s2_id="${aid#S2:}" src="${NAOKO_CONFIG_ENGINES:-@ram}" smode="" rpg=0 resp=""
  if [[ "${aid}" == S2:* ]]; then caps="$(naoko_engine_page_caps "semanticscholar_author_papers")"
  else caps="$(naoko_engine_page_caps "openalex_works")"; fi
  mp="${caps%%$'\t'*}"; pp="${caps#*$'\t'}"
  naoko_parse_meta_line "${c_p1}"; meta1="${_NK_OA_META}"
  if [[ "${aid}" != S2:* && ( "${has_r1}" -eq 1 || "${meta1}" -gt $((mp * pp)) ) ]]; then
    naoko_reassemble_oa_strat "${aid}" "${c_p1}" "${c_p2}" "${r_p1}" "${has_r1}" "${mp}" "${pp}" "${wcnt}"
    return $?
  fi
  t=1
  while [[ "${t}" -le "${_NK_T2_N}" ]]; do
    if [[ "${_NK_T2_CAND[${t}]}" -eq "${s}" ]]; then
      chunk="${_NP_OUT[${t}]:-}"; printf '%s\n' "${chunk}"
      naoko_parse_meta_line "${chunk}"; last_raw="${_NK_OA_RAW}"
      [[ "${last_raw}" -ge "${pp}" ]] || return 0
    fi
    t=$((t + 1))
  done
  p=$((max_pg + 1))
  while [[ "${p}" -le "${mp}" ]]; do
    if [[ "${aid}" == S2:* ]]; then
      resp="$(naoko_http_execute_engine "${src}" "semanticscholar_author_papers" "-" "" "" "${s2_id}" "" "${p}" "" "${_NK_P_UA}" "${_NK_P_CK}" "${_NK_P_VDIR}" "cited_by_count:desc" "${_NK_P_JAR}" 2>/dev/null)" || return 1
      chunk="$(printf '%s\n' "${resp}" | naoko_core_s2_papers_to_tsv - "${aid}" 1 "${p}" 2>/dev/null)" || return 1
    else
      smode="cited_by_count:desc"; rpg="${p}"
      if [[ "${meta1}" -eq 0 && "${p}" -eq "${mp}" ]]; then smode="publication_year:desc"; rpg=1; fi
      chunk="$(naoko_fetch_oa_page "${aid}" "${rpg}" "${smode}" "${_NK_P_UA}" "${_NK_P_CK}" "${_NK_P_VDIR}" "${_NK_P_JAR}")" || return 1
    fi
    naoko_parse_meta_line "${chunk}"; last_raw="${_NK_OA_RAW}"
    printf '%s\n' "${chunk}"
    [[ "${last_raw}" -ge "${pp}" ]] || break
    p=$((p + 1))
  done
}

naoko_push_split_cand() {
  local aid="$1" base15="$2" cur_yr="$3" user_seed="$4" max_k="$5"
  local split_out="" w1="" w2="" n_sp=1 sub_i=0
  split_out="$({ [[ -z "${_NK_FETCHED_WORKS}" ]] || printf '%s\n' "${_NK_FETCHED_WORKS}"; } | naoko_model_split_chimera "-")" || return 1
  case $'\n'"${split_out}" in *$'\n2\t'*) n_sp=2 ;; esac
  w1="$(printf '%s\n' "${split_out}" | LC_ALL=C awk '/^1\t/{sub(/^1\t/, ""); print}')"
  if [[ "${n_sp}" -eq 2 ]]; then w2="$(printf '%s\n' "${split_out}" | LC_ALL=C awk '/^2\t/{sub(/^2\t/, ""); print}')"; fi
  while [[ "${sub_i}" -lt "${n_sp}" ]]; do
    [[ "${_NK_CAND_COUNT}" -lt "${max_k}" ]] || return 0
    sub_i=$((sub_i + 1))
    local row15="${base15}" cid="${aid}" shex="" wcur="${w1}" hcur="${_NK_FETCHED_HT}"
    if [[ "${n_sp}" -gt 1 ]]; then
      cid="${aid}#p${sub_i}"; hcur="0:0"; if [[ "${sub_i}" -eq 2 ]]; then wcur="${w2}"; fi
      naoko_core_tsv_split "${base15}"
      row15="$(printf '%s\t%s [homonym-split #%d]\t%s\t%s\t%s\tauto\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "${cid}" "${_NK_COLS[2]:-}" "${sub_i}" "${_NK_COLS[3]:-}" "${_NK_COLS[4]:-}" "${_NK_COLS[5]:-}" \
        "${_NK_COLS[7]:-}" "${_NK_COLS[8]:-}" "${_NK_COLS[9]:-}" "${_NK_COLS[10]:-}" "${_NK_COLS[11]:-}" \
        "${_NK_COLS[12]:-}" "${_NK_COLS[13]:-}" "${_NK_COLS[14]:-}" "${_NK_COLS[15]:-}")"
    fi
    shex="$(naoko_compute_seed_hex "${cid}" "${user_seed}")"
    naoko_push_candidate_ram "$(printf '%s\t%s\t%s' "${row15}" "${cur_yr}" "${shex}")" "${wcur}" "${hcur}"
  done
}

naoko_fetch_reserve_stubs() {
  local excl_nl="$1" want_k="$2" allow_xprov="${3:-0}" src="${NAOKO_CONFIG_ENGINES:-@ram}"
  local caps="" mp=2 p=2 resp="" raw="" acc="" rc=0 gs_s=""
  if [[ "${_NK_W_PRIMARY_SRC}" == "oa" || "${allow_xprov}" == "1" ]]; then
    caps="$(naoko_engine_page_caps "openalex_authors")"; mp="${caps%%$'\t'*}"
    while [[ "${p}" -le "${mp}" ]]; do
      resp="$(naoko_http_execute_engine "${src}" "openalex_authors" "-" "${_NK_P_NAME}" "" "" "" "${p}" "" "${_NK_P_UA}" "${_NK_P_CK}" "${_NK_P_VDIR}" "cited_by_count:desc" "${_NK_P_JAR}" 2>/dev/null)" || break
      raw="$(printf '%s\n' "${resp}" | naoko_core_openalex_authors_to_stubs - 2>/dev/null)" || break
      [[ -n "${raw}" ]] || break
      acc="${acc:+${acc}$'\n'}${raw}"; p=$((p + 1))
    done
  fi
  if [[ "${_NK_W_PRIMARY_SRC}" == "s2" || "${allow_xprov}" == "1" ]]; then
    p=2; [[ "${allow_xprov}" == "1" ]] && p=1
    caps="$(naoko_engine_page_caps "semanticscholar_author_search")"; mp="${caps%%$'\t'*}"
    while [[ "${p}" -le "${mp}" ]]; do
      resp="$(naoko_http_execute_engine "${src}" "semanticscholar_author_search" "-" "${_NK_P_NAME}" "" "" "" "${p}" "" "${_NK_P_UA}" "${_NK_P_CK}" "${_NK_P_VDIR}" "cited_by_count:desc" "${_NK_P_JAR}" 2>/dev/null)" || break
      raw="$(printf '%s\n' "${resp}" | naoko_core_s2_authors_to_stubs - 2>/dev/null)" || break
      [[ -n "${raw}" ]] || break
      acc="${acc:+${acc}$'\n'}${raw}"; p=$((p + 1))
    done
  fi
  if [[ "${_NK_P_BRW}" == "1" && "${allow_xprov}" == "1" && "${_NK_W_PRIMARY_SRC}" != "gs" ]]; then
    if resp="$(naoko_http_execute_engine "${src}" "google_scholar_profiles" "-" "${_NK_P_NAME}" "" "" "" 1 "" "${_NK_P_UA}" "${_NK_P_CK}" "${_NK_P_VDIR}" "cited_by_count:desc" "${_NK_P_JAR}" 2>/dev/null)"; then
      gs_s="$(printf '%s\n' "${resp}" | naoko_http_parse_html_snippets "html:gscholar_authors" "-" 2>/dev/null || true)"
      [[ -n "${gs_s}" ]] && raw="$(printf '%s\n' "${gs_s}" | _NK_NM="${_NK_P_NAME}" LC_ALL=C awk -F '\t' '
        NF >= 3 && $2 ~ /^[A-Za-z0-9_-]+$/ && length($2) >= 6 && length($2) <= 32 {
          printf "GS:%s\t%s\tunknown\t%s\tunknown\t0\t0\t0\t0\tgeneral\n", $2, ($4 != "" ? $4 : ENVIRON["_NK_NM"]), ($3 != "" ? $3 : "unknown")
        }')" && acc="${acc:+${acc}$'\n'}${raw}"
    fi
  fi
  [[ -n "${acc}" ]] || return 0
  naoko_filter_stubs "${acc}" "${_NK_P_AFF}" "${_NK_P_CC}" "${want_k}" "${excl_nl}" || rc=$?
  return 0
}

naoko_load_pool_stubs() {
  local rem="${1:-}" ln="" aid=""
  while [[ -n "${rem}" ]]; do
    case "${rem}" in *$'\n'*) ln="${rem%%$'\n'*}"; rem="${rem#*$'\n'}" ;; *) ln="${rem}"; rem="" ;; esac
    [[ -n "${ln}" ]] || continue
    aid="${ln%%$'\t'*}"
    if [[ "${_NK_W_POOL_N}" -eq 0 ]]; then
      case "${aid}" in GS:*) _NK_W_PRIMARY_SRC="gs" ;; S2:*) _NK_W_PRIMARY_SRC="s2" ;; *) _NK_W_PRIMARY_SRC="oa" ;; esac
    fi
    case $'\n'"${_NK_W_SEEN}"$'\n' in *$'\n'"${aid}"$'\n'*) continue ;; esac
    _NK_W_SEEN="${_NK_W_SEEN:+${_NK_W_SEEN}$'\n'}${aid}"
    _NK_W_POOL_N=$((_NK_W_POOL_N + 1))
    _NK_W_POOL[${_NK_W_POOL_N}]="${ln}"
  done
}

naoko_exec_cand_wave() {
  local start_i="$1" batch_n="$2" j_http="$3" pace_on="$4" llm_wave="$5" show_ui="$6"
  local strict_err="$7" quiet="$8" max_k="$9" fld_opt="${10}" deg_opt="${11}" pdoc_opt="${12}"
  local hon_opt="${13}" py_opt="${14}" brd_opt="${15}" gr_opt="${16}" cur_yr="${17}" user_seed="${18}"
  local idx=1 line="" wave_stubs="" w_pace="${pace_on}" raw_w="" eline="" base15="" st_lines=() st_orcs=()
  _NK_ST_AID=(); _NK_ST_NM=(); _NK_ST_WC=(); _NK_WAVE_FAILED=0
  while [[ "${idx}" -le "${batch_n}" ]]; do
    line="${_NK_W_POOL[$((start_i + idx - 1))]}"
    st_lines[${idx}]="${line}"; wave_stubs="${wave_stubs:+${wave_stubs}$'\n'}${line}"
    naoko_core_tsv_split "${line}"
    _NK_ST_AID[${idx}]="${_NK_COLS[1]:-}"; _NK_ST_NM[${idx}]="${_NK_COLS[2]:-}"
    st_orcs[${idx}]="${_NK_COLS[3]:-}"; _NK_ST_WC[${idx}]="${_NK_COLS[6]:-0}"
    idx=$((idx + 1))
  done
  _NK_T2_LLM_STUBS="${wave_stubs}"
  if [[ -n "${_NAOKO_PARALLEL_SH_LOADED:-}" ]]; then
    naoko_schedule_tier2_tasks "${batch_n}" "${llm_wave}"
    if [[ "${_NK_T2_N}" -gt 3 && -z "${NAOKO_CONTACT_EMAIL:-}" && -z "${OPENALEX_API_KEY:-}" ]]; then w_pace=2
    elif [[ "${_NK_T2_N}" -gt 6 && "${w_pace}" -eq 0 ]]; then w_pace=1; fi
    naoko_parallel_run_pool "${j_http}" "${_NK_T2_N}" naoko_tier2_pool_task "${w_pace}" "${show_ui}" 1 || return 1
    if [[ "${llm_wave}" == "1" && "${_NK_T2_LLM_TID}" -gt 0 ]]; then _NK_W_ENR="${_NP_OUT[${_NK_T2_LLM_TID}]:-}"; fi
  elif [[ "${llm_wave}" == "1" ]]; then
    _NK_W_ENR="$(naoko_try_llm_enrichment "${_NK_P_FENG}" "${_NK_P_QLBL}" "${max_k}" "${_NK_P_ORC}" "${_NK_P_AFF}" "${_NK_P_FLD}" "${wave_stubs}" "${_NK_P_BRW}" "${_NK_P_UA}" "${_NK_P_CK}" "${_NK_P_VDIR}" "${_NK_P_JAR}" || true)"
  fi
  idx=1
  while [[ "${idx}" -le "${batch_n}" && "${_NK_CAND_COUNT}" -lt "${max_k}" ]]; do
    if [[ -n "${_NAOKO_PARALLEL_SH_LOADED:-}" ]]; then
      if ! raw_w="$(naoko_reassemble_cand_raw "${idx}")"; then
        if [[ "${strict_err}" == "1" ]]; then naoko_core_log_err "Retrieval failed while fetching works for candidate: ${_NK_ST_AID[${idx}]}"; return 1; fi
        [[ "${quiet}" == "1" ]] || naoko_core_log_warn "Retrieval failed for candidate ${_NK_ST_AID[${idx}]}; advancing to next candidate."
        _NK_WAVE_FAILED=$((_NK_WAVE_FAILED + 1)); idx=$((idx + 1)); continue
      fi
      naoko_unpack_dedup_works "${raw_w}"
    elif ! naoko_fetch_works_for_author "${_NK_ST_AID[${idx}]}" "${_NK_P_UA}" "${_NK_P_CK}" "${_NK_P_VDIR}" "${_NK_ST_NM[${idx}]}" "${_NK_P_JAR}"; then
      if [[ "${strict_err}" == "1" ]]; then naoko_core_log_err "Retrieval failed while fetching works for candidate: ${_NK_ST_AID[${idx}]}"; return 1; fi
      [[ "${quiet}" == "1" ]] || naoko_core_log_warn "Retrieval failed for candidate ${_NK_ST_AID[${idx}]}; advancing to next candidate."
      _NK_WAVE_FAILED=$((_NK_WAVE_FAILED + 1)); idx=$((idx + 1)); continue
    fi
    eline=""; if [[ -n "${_NK_W_ENR}" ]]; then eline="$(naoko_json_match_enrichment_row "${_NK_ST_AID[${idx}]}" "${st_orcs[${idx}]}" "${idx}" "${wave_stubs}" "${_NK_W_ENR}")"; fi
    base15="$(naoko_merge_candidate_meta "${st_lines[${idx}]}" "${eline}" "${fld_opt}" "${deg_opt}" "${pdoc_opt}" "${hon_opt}" "${py_opt}" "${brd_opt}" "${gr_opt}")"
    naoko_push_split_cand "${_NK_ST_AID[${idx}]}" "${base15}" "${cur_yr}" "${user_seed}" "${max_k}" || return 1
    idx=$((idx + 1))
  done
}

naoko_assemble_live_batch() {
  local stubs_tsv="$1" enr_tsv="$2" fld_opt="$3" deg_opt="$4" pdoc_opt="$5"
  local hon_opt="$6" py_opt="$7" brd_opt="$8" gr_opt="$9" cur_yr="${10}" user_seed="${11}"
  local max_k="${12}" u_ua="${13}" u_ck="${14}" v_dir="${15}" live_jar="${16:-}"
  local j_http="${17:-1}" pace_on="${18:-0}" run_llm="${19:-0}" show_ui="${20:-0}"
  local strict_err="${21:-1}" quiet="${22:-0}"
  local cursor=1 wave=0 reserve_done=0 deficit=0 xprov=0 need=0 avail=0 batch_n=0 llm_w="${run_llm}" more="" r_noun="profiles"
  _NK_P_UA="${u_ua}"; _NK_P_CK="${u_ck}"; _NK_P_VDIR="${v_dir}"; _NK_P_JAR="${live_jar}"
  _NK_W_POOL=(); _NK_W_POOL_N=0; _NK_W_SEEN=""; _NK_W_ENR="${enr_tsv}"; _NK_T2_LLM_STUBS=""; _NK_W_PRIMARY_SRC="oa"
  naoko_reset_batch_ram
  naoko_load_pool_stubs "${stubs_tsv}"
  while [[ "${_NK_CAND_COUNT}" -lt "${max_k}" && "${wave}" -lt 6 ]]; do
    if [[ "${cursor}" -gt "${_NK_W_POOL_N}" ]]; then
      [[ "${strict_err}" == "0" && "${deficit}" -gt 0 && "${reserve_done}" -eq 0 && -n "${_NK_P_NAME}" ]] || break
      reserve_done=1; xprov=0; [[ "${_NK_CAND_COUNT}" -eq 0 ]] && xprov=1
      more="$(naoko_fetch_reserve_stubs "${_NK_W_SEEN}" "$((deficit + 8))" "${xprov}")"
      naoko_load_pool_stubs "${more}"
      [[ "${cursor}" -le "${_NK_W_POOL_N}" ]] || break
    fi
    wave=$((wave + 1))
    need=$((max_k - _NK_CAND_COUNT))
    if [[ "${wave}" -gt 1 && "${deficit}" -lt "${need}" ]]; then need="${deficit}"; fi
    avail=$((_NK_W_POOL_N - cursor + 1))
    batch_n="${need}"; if [[ "${avail}" -lt "${batch_n}" ]]; then batch_n="${avail}"; fi
    if [[ "${wave}" -gt 1 ]]; then
      r_noun="profiles"; [[ "${batch_n}" -eq 1 ]] && r_noun="profile"
      naoko_emit_phase "Pouring replacement candidate works (${batch_n} ${r_noun})" "${quiet}"
    fi
    naoko_exec_cand_wave "${cursor}" "${batch_n}" "${j_http}" "${pace_on}" "${llm_w}" "${show_ui}" \
      "${strict_err}" "${quiet}" "${max_k}" "${fld_opt}" "${deg_opt}" "${pdoc_opt}" "${hon_opt}" \
      "${py_opt}" "${brd_opt}" "${gr_opt}" "${cur_yr}" "${user_seed}" || return 1
    if [[ "${wave}" -eq 1 ]]; then deficit="${_NK_WAVE_FAILED}"
    else deficit=$((deficit - batch_n + _NK_WAVE_FAILED)); fi
    cursor=$((cursor + batch_n)); llm_w=0
    [[ "${deficit}" -gt 0 ]] || break
  done
  if [[ "${_NK_CAND_COUNT}" -eq 0 ]]; then
    naoko_core_log_err "Retrieval failed while fetching works for all discovered candidates."
    return 1
  fi
}

naoko_save_snapshot_bundle() {
  local dest_path="$1" idx=1 total="${_NK_CAND_COUNT:-0}" wrem="" ht=""
  {
    printf '# NAOKO_SNAPSHOT_V1\n'
    while [[ "${idx}" -le "${total}" ]]; do
      printf '@CANDIDATE\t%d\t%s\n' "${idx}" "${_NK_CAND_META[${idx}]}"
      ht="${_NK_CAND_HT[${idx}]:-0:0}"
      if [[ -n "${ht}" && "${ht}" != "0:0" ]]; then
        printf '# @HT_STRATA\t%d\t%s\n' "${idx}" "${ht}"
      fi
      wrem="${_NK_CAND_WORKS[${idx}]:-}"
      if [[ -n "${wrem}" ]]; then
        printf '%s\n' "${wrem}" | LC_ALL=C awk -v i="${idx}" 'NF > 0 { printf "@WORK\t%d\t%s\n", i, $0 }'
      fi
      idx=$((idx + 1))
    done
  } | naoko_core_write_export_file "${dest_path}" 0600
}

readonly _NAOKO_AWK_LOAD_SNAPSHOT='
function _nsn_fail(c) { err_code = c; exit c }
BEGIN { err_code = 0; n_cand = 0; max_i = 0 }
$1 == "# @HT_STRATA" && NF == 3 && $2 ~ /^[0-9]+$/ && length($2) <= 4 && $3 ~ /^[0-9]+:[0-9]+$/ {
  idx = $2 + 0
  if (idx >= 1 && idx <= max_c && (idx in C_META)) { C_HT[idx] = $3 }
  next
}
/^[[:space:]]*(#|$)/ { next }
$1 == "@CANDIDATE" {
  if (NF != 19 || $2 !~ /^[0-9]+$/ || length($2) > 4) { _nsn_fail(2) }
  idx = $2 + 0
  if (idx < 1 || idx > max_c || (idx in C_META)) { _nsn_fail(2) }
  mrow = $3
  for (i = 4; i <= 19; i++) { mrow = mrow "\t" $i }
  C_META[idx] = mrow; C_HT[idx] = "0:0"; W_CNT[idx] = 0; n_cand++
  if (idx > max_i) { max_i = idx }
  next
}
$1 == "@WORK" {
  if (NF != 11 || $2 !~ /^[0-9]+$/ || length($2) > 4) { _nsn_fail(2) }
  idx = $2 + 0
  if (idx < 1 || idx > max_c || !(idx in C_META)) { _nsn_fail(2) }
  W_CNT[idx]++
  if (W_CNT[idx] > max_w) { _nsn_fail(3) }
  wrow = $3
  for (i = 4; i <= 11; i++) { wrow = wrow "\t" $i }
  C_WK[idx SUBSEP W_CNT[idx]] = wrow
  next
}
{ _nsn_fail(2) }
END {
  if (err_code != 0) { exit err_code }
  if (n_cand < 1) { exit 2 }
  emitted = 0
  for (i = 1; i <= max_i; i++) {
    if (i in C_META) {
      emitted++
      printf "M\t%d\t%s\n", emitted, C_META[i]
      printf "H\t%d\t%s\n", emitted, C_HT[i]
      for (k = 1; k <= W_CNT[i]; k++) { printf "W\t%d\t%s\n", emitted, C_WK[i SUBSEP k] }
      if (lim > 0 && emitted >= lim) { break }
    }
  }
}
'

naoko_load_snapshot_bundle() {
  local snap_path="$1" user_seed="$2" max_k="${3:-${NAOKO_MODEL_MAX_CANDIDATES}}"
  naoko_tab_check_file_bounds "${snap_path}" || return 1
  local hdr="" parsed="" mh_only="" rem="" line="" tag="" rest="" k=0 i=1 payload="" mr16="" sh=""
  hdr="$(naoko_tab_read_clean "${snap_path}" 256 1 || true)"
  hdr="${hdr%$'\n'}"; hdr="${hdr%$'\r'}"
  [[ "${hdr}" == "# NAOKO_SNAPSHOT_V1" ]] || {
    naoko_core_log_err "Invalid snapshot header in ${snap_path}"
    return 1
  }
  if ! parsed="$(naoko_tab_read_clean "${snap_path}" "${NAOKO_TAB_MAX_BYTES}" 0 \
    | LC_ALL=C awk -F '\t' \
      -v max_c="${NAOKO_MODEL_MAX_CANDIDATES}" -v max_w="${NAOKO_MODEL_MAX_WORKS}" -v lim="${max_k}" \
      "${_NAOKO_AWK_LOAD_SNAPSHOT}")"; then
    naoko_core_log_err "Corrupt or out-of-bounds snapshot bundle in ${snap_path}"
    return 1
  fi
  naoko_reset_batch_ram
  mh_only="$(printf '%s\n' "${parsed}" | LC_ALL=C awk -F '\t' '$1 == "M" || $1 == "H" { print }')"
  rem="${mh_only}"
  while [[ -n "${rem}" ]]; do
    case "${rem}" in *$'\n'*) line="${rem%%$'\n'*}"; rem="${rem#*$'\n'}" ;; *) line="${rem}"; rem="" ;; esac
    [[ -n "${line}" ]] || continue
    tag="${line%%$'\t'*}"; rest="${line#*$'\t'}"
    k="${rest%%$'\t'*}"; payload="${rest#*$'\t'}"
    if [[ "${tag}" == "M" ]]; then
      if [[ -n "${user_seed}" ]]; then
        mr16="${payload%$'\t'*}"; naoko_core_tsv_split "${payload}"
        sh="$(naoko_compute_seed_hex "${_NK_COLS[1]:-}" "${user_seed}" "${_NK_COLS[2]:-}")" || return 1
        payload="${mr16}"$'\t'"${sh}"
      fi
      _NK_CAND_COUNT="${k}"; _NK_CAND_META[${k}]="${payload}"; _NK_CAND_WORKS[${k}]=""; _NK_CAND_HT[${k}]="0:0"
    elif [[ "${tag}" == "H" ]]; then _NK_CAND_HT[${k}]="${payload}"; fi
  done
  while [[ "${i}" -le "${_NK_CAND_COUNT}" ]]; do
    _NK_CAND_WORKS[${i}]="$(printf '%s\n' "${parsed}" | LC_ALL=C awk -F '\t' -v tk="${i}" '$1 == "W" && ($2 + 0) == (tk + 0) { print substr($0, length($1) + length($2) + 3) }')"
    i=$((i + 1))
  done
}

naoko_build_file_batch() {
  local fpath="$1" name_q="$2" orcid_q="$3" aff_q="$4" cc_q="$5" fld_q="$6"
  local deg_q="$7" pdoc_q="$8" hon_q="$9" py_q="${10}" brd_q="${11}" gr_q="${12}" cur_yr="${13}" user_seed="${14}" max_k="${15}"
  local disp_name="${name_q:-Local Subject}" surname="" ingested="" split_out="" w1="" w2="" n_sp=1 sub_i=0
  if [[ -n "${name_q}" ]]; then
    surname="$(printf '%s' "${name_q}" | LC_ALL=C awk '{print $NF}')"
  fi
  ingested="$(naoko_tab_ingest_works "${fpath}" "${surname}")" || return 1
  naoko_reset_batch_ram
  split_out="$({ [[ -z "${ingested}" ]] || printf '%s\n' "${ingested}"; } | naoko_model_split_chimera "-")" || return 1
  case $'\n'"${split_out}" in *$'\n2\t'*) n_sp=2 ;; esac
  w1="$(printf '%s\n' "${split_out}" | LC_ALL=C awk '/^1\t/{sub(/^1\t/, ""); print}')"
  [[ "${n_sp}" -eq 2 ]] && w2="$(printf '%s\n' "${split_out}" | LC_ALL=C awk '/^2\t/{sub(/^2\t/, ""); print}')"
  while [[ "${sub_i}" -lt "${n_sp}" ]]; do
    sub_i=$((sub_i + 1))
    [[ "${sub_i}" -le "${max_k}" ]] || break
    local cid="local_${sub_i}" cname="${disp_name}" shex="" wcur="${w1}" mrow=""
    if [[ "${n_sp}" -gt 1 ]]; then
      cname="${disp_name} [homonym-split #${sub_i}]"
      [[ "${sub_i}" -eq 2 ]] && wcur="${w2}"
    fi
    shex="$(naoko_compute_seed_hex "${cid}" "${user_seed}" "${cname}")"
    mrow="$(printf '%s\t%s\t%s\t%s\t%s\t%s\tunknown\t%s\t%s\t%s\t%s\t%s\tunknown\t%s\t1.00\t%s\t%s' \
      "${cid}" "${cname}" "${orcid_q:-unknown}" "${aff_q:-Local File}" "${cc_q:-unknown}" \
      "${fld_q:-auto}" "${deg_q:-unknown}" "${pdoc_q:-unknown}" "${hon_q:-unknown}" \
      "${py_q:--1}" "${brd_q:-none}" "${gr_q:-0}" "${cur_yr}" "${shex}")"
    naoko_push_candidate_ram "${mrow}" "${wcur}" "0:0"
  done
}

naoko_emit_final_output() {
  local fmt="$1" reports_file="${2:--}"
  local color_on=0
  if [[ -z "${NO_COLOR:-}" && "${TERM:-dumb}" != "dumb" && -t 1 ]]; then color_on=1; fi
  if [[ "${reports_file}" != "-" ]]; then
    naoko_emit_final_output "${fmt}" "-" < "${reports_file}"
    return $?
  fi
  case "${fmt}" in
    text) naoko_core_render_text_reports "${color_on}" ;;
    json|csv|tsv|xml) naoko_tab_export_reports "${fmt}" ;;
    *) return 1 ;;
  esac
}

naoko_emit_phase() {
  if [[ -n "${_NAOKO_UI_SH_LOADED:-}" ]]; then naoko_ui_phase "$1"
  elif [[ "${2:-0}" != "1" ]]; then naoko_core_log_info "$1"; fi
}

naoko_resolve_jobs_safe() {
  if [[ -n "${_NAOKO_PARALLEL_SH_LOADED:-}" ]]; then naoko_parallel_resolve_jobs "$@"
  else printf '1\n'; fi
}

naoko_run_live_stage() {
  local no_llm="$1" forced_eng="$2" name_q="$3" orcid_q="$4" oa_q="$5" aff_q="$6" cc_q="$7" fld_q="$8"
  local deg_q="$9" pdoc_q="${10}" hon_q="${11}" py_q="${12}" brd_q="${13}" gr_q="${14}" cur_yr="${15}"
  local user_seed="${16}" max_k="${17}" browser_on="${18}" u_ua="${19}" u_ck="${20}" v_dir="${21}"
  local live_jar="${22}" quiet="${23}" show_ui="${24}" jobs_q="${25}"
  local e_src="${NAOKO_CONFIG_ENGINES:-@ram}" j_http=1 r_prov=3 pace_on=0 llm_act=0 disc_rc=0 n_st=0 disp_n=0 p_noun="profiles" enr_tsv=""
  local strict_err=1 disc_k="${max_k}"
  if [[ "${_NK_ABORT_ON_ERR:-0}" != "1" && -n "${name_q}" && -z "${oa_q}" && -z "${orcid_q}" ]]; then
    strict_err=0; disc_k=$((max_k + 16)); if [[ "${disc_k}" -gt 64 ]]; then disc_k=64; fi
  fi
  if [[ ( -n "${u_ck}" || -n "${live_jar}" ) && "${browser_on}" != "1" && "${quiet}" != "1" ]]; then
    naoko_core_log_warn "Cookies loaded without --enable-browser-engines; keyless HTML engines remain disabled."
  fi
  naoko_http_prime_runtime "${e_src}" || return "${NAOKO_EXIT_RUNTIME}"
  if naoko_has_llm_provider "${no_llm}" "${forced_eng}"; then llm_act=1; fi
  j_http="$(naoko_resolve_jobs_safe "${jobs_q}" "http" "${max_k}" "${llm_act}")"
  if [[ -n "${_NAOKO_PARALLEL_SH_LOADED:-}" ]]; then r_prov="$(naoko_parallel_provider_ceiling "http")"; fi
  if [[ "${j_http}" -gt "${r_prov}" ]]; then pace_on=1; fi
  _NK_P_NAME="${name_q}"; _NK_P_ORC="${orcid_q}"; _NK_P_OA="${oa_q}"; _NK_P_AFF="${aff_q}"; _NK_P_CC="${cc_q}"
  _NK_P_FLD="${fld_q}"; _NK_P_MAXK="${disc_k}"; _NK_P_BRW="${browser_on}"; _NK_P_UA="${u_ua}"; _NK_P_CK="${u_ck}"
  _NK_P_VDIR="${v_dir}"; _NK_P_JAR="${live_jar}"; _NK_P_FENG="${forced_eng}"; _NK_P_QLBL="${name_q:-${orcid_q:-${oa_q}}}"
  naoko_emit_phase "Searching bibliometric graphs for \"${_NK_P_QLBL}\" (threads: ${j_http}, max_candidates: ${max_k})" "${quiet}"
  naoko_run_tier1_discovery "${j_http}" "${pace_on}" "${no_llm}" "${forced_eng}" "${show_ui}" || disc_rc=$?
  _NK_P_MAXK="${max_k}"
  if [[ -z "${_NK_T1_STUBS}" ]]; then
    if [[ "${disc_rc}" -eq "${NAOKO_DISC_NO_MATCH}" ]]; then naoko_core_log_info "Thank God I'm not on that one."
    else naoko_core_log_err "Bibliometric discovery failed due to a retrieval or connectivity error."; fi
    return "${NAOKO_EXIT_RUNTIME}"
  fi
  n_st="$(printf '%s\n' "${_NK_T1_STUBS}" | LC_ALL=C awk 'NF > 0 { c++ } END { print c + 0 }')"
  disp_n="${n_st}"; if [[ "${disp_n}" -gt "${max_k}" ]]; then disp_n="${max_k}"; fi
  if [[ "${disp_n}" -eq 1 ]]; then p_noun="profile"; fi
  naoko_emit_phase "Pouring candidate works & CV credentials (${disp_n} ${p_noun})" "${quiet}"
  naoko_assemble_live_batch "${_NK_T1_STUBS}" "${enr_tsv}" "${fld_q}" "${deg_q}" "${pdoc_q}" "${hon_q}" "${py_q}" \
    "${brd_q}" "${gr_q}" "${cur_yr}" "${user_seed}" "${max_k}" "${u_ua}" "${u_ck}" "${v_dir}" "${live_jar}" \
    "${j_http}" "${pace_on}" "${llm_act}" "${show_ui}" "${strict_err}" "${quiet}" || return "${NAOKO_EXIT_RUNTIME}"
}

naoko_run_pipeline() {
  local from_snap="$1" from_file="$2" save_snap="$3" no_llm="$4" forced_eng="$5"
  local name_q="$6" orcid_q="$7" oa_q="$8" aff_q="$9" cc_q="${10}" fld_q="${11}"
  local deg_q="${12}" pdoc_q="${13}" hon_q="${14}" py_q="${15}" brd_q="${16}" gr_q="${17}"
  local years_t="${18}" max_k="${19}" mc_runs="${20}" user_seed="${21}" fmt="${22}"
  local quiet="${23}" browser_on="${24}" u_ua="${25}" u_ck="${26}" v_dir="${27}" snap_k="${28:-${NAOKO_MODEL_MAX_CANDIDATES}}" jobs_q="${29:-${_NK_CLI_JOBS:-}}"

  local cur_yr="" reports_tsv="" live_jar="${_NK_LIVE_COOKIE_JAR}" show_ui=0 j_cpu=1
  local f_src="${NAOKO_CONFIG_FIELDS:-@ram}"
  if [[ "${quiet}" != "1" ]]; then show_ui=1; fi
  if [[ -n "${_NAOKO_UI_SH_LOADED:-}" ]]; then naoko_ui_init "${quiet}"; fi
  cur_yr="$(naoko_core_current_year)"

  if [[ -n "${from_snap}" ]]; then
    naoko_emit_phase "Loading deterministic snapshot ${from_snap}" "${quiet}"
    if [[ "${show_ui}" -eq 1 && -n "${_NAOKO_UI_SH_LOADED:-}" ]]; then naoko_ui_bottle_start 1 "Snapshot bundle"; naoko_ui_bottle_update 1 40 "parsing"; fi
    naoko_load_snapshot_bundle "${from_snap}" "${user_seed}" "${snap_k}" || { if [[ -n "${_NAOKO_UI_SH_LOADED:-}" ]]; then naoko_ui_bottle_finish 0; fi; return "${NAOKO_EXIT_RUNTIME}"; }
    if [[ "${show_ui}" -eq 1 && -n "${_NAOKO_UI_SH_LOADED:-}" ]]; then naoko_ui_bottle_update 1 100 "loaded"; naoko_ui_bottle_finish 1; fi
  elif [[ -n "${from_file}" ]]; then
    naoko_emit_phase "Ingesting local works from ${from_file}" "${quiet}"
    if [[ "${show_ui}" -eq 1 && -n "${_NAOKO_UI_SH_LOADED:-}" ]]; then naoko_ui_bottle_start 1 "Local works"; naoko_ui_bottle_update 1 35 "ingesting"; fi
    naoko_build_file_batch "${from_file}" "${name_q}" "${orcid_q}" "${aff_q}" \
      "${cc_q}" "${fld_q}" "${deg_q}" "${pdoc_q}" "${hon_q}" "${py_q}" "${brd_q}" "${gr_q}" "${cur_yr}" "${user_seed}" "${max_k}" || { if [[ -n "${_NAOKO_UI_SH_LOADED:-}" ]]; then naoko_ui_bottle_finish 0; fi; return "${NAOKO_EXIT_RUNTIME}"; }
    if [[ "${show_ui}" -eq 1 && -n "${_NAOKO_UI_SH_LOADED:-}" ]]; then naoko_ui_bottle_update 1 100 "ready"; naoko_ui_bottle_finish 1; fi
  else
    naoko_run_live_stage "${no_llm}" "${forced_eng}" "${name_q}" "${orcid_q}" "${oa_q}" "${aff_q}" "${cc_q}" \
      "${fld_q}" "${deg_q}" "${pdoc_q}" "${hon_q}" "${py_q}" "${brd_q}" "${gr_q}" "${cur_yr}" \
      "${user_seed}" "${max_k}" "${browser_on}" "${u_ua}" "${u_ck}" "${v_dir}" "${live_jar}" \
      "${quiet}" "${show_ui}" "${jobs_q}" || return "${NAOKO_EXIT_RUNTIME}"
  fi

  if [[ -n "${save_snap}" ]]; then
    naoko_save_snapshot_bundle "${save_snap}" || return "${NAOKO_EXIT_RUNTIME}"
    naoko_emit_phase "Saved deterministic snapshot to ${save_snap}" "${quiet}"
  fi

  j_cpu="$(naoko_resolve_jobs_safe "${jobs_q}" "cpu" "${_NK_CAND_COUNT}" 0)"
  naoko_emit_phase "Running seeded Q-Monte Carlo & Bayesian psychometric synthesis (${mc_runs} runs/profile)" "${quiet}"
  reports_tsv="$(naoko_model_evaluate_batch "${f_src}" "@ram" "${years_t}" "${mc_runs}" "${j_cpu}" "${show_ui}")" || return "${NAOKO_EXIT_RUNTIME}"
  { [[ -z "${reports_tsv}" ]] || printf '%s\n' "${reports_tsv}"; } | naoko_emit_final_output "${fmt}" "-" || return "${NAOKO_EXIT_RUNTIME}"
  return "${NAOKO_EXIT_OK}"
}

naoko_validate_cli_mode() {
  local fmt="$1" from_snap="$2" from_file="$3" name_q="$4" orcid_q="$5" oa_q="$6"
  case "${fmt}" in
    text|json|csv|tsv|xml) ;;
    *) naoko_core_log_err "Invalid --format: ${fmt}"; return "${NAOKO_EXIT_USAGE}" ;;
  esac
  if [[ -n "${from_snap}" && -n "${from_file}" ]]; then
    naoko_core_log_err "--from-snapshot and --from-file are mutually exclusive."
    return "${NAOKO_EXIT_USAGE}"
  fi
  if [[ -z "${name_q}" && -z "${orcid_q}" && -z "${oa_q}" && -z "${from_file}" && -z "${from_snap}" ]]; then
    naoko_core_log_err "Specify a researcher name, --orcid, --openalex, --from-file, or --from-snapshot."
    return "${NAOKO_EXIT_USAGE}"
  fi
  return 0
}

naoko_default_session_dir() {
  local xdg="${XDG_CONFIG_HOME:-}" home="${HOME:-}"
  case "${xdg}" in /*) [[ "${xdg}" != "/" ]] && { printf '%s/naoko/sessions\n' "${xdg%/}"; return 0; } ;; esac
  case "${home}" in /*) [[ "${home}" != "/" ]] && { printf '%s/.config/naoko/sessions\n' "${home%/}"; return 0; } ;; esac
  printf '\n'
}

naoko_require_opt_arg() {
  local flag="$1" argc="$2" val="${3-__MISSING__}"
  if [[ "${argc}" -lt 2 || "${val}" == "__MISSING__" ]]; then
    naoko_core_log_err "Missing argument for ${flag}"; return 1
  fi
  if [[ -z "${val}" ]]; then
    naoko_core_log_err "Empty argument for ${flag}"; return 1
  fi
  return 0
}

naoko_parse_uint_opt() {
  local flag="$1" argc="$2" val="${3:-}" min_v="$4" max_v="$5"
  naoko_require_opt_arg "${flag}" "${argc}" "${val}" || return 1
  if ! naoko_core_validate_uint_range "${val}" "${min_v}" "${max_v}"; then
    naoko_core_log_err "Invalid ${flag}: ${val} (expected integer in [${min_v}..${max_v}])"
    return 1
  fi
  printf '%s\n' "${val}"
}

naoko_parse_validated_opt() {
  local flag="$1" argc="$2" raw="${3:-}" out=""
  naoko_require_opt_arg "${flag}" "${argc}" "${raw}" || return 1
  case "${flag}" in
    -n|--name)        out="$(naoko_core_sanitize_name_query "${raw}" 2>/dev/null)" ;;
    --orcid)          out="$(naoko_core_validate_orcid "${raw}" 2>/dev/null)" ;;
    --openalex)       out="$(naoko_core_validate_openalex_id "${raw}" 2>/dev/null)" ;;
    -a|--affiliation) out="$(naoko_core_sanitize_text_arg "${raw}" 256 2>/dev/null)" ;;
    -f|--field)       naoko_validate_field_code "${raw}"; return $? ;;
    --country)        out="$(naoko_core_validate_country_code "${raw}" 2>/dev/null)" ;;
    --degree)         out="$(naoko_core_validate_cv_enum degree "${raw}" 2>/dev/null)" ;;
    --prof-doc)       out="$(naoko_core_validate_cv_enum prof_doc "${raw}" 2>/dev/null)" ;;
    --honors)         out="$(naoko_core_validate_cv_enum honors "${raw}" 2>/dev/null)" ;;
    --board)          out="$(naoko_core_sanitize_text_arg "${raw}" 128 2>/dev/null)" ;;
    --engine)         naoko_validate_llm_engine "${raw}"; return $? ;;
  esac || { naoko_core_log_err "Invalid ${flag}: ${raw}"; return 1; }
  printf '%s\n' "${out}"
}

naoko_main() {
  local name_q="" orcid_q="" oa_q="" aff_q="" cc_q="" fld_q="auto" fmt="text" quiet="0" pos_name="" from_file=""
  local save_snap="" from_snap="" deg_q="" pdoc_q="" hon_q="" py_q="" brd_q="" gr_q="" years_t="10" max_k="5" mc_runs="3000" user_seed="" forced_eng="" no_llm="0" browser_on="0"
  local u_ua="" u_ck="" v_dir="" from_browser="" ck_rc=0 snap_k="${NAOKO_MODEL_MAX_CANDIDATES}"
  _NK_CLI_JOBS=""; _NK_ABORT_ON_ERR=0; v_dir="$(naoko_default_session_dir)"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -h|--help)        naoko_usage; return "${NAOKO_EXIT_OK}" ;;
      --version)        printf 'naoko %s\n' "${NAOKO_VERSION}"; return "${NAOKO_EXIT_OK}" ;;
      --cookie-help)    naoko_session_print_export_guide; return "${NAOKO_EXIT_OK}" ;;
      -n|--name)        name_q="$(naoko_parse_validated_opt "$1" "$#" "${2:-}")" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      --orcid)          orcid_q="$(naoko_parse_validated_opt "$1" "$#" "${2:-}")" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      --openalex)       oa_q="$(naoko_parse_validated_opt "$1" "$#" "${2:-}")" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      -a|--affiliation) aff_q="$(naoko_parse_validated_opt "$1" "$#" "${2:-}")" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      -f|--field)       fld_q="$(naoko_parse_validated_opt "$1" "$#" "${2:-}")" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      --country)        cc_q="$(naoko_parse_validated_opt "$1" "$#" "${2:-}")" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      --from-file)      naoko_require_opt_arg "$1" "$#" "${2:-}" || return "${NAOKO_EXIT_USAGE}"; from_file="$2"; shift 2 ;;
      --save-snapshot)  naoko_require_opt_arg "$1" "$#" "${2:-}" || return "${NAOKO_EXIT_USAGE}"; save_snap="$2"; shift 2 ;;
      --from-snapshot)  naoko_require_opt_arg "$1" "$#" "${2:-}" || return "${NAOKO_EXIT_USAGE}"; from_snap="$2"; shift 2 ;;
      --degree)         deg_q="$(naoko_parse_validated_opt "$1" "$#" "${2:-}")" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      --prof-doc)       pdoc_q="$(naoko_parse_validated_opt "$1" "$#" "${2:-}")" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      --honors)         hon_q="$(naoko_parse_validated_opt "$1" "$#" "${2:-}")" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      --phd-year)       py_q="$(naoko_parse_uint_opt "$1" "$#" "${2:-}" 1940 2100)" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      --board)          brd_q="$(naoko_parse_validated_opt "$1" "$#" "${2:-}")" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      --grants)         gr_q="$(naoko_parse_uint_opt "$1" "$#" "${2:-}" 0 500)" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      -y|--years)       years_t="$(naoko_parse_uint_opt "$1" "$#" "${2:-}" 1 40)" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      -k|--max-candidates) max_k="$(naoko_parse_uint_opt "$1" "$#" "${2:-}" 1 32)" || return "${NAOKO_EXIT_USAGE}"; snap_k="${max_k}"; shift 2 ;;
      -j|--jobs)        _NK_CLI_JOBS="$(naoko_parse_uint_opt "$1" "$#" "${2:-}" 1 32)" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      -j?*)             _NK_CLI_JOBS="$(naoko_parse_uint_opt "-j" 2 "${1#-j}" 1 32)" || return "${NAOKO_EXIT_USAGE}"; shift ;;
      --mc-runs)        mc_runs="$(naoko_parse_uint_opt "$1" "$#" "${2:-}" 100 25000)" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      --seed)           user_seed="$(naoko_parse_uint_opt "$1" "$#" "${2:-}" 0 2147483647)" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      --engine)         forced_eng="$(naoko_parse_validated_opt "$1" "$#" "${2:-}")" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      --no-llm)         no_llm="1"; shift ;;
      --abort-on-error) _NK_ABORT_ON_ERR=1; shift ;;
      --enable-browser-engines) browser_on="1"; shift ;;
      --user-agent)     naoko_require_opt_arg "$1" "$#" "${2:-}" || return "${NAOKO_EXIT_USAGE}"; u_ua="$2"; shift 2 ;;
      --cookie-file)    naoko_require_opt_arg "$1" "$#" "${2:-}" || return "${NAOKO_EXIT_USAGE}"; u_ck="$2"; shift 2 ;;
      --from-browser)   naoko_require_opt_arg "$1" "$#" "${2:-}" || return "${NAOKO_EXIT_USAGE}"; from_browser="$2"; shift 2 ;;
      --session-dir)    naoko_require_opt_arg "$1" "$#" "${2:-}" || return "${NAOKO_EXIT_USAGE}"; v_dir="$2"; shift 2 ;;
      --format)         naoko_require_opt_arg "$1" "$#" "${2:-}" || return "${NAOKO_EXIT_USAGE}"; fmt="$2"; shift 2 ;;
      --json)           fmt="json"; shift ;;
      -q|--quiet)       quiet="1"; shift ;;
      -v|--verbose)     export NAOKO_VERBOSE=1; shift ;;
      --)               shift; while [[ $# -gt 0 ]]; do pos_name="${pos_name:+${pos_name} }$1"; shift; done ;;
      -*)               naoko_core_log_err "Unknown option: $1"; return "${NAOKO_EXIT_USAGE}" ;;
      *)                pos_name="${pos_name:+${pos_name} }$1"; shift ;;
    esac
  done
  [[ -n "${name_q}" || -z "${pos_name}" ]] || name_q="$(naoko_parse_validated_opt "--name" 2 "${pos_name}")" || return "${NAOKO_EXIT_USAGE}"
  naoko_validate_cli_mode "${fmt}" "${from_snap}" "${from_file}" "${name_q}" "${orcid_q}" "${oa_q}" || return "$?"
  _NAOKO_RUNTIME_CLEANED=0; _NK_LIVE_COOKIE_JAR=""; _NK_LIVE_BROWSER_UA=""
  trap 'naoko_cleanup_trap' EXIT; trap 'naoko_cleanup_trap; exit 129' HUP; trap 'naoko_cleanup_trap; exit 130' INT; trap 'naoko_cleanup_trap; exit 143' TERM
  [[ -z "${from_browser}" ]] || { _NK_LIVE_COOKIE_JAR="$(naoko_cook_wire "${from_browser}" "-" "${quiet}" "${u_ck}")" || { ck_rc=$?; return "${ck_rc}"; }; _NK_LIVE_BROWSER_UA="$(naoko_cook_detect_ua "${from_browser}" || true)"; }
  naoko_run_pipeline "${from_snap}" "${from_file}" "${save_snap}" "${no_llm}" \
    "${forced_eng}" "${name_q}" "${orcid_q}" "${oa_q}" "${aff_q}" "${cc_q}" "${fld_q}" \
    "${deg_q}" "${pdoc_q}" "${hon_q}" "${py_q}" "${brd_q}" "${gr_q}" \
    "${years_t}" "${max_k}" "${mc_runs}" "${user_seed}" "${fmt}" "${quiet}" "${browser_on}" "${u_ua}" "${u_ck}" "${v_dir}" "${snap_k}"
}

