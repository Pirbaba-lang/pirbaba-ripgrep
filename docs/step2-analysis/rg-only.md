# Step 2 analysis — ripgrep `-o` / `--only-matching` semantics

Status: analysis only. Nothing here is implemented by this document, and no
behaviour of `pirbaba-ripgrep` is claimed verified by it. Where this repo's
behaviour is described, it is read from the source, not run; the proof gate
remains CI on the exact commit. This document supersedes the pre-implementation
spec in `docs/step2/parity-only-matching.md`, which was written when `-o` did
not exist yet; its §1/§4 analysis still holds and is not repeated in full.

Sources, checked 2026-12-20:

- Installed reference binary: `ripgrep 14.1.0` (`/usr/bin/rg`), probed
  directly with `--no-config --color=never` on scratch files and stdin.
  Every "measured" claim below is from that binary.
- Upstream source clone at `~/workspace/ripgrep-ref`:
  `crates/core/flags/defs.rs` (`OnlyMatching`, no negation),
  `crates/core/flags/hiargs.rs` (mode rewriting for `-o -c`),
  `crates/printer/src/standard.rs` (`sink_slow`, context/invert handling),
  `crates/matcher/src/lib.rs` (`try_find_iter_at`, the empty-match rule).
  Note the clone may be newer than 14.1.0; where source intent and the
  measured binary disagree, both are stated and the binary wins.
- This repo: `src/main.prr` (`print_only`, `search_buf`, flag bit 256),
  `src/rx_engine.prr` (`rx_find_span_from`, leftmost-longest),
  `src/st2_span.prr`, `tests/cases/34_only_matching.sh`,
  `tests/cases/59_only_matching_n.sh`, `scripts/rg_diff.sh`,
  `docs/PARITY.md`, `docs/PIRBABA_PROBLEMS.md` R14.

## 1. What `-o` is in ripgrep: a printer mode, not a search mode

`-o` does not change which lines match, which files are searched, or the
exit code. It changes what the standard printer emits for a matching line:
instead of the whole line, one output line per match span, containing only
the matched bytes. Upstream this is literal: `only_matching` is a boolean
on the printer config (`standard.rs`), and its only search-side effect is
`needs_match_granularity()` — the printer must be given every individual
match in the line, which costs more, so ripgrep only computes spans when a
feature needs them (colour, `--column`, replacement, `--vimgrep`, `-o`,
`--stats`).

Two consequences worth internalising:

- Match *selection* (line granularity) and match *spans* are separate
  questions. Boolean parity never proved span parity; `-o` is the first
  flag that exposes the span rule (§3).
- Modes that suppress the standard printer mostly swallow `-o`:
  `-l`, `-q`, and `--json` ignore it (§5), while `-c` is the one mode
  `-o` rewrites (§5).

The help text says "Print only the matched (non-empty) parts of a matching
line". The "(non-empty)" is wrong as a description of the output: empty
matches are printed as blank-payload lines (§4). Parity follows the
output, not the help text. There is no `--no-only-matching`; measured, it
is an unrecognized flag, exit 2 (`defs.rs`: "does not have a negation").

## 2. Output contract, measured

Scratch file `a.txt` = `abc123def45` / `no digits` / `7 and 890`:

| Invocation | stdout (first lines) | Note |
|---|---|---|
| `rg -o '[0-9]+' a.txt` | `123`, `45`, `7`, `890` | one line per match, left to right |
| `rg -o -n '[0-9]+' a.txt` | `1:123`, `1:45`, `3:7`, `3:890` | lineno repeated per match |
| `rg -on '[0-9]+' a.txt` | same as `-o -n` | combined short form |
| `rg -o '[0-9]+' a.txt b.txt` | `a.txt:123`, … | filename prefix appears with 2+ files |
| `rg -o --with-filename '[0-9]+' a.txt` | `a.txt:123`, … | prefix forced for one file |
| `rg -o --no-filename '[0-9]+' a.txt b.txt` | `123`, … | prefix suppressed |
| `printf 'x12 y3\n' \| rg -o '[0-9]+'` | `12`, `3` | stdin: no prefix |
| `printf 'x12 y3\n' \| rg -o -n '[0-9]+'` | `1:12`, `1:3` | stdin + `-n` |
| `printf 'x12\n' \| rg -o --with-filename '[0-9]+'` | `<stdin>:12` | forced stdin prefix |
| `rg -o '[0-9]+' - a.txt` (stdin `s9`) | `<stdin>:9`, `a.txt:2` | `-` among files is named `<stdin>` |
| `rg -o --heading '[0-9]+' a.txt b.txt` | `a.txt` then bare matches | heading groups the prefix |
| `rg -o --null '[0-9]+' a.txt b.txt` | `a.txt\0` + `123\n`, … | path terminator is NUL, match still `\n`-ended |

Rules that fall out of the printer design:

- Order is file order, then line order, then left-to-right within the
  line. Duplicates are kept (`aa` in `aaaa` prints twice); matches never
  overlap (`aa` in `aaa` prints once).
- The matched bytes are printed verbatim plus `\n`. A final line without
  a trailing newline still yields its matches, each `\n`-terminated.
  No match anywhere: empty stdout, exit 1. A missing path alongside a
  matching one: matches printed, error on stderr, exit 2 — the ordinary
  exit formula, unchanged by `-o`.
- Prefix fields compose in a fixed order — path, line number, column,
  byte offset — and under `-o` the last two describe the *match*, not
  the line: measured `-o --column` gives `1:4:123` (1-based byte column
  of the match start), `-o -b` gives `3:123` (absolute byte offset of
  the match start), `-o -n --column -b` gives `1:4:3:123`.
  `--vimgrep` is the same idea packaged: `a.txt:1:4:123` per match.
  `--field-match-separator '|'` changes the `:` between prefix fields.
- Explicit file order is command-line order even under `-o`
  (measured `rg -j1 -o '[0-9]' z.txt a.txt` prints `z.txt:1` first;
  `--sort path` does not reorder explicitly named files either).

## 3. Span semantics: leftmost-first, not leftmost-longest

The default engine (Rust `regex`) is leftmost-first: smallest start wins;
among matches at that start, alternation order and greedy/lazy quantifiers
decide the end. Measured on stdin:

| Pattern | Input | `rg -o` | Leftmost-longest would print |
|---|---|---|---|
| `a\|ab` | `ab` | `a` | `ab` |
| `ab\|a` | `ab` | `ab` | `ab` |
| `(a\|ab)+` | `ab` | `a` | `ab` |
| `a+?` | `aaa` | `a`, `a`, `a` | `aaa` |
| `a*?` | `aaa` | ``, ``, ``, `` | `aaa` |
| `a{2,3}?` | `aaaaa` | `aa`, `aa` | `aaa`, `aa` |
| `a+`, `[0-9]+`, `a{2,3}` | — | greedy span | same |

So greedy constructs with no competing alternative of a different length
at the same start are span-identical under both rules — that is the
subset this repo implements (§6) — and alternation order plus lazy
quantifiers are exactly where the rules diverge. Capture groups do not
change the printed span: `-o '(a)(b)'` on `xab` prints `ab`, the whole
match, never the groups. (Groups matter only for `-r` replacement text.)

## 4. Match iteration and the empty-match rule

Upstream, iteration is `try_find_iter_at` in `crates/matcher/src/lib.rs`,
and it is worth stating exactly, because the naive loop is wrong:

```text
last_end = 0; last_match_end = none
loop:
    m = find first match with start >= last_end; if none, stop
    if m is empty:
        last_end = m.end + 1            # guarantee progress
        if m.end == last_match_end:     # empty right after a match
            continue                    # ... is suppressed, not emitted
    else:
        last_end = m.end
    emit m; last_match_end = m.end
```

Measured consequences (stdin, one input line each):

| Pattern | Input | `rg -o` output |
|---|---|---|
| `a*` | `aaa` | `aaa` — no trailing empty at 3 |
| `a*` | `baa` | `` (at 0), `aa` — no empty at 3 |
| `a*` | `baab` | ``, `aa`, `` (at 4) — empty at 3 suppressed, at 4 emitted |
| `a*` | `aaa b aaa` | `aaa`, ``, ``, `aaa` |
| `x*` | `bxa` | `` (at 0), `x`, `` (at 3) — no empty at 2 |
| `x?` | `axbx` | ``, `x`, `x` |
| `` (empty) | `abc` | ``, ``, ``, `` (at 0,1,2,3) |
| `-F ''` | `abc` | ``, ``, ``, `` |
| `a?` | `ba` | `` (at 0), `a` |
| `\b` | `ab cd` | ``, ``, ``, `` (at 0,2,3,5) |
| `^` / `$` | `ab` + `cd` | one empty per line each |
| `a\|` | `ba` | `` (at 0), `a` |
| `\|a` | `ba` | ``, ``, `` (empty alternative always wins) |

An emitted empty match prints as a line with an empty payload (`path:`,
`1:`, or a bare blank line on stdin), and it counts as a match for the
exit code. Anchors keep their line meaning under iteration: `^a+` and
`a+$` on `aaa aaa` each print `aaa` once.

Note the suppression is only about an empty match *immediately at the
previous match's end*. `a*` on `baab` still emits the empty at 4, one
position later. Any implementation that "skips empty matches" or
"advances one byte after every match" gets some row of this table wrong.

## 5. Composition with other flags, measured

File `a.txt` = `foo123 bar45` / `plain` / `foo67` / `plain2` / `foo89`
(5 digit-runs on 4 lines) unless stated otherwise.

| Combination | `rg` behaviour |
|---|---|
| `-o -i ab` on `Ab aB AB` | prints `Ab`, `aB`, `AB` — original bytes, fold only for matching. Same for `-F -i`. |
| `-o -F aa` on `aaa` | `aa` once; literal spans, non-overlapping. |
| `-o -w cat` / `-o -F -w cat` on `cat scatter cat.` | `cat`, `cat` — span excludes the boundary context. |
| `-o -x hello` | whole-line match only; prints `hello`. |
| `-o -x ''`, `-o -F -x ''` on `abc`/``/`def` | one empty line (the empty input line only). |
| `-o -w ''` on `ab cd`/`` | one empty line (empty input line only); on `ab cd` alone: no match, exit 1. Notably *not* the `\b` positions. |
| `-o -c '[0-9]+'` | `5` — counts match **occurrences**, i.e. behaves as `--count-matches` (documented, and implemented in `hiargs.rs` by rewriting `Count` to `CountMatches` when `only_matching`). Plain `-c` prints `4` (lines). |
| `-o -c zzz` | empty stdout, exit 1; with `--include-zero`, prints `0`, still exit 1. |
| `-o -l` | file list only; `-o` has no visible effect. |
| `-o -v foo` | whole non-matching lines (`plain`, `plain2`); `-o` ignored for the inverted lines. `-n` still prefixes. |
| `-o -v -c foo` | prints `0`, exit 0. Quirk worth recording: `hiargs.rs` rewrites `Count`+`-o` to `CountMatches` *before* the invert rule can turn it back, so it counts occurrences of `foo` inside non-matching lines. Plain `--count-matches -v foo` instead becomes `-v -c` and prints `2`. Flag order does not matter; which flag you typed does. |
| `-o -m 1 '[0-9]+'` | `123`, `45` — `-m` counts matching **lines**, all matches on the line print, then stop. `-m 2` adds `67`; `-m 0` prints nothing, exit 1. |
| `-o -A 1 foo`, `-o -B 1 foo`, `-o -C 1 -n foo` | match lines print only the match (`1:foo`), context lines print whole (`2-plain`), `-` separator in the prefix. Context is *not* suppressed by `-o`. |
| `-o -v -C 1 -n foo` | inverted lines whole (`2:plain one`), context lines that contain the pattern print only the match (`1-foo`). Upstream has a dedicated printer test for this (`invert_context_only_matching`). |
| `-o --passthru foo` | like context everywhere: match-only on matching lines, whole lines elsewhere. |
| `-o -r '<$0>' '[0-9]+'` | `<123>`, `<45>`, … — replacement text per match instead of the match. `-r X` prints `X` per match. |
| `-o -q` | no stdout, exit by match. |
| `-o --stats` | matches, then stats where "matches" (5) and "matched lines" (4) are counted separately. |
| `-o -e '[0-9]+' -e foo` | both patterns' matches interleaved in line order (`foo`, `123`, `45`, …). `-F -e foo -e bar` likewise. |
| `-o --json` | `-o` has no effect (documented); JSON match messages carry `submatches` with byte `start`/`end` per occurrence. |
| `-o --max-columns 2 '[0-9]+'` on `abc123def` | `[Omitted long matching line]`; with `--max-columns-preview`, `12 [... 0 more matches]`. The limit applies to the printed match, not the input line. |
| `-o -U 'foo123 bar45\nplain'` | one match spanning the newline, printed as two physical lines. Multiline spans are not line-oriented. |
| `-o -P '\d+(?= )'` | `123` — PCRE2 spans follow PCRE2 semantics. |
| `-o '[0-9]+'` on explicit binary file | `binary file matches (found "\0" byte around offset 1)`, exit 0; `-a` prints the matches (`123`, `45`, `67`). |
| `-o '[0-9]+\r'` on CRLF file | prints `123\r`, `45\r` — `\r` is part of the searched line. `-o '[0-9]+$'` does **not** match CRLF lines without `--crlf`; with `--crlf` it matches and prints `123\r`. |
| `-o '.'` on `café` | `c`, `a`, `f`, `é` — Unicode scalar spans; `\w+` prints `café` whole. |

## 6. Where pirbaba-ripgrep stands (read from source, unverified)

`-o` is implemented, as the leftmost-longest subset `docs/PARITY.md`
names. The pieces:

- Parsing: short `o` → flag bit 256 (`short_flag_bit`), `--only-matching`
  long form, combined forms like `-on` fall out of the short-flag loop.
  No `--no-only-matching`, matching rg (unknown flag → exit 2).
- Regex spans: `rx_find_span_from` tries each start from `from` upward
  and `rx_match_end_at` keeps the *last* (longest) end at which the NFA
  can accept — leftmost-longest by construction. Lazy markers are parsed
  and discarded in `rx_parse_concat` (the `?` after a quantifier is
  consumed, no node difference), so `a+?` behaves as `a+`.
- Fixed strings: `print_only` uses `lit_search_tbl` offsets, span
  `[hit, hit + patlen)`; `-w` rejection advances one byte and retries,
  `-x` requires `llen == patlen`. Empty `-F` pattern emits an empty
  match at every position including end-of-line.
- Printing: `print_only` walks the line, `print_prefix` + matched bytes
  + `\n` per match, advancing `off = mend`, or `mend + 1` for an empty
  match. It is called from `search_buf` only for selected, non-inverted
  lines when neither `-c` nor `-l` is set.
- Tests: case 34 (`[0-9]+`, multiple matches per line, no-match exit 1)
  and case 59 (`-o -n` / `-n -o`, two-digit linenos, multi-file restart)
  pin exact unsorted stdout. `scripts/rg_diff.sh` runs three `-o`
  differential cases (`only-matching`, `only-matching-n`,
  `only-literal`) — but it **sorts** both sides before diffing, so it
  cannot catch left-to-right order bugs; cases 34/59 are the order proof.
  (The script header still lists `-o` as "deliberately excluded"; stale.)

That covers the greedy core: `[0-9]+`, `a+`, `-F` literals, `-n`
repetition, `-i` original-case output (the printer copies input bytes),
`-w`/`-x` spans, `-m` line-counting (count increments per selected line
before `print_only` runs, so `-o -m 1` prints every match on the first
matching line, as rg does), `-v` whole-line output, `-l` swallowing
`-o`, stdin without prefix, and the exit-code formula.

## 7. Divergences and gaps, in the order a user would hit them

1. **Empty match after a non-empty match is emitted.** `print_only`
   advances `off = mend` and searches again, so `a*` on `aaa` prints
   `aaa` plus a blank line where rg prints only `aaa` (§4). The model
   in `src/st2_span.prr` encodes the same wrong rule (its mixed check
   expects empties at both 3 and 4 for `a*` on `baab`; rg emits only
   the one at 4), so the selftest currently guards the divergence.
   Fix shape: track the previous emitted match's end in `print_only`;
   suppress an empty match starting exactly there, still advancing one
   byte. One variable, both the regex and `-F` paths (the `-F` empty
   pattern is unaffected: consecutive empties never follow a non-empty
   match). This is the cheapest real parity bug in the `-o` surface.
2. **`-o -c` counts lines, rg counts occurrences.** `search_buf`
   increments `count` once per selected line and `print_only`'s return
   value (the match count) is discarded (`dhoro po`). On the §5 file
   this prints `4` where rg prints `5`. Fix shape: when both bits 256
   and 8 are set, accumulate `print_only`'s count without printing —
   i.e. a count-only span walk. Decide explicitly whether to also copy
   the `-o -v -c` → `0` quirk (§5) or log it as a deliberate
   divergence; silently printing the inverted line count is the one
   wrong answer.
3. **Context is silently dropped under `-o`.** In `search_buf`, the
   `-o` branch never flushes the before-context ring, and the
   after-context branch requires bit 256 to be clear. So `-o -C 1`
   prints matches only, where rg interleaves whole context lines (§5).
   `docs/PARITY.md` already notes "Context with `-o` not combined", so
   this is a known subset gap, not a surprise — but it is silent at
   runtime. Either implement (flush ring + after-context around
   `print_only`, with `-` separators via `print_line`) or keep it
   named in PARITY.md; do not leave it discoverable only by diffing.
4. **Filename prefix always printed for files.** Single explicit file:
   `path:match` here, bare `match` in rg; explicit `-` path: `-:match`
   here, `<stdin>:match` (or bare, alone) in rg. This is the standing
   presentation divergence `rg_diff.sh` normalises with
   `--with-filename`, and cases 34/59 pin the always-prefix form.
   Closing it needs `--with-filename`/`--no-filename`/`-H` as real
   flags plus a source-count decision in `run_search`; until then it
   stays a documented difference, not a bug.
5. **Alternation-order and lazy spans diverge** (§3): `a|ab` prints
   `ab`, `a+?` prints `aaa`. This is R14 in `docs/PIRBABA_PROBLEMS.md`
   (no priority/capture span API in the hand-written NFA) and is
   honestly labelled "leftmost-longest subset" in PARITY.md. Closing
   it means priority-ordered epsilon closure in the Pike VM and
   recording the first accepting end in priority order instead of the
   longest — a span-API change, not a printer change.
6. **Empty pattern with `-w`/`-x`.** The `-F` empty branch in
   `print_only` ignores bits 32/64 and emits an empty at every
   position; the regex `-w ''` wrap `\b(?:)\b` emits empties at word
   boundaries. rg emits only the empty line's empty match for both
   `-o -w ''` and `-o -x ''` (§5). Narrow, but exactly the kind of
   case a differential run would flag.
7. **CRLF and binary presentation.** `search_buf` strips a trailing
   `\r` before matching, so `-o '[0-9]+$'` matches CRLF lines here and
   prints without `\r`; rg needs `--crlf` and then prints the `\r`.
   Explicit binary files are searched and their matches printed here;
   rg prints the `binary file matches` notice unless `-a`. Both are
   pre-existing subset rules that `-o` merely makes visible.
8. **Byte spans vs Unicode spans.** `.` consumes one byte and
   `\w`/`\d`/`\s` are ASCII here, so `-o '.'` on `café` prints the
   two bytes of `é` as separate one-byte matches; rg prints `é` whole.
   Standing byte-subset divergence, already named in PARITY.md.
9. **Missing neighbours:** `--column`, `-b`/`--byte-offset`,
   `--vimgrep`, `--heading`, `-r`/`--replace` (per-match replacement),
   `--json`, `--max-columns`, `-U`/`--multiline`, multiple `-e`
   patterns, `-P`. All are absent flags (exit 2), which is the honest
   failure mode; §5 records their `-o` interaction for when they land.
10. **Order of explicitly named files.** `run_search` sorts all paths
    (`paths_qsort`) before searching, so `-o` output for `z.txt a.txt`
    comes out `a.txt` first; rg keeps command-line order (§2). General
    ordering divergence, visible under `-o` because every match carries
    its path.

Performance note, not a parity item: span search is
O(starts × line length × states) worst-case (`rx_find_span_from`
restarts an anchored VM per candidate start), and `search_buf` first
runs the boolean `line_match`, then `print_only` rescans the line.
Correctness first; any optimisation (single Pike pass with start tags)
must not change spans, and speed is judged by `docs/BENCH.md`, never
traded against §3/§4.

## 8. Recommended Step 2 spec (`-o` slice)

In dependency order; each item is small and independently testable:

1. **Empty-after-match suppression** (gap 1) in `print_only`, plus
   correcting the `st2_span.prr` mixed check to the rg rule. Add golden
   cases for the §4 table: `a*` on `aaa`/`baa`/`baab`, `x*` on `bxa`,
   empty pattern, `^`/`$`/`\b`, `-F ''`.
2. **`-o -c` counts occurrences** (gap 2), with an explicit ruling on
   the `-o -v -c` quirk. Cases: §5 file (`5` vs `-c` `4`), multi-file,
   no-match, empty-match pattern counting.
3. **Context under `-o`** (gap 3): implement ring flush + after-context
   around `print_only`, including `-o -v -C` (context lines that match
   print match-only — that needs `print_only` on context lines too, or
   a logged divergence for the inverted form).
4. **Differential coverage that can see order:** add the §4/§5 rows to
   `rg_diff.sh` in an unsorted comparison mode for `-o` cases (sorting
   hides the exact bugs `-o` exists to expose), and fix the script
   header's stale exclusion list. Keep `--with-filename` normalisation
   until gap 4 is closed.
5. **Log, don't chase:** alternation/lazy spans (gap 5, R14),
   always-prefix (gap 4), CRLF/binary/Unicode (gaps 7–8) stay named in
   `docs/PARITY.md` until their own step; `-o` work must not silently
   re-scope them.

Explicitly not Step 2 `-o` work: `--column`/`-b`/`--vimgrep`/
`--heading`/`-r`/`--json`/`-U`/`-P` (gap 9 — recorded in §5 for when
they arrive), and priority-tracking spans (gap 5) unless the integrator
rules R14 into this step.

## 9. Test matrix to add (exact stdout + exit code, unsorted)

Beyond existing cases 34/59:

| Case | Expect (rg, §4/§5) |
|---|---|
| `-o 'a*'` on `aaa` / `baa` / `baab` | `aaa` / ``,`aa` / ``,`aa`,`` |
| `-o 'x*'` on `bxa`; `-o ''` and `-o -F ''` on `abc` | ``,`x`,`` ; four empties |
| `-o '^'`, `-o '$'`, `-o '\b'` | one empty per line; boundary empties |
| `-o -F 'aa'` on `aaa`/`aaaa`; `-o -i 'ab'` on `Ab aB` | once / twice; `Ab`,`aB` |
| `-o -w 'cat'`, `-o -x 'hello'`, `-o -w ''`, `-o -x ''` | §5 rows |
| `-o -c '[0-9]+'` on §5 file; multi-file; no-match | `5`; per-file occurrences; empty + exit 1 |
| `-o -v foo`; `-o -v -c foo` | whole inverted lines; `0` or logged divergence |
| `-o -m 1 '[0-9]+'`; `-o -m 0` | both matches on line 1; nothing + exit 1 |
| `-o -C 1 -n foo`; `-o -v -C 1 -n foo` | `1:foo`,`2-plain`,… ; `1-foo`,`2:plain`,… |
| `-o 'a\|ab'`, `-o 'a+?'` | rg spans, or assert the logged longest divergence |
| stdin `-o`, `-o -n`, explicit `-` | no prefix; `1:match`; `<stdin>:` or logged divergence |
| CRLF `-o '[0-9]+$'`; explicit binary `-o` | rg rows, or assert the logged subset rule |
