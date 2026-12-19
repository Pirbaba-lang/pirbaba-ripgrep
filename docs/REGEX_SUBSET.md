# Regex Subset — pirbaba-ripgrep

Step 1 specification for the regular-expression engine of
**pirbaba-ripgrep**, a ripgrep clone written in Pirbaba Banglish (`.prr`).

This document is normative for Step 1. Anything not listed as supported
below is **not** supported in Step 1, even if real ripgrep (via the Rust
`regex` crate, or PCRE2 with `-P`) supports it. Unsupported syntax is an
error, never a silent literal match and never a best-effort approximation
(see [Error behaviour](#error-behaviour)).

> **Shongkhepe (in short):** a small, byte-oriented, linear-time-safe
> subset — literals, `.`, classes, anchors, alternation, grouping,
> greedy `* + ?`, and the common `\d \w \s` escapes. No `{m,n}`, no
> backreferences, no lookahead/lookbehind.

---

## 1. Design principles

1. **Byte-oriented, not Unicode-aware.** Patterns and input are sequences
   of bytes (0–255). There is no UTF-8 decoding, no Unicode category,
   case folding, or grapheme handling. A multi-byte UTF-8 character in a
   pattern is simply that many literal bytes, and it matches the same
   byte sequence in the input. See [Byte orientation](#5-byte-orientation).
2. **No backtracking blow-ups by design.** The excluded features
   (backreferences, lookaround) are exactly the ones that force
   backtracking. The supported subset is implementable with a Thompson
   NFA / Pike VM in time linear in the input length for a fixed pattern.
   The implementation must not use naive recursive backtracking that is
   exponential on patterns such as `(a+)+$`.
3. **Fail loudly.** A pattern the engine cannot honour exactly is
   rejected before any file is searched, with exit code **2**. It is
   never silently reinterpreted (e.g. `{2,3}` must not quietly match the
   literal text `{2,3}` when the user clearly meant repetition — see
   §4.1 for the one deliberate exception).
4. **ripgrep-compatible where it matters.** For every supported
   construct, match semantics follow ripgrep's default (Rust `regex`)
   semantics as restricted to bytes: leftmost match, greedy quantifiers,
   `^`/`$` line anchors, `.` not matching `\n` by default.
5. **Small enough to write in Pirbaba.** The subset is sized for a
   hand-written parser + NFA in `.prr` with small functions and an
   explicit state buffer — no mutable globals, no function with more
   than 6 argument words.

---

## 2. Supported syntax

### 2.1 Summary table

| Construct | Syntax | Meaning |
|---|---|---|
| Literal byte | `a`, `Z`, `0`, ` `, `_`, `-` (outside class), … | Matches that exact byte. |
| Escaped literal | `\.` `\*` `\+` `\?` `\(` `\)` `\[` `\]` `\{` `\}` `\|` `\^` `\$` `\\` `\/` `\-` | Matches the punctuation byte itself. |
| Any byte (dot) | `.` | Matches any single byte **except** `\n` (0x0A). See §2.3. |
| Character class | `[abc]`, `[a-z]`, `[0-9a-f]` | Matches one byte in the set / range(s). |
| Negated class | `[^abc]`, `[^a-z]` | Matches one byte **not** in the set. Includes `\n` unless `\n` is in the set. |
| Class escapes | `[\d]`, `[\w\s]`, `[^\d]` | `\d \w \s \D \W \S` may appear inside a class. |
| Digit class | `\d` | `[0-9]` (ASCII only). |
| Non-digit class | `\D` | `[^0-9]`. |
| Word class | `\w` | `[A-Za-z0-9_]` (ASCII only). |
| Non-word class | `\W` | `[^A-Za-z0-9_]`. |
| Space class | `\s` | `[ \t\n\f\r]` plus vertical tab `\v` (0x0B): bytes `09 0A 0B 0C 0D 20`. |
| Non-space class | `\S` | Complement of `\s`. |
| Escape sequences | `\n` `\r` `\t` `\f` `\v` `\0` | Bytes 0x0A, 0x0D, 0x09, 0x0C, 0x0B, 0x00. |
| Hex escape | `\xHH` | Byte with hex value `HH` (exactly two hex digits). E.g. `\x41` = `A`, `\x00` = NUL. |
| Start anchor | `^` | Matches at start of input or immediately after a `\n`. See §2.4. |
| End anchor | `$` | Matches at end of input or immediately before a `\n`. See §2.4. |
| Word boundary | `\b` | Zero-width: between a `\w` byte and a non-`\w` byte (or input edge). ASCII definition. |
| Non-boundary | `\B` | Zero-width: not at a word boundary. |
| Alternation | `cat\|dog` → written `cat|dog` | Matches the left alternative if possible, else the next. Lowest precedence. |
| Grouping | `(abc)` | Groups a sub-pattern for quantification/alternation. Capture is **not** exposed in Step 1 (no replacement, no backrefs), so groups are effectively non-capturing. |
| Non-capturing group | `(?:abc)` | Same as `(abc)`; accepted for ripgrep-pattern compatibility. |
| Zero or more | `a*`, `(ab)*`, `[0-9]*` | Greedy: as many repetitions as possible. |
| One or more | `a+` | Greedy: one or more repetitions. |
| Optional | `a?` | Greedy: one repetition if possible, else zero. |
| Lazy quantifiers | `a*?`, `a+?`, `a??` | Non-greedy: as few repetitions as possible while still matching overall. |

Everything in this table must work in Step 1. Everything in
[§4](#4-excluded-syntax) must be rejected.

### 2.2 Precedence

From tightest to loosest binding:

1. Escapes and character classes (`\d`, `[a-z]`)
2. Quantifiers (`*`, `+`, `?`, and their lazy forms) — apply to the
   single preceding atom (literal, `.`, class, escape class, or group)
3. Concatenation (`abc` = `a` then `b` then `c`)
4. Alternation (`a|bc` = `a` or `bc`)

Examples:

| Pattern | Parses as | Matches (examples) |
|---|---|---|
| `ab*` | `a` + (`b`*) | `a`, `ab`, `abbb` |
| `(ab)*` | (`ab`)* | `` (empty), `ab`, `abab` |
| `a|bc` | `a` or (`bc`) | `a`, `bc` |
| `^a|b$` | (`^a`) or (`b$`) | `a` at line start, `b` at line end |
| `[a-z]+[0-9]?` | letters, then optional digit | `abc`, `abc7` |

### 2.3 The dot

`.` matches any single byte except `\n` (0x0A). In particular it
**does** match `\r`, NUL (0x00), and bytes ≥ 0x80. There is no
dot-matches-newline flag in Step 1 (`(?s)` is excluded, §4.4); to match
any byte including newline, write `[\s\S]` or `[^\x00]`-style explicit
classes — note `[^a]`-style negated classes **do** match `\n`.

Because searching is line-oriented (a match never needs to span lines in
Step 1), `.` excluding `\n` rarely matters in practice, but the rule is
fixed so behaviour is predictable if the engine is reused on whole-file
buffers later.

### 2.4 Anchors `^` and `$`

Anchors are **line anchors**, matching ripgrep's default behaviour on
line-oriented search:

- `^` matches at offset 0 of the searched buffer and immediately after
  every `\n` byte.
- `$` matches at the end of the searched buffer and immediately before
  every `\n` byte.

Consequences:

- `^abc$` matches a line containing exactly `abc`.
- On a line `abc\r` (CRLF file searched as raw bytes), `abc$` does
  **not** match, because `\r` sits between `c` and `\n`. Step 1 does no
  CRLF stripping inside the regex engine; any `\r` handling belongs to
  the line-splitting layer, and if it strips `\r` it must say so in its
  own spec. Pattern authors can write `abc\r?$`.
- `\A` and `\z` (absolute start/end of buffer) are **not** supported in
  Step 1 (§4.3); `^`/`$` are the only anchors besides `\b`/`\B`.

`^` and `$` are zero-width assertions. A quantifier directly after an
anchor or boundary (`^*`, `\b+`) is a parse error (§6), matching
ripgrep.

### 2.5 Character classes in detail

- `[abc]` — set of literal bytes. `]` must be escaped (`[\]]`) or
  placed first (`[]a]` is **not** supported; use `[\]a]`).
- `[a-z]` — inclusive byte range. Ranges are byte-value ranges:
  `[A-z]` includes the bytes between `Z` and `a` (`[ \ ] ^ _ \``),
  exactly as in ripgrep. A reversed range (`[z-a]`) is a parse error.
- `[^...]` — negation; `^` is special only immediately after `[`.
  Elsewhere in a class it is a literal (`[a^]` matches `a` or `^`).
- `-` is a range operator between two bytes, a literal at the start or
  end of a class (`[-a]`, `[a-]`) or when escaped (`[a\-z]`).
- Escapes inside a class: `\d \D \w \W \s \S`, `\n \r \t \f \v \0`,
  `\xHH`, and escaped punctuation (`\]`, `\\`, `\-`, `\^`) all work.
  A class escape cannot be a range endpoint: `[\d-z]` is a parse error.
- POSIX classes (`[[:alpha:]]`, `[[:digit:]]`, …) are **not** supported
  in Step 1 and are a parse error if the parser detects the `[:` …
  `:]` shape (§4.3). Write `[A-Za-z]` / `\d` instead.
- Nested classes and set operations (`[a-z&&[^e]]`, `[[a][b]]`) are not
  supported. An unescaped `[` inside a class is a literal `[` byte.
- An empty class `[]` is a parse error (unterminated class — the first
  `]` is not treated as a literal). `[^]` is likewise an error, not
  "any byte"; write `[\s\S]`.

### 2.6 Quantifiers in detail

- `*`, `+`, `?` are greedy by default; appending `?` makes them lazy
  (`*?`, `+?`, `??`).
- A quantifier must follow a quantifiable atom. A leading quantifier
  (`*abc`), a quantifier after `(` or `|`, or a doubled quantifier
  (`a**`, `a+*`, `a?+`) is a parse error. Note `a*?` is one lazy
  quantifier, not two; `a*??` is an error.
- Possessive quantifiers (`a*+`, `a++`) are not supported (§4.3) and
  are parse errors under the doubled-quantifier rule.
- Quantifying an empty group is allowed: `()*` matches the empty string.
  The engine must not loop forever on empty-width repetitions
  (`(a?)*`, `(|a)*`); the NFA simulation must handle epsilon cycles.

### 2.7 Empty pattern and empty alternatives

- The empty pattern `` (zero bytes) is valid and matches at every
  position (every line matches). Whether the CLI accepts an empty
  pattern argument is a CLI-layer decision; the engine accepts it.
- Empty alternatives are valid: `a|` matches `a` or the empty string;
  `(|a)` likewise. This matches ripgrep.

---

## 3. Match semantics

1. **Leftmost match.** Searching a buffer/line finds the match with the
   smallest start offset. Among matches at that start, greedy/lazy
   quantifiers and alternation order decide the end offset exactly as
   in ripgrep's default leftmost-first semantics (like PCRE/Perl, not
   POSIX longest-match). Example: `a|ab` on `ab` matches `a`;
   `ab|a` on `ab` matches `ab`; `a+` on `aaa` matches `aaa`;
   `a+?` on `aaa` matches `a`.
2. **Unanchored search.** The pattern need not match the whole line;
   the engine tries every start offset (subject to `^`).
3. **Empty matches are real matches.** A pattern that can match the
   empty string (`a*`, `x?`, ``) matches every line, including empty
   lines. When reporting multiple matches per line (if/when that
   feature exists), after an empty match the scan advances by one byte
   to avoid an infinite loop — the standard ripgrep rule.
4. **Case sensitivity.** Matching is always case-sensitive in Step 1.
   There is no `(?i)` flag and no `-i` regex-level support in this spec;
   if the CLI later adds `-i`, it must be specified as an ASCII-only
   fold (A–Z ↔ a–z) applied to literals and classes, since the engine
   is byte-oriented.
5. **No capture output.** Groups exist only for structure. Step 1 has
   no `$1` replacement, no `--replace`, and no backreferences, so the
   engine only needs to report match start/end offsets.

---

## 4. Excluded syntax

The following are deliberately **out of scope for Step 1**. Each one is a
parse error (exit 2, §6) — not a literal, not ignored — so users are
never misled into thinking a search did what they asked.

### 4.1 Counted repetition `{m,n}` — excluded

| Form | Status |
|---|---|
| `a{3}`, `a{2,}`, `a{2,5}`, `a{2,5}?` | ❌ Parse error |
| `\{` | ✅ Literal `{` byte |

Rationale: `{m,n}` is expandable in principle, but correct expansion
interacts with lazy forms, large counts (`a{100000}`), and NFA size
limits. It is deferred to a later step. Workaround in Step 1: write it
out — `a{2,4}` → `aaa?a?`, `a{3}` → `aaa`, `(ab){2,}` → `(ab)(ab)+`.

**Deliberate exception:** a `{` that does not begin a well-formed
counted repetition is a literal byte, matching ripgrep. So `a{`,
`a{,5}`, `a{x}`, and `foo{bar}` match those literal bytes, while
`a{2}`, `a{2,}`, `a{2,5}` (digits, optional comma and digits, closing
`}`) are rejected with an error that names the workaround. This keeps
searching for literal braces in code (the common case when grepping
source) working without escaping, while still catching genuine
repetition intent.

### 4.2 Backreferences — excluded

| Form | Status |
|---|---|
| `\1` … `\9`, `\k<name>` | ❌ Parse error |
| `(?P=name)` | ❌ Parse error |

Rationale: backreferences make matching NP-hard in general and force a
backtracking engine; ripgrep's default engine also rejects them (they
require `-P`/PCRE2). There is no workaround within the subset; search
for the repeated text with a broader pattern and filter manually.

Note `\0` is **not** a backreference here — it is the NUL byte escape
(§2.1). `\1`–`\9` are errors, not octal escapes.

### 4.3 Lookaround and other assertions — excluded

| Form | Status |
|---|---|
| Lookahead `(?=...)`, `(?!...)` | ❌ Parse error |
| Lookbehind `(?<=...)`, `(?<!...)` | ❌ Parse error |
| Atomic grouping `(?>...)` | ❌ Parse error |
| Named groups `(?P<name>...)`, `(?<name>...)` | ❌ Parse error |
| Absolute anchors `\A`, `\z`, `\Z`, `\G` | ❌ Parse error |
| Unicode classes `\p{...}`, `\P{...}` | ❌ Parse error |
| POSIX classes `[[:alpha:]]` etc. | ❌ Parse error |
| Word-boundary variants `\b{start}`, `\b{end}` | ❌ Parse error |
| Possessive quantifiers `a*+`, `a++`, `a?+` | ❌ Parse error |

Rationale: lookaround is likewise absent from ripgrep's default engine.
The only zero-width assertions in Step 1 are `^`, `$`, `\b`, `\B`.
Workarounds: use anchors/classes to express the constraint directly
(e.g. instead of `foo(?=bar)`, search `foobar` and accept the wider
match; instead of `(?<!x)foo`, search `(^|[^x])foo`).

The only `(?...)` form accepted is `(?:...)` (non-capturing group).
Any other `(?` sequence is a parse error whose message says so.

### 4.4 Inline flags — excluded

`(?i)`, `(?s)`, `(?m)`, `(?x)`, `(?U)`, `(?i:...)`, flag negation
`(?-i)`, etc. are all parse errors in Step 1. Behaviour is fixed:
case-sensitive, `.` excludes `\n`, `^`/`$` are line anchors, whitespace
in the pattern is literal, quantifiers greedy unless marked lazy.
CLI flags, if added later, are the place for such options — not inline
pattern syntax.

### 4.5 Other excluded escapes

| Form | Status | Use instead |
|---|---|---|
| `\u{...}`, `\uXXXX`, `\U........` | ❌ Parse error | Literal UTF-8 bytes, or `\xHH` per byte |
| `\a` (bell), `\e` (escape) | ❌ Parse error | `\x07`, `\x1b` |
| Octal `\101` | ❌ Parse error | `\x41` |
| `\Q...\E` literal quoting | ❌ Parse error | Escape punctuation individually, or fixed-string search if the CLI offers it |
| Unknown letter escapes `\y`, `\h`, `\v`† | ❌ Parse error | — |

† `\v` **is** supported as the vertical-tab byte (0x0B, §2.1); it is
not a "vertical whitespace class". `\h` (horizontal whitespace) is not
supported; write `[ \t]`.

An escape of an ASCII letter or digit that is not listed in §2.1 is
always an error — never silently the letter itself. Escaping ASCII
punctuation always yields that punctuation byte (so `\ `, `\,`, `\#`
are legal literal space/comma/hash), matching ripgrep.

---

## 5. Byte orientation

- **Unit of matching is the byte.** Pattern length, offsets, class
  ranges, and `.` are all in bytes. `.` consumes exactly one byte, so
  `.` does **not** match a whole multi-byte UTF-8 character; `..`
  matches a 2-byte character (or any two bytes).
- **No Unicode semantics anywhere:**
  - `\w` is `[A-Za-z0-9_]` only — `é`, `ß`, Bengali letters, etc. are
    non-word bytes, so `\b` boundaries can fall inside a UTF-8 sequence.
  - `\d` is `[0-9]` only — no other Unicode digits.
  - `\s` is the six ASCII whitespace bytes only — no NBSP, no U+2028.
  - No case folding, no normalization: pattern `é` (bytes `C3 A9`)
    matches input bytes `C3 A9` and not `e` + combining acute
    (`65 CC 81`), even though they render identically.
- **Invalid UTF-8 is fine.** Patterns and input may contain arbitrary
  bytes 0x00–0xFF (via `\xHH` in the pattern; arbitrary bytes in files).
  Nothing is rejected or replaced for being invalid UTF-8. NUL bytes in
  input are ordinary bytes for the engine; whether a file containing
  NUL is treated as binary and skipped is a file-walking/CLI decision,
  not a regex-engine decision.
- **Pattern source bytes.** The pattern arrives as argv bytes. Bytes
  ≥ 0x80 in the pattern are literal bytes. There is no encoding
  declaration and no transcoding.
- **Future Unicode support**, if ever added, must be opt-in and must
  not change the meaning of any Step 1 pattern on ASCII input.

This mirrors ripgrep's `--no-unicode` / byte-class behaviour and is the
only sane choice for a first engine written against raw buffers
(`boraddo`/`poro8`/`lekho8`) in Pirbaba.

---

## 6. Error behaviour

### 6.1 Contract

1. **When:** the pattern is compiled once, before any file is opened or
   searched. A pattern error aborts the whole run; there is no partial
   output, no fallback to literal search, and no per-file retry.
2. **Exit code:** **2** for every pattern error. This matches ripgrep,
   where exit 2 means "an error occurred" (0 = match found,
   1 = no match, 2 = error). A pattern error is never exit 1 — "no
   match" and "your pattern is invalid" must be distinguishable by
   scripts.
3. **Output:** nothing on stdout. One diagnostic on **stderr**,
   prefixed with the program name, naming the problem and, where
   applicable, the byte offset in the pattern. Example shapes
   (exact wording may vary, content may not):

   ```text
   pirbaba-ripgrep: regex parse error: repetition quantifier expects a valid decimal
   pirbaba-ripgrep: regex parse error at pattern offset 4: unclosed group
   pirbaba-ripgrep: regex parse error: counted repetition {m,n} is not supported in Step 1; write it out, e.g. a{2,4} -> aaa?a?
   pirbaba-ripgrep: regex parse error: look-around is not supported
   pirbaba-ripgrep: regex parse error: backreference \1 is not supported
   ```

4. **One error, then stop.** Report the first error encountered during
   parsing and exit; do not attempt error recovery or report cascades.
5. **No panic, no crash.** Any byte sequence as a pattern must produce
   either a compiled pattern or a clean exit 2 — never a trap, hang, or
   out-of-bounds read. This is a fuzzing requirement for the parser.
6. **Resource limits are errors too.** If an implementation limit is
   exceeded (pattern too long, compiled NFA too large, group nesting
   too deep), that is also exit 2 with a message naming the limit —
   never silent truncation. Step 1 minimums: patterns up to at least
   4 KiB and group nesting depth of at least 64 must be accepted.

### 6.2 Error catalogue

Every row must exit 2 with a stderr diagnostic:

| Pattern shape | Error |
|---|---|
| `(abc` | Unclosed group |
| `abc)` | Unmatched closing parenthesis |
| `[abc` | Unterminated character class |
| `[]`, `[^]` | Unterminated character class |
| `[z-a]` | Invalid character class range (start > end) |
| `[\d-z]` | Class escape cannot be a range endpoint |
| `[[:alpha:]]` | POSIX classes not supported |
| `*abc`, `+`, `?` at start / after `(` / after `\|` | Quantifier without a preceding atom |
| `a**`, `a+*`, `a*??` | Double quantifier |
| `a*+`, `a++` | Possessive quantifiers not supported |
| `^*`, `$+`, `\b?` | Quantifier applied to a zero-width assertion |
| `a{2}`, `a{2,}`, `a{2,5}`, `(ab){3}` | Counted repetition `{m,n}` not supported (§4.1) |
| `\1` … `\9`, `\k<name>` | Backreferences not supported (§4.2) |
| `(?=a)`, `(?!a)`, `(?<=a)`, `(?<!a)` | Look-around not supported (§4.3) |
| `(?>a)`, `(?P<n>a)`, `(?<n>a)` | Unsupported group syntax (only `(...)` and `(?:...)`) |
| `(?i)`, `(?s)`, `(?x)`, `(?i:a)` | Inline flags not supported (§4.4) |
| `\p{L}`, `\P{L}` | Unicode classes not supported (§5) |
| `\A`, `\z`, `\Z`, `\G` | Unsupported anchor; use `^` / `$` |
| `\u0041`, `\U00000041` | Unicode escapes not supported; use `\xHH` |
| `\a`, `\e`, `\h`, `\y`, other unknown letter escapes | Unrecognized escape sequence |
| `\x`, `\x4`, `\xZZ` | `\x` must be followed by exactly two hex digits |
| Trailing backslash `abc\` | Incomplete escape at end of pattern |
| Pattern / nesting over implementation limit | Limit exceeded (name the limit) |

### 6.3 What is *not* an error

These must compile and search normally (exit 0 or 1 depending on
matches):

- Empty pattern ``; empty alternatives `a|`, `(|a)`; empty group `()`.
- Literal `{` not forming `{m,n}`: `a{`, `foo{bar}`, `a{,5}` (§4.1).
- Literal `}` , `]` , `-` outside a class / at class edges.
- Escaped punctuation of any kind: `\.` `\ ` `\,` `\#` `\{` `\}`.
- Bytes ≥ 0x80 and `\x00`–`\xFF` anywhere in the pattern.
- A pattern that simply matches nothing — that is exit **1**, not 2.

---

## 7. Examples

| Pattern | Matches | Does not match |
|---|---|---|
| `hello` | `say hello world` | `hell o` |
| `^hello$` | line `hello` | `say hello` |
| `h.llo` | `hello`, `hallo`, `h llo` | `hllo` |
| `[0-9]+` | `42` in `a42b` | `abc` |
| `\d{2}` | — *(parse error, exit 2)* | — |
| `\d\d` | `42` | `4` |
| `colou?r` | `color`, `colour` | `colouur` |
| `(ab)+` | `ab`, `ababab` | `a`, `ba` |
| `cat\|dog` → `cat|dog` | `cat`, `dog` | `cow` |
| `\bcat\b` | `a cat here` | `concatenate` |
| `[^0-9]+` | `abc` | `123` (no match) |
| `a.*?b` | `axb` in `axbxb` (lazy) | — |
| `a.*b` | `axbxb` (greedy) | — |
| `foo(?=bar)` | — *(parse error, exit 2)* | — |
| `(a)\1` | — *(parse error, exit 2)* | — |
| `\.prr$` | `main.prr` | `mainXprr` |
| `\x00` | a NUL byte | `0` |

---

## 8. Implementation notes (non-normative)

Hints for the `.prr` implementation; the tables above are the contract.

- **Pipeline:** pattern bytes → recursive-descent parser
  (alternation → concatenation → quantified atom) → NFA fragment graph
  in a caller-supplied state buffer → Pike VM / Thompson simulation
  over input bytes, tracking leftmost-first priority order.
- **State:** no mutable globals; pass the state-buffer address
  (`songkhya`) explicitly, per workspace convention. Keep every
  function small (well under ~40 locals, max 6 argument words) — the
  P9 silent miscompile came from a 114-local function.
- **Classes as 256-bit sets:** represent every class, `\d/\w/\s`, `.`,
  and negations uniformly as a 32-byte bitmap in the state buffer.
  Negation and range filling become byte loops; matching is one
  `poro8` + bit test. This also makes byte-orientation automatic.
- **Parser errors:** return a distinct error code plus the pattern
  offset through the state buffer; the CLI layer formats the stderr
  message and exits 2. The engine itself never prints and never exits.
- **Epsilon cycles:** `(a?)*` and friends must terminate; the Pike VM
  visited-set per input position handles this.
- **Testing:** golden tests should cover every row of §2.1, §4, and
  §6.2/§6.3, asserting match offsets for supported patterns and exit 2
  for excluded ones. CI is the judge; no local build is proof.

---

## 9. Deferred to later steps

Explicitly out of Step 1, candidates for later steps (each needs its
own spec update before implementation):

- Counted repetition `{m,n}` (with expansion limits).
- Inline flags / CLI `-i` (ASCII fold), `-F` fixed strings, `-w`
  word-match, `-x` whole-line match.
- Unicode-aware classes and case folding.
- Capture groups with replacement (`--replace`).
- PCRE2-style features (backreferences, lookaround) — likely never;
  ripgrep itself gates these behind `-P`.

*End of Step 1 regex subset spec.*
