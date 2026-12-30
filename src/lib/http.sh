#!/usr/bin/env bash
# src/lib/http.sh - Hardened curl GET/POST request builder & transport layer for naoko
# Enforces asuka S1 (no eval/CRLF injection), S3 (HTTPS:443 allowlist, no redirects, private-CIDR
# anti-SSRF/DNS-rebinding), S4 (secrets & cookies via curl --config stdin only), S5 (byte caps),
# and L2/M5 (explicit connect/total timeouts + bounded exponential backoff with jitter).
# Keep only function and readonly constant definitions here (zero top-level execution).

[[ -n "${_NAOKO_HTTP_SH_LOADED:-}" ]] && return 0
readonly _NAOKO_HTTP_SH_LOADED=1

readonly NAOKO_HTTP_HARD_MAX_BYTES=8388608
readonly NAOKO_HTTP_HARD_MAX_RETRIES=5
readonly NAOKO_HTTP_SKIP_NO_AUTH=10
readonly NAOKO_HTTP_NOT_FOUND=11
_NAOKO_HTTP_UI_TID=0
_NAOKO_HTTP_UI_STAGE=""

# RFC 3986 UTF-8 percent-encoder in pure POSIX awk (builds 0..255 octet map under LC_ALL=C).
readonly _NAOKO_HTTP_AWK_URLENC='
BEGIN {
  for (i = 1; i <= 255; i++) { ord[sprintf("%c", i)] = i }
  s = ENVIRON["_NH_RAW"]; n = length(s); out = ""
  for (i = 1; i <= n; i++) {
    c = substr(s, i, 1)
    if (c ~ /^[A-Za-z0-9._~-]$/) {
      out = out c
    } else {
      b = (c in ord) ? ord[c] : 32
      out = out sprintf("%%%02X", b)
    }
  }
  printf "%s", out
}
'

# Private, loopback, link-local, CGNAT, NAT64/6to4, multicast, and IPv4-mapped IPv6 classifier (S3).
# Exits 0 if IP literal is PRIVATE/FORBIDDEN/MALFORMED, exits 1 if PUBLIC/ROUTABLE IP literal.
readonly _NAOKO_HTTP_AWK_PRIVATE_IP='
function _nh_parse_v4(s, V,   n, i, o) {
  n = split(s, o, ".")
  if (n != 4) { return 0 }
  for (i = 1; i <= 4; i++) {
    if (o[i] !~ /^[0-9]+$/) { return 0 }
    if (length(o[i]) > 1 && substr(o[i], 1, 1) == "0") { return 0 }
    V[i] = o[i] + 0
    if (V[i] < 0 || V[i] > 255) { return 0 }
  }
  return 1
}
function _nh_priv_v4(a, b, c, d) {
  if (a == 0 || a == 10 || a == 127 || a >= 224) { return 1 }
  if (a == 100 && b >= 64 && b <= 127) { return 1 }
  if (a == 169 && b == 254) { return 1 }
  if (a == 172 && b >= 16 && b <= 31) { return 1 }
  if (a == 192 && b == 0 && (c == 0 || c == 2)) { return 1 }
  if (a == 192 && b == 88 && c == 99) { return 1 }
  if (a == 192 && b == 168) { return 1 }
  if (a == 198 && (b == 18 || b == 19)) { return 1 }
  if (a == 198 && b == 51 && c == 100) { return 1 }
  if (a == 203 && b == 0 && c == 113) { return 1 }
  return 0
}
function _nh_hex16(s,   i, n, k, v) {
  n = length(s)
  if (n < 1 || n > 4 || s !~ /^[0-9a-f]+$/) { return -1 }
  v = 0
  for (i = 1; i <= n; i++) {
    k = index("0123456789abcdef", substr(s, i, 1)) - 1
    v = v * 16 + k
  }
  return v
}
function _nh_parse_v6(s, G,   i, lc, V4, dc, lft, rgt, nl, nr, L, R, zc, hv) {
  if (index(s, ":::") > 0) { return 0 }
  if (index(s, ".") > 0) {
    lc = 0
    for (i = 1; i <= length(s); i++) {
      if (substr(s, i, 1) == ":") { lc = i }
    }
    if (lc == 0 || !_nh_parse_v4(substr(s, lc + 1), V4)) { return 0 }
    s = substr(s, 1, lc) sprintf("%x:%x", V4[1] * 256 + V4[2], V4[3] * 256 + V4[4])
  }
  if (s !~ /^[0-9a-f:]+$/) { return 0 }
  dc = index(s, "::")
  if (dc > 0) {
    lft = substr(s, 1, dc - 1); rgt = substr(s, dc + 2)
    if (index(rgt, "::") > 0) { return 0 }
    if (substr(lft, 1, 1) == ":" || substr(rgt, length(rgt), 1) == ":") { return 0 }
    nl = (lft == "") ? 0 : split(lft, L, ":")
    nr = (rgt == "") ? 0 : split(rgt, R, ":")
    if (nl + nr > 7) { return 0 }
    for (i = 1; i <= nl; i++) { hv = _nh_hex16(L[i]); if (hv < 0) return 0; G[i] = hv }
    zc = 8 - nl - nr
    for (i = 1; i <= zc; i++) { G[nl + i] = 0 }
    for (i = 1; i <= nr; i++) { hv = _nh_hex16(R[i]); if (hv < 0) return 0; G[nl + zc + i] = hv }
    return 1
  }
  if (substr(s, 1, 1) == ":" || substr(s, length(s), 1) == ":") { return 0 }
  if (split(s, L, ":") != 8) { return 0 }
  for (i = 1; i <= 8; i++) { hv = _nh_hex16(L[i]); if (hv < 0) return 0; G[i] = hv }
  return 1
}
BEGIN {
  ip = tolower(ENVIRON["_NH_IP"])
  gsub(/^[[:space:]]+|[[:space:]]+$/, "", ip)
  if (substr(ip, 1, 1) == "[" && substr(ip, length(ip), 1) == "]") {
    ip = substr(ip, 2, length(ip) - 2)
  }
  if (ip == "" || ip == "localhost" || index(ip, "%") > 0) { exit 0 }
  if (index(ip, ":") == 0) {
    if (!_nh_parse_v4(ip, V)) { exit 0 }
    exit (_nh_priv_v4(V[1], V[2], V[3], V[4]) ? 0 : 1)
  }
  if (!_nh_parse_v6(ip, G)) { exit 0 }
  if (G[1] == 0 && G[2] == 0 && G[3] == 0 && G[4] == 0) {
    if (G[5] == 0 && G[6] == 65535) {
      exit (_nh_priv_v4((G[7] - (G[7] % 256)) / 256, G[7] % 256, (G[8] - (G[8] % 256)) / 256, G[8] % 256) ? 0 : 1)
    }
    exit 0
  }
  if (G[1] == 100 && G[2] == 65435) {
    if (G[3] == 0 && G[4] == 0 && G[5] == 0 && G[6] == 0) {
      exit (_nh_priv_v4((G[7] - (G[7] % 256)) / 256, G[7] % 256, (G[8] - (G[8] % 256)) / 256, G[8] % 256) ? 0 : 1)
    }
    exit 0
  }
  if (G[1] == 256 && G[2] == 0 && G[3] == 0 && G[4] == 0) { exit 0 }
  if (G[1] == 8193 && (G[2] == 3512 || G[2] < 512)) { exit 0 }
  if (G[1] == 8194 && _nh_priv_v4((G[2] - (G[2] % 256)) / 256, G[2] % 256, (G[3] - (G[3] % 256)) / 256, G[3] % 256)) { exit 0 }
  if (G[1] < 8192 || G[1] > 16383) { exit 0 }
  exit 1
}
'

# HTML snippet & works extractors for browser-capable engines (ddg_results, gscholar_authors, gscholar_works).
readonly _NAOKO_HTTP_AWK_HTML='
function _nh_strip_tags(s,    _ci) {
  for (_ci = 1; _ci <= 31; _ci++) { gsub(sprintf("%c", _ci), " ", s) }
  gsub(/<script[^>]*>[^<]*<\/script>/, " ", s)
  gsub(/<style[^>]*>[^<]*<\/style>/, " ", s)
  gsub(/<[^>]+>/, " ", s)
  gsub(/&quot;/, "\"", s)
  gsub(/&lt;/, "<", s); gsub(/&gt;/, ">", s); gsub(/&#39;|&apos;/, SQ, s)
  gsub(/&nbsp;/, " ", s)
  gsub(/&amp;/, "\\&", s)
  gsub(/[\t\r\n ]+/, " ", s)
  gsub(/^ +| +$/, "", s)
  return s
}
function _nh_match_surname(au, snm,    t) {
  t = tolower(au); gsub(/[^a-z0-9]+/, " ", t)
  return (snm != "" && index(" " t " ", " " snm " ") > 0) ? 1 : 0
}
BEGIN { SQ = sprintf("%c", 39) }
{
  buf = buf " " $0
  if (length(buf) > 1048576) { buf = substr(buf, 1, 1048576); exit 0 }
}
END {
  mode = ENVIRON["_NH_MODE"]; cnt = 0
  if (mode == "html:gscholar_authors") {
    rem = buf
    while (cnt < 10 && match(rem, /<div class="gsc_1usr[^"]*"[^>]*>/)) {
      rem = substr(rem, RSTART + RLENGTH)
      if (match(rem, /<div[^>]*class="gsc_1usr/)) {
        chunk = substr(rem, 1, (RSTART - 1 < 2500 ? RSTART - 1 : 2500))
      } else {
        chunk = substr(rem, 1, 2500)
      }
      uid = ""
      if (match(chunk, /user=[A-Za-z0-9_-]+/)) {
        uid = substr(chunk, RSTART + 5, RLENGTH - 5)
      }
      if (length(uid) < 6 || length(uid) > 32) { continue }
      anm = ""; c_aff = chunk
      if (match(chunk, /<a[^>]*href="[^"]*user=[A-Za-z0-9_-]+[^"]*"[^>]*>[^<]*<\/a>/)) {
        anm = _nh_strip_tags(substr(chunk, RSTART, RLENGTH))
        c_aff = substr(chunk, 1, RSTART - 1) " " substr(chunk, RSTART + RLENGTH)
      }
      txt = _nh_strip_tags(chunk)
      aff = _nh_strip_tags(c_aff)
      if (aff == "") { aff = txt }
      if (txt != "") { cnt++; printf "gscholar_%d\t%s\t%s\t%s\n", cnt, uid, substr(aff, 1, 400), substr(anm, 1, 160) }
    }
  } else if (mode == "html:gscholar_works") {
    raw_sn = tolower(ENVIRON["_NH_SURNAME"]); gsub(/[^a-z0-9]+/, " ", raw_sn)
    n_sw = split(raw_sn, sw_a, /[[:space:]]+/)
    snm = (n_sw > 0) ? sw_a[n_sw] : ""
    rem = buf
    while (cnt < 200 && match(rem, /<tr[^>]*class="gsc_a_tr"[^>]*>/)) {
      rem = substr(rem, RSTART + RLENGTH)
      if (!match(rem, /<\/tr>/)) { break }
      row = substr(rem, 1, RSTART - 1); rem = substr(rem, RSTART + RLENGTH)
      ttl = ""; coa = ""; ven = ""; cit = 0; yr = 0
      if (match(row, /<a[^>]*class="gsc_a_at"[^>]*>[^<]*<\/a>/)) {
        ttl = _nh_strip_tags(substr(row, RSTART, RLENGTH))
      }
      grem = row
      if (match(grem, /<div[^>]*class="gs_gray"[^>]*>[^<]*<\/div>/)) {
        coa = _nh_strip_tags(substr(grem, RSTART, RLENGTH))
        grem = substr(grem, RSTART + RLENGTH)
        gsub(/,[[:space:]]*/, "|", coa)
      }
      if (match(grem, /<div[^>]*class="gs_gray"[^>]*>/)) {
        grem = substr(grem, RSTART + RLENGTH)
        if (match(grem, /<\/div>/)) { ven = _nh_strip_tags(substr(grem, 1, RSTART - 1)) }
      }
      if (match(row, /class="gsc_a_ac[^"]*"[^>]*>[0-9]+/)) {
        cs = substr(row, RSTART, RLENGTH); sub(/^.*>/, "", cs); cit = cs + 0
      }
      if (match(row, /class="gsc_a_y"[^>]*>.*<\/td>/)) {
        ys = substr(row, RSTART, RLENGTH)
        if (match(ys, /[12][0-9][0-9][0-9]/)) { yr = substr(ys, RSTART, 4) + 0 }
      }
      if (yr >= 1900 && (ttl != "" || ven != "")) {
        n_au = split(coa, au_a, "|"); lead = 0
        if (snm != "" && n_au >= 1) {
          if (_nh_match_surname(au_a[1], snm)) { lead = 1 }
          else if (n_au > 1 && au_a[n_au] !~ /^\.+$/ && _nh_match_surname(au_a[n_au], snm)) { lead = 1 }
        } else if (snm == "" && n_au == 1 && au_a[1] != "") {
          lead = 1
        }
        cnt++; printf "gs_w_%d_%d\t%d\t%d\tarticle\t%s\t%d\t0\t%s\t%s\n", yr, cnt, yr, cit, ven, lead, ttl, coa
      }
    }
  } else {
    rem = buf
    while (cnt < 10 && match(rem, /class="result__(a|snippet)"[^>]*>/)) {
      rem = substr(rem, RSTART + RLENGTH)
      if (!match(rem, /<\/(a|div|td|span)>/)) { break }
      txt = _nh_strip_tags(substr(rem, 1, RSTART - 1))
      rem = substr(rem, RSTART + RLENGTH)
      if (txt != "") { cnt++; printf "snippet_%d\t%s\n", cnt, substr(txt, 1, 450) }
    }
  }
}
'

naoko_http_require_deps() {
  if [[ -z "${_NAOKO_JSON_SH_LOADED:-}" || -z "${_NAOKO_SESSION_SH_LOADED:-}" ]]; then
    printf 'ERR\tESTATE\tlib_json_or_session_not_loaded\n' >&2
    return 1
  fi
  return 0
}

naoko_http_is_env_ident() {
  local ident="${1:-}"
  case "${ident}" in
    ''|[!A-Z_]*|*[!A-Z0-9_]*) return 1 ;;
    *) return 0 ;;
  esac
}

naoko_http_urlencode() {
  local raw="${1:-}"
  _NH_RAW="${raw}" LC_ALL=C awk "${_NAOKO_HTTP_AWK_URLENC}" </dev/null
}

naoko_http_is_private_ip() {
  local ip="${1:-}"
  _NH_IP="${ip}" LC_ALL=C awk "${_NAOKO_HTTP_AWK_PRIVATE_IP}" </dev/null
}

naoko_http_validate_url_and_host() {
  local url="${1:-}"
  local expected_host="${2:-}"
  local allowed_hosts_nl="${3:-}"
  case "${url}" in
    ''|*[[:cntrl:]\ ]*) printf 'ERR\tES3\turl_contains_control_or_space\n' >&2; return 1 ;;
    https://*) ;;
    *) printf 'ERR\tES3\tnon_https_scheme_rejected\n' >&2; return 1 ;;
  esac
  local authority="${url#https://}"
  authority="${authority%%/*}"
  authority="${authority%%\?*}"
  case "${authority}" in
    *@*|*\[*|*\]*) printf 'ERR\tES3\turl_userinfo_or_ip_literal_rejected\n' >&2; return 1 ;;
  esac
  local host_part="${authority}" port_part="443"
  case "${authority}" in
    *:*) host_part="${authority%%:*}"; port_part="${authority#*:}" ;;
  esac
  [[ "${port_part}" == "443" ]] || { printf 'ERR\tES3\tnon_443_port_rejected\n' >&2; return 1; }
  host_part="$(naoko_core_tolower "${host_part}")"
  expected_host="$(naoko_core_tolower "${expected_host}")"
  if [[ -z "${host_part}" || "${host_part}" != "${expected_host}" ]]; then
    printf 'ERR\tES3\thost_mismatch_against_engine_descriptor\n' >&2
    return 1
  fi
  if ! _NH_H="${host_part}" LC_ALL=C awk 'BEGIN {
    h = ENVIRON["_NH_H"]
    if (h ~ /^[a-z0-9]([a-z0-9.-]*[a-z0-9])?\.[a-z][a-z]+$/ && h !~ /\.(local|localhost|internal|invalid)$/) exit 0
    exit 1
  }' </dev/null; then
    printf 'ERR\tES3\tnon_fqdn_or_reserved_domain_rejected:%s\n' "${host_part}" >&2
    return 1
  fi
  case $'\n'"${allowed_hosts_nl}"$'\n' in
    *$'\n'"${host_part}"$'\n'*) ;;
    *)
      printf 'ERR\tES3\thost_not_in_security_policy_allowlist:%s\n' "${host_part}" >&2
      return 1
      ;;
  esac
  return 0
}

naoko_http_resolve_and_pin_ip() {
  local host="${1:-}"
  if [[ "${NAOKO_HTTP_SKIP_DNS_CHECK:-0}" == "1" ]]; then
    return 0
  fi
  local raw_ips="" rem="" ip="" first_v4="" first_v6=""
  if [[ -n "${NAOKO_HTTP_MOCK_DNS_IP:-}" ]]; then
    raw_ips="${NAOKO_HTTP_MOCK_DNS_IP}"
  elif command -v getent >/dev/null 2>&1; then
    raw_ips="$(LC_ALL=C getent ahosts "${host}" 2>/dev/null | LC_ALL=C awk '$1 != "" && !s[$1]++ {print $1}' || true)"
    if [[ -z "${raw_ips}" ]]; then
      raw_ips="$(LC_ALL=C getent hosts "${host}" 2>/dev/null | LC_ALL=C awk '$1 != "" && !s[$1]++ {print $1}' || true)"
    fi
  fi
  if [[ -z "${raw_ips}" ]] && command -v dscacheutil >/dev/null 2>&1; then
    raw_ips="$(LC_ALL=C dscacheutil -q host -a name "${host}" 2>/dev/null | LC_ALL=C awk '/^(ip|ipv6)_address:/{print $2}' || true)"
  fi
  if [[ -z "${raw_ips}" ]] && command -v host >/dev/null 2>&1; then
    raw_ips="$(LC_ALL=C host "${host}" 2>/dev/null | LC_ALL=C awk '/has address/{print $NF} /has IPv6 address/{print $NF}' || true)"
  fi
  if [[ -z "${raw_ips}" ]]; then
    printf 'ERR\tES3\tdns_resolution_failed_or_empty:%s\n' "${host}" >&2
    return 1
  fi
  rem="${raw_ips}"
  while [[ -n "${rem}" ]]; do
    case "${rem}" in
      *$'\n'*) ip="${rem%%$'\n'*}"; rem="${rem#*$'\n'}" ;;
      *) ip="${rem}"; rem="" ;;
    esac
    ip="${ip#"${ip%%[![:space:]]*}"}"; ip="${ip%"${ip##*[![:space:]]}"}"
    [[ -n "${ip}" ]] || continue
    if naoko_http_is_private_ip "${ip}"; then
      printf 'ERR\tES3\tdns_rebinding_private_ip_blocked:%s\n' "${host}" >&2
      return 1
    fi
    case "${ip}" in
      \[*\]) ip="${ip#\[}"; ip="${ip%\]}"; [[ -n "${first_v6}" ]] || first_v6="${ip}" ;;
      *:*)   [[ -n "${first_v6}" ]] || first_v6="${ip}" ;;
      *)     [[ -n "${first_v4}" ]] || first_v4="${ip}" ;;
    esac
  done
  if [[ -n "${first_v4}" ]]; then
    printf '%s\n' "${first_v4}"
  elif [[ -n "${first_v6}" ]]; then
    printf '%s\n' "${first_v6}"
  else
    printf 'ERR\tES3\tdns_resolution_failed_or_empty:%s\n' "${host}" >&2
    return 1
  fi
}

naoko_http_expand_url() {
  local tmpl="${1:-}" sort_raw="${10:-cited_by_count:desc}"
  local q_enc="" tid_enc="" aid_enc="" orc_enc="" mod_enc=""
  case "${sort_raw}" in ''|*[!A-Za-z0-9_:-]*) sort_raw="cited_by_count:desc" ;; esac
  q_enc="$(naoko_http_urlencode "${2:-}")"
  tid_enc="$(naoko_http_urlencode "${3:-}")"
  aid_enc="$(naoko_http_urlencode "${4:-}")"
  orc_enc="$(naoko_http_urlencode "${5:-}")"
  mod_enc="$(naoko_http_urlencode "${6:-}")"
  _NH_T="${tmpl}" _NH_Q="${q_enc}" _NH_TID="${tid_enc}" _NH_AID="${aid_enc}" \
    _NH_ORC="${orc_enc}" _NH_MOD="${mod_enc}" _NH_PP="${7:-25}" \
    _NH_PG="${8:-1}" _NH_OFF="${9:-0}" _NH_SRT="${sort_raw}" LC_ALL=C awk '
  function _rep(src, tok, val,    p) {
    while ((p = index(src, tok)) > 0) {
      src = substr(src, 1, p - 1) val substr(src, p + length(tok))
    }
    return src
  }
  BEGIN {
    u = ENVIRON["_NH_T"]
    u = _rep(u, "{query_urlencoded}", ENVIRON["_NH_Q"])
    u = _rep(u, "{target_id_urlencoded}", ENVIRON["_NH_TID"])
    u = _rep(u, "{author_id_urlencoded}", ENVIRON["_NH_AID"])
    u = _rep(u, "{orcid}", ENVIRON["_NH_ORC"])
    u = _rep(u, "{model_urlencoded}", ENVIRON["_NH_MOD"])
    u = _rep(u, "{per_page}", ENVIRON["_NH_PP"])
    u = _rep(u, "{page}", ENVIRON["_NH_PG"])
    u = _rep(u, "{offset}", ENVIRON["_NH_OFF"])
    u = _rep(u, "{sort}", ENVIRON["_NH_SRT"])
    printf "%s\n", u
  }' </dev/null
}

naoko_http_default_ua_flat() {
  local flat="${1:-}"
  local email_env="" def_email="" tmpl="" email=""
  tmpl="$(printf '%s\n' "${flat}" | naoko_json_get_flat ".user_agent_template" 2>/dev/null)" || tmpl="naoko/1.0 (POSIX-CLI; mailto:{contact_email})"
  email_env="$(printf '%s\n' "${flat}" | naoko_json_get_flat ".contact_email_env" 2>/dev/null)" || email_env="NAOKO_CONTACT_EMAIL"
  def_email="$(printf '%s\n' "${flat}" | naoko_json_get_flat ".default_contact_email" 2>/dev/null)" || def_email="anonymous@localhost.invalid"
  if naoko_http_is_env_ident "${email_env}"; then
    email="${!email_env:-}"
  fi
  [[ -n "${email}" ]] || email="${def_email}"
  _NH_T="${tmpl}" _NH_E="${email}" LC_ALL=C awk 'BEGIN {
    t = ENVIRON["_NH_T"]; e = ENVIRON["_NH_E"]
    gsub(/[^A-Za-z0-9._+@-]+/, "", e)
    if (e == "") { e = "anonymous@localhost.invalid" }
    p = index(t, "{contact_email}")
    if (p > 0) { t = substr(t, 1, p - 1) e substr(t, p + 15) }
    printf "%s\n", t
  }' </dev/null
}

_NAOKO_HTTP_ENG_SRC=""
_NAOKO_ENGINES_FLAT=""
_NAOKO_HTTP_ENG_TBL=""
_NAOKO_HTTP_ENG_HOSTS=""
naoko_http_get_engines_flat() {
  local src="${1:-@ram}"
  if [[ -n "${_NAOKO_ENGINES_FLAT}" && ( "${src}" == "@ram" || "${src}" == "${_NAOKO_HTTP_ENG_SRC}" || "${src}" == "${NAOKO_CONFIG_ENGINES:-}" ) ]]; then
    printf '%s\n' "${_NAOKO_ENGINES_FLAT}"
    return 0
  fi
  if [[ -n "${_NAOKO_CFG_ENGINES:-}" && ( "${src}" == "@ram" || "${src}" == "${NAOKO_CONFIG_ENGINES:-}" ) ]]; then
    printf '%s\n' "${_NAOKO_CFG_ENGINES}" | naoko_json_flatten -
    return $?
  fi
  naoko_json_flatten "${src}"
}

naoko_http_prime_runtime() {
  local src="${1:-@ram}"
  if [[ -n "${_NAOKO_CFG_ENGINES:-}" && ( "${src}" == "@ram" || "${src}" == "${NAOKO_CONFIG_ENGINES:-}" ) ]]; then
    _NAOKO_ENGINES_FLAT="$(printf '%s\n' "${_NAOKO_CFG_ENGINES}" | naoko_json_flatten -)" || return 1
    _NAOKO_HTTP_ENG_SRC="@ram"
  else
    [[ -n "${src}" && -f "${src}" ]] || return 1
    _NAOKO_ENGINES_FLAT="$(naoko_json_flatten "${src}")" || return 1
    _NAOKO_HTTP_ENG_SRC="${src}"
  fi
  _NAOKO_HTTP_ENG_HOSTS="$(naoko_http_load_allowed_hosts_flat "${_NAOKO_ENGINES_FLAT}")" || return 1
  local ecols="id,kind,enabled_by_default,priority,method,host,url_template,"
  ecols="${ecols}accept_header,content_type,auth_mode,auth_env,auth_header,auth_prefix,"
  ecols="${ecols}model_env,default_model,prompt_template_id,connect_timeout_s,max_time_s,"
  ecols="${ecols}max_bytes,max_retries,max_pages,per_page,response_extract_path,"
  ecols="${ecols}allow_custom_ua,allow_custom_cookies"
  _NAOKO_HTTP_ENG_TBL="$(printf '%s\n' "${_NAOKO_ENGINES_FLAT}" \
    | naoko_json_table_flat ".engines" "${ecols}")" || return 1
  naoko_http_curl_supports_flag "--proto" || true
  return 0
}
naoko_http_default_ua() {
  local flat=""
  flat="$(naoko_http_get_engines_flat "${1:-}" 2>/dev/null)" || true
  naoko_http_default_ua_flat "${flat}"
}

naoko_http_load_allowed_hosts_flat() {
  printf '%s\n' "${1:-}" | LC_ALL=C awk -F '\t' '
    $1 ~ /^\.security_policy\.allowed_hosts\[[0-9]+\]$/ && $2 == "string" {
      print tolower($3)
    }'
}

naoko_http_load_allowed_hosts() {
  local flat=""
  flat="$(naoko_http_get_engines_flat "${1:-}")" || return 1
  naoko_http_load_allowed_hosts_flat "${flat}"
}

naoko_http_load_engine_row_flat() {
  local flat="${1:-}" engine_id="${2:-}" tbl=""
  [[ -n "${engine_id}" ]] || return 1
  local ecols="id,kind,enabled_by_default,priority,method,host,url_template,"
  ecols="${ecols}accept_header,content_type,auth_mode,auth_env,auth_header,auth_prefix,"
  ecols="${ecols}model_env,default_model,prompt_template_id,connect_timeout_s,max_time_s,"
  ecols="${ecols}max_bytes,max_retries,max_pages,per_page,response_extract_path,"
  ecols="${ecols}allow_custom_ua,allow_custom_cookies"
  tbl="$(printf '%s\n' "${flat}" | naoko_json_table_flat ".engines" "${ecols}")" || return 1
  printf '%s\n' "${tbl}" | _NH_ID="${engine_id}" LC_ALL=C awk -F '\t' '
    BEGIN { t = ENVIRON["_NH_ID"]; found = 0 }
    !found && $1 == t { print $0; found = 1 }
    END { if (!found) exit 1 }'
}

naoko_http_load_engine_row() {
  local src="${1:-@ram}" eng_id="${2:-}" flat=""
  if [[ -n "${_NAOKO_HTTP_ENG_TBL}" && ( "${src}" == "@ram" || "${src}" == "${_NAOKO_HTTP_ENG_SRC}" || "${src}" == "${NAOKO_CONFIG_ENGINES:-}" ) ]]; then
    printf '%s\n' "${_NAOKO_HTTP_ENG_TBL}" | _NH_ID="${eng_id}" LC_ALL=C awk -F '\t' '
      BEGIN { t = ENVIRON["_NH_ID"]; found = 0 }
      !found && $1 == t { print $0; found = 1 }
      END { if (!found) exit 1 }'
    return $?
  fi
  flat="$(naoko_http_get_engines_flat "${src}")" || return 1
  naoko_http_load_engine_row_flat "${flat}" "${2:-}"
}
naoko_http_resolve_auth_line() {
  local auth_mode="${1:-none}"
  local auth_env="${2:-}"
  local auth_header="${3:-}"
  local auth_prefix="${4:-}"
  [[ "${auth_mode}" != "none" ]] || return 0
  naoko_http_is_env_ident "${auth_env}" || { printf 'ERR\tEINVAL\tinvalid_auth_env_identifier\n' >&2; return 1; }
  case "${auth_header}" in
    ''|*[!A-Za-z0-9_-]*) printf 'ERR\tEINVAL\tinvalid_auth_header_name\n' >&2; return 1 ;;
  esac
  local secret="${!auth_env:-}"
  if [[ -z "${secret}" ]]; then
    [[ "${auth_mode}" == "required_header" ]] && return "${NAOKO_HTTP_SKIP_NO_AUTH}"
    return 0
  fi
  case "${secret}" in
    *[[:cntrl:]]*) printf 'ERR\tES1\tsecret_env_contains_control_bytes:%s\n' "${auth_env}" >&2; return 1 ;;
  esac
  printf 'header = %s\n' "$(naoko_session_curl_quote "${auth_header}: ${auth_prefix}${secret}")"
}

naoko_http_sleep_backoff_ms() {
  local attempt="${1:-1}"
  local base_ms="${2:-600}"
  local max_ms="${3:-5000}"
  local jit=$(( (${RANDOM:-0} + ${_NAOKO_HTTP_UI_TID:-0} * 197 + attempt * 137) % 450 ))
  local delay_ms=$((base_ms * (1 << (attempt - 1)) + jit))
  [[ "${delay_ms}" -le "${max_ms}" ]] || delay_ms="${max_ms}"
  [[ "${NAOKO_HTTP_FAST_TEST:-0}" != "1" ]] || return 0
  local sec_str=""
  sec_str="$(LC_ALL=C awk -v ms="${delay_ms}" 'BEGIN { printf "%.2f", (ms + 0.0) / 1000.0 }')"
  sleep "${sec_str}" 2>/dev/null || sleep 1
}

_NAOKO_HTTP_CURL_CAPS_BIN=""
_NAOKO_HTTP_CURL_CAPS_TXT=""
naoko_http_curl_supports_flag() {
  local flag_name="${1:-}" curl_bin="${NAOKO_CURL_BIN:-curl}"
  if [[ "${_NAOKO_HTTP_CURL_CAPS_BIN}" != "${curl_bin}" ]]; then
    _NAOKO_HTTP_CURL_CAPS_BIN="${curl_bin}"
    _NAOKO_HTTP_CURL_CAPS_TXT="$("${curl_bin}" --help all 2>/dev/null || "${curl_bin}" --help 2>/dev/null || true)"
  fi
  case "${_NAOKO_HTTP_CURL_CAPS_TXT}" in
    *"${flag_name}"*) return 0 ;;
    *) return 1 ;;
  esac
}

naoko_http_build_cfg_stdin() {
  local method="${1:-GET}" url="${2:-}" accept_hdr="${3:-}" content_type="${4:-}"
  local sess_cfg="${5:-}" auth_line="${6:-}" post_arg="${7:-}"
  printf 'url = %s\nrequest = %s\n' "$(naoko_session_curl_quote "${url}")" "$(naoko_session_curl_quote "${method}")"
  [[ -n "${accept_hdr}" ]]   && printf 'header = %s\n' "$(naoko_session_curl_quote "Accept: ${accept_hdr}")"
  [[ -n "${content_type}" ]] && printf 'header = %s\n' "$(naoko_session_curl_quote "Content-Type: ${content_type}")"
  [[ -n "${sess_cfg}" ]]     && printf '%s\n' "${sess_cfg}"
  [[ -n "${auth_line}" ]]    && printf '%s\n' "${auth_line}"
  if [[ "${method}" == "POST" && -n "${post_arg}" ]]; then
    case "${post_arg}" in
      \{*|\[*) printf 'data-binary = %s\n' "$(naoko_session_curl_quote "${post_arg}")" ;;
      *)
        [[ -f "${post_arg}" && -r "${post_arg}" ]] || { printf 'ERR\tENOENT\tmissing_post_file\n' >&2; return 1; }
        printf 'data-binary = %s\n' "$(naoko_session_curl_quote "@${post_arg}")" ;;
    esac
  fi
  return 0
}

readonly _NAOKO_HTTP_AWK_STREAM_GUARD='
BEGIN {
  for (i = 1; i <= 255; i++) { m[sprintf("%02x", i)] = sprintf("%c", i) }
  m["00"] = sprintf("%c", 1); err = 0; tot = 0; tail_b = ""
}
{
  h = tolower($0); gsub(/[[:space:]]/, "", h); nb = (length(h) - (length(h) % 2)) / 2; tot += nb
  if (tot > (cap + 0) + 64) { err = 65; exit 65 }
  chunk = ""
  for (k = 1; k < length(h); k += 2) { chunk = chunk m[substr(h, k, 2)] }
  comb = tail_b chunk
  if (length(comb) > 64) {
    printf "%s", substr(comb, 1, length(comb) - 64)
    tail_b = substr(comb, length(comb) - 63)
  } else { tail_b = comb }
}
END {
  if (err != 0) { exit err }
  tr = "\n__NAOKO_HTTP_STATUS__:"; p = index(tail_b, tr)
  tr_len = (p > 0) ? (length(tail_b) - p + 1) : ((substr(tail_b, 1, 22) == "__NAOKO_HTTP_STATUS__:") ? length(tail_b) : 0)
  if ((tot - tr_len) > (cap + 0)) { exit 65 }
  printf "%s", tail_b
}
'

readonly _NAOKO_HTTP_AWK_CURL_PROG='
BEGIN {
  RS = "\r"; last_p = 8
  stg = ENVIRON["_NH_STG"]; gsub(/[[:cntrl:]|]/, " ", stg); stg = substr(stg, 1, 40)
}
{
  n = split($0, L, "\n")
  for (i = 1; i <= n; i++) {
    seg = L[i]
    if (match(seg, /[0-9]+(\.[0-9]+)?%/)) {
      vs = substr(seg, RSTART, RLENGTH - 1) + 0.0
      pct = 10 + ((vs * 78) - ((vs * 78) % 100)) / 100
      if (pct > 88) { pct = 88 }
      if (pct >= last_p + 2) { last_p = pct; printf "S|%d|%d|%s\n", tid, pct, stg; fflush() }
    } else if (index(seg, "#") > 0 && last_p < 82) {
      last_p += 6; if (last_p > 82) { last_p = 82 }
      printf "S|%d|%d|%s\n", tid, last_p, stg; fflush()
    }
  }
}
'

_NH_LAST_RAW=""
naoko_http_exec_once() {
  local curl_bin="$1" cfg_stdin="$2" max_b="$3" rc=0
  shift 3
  _NH_LAST_RAW=""
  if [[ "${_NAOKO_HTTP_UI_TID:-0}" -gt 0 && "${_NP_PIPE_ACTIVE:-0}" -eq 1 && "${_NAOKO_UI_TTY:-0}" -eq 1 ]] \
     && naoko_http_curl_supports_flag "--progress-bar"; then
    _NH_LAST_RAW="$(exec 5>&1; { printf '%s\n' "${cfg_stdin}" \
      | "${curl_bin}" --progress-bar "$@" --config - 2>&3 \
      | LC_ALL=C od -An -v -tx1 2>/dev/null \
      | LC_ALL=C awk -v cap="${max_b}" "${_NAOKO_HTTP_AWK_STREAM_GUARD}"; } 3>&1 >&5 \
      | _NH_STG="${_NAOKO_HTTP_UI_STAGE:-downloading}" LC_ALL=C awk \
        -v tid="${_NAOKO_HTTP_UI_TID}" "${_NAOKO_HTTP_AWK_CURL_PROG}" >&4)" || rc=$?
    return "${rc}"
  fi
  _NH_LAST_RAW="$(printf '%s\n' "${cfg_stdin}" | "${curl_bin}" --silent --show-error "$@" --config - 2>/dev/null \
    | LC_ALL=C od -An -v -tx1 2>/dev/null \
    | LC_ALL=C awk -v cap="${max_b}" "${_NAOKO_HTTP_AWK_STREAM_GUARD}")" || rc=$?
  return "${rc}"
}

naoko_http_send() {
  local method="${1:-GET}" url="${2:-}" host="${3:-}" allowed_nl="${4:-}"
  local accept_hdr="${5:-application/json}" content_type="${6:-}" auth_line="${7:-}"
  local sess_cfg="${8:-}" conn_to="${9:-6}" max_to="${10:-25}" max_b="${11:-2097152}"
  local max_ret="${12:-2}" post_arg="${13:-}" out_file="${14:--}"

  naoko_http_validate_url_and_host "${url}" "${host}" "${allowed_nl}" || return 1
  [[ -n "${out_file}" ]] || { printf 'ERR\tEINVAL\tmissing_http_out_file\n' >&2; return 1; }
  [[ "${max_b}" -le "${NAOKO_HTTP_HARD_MAX_BYTES}" ]] || max_b="${NAOKO_HTTP_HARD_MAX_BYTES}"
  [[ "${max_ret}" -le "${NAOKO_HTTP_HARD_MAX_RETRIES}" ]] || max_ret="${NAOKO_HTTP_HARD_MAX_RETRIES}"

  local pinned_ip="" cfg_stdin="" curl_bin="${NAOKO_CURL_BIN:-curl}"
  pinned_ip="$(naoko_http_resolve_and_pin_ip "${host}")" || return 1
  cfg_stdin="$(naoko_http_build_cfg_stdin "${method}" "${url}" "${accept_hdr}" "${content_type}" "${sess_cfg}" "${auth_line}" "${post_arg}")" || return 1

  local curl_args=( "--max-redirs" "0" "--connect-timeout" "${conn_to}" "--max-time" "${max_to}" "--max-filesize" "${max_b}" "-w" "\n__NAOKO_HTTP_STATUS__:%{http_code}" )
  naoko_http_curl_supports_flag "--proto" && curl_args=( "${curl_args[@]}" "--proto" "=https" )
  naoko_http_curl_supports_flag "--tlsv1.2" && curl_args=( "${curl_args[@]}" "--tlsv1.2" )
  naoko_http_curl_supports_flag "--compressed" && curl_args=( "${curl_args[@]}" "--compressed" )
  if [[ -n "${pinned_ip}" ]] && naoko_http_curl_supports_flag "--resolve"; then
    curl_args=( "${curl_args[@]}" "--resolve" "${host}:443:${pinned_ip}" )
  fi

  local attempt=0 max_attempts=$((max_ret + 1)) raw="" body="" http_code="" curl_rc=0 h1_args=()
  while [[ "${attempt}" -lt "${max_attempts}" ]]; do
    attempt=$((attempt + 1)); curl_rc=0; raw=""
    naoko_http_exec_once "${curl_bin}" "${cfg_stdin}" "${max_b}" ${h1_args[@]+"${h1_args[@]}"} "${curl_args[@]}" || curl_rc=$?
    raw="${_NH_LAST_RAW}"
    if [[ "${curl_rc}" -eq 65 || "${curl_rc}" -eq 63 ]]; then
      printf 'ERR\tES5\thttp_response_exceeded_%d_bytes\n' "${max_b}" >&2; return 1
    fi
    case "${raw}" in
      *$'\n__NAOKO_HTTP_STATUS__:'*)
        http_code="${raw##*$'\n'__NAOKO_HTTP_STATUS__:}"; body="${raw%$'\n'__NAOKO_HTTP_STATUS__:*}" ;;
      __NAOKO_HTTP_STATUS__:*) http_code="${raw#__NAOKO_HTTP_STATUS__:}"; body="" ;;
      *) http_code="000"; body="" ;;
    esac
    case "${http_code}" in
      200|201|202|204)
        if [[ "${curl_rc}" -eq 0 ]]; then
          if [[ "${out_file}" == "-" ]]; then [[ -z "${body}" ]] || printf '%s' "${body}"; else printf '%s' "${body}" > "${out_file}"; fi
          return 0
        fi ;;
      404) [[ "${curl_rc}" -eq 0 ]] && return "${NAOKO_HTTP_NOT_FOUND}"; break ;;
      429)
        if [[ "${attempt}" -lt "${max_attempts}" ]]; then naoko_http_sleep_backoff_ms "${attempt}" 1250 8500; continue; fi ;;
      500|502|503|504|"000"|"")
        if [[ "${curl_rc}" -eq 127 ]]; then break; fi
        if [[ "${curl_rc}" -ne 0 ]] && naoko_http_curl_supports_flag "--http1.1"; then h1_args=( "--http1.1" ); fi
        if [[ "${attempt}" -lt "${max_attempts}" ]]; then naoko_http_sleep_backoff_ms "${attempt}" 700 6000; continue; fi ;;
      *) printf 'ERR\tEHTTP\tengine_host_%s_http_%s\n' "${host}" "${http_code}" >&2; return 1 ;;
    esac
  done
  printf 'ERR\tEHTTP\ttransport_failed_host_%s_code_%s_rc_%d\n' "${host}" "${http_code:-000}" "${curl_rc}" >&2
  return 1
}

naoko_http_execute_engine() {
  local engines_json="${1:-@ram}" engine_id="${2:-}" out_file="${3:--}" query_str="${4:-}"
  local target_id="${5:-}" author_id="${6:-}" orcid_id="${7:-}" page="${8:-1}"
  local post_body_arg="${9:-}" argv_ua="${10:-}" argv_cookie="${11:-}" vault_dir="${12:-}"

  naoko_http_require_deps || return 1
  local flat_eng="" erow="" allowed_nl="" def_ua=""
  flat_eng="$(naoko_http_get_engines_flat "${engines_json}")" || return 1
  erow="$(naoko_http_load_engine_row "${engines_json}" "${engine_id}")" || {
    printf 'ERR\tENOENT\tunknown_engine_id:%s\n' "${engine_id}" >&2; return 1
  }
  if [[ -n "${_NAOKO_HTTP_ENG_HOSTS}" && ( "${engines_json}" == "@ram" || "${engines_json}" == "${_NAOKO_HTTP_ENG_SRC}" || "${engines_json}" == "${NAOKO_CONFIG_ENGINES:-}" ) ]]; then
    allowed_nl="${_NAOKO_HTTP_ENG_HOSTS}"
  else
    allowed_nl="$(naoko_http_load_allowed_hosts_flat "${flat_eng}")" || return 1
  fi
  def_ua="$(naoko_http_default_ua_flat "${flat_eng}")" || return 1

  naoko_core_tsv_split "${erow}"
  local method="${_NK_COLS[5]:-}" host="${_NK_COLS[6]:-}" utmpl="${_NK_COLS[7]:-}"
  local acc="${_NK_COLS[8]:-}" ctype="${_NK_COLS[9]:-}" amode="${_NK_COLS[10]:-}"
  local aenv="${_NK_COLS[11]:-}" ahdr="${_NK_COLS[12]:-}" apfx="${_NK_COLS[13]:-}"
  local menv="${_NK_COLS[14]:-}" dmod="${_NK_COLS[15]:-}" cto="${_NK_COLS[17]:-}"
  local mto="${_NK_COLS[18]:-}" maxb="${_NK_COLS[19]:-}" mret="${_NK_COLS[20]:-}"
  local ppage="${_NK_COLS[22]:-}" al_ua="${_NK_COLS[24]:-}" al_ck="${_NK_COLS[25]:-}"

  local auth_line="" auth_rc=0 model_val="${dmod}"
  auth_line="$(naoko_http_resolve_auth_line "${amode}" "${aenv}" "${ahdr}" "${apfx}")" || auth_rc=$?
  [[ "${auth_rc}" -eq 0 ]] || return "${auth_rc}"
  if naoko_http_is_env_ident "${menv}" && [[ -n "${!menv:-}" ]]; then
    model_val="${!menv}"
  fi
  local sort_by="${13:-cited_by_count:desc}" live_jar="${14:-}" offset=$(( (page - 1) * ppage )) full_url="" sess_cfg=""
  full_url="$(naoko_http_expand_url "${utmpl}" "${query_str}" "${target_id}" "${author_id}" "${orcid_id}" "${model_val}" "${ppage}" "${page}" "${offset}" "${sort_by}")" || return 1
  sess_cfg="$(naoko_session_build_curl_config "${def_ua}" "${al_ua}" "${al_ck}" "${host}" "${argv_ua}" "${argv_cookie}" "${vault_dir}" 0 "${live_jar}" "${_NK_LIVE_BROWSER_UA:-}")" || return 1

  naoko_http_send "${method}" "${full_url}" "${host}" "${allowed_nl}" "${acc}" "${ctype}" \
    "${auth_line}" "${sess_cfg}" "${cto}" "${mto}" "${maxb}" "${mret}" "${post_body_arg}" "${out_file}"
}

naoko_http_parse_html_snippets() {
  local mode="${1:-html:ddg_results}"
  local html_file="${2:--}"
  local author_surname="${3:-}"
  if [[ "${html_file}" != "-" ]]; then
    [[ -f "${html_file}" && -r "${html_file}" ]] || {
      printf 'ERR\tENOENT\tmissing_html_file\n' >&2
      return 1
    }
    naoko_http_parse_html_snippets "${mode}" "-" "${author_surname}" < "${html_file}"
    return $?
  fi
  LC_ALL=C od -An -v -tx1 2>/dev/null | LC_ALL=C awk '
    BEGIN { for (i = 1; i <= 255; i++) m[sprintf("%02x", i)] = sprintf("%c", i) }
    {
      h = tolower($0); gsub(/[[:space:]]/, "", h); tot += length(h)
      if (tot > 2097152) exit 0
      for (k = 1; k < length(h); k += 2) {
        x = substr(h, k, 2)
        if (x != "00" && (x in m)) {
          out = out m[x]
          if (length(out) >= 4096) { printf "%s", out; out = "" }
        }
      }
    }
    END { if (out != "") printf "%s", out }' \
    | _NH_MODE="${mode}" _NH_SURNAME="${author_surname}" LC_ALL=C awk "${_NAOKO_HTTP_AWK_HTML}"
}
