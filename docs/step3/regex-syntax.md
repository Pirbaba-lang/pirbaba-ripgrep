# Step 3 — Regex Syntax: POSIX Classes, Assertions, Flags, Groups, Lazy Quantifiers, Class Sets

> **Status: written, not verified.** This note is code-derived from
> `src/rx_engine.prr` as read for this slice (parser:
> `rx_parse_class` / `rx_class_item` / `rx_escape_node` /
> `rx_group_prefix` / `rx_parse_concat`; emitter: `rx_emit`; search:
> `rx_search`, span search `rx_match_end_at`). No build, test, or
> differential run was performed for this document; nothing here is a
> working claim until CI is green on the exact commit (CI is the judge).
> Reference semantics are ripgrep's **default** engine (the Rust `regex`
> crate), not PCRE2 (`-P`). Where this note disagrees with
> `docs/REGEX_SUBSET.md` (Step 1 spec) or `docs/PARITY.md`, the code as
> read wins and the disagreement is named as a divergence.

Scope: seven syntax areas — POSIX classes, `\b`/`\B`/`\A`/`\z`, inline
flags, non-capturing groups, named groups, lazy quantifiers, and
character-class set operations. For each: what `rg` does, what the
shipped subset does, and where they diverge. The dangerous divergences
are the **silent** ones (pattern accepted, wrong language matched);
loud rejections (compile error, exit 2) are mere missing features.

## 0. Summary

| Area | `rg` (Rust `regex`) | Shipped subset | Verdict |
|---|---|---|---|
| POSIX classes `[[:alpha:]]` | 14 ASCII classes, negatable, composable | **silently misparsed** as literal bytes (§1) | `divergent` — worst row here |
| `\b`, `\B` | Unicode word boundary | ASCII-only word boundary | `subset` (exact on ASCII) |
| `\A`, `\z` | start/end of haystack | aliases of `^`/`$` (line anchors) | `subset` in line mode, `divergent` on whole-buffer/`-U` |
| `\b{start}` etc., `\<`, `\>` | supported | `\b{start}` silently literal; `\<`/`\>` silently literal `<`/`>` | `divergent` |
| Inline flags | `i m s x U u R`, scoped, negatable | only `(?i)` / `(?i:...)`, **global, unscoped**, ASCII fold | `subset` + `divergent` scoping |
| Non-capturing `(?:...)` | grouping, no capture slot | grouping; captures never stored anyway | `done` for search/`-o` |
| Named groups `(?P<n>...)`, `(?<n>...)` | named + numbered capture | parse error | `missing` (loud) |
| Lazy quantifiers `*? +? ?? {m,n}?` | leftmost-first span preference | parsed, then **discarded**; span is leftmost-**longest** | `divergent` for `-o` spans; boolean match unaffected |
| Class sets `&&`, `--`, `~~`, nesting | intersection/difference/symmetric difference, nested classes | flat union only; operators **silently literal** | `divergent` |

Two cross-cutting facts explain most rows:

1. **The engine is byte-oriented and ASCII-only.** `\w` is
   `[A-Za-z0-9_]`, `\d` is `[0-9]`, `\s` is `[\t\n\v\f\r ]`, case
   folding is A–Z↔a–z, `.` is one byte except `\n`, and bytes ≥ 0x80 are
   ordinary non-word bytes. `rg` is Unicode-aware by default; the
   shipped semantics correspond to `rg --no-unicode` / `(?-u)` — except
   that `(?-u)` itself is rejected (§3).
2. **Match reporting is boolean or whole-match span only.** There is no
   capture extraction and no `--replace`/`-r` yet, so capture-related
   syntax only matters for pattern acceptance, not output — until `-r`
   lands.

## 1. POSIX character classes

### 1.1 `rg` semantics

A POSIX class is written **inside** a bracket expression:
`[[:alpha:]]`. The inner `[:name:]` is the class; `[:alpha:]` alone is
an ordinary class matching one of `:`, `a`, `l`, `p`, `h`. All fourteen
classes are ASCII definitions, unaffected by Unicode mode:

| Class | Definition | Class | Definition |
|---|---|---|---|
| `[:alnum:]` | `[0-9A-Za-z]` | `[:lower:]` | `[a-z]` |
| `[:alpha:]` | `[A-Za-z]` | `[:print:]` | `[ -~]` (0x20–0x7E) |
| `[:ascii:]` | `[\x00-\x7F]` | `[:punct:]` | bytes 0x21–0x2F, 0x3A–0x40, 0x5B–0x60, 0x7B–0x7E |
| `[:blank:]` | `[\t ]` | `[:space:]` | `[\t\n\v\f\r ]` |
| `[:cntrl:]` | `[\x00-\x1F\x7F]` | `[:upper:]` | `[A-Z]` |
| `[:digit:]` | `[0-9]` | `[:word:]` | `[0-9A-Za-z_]` |
| `[:graph:]` | `[!-~]` (0x21–0x7E) | `[:xdigit:]` | `[0-9A-Fa-f]` |

Composition rules:

- **Negated form:** `[[:^alpha:]]` is `[^A-Za-z]`. Note the difference
  between `[[:^digit:]abc]` (non-digit **or** `a`/`b`/`c` — union with a
  complement) and `[^[:digit:]abc]` (neither digit nor `a`/`b`/`c` —
  negation of the whole class).
- **Union with anything:** `[[:alpha:]_]`, `[\d[:punct:]]`,
  `[[:upper:]][[:lower:]]+` (capitalised word) all work; a POSIX class
  is one item among others.
- **Unknown name is an error:** `[[:foo:]]` is a parse error in `rg`,
  as is an unterminated `[[:alpha:]`. It is never literal text.

### 1.2 Shipped subset: silent misparse

`rx_parse_class` has no POSIX detection at all (Step 1 spec §2.5
promised a parse error; the code does not deliver one). `[` inside a
class is a literal byte, `:` is a literal byte, and the first `]` that
is not in first position closes the class. So:

| Pattern | `rg` matches | Shipped matches |
|---|---|---|
| `[[:alpha:]]` | one ASCII letter | one byte from `{[, :, a, l, p, h}` **followed by a literal `]`** |
| `[[:digit:]]+` | one or more digits | one byte from `{[, :, d, i, g, t}` then `]+` (one or more `]`) |
| `[[:^alpha:]]` | one non-letter | one byte from `{[, :, ^, a, l, p, h}` then `]` |
| `[[:alpha:]_]` | letter or `_` | one byte from `{[, :, a, l, p, h}` then literal `_` then literal `]` |

That is: `[[:alpha:]]` matches the text `a]` and `[]` but not `a`, and
`[[:digit:]]` matches `d]` but not `5`. A user porting a `grep -E` /
`rg` pattern gets wrong results with no error. This is the single most
misleading divergence in this document.

**Workarounds today:** spell the class out — `[A-Za-z]`, `[0-9]` (or
`\d`), `[A-Za-z0-9_]` (or `\w`), `[ \t]`, `[0-9A-Fa-f]`, etc. The
negated forms become `[^A-Za-z]` and so on, but the union-with-complement
form `[[:^digit:]abc]` has no flat equivalent short of enumerating the
complement bytes.

**Step 3 fix shape:** the class representation is already a 256-bit
bitmap (`rx_bm_set`/`rx_bm_range`/`rx_bm_class`), so a POSIX class is
just another bitmap merge in `rx_class_item`: on seeing `[:`, scan for
`:]`, look the name up in a 14-entry table, merge (or merge-complement
for `[:^name:]`), and error on an unknown name. If that is deferred,
the minimum honest behaviour is to **reject** the `[:...:]` shape with
exit 2, as the Step 1 spec already promised.

## 2. Assertions: `\b`, `\B`, `\A`, `\z`

### 2.1 `rg` semantics

All four are zero-width assertions (they match a position, consume
nothing) and none of them can be quantified (`\b+`, `^*` are parse
errors).

| Assertion | Meaning |
|---|---|
| `\b` | word boundary: exactly one neighbour (left/right) is a word character; text edges count as non-word |
| `\B` | not a word boundary: both neighbours word, or both non-word (including both edges, i.e. empty text) |
| `\A` | start of haystack, regardless of multi-line mode |
| `\z` | end of haystack, regardless of multi-line mode (a trailing `\n` must be matched explicitly: `foo\n\z`) |

Details that matter:

- **Word character is Unicode by default** in `rg`: `\w` is
  alphabetic + marks + decimal digits + connector punctuation + join
  controls, so `é`, Bengali letters, and Arabic-Indic digits are word
  characters and `\b` does not fall inside them. `(?-u)` /
  `--no-unicode` switches `\b`/`\B`/`\w` to the ASCII definition
  `[A-Za-z0-9_]`.
- **`^`/`$` vs `\A`/`\z`:** in `rg`'s default line-oriented search,
  `^`/`$` are line anchors. `\A`/`\z` anchor to the haystack; the
  difference becomes observable with `-U`/`--multiline`, where the
  haystack is the whole file: `rg -U '\Afoo'` does not match `foo` at
  the start of line 2, `rg -U '^foo'` does.
- **Boundary variants:** the Rust `regex` crate also supports
  `\b{start}`, `\b{end}` (boundary with a word character on the
  right/left respectively) and the half-boundaries `\b{start-half}`,
  `\b{end-half}` that `rg -w` is defined in terms of (see
  `docs/step2/parity-word-line.md`). `\<` and `\>` are accepted as
  start-of-word / end-of-word.
- **Inside a class,** `[\b]` is the backspace byte 0x08, not a
  boundary; `[\B]`, `[\A]`, `[\z]` are parse errors.
- `\Z` (end-or-before-final-newline, PCRE/Python) does **not** exist in
  the Rust `regex` crate; `rg 'foo\Z'` is a parse error.

### 2.2 Shipped subset

`\b` and `\B` are implemented (`rx_escape_node` → ops WB/NWB,
`rx_at_wb`) with the ASCII word definition, and `[\b]` is backspace —
all exact for ASCII text, i.e. identical to `rg --no-unicode`. On
non-ASCII text they diverge from default `rg`: every byte ≥ 0x80 is a
non-word byte, so `\w+` on `café` matches `caf`, and there is a `\b`
between `f` and the first byte of `é` where `rg` sees none. Boundaries
can also fall *inside* a multi-byte UTF-8 sequence (between its bytes),
which `rg` never does.

`\A` and `\z` are accepted but are **aliases, not absolute anchors**:
`rx_escape_node` maps `\A` (65) to the same BOL op as `^` and `\z`
(122) to the same EOL op as `$`. Consequences:

- In today's line-oriented search (the engine is fed one line at a
  time), `\Afoo` / `foo\z` behave as `^foo` / `foo$`, which is also how
  they effectively behave in `rg` without `-U`. No observable
  divergence in the current CLI shape.
- The moment the engine is fed a whole buffer (a future `-U`), `\Afoo`
  would match after any `\n` and `foo\z` before any `\n` — silently
  wrong versus `rg -U`. The alias must become distinct ops before or
  with any multiline work.
- The shipped EOL test (`rx_at_eol`) also succeeds before `\r\n` and
  before a trailing `\r`, so `foo\z` matches the line `foo\r`; `rg`'s
  `\z` never matches before a `\r` that is part of the haystack.

Divergent extras, all silent:

- `\b{start}`, `\b{end}`, `\b{start-half}`, `\b{end-half}`: `{start}`
  is not a counted repetition, so it is parsed as literal text —
  `\b{start}foo` searches for a boundary followed by the literal bytes
  `{start}foo`. (`\b{2}` *is* a counted form and is applied as a
  repetition of the assertion; see below.)
- `\<` / `\>` parse as literal `<` / `>` (escaped punctuation), so
  `\<cat\>` searches for the literal text `<cat>`.
- **Quantified assertions are accepted:** the quantifier loop in
  `rx_parse_concat` applies `* + ? {m,n}` to any atom, so `^*`, `\b+`,
  `\A?`, `${2}`-style patterns compile where `rg` errors. Harmless
  semantically (repeating a zero-width test), but it also means
  possessive-looking `a*+` compiles as `(a*)+` (§6.2).

`\Z` is rejected (unknown letter escape), matching `rg`.

## 3. Inline flags

### 3.1 `rg` semantics

| Flag | Effect |
|---|---|
| `i` | case-insensitive (Unicode simple case folding) |
| `m` | multi-line: `^`/`$` match at line boundaries (already `rg`'s line-search behaviour; matters with `-U`) |
| `s` | dot-all: `.` also matches `\n` |
| `x` | verbose: ignore most pattern whitespace and `#` comments |
| `U` | swap greedy/lazy (`a*` becomes lazy, `a*?` greedy) |
| `u` | Unicode mode (on by default); `(?-u)` = ASCII/byte classes |
| `R` | CRLF mode: with `m`, `^`/`$` treat `\r\n` as the line terminator |

Forms and scoping:

- `(?flags)` sets flags from that point to the **end of the enclosing
  group**; `(?flags:...)` sets them for that group only (and is
  non-capturing). Flags can be cleared: `(?-i)`, mixed:
  `(?i-m:...)`, `(?imsx)`. Example: `(?i)foo(?-i)bar` matches `FOObar`
  and `Foobar` but not `FOOBAR`; `a(?i:b)c` matches `aBc` but not
  `AbC`.
- Scoping is lexical and per-branch: `((?i)a|b)` folds only the `a`
  branch's group content after the directive, not the `b` branch.
- CLI equivalents exist for some (`-i`, `--no-unicode`,
  `--multiline-dotall`, `-U`), but inline flags are the only way to
  scope behaviour to part of a pattern.

### 3.2 Shipped subset: only `(?i)`, and it is global

`rx_group_prefix` recognises exactly three `(?...)` forms:
`(?:...)` (§4), `(?i)` and `(?i:...)`. Everything else — `(?s)`,
`(?m)`, `(?x)`, `(?U)`, `(?-u)`, `(?-i)`, `(?ims)`, `(?i-i)`,
`(?ii)` — is a parse error (loud, exit 2). That part is honest.

The divergence is that `(?i)` / `(?i:...)` do not scope. Either form
sets one global bit (header word 15, `pat_icase`); `rx_search` then
folds **every** literal and class in the whole pattern, ASCII-only.
So:

| Pattern | `rg` | Shipped |
|---|---|---|
| `(?i)foo` | `FOO`, `Foo` | same (ASCII) |
| `A(?i)b` | `Ab`, `AB` (not `ab`) | also `ab`, `aB` — the leading `A` folds too |
| `(?i:a)B` | `aB`, `AB` (not `Ab`) | also `Ab`, `ab` — the trailing `B` folds too |
| `(?i)foo(?-i)bar` | `FOObar` | parse error at `(?-i)` |
| `(?s).` , `(?x)a b`, `(?U)a*` | dot-all / verbose / lazy-swap | parse error |

In other words the shipped `(?i)` is exactly equivalent to the `-i`
CLI flag, wherever it appears. Patterns that put `(?i)` at the very
start (the overwhelmingly common idiom) behave identically to `rg`
modulo Unicode folding (`(?i)é` does not fold to `É` here; bytes are
compared as-is). Patterns that scope it diverge silently.

**Fix shape:** real scoping needs the flag state carried through the
parser (a stack or save/restore around groups and alternation
branches) and baked into each literal/class node at parse time — the
bitmap classes make the class half easy (merge the case-swapped bytes,
respecting negation as `rx_state_matches` already does for the global
bit). Until then, documenting "`(?i)` = `-i`" is the honest contract;
rejecting `(?i:...)` and non-initial `(?i)` would be the loud
alternative.

## 4. Non-capturing groups

`rg`: `(?:...)` groups for quantification/alternation without
allocating a capture slot; it does not affect numbering of surrounding
captures: `(a)(?:b)(c)` has groups 1=`a`, 2=`c`.

Shipped: `(?:...)` is fully supported and, since captures are never
stored or reported (no `-r`, `-o` prints the whole match), it is
indistinguishable from `(...)` in every observable way today:
grouping, nesting, empty groups `()`, quantification `(?:ab)+`,
alternation `(?:cat|dog)`. This row is `done` for search purposes.

The only caveat is forward-looking: when capture reporting or `-r`
arrives, `(...)` must start allocating numbered slots while `(?:...)`
must not, and `(?i:...)` / `(?flags:...)` are also non-capturing.
The parser currently returns the inner node directly for all group
forms, so slot allocation will be new machinery, not a tweak.

Related rejections match `rg`'s default engine: lookahead `(?=...)`,
`(?!...)`, lookbehind `(?<=...)`, `(?<!...)`, and atomic grouping
`(?>...)` are parse errors in both (they need `-P`/PCRE2 in `rg`; here
they are simply absent). Backreferences `\1`–`\9` and `\k<name>` are
likewise rejected in both.

## 5. Named groups

`rg` accepts both spellings, `(?P<name>...)` and `(?<name>...)`; the
group is also numbered by opening-parenthesis order. Names are
sequences of alphanumeric Unicode codepoints plus `.`, `_`, `[`, `]`
(e.g. `(?P<year>\d{4})`, `(?<word_1>\w+)`). Duplicate names are
allowed. Names exist for replacement (`rg -r '$year'` / `'${year}'`)
and for capture reporting in library use; for plain line matching they
change nothing.

Shipped: both spellings are parse errors (`rx_group_prefix` accepts
only `:` or `i` after `(?`). This is loud and safe — a ported pattern
fails with exit 2 instead of matching wrongly — but it blocks
copy-pasting patterns from `rg`/PCRE sources that name groups even when
the user only wants to search.

**Workaround today:** rewrite `(?P<name>X)` / `(?<name>X)` as `(?:X)`
(or `(X)`; identical here).

**Step 3 fix shape:** parse and record the name (and allocate the
numbered slot) even before `-r` exists, so the acceptance is real
rather than accept-and-ignore; accept-and-ignore would silently break
the day `-r '$name'` is added on top of it. Note the parser must
distinguish `(?<name>` from lookbehind `(?<=` / `(?<!`, which stay
errors.

## 6. Lazy quantifiers

### 6.1 `rg` semantics

`x*?`, `x+?`, `x??`, `x{m,n}?`, `x{m,}?`, `x{m}?` prefer as **few**
repetitions as possible while still allowing the overall match
(leftmost-first semantics, like Perl/PCRE, not POSIX longest-match).
Greedy forms prefer as many as possible. The preference only decides
*which* match is reported when several are possible; it never changes
*whether* a line matches. Canonical span examples under `rg -o`:

| Pattern | Text | `rg -o` span |
|---|---|---|
| `a+?` | `aaa` | `a` |
| `a+` | `aaa` | `aaa` |
| `a.*?b` | `axbxb` | `axb` |
| `a.*b` | `axbxb` | `axbxb` |
| `a??` | `a` | `` (empty) |
| `<.*?>` | `<a><b>` | `<a>` |
| `a\|ab` → `a|ab` | `ab` | `a` (alternation order, same leftmost-first rule) |

Possessive quantifiers (`a*+`, `a++`) do not exist in the Rust `regex`
crate and are parse errors in `rg`. Stacked quantifiers (`a**`,
`a{2}{3}`) are likewise errors; write `(a{2}){3}`.

### 6.2 Shipped subset: parsed, discarded, longest span

The parser recognises the lazy `?` after `*`, `+`, `?` and after a
counted `{m,n}` — and throws it away (`rx_parse_concat` consumes it
into `lazy`/`lazy2` locals that are never stored). `rx_emit` always
builds greedy splits (body branch first). On top of that, the span
search is explicitly **leftmost-longest**: `rx_match_end_at` keeps
scanning and records the *last* position at which MATCH was reachable.

Consequences:

- **Boolean line matching is unaffected.** `a.*?b` and `a.*b` select
  the same lines; `-c`, `-l`, `-v`, exit codes all agree with `rg`.
  This is why the divergence hides.
- **`-o` spans diverge** on every lazy pattern: `a+?` on `aaa` prints
  `aaa`, `a.*?b` on `axbxb` prints `axbxb`, `<.*?>` on `<a><b>` prints
  `<a><b>`, `a??` on `a` prints `a`. Greedy spans can diverge too via
  alternation order: `a|ab` on `ab` prints `ab` (longest), `rg`
  prints `a` (leftmost-first).
- **Stacked/possessive forms compile:** the quantifier loop accepts
  `a**`, `a*+` (as `(a*)+`, not possessive), `a+*`, `a{2}{3}`,
  `a*??` (lazy `*?` then a real `?`). `rg` rejects all of these.
  (The Step 2 counted-repetition note already names the `a{2}{3}`
  case as a divergence to close.)

**Fix shape:** two pieces, both needed. (1) Store a lazy bit on the
quantifier AST node (the `argm` word is free for STAR/PLUS/QUEST) and
swap the SPLIT branch order in `rx_emit` for lazy nodes, including
the nested-optional expansion of `{m,n}?`. (2) Replace the
longest-match span scan with a priority-ordered Pike VM that records
the first (highest-priority) MATCH and cuts lower-priority threads —
branch order in `rx_add`'s epsilon closure is currently stack-LIFO,
so priority is not even preserved into the thread list. Piece (1)
alone changes nothing observable while (2) still takes the longest
span. Tests must assert `-o` spans; line-match tests cannot see this
feature at all.

## 7. Character-class set operations

### 7.1 `rg` semantics

Bracket expressions are set expressions. Items union implicitly, and
three binary operators combine sub-classes:

| Form | Meaning | Example |
|---|---|---|
| `[ab]` / `[a-z]` / `[^a]` | union / range / negation | — |
| `[x[^xyz]]` | nested class (grouping) | any char except `y`,`z` (the `x` is redundant) |
| `[a-y&&xyz]` | intersection `&&` | `x` or `y` |
| `[0-9&&[^4]]` | subtraction via intersection+negation | digit except `4` |
| `[0-9--4]` | direct difference `--` | digit except `4` |
| `[a-g~~b-h]` | symmetric difference `~~` | `a` or `h` only |
| `[a&&b]` | empty class | matches nothing (valid, never matches) |

Precedence, tightest first: ranges, then union, then
`&&`/`--`/`~~` (equal precedence, left-to-right), then outer negation:
`[^a-z&&b]` is `[^[a-z&&b]]`. A single `&`, `-` (at an edge), or `~`
is a literal; `[\[\]]` escapes brackets. POSIX classes (§1), Perl
classes (`\d` etc.), and Unicode classes (`\p{...}`) can all appear as
items and as operands: `[\p{Greek}&&\pL]`. Because classes nest, `[[]`
is an *unclosed* class error in `rg` (the inner `[` opens a nested
class), while `[]]` is a class matching `]` (`]` first is literal).

### 7.2 Shipped subset: flat union, operators literal

`rx_parse_class` builds one flat 256-bit bitmap: literal bytes, ranges,
`\d\w\s\D\W\S` merges, one optional leading `^` negation applied at
the end. That covers `[abc]`, `[a-z]`, `[^a-z]`, `[\w-]`, `[]a]`
(`]`-first works, as in `rg`), `[-a]`, `[a-]`. Everything set-like
misparses silently because `[`, `&`, `~` are literal bytes and `-`
between two bytes is a range:

| Pattern | `rg` matches (one char) | Shipped matches |
|---|---|---|
| `[a-z&&[^e]]` | lowercase except `e` | one byte from `{a-z, &, [, ^, e}` **then a literal `]`** |
| `[[a][b]]` | `a` or `b` | byte from `{[, a}` then byte from `{b}` then literal `]` — three bytes |
| `[0-9--4]` | digit except `4` | one byte from `{0-9, -, ., /}` (the second `-` forms range `-`–`4`) |
| `[a-g~~b-h]` | `a` or `h` | one byte from `{a-h, ~}` |
| `[a&&b]` | nothing, ever | `a`, `&`, or `b` |
| `[[]` | parse error | class matching `[` |

**Workarounds today:** enumerate the resulting set explicitly
(`[a-df-z]` for `[a-z&&[^e]]`, `[0-35-9]` for `[0-9--4]`,
`[ah]` for `[a-g~~b-h]`). Intersection/difference against a negated
or large set may need the full byte enumeration; there is no general
flat workaround for `[[:^digit:]abc]`-style unions (§1.2).

**Step 3 fix shape:** the bitmap representation is already the right
one — set operations are 8-word AND / AND-NOT / XOR over the existing
node bitmap. The work is parser structure: `rx_parse_class` must parse
a sub-class into its own bitmap (recursion for nesting), apply
`&&`/`--`/`~~` left-to-right at the documented precedence, and treat
an unescaped `[` as opening a nested class rather than a literal
(which changes `[[]` from "matches `[`" to an error, matching `rg`,
and means literal `[` must be written `\[`). POSIX items (§1) slot
into the same item parser. If deferred, at minimum `&&`, `--`, `~~`
inside a class should be **rejected** rather than read as literals —
but note `[a&&b]`-style literal-`&` patterns in the wild are rare,
while `[&]` / `[a&b]` (single `&`) must stay literal.

## 8. Divergence register and Step 3 order

Silent divergences (accepted, wrong language/span) — fix or reject,
in user-impact order:

1. **POSIX classes** (§1.2): common in ported patterns, completely
   wrong result, no error. Implement (bitmap merge) or reject
   `[:...:]`.
2. **Class set operators / nesting** (§7.2): same failure shape,
   less common in shell-grep patterns, more common in `rg` patterns
   copied from Rust code. Implement with the §1 parser work, or
   reject `&&`/`--`/`~~`/nested `[`.
3. **Lazy quantifiers + alternation span** (§6.2): `-o` output wrong
   for `<.*?>`-style extraction patterns, the main use of laziness.
   Needs lazy bit + priority Pike VM span.
4. **`(?i)` scoping leak** (§3.2): wrong only when `(?i)` is not
   effectively whole-pattern. Scope it, or reject non-initial /
   grouped forms.
5. **`\b{start}`-family and `\<`/`\>`** (§2.2): literal-text misparse.
   Implement (half-boundaries are already specified for `-w`) or
   reject `\b{` and `\<`/`\>`.
6. **`\A`/`\z` as line anchors** (§2.2): unobservable in line mode;
   must become distinct ops before any `-U`/whole-buffer mode.
7. **Stacked/possessive quantifiers and quantified assertions**
   (§2.2, §6.2): accepted where `rg` errors; mostly harmless, but
   `a*+` silently meaning `(a*)+` instead of erroring can mask a
   pattern ported from PCRE. Reject in the quantifier loop.

Loud gaps (parse error, exit 2 — safe, just missing): named groups
(§5), flags `m s x U u R` and flag negation/combination (§3.2),
Unicode semantics for `\b`/`\w`/`(?i)` (§0, §2.2). Of these, named
groups are the cheapest acceptance win and `(?-u)` is the flag that
would let users state the engine's actual semantics.

Suggested differential rows for `scripts/rg_diff.sh` when any of the
above lands (span rows need `-o`; the rest are line-match rows):
`[[:alpha:]]+`, `[[:^digit:]]`, `[a-z&&[^e]]+`, `[0-9--4]`,
`a+?`/`a.*?b`/`<.*?>` under `-o`, `A(?i)b`, `(?i:a)B`,
`(?P<w>\w+)`, `\bcat\b` on non-ASCII text, `\<cat\>`.

*End of Step 3 regex-syntax note. Written, not verified.*
