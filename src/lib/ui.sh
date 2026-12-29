#!/usr/bin/env bash
# src/lib/ui.sh - Stderr progress bars & TTY state machine for naoko
# Target baseline: GNU bash 3.2.57 + awk 20070501 (TTY, NO_COLOR, non-TTY & -q safe).
# Keep only function and variable/constant definitions here (zero top-level execution).

[[ -n "${_NAOKO_UI_SH_LOADED:-}" ]] && return 0
readonly _NAOKO_UI_SH_LOADED=1

_NAOKO_UI_QUIET=0
_NAOKO_UI_TTY=0
_NAOKO_UI_COLOR=0
_NAOKO_UI_UTF8=0
_UI_CURSOR_HIDDEN=0
_UI_ACTIVE_LINES=0
_UI_N_LANES=0
_UI_TICK=0
_UI_N_SPIN=4
_UI_C_ARROW=""
_UI_C_BOLD=""
_UI_C_GREEN=""
_UI_C_CYAN=""
_UI_C_RST=""
_UI_SPIN=()
_UI_LBL=()
_UI_PCT=()
_UI_STG=()
_UI_DET=()
_UI_DET_PRESET=()
_UI_DONE=()
_UI_ERR=()
_UI_EMITTED=()

naoko_ui_is_utf8() {
  [[ "${NAOKO_UI_ASCII_ONLY:-0}" != "1" ]] || return 1
  local loc="${LC_ALL:-${LC_CTYPE:-${LANG:-}}}"
  case "${loc}" in
    *[Uu][Tt][Ff]-8*|*[Uu][Tt][Ff]8*) return 0 ;;
    *) return 1 ;;
  esac
}

naoko_ui_init() {
  local quiet="${1:-0}" esc=""
  naoko_ui_cleanup
  _NAOKO_UI_QUIET="${quiet}"
  _NAOKO_UI_TTY=0; _NAOKO_UI_COLOR=0; _NAOKO_UI_UTF8=0
  _UI_N_LANES=0; _UI_TICK=0
  _UI_C_ARROW=""; _UI_C_BOLD=""; _UI_C_GREEN=""; _UI_C_RED=""; _UI_C_CYAN=""; _UI_C_RST=""
  if [[ "${quiet}" != "1" ]]; then
    if [[ "${NAOKO_UI_FORCE_TTY:-0}" == "1" ]] || [[ "${TERM:-dumb}" != "dumb" && -t 2 ]]; then
      _NAOKO_UI_TTY=1
      if [[ -z "${NO_COLOR:-}" ]]; then
        _NAOKO_UI_COLOR=1
        esc="$(printf '\033')"
        _UI_C_ARROW="${esc}[1;34m"
        _UI_C_BOLD="${esc}[1m"
        _UI_C_GREEN="${esc}[1;32m"
        _UI_C_RED="${esc}[1;31m"
        _UI_C_CYAN="${esc}[36m"
        _UI_C_RST="${esc}[0m"
      fi
    fi
  fi
  if naoko_ui_is_utf8; then
    _NAOKO_UI_UTF8=1; _UI_N_SPIN=10
    _UI_SPIN[0]="$(printf '\342\240\213')"; _UI_SPIN[1]="$(printf '\342\240\231')"
    _UI_SPIN[2]="$(printf '\342\240\271')"; _UI_SPIN[3]="$(printf '\342\240\270')"
    _UI_SPIN[4]="$(printf '\342\240\274')"; _UI_SPIN[5]="$(printf '\342\240\264')"
    _UI_SPIN[6]="$(printf '\342\240\246')"; _UI_SPIN[7]="$(printf '\342\240\247')"
    _UI_SPIN[8]="$(printf '\342\240\207')"; _UI_SPIN[9]="$(printf '\342\240\217')"
    _UI_OK_MARK="$(printf '\342\234\224')"; _UI_ERR_MARK="$(printf '\342\234\230')"
  else
    _NAOKO_UI_UTF8=0; _UI_N_SPIN=4
    _UI_SPIN[0]="|"; _UI_SPIN[1]="/"; _UI_SPIN[2]="-"; _UI_SPIN[3]="\\"
    _UI_OK_MARK="+"; _UI_ERR_MARK="x"
  fi
}

naoko_ui_cleanup() {
  if [[ "${_UI_CURSOR_HIDDEN}" -eq 1 ]]; then
    printf '\033[?25h' >&2
    _UI_CURSOR_HIDDEN=0
  fi
  _UI_ACTIVE_LINES=0
}

naoko_ui_clean_token() {
  local s="${1:-}"
  s="${s//[[:cntrl:]]/ }"
  case "${s}" in
    *sk-*|*tvly-*|*pplx-*|*AIza*|*Bearer*|*[Kk][Ee][Yy]*|*[Tt][Oo][Kk][Ee][Nn]*|*[Cc][Oo][Oo][Kk][Ii][Ee]*)
      if [[ -n "${_NAOKO_CORE_SH_LOADED:-}" ]]; then s="$(naoko_core_redact_msg "${s}")"; fi ;;
  esac
  printf '%s' "${s}"
}

naoko_ui_phase() {
  [[ "${_NAOKO_UI_QUIET}" != "1" ]] || return 0
  local raw="${1:-}" clean=""
  if [[ -n "${_NAOKO_CORE_SH_LOADED:-}" ]]; then
    clean="$(naoko_core_redact_msg "${raw}")"
  else
    clean="${raw//[[:cntrl:]]/ }"
  fi
  printf '%s==>%s %s%s%s\n' "${_UI_C_ARROW}" "${_UI_C_RST}" "${_UI_C_BOLD}" "${clean}" "${_UI_C_RST}" >&2
}

naoko_ui_format_lane() {
  local idx="$1" pct="${_UI_PCT[$1]:-0}" lbl="${_UI_LBL[$1]:-task}" stg="${_UI_STG[$1]:-queued}"
  local det="${_UI_DET[$1]:-1}" done_f="${_UI_DONE[$1]:-0}" err_f="${_UI_ERR[$1]:-0}"
  local fill=0 bar_f="" bar_e="" bar_c="${_UI_C_GREEN}" glyph="" sidx=0
  local hashes="########################" dashes="------------------------"
  [[ "${pct}" -ge 0 ]] || pct=0
  [[ "${pct}" -le 100 ]] || pct=100
  if [[ "${done_f}" -eq 0 && ( "${det}" == "0" || "${pct}" -lt 100 ) ]]; then
    sidx=$(( (_UI_TICK + idx) % _UI_N_SPIN ))
    glyph="${_UI_C_CYAN}${_UI_SPIN[${sidx}]}${_UI_C_RST}"
  elif [[ "${err_f}" -eq 1 ]]; then
    glyph="${_UI_C_RED}${_UI_ERR_MARK}${_UI_C_RST}"; bar_c="${_UI_C_RED}"
  else
    glyph="${_UI_C_GREEN}${_UI_OK_MARK}${_UI_C_RST}"
  fi
  if [[ "${det}" == "0" ]]; then
    printf '  %s %-20.20s [%s]' "${glyph}" "${lbl}" "${stg:0:22}"
    return 0
  fi
  if [[ "${pct}" -ge 100 && "${err_f}" -eq 0 ]]; then
    printf '  %s %-20.20s %s%s%s 100.0%% [%s]' "${glyph}" "${lbl}" "${_UI_C_GREEN}" "${hashes}" "${_UI_C_RST}" "${stg:0:22}"
    return 0
  fi
  fill=$(( (pct * 24) / 100 ))
  if [[ "${fill}" -gt 23 ]]; then fill=23; fi
  bar_f="${hashes:0:${fill}}"; bar_e="${dashes:0:$((23 - fill))}"
  printf '  %s %-20.20s %s%s>%s%s %3d.0%% [%s]' \
    "${glyph}" "${lbl}" "${bar_c}" "${bar_f}" "${_UI_C_RST}" "${bar_e}" "${pct}" "${stg:0:22}"
}

naoko_ui_redraw_tty() {
  [[ "${_NAOKO_UI_TTY}" -eq 1 && "${_UI_N_LANES}" -gt 0 ]] || return 0
  local i=1 line=""
  if [[ "${_UI_ACTIVE_LINES}" -gt 0 ]]; then
    printf '\033[%dA' "${_UI_ACTIVE_LINES}" >&2
  fi
  while [[ "${i}" -le "${_UI_N_LANES}" ]]; do
    line="$(naoko_ui_format_lane "${i}")"
    printf '\r\033[K%s\n' "${line}" >&2
    i=$((i + 1))
  done
  _UI_ACTIVE_LINES="${_UI_N_LANES}"
}

naoko_ui_tick() {
  [[ "${_NAOKO_UI_QUIET}" != "1" && "${_NAOKO_UI_TTY}" -eq 1 && "${_UI_N_LANES}" -gt 0 ]] || return 0
  _UI_TICK=$((_UI_TICK + 1))
  naoko_ui_redraw_tty
}

naoko_ui_bottle_start() {
  local count="${1:-0}" i=1 lbl=""
  shift || true
  _UI_N_LANES=0; _UI_ACTIVE_LINES=0; _UI_TICK=0
  _UI_LBL=(); _UI_PCT=(); _UI_STG=(); _UI_DET=(); _UI_DONE=(); _UI_ERR=(); _UI_EMITTED=()
  [[ "${_NAOKO_UI_QUIET}" != "1" && "${count}" -gt 0 ]] || return 0
  _UI_N_LANES="${count}"
  while [[ "${i}" -le "${count}" ]]; do
    lbl="${1:-profile_${i}}"
    if [[ $# -gt 0 ]]; then shift; fi
    _UI_LBL[${i}]="$(naoko_ui_clean_token "${lbl}")"
    _UI_PCT[${i}]=0; _UI_STG[${i}]="queued"; _UI_DET[${i}]="${_UI_DET_PRESET[${i}]:-1}"
    _UI_DONE[${i}]=0; _UI_ERR[${i}]=0; _UI_EMITTED[${i}]=0
    i=$((i + 1))
  done
  _UI_DET_PRESET=()
  if [[ "${_NAOKO_UI_TTY}" -eq 1 ]]; then
    if [[ "${_UI_CURSOR_HIDDEN}" -eq 0 ]]; then
      printf '\033[?25l' >&2
      _UI_CURSOR_HIDDEN=1
    fi
    naoko_ui_redraw_tty
  fi
}

naoko_ui_mark_lane_done() {
  local idx="${1:-0}" ok_flag="${2:-1}"
  [[ "${_NAOKO_UI_QUIET}" != "1" && "${_UI_N_LANES}" -gt 0 ]] || return 0
  case "${idx}" in ''|*[!0-9]*) return 0 ;; esac
  [[ "${idx}" -ge 1 && "${idx}" -le "${_UI_N_LANES}" ]] || return 0
  _UI_DONE[${idx}]=1
  if [[ "${ok_flag}" == "1" ]]; then
    _UI_ERR[${idx}]=0
    if [[ "${_UI_DET[${idx}]:-1}" == "1" ]]; then _UI_PCT[${idx}]=100; fi
    if [[ "${_UI_STG[${idx}]:-}" == "queued" ]]; then _UI_STG[${idx}]="done"; fi
  else
    _UI_ERR[${idx}]=1
    if [[ "${_UI_STG[${idx}]:-}" == "queued" ]]; then _UI_STG[${idx}]="failed"; fi
  fi
  if [[ "${_NAOKO_UI_TTY}" -eq 1 ]]; then naoko_ui_redraw_tty; fi
}

naoko_ui_bottle_update() {
  local idx="${1:-0}" pct="${2:-0}" stg="${3:-working}"
  [[ "${_NAOKO_UI_QUIET}" != "1" && "${_UI_N_LANES}" -gt 0 ]] || return 0
  case "${idx}" in ''|*[!0-9]*) return 0 ;; esac
  case "${pct}" in ''|*[!0-9]*) pct=0 ;; esac
  [[ "${idx}" -ge 1 && "${idx}" -le "${_UI_N_LANES}" ]] || return 0
  [[ "${pct}" -le 100 ]] || pct=100
  _UI_PCT[${idx}]="${pct}"
  _UI_STG[${idx}]="$(naoko_ui_clean_token "${stg}")"
  if [[ "${_UI_DET[${idx}]:-1}" == "1" && "${pct}" -ge 100 ]]; then _UI_DONE[${idx}]=1; fi
  _UI_TICK=$((_UI_TICK + 1))
  if [[ "${_NAOKO_UI_TTY}" -eq 1 ]]; then
    naoko_ui_redraw_tty
  fi
}

naoko_ui_bottle_finish() {
  local mark_done="${1:-1}" i=1 line=""
  if [[ "${_NAOKO_UI_QUIET}" != "1" && "${_UI_N_LANES}" -gt 0 ]]; then
    while [[ "${i}" -le "${_UI_N_LANES}" ]]; do
      if [[ "${_UI_DONE[${i}]:-0}" -eq 0 ]]; then
        _UI_DONE[${i}]=1
        if [[ "${mark_done}" == "1" ]]; then _UI_ERR[${i}]=0; else _UI_ERR[${i}]=1; fi
      fi
      if [[ "${mark_done}" == "1" && "${_UI_ERR[${i}]:-0}" -eq 0 ]]; then
        if [[ "${_UI_DET[${i}]:-1}" == "1" && "${_UI_PCT[${i}]:-0}" -lt 100 ]]; then _UI_PCT[${i}]=100; fi
        if [[ "${_UI_STG[${i}]:-}" == "queued" ]]; then _UI_STG[${i}]="done"; fi
        if [[ "${_NAOKO_UI_TTY}" -eq 0 && "${_UI_EMITTED[${i}]:-0}" -eq 0 ]]; then
          _UI_EMITTED[${i}]=1
          line="$(naoko_ui_format_lane "${i}")"
          printf '%s\n' "${line}" >&2
        fi
      elif [[ "${_UI_ERR[${i}]:-0}" -eq 1 && "${_UI_STG[${i}]:-}" == "queued" ]]; then
        _UI_STG[${i}]="failed"
      fi
      i=$((i + 1))
    done
    if [[ "${_NAOKO_UI_TTY}" -eq 1 ]]; then naoko_ui_redraw_tty; fi
  fi
  _UI_N_LANES=0
  naoko_ui_cleanup
}
