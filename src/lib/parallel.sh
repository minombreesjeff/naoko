#!/usr/bin/env bash
# src/lib/parallel.sh - Pure-RAM POSIX PIPE_BUF atomic packet worker pool & -j heuristic
# Target baseline: GNU bash 3.2.57 + awk 20070501 (zero tempfiles, zero FIFOs, <=480B packets).
# Keep only function and variable/constant definitions here (zero top-level execution).

[[ -n "${_NAOKO_PARALLEL_SH_LOADED:-}" ]] && return 0
readonly _NAOKO_PARALLEL_SH_LOADED=1

readonly NAOKO_PARALLEL_MAX_JOBS=32
readonly NAOKO_PARALLEL_CPU_HTTP_CAP=12
readonly NAOKO_PARALLEL_CPU_STAGE_CAP=16
readonly NAOKO_PARALLEL_MAX_TICKS=7500

_NP_PIPE_ACTIVE=0
_NP_FD4_OPEN=0
_NP_FIRST_ERR_RC=0
_NP_N_NONSER=0
_NP_CUR_TPID=""
_NP_ACTIVE_CHILD=""
_NP_CUR_W_PIDS=()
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
    seq++; printf "%s%d|%s\n", pfx, seq, substr(buf, 1, cp); fflush()
    buf = substr(buf, cp + 1)
  }
}
END {
  if (NR > 0 && length(buf) > 0) {
    seq++; printf "%s%d|%s\n", pfx, seq, buf; fflush()
  }
}
'

readonly _NAOKO_PARALLEL_AWK_UNPKT='
function _np_u(s,   n, i, r, c, c2) {
  n = length(s); r = ""; i = 1
  while (i <= n) {
    c = substr(s, i, 1)
    if (c == "\\" && i < n) {
      c2 = substr(s, i + 1, 1)
      if (c2 == "n")      { r = r "\n"; i += 2; continue }
      else if (c2 == "r") { r = r "\r"; i += 2; continue }
      else if (c2 == "\\"){ r = r "\\"; i += 2; continue }
    }
    r = r c; i++
  }
  return r
}
BEGIN { pfx = tk "|" tt "|"; plen = length(pfx); ob = "" }
substr($0, 1, plen) == pfx {
  rest = substr($0, plen + 1); p = index(rest, "|")
  if (p > 1) {
    ob = ob _np_u(substr(rest, p + 1))
    if (length(ob) >= 4096) { printf "%s", ob; ob = "" }
  }
}
END { printf "%sX", ob }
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
    printf 'S|%d|%d|%s\n' "${tid}" "${pct}" "${clean}" >&4 2>/dev/null || true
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
  [[ "${pace_on}" -ge 1 && "${NAOKO_HTTP_FAST_TEST:-0}" != "1" && "${w}" -gt 1 ]] || return 0
  slot=$(( (w - 1) % 4 ))
  [[ "${slot}" -gt 0 ]] || return 0
  sec_s="$(LC_ALL=C awk -v sl="${slot}" 'BEGIN { printf "%.2f", (sl * 90.0) / 1000.0 }')"
  sleep "${sec_s}" 2>/dev/null || true
}

naoko_parallel_pace_gap() {
  local pace_on="$1"
  [[ "${NAOKO_HTTP_FAST_TEST:-0}" != "1" ]] || return 0
  if [[ "${pace_on}" -ge 2 ]]; then
    sleep 0.32 2>/dev/null || sleep 1 2>/dev/null || true
  elif [[ "${pace_on}" -eq 1 ]]; then
    sleep 0.12 2>/dev/null || true
  fi
}

naoko_parallel_kill_children() {
  local p=""
  if [[ -n "${_NP_CUR_TPID}" ]]; then
    kill "${_NP_CUR_TPID}" 2>/dev/null || true
    wait "${_NP_CUR_TPID}" 2>/dev/null || true
    _NP_CUR_TPID=""
  fi
  for p in ${_NP_CUR_W_PIDS[@]+"${_NP_CUR_W_PIDS[@]}"}; do
    kill "${p}" 2>/dev/null || true
  done
  for p in ${_NP_CUR_W_PIDS[@]+"${_NP_CUR_W_PIDS[@]}"}; do
    wait "${p}" 2>/dev/null || true
  done
  _NP_CUR_W_PIDS=()
  if [[ "${_NP_FD4_OPEN}" -eq 1 ]]; then
    _NP_FD4_OPEN=0
    exec 4>&-
  fi
}

naoko_parallel_exec_one() {
  local fn_name="$1" tid="$2" rc=0 cpid=""
  {
    {
      "${fn_name}" "${tid}" 2>&3 \
        | LC_ALL=C awk -v pfx="D|${tid}|" "${_NAOKO_PARALLEL_AWK_PKT}" >&4
    } 3>&1 \
      | LC_ALL=C awk -v pfx="W|${tid}|" "${_NAOKO_PARALLEL_AWK_PKT}" >&4
  } &
  cpid=$!; _NP_ACTIVE_CHILD="${cpid}"
  wait "${cpid}" 2>/dev/null || rc=$?
  _NP_ACTIVE_CHILD=""
  printf 'E|%d|%d\n' "${tid}" "${rc}" >&4 2>/dev/null || return 1
}

naoko_parallel_worker_loop() {
  local w="$1" w_cnt="$2" n_tasks="$3" n_ns="$4" fn_name="$5" pace_on="$6"
  local idx="${w}" t=1 ran_n=0
  _NP_PIPE_ACTIVE=1; _NP_ACTIVE_CHILD=""
  trap 'if [[ -n "${_NP_ACTIVE_CHILD}" ]]; then kill "${_NP_ACTIVE_CHILD}" 2>/dev/null || true; wait "${_NP_ACTIVE_CHILD}" 2>/dev/null || true; fi; exit 143' INT TERM HUP
  naoko_parallel_stagger_worker "${w}" "${pace_on}"
  if [[ "${w}" -eq 1 ]]; then
    while [[ "${t}" -le "${n_tasks}" ]]; do
      if [[ -n "${_NP_TASK_SERIAL[${t}]:-}" ]]; then
        naoko_parallel_exec_one "${fn_name}" "${t}" || return 0
      fi
      t=$((t + 1))
    done
  fi
  while [[ "${idx}" -le "${n_ns}" ]]; do
    if [[ "${ran_n}" -gt 0 && "${pace_on}" -ge 1 ]]; then naoko_parallel_pace_gap "${pace_on}"; fi
    t="${_NP_ORDER[${idx}]:-${idx}}"
    naoko_parallel_exec_one "${fn_name}" "${t}" || return 0
    ran_n=$((ran_n + 1)); idx=$((idx + w_cnt))
  done
}

naoko_parallel_ticker_loop() {
  local ticks=0 max_t="${NAOKO_PARALLEL_MAX_TICKS}"
  while [[ "${ticks}" -lt "${max_t}" ]]; do
    ticks=$((ticks + 1))
    sleep 0.08 >/dev/null 2>&1 4>&- || sleep 1 >/dev/null 2>&1 4>&-
    printf 'T|1|0\n' >&4 2>/dev/null || break
  done
}

naoko_parallel_spawn_group() {
  local w_cnt="$1" n_tasks="$2" n_ns="$3" fn_name="$4" pace_on="$5" show_ui="$6"
  local w=1 wp=""
  _NP_CUR_W_PIDS=(); _NP_CUR_TPID=""; _NP_FD4_OPEN=0
  trap 'naoko_parallel_kill_children' EXIT
  trap 'naoko_parallel_kill_children; exit 129' HUP
  trap 'naoko_parallel_kill_children; exit 130' INT
  trap 'naoko_parallel_kill_children; exit 143' TERM
  exec 4>&1
  _NP_FD4_OPEN=1
  if [[ "${show_ui}" == "1" && "${_NAOKO_UI_TTY:-0}" -eq 1 ]]; then
    naoko_parallel_ticker_loop &
    _NP_CUR_TPID=$!
  fi
  while [[ "${w}" -le "${w_cnt}" ]]; do
    naoko_parallel_worker_loop "${w}" "${w_cnt}" "${n_tasks}" "${n_ns}" "${fn_name}" "${pace_on}" &
    _NP_CUR_W_PIDS[${w}]=$!; w=$((w + 1))
  done
  for wp in ${_NP_CUR_W_PIDS[@]+"${_NP_CUR_W_PIDS[@]}"}; do wait "${wp}" 2>/dev/null || true; done
  _NP_CUR_W_PIDS=()
  naoko_parallel_kill_children
}

naoko_parallel_collect() {
  local n_tasks="$1" show_ui="${2:-0}" pkt="" kind="" rest="" tid="" a="" b="" done_n=0 any_err=0
  local d_seq=() w_seq=() e_seen=()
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
        a="${rest%%|*}"
        [[ "${a}" -eq $(( ${d_seq[${tid}]:-0} + 1 )) ]] || return 1
        d_seq[${tid}]="${a}"; printf '%s\n' "${pkt}" ;;
      W)
        a="${rest%%|*}"
        [[ "${a}" -eq $(( ${w_seq[${tid}]:-0} + 1 )) ]] || return 1
        w_seq[${tid}]="${a}"; printf '%s\n' "${pkt}" ;;
      E)
        if [[ "${e_seen[${tid}]:-0}" -eq 0 ]]; then
          e_seen[${tid}]=1; a="${rest%%|*}"; done_n=$((done_n + 1))
          printf 'E|%d|%s\n' "${tid}" "${a}"
          if [[ "${a}" != "0" ]]; then any_err=1; b="0"; else b="1"; fi
          if [[ "${show_ui}" == "1" && -n "${_NAOKO_UI_SH_LOADED:-}" ]]; then naoko_ui_mark_lane_done "${tid}" "${b}"; fi
          [[ "${done_n}" -lt "${n_tasks}" ]] || break
        fi ;;
    esac
  done
  [[ "${done_n}" -eq "${n_tasks}" ]] || return 1
  if [[ "${show_ui}" == "1" && -n "${_NAOKO_UI_SH_LOADED:-}" ]]; then
    if [[ "${any_err}" -eq 0 ]]; then naoko_ui_bottle_finish 1; else naoko_ui_bottle_finish 0; fi
  fi
}

naoko_parallel_unesc_pkt_stream() {
  local target_kind="$1" target_tid="$2" out=""
  out="$(LC_ALL=C awk -v tk="${target_kind}" -v tt="${target_tid}" "${_NAOKO_PARALLEL_AWK_UNPKT}")" || return 1
  printf '%s' "${out%X}"
}

naoko_parallel_unpack() {
  local n_tasks="$1" packed="$2" nl_p="" rc_map="" rem="" ln="" tid="" rc_s="" has_w=0 i=1
  _NP_FIRST_ERR_RC=0; _NP_OUT=(); _NP_ERR=(); _NP_RC=()
  nl_p=$'\n'"${packed}"
  case "${nl_p}" in *$'\nW|'*) has_w=1 ;; esac
  rc_map="$(printf '%s\n' "${packed}" | LC_ALL=C awk -F '|' '$1 == "E" { print $2 "|" $3 }')"
  rem="${rc_map}"
  while [[ -n "${rem}" ]]; do
    case "${rem}" in *$'\n'*) ln="${rem%%$'\n'*}"; rem="${rem#*$'\n'}" ;; *) ln="${rem}"; rem="" ;; esac
    [[ -n "${ln}" ]] || continue
    tid="${ln%%|*}"; rc_s="${ln#*|}"
    _NP_RC[${tid}]="${rc_s}"
    if [[ "${rc_s}" != "0" && "${_NP_FIRST_ERR_RC}" -eq 0 ]]; then _NP_FIRST_ERR_RC="${rc_s}"; fi
  done
  while [[ "${i}" -le "${n_tasks}" ]]; do
    [[ -n "${_NP_RC[${i}]:-}" ]] || return 1
    case "${nl_p}" in
      *$'\nD|'"${i}"'|'*) _NP_OUT[${i}]="$(printf '%s\n' "${packed}" | naoko_parallel_unesc_pkt_stream "D" "${i}")" ;;
      *) _NP_OUT[${i}]="" ;;
    esac
    if [[ "${has_w}" -eq 1 ]]; then
      case "${nl_p}" in
        *$'\nW|'"${i}"'|'*) _NP_ERR[${i}]="$(printf '%s\n' "${packed}" | naoko_parallel_unesc_pkt_stream "W" "${i}")" ;;
        *) _NP_ERR[${i}]="" ;;
      esac
    else _NP_ERR[${i}]=""; fi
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
    naoko_ui_bottle_start "${n_tasks}" ${labels[@]+"${labels[@]}"}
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
