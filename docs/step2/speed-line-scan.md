# Step 2 speed — single-pass line scan

Status: **design only.** Nothing in this document is implemented or
measured yet. No speed claim may be quoted from it. A claim exists only
after the change lands, the correctness gate in §9 passes in CI, and a
bench run under `docs/BENCH.md` produces a median/median ratio.

Scope: remove the repeated per-line rescans in the search loop so each
input byte is examined by line-splitting logic **once**, and the matcher
— not the line splitter — decides how much of the buffer it touches.
This is one slice of Step 2 speed work; it does not by itself make
pirbaba-ripgrep fast, and §10 says plainly where the remaining cost sits.

## 1. What "single-pass" means here

Precisely, for one file buffer already in memory (`read_all` in
`src/main.prr` is unchanged by this design):

1. Line boundaries are discovered in one forward sweep. No byte is
   rescanned to find where a line ends after it was already scanned to
   find where the line starts or how long it is.
2. The matcher runs over the buffer (literal) or over each line exactly
   once (regex, Phase B2a), never over a line that the splitter then
   re-walks.
3. Extracting a matched line's bounds may touch that line's bytes once
   more (backward to line start, forward to line end) — matched lines
   only, so the cost is proportional to output, not input.
4. Output copying matched lines to stdout is unavoidable and is not
   counted as a scan pass. Output syscall/alloc overhead is a separate
   slice (§8), not this one.

Non-goals: mmap, parallel walk/search, streaming reads, SIMD, a
required-literal prefilter in front of the NFA, and any new flag. Each
is its own slice with its own measurement. This design must not
foreclose them (§7.4), and must not smuggle them in.

## 2. Current cost, audited from the Step 1 code

`search_buf` (`src/main.prr`) loops per line:

```
llen = line_len_at(buf, len, pos)     // scan 1: walk to '\n'
line_match(g, buf + pos, llen)        // scan 2: matcher over the line
pos  = line_next_pos(buf, len, pos)   // scan 3: walk to '\n' again
```

Per line of length L that is **2L bytes of pure line-splitting** plus
the matcher, before any output. The splitter helpers in `src/line.prr`
are byte-at-a-time loops through `line_byte` → `poro8`, so each of
those bytes is a function call in the current code shape.

Worse, the literal path pays a fixed per-line tax that dwarfs short
lines: `lit_search` (`src/literal.prr`) calls `lit_build_table` on
**every** call — `boraddo(2048)`, 256 `lit_skip_set` writes, then
`mukto` — and `line_match` calls it once per line. On a file of
~20-byte lines, building and freeing a 256-entry table per line is
more work than searching the line. `docs/ARCHITECTURE.md` already names
hoisting this table as "the obvious first performance step"; this
design does it as part of the scan rework, not as an afterthought.
Inside the search, `lit_match_at` also re-folds the pattern byte
(`lit_fold(lit_byte(pat, i), icase)`) at every comparison, although the
folded pattern never changes during a run.

The regex path pays per line too: `rx_search` (`src/rx_engine.prr`)
re-stores text pointer/length/icase into the program buffer and
re-seeds the Pike VM per line, then at every position runs `rx_add`
epsilon closure for the start state. That per-position closure is the
dominant regex cost and single-pass line scanning does **not** remove
it (§10). What this design removes for regex is only the two splitter
rescans around it.

Smaller per-line taxes in the loop, worth removing while the loop is
open because they are free to remove and each is a division:

- `flag_ache(g, bit)` computes `g_get(g, 0) / bit % 2`, and `g_get`
  itself computes `off / 8`. `search_buf` calls it up to four times
  per line (bits 8, 16, 1) and `line_match` twice more (bits 4, 2).
  Flags never change during a search; decode once.
- `g_get(g, 8/16/24)` re-reads pattern pointer/length/program per
  line. Cache in locals (or in the scan state, §5) once per buffer.

Bounded pre-pass, kept as is: `bin_is_binary` scans at most the first
8192 bytes for NUL before a recursively-found file is searched. It
cannot be fused into the search pass naively — a match in the first
bytes must not be emitted before a NUL later in the 8192-byte window
decides the file is binary and skipped. 8192 bytes is a fixed bound,
not proportional to file size; leave it. (For very small files it is
one extra pass over the whole file; if small-tree bench numbers ever
show it mattering, the fix is buffering output until the window is
decided, which is a different design.)

## 3. Semantics that must not move

This is a speed slice. Observable behaviour is frozen; any parity fix
belongs to its own slice and must not ride along silently.

- **Line definition:** lines end at `\n` (10). One trailing `\r` (13)
  before the `\n` — or at end of buffer — is excluded from the line
  length, so CRLF and LF files report the same line. A final line with
  no `\n` runs to end of buffer. A trailing `\n` does not create a
  phantom empty final line. Empty file: no lines. Empty line (`\n\n`):
  a real line of length 0.
- **Matching is per line.** A match never spans lines, whatever the
  pattern: literal needle containing `\n`, regex `\n` escape (byte 10,
  see `rx_escape_char`), a class that includes `\n` such as `[\s]` or
  `[^a]`, `.` (already excludes `\n` in `rx_state_matches`). §6 and §7
  each state how confinement is enforced in the new shape.
- **Anchors:** `^`/`$` mean line start/end, including `$` before
  `\r\n` and at end of buffer with no newline (`rx_at_bol` /
  `rx_at_eol` semantics today). Word-boundary assertions see the same
  neighbouring bytes as today.
- **Count is matching lines, not matches.** Multiple hits on one line
  count once and print once. This is what licenses resuming the
  literal search at the next line after a hit (§6).
- **Empty pattern** matches every line (literal: `lit_search` returns
  0 for `patlen <= 0`; regex: empty program matches at position 0).
  Empty lines included.
- **Output shape and order:** `path:` prefix exactly when today
  (`ppath != 0`), `lineno:` exactly when `-n`, line bytes without the
  `\r` of CRLF, then `\n`. `-c` and `-l` print after the scan exactly
  as today, including today's quirks (e.g. `-c` prints nothing when
  the count is 0; `-l` on stdin prints nothing). Quirks are parity
  items, not speed items; do not "fix" them here.
- **Exit codes** 0/1/2 and the matched/error state in `G` unchanged.
- **Bytes, not text:** NUL bytes in an explicitly named file, invalid
  UTF-8, and long lines are searched byte-wise as today.

## 4. Phase A — fused line iterator (land first, alone)

Smallest true change; removes scan 3 and is independently landable and
revertible. One scan returns both facts the loop needs:

```
// line.prr -- scan the line at pos once.
// out (state buffer, word offsets): 0 = llen (excl '\n', excl one
// trailing '\r'), 8 = next_pos (just past '\n', or len at EOF).
// Returns 1 if a line exists at pos, 0 if pos >= len (or buf null).
onirapod kaj line_scan_at(buf, len, pos, out) -> songkhya
```

Four arguments, few locals — inside the P8/P9 limits in
`docs/ARCHITECTURE.md` (≤6 args, well under ~40 locals, flat buffers).
`search_buf` becomes:

```
jotokkhon pos < len {
  line_scan_at(buf, len, pos, out)
  llen = g_get(out, 0); next = g_get(out, 8)
  ... match buf+pos, llen; emit/count as today ...
  pos = next; lineno = lineno + 1
}
```

`line_len_at` / `line_next_pos` stay until no caller remains, then are
deleted in the same slice if `search_buf` was the only caller (it is,
per grep of `src/`), so no dead second implementation survives to
drift. Expected effect, stated as a hypothesis to measure, not a
result: removes one of three passes; on regex workloads, where the
Pike VM dominates, the gain may be within noise. That is fine — Phase
A is the correctness-pinned foundation for Phase B, and its bench
number is reported either way (§9).

While the loop is open, decode flags and cache pattern/program/icase
once before the loop (§2). No behaviour change; do not bundle anything
else into Phase A.

## 5. Scan state

Phase B needs more state than fits comfortably in locals under the P9
rule, so it lives in one flat `boraddo` buffer passed explicitly, like
every other structure in this codebase. Proposed word offsets — the
integrator must allocate these against whatever other Step 2 slices
have claimed in `G`; do not hard-code a collision:

| Offset | Field | Meaning |
|---|---|---|
| 0 | `buf` | file buffer address |
| 8 | `len` | file buffer length |
| 16 | `pos` | search cursor (byte offset) |
| 24 | `lineno` | line number of the line containing `pos`, when tracked |
| 32 | `count` | matching lines so far |
| 40 | `flags` | decoded flag bits (no per-line division) |
| 48 | `pat_ptr` / `prog` | literal pattern or NFA program |
| 56 | `pat_len` | literal pattern length |
| 64 | `icase` | 0/1 |
| 72 | `lit_table` | BMH skip table, built once per run (0 if unused) |
| 80 | `ppath` | path pointer for prefix (0 = stdin) |
| 88 | `plen` | path length |

The BMH table is built **once per run**, not once per file and never
once per line: pattern and icase are fixed after argument parsing. It
is freed once at exit (or deliberately not freed — process exit
reclaims it; either way, say which in code). If `boraddo` for the table
fails, fall back to `lit_naive` exactly as today.

## 6. Phase B1 — literal search over the whole buffer

With the table hoisted, per-line literal search is still the wrong
shape: BMH's whole value is skipping bytes, and restarting it at every
line start throws the skip away and re-examines line prefixes. Search
the buffer once, candidate-driven:

```
pos = 0
jotokkhon pos < len {
  hit = lit_search_table(buf+pos, len-pos, pat, patlen, icase, table)
  jodi hit < 0 { done }
  hit = pos + hit
  line_start = scan back from hit to previous '\n' (or 0), +1
  line_end   = scan forward from hit to next '\n' (or len)
  llen       = line_end - line_start, minus one trailing '\r'
  emit/count line at line_start with llen
  pos = line_end + 1        // one count/print per line; skip rest
}
```

Properties and the reasoning behind each choice:

- **Confinement:** if the pattern contains no `\n` byte, a hit cannot
  span lines, so no per-hit check is needed. Precompute
  `pat_has_newline` once at startup; if set, fall back to the Phase A
  per-line loop (where such a needle simply never matches, as today).
  Same fallback for `patlen == 0` (matches every line — iterate lines
  with the fused iterator and emit/count each) .
- **Matched-line extraction** scans backward/forward from the hit.
  Cost is bounded by matched-line length and paid only on matches —
  proportional to output. Backward scan is byte-at-a-time; on
  pathologically long matched lines it is one extra pass over that
  line, still output-proportional.
- **Line numbers (`-n`) are the one place a second pass can creep
  back.** BMH skips bytes without looking at them, so newlines inside
  a skipped span are uncounted. Two honest options:
  - Without `-n`: never count newlines. Pure BMH + extraction. This
    is the fastest shape and the common case.
  - With `-n`: maintain `counted_upto` + `lineno`; before emitting a
    hit, count `\n` bytes from `counted_upto` to `line_start` in one
    forward sweep and advance `counted_upto`. Across the whole file
    each byte is counted once — still single-pass in total, but it is
    a byte-at-a-time pass over bytes BMH skipped, so `-n` literal
    search will measure slower than without. Report both workloads;
    do not average them.
  A word-at-a-time (SWAR) newline counter would close that gap, but
  Pirbaba today has no relied-upon bitwise operators — `st_bitops.prr`
  deliberately emulates them with arithmetic, and `poro64` takes a
  word index, not a byte offset, with unaligned/overflow semantics
  unproven. SWAR is a language-probe item for the Pirbaba problems log
  (§11), not something to assume in Step 2.
- **`-l` early exit:** today `search_buf` scans the whole file even
  under `-l`. Under this design, `-l` stops at the first matching
  line (binary check already done, buffer already read; nothing
  observable changes). Same for any future `--max-count`. `-c` cannot
  early-exit. State this in the commit; it is a behaviour-preserving
  shortcut, and dense-match `-l` bench numbers must say so.
- **Pre-folded pattern:** build a folded copy of the pattern once
  (when `icase`), so `lit_match_at` folds only text bytes. Table
  construction already folds pattern bytes; keep both folds ASCII-only
  exactly as `lit_fold` today.
- **`patlen == 1`:** BMH degenerates to shift-1 probing. A direct
  single-byte scan for the needle byte, fused with the cursor logic
  above, is simpler and no slower; whether it is measurably faster is
  a bench question, not an assumption. Implement only if the
  1-byte-needle workload is added to the bench set.

`lit_search_table(text, textlen, pat, patlen, icase, table)` is six
arguments — at the P9 limit, acceptable; if a seventh is ever needed,
pass the scan state instead of growing the signature.

## 7. Phase B2 — regex

### 7.1 B2a (Step 2): per-line Pike VM, fused iterator

Keep `rx_search` per line, on top of Phase A. Hoist what is hoisted
for literal: flags, program, icase decoded once. Inside `rx_search`,
the per-line re-store of text/icase into the program buffer stays
(it is O(1)); the per-position start-state closure stays (removing it
is the prefilter's job, a separate slice). Honest expectation: B2a
removes splitter overhead only. If regex bench ratios barely move,
that is the true result and it points at the prefilter as the next
regex slice — report it that way, do not inflate.

One B2a micro-win is safe: `rx_search` already returns at first match
within the line; nothing after a match on that line is examined. That
property must be preserved by any rewrite.

### 7.2 B2b (only behind differential tests): whole-buffer Pike VM

Feed the buffer to the simulator once, line-aware:

- Seed the start state at every position within a line (unanchored
  search, as today), reset per-line match state at each `\n`.
- Forbid any consuming state (literal char, `.`, class) from consuming
  byte 10. This is the confinement rule: it makes `\n` escapes and
  `[\s]`/`[^a]` unable to cross lines, matching today's per-line
  slice. `.` already excludes 10; the check must be added for char
  and class states in `rx_state_matches` or at the consume site.
- `^`/`$`/`\b` assertions already evaluate against neighbours in the
  stored text (`rx_at_bol` checks the previous byte, `rx_at_eol`
  checks `\n`/`\r\n`/EOF, `rx_at_wb` checks both sides), so they work
  unchanged **if** the stored text is the whole buffer and positions
  are buffer offsets. The subtle cases are `$` before `\r\n` (line
  length excludes `\r`, but the `\r` is still in the buffer) and
  empty-match-at-EOL: at each `\n` (and at EOF) the closure must be
  evaluated at the line-end position before resetting, or patterns
  like `a*$` and `^$` on empty lines break.
- Once a line is known to match and the mode needs no match span,
  skip the simulator to the next `\n` (fused scan) instead of stepping
  the VM over the rest of the line. Dense-match regex wins here;
  sparse/no-match regex does not.

B2b is a semantic-risk change to the engine's core loop for a gain
that is workload-dependent. It lands only if B2a numbers show splitter
+ reset overhead is a real fraction, and only with the differential
tests of §9.2. Otherwise it stays a documented option. Deciding that
from measurement, not enthusiasm, is the point of writing it down now.

### 7.3 What neither B2a nor B2b fixes

Per-position epsilon closure in `rx_add`, `rx_pow2` recomputation in
`rx_bm_test` (a loop per class test!), and division-based bit tests
are engine-internal costs. They are named here so nobody attributes
their cost to the line scan, and so the regex speed story is not
oversold. Fixing them is engine work, separately measured.

### 7.4 Compatibility with other Step 2 features

Invert (`-v`), context (`-A/-B/-C`), and only-matching (`-o`) are
other slices; this design must leave them implementable:

- The cursor/line-boundary state (§5) is exactly what `-v` needs
  (emit lines between hits) and what context needs (remember recent
  line bounds). Candidate-driven literal search must therefore keep
  `pos`/`lineno` accurate even when it skips — §6 already does.
- `-o` needs match spans. Today's `line_match` is boolean; B1 knows
  the hit offset, B2 does not track span. Do not invent span tracking
  here; note that `-o` on the regex path will need VM changes, and
  that the early-exit/skip-to-next-line shortcuts in §6/§7.2 are
  valid only while no span or per-match output is required. Gate
  those shortcuts on mode flags so `-o` can disable them later
  without restructuring.

## 8. Adjacent costs, explicitly out of scope

Named so bench deltas are attributed correctly, not fixed here:

- **Output:** each emitted line costs up to five `bahir_*` calls;
  `bahir_akkhor` and `bahir_songkhya` each `boraddo`+`mukto` per call
  (`src/iobuf.prr`). On dense-match workloads this may dominate
  everything in this document. It deserves its own slice (buffered
  output, no per-char alloc) with its own before/after.
- **Reading:** `read_all` grows by doubling with a byte-at-a-time copy
  of everything read so far. For large files that is O(n) extra copied
  bytes with a large constant. Separate slice (size hint from stat,
  wider copy).
- **Walking/sorting:** `paths_sort` is bubble sort with byte-wise
  `path_cmp`; on large trees it can dominate small-file search.
  Separate slice.

If a bench workload is dominated by one of these, the honest report
says so instead of crediting or blaming the line scan.

## 9. Verification and measurement gate

### 9.1 Correctness (CI is the judge; no local-build claims)

- All existing `tests/cases/*.sh` pass unchanged. The cases that pin
  this design's semantics specifically: `03_line_numbers`,
  `06_count`, `07_files_with_matches`, `23_stdin`, `28_crlf`,
  `29_no_trailing_newline`, `30_unicode_literal`, `53_long_line`,
  `54_invalid_utf8`, `60_huge_file`, plus the regex anchor cases
  `13/14` and empty-pattern `51_empty_pattern`.
- New cases, added with the slice that needs them:
  - needle with embedded `\n` under `-F` (fallback path, no match);
  - regex `[\s]`, `[^a]`, `\n` against multi-line input (confinement);
  - `^$` on empty lines, `a*$` with CRLF, `$` on final line without
    newline (B2b only);
  - multiple hits on one line under `-c` (counts once) and `-n`
    (line number correct after a long skipped span — the §6 counting
    sweep);
  - hit on the very first and very last line; hit in a line longer
    than the file's other lines combined (backward extraction);
  - `-l` with first-line match in a large file (early exit, same
    output/exit as before);
  - 1-byte and empty patterns, `-i` literal with mixed-case needle.
- `scripts/rg_diff.sh` differential run against reference `rg` on the
  corpus, same subset as Step 1, output identical or difference
  explained in writing next to the result.

### 9.2 Differential fuzz (required for B2b, recommended for B1)

Generate deterministic pseudo-random buffers (seeded, generator in
repo, corpora not committed — per `docs/BENCH.md` §3) mixing short /
long / empty lines, CRLF, no trailing newline, NUL and high bytes;
run old-shape vs new-shape search over a fixed pattern set (literal,
`-i`, anchored, class, alternation, empty) and diff stdout + exit
code byte-for-byte. Any diff is a bug in the new shape until proven
otherwise. Keep the seed and pattern set in the results note so the
run is reproducible.

### 9.3 Bench

Per `docs/BENCH.md`: correctness gate before timing, warmup, ≥10 timed
runs, interleaved, median/median ratio, direction in words, every
workload reported including regressions. Minimum workload set for this
slice, chosen so each phase has a workload that can prove or refute it:

| Workload | Proves/refutes |
|---|---|
| literal sparse, one big file | B1 skip + hoisted table |
| literal absent, one big file | B1 pure scan |
| literal sparse, many short lines | per-line table tax removal |
| literal sparse + `-n` | §6 newline-counting cost, honestly |
| literal dense | extraction + output bound (§8) |
| regex sparse / absent | B2a splitter removal; prefilter need |
| regex dense | match early-exit / B2b skip |
| `-l` dense, large file | early exit (labelled as such) |
| `-c` sparse | scan without output cost |

Before/after must be the same corpus, seed, machine, and flags, with
the pre-change binary built from the pre-change commit. A ratio
without its workload row is not a result.

## 10. Expected effect, stated honestly

- **Literal, sparse/absent:** this is where the design should win
  most — table tax gone, BMH skipping across the whole buffer instead
  of restarting per line, splitter passes gone. How much is a
  measurement, not a number this document will invent.
- **Literal, dense / output-heavy:** bounded by output cost (§8);
  expect little until the output slice lands.
- **Regex:** bounded by Pike VM per-position closure (§7.3). Expect
  splitter removal to be a minor fraction; the required-literal
  prefilter is the regex speed slice, and this design's cursor state
  is shaped to receive it (prefilter produces candidate lines, VM
  confirms).
- **Small files / small trees:** startup, walking, sorting, and the
  binary pre-pass dominate; line-scan changes may be invisible. Say
  so if the numbers say so.

No phase is "done" when written. Each phase is done when its CI
verdict is green on the exact commit and its bench rows are reported,
pass or fail, next to the pre-change rows.

## 11. Pirbaba problems to log from this slice

Per `docs/PROBLEMS_PROTOCOL.md`, if implementation hits these, log with
minimal repro and send to the Pirbaba creator chat; do not work around
silently:

- No `memchr`-equivalent in std (byte search / newline scan is
  hand-rolled `poro8` loops everywhere: `line.prr`, `binary.prr`,
  `arg_len`).
- No relied-upon bitwise operators / unsigned word semantics, blocking
  SWAR newline counting and word-at-a-time scanning (§6); `poro64`
  word-index addressing makes unaligned word reads awkward to express.
- No bulk copy (`memcpy`-equivalent) for buffer growth in `read_all`
  (§8).

## 12. Implementation order

1. **Phase A** fused iterator + flag/pattern caching. CI + bench rows.
2. **B1** hoisted table, whole-buffer literal search, `-n` counting
   sweep, `-l` early exit, fallbacks for empty/`\n` needle. CI +
   bench rows, differential fuzz.
3. **B2a** regex on Phase A shape (mostly falls out of Phase A).
   CI + bench rows; report the honest fraction.
4. **B2b** only if step 3's numbers justify it, behind §9.2.
5. Log §11 problems as they are actually hit, with agent-count
   recommendation per protocol.

Each step is one consolidated push, verified by CI, reported with its
bench rows before the next step starts. If a step regresses a
workload, that row is reported with the same prominence as the wins.
