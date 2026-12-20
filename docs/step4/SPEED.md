# Step 4 Speed Plan — SWAR / memchr / SIMD / DFA

> Plan only. Nothing in this document is implemented or measured yet.
> Every number below is either the Step 3 measured baseline (quoted with
> its source) or an explicitly labelled **target/gate**, never a
> prediction and never a claim. Written is not working; a target is not
> a result. CI is the judge for correctness; bench ratios follow
> `docs/BENCH.md` (median/median, direction in words, correctness gate
> before timing, all workloads reported including regressions).

## 1. Measured baseline (Step 3, the thing Step 4 must beat)

Source: `docs/BENCH.md`, "Step 3 measured" — CI run 50529832582,
commit `f6562e9`, Pirbaba 0.10.1, against ripgrep 15.1.0.
Correctness at that point: `rg_diff` 122/122, selftest 40/40 + 81/81
per-module, cases 60/60 + Step 3 cases 80/80, JSON differential 15/15.

| Workload | pirbaba-ripgrep | rg | Ratio |
|---|---:|---:|---:|
| Small fixture (100 files × 1000 lines), `needle` | 28 ms/run | 6 ms | **4.67× slower** |
| Large corpus (1000 × 1000), `needle` | 256 ms/run | 12 ms | **21.33× slower** |
| Large corpus, regex `needl.` | 279 ms/run | 11 ms | **25.36× slower** |
| Large corpus, no match | 56 ms/run | 11 ms | **5.09× slower** |
| Large corpus `-j4` vs `-j1` (self) | 0.113 s vs 0.256 s | — | 2.27× self-speedup, output identical |

History for scale: Step 1 small fixture 41.60× slower → Step 2 6.86× →
Step 3 4.67×; large literal ~33.07× (Step 2) → 21.33× (Step 3).
Progress is real and the gap is still large. **No speed-parity claim
exists or is made by this plan.**

Caveats that bind every comparison in Step 4:

- These are CI timings on shared runners — `BENCH.md` §2/§6 calls CI
  timings smoke-grade. They are good enough to rank workloads and to
  see order-of-magnitude gaps; they are not publishable precision.
  Step 4 re-baselines on the same machine class in the same session
  before/after each change, and records thread counts (`-j`) for both
  binaries — the Step 3 table does not state them for the headline
  rows, and an unstated thread count can manufacture or erase a ratio.
  Report `-j1` vs `-j1` (single-thread engine speed) and default vs
  default (what a user feels) as separate rows, never blended.
- Ratios are per-workload. No blended score (`BENCH.md` §8.2 rule 4).

## 2. Diagnosis — where the time plausibly goes (to be proven, §3)

Reading the Step 3 code path (`src/main.prr`, `src/literal.prr`,
`src/rx_engine.prr`) suggests four stacked costs. This is a hypothesis
list, not a profile; §3 exists to confirm or kill each item before
optimising it.

1. **Multiple full passes over every byte.** A file is read whole (or
   mmap'd ≥ 1 MiB), the required-literal prefilter scans the whole
   buffer (`lit_search_tbl`, `main.prr` whole-file prefilter skip),
   then the per-line search scans matching lines again, and line
   splitting scans for `\n` again. On the large corpus that is ≥ 2–3
   byte-at-a-time passes over ~1000 files before output cost. The
   no-match row proves the floor: even when the prefilter skips all
   real searching, we still pay 56 ms vs rg's 11 ms (**5.09×**) for
   walk + open + read + one scalar scan.
2. **Scalar byte loops everywhere.** `st2_memchr` is a model with a
   byte-at-a-time loop; there is no word-at-a-time (SWAR) scan and no
   SIMD anywhere in the tree. BMH (`lit_search_tbl`) calls
   `lit_match_at` — a from-byte-0 compare — at *every* candidate
   position before consulting the skip table, so positions that the
   last byte alone would reject still pay a compare call.
3. **Pike VM regex simulation.** `rx_engine.prr` is a Thompson NFA /
   Pike VM: per input byte it steps a thread set through epsilon
   closure. That is linear-time and correct for captures, but it is
   roughly an order of magnitude more work per byte than a DFA
   transition table lookup — consistent with regex `needl.` at
   **25.36×**, barely worse than literal only because the literal
   prefilter (`needl`) does most of the rejecting first. A regex with
   no usable required literal (e.g. `[0-9]+[a-z]`, `a.*b.*c` with
   short literals) has no such shield and is currently unmeasured —
   Step 4 must measure it before claiming anything about regex speed.
4. **Per-file fixed costs on many-small-files.** The large corpus is
   1000 files; the ratio *worsens* from 4.67× (100 files) to 21.33×
   (1000 files) while rg only goes 6 ms → 12 ms. Per-file work —
   walk/`getdents64`, open, stat/size probe, read-into-growing-buffer,
   close, ignore-rule evaluation, path handling — is therefore a
   first-class suspect alongside scanning. Amdahl's law applies:
   if walk+read is half the 256 ms, infinitely fast scanning caps
   the large-corpus gain at 2×. §3 measures the split; the tier order
   in §9 follows the measurement, not this guess.

What is already real and must not regress: parallel `-j` (2.27× at
`-j4` on the large corpus), mmap ≥ 1 MiB, prebuilt BMH table reused
across lines, required-literal prefilter, buffered output.

## 3. Tier 0 — Measure first (gate for everything else)

No optimisation lands without a before/after pair on the same corpus,
same session, same flags, correctness gate green (`BENCH.md` §5).

- **Phase breakdown.** Add env-gated internal counters/timers
  (walk, open/stat, read/mmap, prefilter scan, line split, verify/
  regex, output formatting, write) reported only under a bench env
  var, never in normal output. Internal figures are *in addition to*
  whole-process time, never instead of it (`BENCH.md` §7.3). Counters
  also record: bytes scanned per pass, files opened, prefilter
  candidates, verify calls, lines examined vs lines matched. If
  counters say a pass touches each byte 3 times, that is the bug;
  the fix is architectural (§5), not a faster loop over 3 passes.
- **Corpus set** (deterministic, seeded, generated outside the repo,
  per `BENCH.md` §3): keep the Step 3 small/large fixtures for
  continuity, add `one-big-file` (~100 MB, ~80-byte lines),
  `many-small` (~10k files × ~50 lines), `no-match`, `near-match`
  (many `needl` prefixes, few full matches — punishes verify),
  `dense-match` (10–50% lines match — punishes output), and
  `regex-no-literal` (pattern with no required literal ≥ 2 bytes).
  Each corpus records seed, bytes, files, match density.
- **Re-baseline** Step 3 HEAD on this set before touching the search
  path, so Step 4 deltas are against a same-session baseline, not
  against the CI numbers in §1 alone.
- **Acceptance rule per change:** median improves on its target
  workload(s), no other workload regresses > 5% median, `rg_diff`
  stays 122/122 (or grows), selftests/cases stay green in CI. A
  change that fails this is reverted or kept behind the measurement
  that justifies it — not kept on hope.

## 4. Tier 1 — SWAR memchr (pure Pirbaba, no compiler change needed)

The highest-leverage portable step. Pirbaba already exposes 64-bit
loads (`poro64`, used ~179 times in `src/`), so an 8-bytes-at-a-time
scan is expressible today in `onirapod` code with the existing
small-function discipline (≤ 6 args, < ~40 locals — the P9 lesson).

### 4.1 Primitives to build (one module, scalar reference kept)

- `memchr1(buf, len, byte) -> pos|-1` — SWAR: broadcast the byte to
  all 8 lanes (`byte * 0x0101010101010101`), then the classic
  zero-byte detection on `w ^ broadcast`:
  `((x - 0x0101…) & ~x & 0x8080…)` nonzero ⇒ a lane matched; locate
  the lane by scanning the word's bytes (or a multiply/ctz trick if
  semantics allow — see risks). Process 32 bytes per iteration
  (4 independent words) to hide load latency, then 8, then scalar.
- `memchr2` / `memchr3` — two/three target bytes in one pass (OR of
  per-byte zero-detects). Uses: case-insensitive first byte (`n|N`),
  alternation first-byte sets, regex start-byte sets of size ≤ 3.
- `memrchr1` — backwards variant for expanding a candidate to its
  line start.
- `count_byte` / `find_nul` — same core for binary detection and
  line counting, replacing scalar NUL/newline scans.

### 4.2 Where it plugs in

- **Newline scan** for line splitting (currently scalar).
- **Candidate generation:** scan for the needle's *rarest* byte
  (frequency-ranked at pattern setup; for `needle`, `d`/`l` beat
  `e`), then verify the full literal at `pos - offset`. This
  replaces or fronts BMH where the rare byte is rare enough; BMH
  stays for patterns whose every byte is common. Choose by measured
  candidate density, not by dogma — keep both, dispatch by pattern
  stats, A/B on `near-match`.
- **Prefilter scan** for regex required literals (same candidate
  path), and **start-byte set scan** for regexes with no required
  literal but a small first-byte set.
- **Binary/NUL detection** over the first block.

### 4.3 Correctness and safety rules (non-negotiable)

- **Never read past the buffer.** SWAR word loads must stay inside
  `[buf, buf+len)`: scalar head to alignment (if needed), word body,
  and a final *overlapping* last word (`buf+len-8`) with already-seen
  lanes masked — or scalar tail. Reading past an mmap'd file's end
  can fault on a page boundary (SIGBUS/SIGSEGV); reading past a heap
  buffer is a silent correctness bug. The overlapping-word trick is
  only for the *search* (idempotent), with match positions
  deduplicated by construction (mask lanes `< len-8` on the last
  word, or accept re-finding and verify bounds before reporting).
- **Probe `poro64` semantics first:** unaligned load allowed?
  (x86-64 hardware yes; Pirbaba codegen must not assume alignment
  and fault or miscompile.) Signed `songkhya` arithmetic: the SWAR
  subtraction/borrow trick and right shifts need defined behaviour
  on high-bit-set words — verify logical vs arithmetic shift and
  overflow behaviour with a probe program in CI before relying on
  them; if signed semantics bite, file a Pirbaba problem (unsigned
  type or logical-shift builtin) and use a formulation that is
  correct under the semantics that exist. Do not guess.
- **Differential tests:** SWAR vs scalar reference on generated
  buffers — every length 0..~130, every alignment offset 0..7,
  match at first/last byte, no match, all-bytes-match, needle bytes
  `0x00`/`0x80`/`0xFF`, page-boundary-sized buffers. These run in CI
  as module selftests like the existing `st*_` models, then the
  wired path must keep `rg_diff` 122/122.

Expected effect (hypothesis for §3 to verify, not a claim): the scan
passes get several× cheaper per byte; whole-process gain is bounded
by the non-scan share measured in Tier 0.

## 5. Tier 2 — Fuse the passes; candidate-driven search

Faster loops over three passes still lose to one pass. Restructure
the per-file search so each byte is touched ~once on the common path:

1. **Candidate-driven line search.** Instead of prefilter-whole-file
   then re-scan lines: run the rare-byte/literal candidate scan over
   the buffer once; for each candidate, expand to line bounds
   (`memrchr1` for `\n` backwards, `memchr1` forwards), verify the
   full pattern (literal compare or regex) *only on that line*, emit
   if it matches, then resume scanning after that line's end (a line
   is reported once; `-o`/`--count-matches` resume inside the line
   deliberately). Non-candidate lines are never line-split, never
   regex-stepped. This deletes one full pass and most per-line work
   on sparse-match corpora — the common case.
2. **BMH verify order fix** where BMH remains: test last byte, then
   first byte, then the middle; or verify with word compares
   (`poro64` xor + mask for patlen ≥ 4, head/tail overlap) instead
   of byte-at-a-time `lit_match_at`. Sunday/quick-search shift
   (using the byte after the window) is a candidate variant — A/B it,
   keep the winner per corpus, document the loser.
3. **Prefilter quality.** Extract the *best* required literal, not
   just the longest: score by length and byte rarity; consider an
   inner literal when prefix/suffix are weak; for alternations of
   literals (`foo|bar|baz`, multi `-e`/`-F`), a small Aho-Corasick
   or a `memchr`-on-first-byte-set + verify beats running BMH once
   per alternative. Teddy-style bucketed verification is a SIMD-tier
   idea (§7); the SWAR version is first-byte-set + word-compare
   verify.
4. **Early exits stay early:** `-l`, `-q`, `-m` stop at first/Nth
   match without scanning the rest of the file; count modes scan
   candidates only. Verify each mode actually short-circuits in the
   fused path — a fusion that breaks early exit is a regression on
   dense corpora even if sparse improves.
5. **Modes that cannot use candidates** (`-v` invert, context
   `-A/-B/-C`, multiline `-U`, replace, JSON) keep a line-oriented
   path but share the SWAR newline scan and word-compare verify.
   Their speed is reported separately; do not let the fast path's
   numbers speak for them.

## 6. Tier 3 — Per-file / I/O floor (the 21.33× suspect)

If Tier 0 shows walk+open+read dominating the large corpus, this tier
outranks §5. Levers, each measured alone:

- **Fewer syscalls per file:** use `d_type` from `getdents64` to
  avoid a stat per entry where the filesystem provides it; one
  `open` + size from `fstat` (or read-until-EOF into a reused,
  right-sized buffer) + `close`; no size-probe-then-reopen, no
  per-file allocation churn — per-worker buffer reuse already
  partially exists, audit it.
- **Ignore-rule cost:** compiled ignore matching per path (avoid
  re-parsing/re-scanning rule lists per file); skip descending
  ignored directories without stat'ing children. Measure on a tree
  with real `.gitignore` depth, not only the flat bench fixture.
- **mmap threshold tuning:** currently ≥ 1 MiB. Sweep thresholds
  (64 KiB / 256 KiB / 1 MiB / never) on `many-small` and
  `one-big-file`; mmap setup+faults can lose on small files and win
  on large — publish the sweep, pick by data. Keep `--no-mmap`
  escape hatch semantics and the SIGBUS-on-truncation caveat
  documented (upstream has the same exposure).
- **Parallel scaling:** `-j4` gave 2.27× self-speedup; find the
  ceiling — walk serialised vs search parallel, work-queue
  granularity (per-file vs per-directory batches), output locking/
  buffering per worker, false sharing of counters. Report scaling
  `-j1/-j2/-j4/-j8` for both binaries; a default-threads win that is
  only "more threads than rg chose" is not an engine win and will be
  labelled as such.
- **Startup cost:** the small fixture (28 ms vs 6 ms) includes
  process start, pattern compile, table builds. Measure bare
  `--version`/no-match-tiny-file floor for both; shave fixed setup
  (lazy table builds, no selftest registration cost in the hot
  binary if measurable) only if the floor is a real share.

## 7. Tier 4 — True SIMD (needs Pirbaba compiler support)

Honest status: **Pirbaba today exposes no vector types, no SIMD
intrinsics, and no inline assembly that this repo can use** (nothing
in `src/` references xmm/ymm/AVX/SSE; the dlopen/FFI route that could
reach libc's SIMD `memchr`/`memmem` is itself unproven — R17,
`st4_pcre2_dlopen` is a model that touches no real library). So SIMD
is a **compiler ask**, filed as a Pirbaba problem with this plan as
the use case, not something this repo can fake:

- **Ask, minimal first:** (a) CPU feature detection builtin
  (CPUID: SSE2/SSSE3/SSE4.2/AVX2/BMI2, OSXSAVE/XCR0 check for AVX),
  (b) 128-bit vector load/store + broadcast + compare-eq +
  movemask intrinsics (SSE2 is baseline on x86-64 — no dispatch
  needed for the first slice), (c) `tzcnt`/ctz builtin for
  movemask bit scans, (d) later 256-bit AVX2 forms behind runtime
  dispatch, AVX-512 only if a measured corpus justifies it
  (downclocking/complexity; upstream rg's Teddy uses AVX2-class
  kernels and treats AVX-512 cautiously), (e) NEON equivalents when
  ARM64 is run-verified, not before.
- **Kernels in priority order:** `memchr1/2/3` (16/32 bytes per
  iteration, movemask + tzcnt), newline+NUL combined scan,
  Teddy-style multi-literal prefilter (nibble-shuffle bucket masks —
  needs SSSE3 `pshufb`; this is upstream's core trick for
  alternations and regex literal sets), shufti-style character-class
  scan for regex start classes. Each kernel keeps the SWAR and
  scalar versions as fallbacks; dispatch once at startup.
- **Interim probe (only if FFI lands for PCRE2):** calling libc
  `memchr` would import a SIMD scan without compiler work — but it
  makes speed depend on the host libc, complicates the
  single-binary/no-libc story, and must be labelled as borrowed
  speed wherever reported. Prefer std exposing `memchr` (implemented
  in Pirbaba's own runtime, SWAR now, SIMD when codegen allows) —
  that is the durable fix and helps every Pirbaba program.
- **Gate:** SIMD work starts only when the compiler slice is proven
  in CI on a probe program (correct results + feature dispatch on a
  machine without AVX2 falling back cleanly). Until then, Tier 1
  SWAR is the scan engine and targets in §10 assume SWAR only.

## 8. Tier 5 — Lazy DFA for regex (kill the per-byte thread set)

Current: Pike VM over the whole candidate line (after prefilter).
Plan: a lazy (on-demand subset-construction) DFA in the style of
RE2 / Rust `regex-automata`, scoped to what this engine's subset
needs, with the Pike VM retained as the correctness engine:

- **Construction:** DFA states = epsilon-closed NFA state sets,
  built lazily per (state, byte-class) and cached; byte equivalence
  classes (≤ 256, typically far fewer) computed from the pattern's
  classes/literals so transitions are per-class, not per-byte.
  Bounded cache (state cap + total transition memory cap); on
  blowup, stop caching / fall back to Pike VM for that pattern —
  never unbounded memory, never wrong answers.
- **Semantics split (the important honesty point):** the DFA answers
  *existence and match end* fast; it does not by itself give
  leftmost-first spans or capture groups. Use it as (1) a
  whole-buffer/line reject-or-accept filter in front of Pike VM,
  and (2) to find candidate match regions, then re-run Pike VM only
  on the candidate line/region for exact span + captures (replace,
  `-o`, JSON). Anchors (`^ $ \A \z`), `\b/\B`, lazy quantifiers,
  and multiline mode are handled by state flags / start-state
  variants or by excluding those patterns from the DFA path —
  enumerated per construct in tests, not assumed.
- **Start acceleration:** unanchored search starts the DFA at every
  position in the worst case; combine with §4/§5 prefilters
  (required literal, start-byte set via `memchr2/3`, or a
  "start state stays dead until byte ∈ S" skip table) so the DFA
  mostly runs on candidate regions. Anchored patterns skip the
  prefilter and run the DFA directly.
- **Threading:** DFA cache is per-worker or read-mostly with a lock
  on miss; a shared mutable cache without synchronisation is a race
  (log as Pirbaba problem if std primitives are missing, don't paper
  over with retries/sleeps — roadmap rule).
- **Verification:** differential fuzz DFA-vs-Pike on generated
  patterns/texts (existence + end position must agree; spans from
  Pike unchanged), state-cap fallback tests, `rg_diff` unchanged,
  plus the `regex-no-literal` corpus from §3 as the speed witness.
  Patterns outside the DFA subset fall back silently *in speed only*
  — behaviour identical, and the fallback list is documented.

Expected effect (hypothesis): regex-without-literal goes from
thread-set-per-byte to table-lookup-per-byte; regex-with-literal
(`needl.`, 25.36×) is bounded more by candidate/verify and I/O
costs, so DFA alone will not fix that row — §5/§6 do.

## 9. Sequence (each step gated by §3's acceptance rule)

1. **Tier 0:** counters + corpus set + same-session re-baseline.
   Publish the phase split; reorder tiers below if it contradicts §2.
2. **Tier 1:** SWAR `memchr1/2/3`, `memrchr1`, newline/NUL scans +
   differential tests; wire into newline split, binary detect,
   prefilter candidate scan.
3. **Tier 2:** candidate-driven fused search; BMH verify-order/word
   compare; prefilter scoring; early-exit audit per mode.
4. **Tier 3:** per-file syscall/alloc audit, ignore-match cost,
   mmap threshold sweep, parallel scaling report, startup floor.
   (Move earlier if Tier 0 says I/O dominates.)
5. **Tier 5:** lazy DFA + Pike fallback + differential fuzz.
6. **Tier 4:** file the Pirbaba compiler ask (CPUID, vector
   intrinsics, ctz, std `memchr`) at Step 4 start so it can land
   whenever; implement kernels only after the probe gate passes.
   SWAR remains the fallback forever — it is also the ARM/other-
   target story until NEON exists.

At each gate: report (1) CI verdict on the exact commit, (2) bench
table vs same-session baseline with regressions named, (3) what is
still missing. No step's numbers are quoted without their corpus,
flags, thread counts, and machine class.

## 10. Honest targets (gates, not predictions)

Targets are acceptance gates chosen to be ambitious but physically
plausible given Amdahl limits and a SWAR-only scan engine. Missing a
target is a reported result, not a failure to hide; hitting one by
changing flags/corpus/thread counts is cheating and invalidates the
row. Parity with rg (1.00×) is **not** a Step 4 target: upstream
combines SIMD Teddy prefilters, a mature DFA, parallel walk, and
years of tuning; claiming parity as a plan would be fiction.

| Gate | Small fixture (now 4.67×) | Large literal (now 21.33×) | Large regex `needl.` (now 25.36×) | Large no-match (now 5.09×) |
|---|---:|---:|---:|---:|
| **A — SWAR + fused passes (Tiers 0–2)** | ≤ 3.50× slower | ≤ 10.00× slower | ≤ 12.00× slower | ≤ 3.50× slower |
| **B — + I/O floor + lazy DFA (Tiers 3, 5)** | ≤ 2.50× slower | ≤ 5.00× slower | ≤ 8.00× slower | ≤ 2.50× slower |
| **Stretch — + SIMD kernels (Tier 4, if compiler lands)** | ≤ 2.00× slower | ≤ 3.00× slower | ≤ 5.00× slower | ≤ 2.00× slower |

Conditions on every cell: same corpus/flags/thread-count reporting
as §1/§3, correctness gate green, `rg_diff` ≥ 122/122, no other
workload regressed > 5%, and the `regex-no-literal` and
`many-small` rows published alongside even though they have no
Step 3 baseline to target against yet (their Step 4 baseline is set
in Tier 0, targets set from it at Gate A review — inventing targets
for unmeasured workloads now would be exactly the self-deception
`BENCH.md` §8.2 forbids).

If Tier 0 shows the large corpus is I/O-bound, Gate A's large-literal
cell is expected to miss until Tier 3 lands; that miss, with the
phase split as evidence, is the honest Gate A report and the reason
Tier 3 would be pulled forward. Targets move only by explicit
re-ratification with the measurement that forces it, recorded next
to the new number — never silently.

## 11. Risks and open questions

- **`poro64` alignment/signedness semantics** unknown until probed
  (§4.3); SWAR formulation depends on the answer. Possible new
  Pirbaba problem: unsigned arithmetic / logical shift / ctz.
- **Compiler miscompile surface:** hot loops with many locals are
  exactly where P9 bit. Keep kernels small, selftest-heavy, and
  verify stage/bootstrap-sensitive code paths in CI as usual.
- **mmap + word loads past EOF** (§4.3) — the single easiest way to
  turn a speed plan into a crash bug; tail handling is tested at
  page boundaries explicitly.
- **DFA state explosion** on adversarial patterns — caps + Pike
  fallback are part of the design, not an afterthought; fuzz must
  include blowup-shaped patterns (`(a|aa)+$`-class, counted
  repetitions at the {m,n} ≤ 255 expansion limit).
- **SIMD dependency:** Tier 4 is blocked on Pirbaba compiler/std
  work outside this repo's control (like R17/dlopen). Step 4 must be
  worthwhile with SWAR alone; SIMD is upside, not the plan's load-
  bearing wall.
- **Bench validity:** CI noise can fake a 10–20% "win". Require
  median-of-≥10 interleaved runs (`BENCH.md` §7) and treat
  differences inside variance as indistinguishable, not victories.
- **Output-bound workloads** (dense match, JSON, colour) may not
  move at all under this plan; they get their own rows and, if they
  dominate real use, their own follow-up plan — not a borrowed
  headline from the sparse-literal rows.

## 12. Non-goals

- No speed-parity claim, at any gate, without a same-session
  measurement that says so in words next to the number.
- No rewriting the search core in another language, no shelling out
  to `rg`/`grep`, no borrowed libc speed without labelling (§7).
- No AVX-512-first, no GPU, no speculative multithreading of a
  single file's search until file-level parallelism and the scan
  kernels are measured and the one-big-file row demands it.
- PCRE2 (`-P`) speed is out of scope here; it is gated on the
  dlopen/FFI story (R17) and gets its own plan if it lands.
