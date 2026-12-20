# Step 5 final audit (seat 100/100)

Snapshot: 2026-12-20 08:35 UTC (14:35 Asia/Dhaka), working tree vs HEAD `8c2139b` ("Step 4 docs close-out"). Static audit only — no local build/test run; CI is the judge for this repo, so every runtime claim below is **unverified** until CI runs on the integrated commit. Other Step 5 seats were still landing files at snapshot time (e.g. `docs/wired/next-gate.md`, `tests/corpus/wired.txt` appeared during this audit), so counts are exact for the snapshot, not a freeze. `.pirbaba-cache/` is excluded as build cache. This file is included in the new-doc count (its own lines are excluded from the line totals). Seat 92 consistency recount after the snapshot: `docs/wired/problems-r26.md` and `verification.md` landed, making 14 new docs, and the `word_boundary2` prefix blocker below was fixed in the runner — counts in the table remain the 08:35 snapshot, per open item 3.

## Verdict

- Selftest runner entries: **39/39** feature modules have an entry (missing: none; extra: none; duplicates: none).
- Entry-to-function prefix match: **38/39** at snapshot, **39/39**
  after the fix below.
  - ~~**BLOCKER** `word_boundary2`: runner called `wordb2_selftest()`
    but the module defines `wb2_selftest`.~~ Fixed in the working
    tree after the snapshot: `scripts/run_feature_selftests.py` now
    lists `('word_boundary2','wb2',1)`. Static check only — CI still
    has to compile it.
- In-binary `--selftest` coverage: **9/39** new modules are wired into `src/main.prr` (`env_api`, `fs_walk`, `memchr_scan`, `pcre2_dl`, `stream_search`, `swar_scan`, `tty_detect`, `unicode_class`, `unicode_fold`); the other 30 are covered only by the per-module runners. `src/main.prr` prints `SELFTEST OK 49/49` (40 pre-Step-5 + 9 new).
- CI wiring (`.github/workflows/ci.yml`, modified): references `run_wired_selftests.py`, `run_feature_selftests.py`, `wired_cases.sh`, `wired_rg_diff.sh`. Not referenced in CI: `wired_flag_audit.sh`, `wired_type_diff.sh`, `wired_bench.sh`, `check_wired_names.sh` — they exist as scripts only; wire them or record them as manual-only.

## Counts: new in Step 5 (untracked vs HEAD)

| Category | New files | New lines | HEAD files | Working-tree files |
|---|---:|---:|---:|---:|
| src modules (`src/*.prr`) | 39 | 23131 | 216 | 255 |
| scripts (`scripts/`) | 7 | 1294 | 23 | 30 |
| bench scripts (`bench/`) | 1 | 393 | 11 | 12 |
| docs (`docs/`) | 12 | 2051 | 61 | 73 |
| test corpus (`tests/`) | 2 | 130 | 100 | 102 |
| **Total new** | **61** | **26999** (excl. this file) | 418 tracked | — |

Modified tracked files: **9** — `.github/workflows/ci.yml`, `completions/_prg`, `completions/prg.bash`, `docs/BENCH.md`, `docs/PARITY.md`, `docs/PIRBABA_PROBLEMS.md`, `man/prg.1`, `src/main.prr`, `tests/corpus/unicode.txt`.

### New scripts

- `bench/wired_bench.sh` (393 lines)
- `scripts/check_wired_names.sh` (161 lines)
- `scripts/run_feature_selftests.py` (68 lines)
- `scripts/run_wired_selftests.py` (66 lines)
- `scripts/wired_cases.sh` (411 lines)
- `scripts/wired_flag_audit.sh` (256 lines)
- `scripts/wired_rg_diff.sh` (180 lines)
- `scripts/wired_type_diff.sh` (152 lines)

### New docs

- `docs/gate-ledger.md` (19 lines)
- `docs/wired/final-audit.md` (this file)
- `docs/wired/fixtures.md` (123 lines)
- `docs/wired/main-wiring-audit.md` (153 lines)
- `docs/wired/next-gate.md` (136 lines)
- `docs/wired/pcre2.md` (202 lines)
- `docs/wired/release-notes.md` (176 lines)
- `docs/wired/speed.md` (309 lines)
- `docs/wired/streaming.md` (252 lines)
- `docs/wired/types-flags.md` (364 lines)
- `docs/wired/unicode.md` (231 lines)
- `docs/wired/workaround-removal.md` (86 lines)

### Other new files

- `tests/corpus/streaming.txt` (70 lines)
- `tests/corpus/wired.txt` (60 lines)

## Selftest entry check — all feature modules

Method: module list = new `src/*.prr` vs HEAD; entry = row in `scripts/run_wired_selftests.py` (19) or `scripts/run_feature_selftests.py` (20); defined = `kaj <name>_selftest(` in the module; in-binary = `SELFTEST MODULE FAIL <module>` dispatch in `src/main.prr`. Expected = value the runner requires on full pass (1 for boolean selftests, pass-count for the rest).

| Module | Runner | Entry calls | Expected | Module defines | Prefix ok | In-binary | Lines |
|---|---|---|---:|---|---|---|---:|
| `binary_notice` | run_feature_selftests.py | `binnotice_selftest` | 1 | `binnotice_selftest` | yes | no | 463 |
| `buffered_out` | run_feature_selftests.py | `bufout_selftest` | 1 | `bufout_selftest` | yes | no | 328 |
| `capture_replace` | run_feature_selftests.py | `caprep_selftest` | 18 | `caprep_selftest` | yes | no | 573 |
| `cli_args` | run_wired_selftests.py | `cliargs_selftest` | 12 | `cliargs_selftest` | yes | no | 498 |
| `config_file` | run_feature_selftests.py | `cfgfile_selftest` | 1 | `cfgfile_selftest` | yes | no | 814 |
| `crlf_mode` | run_feature_selftests.py | `crlfmode_selftest` | 1 | `crlfmode_selftest` | yes | no | 472 |
| `debug_trace` | run_feature_selftests.py | `dbgtrace_selftest` | 15 | `dbgtrace_selftest` | yes | no | 667 |
| `encoding_detect` | run_feature_selftests.py | `encdet_selftest` | 1 | `encdet_selftest` | yes | no | 410 |
| `engine_select` | run_feature_selftests.py | `engsel_selftest` | 12 | `engsel_selftest` | yes | no | 969 |
| `env_api` | run_wired_selftests.py | `envapi_selftest` | 1 | `envapi_selftest` | yes | yes | 253 |
| `flag_surface` | run_wired_selftests.py | `flagsurf_selftest` | 1 | `flagsurf_selftest` | yes | no | 806 |
| `fs_stat` | run_wired_selftests.py | `fsstat_selftest` | 10 | `fsstat_selftest` | yes | no | 480 |
| `fs_walk` | run_wired_selftests.py | `fswalk_selftest` | 1 | `fswalk_selftest` | yes | yes | 446 |
| `glob_brace` | run_feature_selftests.py | `globbrace_selftest` | 1 | `globbrace_selftest` | yes | no | 620 |
| `hyperlink_fmt2` | run_feature_selftests.py | `hyper2_selftest` | 12 | `hyper2_selftest` | yes | no | 1159 |
| `inline_flags` | run_feature_selftests.py | `inflag_selftest` | 18 | `inflag_selftest` | yes | no | 717 |
| `json_stats` | run_feature_selftests.py | `jsonstat_selftest` | 10 | `jsonstat_selftest` | yes | no | 930 |
| `memchr_scan` | run_wired_selftests.py | `memchr_selftest` | 1 | `memchr_selftest` | yes | yes | 196 |
| `mmap_file` | run_wired_selftests.py | `mmapf_selftest` | 1 | `mmapf_selftest` | yes | no | 381 |
| `mmap_flag` | run_feature_selftests.py | `mmapflag_selftest` | 1 | `mmapflag_selftest` | yes | no | 353 |
| `mutable_state` | run_wired_selftests.py | `mutstate_selftest` | 1 | `mutstate_selftest` | yes | no | 309 |
| `null_data` | run_feature_selftests.py | `nulldata_selftest` | 1 | `nulldata_selftest` | yes | no | 503 |
| `one_filesystem` | run_feature_selftests.py | `onefs_selftest` | 1 | `onefs_selftest` | yes | no | 497 |
| `passthru_mode` | run_feature_selftests.py | `passthru_selftest` | 1 | `passthru_selftest` | yes | no | 292 |
| `pcre2_dl` | run_wired_selftests.py | `pcre2dl_selftest` | 1 | `pcre2dl_selftest` | yes | yes | 637 |
| `process_api` | run_wired_selftests.py | `procapi_selftest` | 12 | `procapi_selftest` | yes | no | 571 |
| `separator_flags` | run_feature_selftests.py | `sepflag_selftest` | 1 | `sepflag_selftest` | yes | no | 760 |
| `signal_api` | run_wired_selftests.py | `sigapi_selftest` | 1 | `sigapi_selftest` | yes | no | 155 |
| `stats_report` | run_feature_selftests.py | `statsrep_selftest` | 1 | `statsrep_selftest` | yes | no | 849 |
| `std_regex_probe` | run_wired_selftests.py | `stdrx_selftest` | 1 | `stdrx_selftest` | yes | no | 558 |
| `stream_reader` | run_wired_selftests.py | `stream_selftest` | 1 | `stream_selftest` | yes | no | 867 |
| `stream_search` | run_wired_selftests.py | `streamsearch_selftest` | 1 | `streamsearch_selftest` | yes | yes | 1263 |
| `swar_scan` | run_wired_selftests.py | `swar_selftest` | 1 | `swar_selftest` | yes | yes | 358 |
| `tty_detect` | run_wired_selftests.py | `tty_selftest` | 1 | `tty_selftest` | yes | yes | 632 |
| `type_registry` | run_wired_selftests.py | `typereg_selftest` | 27 | `typereg_selftest` | yes | no | 661 |
| `unicode_class` | run_wired_selftests.py | `uniclass_selftest` | 1 | `uniclass_selftest` | yes | yes | 567 |
| `unicode_fold` | run_wired_selftests.py | `unifold_selftest` | 1 | `unifold_selftest` | yes | yes | 726 |
| `unrestricted_mode` | run_feature_selftests.py | `unrestr_selftest` | 1 | `unrestr_selftest` | yes | no | 542 |
| `word_boundary2` | run_feature_selftests.py | `wb2_selftest` (fixed post-snapshot) | 1 | `wb2_selftest` | yes | no | 849 |

## Open items for the integrator

1. ~~Fix the `word_boundary2` selftest prefix mismatch~~ — done in
   the working tree (runner prefix now `wb2`); CI compile still owed.
2. Decide CI wiring for `wired_flag_audit.sh`, `wired_type_diff.sh`, `wired_bench.sh`, `check_wired_names.sh` (present, not in CI).
3. Re-run this count after all seats land / before the consolidated push; the wave was still adding files at snapshot time.
4. Runtime verdict (selftests actually passing, rg_diff, bench) is CI's — nothing here was built or run locally, per this repo's CI-only law.
