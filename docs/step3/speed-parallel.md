# Step 3 speed — parallel search (`-j`/`--threads`), `--sort`, mmap, streaming

> Design only. Nothing here is implemented or measured yet. Every speed
> statement below is a hypothesis to be proven under `docs/BENCH.md`
> (correctness gate first, median/median, all workloads shown), and every
> behaviour statement about upstream `rg` is read from the reference tree at
> `~/workspace/ripgrep-ref` (flag definitions in
> `crates/core/flags/defs.rs`, thread-count resolution in
> `crates/core/flags/hiargs.rs`, drivers in `crates/core/main.rs`) and is to
> be confirmed against the installed `rg` before it is locked as spec.
> Pirbaba thread facts are from `~/workspace/pirba/LANGUAGE.md` §8/§5 and
> `~/workspace/pirba/std/thread.prr` / `std/fs.prr` as read on 2026-12-20.
> Written ≠ working, and a design estimate is not a benchmark.

## 1. Where we are (Step 2, read from source + measured)

`src/main.prr` is single-threaded end to end:

1. `run_search` walks each directory argument (`collect_dir`, raw
   `getdents64`), collects every candidate path into one array in the global
   state buffer `G`, sorts it (`paths_qsort`), then calls `search_file`
   sequentially over the sorted array.
2. `search_file` opens the file (raw `open`, syscall 2) and `read_all`
   slurps the **whole file** into `G`'s shared `file_buf` (256 KiB reads,
   buffer doubles with a full copy when it grows), then `search_buf` runs
   the prefilter + per-line match over that one buffer.
3. Output goes through one buffered stdout (`out_buf`/`out_len`/`out_cap`
   in `G`); match/error/broken-pipe state (`matched`, `error`,
   `broken_pipe`, `printed_any`, `last_printed`, `file_changed`,
   `eff_icase`, current path at offsets 296/304) all live as mutable words
   in the same `G`.

Measured Step 2 (`docs/BENCH.md`, CI run 50524725436, Pirbaba 0.10.1):
100 files × 1000 lines, pattern `needle`: prg 48 ms vs rg 7 ms (6.86×);
1000 files × 1000 lines: prg 463 ms vs rg 14 ms (33.07×); regex `needl.`:
493 ms vs 15 ms; no-match: 96 ms vs 14 ms. Two honest readings of those
numbers drive this design:

- The gap **grows with corpus size**, which is the signature of work `rg`
  spreads over cores (and of per-file/per-byte costs we still pay serially),
  not of a constant startup cost. Parallelism is therefore a real lever —
  but `rg`'s numbers above are already parallel, so threads alone cannot
  close a 33× gap; they can only remove the serial factor from *our* side.
  The fair comparisons are prg `-j1` vs prg `-jN` (self-speedup) and prg
  `-j1` vs rg `-j1` (engine gap), reported separately (§9).
- Even no-match is 96 ms vs 14 ms: walk + open + read + prefilter scan of
  every byte is the floor. That floor is what mmap/streaming (§6–§7) and a
  parallel walk (§4.3, phase 2) attack; file-level parallelism attacks it
  too, but only across files.

`docs/PARITY.md` already records the three missing pieces this doc covers:
parallel search (`-j`/`--threads`), `--sort`/`--sortr`, and (via
`docs/PIRBABA_PROBLEMS.md` R3) mmap/streaming file read.

## 2. What `-j`/`--threads` means in ripgrep (spec to match)

From `defs.rs` (`Threads`) and `hiargs.rs` (resolution order), the
semantics we must reproduce:

| Input | Effective threads | Notes |
|---|---|---|
| (no flag) | heuristic: `available_parallelism()`, **capped at 12**, fallback 1 | `default_thread_count()` |
| `-j0` / `--threads 0` / `--threads=0` | heuristic (0 = "choose for me", stored as unset) | `-j5 -j0` resets to heuristic |
| `-j1` | 1 — fully single-threaded driver | deterministic walk order |
| `-jN` (N ≥ 2) | N worker threads (approximate) | `-j5`, `-j 5`, `--threads 5` all parse; last occurrence wins |
| `RIPGREP_THREADS=N` env, no CLI flag | N (0 = heuristic; unparseable = hard error) | CLI flag overrides env |
| any `--sort`/`--sortr` (≠ `none`) | **1, unconditionally** — overrides `-jN` and env | `hiargs.rs`: `if low.sort.is_some() \|\| paths.is_one_file { 1 }` is checked *before* the CLI value |
| exactly one file path argument | 1 | no point parallelising one file at file granularity |
| stdin / `-` | single stream, effectively 1 | nothing to distribute |

Consequences that are part of the spec, not implementation detail:

- **Output order under `-jN` (N ≥ 2) is nondeterministic across files.**
  `search_parallel` in `main.rs` fuses walk + search: each worker takes a
  file from the parallel walker, searches it into its **own printer
  buffer**, then hands the whole buffer to a `BufferWriter` that prints it
  under a lock. So: lines within one file are always in order and never
  torn/interleaved mid-line; the *sequence of files* in the output varies
  run to run. Any test that diffs `-j4` output byte-for-byte against `-j1`
  is a broken test (§9 gives the correct comparison).
- **`-j1` is the deterministic mode** even without `--sort`: single
  threaded traversal order. (Our current output is *sorted-path* order
  because we collect + `paths_qsort`; `rg -j1` without `--sort` is
  traversal order, which is filesystem-dependent. That existing difference
  is a parity question for the `--sort` slice, noted in §3.)
- Thread count is "approximate": the walker may use fewer (small tree) —
  we may likewise cap workers by file count without breaking parity.
- Invalid values (`-j abc`, `-j-1`) are a usage error (exit 2), via the
  same `usize` conversion as other numeric flags.

Proposed prg flag surface for Step 3, matching the above exactly:
`-jN`, `-j N`, `--threads N`, `--threads=N`; `RIPGREP_THREADS` honoured
when no CLI flag is present (invalid env value = exit 2 with message);
resolution order **sort/one-file → CLI → env → heuristic**, with 0 meaning
heuristic at every level. Heuristic = CPU count capped at 12 (§5.3 probe
for how to get CPU count; Pirbaba std has no `available_parallelism`).

## 3. `--sort path` forces deterministic single-threaded output

From `defs.rs` (`Sort`/`Sortr`) and `hiargs.rs`:

- `--sort none` (default): no sorting, may be multi-threaded, fastest.
- `--sort path`: ascending by path, **always single-threaded**. The order
  is *not* a plain global lexicographic sort of full paths: entries are
  sorted **within each directory during traversal**, so `a/b` sorts
  *before* `a+` even though `+` (0x2B) < `/` (0x2F) byte-wise. This is the
  one case `hiargs.rs` optimises (`sort_by_file_name` on the walker; no
  collect-and-sort pass).
- `--sortr path`: descending; because per-directory ascending traversal
  cannot produce it, haystacks are collected, sorted by full path
  descending (so `a/b` comes *before* `a+` here — the asymmetry is
  upstream's, and matching it is parity, not a bug to "fix").
- `--sort modified|accessed|created` (+ `sortr` forms): collect all
  haystacks, stat each, sort by timestamp, single-threaded. Ties and
  missing timestamps follow upstream's ordering; these need stat fields we
  partly have (`stat_full` in `main.prr`).

Design for prg:

1. Step 3 minimum: `--sort path`, `--sortr path`, `--sort none` (and
   `sortr none`), each forcing threads = 1 per §2 even if `-j8` is also
   given — that override order must be tested explicitly, it is the
   easiest thing to get backwards.
2. Our current collect-then-`paths_qsort` gives global lexicographic
   order, which **differs from `--sort path`** on the `a/b` vs `a+` shape.
   Two honest options: (a) implement per-directory sorting in
   `collect_dir` (sort each directory's entries before recursing —
   matches upstream, and also makes plain `-j1` traversal order
   deterministic, a behaviour change from today that must be called out);
   or (b) keep global sort and document the divergence in `PARITY.md`.
   Recommendation: (a) for `--sort path` only, leaving default order as
   today, until a parity slice rules on default order. Either way the
   `a/b` vs `a+` fixture belongs in the test cases.
3. Timestamp sorts are deferrable; if deferred, `--sort modified` etc.
   must be a clean usage error (exit 2), never silently unsorted output.
   Silently ignoring a sort request breaks scripts that depend on it —
   worse than not supporting it.

Determinism contract to state in `--help`/docs: `--sort path` output is
byte-identical across runs and across `-j` values (because `-j` is
overridden); default `-jN` output is a permutation of whole per-file
blocks; `-j1` output is stable for a fixed tree.

## 4. Parallel design for prg

### 4.1 Phase 1: parallel search over the collected path array

Keep today's shape — walk, collect, sort — and parallelise only the
search loop. This is deliberately *not* upstream's fused parallel walk;
it is the smallest change that is correct:

```
collect paths (serial, as today) -> paths_qsort
spawn W workers; shared atomic next_index = 0
worker: loop { i = paromanu_jog_nao(&next_index, 1); if i >= count: break;
               search_file into worker-private state + out buffer;
               flush whole-file buffer under output tala (mutex) }
join all workers; aggregate matched/error/broken_pipe; exit code as today
```

- Work stealing by atomic fetch-add over the sorted array gives good load
  balance for many-files corpora (the 1000-file case) with zero queue
  machinery. Files are taken in sorted order but *finish* out of order —
  exactly upstream's nondeterminism contract.
- Cap W at `min(requested, file_count)` and skip spawning entirely below a
  small threshold (probe: file count and/or total bytes; spawn cost is a
  clone + 256 KiB stack mapping per worker, §5) — for a 3-file search,
  threads are pure overhead and `-j1` path must stay byte-identical to
  today.
- One huge file gets **no** speedup from phase 1 (same as upstream
  file-granularity; upstream also forces 1 thread for a single file).
  Intra-file chunk parallelism is out of scope: line/context/count
  semantics across chunk boundaries cost more correctness risk than the
  gain, and mmap+streaming (§6–§7) is the honest lever there.

### 4.2 State-buffer split — the main correctness work

Today everything mutable is in one `G`. Sharing `G` across workers would
be a data race on almost every word. The split:

| Class | Contents (today's `G` offsets) | Sharing rule |
|---|---|---|
| Immutable config | flags (0), pat/patlen (8/16), prog (24), max_count (96), ctx (104/112), globs (120–136), ignore rules (144–160), prefilter + tables (216–240) | Read-only after `setup_search`; share the pointer. **Audit first:** the NFA prog buffer and prefilter tables must be proven read-only during search (thread-set simulation state must not live in prog). Until proven, clone prog per worker — cheap insurance, measure later. |
| Per-worker private | file_buf/file_cap (72/80) or mmap/stream buffer, out_buf/out_len/out_cap (168–184), span_buf (288), current path (296/304), eff_icase (248), last_printed (256), file_changed (272), context ring (already per-`search_buf` alloc) | One private state buffer per worker, allocated before spawn, freed after join. No sharing, no locks on the hot path. |
| Shared atomic | matched (32), error (40), broken_pipe (280), next_index (new) | `paromanu` (Atomic) fetch-add / store; read after join. `error` also needs the stderr message itself serialised (below). |
| Shared serialised | stdout flush, stderr messages, `printed_any` (264) / separator logic | One `tala` (Mutex) held only for the whole-file buffer write + separator decision. Never held during search. |

Specific traps, all visible in today's code:

- **`printed_any`/`file_changed` separator logic** is cross-file state
  (context `--` separators, and heading-style output if added). In
  upstream this is exactly why the `BufferWriter`, not the worker, owns
  separators in parallel mode. Our equivalent: the decision "print
  separator before this block?" happens inside the output lock, based on
  a shared `printed_any` word only touched under that lock; workers emit
  separator-free blocks plus a flag "this block is non-empty / needs
  separator if not first".
- **`eff_icase`** (smart-case resolution) is per-search but written during
  setup/search today — move to config (computed once) or private; do not
  leave it shared-mutable.
- **Visited-dirs set** (`vis`, 192–208) is walk-phase only; phase 1 keeps
  the walk serial, so it stays single-threaded. It becomes a problem only
  in phase 2 (§4.3).
- **Allocator contention:** Pirbaba's allocator is spinlock-guarded
  (`LANGUAGE.md` §8). Per-file `boraddo`/`mukto` churn (path scratch,
  context ring, buffer growth) serialises on that spinlock and can cap
  scaling before CPU does. Mitigation: workers reuse their private
  buffers across files (file_buf, out_buf, ring allocated once per
  worker), so steady-state search allocates ~nothing per file. This is a
  design requirement, not an optimisation to add later.
- **Exit-code aggregation:** matched = OR over workers, error = OR,
  broken_pipe short-circuits (§4.4). Read them only after `suta_jogdan`
  on every worker; a worker that fails to spawn (clone error) must fall
  back to searching its share on the main thread or fail loudly — never
  silently drop files.

### 4.3 Phase 2 (only if measured necessary): parallel walk

Upstream's real structure is a work-stealing parallel walker: directory
reading, ignore matching, and searching all happen on the worker pool, so
a huge tree's walk cost also parallelises and search starts before the
walk finishes. Our phase 1 leaves collect+sort serial: on a tree with
very many small files, walk+stat+ignore-matching may dominate (the
no-match 96 ms floor hints at this). Phase 2 is justified **only** if
phase-1 benchmarks show walk time is a large serial fraction (Amdahl,
§8). It is substantially harder: shared work queue of directories
(bounded `channel` carries i64 only — directory path buffers would travel
as addresses by convention), ignore-rule stacks per directory, visited-set
synchronisation for `--follow`, and termination detection (queue empty
*and* no worker active). Do not build it on spec; build it on a measured
serial fraction.

### 4.4 Output interleaving, broken pipe, errors

- Workers never write to stdout directly. Each accumulates its file's
  complete output in its private out buffer; one lock acquisition writes
  the whole block (looping over partial writes, `EINTR` retry, as
  `iobuf.prr` does today). Guarantee: **no torn lines, no interleaved
  blocks; file order nondeterministic** — upstream's contract (§2).
- A single file's block can be arbitrarily large (dense match on a huge
  file): holding it all before flushing delays output and grows memory.
  Upstream accepts this (per-file buffer). Accept it in phase 1, but cap
  the damage: if a worker's buffer passes a threshold (probe: 1 MiB),
  flush under the lock mid-file in whole-line chunks — still no torn
  lines, but that file's blocks may then interleave with other files'.
  That weakens the contract, so it needs an explicit decision, not a
  silent implementation choice. Default proposal: no mid-file flush in
  phase 1; revisit only with a dense-huge-file benchmark showing a
  problem.
- **Broken pipe:** the flushing worker sees `EPIPE`, sets the shared
  atomic `broken_pipe`, and every worker checks it before taking a new
  file (and `search_buf` already checks it per line — keep that, reading
  the atomic). Workers stop taking work, main joins them, exit behaviour
  matches today's single-threaded broken-pipe path. `prg pat big-tree |
  head -1` must terminate promptly at any `-j`.
- **Stderr** (cannot-open, unreadable): format the whole message in the
  worker, write it under the same output lock (or a second lock) so
  messages never interleave byte-wise; set atomic `error`. Message order
  across files is nondeterministic under `-jN`, same as stdout.
- **`-q`/quiet and `-m` max-count:** max-count is per-file (private,
  fine). Quit-after-first-match is global: matched atomic checked before
  taking new work, mirroring upstream's `quit_after_match`. In-flight
  files may still print — upstream has the same race; document it.

## 5. Pirbaba thread API — what exists, what to probe

### 5.1 The API as documented (`LANGUAGE.md` §8, `std/thread.prr`)

- `suta_chalu(worker, arg)` (EN `thread_spawn`) is a **compiler form**, not
  a library call: `worker` must be a safe `kaj` defined before use, taking
  one parameter that is a scalar (`songkhya`/`bul`/`f64`) or `&T` with
  `T: Sync` (`&paromanu`, `&tala`, `&channel`, `&songkhya`, Sync structs
  accept; `&bodlano T`, raw pointers, `&Cell` reject — no scoped threads,
  no closures). It returns a raw control handle (`songkhya`); wrap it:
  `dhoro bodlano t: suta = suta_moro(suta_chalu(worker, arg));` then
  `suta_jogdan(&bodlano t) -> bikolpo<songkhya>` joins and yields the
  worker's `songkhya` return (`nei` if already joined/empty).
  `suta_chere_dao` detaches (leaks stack+control — do not use; always
  join). Thread drop detaches, so handles must outlive the join.
- Synchronisation, all 1:1:1 trilingual: `paromanu` (Atomic:
  `paromanu_shuru/nao/boshao/jog_nao/biyog_nao/mil_bodol/odal_bodol`),
  `tala` (Mutex: `tala_shuru/lagao/kholo/chesta`; owner-checked —
  non-owner unlock and owner relock return `mittha`, so lock/unlock must
  be same-thread, no handing a locked mutex to another worker),
  `channel` (bounded MPMC, **i64 payload only**, blocks full/empty, close
  wakes both sides and drains then `nei`:
  `channel_shuru/pathao/nao/bondho`).
- Implementation facts that matter: clone+futex threads, allocator
  spinlock-guarded, atomics seq-cst intent on x86-64. Stack size:
  `LANGUAGE.md` §8 says 1 MiB but `std/thread.prr` maps a 256 KiB stack
  (`262144`) above a control page — **probe which is true for the shipped
  0.10.1 binary** before assuming recursion depth (our `collect_dir` /
  search call depth is modest, but context/ring code must fit).
- An uncaught panic in a worker exits the **whole process** 101 (no
  per-thread panic death); arithmetic/bounds traps likewise. Workers must
  not trap on hostile input (huge lines, invalid UTF-8, unreadable files)
  — same requirement as today, now with N chances to hit it.
- `i64` worker args can carry a state-buffer address "by convention"
  (std header says so explicitly; the Send/Sync check cannot see through
  it). That is how a worker gets its private state + shared-config
  pointers in one scalar: pass the address of a per-worker descriptor
  block. Honest note: this steps outside the checked surface — the
  descriptor layout and lifetimes (config outlives join, private buffers
  touched by exactly one worker) are our proof obligation, to be written
  in the code, not assumed.

### 5.2 Fit to this codebase — probes before writing the slice

`src/main.prr` is Banglish, `onirapod kaj` throughout, raw `songkhya`
addresses, and imports individual modules (`byabohar alloc;` etc.), not
`byabohar std;`. Unknowns to probe with a throwaway program first (each
is a yes/no answer, recorded in the slice report; failures become
`PIRBABA_PROBLEMS.md` entries with agent counts, per protocol):

1. Importing the thread surface: does `byabohar thread;` (or only
   `byabohar std;`) splice `suta_chalu`/`suta`/`paromanu`/`tala` into a
   Banglish program without name collisions with our modules (`channel`,
   `tala` vs existing identifiers)?
2. Worker shape: worker must be a *safe* `kaj` — can it call our
   `onirapod kaj search_file`-style internals (safe fn calling unsafe fn
   needs an `onirapod { }` block; confirm the pattern compiles and the
   Send/Sync check accepts a `songkhya` arg)?
3. Spawn/join cost and stack depth: time 1000 spawn+join of a no-op
   worker; recurse to search-like depth on a worker stack.
4. Contention sanity: N workers × atomic fetch-add on one `paromanu`
   (the next_index pattern) and N workers allocating/freeing in a loop
   (allocator spinlock) — order-of-magnitude numbers to size §8's risks.
5. CPU count (§5.3) and `RIPGREP_THREADS` env read: is there a std
   getenv? If not, raw `environ` walk via argv pointer arithmetic is
   another probe (argv is already raw pointers, R4).

### 5.3 CPU count probe

No `available_parallelism` in std. Options, in order of preference:
`sched_getaffinity` (syscall 204, count set bits in the cpu mask —
respects cgroup/taskset limits, which is what we want on CI),
fallback `/proc/cpuinfo` parse, fallback 1. Probe `systemcall6`
(Banglish spelling of `syscall6`, per compiler keyword table) with a
128-byte mask buffer. Cap result at 12 like upstream; also cap by file
count (§4.1). On a CPU-quota'd CI runner affinity may still over-report;
the benchmark (§9) records the machine so numbers stay interpretable.

## 6. mmap — raw-syscall probe plan

### 6.1 What upstream does

`--mmap`/`--no-mmap` (`defs.rs`): mmap searching "enabled by default when
ripgrep thinks it will be faster", never for stdin/virtual files.
`hiargs.rs` Auto heuristic is narrow: mmap only when **≤ 10 path
arguments and all are files**; recursive tree search does *not* mmap by
default (many small files: mapping overhead + page faults lose to
buffered reads). `--mmap` forces try-always, `--no-mmap` never; failure
to map falls back to normal reads silently. The searcher advises
`MADV_SEQUENTIAL`. Upstream is explicit about the risk: if the file is
truncated concurrently, touching the map raises `SIGBUS` and the process
aborts — accepted, documented, escapable via `--no-mmap`.

### 6.2 What Pirbaba std already has — and why it is not enough as-is

Correction to R3's premise: current std (`std/fs.prr`) **does** have a
read-only file map (`failmanchitro` / `FileMap`:
`failmanchitro_kholo/doirgho/bait/nokol/bondho`, internally
`systemcall6(9, 0, size, 1 /*PROT_READ*/, 2 /*MAP_PRIVATE*/, fd, 0)`,
empty file → ptr 0/len 0, `munmap` syscall 11 on close/drop) and a
chunked reader (`failpathok_poro`). But the public surface defeats the
purpose for a searcher:

- `failmanchitro` fields are `gopon` (priv) and there is **no raw
  pointer/length accessor** — only `failmanchitro_bait` (bounds-checked,
  one byte per call, `bikolpo` unwrap) and `failmanchitro_nokol` (copy
  out into a `nijlekha`). Searching via per-byte checked calls would be
  slower than today's read; copying out is just `read_all` with extra
  steps. Zero-copy search needs the base address.
- `failpathok_poro` appends into a `nijlekha` and allocates a fresh
  scratch buffer per read — usable for streaming (§7) but not
  zero-allocation into our reusable worker buffer.

So the probe plan has two tracks, and the slice must say which it took:

- **Track A (preferred if it works): std accessor.** File a Pirbaba
  problem/request for a `failmanchitro_thikana`-style accessor (ptr+len)
  or a search-shaped API, with agent-count recommendation. Until it
  lands, Track B.
- **Track B: raw syscall in our code**, mirroring `fs_i_map_open`:
  `stat` for size (we have `stat_full`) → `open` → 
  `systemcall6(9, 0, size, 1, 2, fd, 0)` → check result in
  `[-4095, -1]` errno range → `close(fd)` (map keeps the file alive) →
  search the `(ptr, size)` buffer with the existing `search_buf` →
  `systemcall(11, ptr, size, 0)` munmap. Optional
  `madvise(ptr, size, MADV_SEQUENTIAL=2)` via syscall 28 — probe, measure
  with/without, keep only if it helps.

### 6.3 mmap rules and risks

- Only regular files with size > 0; empty file, stdin, `-`, pipes,
  `/dev/*`, procfs (size 0 but content) → read/stream path. Any mmap
  failure → fall back to read path, never an error exit (upstream parity).
- **SIGBUS on concurrent truncation** is the standing risk; also a file
  that *grows* after stat is searched only up to the statted size
  (upstream same). `--no-mmap` must exist as the escape hatch if mmap is
  ever on by default; `--mmap` forces attempt. Default policy to probe,
  mirroring upstream Auto: mmap only for few explicit file arguments,
  not recursive trees — then let §9 numbers argue for widening it.
- Small files: mmap+munmap+page-fault-per-page can lose to one `read`
  into a warm buffer. There is a crossover size; measure it
  (1 KiB / 16 KiB / 64 KiB / 256 KiB / 1 MiB / 16 MiB single file) rather
  than guessing a threshold.
- Interaction with parallelism: per-worker maps are independent (each
  worker maps its current file, unmaps after). No shared mapping, no
  synchronisation. TLB/page-fault costs parallelise naturally.
- Binary detection reads the first 8192 bytes — on a map that faults in
  the first pages even for files we then skip; same as upstream, note it
  in the many-binary-files workload if one is added.

## 7. Streaming — chunked read instead of whole-file slurp

Streaming is the complement to mmap: bounded memory, works on
stdin/pipes, no SIGBUS, still copies through the kernel. Upstream's
non-mmap path is a 64 KiB line buffer with roll-forward
(`crates/searcher/src/line_buffer.rs`, `glue.rs`): fill, search complete
lines, roll the partial last line to the front, refill; grow only when a
single line exceeds the buffer.

Design for prg (per worker, reusable buffer):

- Chunk size probe around today's 256 KiB read (64 KiB / 256 KiB /
  1 MiB); buffer holds `carry + chunk`, where carry is the incomplete
  final line from the previous chunk (`st2_chunk.prr` already models
  this arithmetic: `st2ch_carry`).
- Line assembly is the correctness core: a line is searched only when
  complete (or at EOF), so `-n` numbering, `-w`/`-x` boundaries, `-o`
  spans, context ring, `-c`/`-l`/`-m` counting all see whole lines
  exactly as today. A line longer than the buffer grows the buffer
  (huge-line case) — memory is bounded by longest line, not file size.
- **Prefilter across chunk boundaries:** today's whole-file prefilter
  skip ("required literal absent → skip file") becomes per-chunk: if the
  literal is absent from `carry + chunk`, skip line search for that
  chunk — but a literal straddling the boundary must not be missed.
  Keeping the partial-line carry in the scanned region handles straddles
  that fall inside one line; a literal containing `\n` cannot occur
  (patterns are single-line), so line-carry is sufficient. Invert (`-v`)
  already disables the skip; keep that.
- Binary detection: first 8192 bytes of the first chunk, before searching
  it; explicit-file argument still forces search (today's rule).
- Early termination: `-l` (first match), `-m N`, `-q`, broken pipe stop
  reading further chunks — today `read_all` pays for the whole file
  before knowing. On huge files with early matches this is a large,
  honest win that mmap does not give (mmap faults pages lazily, which is
  similar in effect — measure both).
- stdin becomes streaming too, replacing today's slurp-stdin; behaviour
  (output, exit codes) must stay identical, only latency/memory change.

Recommendation: streaming first (safer, universal, fixes huge-file memory
and `-l`/`-m` early exit), mmap second behind `--mmap`/Auto heuristic,
both feeding the same `search_buf`-style line engine. R3's workaround
(growing-buffer slurp) is retired only when both paths pass the full
case suite.

## 8. Expected gains and risks (hypotheses, not claims)

Amdahl framing: speedup ≤ 1 / (serial fraction + parallel fraction / W).
Serial fractions here: walk+collect+sort (phase 1), output flush under
lock, allocator spinlock, spawn/join, and any single huge file.

| Workload | Expected effect (to be measured) | Why / cap |
|---|---|---|
| 1000 files × 1000 lines, sparse match | Largest win; near-linear in W until IO/output/allocator caps | CPU-bound per file, many independent units; this is the 33×-gap corpus |
| 100 files × 1000 lines | Moderate; spawn + walk serial fraction visible | 48 ms total today; fixed costs matter |
| No-match tree | Parallel helps search+read; walk stays serial in phase 1 | Prefilter already skips line search; floor is walk/open/read/scan |
| One big file | **No gain** from `-j`; gain only from mmap/streaming/early-exit | File-granularity parallelism; upstream forces `-j1` here too |
| Dense match (output-heavy) | Small; output lock + write syscalls serialise | Per-file block flush is serial by design (§4.4) |
| Huge file, `-l`/`-m1`, early match | Large from streaming early-exit | Stop reading after first chunk(s) |
| Many tiny files | Uncertain; may regress without spawn threshold | Per-file open/stat dominates; thread overhead per file must stay ~0 (atomic fetch-add only) |

Risks, ranked:

1. **State-buffer sharing bugs** (§4.2): one missed mutable word in `G`
   (prog thread-sets? `eff_icase`? separator state?) = nondeterministic
   corruption that passes small tests. Mitigation: audit table in code,
   clone-until-proven, stress runs (§9).
2. **Output interleaving** if any path writes outside the lock (stderr,
   help, error paths, mid-file flush). Mitigation: single flush function,
   grep-able; torn-line validator in stress test.
3. **Allocator spinlock ceiling**: per-file alloc/free churn serialises.
   Mitigation: per-worker buffer reuse (§4.2); measure scaling curve —
   if `-j4` ≈ `-j2`, suspect this before suspecting the design.
4. **Worker stack overflow** (256 KiB vs 1 MiB discrepancy, §5.1) or
   worker trap killing the process. Mitigation: probes §5.2.
5. **SIGBUS** from mmap on concurrently-truncated files (§6.3).
   Mitigation: Auto heuristic narrow by default, `--no-mmap`, fallback.
6. **Load imbalance**: one huge file among many small ones finishes last
   while workers idle (sorted order makes this systematic, not random).
   Mitigation if measured: largest-first scheduling needs file sizes at
   collect time (stat already partly done) — but that changes take-order
   only, output contract unchanged. Defer until measured.
7. **CI core count**: shared/quota'd runners may show flat or noisy
   scaling; numbers without machine/core annotation are meaningless (§9).

## 9. Bench method

Follow `docs/BENCH.md` (seeded corpora, warmup + repeated runs,
median/median, direction in words, all workloads shown, *not run* list
explicit). Specific to this slice:

**Correctness gate before any timing:**

- `-j1` output byte-identical to Step 2 output on the full case suite
  (`tests/cases/`, `rg_diff.sh` subset) — parallelism must not change
  single-threaded behaviour.
- `-j2/-j4/-j8` output equals `-j1` output **as a set of per-file
  blocks** (split on file boundaries / sort lines where block structure
  allows), across flag matrix: plain, `-n`, `-c`, `-l`, `-o`, `-v`,
  `-A/-B/-C` context (separator placement!), `-m`, `-w/-x`, binary-skip,
  unreadable file mixed in, `--hidden`, glob, ignore. Byte-diff is the
  wrong oracle here (§2) and must not be used.
- `--sort path` byte-identical across repeated runs and across
  `-j1/-j8` (override proof), including the `a/b` vs `a+` fixture (§3).
- Stress: dense-match corpus at `-j8`, many iterations, validate every
  output line matches the expected `path:line` shape (torn-line
  detector); broken-pipe run (`| head -1`) terminates promptly at `-j8`
  with sane exit; unreadable/binary/context cases under `-j4` repeated
  (race shake-out). A single green run proves little about races — say
  how many iterations ran.

**Timing matrix** (each cell median of ≥ 5 runs after warmup, same
machine, record CPU count / affinity / Pirbaba version / commit):

- Corpora: existing 100×1000 and 1000×1000 `needle`, regex `needl.`,
  no-match; plus one-big-file, dense-match, many-tiny-files, huge-line.
- prg at `-j1/-j2/-j4/-j8/-j0`; rg at `-j1` and default. Report
  **self-speedup** (prg `-jN` / prg `-j1`), **engine gap** (prg `-j1` /
  rg `-j1`), and **user-visible gap** (prg default / rg default) as
  three separate ratios — conflating them overstates or understates
  progress.
- mmap/streaming: single-file size sweep (§6.3) for read-slurp vs
  streaming vs mmap; tree corpus with `--mmap` forced vs `--no-mmap`
  (expect mmap to lose or tie on many-small-files — if it wins, suspect
  the corpus); `-l` early-match huge file for streaming.
- Cold-cache numbers only if cache dropping is actually done; otherwise
  label everything warm-cache. CI numbers labelled with runner core
  count; do not compare CI medians against local medians.

**Acceptance for the slice:** correctness gate green; `-j1` not slower
than Step 2 beyond noise (no serial regression); measured self-speedup
reported whatever it is, including if it disappoints; `PARITY.md` rows
for parallel/sort updated to match what actually shipped; R3 updated
with the std-accessor finding (§6.2).

## 10. Phased plan

1. **Probes** (§5.2, §5.3, mmap raw-syscall smoke): throwaway programs,
   answers recorded; Pirbaba problems filed for gaps (std mmap accessor,
   CPU count, getenv if missing).
2. **Flag parsing + resolution** (`-j/--threads`, env, `--sort path/none`
   forcing 1) with `-j1`-only execution — parity surface first, no
   threads yet. Tests: resolution table (§2), sort override, `a/b` fixture.
3. **State split + phase-1 workers** (§4.1–§4.4), per-worker buffers,
   output lock, atomic aggregation. Correctness gate + stress (§9).
4. **Streaming reader** (§7) replacing `read_all` for files and stdin.
5. **mmap** (§6) behind `--mmap/--no-mmap` + Auto heuristic; size-sweep
   bench decides the default.
6. **Bench + docs**: §9 matrix, `BENCH.md` results, `PARITY.md` update.
   Phase-2 parallel walk (§4.3) only if the serial walk fraction is
   measured large — as its own slice, with its own design note.

Open questions for the integrator: default-order parity (§3 option a/b),
mid-file flush threshold (§4.4), timestamp sorts in or out of Step 3
(§3.3), and whether the std mmap accessor request (Track A) should block
Track B or run beside it.
