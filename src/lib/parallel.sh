#!/usr/bin/env bash
# src/lib/parallel.sh - Pure-RAM POSIX PIPE_BUF atomic packet worker pool & -j heuristic
# Target baseline: GNU bash 3.2.57 + awk 20070501 (zero tempfiles, zero FIFOs, <=480B packets).
# Keep only function and variable/constant definitions here (zero top-level execution).

[[ -n "${_NAOKO_PARALLEL_SH_LOADED:-}" ]] && return 0
readonly _NAOKO_PARALLEL_SH_LOADED=1

readonly NAOKO_PARALLEL_MAX_JOBS=32
readonly NAOKO_PARALLEL_CPU_HTTP_CAP=12
readonly NAOKO_PARALLEL_CPU_STAGE_CAP=16

_NP_PIPE_ACTIVE=0
_NP_FIRST_ERR_RC=0
_NP_N_NONSER=0
_NP_TASK_ARG=()
_NP_TASK_WEIGHT=()
_NP_TASK_SERIAL=()
_NP_TASK_LABEL=()
_NP_TASK_DET=()
_NP_ORDER=()
_NP_OUT=()
_NP_ERR=()
_NP_RC=()

# Atomic PIPE_BUF packetizer (payload slice <= 380 chars -> total line <= 420 bytes < 512 PIPE_BUF).
readonly _NAOKO_PARALLEL_AWK_PKT='
function _np_cut_safe(s, lim,   c, bs) {
  if (length(s) <= lim) { return length(s) }
  c = lim; bs = 0
  while (c - bs >= 1 && substr(s, c - bs, 1) == "\\") { bs++ }
  if ((bs % 2) == 1) { c-- }
  return c
}
BEGIN { seq = 0; buf = "" }
{
  s = $0
  gsub(/\\/, "\\\\", s); gsub(/\r/, "\\r", s)
  buf = (NR == 1) ? s : (buf "\\n" s)
  while (length(buf) >= 380) {
    cp = _np_cut_safe(buf, 380)
    seq++; printf "%s%d|%s\n", pfx, seq, substr(buf, 1, cp)
    buf = substr(buf, cp + 1)
  }
}
END {
  if (NR > 0 && length(buf) > 0) {
    seq++; printf "%s%d|%s\n", pfx, seq, buf
  }
}
'

readonly _NAOKO_PARALLEL_AWK_UNESC='
BEGIN {
  s = ENVIRON["_NP_ESC"]; n = length(s); out = ""; i = 1
  while (i <= n) {
    c = substr(s, i, 1)
    if (c == "\\" && i < n) {
      c2 = substr(s, i + 1, 1)
      if (c2 == "n")      { out = out "\n"; i += 2; continue }
      else if (c2 == "r") { out = out "\r"; i += 2; continue }
      else if (c2 == "\\"){ out = out "\\"; i += 2; continue }
    }
    out = out c; i++
  }
  printf "%sX", out
}
'

naoko_parallel_cpu_count() {
  local c="${NAOKO_CPU_COUNT:-}"
  case "${c}" in
    ''|*[!0-9]*) c="" ;;
    *)
      if [[ "${c}" -ge 1 && "${c}" -le 256 ]]; then printf '%d\n' "${c}"; return 0; fi
      c="" ;;
  esac
  if command -v nproc >/dev/null 2>&1; then
    c="$(LC_ALL=C nproc 2>/dev/null || true)"
  fi
  if [[ -z "${c}" ]] && command -v getconf >/dev/null 2>&1; then
    c="$(LC_ALL=C getconf _NPROCESSORS_ONLN 2>/dev/null || true)"
  fi
  if [[ -z "${c}" ]] && command -v sysctl >/dev/null 2>&1; then
    c="$(LC_ALL=C sysctl -n hw.logicalcpu 2>/dev/null || LC_ALL=C sysctl -n hw.ncpu 2>/dev/null || true)"
  fi
  c="${c//[[:space:]]/}"
  case "${c}" in
    ''|0|*[!0-9]*) printf '2\n' ;;
    *)
      if [[ "${c}" -gt 256 ]]; then c=256; fi
      printf '%d\n' "${c}" ;;
  esac
}

naoko_parallel_provider_ceiling() {
  local mode="${1:-http}" r_base=3 has_snip=0 has_llm=0
  if [[ "${mode}" == "cpu" || "${mode}" == "offline" ]]; then
    printf '%d\n' "${NAOKO_PARALLEL_CPU_STAGE_CAP}"
    return 0
  fi
  if [[ -n "${NAOKO_CONTACT_EMAIL:-}" || -n "${OPENALEX_API_KEY:-}" || -n "${S2_API_KEY:-}" ]]; then
    r_base=5
  fi
  if [[ -n "${TAVILY_API_KEY:-}" || -n "${EXA_API_KEY:-}" || -n "${BRAVE_API_KEY:-}" ]]; then
    has_snip=1
  fi
  if [[ -n "${OPENROUTER_API_KEY:-}" || -n "${PERPLEXITY_API_KEY:-}" \
     || -n "${GEMINI_API_KEY:-}" || -n "${OPENAI_API_KEY:-}" ]]; then
    has_llm=1
  fi
  printf '%d\n' "$((r_base + has_snip + has_llm))"
}

naoko_parallel_resolve_jobs() {
  local explicit_j="${1:-}" mode="${2:-http}" k_cands="${3:-5}" llm_active="${4:-0}"
  case "${explicit_j}" in
    '') ;;
    *[!0-9]*) return 1 ;;
    *)
      [[ "${explicit_j}" -ge 1 && "${explicit_j}" -le "${NAOKO_PARALLEL_MAX_JOBS}" ]] || return 1
      printf '%d\n' "${explicit_j}"
      return 0
      ;;
  esac
  local cpu="" r_prov=""
  cpu="$(naoko_parallel_cpu_count)"
  if [[ "${mode}" == "cpu" || "${mode}" == "offline" ]]; then
    LC_ALL=C awk -v c="${cpu}" -v k="${k_cands}" -v cap="${NAOKO_PARALLEL_CPU_STAGE_CAP}" 'BEGIN {
      m = c + 0; kv = (k + 0 > 0) ? (k + 0) : 1
      if (kv < m) m = kv
      if ((cap + 0) < m) m = cap + 0
      if (m < 1) m = 1
      printf "%d\n", m
    }'
    return 0
  fi
  r_prov="$(naoko_parallel_provider_ceiling "http")"
  LC_ALL=C awk -v c="${cpu}" -v k="${k_cands}" -v il="${llm_active}" \
    -v rp="${r_prov}" -v ccap="${NAOKO_PARALLEL_CPU_HTTP_CAP}" 'BEGIN {
    jc = (c + 0 > ccap + 0) ? (ccap + 0) : (c + 0); if (jc < 1) jc = 1
    kv = (k + 0 > 0) ? (k + 0) : 1
    pw = exp(0.75 * log(kv))
    fl = pw - (pw % 1)
    dem = ((pw - fl > 1e-9) ? (fl + 1) : fl) + ((il + 0 > 0) ? 1 : 0)
    m = jc; if (dem < m) m = dem; if ((rp + 0) < m) m = rp + 0
    if (m < 1) m = 1
    printf "%d\n", m
  }'
}

naoko_parallel_reset() {
  _NP_FIRST_ERR_RC=0; _NP_N_NONSER=0
  _NP_TASK_ARG=(); _NP_TASK_WEIGHT=(); _NP_TASK_SERIAL=(); _NP_TASK_LABEL=(); _NP_TASK_DET=()
  _NP_ORDER=(); _NP_OUT=(); _NP_ERR=(); _NP_RC=()
}

naoko_parallel_status() {
  local tid="${1:-0}" pct="${2:-0}" stg="${3:-working}" clean=""
  case "${tid}" in ''|*[!0-9]*) return 0 ;; esac
  case "${pct}" in ''|*[!0-9]*) pct=0 ;; esac
  if [[ "${pct}" -gt 100 ]]; then pct=100; fi
  clean="${stg//[[:cntrl:]|]/ }"
  clean="${clean:0:80}"
  if [[ "${_NP_PIPE_ACTIVE}" -eq 1 ]]; then
    printf 'S|%d|%d|%s\n' "${tid}" "${pct}" "${clean}" >&4
  elif [[ -n "${_NAOKO_UI_SH_LOADED:-}" ]]; then
    naoko_ui_bottle_update "${tid}" "${pct}" "${clean}"
  fi
}

naoko_parallel_lpt_order() {
  local n_tasks="${1:-0}" t=1 cnt=0 j=0 wt=0 wprev=0
  _NP_ORDER=(); _NP_N_NONSER=0
  while [[ "${t}" -le "${n_tasks}" ]]; do
    if [[ -z "${_NP_TASK_SERIAL[${t}]:-}" ]]; then
      cnt=$((cnt + 1))
      wt="${_NP_TASK_WEIGHT[${t}]:-1}"
      case "${wt}" in ''|*[!0-9]*) wt=1 ;; esac
      j="${cnt}"
      while [[ "${j}" -gt 1 ]]; do
        wprev="${_NP_TASK_WEIGHT[${_NP_ORDER[$((j - 1))]}]:-1}"
        case "${wprev}" in ''|*[!0-9]*) wprev=1 ;; esac
        [[ "${wprev}" -lt "${wt}" ]] || break
        _NP_ORDER[${j}]="${_NP_ORDER[$((j - 1))]}"
        j=$((j - 1))
      done
      _NP_ORDER[${j}]="${t}"
    fi
    t=$((t + 1))
  done
  _NP_N_NONSER="${cnt}"
}

naoko_parallel_stagger_worker() {
  local w="$1" pace_on="$2" slot=0 sec_s=""
  [[ "${pace_on}" == "1" && "${NAOKO_HTTP_FAST_TEST:-0}" != "1" && "${w}" -gt 1 ]] || return 0
  slot=$(( (w - 1) % 4 ))
  [[ "${slot}" -gt 0 ]] || return 0
  sec_s="$(LC_ALL=C awk -v sl="${slot}" 'BEGIN { printf "%.2f", (sl * 60.0) / 1000.0 }')"
  sleep "${sec_s}" 2>/dev/null || true
}

naoko_parallel_exec_one() {
  local fn_name="$1" tid="$2" rc=0
  {
    {
      "${fn_name}" "${tid}" 2>&3 \
        | LC_ALL=C awk -v pfx="D|${tid}|" "${_NAOKO_PARALLEL_AWK_PKT}" >&4
    } 3>&1 \
      | LC_ALL=C awk -v pfx="W|${tid}|" "${_NAOKO_PARALLEL_AWK_PKT}" >&4
  } || rc=$?
  printf 'E|%d|%d\n' "${tid}" "${rc}" >&4
}

naoko_parallel_worker_loop() {
  local w="$1" w_cnt="$2" n_tasks="$3" n_ns="$4" fn_name="$5" pace_on="$6"
  local idx="${w}" t=1
  _NP_PIPE_ACTIVE=1
  naoko_parallel_stagger_worker "${w}" "${pace_on}"
  if [[ "${w}" -eq 1 ]]; then
    while [[ "${t}" -le "${n_tasks}" ]]; do
      if [[ -n "${_NP_TASK_SERIAL[${t}]:-}" ]]; then
        naoko_parallel_exec_one "${fn_name}" "${t}"
      fi
      t=$((t + 1))
    done
  fi
  while [[ "${idx}" -le "${n_ns}" ]]; do
    t="${_NP_ORDER[${idx}]}"
    naoko_parallel_exec_one "${fn_name}" "${t}"
    idx=$((idx + w_cnt))
  done
}

naoko_parallel_ticker_loop() {
  while :; do
    sleep 0.08 >/dev/null 2>&1 4>&- || sleep 1 >/dev/null 2>&1 4>&-
    printf 'T|1|0\n' >&4 2>/dev/null || break
  done
}

naoko_parallel_spawn_group() {
  local w_cnt="$1" n_tasks="$2" n_ns="$3" fn_name="$4" pace_on="$5" show_ui="$6"
  local w=1 wpids=() tpid="" wp=""
  exec 4>&1
  if [[ "${show_ui}" == "1" && "${_NAOKO_UI_TTY:-0}" -eq 1 ]]; then
    naoko_parallel_ticker_loop &
    tpid=$!
  fi
  while [[ "${w}" -le "${w_cnt}" ]]; do
    naoko_parallel_worker_loop "${w}" "${w_cnt}" "${n_tasks}" "${n_ns}" "${fn_name}" "${pace_on}" &
    wpids[${w}]=$!; w=$((w + 1))
  done
  for wp in "${wpids[@]}"; do wait "${wp}" || true; done
  if [[ -n "${tpid}" ]]; then kill "${tpid}" 2>/dev/null || true; wait "${tpid}" 2>/dev/null || true; fi
  exec 4>&-
}

naoko_parallel_collect() {
  local n_tasks="$1" show_ui="${2:-0}" pkt="" kind="" rest="" tid="" a="" b="" i=1 done_n=0 any_err=0
  local d_buf=() w_buf=() d_seq=() w_seq=() e_seen=() e_rc=()
  while IFS= read -r pkt || [[ -n "${pkt}" ]]; do
    kind="${pkt%%|*}"; rest="${pkt#*|}"
    tid="${rest%%|*}"; rest="${rest#*|}"
    case "${tid}" in ''|*[!0-9]*) continue ;; esac
    [[ "${tid}" -ge 1 && "${tid}" -le "${n_tasks}" ]] || continue
    case "${kind}" in
      T)
        if [[ -n "${_NAOKO_UI_SH_LOADED:-}" ]]; then naoko_ui_tick; fi ;;
      S)
        a="${rest%%|*}"; b="${rest#*|}"
        if [[ -n "${_NAOKO_UI_SH_LOADED:-}" ]]; then naoko_ui_bottle_update "${tid}" "${a}" "${b}"; fi ;;
      D)
        a="${rest%%|*}"; b="${rest#*|}"
        [[ "${a}" -eq $(( ${d_seq[${tid}]:-0} + 1 )) ]] || return 1
        d_seq[${tid}]="${a}"; d_buf[${tid}]="${d_buf[${tid}]:-}${b}" ;;
      W)
        a="${rest%%|*}"; b="${rest#*|}"
        [[ "${a}" -eq $(( ${w_seq[${tid}]:-0} + 1 )) ]] || return 1
        w_seq[${tid}]="${a}"; w_buf[${tid}]="${w_buf[${tid}]:-}${b}" ;;
      E)
        if [[ "${e_seen[${tid}]:-0}" -eq 0 ]]; then
          e_seen[${tid}]=1; e_rc[${tid}]="${rest%%|*}"; done_n=$((done_n + 1))
          if [[ "${e_rc[${tid}]}" != "0" ]]; then any_err=1; a="0"; else a="1"; fi
          if [[ "${show_ui}" == "1" && -n "${_NAOKO_UI_SH_LOADED:-}" ]]; then naoko_ui_mark_lane_done "${tid}" "${a}"; fi
        fi ;;
    esac
  done
  [[ "${done_n}" -eq "${n_tasks}" ]] || return 1
  if [[ "${show_ui}" == "1" && -n "${_NAOKO_UI_SH_LOADED:-}" ]]; then
    if [[ "${any_err}" -eq 0 ]]; then naoko_ui_bottle_finish 1; else naoko_ui_bottle_finish 0; fi
  fi
  while [[ "${i}" -le "${n_tasks}" ]]; do
    [[ "${e_seen[${i}]:-0}" -eq 1 ]] || return 1
    printf 'R|%d|%s|%s\n' "${i}" "${e_rc[${i}]:-1}" "${d_buf[${i}]:-}"
    if [[ -n "${w_buf[${i}]:-}" ]]; then printf 'M|%d|%s\n' "${i}" "${w_buf[${i}]}"; fi
    i=$((i + 1))
  done
}

naoko_parallel_unesc_str() {
  local esc="${1:-}" out=""
  case "${esc}" in
    *\\*)
      out="$(_NP_ESC="${esc}" LC_ALL=C awk "${_NAOKO_PARALLEL_AWK_UNESC}" </dev/null)"
      printf '%s' "${out%X}" ;;
    *) printf '%s' "${esc}" ;;
  esac
}

naoko_parallel_unpack() {
  local n_tasks="$1" packed="$2" rem="$2" ln="" kind="" rest="" tid="" rc_s="" esc="" i=1
  _NP_FIRST_ERR_RC=0; _NP_OUT=(); _NP_ERR=(); _NP_RC=()
  while [[ -n "${rem}" ]]; do
    case "${rem}" in *$'\n'*) ln="${rem%%$'\n'*}"; rem="${rem#*$'\n'}" ;; *) ln="${rem}"; rem="" ;; esac
    [[ -n "${ln}" ]] || continue
    kind="${ln%%|*}"; rest="${ln#*|}"
    tid="${rest%%|*}"; rest="${rest#*|}"
    case "${kind}" in
      R)
        rc_s="${rest%%|*}"; esc="${rest#*|}"
        _NP_RC[${tid}]="${rc_s}"
        _NP_OUT[${tid}]="$(naoko_parallel_unesc_str "${esc}")"
        if [[ "${rc_s}" != "0" && "${_NP_FIRST_ERR_RC}" -eq 0 ]]; then _NP_FIRST_ERR_RC="${rc_s}"; fi ;;
      M)
        _NP_ERR[${tid}]="$(naoko_parallel_unesc_str "${rest}")" ;;
    esac
  done
  while [[ "${i}" -le "${n_tasks}" ]]; do
    [[ -n "${_NP_RC[${i}]:-}" ]] || return 1
    i=$((i + 1))
  done
}

naoko_parallel_run_pool() {
  local jobs="${1:-1}" n_tasks="${2:-0}" fn_name="${3:-}" pace_on="${4:-0}" show_ui="${5:-0}" emit_err="${6:-1}"
  _NP_FIRST_ERR_RC=0; _NP_OUT=(); _NP_ERR=(); _NP_RC=()
  [[ "${n_tasks}" -gt 0 ]] || return 0
  case "${jobs}" in ''|*[!0-9]*) jobs=1 ;; esac
  if [[ "${jobs}" -lt 1 ]]; then jobs=1; fi
  if [[ "${jobs}" -gt "${NAOKO_PARALLEL_MAX_JOBS}" ]]; then jobs="${NAOKO_PARALLEL_MAX_JOBS}"; fi

  local n_ns=0 w_cnt="${jobs}" packed="" pool_rc=0 labels=() t=1
  naoko_parallel_lpt_order "${n_tasks}"
  n_ns="${_NP_N_NONSER}"
  while [[ "${t}" -le "${n_tasks}" ]]; do
    labels[${t}]="${_NP_TASK_LABEL[${t}]:-task_${t}}"
    t=$((t + 1))
  done
  if [[ "${n_ns}" -eq 0 ]]; then w_cnt=1
  elif [[ "${w_cnt}" -gt "${n_tasks}" ]]; then w_cnt="${n_tasks}"; fi

  if [[ "${show_ui}" == "1" && -n "${_NAOKO_UI_SH_LOADED:-}" ]]; then
    _UI_DET_PRESET=(); t=1
    while [[ "${t}" -le "${n_tasks}" ]]; do
      _UI_DET_PRESET[${t}]="${_NP_TASK_DET[${t}]:-1}"; t=$((t + 1))
    done
    naoko_ui_bottle_start "${n_tasks}" "${labels[@]}"
  fi
  packed="$(naoko_parallel_spawn_group "${w_cnt}" "${n_tasks}" "${n_ns}" "${fn_name}" "${pace_on}" "${show_ui}" \
    | naoko_parallel_collect "${n_tasks}" "${show_ui}")" || pool_rc=$?

  if [[ "${pool_rc}" -ne 0 ]] || ! naoko_parallel_unpack "${n_tasks}" "${packed}"; then
    if [[ "${show_ui}" == "1" && -n "${_NAOKO_UI_SH_LOADED:-}" ]]; then naoko_ui_cleanup; fi
    return 1
  fi
  if [[ "${show_ui}" == "1" && -n "${_NAOKO_UI_SH_LOADED:-}" ]]; then
    _UI_CURSOR_HIDDEN=0; _UI_ACTIVE_LINES=0; _UI_N_LANES=0
  fi
  t=1
  while [[ "${emit_err}" == "1" && "${t}" -le "${n_tasks}" ]]; do
    if [[ -n "${_NP_ERR[${t}]:-}" ]]; then printf '%s\n' "${_NP_ERR[${t}]}" >&2; fi
    t=$((t + 1))
  done
  return 0
}
