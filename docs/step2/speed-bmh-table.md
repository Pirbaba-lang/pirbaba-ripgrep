# Step 2 design note — prebuilt BMH skip table

Status: design only. Nothing here is implemented or measured yet; no speed
claim is made until the change lands and is timed by the method in
`docs/BENCH.md` (correctness gate first, median/median, direction in words).

## Problem: the table is rebuilt for every line

Step 1 literal search (`-F`) rebuilds its Boyer-Moore-Horspool skip table
on every call, and it is called once per line:

- `src/main.prr`: `line_match` calls
  `lit_search(p, len, g_get(g, 8), g_get(g, 16), flag_ache(g, 2))`
  for each line of each file.
- `src/literal.prr`: `lit_search` calls `lit_build_table(pat, patlen, icase)`
  before scanning and `mukto(table)` before returning.
- `lit_build_table` does `boraddo(2048)`, writes all 256 entries
  (one `songkhya` each, default shift `patlen`), then writes the
  `patlen - 1` pattern-derived entries.

So per line the fixed cost is one allocation, 256 table writes,
`patlen - 1` further writes, and one free — before a single text byte is
compared. For a typical short source line (~80 bytes, often rejected by
one or two table lookups) the setup is several times the scan itself.
Cost today is `O(lines × (256 + patlen) + bytes scanned)` plus
allocator traffic per line. The pattern, its length, and the icase flag
never change during a run, so every rebuild after the first produces a
byte-identical table. That is pure waste, and it is exactly the hoist
`docs/ARCHITECTURE.md` already names: "build once per run, like the NFA
program … the obvious first performance step".

## Design: build once in `main`, pass the table down

Three small changes, no semantics change:

### 1. Split `lit_search` into a table-taking core and a wrapper

In `src/literal.prr`, extract the scan loop into a new function that
receives a prebuilt table and neither allocates nor frees:

```pirbaba
// table: prebuilt by lit_build_table for this exact (pat, patlen, icase),
// or 0 for the naive fallback. Caller owns it; never freed here.
onirapod kaj lit_search_table(text: songkhya, textlen: songkhya,
    pat: songkhya, patlen: songkhya, icase: songkhya,
    table: songkhya) -> songkhya
```

- Exactly 6 arguments — at the P9 limit in `docs/ARCHITECTURE.md`, not
  over it. If a seventh input ever appears, pass a state buffer instead
  of widening the signature.
- Edge cases keep Step 1 behaviour verbatim, in the same order:
  `patlen <= 0` returns `0` (empty pattern matches at index 0);
  `patlen > textlen` returns `-1`; `table == 0` falls back to
  `lit_naive`. The shift clamp (`shift < 1` → `1`) stays.
- `lit_search(text, textlen, pat, patlen, icase)` remains as a thin
  wrapper: build table, call `lit_search_table`, `mukto`, return.
  Existing callers and tests keep working; the wrapper is also the
  reference behaviour the prebuilt path must match exactly.

### 2. Store the table in the top-level state buffer `G`

`src/main.prr` already keeps run-long state in `G` (flags at 0,
`pat_ptr` at 8, `pat_len` at 16, NFA `prog` at 24, … `pat_idx` at 88).
Add one field:

| Offset | Field |
|---|---|
| `G+96` | `lit_table` — prebuilt BMH skip table address, or `0` |

- The init loop in `mul_asol` currently zeroes `k < 96`; extend it to
  `k < 104` so the new field starts as `0`, never as garbage. (`G` is
  `boraddo(4096)`, so offset 96 is well inside.)
- Build it once in `mul_asol`, next to where the regex program is
  compiled, in the `-F` branch that currently does nothing:

  ```pirbaba
  jodi flag_ache(g, 4) == 1 {
      dhoro table: songkhya =
          lit_build_table(g_get(g, 8), g_get(g, 16), flag_ache(g, 2));
      dhoro s5: songkhya = g_set(g, 96, table);
  } nahole {
      // existing rx_compile path, unchanged
  }
  ```

  Building before any file is touched keeps the existing "compile once,
  fail fast" shape. Note `lit_build_table` with `patlen == 0` writes a
  table of zeroes; that is harmless because `lit_search_table` returns
  `0` for an empty pattern before consulting the table. No special case
  needed, but the guard order in §1 must not change.
- Ownership: `main` owns the table for the whole run. Capture the
  `run_search` result, `mukto` the table if non-zero, then return the
  captured code — so the free happens on every search exit path
  (match / no-match / error) without changing any exit code. Help and
  selftest return before the table exists and are untouched.
- Allocation failure is **not** a new error path: `lit_build_table`
  returns `0`, `G+96` stays `0`, and every line takes the existing
  `lit_naive` fallback — same degradation Step 1 already has per line,
  just decided once. No exit-2, no message, no behaviour change.

### 3. `line_match` uses the prebuilt table

One line changes in the `-F` branch:

```pirbaba
jodi lit_search_table(p, len, g_get(g, 8), g_get(g, 16),
        flag_ache(g, 2), g_get(g, 96)) >= 0 { ferot 1; }
```

The regex path (`rx_search` on `G+24`) is untouched.

## Why this is safe

- **Same table bytes.** The table is a pure function of
  `(pat, patlen, icase)`. All three are fixed after `parse_args`:
  `pat_ptr`/`pat_len` are set once in `mul_asol` from the pattern
  argument, and flags are never mutated after parsing. A table built
  once is identical to the one Step 1 rebuilds per line.
- **Icase folding is unchanged.** `lit_build_table` indexes by the
  ASCII-folded pattern byte and the scan looks up the ASCII-folded text
  byte (`lit_fold` on both sides). Building once with the run's icase
  flag preserves that pairing exactly; do not "improve" folding in the
  same change.
- **Read-only after build.** The scan only reads the table
  (`lit_skip_get`). Nothing writes it after `mul_asol`, so the design
  stays valid if directory walking or searching later becomes parallel:
  one shared read-only table, no per-thread copies needed.
- **P8/P9 shape preserved.** Still one flat `boraddo` buffer addressed
  by `songkhya`, no array literals, functions stay small, ≤ 6 arguments.
- **Invalidation rule for the future.** The table is valid only for the
  exact `(pat, patlen, icase)` it was built from. If a later step adds
  multiple patterns (`-e`, pattern files) or flips icase mid-run, the
  table must be rebuilt per pattern or keyed to those three values —
  never silently reused across patterns.

## Expected effect (to be measured, not claimed)

Per-run cost becomes `O(256 + patlen + bytes scanned)` with one
allocation instead of one per line. The win should be largest where
Step 1 pays setup most often relative to scan work: many short lines,
no-match and sparse-match corpora, many small files. It should be
negligible for one huge file with long lines, where scanning dominates.
Both directions get reported per `docs/BENCH.md` §8 — including any
workload that does not improve. Until that run exists, the honest line
is: setup cost removed by construction, magnitude unmeasured.

Deliberately **not** in this change, to keep it a pure hoist with
identical semantics:

- Shrinking entries from `songkhya` (2048 bytes) to bytes (256 bytes).
  Shifts can exceed 255 for long patterns; capping the shift at 255 is
  safe for Horspool (a smaller shift never skips a match) but it changes
  table contents and needs its own test pass.
- First/last-byte prefiltering, memchr-style scan, SIMD, or a
  required-literal prefilter in front of the NFA. The prebuilt table is
  the prerequisite the NFA prefilter would reuse later; that is a
  separate Step 2 note.

## Implementation sequence

1. Extract `lit_search_table` in `src/literal.prr`; make `lit_search`
   the build/call/free wrapper. No caller changes. CI green.
2. Add `G+96`, extend the zero-init loop, build once in `mul_asol`,
   free after `run_search`. `line_match` still on the wrapper. CI green.
3. Switch `line_match` to `lit_search_table` with `g_get(g, 96)`.
   CI green, parity cases unchanged.
4. Benchmark before/after by `docs/BENCH.md` on a named machine;
   publish the per-workload table, worst case included.

Each step is independently revertible; step 3 is the only one that
changes the hot path.

## Acceptance checks

- Existing parity cases (`tests/cases/*.sh`, `scripts/rg_diff.sh`)
  pass unchanged — output and exit codes identical to Step 1.
- Literal cases specifically: `-F` match / no-match, `-Fi` mixed case
  both directions (upper pattern, lower text and vice versa), empty
  pattern, single-byte pattern, pattern longer than the line, repeated
  pattern bytes (`aaaa` in `aaaaaa`), match at line start and at line
  end, multiple files and stdin in one run (table reuse across files).
- `--selftest` still reports `SELFTEST OK 20/20` (the `st_bmh_probe`
  probe is independent of this change and must stay that way).
- A long-pattern case (`patlen > 255`) to pin that entries are still
  full `songkhya` shifts, guarding against a future byte-table change
  sneaking in untested.
- Benchmark results file per `docs/BENCH.md` §8.3 with the `not run`
  list; no speed wording anywhere beyond what it supports.
