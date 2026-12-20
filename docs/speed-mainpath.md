# Scan-path speed audit (Step 6)

Scope: only the wired main path — `search_file → search_buf{,_json,_multi} /
search_stream_fd → line_match → lit_search_tbl | rx_search | pcre2exec_match →
print_* → out_write` (`src/main.prr` 4,870 lines at audit; line numbers drift,
re-grep). Distinct from `docs/wired/speed.md` (memchr/SWAR design),
`docs/mainpath-audit.md` (raw syscalls), `docs/BENCH.md` (method/results:
last recorded 6.00× small, 26.45× large-literal, 25.75× regex, 5.00×
no-match vs rg, Step 4). No timing here is new; rankings are by work
multiplied per byte/line/file, to be confirmed per §4 before any claim.

## 1. Path map (what a byte pays today)

```
search_file (~4301)  stat_full always; dup_bytes(path) alloc+copy
  ├─ ≥16 MiB plain → search_stream_fd (~4148): 1 MiB reads, own line loop
  ├─ ≥1 MiB        → mmap, search_buf on mapped ptr (zero-copy ✓)
  └─ else          → read_all (~3911): whole file into reused G72, 256 KiB reads
search_buf (~3681)   json/multi dispatch first — both skip the prefilter below
  1. whole-file memchr_find(first prefilter byte)        (~3701, SWAR ✓)
  2. whole-file lit_search_tbl(required literal, BMH)    (~3707)
  3. per line: memchr_find('\n') (~3737, SWAR ✓) → line_match (~2463)
       -F:      lit_search_tbl(line) again
       regex:   lit_search_tbl(line, prefilter) again → rx_search(line)
       PCRE2:   pcre2exec_match(line)   [no literal gate in line_match]
  4. matched line: count_occurrences? + print_line → find_span_line again
       (column/vimgrep/color/replace/-o) → out_write fragments
```

Already right, don't redo: SWAR newline + first-byte scan, prebuilt BMH
tables (built once in `setup_search`, ~2288), mmap ≥1 MiB, reused G72/out
buffers, 64 KiB buffered stdout with word-copy, binary probe capped at
8 KiB, `-q`/max-count early exit, parallel capture-then-merge.

## 2. Bottlenecks, ranked

### B1. Reject path scans the file 3–4×; candidate lines are never skipped
The whole-file gates (steps 1–2) only help when the literal is *absent*.
When it occurs once in a 10 MB file, every line still pays newline-memchr +
`line_match`, and regex lines pay a second per-line BMH before `rx_search`.
rg's shape is the inverse: find literal positions, expand to lines, verify
only those. Fix direction: when a required literal ≥2 bytes exists and mode
allows (not `-v`/context/JSON/multi/stream — all currently bypass or
disable the gate: dispatch at 3682–83, flag checks 3692–3700), iterate
`lit_search_tbl` hits over the whole buffer, derive line bounds + lineno
(count `\n` between hits via `memchr_find`/SWAR count), verify/print only
candidate lines. This deletes passes 1+3 for the common sparse case and is
the only item that changes the asymptotic constant vs rg. Risk: lineno,
context ring, `-c`/stats, overlapping hits in one line — gate behind the
existing rg_diff + a sparse/dense/absent bench trio.

### B2. BMH inner loop is call- and fold-heavy, checks the wrong byte first
`lit_search_tbl` (`src/literal.prr:147`) calls `lit_match_at` at *every*
position before taking the skip; `lit_match_at` compares from byte 0 and
calls `lit_byte` + `lit_fold` (×2, both sides) per byte — fold branches run
even when `icase==0`, and the pattern side is re-folded at every position.
Near-match corpora (long shared prefixes) therefore pay ~patlen calls per
position. Fix: check last byte first (Horspool's actual filter), inline
`poro8` in the loop, split icase/no-icase loops, pre-fold the pattern once
in `setup_search`. Pure `literal.prr` slice; bench `bench_literal.sh` +
near-match corpus.

### B3. Regex VM pays closure + list scans per byte, span search is O(n²)
`rx_search` (`src/rx_engine.prr:987`): per byte it runs `rx_add`
(epsilon-closure, explicit stack), `rx_list_has_match` (linear scan), then
`rx_state_matches` per live state; each touches memory through
`rx_ld/rx_sget` calls (`24 + s*12 + f` recomputed), and class tests do
`c/32`, `c%32`, division-based bit test in `rx_bm_test`. Worse,
`rx_find_span_from` (1098) retries `rx_match_end_at` from *every* start
offset — quadratic on long lines — and it is the span path for
`-o`/color/replace/column/vimgrep/`count_occurrences`. A matched line can
be scanned 3+ times: `line_match` → `count_occurrences` (if
`--count-matches`/stats) → `print_line` span search again. Fix order:
(a) cache the first span from `line_match` in G288 and reuse in print;
(b) make span search single-pass (track leftmost match during one VM run
instead of restart-per-start); (c) hoist `rx_sget` arithmetic / precompute
per-state op+arg in the list. (a) is small and mode-independent; (b) is
the regex headline. Bench `bench_regex.sh`, long-line fixture mandatory.

### B4. Per-line fixed overhead in `search_buf`'s loop
Every line, matched or not: ~15 `g_get(g,…)` + up to 6 `flag_ache` calls
(3692–3905); `g_get` itself computes `off/8` (division) per call (87–92),
`flag_ache` does `g_get(g,0)/bit%2` (147–150, two divisions). None of
these values change during a file. Fix: hoist flags/limits/ctx/mode bits
into locals once per `search_buf` (same for `_json`/`search_stream_fd`
loops, which duplicate this logic — three copies to keep in sync, itself a
drift risk). Mechanical, behaviour-neutral, helps short-line corpora most
(the 6× small-corpus gap is plausibly dominated by B4+B5, not scanning).

### B5. Per-file fixed costs dominate small-file trees
`search_file`: `stat_full` + `boraddo(64)` info on every file (twice if
`--max-filesize` set, 4304+4360), `dup_bytes` alloc+copy of the path,
`search_buf` allocates `ring = boraddo(4096)` even with no context (3719,
freed/realloc'd if ctx>0), `read_all` ignores the already-known `fsize`
(no pre-size; grows by doubling with a word-copy loop, old buffer leaked —
no `mukto` on grow, 3922–3938), 256 KiB read chunks. `bin_is_binary` is a
scalar `poro8` loop over up to 8 KiB (`src/binary.prr:10`) — use
`memchr_find(ptr, limit, 0)`. Fix bundle: size G72 from `fsize`, skip ring
alloc when ctx_b==0, reuse a path scratch instead of `dup_bytes`, SWAR
binary probe. Bench: many-small-files tree, `-j1` and `-j4`.

### B6. Output path: per-char allocation and fragment writes
`out_char` does `boraddo(8)`+`mukto` per character (217–223);
`out_num_rec` recurses per digit through `out_char`; `print_prefix2`/
color/JSON emit many small `out_write` fragments, each re-checking
broken-pipe/capture/buffer state via `g_get` (168–214); `json_escape_write`
and `write_replacement` call `out_write` per byte in the worst case
(2909–2926, 2791–…). Dense-match output is therefore allocator- and
call-bound, not copy-bound. Fix: stack/static 32-byte scratch for
`out_char`/`out_num` (format whole number, one `out_write`), run-length
writes in escape/replacement loops. Bench: dense-match corpus to /dev/null
vs pipe.

### B7. Parallel: static contiguous chunks, double copy, full re-setup
`run_parallel` (4465–4530) splits files into contiguous equal-count chunks
(one huge file stalls its worker; no work stealing), each clone re-runs
`setup_search` (re-extract prefilter, rebuild BMH tables, recompile regex/
PCRE2 — 4495), captures output in a growing buffer (copy on grow, old
buffer leaked, 173–186), then merge copies it again through `out_write`.
Fix order: share immutable compiled state across clones (tables/prog are
read-only during search — verify `rx_search` scratch is per-prog, it
writes prog words 13/14/16, so prog must stay per-worker or scratch must
split out first), then dynamic chunking (atomic next-file index) if bench
shows imbalance. Bench `step3_parallel.sh` + skewed-size tree.

### B8. Mode bypasses silently lose the fast path
JSON, multi-pattern (`-e`/`-f`), streaming (≥16 MiB), `-v`, `-c`,
`--count-matches`, files-without-match: no whole-file literal gate, full
per-line `line_match` (JSON/multi/stream loops are separate copies).
Streaming also re-scans the carried partial line from `pos=0` after every
1 MiB refill and copies the remainder. At minimum, apply the absent-literal
gate inside `search_buf_json`/`search_buf_multi` where semantics allow
(not `-v`); document per-mode which gates apply so speed work isn't
re-lost. Bench each mode on the absent-literal corpus.

## 3. What not to do
- No SIMD/AVX work before B1–B4: SWAR already covers newline/first-byte;
  the gap is passes and per-line/per-byte call overhead, not scan width.
- No mmap-threshold lowering before B5 measurement: mmap of small files
  trades read copies for page faults + munmap per file.
- Don't merge the three line loops (plain/JSON/stream) as a "speed" slice;
  hoist locals in each (B4), unify only if a mode bug forces it.

## 4. Verification per slice (CI is the judge)
Each fix lands alone with: rg_diff/mainpath cases green, plus its named
bench (`bench/run_bench.sh`, `wired_bench.sh`) reporting prg vs rg on
sparse-literal, absent-literal, dense-match, near-match, regex, and
many-small-files workloads. A slice that doesn't move its target workload
is reverted or re-scoped, not kept on theory. Expected order by
payoff/risk: B4+B5+B6 (mechanical) → B2 → B3a → B1 → B3b → B7/B8.
