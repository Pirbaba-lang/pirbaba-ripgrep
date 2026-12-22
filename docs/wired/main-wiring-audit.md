# Step 5 seat 74 — `src/main.prr` memchr + selftest-49 wiring audit

Scope: only the `memchr_scan` wiring in `src/main.prr` and the
`--selftest` 49-module wiring in `selftest_chalao()`. Static audit
only — this repo is CI-verified, no local build was run, so every
behaviour claim below is **unverified until CI is green** on a commit
containing the wiring plus the two fixes in §3. Line numbers are for
the working tree at audit time (uncommitted Step 5 wiring included).

## 1. Memchr wiring as found

- Import: `byabohar memchr_scan;` at `src/main.prr:30`, alongside the
  other eight Step 5 wired modules (lines 30–38).
- Only production call site: `search_buf()` line 3617, inside the
  whole-file required-literal prefilter:

  ```
  jodi flag_ache(g, 128) == 0 {        // not -v
    jodi g_get(g, 384) == 0 {          // not --files-without-match
    jodi flag_ache(g, 8) == 0 {        // not -c
    jodi g_get(g, 376) == 0 {          // not --count-matches
    jodi g_get(g, 224) >= 2 {          // pre_len >= 2
      jodi g_get(g, 248) == 0 {        // eff_icase == 0
        jodi memchr_find(buf, len, byte_at(g_get(g, 216), 0)) < 0 { ferot 0; }
      }
      jodi lit_search_tbl(...) < 0 { ferot 0; }
  ```

  i.e. SWAR-scan the whole buffer for the first byte of the required
  literal (`pre`, G 216/224, built by `extract_prefilter()`); absent
  ⇒ return 0 matches without the line loop. The guard set is right:
  `-v`, `-c`, `--count-matches` and `--files-without-match` all
  produce output/side effects for a zero-match file, so they must not
  take the early return, and they don't. `-l`/`-q`/context/heading
  produce nothing for zero matches, so skipping is safe for them.
- `memchr_find(addr, len, byte)` contract matches the call:
  first index or `-1`, `addr <= 0`/`len <= 0` ⇒ `-1` (empty buffer
  correctly yields 0 matches), byte masked to 8 bits, never reads
  past `len`. `byte_at(g_get(g, 216), 0)` is safe because the
  `pre_len >= 2` guard implies `pre` was allocated and filled by
  `extract_prefilter()` (fixed-string path copies the whole pattern;
  regex path only sets `best_len` from a real literal run; depth-0
  alternation zeroes `pre_len`).
- Required-literal soundness spot-checks: `ab+cd`, `ab*cd`,
  `(ab|cd)ef`, `[a]bc`, `\.ab`, `ab{0,}c` all yield a literal that
  every match must contain, or `pre_len < 2`. Smart-case/`-i` fold
  into `eff_icase` (G 248) in `setup_search()`, and memchr is skipped
  when it is 1 — exact-byte search would be wrong there. (Skipping
  even when the first pre byte is a digit/punctuation is a missed
  optimisation, not a defect.)
- Not wired, by design or omission (perf only, no correctness
  effect): `--json` (`search_buf_json`, line 3272) and
  `-U/--multiline` (`search_buf_multi`, line 3418) return before the
  prefilter, so memchr never runs there; the per-line prefilter in
  `line_match()` (pre_len >= 1) still uses `lit_search_tbl` only.
  When the first byte is present but the full literal is not, memchr
  is an extra scan on top of `lit_search_tbl`; when absent it
  replaces a BMH scan with a SWAR scan. Net speed is a bench
  question, not audited here.

## 2. Selftest-49 wiring as found

- `selftest_chalao()` (line 254) calls exactly **49** modules:
  20 `st_*` + 20 `st2_*` + 9 wired (`memchr_selftest`,
  `swar_selftest`, `streamsearch_selftest`, `unifold_selftest`,
  `uniclass_selftest`, `pcre2dl_selftest`, `fswalk_selftest`,
  `envapi_selftest`, `tty_selftest`, lines 336–353). No duplicates,
  49 matching `SELFTEST MODULE FAIL <name>` labels, denominator
  consistent in all three places (`mot == 49`, `SELFTEST OK 49/49`,
  `SELFTEST FAIL n/49`). Exit 0 on 49/49, 1 otherwise, propagated
  unchanged by `mul_asol()` line 4538 (`pat_idx == -3`).
- Each of the 9 wired selftest functions exists exactly once in its
  module with the called name; all 9 modules are imported
  (lines 30–38). `st2_memchr` (old model) and `memchr_scan` (real
  SWAR) are distinct modules, both counted — intended.
- Sum-based counting (`mot = mot + r`) is safe **today**: every one
  of the 49 functions returns only literal `0`/`1`, or an `ok`/
  `thik_ache` variable initialised to 1 and only ever assigned 0
  (checked statically for all 49). No module returns a pass count,
  so no `2 + 0` compensation can fake 49/49. Latent fragility, not
  a present bug: the FAIL label prints only on `r == 0`, so a future
  module returning e.g. 12 (as `fs_stat`/`cli_args`/`process_api`
  selftests do per `scripts/run_wired_selftests.sh`) wired in
  naively would break the total and could mask a real failure.
  Whoever wires those must normalise to 0/1 or change the counter.
- 49 is not "all Step 5 modules": the per-module runners list 39
  (19 in `scripts/run_wired_selftests.sh` + 20 in
  `scripts/run_feature_selftests.sh`); only 9 are in `--selftest`.
  Of the wired 19, 10 (`fs_stat`, `cli_args`, `signal_api`,
  `mmap_file`, `stream_reader`, `process_api`, `type_registry`,
  `flag_surface`, `mutable_state`, `std_regex_probe`) are not
  imported by `main.prr` yet, and none of the feature 20 is. That
  is other seats' wiring, noted here only so 49/49 is not misread
  as 39/39 (see `docs/wired/final-audit.md`).
- `--selftest` dispatch: recognised only before the pattern
  (`apply_long_bool` → `-3`, `process_tokens` returns immediately);
  after `--` it is a pattern; trailing args after `--selftest` are
  ignored, same as `--help`/`--version`. A `--selftest` line in the
  config file is swallowed by `load_config()` (only `-1` propagates),
  so config cannot trigger it. No defect.

## 3. Clear bugs found and fixed (main.prr only)

### 3.1 Inline `(?i)`/`(?x)` defeats the exact prefilter — wrong skips

`eff_icase` (G 248) reflects only `-i`/`-S`/case-mode flags. The
regex engine also supports inline flags (`(?i)`, `(?x)`, …), which
`extract_prefilter()` ignored. Pattern `(?i)AB` extracts required
literal `AB` with `eff_icase == 0`, so memchr searched the buffer
for exact `A` and a file containing only `ab` was skipped with
0 matches — a wrong result. (`A(?i)BC` likewise via pre `BC`;
`(?x)a b` via pre `a b`.) The pre-existing `lit_search_tbl`
prefilter had the same hole; memchr inherited it.

Fix (`extract_prefilter()`, lines 2160–2195): on the non-fixed path,
scan for a `(?` group whose flag segment (up to `)` or `:`) contains
`i` or `x`; if found, set `pre_len = 0`, disabling both the
whole-file and per-line prefilters. Fixed-string mode returns before
the scan, so a literal `(?i)` pattern under `-F` keeps its
prefilter. False positives (escaped `\(\?i`, `[(?i)]`, named group
with `i`/`x` in the name, `(?-i)`) only lose the optimisation.

### 3.2 Prefilter early return skipped `--stats` files/bytes

Both prefilter returns (`ferot 0`) bypassed the stats increment at
the end of `search_buf()` (G 712 files, 720 bytes, 728 lines), so a
prefilter-skipped file counted as neither searched nor read — while
the same search with `-c` (prefilter disabled by the guard) counted
it. `--stats` therefore under-reported, inconsistently by mode.
`--json`/multiline paths always count, so they disagreed too.

Fix (`search_buf()`, lines 3612–3628): both the memchr return and
the `lit_search_tbl` return now add 1 to G 712 and `len` to G 720
before returning (lines/matches are 0 by construction). Parallel
workers merge clone stats the same way, so `-j` stays consistent.

## 4. Observed, not fixed (outside this seat's scope)

- `-q` early return inside the `search_buf()` match loop
  (`g_get(g, 624)`) also skips that file's stats increment.
  Pre-existing, unrelated to memchr; left for the stats owner.
- Memchr not applied to `--json`/multiline/per-line paths (§1) and
  the `r == 0`-only FAIL label (§2): perf/robustness notes, no
  present incorrectness.

## 5. Verification

Static only: call/label/import counts and return-value contracts
checked by script over `src/main.prr` and the 49 module files;
guard logic read against `extract_prefilter()`/`setup_search()`.
No local build or run (CI-only repo). Suggested CI cases to add
with the wiring commit: `(?i)AB` and `(?x)a b` against a lowercase /
space-free file must match; `--stats` on a no-match file with a
>= 2-byte literal pattern must report 1 file searched and its byte
count, identical with and without `-c`; `--selftest` must print
`SELFTEST OK 49/49` and exit 0.
