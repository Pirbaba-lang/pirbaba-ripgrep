# Step 2 Parity — `-o` / `--only-matching` (leftmost-longest subset) vs `rg`

> **Status: specification, not a working claim.** As read for this note,
> `src/main.prr` parses `-n -i -F -c -l` (plus long forms) and has no
> `-o`/`--only-matching`; `src/rx_engine.prr` exposes only
> `rx_search(...) -> 1/0`. The target behaviour below is already pinned by
> `tests/cases/34_only_matching.sh` and `tests/cases/59_only_matching_n.sh`.
> Nothing here is verified until those cases and a differential run against
> `rg` pass in CI on the exact commit. Reference behaviour was probed
> against the locally installed `rg` (ripgrep 14.1.0) with `--no-config`;
> re-probe before quoting it against a different `rg` version.

## 1. The naming trap: leftmost-longest is not `rg` semantics

`rg`'s default engine (Rust `regex`) is **leftmost-first**: the match with
the smallest start wins, and among matches at that start, alternation order
and greedy/lazy quantifiers decide the end — as already stated in
`docs/REGEX_SUBSET.md` §3. It is **not** POSIX leftmost-longest.

This matters only once `-o` prints match *spans*. Boolean line matching
hides the difference (`a|ab` matches the line `ab` either way); `-o` exposes
it:

| Pattern | Input | `rg -o` (leftmost-first) | Leftmost-longest would print |
|---|---|---|---|
| `a\|ab` | `ab` | `a` | `ab` |
| `ab\|a` | `ab` | `ab` | `ab` |
| `(a\|ab)+` | `ab` | `a` | `ab` |
| `a+?` | `aaa` | `a`, `a`, `a` | `aaa` |
| `a*?` | `aaa` | ``, ``, ``, `` (empty at 0,1,2,3) | `aaa` |
| `a+` | `aaa` | `aaa` | `aaa` |
| `[0-9]+` | `abc123def45` | `123`, `45` | `123`, `45` |

So the Step 2 subset is defined as: **the patterns for which
leftmost-longest and `rg`'s leftmost-first produce identical spans** —
fixed strings, literals, classes, and greedy quantifiers with no competing
alternative of a different length at the same start (exactly what cases 34
and 59 exercise: `[0-9]+`, `a+`). For patterns outside that subset there
are only two honest options, and the integrator must pick one explicitly:

1. **Implement leftmost-first priority** in the span API (§5) and claim
   `rg` parity for alternation order and lazy quantifiers too; or
2. **Ship leftmost-longest and log the divergence** in `docs/PARITY.md`:
   alternation-order and lazy-quantifier spans differ from `rg`, by design,
   until priority tracking lands.

Silently shipping (2) while calling it parity is the one unacceptable
outcome. Recommendation: (1) eventually, (2) labelled honestly if Step 2
needs `-o` before the Pike VM tracks priority — greedy-only patterns are
the common `-o` use (`[0-9]+`, `\w+`, `a+`).

## 2. Subset scope

In scope for Step 2 `-o`:

- `-o` and `--only-matching`, including combined short forms (`-on`, `-no`)
  and either flag order with `-n` (case 59 checks `-o -n` ≡ `-n -o`).
- Every match on a line, left to right, one output line per match —
  including several matches on the same input line (case 34).
- Composition with the existing Step 1 surface: `-n` (line number repeated
  on every match from that line), `-i` (ASCII fold; the **original** bytes
  are printed, e.g. `-i -o ab` on `Ab aB` prints `Ab`, `aB`, as `rg` does),
  `-F` (literal spans, §5), multiple explicit files (numbering restarts per
  file, case 59), recursion with the existing hidden/binary skipping, and
  stdin.
- Regex patterns from the Step 1 subset (`docs/REGEX_SUBSET.md`), subject
  to the span caveat in §1: greedy constructs are span-exact; alternation
  order and lazy quantifiers are span-exact only under option (1).

Out of scope / `missing` (must not be silently approximated):

- `--column`, `-b`/`--byte-offset` (in `rg`, both report the *match* start
  under `-o`), `--vimgrep`, `--heading`, `--no-filename`/`--with-filename`
  as user flags, colour, `--json` (in `rg`, `-o` has no effect under
  `--json`), `-r`/`--replace` combined with `-o` (`rg` prints the
  replacement per match), context `-A/-B/-C` combined with `-o` (`rg`
  prints whole context lines around the matches), `--max-columns`,
  `-U`/`--multiline` (a match span crossing lines cannot be printed by a
  line-oriented printer), multiple `-e` patterns, `-P`/PCRE2 spans.
- `-v` combined with `-o`: `rg` ignores `-o` there and prints whole
  non-matching lines. Until that is specified and tested here, the
  combination is outside this subset — do not invent a third behaviour.
- `-m`/`--max-count` combined with `-o`: in `rg`, `-m` counts matching
  **lines**, not matches (`-o -m 1` on a line with two matches prints both
  matches, then stops). If `-m` lands in Step 2, it must keep that
  line-counting meaning under `-o`, or the divergence must be logged.

Open decision — `-o -c`: in `rg`, `-c` with `-o` behaves as
`--count-matches`, i.e. it counts match **occurrences**, not matching
lines. This project's `-c` currently counts matching lines. Step 2 must
either adopt the `rg` meaning for the combination (with a test) or declare
`-o -c` unsupported/divergent. It must not quietly keep line-counting.

## 3. Output contract (project form, and where it diverges from `rg`)

Per match, exactly one line on stdout:

```text
path:match            (-o)
path:lineno:match     (-o -n)
```

- The path prefix is **always** printed for file inputs, even a single
  explicit file (cases 34/59). This is a known presentation divergence
  from `rg`, which omits the filename for a single explicit file unless
  `--with-filename` is given (and prints `lineno:match` for `-o -n` on one
  file). It matches this project's existing always-prefix behaviour noted
  in `scripts/rg_diff.sh`; differential tests must pass `--with-filename`
  to the `rg` side, as `rg_diff.sh` already does. For stdin, `rg` prints
  no prefix (or `<stdin>:` with `--with-filename`); this project's stdin
  prefix under `-o` is unspecified by cases 34/59 and must be decided and
  tested, not assumed.
- Order: file order (command-line order for explicit paths, sorted walk
  order in recursion), then line order, then left-to-right within the
  line. Duplicates are kept: `aa` in `aaaa` prints `aa` twice.
- Matches never overlap: after a non-empty match `[start, end)`, the next
  search starts at `end`. `aa` in `aaa` prints once, not twice.
- The matched bytes are printed verbatim, followed by `\n`. The line
  terminator is never part of a match in this line-oriented subset; a
  final line without a trailing newline still yields its matches, each
  terminated with `\n` on output.
- No heading, no colour, no separator lines. Errors go to stderr only.

Exit codes follow the existing contract: `0` if at least one match was
printed (an empty match counts, §4), `1` if no match anywhere (empty
stdout, case 34/59 `no_match`), `2` on error (bad flag, invalid pattern,
unreadable path), with `2` taking precedence while other paths still
print their matches.

## 4. Match iteration, including empty matches

Per input line (line = bytes up to the terminator), the iterator is:

```text
pos = 0
while pos <= len(line):
    find leftmost match [s, e) with s >= pos   (span rule per §1)
    if none: break
    emit line[s..e)
    if e > s: pos = e
    else:     pos = e + 1        # empty match: advance one byte
```

with one `rg` refinement that a naive loop gets wrong: **an empty match
immediately at the end of the previous non-empty match is not emitted.**
Observed `rg -o` behaviour that the implementation must reproduce if
empty-capable patterns are claimed:

| Pattern | Input | `rg -o` output (in order) |
|---|---|---|
| `a*` | `aaa` | `aaa` — no trailing empty |
| `a*` | `baa` | `` (at 0), `aa` |
| `x*` | `bxa` | `` (at 0), `x`, `` (at 3) — no empty at 2 |
| `` (empty) | `abc` | ``, ``, ``, `` (at 0,1,2,3) |
| `a?` | `ba` | `` (at 0), `a` |
| `\b` | `ab cd` | ``, ``, ``, `` (at 0,2,3,5) |
| `^` / `$` | `ab` | one empty match each |

An emitted empty match prints as a line with an empty payload
(`path:` or `path:lineno:`) — `rg`'s help says "non-empty parts", but its
actual output includes these blank-payload lines, and parity follows the
output, not the help text. Cases 34/59 do not cover empty matches; they
need new cases before empty-capable patterns (`a*`, `x?`, `^`, `$`, `\b`,
empty pattern) can be claimed under `-o`. The alternative — rejecting or
skipping empty matches — is a divergence and must be logged as one.

Anchors keep their line meaning under iteration: `^a+` on `aaa aaa`
prints `aaa` once; `a+$` likewise once. `\b` is the ASCII boundary of the
regex subset, so boundaries can fall inside a UTF-8 sequence (§6).

## 5. What the engine must grow

`-o` is the first feature that needs match **spans**; today neither search
path provides both ends:

- **Regex:** `rx_search(prog, text, textlen, icase) -> 1/0` returns as
  soon as a `MATCH` state is in the current list. That early exit is a
  boolean shortcut — it records neither start nor end, and the first
  `MATCH` reached is not in general the leftmost-first (or longest) end.
  Step 2 needs a span API, e.g. `rx_find(prog, text, textlen, from, icase)`
  returning start/end through the program/state buffer: run the Pike VM
  from each candidate start (or track start tags per thread), record the
  match end, and keep simulating while a better (priority, or longer
  under option 2 of §1) match at the same start is still reachable.
  Thread priority order in the epsilon closure is what makes
  leftmost-first possible; if the closure's stack order does not preserve
  split priority, alternation spans will be wrong even though boolean
  results were right — boolean parity never proved span parity.
- **Fixed strings:** `lit_search` already returns the match offset (or
  `-1`), so the `-F` span is `[offset, offset + pat_len)`; iteration
  resumes at `end`, with the empty-pattern case advancing one byte
  (`rg -F -o ''` on `abc` prints four empty matches). `-F -o` is therefore
  the cheap, exact first slice; overlapping occurrences are not reported
  (`-F -o aa` on `aaa` prints `aa` once), matching `rg`.

Performance note: restarting the NFA scan per match is
O(matches × line length) worst-case. That is acceptable for a correctness
step; any optimisation must not change spans, and speed is measured
separately (`docs/BENCH.md`), never traded against span parity.

## 6. Byte orientation and file-shape edges

Inherited from the Step 1 subset, restated because `-o` makes them
visible in the output bytes:

- Spans are **byte** spans. `.` consumes one byte, `\w`/`\d`/`\s` are
  ASCII classes, `-i` folds ASCII only. `rg` defaults to Unicode scalars
  and classes, so on non-ASCII input the printed spans can differ (e.g.
  `.` over a 2-byte UTF-8 character prints one byte here, the whole
  character in `rg`). This is the standing byte-subset divergence, not a
  new `-o` bug; it must stay named in `docs/PARITY.md`.
- Invalid UTF-8 in a match is printed as-is; nothing is transcoded or
  replaced.
- CRLF: whether `\r` is part of the searched line decides spans for
  patterns like `b1\r` or `$` on CRLF input (`rg` without `--crlf`
  matches `b1\r` and prints it). The line-splitting layer's existing
  CRLF rule governs; `-o` must be tested against it explicitly rather
  than inheriting whatever falls out.
- Binary/hidden handling is unchanged: recursion skips them, explicit
  files are searched. `rg` prints a `binary file matches` notice for an
  explicit binary file under `-o` too; this project's notice behaviour
  (or absence of it) is the pre-existing subset gap, not new `-o` scope.

## 7. Parity summary

| Behaviour | `rg` | Step 2 subset | Status |
|---|---|---|---|
| `-o`/`--only-matching`, combined `-on` | yes | yes | target (cases 34/59), unverified |
| Multiple matches per line, left-to-right, non-overlapping | yes | yes | target (case 34) |
| Greedy span (`a+`, `[0-9]+`) | longest at leftmost start | same | `subset` — the leftmost-longest core |
| Alternation-order span (`a\|ab`) | leftmost-first: `a` | `ab` if longest-only | `divergent` unless priority tracking (§1) |
| Lazy span (`a+?`) | shortest: `a`,`a`,`a` | `aaa` if longest-only | `divergent` unless priority tracking (§1) |
| `-o -n` | `lineno:match` (one file) | `path:lineno:match` | presentation divergence, known |
| `-o -i` | prints original case | same (ASCII fold) | `subset` |
| `-o -F` | literal spans | same, via `lit_search` offset | `subset`, cheapest slice |
| Empty matches + advance rule | emitted, §4 table | specified, untested | needs new cases |
| `-o -c` | counts occurrences | undecided | open decision (§2) |
| `-o -v`, `-o -m`, context, replace, column/byte-offset, JSON | various | — | `missing` / out of subset |
| Unicode spans | scalar-aware | byte spans | standing divergence |

## 8. Verification required before any parity claim

1. Cases 34 and 59 pass in CI (exact stdout + exit code): multiple
   matches per line, greedy `[0-9]+`/`a+`, `-n` repetition and flag
   order, two-digit line numbers, multiple files with numbering restart,
   no-match exit 1.
2. New golden cases for the untested rows above: empty matches (§4 table),
   `-F -o` (including overlap and empty pattern), `-i -o` original-case
   output, `^`/`$`/`\b` spans, stdin form, CRLF spans, and — depending on
   the §1 decision — alternation/lazy spans asserting either `rg` output
   or the logged divergence.
3. Differential cases in `scripts/rg_diff.sh` style (`--no-config
   --color=never --no-heading --with-filename --sort path --no-ignore`
   on the `rg` side), with two adjustments: `-o` is currently listed as
   deliberately excluded there and must be moved into the run list, and
   `-o` output must be compared **unsorted** — sorting would hide
   left-to-right order bugs, which are the whole point of `-o`.
4. `docs/PARITY.md` and `docs/CLI.md` updated in the same change that
   lands the flag: `-o` moves out of the "missing" lists, with the §1/§7
   divergences carried over verbatim until they are actually closed.

Until 1–3 are green in CI, the correct status line is: "`-o`
leftmost-longest subset specified and test-pinned; implementation and
`rg` span parity unverified."
