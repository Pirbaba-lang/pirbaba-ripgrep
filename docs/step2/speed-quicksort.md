# Step 2 Speed — Quicksort for Path Sorting

> Design and complexity analysis only. Nothing in this document is a
> measured result: every number below is an analytic comparison count,
> and no speed claim may be quoted from it until the change is
> implemented and timed by the method in `docs/BENCH.md`.

## 1. Where we are (Step 1, verified by reading the code)

All discovered paths are collected first, then sorted, then searched:
`run_search` in `src/main.prr` calls `collect_dir` / `paths_push` for
every argument, then `paths_sort(g)` once, then `search_file` in sorted
order. Sorting is therefore a serial prelude — no searching starts
until it finishes, so its cost is paid in full on every directory run,
however fast the search itself becomes.

The path table is an array of 24-byte entries (`paths_push`):

| Offset | Field |
|---|---|
| `+0` | pointer to a heap copy of the path bytes |
| `+8` | path length |
| `+16` | `explicit` flag (1 = named on the command line, 0 = found by walking) |

`paths_sort` is a textbook bubble sort with **no early exit**:

```
for i in 0 .. count:
    for j in 0 .. count - i - 1:
        if path_cmp(entry[j], entry[j+1]) > 0: swap entries
```

`path_cmp` is a byte-wise lexicographic compare: it walks both strings
from offset 0, one `byte_at` call per byte per side, and stops at the
first differing byte or at the end of the shorter string. A swap moves
the 24-byte entry (3 words: pointer, length, flag) — the path bytes
themselves are never copied during sorting, which is the one thing
Step 1 already gets right.

## 2. Complexity of the current sort

Let `n` = number of collected paths and `c` = average number of bytes
`path_cmp` scans before deciding (bounded by the shorter path length;
see §3 for why `c` is not small in practice).

- **Comparisons:** exactly `n(n-1)/2`, on *every* input. Because there
  is no "no swaps this pass" early exit, already-sorted input — the
  common case when the user passes files in shell-glob order — costs
  exactly as much as reverse-sorted input. Best case = worst case.
- **Time:** Θ(n² · c). Swaps are at most one per comparison and cost
  3 word moves each, so comparison cost dominates.
- **Extra space:** O(1). This is bubble sort's only virtue here, and
  quicksort keeps it (§4).
- **Stability:** bubble sort as written is stable — equal paths keep
  collection order. This matters, see §5.

Analytic comparison counts, bubble vs. expected quicksort
(`2(n+1)Hₙ − 4n ≈ 1.39 · n · log₂n` for random pivot order;
median-of-three does slightly better):

| n (paths) | Bubble comparisons | Quicksort comparisons (expected) | Ratio |
|---:|---:|---:|---:|
| 10 | 45 | ~24 | ~1.8× |
| 100 | 4,950 | ~648 | ~7.6× |
| 1,000 | 499,500 | ~10,986 | ~45× |
| 10,000 | 49,995,000 | ~155,772 | ~321× |
| 100,000 | ~5.0 × 10⁹ | ~2,018,053 | ~2,478× |
| 1,000,000 | ~5.0 × 10¹¹ | ~27,631,021 | ~18,096× |

Read the table as *work avoided*, not as a promised wall-clock ratio:
per-comparison cost, cache behaviour, and the rest of the program all
sit between comparison counts and seconds. But the shape is the point.
At `n = 100` (a small project) the sort is noise either way. At
`n = 10,000` (a modest monorepo checkout) bubble sort does ~50 million
comparisons before the first file is opened; at `n = 100,000` it does
~5 billion, which no per-comparison optimisation can rescue. Any
Step 2 work on search speed is capped by Amdahl's law until this
prelude stops being quadratic: on a large tree, the sort *is* the
program.

## 3. Why `c` (bytes scanned per comparison) is not ~1

For random strings, lexicographic compare decides in the first byte or
two. Paths in one tree are not random strings: they share directory
prefixes. Every path under `src/compiler/` agrees on its first 13+
bytes, and `path_cmp` rescans that shared prefix from offset 0 on
every single comparison — two `byte_at` function calls per byte, no
word-at-a-time compare, no prefix caching. So the real cost model is
Θ(n² · c) with `c` typically the depth of the common directory prefix,
not 1. Quicksort divides the `n²` factor by ~`n / log n`; it does
nothing for `c`. Reducing `c` (word-wise compare, or comparing from a
known common-prefix length) is a separate, orthogonal optimisation and
should be measured separately so the two gains are not conflated.

Cache behaviour points the same way: entries are contiguous (24 bytes
each), but each entry's path bytes are a separate heap allocation
(`boraddo(len + 1)` in `paths_push`), so `path_cmp` chases two
pointers into scattered allocations. Fewer comparisons means fewer
pointer chases; that, not the 3-word swaps, is where the time goes.

## 4. Proposed Step 2 design

Replace the body of `paths_sort` with an in-place quicksort over the
same 24-byte entry array. No change to `paths_push`, the entry layout,
or `path_cmp`'s ordering semantics.

1. **Pivot: median-of-three** (first, middle, last entry of the
   partition). This is not optional decoration. The inputs most likely
   in practice are exactly quicksort's worst cases for a naive pivot:
   already sorted (shell glob, `find | sort` pipelines), reverse
   sorted, and directory-walk order where siblings arrive clustered.
   Median-of-three makes sorted and reverse-sorted input split near
   the middle instead of degenerating to Θ(n²).
2. **Partition: Hoare scheme** (two indices walking toward each other),
   which performs fewer swaps than Lomuto and degrades more gracefully
   when many keys compare equal. Equal paths are possible — the same
   file named explicitly *and* discovered by walking a parent
   directory, or passed twice — so the partition must not assume
   distinct keys.
3. **Insertion-sort cutoff:** partitions of ≤ 16 entries are finished
   with insertion sort. Below that size quicksort's constant factors
   (pivot selection, recursion) cost more than insertion sort's
   Θ(k²) on `k ≤ 16`, and insertion sort is stable and branch-light.
   This also caps the recursion: leaves are handled iteratively.
4. **Recurse into the smaller side, loop on the larger side.** This
   bounds stack depth by O(log n) even if partitions are unbalanced,
   instead of O(n) in the degenerate case. Recursion itself is already
   proven in this codebase (`collect_dir` recurses per directory), but
   directory depth is naturally small while `n` is not — the bound has
   to come from the algorithm, not from hope. At `n = 1,000,000`,
   balanced depth is ~20 frames.
5. **Depth limit with a guaranteed fallback (introsort hardening):**
   track recursion depth; if it exceeds `2·⌊log₂n⌋`, the input is
   defeating the pivot rule, so finish that partition with heapsort,
   which is Θ(k log k) worst-case with O(1) extra space. This converts
   quicksort's Θ(n²) worst case from "possible on adversarial or
   pathological input" to "impossible", at the cost of one more small
   function. If Step 2 scope must shrink, this is the piece that can
   land second — but then the worst case must be documented as Θ(n²)
   until it does, not silently implied away.

Resulting complexity:

| | Bubble (now) | Quicksort (Step 2) |
|---|---|---|
| Comparisons, average | Θ(n²) | Θ(n log n) |
| Comparisons, worst | Θ(n²) | Θ(n²) plain; Θ(n log n) with depth-limit fallback |
| Time incl. compare cost | Θ(n² · c) | Θ(c · n log n) average |
| Extra space | O(1) | O(log n) stack, no auxiliary array |
| Stable | Yes | No — see §5 |

### Alternatives considered

- **Merge sort:** Θ(n log n) guaranteed and stable, but needs an
  auxiliary array of `24n` bytes plus a full copy pass per level.
  The allocation is affordable; the extra memory traffic on every run,
  including small ones, is not obviously worth buying stability we can
  get cheaper (§5). Rejected for Step 2; revisit if stability ever
  becomes a semantic requirement.
- **Heapsort alone:** Θ(n log n) worst-case, O(1) space, but worse
  constants and cache behaviour than quicksort (jumps around the array
  instead of scanning partitions). Kept only as the depth-limit
  fallback, where its guarantee is what matters.
- **MSD radix / string sort:** Θ(total path bytes), the asymptotically
  right answer when common prefixes make `c` large, since it examines
  each byte position once per level instead of rescanning prefixes per
  comparison. Also by far the most code and the most room for bugs in
  a language subset with no std sort to lean on. Deferred: quicksort
  first, measure whether `c` still dominates, then decide.
- **Sort per directory during the walk** instead of one global sort:
  changes output-order semantics (global path order vs. per-directory
  order are different orders) and would diverge from the current
  sorted-paths behaviour the parity tests check. Out of scope for a
  speed change; a speed fix must not smuggle in a semantics change.

### Implementation constraints (from the existing codebase)

- Keep each function small — well under ~40 locals, at most 6 argument
  words (the P9 silent-miscompile discipline recorded in
  `docs/ARCHITECTURE.md` / `docs/ROADMAP.md`). Suggested split, all in
  `src/main.prr` next to the current `paths_sort`, or a new
  `src/pathsort.prr` if the integrator prefers a module boundary:
  - `entry_swap(base, i, j)` — the existing 3-word swap, factored out.
  - `entry_cmp(base, i, j)` — `path_cmp` on two entries, plus the §5
    tie-break.
  - `paths_insertion(base, lo, hi)` — cutoff finisher.
  - `paths_qsort(base, lo, hi, depth)` — partition + recurse-smaller.
  - `paths_heapsort(base, lo, hi)` — only if the depth-limit fallback
    is in scope.
  - `paths_sort(g)` — unchanged signature; reads count/base from `g`
    and dispatches. Callers do not change.
- Indices are `songkhya` words; entry address is `base + i * 24`
  exactly as today. No new allocation in the sort path.
- The sketch above is a specification, not code: it has not been
  compiled, and Pirbaba-specific pitfalls (while-loop codegen, locals
  limits) are for the implementing seat to hit and log per
  `docs/PROBLEMS_PROTOCOL.md` if they bite.

## 5. The stability trap: equal paths, different `explicit` flags

Bubble sort is stable; quicksort is not. This is observable, not
theoretical: if the same path is collected twice with different
`explicit` values (named on the command line *and* found by walking),
the two entries compare equal under `path_cmp`, but they behave
differently in `search_file` — an explicit entry is searched even if
binary, a walked entry is skipped if binary. Under bubble sort their
relative order is collection order (explicit arguments are pushed in
argument order, interleaved with directory collection); under
quicksort it becomes whatever the partitioning leaves behind. Output
for duplicate paths could therefore change order — and for a binary
file, which copy "wins" the visible output — purely as a side effect
of a speed change. That is exactly the kind of silent behaviour drift
the parity diff (`scripts/rg_diff.sh`) exists to catch, and it would
present as a flaky-looking diff, not an obvious sort bug.

Fix: make the order total before sorting, so stability stops
mattering. Preferred, zero layout change: in `entry_cmp`, when
`path_cmp` returns 0, tie-break on the `explicit` flag (explicit
first). The order is then deterministic under any correct sort, and
"the copy the user named is reported first" is a defensible rule to
state in the parity doc. Alternative: add a sequence number to the
entry (24 → 32 bytes) and tie-break on it, reproducing bubble sort's
stable order exactly — more faithful, but touches `paths_push`, the
growth copy loop, and every `* 24` stride in the program. Only choose
this if exact Step 1 duplicate ordering turns out to be load-bearing
for a parity case; otherwise the flag tie-break is the smaller true
change. Either way, the decision must be written down where the sort
is implemented, not left as folklore.

## 6. Verification plan

Correctness before speed, per `docs/BENCH.md` §5: a faster sort that
orders differently is a bug, not an optimisation.

**Oracle test:** keep the bubble-sort implementation available to the
test harness (not shipped in the search path) and check, for each
generated input, that quicksort output is a permutation of the input
and pairwise ordered under `entry_cmp`, and — for inputs with distinct
paths — byte-identical to the bubble-sort output.

**Input shapes, each at sizes 0, 1, 2, 15, 16, 17, 100, 10,000:**

- already sorted; reverse sorted; all equal paths (mixed `explicit`
  flags — the §5 case); many duplicates of a few paths;
- long shared prefixes (`a/b/c/d/…/fileNNN`) to exercise `c`;
- prefix-of-another paths (`src`, `src/main.prr`, `src/main.prr.bak`)
  for the length tie-break inside `path_cmp`;
- deterministic pseudo-random shuffles from a fixed seed (regenerable,
  per the corpus rules in `docs/BENCH.md` §3).

**Parity:** `scripts/rg_diff.sh` and the existing case suite must stay
green; any diff that appears only on duplicate-path cases is the §5
trap and must be resolved by the documented tie-break rule, not by
tweaking the pivot until the diff goes away.

**Timing:** only after the above, by the `docs/BENCH.md` method —
same machine, interleaved runs, median of ≥ 10, output verified equal.
The workload that isolates this change is a large tree of many small
files with a no-match pattern (sort cost visible, search cost
minimised and equal on both sides), at `n` ≈ 1,000 / 10,000 / 100,000,
reported per workload with the ratio in words. A small-tree workload
(`n` ≈ 100) must also be reported to prove the cutoff keeps small
inputs from regressing. Until those numbers exist, the honest status
is: **quadratic path sort identified, quicksort design specified,
improvement unmeasured.**

## 7. Acceptance criteria for the implementing seat

- [ ] `paths_sort` no longer contains a Θ(n²) path for `n > 16`
      (insertion cutoff excepted), and sorted/reverse-sorted inputs
      are handled by median-of-three, not luck.
- [ ] Stack depth bounded by construction (recurse-smaller-side), with
      the bound stated in a comment.
- [ ] Worst case either guaranteed Θ(n log n) via the depth-limit
      fallback, or explicitly documented as Θ(n²) in code and here.
- [ ] Equal-path ordering deterministic via a documented tie-break
      (§5); duplicate-path parity case added.
- [ ] Oracle + shape tests (§6) pass; `rg_diff` and case suite green.
- [ ] Benchmark per `docs/BENCH.md` reported with per-workload medians
      and ratios in words, including the small-`n` no-regression case;
      no speed claim anywhere beyond what that table supports.
