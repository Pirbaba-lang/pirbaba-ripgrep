# Step 2 robustness — empty pattern and dash patterns

Scope: the two argument shapes most likely to be broken by argument
parsing or by a matcher that assumes a non-empty, non-flag pattern:

1. the **empty pattern**, `''` (zero bytes); and
2. **dash patterns**, patterns whose first byte is `-`, supplied after
   the `--` option terminator.

This note is the contract those shapes must satisfy. The acceptance
fixtures are `tests/cases/51_empty_pattern.sh` and
`tests/cases/52_dash_pattern.sh`; the general CLI rules are in
`docs/CLI.md`, and the regex rules in `docs/REGEX_SUBSET.md` §2.7.
This note states required behaviour; it does not by itself claim a
test run passed.

## 1. The distinctions that must not collapse

Four different command lines are easily confused. They are not
interchangeable:

| Command line | Meaning | Exit |
|---|---|---|
| `pirbaba-ripgrep` | No pattern at all: usage error | `2` |
| `pirbaba-ripgrep '' file` | Empty pattern: a real pattern that matches every line | `0` if `file` has ≥1 line, else `1` |
| `pirbaba-ripgrep --` | Terminator with nothing after it: still no pattern | `2`, no stdout |
| `pirbaba-ripgrep -- -needle file` | Pattern is the literal/regex text `-needle` | `0`/`1` by matches, `2` on error |

In particular, an empty `argv` entry is **present**, not missing.
Code that tests "pattern is empty" to detect "no pattern" breaks the
second row; code that treats `--` as a pattern breaks the third.
`parse_args` in `src/main.prr` keeps them apart by returning the
pattern's index (or `-1` for error): `''` falls through to the
positional branch because its first byte is NUL, not `-`, while `--`
returns the following index and errors when there is none.

## 2. Empty pattern

### 2.1 Semantics

- `''` is valid in both modes: as a regex (it matches at every
  position, per `docs/REGEX_SUBSET.md` §2.7) and with `-F` as a fixed
  string (the empty string occurs at index 0 of every line, per
  `docs/ARCHITECTURE.md`).
- Therefore **every line matches**, including blank lines and
  whitespace-only lines. Line-oriented output prints each line once,
  in file order; a line is never printed once per match position.
- `-c` counts matching **lines**, so for `''` the count is the total
  line count, blank lines included — not a count of positions.
- `-n` numbers blank lines like any other line; the blank line keeps
  its number (`path:2:` for a blank second line).
- On stdin (no path), the same lines print with no path prefix.

### 2.2 Empty input is not a blank line

- A file containing exactly `"\n"` has **one** (blank) line: `''`
  matches it, prints `path:`, exit `0`.
- A zero-byte file has **zero** lines: nothing matches, no stdout,
  exit `1`. The empty pattern does not manufacture a line.
- The same applies to empty stdin: exit `1`, no stdout.

This is the sharpest edge in case 51: "matches every line" must not
degenerate into "always exit 0".

### 2.3 Matcher robustness

- Regex compilation of a zero-length pattern must succeed (not a parse
  error, exit `2` would be wrong) and the NFA search must return a
  match on a zero-length line without looping on epsilon transitions.
- The literal search must not index `pat[patlen - 1]` or build a
  skip table from a zero-length pattern before checking for it;
  `patlen == 0` is a match at index 0, decided up front.
- `-i` (ignore case) is a no-op for `''` but must not error or change
  the result.

### 2.4 Combinations needing an explicit fixture before parity is claimed

Case 51 pins default, `-n`, `-F`, `-c`, stdin, blank-line, and
empty-file behaviour. It does not pin:

- **`-o` (only matching) with `''`** — an empty match exists at every
  position, so output cardinality is a definition, not an obvious
  consequence. Whatever is chosen must terminate and be bounded; do
  not claim ripgrep parity until a fixture fixes the expected bytes.
- **`-v` (invert) with `''`** — by the semantics above every line
  matches, so no line survives inversion (exit `1` on any input);
  pin it with a fixture rather than assuming the invert path sees the
  empty match.
- **Context flags (`-A`/`-B`/`-C`) with `''`** — every line is a match
  line, so context must not duplicate lines or emit `--` separators
  between adjacent matches.

## 3. Dash patterns

### 3.1 The `--` terminator

- The **first** `--` ends option parsing. It is consumed, not searched
  for. Everything after it is positional: first the pattern, then
  paths — even if those arguments start with `-`.
- Flags **before** `--` still apply: `-n -- -needle file` prints
  `path:line:text`, `-i -- -needle file` also matches `-NEEDLE`,
  and `-c`/`-l` before `--` keep their usual meaning.
- Only the first `--` is special. A second one is data:
  `-- -- file` searches for the text `--`.
- `--` with no following argument is a usage error (exit `2`, no
  stdout); it must not fall back to reading stdin as if a pattern had
  been given.

### 3.2 What can be a pattern after `--`

Anything, including strings that would otherwise be flags:

| Invocation | Pattern searched for |
|---|---|
| `-- -needle file` | `-needle` |
| `-- -n file` | the text `-n` (not line numbers) |
| `-n -- -n file` | the text `-n`, with line numbers shown |
| `-- -- file` | the text `--` |
| `-- - file` | the single dash `-` |
| `-- --help file` | the text `--help` (not help) |

The pattern is still interpreted normally once taken: by default it
is a regex (`-- '-nee+dle'` matches `-needle` and `-neeedle`, not
`-nedle`), and with `-F` before the terminator it is literal
(`-F -- '-needle.*'` matches only the exact text `-needle.*`).
`-` inside the pattern has no special regex meaning outside a
character class.

### 3.3 Without `--`, a leading dash means "flag"

- `-needle file` is parsed as a bundle of short flags; the unknown
  letters make it a usage error (exit `2`), never a search for
  `-needle`. Silently searching would hide typos in real flags.
- `-n` alone is the line-number flag with the pattern missing:
  usage error, exit `2`.
- A lone `-` in pattern position is likewise not accepted as a
  pattern by the current parser (`parse_args` rejects a dash argument
  shorter than two bytes); search for a dash with `-- -`.
- `--help` in flag position prints help and exits `0`; it is only a
  pattern when it appears after `--` (or after the pattern, where it
  would be a path).

### 3.4 Paths, stdin, and errors after a dash pattern

- Multiple paths after the dash pattern are searched in argument
  order, with the usual `path:` prefixing.
- No path after the dash pattern means stdin is searched, with no
  path prefix (`-n -- -needle` on stdin prints `line:text`).
- No match is exit `1` with empty stdout, exactly as for any pattern;
  a missing file is exit `2` with the error on stderr. The dash in
  the pattern changes neither rule.
- A dash-leading **path** is a separate problem from a dash pattern:
  after the pattern, arguments are already positional, so
  `-- -needle -weird-name` treats `-weird-name` as a path (and errors
  if it does not exist). Note one inconsistency to resolve outside
  this contract: `docs/CLI.md` says the path `-` means stdin, but
  `run_search` in `src/main.prr` currently stats `-` as a filename
  like any other path, and no case in `tests/cases/` pins `-` as a
  path. Until code and CLI doc agree, do not document `-`-as-path as
  working.

## 4. Output-shape note

Cases 51 and 52 expect a `path:` prefix even for a single explicit
file (`path:alpha`, `path:4` under `-c`), matching the current
`search_buf` behaviour of prefixing whenever a path is present. The
table in `docs/CLI.md` ("One explicit file → `line`") disagrees.
Whichever shape Step 2 settles on, these two cases, the CLI table,
and `search_buf` must be brought into agreement together; the empty-
and dash-pattern semantics above are independent of that choice.

## 5. Checklist

- [ ] `''` matches every line, blank lines included; `-F ''` too.
- [ ] `''` on a zero-byte file / empty stdin: no stdout, exit `1`.
- [ ] `''` on `"\n"`: one blank match, exit `0`.
- [ ] No pattern, and bare `--`: exit `2`, no stdout.
- [ ] `-- -needle`, `-- -n`, `-- --`, `-- -`, `-- --help` search for
      those texts; flags before `--` still apply.
- [ ] Dash pattern stays a regex by default, literal under `-F`.
- [ ] `-needle` without `--` is a usage error, not a search.
- [ ] Dash pattern on stdin, multiple paths, no-match (`1`), and
      missing file (`2`) behave as for any other pattern.
- [ ] `-o`/`-v`/context with `''` pinned by fixtures before any
      parity claim; `-`-as-path inconsistency resolved or documented.
