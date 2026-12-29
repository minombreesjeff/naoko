#!/usr/bin/env bash
# src/frontend.sh - CLI parser, discovery/enrichment orchestrator, snapshot manager & naoko_main
# Target baseline: GNU bash 3.2.57(1)-release (macOS/OS X Intel & ARM, BSDs, Debian, Slackware)
# Keep only function and variable definitions here (zero top-level execution).

[[ -n "${_NAOKO_FRONTEND_SH_LOADED:-}" ]] && return 0
readonly _NAOKO_FRONTEND_SH_LOADED=1

_NAOKO_RUNTIME_CLEANED=0
_NK_LIVE_COOKIE_JAR=""
_NAOKO_ALLOWED_FIELDS_CSV=""
_NK_CAND_COUNT=0
_NK_CAND_META=()
_NK_CAND_WORKS=()
_NK_CAND_HT=()
_NK_FETCHED_WORKS=""
_NK_FETCHED_HT="0:0"

naoko_cleanup_trap() {
  [[ "${_NAOKO_RUNTIME_CLEANED}" -eq 0 ]] || return 0
  _NAOKO_RUNTIME_CLEANED=1
  _NK_LIVE_COOKIE_JAR=""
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
    "      --mc-runs INT            Seeded Monte Carlo runs per profile [100..25000] (default: 3000)" \
    "      --seed UINT              Explicit deterministic integer seed override" \
    "      --engine ID              Force specific enrichment engine ID" \
    "      --no-llm                 Pure deterministic bibliometric mode (skip LLM/web enrichment)" \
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
  local raw_stubs="$1" aff_q="$2" cc_q="$3" max_k="$4"
  printf '%s\n' "${raw_stubs}" | _NK_AFF="${aff_q}" _NK_CC="${cc_q}" LC_ALL=C awk -F '\t' -v lim="${max_k}" \
    -v rc_empty="${NAOKO_DISC_NO_MATCH}" '
  BEGIN { af = tolower(ENVIRON["_NK_AFF"]); cc = toupper(ENVIRON["_NK_CC"]); kept = 0 }
  {
    if (af != "" && (tolower($4) == "unknown" || index(tolower($4), af) == 0)) { next }
    if (cc != "" && toupper($5) != cc) { next }
    kept++; print $0
    if (kept >= (lim + 0)) { exit 0 }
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
  snips="$(naoko_collect_web_snippets "${subj_name}" "${orc_h}" "${aff_h}" "${fld_h}" "${browser_on}" "${u_ua}" "${u_ck}" "${v_dir}" "${live_jar}" || true)"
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
    resp_body="$(naoko_http_execute_engine "${e_src}" "${eng}" "-" "${subj_name}" "" "" "" 1 "${post_json}" "${u_ua}" "${u_ck}" "${v_dir}" "cited_by_count:desc" "${live_jar}")" || rc=$?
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

naoko_assemble_live_batch() {
  local work_dir="$1" stubs_tsv="$2" enr_tsv="$3" fld_opt="$4" deg_opt="$5" pdoc_opt="$6"
  local hon_opt="$7" py_opt="$8" brd_opt="$9" gr_opt="${10}" cur_yr="${11}" user_seed="${12}"
  local max_k="${13}" u_ua="${14}" u_ck="${15}" v_dir="${16}"
  local manifest="${work_dir}/batch_manifest.tsv" idx=0 total_emitted=0 rem_s="${stubs_tsv}" line=""
  : > "${manifest}"
  while [[ -n "${rem_s}" ]]; do
    case "${rem_s}" in
      *$'\n'*) line="${rem_s%%$'\n'*}"; rem_s="${rem_s#*$'\n'}" ;;
      *) line="${rem_s}"; rem_s="" ;;
    esac
    [[ -n "${line}" ]] || continue
    idx=$((idx + 1))
    naoko_core_tsv_split "${line}"
    local aid="${_NK_COLS[1]:-}" s_nm="${_NK_COLS[2]:-}" s_orc="${_NK_COLS[3]:-}"
    local eline="" base15="" raw_w="${work_dir}/raw_works_${idx}.tsv"
    local split_list="" rem_p="" sp_f="" sub_i=0 n_sp=1
    if ! naoko_fetch_works_for_author "${work_dir}" "${aid}" "${raw_w}" "${u_ua}" "${u_ck}" "${v_dir}" "${s_nm}"; then
      naoko_core_log_err "Retrieval failed while fetching works for candidate: ${aid}"
      return 1
    fi
    [[ -n "${enr_tsv}" ]] && eline="$(naoko_json_match_enrichment_row "${aid}" "${s_orc}" "${idx}" "${stubs_tsv}" "${enr_tsv}")"
    base15="$(naoko_merge_candidate_meta "${line}" "${eline}" "${fld_opt}" "${deg_opt}" "${pdoc_opt}" "${hon_opt}" "${py_opt}" "${brd_opt}" "${gr_opt}")"
    split_list="$(naoko_model_split_chimera "${raw_w}" "${work_dir}" "cand_${idx}_p")" || return 1
    case "${split_list}" in *$'\n'*) n_sp=2 ;; esac
    rem_p="${split_list}"
    while [[ -n "${rem_p}" ]]; do
      case "${rem_p}" in
        *$'\n'*) sp_f="${rem_p%%$'\n'*}"; rem_p="${rem_p#*$'\n'}" ;;
        *) sp_f="${rem_p}"; rem_p="" ;;
      esac
      [[ -n "${sp_f}" ]] || continue
      total_emitted=$((total_emitted + 1))
      [[ "${total_emitted}" -le "${max_k}" ]] || break 2
      sub_i=$((sub_i + 1))
      local row15="${base15}" cid="${aid}" shex=""
      if [[ "${n_sp}" -gt 1 ]]; then
        cid="${aid}#p${sub_i}"
        naoko_core_tsv_split "${base15}"
        row15="$(printf '%s\t%s [homonym-split #%d]\t%s\t%s\t%s\tauto\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
          "${cid}" "${_NK_COLS[2]:-}" "${sub_i}" "${_NK_COLS[3]:-}" "${_NK_COLS[4]:-}" "${_NK_COLS[5]:-}" \
          "${_NK_COLS[7]:-}" "${_NK_COLS[8]:-}" "${_NK_COLS[9]:-}" "${_NK_COLS[10]:-}" "${_NK_COLS[11]:-}" \
          "${_NK_COLS[12]:-}" "${_NK_COLS[13]:-}" "${_NK_COLS[14]:-}" "${_NK_COLS[15]:-}")"
      fi
      shex="$(naoko_compute_seed_hex "${cid}" "${user_seed}")"
      printf '%s\t%s\t%s\t%s\n' "${sp_f}" "${row15}" "${cur_yr}" "${shex}" >> "${manifest}"
    done
  done
  printf '%s\n' "${manifest}"
}

naoko_save_snapshot_bundle() {
  local manifest_tsv="$1" dest_path="$2"
  {
    printf '# NAOKO_SNAPSHOT_V1\n'
    local idx=0 line="" wpath="" mrow="" wline=""
    while IFS= read -r line || [[ -n "${line}" ]]; do
      [[ -n "${line}" ]] || continue
      idx=$((idx + 1))
      wpath="${line%%$'\t'*}"; mrow="${line#*$'\t'}"
      printf '@CANDIDATE\t%d\t%s\n' "${idx}" "${mrow}"
      if [[ -f "${wpath}" ]]; then
        while IFS= read -r wline || [[ -n "${wline}" ]]; do
          [[ -n "${wline}" ]] && printf '@WORK\t%d\t%s\n' "${idx}" "${wline}"
        done < "${wpath}"
      fi
    done < "${manifest_tsv}"
  } | naoko_core_atomic_write "${dest_path}" 0600
}

readonly _NAOKO_AWK_LOAD_SNAPSHOT='
function _nsn_fail(c) { err_code = c; exit c }
BEGIN { wdir = ENVIRON["_NK_WDIR"]; err_code = 0; n_cand = 0; max_i = 0 }
/^[[:space:]]*(#|$)/ { next }
$1 == "@CANDIDATE" {
  if (NF != 19 || $2 !~ /^[0-9]+$/ || length($2) > 4) { _nsn_fail(2) }
  idx = $2 + 0
  if (idx < 1 || idx > max_c || (idx in C_META)) { _nsn_fail(2) }
  wf = wdir "/snap_w_" idx ".tsv"
  printf "" > wf; close(wf)
  mrow = $3
  for (i = 4; i <= 19; i++) { mrow = mrow "\t" $i }
  C_META[idx] = mrow; C_WF[idx] = wf; W_CNT[idx] = 0; n_cand++
  if (idx > max_i) { max_i = idx }
  next
}
$1 == "@WORK" {
  if (NF != 11 || $2 !~ /^[0-9]+$/ || length($2) > 4) { _nsn_fail(2) }
  idx = $2 + 0
  if (idx < 1 || idx > max_c || !(idx in C_META)) { _nsn_fail(2) }
  W_CNT[idx]++
  if (W_CNT[idx] > max_w) { _nsn_fail(3) }
  wf = C_WF[idx]; wrow = $3
  for (i = 4; i <= 11; i++) { wrow = wrow "\t" $i }
  print wrow >> wf; close(wf)
  next
}
{ _nsn_fail(2) }
END {
  if (err_code != 0) { exit err_code }
  if (n_cand < 1) { exit 2 }
  emitted = 0
  for (i = 1; i <= max_i; i++) {
    if (i in C_META) {
      print C_WF[i] "\t" C_META[i]
      emitted++
      if (lim > 0 && emitted >= lim) { break }
    }
  }
}
'

naoko_load_snapshot_bundle() {
  local snap_path="$1" work_dir="$2" user_seed="$3" max_k="${4:-${NAOKO_MODEL_MAX_CANDIDATES}}"
  naoko_tab_check_file_bounds "${snap_path}" || return 1
  local hdr="" manifest="${work_dir}/snap_manifest.tsv"
  hdr="$(naoko_tab_read_clean "${snap_path}" 256 1 || true)"
  hdr="${hdr%$'\n'}"; hdr="${hdr%$'\r'}"
  [[ "${hdr}" == "# NAOKO_SNAPSHOT_V1" ]] || {
    naoko_core_log_err "Invalid snapshot header in ${snap_path}"
    return 1
  }
  if ! naoko_tab_read_clean "${snap_path}" "${NAOKO_TAB_MAX_BYTES}" 0 \
    | _NK_WDIR="${work_dir}" LC_ALL=C awk -F '\t' \
      -v max_c="${NAOKO_MODEL_MAX_CANDIDATES}" -v max_w="${NAOKO_MODEL_MAX_WORKS}" -v lim="${max_k}" \
      "${_NAOKO_AWK_LOAD_SNAPSHOT}" > "${manifest}"; then
    naoko_core_log_err "Corrupt or out-of-bounds snapshot bundle in ${snap_path}"
    return 1
  fi
  if [[ -n "${user_seed}" ]]; then
    local patched="${work_dir}/snap_manifest_seeded.tsv" line="" wp="" mr="" mr16="" sh=""
    : > "${patched}"
    while IFS= read -r line || [[ -n "${line}" ]]; do
      [[ -n "${line}" ]] || continue
      wp="${line%%$'\t'*}"; mr="${line#*$'\t'}"
      mr16="${mr%$'\t'*}"
      naoko_core_tsv_split "${mr}"
      sh="$(naoko_compute_seed_hex "${_NK_COLS[1]:-}" "${user_seed}" "${_NK_COLS[2]:-}")" || return 1
      printf '%s\t%s\t%s\n' "${wp}" "${mr16}" "${sh}" >> "${patched}"
    done < "${manifest}"
    manifest="${patched}"
  fi
  printf '%s\n' "${manifest}"
}

naoko_build_file_batch() {
  local work_dir="$1" fpath="$2" name_q="$3" orcid_q="$4" aff_q="$5" cc_q="$6" fld_q="$7"
  local deg_q="$8" pdoc_q="$9" hon_q="${10}" py_q="${11}" brd_q="${12}" gr_q="${13}" cur_yr="${14}" user_seed="${15}" max_k="${16}"
  local disp_name="${name_q:-Local Subject}" surname=""
  if [[ -n "${name_q}" ]]; then
    surname="$(printf '%s' "${name_q}" | LC_ALL=C awk '{print $NF}')"
  fi
  local ingested="${work_dir}/file_works.tsv" manifest="${work_dir}/file_manifest.tsv"
  naoko_tab_ingest_works "${fpath}" "${surname}" "${work_dir}" > "${ingested}" || return 1
  : > "${manifest}"
  local split_list="" rem_p="" sp_f="" sub_i=0 n_sp=1
  split_list="$(naoko_model_split_chimera "${ingested}" "${work_dir}" "local_p")" || return 1
  case "${split_list}" in *$'\n'*) n_sp=2 ;; esac
  rem_p="${split_list}"
  while [[ -n "${rem_p}" ]]; do
    case "${rem_p}" in
      *$'\n'*) sp_f="${rem_p%%$'\n'*}"; rem_p="${rem_p#*$'\n'}" ;;
      *) sp_f="${rem_p}"; rem_p="" ;;
    esac
    [[ -n "${sp_f}" ]] || continue
    sub_i=$((sub_i + 1))
    [[ "${sub_i}" -le "${max_k}" ]] || break
    local cid="local_${sub_i}" cname="${disp_name}" shex=""
    [[ "${n_sp}" -gt 1 ]] && cname="${disp_name} [homonym-split #${sub_i}]"
    shex="$(naoko_compute_seed_hex "${cid}" "${user_seed}" "${cname}")"
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\tunknown\t%s\t%s\t%s\t%s\t%s\tunknown\t%s\t1.00\t%s\t%s\n' \
      "${sp_f}" "${cid}" "${cname}" "${orcid_q:-unknown}" "${aff_q:-Local File}" "${cc_q:-unknown}" \
      "${fld_q:-auto}" "${deg_q:-unknown}" "${pdoc_q:-unknown}" "${hon_q:-unknown}" \
      "${py_q:--1}" "${brd_q:-none}" "${gr_q:-0}" "${cur_yr}" "${shex}" >> "${manifest}"
  done
  printf '%s\n' "${manifest}"
}

naoko_emit_final_output() {
  local fmt="$1" reports_file="$2"
  local color_on=0
  if [[ -z "${NO_COLOR:-}" && "${TERM:-dumb}" != "dumb" && -t 1 ]]; then color_on=1; fi
  case "${fmt}" in
    text) naoko_core_render_text_reports "${color_on}" < "${reports_file}" ;;
    json|csv|tsv|xml) naoko_tab_export_reports "${fmt}" < "${reports_file}" ;;
    *) return 1 ;;
  esac
}

naoko_run_pipeline() {
  local work_dir="$1" from_snap="$2" from_file="$3" save_snap="$4" no_llm="$5" forced_eng="$6"
  local name_q="$7" orcid_q="$8" oa_q="$9" aff_q="${10}" cc_q="${11}" fld_q="${12}"
  local deg_q="${13}" pdoc_q="${14}" hon_q="${15}" py_q="${16}" brd_q="${17}" gr_q="${18}"
  local years_t="${19}" max_k="${20}" mc_runs="${21}" user_seed="${22}" fmt="${23}"
  local quiet="${24}" browser_on="${25}" u_ua="${26}" u_ck="${27}" v_dir="${28}" snap_k="${29:-${NAOKO_MODEL_MAX_CANDIDATES}}"

  local cur_yr="" manifest="" stubs_tsv="" enr_tsv="" reports_f="${work_dir}/reports.tsv"
  cur_yr="$(naoko_core_current_year)"

  if [[ -n "${from_snap}" ]]; then
    [[ "${quiet}" == "1" ]] || naoko_core_log_info "Loading deterministic snapshot ${from_snap}..."
    manifest="$(naoko_load_snapshot_bundle "${from_snap}" "${work_dir}" "${user_seed}" "${snap_k}")" || return "${NAOKO_EXIT_RUNTIME}"
  elif [[ -n "${from_file}" ]]; then
    [[ "${quiet}" == "1" ]] || naoko_core_log_info "Ingesting local works from ${from_file}..."
    manifest="$(naoko_build_file_batch "${work_dir}" "${from_file}" "${name_q}" "${orcid_q}" "${aff_q}" \
      "${cc_q}" "${fld_q}" "${deg_q}" "${pdoc_q}" "${hon_q}" "${py_q}" "${brd_q}" "${gr_q}" "${cur_yr}" "${user_seed}" "${max_k}")" || return "${NAOKO_EXIT_RUNTIME}"
  else
    if [[ -n "${u_ck}" && "${browser_on}" != "1" && "${quiet}" != "1" ]]; then
      naoko_core_log_warn "Cookies loaded without --enable-browser-engines; keyless HTML engines remain disabled."
    fi
    naoko_http_prime_runtime "${NAOKO_CONFIG_ENGINES}" || return "${NAOKO_EXIT_RUNTIME}"
    [[ "${quiet}" == "1" ]] || naoko_core_log_info "Querying bibliometric engines (max_candidates=${max_k})..."
    local disc_rc=0
    stubs_tsv="$(naoko_discover_stubs "${work_dir}" "${name_q}" "${orcid_q}" "${oa_q}" "${aff_q}" "${cc_q}" "${max_k}" "${browser_on}" "${u_ua}" "${u_ck}" "${v_dir}")" || disc_rc=$?
    if [[ -z "${stubs_tsv}" ]]; then
      if [[ "${disc_rc}" -eq "${NAOKO_DISC_NO_MATCH}" ]]; then
        naoko_core_log_info "Thank God I'm not on that one."
      else
        naoko_core_log_err "Bibliometric discovery failed due to a retrieval or connectivity error."
      fi
      return "${NAOKO_EXIT_RUNTIME}"
    fi
    if [[ "${no_llm}" != "1" ]]; then
      local q_label="${name_q:-${orcid_q:-${oa_q}}}"
      enr_tsv="$(naoko_try_llm_enrichment "${work_dir}" "${forced_eng}" "${q_label}" "${max_k}" "${orcid_q}" "${aff_q}" "${fld_q}" "${stubs_tsv}" "${browser_on}" "${u_ua}" "${u_ck}" "${v_dir}" || true)"
    fi
    manifest="$(naoko_assemble_live_batch "${work_dir}" "${stubs_tsv}" "${enr_tsv}" "${fld_q}" "${deg_q}" "${pdoc_q}" \
      "${hon_q}" "${py_q}" "${brd_q}" "${gr_q}" "${cur_yr}" "${user_seed}" "${max_k}" "${u_ua}" "${u_ck}" "${v_dir}")" || return "${NAOKO_EXIT_RUNTIME}"
  fi

  if [[ -n "${save_snap}" ]]; then
    naoko_save_snapshot_bundle "${manifest}" "${save_snap}" || return "${NAOKO_EXIT_RUNTIME}"
    [[ "${quiet}" == "1" ]] || naoko_core_log_info "Saved deterministic snapshot to ${save_snap}"
  fi

  naoko_model_evaluate_batch "${NAOKO_CONFIG_FIELDS}" "${manifest}" "${years_t}" "${mc_runs}" > "${reports_f}" || return "${NAOKO_EXIT_RUNTIME}"
  naoko_emit_final_output "${fmt}" "${reports_f}" || return "${NAOKO_EXIT_RUNTIME}"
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

naoko_require_opt_arg() {
  local flag="$1" argc="$2"
  [[ "${argc}" -ge 2 ]] && return 0
  naoko_core_log_err "Missing argument for ${flag}"
  return 1
}

naoko_parse_uint_opt() {
  local flag="$1" argc="$2" val="${3:-}" min_v="$4" max_v="$5"
  naoko_require_opt_arg "${flag}" "${argc}" || return 1
  if ! naoko_core_validate_uint_range "${val}" "${min_v}" "${max_v}"; then
    naoko_core_log_err "Invalid ${flag}: ${val} (expected integer in [${min_v}..${max_v}])"
    return 1
  fi
  printf '%s\n' "${val}"
}

naoko_parse_validated_opt() {
  local flag="$1" argc="$2" raw="${3:-}" out=""
  naoko_require_opt_arg "${flag}" "${argc}" || return 1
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
  local u_ua="" u_ck="" v_dir="${XDG_CONFIG_HOME:-${HOME:-}/.config}/naoko/sessions" from_browser="" ck_rc=0 snap_k="${NAOKO_MODEL_MAX_CANDIDATES}"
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
      --from-file)      naoko_require_opt_arg "$1" "$#" || return "${NAOKO_EXIT_USAGE}"; from_file="$2"; shift 2 ;;
      --save-snapshot)  naoko_require_opt_arg "$1" "$#" || return "${NAOKO_EXIT_USAGE}"; save_snap="$2"; shift 2 ;;
      --from-snapshot)  naoko_require_opt_arg "$1" "$#" || return "${NAOKO_EXIT_USAGE}"; from_snap="$2"; shift 2 ;;
      --degree)         deg_q="$(naoko_parse_validated_opt "$1" "$#" "${2:-}")" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      --prof-doc)       pdoc_q="$(naoko_parse_validated_opt "$1" "$#" "${2:-}")" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      --honors)         hon_q="$(naoko_parse_validated_opt "$1" "$#" "${2:-}")" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      --phd-year)       py_q="$(naoko_parse_uint_opt "$1" "$#" "${2:-}" 1940 2100)" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      --board)          brd_q="$(naoko_parse_validated_opt "$1" "$#" "${2:-}")" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      --grants)         gr_q="$(naoko_parse_uint_opt "$1" "$#" "${2:-}" 0 500)" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      -y|--years)       years_t="$(naoko_parse_uint_opt "$1" "$#" "${2:-}" 1 40)" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      -k|--max-candidates) max_k="$(naoko_parse_uint_opt "$1" "$#" "${2:-}" 1 32)" || return "${NAOKO_EXIT_USAGE}"; snap_k="${max_k}"; shift 2 ;;
      --mc-runs)        mc_runs="$(naoko_parse_uint_opt "$1" "$#" "${2:-}" 100 25000)" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      --seed)           user_seed="$(naoko_parse_uint_opt "$1" "$#" "${2:-}" 0 2147483647)" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      --engine)         forced_eng="$(naoko_parse_validated_opt "$1" "$#" "${2:-}")" || return "${NAOKO_EXIT_USAGE}"; shift 2 ;;
      --no-llm)         no_llm="1"; shift ;;
      --enable-browser-engines) browser_on="1"; shift ;;
      --user-agent)     naoko_require_opt_arg "$1" "$#" || return "${NAOKO_EXIT_USAGE}"; u_ua="$2"; shift 2 ;;
      --cookie-file)    naoko_require_opt_arg "$1" "$#" || return "${NAOKO_EXIT_USAGE}"; u_ck="$2"; shift 2 ;;
      --from-browser)   naoko_require_opt_arg "$1" "$#" || return "${NAOKO_EXIT_USAGE}"; from_browser="$2"; shift 2 ;;
      --session-dir)    naoko_require_opt_arg "$1" "$#" || return "${NAOKO_EXIT_USAGE}"; v_dir="$2"; shift 2 ;;
      --format)         naoko_require_opt_arg "$1" "$#" || return "${NAOKO_EXIT_USAGE}"; fmt="$2"; shift 2 ;;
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
  _NAOKO_RUNTIME_CLEANED=0
  trap 'naoko_cleanup_trap' EXIT; trap 'naoko_cleanup_trap; exit 130' INT; trap 'naoko_cleanup_trap; exit 143' TERM
  _NAOKO_RUNTIME_TMPDIR="$(naoko_core_mktemp_dir)" || return "${NAOKO_EXIT_RUNTIME}"
  if [[ -n "${from_browser}" ]]; then
    u_ck="$(naoko_cook_wire "${from_browser}" "${_NAOKO_RUNTIME_TMPDIR}" "${quiet}" "${u_ck}")" || { ck_rc=$?; return "${ck_rc}"; }
  fi
  naoko_run_pipeline "${_NAOKO_RUNTIME_TMPDIR}" "${from_snap}" "${from_file}" "${save_snap}" "${no_llm}" \
    "${forced_eng}" "${name_q}" "${orcid_q}" "${oa_q}" "${aff_q}" "${cc_q}" "${fld_q}" \
    "${deg_q}" "${pdoc_q}" "${hon_q}" "${py_q}" "${brd_q}" "${gr_q}" \
    "${years_t}" "${max_k}" "${mc_runs}" "${user_seed}" "${fmt}" "${quiet}" "${browser_on}" "${u_ua}" "${u_ck}" "${v_dir}" "${snap_k}"
}

