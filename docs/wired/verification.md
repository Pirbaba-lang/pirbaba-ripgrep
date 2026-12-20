# Step 5 verification checklist — gate items mapped to CI steps

Seat 83/100. This is the checklist for closing the Step 5 gate in
`docs/gate-ledger.md`:

> Move model-only to WIRED in shipped binary + remove R1–R22 workarounds
> with Pirbaba 0.11 std APIs.

**Proof rule (unchanged):** GitHub Actions CI is the judge. Nothing in
this file is proven by a local build, a module existing, a selftest
existing, or a doc claiming it. A box is ticked only from a named CI run
on the exact commit being gated, with the step name and the counts/ratios
copied from that run's log into the sign-off block at the end.

**How to read the Status column:**

| Status | Meaning |
|---|---|
| **Gating** | Step runs without `\|\| true`; failure fails the CI job. |
| **Report-only** | Step/command ends in `\|\| true`; output is evidence to read, never proof by itself. A human must copy the number and judge it. |
| **Not in CI yet** | Script/doc exists in the tree but `.github/workflows/ci.yml` does not run it. Until it is added to CI (in the consolidated push), the gate item it covers is **unproven**, however good the script looks. |
| **Human gate** | No CI step can tick this. The user's eyes / explicit ruling close it. |

CI step names below are copied verbatim from `.github/workflows/ci.yml`
(single job `pirbaba-ripgrep`, `ubuntu-latest`, on push to `main` and on
pull requests). If a step is renamed, update this file in the same commit.

---

## 1. Baseline — Steps 1–4 must not regress

Step 5 wiring that breaks an earlier gate is not progress. All of these
must be green **in the same run** as the Step 5 evidence, not borrowed
from an older run.

| # | Check | CI step (exact name) | Command | Status |
|---|---|---|---|---|
| 1.1 | Released Pirbaba installs; version stated in log | `Install latest released Pirbaba`, then `Pirbaba version (state which release CI got)` | `install.sh` from `pirbaba-lang/main`; `pirbaba version` | Gating |
| 1.2 | Every module compiles with per-module diagnostics | `Module compile checks (per-module diagnostics)` | `scripts/check_modules.sh` | Gating |
| 1.3 | Shipped binary builds from Banglish source | `Build pirbaba-ripgrep (Banglish source)` | `pirbaba build src/main.prr pirbaba-ripgrep` | Gating |
| 1.4 | In-binary + Step 3 module selftests (step name still says 40; the binary now prints `SELFTEST OK 49/49` — rename the step or expect the stale name in the log) | `Selftest (40 in-binary + 81 Step 3 modules)` | `scripts/selftest.sh`, `scripts/run_st3_selftests.py` | Gating |
| 1.5 | Step 1–2 behaviour cases | `Test cases (60)` | `scripts/run_cases.sh` | Gating |
| 1.6 | Required docs present and non-empty | `Docs check` | `scripts/check_docs.sh` | Gating |
| 1.7 | Corpus fixtures intact | `Corpus stats` | `scripts/corpus_stats.sh` | Gating |
| 1.8 | Parity vs reference `rg` (Step 4 baseline: 122/122 + 16/16 — must not drop) | `Diff vs reference ripgrep` | `scripts/rg_diff.sh` (installs `ripgrep` via apt; `rg --version` in log) | Gating |
| 1.9 | Step 3 cases, JSON shape, PCRE2 probe (see §3.5) | `Step 3 cases + JSON check + PCRE2 probe` | `scripts/step3_cases.sh`, `scripts/step3_json_check.sh` | Gating |
| 1.10 | Step 4 module selftests | `Step 4 selftests (84 modules, per-module binaries)` | `scripts/run_st4_selftests.py` | Gating |
| 1.11 | Step 4 cases + rg diff | `Step 4 cases + rg diff + audits (report-only)` | `scripts/step4_cases.sh`, `scripts/step4_rg_diff_cases.sh` | Gating (cases/diff); the two audits in the same step are Report-only — see §3.6 |
| 1.12 | Parallel output identical to `-j1` (sorted merge) | `Benchmark vs reference rg (measured ratio, honest)` | `cmp /tmp/prg-j1.out /tmp/prg-j4.out` inside that step | Gating for the `cmp` line only; the bench ratios in the same step are Report-only — see §3.4 |

- [ ] 1.1–1.12 all green in one run; run ID + commit recorded in §5.
- [ ] Pirbaba version and `rg --version` copied from the log (a run that
      silently picked up a different Pirbaba release is a different proof).
- [ ] `rg_diff` count ≥ Step 4 baseline (122/122 + 16/16). Any drop is
      named case-by-case, never averaged away.

---

## 2. Step 5 wired evidence — the two new CI steps

| # | Check | CI step (exact name) | Command | Status |
|---|---|---|---|---|
| 2.1 | Wired-module selftests (19 modules: `fs_walk`, `fs_stat`, `cli_args`, `env_api`, `tty_detect`, `signal_api`, `memchr_scan`, `mmap_file`, `stream_reader`, `process_api`, `pcre2_dl`, `unicode_fold`, `unicode_class`, `swar_scan`, `type_registry`, `flag_surface`, `stream_search`, `mutable_state`, `std_regex_probe`) | `Wired selftests (feature modules)` | `scripts/run_wired_selftests.py` | Gating |
| 2.2 | Feature-module selftests (20 modules: `capture_replace`, `inline_flags`, `json_stats`, `binary_notice`, `passthru_mode`, `null_data`, `one_filesystem`, `mmap_flag`, `buffered_out`, `debug_trace`, `separator_flags`, `unrestricted_mode`, `encoding_detect`, `stats_report`, `config_file`, `hyperlink_fmt2`, `engine_select`, `word_boundary2`, `crlf_mode`, `glob_brace`) | `Wired selftests (feature modules)` | `scripts/run_feature_selftests.py` | Gating |
| 2.3 | Wired behaviour in the shipped binary (streaming-shaped input, Unicode subset, case precedence, honest PCRE2 refusal, types, flag basics). No skip-if-absent: a missing behaviour FAILs. Final line `WIRED CASES <passed>/<total>` | `Wired cases + rg diff` | `scripts/wired_cases.sh` | Gating |
| 2.4 | Wired behaviour diffed against reference `rg` (Unicode fold/class/column/byte-offset, streaming, types, flag surface) | `Wired cases + rg diff` | `scripts/wired_rg_diff.sh` | Gating |

- [ ] 2.1 full count in log (no `FAIL compile` / `FAIL missing` lines).
- [ ] 2.2 full count in log.
- [ ] 2.3 `WIRED CASES n/n` with n copied to §5 — a partial count is a
      failed gate item, not a percentage to round up.
- [ ] 2.4 pass count copied to §5; every failing case named.

> Selftests (2.1/2.2) prove a module in a per-module binary. They do
> **not** prove the module is wired into `src/main.prr`'s search path.
> Wiring is proven only by 2.3/2.4 (behaviour of the shipped binary)
> plus the per-item checks in §3. A green 2.1 with a red or absent 2.3
> means "model", not "wired" — the exact distinction Step 5 exists to close.

---

## 3. Gate items, one by one

Gate wording is from `docs/gate-ledger.md` §Step 5 gate. Each item lists
its proving CI step(s), what to copy from the log, and what CI does
**not** prove.

### 3.1 Workaround removal per-item CI-proven

Reference: `docs/wired/workaround-removal.md` (R1–R22 accounting:
13 wired-module/main-swap-pending — R13's `memchr_find` already a
production call, R1/R15/R18/R19 selftest-only imports — 1 wired
probe (R17, selftest-only), 6 model-only, 2 compiler-fix; re-read
it at gate time, counts move).

| Evidence | CI step | Status |
|---|---|---|
| Replacement module compiles + selftests | `Module compile checks (per-module diagnostics)`; `Wired selftests (feature modules)` (2.1/2.2) | Gating |
| Behaviour unchanged after the swap | `Test cases (60)`; `Diff vs reference ripgrep`; `Step 4 cases + rg diff + audits (report-only)`; `Wired cases + rg diff` (2.3/2.4) | Gating |
| Speed rows (R3/R7/R13) do not regress | `Benchmark vs reference rg (measured ratio, honest)` | Report-only — ratio judged by human, see §3.4 |
| The raw workaround route is actually deleted from `src/main.prr` (not bypassed behind a flag) | — no CI step greps for this | **Human gate** (diff review per R-item) |
| R-item closed in `docs/PIRBABA_PROBLEMS.md` with removal commit + green run appended | — | **Human gate** (doc edit in the same consolidated push) |

- [ ] Each R-item claimed removed is listed individually in §5 with:
      swap commit, the CI run that proved it, and confirmation the old
      route is deleted. "R1–R22 done" as one line is not acceptable.
- [ ] Model-only rows (regex adoption, diagnostics, thread sharing,
      expanded-source limit, R22 now partial fold-back 49/49 with 30
      modules still per-module — whichever still stand at gate time) are
      named as **still live workarounds**, not silently dropped from
      the count. 22 in = 22 accounted for, always.
- [ ] Compiler-fix rows (no API to adopt) verified by behaviour, not by
      mass un-swapping correct code.

### 3.2 Streaming chunked search wired

Reference: `docs/wired/streaming.md` (§6 verification gates),
`src/stream_reader.prr`, `src/stream_search.prr`.

| Evidence | CI step | Status |
|---|---|---|
| `stream` / `streamsearch` selftests incl. small-chunk boundaries (split at every offset, chunk = 1, line > chunk, CRLF split, no trailing newline, empty file) | `Wired selftests (feature modules)` (2.1) | Gating |
| Streaming-shaped input in shipped binary: stdin, `-`, no trailing newline, many-line and long-line files | `Wired cases + rg diff` → `scripts/wired_cases.sh` (2.3) | Gating |
| Chunk-spanning lines, CRLF, stdin diffed vs `rg` | `Wired cases + rg diff` → `scripts/wired_rg_diff.sh` (2.4) | Gating |
| Chunk-boundary match placement + stdin streaming under timing/correctness gate | `bench/wired_bench.sh` (`stream-file`, `stream-stdin`) | **Not in CI yet** |
| Bounded memory: peak RSS on a file ≫ chunk size vs the §4 formula in `docs/wired/streaming.md` | — no CI step measures RSS | **Not in CI yet / Human gate** |
| Early-exit (`-q`/`-l`/`-m 1`), `--byte-offset` and context across a chunk boundary, NUL after sniff window | partially in 2.3/2.4 — confirm each case exists in the scripts at gate time | Gating only for cases actually present |

- [ ] 2.1 stream modules green; 2.3/2.4 streaming cases green.
- [ ] No doc (README, `docs/PARITY.md`, man page) claims streaming for a
      path that still whole-file-reads. Paths not yet streamed are named.
- [ ] Memory claim is either measured (number + method in §5) or stated
      as unmeasured. "Chunked" alone is not a memory bound.

### 3.3 Unicode tables/folding wired

Reference: `docs/wired/unicode.md`, `src/unicode_fold.prr`,
`src/unicode_class.prr`. Known subset limits stated there (simple 1:1
folding; `\p{N}` is Nd-only) bound what may be claimed.

| Evidence | CI step | Status |
|---|---|---|
| `unifold` / `uniclass` selftests (fold map incl. sigma/micro-sign/long-s, class membership, invalid UTF-8) | `Wired selftests (feature modules)` (2.1) | Gating |
| UTF-8 literals, Latin-1 folding, `\p{L}`/`\p{N}` subset, `-i`/`-S`/`-s` precedence, `(?i)`, `-F -i` in shipped binary | `Wired cases + rg diff` → `scripts/wired_cases.sh` (2.3) | Gating |
| Fold/class/column/byte-offset diffed vs `rg` | `Wired cases + rg diff` → `scripts/wired_rg_diff.sh` (2.4) | Gating |
| Unicode literal/class/fold workloads correct + timed | `bench/wired_bench.sh` (`unicode-literal`, `unicode-class-Lu`, `unicode-class-N`, `unicode-fold-sigma`) | **Not in CI yet** |

- [ ] 2.1 unicode modules green; 2.3/2.4 unicode cases green.
- [ ] Claim wording matches the subset actually proven. In particular
      `\p{N}` must not be quoted as full-`\p{N}` parity (Nd-only), and
      folding must not be quoted as full case folding (simple 1:1).
- [ ] `(?i)`/`(?x)` interaction with the literal prefilter covered by a
      case (see `docs/wired/main-wiring-audit.md` §3.1) — a wrong skip
      here is a silent wrong answer, the worst failure class.

### 3.4 SIMD/memchr scan wired + measured

Reference: `docs/wired/speed.md` (§6.3 gates), `docs/wired/main-wiring-audit.md`,
`src/memchr_scan.prr`, `src/swar_scan.prr`. Note the honest naming: the
scan is SWAR (word-at-a-time); "SIMD" may be claimed only if/when a real
SIMD path is what CI measured.

| Evidence | CI step | Status |
|---|---|---|
| `memchr` / `swar` selftests (haszero mask, bounds: never reads past `len`) | `Wired selftests (feature modules)` (2.1) | Gating |
| Correctness of the wired prefilter in the shipped binary (incl. `-v`/`-c`/`--count-matches`/`--files-without-match` guard set, `--stats` accounting on early return) | `Wired cases + rg diff` (2.3/2.4) + baseline 1.5/1.8 | Gating |
| End-to-end ratio vs `rg`: small corpus, large 1000×1000, regex, no-match, `-j4` vs `-j1` | `Benchmark vs reference rg (measured ratio, honest)` | **Report-only** (`\|\| true` on every bench line) |
| Wired-path workloads: `memchr-sparse`, `memchr-absent`, `memchr-regex` (+ streaming/Unicode rows) with correctness gate before timing | `bench/wired_bench.sh` | **Not in CI yet** |

- [ ] Correctness first: 2.1 + 2.3/2.4 + `rg_diff` at/above baseline.
      A fast wrong answer fails this item outright.
- [ ] Ratios copied per workload from the CI log into §5 and compared
      with the Step 4 numbers (6.0× small, 26.45× large) — per workload,
      never one blended number, including when the ratio got worse.
- [ ] No workload regresses > 5% by median without a written cause next
      to the number (`docs/wired/speed.md` §6.3). Single-run CI ratios
      are noisy: state spread/repeats, or state "single run, indicative".
- [ ] Until `bench/wired_bench.sh` runs in CI, the only permitted claim
      is "SWAR scan wired and selftested; wired-path speed unmeasured"
      beyond whatever the report-only bench step actually printed.

### 3.5 PCRE2 FFI/dlopen or honest exit 2

Reference: `docs/wired/pcre2.md` ("What remains before `-P` is real"),
`src/pcre2_dl.prr`. The gate is disjunctive: real FFI matching **or**
honest refusal. A `-P` that silently approximates with the subset engine
fails both branches.

| Evidence | CI step | Status |
|---|---|---|
| `pcre2dl` probe selftest (dlopen/soname/symbol resolution as far as it goes) | `Wired selftests (feature modules)` (2.1) | Gating |
| libpcre2 availability in the CI image, stated honestly | `Step 3 cases + JSON check + PCRE2 probe` (`ldconfig -p \| grep -i pcre2`) | Report-only (informational line) |
| Lookahead under `-P` exits exactly 2 | `Step 3 cases + JSON check + PCRE2 probe` (`test "$code" -eq 2`) | Gating |
| Lookaround/backreferences under `-P` exit 2, never silent approximation, in shipped binary | `Wired cases + rg diff` → `scripts/wired_cases.sh` (2.3) | Gating |
| Real `-P` matching diffed vs `rg -P` | — does not exist until 6/7-arg FFI calls + match loop land (`docs/wired/pcre2.md`) | **Not in CI yet** |

- [ ] Which branch is claimed is stated in §5: "probe + honest exit 2"
      or "real `-P` matching". The first must never be worded as the second.
- [ ] Exit-2 cases green in both proving steps above; error goes to
      stderr, stdout empty.
- [ ] If real matching is claimed: differential cases vs `rg -P` exist
      and are green, `--pcre2-version` behaviour is pinned, and the
      unavailable-library path still exits 2. Otherwise those stay listed
      as remaining work, verbatim from `docs/wired/pcre2.md`.

### 3.6 Fuller type registry / flag surface

Reference: `docs/wired/types-flags.md` (48 type records, 67 flag rows at
audit time), `src/type_registry.prr`, `src/flag_surface.prr`.

| Evidence | CI step | Status |
|---|---|---|
| `typereg` (27 checks) / `flagsurf` selftests | `Wired selftests (feature modules)` (2.1) | Gating |
| `-t`/`-T`/`--type-add`/`--type-list`, unknown flag, missing argument, `--` separator, bundled shorts, `--iglob` in shipped binary | `Wired cases + rg diff` → `scripts/wired_cases.sh` (2.3) | Gating |
| Types (`-t`/`-T`/`--type-add`/`--files`) and flag surface (`--sort`/`--threads`/`--crlf`/`--multiline`/`--vimgrep`/`--null`/`--quiet`/…) diffed vs `rg` | `Wired cases + rg diff` → `scripts/wired_rg_diff.sh` (2.4) | Gating |
| `--type-list` is a true subset of `rg`'s (every name and glob) | `scripts/wired_type_diff.sh` | **Not in CI yet** (Step 4 predecessor `scripts/step4_type_diff.sh` runs report-only in `Step 4 cases + rg diff + audits (report-only)`) |
| Advertised flag surface vs `rg --help` (missing long/short flags listed; `--strict` to gate) | `scripts/wired_flag_audit.sh` | **Not in CI yet** (Step 4 predecessor `scripts/step4_flag_audit.sh` runs report-only in the same Step 4 step) |

- [ ] 2.1 registry/surface selftests green; 2.3/2.4 type+flag cases green.
- [ ] Type/flag counts claimed are the counts in the shipped binary at
      gate time, re-counted — not copied from an earlier audit doc.
- [ ] Missing-flag list from the audit is read by a human and the
      still-missing surface is named in §5. Report-only output that
      nobody read proves nothing; `--strict` is not required, silence is
      not allowed.
- [ ] Every flag wired is also in `--help` (the audit counts an
      undocumented flag as missing, deliberately) and in completions/man
      page, or the divergence is named.

---

## 4. Cross-cutting close-out

- [ ] **One consolidated push.** All Step 5 wiring, scripts, CI changes
      and docs land together; CI fixes go in one fix round. The gated
      commit is the head of that push, not an intermediate commit.
- [ ] **CI gaps closed or owned.** Each "Not in CI yet" row above
      (`bench/wired_bench.sh`, `scripts/wired_type_diff.sh`,
      `scripts/wired_flag_audit.sh`, RSS measurement) is either added to
      `.github/workflows/ci.yml` in the consolidated push — and then
      re-mapped in this file — or explicitly carried into the gate
      report as unproven. It must not drift into "assumed covered".
- [ ] **Docs tell the same story.** `docs/PARITY.md`, `docs/BENCH.md`,
      `docs/PIRBABA_PROBLEMS.md`, `docs/gate-ledger.md`, README, man page
      and completions updated in the same push; no doc claims a path
      (streaming/Unicode/PCRE2/SIMD) beyond what §3 evidence shows.
      `Docs check` (1.6) only proves files exist — content honesty is a
      human gate.
- [ ] **New Pirbaba problems logged.** Anything hit during wiring is in
      `docs/PIRBABA_PROBLEMS.md` with a minimal repro (R23–R25 were
      already queued at Step 5 launch; their fix status on the Pirbaba
      release CI actually installed — 1.1 — is stated, since a fix on
      `pirbaba-lang` main is not a fix in the released binary).
- [ ] **In-binary selftest count.** If modules were folded into
      `--selftest`, its printed count (e.g. `SELFTEST OK 49/49`, see
      `docs/wired/main-wiring-audit.md` §5) is pinned by a case; if the
      per-module runner remains the proof (R22), that limit is stated.
- [ ] **Gate report to the user** states, in order: (1) what CI proved,
      with run ID and counts; (2) what is still missing/unproven, by
      name; (3) measured speed per workload; (4) Pirbaba problems
      found/closed; (5) the next-step choice — then waits. Green CI
      does not replace the user's verdict on behaviour.

---

## 5. Sign-off block (fill from the CI log, not from memory)

```
Step 5 gate run
  commit:            <sha>
  CI run:            <run id / URL>   conclusion: <success/failure>
  Pirbaba version:   <from "Pirbaba version" step>
  rg version:        <from "Diff vs reference ripgrep" step>

  Baseline:          rg_diff <n/n + n/n>   (Step 4 baseline 122/122 + 16/16)
  Wired selftests:   run_wired_selftests <n/19>   run_feature_selftests <n/20>
  Wired cases:       WIRED CASES <n/n>
  Wired rg diff:     <pass>/<count>  failures: <names or "none">

  3.1 workarounds removed (per R-item, with run): <list>
      still live / model-only:                    <list>
  3.2 streaming:     wired paths <list>   not streamed <list>   RSS <measured value+method | unmeasured>
  3.3 unicode:       subset claimed <wording>   divergences <list>
  3.4 speed vs rg:   small <x>  large <x>  regex <x>  no-match <x>  (Step 4: 6.0x / 26.45x)
                     wired_bench in CI: <yes, ratios | no — unmeasured>
  3.5 pcre2 branch:  <probe + honest exit 2 | real -P matching>   remaining: <list>
  3.6 types/flags:   types <n>  flag rows <n>  still-missing flags <list/count>
                     type-diff / flag-audit in CI: <gating | report-only | not in CI>

  Unproven at gate:  <every "Not in CI yet" / report-only item not closed above>
  User verdict:      <pending | approved | changes requested>
```

A gate item with an empty or "assumed" line in this block is an open
gate item. Say so in the report; do not tick its box above.
