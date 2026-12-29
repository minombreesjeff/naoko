#!/usr/bin/env bash
# src/lib/math.sh - Pure Bash 3.2 + POSIX awk numerical & statistical kernel for naoko
# Keep only function and readonly constant definitions here (zero top-level execution).

[[ -n "${_NAOKO_MATH_SH_LOADED:-}" ]] && return 0
readonly _NAOKO_MATH_SH_LOADED=1

readonly NAOKO_MATH_PI="3.14159265358979323846"
readonly NAOKO_MATH_MAX_BISECT_ITERS=80
readonly NAOKO_MATH_MAX_NR_ITERS=12
readonly NAOKO_MATH_MAX_STREAM_ROWS=100000
readonly NAOKO_MATH_MAX_RNG_TRIES=256

# Portable POSIX awk numerical library (BSD bwk/nawk, Debian mawk, GNU gawk).
# Uses L'Ecuyer (1988) combined MLCG in exact 53-bit IEEE-754 double arithmetic (zero bitwise ops).
readonly _NAOKO_MATH_AWK_KERNEL='
function _nm_abs(x) { return (x < 0.0) ? -x : x }
function _nm_min(a, b) { return (a < b) ? a : b }
function _nm_max(a, b) { return (a > b) ? a : b }
function _nm_clamp(x, lo, hi) { return (x < lo) ? lo : ((x > hi) ? hi : x) }

function _nm_erf(x,    sign, ax, t, y) {
  sign = (x < 0.0) ? -1.0 : 1.0
  ax = _nm_abs(x)
  if (ax > 26.0) { return sign }
  t = 1.0 / (1.0 + 0.3275911 * ax)
  y = 1.0 - (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * exp(-ax * ax)
  return sign * y
}

function _nm_erfc(x,    neg, ax, t, y) {
  neg = (x < 0.0) ? 1 : 0
  ax = neg ? -x : x
  if (ax > 26.0) { return neg ? 2.0 : 0.0 }
  t = 1.0 / (1.0 + 0.3275911 * ax)
  y = (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * exp(-ax * ax)
  return neg ? (2.0 - y) : y
}

function _nm_norm_pdf(z) {
  if (_nm_abs(z) > 38.0) { return 0.0 }
  return 0.39894228040143267794 * exp(-0.5 * z * z)
}

function _nm_norm_cdf(z) {
  if (z < -38.0) { return 0.0 }
  if (z > 38.0)  { return 1.0 }
  return 0.5 * _nm_erfc(-z / 1.41421356237309504880)
}

function _nm_norm_ccdf(z) {
  if (z < -38.0) { return 1.0 }
  if (z > 38.0)  { return 0.0 }
  return 0.5 * _nm_erfc(z / 1.41421356237309504880)
}

function _nm_norm_ppf(p,    q, r, x, e, u) {
  if (p <= 0.0 || p >= 1.0) { return 0.0 }
  if (p < 0.02425) {
    q = sqrt(-2.0 * log(p))
    x = (((((-7.784894002430293e-03 * q - 3.223964580411365e-01) * q - 2.400758277161838e+00) * q - 2.549732539343734e+00) * q + 4.374664141464968e+00) * q + 2.938163982698783e+00) / ((((7.784695709041462e-03 * q + 3.224671290700398e-01) * q + 2.445134137142996e+00) * q + 3.754408661907416e+00) * q + 1.0)
  } else if (p <= 0.97575) {
    q = p - 0.5
    r = q * q
    x = (((((-3.969683028665376e+01 * r + 2.209460984245205e+02) * r - 2.759285104469687e+02) * r + 1.383577518672690e+02) * r - 3.066479806614716e+01) * r + 2.506628277459239e+00) * q / (((((-5.447609879822406e+01 * r + 1.615858368580409e+02) * r - 1.556989798598866e+02) * r + 6.680131188771972e+01) * r - 1.328068155288572e+01) * r + 1.0)
  } else {
    q = sqrt(-2.0 * log(1.0 - p))
    x = -(((((-7.784894002430293e-03 * q - 3.223964580411365e-01) * q - 2.400758277161838e+00) * q - 2.549732539343734e+00) * q + 4.374664141464968e+00) * q + 2.938163982698783e+00) / ((((7.784695709041462e-03 * q + 3.224671290700398e-01) * q + 2.445134137142996e+00) * q + 3.754408661907416e+00) * q + 1.0)
  }
  e = _nm_norm_cdf(x) - p
  u = e * 2.50662827463100050242 * exp(0.5 * x * x)
  x = x - u / (1.0 + 0.5 * x * u)
  return x
}

function _nm_lgamma_core(z,    x, tmp, ser) {
  x = z - 1.0
  tmp = x + 7.5
  tmp = (x + 0.5) * log(tmp) - tmp
  ser = 0.99999999999980993 + 676.5203681218851 / (x + 1.0) - 1259.1392167224028 / (x + 2.0) + 771.32342877765313 / (x + 3.0) - 176.61502916214059 / (x + 4.0) + 12.507343278686905 / (x + 5.0) - 0.13857109526572012 / (x + 6.0) + 9.9843695780195716e-6 / (x + 7.0) + 1.5056327351493116e-7 / (x + 8.0)
  return tmp + log(2.50662827463100050242 * ser)
}

function _nm_lgamma(z,    s) {
  if (z <= 0.0) { return 0.0 }
  if (z < 0.5) {
    s = sin(3.14159265358979323846 * z)
    if (s <= 0.0) { return 0.0 }
    return log(3.14159265358979323846 / s) - _nm_lgamma_core(1.0 - z)
  }
  return _nm_lgamma_core(z)
}

function _nm_aging_mult(age_yr, mu_t, sig_t,    denom) {
  if (age_yr <= 0.05) { return 0.005 }
  if (sig_t <= 0.0) { sig_t = 0.85 }
  denom = _nm_norm_cdf((log(10.0) - mu_t) / sig_t)
  if (denom <= 1e-12) { denom = 1.0 }
  return _nm_norm_cdf((log(age_yr) - mu_t) / sig_t) / denom
}

function _nm_sinatra_h(n_papers, mu_lnc10, sig_p, max_iters,    ln_n, zhi, g0, zlo, z, iter, cc, lnc, mills, z2, s, gz, gp, zn, dz, h) {
  if (n_papers <= 0.0) { return 0.0 }
  if (sig_p <= 0.0) { sig_p = 0.90 }
  if (max_iters <= 0 || max_iters > 24) { max_iters = 12 }
  ln_n = log(n_papers); zhi = (ln_n - mu_lnc10) / sig_p
  if (zhi <= -38.0) { return n_papers }
  g0 = ln_n - 0.69314718055994530942 - mu_lnc10
  if (g0 >= 0.0) {
    zlo = 0.0; z = -sig_p + sqrt(sig_p * sig_p + 2.0 * g0)
    if (z <= zlo || z >= zhi) { z = 0.5 * zhi }
  } else {
    zlo = g0 / sig_p; zhi = 0.0; z = (ln_n - 0.35 - mu_lnc10) / sig_p
    if (z <= zlo || z >= zhi) { z = 0.5 * zlo }
  }
  for (iter = 1; iter <= max_iters; iter++) {
    if (z > 25.0) {
      z2 = z * z; s = 1.0 - 1.0 / z2 + 3.0 / (z2 * z2) - 15.0 / (z2 * z2 * z2)
      lnc = -0.91893853320467274178 - 0.5 * z2 - log(z) + log(s); mills = z / s
    } else {
      cc = _nm_norm_ccdf(z); lnc = log(cc); mills = _nm_norm_pdf(z) / cc
    }
    gz = ln_n + lnc - mu_lnc10 - sig_p * z
    if (_nm_abs(gz) <= 1e-14) { break }
    if (gz > 0.0) { zlo = z } else { zhi = z }
    gp = -mills - sig_p; zn = z - gz / gp
    if (zn <= zlo || zn >= zhi) { zn = 0.5 * (zlo + zhi) }
    dz = zn - z; z = zn
    if (_nm_abs(dz) <= 1e-13) { break }
  }
  h = exp(mu_lnc10 + sig_p * z)
  return (h > n_papers) ? n_papers : h
}

function _nm_rng_init(s1, s2,    a1, a2) {
  a1 = (s1 < 0) ? -s1 : s1; a1 = a1 - (a1 % 1)
  _NM_S1 = ((s1 < 0) ? -(a1 % 2147483562) : (a1 % 2147483562))
  if (_NM_S1 <= 0) { _NM_S1 = _NM_S1 + 2147483562 }
  a2 = (s2 < 0) ? -s2 : s2; a2 = a2 - (a2 % 1)
  _NM_S2 = ((s2 < 0) ? -(a2 % 2147483398) : (a2 % 2147483398))
  if (_NM_S2 <= 0) { _NM_S2 = _NM_S2 + 2147483398 }
  _NM_HAS_SPARE = 0
  _NM_SPARE = 0.0
}

function _nm_rng_u01(    k1, k2, z) {
  k1 = (_NM_S1 - (_NM_S1 % 53668)) / 53668
  _NM_S1 = 40014 * (_NM_S1 - k1 * 53668) - k1 * 12211
  if (_NM_S1 < 0) { _NM_S1 = _NM_S1 + 2147483563 }
  k2 = (_NM_S2 - (_NM_S2 % 52774)) / 52774
  _NM_S2 = 40692 * (_NM_S2 - k2 * 52774) - k2 * 3791
  if (_NM_S2 < 0) { _NM_S2 = _NM_S2 + 2147483399 }
  z = _NM_S1 - _NM_S2
  if (z < 1) { z = z + 2147483562 }
  return z * 4.6566130573917691e-10
}

function _nm_rng_norm(    u1, u2, r, theta) {
  if (_NM_HAS_SPARE == 1) {
    _NM_HAS_SPARE = 0
    return _NM_SPARE
  }
  u1 = _nm_rng_u01()
  if (u1 < 1e-15) { u1 = 1e-15 }
  u2 = _nm_rng_u01()
  r = sqrt(-2.0 * log(u1))
  theta = 6.28318530717958647692 * u2
  _NM_SPARE = r * sin(theta)
  _NM_HAS_SPARE = 1
  return r * cos(theta)
}

function _nm_rng_gamma_pre(d, c,    tries, x, v, u, g_val) {
  g_val = d + (1.0 / 3.0)
  for (tries = 1; tries <= 256; tries++) {
    x = _nm_rng_norm(); v = 1.0 + c * x
    if (v > 0.0) {
      v = v * v * v; u = _nm_rng_u01()
      if (u < 1.0 - 0.0331 * (x * x) * (x * x)) { g_val = d * v; break }
      if (log(u) < 0.5 * x * x + d * (1.0 - v + log(v))) { g_val = d * v; break }
    }
  }
  return g_val
}

function _nm_rng_gamma(alpha, scale,    boost, a_eff, d, c, u) {
  if (alpha <= 0.0 || scale <= 0.0) { return 0.0 }
  boost = 1.0; a_eff = alpha
  if (a_eff < 1.0) {
    u = _nm_rng_u01(); if (u < 1e-15) { u = 1e-15 }
    boost = exp(log(u) / a_eff); a_eff = a_eff + 1.0
  }
  d = a_eff - (1.0 / 3.0); c = 1.0 / sqrt(9.0 * d)
  return _nm_rng_gamma_pre(d, c) * boost * scale
}

function _nm_rng_poisson(lam,    lim, k, p, z_val) {
  if (lam <= 0.0) { return 0 }
  if (lam < 30.0) {
    lim = exp(-lam)
    k = 0
    p = 1.0
    while (k < 256) {
      k = k + 1
      p = p * _nm_rng_u01()
      if (p <= lim) { return k - 1 }
    }
    z_val = lam + 0.5
    return z_val - (z_val % 1)
  }
  z_val = lam + sqrt(lam) * _nm_rng_norm() + 0.5
  return (z_val < 1.0) ? 0 : (z_val - (z_val % 1))
}

function _nm_shellsort(arr, n,    gi, gap, i, j, tmp, G) {
  G[1] = 44842; G[2] = 19930; G[3] = 8858; G[4] = 3937; G[5] = 1750
  G[6] = 701; G[7] = 301; G[8] = 132; G[9] = 57; G[10] = 23
  G[11] = 10; G[12] = 4; G[13] = 1
  for (gi = 1; gi <= 13; gi++) {
    gap = G[gi]
    if (gap >= n) { continue }
    for (i = gap + 1; i <= n; i++) {
      tmp = arr[i]
      j = i
      while (j > gap && arr[j - gap] > tmp) {
        arr[j] = arr[j - gap]
        j = j - gap
      }
      arr[j] = tmp
    }
  }
}

function _nm_quantile(arr, n, p,    pos, idx, frac) {
  if (n <= 0) { return 0.0 }
  if (n == 1) { return arr[1] }
  pos = 1.0 + (n - 1.0) * _nm_clamp(p, 0.0, 1.0)
  idx = pos - (pos % 1)
  frac = pos - idx
  if (idx >= n) { return arr[n] }
  return arr[idx] + frac * (arr[idx + 1] - arr[idx])
}
'

naoko_math_awk_kernel() {
  printf '%s\n' "${_NAOKO_MATH_AWK_KERNEL}"
}

naoko_math_is_uint() {
  local val="${1:-}"
  case "${val}" in
    ''|*[!0-9]*) return 1 ;;
  esac
  [[ "${#val}" -le 15 ]] || return 1
  return 0
}

naoko_math_is_num() {
  local val="${1:-}"
  [[ -n "${val}" && "${#val}" -le 32 ]] || return 1
  case "${val}" in
    *[!0-9eE.+-]*) return 1 ;;
  esac
  LC_ALL=C awk -v v="${val}" 'BEGIN {
    if (v ~ /^[+-]?([0-9]+([.][0-9]*)?|[.][0-9]+)([eE][+-]?[0-9][0-9]?[0-9]?)?$/) {
      num = v + 0.0
      if (num == num && num < 1e300 && num > -1e300) { exit 0 }
    }
    exit 1
  }'
}

naoko_math_seed_pair_from_hex() {
  local hex="${1:-}"
  local salt="${2:-0}"
  [[ -n "${hex}" ]] || { printf 'ERR\tEDOM\tempty_hex_seed\n' >&2; return 1; }
  naoko_math_is_uint "${salt}" || { printf 'ERR\tEDOM\tinvalid_salt\n' >&2; return 1; }
  _NM_HEX="${hex}" LC_ALL=C awk -v s="${salt}" 'BEGIN {
    h = tolower(ENVIRON["_NM_HEX"])
    gsub(/[^0-9a-f]/, "", h)
    while (length(h) < 16) { h = h "9e3779b97f4a7c15" }
    s1 = 0; s2 = 0
    for (i = 1; i <= 8; i++) {
      c = index("0123456789abcdef", substr(h, i, 1)) - 1
      s1 = (s1 * 16 + c) % 2147483562
    }
    for (i = 9; i <= 16; i++) {
      c = index("0123456789abcdef", substr(h, i, 1)) - 1
      s2 = (s2 * 16 + c) % 2147483398
    }
    s1 = ((s1 + (s + 0) * 40014) % 2147483562) + 1
    s2 = ((s2 + (s + 0) * 40692) % 2147483398) + 1
    printf "%d\t%d\n", s1, s2
  }'
}

naoko_math_calc() {
  local op="${1:-}"
  local a="${2:-}"
  local b="${3:-0}"
  naoko_math_is_num "${a}" || { printf 'ERR\tEDOM\tinvalid_operand_a\n' >&2; return 1; }
  naoko_math_is_num "${b}" || { printf 'ERR\tEDOM\tinvalid_operand_b\n' >&2; return 1; }
  LC_ALL=C awk -v op="${op}" -v a="${a}" -v b="${b}" 'BEGIN {
    av = a + 0.0; bv = b + 0.0
    if (op == "add")      { printf "%.10f\n", av + bv }
    else if (op == "sub") { printf "%.10f\n", av - bv }
    else if (op == "mul") { printf "%.10f\n", av * bv }
    else if (op == "div") {
      if (bv == 0.0) { exit 2 }
      printf "%.10f\n", av / bv
    } else if (op == "ln") {
      if (av <= 0.0) { exit 2 }
      printf "%.10f\n", log(av)
    } else if (op == "exp") {
      if (av > 690.0) { exit 2 }
      printf "%.10f\n", exp(av)
    } else if (op == "sqrt") {
      if (av < 0.0) { exit 2 }
      printf "%.10f\n", sqrt(av)
    } else if (op == "pow") {
      if ((av < 0.0 && (bv % 1) != 0) || (av == 0.0 && bv <= 0.0)) { exit 2 }
      printf "%.10f\n", av ^ bv
    } else if (op == "min") {
      printf "%.10f\n", (av < bv) ? av : bv
    } else if (op == "max") {
      printf "%.10f\n", (av > bv) ? av : bv
    } else {
      exit 3
    }
  }' || { printf 'ERR\tEDOM\tmath_calc_failed:%s\n' "${op}" >&2; return 1; }
}

naoko_math_erf() {
  local x="${1:-}"
  naoko_math_is_num "${x}" || { printf 'ERR\tEDOM\tinvalid_x\n' >&2; return 1; }
  LC_ALL=C awk -v x="${x}" "${_NAOKO_MATH_AWK_KERNEL}"'
  BEGIN { printf "%.10f\t%.10f\n", _nm_erf(x + 0.0), _nm_erfc(x + 0.0) }'
}

naoko_math_norm_cdf() {
  local x="${1:-}"
  local mu="${2:-0.0}"
  local sigma="${3:-1.0}"
  naoko_math_is_num "${x}"     || { printf 'ERR\tEDOM\tinvalid_x\n' >&2; return 1; }
  naoko_math_is_num "${mu}"    || { printf 'ERR\tEDOM\tinvalid_mu\n' >&2; return 1; }
  naoko_math_is_num "${sigma}" || { printf 'ERR\tEDOM\tinvalid_sigma\n' >&2; return 1; }
  LC_ALL=C awk -v x="${x}" -v mu="${mu}" -v s="${sigma}" "${_NAOKO_MATH_AWK_KERNEL}"'
  BEGIN {
    if ((s + 0.0) <= 0.0) { exit 2 }
    z = ((x + 0.0) - (mu + 0.0)) / (s + 0.0)
    cdf = _nm_norm_cdf(z)
    printf "%.6f\t%.10f\t%.2f\n", z, cdf, cdf * 100.0
  }' || { printf 'ERR\tEDOM\tsigma_must_be_positive\n' >&2; return 1; }
}

naoko_math_norm_ppf() {
  local p="${1:-}"
  local mu="${2:-0.0}"
  local sigma="${3:-1.0}"
  naoko_math_is_num "${p}"     || { printf 'ERR\tEDOM\tinvalid_p\n' >&2; return 1; }
  naoko_math_is_num "${mu}"    || { printf 'ERR\tEDOM\tinvalid_mu\n' >&2; return 1; }
  naoko_math_is_num "${sigma}" || { printf 'ERR\tEDOM\tinvalid_sigma\n' >&2; return 1; }
  LC_ALL=C awk -v p="${p}" -v mu="${mu}" -v s="${sigma}" "${_NAOKO_MATH_AWK_KERNEL}"'
  BEGIN {
    pv = p + 0.0; sv = s + 0.0
    if (pv <= 0.0 || pv >= 1.0 || sv <= 0.0) { exit 2 }
    z = _nm_norm_ppf(pv)
    printf "%.10f\t%.10f\n", z, (mu + 0.0) + sv * z
  }' || { printf 'ERR\tEDOM\tppf_domain_violation\n' >&2; return 1; }
}

naoko_math_lgamma() {
  local z="${1:-}"
  naoko_math_is_num "${z}" || { printf 'ERR\tEDOM\tinvalid_z\n' >&2; return 1; }
  LC_ALL=C awk -v z="${z}" "${_NAOKO_MATH_AWK_KERNEL}"'
  BEGIN {
    if ((z + 0.0) <= 0.0) { exit 2 }
    printf "%.10f\n", _nm_lgamma(z + 0.0)
  }' || { printf 'ERR\tEDOM\tlgamma_requires_positive_z\n' >&2; return 1; }
}

naoko_math_aging_factor() {
  local age_yr="${1:-}"
  local mu_t="${2:-1.25}"
  local sig_t="${3:-0.85}"
  naoko_math_is_num "${age_yr}" || { printf 'ERR\tEDOM\tinvalid_age\n' >&2; return 1; }
  naoko_math_is_num "${mu_t}"   || { printf 'ERR\tEDOM\tinvalid_mu_t\n' >&2; return 1; }
  naoko_math_is_num "${sig_t}"  || { printf 'ERR\tEDOM\tinvalid_sig_t\n' >&2; return 1; }
  LC_ALL=C awk -v a="${age_yr}" -v m="${mu_t}" -v s="${sig_t}" "${_NAOKO_MATH_AWK_KERNEL}"'
  BEGIN {
    if ((s + 0.0) <= 0.0) { exit 2 }
    printf "%.8f\n", _nm_aging_mult(a + 0.0, m + 0.0, s + 0.0)
  }' || { printf 'ERR\tEDOM\taging_sigma_must_be_positive\n' >&2; return 1; }
}

naoko_math_solve_sinatra_h() {
  local n_papers="${1:-}"
  local mu_lnc10="${2:-}"
  local sig_p="${3:-0.90}"
  naoko_math_is_num "${n_papers}" || { printf 'ERR\tEDOM\tinvalid_n\n' >&2; return 1; }
  naoko_math_is_num "${mu_lnc10}" || { printf 'ERR\tEDOM\tinvalid_mu\n' >&2; return 1; }
  naoko_math_is_num "${sig_p}"    || { printf 'ERR\tEDOM\tinvalid_sig_p\n' >&2; return 1; }
  LC_ALL=C awk -v n="${n_papers}" -v m="${mu_lnc10}" -v s="${sig_p}" \
    -v iters="${NAOKO_MATH_MAX_BISECT_ITERS}" "${_NAOKO_MATH_AWK_KERNEL}"'
  BEGIN {
    if ((n + 0.0) < 0.0 || (s + 0.0) <= 0.0) { exit 2 }
    printf "%.6f\n", _nm_sinatra_h(n + 0.0, m + 0.0, s + 0.0, iters + 0)
  }' || { printf 'ERR\tEDOM\tsinatra_domain_violation\n' >&2; return 1; }
}

naoko_math_acuna_interpolate() {
  local n="${1:-}"
  local h0="${2:-}"
  local y0="${3:-}"
  local j="${4:-}"
  local q="${5:-0}"
  local horizon_t="${6:-10}"
  local kappa="${7:-1.0}"
  local arg=""
  for arg in "${n}" "${h0}" "${y0}" "${j}" "${q}" "${horizon_t}" "${kappa}"; do
    naoko_math_is_num "${arg}" || { printf 'ERR\tEDOM\tinvalid_acuna_arg\n' >&2; return 1; }
  done
  LC_ALL=C awk -v n="${n}" -v h="${h0}" -v y="${y0}" -v j="${j}" -v q="${q}" \
    -v t="${horizon_t}" -v k="${kappa}" '
  BEGIN {
    nv = n + 0.0; hv = h + 0.0; yv = y + 0.0; jv = j + 0.0
    qv = q + 0.0; tv = t + 0.0; kv = k + 0.0
    if (nv < 0.0 || hv < 0.0 || yv < 0.0 || jv < 0.0 || qv < 0.0 || tv < 0.0 || kv <= 0.0) { exit 2 }
    sn = sqrt(nv)
    h1  = 0.76 + 0.37 * sn + 0.97 * hv - 0.07 * yv + 0.02 * jv + 0.03 * qv
    h5  = 4.00 + 1.58 * sn + 0.86 * hv - 0.35 * yv + 0.06 * jv + 0.20 * qv
    h10 = 8.73 + 1.33 * sn + 0.48 * hv - 0.41 * yv + 0.52 * jv + 0.82 * qv
    if (h1 < hv)  { h1 = hv }
    if (h5 < h1)  { h5 = h1 }
    if (h10 < h5) { h10 = h5 }
    if (tv <= 0.0) {
      h_raw = hv
    } else if (tv <= 1.0) {
      w = log(1.0 + tv) / log(2.0)
      h_raw = hv + w * (h1 - hv)
    } else if (tv <= 5.0) {
      w = (log(1.0 + tv) - log(2.0)) / (log(6.0) - log(2.0))
      h_raw = h1 + w * (h5 - h1)
    } else if (tv <= 10.0) {
      w = (log(1.0 + tv) - log(6.0)) / (log(11.0) - log(6.0))
      h_raw = h5 + w * (h10 - h5)
    } else {
      slope_5_10 = (h10 - h5) / (sqrt(10.0) - sqrt(5.0))
      h_raw = h10 + slope_5_10 * (sqrt(tv) - sqrt(10.0))
    }
    h_tot = kv * h_raw
    if (h_tot < hv) { h_tot = hv }
    h_inc = hv + kv * (h_raw - hv)
    h_mid = 0.5 * (h_tot + h_inc)
    printf "%.4f\t%.4f\t%.4f\t%.4f\n", h_raw, h_tot, h_inc, h_mid
  }' || { printf 'ERR\tEDOM\tacuna_domain_violation\n' >&2; return 1; }
}

naoko_math_bayes_bivar_step() {
  local mu_prior="${1:-}"
  local sd_prior="${2:-}"
  local r_corr="${3:-}"
  local z_obs="${4:-}"
  local arg=""
  for arg in "${mu_prior}" "${sd_prior}" "${r_corr}" "${z_obs}"; do
    naoko_math_is_num "${arg}" || { printf 'ERR\tEDOM\tinvalid_bayes_arg\n' >&2; return 1; }
  done
  LC_ALL=C awk -v m="${mu_prior}" -v s="${sd_prior}" -v r="${r_corr}" -v z="${z_obs}" '
  BEGIN {
    mv = m + 0.0; sv = s + 0.0; rv = r + 0.0; zv = z + 0.0
    if (sv <= 0.0 || rv <= -1.0 || rv >= 1.0) { exit 2 }
    m_post = mv + rv * sv * zv
    s_post = sv * sqrt(1.0 - rv * rv)
    printf "%.4f\t%.4f\n", m_post, s_post
  }' || { printf 'ERR\tEDOM\tbayes_domain_violation\n' >&2; return 1; }
}

naoko_math_shannon_entropy() {
  LC_ALL=C awk -v max_rows="${NAOKO_MATH_MAX_STREAM_ROWS}" '
  BEGIN { err_code = 0 }
  NF > 0 {
    for (i = 1; i <= NF; i++) {
      if ($i !~ /^[0-9]+([.][0-9]+)?$/) { err_code = 2; exit 2 }
      v = $i + 0.0
      if (v > 0.0) {
        k++
        if (k > max_rows) { err_code = 3; exit 3 }
        counts[k] = v
        total += v
      }
    }
  }
  END {
    if (err_code != 0) { exit err_code }
    if (k <= 1 || total <= 0.0) {
      printf "0.000000\t0.000000\t%d\n", k + 0
      exit 0
    }
    h = 0.0
    for (i = 1; i <= k; i++) {
      p = counts[i] / total
      h -= p * log(p)
    }
    h_norm = h / log(k)
    printf "%.6f\t%.6f\t%d\n", h, h_norm, k
  }' || { printf 'ERR\tEDOM\tentropy_stream_invalid\n' >&2; return 1; }
}

naoko_math_stream_stats() {
  LC_ALL=C awk -v max_rows="${NAOKO_MATH_MAX_STREAM_ROWS}" "${_NAOKO_MATH_AWK_KERNEL}"'
  BEGIN { err_code = 0 }
  /^[[:space:]]*$/ { next }
  {
    if ($1 !~ /^[+-]?([0-9]+([.][0-9]*)?|[.][0-9]+)([eE][+-]?[0-9][0-9]?[0-9]?)?$/) { err_code = 2; exit 2 }
    n++
    if (n > max_rows) { err_code = 3; exit 3 }
    x = $1 + 0.0
    arr[n] = x
    delta = x - mean
    mean += delta / n
    m2 += delta * (x - mean)
  }
  END {
    if (err_code != 0) { exit err_code }
    if (n <= 0) { exit 4 }
    sd = (n > 1) ? sqrt(m2 / n) : 0.0
    _nm_shellsort(arr, n)
    printf "%d\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\n",
      n, mean, sd,
      _nm_quantile(arr, n, 0.025),
      _nm_quantile(arr, n, 0.10),
      _nm_quantile(arr, n, 0.25),
      _nm_quantile(arr, n, 0.50),
      _nm_quantile(arr, n, 0.75),
      _nm_quantile(arr, n, 0.90),
      _nm_quantile(arr, n, 0.975)
  }' || { printf 'ERR\tEDOM\tstream_stats_failed\n' >&2; return 1; }
}
