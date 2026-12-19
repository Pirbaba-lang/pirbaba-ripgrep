# Step 3 spec — `-e`/`-f` patterns, `--color`/`--colors`, `-M`/`--max-columns`, `--max-filesize`

> **Status: spec, not a parity claim.** Written is not working. Nothing here
> is verified until the implementation lands and CI is green on the exact
> commit (CI is the judge; no local build is proof). This document pins the
> semantics Step 3 must implement, names where the subset deliberately
> diverges from upstream ripgrep, and gives the test matrix that proves it.
>
> Upstream reference: `rg --help` (14.1.0) cross-checked by probing the
> installed `rg 14.1.0` binary on 2026-12-20 (stdin fixtures, explicit files,
> directory walks over `docs/`, and a pty via `script(1)` for tty cases).
> Where a behaviour below is marked *(probed)* it was observed from that
> binary, not just read. Error-message *wording* is not parity (see
> `scripts/rg_diff.sh` header); exit codes and stdout bytes are.

Current state (Step 2, `src/main.prr`): none of these flags exist. `-e`,
`-f`, `-M` fall into the unknown-short-flag path and exit `2`; `--regexp`,
`--file`, `--color`, `--colors`, `--max-columns`, `--max-filesize` are
unknown long flags and exit `2`. There is exactly one pattern: `parse_args`
returns the index of the first positional, `mul_asol` stores it at G offsets
8/16, `setup_search` compiles it once (`rx_compile`) or builds one literal
table, and `extract_prefilter` derives a single required-literal prefilter
from it. Output is uncoloured plain text: `print_prefix` writes
`path`/`lineno` with `:` (match) or `-` (context) separators, `print_line`
writes the whole line, `print_only` enumerates match spans for `-o` only.
`search_file` reads every file whole (`read_all`) with no size gate, and
`stat_full` extracts only dev/ino/mode from the raw `stat` buffer — file
size is not currently read anywhere.

Step 3 probe modules already in tree (`src/st3_e_flag.prr`,
`st3_pattern_file.prr`, `st3_multi_pattern.prr`, `st3_fixed_multi.prr`,
`st3_color_auto.prr`, `st3_color_codes.prr`, `st3_color_spec.prr`,
`st3_max_columns.prr`, `st3_max_filesize.prr`) model parts of this surface
as selftests. They are **not** wired into `main.prr`, and several of their
modelled rules contradict upstream as probed. §6.1 lists those conflicts;
the integrator must fix the models to this spec (or record the divergence),
not wire them in as-is.

---

## 1. `-e PATTERN` / `--regexp=PATTERN` and `-f FILE` / `--file=FILE`

### 1.1 Upstream semantics

- **Multiple patterns, OR semantics.** `-e` may be repeated; `-f` may be
  repeated; the two combine. A line is selected iff it matches **at least
  one** pattern *(probed)*. Duplicates are harmless: `-e foo -e foo` prints
  a matching line once *(probed)*.
- **Any `-e`/`-f` makes every positional a path.** With `-e foo positional`,
  `positional` is a file to search (missing file → error, exit `2`), never a
  second pattern *(probed)*. This is the single most important parsing
  change: the pattern is no longer "the first positional".
- **Order is preserved and observable.** Patterns keep command-line order
  (`-f` contributes its lines in file order at the position the flag
  appears). Order decides which match wins at the same start position in
  `-o` and colour highlighting: `-o -e foo -e foobar` on `foobar` prints
  `foo`; `-o -e foobar -e foo` prints `foobar` *(probed)*. This is
  leftmost-**first** (alternation order), not leftmost-longest. The same
  holds under `-F`: `-o -F -e foo -e foobar` prints `foo` *(probed)*.
  Non-overlapping matches are then enumerated left to right across all
  patterns interleaved: `-o -e '[0-9]+' -e foo` on `foo123foo45` prints
  `foo`, `123`, `foo`, `45` *(probed)*.
- **Dash patterns.** `-e -foo`, `-e-foo`, `--regexp=-foo` search for the
  literal text `-foo` as a pattern; the value is consumed even when it
  starts with `-` *(probed)*. `-- -foo` remains the positional equivalent.
- **Empty pattern is legal.** `-e ''` and `--regexp=` match every line
  *(probed)*, exactly like today's positional `""`.
- **One bad pattern poisons the whole run.** `-e foo -e '['` is a regex
  parse error, exit `2`, no stdout — upstream compiles the patterns as one
  alternation (`(?:foo)|(?:[)` in its error message) *(probed)*. There is
  no partial search with the good patterns.
- **Zero patterns is not an error by itself** — see empty `-f` file below —
  but zero patterns *and* no `-e`/`-f` at all is today's usage error.

Argument forms that must be accepted: `-e PAT`, `-ePAT`, `--regexp PAT`,
`--regexp=PAT`, `-f FILE`, `-fFILE`, `--file FILE`, `--file=FILE`, and
combined shorts where the value flag terminates the cluster (`-ne foo`
works, `-en` means pattern `n` with `foo` as a path) *(all probed)*.
Missing value (`-e` or `-f` or `--regexp` as the last arg) is a usage
error, exit `2` *(probed)*. `--file=` (empty filename) is an error, exit
`2` *(probed)* — unlike `--regexp=`, which is the empty pattern.

### 1.2 `-f` pattern-file format

- One pattern per line; the newline is not part of the pattern. A final
  line without a trailing newline still counts; a trailing newline does
  **not** create an extra empty pattern *(probed)*.
- **An empty line is an empty pattern and matches every line** *(probed;
  also stated in `rg --help`)*. `foo\n\n` therefore matches everything.
- **An empty file contributes zero patterns.** `-f empty` alone searches
  with no patterns: no output, exit `1`, no error *(probed)*. Combined
  with `-e`, the `-e` patterns simply stand alone.
- **CRLF:** a trailing `\r` before the `\n` is stripped — a pattern file
  containing `foo\r\n` matches the line `foo` under `-F` *(probed)*. Only
  the one trailing CR is stripped; spaces/tabs are never trimmed
  (`foo \n` in the file matches only `foo `) *(probed)*, and `#` lines are
  patterns, not comments *(probed)*.
- Patterns are regexes by default and literals under `-F`, same as `-e`
  *(probed)*. Case flags apply globally (see §1.4).
- A pattern file that does not exist or is a directory is an error, exit
  `2`, no search *(probed)*. The pattern file is read once, up front; it is
  not itself searched unless also named as a path.
- **`-f -` reads patterns from stdin.** Then stdin cannot also be the
  search input: `-f - --with-filename -` errors with exit `2`
  ("attempted to read patterns from stdin while also searching stdin")
  *(probed)*. With `-f -` and no paths, upstream searches the current
  directory recursively (stdin is already consumed, so the usual
  "piped stdin is the input" rule does not apply) *(probed — it walked
  the cwd)*. With `-f -` and explicit file paths, patterns come from
  stdin and those files are searched.
- BOM/NUL bytes in a pattern file are not special-cased upstream in any
  way we could observe: a UTF-8 BOM at the start of the first pattern
  made that pattern match neither the BOM-prefixed nor the plain line
  under `-F` in our probe, and a NUL inside a pattern likewise matched
  nothing (exit `1`, no error). Treat pattern bytes as opaque; do not
  invent BOM stripping. (Our engine is byte-oriented anyway; see §6.)

### 1.3 Interactions with existing flags

| Flag | Interaction (upstream, probed where noted) |
|---|---|
| `-F` | Every pattern (from `-e` and `-f`) is a literal. Span choice is leftmost-first by pattern order (§1.1), **not** longest. |
| `-i` | Applies to all patterns. |
| `-S` | The smart-case decision is over the **union** of all patterns: `-S -e hello -e FOO` is case-sensitive for both; `-S -e hello -e foo` is insensitive for both *(probed, also `docs/step2-analysis/rg-case.md`)*. One uppercase literal anywhere poisons the whole set. |
| `-w` / `-x` | Word/line boundaries wrap **each** pattern: `-x -e foo -e bar` matches lines `foo` and `bar`, not `foobar` *(probed)*. Equivalent to `^(?:foo\|bar)$` / `\b(?:foo\|bar)\b` for selection; span reporting must not include the boundary assertions. |
| `-v` | Inverts the union: a line is printed iff it matches **none** of the patterns *(probed)*. |
| `-c` | Counts matching **lines** once even if several patterns hit the same line: `-c -e foo -e bar` over `foo bar`/`foo`/`baz` prints `2` *(probed)*. |
| `-l`, `-m`, context | Unchanged, applied to the union selection. |
| `-o` | All non-overlapping matches of all patterns, left to right, leftmost-first at equal starts (§1.1). Empty matches print as empty lines and advance one position (today's `print_only` already advances past empty spans; upstream `-o -e ''` on `ab` prints three empty lines). |
| `--color` | Every match span of every pattern is highlighted; adjacent matches from different patterns merge visually (`-e foo -e bar` on `foobar` colours the whole word as one run) *(probed)*. |

### 1.4 Subset implementation shape (constraints from `src/main.prr`)

- **Pattern list storage.** Replace the single G 8/16 pattern with a list
  of (ptr, len) entries in command-line order, plus a count. `-e` entries
  can point into argv (no copy needed, as today); `-f` entries point into
  the pattern-file buffer, which must therefore live for the whole run.
  Reading `-f` files needs the same open/read-all path as `search_file`
  but **without** the binary/hidden/max-filesize skipping — an explicitly
  named pattern file is always read, and a read failure is exit `2`
  before any searching.
- **Regex mode: join, don't loop.** The cheapest correct route is
  upstream's own: build one joined pattern `(?:p1)|(?:p2)|…` and compile
  it once with the existing `rx_compile`. That gives OR selection,
  leftmost-first span choice, and one-bad-pattern-poisons-all for free,
  and `line_match`/`print_only` keep working unchanged. Costs: the joined
  pattern is larger (each pattern grows by 4 bytes), error messages cannot
  name the offending pattern (acceptable — wording is not parity), and a
  pattern containing a top-level `|` is correctly scoped by the `(?:…)`
  wrap. `-w`/`-x` then wrap the joined alternation once
  (`\b(?:…)\b`, `^(?:…)$`) instead of today's single-pattern wrap —
  selection-equivalent, but the span buffer must still report only the
  inner match; verify `rx_find_span_from` does that with the wrap in
  place, as it must already for single-pattern `-w`.
  The alternative (compile each pattern, try each per line) multiplies
  per-line work and makes leftmost-first span arbitration manual; only
  choose it if the joined pattern hits an engine limit (see caps below).
- **Prefilter must be rethought.** `extract_prefilter` derives one
  required literal from the single pattern; with alternation at depth 0
  it already gives up (returns length 0) when it sees a top-level `|`.
  The joined pattern always has top-level `|`, so the prefilter silently
  disables itself — correct but slow. That is the honest Step 3 subset:
  **multi-pattern regex search runs without the required-literal
  prefilter.** Do not "fix" this by picking one pattern's literal; that
  would skip lines matching only the other patterns. A multi-literal
  prefilter (any-of set) is future speed work, measured, not asserted.
  The whole-file prefilter skip in `search_buf` is gated on the same
  length, so it disables consistently.
- **`-F` mode: multi-literal search.** Keep the pattern list; per line,
  find the leftmost match over all literals, ties broken by pattern
  order (first wins, §1.1). `print_only`'s literal branch and
  `line_match`'s `-w` retry loop must be generalised from one
  (ptr, len, table) to the list. An empty literal in the list matches
  every line with an empty span at the current offset. Per-pattern BMH
  tables (`lit_table_banao`) can be built per entry; with many patterns
  that is memory-linear in total pattern bytes, which is fine.
  Note `src/st3_fixed_multi.prr` models leftmost-**longest** — that
  contradicts upstream *(probed)* and must not be wired in unchanged (§6.1).
- **Smart-case:** `pattern_has_upper` must scan the union of all pattern
  bytes (for `-f`, the file's pattern lines). The ASCII byte-scan limits
  from `docs/step2/parity-smart-max.md` §1.3 carry over unchanged.
- **Parsing restructure.** `parse_args` today returns at the first
  positional and treats everything after as paths. With `-e`/`-f`, flags
  and paths interleave in upstream (`rg docs/CLI.md -e pirbaba` works;
  flags may follow positionals generally) *(probed)*. The subset has two
  honest choices: (a) two-pass parse — first pass collects flags and
  patterns wherever they appear (until `--`), positionals collected as
  paths, and if no `-e`/`-f` was seen the first positional is promoted to
  pattern; or (b) keep flags-before-positional parsing and record
  "flags after the first positional are paths" as a named divergence
  (it already is one today for every flag). Option (a) is the parity
  route and also fixes the general case; it must preserve: `--` ends flag
  parsing, `-` alone is a path (stdin), value flags consume the next arg
  verbatim even if it looks like a flag, and unknown flags exit `2`
  wherever they appear before `--`. Whichever is chosen, say so in
  `docs/PARITY.md`.
- **Caps.** Upstream has no small pattern-count limit. The subset must
  name its limits instead of overflowing silently: total joined-pattern
  bytes and pattern count are bounded by allocation (`boraddo`) and by
  `rx_compile`'s AST sizing (`patlen * 32 + 4096` states). If a cap is
  imposed (e.g. max patterns, max total bytes), exceeding it is a usage
  error exit `2`, never truncation to fewer patterns. State the cap in
  `docs/CLI.md` when implemented.
- **`-f -` plumbing.** Reading patterns from stdin must set a flag that
  (i) makes an explicit `-` path an error exit `2`, and (ii) changes the
  no-path default from "search stdin" to "search `.` recursively".
  Today's `run_search` decides stdin-vs-paths purely from `pat_idx`;
  that decision needs the pattern-source information. Searching `.`
  when stdin is a tty is already the documented Step 1 behaviour in
  `docs/CLI.md`; `-f -` makes it unconditional.

---

## 2. `--color WHEN` and `--colors SPEC`

### 2.1 `--color`: when colour is emitted

Values: `never`, `auto` (default), `always`, `ansi`. Forms `--color=WHEN`
and `--color WHEN` both work; the value is consumed verbatim (`--color
foo` tries to parse `foo` as the value and errors) *(probed)*. An
unrecognised value (`--color=bogus`, `--color=ALWAYS` — case-sensitive)
is a usage error, exit `2`, no stdout *(probed)*. Repeated `--color`:
**last wins** *(probed)*.

Decision table *(probed, including pty runs)*:

| Mode | Colour iff |
|---|---|
| `never` | never |
| `always` / `ansi` | always — pipe, file, `NO_COLOR` set, `TERM=dumb` all overridden *(probed)*. On Linux `ansi` ≡ `always`; the difference is Windows-console-only and out of scope. |
| `auto` | stdout is a tty **and** `NO_COLOR` is unset **and** `TERM` is set and not exactly `dumb` |

Details that matter:

- It is **stdout's** tty-ness that counts, not stdin's or stderr's.
  Piping stdout disables `auto` colour even from a terminal.
- `NO_COLOR` presence alone disables `auto` colour, regardless of value —
  including empty (`NO_COLOR=`) *(probed on pty)*. It does **not**
  override an explicit `--color=always` *(probed)*.
- `TERM` unset disables `auto` colour even on a tty *(probed on pty)*;
  `TERM=dumb` likewise. `src/st3_color_auto.prr` models the `dumb` check
  but treats unset `TERM` as "not dumb" — that contradicts upstream and
  must be fixed before wiring (§6.1). The model also needs a
  `term_present` input, not just `term_dumb`.
- Upstream also suppresses colour for `--json`/`--vimgrep` and honours
  hyperlink settings; those flags are missing here, so the rule is
  recorded for their step, not implemented now.
- `-p`/`--pretty` is upstream's alias for `--color=always --heading
  --line-number` *(probed)*. Heading is another slice's surface; if `-p`
  is added here it must not silently omit the heading part. Default:
  leave `-p` unknown (exit `2`) until heading lands, and say so.

Platform needs: tty detection is `ioctl(1, TCGETS=0x5401, buf)` via raw
syscall (modelled in `st3_color_auto.prr`); environment access
(`NO_COLOR`, `TERM`) has **no known Pirbaba std route** in this repo —
argv is raw (`jukti_gona`/`jukti`), and no environ accessor is used
anywhere in `src/`. Probing how to read the environment (initial-stack
`envp` after the argv NULL terminator is the Linux route, but whether
the Pirbaba runtime exposes it is unproven) is a prerequisite for
`auto`; until proven, `--color=auto` cannot be claimed, and the gap is a
Pirbaba problem to log, not to paper over by treating `auto` as `never`
silently. `always`/`never` need no environment and can land first.

### 2.2 What gets coloured, and the exact bytes

Default styles *(probed byte-exact)*: path = magenta, line number =
green, column number = no colour (but see below), match = bold red.
Upstream emits each styled span as `ESC[0m` + one `ESC[<param>m` per
attribute + text + `ESC[0m`. Byte-exact examples (`ESC` = `\x1b`):

```
--color=always 'foo'  on "foo bar foo":
  ESC[0m ESC[1m ESC[31m foo ESC[0m " bar " ESC[0m ESC[1m ESC[31m foo ESC[0m

--color=always -n --with-filename 'foo'  on stdin "foo":
  ESC[0m ESC[35m <stdin> ESC[0m : ESC[0m ESC[32m 1 ESC[0m : ESC[0m ESC[1m ESC[31m foo ESC[0m
```

So: separators (`:`/`-`) are never coloured; every styled element is
reset-wrapped individually, including a leading `ESC[0m` before the
first attribute. `src/st3_color_codes.prr` models the match style as a
single combined `ESC[1;31m` — visually identical, **not** byte-identical
to upstream. If differential tests compare stdout bytes against `rg`
(they should, for `--color=always`), emission must follow upstream's
reset-plus-per-attribute form; otherwise the divergence must be named
and colour cases excluded from `rg_diff.sh` (§6.1).

Coloured elements by mode *(probed)*:

- **Match spans** in normal and `-o` output: every non-empty match.
  Empty matches emit **no** escape at all (`--color=always -e ''` on
  `ab` prints plain `ab`; `-o` prints plain empty lines) *(probed)*.
- **Path prefix** wherever a path is printed: match/context lines, `-l`
  listings, and the path part of `-c` (`ESC[0m ESC[35m <stdin> ESC[0m :1`
  — the count itself is uncoloured) *(probed)*. `<stdin>` is coloured
  like a path.
- **Line number** wherever printed, match and context lines alike;
  context lines get coloured path/line prefixes but their text is
  uncoloured (no match spans) *(probed)*.
- **Column number** (`--column`, missing here): emitted as
  `ESC[0m <digits> ESC[0m` even with the default no-colour style
  *(probed)* — recorded for that flag's step.
- **`-v` output:** no match spans exist, so line text is uncoloured;
  prefixes still colour *(probed)*.
- **Headings** (`--heading`, other slice): the heading path is coloured
  like a path prefix.
- Errors on stderr are never coloured in these probes; colour is a
  stdout-only concern. Exit codes are unaffected by `--color`.

### 2.3 Span plumbing (the real work)

Today `print_line` writes the whole line without knowing match spans;
only `print_only` enumerates spans. Colour therefore requires span
enumeration in the normal printing path:

- For each selected non-context line (and not `-v`, not `-c`/`-l`),
  enumerate non-overlapping match spans left to right — the same
  enumeration `print_only` already does via `rx_find_span_from` /
  literal search — and emit uncoloured gaps and styled spans
  alternately. Adjacent spans (end == next start) may be emitted as
  separate reset-wrapped runs or merged; upstream merges visually but
  the byte stream for `-e foo -e bar` on `foobar` was a single styled
  run *(probed)*, because the joined alternation finds one span
  `foobar`? No — it finds `foo` then `bar`; upstream's printer merges
  adjacent spans into one styled run. Byte-parity tests will catch
  whichever we do; merging adjacent spans is the upstream behaviour.
- Empty spans: skip styling, advance one byte (existing `print_only`
  rule), never loop.
- When colour is off, the printer must not pay for span enumeration:
  keep today's whole-line write. The decision is made once at startup
  (§2.1) and stored in G; `print_line` branches on it.
- Broken-pipe behaviour (`G` offset 280) is unchanged: escapes go
  through the same `out_write` buffer.

### 2.4 `--colors SPEC`: restyling

Grammar: `{type}:{attribute}:{value}` or `{type}:none`, where type ∈
`path|line|column|match`, attribute ∈ `fg|bg|style`. Repeatable;
settings apply iteratively, **last wins per attribute**
(`match:fg:red` then `match:fg:blue` → blue; `match:none` clears all
attributes for that type, and later specs rebuild from empty)
*(probed)*. `--colors` alone does **not** enable colour — with output
piped and no `--color`, output stays plain *(probed)*; it only restyles
colour that `--color` (or tty `auto`) already enabled.

Values *(probed)*:

- `fg`/`bg`: one of `black blue green red cyan magenta yellow white`;
  or a 256-colour number `0`–`255` (decimal or `0x` hex), emitted as
  `ESC[38;5;<n>m` / `ESC[48;5;<n>m`; or truecolor `r,g,b` each
  0–255 (decimal or hex), emitted as `ESC[38;2;<r>;<g>;<b>m` /
  `ESC[48;2;…m`. `match:fg:none` is **invalid** — `none` is only the
  whole-type clear form *(probed)*.
- `style`: one of `nobold bold nointense intense nounderline underline`
  — and nothing else. `italic`, `dimmed`, `blink`, `reverse`, `hidden`,
  `strikethrough` are all rejected upstream *(probed for `italic`)*.
  `intense` brightens a named fg colour (`match:style:intense` turns
  default red into `ESC[38;5;9m`); it has no effect with 256/truecolor
  values. `nobold` removes the default bold from match.
- Emission order within a span is reset, then style attributes, then
  fg, then bg, each as its own `ESC[…m` *(probed: `match:bg:0,128,255`
  with defaults emits `ESC[0m ESC[1m ESC[31m ESC[48;2;0;128;255m`)*.
- Validation is strict and up front: unknown type, unknown attribute,
  unknown colour/style name, out-of-range number (`match:fg:256`),
  or malformed spec (`match` alone) are usage errors, exit `2`, no
  stdout *(probed)*. One quirk: `match:none:extra` is **accepted** and
  acts as `match:none` *(probed)* — upstream parses the `none` form
  leniently. Reproducing the quirk is optional; rejecting it is a named
  divergence if we do.

`src/st3_color_spec.prr` models a different grammar (extra styles,
`fg:none`, no numeric/truecolor values) and must be corrected before
wiring (§6.1).

Subset shape: store per type (path/line/column/match) an fg, a bg, and
style bits (bold, intense, underline), initialised to upstream defaults
(path fg magenta; line fg green; column none; match fg red + bold).
Parse each `--colors` spec into that table at arg-parse time; any parse
failure is exit `2` before searching. Emission builds the escape prefix
per type on demand. This is full-grammar parity — the grammar is small
enough that subsetting it further (e.g. named colours only) would be a
divergence needing its own justification; if numeric/truecolor support
is deferred, `--colors` values using them must error exit `2` (never
silently ignore), and `docs/PARITY.md` must say so.

---

## 3. `-M NUM` / `--max-columns NUM` and `--max-columns-preview`

### 3.1 Upstream semantics

- Omit lines longer than `NUM` **bytes**, replacing them with a notice.
  `NUM = 0` (or flag absent) disables the limit entirely *(probed)*.
  `--max-columns-preview` alone, without `-M`, does nothing.
- **The threshold counts the line terminator.** `-M 5` prints `xfoo\n`
  (4 bytes + newline) but omits `xxfoo\n` (5 + newline); the same
  `xxfoo` as a final line *without* newline is printed, and `xxxfoo`
  without newline is omitted *(probed)*. So the rule is
  `raw_line_length_including_terminator > NUM`, equivalently
  content length `>= NUM` for newline-terminated lines. Tabs count as
  one byte; multi-byte UTF-8 counts by bytes for the threshold
  (`ééfoo` is 7 bytes and is omitted at `-M 7`) *(probed)*. Prefixes
  (path, line number) do not count toward the limit and are still
  printed before the notice: `-nM5` → `1:[Omitted long matching line]`
  *(probed)*.
- **Notice wording depends on colour** *(probed)* — because with colour
  enabled the printer knows the match spans:
  - colour off: `[Omitted long matching line]`, regardless of match
    count;
  - colour on, normal mode: `[Omitted long line with N matches]`
    (`1 matches` — no singular form here);
  - context lines either way: `[Omitted long context line]`;
  - `-v` selected lines: `[Omitted long matching line]` even with
    colour on (no spans to count) *(probed)*.
- **Preview mode** (`--max-columns-preview` with `-M NUM`): print the
  first `NUM` **grapheme clusters** of the line plus a suffix
  *(probed: `-M 5` on `foobarfoo` → `fooba [... omitted end of long
  line]`; `-M 2` on `ééééfoo` and on `中中中中中foo` shows 2 characters,
  and `e`+combining-acute pairs count as one grapheme each)*. Note the
  asymmetry: threshold in bytes, preview in graphemes. Suffix wording
  again depends on colour/spans:
  - colour off: ` [... omitted end of long line]`;
  - colour on, normal mode: ` [... N more match]` / ` [... N more
    matches]`, counting matches **not shown** in the preview (a match
    partially inside the preview counts as shown for its visible part;
    matches entirely beyond the cut are the "more" count) *(probed:
    `foobarfoo` at `-M 5` → styled `foo` + `ba [... 1 more match]`)*;
  - context lines: ` [... omitted end of long line]` either way.
- **`-o` mode:** the limit applies to each **printed match**, not the
  input line: `-M 2 -o '[0-9]+'` on `abc123def456` prints two
  `[Omitted long matching line]` notices; `-M 5 -o foo` on `foobar`
  prints `foo` *(probed)*. With preview, `-M 2 --max-columns-preview -o
  '[0-9]+'` prints `12 [... 0 more matches]` per match *(probed)* — the
  `[... N more matches]` suffix is used in `-o` preview even with
  colour off.
- `-c` and `-l` are unaffected (counts/listings unchanged) *(probed)*.
  Selection, `-m` caps, and exit codes are unaffected: an omitted line
  still counts as a match everywhere it should.
- Forms: `-M NUM`, `-MNUM`, `--max-columns NUM`, `--max-columns=NUM`,
  combined `-nM5`; repeated `-M` is **last wins** *(probed)*.
  Validation: non-numeric, negative, fractional, empty (`--max-columns=`),
  and overflowing values are usage errors exit `2` *(probed)*. A leading
  `+` is accepted upstream (`-M +5` works) *(probed)* — today's
  `parse_num` rejects `+` and also rejects values above 100,000,000;
  both are divergences to fix or name (§6). `--max-columns-preview` /
  `--no-max-columns-preview` toggle; last wins (upstream help).

### 3.2 Subset implementation shape

- Store `max_columns` (0 = off) and `preview` bit in G. The check lives
  in `print_line` and `print_only`, the only two line-emitting paths.
- `print_line` currently receives `llen` with a trailing `\r` already
  stripped by `search_buf`. The threshold needs the **raw** length
  including terminator: `search_buf` must pass raw length (content +
  `\r` if present + `\n` if present) alongside the stripped length, or
  the boundary cases in §3.1 will be off by one/two. This is the
  easiest place to silently diverge; the test matrix pins it.
- Notice/preview selection needs to know: is this a context line
  (`is_match == 0` already passed), is colour on, and — for the colour
  wordings — the match count / hidden-match count. That requires the
  same span enumeration as colour printing (§2.3). Honest subset
  options: (a) implement both wordings, counting spans when colour is
  on; or (b) always emit the colour-off wording and record
  "`--color=always -M` notice wording differs from upstream" as a named
  divergence. Option (a) is preferred since span enumeration is being
  built anyway; the count is a by-product.
- Preview truncation: upstream counts grapheme clusters. The subset
  engine is byte-oriented; counting UTF-8 scalar values (lead bytes)
  matches upstream on precomposed text and CJK/emoji but diverges on
  combining sequences and ZWJ clusters. Byte-count truncation would
  additionally split multi-byte characters and emit invalid UTF-8.
  Recommendation: truncate on scalar boundaries (never split a UTF-8
  sequence; invalid bytes count as one unit each), name the
  grapheme divergence in §6. `src/st3_max_columns.prr`'s model already
  assumes grapheme counting by the caller — the caller is where the
  subset limit lives.
- Preview + colour: spans inside the preview are styled, the suffix is
  not; a span straddling the cut is styled up to the cut *(probed
  shape)*. Preview without colour never styles.

---

## 4. `--max-filesize NUM[SUFFIX]`

### 4.1 Upstream semantics

- Ignore files larger than the limit **during directory traversal**.
  The boundary is inclusive: a file whose size equals the limit is
  searched; one byte over is skipped *(probed with exact sizes)*.
  Skipping is silent — no message, and exit code is whatever the
  remaining search yields (`1` if nothing matched) *(probed)*.
- **Explicitly named files override the limit.** `--max-filesize 0
  pirbaba docs/CLI.md` still searches the file *(probed)*, exactly like
  ignore/glob overrides. Stdin is likewise unaffected, whether implicit
  or explicit `-` *(probed)*. The limit applies to files found by
  walking a directory (including the implicit cwd walk), and to
  `--files` listing from a directory; `--files` on an explicit file
  lists it regardless *(probed)*. (`--files` itself is another slice;
  the interaction is recorded here.)
- It does not apply to directories themselves (a large directory is
  still descended), to pattern files (`-f`), or to ignore files.
- Grammar: decimal digits with an optional single suffix `K`, `M`, or
  `G`, multipliers **1024-based** (`9K` = 9216: a 9020-byte file is
  searched at `9K` but skipped at `9000`) *(probed)*. Suffixes are
  **uppercase only**: `10k`, `10KB`, `1T`, `1.5K`, `+10K`, `-1`, empty,
  and non-numeric values are all usage errors exit `2` *(probed)*.
  `src/st3_max_filesize.prr` accepts lowercase suffixes — contradicts
  upstream, fix before wiring (§6.1).
- `0` is legal: in a walk, only empty files are searched (explicit
  files still override) *(probed)*. Repeated flag: **last wins**
  *(probed shape; verify in tests)*. Overflow beyond u64 is a usage
  error exit `2` *(probed)*; the subset's i64 `songkhya` makes values
  above i64 max an error here while upstream accepts up to u64 — the
  same documented limit as `-m` overflow, provided it errors rather
  than wraps. The probe module's 1024G cap is stricter than both;
  either raise it to i64 max or name the cap as a divergence.
- Symlinks: with `--follow`, the limit applies to the **target's** size
  (the file actually read). Without `--follow`, symlinked files in a
  walk are not searched anyway (Step 2 behaviour). A file that grows
  between stat and read is searched on its stat size decision —
  upstream has the same race; do not re-check after reading and
  retroactively discard matches.

### 4.2 Subset implementation shape

- `stat_full` must also extract `st_size` (x86_64 `struct stat` offset
  48, word 6 of the buffer it already reads) into the info block. This
  is arch-specific like the existing dev/ino/mode offsets; note it next
  to them. No new syscall is needed.
- The gate belongs in `collect_dir` where walked files are pushed
  (`paths_push(..., explicit=0)` sites, including the `--follow`
  symlink-file site): stat the candidate, skip the push if
  `size > limit`. That keeps explicit paths (pushed with `explicit=1`
  in `run_search`) and stdin untouched by construction, and avoids
  reading oversized files at all — which is the point of the flag
  (today `search_file` reads whole files into memory; see
  `docs/step2/robust-huge.md`). Gating in `search_file` instead would
  need the explicit flag threaded through and would still be correct,
  but collect-time gating also makes a future `--files` mode inherit
  the behaviour for free.
- Cost: one extra `stat` per walked file when the flag is set (only
  then — do not stat unconditionally and slow the default walk).
  `--follow` already stats; reuse that result where present.
- Store the limit in G with `-1` = unset (distinct from `0`), parsed by
  a dedicated size parser (digits + optional `K|M|G`, overflow-checked
  multiplication), not by `parse_num` (which rejects suffixes and caps
  at 100,000,000).

---

## 5. Exit codes and error summary

All new validation failures are usage errors: message to stderr, exit
`2`, no stdout, no searching. That covers: missing `-e`/`-f`/`-M`/
`--color`/`--colors`/`--max-filesize` values, bad `--color` value, bad
`--colors` spec, bad `-M`/`--max-filesize` numbers, unreadable/missing/
directory pattern file, regex parse error in any pattern, and `-f -`
combined with searching stdin. Search outcomes keep the Step 1/2
contract: `0` match, `1` no match (including zero-pattern `-f` and
all-files-skipped `--max-filesize`), `2` error, with `2` taking
precedence over matches found in other paths.

## 6. Subset divergences (named, not hidden)

### 6.1 Probe-module conflicts the integrator must resolve

These `src/st3_*.prr` models contradict upstream as probed above.
Wiring them in unchanged would bake in divergences that look like
bugs; fix the model or record the divergence in `docs/PARITY.md`:

| Module | Model says | Upstream (probed) |
|---|---|---|
| `st3_pattern_file` | empty pattern-file lines are dropped; empty file alone is an error | empty line = empty pattern, matches every line; empty file = zero patterns, exit `1`, no error |
| `st3_fixed_multi` | `-F` multi-pattern span choice is leftmost-longest | leftmost-first by pattern order (`-e foo -e foobar` → `foo`) |
| `st3_color_auto` | unset `TERM` is "not dumb" (colour allowed on tty) | unset `TERM` suppresses `auto` colour |
| `st3_color_codes` | match style is one `ESC[1;31m` | `ESC[0m ESC[1m ESC[31m … ESC[0m` per span |
| `st3_color_spec` | styles include italic/dimmed/blink/reverse/hidden/strikethrough; `fg:none` valid; no numeric colours | only nobold/bold/nointense/intense/nounderline/underline; `fg:none` invalid; 256/truecolor values valid |
| `st3_max_filesize` | lowercase `k/m/g` suffixes accepted; cap 1024G | uppercase only, lowercase is exit `2`; u64 range (i64 here) |

### 6.2 Deliberate subset limits

- **Regex subset applies to every pattern.** `-e`/`-f` patterns get the
  Step 1/2 engine (ASCII classes/folding, no Unicode properties, no
  lookaround/backreferences). A pattern upstream accepts may error or
  match differently here; that is the existing regex divergence,
  multiplied by pattern count, not a new one.
- **No required-literal prefilter for multi-pattern regex** (§1.4):
  correct results, slower. Speed claims wait for benchmarks.
- **Smart-case is the ASCII byte scan** over the union of patterns
  (§1.3), with the divergences already tabled in
  `docs/step2/parity-smart-max.md` §1.3.
- **Flags after positionals:** either implemented (two-pass parse,
  §1.4) or named as divergence. Silently treating a later `-e` as a
  path is the failure mode to avoid — it produces a confusing
  "no such file" instead of searching.
- **`--color=auto` depends on environment access** (§2.1). Until the
  environ route is proven in CI, `auto` is unclaimed; `always`/`never`
  are implementable now. `ansi` is accepted and treated as `always`
  (Linux-only target).
- **Colour byte stream:** upstream's reset-per-attribute emission is
  the target (§2.2). Any shortcut (combined SGR params, no leading
  reset, unmerged adjacent spans) is a byte-level divergence that
  excludes colour cases from differential testing until fixed.
- **`-M` preview counts scalars, not graphemes** (§3.2); combining/ZWJ
  sequences preview longer than upstream. Threshold byte counting is
  exact.
- **`-M` colour-on notice wording** (§3.1): implement both wordings or
  name the divergence; do not emit the colour-off wording under
  `--color=always` and call it parity.
- **Numeric parsing:** `parse_num`'s `+`-rejection and 100,000,000 cap
  (§3.1) and i64-vs-u64 overflow (§4.1) are divergences unless the
  parsers are fixed. Erroring is acceptable; wrapping/truncating is not.
- **`--colors` grammar** is full-parity as specified (§2.4) or the
  deferred parts error exit `2` and are named. `match:none:extra`
  leniency is optional.
- **Caps** on pattern count/total bytes, if imposed, error exit `2`
  and are documented (§1.4). `--max-filesize` cap likewise (§4.1).
- Out of scope here, recorded for their slices: `--heading`/`-p`
  interplay, `--column` colour, `--json`/`--vimgrep` colour
  suppression, hyperlinks, `--files` + `--max-filesize` (interaction
  noted in §4.1), config-file defaults for any of these flags
  (`RIPGREP_CONFIG_PATH` remains missing per `docs/PARITY.md`).

## 7. Test matrix

Exact stdout (bytes, including escapes where colour is on) + exit code
each, in the style of `tests/cases/46`–`60`; differential checks against
real `rg` via `scripts/rg_diff.sh` where the subset claims agreement
(colour cases need `--color=always` on **both** sides and no
`--color=never` normalisation — the script's rg-side flags must be
adjustable per case, or colour cases live as golden-output cases only).

**`-e` / `-f`**

1. `-e foo -e bar` union; line matching both printed once; `-c` counts
   it once; `-v` prints only lines matching neither.
2. Positional-is-path: `-e foo somefile` searches `somefile`;
   `-e foo missing` exits `2`.
3. Forms: `-efoo`, `--regexp=foo`, `--regexp foo`, `-ne foo`, `-en`
   (pattern `n`), `-e -foo` dash pattern, `--regexp=` empty pattern.
4. `-o` order: `-e foo -e foobar` → `foo`; reversed → `foobar`; same
   under `-F`; interleaved `-e '[0-9]+' -e foo` enumeration.
5. `-F -e 'a.c' -e 'x*'` literals; `-w`/`-x` with two patterns;
   `-S -e hello -e FOO` sensitive union, `-S -e hello -e foo`
   insensitive union.
6. Bad pattern among good: `-e foo -e '['` exit `2`, empty stdout.
   Missing value: `-e`, `-f`, `--regexp` at end exit `2`.
7. `-f` file: two patterns; no trailing newline; empty line matches
   all; empty file alone exit `1` no output; empty file + `-e` works;
   CRLF pattern file; trailing-space pattern preserved; `#` pattern
   literal; missing file and directory as `-f` exit `2`; `--file=`
   exit `2`.
8. `-f` + `-e` + second `-f` union in order (`-o` order across
   sources); `-F -f` literals.
9. `-f -` with explicit file paths (patterns from stdin); `-f -` with
   explicit `-` path exit `2`; `-f -` no paths searches cwd fixture
   tree (not stdin).

**`--color` / `--colors`**

10. `--color=always` golden bytes: match spans (two in one line),
    `-n` + path prefix, context prefixes uncoloured text, `-o`, `-l`,
    `-c` path-only colour, `-v` no span colour, empty pattern no
    escapes, adjacent-pattern spans merged.
11. `--color=never` and piped `--color=auto` byte-identical to Step 2
    output. Last-wins: `always` then `never` and reverse.
    `--color=bogus`, `--color=ALWAYS`, `--color` consuming `foo` as
    value: exit `2`.
12. `auto` on a pty (CI permitting): tty + `TERM=xterm` colours;
    `TERM=dumb`, `TERM` unset, `NO_COLOR=1`, `NO_COLOR=` do not;
    `--color=always` overrides all three suppressors. If pty testing
    is unavailable in CI, these stay unverified and are labelled so.
13. `--colors`: `match:fg:magenta`, `line:bg:yellow`, `path:none`,
    iterative override, `match:none` then `match:style:underline`,
    `match:style:nobold`, `match:style:intense`, 256-colour
    (`match:fg:196`, `match:fg:0x10`), truecolor
    (`match:bg:0,128,255`); `--colors` without `--color` on a pipe
    stays plain.
14. `--colors` validation exit `2`: unknown type/attribute/colour/
    style, `match:fg:none`, `match:fg:256`, bare `match`.

**`-M` / `--max-columns`**

15. Boundary: `-M 5` prints `xfoo`, omits `xxfoo\n`, prints final
    unterminated `xxfoo`, omits unterminated `xxxfoo`; `-M 0` disables;
    tab and multi-byte threshold counting.
16. Notices: colour-off wording; `--color=always` wording with match
    counts (1 and 3); context wording both colour modes; `-v`
    wording; prefix + line number still printed.
17. Preview: first-N truncation + suffix, colour-off and colour-on
    (`[... 1 more match]` singular, `[... 0 more matches]`),
    match-beyond-preview, context preview, UTF-8 scalar truncation
    (no split sequences).
18. `-o` with `-M` on match length, with and without preview.
19. Forms/validation: `-M5`, `--max-columns=5`, `-nM5`, last-wins,
    `-M abc`/`-M -1`/`--max-columns=`/overflow exit `2`; `-M +5`
    behaves as decided in §6.2, tested either way. `-c`/`-l`
    unaffected; `-m` interaction (omitted line still counts).

**`--max-filesize`**

20. Walk boundary: file exactly at limit searched, one byte over
    skipped silently, exit codes `0`/`1` accordingly; `0` skips all
    non-empty walked files.
21. Explicit file and stdin override at `--max-filesize 0`; directory
    argument still descended; pattern file not gated.
22. Suffixes: `9K` = 9216 boundary case, `1M`, `1G`; validation
    exit `2`: `10k`, `10KB`, `1T`, `1.5K`, `+10K`, `-1`, empty,
    overflow. Last-wins.
23. `--follow` symlinked file gated by target size (with the Step 2
    symlink fixtures).

**Composition**

24. `-e` + `--color=always` + `-M` together (span counting in the
    omission notice across patterns); `-f` + `-F` + `-S`;
    `--max-filesize` + `-e` in a walked tree; unknown flags still
    exit `2` in the presence of all of the above; `--help` lists the
    new flags in the same change that implements them.

## 8. Acceptance

This slice is done when, on one commit with CI green:

- `-e`/`-f`, `--color`/`--colors`, `-M`/`--max-columns`
  (+ `--max-columns-preview`), and `--max-filesize` behave per §1–§4
  within the §6 subset, including positional-is-path, pattern order,
  empty-pattern/empty-file rules, colour decision table, exact escape
  bytes, `-M` threshold/notice/preview rules, and `--max-filesize`
  walk-only gating with explicit override;
- the §6.1 probe-module conflicts are resolved in code or recorded as
  divergences — none silently wired in;
- §7 cases are in tree and pass, with pty/`auto` cases either passing
  or explicitly labelled unverified;
- `docs/CLI.md` and `docs/PARITY.md` are updated in the same change:
  the four flag groups leave the missing list, subset limits from §6.2
  are stated there, not only here;
- no other flag's behaviour changed — in particular single-positional
  pattern search, `--` handling, and unknown-flag exit `2`.

Until then: **unverified**, and `-e`/`-f`/`--color`/`--colors`/`-M`/
`--max-filesize` remain `missing` in the parity matrix no matter what
this spec says.
