# Step 2 Parity — Context Lines, Format, and Separators

Scope: `-A` / `-B` / `-C` context output and every separator that touches
it, measured against reference ripgrep behaviour. This is a **spec for
Step 2**, not a claim that pirbaba-ripgrep already does all of it.
Written is not working; each row is unverified until CI is green on the
exact commit.

Reference measurements below were taken 2026-12-20 against the locally
installed `rg 14.1.0` (`/usr/bin/rg`), non-tty stdout (piped), default
regex engine, `-j1` wherever multi-file order mattered. Re-check against
the pinned reference version before claiming parity in a release note;
context/separator semantics are long-stable upstream, but the version
actually measured is the one named here.

## 1. Flags

| Flag | Long form | Meaning |
|---|---|---|
| `-A NUM` | `--after-context=NUM` | Print `NUM` lines after each matching line |
| `-B NUM` | `--before-context=NUM` | Print `NUM` lines before each matching line |
| `-C NUM` | `--context=NUM` | Print `NUM` lines before **and** after each match |
| — | `--context-separator=SEP` | Group separator string (default `--`) |
| — | `--no-context-separator` | Print no group separator at all |
| — | `--field-match-separator=SEP` | Field delimiter on matching lines (default `:`) |
| — | `--field-context-separator=SEP` | Field delimiter on context lines (default `-`) |
| — | `--passthru` | Print every line; matches and context distinguished only by field separator |

Accepted value forms in ripgrep: `-A1`, `-A 1`, `-nA1` (value consumes
the rest of the combined short flag), `--after-context=1`,
`--after-context 1`. `NUM` is a non-negative integer; `+1` and `01` are
accepted upstream. A negative, non-numeric, missing, or overflowing
value (`-A -1`, `-A foo`, `-A1x`, `-A 99999999999999999999`) is a usage
error: message on stderr, nothing on stdout, exit `2`.

### Precedence (order-independent, except repeats)

- `-A` and `-B` **partially override** `-C`, regardless of order:
  `-C2 -A0` and `-A0 -C2` both mean before=2, after=0.
  `-A5 -C1` means before=1, after=5.
- Repeating the same flag: last wins (`-A1 -A2` → after=2;
  `-C1 -C2` → context=2).
- Any of `-A`/`-B`/`-C` — even with value `0` — overrides
  `--passthru` (`--passthru -A0` prints matches only).
- `--context-separator` vs `--no-context-separator`: last one given
  wins, in either order.

## 2. Which lines print (window semantics)

For a match on line `m` with before=`B`, after=`A`, the printed window
is lines `[m-B, m+A]`, clipped to `[1, last_line]`:

- Clipping at BOF/EOF invents nothing: a match on line 1 with `-B5`
  prints no before-context; a match on the last line with `-A5` prints
  no after-context. Oversized `NUM` is legal and simply clips.
- Windows from different matches are **unioned**: overlapping or
  exactly-touching windows merge into one contiguous group. Touching
  means no omitted line between them (e.g. matches on lines 1 and 4
  with `-C1` print lines 1–4 contiguously, no separator).
- Every line prints **at most once**, in file order. A line that is a
  match is always printed as a match line, even when it also falls
  inside another match's context window — match classification wins
  over context classification, never the reverse.
- Context lines never create a match: a file with no matching line
  prints nothing (no context, no separator), and exit codes are
  unchanged by context (`0` match / `1` no match / `2` error, `2`
  taking precedence as in Step 1).

## 3. Line format and field separators

Each printed line is zero or more prefix fields followed by the line
text. **Every** field delimiter on a line uses the same separator,
chosen by line kind:

- matching line: `--field-match-separator`, default `:`
- context line: `--field-context-separator`, default `-`

```
path:line:text        match,   with path and -n
path-line-text        context, with path and -n
line:text             match,   stdin / no path, with -n
line-text             context, stdin / no path, with -n
path:text             match,   with path, no -n
path-text             context, with path, no -n
text                  either,  no path and no -n (indistinguishable)
```

Rules that follow from this:

- With neither path nor line number, no field separator appears at
  all; match and context lines are bare text. This is upstream
  behaviour, not a bug.
- Column (`--column`, `--vimgrep`) appears only on match lines
  (`path:3:1:MATCH` vs context `path-2-text`): context lines have no
  submatch, so no column field. Byte offset (`-b`/`--byte-offset`)
  appears on both kinds, delimited by the kind's separator
  (`3-3-a2`, `3:6:MATCH1`, `4-13-a4`).
- Custom field separators may be empty or multi-byte
  (`--field-match-separator '|'` → `f.txt|3|MATCH1`;
  empty → `3MATCH1`). Escape sequences are interpreted: `\t`, `\n`,
  `\x7F` etc. become the named bytes; an unrecognised escape stays
  literal (`\q` prints as `\q`). Field separators apply even without
  any context flag (match separator on plain match output).
- `--null`/`-0` replaces only the delimiter **after the path** with a
  NUL byte; remaining fields still use the field separator
  (`f.txt\0 3:MATCH1`, `f.txt\0 2-a2` with `-n`).

### Known Step 1 divergence: path prefix

ripgrep suppresses the path prefix for a single explicit file and for
stdin (unless `--with-filename`, multiple paths, or a directory);
stdin is labelled `<stdin>` only when a filename is forced.
pirbaba-ripgrep Step 1 prints the path for every file, single or not,
and no prefix for stdin — and the Step 2 context tests
(`tests/cases/35_context_after.sh`, `36_context_before.sh`,
`37_context_both_sep.sh`) encode `path:line:text` / `path-line-text`
for a single explicit file. Step 2 context must follow the existing
prefix rule so those tests stay meaningful; filename-suppression
parity is a separate change that must update the tests and this
document together. Do not "fix" it inside the context work.

## 4. Group separator (`--`)

Between two printed groups that are **not contiguous** (at least one
line omitted between them), ripgrep prints the context separator on
its own line, default `--`:

```
2-a2
3:MATCH1
4-a4
--
6-a6
7:MATCH2
8-a8
```

Exact rules, all measured:

- No separator before the first group or after the last group.
- No separator between merged/touching groups (Section 2).
- The separator also appears **between files**: with context enabled
  and the default (non-heading) format, the last group of one file and
  the first group of the next file are separated by `--`, even though
  each file internally has a single group. A file with no match
  contributes no group and no separator.
- With `--heading`, there is **no** `--` between files; instead each
  file's path prints on its own line above its groups, files are
  separated by one blank line (not before the first, not after the
  last), and `--` still separates non-contiguous groups within a
  file. Heading is also ripgrep's default on a tty; pirbaba-ripgrep
  has no tty/colour behaviour in Step 2 scope.
- `--context-separator '==='` prints `===` on its own line.
  `--context-separator ''` prints a **blank line** (the line break is
  still emitted). `--no-context-separator` prints nothing — groups
  run together with no marker. These are three distinct behaviours;
  do not collapse empty-string into disabled.
- Escape sequences in the separator are interpreted (`\t--` prints a
  tab then `--`; `X\nY` prints two lines, `X` and `Y`), then one
  terminating newline is added.
- The separator is emitted only when context is actually in effect
  (before+after > 0). No context flag, or `-C0`/`-A0`/`-B0` alone,
  means no separator anywhere, including between files.
  `--context-separator` given without a context flag has no effect.

## 5. Interactions with other modes

Measured upstream; Step 2 only needs the rows for flags it ships, but
none of these may be silently contradicted later.

| Mode | With context |
|---|---|
| `-c` / `--count`, `--count-matches` | Context ignored entirely; counts only, no separators |
| `-l` / `--files-with-matches` | Context ignored; path list only |
| `-o` / `--only-matching` | Context lines print in full; each match prints only the matched text, once per occurrence on the line, context not repeated per occurrence |
| `-v` / `--invert-match` | Roles swap: non-matching lines are the "matches" (`:`), matching lines become their context (`-`) |
| `-m NUM` / `--max-count` | After-context of the last allowed match still prints in full |
| `-r` / `--replace` | Replacement applies to match lines only; context prints verbatim |
| `--passthru` | Every line prints, match `:` / context `-`, no group separators (nothing is omitted); overridden by any `-A`/`-B`/`-C`, even `0` |
| `--json` | Context lines are `{"type":"context",...}` events with `"submatches":[]`, interleaved in line order; no `--` separator events |
| `--stats` | Context output first, then a blank line and the stats block; context lines do not count as matches/matched lines |
| Binary files | Context changes nothing about binary policy: files skipped as binary stay skipped with no context output; Step 2 must not alter the Step 1 explicit-binary divergence either way |

## 6. Byte-level edges

- Line text prints verbatim, including a trailing `\r` on CRLF files
  (context and match alike); `--crlf` affects matching, not the
  printed bytes in these cases.
- A final line without a trailing newline still prints, with a
  newline added — as match or as context.
- Empty context/match lines print as prefix + separator + nothing
  (`1-`, `2:MATCH`, `3-`); they are never dropped.
- Within a file, output order is strictly line order. Across files,
  upstream order is parallel/nondeterministic unless `-j1` or
  `--sort`; pirbaba-ripgrep's deterministic explicit/sorted order is
  an acceptable divergence, but differential tests against `rg` must
  use a single file, `-j1`, or sorted comparison — never raw
  multi-file byte comparison.

## 7. Step 2 tiers

**Must (core context parity):** `-A`/`-B`/`-C` with attached and
separate values, window union/clip/dedup, match-wins classification,
`:`/`-` field separators under the existing path-prefix rule, `--`
group separator including between files, `-C0` = no context and no
separator, usage errors exit `2`, exit codes unchanged. Cases 35–37
cover the centre of this; they do not yet cover touching/overlapping
`-A`/`-C` groups, multi-file separators, or BOF/EOF clipping for
`-C`.

**Should (separator parity):** long forms
`--after-context`/`--before-context`/`--context`,
`--context-separator` (including empty-string blank line),
`--no-context-separator`, `--field-match-separator`,
`--field-context-separator`, `-A`/`-B`-over-`-C` precedence
regardless of order, last-repeat-wins.

**Later (named, not Step 2):** `--passthru`, `--heading` and tty
defaults, colour, `--column`/`--vimgrep`/`-b` fields, `--null`,
`--json` context events, filename-suppression parity (Section 3).

## 8. Acceptance checklist for the integrator

Each item is a byte-exact stdout + exit-code case against the
reference behaviour above:

1. `-C1 -n` two separated groups: `--` between, none at ends.
2. Touching windows (gap exactly filled by context): no `--`.
3. Overlapping windows, match inside another's context: printed
   once, as a match line.
4. Match on first line `-B2`, match on last line `-A2`, oversized
   `-C100`: clipped, no invented lines.
5. `-A0`/`-C0`: matches only, no separator, also across two files.
6. Two files, one group each, `-C1`: `--` between files; a no-match
   file between them adds nothing.
7. `-C2 -A0` equals `-A0 -C2`; `-A1 -A2` equals `-A2`.
8. `-A -1`, `-A foo`, `-A1x`: exit `2`, empty stdout.
9. Stdin `-B2 -n`: `line-text` context, `line:text` match, no path.
10. No match with `-C3`: empty stdout, exit `1`.
11. (Should tier) `--context-separator ''` blank line vs
    `--no-context-separator` nothing vs custom `===`.
12. (Should tier) `--field-match-separator '|'` /
    `--field-context-separator '~'` on every field; empty separators.
