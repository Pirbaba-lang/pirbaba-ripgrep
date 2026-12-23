# Benchmark Method — pirbaba-rg vs ripgrep (`rg`)

> Step 1 benchmark plan. This document defines *how* we measure. It contains
> no results. A number that was not produced by this method is not a
> pirbaba-ripgrep benchmark result, and no speed claim may be made from it.

## 1. Purpose

Answer one narrow question honestly:

> On the same machine, on the same corpus, for the same query, with output
> verified equal (or the difference explained), how long does `pirbaba-rg`
> take compared with upstream `rg`?

Everything else — feature parity, correctness, regex completeness — is
measured elsewhere (parity matrix, tests). Speed without equal output is
not speed; it is doing less work. Every timing in this project is therefore
paired with a correctness check on the identical invocation.

## 2. What Step 1 does not claim

Read this before quoting any number from this project.

- **No parity claim.** Step 1 is a literal / file-search slice plus a
  regex-subset engine and a directory-recursion probe. It is not a
  feature-complete ripgrep, and a timing ratio on a Step 1 workload says
  nothing about workloads Step 1 cannot run.
- **No "fast as ripgrep" claim.** Not at Step 1, not implied, not by
  cherry-picking one query. If the ratio is 10× slower, we publish 10×.
- **No regex-speed claim** beyond the exact subset patterns actually run.
  Upstream `rg` uses a finite-automaton regex engine with literal
  prefiltering, SIMD-accelerated search, memory mapping, and parallel
  directory walking. Step 1 has none of those unless a measured slice
  proves otherwise; known std gaps at Step 1 include no readdir, no
  regex, and no mmap in the standard library.
- **No parallel / large-tree claim.** If Step 1 walks one thread, or
  cannot yet recurse a real tree end-to-end, large-tree timings are
  reported as *not run*, never extrapolated from a single file.
- **No cross-machine claim.** A ratio measured on one machine is a ratio
  on that machine. Absolute times do not travel; even ratios move with
  CPU, storage, page-cache state, and filesystem.
- **No CI timing claim.** CI is the judge for correctness (build, tests).
  Shared CI runners are noisy, throttled, and variable; timings taken
  there are smoke checks at best and must be labelled as such. A
  publishable ratio is measured on a named, quiet machine (see §6).
- **No claim from a single run.** One run is an anecdote. See §7 for the
  minimum repetition and reporting rules.
- **No claim with different output.** If match counts, matched lines, or
  exit codes differ, the timing pair is invalid until the difference is
  understood and written down next to the number.

## 3. Corpus generation

### 3.1 Principles

1. **Deterministic.** A corpus is generated from a fixed seed by a script
   kept in the repo. Anyone re-running the script with the same seed gets
   byte-identical files. Hand-assembled corpora that cannot be regenerated
   are not benchmark corpora.
2. **Described, not just named.** Every result records: generator script
   and seed, file count, total bytes, line count, mean/max line length,
   match density for the query, and whether files are text, binary-ish,
   or mixed.
3. **Realistic and adversarial, separately.** A corpus of only random
   bytes flatters literal search and punishes nothing; a corpus of only
   near-matches does the opposite. Keep the shapes separate and report
   them separately — never average them into one number.
4. **Generated outside the repo.** Corpora are build artefacts. They are
   generated into a scratch directory (e.g. `/tmp/pirbaba-rg-bench/`),
   never committed. The generator and its seed are committed; the bytes
   are not.

### 3.2 Corpus shapes (Step 1 minimum set)

| Corpus | Shape | What it stresses |
|---|---|---|
| `small-tree` | ~100 files, ~1–10 KB each, source-code-like lines | Startup cost, per-file overhead, walking |
| `one-big-file` | One file, ~100 MB, lines ~80 bytes | Raw scan throughput, line handling |
| `many-lines` | One file, short lines (~20 bytes), many lines | Per-line overhead |
| `long-lines` | One file, long lines (~1 KB+) | Buffer handling, match-position cost |
| `sparse-match` | Needle occurs ~1 per 10,000 lines | Prefilter / skip behaviour |
| `dense-match` | Needle occurs on ~10–50% of lines | Output cost, match reporting |
| `no-match` | Needle absent entirely | Pure scan, worst case for naive search |
| `near-match` | Many partial prefixes of the needle, few full matches | Backtracking / partial-match cost |
| `binary-mixed` | Text files plus files with NUL bytes | Binary detection behaviour (must match `rg` semantics or be flagged) |

Sizes are targets for the generator, not results. If a machine cannot hold
`one-big-file` comfortably in page cache, shrink it and record the actual
size — a smaller honest corpus beats a swapped, meaningless one.

### 3.3 Generation rules

- Fixed seed per corpus, recorded in the results file.
- Line endings: LF by default. A CRLF variant is a separate corpus, named
  as such; never silently mixed in.
- Encoding: ASCII/UTF-8 text by default. Invalid-UTF-8 content is a
  separate, named variant.
- The needle (search term) is chosen *after* generation from the recorded
  parameters, and its true match count is computed independently
  (e.g. `rg -c` / `grep -c`) and recorded before timing begins.
- Regenerate, don't mutate: if the generator changes, bump the corpus
  version in its name/seed and re-baseline. Old and new corpus numbers are
  never compared as if they were the same workload.

## 4. Queries (workloads)

Each corpus is paired with explicit queries. A workload is the triple
*(corpus, query, flags)* — change any one and it is a new workload.

Step 1 minimum query set, restricted to what Step 1 actually implements:

1. **Literal, sparse:** a rare literal string.
2. **Literal, dense:** a common literal string.
3. **Literal, absent:** a string that does not occur.
4. **Literal, near-match:** a string whose prefixes occur often.
5. **Case-insensitive literal** — only if Step 1 implements it; otherwise
   listed as *not run*.
6. **Regex-subset patterns** — only patterns inside the implemented
   subset, each named exactly (e.g. `foo.*bar`, `^[a-z]+_[0-9]+$`).
   A pattern outside the subset is *not run*, never approximated by a
   different pattern for `pirbaba-rg` than for `rg`.
7. **Single file vs directory** variants, where recursion works; where it
   does not, the directory variant is *not run* and the reason is stated.

Flags must be equivalent on both sides. If `rg` is run with its defaults
(respecting `.gitignore`, skipping hidden/binary files, parallel walk),
and `pirbaba-rg` does not implement those behaviours, that is **not** an
equivalent invocation. Either:

- pass flags to `rg` that disable the behaviours Step 1 lacks
  (e.g. `--no-ignore --hidden --threads 1` as applicable), and say so; or
- run both with defaults and label the result *behaviour differs — not a
  like-for-like ratio*.

The first is preferred for Step 1. The exact command lines for both
binaries are recorded verbatim in every results file. No exceptions.

## 5. Correctness gate (before any timing)

For each workload, before timing:

1. Run both binaries once, capturing stdout, stderr, and exit code.
2. Compare **match count** and, where output format permits, the sorted
   set of matched lines (sorting removes walk-order differences, which
   are a separate parity item, not a speed item).
3. Record exit codes. Note: `rg` exits `0` on match, `1` on no match,
   `2` on error. If `pirbaba-rg` differs, that is a parity bug to log —
   and the timing pair is flagged until fixed or explicitly waived in
   writing next to the number.
4. Only workloads that pass, or whose difference is written down, proceed
   to timing.

Output handling during timing: redirect stdout to `/dev/null` for both
binaries (or capture to a file for both — but the same for both). Never
time one binary writing to a terminal and the other to `/dev/null`;
terminal rendering would dominate dense-match workloads. State which was
used. Dense-match numbers with output discarded measure search + formatting
up to the write; they do not measure terminal display, and must not be
described as if they do.

## 6. Environment record

Every results file starts with:

- Date, machine (CPU model, core count, RAM), OS and kernel, filesystem
  and storage type for the corpus directory.
- `rg --version` output, verbatim.
- `pirbaba-rg` version / commit hash, and the Pirbaba compiler version /
  commit used to build it, plus build flags if any.
- Corpus generator version + seed per corpus (§3).
- Whether the machine was otherwise idle. If it was not, say what else was
  running; better, re-run when it is.
- Power state for laptops (plugged in, performance mode) if applicable.
- CPU frequency scaling / turbo state if known; "unknown" is an
  acceptable entry, guessing is not.

If any field is unknown, write `unknown`. A blank field looks like it was
checked; `unknown` is honest.

## 7. Timing procedure

### 7.1 Warmup

- **Warmup runs are mandatory and never counted.** Minimum 3 warmup runs
  of each binary on each workload before timed runs begin. Warmup brings
  the corpus into page cache, warms CPU frequency scaling, and surfaces
  first-run effects (dynamic linking, filesystem metadata) that are not
  the steady-state cost being compared.
- **Warm-cache is the default and must be labelled as such.** Both
  binaries get the same warm cache. A cold-cache measurement is a
  different experiment: it requires dropping caches between runs
  (privileged, disruptive) and must be named `cold-cache` in the results.
  Never mix warm and cold runs in one set, and never compare a warm
  `rg` against a cold `pirbaba-rg` or vice versa.
- Interleave warmups too: warm up both binaries before timing either, so
  neither inherits a colder cache.

### 7.2 Timed runs

- Minimum **10 timed runs** per binary per workload; 20+ preferred for
  sub-100 ms workloads, where timer resolution and scheduler noise are a
  large fraction of the measurement. Very fast workloads (< ~10 ms) should
  be scaled up (bigger corpus or repeated invocation inside one timed
  loop, stated explicitly) rather than reported with false precision.
- **Interleave the binaries** (ABABAB…), not all-A-then-all-B. Machine
  state drifts over minutes (thermals, background jobs); interleaving
  spreads that drift across both binaries instead of gifting it to one.
- Use a proper timing tool where available (e.g. `hyperfine`, which does
  warmup, interleaving-adjacent repetition, and statistics), or
  `time`/`/usr/bin/time -v` in a script. Record which tool and its exact
  invocation. If `hyperfine` is used, its `--warmup` and `--runs` values
  are recorded and meet the minimums above.
- Nothing else heavy runs during timing. No builds, no other benchmarks,
  no browser sync storms if avoidable. If something intrudes mid-set,
  discard the set and re-run; do not delete individual slow runs to make
  the numbers prettier (see §8).
- Timeout guard: if a workload takes minutes per run for `pirbaba-rg`,
  reduce corpus size for that workload and record the reduction. A
  benchmark nobody can re-run will not be re-run, and then it rots.

### 7.3 What is timed

Wall-clock time of the whole process invocation, including startup.
Startup is part of what a user waits for, and Step 1 does not get to
exclude it. If a separate "scan-only" figure is ever reported (e.g. from
internal instrumentation), it is reported *in addition to*, never
*instead of*, whole-process time, and labelled as internal.

## 8. Statistics and honest ratio reporting

### 8.1 Per-workload reporting

For each workload, report for each binary:

- number of timed runs `n`,
- **median** wall time (primary figure — robust to outliers),
- minimum and maximum,
- mean and standard deviation (secondary; useful, but one scheduler hiccup
  moves a mean and barely moves a median).

Then the ratio, defined once and used everywhere:

```
ratio = median(pirbaba-rg) / median(rg)
```

- `ratio = 1.0` means equal median time.
- `ratio = 5.0` means pirbaba-rg took five times as long (slower).
- `ratio = 0.5` means pirbaba-rg took half as long (faster) — a claim
  that requires the correctness gate (§5) to have passed and the flags
  to be equivalent (§4) before it may be stated anywhere outside the
  results file.

Always state the direction in words next to the number the first time it
appears in any document ("3.2× slower", not a bare "3.2×"). Bare ratios
get quoted out of context; words travel with them.

### 8.2 Rules against self-deception

1. **Report every workload run, including the embarrassing ones.** A
   results file that omits `no-match` because the ratio was ugly is
   marketing, not measurement. Workloads not run are listed as *not run*
   with the reason.
2. **No outlier deletion** except a documented external intrusion
   (§7.2), which invalidates the whole set, not single runs. The median
   already protects against ordinary noise; trimming beyond that is
   editing.
3. **No best-run ratios.** `min(pirbaba-rg) / min(rg)` may be shown as a
   secondary figure if labelled, but the headline ratio is median/median.
   Best runs measure the machine's best mood, not the program.
4. **No averaging ratios across workloads into one score** at Step 1.
   Workloads stress different things; a single blended number hides
   exactly the information needed to decide what to fix next. If a
   summary is needed, list the per-workload ratios and name the worst
   and best explicitly. (A geometric mean across a fixed, named workload
   set may be introduced later, with the set frozen and the per-workload
   table always shown beside it.)
5. **Precision matches measurement.** Report times to at most 3
   significant figures, ratios to at most 2 decimal places. `1.234567 s`
   from a wall clock on a shared machine is fiction with decimal points.
6. **Variance is part of the result.** If standard deviation is a large
   fraction of the median, say so and treat small ratio differences
   (e.g. 1.05 vs 1.00) as *indistinguishable*, not as wins or losses.
7. **Regressions are reported the same way as improvements**, in the same
   place, with the same prominence. A change that makes one workload
   faster and another slower reports both.
8. **Baseline changes re-baseline everything.** New `rg` version, new
   corpus version, new machine: old ratios are historical, marked with
   their environment, and never silently compared against new ones.

### 8.3 Results file format

One file per benchmark session, e.g. `bench/results-YYYY-MM-DD-<machine>.md`
(committed; corpora are not). Structure:

```markdown
# Benchmark results — YYYY-MM-DD — <machine>

## Environment
<§6 fields, verbatim versions>

## Commands
<exact command line per binary per workload, including flags>

## Correctness gate
<per workload: match counts both sides, exit codes, pass / flagged + why>

## Results
| Workload | Corpus (seed, bytes, files) | Query | n | rg median | pirbaba-rg median | ratio | In words |
|---|---|---|---|---|---|---|---|
| ... | ... | ... | ... | ... | ... | ... | ...× slower/faster |

<per-workload min/max/mean/stddev below the table>

## Not run
<workloads skipped and why>

## Notes
<anything that could move the numbers: thermals, background load, cache state>
```

## 9. Reproducing a result

A result is reproducible if a second person, given only the repo and the
results file, can:

1. regenerate the corpus byte-identically (generator + seed, §3),
2. build `pirbaba-rg` at the recorded commit with the recorded compiler,
3. install or locate `rg` at the recorded version,
4. run the recorded commands with the recorded warmup/run counts,
5. and land within the reported variance.

If any step needs knowledge that lives only in the author's head or shell
history, the results file is incomplete. Fix the file, not the reader.

## 10. Step 1 acceptance for benchmarking itself

Step 1 benchmarking is done when:

- [ ] The corpus generator exists, is seeded/deterministic, and covers at
      least `small-tree`, `one-big-file`, `sparse-match`, `dense-match`,
      and `no-match`.
- [ ] At least the literal workloads (§4 items 1–4) have passed the
      correctness gate and been timed by this method on a named machine.
- [ ] One results file in the §8.3 format is committed, including the
      *not run* list.
- [ ] Every ratio in it follows §8 (median/median, direction in words,
      all workloads shown).
- [ ] No document in the repo states or implies a speed claim beyond what
      that results file supports (§2).

Until then, the honest status line is: **benchmark method defined;
results pending.** Written is not measured, and measured once is not
proven.

## Step 2 measured (CI run 50524725436, Pirbaba 0.10.1)

Same fixture as Step 1 (100 files x 1000 lines, pattern `needle`):
Step 1 prg 208 ms/run vs rg 5 ms (41.60x); Step 2 prg 48 ms/run
vs rg 7 ms (**6.86x**). Prefilter + prebuilt BMH table + buffered
output + single-pass line scan.

Larger corpus (1000 files x 1000 lines): prg 463 ms vs rg 14 ms
(**33.07x**); regex `needl.` prg 493 ms vs rg 15 ms; no-match
prg 96 ms vs rg 14 ms (prefilter skips search, file read+walk remain).
Honest: still far from rg; parallel walk/search and mmap are the
big remaining gaps (Pirbaba std has neither yet, R3).

## Step 3 measured (CI run 50529832582, commit f6562e9, Pirbaba 0.10.1)

Verification: rg_diff **122/122** vs ripgrep 15.1.0, shipped selftest
40/40 plus 81/81 per-module selftests, cases 60/60 + Step 3 cases
80/80, JSON differential 15/15.

| Workload | pirbaba-ripgrep | rg | Ratio |
|---|---:|---:|---:|
| Small fixture (100 files x 1000 lines), `needle` | 28 ms/run | 6 ms | **4.67x slower** |
| Large corpus (1000 x 1000), `needle` | 256 ms/run | 12 ms | **21.33x slower** |
| Large corpus, regex `needl.` | 279 ms/run | 11 ms | **25.36x slower** |
| Large corpus, no match | 56 ms/run | 11 ms | **5.09x slower** |
| Large corpus `-j4` vs `-j1` | 0.113 s vs 0.256 s | — | output identical |

Step 2 -> Step 3: small fixture ~6.14-6.86x slower -> 4.67x; large
literal ~29-33x -> 21.33x. Parallel `-j` and mmap (>=1 MiB) are real.
Still far from rg speed; no speed-parity claim.

Honest limits: PCRE2 is not linked (`-P` lookaround/backreferences exit
2 with an unavailable message), Unicode is a subset (ASCII + Latin-1
folding, no full tables), and there is no true streaming chunked search
in main (whole-file read or mmap; the stream module is a model only).

Pirbaba problems R1-R22 are fixed in pirbaba-lang main
(e59f3c83..3404e801, suite 1405/1405) but are **not** in released
Pirbaba 0.10.1, so the workarounds in this repo remain until the next
release (0.11 ordered after the movq fix).

## Step 4

Step 4 adds to the shipped binary: `--engine auto|default|pcre2`,
`--auto-hybrid-regex`/`--no-auto-hybrid-regex`/`--no-pcre2`,
`--generate complete-bash|complete-zsh|complete-fish|man`,
`--hyperlink-format` (OSC 8, named errors for unknown placeholders),
and a real `--trim`/`--no-trim` (was a no-op in Step 3). Completions
(bash/zsh/fish) and `man/prg.1` ship in-repo, reconciled against the
flags the binary actually accepts. 84 `src/st4_*.prr` model/selftest
modules run per-module in CI (R22 expanded-source limit), plus Step 4
cases, Step 4 rg-diff cases, and type/flag audit reports.

Honest status: PCRE2 FFI/dlopen, full Unicode tables, true streaming
chunked search, and SIMD/memchr remain **model-only** — not proven in
the shipped binary. `-P` lookaround/backreferences still exit 2 with
an honest unavailable message. No parity claim beyond the rg_diff
matrix CI actually runs; speed numbers are whatever the Step 4 CI run
measures on the same fixtures (Step 3: 4.67x slower small, 21.33x
large). Pirbaba v0.11.0 is released with the R1-R22 fixes; CI installs
the latest release — workaround removal lands only where CI proves the
new std APIs, otherwise workarounds stay and are noted as such.

Measured Step 4 (CI run 50592784314, Pirbaba 0.11.0, same fixtures):
small corpus 30 vs rg 5 ms/run = 6.00x slower; large 1000x1000 needle
291 vs 11 = 26.45x; regex `needl.` 309 vs 12 = 25.75x; no-match 55 vs
11 = 5.00x; `-j4` 0.134s vs `-j1` 0.287s, output identical. Runner
noise is large between runs (Step 3 measured 4.67x/21.33x on the same
fixtures); no speed improvement is claimed for Step 4.

## Step 5 measured (CI run 50604973154, docs commit de71836; code-green 1843432 / run 50604796127, Pirbaba 0.11.0)

Same fixtures as Step 3/4. Ratios only are recorded here (absolute
times live in the CI run log): small corpus **6.20x slower**, large
1000x1000 **26.82x slower**, regex `needl.` **28.64x slower**,
no-match **5.60x slower**. No speed improvement is claimed for
Step 5; CI runner noise between runs is large (Step 3 measured
4.67x/21.33x, Step 4 6.00x/26.45x on the same fixtures).

## Step 6 measured (CI run 50622381295, commit 600ac7f, Pirbaba 0.11.0, vs rg 15.1.0)

Same fixtures. Ratios only recorded here: small **5.71x slower**,
large **28.62x slower**, regex **29.14x slower**, no-match
**8.91x slower**. No improvement claimed: the large, regex and
no-match ratios are worse than Step 5's, and CI timing is a smoke
check, not a publishable ratio (§2). Step 6 wired PCRE2 execution,
Greek/Cyrillic folding, plain-mode streaming >=16MiB, env/TTY std
API and SWAR line scan; none of that is a measured speed win.

## Step 7

Step 7 (streaming defect fixes, reusable library, walk/stat std API
+ SIGPIPE, wider flag surface, speed/SIMD, docs fold) is in the
current push with **no CI verdict yet — unverified**. No Step 7
timing, ratio, or speed claim exists until CI measures it.

### Step 7 measured (CI run 50676825733, commit 5f3faa2, Pirbaba 0.11.0)
small 6.00x, large 25.65x, regex 28.12x, no-match 7.60x slower than
rg 15.1.0. Vs Step 6 (5.71/28.62/29.14/8.91): large/regex/no-match
better, small worse — mixed, no blanket improvement claim.

## Step 8 bench (pending CI)
Before (Step 7): small 6.00x, large 25.65x, regex 28.12x,
no-match 7.60x slower than rg. Step 8 numbers from CI run only.

Step 8 measured (CI 50725975741): small rg 7ms prg 25ms
3.57x; large 14/218ms 15.57x; regex 14/169ms 12.07x;
no-match 14/206ms 14.71x slower. Step 7 was
6.00/25.65/28.12/7.60x: three better, no-match ratio worse.

## Step 9 bench (CI green 50729347099, commit 6077b07, Pirbaba 0.11.0)
Before (Step 8): small 7->25ms 3.57x, large 14->218ms
15.57x, regex 14->169ms 12.07x, no-match 14->206ms 14.71x.
Step 9 measured: small rg 7 prg 18ms avg (19 median) 2.57x
(2.71x median); large 15/140ms 9.33x; regex 16/108ms
(106 median) 6.75x (6.62x); no-match 13/64ms 4.92x. All
four faster absolute and ratio; still slower than rg, no
SIMD in Pirbaba 0.11.0. Bench prints avg/median/min/max.
Parallel -j4 0.070s vs -j1 0.137s, output identical.
Detail: docs/speed-step9.md.

## Step 10 bench (CI green 50976732233, commit 357386d)
Default threads auto (no `-j`/`-j0` = automatic; `-j1`
single, `-jN` explicit; auto: count<8 sequential,
workers=min(cpu_count, count/4), <2 sequential;
`--files`/stdin/single-file/`-q` never spawn; deterministic
sorted merge). Built with released Pirbaba 0.12.0 (re-pin:
borrow `&s` -> `&bodlano s`, library CRLF expectation for
real CR). Bench is default-vs-default (prg auto vs rg
default), CI runner 4 cores, 5 runs + warmup, avg ratio:
small rg 6ms / prg 10ms = 1.67x; large 13/68ms = 5.23x
(4.86x median); regex 13/49ms = 3.77x; no-match
10/29ms = 2.90x (2.64x median). Step 9 (single-thread
default) was 2.57/9.33/6.75/4.92x. Same-commit previous
run measured 1.33/4.23/3.23/2.36x — CI variance is real,
both runs recorded, neither cherry-picked. `-j1` baseline
large: prg 132ms (11.00x) vs auto 68ms, so auto-parallel
is ~1.9x faster than `-j1` on the large corpus. Auto and
`-j4` output byte-identical to `-j1`. Still slower than
rg; no SIMD in released 0.12.0 (SIMD memchr is 0.13-dev).

## Step 11 bench (CI green 50987406575, commit 85e6edb)
Default-vs-rg, 4-core CI, 5 runs + warmup, avg ratio:
small 1.60x (prg 8ms / rg 5ms), large 4.73x (52/11),
regex 3.90x (39/10), no-match 2.30x slower. Step 11
pre-fix7 red run measured 1.50/5.53/3.71/2.71x and
Step 10 1.67/5.23/3.77/2.90x — mixed, CI variance is
real, no blanket improvement claim. `-j1` large baseline
10.10x. Still slower than rg; SIMD memchr is 0.13-dev,
not in released 0.12.0.

## Step 12 bench (CI green 51026813256, commit 1777d19)
Default-vs-rg, 4-core CI, 5 runs + warmup, avg ratio:
small 1.60x (prg 8ms / rg 5ms), large 4.58x (55/12),
regex 3.82x (42/11), no-match 2.27x slower (25/11).
Step 11 was 1.60/4.73/3.90/2.30x — essentially flat, CI
variance is real, no improvement claim. `-j1` large
baseline 8.83x (106/12). Still slower than rg; SIMD
memchr remains 0.13-dev, not in released Pirbaba 0.12.0.

## Step 13 bench (CI green 51030002142, commit d7803a2)
Default-vs-rg, 4-core CI, 5 runs + warmup, avg ratio:
small 3.00x, large 5.25x, regex 4.00x, no-match 2.86x
slower; `-j1` large baseline 11.87x. Same-code first run
(red only on verify expected values) measured
1.80/4.46/3.38/2.25x, `-j1` 8.31x — CI variance is
real, both runs recorded, no improvement claim. Step 12
was 1.60/4.58/3.82/2.27x. Still slower than rg; SIMD
memchr remains 0.13-dev, not in released Pirbaba 0.12.0.

## Step 14 bench (CI green 51037716121, commit 86cd0a4)
Default-vs-rg, 4-core CI, 5 runs + warmup, avg ratio:
small 2.14x (prg 15ms / rg 7ms), large 5.53x (83/15),
regex 3.94x (63/16), no-match 2.71x slower (38/14);
`-j1` large baseline 11.06x (177/16). Prior same-code
run (51037114203, red only on streaming discriminator)
measured 1.71/4.73/3.60/2.62x, `-j1` 9.27x — CI
variance is real, both runs recorded, no improvement
claim. Step 13 green was 3.00/5.25/4.00/2.86x. Still
slower than rg; SIMD memchr remains 0.13-dev, not in
released Pirbaba 0.12.0 (R32).

Step 14 safety-subset fix (CI green 51039513591,
commit b3a1fbb): small 1.60x (8/5ms), large 5.08x
(61/12), regex 3.54x (46/13), no-match 2.27x (25/11),
`-j1` large 9.45x (104/11). Same variance band as
above; no improvement claim.

## Step 15 re-pin bench (pending CI)
CI pins released Pirbaba 0.13.0 exact. SIMD memchr
(simd_memchr, SSE2 32B/iter) wired in memchr_find
(main/prefilter/line scan, len>=16; SWAR fallback below),
litfast candidate scan (single-byte, len>=16), and
swar_khonja_bait/newline. Bench numbers land here after
the CI run; no speed claim before that. Step 14 final
green was 1.60/5.08/3.54/2.27x slower, -j1 large 9.45x.
Step 15 final (CI green 51048724823, commit cb700b8,
Pirbaba 0.13.0 exact, 4-core): small 3.75x (30/8ms),
large 4.19x (67/16), regex 3.24x (55/17), no-match
2.60x (39/15) slower; -j1 large 5.41x (92/17).
Step 14 final green was 1.60/5.08/3.54/2.27x, -j1
9.45x. Mixed: large/regex/-j1 better, small/no-match
worse; CI variance real, no blanket SIMD speed claim.

## 0.13.1 re-pin bench (pending CI)
Same bench as Step 15 (default auto + -j1 vs rg). Numbers
land here after the CI run. Step 15 (0.13.0) final was
3.75/4.19/3.24/2.60x slower, -j1 large 5.41x, mixed.
0.13.1 re-pin final (CI green 51079287244, commit aea18a7,
Pirbaba 0.13.1 exact, 4-core): small 3.83x (23/6ms median),
large 4.25x (51/12), regex 3.15x (41/13), no-match 2.42x
(29/12) slower; -j1 large 5.38x (70/13). Step 15 (0.13.0)
3.75/4.19/3.24/2.60x, -j1 5.41x. Mixed/flat, CI variance
real, no blanket SIMD speed claim.

## Step 16 bench (pending CI)
SIMD threshold 16 -> 64 all three memchr sites; R30 classic
mask/multiply count; tagged Pike frontier. Numbers land
after CI. 0.13.1 re-pin was 3.83/4.25/3.15/2.42x slower,
-j1 5.38x.
Step 16 final (CI green 51083625171, commit a93a321,
Pirbaba 0.13.1 exact, 4-core): small 3.62x (29/8ms
median), large 3.92x (51/13), regex 3.07x (46/15),
no-match 2.69x (35/13) slower; -j1 large 5.14x (72/14).
Threshold-64 run 51082754194: 4.14/4.33/3.79/2.92x,
-j1 6.21x -- rejected. Re-pin threshold-16:
3.83/4.25/3.15/2.42x, -j1 5.38x. Mixed, variance real.

## Step 17 bench (pending CI)
SIMD hybrid hit-distance dispatch: len>=48 hole prothom
32B SWAR, miss hole baki simd_memchr (memchr_find, litfast
candidate, swar bait); len 16..47 SIMD puro, <16 SWAR.
Reject rule age thekei: bench/run_memchr_micro.sh A/B
ek-i run-e near-hit (dist 4/31) median >=10% bhalo ar
far/no-hit (256/none) <=3% kharap na hole hybrid
complexity-r dam nai, per-site reject hobe. Startup/spawn:
worker setup_clone (prog clone, PCRE2 code share),
cpu_count popcount; bench/profile_startup.sh report.
Tentative-match Pike queue successive rescan linear kore.
Numbers land after CI; Step 16 was 3.62/3.92/3.07/2.69x
slower, -j1 large 5.14x, mixed, no blanket claim.
Fix2 note: prothom hybrid sob site-e bench kharap
(4.17/6.57/4.53/3.17x, -j1 10.93x vs Step 16
3.62/3.92/3.07/2.69x, -j1 5.14x; newline hit ~63B,
32B prefix miss proti line-e) -- memchr_find ar swar
hybrid REJECTED by measurement, SIMD-whole fire gelo.
Litfast hybrid microbench siddhanto baki. AST alloc
dyn-reserve theke alada (patlen*32+4096), le_cache,
taint ring-scan shortcut.
Fix4 note: litfast hybrid-o bench kharap (4.14/7.93/
5.19/3.14x, -j1 12.33x) -- sob hybrid site REJECTED,
SIMD-whole-i thake; microbench report-only thakbe.
Step 17 final: CI green 51116773663 commit 41e1f5d,
Pirbaba 0.13.1, bench 3.14/3.35/2.89/2.38x slower
(22/7, 57/17, 52/18, 31/13 ms), -j1 5.00x (85/17).
Step 16 chilo 3.62/3.92/3.07/2.69x, -j1 5.14x -- sob
ratio ektu bhalo, kintu CI variance real, blanket claim
noy. Microbench: prefix0 (SIMD whole) sob dist-e fastest
(dist4 6 vs hybrid32 17, dist31 6 vs 18, dist63 9 vs 19,
dist256 18 vs 28, none 202 vs 212 ns/call) -- hybrid
sob site REJECTED by measurement. Startup profile:
version 2ms, files 3ms, needle j1 15ms, auto 22ms,
empty 6ms; rg version 3ms needle 6ms.

## Step 18 bench (pending CI)
aa taint exemption + queue drain batching (count-matches),
bytes-aware auto spawn (4MiB grain), AST lazy-grow + prog
shrink-copy. Bench CI-te mapbe, blanket claim na.
Step 18 final: CI green 51133953269 commit 262bc44,
Pirbaba 0.13.1, bench 1.86/2.57/2.07/1.50x slower,
-j1 5.15x. Step 17 chilo 3.14/3.35/2.89/2.38x, -j1
5.00x -- default ratio bhalo (bytes-aware auto small
corpus-e sequential: startup auto 12ms = j1 12ms, age
auto 22 vs j1 15), kintu CI variance real, blanket
claim na. aa profile 35k line: a+b|aa|a 1481ms (age
20726-32494ms, drop-taint false-positive rescan chilo
root cause), aa255 1452ms (age 75368ms).

## Step 19 bench (pending CI)
Worker self clone+setup (template snapshot, spawn-as-you-go),
capture merge zero-copy adopt (>=32768) + out_char capture
fast path, dyn reserve 32768 -> 24576 (8192 cache entry x
max 3 chain state). Bench CI-te mapbe, blanket claim na.
Step 18 chilo 1.86/2.57/2.07/1.50x slower, -j1 5.15x.
Step 19 final: CI green 51138881064 commit 72a9aad
(fix2; prothom 1050677 run 51136801861 ar fix1 ee59cf1
run 51138040009 red, parallel_pcre2 segfault R35),
Pirbaba 0.13.1, bench median 2.00/3.07/2.33/1.62x
slower (14/7, 46/15, 35/15, 21/13 ms), -j1 6.00x
(90/15). Step 18 chilo 1.86/2.57/2.07/1.50x, -j1
5.15x -- ratio kharap, CI variance real, improvement
claim na. Startup: version 3ms, files 3ms, needle j1
15ms, auto 15ms, empty 5ms; rg version 4ms needle 7ms.

## Step 20 bench (pending CI)
Rarest-byte anchor (needle-e 'e' 50 lakh candidate-er bodole
'd' 10 lakh), literal-only VM skip, PCRE2 candidate prefilter
(sequential, R35 parallel na), plain-print fast path.
Symmetric prg -j1 vs rg -j1 bench + profile_large
(scan/print/walk alada) CI-te mapbe, blanket claim na.
Step 19 chilo 2.00/3.07/2.33/1.62x slower, -j1 6.00x
(prg -j1 vs rg default parallel -- single-vs-single na).
Step 20 final: CI green 51221912407 commit 4c26d05
(fix2; 6c1e89a run 51220893404 red backref_named prefilter
bhul, 8477848 run 51221370411 red amar column expectation),
Pirbaba 0.13.1, bench median 1.14/1.50/1.58/1.60x slower
(8/7, 18/12, 19/12, 16/10 ms), -j1 vs rg default 2.42x
(29/12), symmetric -j1 vs rg -j1 1.81x (29/16). Step 19
chilo 2.00/3.07/2.33/1.62x, -j1 6.00x (90/15) -- sob
ratio bhalo, -j1 absolute 90 theke 29ms, kintu CI variance
real (tin run-e large auto 28/16/18ms), blanket claim na,
ekhono rg theke slower. Profile: files 3ms, nomatch -j1
28, needle -j1 29, nofilename 28, regex 31, pcre2 -j1 34
(rg pcre2 -j1 50), auto 17, rg -j1 15 -- scan-i ekhon
prodhan khoroch, print/walk chhoto.

## Step 21 bench (pending CI)
Pair SWAR scan rejected by measurement (51223769687:
2.22/3.61/3.72/1.56x, -j1 121ms); pair check candidate-e,
back-scan SWAR, open+fstat per-file + profile_many
(1000 small file) CI-te mapbe, blanket claim na.
Step 20 chilo 1.14/1.50/1.58/1.60x slower, -j1 29ms,
symmetric -j1 1.81x.
Step 21 final: CI green 51224689484 commit a43cf67,
Pirbaba 0.13.1, bench median 1.38/1.60/1.62/1.71x slower
(11/8, 24/15, 26/16, 24/14 ms), -j1 vs rg default 2.38x
(38/16), symmetric -j1 1.41x (38/27). Step 20 chilo
1.14/1.50/1.58/1.60x, -j1 29ms, symmetric 1.81x --
mixed, CI variance real, blanket claim na, ekhono slower.
profile_many 1000 small: prg -j1 15, auto 17, nomatch 14;
rg -j1 15, auto 12 ms.

## Step 22 bench (pending CI)
Auto stat-loop size cache (entry +32, raw stat, adapter nai),
paths adopt (copy nai), ignore-probe listing mask (absent
ignore file-e failed open nai), pair-scan early-skip+rarity
density-probe gate retry (anchor <=12, partner >=8,
64 mithya/1024B hole switch, baki >=8192), first-set SIMD try hang-e revert
(candidate+frontier timeout, SWAR-i thake).
profile_many + profile_large first_set CI-te mapbe, blanket
claim na. Step 21 chilo 1.38/1.60/1.62/1.71x slower, -j1
38ms, symmetric 1.41x, many -j1 15ms = rg, auto 17 vs 12.
Step 22 final: CI green 51249991735 commit 6cd5d59
(fix1-6: first-set chunked SIMD hang candidate gate-e
51230254411/51246189102, count1 SIMD stream frontier hang
51248726272, revert SWAR; ignore_nested amar expectation
bhul), Pirbaba 0.13.1, bench median 1.33/1.13/1.36/1.42x
slower (8/6, 17/15, 19/14, 17/12 ms), -j1 28ms,
symmetric 1.17x (28/24). Step 21 chilo 1.38/1.60/1.62/
1.71x, -j1 38ms, symmetric 1.41x -- ratio bhalo kintu CI
variance real (fix5 run-e 1.17/1.25/1.33/1.36x, -j1 24ms),
blanket claim na, ekhono rg theke slower. profile_many
prg -j1 13, auto 14, rg -j1 13, auto 10ms (Step 21: prg
15/17, rg 15/12). profile_large first_set 2514ms,
first_set_nomatch 965ms -- alternation first-set VM
candidate khoroch ekhon sobcheye boro fank, Step 23 gate.

## Step 23 bench (pending CI)
Alternation required-literal prefilter (pure branch <=8,
per-branch next-hit cache candidate loop-e, alt_exact hit-e
VM skip), span first-set skip, SWAR 32B first-set unroll.
profile_large first_set/first_set_nomatch/count/span CI-te
mapbe. Step 22 first_set 2514ms, nomatch 965ms chilo;
blanket claim na, CI variance real.
Step 23 final: CI green 51258868755 commit f282ec2
(fix1 alt span fast path + CR/passthru guard, fix2 alt_exact
stale flag, fix3 passthru expectation amar bhul), Pirbaba
0.13.1, bench median 1.25/1.50/1.53/1.53x slower
(10/8, 24/16, 26/17, 23/15 ms), -j1 38ms, symmetric 1.41x
(38/27) -- runner slow chilo (needle_j1 38ms, fix2 run-e
27ms), variance real, blanket claim na. profile_large
first_set 411ms (Step 22: 2514ms), first_set_nomatch 71ms
(Step 22: 965ms), first_set_count 1225ms, first_set_span
1382ms; fix2 run-e eki profile 209/44/627/758ms chilo
(needle_j1 27ms) -- count/span ekhono boro fank, Step 24
gate. Ekhono rg theke slower headline-e.

## Step 24 bench (pending CI)
Alt branch-hit span (first-set mithya candidate baad),
candidate count cache dedup (cm+stats ek scan), complex
branch required-run gate. profile_large first_set/count/
span/complex CI-te mapbe. Step 23 count 627-1225ms, span
758-1382ms chilo; blanket claim na, CI variance real.
Step 24 final: CI green 51262205077 commit 33201cc
(fix1 version pins, fix2 plain -o print + cx_word amar
expectation bhul), Pirbaba 0.13.1, bench median
1.43/1.40/1.38/1.43x slower (10/7, 21/15, 22/16, 20/14
ms), -j1 34ms, symmetric 1.26x -- runner slow chilo
(needle_j1 33ms), variance real, blanket claim na.
profile_large first_set 306ms, nomatch 58ms, count 219ms
(Step 23: 627-1225ms; fix1 run-e 173ms needle_j1 27ms),
span 805ms (fix1 run-e 737ms; plain -o print-e mapjoggo
labh dekha jay ni, output write-i prodhan), complex
cat.*|dog|bird|fish 3455ms (fix1 run-e 2268ms) -- complex
branch VM proti line-e ekhono boro fank, Step 25 gate.
Ekhono rg theke slower headline-e.

## Step 25 bench (pending CI)
Complex branch-anchored verify (sob branch required run
prefix hole hit theke anchored VM, na mille fallback),
span output batching (path/lineno prefix cache, ek reserve-e
prefix+span+newline). profile_large complex/span/count
CI-te mapbe. Step 24 complex 2268-3455ms, span 737-805ms
chilo; blanket claim na, CI variance real.
Step 25 final: CI green 51265600160 commit bcc91da
(fix1; 2decead run 51264689220 red amar 2 gate expectation
bhul), Pirbaba 0.13.1, bench median 1.14/1.36/1.40/1.46x
slower (8/7, 19/14, 21/15, 19/13 ms), -j1 33ms,
symmetric 1.32x -- variance real, blanket claim na.
profile_large first_set 305ms, count 215ms, span 788ms
(Step 24: 737-805ms -- batching-e mapjoggo labh nai,
output byte copy-i bound), complex 661ms (Step 24:
2268-3455ms -- anchored verify-e boro labh), complex_span
1699ms, complex_count 1592ms -- per-occurrence anchored
rescan ekhon fank, Step 26 gate. Ekhono rg slower headline-e.

## Step 26 bench (pending CI)
Pure zero-VM + interval frontier + occurrence cache;
complex/count/span/interval profile CI-r pore.
Step 26 final: CI green 51270788344 commit 92b840f,
bench 1.50/1.33/1.31/1.45x slower, -j1 2.00x, symmetric
1.18x. Profile: complex 272ms (Step 25: 661), complex_span
738ms (1699), complex_count 658ms (1592), interval
13613ms fank. Variance real, blanket claim na, rg slower.

## Step 27 bench (pending CI)
Interval root: class-skip loop close pos hariye [a-z] branch-e
required run banto na, alt table fail, proti line-e puro VM.
Fix class_end save (required+interval), run-choice scoring
(len/rarity/interval/proof), anchored definitive span seed
(fallback scan nai, VM-at-hit seed skip). Discriminator
count/nomatch/dot/span + runchoice profile CI-te mapbe.
Step 26 interval 13613ms (docs-final run-e 19478ms, pure
14194ms), complex 272ms chilo; blanket claim na, variance real.
Step 27 discriminator CI green 51274562446 commit b3e247f:
interval 15502, count 15321, nomatch 15469, span 32236,
dot 393, first_set 301, complex 399ms -- print/candidate
na, class branch extraction fail-e puro VM-i root.
Step 27 final: CI green 51280197832 commit 3776d25
(fix1 gate expectation amar bhul, fix2 cache epoch ABA),
Pirbaba 0.13.1, bench median 1.29/1.33/1.47/1.43x slower
(9/7, 20/15, 22/15, 20/14ms), -j1 2.27x, symmetric 1.31x
-- mixed, variance real (fix1 run-e interval 271ms,
needle_j1 29ms; final-e 372/33ms), blanket claim na.
Profile: interval 372 (discriminator 15502), pure 340
(11061), count 228 (15321), nomatch 71 (15469), dot 372
(393), span 2796 (32236), cm 2695, runchoice_the 1694,
runchoice_needle 106, needle_span 141, complex 376,
complex_span 861, complex_count 757, first_set 310ms.
Interval span/cm ekhono VM frontier fank, rg slower.

## Step 28 bench (pending CI)
Interval span zero-VM prefix matcher (desc atom+run, DP
preferred end), runchoice_the VM skip, single-pattern
run-choice table (count 1), span prefix/plain cache +
1MiB out buffer. profile_large interval span/cm,
runchoice_the span/cm, single interval/the CI-te mapbe.
Step 27 span 2796, cm 2695, runchoice_the 1694ms chilo;
blanket claim na, CI variance real.
Step 28 final: CI green 51299714195 commit 33b2067
(fix1 brace-lazy VM parity, fix2 gate expectation
rg-correct + octal unicode fixture), Pirbaba 0.13.1,
bench median 1.38/1.50/1.53/1.53x slower (11/8, 24/16,
26/17, 23/15ms), -j1 2.44x, symmetric 1.50x -- variance
real (fix1 run-e eki code-e rg_needle_j1 15ms, final-e
27ms; runner-i dhire), blanket claim na.
Profile (final run): interval 1532, pure 1342, count
1350, nomatch 87, dot 499, span 2916, cm 2836,
runchoice_the 2572, runchoice_the span/cm 2567/2565,
single interval span/cm 2106/2017, single_the 1413,
single_the_span 1407, first_set 404, complex 501,
complex_span 1183, complex_count 1106, needle_j1 38ms.
Fix1 run (dhruto runner, eki code): interval 951, span
1844, runchoice_the 1323, single interval span 1247,
single_the 677, needle_j1 28ms. Honest limit: interval
line/count zero-VM desc scan Step 27 anchored 372/228ms
theke ekhono beshi (runner-normalized-o), span/cm
output-bound fank-i, rg slower headline-e.
