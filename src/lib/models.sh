#!/usr/bin/env bash
# src/lib/models.sh - Pure deterministic scientometric, homonym-chimera & psychometric models
# Keep only function and readonly constant definitions here (zero top-level execution).
#
# Canonical Input Schemas (7-bit ASCII / UTF-8 clean single-line TAB-separated records):
#   WORKS_TSV (9 cols):
#     1:work_id  2:pub_year  3:citations  4:work_type  5:venue_name
#     6:is_lead_author(0|1)  7:openalex_field_id(0|11..36)  8:topic_label  9:coauthors_pipe
#   CANDIDATE_META_TSV (17 cols):
#     1:candidate_id  2:full_name  3:orcid  4:affiliation  5:country_code
#     6:field_hint  7:national_sector  8:highest_degree  9:prof_doctorate  10:degree_honors
#     11:phd_year  12:board_cert  13:academic_rank  14:pi_grants_count  15:disambig_conf
#     16:current_year  17:seed_hex

[[ -n "${_NAOKO_MODELS_SH_LOADED:-}" ]] && return 0
readonly _NAOKO_MODELS_SH_LOADED=1

readonly NAOKO_MODEL_MAX_WORKS=10000
readonly NAOKO_MODEL_MAX_CANDIDATES=32
readonly NAOKO_MODEL_MAX_HORIZON=40
readonly NAOKO_MODEL_MAX_MC_RUNS=25000
readonly NAOKO_MODEL_CHIMERA_ENTROPY_MIN="0.52"
readonly NAOKO_MODEL_CHIMERA_SHARE_MIN="0.22"
readonly NAOKO_MODEL_CHIMERA_OVERLAP_MAX="0.06"

# Text normalization & super-domain classification helpers (math-kernel independent).
readonly _NAOKO_MODELS_AWK_TEXT='
function _nmod_norm_txt(s) {
  s = tolower(s)
  gsub(/[^a-z0-9]+/, " ", s)
  gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
  return s
}

function _nmod_is_peer_rev(wtype,    t) {
  t = tolower(wtype)
  if (t == "" || t ~ /article|review|letter|proceedings|conference|journal|paper|short[-_ ]survey|note|book|chapter|monograph/) {
    if (t !~ /thesis|dissertation|abstract|dataset|paratext|erratum|correction|retract|preprint|posted[-_ ]content|book[-_ ]review|peer[-_ ]review/) { return 1 }
  }
  return 0
}

function _nmod_venue_matches(vn, fl) {
  if (vn == "" || fl == "") { return 0 }
  if (fl ~ /^(nature|science|cell|chem|quantum|small|brain|blood|gut|diabetes|hepatology|radiology|leukemia|ecology|evolution|geology|optica|automatica|bernoulli|biometrika|geotechnique|immunity|circulation|gastroenterology|neuron|joule|biomaterials|macromolecules|bioinformatics|structure|anesthesiology|lancet)$/) {
    return (vn == fl) ? 1 : 0
  }
  return (index(" " vn " ", " " fl " ") > 0) ? 1 : 0
}

function _nmod_superdomain(asjc,    id) {
  id = asjc + 0
  if (id == 15 || id == 16 || id == 17 || id == 18 || id == 19 || id == 21 || id == 22 || id == 25 || id == 26 || id == 31) { return "STEM_PHYS_COMP" }
  if (id == 11 || id == 13 || id == 23 || id == 24 || id == 28 || id == 30) { return "STEM_BIO_LIFE" }
  if (id == 27 || id == 29 || id == 34 || id == 35 || id == 36) { return "CLINICAL_MED" }
  if (id == 12 || id == 14 || id == 20 || id == 32 || id == 33) { return "SOC_HUM" }
  return "UNCLASSIFIED"
}
'

# Citation rank-order solver for h-index, g-index, i10-index, and total citations (requires lib/math.sh).
readonly _NAOKO_MODELS_AWK_CITRANK='
function _nmod_calc_h_g_i10(cits_arr, cnt, out_m,    i, v, cv, k_hi, sum_hi, rank, h, g, cum, i10, tot, max_b, mh, disc, rp, ms, mg) {
  if (cnt <= 0) {
    out_m["h"] = 0; out_m["g"] = 0; out_m["i10"] = 0; out_m["sum"] = 0
    return
  }
  k_hi = 0; sum_hi = 0; i10 = 0; tot = 0; max_b = -1
  for (i = 1; i <= cnt; i++) {
    v = cits_arr[i] + 0
    v = (v < 1) ? 0 : (v - (v % 1))
    tot += v
    if (v >= 10) { i10++ }
    if (v >= cnt) { k_hi++; sum_hi += v }
    else { _NM_HIST[v]++; if (v > max_b) { max_b = v } }
  }
  rank = k_hi; h = k_hi; g = k_hi; cum = sum_hi
  for (v = max_b; v >= 0; v--) {
    cv = _NM_HIST[v] + 0
    if (cv <= 0) { continue }
    _NM_HIST[v] = 0
    if (v > rank) {
      mh = (cv < (v - rank)) ? cv : (v - rank)
      if (rank + mh > h) { h = rank + mh }
    }
    disc = v * v - 4.0 * rank * v + 4.0 * cum
    if (disc >= 0.0) {
      rp = 0.5 * ((v - 2.0 * rank) + sqrt(disc))
      if (rp >= 0.0) {
        ms = rp - (rp % 1)
        if (cum + (ms + 1) * v >= (rank + ms + 1) * (rank + ms + 1)) { ms++ }
        if (ms > 0 && cum + ms * v < (rank + ms) * (rank + ms)) { ms-- }
        if (ms >= 1) {
          mg = (cv < ms) ? cv : ms
          if (rank + mg > g) { g = rank + mg }
        }
      }
    }
    rank += cv; cum += cv * v
  }
  out_m["h"] = h; out_m["g"] = g; out_m["i10"] = i10; out_m["sum"] = tot
}
'

readonly _NAOKO_MODELS_AWK_RESOLVE_FIELD='
!in_works {
  if ($0 == "===NAOKO_FIELDS_END===") { in_works = 1; next }
  if ($0 ~ /^[[:space:]]*(#|$)/ || NF != 17) { next }
  idx++; f_row[idx] = $0; f_code[idx] = $1; f_asjc[idx] = $2 + 0
  f_kw[idx] = $16; f_ven[idx] = $17
  if ($1 == "default_general") { def_idx = idx }
  next
}
w_nr < max_w && NF >= 5 {
  w_nr++
  aid = $7 + 0
  if (aid >= 11 && aid <= 36) { asjc_cnt[aid]++ }
  blob = blob " | " _nmod_norm_txt($5) " | " _nmod_norm_txt($8)
}
END {
  hint = ENVIRON["_NM_HINT"]
  hc = tolower(hint); gsub(/^[[:space:]]+|[[:space:]]+$/, "", hc)
  if (hc != "" && hc != "unknown" && hc != "auto" && hc != "default_general") {
    for (i = 1; i <= idx; i++) {
      if (f_code[i] == hc) {
        print f_row[i]; exit 0
      }
    }
  }
  hint_asjc = 0
  if (match(hc, /^[0-9]+/)) {
    ha = substr(hc, RSTART, RLENGTH) + 0
    if (ha >= 11 && ha <= 36) { hint_asjc = ha }
  }
  dom_asjc = 0; dom_cnt = 0
  for (a in asjc_cnt) { if (asjc_cnt[a] > dom_cnt) { dom_cnt = asjc_cnt[a]; dom_asjc = a + 0 } }
  if (dom_asjc == 0 && hint_asjc > 0) { dom_asjc = hint_asjc }
  blob_h = (hc == "auto" || hc == "unknown" || hc == "default_general") ? "" : hint
  blob = " " _nmod_norm_txt(blob_h) " " blob " "
  best_i = (def_idx > 0) ? def_idx : 1; best_sc = 0.0
  for (i = 1; i <= idx; i++) {
    if (f_code[i] == "default_general") { continue }
    sc = (dom_asjc > 0 && f_asjc[i] == dom_asjc) ? 4.5 : 0.0
    nk = split(f_kw[i], kws, "|")
    for (k = 1; k <= nk; k++) {
      kw = _nmod_norm_txt(kws[k])
      if (kw != "" && index(blob, " " kw " ") > 0) { sc += (f_asjc[i] == 0 ? 3.2 : 2.0) }
    }
    nv = split(f_ven[i], vns, "|")
    for (v = 1; v <= nv; v++) {
      vn = _nmod_norm_txt(vns[v])
      if (vn != "" && vn !~ /^(nature|science|pnas|cell)$/ && index(blob, " " vn " ") > 0) {
        sc += (f_asjc[i] == 0 ? 3.8 : 2.5)
      }
    }
    if (sc > best_sc || (sc > 0.0 && sc == best_sc && f_asjc[i] == 0 && f_asjc[best_i] > 0)) { best_sc = sc; best_i = i }
  }
  print f_row[best_i]
}
'

readonly _NAOKO_MODELS_AWK_BASELINE='
BEGIN {
  split(ENVIRON["_NM_FROW"], F, "\t")
  ln_c0 = F[6] + 0.0; sig_p = F[7] + 0.0; ag_mu = F[8] + 0.0; ag_sig = F[9] + 0.0
  typ_rate = F[15] + 0.0; nf = split(F[17], fl_arr, "|")
  for (i = 1; i <= nf; i++) { fl_norm[i] = _nmod_norm_txt(fl_arr[i]) }
  split(ENVIRON["_NM_HT"], HT, ":")
  ht_tot = (HT[1] ~ /^[0-9]+$/) ? (HT[1] + 0) : 0
  ht_top = (HT[2] ~ /^[0-9]+$/) ? (HT[2] + 0) : 0
  c0_mean = exp(ln_c0 + 0.5 * sig_p * sig_p)
  alpha_g = 1.6; beta_g = alpha_g / _nm_max(0.5, c0_mean)
  min_yr = 99999; n_tot = 0; n_pr = 0; n_j = 0; q_str = 0; q_fld = 0; n_lead = 0; n_rec3 = 0
  eb_num = 2.5 * ln_c0; eb_den = 2.5
}
FNR <= max_w && NF >= 6 {
  yr = $2 + 0; c = $3 + 0; c = (c < 1) ? 0 : (c - (c % 1))
  if (yr < 1900 || yr > (cyr + 1)) { next }
  n_tot++; all_cits[n_tot] = c
  if (!_nmod_is_peer_rev($4)) { next }
  n_pr++; pr_cits[n_pr] = c
  if (yr < min_yr) { min_yr = yr }
  if (yr >= (cyr - 2)) { n_rec3++ }
  if (($6 + 0) == 1) { n_lead++ }
  vn = _nmod_norm_txt($5)
  if (vn != "" && !(vn in seen_j)) { seen_j[vn] = 1; n_j++ }
  if (vn ~ /^(nature|science|cell|pnas|proceedings of the national academy of sciences|nature neuroscience|neuron)$/) {
    q_str++
  }
  is_fl = 0
  for (i = 1; i <= nf; i++) {
    if (_nmod_venue_matches(vn, fl_norm[i])) { is_fl = 1; break }
  }
  if (is_fl) { q_fld++ }
  age = _nm_max(0.25, (cyr + 0.85) - yr)
  f_age = _nm_aging_mult(age, ag_mu, ag_sig)
  c10_post = (alpha_g + c) / (beta_g + f_age)
  var_log = 1.0 / (alpha_g + c + 0.5)
  ln_est = log(_nm_max(0.25, c10_post)) - 0.5 * _nm_min(sig_p * sig_p, var_log)
  w = _nm_min(1.0, f_age / 0.35)
  if (is_fl) { w = _nm_max(w, 0.35) }
  pr_ln[n_pr] = ln_est; pr_w[n_pr] = w; pr_top[n_pr] = (n_tot <= ht_top) ? 1 : 0
}
END {
  _nmod_calc_h_g_i10(all_cits, n_tot, M_ALL)
  _nmod_calc_h_g_i10(pr_cits, n_pr, M_PR)
  h_now = _nm_max(M_ALL["h"], M_PR["h"])
  g_now = _nm_max(M_ALL["g"], M_PR["g"])
  i10_now = _nm_max(M_ALL["i10"], M_PR["i10"])
  c_sum = M_ALL["sum"]
  pub_age = (n_pr > 0 && min_yr <= cyr) ? ((cyr + 0.5) - min_yr) : 0.5
  post_phd = (py >= 1940 && py <= cyr) ? ((cyr + 0.5) - py) : ((py > cyr && py <= 2100) ? 0.0 : -1.0)
  if (post_phd >= 0.0) {
    phd_span = _nm_max(0.5, (cyr + 2.0) - py)
    y_age = (n_pr > 0) ? _nm_max(post_phd, 0.65 * pub_age + 0.35 * phd_span) : _nm_max(0.5, post_phd)
  } else {
    y_age = pub_age
  }
  m_now = h_now / _nm_max(0.5, y_age)
  rec_vel = n_rec3 / _nm_min(3.0, _nm_max(1.0, y_age))
  w_ht = 1.0
  if (ht_tot > n_tot && ht_top > 0 && n_tot > ht_top) {
    w_ht = _nm_clamp((ht_tot - ht_top) / (n_tot - ht_top), 1.0, 3.5)
  }
  for (i = 1; i <= n_pr; i++) {
    wi = pr_w[i] * (pr_top[i] ? 1.0 : w_ht)
    eb_num += wi * pr_ln[i]; eb_den += wi
  }
  mu_eb = eb_num / eb_den
  q_val = exp(mu_eb - 0.92)
  n_pr_eff = (w_ht > 1.0 && n_tot > 0) ? (n_pr * _nm_min(3.5, ht_tot / n_tot)) : n_pr
  sin_h_now = _nm_sinatra_h(n_pr_eff, mu_eb, sig_p, 12)
  career_vel = n_pr_eff / _nm_max(1.0, y_age)
  proj_rate = (n_pr == 0) ? (0.5 * typ_rate) : (0.58 * rec_vel + 0.27 * career_vel + 0.15 * typ_rate)
  proj_rate = _nm_clamp(proj_rate, 0.35, 25.0)
  fl_share = (n_pr > 0) ? (q_fld / n_pr) : 0.0
  mu_fut = mu_eb + _nm_clamp(0.45 * fl_share, 0.0, 0.22)
  printf "%d\t%d\t%d\t%d\t%d\t%d\t%.2f\t%.2f\t%.4f\t%d\t%d\t%d\t%d\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\n",
    n_tot, n_pr, c_sum, h_now, g_now, i10_now, y_age, post_phd, m_now,
    n_j, q_str, q_fld, n_lead, rec_vel, mu_eb, q_val, sin_h_now, proj_rate, mu_fut
}
'

readonly _NAOKO_MODELS_AWK_PROJECT_MC='
BEGIN {
  _nm_rng_init(s1, s2)
  split(ENVIRON["_NM_FROW"], F, "\t"); split(ENVIRON["_NM_BROW"], B, "\t"); split(ENVIRON["_NM_AROW"], A, "\t")
  sig_p = F[7] + 0.0; ag_mu = F[8] + 0.0; ag_sig = F[9] + 0.0
  nf = split(F[17], fl_arr, "|"); for (i = 1; i <= nf; i++) { fl_norm[i] = _nmod_norm_txt(fl_arr[i]) }
  h0 = B[4] + 0.0; y0 = B[7] + 0.0; mu_eb = B[15] + 0.0; rate_mu = B[18] + 0.0; mu_fut = B[19] + 0.0
  rate_sd = _nm_max(0.45, 0.22 * rate_mu)
  alpha_g = 1.6; n_ex = 0
}
FNR <= max_w && NF >= 5 {
  yr = $2 + 0; c = $3 + 0; c = (c < 1) ? 0 : (c - (c % 1))
  if (yr < 1900 || yr > (cyr + 1)) { next }
  if (!_nmod_is_peer_rev($4) && c <= 0) { next }
  n_ex++; ex_c[n_ex] = c
  vn = _nmod_norm_txt($5); is_fl = 0
  for (i = 1; i <= nf; i++) { if (_nmod_venue_matches(vn, fl_norm[i])) { is_fl = 1; break } }
  ex_fl[n_ex] = is_fl
  ex_fnow[n_ex] = _nm_aging_mult(_nm_max(0.25, (cyr + 0.85) - yr), ag_mu, ag_sig)
  ex_ffut[n_ex] = _nm_aging_mult(_nm_max(0.25, (cyr + hor + 0.85) - yr), ag_mu, ag_sig)
}
END {
  m_pr0 = _nm_max(0.5, exp(mu_eb + 0.5 * sig_p * sig_p))
  m_pr1 = _nm_max(0.5, exp(mu_eb + 0.24 + 0.5 * sig_p * sig_p))
  fl_mult = exp(0.24)
  for (i = 1; i <= n_ex; i++) {
    ex_df[i] = _nm_max(0.0, ex_ffut[i] - ex_fnow[i])
    if (ex_fnow[i] >= 0.14) {
      ex_mat[i] = 1
      ex_gd[i] = (alpha_g + ex_c[i]) - (1.0 / 3.0)
      ex_gc[i] = 1.0 / sqrt(9.0 * ex_gd[i])
      ex_sc_df[i] = ex_df[i] / ((alpha_g / (ex_fl[i] ? m_pr1 : m_pr0)) + ex_fnow[i])
    } else {
      ex_mat[i] = 0
      ex_fl_df[i] = (ex_fl[i] ? fl_mult : 1.0) * ex_df[i]
    }
  }
  for (step = 1; step <= hor; step++) {
    step_ffut[step] = _nm_aging_mult(_nm_max(0.25, (hor - step) + 0.5), ag_mu, ag_sig)
    y_t = y0 + step
    step_decay[step] = (y_t > 32.0) ? exp(-(y_t - 32.0) / 18.0) : 1.0
  }
  u_tid = ui_tid + 0
  u_step = ((runs - (runs % 8)) / 8); if (u_step < 50) { u_step = 50 }
  for (r = 1; r <= runs; r++) {
    if (u_tid > 0 && (r % u_step) == 0 && r < runs) {
      u_pct = 45 + (((r * 38) - ((r * 38) % runs)) / runs)
      printf "S|%d|%d|MC: %d/%d\n", u_tid, u_pct, r, runs; fflush()
    }
    r_draw = _nm_max(0.20, rate_mu + rate_sd * _nm_rng_norm())
    mu_sim = mu_fut + 0.19 * _nm_rng_norm()
    q_sim = exp(mu_sim)
    cnt = 0
    for (i = 1; i <= n_ex; i++) {
      cnt++
      if (ex_mat[i]) {
        sim_c[cnt] = ex_c[i] + _nm_rng_poisson(_nm_rng_gamma_pre(ex_gd[i], ex_gc[i]) * ex_sc_df[i])
      } else {
        sim_c[cnt] = ex_c[i] + _nm_rng_poisson(q_sim * ex_fl_df[i] * exp(sig_p * _nm_rng_norm()))
      }
    }
    for (step = 1; step <= hor; step++) {
      n_new = _nm_rng_poisson(r_draw * step_decay[step])
      q_step = q_sim * step_ffut[step]
      for (p = 1; p <= n_new; p++) {
        cnt++
        sim_c[cnt] = _nm_rng_poisson(q_step * exp(sig_p * _nm_rng_norm()))
      }
    }
    _nmod_calc_h_g_i10(sim_c, cnt, M_SIM)
    if (M_SIM["h"] < h0) { M_SIM["h"] = h0 }
    arr_h[r] = M_SIM["h"]; arr_g[r] = M_SIM["g"]; arr_i10[r] = M_SIM["i10"]
    arr_c[r] = M_SIM["sum"]; arr_n[r] = cnt
    sum_h += arr_h[r]; sum_h2 += arr_h[r] * arr_h[r]
    sum_g += arr_g[r]; sum_i10 += arr_i10[r]; sum_c += arr_c[r]; sum_n += arr_n[r]
  }
  _nm_shellsort(arr_h, runs); _nm_shellsort(arr_g, runs); _nm_shellsort(arr_i10, runs)
  _nm_shellsort(arr_c, runs); _nm_shellsort(arr_n, runs)
  mc_hm = sum_h / runs
  mc_hsd = sqrt(_nm_max(0.25, (sum_h2 / runs) - mc_hm * mc_hm))
  ac_mid = A[4] + 0.0
  w_mc = (B[2] + 0 >= 3) ? 0.78 : 0.90
  con_hm = _nm_max(h0, w_mc * mc_hm + (1.0 - w_mc) * ac_mid)
  shift = con_hm - mc_hm
  con_sd = _nm_max(0.60, sqrt(mc_hsd * mc_hsd + 0.0375 * (ac_mid - mc_hm) * (ac_mid - mc_hm)))
  m_fut = con_hm / _nm_max(1.0, y0 + hor)
  if (u_tid > 0) { printf "P|" }
  printf "%.2f\t%.2f\t%.1f\t%.1f\t%.1f\t%.1f\t%.1f\t%.1f\t%.1f\t%.2f\t%.1f\t%.2f\t%.1f\t%.1f\t%.1f\t%.1f\t%.1f\t%.2f\t%.1f\t%.2f\t%.2f\t%.2f\t%.2f\t%.2f\t%.2f\t%.1f\t%.1f\t%.1f\t%.1f\t%.1f\t%.4f\n",
    mc_hm, mc_hsd,
    _nm_quantile(arr_h, runs, 0.025), _nm_quantile(arr_h, runs, 0.10),
    _nm_quantile(arr_h, runs, 0.25),  _nm_quantile(arr_h, runs, 0.50),
    _nm_quantile(arr_h, runs, 0.75),  _nm_quantile(arr_h, runs, 0.90),
    _nm_quantile(arr_h, runs, 0.975),
    sum_g / runs, _nm_quantile(arr_g, runs, 0.50),
    sum_i10 / runs, _nm_quantile(arr_i10, runs, 0.50),
    sum_c / runs, _nm_quantile(arr_c, runs, 0.50), _nm_quantile(arr_c, runs, 0.10), _nm_quantile(arr_c, runs, 0.90),
    sum_n / runs, _nm_quantile(arr_n, runs, 0.50),
    A[1] + 0, A[2] + 0, A[3] + 0, ac_mid,
    con_hm, con_sd,
    _nm_max(h0, _nm_quantile(arr_h, runs, 0.025) + shift),
    _nm_max(h0, _nm_quantile(arr_h, runs, 0.10) + shift),
    _nm_max(h0, _nm_quantile(arr_h, runs, 0.50) + shift),
    _nm_max(h0, _nm_quantile(arr_h, runs, 0.90) + shift),
    _nm_max(h0, _nm_quantile(arr_h, runs, 0.975) + shift),
    m_fut
}
'

naoko_model_require_math() {
  if [[ -z "${_NAOKO_MATH_SH_LOADED:-}" ]]; then
    printf 'ERR\tESTATE\tlib_math_sh_not_loaded\n' >&2
    return 1
  fi
  return 0
}

naoko_model_resolve_field() {
  local fields_tsv="${1:-@ram}" field_hint="${2:-}" works_tsv="${3:-}" use_ram_f=0 works_buf=""
  if [[ -n "${_NAOKO_CFG_FIELDS:-}" && ( "${fields_tsv}" == "@ram" || "${fields_tsv}" == "-" || "${fields_tsv}" == "${NAOKO_CONFIG_FIELDS:-}" ) ]]; then
    use_ram_f=1
  else
    [[ -f "${fields_tsv}" && -r "${fields_tsv}" ]] || { printf 'ERR\tENOENT\tmissing_fields_tsv\n' >&2; return 1; }
  fi
  [[ "${works_tsv}" != "-" ]] || works_buf="$(cat)"
  {
    if [[ "${use_ram_f}" -eq 1 ]]; then printf '%s\n' "${_NAOKO_CFG_FIELDS}"; else cat < "${fields_tsv}"; fi
    printf '===NAOKO_FIELDS_END===\n'
    if [[ "${works_tsv}" == "-" ]]; then
      [[ -z "${works_buf}" ]] || printf '%s\n' "${works_buf}"
    elif [[ -n "${works_tsv}" && -f "${works_tsv}" && -r "${works_tsv}" ]]; then
      cat < "${works_tsv}"
    fi
  } | _NM_HINT="${field_hint}" LC_ALL=C awk -F '\t' -v max_w="${NAOKO_MODEL_MAX_WORKS}" \
    "${_NAOKO_MODELS_AWK_TEXT}${_NAOKO_MODELS_AWK_RESOLVE_FIELD}"
}

naoko_model_detect_chimera() {
  local works_tsv="${1:--}"
  if [[ "${works_tsv}" != "-" ]]; then
    [[ -f "${works_tsv}" && -r "${works_tsv}" ]] || { printf 'ERR\tENOENT\tmissing_works_tsv\n' >&2; return 1; }
    naoko_model_detect_chimera "-" < "${works_tsv}"
    return $?
  fi
  LC_ALL=C awk -F '\t' -v max_w="${NAOKO_MODEL_MAX_WORKS}" \
    -v h_min="${NAOKO_MODEL_CHIMERA_ENTROPY_MIN}" \
    -v s_min="${NAOKO_MODEL_CHIMERA_SHARE_MIN}" \
    -v ov_max="${NAOKO_MODEL_CHIMERA_OVERLAP_MAX}" \
    "${_NAOKO_MODELS_AWK_TEXT}"'
  FNR <= max_w && NF >= 7 {
    sd = _nmod_superdomain($7)
    if (sd == "UNCLASSIFIED") { next }
    tot++; sd_cnt[sd]++
    nc = split($9, coa, "|")
    for (i = 1; i <= nc; i++) {
      c = _nmod_norm_txt(coa[i])
      if (c != "") { sd_coa[sd SUBSEP c] = 1; all_coa[c] = 1 }
    }
  }
  END {
    if (tot < 6) { printf "0\t0.0000\t1.0000\tNONE\tNONE\n"; exit 0 }
    d1 = "NONE"; c1 = 0; d2 = "NONE"; c2 = 0; ent = 0.0
    for (d in sd_cnt) {
      p = sd_cnt[d] / tot; ent -= p * log(p)
      if (sd_cnt[d] > c1) { d2 = d1; c2 = c1; d1 = d; c1 = sd_cnt[d] }
      else if (sd_cnt[d] > c2) { d2 = d; c2 = sd_cnt[d] }
    }
    is_bio_med = ((d1 == "STEM_BIO_LIFE" && d2 == "CLINICAL_MED") || (d1 == "CLINICAL_MED" && d2 == "STEM_BIO_LIFE"))
    if (d2 == "NONE" || is_bio_med || (c2 / tot) < (s_min + 0.0) || ent < (h_min + 0.0)) {
      printf "0\t%.4f\t1.0000\t%s\t%s\n", ent, d1, d2; exit 0
    }
    inter = 0; uni = 0
    for (c in all_coa) {
      in1 = ((d1 SUBSEP c) in sd_coa) ? 1 : 0
      in2 = ((d2 SUBSEP c) in sd_coa) ? 1 : 0
      if (in1 || in2) { uni++ }
      if (in1 && in2) { inter++ }
    }
    jacc = (uni > 0) ? (inter / uni) : 0.0
    printf "%d\t%.4f\t%.4f\t%s\t%s\n", (jacc <= (ov_max + 0.0) ? 1 : 0), ent, jacc, d1, d2
  }'
}

naoko_model_split_chimera() {
  local works_tsv="${1:--}" out_dir="${2:-}" prefix="${3:-persona}"
  if [[ "${works_tsv}" == "-" ]]; then
    local works_buf="" det="" flag="" d2=""
    works_buf="$(cat)"; [[ -n "${works_buf}" ]] || return 0
    det="$(printf '%s\n' "${works_buf}" | naoko_model_detect_chimera "-")" || return 1
    naoko_core_tsv_split "${det}"; flag="${_NK_COLS[1]:-}"; d2="${_NK_COLS[5]:-}"
    if [[ "${flag}" != "1" ]]; then
      printf '%s\n' "${works_buf}" | LC_ALL=C awk -v max_w="${NAOKO_MODEL_MAX_WORKS}" 'NR <= max_w && NF > 0 { print "1\t" $0 }'
      return 0
    fi
    printf '%s\n' "${works_buf}" | LC_ALL=C awk -F '\t' -v d2="${d2}" -v max_w="${NAOKO_MODEL_MAX_WORKS}" \
      "${_NAOKO_MODELS_AWK_TEXT}"'NR <= max_w && NF > 0 { print ((_nmod_superdomain($7) == d2) ? "2\t" : "1\t") $0 }'
    return 0
  fi
  [[ -f "${works_tsv}" && -d "${out_dir}" ]] || { printf 'ERR\tEINVAL\tinvalid_split_paths\n' >&2; return 1; }
  case "${prefix}" in ''|*[!a-zA-Z0-9_-]*) printf 'ERR\tEINVAL\tbad_prefix\n' >&2; return 1 ;; esac
  local det="" flag="" d2=""
  det="$(naoko_model_detect_chimera "${works_tsv}")" || return 1
  naoko_core_tsv_split "${det}"
  flag="${_NK_COLS[1]:-}"
  if [[ "${flag}" != "1" ]]; then
    cat < "${works_tsv}" > "${out_dir}/${prefix}_1.tsv"
    printf '%s\n' "${out_dir}/${prefix}_1.tsv"
    return 0
  fi
  d2="${_NK_COLS[5]:-}"
  LC_ALL=C awk -F '\t' -v d2="${d2}" \
    -v f1="${out_dir}/${prefix}_1.tsv" -v f2="${out_dir}/${prefix}_2.tsv" \
    -v max_w="${NAOKO_MODEL_MAX_WORKS}" "${_NAOKO_MODELS_AWK_TEXT}"'
  FNR <= max_w {
    if (_nmod_superdomain($7) == d2) { print $0 > f2 } else { print $0 > f1 }
  }
  END { close(f1); close(f2) }' < "${works_tsv}"
  printf '%s\n%s\n' "${out_dir}/${prefix}_1.tsv" "${out_dir}/${prefix}_2.tsv"
}

naoko_model_compute_baseline() {
  local works_tsv="${1:--}" field_row="${2:-}" current_yr="${3:-2026}" phd_yr="${4:--1}" ht_spec="${5:-0:0}"
  naoko_model_require_math || return 1
  [[ -n "${field_row}" && ( "${works_tsv}" == "-" || -f "${works_tsv}" ) ]] || {
    printf 'ERR\tEINVAL\tmissing_baseline_inputs\n' >&2; return 1
  }
  naoko_math_is_uint "${current_yr}" && naoko_math_is_num "${phd_yr}" || {
    printf 'ERR\tEDOM\tinvalid_year_bounds\n' >&2; return 1
  }
  if [[ "${works_tsv}" != "-" ]]; then
    naoko_model_compute_baseline "-" "${field_row}" "${current_yr}" "${phd_yr}" "${ht_spec}" < "${works_tsv}"
    return $?
  fi
  _NM_FROW="${field_row}" _NM_HT="${ht_spec}" LC_ALL=C awk -F '\t' -v cyr="${current_yr}" -v py="${phd_yr}" \
    -v max_w="${NAOKO_MODEL_MAX_WORKS}" \
    "$(naoko_math_awk_kernel)${_NAOKO_MODELS_AWK_TEXT}${_NAOKO_MODELS_AWK_CITRANK}${_NAOKO_MODELS_AWK_BASELINE}"
}

naoko_model_project_horizon() {
  local works_tsv="${1:--}" field_row="${2:-}" base_row="${3:-}" current_yr="${4:-2026}"
  local horizon_t="${5:-10}" mc_runs="${6:-3000}" seed_hex="${7:-9e3779b97f4a7c15f39cc0605cedc834}" ui_tid="${8:-0}"
  naoko_model_require_math || return 1
  [[ -n "${field_row}" && -n "${base_row}" && ( "${works_tsv}" == "-" || -f "${works_tsv}" ) ]] || {
    printf 'ERR\tEINVAL\tmissing_proj_inputs\n' >&2; return 1
  }
  if [[ "${works_tsv}" != "-" ]]; then
    naoko_model_project_horizon "-" "${field_row}" "${base_row}" "${current_yr}" "${horizon_t}" "${mc_runs}" "${seed_hex}" "${ui_tid}" < "${works_tsv}"
    return $?
  fi
  naoko_math_is_uint "${horizon_t}" && [[ "${horizon_t}" -ge 1 && "${horizon_t}" -le "${NAOKO_MODEL_MAX_HORIZON}" ]] || {
    printf 'ERR\tERANGE\thorizon_must_be_1_to_%d\n' "${NAOKO_MODEL_MAX_HORIZON}" >&2; return 1
  }
  naoko_math_is_uint "${mc_runs}" && [[ "${mc_runs}" -ge 100 && "${mc_runs}" -le "${NAOKO_MODEL_MAX_MC_RUNS}" ]] || {
    printf 'ERR\tERANGE\tmc_runs_out_of_bounds\n' >&2; return 1
  }
  local _ml="" seeds="" s1="" s2="" n_pr="" h_now="" y_age="" n_j="" q_fld="" kappa="" acuna_row=""
  seeds="$(naoko_math_seed_pair_from_hex "${seed_hex}" "${horizon_t}")" || return 1
  naoko_core_tsv_split "${seeds}"; s1="${_NK_COLS[1]:-}"; s2="${_NK_COLS[2]:-}"
  naoko_core_tsv_split "${base_row}"
  n_pr="${_NK_COLS[2]:-}"; h_now="${_NK_COLS[4]:-}"; y_age="${_NK_COLS[7]:-}"
  n_j="${_NK_COLS[10]:-}"; q_fld="${_NK_COLS[12]:-}"
  naoko_core_tsv_split "${field_row}"; kappa="${_NK_COLS[11]:-}"
  acuna_row="$(naoko_math_acuna_interpolate "${n_pr}" "${h_now}" "${y_age}" "${n_j}" "${q_fld}" "${horizon_t}" "${kappa}")" || return 1
  _NM_FROW="${field_row}" _NM_BROW="${base_row}" _NM_AROW="${acuna_row}" \
    LC_ALL=C awk -F '\t' -v cyr="${current_yr}" -v hor="${horizon_t}" -v runs="${mc_runs}" \
    -v s1="${s1}" -v s2="${s2}" -v max_w="${NAOKO_MODEL_MAX_WORKS}" -v ui_tid="${ui_tid}" \
    "$(naoko_math_awk_kernel)${_NAOKO_MODELS_AWK_TEXT}${_NAOKO_MODELS_AWK_CITRANK}${_NAOKO_MODELS_AWK_PROJECT_MC}" \
    | if [[ "${ui_tid}" -gt 0 ]]; then
        while IFS= read -r _ml || [[ -n "${_ml}" ]]; do
          case "${_ml}" in
            S\|*) printf '%s\n' "${_ml}" >&4 2>/dev/null || true ;;
            P\|*) printf '%s\n' "${_ml#P|}" ;;
          esac
        done
      else cat; fi
}

naoko_model_gaussian_placements() {
  local field_row="${1:-}"
  local h_now="${2:-}"
  local y_now="${3:-}"
  local h_fut="${4:-}"
  local horizon_t="${5:-10}"
  naoko_model_require_math && [[ -n "${field_row}" ]] || return 1
  local arg=""
  for arg in "${h_now}" "${y_now}" "${h_fut}" "${horizon_t}"; do
    naoko_math_is_num "${arg}" || { printf 'ERR\tEDOM\tinvalid_gauss_arg\n' >&2; return 1; }
  done
  _NM_FROW="${field_row}" LC_ALL=C awk -F '\t' -v hn="${h_now}" -v yn="${y_now}" \
    -v hf="${h_fut}" -v hor="${horizon_t}" "$(naoko_math_awk_kernel)"'
  BEGIN {
    split(ENVIRON["_NM_FROW"], F, "\t")
    med_h = F[4] + 0.0; sig_lnh = _nm_max(0.05, F[5] + 0.0); infl = F[10] + 0.0; m_slope = F[12] + 0.0
    mu_ln_now = log(_nm_max(1.0, med_h))
    med_h_fut = med_h * exp(infl * (hor + 0.0))
    mu_ln_fut = log(_nm_max(1.0, med_h_fut))
    z_wf_now  = (log(_nm_max(0.5, hn + 0.0)) - mu_ln_now) / sig_lnh
    z_wf_stat = (log(_nm_max(0.5, hf + 0.0)) - mu_ln_now) / sig_lnh
    z_wf_infl = (log(_nm_max(0.5, hf + 0.0)) - mu_ln_fut) / sig_lnh
    yn_eff = _nm_max(0.5, yn + 0.0); yf_eff = yn_eff + (hor + 0.0)
    p_mu_now = m_slope * 10.0 * ((yn_eff / 10.0) ^ 0.92); p_sd_now = 0.36 * p_mu_now + 0.42
    z_p_now  = ((hn + 0.0) - p_mu_now) / p_sd_now
    p_mu_fut = m_slope * 10.0 * ((yf_eff / 10.0) ^ 0.92)
    p_sd_fut = 0.36 * p_mu_fut + 0.42; z_p_fut = ((hf + 0.0) - p_mu_fut) / p_sd_fut
    printf "%.4f\t%.2f\t%.4f\t%.2f\t%.2f\t%.4f\t%.2f\t%.2f\t%.2f\t%.4f\t%.2f\t%.2f\t%.2f\t%.4f\t%.2f\n",
      z_wf_now, _nm_norm_cdf(z_wf_now) * 100.0, z_wf_stat, _nm_norm_cdf(z_wf_stat) * 100.0,
      med_h_fut, z_wf_infl, _nm_norm_cdf(z_wf_infl) * 100.0,
      p_mu_now, p_sd_now, z_p_now, _nm_norm_cdf(z_p_now) * 100.0,
      p_mu_fut, p_sd_fut, z_p_fut, _nm_norm_cdf(z_p_fut) * 100.0
  }'
}

naoko_model_synthetic_psychometrics() {
  local field_row="${1:-}"
  local highest_deg="${2:-unknown}"
  local prof_doc="${3:-unknown}"
  local honors="${4:-unknown}"
  local board_cert="${5:-none}"
  local pi_grants="${6:-0}"
  local rec_vel="${7:-0.0}"
  local peer_z="${8:-0.0}"
  naoko_model_require_math && [[ -n "${field_row}" ]] || return 1
  naoko_math_is_uint "${pi_grants}" && naoko_math_is_num "${rec_vel}" && naoko_math_is_num "${peer_z}" || {
    printf 'ERR\tEDOM\tinvalid_psych_arg\n' >&2; return 1
  }
  _NM_FROW="${field_row}" _NM_DEG="${highest_deg}" _NM_PDOC="${prof_doc}" \
    _NM_HON="${honors}" _NM_BRD="${board_cert}" \
    LC_ALL=C awk -F '\t' -v gr="${pi_grants}" -v vel="${rec_vel}" -v pz="${peer_z}" \
    "$(naoko_math_awk_kernel)"'
  BEGIN {
    split(ENVIRON["_NM_FROW"], F, "\t")
    phd_mu = F[13] + 0.0; phd_sd = F[14] + 0.0; typ_rate = F[15] + 0.0
    dl = tolower(ENVIRON["_NM_DEG"]); pl = tolower(ENVIRON["_NM_PDOC"])
    hl = tolower(ENVIRON["_NM_HON"]); bl = tolower(ENVIRON["_NM_BRD"])
    if (dl == "md_phd" || (dl == "phd" && pl ~ /^(md|dvm|jd|pharmd|dds)$/)) { g1_mu = phd_mu + 0.5; g1_sd = phd_sd - 0.10 }
    else if (dl == "phd") { g1_mu = phd_mu; g1_sd = phd_sd }
    else if (dl == "professional_doctorate" || pl ~ /^(md|dvm|jd|pharmd|dds)$/) { g1_mu = phd_mu - 2.0; g1_sd = phd_sd + 0.40 }
    else if (dl == "msc") { g1_mu = phd_mu - 5.5; g1_sd = phd_sd + 1.20 }
    else if (dl == "bsc") { g1_mu = 114.5; g1_sd = 10.50 }
    else { g1_mu = phd_mu - 2.5; g1_sd = phd_sd + 1.60 }
    r_gpa = 0.27; z_gpa = 0.0
    if (hl == "summa_cum_laude") { z_gpa = 1.35 }
    else if (hl == "cum_laude" || hl == "first_class_honors") { z_gpa = 1.00 }
    else if (hl == "standard") { z_gpa = -0.15 }
    else { r_gpa = 0.0; z_gpa = 0.0 }
    g2_mu = g1_mu + r_gpa * g1_sd * z_gpa; g2_sd = g1_sd * sqrt(1.0 - r_gpa * r_gpa)
    r_inc = 0.11; post_mu = g2_mu + r_inc * g2_sd * _nm_clamp(pz + 0.0, -2.5, 3.2)
    post_sd = g2_sd * sqrt(1.0 - r_inc * r_inc)
    pop_pct = _nm_norm_cdf((post_mu - 100.0) / 15.0) * 100.0
    z_exec = 0.85 * log(_nm_max(0.20, (vel + 0.0) / _nm_max(0.5, typ_rate))) + 0.22 * _nm_min(5.0, gr + 0.0) + ((bl != "" && bl != "none" && bl != "unknown") ? 0.30 : 0.0)
    z_exec = _nm_clamp(z_exec, -2.5, 3.5)
    printf "%.2f\t%.2f\t%.2f\t%.2f\t%.2f\t%.2f\t%.2f\t%.1f\t%.1f\t%.1f\t%.1f\t%.3f\t%.2f\n",
      g1_mu, g1_sd, g2_mu, g2_sd, post_mu, post_sd, pop_pct,
      post_mu - post_sd, post_mu + post_sd, post_mu - 1.96 * post_sd, post_mu + 1.96 * post_sd,
      z_exec, _nm_norm_cdf(z_exec) * 100.0
  }'
}

naoko_model_evaluate_candidate() {
  local fields_tsv="${1:-@ram}" meta_row="${2:-}" works_tsv="${3:--}"
  local horizon_t="${4:-10}" mc_runs="${5:-3000}" ht_spec="${6:-0:0}" works_buf=""
  [[ -n "${meta_row}" && ( "${fields_tsv}" == "@ram" || -n "${_NAOKO_CFG_FIELDS:-}" || -f "${fields_tsv}" ) ]] || {
    printf 'ERR\tEINVAL\tmissing_evaluate_inputs\n' >&2; return 1
  }
  if [[ "${works_tsv}" == "-" ]]; then works_buf="$(cat)"
  else
    [[ -f "${works_tsv}" ]] || { printf 'ERR\tEINVAL\tmissing_evaluate_inputs\n' >&2; return 1; }
    works_buf="$(cat < "${works_tsv}")"
  fi
  naoko_core_tsv_split "${meta_row}"
  local cid="${_NK_COLS[1]:-}" fname="${_NK_COLS[2]:-}" orcid="${_NK_COLS[3]:-}"
  local affil="${_NK_COLS[4]:-}" fhint="${_NK_COLS[6]:-}" deg="${_NK_COLS[8]:-}"
  local pdoc="${_NK_COLS[9]:-}" hon="${_NK_COLS[10]:-}" phd_yr="${_NK_COLS[11]:-}"
  local brd="${_NK_COLS[12]:-}" gr="${_NK_COLS[14]:-}" cyr="${_NK_COLS[16]:-}"
  local seed="${_NK_COLS[17]:-}"
  [[ -n "${phd_yr}" ]] || phd_yr="-1"; [[ -n "${gr}" ]] || gr="0"
  [[ -n "${cyr}" ]] || cyr="2026"; [[ -n "${seed}" ]] || seed="9e3779b97f4a7c15f39cc0605cedc834"
  local ptid="${7:-0}" mc_utid=0 frow="" brow="" prow="" grow="" iqrow="" h_now="" y_now="" rec_vel="" con_hm="" peer_z=""
  if [[ "${ptid}" -gt 0 && "${_NP_PIPE_ACTIVE:-0}" -eq 1 && "${_NAOKO_UI_TTY:-0}" -eq 1 ]]; then mc_utid="${ptid}"; fi
  if [[ "${ptid}" -gt 0 && -n "${_NAOKO_PARALLEL_SH_LOADED:-}" ]]; then naoko_parallel_status "${ptid}" 15 "field & baseline"; fi
  frow="$({ [[ -z "${works_buf}" ]] || printf '%s\n' "${works_buf}"; } | naoko_model_resolve_field "${fields_tsv}" "${fhint}" "-")" || return 1
  brow="$({ [[ -z "${works_buf}" ]] || printf '%s\n' "${works_buf}"; } | naoko_model_compute_baseline "-" "${frow}" "${cyr}" "${phd_yr}" "${ht_spec}")" || return 1
  if [[ "${ptid}" -gt 0 && -n "${_NAOKO_PARALLEL_SH_LOADED:-}" ]]; then naoko_parallel_status "${ptid}" 45 "MC: ${mc_runs} runs"; fi
  prow="$({ [[ -z "${works_buf}" ]] || printf '%s\n' "${works_buf}"; } | naoko_model_project_horizon "-" "${frow}" "${brow}" "${cyr}" "${horizon_t}" "${mc_runs}" "${seed}" "${mc_utid}")" || return 1
  if [[ "${ptid}" -gt 0 && -n "${_NAOKO_PARALLEL_SH_LOADED:-}" ]]; then naoko_parallel_status "${ptid}" 85 "Gaussians & IQ"; fi
  naoko_core_tsv_split "${brow}"
  h_now="${_NK_COLS[4]:-}"; y_now="${_NK_COLS[7]:-}"; rec_vel="${_NK_COLS[14]:-}"
  naoko_core_tsv_split "${prow}"; con_hm="${_NK_COLS[24]:-}"
  grow="$(naoko_model_gaussian_placements "${frow}" "${h_now}" "${y_now}" "${con_hm}" "${horizon_t}")" || return 1
  naoko_core_tsv_split "${grow}"; peer_z="${_NK_COLS[10]:-}"
  iqrow="$(naoko_model_synthetic_psychometrics "${frow}" "${deg}" "${pdoc}" "${hon}" "${brd}" "${gr}" "${rec_vel}" "${peer_z}")" || return 1
  if [[ "${ptid}" -gt 0 && -n "${_NAOKO_PARALLEL_SH_LOADED:-}" ]]; then naoko_parallel_status "${ptid}" 100 "MC: done"; fi
  printf 'CANDIDATE\t%s\t%s\t%s\t%s\nFIELD\t%s\nBASELINE\t%s\nPROJECTION\t%d\t%s\nGAUSSIANS\t%s\nPSYCHOMETRICS\t%s\n' \
    "${cid}" "${fname}" "${orcid}" "${affil}" "${frow}" "${brow}" "${horizon_t}" "${prow}" "${grow}" "${iqrow}"
}

_NMOD_PAR_FIELDS="@ram"
_NMOD_PAR_HOR=10
_NMOD_PAR_RUNS=3000
naoko_model_eval_pool_task() {
  local idx="$1" wbuf="${_NK_CAND_WORKS[$1]:-}"
  { [[ -z "${wbuf}" ]] || printf '%s\n' "${wbuf}"; } \
    | naoko_model_evaluate_candidate "${_NMOD_PAR_FIELDS}" "${_NK_CAND_META[${idx}]}" "-" \
      "${_NMOD_PAR_HOR}" "${_NMOD_PAR_RUNS}" "${_NK_CAND_HT[${idx}]:-0:0}" "${idx}"
}

naoko_model_evaluate_batch_ram() {
  local fields_tsv="$1" horizon_t="$2" mc_runs="$3" jobs="${4:-1}" show_ui="${5:-0}"
  local idx=1 total="${_NK_CAND_COUNT:-0}" wbuf=""
  [[ "${total}" -le "${NAOKO_MODEL_MAX_CANDIDATES}" ]] || {
    printf 'ERR\tE2BIG\tbatch_exceeds_max_candidates_%d\n' "${NAOKO_MODEL_MAX_CANDIDATES}" >&2; return 1
  }
  [[ "${total}" -gt 0 ]] || return 0
  if [[ -n "${_NAOKO_PARALLEL_SH_LOADED:-}" && ( "${jobs}" -gt 1 || "${show_ui}" == "1" ) ]]; then
    _NMOD_PAR_FIELDS="${fields_tsv}"; _NMOD_PAR_HOR="${horizon_t}"; _NMOD_PAR_RUNS="${mc_runs}"
    naoko_parallel_reset
    while [[ "${idx}" -le "${total}" ]]; do
      naoko_core_tsv_split "${_NK_CAND_META[${idx}]}"
      wbuf="${_NK_CAND_WORKS[${idx}]:-}"
      _NP_TASK_LABEL[${idx}]="${_NK_COLS[2]:-candidate_${idx}}"
      _NP_TASK_WEIGHT[${idx}]=$((1 + ${#wbuf}))
      idx=$((idx + 1))
    done
    naoko_parallel_run_pool "${jobs}" "${total}" naoko_model_eval_pool_task 0 "${show_ui}" 1 || return 1
    [[ "${_NP_FIRST_ERR_RC}" -eq 0 ]] || return 1
    idx=1
    while [[ "${idx}" -le "${total}" ]]; do
      printf '=== BEGIN_REPORT\t%d ===\n%s\n=== END_REPORT\t%d ===\n' "${idx}" "${_NP_OUT[${idx}]}" "${idx}"
      idx=$((idx + 1))
    done
    return 0
  fi
  while [[ "${idx}" -le "${total}" ]]; do
    wbuf="${_NK_CAND_WORKS[${idx}]:-}"; printf '=== BEGIN_REPORT\t%d ===\n' "${idx}"
    { [[ -z "${wbuf}" ]] || printf '%s\n' "${wbuf}"; } \
      | naoko_model_evaluate_candidate "${fields_tsv}" "${_NK_CAND_META[${idx}]}" "-" "${horizon_t}" "${mc_runs}" "${_NK_CAND_HT[${idx}]:-0:0}" || return 1
    printf '=== END_REPORT\t%d ===\n' "${idx}"; idx=$((idx + 1))
  done
}

naoko_model_evaluate_batch() {
  local fields_tsv="${1:-@ram}" batch_manifest_tsv="${2:-@ram}" horizon_t="${3:-10}" mc_runs="${4:-3000}" jobs="${5:-1}" show_ui="${6:-0}"
  if [[ "${batch_manifest_tsv}" == "@ram" || "${batch_manifest_tsv}" == "-" ]]; then
    naoko_model_evaluate_batch_ram "${fields_tsv}" "${horizon_t}" "${mc_runs}" "${jobs}" "${show_ui}"
    return $?
  fi
  [[ ( -n "${_NAOKO_CFG_FIELDS:-}" || -f "${fields_tsv}" ) && -f "${batch_manifest_tsv}" ]] || {
    printf 'ERR\tEINVAL\tmissing_batch_inputs\n' >&2; return 1
  }
  local count=0 line="" wpath="" mrow=""
  while IFS= read -r line || [[ -n "${line}" ]]; do
    [[ -n "${line}" && "${line#\#}" == "${line}" ]] || continue
    case "${line}" in *$'\t'*) ;; *) printf 'ERR\tEINVAL\tmalformed_batch_line\n' >&2; return 1 ;; esac
    wpath="${line%%$'\t'*}"
    mrow="${line#*$'\t'}"
    count=$((count + 1))
    if [[ "${count}" -gt "${NAOKO_MODEL_MAX_CANDIDATES}" ]]; then
      printf 'ERR\tE2BIG\tbatch_exceeds_max_candidates_%d\n' "${NAOKO_MODEL_MAX_CANDIDATES}" >&2
      return 1
    fi
    printf '=== BEGIN_REPORT\t%d ===\n' "${count}"
    naoko_model_evaluate_candidate "${fields_tsv}" "${mrow}" "${wpath}" "${horizon_t}" "${mc_runs}" || return 1
    printf '=== END_REPORT\t%d ===\n' "${count}"
  done < "${batch_manifest_tsv}"
}
