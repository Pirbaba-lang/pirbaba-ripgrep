# Speed Step 9 — candidate-line iteration + anchored verify

Scope: `src/main.prr` search_buf candidate path, `src/literal_fast.prr`
long-needle scan, `src/rx_engine.prr` VM micro-opts, walk/read
overhead, bench median reporting. No local build/test/bench; CI
bench is the judge. **No speed claim until CI numbers land below.**

Baseline (Step 8, CI 50725975741, Pirbaba 0.11.0, rg 15.1.0):
small 3.57x (7→25ms), large 15.57x (14→218ms), regex 12.07x
(14→169ms), no-match 14.71x (14→206ms) slower than rg.
Corpus: needle every 100th line, 1000 lines/file. So 99% of
lines never match, yet Step 8 paid memchr-newline + line_match
+ per-line lit_find on every line. That floor, not the regex
VM, dominated: no-match (whole-file prefilter skip, no VM at
all) still took 206ms.

## Changes

1. **Candidate-line iteration** (`search_buf`): with a required-
   literal prefilter (>=2 bytes), scan the whole buffer with
   SWAR `lit_find`, derive each hit's line bounds, and run
   line_match/print/count only on candidate lines. Line numbers
   come from SWAR terminator counting over the gap
   (`swar_gona_bait`). Eligible only on the plain path: context,
   invert, passthru, stop-on-nonmatch and PCRE2 keep the old
   per-line loop; -c/-l/-L/-q/-m/--count-matches/--stats/-o
   follow the old loop's rules inside the candidate loop and
   share the same tail (stats/-l/-c printing). Prefilter
   containing the line terminator, and icase fixed-string
   non-ASCII (unicode scan in line_match), also fall back.
   Gate: `scripts/verify_candidate.sh` in CI.
2. **Prefix-anchored verify**: when the prefilter literal is a
   pattern prefix (optional leading `^`), the match must start
   at the hit, so `rx_match_end_at` verifies anchored instead
   of `rx_search` rescanning the line. Anchored failure falls
   back to full `rx_search`, so semantics cannot change.
   `find_span_line` gains the prefilter gate it lacked plus
   the same anchored span attempt (fallback: old span scan),
   killing the quadratic start scan for prefix patterns on
   the -o/count-matches/color/replace paths.
3. **Long-needle SWAR scan** (`literal_fast.prr`): needles
   >8 bytes used plain BMH, paying a backward skip scan
   whenever the window byte occurred in the needle. The
   no-match bench pattern's last byte `z` occurs in "lazy"
   on every line, so that scan was the cost. All needle
   lengths now use the SWAR last-byte memchr prefilter;
   candidate verify + Horspool skip unchanged, same result.
4. **Regex VM micro-opts** (`rx_engine.prr`): `rx_add` leaf
   fast path (CHAR/ANY/CLASS/MATCH append directly, skipping
   the epsilon dispatch chain; append order unchanged) and
   `rx_bm_test` shift/and instead of division/mod.
5. **Walk/read/output**: regular files read exactly the
   stat-known size (`read_all_sized`, no EOF probe read per
   file; growth past the stat snapshot is not read, same as
   the mmap path); `path_cmp` skips the common prefix a word
   at a time (sort over thousands of paths); stdout buffer
   64KiB → 256KiB (fewer flush syscalls).
6. **Bench reporting**: `bench/run_bench.sh` now prints
   median/min/max beside the average and a median ratio.
   Average ratio stays primary for comparability with
   Step 8; small-ms ratios are floor noise, variance shown.

## Not done / honest limits

- SIMD still absent in Pirbaba (R32 ask in creator queue);
  CI got released 0.11.0, no 0.12 repin, R30/R31/R33
  workarounds remain. SWAR is the ceiling.
- Patterns with no required literal (alternation, `\d+`,
  grouped literal `(needl).`) still run the per-line loop
  and full VM; first-byte-set skip in `rx_search` is the
  next regex slice, not this one.
- Candidate path does not cover JSON/multi/streaming loops
  (their own gates), context/invert/passthru/stop modes.
- Whole-file prefilter still scans before candidate scan
  starts from 0; merging them is a later slice.

## Measured (CI)

Pending CI verdict on the Step 9 push. Numbers land here and
in docs/BENCH.md from the CI run only.
