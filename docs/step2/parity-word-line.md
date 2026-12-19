# Step 2 Parity — `-w` / `--word-regexp` and `-x` / `--line-regexp` vs `rg`

> **Status: written, not verified.** As read for this note, `src/main.prr`
> parses `-w`/`--word-regexp` (flag bit 32) and `-x`/`--line-regexp`
> (bit 64), short clusters included (`-wn`, `-nw`), and implements them
> as described in §3. The behaviour is pinned only for the common cases
> by `tests/cases/31_word_regexp.sh`, `tests/cases/32_line_regexp.sh`,
> and four `scripts/rg_diff.sh` rows (`word-regexp`, `word-fixed`,
> `line-regexp`, `word-count`). One blocker as read: `src/main.prr`
> imports and selftests `st2_wordbound`, but no `src/st2_wordbound.prr`
> exists in the tree, so the build itself is unproven until that module
> lands or the import is removed. Nothing here is a working claim until
> the cases and a differential run pass in CI on the exact commit (CI is
> the judge; no local build is proof). Reference behaviour was probed
> against the locally installed `rg` (ripgrep 14.1.0) with
> `--no-config`; re-probe before quoting it against a different `rg`
> version. Rows labelled "code-derived" are read off `src/main.prr`,
> not observed from a built binary.

## 1. What the two flags mean in `rg`

### `-w`: half-boundaries, not `\b…\b`

`rg --help` is explicit: `-w` surrounds the pattern with
`\b{start-half}` and `\b{end-half}`, **not** with plain `\b`. The
definition that follows from the half-boundaries, and that probing
confirms, is a condition on the match's neighbours only:

```text
match [s, e) on a line is a -w match iff
    (s == 0        or line[s-1] is not a word character)
and (e == len(line) or line[e]   is not a word character)
```

Nothing is required of the match's own first or last character. For a
pattern whose matches start and end with a word character (`cat`,
`[0-9]+`, `\w+`, `c.t`) this coincides with `\b(?:pat)\b`, which is why
the common case is easy. For a pattern with a non-word edge it does
not:

| Pattern | Line | `rg -w` | `\b(?:pat)\b` would say |
|---|---|---|---|
| `cat` | `a cat sat`, `cat-cat`, `(cat)` | match | match |
| `cat` | `concatenate`, `cat123`, `_cat_` | no | no |
| `-cat` | `-cat` | match | no (no boundary before `-` at line start) |
| `-cat` | `x-cat` | **no** (neighbour `x` is a word char) | match (boundary between `x` and `-`) |
| `cat-` | `cat-` | match | no |
| `cat-` | `cat-x` | **no** | match |
| `!!!` | `a !!! b` | match | no (no boundary either side) |
| `!!!` | `x!!!x` | **no** | no |
| `cat\|dog!` | `dog!`, `a cat b` | match | `dog!` no |
| `cat\|dog!` | `xdog!`, `dog!x` | no | `xdog!` match |
| `` (empty) | `-cat`, `cat-`, ` cat `, ``, `!!!`, `x!!!x` | match | no |
| `` (empty) | `cat`, `concatenate` | no | match (at a word boundary) |

The empty-pattern row is the purest statement of the rule: `rg -w ''`
selects exactly the lines containing a position flanked by non-word
characters (or line edges) on both sides — an empty line qualifies, a
bare word does not.

The same neighbour rule applies under `-F`: `rg -F -w -- -cat` matches
`-cat` and not `x-cat`; `rg -F -w !!!` matches `a !!! b`, not `x!!!x`.
`-w` does not change what the pattern matches, only which matches
count; where several matches are possible at one place, a shorter one
that satisfies the neighbour rule wins over a longer one that does
not (`rg -o -w 'cat-?'` on `cat-x` prints `cat`; `rg -o -w -- '-?cat'`
on `x-cat` prints `cat`, not `-cat`).

### `-x`: the whole line participates

`rg --help`: `-x` is "equivalent to surrounding every pattern with `^`
and `$`". The non-capturing group matters: `-x 'cat|dog!'` matches the
lines `cat` and `dog!` and nothing longer, and `-x 'cat|catdog'`
matches both `cat` and `catdog` (under `-o`, the full line is
printed). Padding, affixes and case variants do not match
(` hello`, `hello `, `hello.`, `Hello` for `-x hello`); duplicates are
kept, in order. `-x ''` matches empty lines only. Under `-F`, `-x` is
exact whole-line equality of the literal (case folding aside).

### `-w` and `-x` override each other — last one wins

Each flag's help says it "overrides" the other, and probing confirms
order decides, including inside a short cluster:

| Invocation | Meaning in `rg` |
|---|---|
| `-w -x cat`, `-wx cat` | whole-line (`cat` line only) |
| `-x -w cat`, `-xw cat` | whole-word (`a cat sat` also matches) |

There is no `--no-word-regexp` / `--no-line-regexp` in `rg` 14.1.0
(both are unrecognised, exit 2), and `--word-regexp=true` is likewise
an error (exit 2). The override is the only way to switch.

## 2. Scope of the Step 2 subset

In scope, and already the shape of the implementation:

- `-w`, `--word-regexp`, `-x`, `--line-regexp`, in short clusters with
  the other boolean flags (`-wn`, `-nw`, `-wx`, `-xw`), before the
  pattern; a pattern starting with `-` still needs `--`
  (`-w -- -cat`).
- Regex patterns from the Step 1/2 subset (`docs/REGEX_SUBSET.md`),
  and `-F` fixed strings, under both flags.
- Composition with `-n`, `-c`, `-l`, `-v`, `-o`, `-i`, `-S`, context
  `-A/-B/-C`, `-m/--max-count`, recursion, stdin — §5.
- Exit codes unchanged: 0 if at least one line is selected, 1 if none,
  2 on error (unknown flag, `--word-regexp=true`, invalid pattern).

Out of scope / `missing`, not to be silently approximated: Unicode
word characters (§4.5), `--crlf` (its absence is itself a divergence,
§4.4), multiple `-e` patterns under `-w`/`-x` (each pattern would need
its own wrap), `-U`/`--multiline` whole-line semantics, `--column` /
`-b` match offsets under `-w`/`-o`, colour, `--json`, `-r`/`--replace`
under `-w` (the replacement applies to the inner match, so span
exactness matters there too).

## 3. How it is implemented today (as read)

All in `src/main.prr`; flag bits 32 (`w`) and 64 (`x`) in the state
buffer, set by `short_flag_bit` / the long-flag chain in `parse_args`.
Neither flag clears the other.

- **Regex path** (`setup_search`): the pattern text is rewritten
  before compilation — `-w` compiles `\b(?:pat)\b`, `-x` compiles
  `^(?:pat)$`. If both bits are set, the `-x` rewrite is built from
  the *original* pattern and replaces the `-w` one, so `-x` wins
  regardless of order. The required-literal prefilter is extracted
  from the original pattern, which stays valid: a `-w`/`-x` match
  still contains whatever literal the bare pattern required.
- **Fixed-string path** (`line_match`): `-x` is length equality plus
  a literal hit at offset 0; `-w` scans literal occurrences and
  accepts the first whose neighbours pass `word_boundary_ok` — which
  is exactly the §1 neighbour rule over ASCII word bytes
  (`case_is_word`: `[A-Za-z0-9_]`, bytes ≥ 128 never word). An empty
  fixed pattern returns "match" before either check (§4.3).
- **`-o` path** (`print_only`): regex spans come from the wrapped
  program, so the zero-width `\b`/`^`/`$` never appear in the printed
  span; `-x -o` prints the whole line once. The `-F` branch re-checks
  `word_boundary_ok` per occurrence (advancing one byte past a
  rejected occurrence, so `catcat cat` still yields the final `cat`)
  and rejects `-x` lines of the wrong length; an empty fixed pattern
  prints an empty match at every position, ignoring both flags.
- **Selection**: `search_buf` computes `matched` per line, inverts it
  under `-v`, and everything downstream (count, `-l`, context ring,
  `-m`, printing) consumes that one boolean. `-w`/`-x` therefore
  compose with the rest of the surface by construction; §5 records
  where that composition matches `rg` and where it inherits a known
  gap from another flag.

## 4. Divergences, ranked

### 4.1 Override order: `-x -w` / `-xw` (code-derived)

`rg` takes the last of the two flags (§1). Here both bits stay set
and `-x` wins unconditionally (regex wrap replacement; `-F`
whole-line check first). So `-x -w cat` and `-xw cat` select only the
bare `cat` line here, where `rg` selects every whole-word line.
`-w -x` / `-wx` happen to agree. Fix: at parse time, setting one bit
clears the other — in cluster order, so `-xw` ends as word and `-wx`
as line. This is the cheapest divergence to close and the most
surprising to a user, since the flags parse fine and silently mean
the other thing.

### 4.2 Regex `-w` is `\b…\b`, not half-boundaries (code-derived)

The wrap in `setup_search` implements the wrong rule for any pattern
whose match can start or end with a non-word character — the whole
right-hand column of the §1 table. Both directions occur: false
negatives (`-w -- -cat` on `-cat`, `-w !!!` on `a !!! b`,
`-w 'cat|dog!'` on `dog!`) and false positives (`-w -- -cat` on
`x-cat`, `-w cat-` on `cat-x`, `-w 'cat|dog!'` on `xdog!`). Under
`-o` the span is wrong too (`-o -w -- '-?cat'` on `x-cat` would print
`-cat`; `rg` prints `cat`). The `-F` path already implements the
correct neighbour rule, so today `-F -w` and regex `-w` disagree with
each other on these patterns — an internal inconsistency, not just an
`rg` divergence.

Two honest fixes, integrator's choice:

1. **Half-boundary assertions in the engine**: two new zero-width ops
   beside `\b`/`\B` in `rx_engine.prr` — start-half holds iff the
   previous byte is absent or non-word, end-half iff the next byte is
   absent or non-word — and wrap with those. This keeps the wrap
   architecture and gets spans right, including the
   shorter-match-wins cases, because the NFA explores both.
2. **Span-check with retry**: compile the bare pattern, find spans,
   apply `word_boundary_ok`, and on rejection retry from the next
   start *and* with shorter ends at the same start. The retry-with-
   shorter-ends half is easy to forget and is exactly what
   `cat-?`/`-?cat` exercise; option 1 is less error-prone.

Until one lands, regex `-w` parity holds only for patterns whose
every match starts and ends with a word character. That covers
`cat`, `[0-9]+`, `\w+` — the cases 31 and `rg_diff` pin — and must be
stated that way in `docs/PARITY.md`, not as plain `-w` parity.

### 4.3 Empty pattern under `-w`/`-x` (code-derived)

| Invocation | `rg` selects | Here (code-derived) |
|---|---|---|
| `-w ''` | lines with a non-word-flanked position (`-cat`, `!!!`, ``, ` cat `; not `cat`) | `\b(?:)\b`: lines containing a word boundary (`cat` yes, `!!!` and `` no) — near-opposite |
| `-x ''` | empty lines only | `^(?:)$`: empty lines only — agrees |
| `-F -w ''` | as `-w ''` | every line (early return in `line_match`) |
| `-F -x ''` | empty lines only | every line |
| `-F -o -w ''` / `-F -o -x ''` | empty matches only at qualifying positions / on empty lines | an empty match at every position of every line |

Fix follows from §4.2 option 1 for the regex rows; the `-F` rows need
the empty pattern to go through the same neighbour/length checks as
any other literal instead of the early return (and `print_only` to
apply the same checks per empty span). Empty-pattern behaviour is
already a named robustness area (`docs/step2/robust-empty-dash.md`);
these rows belong in its test list.

### 4.4 CRLF: `-x` selection differs (code-derived)

`search_buf` strips a trailing `\r` from the line before matching and
printing. `rg` without `--crlf` keeps the `\r` in the line: on
`cat\r\n`, `rg -x cat` does **not** match, `rg -x 'cat\r'` does, and
the same holds for a final `cat\r` with no newline. Here the stripped
line reverses both results. `-w` selection is unaffected (`\r` is a
non-word neighbour either way), but the printed line loses the `\r`
that `rg` retains. This is the standing CRLF divergence made visible
in selection by `-x`; closing it means deciding the project's CRLF
rule globally (match `rg`'s keep-`\r`, or keep stripping and log
`-x`-on-CRLF as divergent), not patching `-x` alone. Case 28
(`28_crlf.sh`) does not cover `-x`; it needs a row either way.

### 4.5 Unicode word characters (standing byte-subset divergence)

`rg`'s word character is Unicode-aware: `-w cat` rejects `écat` and
`caté`. Here `case_is_word`/`rx_is_word` are ASCII-only, so the byte
before/after `cat` is a UTF-8 continuation byte (≥ 128, non-word) and
both lines match. Same for a non-ASCII pattern under `-w`. This is
the documented byte orientation of the whole subset
(`docs/REGEX_SUBSET.md` §5), not a new `-w` bug, but `-w` is where a
user is most likely to meet it, so it stays named here and in
`docs/PARITY.md`.

### 4.6 Presentation (known, project-wide)

For a single explicit file, `rg` prints the bare line (`cat`, or
`1:cat` with `-n`); this project always prints `path:cat` /
`path:1:cat` (cases 31/32). Stdin prints no prefix in both.
Differential runs must keep passing `--with-filename` to the `rg`
side, as `scripts/rg_diff.sh` already does. Error wording for
`--no-word-regexp` / `--word-regexp=true` differs; the exit code (2)
agrees.

## 5. Composition with the rest of the surface

| Combination | `rg` | Here | Status |
|---|---|---|---|
| `-w`/`-x` + `-n` | line number on selected lines | same (case 31/32) | target, pinned |
| `-w`/`-x` + `-c` | count of selected **lines** | same (17 vs 36 substring lines, case 31; 2 vs 11, case 32) | target, pinned |
| `-w`/`-x` + `-l` | files with ≥1 selected line | same by construction | untested for `-x` |
| `-w`/`-x` + `-v` | lines *not* whole-word/whole-line matching | invert after `line_match`, same | untested |
| `-w` + `-o` | each whole-word match, left to right | wrapped-program spans; exact for word-edge patterns, §4.2 otherwise | subset |
| `-x` + `-o` | whole line once per selected line | same (`^…$` span is the line) | untested |
| `-w`/`-x` + `-i` | fold, then neighbour/whole-line rule | ASCII fold; `-i -w CAT` selects `x-cat` etc. in both | subset (ASCII) |
| `-w`/`-x` + `-S` | smart case, then rule | same shape; uppercase in pattern ⇒ sensitive | untested |
| `-w`/`-x` + `-F` | neighbour rule / exact line | neighbour rule exact (§3); empty pattern §4.3 | subset |
| `-w`/`-x` + context | context around selected lines, `--` separators | same by construction | untested |
| `-w`/`-x` + `-m N` | stop after N selected lines per file | same by construction | untested |
| `-o -c -w` | counts match **occurrences** (3 for `cat cat` + `cat`) | counts selected lines (2) | inherits the `-o -c` open decision in `parity-only-matching.md` §2 |

## 6. Parity summary

| Behaviour | `rg` 14.1.0 | Step 2 subset | Status |
|---|---|---|---|
| `-w` word-edge pattern (`cat`, `[0-9]+`) | neighbour rule | `\b…\b` wrap, equivalent here | `subset`, pinned (case 31) |
| `-w` non-word-edge pattern (`-cat`, `!!!`, `cat\|dog!`) | half-boundaries | `\b…\b`, wrong both ways | `divergent` (§4.2) |
| `-F -w` (non-empty) | neighbour rule | `word_boundary_ok`, same rule | `subset`, `rg_diff` row |
| `-x` regex / `-F` | `^(?:pat)$` / exact line | same construction | `subset`, pinned (case 32) |
| `-w -x` / `-wx` | line wins (last) | line wins | agrees |
| `-x -w` / `-xw` | word wins (last) | line wins | `divergent` (§4.1) |
| Empty pattern `-w`/`-F -w`/`-F -x` | §4.3 table | §4.3 table | `divergent` |
| Empty pattern `-x` (regex) | empty lines | empty lines | agrees |
| `-x` on CRLF line | `\r` is part of the line | `\r` stripped first | `divergent` (§4.4) |
| Unicode neighbours (`écat`) | word character | non-word byte | standing divergence (§4.5) |
| Long forms, clusters, `--` pattern | yes | yes | target |
| `--no-word-regexp`, `--word-regexp=true` | exit 2 | exit 2 (unknown flag) | agrees on code |
| Single-file prefix | omitted | always `path:` | presentation divergence (§4.6) |

## 7. Verification required before any parity claim

1. **Build blocker first**: `src/st2_wordbound.prr` must exist (or the
   import/selftest entry in `src/main.prr` must go) before anything
   below can run; the selftest count (`40/40`) must match reality.
2. Cases 31 and 32 pass in CI (exact stdout + exit code), plus the
   four existing `rg_diff.sh` rows: `word-regexp`, `word-fixed`,
   `line-regexp`, `word-count`.
3. New golden cases for the untested/divergent rows, asserting `rg`
   output where parity is claimed and the logged divergence where it
   is not: `-x -w` and `-xw` override; `-w -- -cat`, `-w cat-`,
   `-w !!!`, `-w 'cat|dog!'` (regex and `-F`, match and no-match
   lines from the §1 table); `-o -w -- '-?cat'` and `-o -w 'cat-?'`
   spans; `-w ''`, `-x ''`, `-F -w ''`, `-F -x ''`; `-x` on a CRLF
   fixture (case 28 extension); `-v -w`, `-v -x`, `-x -o`, `-x -l`,
   `-i -w`, context and `-m` under `-w`.
4. Differential rows in `scripts/rg_diff.sh` style (`--no-config
   --color=never --no-heading --with-filename --sort path --no-ignore`
   on the `rg` side) for the same list, so the §1 table is checked
   against `rg` itself rather than against this note. Note the
   script's header still lists `-w`/`-x` as "deliberately excluded"
   while rows for them exist below — the header needs updating in the
   same change.
5. `docs/PARITY.md` updated in the same change that closes any §4
   item: until §4.1–§4.3 are fixed, `-w` is recorded as "word-edge
   patterns only; override order and empty pattern divergent", not as
   plain parity. (`docs/CLI.md` still describes `-w` as not in Step 1;
   that is true of Step 1 but should point at the Step 2 surface.)

Until 1–4 are green in CI, the correct status line is: "`-w`/`-x`
implemented for the common word-edge/whole-line cases and pinned by
cases 31/32; override order, half-boundary edges, empty pattern and
CRLF selection divergent; build and `rg` parity unverified."
