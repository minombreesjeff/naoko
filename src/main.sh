#!/usr/bin/env bash
# src/main.sh - Modular entry point for naoko (sources src/lib/*.sh, src/config/* & src/frontend.sh)
# Target baseline: GNU bash 3.2.57(1)-release (macOS/OS X Intel & ARM, BSDs, Debian, Slackware)
set -euo pipefail

naoko_resolve_src_dir() {
  local src="${BASH_SOURCE[0]}" p="" dir="" link="" hops=0
  while [[ -L "${src}" && "${hops}" -lt 16 ]]; do
    hops=$((hops + 1))
    p="${src}"
    while [[ "${p}" == */ && "${p}" != "/" ]]; do p="${p%/}"; done
    case "${p}" in */*) p="${p%/*}"; [[ -n "${p}" ]] || p="/" ;; *) p="." ;; esac
    dir="$(cd -P -- "${p}" >/dev/null 2>&1 && pwd -P)" || return 1
    link="$(readlink "${src}")" || break
    case "${link}" in /*) src="${link}" ;; *) src="${dir}/${link}" ;; esac
  done
  p="${src}"
  while [[ "${p}" == */ && "${p}" != "/" ]]; do p="${p%/}"; done
  case "${p}" in */*) p="${p%/*}"; [[ -n "${p}" ]] || p="/" ;; *) p="." ;; esac
  cd -P -- "${p}" >/dev/null 2>&1 && pwd -P
}

NAOKO_SRC_DIR="$(naoko_resolve_src_dir)"
readonly NAOKO_SRC_DIR

source "${NAOKO_SRC_DIR}/lib/core.sh"
source "${NAOKO_SRC_DIR}/lib/crypto.sh"
source "${NAOKO_SRC_DIR}/lib/compress.sh"
source "${NAOKO_SRC_DIR}/lib/math.sh"
source "${NAOKO_SRC_DIR}/lib/json.sh"
source "${NAOKO_SRC_DIR}/lib/parallel.sh"
source "${NAOKO_SRC_DIR}/lib/ui.sh"
source "${NAOKO_SRC_DIR}/lib/session.sh"
source "${NAOKO_SRC_DIR}/lib/cookies_live.sh"
source "${NAOKO_SRC_DIR}/lib/http.sh"
source "${NAOKO_SRC_DIR}/lib/tabular.sh"
source "${NAOKO_SRC_DIR}/lib/models.sh"

readonly NAOKO_CONFIG_ENGINES="${NAOKO_SRC_DIR}/config/engines.json"
readonly NAOKO_CONFIG_PROMPTS="${NAOKO_SRC_DIR}/config/prompts.json"
readonly NAOKO_CONFIG_FIELDS="${NAOKO_SRC_DIR}/config/fields.tsv"
_NAOKO_CFG_ENGINES="$(cat < "${NAOKO_CONFIG_ENGINES}")"
_NAOKO_CFG_PROMPTS="$(cat < "${NAOKO_CONFIG_PROMPTS}")"
_NAOKO_CFG_FIELDS="$(cat < "${NAOKO_CONFIG_FIELDS}")"
readonly _NAOKO_CFG_ENGINES _NAOKO_CFG_PROMPTS _NAOKO_CFG_FIELDS

source "${NAOKO_SRC_DIR}/frontend.sh"

naoko_main "$@"
