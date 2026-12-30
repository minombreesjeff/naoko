#!/usr/bin/env bash
# src/lib/session.sh - Hardened User-Agent & Netscape cookie session manager for naoko
# Enforces asuka OC4 (blocks live browser/credential stores), S1 (anti-CRLF/config injection),
# S3 (canonical no-symlink path checks), S4 (per-host cookie pinning & 0600 vault), and S5 (caps).
# Keep only function and readonly constant definitions here (zero top-level execution).

[[ -n "${_NAOKO_SESSION_SH_LOADED:-}" ]] && return 0
readonly _NAOKO_SESSION_SH_LOADED=1

readonly NAOKO_SESSION_MAX_UA_LEN=512
readonly NAOKO_SESSION_MAX_COOKIE_BYTES=262144
readonly NAOKO_SESSION_MAX_COOKIES_PER_HOST=64

# Synchronized with config/engines.json v1.1.1 session_policy.forbidden_path_substrings (lowercase).
readonly _NAOKO_SESSION_FORBIDDEN_PATHS='/.aws/|/.config/bravesoftware/|/.config/chromium/|/.config/google-chrome/|/.config/microsoft-edge/|/.config/opera/|/.config/vivaldi/|/.gnupg/|/.librewolf/|/.mozilla/|/.ssh/|/.var/app/|/.waterfox/|/appdata/|/library/application support/|/library/containers/|/library/cookies/|/library/keychains/|/library/safari/|/snap/firefox/'

# Pure POSIX awk RFC 6265 / Netscape 7-column cookie extractor & host pinner (BSD/mawk/gawk safe).
readonly _NAOKO_SESSION_AWK_COOKIES='
function _ns_valid_cookie_name(s) {
  return (s != "" && s !~ /[[:space:]()<>@,;:\\"\/\[\]?={}]/) ? 1 : 0
}
function _ns_valid_cookie_val(s,    i, n, c) {
  n = length(s)
  for (i = 1; i <= n; i++) {
    c = substr(s, i, 1)
    if (c == ";" || (c in _ns_ctl)) { return 0 }
  }
  return 1
}
BEGIN {
  FS = "\t"
  for (i = 1; i <= 31; i++) { _ns_ctl[sprintf("%c", i)] = 1 }
  _ns_ctl[sprintf("%c", 127)] = 1
  thost = tolower(ENVIRON["_NS_HOST"])
  sub(/\.$/, "", thost)
  tpath = ENVIRON["_NS_PATH"]
  if (tpath == "") { tpath = "/" }
  now_ts = now_epoch + 0
  kept = 0
}
{
  line = $0
  sub(/\r$/, "", line)
  if (line ~ /^[[:space:]]*$/) { next }
  if (substr(line, 1, 10) == "#HttpOnly_") {
    line = substr(line, 11)
  } else if (line ~ /^[[:space:]]*#/) {
    next
  }
  nf = split(line, F, "\t")
  if (nf < 7) { next }
  cdom = tolower(F[1])
  inc_sub = (toupper(F[2]) == "TRUE") ? 1 : 0
  cpath = (F[3] != "") ? F[3] : "/"
  csec = (toupper(F[4]) == "TRUE") ? 1 : 0
  cexp = F[5]
  cname = F[6]
  cval = F[7]
  if (substr(cdom, 1, 1) == ".") {
    cdom = substr(cdom, 2)
    inc_sub = 1
  }
  sub(/\.$/, "", cdom)
  if (cdom == "" || index(cdom, ".") == 0) { next }
  host_ok = 0
  if (thost == cdom) {
    host_ok = 1
  } else if (inc_sub && length(thost) > (length(cdom) + 1)) {
    suffix = "." cdom
    if (substr(thost, length(thost) - length(suffix) + 1) == suffix) { host_ok = 1 }
  }
  if (!host_ok) { next }
  if (strict_sec == 1 && !csec) { next }
  if (cexp !~ /^[0-9]+$/) { next }
  if ((cexp + 0) > 0 && (cexp + 0) <= now_ts) { next }
  path_ok = 0
  if (cpath == "/" || tpath == cpath) {
    path_ok = 1
  } else if (index(tpath, cpath) == 1) {
    last_ch = substr(cpath, length(cpath), 1)
    next_ch = substr(tpath, length(cpath) + 1, 1)
    if (last_ch == "/" || next_ch == "/") { path_ok = 1 }
  }
  if (!path_ok) { next }
  if (!_ns_valid_cookie_name(cname) || !_ns_valid_cookie_val(cval)) { next }
  if (cname in seen_idx) {
    idx = seen_idx[cname]
    if (length(cpath) >= length(k_path[idx])) {
      k_val[idx] = cval; k_path[idx] = cpath
    }
  } else {
    if (kept >= max_cookies) { next }
    kept++
    seen_idx[cname] = kept
    k_name[kept] = cname; k_val[kept] = cval; k_path[kept] = cpath
  }
}
END {
  if (kept <= 0) { exit 0 }
  out = k_name[1] "=" k_val[1]
  for (i = 2; i <= kept; i++) {
    out = out "; " k_name[i] "=" k_val[i]
  }
  printf "%s\n", out
}
'

naoko_session_is_forbidden_path() {
  local check_path="${1:-}"
  _NS_P="${check_path}" _NS_FORB="${_NAOKO_SESSION_FORBIDDEN_PATHS}" LC_ALL=C awk '
  BEGIN {
    p = tolower(ENVIRON["_NS_P"])
    if (substr(p, length(p), 1) != "/") { p = p "/" }
    n = split(ENVIRON["_NS_FORB"], arr, "|")
    for (i = 1; i <= n; i++) {
      if (arr[i] != "" && index(p, arr[i]) > 0) { exit 0 }
    }
    exit 1
  }' </dev/null
}

naoko_session_check_mode_owner_only() {
  local fpath="${1:-}"
  [[ -e "${fpath}" && ! -L "${fpath}" ]] || return 1
  local mode="" ls_perm=""
  # Probe GNU stat (-c) before BSD/macOS stat (-f); GNU stat -f means --file-system and prints stdout.
  if ! mode="$(LC_ALL=C stat -c '%a' "${fpath}" 2>/dev/null)"; then
    mode="$(LC_ALL=C stat -f '%Lp' "${fpath}" 2>/dev/null || true)"
  fi
  if [[ -n "${mode}" ]]; then
    case "${mode}" in
      400|600|700|0400|0600|0700) return 0 ;;
      *) return 1 ;;
    esac
  fi
  ls_perm="$(LC_ALL=C ls -ld "${fpath}" 2>/dev/null | LC_ALL=C awk '{print substr($1, 5, 6)}')"
  [[ "${ls_perm}" == "------" ]]
}

naoko_session_validate_path() {
  local fpath="${1:-}"
  local max_b="${2:-${NAOKO_SESSION_MAX_COOKIE_BYTES}}"
  local require_0600="${3:-0}"
  case "${fpath}" in
    ''|..|../*|*/../*|*/..|*[[:cntrl:]]*)
      printf 'ERR\tES3\tunsafe_or_relative_traversal_path\n' >&2
      return 1
      ;;
  esac
  if naoko_session_is_forbidden_path "${fpath}"; then
    printf 'ERR\tEOC4\tlive_browser_or_secret_store_forbidden\n' >&2
    return 1
  fi
  if [[ -L "${fpath}" || ! -f "${fpath}" || ! -r "${fpath}" ]]; then
    printf 'ERR\tES3\tsymlink_or_unreadable_session_file\n' >&2
    return 1
  fi
  local dir_part="" base_part="" phys_dir="" canon="" fsize=""
  dir_part="$(naoko_core_dirname "${fpath}")"
  base_part="$(naoko_core_basename "${fpath}")"
  phys_dir="$(cd -P -- "${dir_part}" 2>/dev/null && pwd -P)" || {
    printf 'ERR\tES3\tcannot_resolve_physical_dir\n' >&2
    return 1
  }
  canon="${phys_dir}/${base_part}"
  if naoko_session_is_forbidden_path "${canon}"; then
    printf 'ERR\tEOC4\tcanonical_path_inside_forbidden_store\n' >&2
    return 1
  fi
  if [[ "${require_0600}" == "1" ]] && ! naoko_session_check_mode_owner_only "${canon}"; then
    printf 'ERR\tES4\tsession_vault_file_must_be_chmod_0600\n' >&2
    return 1
  fi
  fsize="$(LC_ALL=C od -An -v -tx1 < "${canon}" 2>/dev/null | LC_ALL=C awk -v cap="${max_b}" '
    { gsub(/[[:space:]]/, ""); n += length($0); if (n > (cap + 0) * 2) exit 0 }
    END { printf "%.0f\n", (n - (n % 2)) / 2 }')"
  if [[ "${fsize}" -gt "${max_b}" ]]; then
    printf 'ERR\tES5\tsession_file_exceeds_%d_bytes\n' "${max_b}" >&2
    return 1
  fi
  printf '%s\n' "${canon}"
}

naoko_session_sanitize_ua() {
  local raw_ua="${1:-}"
  local max_len="${2:-${NAOKO_SESSION_MAX_UA_LEN}}"
  [[ -n "${raw_ua}" && "${#raw_ua}" -le "${max_len}" ]] || {
    printf 'ERR\tEINVAL\tuser_agent_empty_or_exceeds_%d_chars\n' "${max_len}" >&2
    return 1
  }
  _NS_UA="${raw_ua}" LC_ALL=C awk '
  BEGIN {
    ua = ENVIRON["_NS_UA"]; n = length(ua)
    for (i = 1; i <= 31; i++) { bad[sprintf("%c", i)] = 1 }
    bad[sprintf("%c", 127)] = 1
    for (i = 1; i <= n; i++) {
      c = substr(ua, i, 1)
      if (c in bad) { exit 2 }
    }
    gsub(/^[[:space:]]+|[[:space:]]+$/, "", ua)
    if (ua == "") { exit 2 }
    printf "%s\n", ua
  }' </dev/null || {
    printf 'ERR\tES1\tuser_agent_contains_control_or_crlf_bytes\n' >&2
    return 1
  }
}

naoko_session_curl_quote() {
  local val="${1:-}"
  _NS_VAL="${val}" LC_ALL=C awk '
  BEGIN {
    s = ENVIRON["_NS_VAL"]; n = length(s); out = ""
    for (i = 1; i <= n; i++) {
      c = substr(s, i, 1)
      if (c == "\r" || c == "\n") { continue }
      if (c == "\\")      { out = out "\\\\" }
      else if (c == "\"") { out = out "\\\"" }
      else                { out = out c }
    }
    printf "\"%s\"\n", out
  }' </dev/null
}

naoko_session_read_clean() {
  local fpath="${1:-}" first_line_only="${2:-0}"
  LC_ALL=C od -An -v -tx1 < "${fpath}" 2>/dev/null | LC_ALL=C awk -v one="${first_line_only}" '
    BEGIN { for (i = 1; i <= 255; i++) m[sprintf("%02x", i)] = sprintf("%c", i) }
    {
      h = tolower($0); gsub(/[[:space:]]/, "", h)
      for (k = 1; k < length(h); k += 2) {
        x = substr(h, k, 2)
        if (x == "00") continue
        if (one == 1) {
          if (x == "0a") exit 0
          if (x != "0d" && (x in m)) out = out m[x]
        } else if (x in m) {
          out = out m[x]
          if (length(out) >= 4096) { printf "%s", out; out = "" }
        }
      }
    }
    END { if (out != "") printf "%s", out }'
}

naoko_session_extract_host_cookies() {
  local cookie_file="${1:-}"
  local target_host="${2:-}"
  local now_epoch="${3:-0}"
  local strict_sec="${4:-0}"
  local require_0600="${5:-0}"
  case "${target_host}" in
    ''|*[!A-Za-z0-9.-]*) printf 'ERR\tEINVAL\tinvalid_cookie_host\n' >&2; return 1 ;;
  esac
  case "${now_epoch}" in ''|*[!0-9]*) now_epoch=0 ;; esac
  local canon=""
  canon="$(naoko_session_validate_path "${cookie_file}" "${NAOKO_SESSION_MAX_COOKIE_BYTES}" "${require_0600}")" || return 1
  if [[ "${now_epoch}" -eq 0 ]]; then
    now_epoch="$(LC_ALL=C date +%s 2>/dev/null || printf '1797206400')"
  fi
  naoko_session_read_clean "${canon}" 0 | _NS_HOST="${target_host}" _NS_PATH="/" LC_ALL=C awk \
    -v now_epoch="${now_epoch}" \
    -v strict_sec="${strict_sec}" \
    -v max_cookies="${NAOKO_SESSION_MAX_COOKIES_PER_HOST}" \
    "${_NAOKO_SESSION_AWK_COOKIES}"
}

naoko_session_extract_host_cookies_ram() {
  local jar_tsv="${1:-}" target_host="${2:-}" now_epoch="${3:-0}" strict_sec="${4:-0}"
  case "${target_host}" in
    ''|*[!A-Za-z0-9.-]*) printf 'ERR\tEINVAL\tinvalid_cookie_host\n' >&2; return 1 ;;
  esac
  [[ -n "${jar_tsv}" ]] || return 0
  if [[ "${#jar_tsv}" -gt "${NAOKO_SESSION_MAX_COOKIE_BYTES}" ]]; then
    printf 'ERR\tES5\tsession_file_exceeds_%d_bytes\n' "${NAOKO_SESSION_MAX_COOKIE_BYTES}" >&2
    return 1
  fi
  case "${now_epoch}" in ''|*[!0-9]*) now_epoch=0 ;; esac
  if [[ "${now_epoch}" -eq 0 ]]; then
    now_epoch="$(LC_ALL=C date +%s 2>/dev/null || printf '1797206400')"
  fi
  printf '%s\n' "${jar_tsv}" | _NS_HOST="${target_host}" _NS_PATH="/" LC_ALL=C awk \
    -v now_epoch="${now_epoch}" \
    -v strict_sec="${strict_sec}" \
    -v max_cookies="${NAOKO_SESSION_MAX_COOKIES_PER_HOST}" \
    "${_NAOKO_SESSION_AWK_COOKIES}"
}

naoko_session_resolve_vault_item() {
  local vault_dir="${1:-}"
  local target_host="${2:-}"
  local ext="${3:-}"
  local max_b="${4:-${NAOKO_SESSION_MAX_COOKIE_BYTES}}"
  [[ -n "${vault_dir}" && -d "${vault_dir}" && ! -L "${vault_dir}" ]] || return 1
  if naoko_session_is_forbidden_path "${vault_dir}"; then
    printf 'ERR\tEOC4\tsession_vault_cannot_point_to_browser_profile\n' >&2
    return 1
  fi
  case "${target_host}" in ''|*[!A-Za-z0-9.-]*) return 1 ;; esac
  case "${ext}" in ua|cookies) ;; *) return 1 ;; esac
  local host_lc="" cand=""
  host_lc="$(naoko_core_tolower "${target_host}")"
  for cand in "${vault_dir}/${host_lc}.${ext}" "${vault_dir}/default.${ext}"; do
    if [[ -f "${cand}" ]]; then
      naoko_session_validate_path "${cand}" "${max_b}" "1"
      return $?
    fi
  done
  return 1
}

naoko_session_build_curl_config() {
  local default_ua="${1:-naoko/1.0}"
  local allow_ua="${2:-false}"
  local allow_cookies="${3:-false}"
  local target_host="${4:-}"
  local argv_ua="${5:-}"
  local argv_cookie_file="${6:-}"
  local vault_dir="${7:-}"
  local now_epoch="${8:-0}"
  local live_cookie_jar="${9:-}"
  local auto_browser_ua="${10:-${_NK_LIVE_BROWSER_UA:-}}"

  local eff_ua="" vault_ua_file="" raw_vua="" c_hdr="" vault_ck_file="" host_lc=""
  eff_ua="$(naoko_session_sanitize_ua "${default_ua}")" || return 1
  if [[ "${allow_ua}" == "true" ]]; then
    if [[ -n "${argv_ua}" ]]; then
      eff_ua="$(naoko_session_sanitize_ua "${argv_ua}")" || return 1
    elif [[ -n "${vault_dir}" && -d "${vault_dir}" ]] \
      && vault_ua_file="$(naoko_session_resolve_vault_item "${vault_dir}" "${target_host}" "ua" 4096 2>/dev/null)"; then
      raw_vua="$(naoko_session_read_clean "${vault_ua_file}" 1)"
      eff_ua="$(naoko_session_sanitize_ua "${raw_vua}")" || return 1
    elif [[ -n "${auto_browser_ua}" ]]; then
      eff_ua="$(naoko_session_sanitize_ua "${auto_browser_ua}")" || return 1
    fi
  fi

  if [[ "${allow_cookies}" == "true" ]]; then
    host_lc="$(naoko_core_tolower "${target_host}")"
    if [[ -n "${live_cookie_jar}" ]]; then
      c_hdr="$(naoko_session_extract_host_cookies_ram "${live_cookie_jar}" "${target_host}" "${now_epoch}" 0)" || return 1
    elif [[ -n "${argv_cookie_file}" ]]; then
      c_hdr="$(naoko_session_extract_host_cookies "${argv_cookie_file}" "${target_host}" "${now_epoch}" 0 1)" || return 1
    elif [[ -n "${vault_dir}" && -d "${vault_dir}" ]]; then
      if vault_ck_file="$(naoko_session_resolve_vault_item "${vault_dir}" "${target_host}" "cookies" "${NAOKO_SESSION_MAX_COOKIE_BYTES}")"; then
        c_hdr="$(naoko_session_extract_host_cookies "${vault_ck_file}" "${target_host}" "${now_epoch}" 0 1)" || return 1
      elif [[ -f "${vault_dir}/${host_lc}.cookies" || -f "${vault_dir}/default.cookies" ]]; then
        return 1
      fi
    fi
  fi

  printf 'user-agent = %s\n' "$(naoko_session_curl_quote "${eff_ua}")"
  if [[ -n "${c_hdr}" ]]; then
    printf 'cookie = %s\n' "$(naoko_session_curl_quote "${c_hdr}")"
  fi
}

naoko_session_print_export_guide() {
  printf '%s\n' \
    "naoko session import guide (asuka OC4/S4 compliant - zero live profile scraping):" \
    "  Method A (CLI flags):" \
    "    1. Export target-domain cookies in Netscape format (7 TAB-separated columns)" \
    "       to a dedicated file outside your browser profile (e.g., ~/naoko_cookies.txt)" \
    "       and restrict permissions: chmod 600 ~/naoko_cookies.txt" \
    "    2. Invoke naoko with:" \
    "       --user-agent 'Mozilla/5.0 ...' --cookie-file ~/naoko_cookies.txt" \
    "" \
    "  Method B (Staged 0600 per-host session vault):" \
    "    1. Create vault dir: mkdir -p -m 700 ~/.config/naoko/sessions" \
    "    2. Save host files:  ~/.config/naoko/sessions/scholar.google.com.cookies" \
    "                         ~/.config/naoko/sessions/scholar.google.com.ua" \
    "    3. Lock permissions: chmod 600 ~/.config/naoko/sessions/*" \
    "" \
    "  Method C (Opt-in live browser import, read-only, via --from-browser):" \
    "    naoko --from-browser firefox" \
    "    (ids: safari chrome chromium brave edge vivaldi opera firefox librewolf waterfox lynx)" \
    "    Cookie rows and the matching browser User-Agent are loaded in RAM, host-pinned" \
    "    per request, and discarded at exit. Nothing is ever written to disk or the browser" \
    "    profile; Chrome-family values are decrypted locally via the browser's own" \
    "    OS key entry (the secret is never printed, logged, or written anywhere)."
}
