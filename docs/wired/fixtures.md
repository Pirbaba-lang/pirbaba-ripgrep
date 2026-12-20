# Step 5 — `tests/corpus/wired.txt` fixture

Status: **fixture only.** `tests/corpus/wired.txt` (Step 5, seat 89) is a
small deterministic corpus file for the wired-behaviour cases; at the
time of writing no script references it yet (`grep -rn wired.txt`
over `scripts/`, `src/`, `bench/`, `.github/` finds nothing; only
docs mention it), so nothing below is a
claim about the shipped binary. The counts in §3 were computed from
the fixture bytes themselves; they become test expectations only when
a wired script (`scripts/wired_cases.sh`, `scripts/wired_rg_diff.sh`,
or a successor) adopts the file, and they are verified only when CI
is green on that commit. This seat ran no build and no test suite
(CI-only rule).

Purpose: one file that exercises, with known multiplicities, the
Step 5 wired surface that the older corpus files cover only in
isolation — literal vs regex, case folding (ASCII and the Unicode
subset), word boundaries, anchors/classes, capture/replace shapes,
context blocks, `--count` vs `--count-matches`, columns/byte offsets
on a multibyte line, `--trim`, tab/trailing-space handling, a
dash-leading line, and a moderately long line. It deliberately does
**not** duplicate the specialised fixtures: chunk-boundary streaming
stays in `streaming.txt`, CRLF in `crlf.txt`, no-trailing-newline in
`nonl.txt`, binary in `binary.bin`, empty in `empty.txt`, and the
wide Unicode survey in `unicode.txt`.

## 1. File invariants

- 60 lines, 1228 bytes, UTF-8, LF line endings only — no CR, no NUL.
- Ends with a trailing newline; line 60 is a normal final line.
- Line 53 ends with exactly three trailing spaces
  (`trailing wiredmark   `) and line 54 contains two literal tabs.
  Both are load-bearing (trim / column cases). Do not let an editor
  or `git diff --check` "fix" them, and do not reflow the file.
- Line 58 is empty. Line 59 is 203 chars (`longline ` + 180 `x` +
  ` wiredmark-end`) — long enough for column/only-matching checks,
  far below any chunk size; it is not a streaming-boundary case.
- The sentinel token is `wiredmark`: it occurs exactly once on each
  of 7 lines (29, 52, 53, 54, 55, 59, 60) and nowhere else, so
  `-c wiredmark` = 7, `--count-matches wiredmark` = 7, and
  `-v wiredmark` prints 53 lines.

## 2. Line map

| Lines | Section | What it pins |
|---|---|---|
| 1 | header | `WIRED-FIXTURE v1 step5` — version marker; bump on any edit and recount §3 |
| 2–11 | `literal-case` | `wired`/`Wired`/`WIRED`, repeats on one line (6, 7), substring traps `unwired`/`rewired` (8, 9), near-miss `wire` (10), boundary traps `wiretap`, `wire-wire`, `wire_wire` (11) |
| 12–23 | `anchors-classes` | `^start` (13, 14; trap `xstart` 16), `end$` (13, 15, 59; trap `endx` 16), digit runs (17–19), `colou?r` (20), ordered pair `foo.*bar` (21, 23; not 22) |
| 24–31 | `unicode-fold` | Latin-1 folding `café/CAFÉ/Café` (25), `naïve/NAÏVE` (26), `ÉCOLE/école/École` (27); Greek `αλφα/ΑΛΦΑ/Αλφα` (28); Bangla + sentinel (29); Cyrillic (30); `Straße/STRASSE/strasse` (31) is a **probe, not an expectation** — ß↔ss folding is outside the documented subset (see `docs/wired/unicode.md`), so no count below depends on it |
| 32–37 | `capture-replace` | `name=(\w+) value=(\d+)` (33, 34), date/time groups (35), `path:line:col` shape (36), URL with query (37, hyperlink formatting) |
| 38–45 | `context` | Two `ctx-target` lines (40, 44), each with distinct before/after neighbours and a filler line (42) separating the blocks, so `-B1`/`-A1`/`-C1` outputs differ per block and never merge |
| 46–50 | `counts` | `tick` ×1/×2/×3 on lines 47–49 plus `tock` (50): `-c tick` = 3 lines, `--count-matches tick` = 6 |
| 51–60 | `whitespace-misc` | Indented (52), trailing spaces (53), tabs (54), dash-leading `--wiredmark-flag` (55, needs `--` or `-e`), literal-vs-regex `a.c abc aac a c` (56), metacharacter soup for `-F` (57), empty line (58), long line (59), final line (60) |

Section headers (`section: …`, lines 2, 12, 24, 32, 38, 46, 51) are
ordinary searchable lines — 7 of them — not comments; counts that
match `section:` or `:` must include them.

## 3. Expected counts (from the fixture bytes)

| Pattern / mode | Matching lines | Occurrences |
|---|---|---|
| `wiredmark` | 7 | 7 |
| `-v wiredmark` | 53 | — |
| `wired` (substring, case-sensitive) | 13 | 16 |
| `-i wired` | 16 | 19 |
| `-w wired` (`\bwired\b`) | 4 | 7 |
| `tick` | 3 | 6 |
| `ctx-target` | 2 | 2 |
| `^section:` | 7 | 7 |
| `^start` | 2 | 2 |
| `end$` | 3 | 3 |
| `\d+` | 13 | 25 |
| `-i café` | 1 | 3 |
| `-i école` | 1 | 3 |
| `-i αλφα` | 1 | 3 |
| `name=(\w+)` | 2 | 2 |
| `^$` (empty line) | 1 | 1 |

Notes on the non-obvious rows:

- `-i wired` occurrences (19) include the `wired` inside
  `wiredmark`/`unwired`/`rewired`; `-w wired` excludes all of
  those, which is exactly the contrast lines 6–11 exist for.
- The three `-i` Unicode rows assert only the documented subset
  (Latin-1 + Greek folding per `docs/wired/unicode.md`). If the
  wired fold table turns out narrower, the fixture is right and the
  expectation must be re-stated as a known gap — not silently
  edited to match. Line 31 (`Straße`) carries no expectation.
- `\d+` counts ASCII digit runs only; the file contains no
  non-ASCII digits, so ASCII vs Unicode digit classes agree here
  by construction. Use `unicode.txt` to tell them apart.

## 4. Columns and byte offsets for `wiredmark`

For `--column` / `--byte-offset` / `-o` cases. Byte offset is the
absolute offset of the line start; columns are 1-based.

| Line | Byte offset | Char column | Byte column | Why |
|---|---|---|---|---|
| 29 | 407 | 6 | 14 | Bangla prefix: char and byte columns must differ |
| 52 | 852 | 14 | 14 | 4-space indent (`--trim` target) |
| 53 | 875 | 10 | 10 | Trailing spaces after the match |
| 54 | 897 | 15 | 15 | Two tabs before the match (tab = 1 column) |
| 55 | 921 | 3 | 3 | Dash-leading line |
| 59 | 1003 | 191 | 191 | Long line, match near the end |
| 60 | 1207 | 1 | 1 | Final line, match at column 1 |

## 5. Suggested adoption cases (not yet wired)

When a wired script adopts this fixture, the minimum set that uses
what is unique to it: `-c` vs `--count-matches` on `tick`;
`-w wired` vs `wired` vs `-i wired` (three distinct counts);
`-C1 ctx-target` (two unmerged blocks); `--column` and
`--byte-offset` on line 29 (char ≠ byte column); `--trim` on
lines 52–53; `-F` on line 57 and regex `a.c` vs `-F a.c` on
line 56; `-e --wiredmark-flag` (or `--` separator) on line 55;
replace with captures on lines 33–34 (`name=(\w+)` → `$1`);
`-m 1 wiredmark` early exit; stdin form (`cat wired.txt | prg
wiredmark`) for the streaming path with a known 7-line result.
Each adopted case should be diffed against `rg` on the same file,
per the existing `rg_diff` pattern, rather than hard-coding output
— except the §3 counts, which are the fixture's own contract.
