# `naoko`

> *" scientia potentia est — mostly the power to quantify your own inadequacy in IEEE-754 double precision. "*

<img width="640" height="640" alt="naoko" src="https://github.com/user-attachments/assets/83856bf5-2f7b-49d5-9235-8b0d014bf14e" />

`naoko` is a zero-dependency, monolithic UNIX command-line scientometric and psychometric projection engine written in pure **`bash-ism`**.

This tool was created for cyber-stalking your own personal *femme fatale* PhD crush — written by some college dropout who barely finished high school.

Feed `naoko` a first and last name, and it will query deterministic academic graphs and search-grounded LLMs, untangle her homonyms, solve implicit transcendental citation-aging equations across 25,000 Monte Carlo career trajectories, place her on her discipline's log-Gaussian curve ten years into the future, and compute a Bayesian approximation of her cognitive baseline — all so you can realize, with rigorous statistical confidence, **just how far out of your league she actually is**. Down the line, it is even designed to estimate her future academic salary bracket, so you will know down to the cent how much you need to spend at `BARE_MINIMUM=` on a flower bouquet just to avoid statistical embarrassment.

Writing the entire numerical, JSON, XML/XLSX, PKZIP/DEFLATE, SHA-256/AES-128, and HTTPS stack in native UNIX Old Ass Bash 3.2 — no Python, no Perl, no `jq`, no `unzip`, no `openssl`, no `/tmp` scratch files, no third-party safety nets — is the only proper repentance for a broken heart: **a code-poetry of struggle, humiliation, emptiness, hopelessness, sadness, and sorrow**, piped cleanly to `stdout` with your secrets redacted from `stderr`.

---

## Table of Contents

1. [Quick-Start Cheat Sheet & Feature Evisceration](#1-quick-start-cheat-sheet--feature-evisceration)
2. [Sample Terminal Output](#2-sample-terminal-output)
3. [Platform Compatibility & Zero-Dependency Baseline](#3-platform-compatibility--zero-dependency-baseline)
4. [Complete CLI Reference & Environment Variables](#4-complete-cli-reference--environment-variables)
5. [Developer Guide: Using `naoko` Libraries & Wire Streams](#5-developer-guide-using-naoko-libraries--wire-streams)
6. [Mathematical & Psychometric Architecture](#6-mathematical--psychometric-architecture)
7. [Repository File-by-File Architecture](#7-repository-file-by-file-architecture)
8. [Security, Privacy & Hardening Model](#8-security-privacy--hardening-model)
9. [TODO & Roadmap](#9-todo--roadmap)

---

## 1. Quick-Start Cheat Sheet & Feature Evisceration

`naoko` develops modularly under `src/` (runnable directly via `./src/main.sh`) and compiles into a single self-contained, pure-RAM monolithic executable `./naoko` (with `src/config/*` packed inside parallel RFC 1951 `DEFLATE` + `Base85` + `CRC-32` frames) only after passing cryptographic source attestation:

```bash
# 1. Run all TAP v13 test suites against src/main.sh and emit # NAOKO_ATTEST_V1 config.status
./configure

# 2. Verify SHA-256 source attestation and compile standalone +x ./naoko
make

# 3. Optional: run the full verification harness against an isolated copy of ./naoko
make check

# 4. Install ./naoko (0755) into /usr/local/bin (SIP- & $PATH-aware)
sudo make install
```

Zero-Key Deterministic Lookup (OpenAlex Polite Pool + Semantic Scholar).

No API keys are required for pure bibliometric discovery and projection. Setting `NAOKO_CONTACT_EMAIL` routes requests into the fast OpenAlex Polite Pool:

```bash
export NAOKO_CONTACT_EMAIL="penitent@domain.org"

# Default +10-year projection, automatic field detection, up to 5 homonyms
./naoko "Terence Tao" --no-llm

# Project +15 years ahead with 10,000 seeded Monte Carlo trajectories across 6 worker threads
./naoko "Elena Rostova" --no-llm --years 15 --mc-runs 10000 -j 6
```

### 1.1. Surgical Disambiguation (`--orcid`, `--openalex`, `--affiliation`, `--field`, `--country`)

When a name collides across continents or departments, pin the target deterministically:

```bash
# Exact ORCID lookup (validates ISO 7064 Mod 11-2 check digit before touching the network)
./naoko --orcid 0000-0002-1825-0097 --no-llm --years 10

# Exact OpenAlex Author ID lookup (accepts bare A-ID or full URL)
./naoko --openalex A5023888391 --no-llm --years 5

# Narrow a common name by institution substring, ISO-2 country, and field code
./naoko "Alex Mercer" \
  --affiliation "ETH Zurich" \
  --country CH \
  --field quantum_science_technology \
  --max-candidates 3 \
  --years 10
```

### 1.2. Hybrid Search-LLM CV Enrichment (Degrees, *Cum Laude* Honors, Grants & Rank)

Bibliometric graphs know citation counts, but rarely know whether your crush graduated *summa cum laude*, holds a dual doctorate, or leads three Principal Investigator grants. Exporting one (or more) API keys unlocks schema-locked CV enrichment while keeping citation arrays strictly anchored to deterministic bibliometric data:

```bash
# Cascade priority: OpenRouter -> Perplexity -> Gemini -> OpenAI
export OPENROUTER_API_KEY="sk-or-..."
export NAOKO_OPENROUTER_MODEL="perplexity/sonar-pro"

./naoko "Elena Rostova" --affiliation "ETH Zurich" --years 10

# Force a specific search-grounded LLM engine
export GEMINI_API_KEY="AIza..."
./naoko "Elena Rostova" --engine gemini_grounded --years 10

# Pair a dedicated web-snippet retriever (Tavily / Exa / Brave) with an LLM parser
export TAVILY_API_KEY="tvly-..."
export OPENAI_API_KEY="sk-proj-..."
./naoko "Elena Rostova" --engine openai_responses_search --years 8
```

### 1.3. Parallel Homonym Batching (`-j`), Reserve Replacement (`--abort-on-error`) & Chimera Splitting

`naoko` handles both **Type-I Homonyms** (five different people named `"Alex Mercer"`) and **Type-II Chimeras** (a single corrupted database profile that accidentally merges a Quantum Physicist in Zurich with a Medieval Historian in Oxford):

```bash
# Evaluate up to 12 homonymous candidates concurrently across 8 RAM-only workers
./naoko "Alex Mercer" --max-candidates 12 -j 8 --no-llm --years 10

# Strict mode: abort immediately if any candidate fails retrieval (instead of reserve replacement)
./naoko "Alex Mercer" -k 5 --abort-on-error --no-llm --years 10
```

By default on ambiguous name queries, `naoko` maintains a deduplicated discovery reserve pool and automatically replaces any candidate whose works retrieval fails after retries; passing `--abort-on-error` (always active on exact `--orcid` / `--openalex` lookups) terminates the batch immediately on any candidate error. When a single profile exhibits high cross-domain Shannon entropy (`H >= 0.52`) and disjoint co-author graphs (`Jaccard <= 0.06`), `naoko` automatically splits the works into `[homonym-split #1]` and `[homonym-split #2]` before running the math engine.

### 1.4. Deterministic Snapshots: Freeze Today, Replay Offline Forever (like your eggs🥚🐣🍳⏲️🍆 bitch)

Capture an `0600` snapshot bundle (`# NAOKO_SNAPSHOT_V1`) once, then re-evaluate different time horizons, custom PRNG seeds, or export formats completely offline with zero network calls:

```bash
# Save resolved candidate metadata + publication arrays (0600, zero tempfiles)
./naoko "Elena Rostova" --years 10 --save-snapshot ./rostova.snap

# Replay offline at +5, +10, and +20 years (bit-identical reproducibility across any -j)
./naoko --from-snapshot ./rostova.snap --years 5
./naoko --from-snapshot ./rostova.snap --years 20 --seed 42 -j 4
./naoko --from-snapshot ./rostova.snap --years 10 --format csv > rostova_10yr.csv
```

### 1.5. Offline Local File Evaluation (`.csv`, `.tsv`, `.xlsx`, `.ods`, `.xml`, `.bib`, `.ris`)

Already downloaded her Google Scholar CSV, Scopus export, Excel `.xlsx` workbook, LibreOffice `.ods` sheet, BibTeX `.bib`, or EndNote/Zotero `.ris` file? Evaluate it offline in pure RAM and layer manual CV overrides on top:

```bash
# Evaluate a local Excel .xlsx workbook with explicit CV credential gates
./naoko "Dr. Elena Rostova" \
  --from-file ./publications.xlsx \
  --affiliation "ETH Zurich" \
  --field quantum_science_technology \
  --degree PhD \
  --honors summa_cum_laude \
  --phd-year 2021 \
  --grants 3 \
  --years 10

# Evaluate a BibTeX bibliography and emit machine-readable JSON
./naoko "Paul Dirac" \
  --from-file ./papers.bib \
  --field theoretical_physics \
  --degree PhD \
  --years 10 \
  --json
```

### 1.6. Structured Exports (`json`, `csv`, `tsv`, Excel SpreadsheetML `xml`)

`stdout` is kept strictly clean for UNIX pipelines (`stderr` carries Homebrew-style progress bars, silenceable via `-q` / `--quiet`):

```bash
# JSON output (pipeable to downstream tooling)
./naoko --orcid 0000-0002-1825-0097 --no-llm --json -q

# Formula-injection-guarded CSV / TSV spreadsheets (27 columns)
./naoko "Alex Mercer" -k 5 --no-llm --format csv -q > batch_candidates.csv
./naoko "Alex Mercer" -k 5 --no-llm --format tsv -q > batch_candidates.tsv

# Native Microsoft Excel / LibreOffice Calc SpreadsheetML (.xml) workbook
./naoko "Elena Rostova" --no-llm --format xml -q > dossier_workbook.xml
```

### 1.7. Opt-In Browser Engines, Pure-RAM Cookie Import & Automatic Browser UA Synthesis

When APIs come up short, `naoko` can fall back to keyless HTML search (`duckduckgo_html`, `google_scholar_profiles`). Arbitrary paths inside live browser profile directories (`~/.mozilla`, `~/Library/Safari`, Chrome/Keychain stores) remain **hard-blocked** across `--cookie-file` and `--session-dir`; use an exported Netscape cookie file, a `0600` per-host session vault, or the explicit read-only `--from-browser <id>` importer (which streams cookies and synthesizes the matching OS/version-accurate browser `User-Agent` strictly in RAM without ever touching disk):

```bash
# Print the built-in safe cookie/UA setup guide
./naoko --cookie-help

# One-off invocation with custom User-Agent and exported Netscape cookies.txt
chmod 600 ~/exported_scholar_cookies.txt
./naoko "Elena Rostova" \
  --enable-browser-engines \
  --user-agent "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15" \
  --cookie-file ~/exported_scholar_cookies.txt \
  --no-llm

# Persistent per-host 0600 vault (~/.config/naoko/sessions/<host>.{cookies,ua})
mkdir -p -m 700 ~/.config/naoko/sessions
chmod 600 ~/.config/naoko/sessions/scholar.google.com.cookies
chmod 600 ~/.config/naoko/sessions/scholar.google.com.ua
./naoko "Elena Rostova" --enable-browser-engines --session-dir ~/.config/naoko/sessions

# Opt-in pure-RAM live browser cookie + matching User-Agent import (zero disk writes)
./naoko "Elena Rostova" --enable-browser-engines --from-browser safari
./naoko "Elena Rostova" --enable-browser-engines --from-browser firefox
./naoko "Elena Rostova" --enable-browser-engines --from-browser chrome
```

---

## 2. Sample Terminal Output

```text
==> Unpacking embedded scientometric priors (engines.json, prompts.json, fields.tsv)
==> Searching bibliometric graphs for "Elena Rostova" (threads: 5, max_candidates: 5)
  ✔ Bibliometric graph   [done]
==> Pouring candidate works & CV credentials (1 profile)
  ✔ Elena Rostova        ######################## 100.0% [OpenAlex p1]
==> Running seeded Q-Monte Carlo & Bayesian psychometric synthesis (3000 runs/profile)
  ✔ Elena Rostova        ######################## 100.0% [MC: done]
======================================================================
[1/1] Elena Rostova  (ID: A5019283741 | ORCID: 0000-0002-1825-0097)
Affiliation : ETH Zurich
Discipline  : Quantum Computing and Quantum Information (quantum_science_technology | field median h = 14.5)
----------------------------------------------------------------------
1. Current Verified Baseline:
   Peer-Rev Papers : 21     (Total works: 24 | Lead-author: 9 | Venues: 10 | Flagship: 5)
   Impact Metrics  : h = 7   | g = 11  | i10 = 5   | Citations = 148
   Velocity & Q    : Career = 6.5y | m = 1.0769/yr | 3yr-Rate = 4.6667/yr | Sinatra Q = 3.1204

2. +10-Year Scientometric Projection (Seeded Q-MC + Field-Acuna Ensemble):
   Projected h     : 16.42 +/- 2.14 (Median: 16.3 | 80% PI: [13.7, 19.3] | Acuna-Field: 15.88)
   Projected Other : g = 25.10 | i10 = 28.40 | Citations = 912.5 | Papers = 68.20 | Future m = 0.9952/yr

3. Normal Distribution Placement (Current -> +10 Years):
   Whole-Field Log-Gaussian : z = -1.0172 (15.45th pct)  -->  z = -0.1481 (44.11th pct vs infl-med h=18.25)
   Career-Age Peer Gaussian : z = +0.4418 (67.07th pct, N(5.98,2.57^2))  -->  z = +0.3812 (64.85th pct, N(14.52,5.49^2))

4. Synthetic Psychometric Heuristic (Group-Conditional Statistical Prior):
   Synthetic IQ    : 131.94 +/- 7.47 (Pop. 98.34th pct | 68% CI: [124.5, 139.4] | 95% CI: [117.3, 146.6])
   Shockley Exec z : z = 0.724 (76.55th pct non-cognitive conscientiousness/stamina multiplier)
   Disclaimer      : Statistical credential/bibliometric group prior only; not a clinical test.

  Elena Rostova's Predictive 2036 (+10-Yr) h-index Normal Distribution: N(16.42, 2.14^2)
  ======================================================================================

  Prob. Density
        ^
   0.19 |                        .---***---.
   0.16 |                     .-*     |     *-.
   0.13 |                   .*        |        *.
   0.11 |                 .*          |          *.
   0.08 |               .*            |            *.
   0.05 |            .-*              |              *-.
   0.03 |       .--*                  |                  *--.
   0.00 +----+----*----+----+----+----+----+----+----+----*----+----> Projected h (2036)
        10.0    12.1      14.3      16.4      18.6      20.7     22.8
                  |         |         |         |         |
                 -2s       -1s      Mean       +1s       +2s
               (2.5%)    (15.9%)    (50%)    (84.1%)   (97.5%)

  Benchmark Overlay on 2036 Curve:
   [h =   7.0] Current Verified Baseline Floor                      --> >99.9% probability of exceeding
   [h =  14.5] Current Quantum Computing and Qua... Median (P50)    -->  81.5% probability of exceeding
   [h =  14.5] 2036 Career-Age Peer Cohort Mean (y = 16.5 yrs)      -->  81.3% probability of exceeding
   [h =  18.3] 2036 Inflation-Adjusted Field Median (P50)           -->  19.6% probability of exceeding
   [h =  29.6] 2036 Top-25% Global Field Threshold (P75)            -->  <0.1% probability (breakout tail)
```

---

## 3. Platform Compatibility & Zero-Dependency Baseline

`naoko` runs out of the box on bare-metal UNIX installations without package managers, compilers, Python, Perl, `jq`, `unzip`, or `openssl`:

- **Target Shell:** `GNU bash 3.2.57(1)-release` and newer (`#!/usr/bin/env bash`, `set -euo pipefail`). Zero Bash 4+ constructs (`declare -A`, `mapfile`, `declare -n`, `${var,,}`, `|&`, `coproc`, `wait -n`) and zero `echo` calls are used anywhere in the codebase.
- **Operating Systems:**
  - **macOS / OS X** (`x86_64` Intel and `arm64` Apple Silicon, from `10.13.6` / `Darwin 17.7.0` through `Darwin 25`).
  - **BSD Family:** FreeBSD, OpenBSD, NetBSD, DragonFlyBSD (install `bash` and `curl` from base ports/`pkg`/`pkg_add`).
  - **Linux:** Debian (`mawk` default), Slackware (`gawk` default), and any standard POSIX userland.
- **Filesystems & Pure-RAM Runtime:** Verified on case-insensitive and case-sensitive **APFS** and **HFS+**, `ufs`, `ffs`, `zfs`, and `ext4`. All filenames are 7-bit lowercase ASCII `snake_case`. Normal execution creates **zero temporary files or directories on disk** (even under a `0500` read-only `TMPDIR`).
- **Ultra-Minimal Runtime Binary Diet:** Data pipelines execute exclusively on five base primitives — `bash`, `awk` (`awk 20070501` `bwk`/`nawk`, `mawk`, `gawk`), `cat`, `curl` (`7.54.0+`), and `od` (`LC_ALL=C od -An -v -tx1`) — implementing FIPS 180-4 SHA-256, carry-free PBKDF2-HMAC-SHA1, $GF(2^8)$ AES-128-CBC, PKZIP Central Directory + ZIP64 + RFC 1951 `DEFLATE`/`INFLATE` + `CRC-32`, SQLite 3 B-trees, and Apple `bplist00` binary plists natively in `awk` memory (zero `unzip`, `sha256sum`, `openssl`, `sed`, `tr`, `cut`, `sort`, `wc`, `head`, `tail`, `grep`, or `mktemp` in the runtime pipeline).
- **Optional Host Boundary Probes:** DNS anti-rebinding (`getent` / `dscacheutil` / `host`), optional Chrome-family OS keyring lookup (`security` on macOS / `secret-tool` on Linux, with `"peanuts"` fallback), CPU thread detection (`nproc` / `getconf` / `sysctl`), `stat`/`ls` for `0600` vault permission checks, and `date`.

---

## 4. Complete CLI Reference & Environment Variables

### 4.1. Command-Line Flags

| Flag | Argument | Default | Description |
| :--- | :--- | :--- | :--- |
| `-n, --name` | `STR` | positional | Researcher full name (may also be passed positionally) |
| `--orcid` | `ID` | none | Targeted ORCID lookup (`0000-0000-0000-000X`, ISO 7064 verified) |
| `--openalex` | `ID` | none | Targeted OpenAlex Author ID (`A...` or full URL) |
| `-a, --affiliation` | `STR` | none | Case-insensitive institution filter and disambiguation hint |
| `-f, --field` | `CODE` | `auto` | Discipline `field_code` from `src/config/fields.tsv` (74 fields) |
| `--country` | `ISO2` | none | Two-letter country filter (`CH`, `US`, `DE`, `IT`, `JP`, ...) |
| `--from-file` | `PATH` | none | Offline ingestion (`.csv`, `.tsv`, `.xlsx`, `.ods`, `.xml`, `.bib`, `.ris`) |
| `--save-snapshot` | `PATH` | none | Save resolved batch (`0600` zero-tempfile write) for offline replay |
| `--from-snapshot` | `PATH` | none | Replay a saved snapshot with zero network I/O |
| `--degree` | `ENUM` | `auto` | `PhD`, `MD_PhD`, `Professional_Doctorate`, `MSc`, `BSc` |
| `--prof-doc` | `ENUM` | `auto` | `MD`, `DVM`, `JD`, `PharmD`, `DDS`, `none` |
| `--honors` | `ENUM` | `auto` | `summa_cum_laude`, `cum_laude`, `first_class_honors`, `standard` |
| `--phd-year` | `YYYY` | `auto` | Doctoral completion year (`1940..2100`) |
| `--board` | `STR` | `none` | Specialist board or fellowship certification code |
| `--grants` | `INT` | `0` | Principal Investigator competitive grant count (`0..500`) |
| `-y, --years` | `INT` | `10` | Forecast horizon in years (`1..40`) |
| `-k, --max-candidates` | `INT` | `5` | Maximum parallel homonym profiles evaluated (`1..32`) |
| `-j, --jobs` | `INT` | heuristic | Worker thread concurrency (`1..32`; accepts `-j8` or `-j 8`) |
| `--mc-runs` | `INT` | `3000` | Seeded Monte Carlo career runs per candidate (`100..25000`) |
| `--seed` | `UINT` | SHA-256 | Explicit deterministic integer PRNG seed (`0..2147483647`) |
| `--engine` | `ID` | cascade | Force specific enrichment engine from `src/config/engines.json` |
| `--no-llm` | flag | off | Pure deterministic bibliometric mode (skip all LLM/web calls) |
| `--abort-on-error` | flag | off | Abort batch immediately if any candidate fails retrieval (default on name queries: replace from reserve pool) |
| `--enable-browser-engines` | flag | off | Enable keyless HTML fallbacks (`duckduckgo_html`, `google_scholar_profiles`) |
| `--user-agent` | `STR` | polite UA | Custom User-Agent for browser-capable engines (`<= 512` chars) |
| `--cookie-file` | `PATH` | none | Exported `0600` Netscape `cookies.txt` (strictly host-pinned per request) |
| `--from-browser` | `ID` | none | Opt-in read-only pure-RAM cookie + auto-UA import (`safari`, `chrome`, `chromium`, `brave`, `edge`, `vivaldi`, `opera`, `firefox`, `librewolf`, `waterfox`, `lynx`) |
| `--session-dir` | `DIR` | XDG path | `0600` per-host session vault (`~/.config/naoko/sessions`) |
| `--cookie-help` | flag | — | Print safe cookie/UA export instructions and exit `0` |
| `--format` | `FMT` | `text` | Output format: `text`, `json`, `csv`, `tsv`, `xml` |
| `--json` | flag | — | Shorthand for `--format json` |
| `-q, --quiet` | flag | off | Suppress informational `stderr` status & progress bars |
| `-v, --verbose` | flag | off | Print redacted debug diagnostics on `stderr` |
| `-h, --help` | flag | — | Print CLI usage summary and exit `0` |
| `--version` | flag | — | Print `naoko` version string and exit `0` |

**Exit Codes:** `0` = success, `1` = operational/runtime failure (network, empty discovery, parse cap), `2` = CLI usage or validation failure.

### 4.2. Environment Variables

| Variable | Purpose |
| :--- | :--- |
| `NAOKO_CONTACT_EMAIL` | Contact email injected into default `User-Agent` for OpenAlex/Crossref Polite Pools |
| `OPENALEX_API_KEY` | Optional OpenAlex premium key |
| `S2_API_KEY` | Optional Semantic Scholar Graph API key |
| `OPENROUTER_API_KEY` | Enables `openrouter_online` search-LLM CV enrichment (`NAOKO_OPENROUTER_MODEL` overrides `perplexity/sonar-pro`) |
| `PERPLEXITY_API_KEY` | Enables `perplexity_sonar` (`NAOKO_PERPLEXITY_MODEL` overrides `sonar-pro`) |
| `GEMINI_API_KEY` | Enables `gemini_grounded` Google-Search-grounded extraction (`NAOKO_GEMINI_MODEL` overrides `gemini-2.5-flash`) |
| `OPENAI_API_KEY` | Enables `openai_responses_search` (`NAOKO_OPENAI_MODEL` overrides `gpt-4o-mini`) |
| `TAVILY_API_KEY` | Enables `tavily_search` web-snippet retrieval prior to LLM structured extraction |
| `EXA_API_KEY` | Enables `exa_search` neural web retrieval |
| `BRAVE_API_KEY` | Enables `brave_web_search` snippet retrieval |
| `NAOKO_CURRENT_YEAR` | Locks reference calendar year (`YYYY`) for deterministic archival benchmarks |
| `NAOKO_CPU_COUNT` | Optional logical CPU count override (`1..256`) for default `-j` thread heuristic |
| `NO_COLOR` | Disables ANSI color attributes on `stdout` and `stderr` when non-empty |

---

## 5. Developer Guide: Using `naoko` Libraries & Wire Streams

Every module under `src/lib/` is an include-guarded, side-effect-free bash library (`source`-safe, `local`-scoped, $\le 60$ lines per function). Developers can embed individual libraries inside external shell pipelines without invoking the full CLI.

### 5.1. Embedding `src/lib/math.sh` (Transcendentals, Quantiles, Sinatra Solver & Streaming Stats)

```bash
#!/usr/bin/env bash
set -euo pipefail
source ./src/lib/math.sh

# 1. Standard Normal CDF & Quantile (Acklam rational + Halley refinement to <1e-11)
# Returns: z <TAB> cdf <TAB> percentile
naoko_math_norm_cdf "131.9" "100.0" "15.0"
# -> 2.126667	0.9832757933	98.33

# Inverse Normal PPF: p=0.975 on N(0, 1) -> z = 1.9599639845
naoko_math_norm_ppf "0.975" "0.0" "1.0"

# 2. Solve Sinatra et al. (2016) implicit transcendental h-index equation for N=70 papers
naoko_math_solve_sinatra_h "70" "2.15" "0.92"

# 3. Single-pass Welford mean, SD, and 7 quantiles (P2.5..P97.5) over a numeric stream
printf '%s\n' 11 14 15 13 18 16 14 12 17 15 | naoko_math_stream_stats
```

### 5.2. Embedding `src/lib/json.sh` (Streaming $O(B)$ RFC 8259 FSM Without `jq` or Python)

```bash
#!/usr/bin/env bash
set -euo pipefail
source ./src/lib/json.sh

# Validate untrusted JSON against byte (8 MiB) and nesting-depth (32) caps
naoko_json_validate ./src/config/engines.json

# Extract a scalar path or project an array of objects into flat TSV columns
naoko_json_get ".security_policy.allowed_scheme" ./src/config/engines.json
naoko_json_query_table ".engines" "id,kind,method,host" ./src/config/engines.json

# Safely quote arbitrary strings into RFC 8259 JSON literals
naoko_json_quote_string $'Line 1\t"quoted"\nLine 2'
```

### 5.3. Embedding `src/lib/tabular.sh` & `src/lib/models.sh` (Pure-RAM Evaluation Pipelines)

`src/lib/tabular.sh` (backed by `src/lib/compress.sh`'s pure-`awk` PKZIP/DEFLATE reader) normalizes messy CSV, Excel `.xlsx`, `.ods`, BibTeX, or RIS files in RAM into `naoko`'s canonical 9-column `WORKS_TSV` stream, which feeds straight into `src/lib/models.sh`:

```bash
#!/usr/bin/env bash
set -euo pipefail
source ./src/lib/core.sh
source ./src/lib/crypto.sh
source ./src/lib/compress.sh
source ./src/lib/math.sh
source ./src/lib/tabular.sh
source ./src/lib/models.sh

# 1. Ingest a BibTeX or Excel .xlsx file in RAM into 9-col WORKS_TSV
works_tsv="$(naoko_tab_ingest_works ./my_corpus.bib "Noether")"

# 2. Resolve disciplinary benchmark row from src/config/fields.tsv
frow="$(printf '%s\n' "${works_tsv}" | naoko_model_resolve_field ./src/config/fields.tsv "pure_mathematics" "-")"

# 3. Compute baseline & +12-year seeded projection (4,000 Monte Carlo runs)
brow="$(printf '%s\n' "${works_tsv}" | naoko_model_compute_baseline "-" "${frow}" 2026 2019)"
seed_hex="$(naoko_crypto_sha256_str "noether_emmy")"
prow="$(printf '%s\n' "${works_tsv}" | naoko_model_project_horizon "-" "${frow}" "${brow}" 2026 12 4000 "${seed_hex}")"

printf 'Baseline   : %s\nProjection : %s\n' "${brow}" "${prow}"
```

### 5.4. Extending `src/config/fields.tsv` and `src/config/engines.json`

- **Adding a Custom Subfield (`src/config/fields.tsv`):** Append a 17-column TAB-separated row (`field_code`, `openalex_id` = `0` for subfields, `display_name`, `median_h`, `sigma_ln_h`, `ln_c10_prior`, `sigma_p`, `aging_mu`, `aging_sigma`, `inflation_rate`, `neuro_scale_kappa` = `round_4(median_h / 18.0)`, `peer_m_slope`, `phd_iq_mean`, `phd_iq_sd`, `typical_rate_yr`, `keywords_pipe`, `flagship_venues_pipe`), then run `./configure && make` to re-attest and recompile `./naoko`.
- **Adding a Search Engine (`src/config/engines.json`):** Add the target FQDN to `.security_policy.allowed_hosts` (HTTPS port `443` only) and append a 25-key engine object to `.engines[]`. Never place raw tokens in `engines.json`; reference an uppercase environment variable name via `auth_env`.

---

## 6. Mathematical & Psychometric Architecture

`naoko` avoids naive linear extrapolation of cumulative metrics (which suffers from severe autocorrelation bias and cross-disciplinary intercept inflation) by combining five peer-reviewed scientometric and psychometric models.

### 6.1. Empirical-Bayes Sinatra $Q$-Model, Horvitz-Thompson Tail Weighting & Citation Aging

In Sinatra, Wang, Deville, Song, and Barabasi (*Science*, 2016), the 10-year citation impact `c_{10,i,a}` of paper `a` authored by scientist `i` factorizes into a career-invariant author parameter `Q_i` and a universal stochastic project-potential ("luck") draw `p_a`:

```text
c_{10,i,a} = Q_i * p_a ,    where  ln(p_a) ~ Normal(mu_p, sigma_p^2)
```

For papers younger than 10 years (including brand-new publications with `0` or `1` citation), dividing raw citations by an early exposure fraction explodes variance. `naoko` instead applies **Wang-Song-Barabasi (*Science*, 2013) log-normal citation aging** paired with **Gamma-Poisson Empirical-Bayes shrinkage** toward the discipline's prior `ln_c10_prior` (plus bounded **Horvitz-Thompson inverse-probability tail weighting** when prolific $>1000$-work scholars are stratified across top-cited and recent pages):

```text
f(age)       = Phi( (ln(age) - mu_t) / sigma_t ) / Phi( (ln(10) - mu_t) / sigma_t )
c10_post(a)  = (alpha_0 + c_obs(a)) / (beta_0 + f(age_a)) ,   alpha_0 = 1.6
mu_EB        = (2.5 * ln_c0_field + sum_a w_a * ln_est(a)) / (2.5 + sum_a w_a)
Q_i          = exp(mu_EB - 0.92)
```

Asymptotic 10-year $h$-index `h_{c10}` satisfies the implicit transcendental equation (`Sinatra Eq. S38`), solved in `src/lib/math.sh` to `<1e-14` accuracy in 4-5 iterations via safeguarded log-concave Newton-Raphson in `z`-space:

```text
N * Phi_c( (ln(h) - mu_EB) / sigma_p ) = h ,    where Phi_c(z) = 0.5 * erfc(z / sqrt(2))
```

### 6.2. Dynamic Seeded Monte Carlo & Momentum Velocity (`Weihs & Etzioni, 2017`)

Because `Sinatra Eq. S38` assumes all `N` papers have matured for a full decade, while a user requesting `--years T` (`T in [1..40]`) needs exact finite-horizon citations at calendar year `t_0 + T`, `naoko` runs `M` seeded trajectories (`default 3,000`):

1. **Momentum Publication Rate (`lambda_proj`):** Inspired by non-linear gradient-boosted feature importances in Weihs and Etzioni (*ACM/IEEE JCDL*, 2017), future annual output blends recent 3-year velocity (`0.58`), full-career velocity (`0.27`), and field mid-career baseline (`0.15`), with a flagship-venue impact shift (`+0.45 * flagship_share`, capped at `+0.22` log-units) and an emeritus hazard decay `exp(-(y - 32) / 18)` past career year `32`.
2. **Existing & Future Paper Draws:** Mature papers (including `c_obs = 0` uncited works) sample latent `c10` from their conjugate `Gamma(alpha_0 + c_obs, beta_0 + f_now)` posterior using hoisted Marsaglia-Tsang squeeze constants and accrue `Poisson(c10 * (f_fut - f_now))` additional citations; future papers in each year `t in [1..T]` draw `Poisson(lambda_draw)` counts, log-normal `c10` potentials, and age-discounted `Poisson(c10 * f(T - t + 0.5))` citations.
3. **Closed-Form Rank-Order Extraction:** Every simulated career evaluates its full paper vector via a persistent-histogram rank-order solver with exact `O(1)` quadratic bucket jumps to record `h`, `g` (largest `g` whose top `g` papers sum to `>= g^2`), `i10`, total citations `C`, and paper count `N`.

### 6.3. Continuous-Horizon Field-Scaled Acuna Regression & Ensemble Consensus

Acuna, Allesina, and Kording (*Nature*, 2012) published closed-form Elastic-Net regressions for `h_{+1}`, `h_{+5}`, and `h_{+10}` calibrated on neuroscientists (`median_h = 18.0`):

```text
h_{+1}  = 0.76 + 0.37*sqrt(n) + 0.97*h - 0.07*y + 0.02*j + 0.03*q
h_{+5}  = 4.00 + 1.58*sqrt(n) + 0.86*h - 0.35*y + 0.06*j + 0.20*q
h_{+10} = 8.73 + 1.33*sqrt(n) + 0.48*h - 0.41*y + 0.52*j + 0.82*q
```

To support **arbitrary `--years T`** across **all 74 fields**:
- `naoko` enforces monotonicity (`h_0 <= h_{+1} <= h_{+5} <= h_{+10}`), interpolates piecewise-linearly in `ln(1 + T)` for `T <= 10`, and extrapolates sublinearly in `sqrt(T)` for `T > 10`.
- It applies **Radicchi-Fortunato-Castellano (*PNAS*, 2008) universal field scaling** `kappa_F = median_h_field / 18.0`, averaging total-scaled `kappa_F * h_raw` and increment-scaled `h_0 + kappa_F * (h_raw - h_0)`.
- Finally, it blends the dynamic $Q$-Monte Carlo mean (`weight 0.78` when `n >= 3`) with the field-scaled Acuna estimate (`weight 0.22`) and widens predictive variance by between-model divergence:

```text
sigma_consensus = sqrt( sigma_MC^2 + 0.0375 * (h_Acuna_field - h_MC)^2 )
```

### 6.4. Dual-Frame Normal Distributions (Whole-Field Log-Gaussian vs. Peer Gaussian)

Raw $h$-indices across an entire discipline are strictly positive and heavy-tailed, obeying a **Log-Gaussian law**, whereas $h$-indices within a fixed career-age cohort `y` follow a direct **Gaussian law**:

```text
1. Whole-Field (all ages) : ln(h_field(T)) ~ Normal( ln(median_h_F) + pi_F * T , sigma_ln_h^2 )
2. Career-Age Peers (y)   : h_peer(y)      ~ Normal( mu_peer(y) , sigma_peer(y)^2 )
   where mu_peer(y) = 10 * m_slope_F * (y / 10)^0.92
```

Evaluating both prevents the classic age trap where a brilliant 4th-year postdoc looks "below average" (`20th` percentile) against 65-year-old department chairs while sitting at the `85th` percentile of her own career-age cohort.

### 6.5. Type-II Homonym-Chimera Detection via Entropy & Jaccard Disjointness

To split erroneously merged author profiles without penalizing genuinely interdisciplinary scholars (such as biophysicists or translational clinician-scientists):

```text
H_domain = - sum_d p_d * ln(p_d)           (Shannon entropy across 4 macro-domains)
J_coauth = |C_d1 intersect C_d2| / |C_d1 union C_d2|   (Co-author Jaccard overlap)
```

A cluster splits if and only if `n_classified >= 6`, `H_domain >= 0.52`, secondary super-domain share `>= 0.22`, `J_coauth <= 0.06`, and `(d1, d2)` is not the exempted `STEM_BIO_LIFE <-> CLINICAL_MED` translational pair.

### 6.6. Sequential Bayesian Synthetic IQ & Shockley's Multiplicative Execution Index

Psychometric meta-analyses (*Harmon, 1961; Matarazzo, 1972; Kuncel, Hezlett & Ones, 2001, 2004; Strenze, 2007; Lubinski & Benbow, 2014*) establish a sharp **Range-Restriction Paradox**: general cognitive ability (`g`, scaled to `Normal(100, 15^2)`) correlates strongly with clearing doctoral educational gates (`r ~ 0.50-0.56`), but **weakly with publication/citation counts inside PhD cohorts** (`r_obs ~ 0.05-0.17`), because doctoral cohorts are already pre-selected from the upper tail (`sigma_PhD ~ 7.8-8.6` vs. population `15.0`).

`naoko` models this via a null-safe **3-Gate Bivariate-Normal Bayesian Filter**:

```text
Update step : mu_k = mu_{k-1} + r_k * sigma_{k-1} * z_k
              sigma_k = sigma_{k-1} * sqrt(1 - r_k^2)

Gate 1 (Field Credential Prior) : (mu_1, sigma_1) from src/config/fields.tsv (adjusted for PhD / MD_PhD / MSc / BSc)
Gate 2 (Academic Honors / GPA)  : r_2 = 0.27 , z_2 in {+1.35 summa, +1.00 cum_laude, -0.15 standard} (r_2 = 0 if unknown)
Gate 3 (Within-Cohort Impact)   : r_3 = 0.11 , z_3 = clamp(z_peer_now, -2.5, +3.2)
```

Because `>95%` of within-PhD output variance is non-cognitive, `naoko` simultaneously computes **Shockley's (*Proc. IRE*, 1957) Multiplicative Execution z-score** (`z_exec`), quantifying conscientiousness, writing stamina, grant leadership, and specialist clinical/technical workload relative to field norms.

### 6.7. Cross-OS POSIX `awk` Numerical Kernel Nuances

- **Zero `srand()` Reliance:** BSD `awk`, `mawk`, and `gawk` implement incompatible PRNGs. `src/lib/math.sh` implements **L'Ecuyer's (1988) combined MLCG** (`m1 = 2147483563`, `m2 = 2147483399`, period `~2.3e18`) using exact Schrage quotient-remainder arithmetic in 53-bit IEEE-754 doubles, guaranteeing bit-identical Monte Carlo quantiles on Intel macOS, ARM macOS, OpenBSD, NetBSD, and Linux across any `-j` worker count.
- **Special Functions:** `erfc(x)` uses Abramowitz & Stegun `7.1.26` (`max error 1.5e-7`); `Phi^-1(p)` uses Peter Acklam's rational approximation followed by one Halley rational-polishing step (`error < 1e-11`); `ln Gamma(z)` uses `g = 7, N = 9` Lanczos coefficients with Euler reflection `pi / sin(pi * z)` for `z < 0.5`; Gamma variates use Marsaglia-Tsang (2000) squeeze-rejection with `u^(1/alpha)` boosting for `0 < alpha < 1`.

---

## 7. Repository File-by-File Architecture

```text
.
├── README.md
├── configure
├── Makefile
├── naoko                        # Generated standalone +x monolithic CLI (built by make)
└── src/
    ├── main.sh                  # Modular development entry point
    ├── frontend.sh              # CLI parser, wave orchestrator & snapshot serializer
    ├── config/
    │   ├── engines.json
    │   ├── fields.tsv
    │   └── prompts.json
    ├── harness/
    │   └── akagi.sh             # Zero-network TAP v13 test & security harness (22 suites)
    └── lib/
        ├── core.sh
        ├── crypto.sh
        ├── compress.sh
        ├── math.sh
        ├── json.sh
        ├── parallel.sh
        ├── ui.sh
        ├── session.sh
        ├── cookies_live.sh
        ├── http.sh
        ├── tabular.sh
        └── models.sh
```

1. **`configure` & `Makefile` (Attested Monolithic Build System):** `./configure` inherits suite definitions from `src/harness/akagi.sh` and library load order from `src/main.sh`, runs verification against `src/main.sh` (`--skip-tests=...`), and writes `# NAOKO_ATTEST_V1` `config.status` SHA-256 records only when tests pass; `make` re-verifies every `src/` digest and invokes `src/lib/compress.sh` to compile `src/main.sh` + parallel `Base85`-`DEFLATE` configs into `+x` `./naoko` (`make check`, `make clean`, SIP/`$PATH`-aware `make install`).
2. **`src/main.sh` & `src/frontend.sh` (Modular Entry & Pipeline Orchestrator):** `src/main.sh` is the declarative module/config link manifest (both runnable directly and compiled verbatim into `./naoko`); `src/frontend.sh` parses CLI flags (`-j`, `--abort-on-error`), runs parallel Tier-1/Tier-2 discovery, wave reserve replacement, search-LLM CV enrichment, `# NAOKO_SNAPSHOT_V1` serialization, and final output dispatch.
3. **`src/config/engines.json`, `prompts.json` & `fields.tsv` (Declarative SSOT Registries):** Defines the HTTPS:443 security policy (`8 MiB` hard cap, `11` allowlisted hosts), `15` GET/POST engine descriptors (with OpenAlex root-field `select=` projections), taint-fenced `temperature: 0.0` LLM prompt schemas, and the `74`-discipline benchmark prior table (`17` TAB columns).
4. **`src/lib/core.sh` (Primitives, Adapters & Contour-Gaussian Renderer):** Provides pure-Bash case/path/TSV helpers, ISO 7064 Mod 11-2 ORCID validation, zero-tempfile export writers, redacted `stderr` loggers, OpenAlex/S2 JSON-to-TSV adapters, `ENVIRON` prompt interpolation, and the `NO_COLOR`-aware dossier + contour Gaussian bell-curve plotter (`_nr_render_bell`).
5. **`src/lib/crypto.sh` & `src/lib/compress.sh` (Carry-Free Crypto, RFC 1951 Compression & Linker):** Pure-`awk` FIPS 180-4 SHA-256 (single-stream & tree attestation), word-pipelined PBKDF2-HMAC-SHA1, $GF(2^8)$ AES-128-CBC, PKZIP Central Directory + ZIP64 archive extraction, parallel $8\text{ KiB}$ reset-window `DEFLATE`/`INFLATE`, IEEE 802.3 `CRC-32`, shell-safe `Base85`, and the `src/main.sh` monolithic compiler (`naoko_compress_compile_main`).
6. **`src/lib/parallel.sh` & `src/lib/ui.sh` (RAM-Only Worker Pool & Bottle Progress UI):** Signal-safe (`EXIT`/`HUP`/`INT`/`TERM`) POSIX `PIPE_BUF` atomic packet multiplexer (`<= 420` bytes, `fflush()`-safe, `stdin`-unpacked), LPT scheduler, Little's Law $J_{\text{default}}$ thread heuristic, and $\le 78$-column UTF-8-safe Homebrew `==>` + Braille/`###` progress bars.
7. **`src/lib/json.sh` (Streaming $O(B)$ RFC 8259 FSM Parser & Builder):** `4 KiB`-chunked JSON lexer/parser enforcing `8 MiB` size and `32`-level depth caps, bracket-key path-spoofing neutralization, UTF-16 surrogate-pair decoding, XML taint escaping, and multi-provider JSON payload builders.
8. **`src/lib/http.sh`, `src/lib/session.sh` & `src/lib/cookies_live.sh` (SSRF Transport & Pure-RAM Sessions):** Enforces `https://` port-443 host/IPv4/IPv6 CIDR guards, unbracketed `--resolve` DNS pinning, `curl --compressed` + `--http1.1` retry fallback, live `curl --progress-bar` `stderr` demux, `0600` vault checks, and opt-in read-only pure-RAM cookie + XML/`bplist00` `User-Agent` import across 11 browsers.
9. **`src/lib/math.sh`, `src/lib/tabular.sh` & `src/lib/models.sh` (Numerical, Tabular & Domain Core):** Special functions (`erfc`, `Phi^-1`, `lgamma`), Newton-Raphson Sinatra solver, L'Ecuyer MLCG PRNG, streaming $O(B)$ XML/XLSX/ODS/CSV/BibTeX/RIS parsers + formula-guarded exporters, word-bounded flagship venue matching, chimera splitting, Empirical-Bayes $Q$-MC + Acuna consensus, and 3-Gate Bayesian synthetic IQ.

---

## 8. Security, Privacy & Hardening Model

- **Zero `argv` & Zero-Tempfile Secret Hygiene:** API tokens, POST bodies, cookies, and custom User-Agents never appear on the `curl` command line (`ps aux` / `procfs` safe) or in `/tmp`; all sensitive inputs stream via `stdin` (`curl --config -`) in RAM and are scrubbed from `stderr` diagnostics (`Bearer`, `sk-`, `tvly-`, `pplx-`, `AIza`, `api_key`, `X-Subscription-Token`, `cookie`).
- **Anti-SSRF & Anti-DNS-Rebinding:** Outbound traffic is locked to `https://` on port `443` with `--max-redirs 0` against `11` allowlisted hosts; resolved IPs are checked against private/reserved IPv4 and 128-bit IPv6 CIDRs (including hex IPv4-mapped, NAT64, 6to4, and Teredo ranges) and pinned to the socket via `--resolve`.
- **Live Browser Profile Isolation & Pure-RAM `--from-browser`:** Passing paths inside Safari, Chrome, Firefox, Chromium, Brave, Keychain, `.ssh`, `.gnupg`, or `.aws` directories is rejected before and after physical symlink resolution. Only explicit `--from-browser <id>` opens cookie stores strictly read-only via `od` + `awk` into unexported RAM, synthesizes the matching browser `User-Agent` (applied only on `"allow_custom_ua": true` engines; API engines always retain `naoko/1.0`), decrypts Chrome `v10`/`v11` blobs in `awk` memory, and discards everything at exit without touching disk.
- **Parser, Decompression & Attestation Guards:** Hard caps guard HTTP/JSON/tabular streams (`8 MiB`, JSON depth `32`), XML entities (streaming cross-chunk `<!ENTITY` / external DTD XXE blocked), `.xlsx`/`.ods` decompression ratios (`25x + 64 KiB`, max `16 MiB`, `CRC-32` verified), spreadsheet exports (formula injection neutralized), and `./naoko` builds (`config.status` SHA-256 attestation).

---

## 9. TODO & Roadmap

- [ ] **Academic Salary & Bouquet-Cost Estimator (`--bouquet` / `BARE_MINIMUM=`):** Map `(academic_rank, country_code, field_code, peer_percentile, pi_grants_count)` against public university pay scales (NIH/NSF, European `RTD-A`/`PA`/`PO` & `W1-W3`/`ETH` brackets) to output estimated gross/net annual compensation and the corresponding non-humiliating `BARE_MINIMUM=` florist budget.
- [ ] **Interactive Terminal UI (`--tui`):** Optional `tput`/ANSI split-pane terminal pager for browsing multi-homonym batches, toggling `+1y / +5y / +10y / +20y` Gaussian overlays live, and comparing two researchers head-to-head ("League-Gap Delta Mode").
- [ ] **Expanded Fractional & Network Impact Metrics:**
  - Fractional and author-position-weighted $h$-index (`h_frac`, `h_lead`) discounting 500-author consortium papers automatically.
  - Co-author Erdős/centrality graph extraction and mentor-lineage $Q$-transfer priors (Ma, Mukherjee & Uzzi, *PNAS*, 2020).
  - Direct Crossref/OpenAlex `funders` & `grants` ingestion to populate `pi_grants_count` deterministically in `--no-llm` mode.
- [ ] **Additional National Qualification Benchmarks (`config/qualifications.tsv`):** Optional country-specific academic promotion threshold overlays (e.g., national habilitation / tenure medians by disciplinary sector) directly inside the ASCII `Benchmark Overlay` table.
