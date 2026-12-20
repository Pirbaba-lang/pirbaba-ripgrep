# Step 5 release notes — DRAFT, not released

> **Status: draft. Step 5 is not released, not committed, and not
> CI-proven.** Everything below describes the Step 5 working tree on
> top of Step 4 (`8c2139b`, CI run 50592976351 green, Pirbaba 0.11.0:
> rg_diff 122/122 + 16/16, 6.0× small / 26.45× large slower than
> rg 15.1.0). Those are Step 4's measured numbers — **no Step 5 CI
> run, rg_diff count, or bench number exists yet**, and none may be
> quoted until CI produces it on the exact Step 5 commit. This draft
> becomes release notes only when the verification table at the end
> is filled in from that run. Written is not working; module counts
> are not progress.

Step 5's gate (see `docs/gate-ledger.md`): move the Step 4
model-only rows — PCRE2 FFI, full Unicode, true streaming,
SIMD/memchr — into the shipped binary, and remove the R1–R22
workarounds using Pirbaba 0.11 std APIs. At draft time that gate is
**not met**: most Step 5 work is real modules standing next to the
binary, not yet swapped into its live paths. The honest split
follows.

## Actually in the binary (`src/main.prr`)

- **SWAR memchr prefilter.** `memchr_find` (`src/memchr_scan.prr`,
  word-at-a-time byte scan using the 0.11 bitwise operators — SWAR,
  not SIMD) is called from `search_buf()` as a first-byte gate on
  the required-literal prefilter: if the literal's first byte is
  absent from the whole buffer, the file is skipped without the
  line loop. Guards keep `-v`, `-c`, `--count-matches` and
  `--files-without-match` off the early return, and the gate is
  skipped under case-insensitive search. Not applied to `--json`,
  `-U/--multiline`, or the per-line prefilter. Speed effect
  **unmeasured** — when the first byte is present but the full
  literal is not, this is an extra scan on top of the existing
  BMH prefilter.
- **Inline-flag prefilter fix.** A pattern containing an inline
  `(?i)` or `(?x)` group now disables the exact-literal prefilter
  (`pre_len = 0`). Previously `(?i)AB` extracted required literal
  `AB` with case-insensitivity off in the prefilter, so a file
  containing only `ab` was wrongly skipped with 0 matches. The hole
  pre-existed in the BMH prefilter; the memchr gate inherited it.
  False positives (escaped or in-class `(?i`, named groups with
  `i`/`x` in the name) only lose the optimisation.
- **`--stats` prefilter fix.** Both prefilter early returns now
  count the skipped file in `--stats` files/bytes. Previously a
  prefilter-skipped file counted as neither searched nor read,
  while the same search with `-c` counted it.
- **Selftest 40/40 → 49/49.** Nine Step 5 modules are imported by
  `main.prr` and run under `--selftest`: `memchr_scan`,
  `swar_scan`, `stream_search`, `unicode_fold`, `unicode_class`,
  `pcre2_dl`, `fs_walk`, `env_api`, `tty_detect`. Imported and
  selftested is not the same as wired into search behaviour — of
  the nine, only `memchr_scan` has a production call site today.
  Audit: `docs/wired/main-wiring-audit.md`.

## Written and selftested standalone, not yet live in the binary

39 new `src/*.prr` modules, each with a selftest, run per-module in
CI by `scripts/run_wired_selftests.py` (19 modules) and
`scripts/run_feature_selftests.py` (20 modules). These use real
Pirbaba 0.11 std APIs where the Step 3/4 `st3_*`/`st4_*` modules
were numeric models — but until the swap into `main.prr` lands and
CI parity holds, the old path is still the live path:

- **Workaround replacements (R1–R22):** 13 rows have a wired
  replacement module (R1, R3–R7, R11–R13, R15, R18–R20 — std `fs`
  walk/stat/mmap, std args, env, process, signal, tty, mutable
  statics, real bitwise ops, Unicode, SWAR). Main swap pending for
  most (R13's `memchr_find` is the one production call;
  R1/R15/R18/R19 are imported selftest-only); `main.prr` still
  carries its raw-`systemcall` sites. R17 is a wired dlopen probe,
  selftest-only in main, `-P` search not wired (below).
  R2/R9/R10/R14/R16/R22 remain model/probe (std-regex probe only,
  own NFA engine still live); R8/R21 are compiler-fix rows awaiting
  repro-flip verification on released 0.11. Per-row accounting:
  `docs/wired/workaround-removal.md`. No workaround may be deleted
  before its replacement is CI-proven in the binary.
- **Streaming:** `stream_reader` (chunked line reader with carry)
  and `stream_search` (literal search state machine) exist with
  selftests; design and integration points in
  `docs/wired/streaming.md`. Neither is the file/stdin/`--pre` read
  path yet — whole-file read and ≥1 MiB mmap remain live, so peak
  memory is still O(file size) and nothing prints before EOF on
  stdin.
- **Unicode:** `unicode_fold` (simple 1:1 folding, incl. µ→μ,
  ſ→s, ς→σ) and `unicode_class` (`\p{L}`, `\p{N}`, `\p{Lu}`, word
  class) on std `unicode` 15.0.0 full-codespace tables; see
  `docs/wired/unicode.md`. The `-i`/`-S`/`\p{...}`/`\w` behaviour
  swap is pending, so shipped folding/classes are still the
  Step 3/4 ASCII + Latin-1 subset. Known divergences (e.g.
  `\p{N}` is Nd-only) are named in the module docs.
- **PCRE2:** `pcre2_dl` is a real dlopen probe of system
  `libpcre2-8` — symbol resolution (12 required of 14), caching,
  and small `pcre2_config_8`/error-message calls in its selftest;
  see `docs/wired/pcre2.md`. It compiles and matches **nothing**:
  std `dl` calls stop at 3 arguments, `pcre2_compile_8` takes 6
  and `pcre2_match_8` takes 7. `-P` behaviour is unchanged —
  lookaround/backreferences still exit 2 "PCRE2 unavailable",
  never faked.
- **Types and flags:** `type_registry` (48 records; upstream has
  200+) and `flag_surface` (model of the remaining flag surface)
  added; see `docs/wired/types-flags.md`. Full type-registry and
  flag parity still missing. `capture_replace` and `inline_flags`
  likewise exist standalone; nested/alternation capture spans and
  full inline-flag scoping remain unproven in the binary.
- **Feature modules:** `binary_notice`, `passthru_mode`,
  `null_data`, `one_filesystem`, `mmap_flag`, `buffered_out`,
  `debug_trace`, `separator_flags`, `unrestricted_mode`,
  `encoding_detect`, `stats_report`, `config_file`,
  `hyperlink_fmt2`, `engine_select`, `word_boundary2`,
  `crlf_mode`, `glob_brace`, `json_stats` — written and
  selftested, not parsed or dispatched by `main.prr`.

## Docs, completions, man — ahead of the binary

`docs/wired/` (speed, streaming, unicode, pcre2, types-flags,
workaround-removal, main-wiring-audit, verification, fixtures,
problems-r26, final-audit, next-gate, these notes),
`docs/gate-ledger.md`, the
Step 5 sections of `docs/PARITY.md` and `docs/BENCH.md` (bench
section is an explicit placeholder: **Step 5 bench not yet
measured**), expanded `tests/corpus/unicode.txt` and new
`tests/corpus/streaming.txt`.

Warning: the shell completions and `man/prg.1` already advertise
Step 5 flags (`--passthru`, `--null-data`, `--one-file-system`,
`--mmap`/`--no-mmap`, `--buffered`) that `main.prr` does not parse
yet. Shipping them as-is would document flags the binary rejects.
Either wire the flags or hold the completion/man changes until
they match the binary.

## CI additions (written, not yet run on this tree)

- Wired + feature per-module selftests
  (`scripts/run_wired_selftests.py`,
  `scripts/run_feature_selftests.py`).
- `scripts/wired_cases.sh` and `scripts/wired_rg_diff.sh` against
  the built binary; `scripts/wired_flag_audit.sh` and
  `scripts/wired_type_diff.sh` exist as audits.
- `bench/wired_bench.sh` for the wired paths (memchr reject,
  streaming-shaped input, Unicode) vs reference rg. No result
  recorded anywhere yet.

## Problems logged

R23–R25 were fixed in pirbaba-lang main, unreleased at Step 5
launch. New **candidates** R26–R36 are written up in
`docs/wired/problems-r26.md`, unverified until CI; only R26–R28
also have short entries in `docs/PIRBABA_PROBLEMS.md` so far: R26
(reserved-word expansion may break the new modules, as R23 broke
24), R27 (expanded-source limit risk returns at Step 5 scale, cf.
R22), R28 (std `dl` call-arity ceiling blocks real PCRE2 compile/
match, cf. R17), R29–R36 (std gaps: atime/ctime, `&lekha`
coercion, process `nijlekha` variant, `dlerror`, Unicode coverage,
mutable-static threading, `dir_prokar` kinds, fd streaming). None
is a proven compiler bug yet; each needs a minimal repro confirmed
in CI on released Pirbaba before it is forwarded as a real
R-number.

## Known limits carried into Step 5

Unchanged from Step 4 unless stated above: subset type registry,
capture-span subset, JSON elapsed/bytes_printed zeroed, explicit
binary files print matching lines where rg prints a notice, no
full completions/man parity, licence not chosen. Speed remains
Step 4's measured 6.0×/26.45× slower than rg until a Step 5 bench
says otherwise — no speed improvement is claimed for Step 5.

## Verification — to fill from CI before this draft ships

| Check | Step 5 result |
|---|---|
| Commit | _pending_ |
| CI run (Pirbaba version) | _pending_ |
| `--selftest` | _pending (expect `SELFTEST OK 49/49`)_ |
| Wired selftests (19) / feature selftests (20) | _pending_ |
| rg_diff (Step 4 suites + wired) | _pending (must not drop below 122/122 + 16/16)_ |
| Wired cases | _pending_ |
| Bench vs rg (small / large, fixtures named) | _pending — no claim until measured_ |
| Gate checklist (`docs/gate-ledger.md`) | all boxes still unchecked at draft time |

Until every row above is filled from a green CI run on the exact
commit, the correct summary of Step 5 is: **memchr prefilter and
two correctness fixes in the binary, 39 real modules beside it,
gate not yet met, everything unverified.**
