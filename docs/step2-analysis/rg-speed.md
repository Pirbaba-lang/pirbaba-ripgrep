# Why `rg` is fast — analysis for pirbaba-ripgrep Step 2

> Scope: analysis only. No speed claim for pirbaba-ripgrep is made or implied
> here, and no number below is a benchmark result. Sources are the upstream
> reference tree at `~/workspace/ripgrep-ref` (ripgrep 16.0.0 per its
> `Cargo.toml`, read as text; nothing from it was built or run) and this
> repo's own `docs/ARCHITECTURE.md`, `docs/BENCH.md`, `docs/PARITY.md`, and
> `src/literal.prr`. Where a mechanism lives in an upstream dependency that
> is not in the reference tree (`regex-automata`, `memchr`, `aho-corasick`),
> that is said explicitly and the description is the well-known design of
> that dependency, not a line-level reading of it.
>
> One-sentence answer: **`rg` is fast mostly because it avoids work** — it
> prunes files before opening them, scans bytes with vectorized literal
> search instead of running a regex engine over every line, only verifies
> candidate lines, reads through large buffers or a memory map, buffers its
> output, and spreads the remaining work over all cores. Raw per-byte
> cleverness is the smallest part; the architecture of *not touching bytes
> twice, and not touching most bytes with the expensive engine at all*, is
> the largest.

## 1. The stack, top to bottom

A default recursive `rg PATTERN` run passes through these filters, cheapest
first. Every layer that rejects work makes all layers below it irrelevant
for that work:

| # | Layer | What it rejects | Upstream home |
|---|---|---|---|
| 1 | Ignore/hidden/type/glob pruning during the walk | Whole files and directory subtrees, before `open` | `crates/ignore` (`walk.rs`, `dir.rs`, `gitignore.rs`, `types.rs`, `overrides.rs`), `crates/globset` |
| 2 | Binary detection | Rest of a binary file, early | `crates/searcher` (`BinaryDetection::quit/convert`) |
| 3 | Required-literal prefilter (memchr / Teddy / Aho-Corasick) | Almost every byte position, at SIMD speed | `crates/regex/src/literal.rs` + `regex-automata`/`memchr` deps |
| 4 | Fast-line candidate selection | Almost every line: only lines containing a required literal reach the full regex | `crates/regex/src/matcher.rs` (`fast_line_regex`), `crates/searcher/src/searcher/core.rs` |
| 5 | Finite-automaton regex (lazy DFA, Pike VM fallback) | Backtracking blow-ups; per-byte cost is a table transition, not a search | `regex-automata` dep, wired in `crates/regex` |
| 6 | mmap or large-buffer streaming read | Per-line/per-read syscall and copy overhead | `crates/searcher/src/searcher/mmap.rs`, `line_buffer.rs`, `glue.rs` |
| 7 | Parallel walk + search, per-thread workers, buffered output | Wall-clock serialization; output lock/syscall contention | `crates/ignore/src/walk.rs` (`WalkParallel`), `crates/core/main.rs` (`search_parallel`) |

pirbaba-ripgrep Step 1, by contrast, has: partial layer 1 (hidden/binary
skip, subset ignore), a Boyer-Moore-Horspool literal search, and a Thompson
NFA run per line — single-threaded, whole-file reads, unbuffered output
(`docs/ARCHITECTURE.md`). The gap is therefore not one missing trick; it is
most of the stack. The sections below take the four mechanisms named for
Step 2 — literals, memchr, parallel, mmap — plus the two that make them
pay off (pruning and output/buffering), and end with a ranked plan.

## 2. Literals: the central trick

### 2.1 Required-literal extraction

Most real regexes contain a substring every match must contain:
`\w+foo\w+` must contain `foo`; `\s+(Sherlock|[A-Z]atso[a-z]|Moriarty)\s+`
must contain one of `Sherlock`, `atso`, `Moriarty`. Upstream extracts such
a set at pattern-compile time (`crates/regex/src/literal.rs`,
`InnerLiterals` / `Extractor` over the regex HIR), with heuristics and hard
limits (class size, repetition expansion, literal length, total set size —
see the `Extractor` defaults) and a quality gate: if the extracted set is
not judged "good" (too short, too common, too many alternatives), it is
thrown away rather than allowed to slow the search down. Two escape
hatches matter:

- If the regex engine already reports itself *accelerated* (its own
  prefilter will fire), ripgrep skips its extra layer — except when a
  Unicode word boundary might force the engine onto a slower path.
- If the pattern is already a pure alternation of literals, it defers to
  the engine, which handles that case optimally itself.

The extracted set is compiled into a second, much cheaper matcher — the
*fast line regex* (`fast_line_regex` in `crates/regex/src/matcher.rs`): a
single literal or an alternation of literals. Search then runs in two
phases per buffer: scan with the cheap literal matcher; for each hit,
locate the containing line (scan backwards/forwards for the line
terminator); run the full regex on that line only. The correctness
argument is in the `literal.rs` header: because ripgrep searches line by
line (unless `-U/--multiline`), a required literal's line is the only line
that can match. Note the guard: with no line terminator configured,
extraction is disabled entirely, because the argument collapses.

The consequence for throughput: on a sparse-match corpus, ~100% of bytes
are processed by a vectorized literal scan and ~0% by the regex engine.
The regex engine's speed becomes almost irrelevant; the literal scan's
speed is the product. This is why `rg` feels uniformly fast across wildly
different patterns — most patterns collapse to the same literal scan.

### 2.2 The regex engine underneath

When there is no usable literal, or for candidate verification, upstream
uses `regex-automata` (a dependency, not in the reference tree): a
meta-strategy that picks among a lazy DFA (deterministic automaton built
on demand, one table transition per byte, with its own literal prefilter),
a Pike VM (Thompson NFA simulation, like ours, used when captures or
look-around assertions need it), and bounded backtracking for small
inputs. The properties that matter here:

- **Linear time, no catastrophic backtracking** — same guarantee as our
  Thompson NFA. This is a correctness/robustness property first and a
  speed property second.
- **DFA per-byte cost is far below Pike VM per-byte cost.** Our simulator
  maintains a thread *set* per byte — epsilon closure, seen-stamps, list
  management — so cost per byte scales with program size. A DFA transition
  is one indexed load. For literal-free patterns (`^[a-z]+_[0-9]+$`,
  `\d{4}-\d{2}`-style classes), this is the difference that remains after
  prefiltering has done all it can.
- **Non-matching bytes**: the matcher also computes a set of bytes that
  can never appear in a match (`non_matching_bytes` in `matcher.rs`),
  which the searcher uses to skip/validate quickly (e.g. confirming a
  line cannot match, binary/terminator handling).

### 2.3 What this means for us

Our architecture already names the right move (`docs/ARCHITECTURE.md`:
"using a required-literal prefilter in front of the NFA … That is
ripgrep's central trick; the module boundary here is already shaped for
it"). Two Step 1 details currently tax us before any of that:

1. **The BMH table is rebuilt on every `lit_search` call**
   (`src/literal.prr`: `lit_build_table` allocates 2048 bytes and writes
   256 entries, `mukto` frees it on return). If literal search is invoked
   per line, that is 256 table writes plus an alloc/free *per line* —
   for short lines, the setup dwarfs the scan. Hoisting the table into
   matcher state (build once per run, like the NFA program) is pure win,
   zero semantic change, and a prerequisite for everything below.
2. **Literal search is applied per line, after line splitting.** Upstream
   applies it to the whole buffer and derives lines from hits. Per-line
   application pays line-splitting over every byte *and* restarts the
   search at every line, throwing away BMH's ability to skip across
   non-matching regions. Whole-buffer scan + candidate-line location is
   the shape to copy.

Extraction itself can start small: for our regex subset, the longest
required literal run in a concatenation, and per-alternative runs for
top-level alternation, cover the common cases. The quality gate matters
as much as the extraction: a 1-byte "literal" like `e` or a set of twenty
2-byte alternatives is an anti-prefilter (candidate rate → every line,
plus scan overhead). Upstream's answer — measure/heuristically judge,
and decline when bad — should be copied in spirit from day one.

## 3. memchr: vectorized byte search

### 3.1 What it is

`memchr` (dependency of `grep-searcher`, see
`crates/searcher/Cargo.toml`; the algorithm crate itself is not in the
reference tree) finds a byte — or one of 2–3 bytes — in a haystack using
SIMD: broadcast the needle byte into a vector register, compare 16/32/64
bytes at once (SSE2/AVX2/AVX-512 on x86-64, NEON on aarch64, chosen by
runtime CPU detection), and extract a match mask. Throughput is multiple
bytes per cycle, bounded by memory bandwidth, not by instruction count.
For multi-literal search the regex stack uses the same idea at a higher
level: **Teddy** (from the Hyperscan lineage, via `aho-corasick` /
`regex-automata`'s literal search) fingerprints several literals at once
with SIMD shuffles over their first bytes, verifying candidates scalarly;
single literals use a vectorized substring search (Two-Way with a memchr
prefilter on a rare byte, or similar). The searcher also uses memchr
directly for line work: counting/locating line terminators
(`crates/searcher/src/lines.rs` uses `memchr::memchr_iter` and `bstr`'s
`find_byte`/`rfind_byte`, which are memchr-backed).

Three properties make this the engine of the whole tool:

- **It scales with bytes, not lines or matches.** No per-line state, no
  function call per line, no branching per byte in the common case.
- **Rare-byte selection:** a good prefilter picks the *least frequent*
  byte of the needle (or a required byte class) to anchor on, so
  candidate verifications are rare. BMH gets a related effect from its
  skip table; memchr gets it from raw width.
- **It composes:** newline finding, NUL (binary) detection, literal
  anchoring, and non-matching-byte skips are all the same primitive.

### 3.2 Honest limits

- SIMD width helps most on large, cache-resident buffers with sparse
  matches. On many small files, per-file overhead (open, walk, ignore
  checks) dominates and memchr is not the bottleneck.
- Dense matches flip the bottleneck to verification + output; a faster
  scanner then buys little.
- Near-match adversarial corpora (needle prefixes everywhere) punish
  candidate verification, whatever the scanner.

### 3.3 What this means for us

Pirbaba has, as far as this repo's docs record, no SIMD intrinsics and no
memchr in std. The reachable approximation, in order:

1. **SWAR (SIMD-within-a-register):** process 8 bytes per `songkhya`
   load — broadcast the needle byte to all 8 lanes
   (`b * 0x0101…01`), XOR with the loaded word, and use the classic
   zero-byte detection (`(x - 0x0101…01) & ~x & 0x8080…80`) to find
   candidate positions. That is ~8 bytes per iteration with plain
   integer ops, no new language features. It needs unaligned 8-byte
   loads at arbitrary offsets and care at buffer tails (never read past
   the allocation) — both are raw-buffer territory this codebase already
   lives in, and both need self-tests (`st_*` probes) before trust,
   per the P8/P9 rules in `docs/ARCHITECTURE.md`.
2. **First+last byte pair anchoring** for literal search (check two
   positions before full verify), which cuts false candidates sharply
   for short needles where BMH skips are small.
3. **Keep BMH** for longer needles over text where skips are large; BMH
   and SWAR-memchr are complementary, and the choice can be by needle
   length/frequency heuristics, measured — not guessed.

A real SIMD path is a Pirbaba-language question (intrinsics or an
assembly escape), to be logged via `docs/PIRBABA_PROBLEMS.md` protocol
rather than worked around. SWAR is the Step 2-sized step; it captures a
large fraction of the constant-factor win without it.

## 4. mmap: reading without copying

### 4.1 What upstream actually does

`crates/searcher/src/searcher/mmap.rs` is more cautious than ripgrep's
reputation suggests:

- mmap is **opt-in per searcher** (`MmapChoice::auto()` is an `unsafe`
  constructor; the default is `never()`), because a file mutated under a
  mapping can deliver `SIGBUS` — the caller accepts that risk. A CLI tool
  accepts it; a library default does not.
- It is **disabled on macOS** outright (measured as not beneficial there).
- On Unix it issues `madvise(Sequential)` so the kernel prefetches and
  drops pages behind the scan.
- **Any failure falls back silently to normal reads.** mmap is an
  optimization, never a requirement.
- The alternative is not naive line reading: the searcher streams through
  a large reusable line buffer (`line_buffer.rs`, `ReadByLine` glue) or,
  when the bytes are already in memory, searches the slice directly
  (`SliceByLine`). Binary detection and heap limits interact with the
  choice (`searcher/mod.rs` `Config`: `heap_limit`, `mmap`, `binary`).

Why it helps when it helps: zero copies (pages are faulted in from the
page cache and scanned in place), no `read` syscalls in the hot loop, the
whole file is one contiguous slice so the literal scanner and
candidate-line logic run without chunk-boundary handling, and sequential
advice turns page faults into readahead. Why it sometimes does not:
page-fault-per-page overhead on cold cache, TLB pressure, small files
where `mmap`/`munmap` setup exceeds one `read`, and the `SIGBUS` hazard
above. Upstream's stance — heuristic, platform-gated, fallback always —
is the correct one to copy.

### 4.2 What this means for us

Step 1 reads each whole file into a fresh buffer (`docs/ARCHITECTURE.md`:
"very large files are bounded by memory"). That already gives the
contiguous-slice benefit; what it pays is allocation + copy per file and
a hard memory ceiling. Ranked fixes:

1. **Reuse one growable read buffer across files** (allocate once, grow
   to the largest file, never shrink). Removes per-file alloc/free; no
   new syscalls. Do this before mmap — it is most of the win for the
   many-small-files case, where mmap is weakest anyway.
2. **Streaming chunk reader** for files above a size threshold, so memory
   is bounded; this is correctness/robustness (huge-file case) as much
   as speed, and it is the fallback mmap needs anyway.
3. **mmap via raw syscall probe** (`mmap` = 9 on x86-64 Linux, the same
   raw-syscall route `getdents64` already proved), only above a size
   threshold, `PROT_READ`/`MAP_PRIVATE`, `madvise` sequential, silent
   fallback to the read path on any error, `munmap` after search. The
   `SIGBUS`-on-truncation risk must be a documented, deliberate choice
   (upstream accepts it for a CLI; we should say so in the doc that
   lands it), and Pirbaba std lacking mmap stays logged as a platform
   gap — the probe is a workaround, not parity.

## 5. Parallel: walk and search together

### 5.1 Upstream design

`crates/core/main.rs` chooses `search` vs `search_parallel` purely on
thread count (`args.threads() == 1`); requesting sorted output forces
single-threaded. The parallel path is not "collect files, then fan out":
parallelism *is* the directory traversal. `ignore::WalkParallel`
(`crates/ignore/src/walk.rs`) runs a work-stealing deque
(`crossbeam-deque`): workers pop directory entries, apply ignore rules,
push subdirectories as new work, and — crucially — **search each file in
the worker that discovered it**, via a per-thread cloned `SearchWorker`
(matcher + searcher + printer; see `crates/core/search.rs`, "intended to
be used from a single thread … create a new worker for each thread").
Output goes to a per-worker buffer that is flushed through a shared
buffered writer (`bufwtr.print(...)`) so lines from different files never
interleave and the stdout lock is taken per file, not per line. Shared
state is two atomics (`matched`, `searched`) plus an optional mutexed
stats accumulator — almost no synchronization in the hot path.

Why this shape wins:

- **Walk and search overlap:** directory latency (stat, ignore-file
  parsing) hides behind other workers' scanning, and vice versa. On a
  large tree the walk alone can be the bottleneck single-threaded.
- **Load balancing is automatic:** work stealing absorbs the skew between
  a directory of tiny files and one huge file's neighbours (though one
  single huge file remains one worker's job — ripgrep does not split a
  file across threads).
- **No output serialization:** per-file buffering keeps the printer off
  the critical path until a file is done.

Costs, honestly: output order is nondeterministic (hence `--sort`
disabling parallelism), memory scales with workers (each has buffers and
a DFA cache), and on small trees thread startup/synchronization can make
it slower than single-threaded — which is why thread count is a flag
(`-j/--threads`) and 1 is a supported, tested path.

### 5.2 What this means for us

Parallel is the **last** multiplier to add, not the first: it multiplies
whatever the single-thread scan costs, including its inefficiencies, and
it multiplies bug surface (races, output interleaving, exit-code
accumulation) in a language whose thread support this repo has not yet
probed. Our design is unusually well-prepared for it — no mutable
globals, all state in caller-allocated buffers, reentrant walk
(`docs/ARCHITECTURE.md`) is exactly the per-worker state model upstream
uses — but preparation is not proof. Prerequisites, in order:

1. Single-thread scan made respectable first (§2–§4), so the parallel
   ratio is measured against a sane baseline.
2. A Pirbaba threads probe (`st_*` self-test: spawn, join, shared atomic
   or mutex, per-thread state buffers) — and a `PIRBABA_PROBLEMS.md`
   entry if std threads are missing/unsafe, per protocol.
3. Work distribution: simplest correct shape is a shared queue of
   directory paths with workers stealing; output per file into a worker
   buffer, single writer lock per file flush; deterministic-order mode
   stays single-threaded, matching upstream's `--sort` bargain.
4. `-j/--threads` flag with `1` meaning today's path, so every parallel
   benchmark has its own control.

## 6. The quiet multipliers: pruning and output

Two further upstream behaviours are easy to overlook because they are
correctness features that happen to be speed features:

- **Pruning is speed.** Respecting `.gitignore`, skipping hidden and
  binary files, and type/glob filters mean entire subtrees
  (`node_modules`, `.git`, build output) are never opened. On a real
  repository this routinely dwarfs every scanning optimization combined:
  the fastest scan of a file is the one that never happens. It also
  means default-flag comparisons against a tool that does not prune are
  not like-for-like — `docs/BENCH.md` §4 already requires equivalent
  flags (`--no-ignore --hidden --threads 1`) or an explicit
  "behaviour differs" label. Closing our ignore/glob gaps
  (`docs/PARITY.md`) is therefore performance work, not just parity work.
- **Buffered output is speed.** Upstream printers write into buffered
  writers (per-file buffers in parallel mode); dense-match workloads are
  otherwise bounded by `write` syscalls. Our `iobuf.prr` is deliberately
  unbuffered raw `write(2)` per piece (`docs/ARCHITECTURE.md`) — correct,
  simple, and on dense matches almost certainly our dominant cost. A
  fixed output buffer (flush at e.g. 64 KiB or per file, whichever
  first; preserve broken-pipe behaviour) is a small, contained change
  with an outsized dense-match payoff.

Early exit belongs in the same list: `-l` stops at first match per file,
`-m` caps matches, `-q` quits the whole search; upstream wires these
through the searcher (`max_matches`, `quit_after_match`) so the scan
itself stops, not just the printing.

## 7. Ranked plan for pirbaba-ripgrep

Ordered by (expected win) / (risk + size), each step independently
measurable under `docs/BENCH.md` method (correctness gate first,
interleaved runs, median/median, direction in words). No step is claimed
done or fast until measured; this list is a hypothesis about where the
time goes, to be corrected by the first ablation numbers.

| Rank | Step | Attacks | Notes / guardrails |
|---|---|---|---|
| 1 | Hoist BMH table to matcher state (build once); reuse read + output buffers across files | Per-line/per-file setup | Zero semantic change. Prerequisite for honest measurement of everything else. |
| 2 | Buffered output (flush per 64 KiB / per file) | Dense-match syscall cost | Preserve exit codes and broken-pipe behaviour; test case 55 exists. |
| 3 | Whole-buffer literal scan + candidate-line location; required-literal extraction from our regex subset with a decline-if-bad quality gate | Sparse/no-match regex: the common case | The central trick (§2). Start: longest required run; alternation per-branch runs. Multiline/`-U` semantics excluded until they exist. |
| 4 | SWAR 8-byte memchr for needle byte + newline location; first/last-byte anchoring | Scan constant factor | `st_*` probe first; tail handling never reads past allocation; keep BMH for long needles, choose by measurement. |
| 5 | Streaming chunk reader above a size threshold | Huge files, memory ceiling | Also the mmap fallback path. Chunk-boundary line handling is the risk; corpus cases 53/60 guard it. |
| 6 | Ignore/glob pruning parity (nested ignore, negation order, `-g`) | Real-tree wall clock | Correctness-first; speed follows. Already on the parity roadmap — this doc adds the *why*. |
| 7 | mmap probe for large files, silent fallback, documented `SIGBUS` stance | Large-file copy/syscall cost | Only after 1+5; threshold by measurement; log std gap per protocol. |
| 8 | DFA (subset-construction cache) for literal-free regexes | Class/anchor patterns with no prefilter | Bigger engine work; only if benchmarks show literal-free patterns matter. Pike VM stays as fallback. |
| 9 | Parallel walk+search, `-j` flag, per-worker state/output buffers | Large-tree wall clock | Last multiplier (§5.2). Threads probe + problems-log entry first; `--sort`/deterministic mode single-threaded. |

Explicitly **not** on the list: SIMD intrinsics (language question, log
it, don't fake it), splitting one file across threads (upstream doesn't),
and any benchmark claim ahead of `docs/BENCH.md` results.

## 8. How to prove any of this (ablation, not vibes)

Each mechanism above predicts a specific signature; the benchmark set in
`docs/BENCH.md` §3–§4 can isolate them if run as ablations rather than
one blended ratio:

- **Prefilter (§2):** sparse-match and no-match regex workloads with a
  required literal vs the same pattern made literal-free. If step 3
  works, the first collapses toward literal-search time; the second
  does not move.
- **memchr/SWAR (§3):** `one-big-file` + `no-match` literal — pure scan,
  no output, no walk. Report bytes/sec alongside the ratio.
- **mmap (§4):** `one-big-file` only, warm vs cold cache labelled
  separately; expect little or nothing on `small-tree` — if a change
  "helps" there, suspect noise.
- **Parallel (§5):** `small-tree` scaled to many files, `-j1` vs default
  on both tools; single-file workloads must not move.
- **Pruning (§6):** a tree with a large ignored subtree, defaults vs
  `--no-ignore` on `rg` — quantifies how much of the real-world gap is
  file selection rather than scanning, and keeps our ratios honest.
- **Output (§6):** `dense-match` to `/dev/null`; if step 2 works, this
  moves while `no-match` does not.

Until those numbers exist, the honest status line remains the one in
`docs/BENCH.md`: **method defined; results pending.** This document
explains where upstream's speed comes from and where ours is most likely
being spent; it does not measure either.
