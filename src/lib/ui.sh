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
_UI_ESC=""
_UI_LINE_BUF=""
_UI_C_ARROW=""
_UI_C_BOLD=""
_UI_C_GREEN=""
_UI_C_CYAN=""
_UI_C_RED=""
_UI_C_RST=""
_UI_OK_MARK="+"
_UI_ERR_MARK="x"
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
  local quiet="${1:-0}"
  naoko_ui_cleanup
  _NAOKO_UI_QUIET="${quiet}"
  _NAOKO_UI_TTY=0; _NAOKO_UI_COLOR=0; _NAOKO_UI_UTF8=0
  _UI_N_LANES=0; _UI_TICK=0; _UI_ESC="$(printf '\033')"
  _UI_C_ARROW=""; _UI_C_BOLD=""; _UI_C_GREEN=""; _UI_C_RED=""; _UI_C_CYAN=""; _UI_C_RST=""
  if [[ "${quiet}" != "1" ]]; then
    if [[ "${NAOKO_UI_FORCE_TTY:-0}" == "1" ]] || [[ "${TERM:-dumb}" != "dumb" && -t 2 ]]; then
      _NAOKO_UI_TTY=1
      if [[ -z "${NO_COLOR:-}" ]]; then
        _NAOKO_UI_COLOR=1
        _UI_C_ARROW="${_UI_ESC}[1;34m"
        _UI_C_BOLD="${_UI_ESC}[1m"
        _UI_C_GREEN="${_UI_ESC}[1;32m"
        _UI_C_RED="${_UI_ESC}[1;31m"
        _UI_C_CYAN="${_UI_ESC}[36m"
        _UI_C_RST="${_UI_ESC}[0m"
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

naoko_ui_pad_cols() {
  local s="${1:-}" width="${2:-20}" pad="                    "
  case "${s}" in
    *[!\ -~]*)
      _UI_S="${s}" LC_ALL=C awk -v w="${width}" 'BEGIN {
        for (i = 1; i <= 255; i++) { ord[sprintf("%c", i)] = i }
        s = ENVIRON["_UI_S"]; n = length(s); cols = 0; out = ""; i = 1
        while (i <= n && cols < (w + 0)) {
          b = ord[substr(s, i, 1)] + 0
          cl = (b >= 240) ? 4 : ((b >= 224) ? 3 : ((b >= 192) ? 2 : 1))
          if (i + cl - 1 > n) { break }
          out = out substr(s, i, cl); cols++; i += cl
        }
        while (cols < (w + 0)) { out = out " "; cols++ }
        printf "%s", out
      }' </dev/null ;;
    *)
      s="${s:0:${width}}"
      printf '%s%s' "${s}" "${pad:0:$((width - ${#s}))}" ;;
  esac
}

naoko_ui_clip_utf8() {
  local s="${1:-}" width="${2:-19}"
  case "${s}" in
    *[!\ -~]*)
      _UI_S="${s}" LC_ALL=C awk -v w="${width}" 'BEGIN {
        for (i = 1; i <= 255; i++) { ord[sprintf("%c", i)] = i }
        s = ENVIRON["_UI_S"]; n = length(s); cols = 0; out = ""; i = 1
        while (i <= n && cols < (w + 0)) {
          b = ord[substr(s, i, 1)] + 0
          cl = (b >= 240) ? 4 : ((b >= 224) ? 3 : ((b >= 192) ? 2 : 1))
          if (i + cl - 1 > n) { break }
          out = out substr(s, i, cl); cols++; i += cl
        }
        printf "%s", out
      }' </dev/null ;;
    *) printf '%s' "${s:0:${width}}" ;;
  esac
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

naoko_ui_format_lane_var() {
  local idx="$1" pct="${_UI_PCT[$1]:-0}" lbl="${_UI_LBL[$1]:-task                }" stg="${_UI_STG[$1]:-queued}"
  local det="${_UI_DET[$1]:-1}" done_f="${_UI_DONE[$1]:-0}" err_f="${_UI_ERR[$1]:-0}"
  local fill=0 bar_f="" bar_e="" bar_c="${_UI_C_GREEN}" glyph="" sidx=0 p_pad=""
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
    _UI_LINE_BUF="  ${glyph} ${lbl} [${stg}]"
    return 0
  fi
  if [[ "${pct}" -ge 100 && "${err_f}" -eq 0 ]]; then
    _UI_LINE_BUF="  ${glyph} ${lbl} ${_UI_C_GREEN}${hashes}${_UI_C_RST} 100.0% [${stg}]"
    return 0
  fi
  fill=$(( (pct * 24) / 100 ))
  if [[ "${fill}" -gt 23 ]]; then fill=23; fi
  bar_f="${hashes:0:${fill}}"; bar_e="${dashes:0:$((23 - fill))}"
  p_pad="${pct}"
  if [[ "${#p_pad}" -eq 1 ]]; then p_pad="  ${p_pad}"
  elif [[ "${#p_pad}" -eq 2 ]]; then p_pad=" ${p_pad}"; fi
  _UI_LINE_BUF="  ${glyph} ${lbl} ${bar_c}${bar_f}>${_UI_C_RST}${bar_e} ${p_pad}.0% [${stg}]"
}

naoko_ui_format_lane() {
  naoko_ui_format_lane_var "$1"
  printf '%s' "${_UI_LINE_BUF}"
}

naoko_ui_redraw_tty() {
  [[ "${_NAOKO_UI_TTY}" -eq 1 && "${_UI_N_LANES}" -gt 0 ]] || return 0
  local i=1 frame=""
  if [[ "${_UI_ACTIVE_LINES}" -gt 0 ]]; then
    frame="${_UI_ESC}[${_UI_ACTIVE_LINES}A"
  fi
  while [[ "${i}" -le "${_UI_N_LANES}" ]]; do
    naoko_ui_format_lane_var "${i}"
    frame="${frame}"$'\r'"${_UI_ESC}[K${_UI_LINE_BUF}"$'\n'
    i=$((i + 1))
  done
  printf '%s' "${frame}" >&2
  _UI_ACTIVE_LINES="${_UI_N_LANES}"
}

naoko_ui_tick() {
  [[ "${_NAOKO_UI_QUIET}" != "1" && "${_NAOKO_UI_TTY}" -eq 1 && "${_UI_N_LANES}" -gt 0 ]] || return 0
  _UI_TICK=$((_UI_TICK + 1))
  naoko_ui_redraw_tty
}

naoko_ui_bottle_start() {
  local count="${1:-0}" i=1 lbl="" cln=""
  shift || true
  _UI_N_LANES=0; _UI_ACTIVE_LINES=0; _UI_TICK=0
  _UI_LBL=(); _UI_PCT=(); _UI_STG=(); _UI_DET=(); _UI_DONE=(); _UI_ERR=(); _UI_EMITTED=()
  [[ "${_NAOKO_UI_QUIET}" != "1" && "${count}" -gt 0 ]] || return 0
  _UI_N_LANES="${count}"
  while [[ "${i}" -le "${count}" ]]; do
    lbl="${1:-profile_${i}}"
    if [[ $# -gt 0 ]]; then shift; fi
    cln="$(naoko_ui_clean_token "${lbl}")"
    _UI_LBL[${i}]="$(naoko_ui_pad_cols "${cln}" 20)"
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
  local idx="${1:-0}" pct="${2:-0}" stg="${3:-working}" cln=""
  [[ "${_NAOKO_UI_QUIET}" != "1" && "${_UI_N_LANES}" -gt 0 ]] || return 0
  case "${idx}" in ''|*[!0-9]*) return 0 ;; esac
  case "${pct}" in ''|*[!0-9]*) pct=0 ;; esac
  [[ "${idx}" -ge 1 && "${idx}" -le "${_UI_N_LANES}" ]] || return 0
  [[ "${pct}" -le 100 ]] || pct=100
  _UI_PCT[${idx}]="${pct}"
  cln="$(naoko_ui_clean_token "${stg}")"
  _UI_STG[${idx}]="$(naoko_ui_clip_utf8 "${cln}" 19)"
  if [[ "${_UI_DET[${idx}]:-1}" == "1" && "${pct}" -ge 100 ]]; then _UI_DONE[${idx}]=1; fi
  _UI_TICK=$((_UI_TICK + 1))
  if [[ "${_NAOKO_UI_TTY}" -eq 1 ]]; then
    naoko_ui_redraw_tty
  fi
}

naoko_ui_bottle_finish() {
  local mark_done="${1:-1}" i=1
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
          naoko_ui_format_lane_var "${i}"
          printf '%s\n' "${_UI_LINE_BUF}" >&2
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
