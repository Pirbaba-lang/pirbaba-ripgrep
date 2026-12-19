# Step 3 — `-r`/`--replace` capture expansion and `--json` message schema

> **Status: specification, not a working claim.** `docs/PARITY.md` lists both
> features as `missing`; `docs/ROADMAP.md` Step 3 scopes `-r/--replace` with
> capture references and `--json` conditional on Pirbaba JSON support holding
> up. Reference behaviour below is taken from the vendored ripgrep source
> (`~/workspace/ripgrep-ref`: `crates/matcher/src/interpolate.rs`,
> `crates/printer/src/{json,jsont,stats}.rs`, `crates/core/{main.rs,
> flags/defs.rs,flags/hiargs.rs}`) and the `rg` man page. Nothing here is
> verified until golden/differential tests pass in CI on the exact commit.

## 1. `-r` / `--replace`: what `rg` does

`-r REPLACEMENT` (also `--replace REPLACEMENT`, `--replace=REPLACEMENT`)
rewrites each match **in the printed output only**. It never modifies files;
there is no in-place mode. The replacement applies to every match on a line,
not to the whole line — to replace a whole line the pattern must match the
whole line. Unmatched text before, between and after matches on the line is
printed verbatim. `-r` is *replace*, not recursive (recursion is the default);
`rg -rn PATTERN` replaces matches with the literal text `n`.

The replacement string is raw bytes: no escape processing is done on it, so
`-r '\n'` prints backslash-`n`, not a newline. The only metacharacter is `$`.

### 1.1 Capture references

| Form | Meaning |
|---|---|
| `$0` | The entire match. |
| `$1`, `$2`, … | Capture group by number. Groups are numbered by the position of their **opening** parenthesis, leftmost first. `(?:...)` does not consume a number. |
| `$name` | Named group `(?P<name>...)` / `(?<name>...)`. |
| `${1}`, `${name}` | Braced form; required when the reference is immediately followed by a letter/digit/underscore that is meant as literal text, and the only way to write a name containing other characters. |
| `$$` | One literal `$`. |

Parsing rules (from `interpolate.rs`, these are exact, not approximations):

1. **Longest name wins.** After `$`, the reference name is the longest run of
   `[_0-9A-Za-z]`. So `$1a` is the group *named* `1a`, not group 1 followed by
   `a`; `$10` is group 10, not group 1 followed by `0`; `$footest` is the
   group named `footest`, not `foo` + `test`. Use `${1}a`, `${foo}test` to
   disambiguate.
2. A name that parses entirely as an integer is a group index (`$01` is group
   1); anything else is a group name (`$42a` is a name).
3. **Unknown or non-participating references expand to the empty string** —
   never an error. This covers: index past the last group (`$9` with two
   groups), unknown name, and a group that exists but did not participate in
   this match (e.g. the untaken branch of `(a)|(b)`). A group that matched the
   empty string also expands to empty; the two cases are indistinguishable in
   output.
4. A repeated group (`(ab)+`) expands to its **last** iteration's span.
5. `$$` is consumed before reference parsing, left to right: `$$$1` is a
   literal `$` followed by group 1; `$$$$` is `$$`.
6. A `$` that does not start a valid reference is printed literally, and
   scanning resumes after it: trailing `$`, `$ `, `$-`, `${}`, `${ }`,
   `${42` (unterminated brace) and `${42 }` all print verbatim. Note `${}`
   prints all three characters, not `$` plus a swallowed `{}`.
7. References may repeat and appear in any order: `-r '$2 $1 $1'`.

### 1.2 Interaction with other output modes

- **`-o`/`--only-matching`**: each match prints only its expanded replacement,
  one per line — the standard way to extract a capture group
  (`rg -o 'id=(\d+)' -r '$1'`).
- **Context lines** (`-A`/`-B`/`-C`) are printed unreplaced; replacement
  applies only inside matched lines. (Inverted search `-v` is the exception
  in `rg`'s printer: the "context" lines are the ones containing matches, and
  those submatches do get replacements — see §2.3.)
- **`--passthru`**: every line prints, matches replaced — the documented
  pipe-to-`sponge` editing recipe. Out of Step 3 scope unless already landed.
- **Empty matches**: a pattern that can match empty (`a*`, `x?`) replaces at
  every position, advancing one byte after an empty match (the rule already
  stated in `docs/REGEX_SUBSET.md` §3), so `-r '[]'` on `ab` yields
  `[]a[]b[]`. This must not loop forever and must not skip the final position
  after the last byte.
- **Colour/highlighting**: the replacement text is what gets highlighted as
  the match, not the original matched text.
- Exit codes are unchanged by `-r`: 0 if any match, 1 if none, 2 on error.

## 2. `--json`: message schema

`--json` switches output to JSON Lines: one complete JSON object per line on
stdout, streamed as results are found, no colour, no heading, no separators.
There are five message types. Every message has the same envelope:

```json
{"type":"begin|match|context|end|summary","data":{ ... }}
```

Field order below is `rg`'s emission order; consumers must not depend on it,
but our golden tests will, so we emit in the same order.

### 2.1 The arbitrary-data object: `text` vs `bytes`

Paths, line contents, matched text and replacement text are not guaranteed
valid UTF-8, and JSON strings must be. `rg` therefore wraps every such value
in a one-key object:

```json
{"text":"src/main.rs"}                  // underlying bytes are valid UTF-8
{"bytes":"L2hvbWUvdWJ1bnR1L2xpYv8ucnM="} // otherwise: standard base64 (RFC 4648, padded)
```

Rules:

- The decision is **whole-value**: if any byte makes the value invalid UTF-8,
  the entire value is base64 under `bytes`; there is no lossy replacement
  character and no per-character mixing. `text` is used if and only if the
  bytes are valid UTF-8.
- This applies uniformly to `path`, `lines`, submatch `match` and submatch
  `replacement`. On Unix, a non-UTF-8 path is `bytes` of the raw path bytes.
- Byte offsets (`start`, `end`, `absolute_offset`) always refer to the
  **decoded** bytes, i.e. after base64-decoding a `bytes` value.
- Inside `text`, standard JSON string escaping applies (`\"`, `\\`, `\n`,
  `\r`, `\t`, other control characters as `\u00XX`); non-ASCII UTF-8 is passed
  through unescaped, `/` is not escaped.

### 2.2 Message types

**`begin`** — a file that contains at least one match is about to be reported.
Files with no match emit nothing at all (no `begin`/`end` pair).

```json
{"type":"begin","data":{"path":{"text":"src/main.rs"}}}
```

`path` is `null` when searching stdin (no path available).

**`match`** — one matching line. `lines` includes the line terminator if the
file has one there (the final line of a file without a trailing newline has
none). `line_number` is 1-based; `absolute_offset` is the byte offset of the
start of `lines` within the searched data. `submatches` lists every match on
the line, sorted by `start`, each a half-open byte range `[start, end)`
relative to the start of `lines`, with the matched bytes repeated under
`match`. Adjacent matching lines are separate `match` messages.

```json
{"type":"match","data":{"path":{"text":"src/main.rs"},"lines":{"text":"fn main() {\n"},"line_number":1,"absolute_offset":0,"submatches":[{"match":{"text":"main"},"start":3,"end":7}]}}
```

**`context`** — a context line from `-A`/`-B`/`-C`. Identical fields to
`match`. Normally `submatches` is `[]`. With `-v` (inverted), the roles swap:
`match` messages carry `submatches:[]` (the line did *not* match) and
`context` messages carry the submatches found in them.

**`end`** — the file is done; carries per-file statistics (§2.4) and
`binary_offset`: the absolute offset at which binary data was detected, or
`null` if none was (or detection was off).

```json
{"type":"end","data":{"path":{"text":"src/main.rs"},"binary_offset":null,"stats":{ ... }}}
```

**`summary`** — exactly one, always last, even when nothing matched (in
which case it is the *only* message). `--json` implicitly enables `--stats`;
there is no way to suppress the summary. It carries aggregate statistics over
all searches plus `elapsed_total` (wall time of the whole run), which the
per-file `end` stats do not have.

```json
{"type":"summary","data":{"stats":{ ... },"elapsed_total":{"secs":0,"nanos":123456,"human":"0.000123s"}}}
```

### 2.3 `--json` combined with `-r`

The man page says `--replace` "has no effect" with `--json`; the code
disagrees, and the code wins. `lines` and `match` always carry the
**original** text, but each submatch gains a `replacement` arbitrary-data
object holding the expanded replacement for that submatch:

```json
{"match":{"text":"Watson"},"replacement":{"text":"Moriarity"},"start":15,"end":21}
```

Note the field order: `match`, `replacement`, `start`, `end`. Without `-r`
the `replacement` key is absent entirely (not `null`). The same applies to
submatches inside `context` messages under `-v`.

Other standard-output flags (`-o`, `--heading`, `--max-columns`, colour,
`-n`/`--no-line-number`) have no effect on JSON output; line numbers are
always present in `rg`'s CLI JSON mode (`line_number` is only `null` at the
library level when the searcher was not configured to report them). Output
*mode* flags conflict: `--files`, `-l`, `--files-without-match`, `-c` and
`--count-matches` select a different mode — in current `rg` the last mode
flag on the command line wins rather than erroring, despite the man page
saying `rg` "will report an error".

### 2.4 The `stats` object

Present in every `end` (per-file; `searches` is 1) and in `summary`
(aggregate over all files searched, including files with no match):

```json
{"elapsed":{"secs":0,"nanos":36296,"human":"0.0000s"},"searches":1,"searches_with_match":1,"bytes_searched":367,"bytes_printed":1151,"matched_lines":2,"matches":2}
```

| Field | Meaning |
|---|---|
| `elapsed` | Duration object: `secs` + `nanos` (sub-second part), plus a `human` string whose format is unspecified. In `summary`, `stats.elapsed` is total search time; `elapsed_total` (§2.2) is whole-run wall time, formatted `"{:.6}s"`. |
| `searches` | Number of searches run (files searched, stdin counts as one). |
| `searches_with_match` | Of those, how many found at least one match. Never exceeds `searches`. |
| `bytes_searched` | Total bytes searched. |
| `bytes_printed` | Total bytes this printer emitted, including the JSON messages themselves. In an `end` message it counts everything printed for that file *before* the `end` message; in `summary` it is the running total before the summary line. |
| `matched_lines` | Lines that participated in a match. |
| `matches` | Total matches; multiple per line count individually. Under `-v`, counts the inverted (reported) lines' matches as `rg` records them — pin this with a differential test before claiming parity. |

`elapsed`, `elapsed_total` and `bytes_printed` are inherently run-dependent:
golden tests must normalise them (and `human`) before diffing, or diff only
the `begin`/`match`/`context` stream plus the deterministic stats fields.

## 3. Subset we ship in Step 3

### 3.1 Replace

- `-r`/`--replace` in all three spellings, composing with `-o`, `-n`,
  filename/heading output, context flags and `-v` as in §1.2.
- Numbered references `$0`–`$N`, braced `${N}`, `$$`, longest-name parsing,
  unknown/non-participating → empty, literal-`$` fallbacks — exactly §1.1.
- **Prerequisite the integrator must not skip:** the engine today exposes
  match spans, not capture spans (`docs/REGEX_SUBSET.md` §3.5: "groups exist
  only for structure"). `-r` needs a span (or "did not participate") per
  group per match, with last-iteration semantics for quantified groups. That
  capture-slot bookkeeping in the Pike VM is the real work of this feature;
  interpolation itself is a small byte scanner. Span bugs corrupt output
  silently, so golden tests per §1.1 rule are mandatory (ROADMAP Step 3 risk
  note).

### 3.2 JSON

- All five message types, envelope, field order, `text`/`bytes` arbitrary-data
  objects with padded standard base64, JSON string escaping as §2.1.
- `begin`/`end` only for files with at least one reported line; `summary`
  always, exactly once, last — including the zero-match run.
- `path: null` for stdin; `line_number` always a number (never `null`) in
  CLI mode; `lines` includes the terminator when present.
- Context messages with `-A`/`-B`/`-C`; inverted submatch placement with `-v`.
- `-r` adds per-submatch `replacement` (§2.3); `lines` stays original.
- Full `stats` object in `end` and `summary`, `elapsed_total` in `summary`.

## 4. Divergences (stated, not silent)

1. **Named groups are not supported.** The Step 1 engine rejects
   `(?P<name>...)` and `(?<name>...)` as parse errors
   (`docs/REGEX_SUBSET.md` §4) and Step 3 does not change that (ROADMAP:
   "named groups if the Step 1 engine supports them — if not, that limit is
   stated"). Consequence: a pattern using named groups exits 2 where `rg`
   searches; and in the replacement string `$name`/`${name}` parse per §1.1
   but always expand to empty, since no name can be defined. Numbered
   references are the supported spelling. Log in `docs/PARITY.md`.
2. **No multiline matches.** `rg -U` can emit a `match` whose `lines` spans
   several lines with submatches crossing line boundaries. Our engine is
   line-oriented: `lines` is always exactly one line and every submatch lies
   within it. Same limit applies to `-r` (replacement never spans lines).
3. **`binary_offset` is always `null`.** We do not implement `rg`'s
   binary-detection quit offset reporting; binary files follow our existing
   skip/explicit-path rules. A consumer relying on `binary_offset` to detect
   truncated search will not see it. Revisit if/when binary handling is
   specced to `rg` parity.
4. **Mode-flag conflicts error instead of last-wins.** `--json` combined with
   `--files`/`-l`/`--files-without-match`/`-c`/`--count-matches` exits 2
   with a usage error, rather than `rg`'s current last-mode-flag-wins (and
   rather than silently ignoring one flag). This matches the `rg` man page's
   stated contract and our existing "unknown/conflicting flags are rejected,
   not ignored" rule (`docs/CLI.md`); it is a deliberate, documented
   divergence from the binary's behaviour. Same rule for `-r` combined with
   count/list modes if those combinations are not explicitly supported.
5. **Stats values, not shape.** `elapsed`/`human`/`bytes_printed` will differ
   from `rg` on any given run (they differ between two `rg` runs). We match
   the schema and the counting rules; byte-for-byte summary equality with
   `rg` is not a parity goal and must not be claimed. `bytes_searched` under
   early termination (`-m`/`--max-count`, `-q`) depends on how much of the
   file was actually read — pin our counting rule in tests rather than
   assuming `rg`'s.
6. **Regex-engine span semantics leak through.** Where our engine's match
   spans differ from `rg`'s leftmost-first spans (alternation order, lazy
   quantifiers — see `docs/step2/parity-only-matching.md`), `-r` output and
   JSON `submatches`/`match`/`replacement` differ identically. That is the
   engine divergence, not a printer divergence; do not paper over it here.
7. **No `--json` pretty mode, no `--no-json` config interplay.** Output is
   always compact JSON Lines; there is no config file to negate. If a
   `--no-json` flag is added for compatibility it must be a no-op reverting
   to standard mode, as in `rg`.

## 5. Test obligations before any parity claim

- Interpolation table: every row of §1.1, including `$1a` vs `${1}a`, `$10`
  with ≥10 and with <10 groups, `$$`/`$$$1`, trailing `$`, `${}`, `${42`,
  untaken-branch group, quantified-group last iteration, `$0`, repeated refs.
- Replace composition: multiple matches per line, `-o -r`, context lines
  unreplaced, empty-match pattern on empty and non-empty lines, replacement
  containing invalid UTF-8 bytes / `$` at end, file bytes unchanged on disk.
- JSON schema: zero-match run (summary only), stdin (`path:null`), context
  messages, `-v` submatch placement, non-UTF-8 line and non-UTF-8 path
  (`bytes` + offsets into decoded data), control characters in `text`,
  final line without terminator, `-r` replacement field present/absent.
- Differential run against `rg --json` / `rg -r` on the golden fixtures with
  `elapsed`/`elapsed_total`/`human`/`bytes_printed` normalised; remaining
  diffs must map one-to-one onto §4 or be filed as bugs.
