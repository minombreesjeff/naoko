#!/usr/bin/env bash
# naoko - Monolithic Unix CLI for deterministic & search-LLM scientometric/psychometric projection
# Target baseline: GNU bash 3.2.57(1)-release (macOS/OS X Intel & ARM, BSDs, Debian, Slackware)
set -euo pipefail

naoko_resolve_script_dir() {
  local src="${BASH_SOURCE[0]}" dir="" link="" hops=0
  while [[ -L "${src}" && "${hops}" -lt 16 ]]; do
    hops=$((hops + 1))
    dir="$(cd -P -- "$(dirname -- "${src}")" >/dev/null 2>&1 && pwd -P)" || return 1
    link="$(readlink "${src}")" || return 1
    case "${link}" in /*) src="${link}" ;; *) src="${dir}/${link}" ;; esac
  done
  cd -P -- "$(dirname -- "${src}")" >/dev/null 2>&1 && pwd -P
}

SCRIPT_DIR="$(naoko_resolve_script_dir)"
readonly SCRIPT_DIR

source "${SCRIPT_DIR}/lib/core.sh"
source "${SCRIPT_DIR}/lib/math.sh"
source "${SCRIPT_DIR}/lib/json.sh"
source "${SCRIPT_DIR}/lib/session.sh"
source "${SCRIPT_DIR}/lib/cookies_live.sh"
source "${SCRIPT_DIR}/lib/http.sh"
source "${SCRIPT_DIR}/lib/tabular.sh"
source "${SCRIPT_DIR}/lib/models.sh"

readonly NAOKO_CONFIG_ENGINES="${SCRIPT_DIR}/config/engines.json"
readonly NAOKO_CONFIG_PROMPTS="${SCRIPT_DIR}/config/prompts.json"
readonly NAOKO_CONFIG_FIELDS="${SCRIPT_DIR}/config/fields.tsv"

_NAOKO_RUNTIME_TMPDIR=""
naoko_cleanup_trap() {
  if [[ -n "${_NAOKO_RUNTIME_TMPDIR:-}" ]]; then
    naoko_core_cleanup_dir "${_NAOKO_RUNTIME_TMPDIR}" || true
    _NAOKO_RUNTIME_TMPDIR=""
  fi
}
trap 'naoko_cleanup_trap' EXIT INT TERM

naoko_usage() {
  cat << 'EOF_USAGE'
Usage: naoko [OPTIONS] [FIRST_NAME LAST_NAME]

Deterministic & LLM-assisted academic trajectory, field-Gaussian, and synthetic psychometric CLI.

Target & Disambiguation Options:
  -n, --name STR               Subject researcher full name (or pass positionally)
      --orcid ID               Deterministic targeted lookup by ORCID (ISO 7064 verified)
      --openalex ID            Deterministic targeted lookup by OpenAlex Author ID (A...)
  -a, --affiliation STR        Institution filter / disambiguation hint
  -f, --field CODE             Disciplinary code from config/fields.tsv (default: auto)
      --country ISO2           2-letter country filter / hint

Offline Input, Snapshot & Credential Overrides:
      --from-file PATH         Evaluate local works (.csv|.tsv|.xlsx|.ods|.xml|.bib|.ris)
      --save-snapshot PATH     Atomically save resolved batch snapshot for offline replay
      --from-snapshot PATH     Deterministically replay a saved snapshot (zero network I/O)
      --degree ENUM            Override highest_degree (PhD|MD_PhD|Professional_Doctorate|MSc|BSc)
      --prof-doc ENUM          Override professional_doctorate (MD|DVM|JD|PharmD|DDS|none)
      --honors ENUM            Override degree_honors (summa_cum_laude|cum_laude|first_class_honors|standard)
      --phd-year YYYY          Override doctoral graduation year
      --board STR              Override specialist board certification code
      --grants INT             Override Principal Investigator grant count

Projection & Engine Controls:
  -y, --years INT              Projection horizon in years [1..40] (default: 10)
  -k, --max-candidates INT     Maximum parallel homonym profiles [1..32] (default: 5)
      --mc-runs INT            Seeded Monte Carlo runs per profile [100..25000] (default: 3000)
      --seed UINT              Explicit deterministic integer seed override
      --engine ID              Force specific enrichment engine ID
      --no-llm                 Pure deterministic bibliometric mode (skip LLM/web enrichment)

Browser Session Import (asuka OC4/S4 compliant):
      --user-agent STR         Custom User-Agent for browser-capable web search engines
      --cookie-file PATH       Exported Netscape cookies.txt (host-pinned per engine)
      --from-browser ID        Opt-in read-only cookie import from local browser stores
      --session-dir DIR        Staged 0600 per-host session vault directory
      --enable-browser-engines Enable keyless HTML search fallbacks (DuckDuckGo/Scholar)
      --cookie-help            Print safe cookie/UA export & vault setup guide

Output & Diagnostics:
      --format FMT             Output format: text|json|csv|tsv|xml (default: text)
      --json                   Alias for --format json
  -q, --quiet                  Suppress informational stderr progress logs
  -v, --verbose                Enable debug diagnostics on stderr
  -h, --help                   Show this help text and exit 0
      --version                Show version and exit 0
EOF_USAGE
}

naoko_allowed_fields_csv() {
  LC_ALL=C awk -F '\t' '!/^[[:space:]]*(#|$)/ && NF == 17 {
    out = (out == "") ? $1 : (out "," $1)
  } END { printf "%s\n", out }' "${NAOKO_CONFIG_FIELDS}"
}

naoko_validate_field_code() {
  local raw="${1:-}" lc=""
  case "${raw}" in
    ''|*[!A-Za-z0-9_]*) naoko_core_log_err "Invalid --field: ${raw}"; return 1 ;;
  esac
  lc="$(printf '%s' "${raw}" | LC_ALL=C tr 'A-Z' 'a-z')"
  if [[ "${lc}" == "auto" ]]; then
    printf 'auto\n'
    return 0
  fi
  if _NK_FLD="${lc}" LC_ALL=C awk -F '\t' '
    !/^[[:space:]]*(#|$)/ && NF == 17 && $1 == ENVIRON["_NK_FLD"] { ok = 1; exit 0 }
    END { exit (ok ? 0 : 1) }' "${NAOKO_CONFIG_FIELDS}"; then
    printf '%s\n' "${lc}"
    return 0
  fi
  naoko_core_log_err "Invalid --field: ${raw}"
  return 1
}

naoko_validate_llm_engine() {
  local raw="${1:-}" lc="" tbl=""
  case "${raw}" in
    ''|*[!A-Za-z0-9_]*) naoko_core_log_err "Invalid --engine: ${raw}"; return 1 ;;
  esac
  lc="$(printf '%s' "${raw}" | LC_ALL=C tr 'A-Z' 'a-z')"
  tbl="$(naoko_json_query_table ".engines" "id,kind" "${NAOKO_CONFIG_ENGINES}" 2>/dev/null)" || {
    naoko_core_log_err "Failed to load engine registry: ${NAOKO_CONFIG_ENGINES}"
    return 1
  }
  if _NK_ENG="${lc}" LC_ALL=C awk -F '\t' '
    $1 == ENVIRON["_NK_ENG"] && $2 == "llm_search" { ok = 1; exit 0 }
    END { exit (ok ? 0 : 1) }' <<EOF_ENG
${tbl}
EOF_ENG
  then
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
    printf '%s:%s' "${ident}" "${user_seed}" | naoko_core_sha256
  else
    printf '%s' "${ident}" | naoko_core_sha256
  fi
}

naoko_filter_stubs() {
  local raw_stubs="$1" aff_q="$2" cc_q="$3" max_k="$4"
  _NK_AFF="${aff_q}" _NK_CC="${cc_q}" LC_ALL=C awk -F '\t' -v lim="${max_k}" \
    -v rc_empty="${NAOKO_DISC_NO_MATCH}" '
  BEGIN { af = tolower(ENVIRON["_NK_AFF"]); cc = toupper(ENVIRON["_NK_CC"]); kept = 0 }
  {
    if (af != "" && (tolower($4) == "unknown" || index(tolower($4), af) == 0)) { next }
    if (cc != "" && toupper($5) != cc) { next }
    kept++; print $0
    if (kept >= (lim + 0)) { exit 0 }
  }
  END { if (kept == 0) { exit rc_empty } }' <<EOF_ST
${raw_stubs}
EOF_ST
}

naoko_discover_by_id() {
  local resp="$1" orcid_q="$2" oa_q="$3" u_ua="$4" u_ck="$5" v_dir="$6"
  local raw_stubs="" rc=0 ok_cnt=0 err_cnt=0
  if [[ -n "${oa_q}" ]]; then
    rc=0; naoko_http_execute_engine "${NAOKO_CONFIG_ENGINES}" "openalex_author_by_id" "${resp}" "" "${oa_q}" "" "" 1 "" "${u_ua}" "${u_ck}" "${v_dir}" 2>/dev/null || rc=$?
    if [[ "${rc}" -eq 0 ]]; then
      if raw_stubs="$(naoko_core_openalex_authors_to_stubs "${resp}")"; then ok_cnt=1; else err_cnt=1; fi
    elif [[ "${rc}" -eq "${NAOKO_HTTP_NOT_FOUND}" ]]; then
      ok_cnt=1
    else
      err_cnt=1
    fi
  elif [[ -n "${orcid_q}" ]]; then
    rc=0; naoko_http_execute_engine "${NAOKO_CONFIG_ENGINES}" "openalex_author_by_id" "${resp}" "" "orcid:${orcid_q}" "" "" 1 "" "${u_ua}" "${u_ck}" "${v_dir}" 2>/dev/null || rc=$?
    if [[ "${rc}" -eq 0 ]]; then
      if raw_stubs="$(naoko_core_openalex_authors_to_stubs "${resp}")"; then ok_cnt=1; else err_cnt=1; fi
    elif [[ "${rc}" -ne "${NAOKO_HTTP_NOT_FOUND}" ]]; then
      err_cnt=1
    fi
    if [[ -z "${raw_stubs}" ]]; then
      rc=0; naoko_http_execute_engine "${NAOKO_CONFIG_ENGINES}" "openalex_authors" "${resp}" "${orcid_q}" "" "" "" 1 "" "${u_ua}" "${u_ck}" "${v_dir}" 2>/dev/null || rc=$?
      if [[ "${rc}" -eq 0 ]]; then
        if raw_stubs="$(naoko_core_openalex_authors_to_stubs "${resp}")"; then ok_cnt=1; err_cnt=0; else err_cnt=1; fi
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
  local eng_id="$1" resp="$2" name_q="$3" aff_q="$4" cc_q="$5" max_k="$6" u_ua="$7" u_ck="$8" v_dir="$9"
  local caps="" max_p=2 per_p=25 page=1 page_stubs="" acc="" raw_n=0 saw_raw=0 ok_p=0
  caps="$(naoko_engine_page_caps "${eng_id}")"
  max_p="${caps%%$'\t'*}"; per_p="${caps#*$'\t'}"
  while [[ "${page}" -le "${max_p}" ]]; do
    naoko_http_execute_engine "${NAOKO_CONFIG_ENGINES}" "${eng_id}" "${resp}" "${name_q}" "" "" "" "${page}" "" "${u_ua}" "${u_ck}" "${v_dir}" 2>/dev/null || break
    if [[ "${eng_id}" == "openalex_authors" ]]; then
      page_stubs="$(naoko_core_openalex_authors_to_stubs "${resp}")" || return 1
    else
      page_stubs="$(naoko_core_s2_authors_to_stubs "${resp}")" || return 1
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
  local work_dir="$1" name_q="$2" orcid_q="$3" oa_q="$4" aff_q="$5" cc_q="$6" max_k="$7" browser_on="$8" u_ua="$9" u_ck="${10}" v_dir="${11}"
  local resp="${work_dir}/disc.json" raw_stubs="" gs_snips="" rc=0 ok_cnt=0 err_cnt=0 had_stubs=0
  if [[ -n "${oa_q}" || -n "${orcid_q}" ]]; then
    rc=0; raw_stubs="$(naoko_discover_by_id "${resp}" "${orcid_q}" "${oa_q}" "${u_ua}" "${u_ck}" "${v_dir}")" || rc=$?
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
    rc=0; naoko_discover_paged_api "openalex_authors" "${resp}" "${name_q}" "${aff_q}" "${cc_q}" "${max_k}" "${u_ua}" "${u_ck}" "${v_dir}" || rc=$?
    [[ "${rc}" -eq 0 ]] && return 0
    if [[ "${rc}" -eq 4 ]]; then had_stubs=1; ok_cnt=$((ok_cnt + 1))
    elif [[ "${rc}" -eq "${NAOKO_DISC_NO_MATCH}" ]]; then ok_cnt=$((ok_cnt + 1))
    else err_cnt=$((err_cnt + 1)); fi

    rc=0; naoko_discover_paged_api "semanticscholar_author_search" "${resp}" "${name_q}" "${aff_q}" "${cc_q}" "${max_k}" "${u_ua}" "${u_ck}" "${v_dir}" || rc=$?
    [[ "${rc}" -eq 0 ]] && return 0
    if [[ "${rc}" -eq 4 ]]; then had_stubs=1; ok_cnt=$((ok_cnt + 1))
    elif [[ "${rc}" -eq "${NAOKO_DISC_NO_MATCH}" ]]; then ok_cnt=$((ok_cnt + 1))
    elif [[ "${ok_cnt}" -eq 0 || -n "${S2_API_KEY:-}" ]]; then err_cnt=$((err_cnt + 1)); fi
  fi
  if [[ "${browser_on}" == "1" && -n "${name_q}" ]]; then
    rc=0; naoko_http_execute_engine "${NAOKO_CONFIG_ENGINES}" "google_scholar_profiles" "${resp}" "${name_q}" "" "" "" 1 "" "${u_ua}" "${u_ck}" "${v_dir}" 2>/dev/null || rc=$?
    if [[ "${rc}" -eq 0 ]]; then
      ok_cnt=$((ok_cnt + 1))
      gs_snips="$(naoko_http_parse_html_snippets "html:gscholar_authors" "${resp}" 2>/dev/null || true)"
      [[ -n "${gs_snips}" ]] && raw_stubs="$(_NK_NM="${name_q}" LC_ALL=C awk -F '\t' '
        NF >= 3 && $2 ~ /^[A-Za-z0-9_-]+$/ && length($2) >= 6 && length($2) <= 32 {
          printf "GS:%s\t%s\tunknown\t%s\tunknown\t0\t0\t0\t0\tgeneral\n",
            $2, ($4 != "" ? $4 : ENVIRON["_NK_NM"]), ($3 != "" ? $3 : "unknown")
        }' <<EOF_GS
${gs_snips}
EOF_GS
)"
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
  local resp="$1" author_id="$2" u_ua="$3" u_ck="$4" v_dir="$5" author_name="${6:-}"
  local gs_id="${author_id#GS:}" caps="" max_p=2 per_p=100 page=1 chunk="" raw_cnt=0
  case "${gs_id}" in ''|*[!A-Za-z0-9_-]*) return 1 ;; esac
  [[ "${#gs_id}" -ge 6 && "${#gs_id}" -le 32 ]] || return 1
  caps="$(naoko_engine_page_caps "google_scholar_works")"
  max_p="${caps%%$'\t'*}"; per_p="${caps#*$'\t'}"
  while [[ "${page}" -le "${max_p}" ]]; do
    naoko_http_execute_engine "${NAOKO_CONFIG_ENGINES}" "google_scholar_works" \
      "${resp}" "" "" "${gs_id}" "" "${page}" "" "${u_ua}" "${u_ck}" "${v_dir}" 2>/dev/null || return 1
    chunk="$(naoko_http_parse_html_snippets "html:gscholar_works" "${resp}" "${author_name}" 2>/dev/null)" || return 1
    [[ -n "${chunk}" ]] && printf '%s\n' "${chunk}"
    raw_cnt="$(printf '%s\n' "${chunk}" | LC_ALL=C awk 'NF >= 6 { c++ } END { print c + 0 }')"
    [[ "${raw_cnt}" -ge "${per_p}" ]] || break
    page=$((page + 1))
  done
  return 0
}

naoko_fetch_works_for_author() {
  local work_dir="$1" author_id="$2" out_works="$3" u_ua="$4" u_ck="$5" v_dir="$6" author_name="${7:-}"
  : > "${out_works}"
  local resp="${work_dir}/works_page.json" raw_stream="" rc=0
  case "${author_id}" in
    GS:*) raw_stream="$(naoko_fetch_gs_works "${resp}" "${author_id}" "${u_ua}" "${u_ck}" "${v_dir}" "${author_name}")" || rc=$? ;;
    S2:*) raw_stream="$(naoko_fetch_s2_works "${resp}" "${author_id}" "${u_ua}" "${u_ck}" "${v_dir}")" || rc=$? ;;
    *)    raw_stream="$(naoko_fetch_oa_works "${resp}" "${author_id}" "${u_ua}" "${u_ck}" "${v_dir}")" || rc=$? ;;
  esac
  rm -f -- "${resp}"
  if [[ "${rc}" -ne 0 ]]; then
    : > "${out_works}"
    return 1
  fi
  [[ -n "${raw_stream}" ]] || return 0
  naoko_dedup_works_tsv > "${out_works}" <<EOF_WRAW
${raw_stream}
EOF_WRAW
}

naoko_engine_page_caps() {
  local eng_id="$1" erow="" max_p="" per_p=""
  erow="$(naoko_http_load_engine_row "${NAOKO_CONFIG_ENGINES}" "${eng_id}" 2>/dev/null || true)"
  max_p="$(printf '%s\n' "${erow}" | cut -f21)"
  per_p="$(printf '%s\n' "${erow}" | cut -f22)"
  naoko_core_validate_uint_range "${max_p}" 1 20 || max_p=5
  naoko_core_validate_uint_range "${per_p}" 1 1000 || per_p=100
  printf '%s\t%s\n' "${max_p}" "${per_p}"
}

naoko_dedup_works_tsv() {
  LC_ALL=C awk -F '\t' -v cap="${NAOKO_MODEL_MAX_WORKS}" '
    /^#META\t/ { next }
    NF >= 6 && $1 != "" && !seen[$1]++ {
      n++
      if (n <= (cap + 0)) { print }
    }'
}

naoko_fetch_s2_works() {
  local resp="$1" author_id="$2" u_ua="$3" u_ck="$4" v_dir="$5"
  local s2_id="${author_id#S2:}" caps="" max_p=5 per_p=100 page=1 chunk="" mline="" raw_cnt=0
  caps="$(naoko_engine_page_caps "semanticscholar_author_papers")"
  max_p="${caps%%$'\t'*}"; per_p="${caps#*$'\t'}"
  while [[ "${page}" -le "${max_p}" ]]; do
    naoko_http_execute_engine "${NAOKO_CONFIG_ENGINES}" "semanticscholar_author_papers" \
      "${resp}" "" "" "${s2_id}" "" "${page}" "" "${u_ua}" "${u_ck}" "${v_dir}" 2>/dev/null || return 1
    chunk="$(naoko_core_s2_papers_to_tsv "${resp}" "${author_id}" 1 "${page}" 2>/dev/null)" || return 1
    mline="${chunk%%$'\n'*}"
    raw_cnt="${mline#*$'\t'}"
    printf '%s\n' "${chunk}"
    [[ "${raw_cnt}" -ge "${per_p}" ]] || break
    page=$((page + 1))
  done
  return 0
}

naoko_fetch_oa_page() {
  local resp="$1" author_id="$2" page="$3" sort_by="$4" u_ua="$5" u_ck="$6" v_dir="$7"
  naoko_http_execute_engine "${NAOKO_CONFIG_ENGINES}" "openalex_works" "${resp}" \
    "" "" "${author_id}" "" "${page}" "" "${u_ua}" "${u_ck}" "${v_dir}" "${sort_by}" 2>/dev/null || return 1
  naoko_core_openalex_works_to_tsv "${resp}" "${author_id}" 1 2>/dev/null
}

naoko_fetch_oa_works() {
  local resp="$1" author_id="$2" u_ua="$3" u_ck="$4" v_dir="$5"
  local caps="" max_p=5 per_p=200 chunk="" mline="" rest="" raw_cnt=0 meta_cnt=0 min_c=0
  caps="$(naoko_engine_page_caps "openalex_works")"
  max_p="${caps%%$'\t'*}"; per_p="${caps#*$'\t'}"
  chunk="$(naoko_fetch_oa_page "${resp}" "${author_id}" 1 "cited_by_count:desc" "${u_ua}" "${u_ck}" "${v_dir}")" || return 1
  mline="${chunk%%$'\n'*}"; rest="${mline#*$'\t'}"
  raw_cnt="${rest%%$'\t'*}"; rest="${rest#*$'\t'}"
  meta_cnt="${rest%%$'\t'*}"; min_c="${rest#*$'\t'}"
  printf '%s\n' "${chunk}"
  [[ "${raw_cnt}" -ge "${per_p}" && "${max_p}" -ge 2 ]] || return 0

  local budget=$((max_p * per_p)) used_p=1 rpage=1 page=2 req_p=2 sort_mode=""
  if [[ "${meta_cnt}" -gt "${budget}" ]]; then
    if [[ "${min_c}" -ge 10 && "${max_p}" -ge 4 ]]; then
      chunk="$(naoko_fetch_oa_page "${resp}" "${author_id}" 2 "cited_by_count:desc" "${u_ua}" "${u_ck}" "${v_dir}")" || return 1
      printf '%s\n' "${chunk}"; used_p=2
    fi
    while [[ "${rpage}" -le $((max_p - used_p)) ]]; do
      chunk="$(naoko_fetch_oa_page "${resp}" "${author_id}" "${rpage}" "publication_year:desc" "${u_ua}" "${u_ck}" "${v_dir}")" || return 1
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
    chunk="$(naoko_fetch_oa_page "${resp}" "${author_id}" "${req_p}" "${sort_mode}" "${u_ua}" "${u_ck}" "${v_dir}")" || return 1
    mline="${chunk%%$'\n'*}"; rest="${mline#*$'\t'}"; raw_cnt="${rest%%$'\t'*}"
    printf '%s\n' "${chunk}"
    [[ "${raw_cnt}" -ge "${per_p}" ]] || break
    page=$((page + 1))
  done
}

naoko_collect_web_snippets() {
  local work_dir="$1" subj_name="$2" orc_h="$3" aff_h="$4" fld_h="$5" browser_on="$6" u_ua="$7" u_ck="$8" v_dir="$9"
  naoko_core_interpolate_prompt "${NAOKO_CONFIG_PROMPTS}" "web_query_cv_v1" "${work_dir}" \
    "${subj_name}" "5" "${orc_h}" "${aff_h}" "${fld_h}" "default_general" "" "" >/dev/null || return 1
  local q_str="" req_f="${work_dir}/wsearch_req.json" resp_f="${work_dir}/wsearch_resp.out"
  local eng="" cols="" caps="" per_p="" snips=""
  q_str="$(cat "${work_dir}/prompt_usr.txt")"
  for eng in tavily_search exa_search; do
    cols="title,url,content"
    [[ "${eng}" == "exa_search" ]] && cols="title,url,text"
    caps="$(naoko_engine_page_caps "${eng}")"; per_p="${caps#*$'\t'}"
    naoko_json_build_llm_payload "${eng}" "" "" "${q_str}" "0.0" "${per_p}" > "${req_f}" 2>/dev/null || continue
    if naoko_http_execute_engine "${NAOKO_CONFIG_ENGINES}" "${eng}" "${resp_f}" "${q_str}" "" "" "" 1 "${req_f}" "${u_ua}" "${u_ck}" "${v_dir}" 2>/dev/null; then
      snips="$(naoko_json_query_table ".results" "${cols}" "${resp_f}" 2>/dev/null | LC_ALL=C awk -F '\t' '$1 != "" || $2 != "" || $3 != ""' || true)"
      [[ -n "${snips}" ]] && { printf '%s\n' "${snips}"; return 0; }
    fi
  done
  if naoko_http_execute_engine "${NAOKO_CONFIG_ENGINES}" "brave_web_search" "${resp_f}" "${q_str}" "" "" "" 1 "" "${u_ua}" "${u_ck}" "${v_dir}" 2>/dev/null; then
    snips="$(naoko_json_query_table ".web.results" "title,url,description" "${resp_f}" 2>/dev/null | LC_ALL=C awk -F '\t' '$1 != "" || $2 != "" || $3 != ""' || true)"
    [[ -n "${snips}" ]] && { printf '%s\n' "${snips}"; return 0; }
  fi
  if [[ "${browser_on}" == "1" ]]; then
    if naoko_http_execute_engine "${NAOKO_CONFIG_ENGINES}" "duckduckgo_html" "${resp_f}" "${q_str}" "" "" "" 1 "" "${u_ua}" "${u_ck}" "${v_dir}" 2>/dev/null; then
      snips="$(naoko_http_parse_html_snippets "html:ddg_results" "${resp_f}" 2>/dev/null || true)"
      [[ -n "${snips}" ]] && { printf '%s\n' "${snips}"; return 0; }
    fi
  fi
  return 1
}

naoko_try_llm_enrichment() {
  local work_dir="$1" forced_eng="$2" subj_name="$3" max_k="$4" orc_h="$5" aff_h="$6" fld_h="$7" stubs_tsv="$8" browser_on="$9" u_ua="${10}" u_ck="${11}" v_dir="${12}"
  local allowed_flds="" snips="" tmpl_id="cv_disambiguate_v1" p_meta="" temp="0.0" max_toks="1536" sys_txt="" usr_txt=""
  naoko_core_prime_prompts "${NAOKO_CONFIG_PROMPTS}" || return 1
  allowed_flds="$(naoko_allowed_fields_csv)"
  snips="$(naoko_collect_web_snippets "${work_dir}" "${subj_name}" "${orc_h}" "${aff_h}" "${fld_h}" "${browser_on}" "${u_ua}" "${u_ck}" "${v_dir}" || true)"
  [[ -n "${snips}" ]] && tmpl_id="snippet_to_profile_v1"

  p_meta="$(naoko_core_interpolate_prompt "${NAOKO_CONFIG_PROMPTS}" "${tmpl_id}" "${work_dir}" \
    "${subj_name}" "${max_k}" "${orc_h}" "${aff_h}" "${fld_h}" "${allowed_flds}" "${stubs_tsv}" "${snips}")" || return 1
  temp="$(printf '%s\n' "${p_meta}" | cut -f1)"
  max_toks="$(printf '%s\n' "${p_meta}" | cut -f2)"
  sys_txt="$(cat "${work_dir}/prompt_sys.txt")"
  usr_txt="$(cat "${work_dir}/prompt_usr.txt")"

  local engines_list="openrouter_online perplexity_sonar gemini_grounded openai_responses_search"
  [[ -n "${forced_eng}" ]] && engines_list="${forced_eng}"
  local eng="" erow="" menv="" dmod="" mod_name="" x_path="" post_f="${work_dir}/llm_req.json" resp_f="${work_dir}/llm_resp.json" rc=0 llm_txt=""
  for eng in ${engines_list}; do
    erow="$(naoko_http_load_engine_row "${NAOKO_CONFIG_ENGINES}" "${eng}" 2>/dev/null || true)"
    [[ -n "${erow}" ]] || continue
    menv="$(printf '%s\n' "${erow}" | cut -f14)"; dmod="$(printf '%s\n' "${erow}" | cut -f15)"
    x_path="$(printf '%s\n' "${erow}" | cut -f23)"; mod_name="${dmod}"
    if naoko_http_is_env_ident "${menv}" && [[ -n "${!menv:-}" ]]; then mod_name="${!menv}"; fi
    naoko_json_build_llm_payload "${eng}" "${mod_name}" "${sys_txt}" "${usr_txt}" "${temp}" "${max_toks}" > "${post_f}" || continue
    rc=0
    naoko_http_execute_engine "${NAOKO_CONFIG_ENGINES}" "${eng}" "${resp_f}" "${subj_name}" "" "" "" 1 "${post_f}" "${u_ua}" "${u_ck}" "${v_dir}" || rc=$?
    [[ "${rc}" -eq "${NAOKO_HTTP_SKIP_NO_AUTH}" || "${rc}" -ne 0 ]] && continue
    llm_txt="$(naoko_json_extract_llm_text "${x_path}" "${resp_f}" 2>/dev/null || true)"
    if [[ -n "${llm_txt}" ]]; then
      naoko_json_parse_enrichment_tsv "${llm_txt}" "${allowed_flds}" && return 0
    fi
  done
  return 1
}

naoko_merge_candidate_meta() {
  local stub_row="$1" eline="$2" fld_opt="$3" deg_opt="$4" pdoc_opt="$5" hon_opt="$6" py_opt="$7" brd_opt="$8" gr_opt="$9"
  local aid="" nm="" orc="" aff="" cc="" f_asjc="" top="" e_orc="" e_aff="" e_fld=""
  aid="$(printf '%s\n' "${stub_row}" | cut -f1)"; nm="$(printf '%s\n' "${stub_row}" | cut -f2)"
  orc="$(printf '%s\n' "${stub_row}" | cut -f3)"; aff="$(printf '%s\n' "${stub_row}" | cut -f4)"
  cc="$(printf '%s\n' "${stub_row}" | cut -f5)";  f_asjc="$(printf '%s\n' "${stub_row}" | cut -f9)"
  top="$(printf '%s\n' "${stub_row}" | cut -f10)"
  local fhint="${fld_opt}" deg="${deg_opt:-unknown}" pdoc="${pdoc_opt:-unknown}" hon="${hon_opt:-unknown}"
  local py="${py_opt:--1}" brd="${brd_opt:-none}" rnk="unknown" gr="${gr_opt:-0}" conf="0.85" sec="unknown"
  if [[ -n "${eline}" ]]; then
    e_orc="$(printf '%s\n' "${eline}" | cut -f3)"; e_aff="$(printf '%s\n' "${eline}" | cut -f4)"
    e_fld="$(printf '%s\n' "${eline}" | cut -f6)"
    [[ "${orc}" == "unknown" && -n "${e_orc}" && "${e_orc}" != "unknown" ]] && orc="${e_orc}"
    [[ "${aff}" == "unknown" && -n "${e_aff}" && "${e_aff}" != "unknown" ]] && aff="${e_aff}"
    if [[ "${fhint}" == "auto" && -n "${e_fld}" && "${e_fld}" != "unknown" && "${e_fld}" != "default_general" && "${e_fld}" != "auto" ]]; then
      fhint="${e_fld}"
    fi
    sec="$(printf '%s\n' "${eline}" | cut -f7)"
    [[ -z "${deg_opt}" ]]  && deg="$(printf '%s\n' "${eline}" | cut -f8)"
    [[ -z "${pdoc_opt}" ]] && pdoc="$(printf '%s\n' "${eline}" | cut -f9)"
    [[ -z "${hon_opt}" ]]  && hon="$(printf '%s\n' "${eline}" | cut -f10)"
    [[ -z "${py_opt}" ]]   && py="$(printf '%s\n' "${eline}" | cut -f11)"
    [[ -z "${brd_opt}" ]]  && brd="$(printf '%s\n' "${eline}" | cut -f12)"
    rnk="$(printf '%s\n' "${eline}" | cut -f13)"
    [[ -z "${gr_opt}" ]]   && gr="$(printf '%s\n' "${eline}" | cut -f14)"
    conf="$(printf '%s\n' "${eline}" | cut -f15)"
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
  local work_dir="$1" stubs_tsv="$2" enr_tsv="$3" fld_opt="$4" deg_opt="$5" pdoc_opt="$6" hon_opt="$7"
  local py_opt="$8" brd_opt="$9" gr_opt="${10}" cur_yr="${11}" user_seed="${12}" max_k="${13}" u_ua="${14}" u_ck="${15}" v_dir="${16}"
  local manifest="${work_dir}/batch_manifest.tsv" idx=0 total_emitted=0 line=""
  : > "${manifest}"
  while IFS= read -r line || [[ -n "${line}" ]]; do
    [[ -n "${line}" ]] || continue
    idx=$((idx + 1))
    local aid="" s_nm="" s_orc="" eline="" base15="" raw_w="${work_dir}/raw_works_${idx}.tsv" split_list="" sp_f="" sub_i=0 n_sp=0
    aid="$(printf '%s\n' "${line}" | cut -f1)"; s_orc="$(printf '%s\n' "${line}" | cut -f3)"
    s_nm="$(printf '%s\n' "${line}" | cut -f2)"
    if ! naoko_fetch_works_for_author "${work_dir}" "${aid}" "${raw_w}" "${u_ua}" "${u_ck}" "${v_dir}" "${s_nm}"; then
      naoko_core_log_err "Retrieval failed while fetching works for candidate: ${aid}"
      return 1
    fi
    if [[ -n "${enr_tsv}" ]]; then
      eline="$(naoko_json_match_enrichment_row "${aid}" "${s_orc}" "${idx}" "${stubs_tsv}" "${enr_tsv}")"
    fi
    base15="$(naoko_merge_candidate_meta "${line}" "${eline}" "${fld_opt}" "${deg_opt}" "${pdoc_opt}" "${hon_opt}" "${py_opt}" "${brd_opt}" "${gr_opt}")"
    split_list="$(naoko_model_split_chimera "${raw_w}" "${work_dir}" "cand_${idx}_p")" || return 1
    n_sp="$(printf '%s\n' "${split_list}" | wc -l | tr -d '[:space:]')"
    while IFS= read -r sp_f || [[ -n "${sp_f}" ]]; do
      [[ -n "${sp_f}" ]] || continue
      total_emitted=$((total_emitted + 1))
      [[ "${total_emitted}" -le "${max_k}" ]] || break 2
      sub_i=$((sub_i + 1))
      local row15="${base15}" cid="${aid}" shex=""
      if [[ "${n_sp}" -gt 1 ]]; then
        cid="${aid}#p${sub_i}"
        row15="$(printf '%s\t%s [homonym-split #%d]\t%s\tauto\t%s\n' "${cid}" "$(printf '%s\n' "${base15}" | cut -f2)" "${sub_i}" "$(printf '%s\n' "${base15}" | cut -f3-5)" "$(printf '%s\n' "${base15}" | cut -f7-15)")"
      fi
      shex="$(naoko_compute_seed_hex "${cid}" "${user_seed}")"
      printf '%s\t%s\t%s\t%s\n' "${sp_f}" "${row15}" "${cur_yr}" "${shex}" >> "${manifest}"
    done <<EOF_SP
${split_list}
EOF_SP
  done <<EOF_SL
${stubs_tsv}
EOF_SL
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
  hdr="$(LC_ALL=C head -n 1 "${snap_path}" || true)"
  [[ "${hdr}" == "# NAOKO_SNAPSHOT_V1" ]] || {
    naoko_core_log_err "Invalid snapshot header in ${snap_path}"
    return 1
  }
  if ! LC_ALL=C tr -d '\000' < "${snap_path}" | _NK_WDIR="${work_dir}" LC_ALL=C awk -F '\t' \
    -v max_c="${NAOKO_MODEL_MAX_CANDIDATES}" -v max_w="${NAOKO_MODEL_MAX_WORKS}" -v lim="${max_k}" \
    "${_NAOKO_AWK_LOAD_SNAPSHOT}" > "${manifest}"; then
    naoko_core_log_err "Corrupt or out-of-bounds snapshot bundle in ${snap_path}"
    return 1
  fi
  if [[ -n "${user_seed}" ]]; then
    local patched="${work_dir}/snap_manifest_seeded.tsv" line="" wp="" mr="" cid="" cname="" sh=""
    : > "${patched}"
    while IFS= read -r line || [[ -n "${line}" ]]; do
      [[ -n "${line}" ]] || continue
      wp="${line%%$'\t'*}"; mr="${line#*$'\t'}"
      cid="$(printf '%s\n' "${mr}" | cut -f1)"
      cname="$(printf '%s\n' "${mr}" | cut -f2)"
      sh="$(naoko_compute_seed_hex "${cid}" "${user_seed}" "${cname}")" || return 1
      printf '%s\t%s\t%s\n' "${wp}" "$(printf '%s\n' "${mr}" | cut -f1-16)" "${sh}" >> "${patched}"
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
  local split_list="" sp_f="" sub_i=0 n_sp=0
  split_list="$(naoko_model_split_chimera "${ingested}" "${work_dir}" "local_p")" || return 1
  n_sp="$(printf '%s\n' "${split_list}" | wc -l | tr -d '[:space:]')"
  while IFS= read -r sp_f || [[ -n "${sp_f}" ]]; do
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
  done <<EOF_FSP
${split_list}
EOF_FSP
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
  _NAOKO_RUNTIME_TMPDIR="$(naoko_core_mktemp_dir)" || return "${NAOKO_EXIT_RUNTIME}"
  if [[ -n "${from_browser}" ]]; then
    u_ck="$(naoko_cook_wire "${from_browser}" "${_NAOKO_RUNTIME_TMPDIR}" "${quiet}" "${u_ck}")" || { ck_rc=$?; return "${ck_rc}"; }
  fi
  naoko_run_pipeline "${_NAOKO_RUNTIME_TMPDIR}" "${from_snap}" "${from_file}" "${save_snap}" "${no_llm}" \
    "${forced_eng}" "${name_q}" "${orcid_q}" "${oa_q}" "${aff_q}" "${cc_q}" "${fld_q}" \
    "${deg_q}" "${pdoc_q}" "${hon_q}" "${py_q}" "${brd_q}" "${gr_q}" \
    "${years_t}" "${max_k}" "${mc_runs}" "${user_seed}" "${fmt}" "${quiet}" "${browser_on}" "${u_ua}" "${u_ck}" "${v_dir}" "${snap_k}"
}

naoko_main "$@"
