# Step 3 — Sorting, File Listing, and Match-Position Output

Status: **specification only. Not implemented, not verified.** Written is
never counted as working; this slice is done only when CI is green on the
exact commit that implements it, including the acceptance tests in §10.

Scope of this document: `--sort` / `--sortr` (all kinds), `--files`,
`--column`, `-b` / `--byte-offset`, `--count-matches`,
`--files-without-match`, `--vimgrep`, and `--heading` / `--no-heading`
semantics — plus exactly where the current subset diverges from upstream
ripgrep. Colour, `--json`, `--stats`, `--include-zero`, `-H`/`-I` beyond
what heading needs, and `--null` are named only where they interact; they
are not specified here.

Upstream behaviour below was probed against ripgrep 14.1.0
(`rg --no-config --color=never`, non-tty stdout) on 2026-12-20. Fixture
used throughout: `a.txt` = `foo foo\nbar\nxfoo\n`, `b.txt` = `none\n`,
`sub/c.txt` = `foo\n`.

## 1. Where we stand

Every flag in this document is currently **`missing`**
(`docs/PARITY.md`): `parse_args` in `src/main.prr` does not recognise
`--sort`, `--sortr`, `--files`, `--column`, `--count-matches`,
`--files-without-match`, `--vimgrep`, `--heading`, `--no-heading`, or the
short flag `-b`, so each is a usage error — stderr diagnostic, exit `2`,
empty stdout. That is the honest failure mode and must be preserved for
any form this slice does not land (see §9).

Two pieces of existing machinery shape the implementation:

- **Output is already deterministic.** `run_search` collects every path
  (explicit files and walked files alike) into one table and
  `paths_qsort`s the whole table by full-path byte order before
  searching. Upstream's default is the opposite: parallel, unordered.
  We keep determinism (divergence D1, §9) — it is what makes
  `scripts/rg_diff.sh` differential testing possible at all.
- **Match spans already exist.** `-o` (Step 2) tracks match start/end
  per line, which is exactly what `--column`, `-b` under `-o`, and
  `--vimgrep` need. Column/byte-offset are formatting, not new matching.
- **Stat is raw.** Pirbaba std has no stat API (problem R5/R12 in
  `docs/PIRBABA_PROBLEMS.md`); `stat_full` already issues the raw
  `stat`/`lstat` syscall and parses dev/ino/mode out of the x86_64
  `struct stat`. The same buffer carries atime/mtime (words at byte
  offsets 72/88, with nanoseconds at 80/96), so `modified`/`accessed`
  need no new syscall. `created` (birth time) is **not** in
  `struct stat` — it needs `statx` (syscall 332, `STATX_BTIME`), which
  nothing in the tree issues yet (divergence D6, §9).

## 2. `--sort` / `--sortr`

### 2.1 Syntax and kinds

```
--sort KIND    --sort=KIND     ascending
--sortr KIND   --sortr=KIND    descending
```

| Kind | Order key |
|---|---|
| `none` | No sorting (upstream default). Fastest; may be parallel upstream. |
| `path` | File path, sorted **per directory during traversal** (see §2.2). |
| `modified` | Last modification time (mtime), oldest first ascending. |
| `accessed` | Last access time (atime), oldest first ascending. |
| `created` | Creation/birth time (btime), oldest first ascending. |

Rules, all probed:

- An unrecognised kind is a usage error before any searching:
  `rg --sort bogus foo a.txt` → `error parsing flag --sort: choice
  'bogus' is unrecognized` on stderr, exit `2`, empty stdout. Kinds are
  case-sensitive; `--sort` with no value is likewise exit `2`.
- `--sort` and `--sortr` override each other; **the last one on the
  command line wins**, kind and direction together:
  `--sort path --sortr modified` sorts by mtime descending;
  `--sortr modified --sort path` sorts by path ascending. Repeating the
  same flag is harmless, last value wins.
- `--sort-files` is a deprecated upstream alias for `--sort=path` that
  overrides both. Out of subset scope: it stays a usage error here
  (divergence D7) rather than a silent alias.
- Sorting forces single-threaded upstream. We are always
  single-threaded, so this costs nothing and changes nothing.
- If the chosen time kind is unavailable on the filesystem (upstream's
  example: no birth time on ext4), upstream detects it, prints an
  error, and exits `2` **without searching**. We must do the same for
  `created` when `statx` reports no btime — never fall back to another
  kind silently, never sort by a fabricated zero for every file.
- Sorting applies to every output mode that emits per-file results:
  normal search, `-l`, `--files-without-match`, `-c`,
  `--count-matches`, `--files`, `--vimgrep`, heading groups. Within a
  file, lines/matches always stay in file order; sort never reorders
  inside a file.

### 2.2 What the order actually is

This is where naive implementations go wrong. Probed:

- **`path` sorts directory entries during traversal, not whole path
  strings.** Given `a/b` and `a+`, `--sort path --files .` prints
  `./a/b` **before** `./a+`, even though byte order of the full strings
  puts `a+` (`+` = 0x2B) before `a/b` (`/` = 0x2F). The comparison is
  component-wise: entry `a` (a directory, descended into) sorts before
  entry `a+`. `--sortr path` is the exact reverse traversal:
  `./y.txt, ./x.txt, ./empty.txt, ./bin.dat, ./a+, ./a/b`.
- **Explicitly named files are not reordered by `--sort path`.**
  `rg --sort path --files b.txt a.txt` prints `b.txt` then `a.txt` —
  command-line order of the roots is preserved; sorting happens inside
  each traversed directory. The same holds for search output.
- **Time kinds do reorder explicit files.** With `a.txt` older than
  `b.txt` older than `sub/c.txt`:
  `--sort modified --files a.txt b.txt sub/c.txt` prints in mtime order,
  and `--sortr modified` prints the exact reverse, regardless of the
  order named. Time sorting is a global sort of the collected file set.
- **`--sort none` is a true no-op** (explicit order kept), but
  **`--sortr none` reverses** the explicit order (probed:
  `--sortr none --files y.txt x.txt` prints `x.txt, y.txt`). Descending
  "no key" still flips traversal order upstream. Match it; do not
  special-case it away.
- Ties (equal mtime/atime/btime): upstream gives no documented
  tie-break. Our subset must pick a deterministic one — path byte order
  as secondary key, reversed together with the primary under
  `--sortr` — and name it as a divergence risk (D5): differential tests
  must use distinct timestamps, never assert upstream tie order.
- Stdin (`-` or implicit) has no path/time key. Upstream accepts
  `--sort path` with stdin input and simply searches it. In a mixed
  invocation stdin keeps its command-line position among the roots for
  `path`/`none`; for time kinds it has no timestamp and must not be
  dropped or crash the sort (keep it in root position; D5).

### 2.3 Subset implementation shape

- `path` ascending is *almost* what we already do — but not quite:
  today's `paths_qsort` compares full path strings, so it orders
  `./a+` before `./a/b` (wrong vs upstream) and it also reorders
  explicit roots (wrong vs upstream). Landing `--sort path` honestly
  means component-wise comparison and root-order preservation, not
  just accepting the flag (D2).
- `--sortr path` = reverse component-wise traversal order.
- Time kinds = collect-then-sort the file table by
  (timestamp, path) using the existing raw-stat buffer for
  mtime/atime; `created` needs the new `statx` route or the honest
  exit-`2` error of §2.1 (D6).
- `--sort none` / no sort flag: keep today's deterministic path order
  (D1). We do **not** emulate upstream's nondeterminism.

## 3. `--files`

`rg --files [PATH ...]` prints each file that *would be searched*,
without searching. There is no pattern: every positional argument is a
path, so `rg --files foo` looks for a file literally named `foo` and
exits `2` if it does not exist.

Semantics, probed:

- The file set is exactly the search file set: recursion, `.gitignore`/
  `.ignore`, hidden skipping, and `-g` globs all apply identically.
  In the fixture (with `.gitignore` containing `foo` and a `.hid` file
  present), `--files` lists `sub/c.txt, a.txt, b.txt` (order
  unspecified without `--sort`); `--files --hidden` additionally lists
  `.hid` and `.gitignore`. Binary files **are** listed — listing is
  about selection, not content; binary detection happens at search
  time, not walk time.
- Explicitly named files are listed as named, even if hidden or
  ignored (`--files .hid` prints `.hid`). Explicit directories are
  expanded; roots keep command-line order under `--sort path`/`none`
  (§2.2), and paths print as constructed from the root argument
  (`--files sub/..` prints `sub/../a.txt` etc. — no normalisation).
- No paths: lists from `.` recursively, like a search with no path on
  a tty. (Piped stdin does not turn `--files` into a stdin search;
  `--files -` explicitly lists `<stdin>` and exits `0`.)
- Exit codes reuse the search formula with "matched" = "listed at
  least one file": `0` if ≥1 file listed, `1` if the set is empty
  (e.g. an empty directory), `2` on error (missing path), with `2`
  taking precedence and other roots still listed.
- `--files` is a mode, and search-mode flags override it: probed
  `--files -l x.txt` and `--files -c x.txt` behave as searches with
  pattern `x.txt` (reading stdin when no path follows), not as
  listings. `--type-list` is the one mode `--files` overrides upstream;
  we have no `--type-list`, so nothing to override.
- `-q` with `--files` stops after the first listed file. `-q` itself
  is out of this slice's scope; if it is still missing when `--files`
  lands, `--files -q` stays a usage error, not a partial behaviour.
- Interaction with sort is §2: `--files --sort path` is the canonical
  deterministic file-set dump and the form differential tests should
  use.

Subset note: our walker already computes exactly this set before
searching, so `--files` is "print the collected table, skip
`search_buf`". The one trap is stdin: today `-` is searched immediately
in argument order, out of band from the sorted table (D3). For
`--files -` it must print `<stdin>` in root position instead of reading
anything.

## 4. `--column` and `-b` / `--byte-offset`

Both add a numeric field per output line. Field order is always:

```
[path:] [line:] [column:] [byte-offset:] content
```

with `:` separators on match lines and `-` separators on context lines
(§4.3). Each field appears only if its flag (or an implying flag) is on.

### 4.1 `--column`

- 1-based **byte** column of the **first match on the line**. Unicode
  is not accounted for: in `éfoo` (é = 2 bytes) `foo` starts at column
  `3`. This matches our byte-oriented engine exactly — no divergence.
- Implies `-n`/`--line-number`: `--column foo a.txt` prints
  `1:1:foo foo` and `3:2:xfoo` (line:column:content), never a bare
  column. There is no `--no-column` upstream; `--column` is sticky
  once given.
- Only the first match per line gets a column in normal mode, however
  many matches the line contains. Under `-o`, every emitted match gets
  its own column: `-o --column foo a.txt` prints `1:1:foo`,
  `1:5:foo`, `3:2:foo`.
- Under `-v` there is no match to point at: `--column -v foo a.txt`
  prints `2:bar` — line number only, no column field. The flag is
  accepted, not an error.
- Path prefix rules are unchanged: single explicit file or stdin → no
  path; multiple sources or a directory → `path:line:column:content`.

### 4.2 `-b` / `--byte-offset`

- 0-based byte offset **of the start of the line** within its file:
  `-b foo a.txt` prints `0:foo foo` and `12:xfoo` (the match in
  `xfoo` is at byte 13; the line starts at 12). Offsets count raw
  bytes including line terminators of preceding lines; CRLF files
  count both bytes.
- `-b` does **not** imply `-n`. Combined, order is line, column,
  offset: `-n -b --column foo a.txt` → `1:1:0:foo foo`,
  `3:2:12:xfoo`.
- Under `-o`, the offset is of the **matched text itself**, not the
  line: `-o --column -b foo a.txt` → `1:1:0:foo`, `1:5:4:foo`,
  `3:2:13:foo`.
- Under `-v`, offset is the selected (non-matching) line's start:
  `-b -v foo a.txt` → `8:bar`.
- Stdin offsets are from the start of the stream. A final line without
  trailing newline still gets its true offset.
- Short-flag bundling applies: `-nb`, `-bn` are the same. `-b` takes
  no value; `-bfoo` is `-b` plus unknown shorts `f`,`o`,`o` → usage
  error exit `2`, not a pattern.

### 4.3 With context (`-A`/`-B`/`-C`)

Context lines carry line number and byte offset but **no column**
(there is no match on them), and use `-` as the field separator:
`-A1 --column -b foo a.txt` prints

```
1:1:0:foo foo
2-8-bar
3:2:12:xfoo
```

Group separators (`--` between disjoint groups in one file) are
unchanged. `--column`/`-b` have no effect in `-c`, `--count-matches`,
`-l`, or `--files-without-match` modes — accepted, ignored, never an
error.

## 5. `--count-matches`

Suppresses normal output; prints, per file, the number of **individual
matches**, not matching lines: `--count-matches foo a.txt` prints `3`
(two on line 1, one on line 3) where `-c` prints `2`.

- Format mirrors `-c`: bare count for a single explicit file or stdin,
  `path:count` otherwise. Stdin: `printf 'foo foo\n' | rg
  --count-matches foo` → `2`.
- **Zero-count files print nothing** and do not make the exit code `0`:
  `--count-matches foo b.txt` prints nothing, exits `1`;
  `--count-matches foo a.txt b.txt` prints only `a.txt:3`. (Upstream
  `--include-zero` exists to change this; out of scope, D7. Note this
  also exposes an existing `-c` divergence: upstream `-c foo b.txt`
  likewise prints nothing and exits `1`, while `docs/CLI.md` currently
  promises an explicit `0` — that is D4, to fix or re-document when
  this slice lands, not silently extend to `--count-matches`.)
- Precedence with `-c` is **last flag wins**, both directions:
  `-c --count-matches` counts matches (`3`); `--count-matches -c`
  counts lines (`2`). This requires the parser to record mode, not
  just set bits — today's flag-bit table cannot express it (see §8).
- `-o -c` behaves as `--count-matches` (documented upstream, probed:
  prints `3`). `-o` alone does not change `--count-matches`.
- `-v --count-matches` counts **selected (non-matching) lines**, i.e.
  it degrades to `-v -c`: probed `1` on `a.txt`. It does not count
  occurrences inside non-matching lines. (Quirk on record from Step 2
  analysis: `-o -v -c` instead counts occurrences within non-matching
  lines, because the `-o` rewrite happens first. Preserve the quirk;
  flag order does not matter, which flags were typed does.)
- `-m NUM` caps **matching lines**, and occurrences are counted within
  the capped lines: `-m 1 --count-matches foo a.txt` prints `2`.
  `-m 0` prints nothing, exit `1`.
- Context flags are ignored. Binary files: an explicitly named binary
  file is counted (`--count-matches foo bin.dat` with `foo\0foo` →
  `2`); in recursion, binary handling follows the existing subset
  rules — this slice does not change binary semantics.
- Exit code: `0` iff some file had ≥1 match (under `-v`, ≥1 selected
  line), `1` if none, `2` on error with precedence as usual.

Counting occurrences needs the match iterator to run to exhaustion per
line even when the line is already known to match — the `-o` span
machinery. Empty matches (e.g. pattern `x*`) follow the engine's
existing empty-match advancement; `--count-matches` must count exactly
what `-o` would print, no more, no fewer. That identity —
`--count-matches` ≡ line count of `-o` output, per file — is the
acceptance invariant (§10), modulo the `-v` rule above.

## 6. `--files-without-match`

Prints the paths of files containing **zero matches**, suppressing
contents: `--files-without-match foo a.txt b.txt sub/c.txt` prints
`b.txt`, exit `0`.

- It is not `-v -l`. `-v -l` lists files with at least one
  *non-matching* line (mixed and no-match files); `--files-without-match`
  lists only files with no matching line at all (empty files qualify:
  probed, an empty explicit file is listed). Conversely
  `-v --files-without-match` inverts the selection: it lists files with
  no non-matching line, i.e. every line matches (probed on the fixture:
  nothing listed, exit `1`).
- Precedence with `-l` is **last flag wins**, both directions:
  `-l --files-without-match` lists `b.txt`;
  `--files-without-match -l` lists `a.txt`. Same parser consequence
  as §5: mode must be recorded, not bit-set.
- The candidate set is the searched set: in recursion, every walked
  file with zero matches is listed (hidden/ignored files are not
  candidates, exactly as for search). Explicit files are always
  candidates. A binary file in recursion that is skipped as binary is
  **not** listed as without-match (probed: recursive run listed only
  the text no-match and empty files, not `bin.dat`); an explicitly
  named binary file with a match is not listed, and the explicit-file
  search rules decide the rest.
- Stdin: listed as `<stdin>` when it has no match, exit `0` (probed).
  With `-m 0`, nothing is listed, exit `1` — the cap starves the
  selection before any file can qualify, matching upstream.
- Exit code: `0` iff at least one file is listed, `1` if none (every
  searched file matched), `2` on error with precedence. Note the
  inversion vs search: a run where the pattern matches everywhere is
  exit `1` here.
- Context, `--column`, `-b`, `-n`, `-o` have no effect on the listing.
  Sort (§2) orders the listed paths.

Implementation consequence: unlike `-l`, this mode cannot stop at the
first match per file in the *negative* direction — a file is listed
only after being scanned to exhaustion with zero matches. It can (and
should) stop scanning a file at its first match, since that already
disqualifies it. `-m` interaction above falls out of counting selected
lines per file against the cap.

## 7. `--vimgrep` and `--heading`

These two are both output shapes, and they conflict: **vimgrep wins**.
Probed: `--vimgrep --heading foo a.txt b.txt` prints vimgrep lines, no
headings. Neither is an error in combination.

### 7.1 `--vimgrep`

Every match on its own line, whole line repeated per match, always
with path, line, and column:

```
$ rg --vimgrep foo a.txt
a.txt:1:1:foo foo
a.txt:1:5:foo foo
a.txt:3:2:xfoo
```

The **entire line** is printed each time, so a line with *k* matches
appears *k* times.
Output can therefore be quadratic in input size (upstream warns about
exactly this); we accept the same bargain, no truncation.

- Path is printed even for a single explicit file, and stdin prints as
  `<stdin>:1:1:foo`. `--no-filename` can still suppress it
  (`1:1:foo foo`); `-H`/`-I` themselves are out of scope except this
  interaction if they land elsewhere.
- `-b` inserts the match byte offset after the column:
  `--vimgrep -b foo a.txt` → `a.txt:1:1:0:foo foo`,
  `a.txt:1:5:4:foo foo`. Note: match offset, not line offset, because
  each output line is per-match (same rule as `-o`, §4.2).
- `-o --vimgrep` prints only the matched text per line instead of the
  whole line: `a.txt:1:1:foo`, `a.txt:1:5:foo`, `a.txt:3:2:foo`.
- `-v --vimgrep` prints one line per selected line with **no column**
  (`a.txt:2:bar`) — there is no match position to report.
- Context flags with `--vimgrep`: upstream prints context in the
  standard `path-line-content` form around the per-match lines. If
  context+vimgrep is not landed in this slice, it must still not
  corrupt output: either implement it or name it in §9 as a divergence
  with a test pinning current behaviour. Silent wrong shape is the
  only unacceptable option.
- Exit codes are the plain search ones. Sort orders files; matches
  within a file stay in position order.

### 7.2 `--heading` / `--no-heading`

Heading prints the path once above each file's cluster of matches
instead of as a per-line prefix:

```
$ rg --heading foo a.txt b.txt sub/c.txt
a.txt
foo foo
xfoo

sub/c.txt
foo
```

Semantics, probed:

- **Blank line between file groups, none before the first, none after
  the last.** Files with no matches produce no group and no blank line.
- Line/column/offset fields still appear inside the group, without the
  path: `--heading -n` → `a.txt` / `1:foo foo` / `3:xfoo`;
  `--heading --column` → `1:1:foo foo` under the heading.
- **A single explicit file (or stdin alone) gets no heading** —
  `--heading foo a.txt` prints bare `foo foo`, `xfoo`, because the
  filename would not have been printed anyway. Forcing the filename
  (`--heading --with-filename foo a.txt`) prints the `a.txt` heading.
  Conversely `--heading --no-filename` over multiple files prints no
  headings at all. Heading is a *rendering of the filename*, governed
  by the same "would the path print?" decision as the prefix form.
- With context, groups keep their internal `--` separators between
  disjoint context groups; between files there is no `--`, the blank
  line + next heading replaces it. `-A1 --heading` on the fixture
  merges line 2 into the `a.txt` group as context, no separator.
- Heading has **no effect** on summary modes: `--heading -c`,
  `--heading --count-matches`, and `--heading -l` print exactly what
  they print without it (`a.txt:2`, `a.txt:3`, `a.txt`). In
  particular, heading does **not** cause zero counts to print — that
  is `--include-zero`, a different flag (D7).
- `--no-heading` forces the prefix form. Last of `--heading` /
  `--no-heading` wins. Upstream defaults: heading on a tty, prefix
  form when piped. **Subset divergence (D8): we have no tty detection
  and no colour; our default is always the prefix form, tty or not.**
  `--heading` is therefore always explicit here. This is deliberate —
  deterministic piped output is what tests and `rg_diff.sh` consume —
  and must be stated in `docs/CLI.md` when the flag lands, not
  discovered by users.
- `-o` under heading: matches print bare under the path heading, with
  line/column/offset fields if requested, same field rules as §4.

## 8. Parser and mode consequences

Landing this slice is not just seven new flag names. Three structural
changes are required, and pretending otherwise is how silent
divergences happen:

1. **Mode is last-wins state, not flag bits.** `-c` vs
   `--count-matches` (§5), `-l` vs `--files-without-match` (§6), and
   `--files` vs any search mode (§3) all resolve by *which came last*.
   Today's bitmask (`flag_set` OR-ing bits 8/16) cannot express this;
   the parser needs an explicit mode word that each mode flag
   overwrites. The `-o -c` → count-matches rewrite and the
   `-v --count-matches` → count-lines rule are applied *after*
   parsing, from the final mode plus the `-o`/`-v` bits.
2. **Value-taking long flags.** `--sort`/`--sortr` join
   `--max-count`/`--glob` as value flags, in both `--sort path` and
   `--sort=path` forms, with kind validation at parse time (exit `2`,
   nothing searched, nothing printed). A missing value or a value that
   is the pattern position must error, never consume the pattern.
3. **Per-file result buffering for time sorts.** `path`/`none` can
   stream in traversal order; `modified`/`accessed`/`created` sort
   the collected file table before searching (we already collect the
   whole table — this is free). No output may be emitted before the
   sort key of every candidate is known, or a late error (unavailable
   btime, §2.1) would leave partial stdout before exit `2`.

Flag-bit budget: bits 1–4096 are taken (n/i/F/c/l/w/x/v/o/hidden/
no-ignore/smart/follow). New booleans (`--column`, `-b`, `--vimgrep`,
`--heading`) need fresh bits; mode and sort kind/direction need words,
not bits. Keep functions small and locals few, per the standing
compiler-safety limits in `docs/ROADMAP.md`.

## 9. Subset divergences (named, not hidden)

| # | Divergence | Upstream | Subset |
|---|---|---|---|
| D1 | Default order | Parallel, nondeterministic without `--sort` | Always deterministic path order; `--sort none` keeps it |
| D2 | `--sort path` order | Component-wise traversal order; explicit roots keep command-line order | Today: full-string sort of everything, roots reordered. Must be fixed to claim `--sort path`; until then the flag errors (exit `2`) |
| D3 | Stdin position | Root position among paths | Today: `-` searched immediately, out of band. Affects mixed stdin+file order in every mode in this doc |
| D4 | `-c` zero counts | Explicit zero-match file prints nothing, exit `1` | `docs/CLI.md` currently promises explicit `0`. `--count-matches` follows upstream (no zero lines); `-c` must be fixed or the doc corrected in the same commit |
| D5 | Sort ties / stdin key | No documented tie-break; stdin has no key | Deterministic (timestamp, path) tie-break; stdin keeps root position. Tests must not assert upstream tie order |
| D6 | `--sort created` | btime via OS; error exit `2`, no search, if unavailable | Needs new raw `statx` route (std has no stat, R5). Until it lands: either the honest exit-`2` error or the flag stays missing — never sort by ctime and call it created |
| D7 | Neighbour flags | `--sort-files`, `--include-zero`, `-q`, `-H`/`-I`, `--null`, colour, `--json` exist | All stay usage errors (exit `2`) unless landed by their own slice; interactions above are specified only so this slice does not paint them into a corner |
| D8 | Heading default | Heading when stdout is a tty | Always prefix form by default; `--heading` explicit only. No tty detection, no colour |
| D9 | Regex span quality | Leftmost-first match spans (Rust `regex`) | Our `-o` is leftmost-**longest** subset; `--column`/`-b`/`--vimgrep`/`--count-matches` inherit exactly that span divergence — positions are only as upstream-true as the spans are |
| D10 | Binary files | Summary modes have per-strategy binary rules | Existing subset binary rules unchanged by this slice; recursive binary files are never `--files-without-match` candidates, explicit ones follow explicit-file rules |

Anything not landed from §§2–7 keeps today's behaviour: usage error,
exit `2`, empty stdout. A half-landed flag that silently approximates
(e.g. `--sort modified` sorting by path, `--column` printing character
columns, `--count-matches` counting lines) is worse than a missing
flag, because it corrupts results instead of refusing them.

## 10. Acceptance tests (CI is the judge)

Golden-output cases in `tests/cases/` style, each also diffed against
upstream via `scripts/rg_diff.sh` where the mode allows
(`--no-config --color=never --no-heading --with-filename --sort path
--no-ignore` on the `rg` side, adjusted per case):

1. Sort kinds: `--sort path` component order (`a/b` before `a+`),
   `--sortr path` exact reverse, explicit roots unreordered by `path`,
   reordered by `modified`/`accessed` (distinct `touch -d` times),
   `--sortr modified` reverse, last-of-sort/sortr wins both ways,
   `--sort none` no-op, `--sortr none` reversal, `--sort bogus` and
   `--sort` with no value → exit `2` empty stdout, `--sort=path` form.
2. `--files`: fixture set with ignore/hidden/glob applied, explicit
   hidden file listed, binary listed, empty dir → exit `1`, missing
   path → exit `2` with other roots still listed, `--files -` →
   `<stdin>`, `--files --sort path` deterministic dump,
   `--files -l PATTERN` searches instead of listing.
3. Column/offset: first-match column, byte column after multibyte
   prefix (`éfoo` → column 3), `--column` implies `-n`, `-b` line
   offset vs `-o -b` match offset, field order
   `path:line:column:offset:`, context lines `2-8-bar` form, `-v`
   column omission, stdin offsets.
4. `--count-matches`: occurrence vs line count, zero file silent +
   exit `1`, last-wins vs `-c` both ways, `-o -c` equivalence,
   `-v` line-count rule, `-m 1` occurrences-in-capped-lines,
   identity with `-o` output line count per file.
5. `--files-without-match`: zero-match listing incl. empty file,
   recursive candidate set (binary excluded), last-wins vs `-l` both
   ways, `-v` inversion, stdin `<stdin>`, `-m 0` empty + exit `1`,
   all-match → exit `1`.
6. `--vimgrep`: per-match whole-line repetition, single-file path
   printed, stdin `<stdin>` prefix, `-b` match offset, `-o` matched
   text only, `-v` no-column form, `--vimgrep --heading` vimgrep wins.
7. `--heading`: multi-file groups with single blank line between,
   single file no heading, context groups inside heading, summary
   modes unaffected, `--no-heading` last-wins, `-o` under heading.
8. Exit-code matrix per mode: match/list `0`, none `1`, error `2`
   with precedence and partial results still printed.

No case above counts as passing from a local run. Green CI on the
exact commit, or it is unverified.
