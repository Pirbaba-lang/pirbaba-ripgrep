# Step 4 — Parity delta plan vs Step 3

> **Plan, not a parity claim.** Nothing in this file is done. A row moves
> only when all four hold for that feature: (1) wired into `src/main.prr`
> CLI, (2) a `tests/cases/` case, (3) an `rg_diff` differential case
> against the reference `rg` (or a stated reason it cannot be diffed,
> e.g. tty colour, JSON timing fields), (4) CI green on the exact
> commit. Written is not working; a model module (`src/st4_*.prr`) is
> not even written into the tool. CI is the judge; no local build is
> proof.

## 0. Step 3 baseline (the delta is measured from here)

- Step 3 ("Sob" = all remaining) completed CI green 2026-12-20,
  commit `f6562e9`, CI run `50529832582`, Pirbaba 0.10.1 in CI.
- `rg_diff` **122/122** against ripgrep **15.1.0** on the Step 3 matrix.
  That is subset parity on a named matrix, not parity with ripgrep.
- Speed, measured in CI bench, reported as ratio only: **4.67× slower**
  than `rg` on the small fixture, **21.3× slower** on the large corpus.
  No speed-parity claim; CI timings are noisy and are not a publishable
  ratio on their own (see `docs/BENCH.md`).
- Step 3 absorbed what `docs/ROADMAP.md` had scheduled as Step 4
  (parallel `-j/--threads`, mmap ≥1 MiB) and much of Step 5 (`-z`,
  `--pre`, `--encoding`, config file, regex depth). **Step 4 therefore
  does not re-plan parallel/mmap as new work.** Its delta is: close the
  honest remaining list below, in core-before-breadth order, and shrink
  the measured speed gap — or report plainly why it did not shrink.
- Known stale text carried into Step 4: `docs/PARITY.md` still contains
  Step 1-scoped matrix rows under a Step 3 header (only its closing
  "Step 3 status" section supersedes them), and the Step 3 docs
  close-out (BENCH/README/PARITY numbers, push, CI) was stopped on an
  execution-risk flag. Reconciling that is Step 4 item 1, not an
  assumption this plan makes silently.
- Pirbaba problems R1–R14 were reported fixed/pushed in Pirbaba
  (`e59f3c83`, 1367/1367); R15–R22 fixing was launched in the creator
  chat, completion unreported as of 2026-12-20. Step 4 must re-verify
  against the Pirbaba version CI actually installs before removing any
  workaround — a fix on Pirbaba main is not a fix in this repo's CI.

## 1. Delta table — Step 3 status → Step 4 target

Status words: `subset` = deliberately reduced version shipped in
Step 3; `missing` = not implemented / honest error; `divergent` =
implemented but knowingly different from `rg`.

| # | Item | Step 3 status (honest) | Step 4 target | Blocker / problem |
|---|---|---|---|---|
| 1 | Docs truth: PARITY/README/BENCH/CLI one status | `divergent` — PARITY matrix rows are Step 1-scoped, superseded only by closing section; close-out flag-blocked | Single Step 4 matrix; every row `done`/`subset`/`missing` with the four-part rule; numbers cite exact commit + CI run + `rg --version` | None technical; needs the user's go-ahead that was owed at Step 3 close-out |
| 2 | Capture spans (nested / alternating groups) | `subset` — replace `-r` uses sequential subpattern re-match; nested/alternating capture spans not correct in general | Real capture slots in the engine path; `-o`, `-r` (`$0`–`$9`, `${name}`, `$$`), `--json` submatches and `--column` all read the same spans; leftmost-first proven, not leftmost-longest | R14 (no capture/priority span API); engine work, highest correctness value |
| 3 | PCRE2 `-P` lookaround / backreferences | `missing`, honestly — `-P` accepted, lookaround/backref patterns error exit 2 "PCRE2 unavailable", other patterns run on the built-in engine (a divergence from the strict-refusal spec in `docs/step3/pcre2-remaining.md` §1.2) | Probe first, then decide: Route A link/dlopen `libpcre2-8` (probe module `src/st4_pcre2_dlopen.prr` exists as a model), Route B own backtracking subset (never sold as PCRE2), or Route C stay unavailable permanently and tighten `-P` to strict refusal. No route is chosen by this plan | R17 (no dlopen/FFI story); licence of the shipped binary (see #14) |
| 4 | `--engine` / `--engine=auto` / `--pcre2-version` | `missing` | Recognised with upstream semantics for the chosen PCRE2 route: `--engine=default` no-op, bad engine = parse error exit 2 naming the value, `--pcre2-version` prints real version or errors exit 1 if unavailable — never a fake version | Follows #3 |
| 5 | Unicode: `\p{...}`, case folding, `\w`/`\b`, `.` | `subset` — ASCII + Latin-1 folding, `\p{L}`/`\p{N}` subset ranges, bytes ≥128 treated as word bytes; full Unicode tables absent | Named, wider subset with exact ranges documented (decode work: `src/st4_utf8_decode2.prr` model); Unicode-scalar `.`; char-vs-byte column semantics pinned by diff cases. "Unicode support" unqualified is never written | R19 (no Unicode tables in std) |
| 6 | File-type registry `-t`/`-T` | `subset` — ~40 types, `--type-list`/`--type-add` (incl. `include:`)/`--type-clear`, unknown type = error | Registry coverage measured against reference `rg --type-list` and the delta listed type-by-type; close the common types, name the rest missing. Shebang/filename detection status stated from wired behaviour, not model files | Registry drift: upstream list changes per release |
| 7 | `--json` / `--stats` accuracy | `subset` — begin/match/context/end/summary stream shipped; `elapsed` and `bytes_printed` zeroed | Real elapsed (monotonic clock), real bytes printed/searched, stats counters diffed against `rg` with timing fields normalised, never exact-matched | Clock API via raw syscall if std lacks one |
| 8 | Explicit binary file notice | `divergent` — matching lines printed; `rg` prints a `Binary file … matches` notice | Notice wording diffed byte-for-byte against reference `rg`; `-a/--text` and `--binary` modes each with own cases | None known |
| 9 | `--encoding` / BOM | `subset` — utf-16le/be + BOM auto only | Keep subset, widen only by named encodings; anything outside errors as *unsupported here* (named, exit 2), never silent raw bytes; invalid-sequence replacement policy pinned per encoding | WHATWG table size; full label set stays missing (§3) |
| 10 | `--pre` / `-z` robustness | `subset` — fork/exec via raw syscalls; decompressor table | Corrupt-archive error framing, missing-decompressor behaviour, `--pre` spawn-failure framing, and last-of-`--pre`/`-z`-wins each diffed against `rg`; streaming/bounded output, no whole-output buffering | R20 (no fork/exec/pipe API), R11 (SIGPIPE) |
| 11 | Ignore / walk edges | `subset` — `.gitignore`/`.ignore`, global (XDG), `.git/info/exclude`, parent-dir ignores for absolute roots, `--no-require-git`, `--no-ignore-*`, `--ignore-file` | Parent-dir rules for relative roots, repo-required semantics, whitelist-inside-ignored-directory, and `--max-depth`/`--follow` interplay diffed on fixture trees where the expected file set is known | R1/R5/R12 (readdir/stat/lstat raw only), R15 (env) |
| 12 | Colour / heading / hyperlink | `subset` — `--color`/`--colors`, `--heading`, `-H`/`-I`; `--color=auto` tty behaviour unproven in CI pipe; hyperlink formats `missing` | Claim `--color=always` codes only unless tty behaviour is proven; `--hyperlink-format` either implemented with diff cases or stays explicitly `missing` | R18 (no isatty API) |
| 13 | Shell completions / man page | `missing` — `--help` + `docs/CLI.md` are the only references | `--generate man\|complete-bash\|complete-zsh\|complete-fish\|complete-powershell` from checked-in static text generated from one flag list and diff-checked in CI, listing only flags that actually work (refused-but-recognised marked as such where the format allows). No upstream man text copied | Embedding size / Pirbaba string limits to probe; do after flag set stabilises |
| 14 | Licence + release packaging | `missing` — no licence chosen (owner's choice pending); no versioned release | Owner decides licence first (PCRE2 route #3 changes the binary's licence story); then versioned release with checksums read back and verified, install tested from a clean environment in CI | Owner gate, not engineering |
| 15 | Speed gap | Measured: 4.67× (small) / 21.3× (large) slower than `rg` | Diagnose before optimising: why the large corpus is 21.3× when the small fixture is 4.67× (walk vs scan vs output vs per-file overhead, `-j` scaling curve, mmap threshold). Then targeted work (prefilter/BMH, output buffering, chunking). Target is a *measured* ratio improvement on the same corpora with output verified equal — no ratio is promised here, and speed parity with `rg` is not a Step 4 claim | R13 (no memchr/SIMD, bitwise ops), R7, R16 (thread state sharing) |
| 16 | Compiler workarounds | Workarounds in tree for R8 (assembler error), R21 (literal-left `<`/`<=`, HIGH), R22 (expanded-source size limit, HIGH; selftest modules run per-module in CI) | Re-verify each against the Pirbaba version CI installs; remove a workaround only with a CI case proving the original code now compiles and behaves. `src/st4_source_limit.prr` model exists; model ≠ proof | R15–R22 fix completion unreported; depends on a Pirbaba release reaching CI |
| 17 | Differential coverage | `rg_diff` 122/122 on the Step 3 matrix | Every flipped row above adds diff cases; add adversarial categories the matrix does not cover (empty matches, CRLF subjects, invalid UTF-8, catastrophic-pattern timing guard, context+`-o`/`-r`/`--json` composition). Report the exact new count; a bigger count achieved by easy cases is not progress | Oracle version drift (15.1.0 in CI vs other local versions) — re-probe at implementation time |

## 2. Sequencing (core before breadth)

1. **Item 1 first** — one true status across PARITY/README/BENCH/CLI,
   so every later flip is measured against a baseline that is not
   self-contradictory.
2. **Item 2 (capture spans)** — silent output corruption risk in `-o`,
   `-r` and `--json` today; correctness before new surface.
3. **Item 3 probe, then the user's route decision** — PCRE2 route
   changes what the binary is (single static vs dynamically linked vs
   own engine) and its licence story; engineering does not choose it.
4. **Items 5, 11, 8, 7** — Unicode subset, ignore edges, binary
   notice, JSON/stats accuracy: user-visible correctness, diffable.
5. **Item 15 diagnosis, then optimisation** — measured on the Step 3
   corpora first; no optimisation wave before the 21.3× is explained.
6. **Items 6, 9, 10, 12, 13** — breadth/polish, only after the above;
   completions/man last, once the flag set stops moving.
7. **Items 14, 16, 17 throughout** — licence is the owner's gate;
   workaround removal follows Pirbaba releases; diff coverage grows
   with every flip, never as a separate count-chasing wave.

At each gate: report (1) what CI proved, (2) what is still missing or
unproven, (3) the proposed next slice — then ask the user and wait.
Naming Step 4 revives no other program.

## 3. Honest remaining list — still missing/divergent after Step 4

Even if every Step 4 target above lands and CI is green, the following
remain, and must stay named in `docs/PARITY.md` rather than deleted:

- **Full PCRE2 syntax** unless Route A lands and is proven: atomic
  groups, conditionals, `\K`, recursion `(?R)`, possessive quantifiers,
  JIT availability, and PCRE2's own Unicode tables. Under Route B/C,
  lookaround/backreferences stay `missing` or subset-only, by name.
- **Full Unicode tables** (R19): `\p{...}` property coverage, case
  folding beyond the named subset, and Unicode-version drift vs the
  reference `rg` build.
- **Full WHATWG encoding set**: only the named `--encoding` subset;
  labels like `shift_jis`/`gbk` stay unsupported-here errors unless
  explicitly added and diffed.
- **Complete type registry**: coverage is measured and listed, not
  complete; upstream adds types per release.
- **Error-message wording parity** beyond the cases diffed: partial
  walk errors, broken-pipe behaviour, and per-file error framing are
  covered only where a diff case exists.
- **`--color=auto` tty behaviour** unless proven outside a CI pipe;
  hyperlink formats unless item 12 implements them.
- **Speed parity with `rg`**: Step 4 measures and narrows; it does not
  promise parity. The large-corpus ratio is the number to watch, and
  it is published either way, including if it does not improve.
- **Windows/macOS**: not run-verified; subset targets that were never
  run do not count. Out of Step 4 scope unless the user names it.
- **Pirbaba platform gaps** behind the workarounds (R1–R22): this repo
  logs them for the creator chat with minimal repros and right-sized
  agent counts; it never patches the compiler, and a gap is closed
  here only when the released Pirbaba in CI proves it closed.
- **Licence / 1.0**: no licence chosen, no 1.0 claim, without the
  owner's ratification — the same rule Pirbaba itself lives under.

## 4. Verification note

Statuses in §1 describe Step 3 as shipped and CI-verified at
`f6562e9` (run `50529832582`, `rg_diff` 122/122 vs ripgrep 15.1.0);
targets describe intent. Until a target passes the four-part rule at
the top of this file on an exact commit with CI green, treat it as
unverified, and treat this document as a map of the delta — not
evidence of parity with ripgrep in behaviour or speed.
