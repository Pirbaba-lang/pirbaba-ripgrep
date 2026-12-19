# Step 3 — Capture-aware `-o` (leftmost-first), `-U` multiline, Unicode subset

> **Status: specification, not a working claim.** This is Step 3 slice
> 70/100, documentation only. Nothing below is implemented by this file,
> and nothing here is verified until the named cases pass in CI on the
> exact commit that implements them (CI is the judge; no local build is
> proof).
>
> **Where we stand today (Step 2):** `-o`/`--only-matching` exists as a
> **leftmost-longest subset** (`docs/step2/parity-only-matching.md`,
> `docs/PARITY.md`); the Thompson NFA answers existence / a span via an
> anchored re-scan and has **no capture or priority API** (logged as
> R14 in `docs/PIRBABA_PROBLEMS.md`); there is **no `-U`/`--multiline`**;
> matching is **byte-oriented** with ASCII-only `-i`/`-S` folding and
> ASCII `\d`/`\w`/`\s`/`\b` (`docs/REGEX_SUBSET.md` §5,
> `docs/step2/robust-utf8.md`). Groups are structural only — capture is
> not exposed anywhere.
>
> **Reference behaviour** marked *(probed)* was observed from the
> installed `rg 14.1.0` with `--no-config --color=never` while writing
> this note. Re-probe before quoting it against another `rg` version.

This document specifies three coupled pieces of engine work, in the
order they must land:

1. **Capture-aware Pike VM** — priority-ordered threads with capture
   slots, giving true **leftmost-first** spans for `-o` and the capture
   state a future `-r`/`--replace` will need.
2. **`-U`/`--multiline`** — whole-buffer search so a match may span
   lines, plus `--multiline-dotall`.
3. **Unicode subset** — opt-in scalar-aware matching: simple case
   folding, Unicode `\d`/`\w`/`\s`/`\b`, a small `\p{...}` set, and
   scalar character classes — with the limits named, not hidden.

Each piece is a **subset** of upstream. §8 is the honest parity table;
§9 lists what is deliberately not claimed. If implementation cannot
meet a rule below, the divergence gets logged in `docs/PARITY.md` in
the same change — silently shipping different semantics under the same
flag name is the one unacceptable outcome.

---

## 1. Capture-aware `-o`: leftmost-first, with capture slots

### 1.1 What changes, and what does not

- `-o` still prints the **whole match** (group 0), one match per output
  line, left to right, non-overlapping — exactly as Step 2 and as
  `rg` *(probed: `-o '(a)(b)'` on `ab` prints `ab`, not `a` or `b`)*.
  Capture-awareness is an engine property; it does **not** turn `-o`
  into "print group 1". Any future capture *output* belongs to
  `-r`/`--replace` and `--json`, which stay `missing` in Step 3.
- What changes is **which span** is chosen at the leftmost start:
  leftmost-first (alternation order + greedy/lazy quantifiers decide),
  replacing the Step 2 leftmost-longest subset. The Step 2 divergence
  rows close:

  | Pattern | Input | Step 2 (`-o`, longest) | Step 3 target = `rg` *(probed shape)* |
  |---|---|---|---|
  | `a\|ab` → `a|ab` | `ab` | `ab` | `a` |
  | `ab|a` | `ab` | `ab` | `ab` |
  | `(a|ab)+` | `ab` | `ab` | `a` |
  | `a+?` | `aaa` | `aaa` | `a`, `a`, `a` |
  | `a*?` | `aaa` | `aaa` | ``, ``, ``, `` (empty at 0,1,2,3) |
  | `a+`, `[0-9]+` | — | unchanged | unchanged (greedy core already agreed) |

- Boolean line matching must not change: any line that matched before
  still matches. Only spans (and therefore `-o` output, and later
  replace/JSON) become priority-exact. Boolean parity never proved
  span parity; Step 3 is where span parity is actually earned.

### 1.2 Capture semantics (internal, but pinned now)

Pinning these now is what makes a later `-r` a printing feature instead
of an engine rewrite:

- **Numbering:** groups are numbered by opening-parenthesis order,
  starting at 1; group 0 is the whole match. `(?:...)` consumes no
  number. Nested groups number outside-in: `((a)(b))` on `ab` gives
  $1=`ab`, $2=`a`, $3=`b`.
- **Unmatched group:** a group on a branch not taken reports
  start = end = −1 (absent), distinct from an empty match
  (start = end ≥ 0): `(a)|(b)` on `b` gives $1 absent, $2=`b`;
  `(a?)b` on `b` gives $1=`` (empty, present).
- **Repeated group:** the **last** completed iteration wins:
  `(a)+` on `aaa` gives $1=`a` at [2,3); `(ab|a)+` on `aba` gives
  $1=`a` at [2,3). A group inside a quantifier that matched in an
  earlier iteration but not the last keeps its earlier value only if
  the last iteration did not enter it — standard Perl/Rust-`regex`
  behaviour; the test table in §7 must pin one such case
  (e.g. `((a)|b)+` on `ab`: $2=`a` from iteration 1).
- **Counted repetition shares slots:** `{m,n}` expansion copies
  structure, **not** group identity. `(a){3}` is one group whose value
  is the third `a`, not three groups. This is a real hazard in the
  current AST-copy expansion (`docs/step2/parity-counted.md` notes
  groups carry no capture state today): the copy routine must preserve
  the original slot numbers, and a test must prove `(a){3}` reports
  exactly one group.
- **Named groups are deferred:** `(?P<name>...)` and `(?<name>...)`
  remain a parse error (exit 2) in the Step 3 subset, as today, even
  though `rg` accepts them *(probed)*. Numbered captures first; names
  are a parser registry that can land with `-r`. The error message
  must say named groups are not supported yet, not "unknown syntax".
- **Backreferences stay excluded:** `\1`–`\9`, `\k<name>` remain parse
  errors. Captures are recorded, never matched against — that is what
  keeps the engine linear-time. Lookaround likewise stays excluded
  (upstream default engine also lacks both; only `-P`/PCRE2 has them,
  and `-P` stays `missing`).
- **Group limit:** at most **64 capture groups** per pattern in the
  subset; group 65 is a compile error (exit 2) naming the limit,
  never silent truncation. Upstream has no such small cap — this is a
  named subset limit (§9), sized so a thread's capture vector stays a
  fixed, stack-friendly buffer in `.prr`.

### 1.3 Engine design: priority threads + SAVE slots

The Pike VM grows three things; the parser/NFA shape otherwise stays:

1. **SAVE instructions.** Compiling `(...)` emits `SAVE(2·n)` before
   and `SAVE(2·n+1)` after the group body; the whole pattern is
   wrapped in `SAVE(0)`/`SAVE(1)`. `(?:...)` emits nothing. A thread
   carries a capture vector of `2·(ngroups+1)` offsets (byte offsets
   into the searched buffer; −1 = absent).
2. **Priority-ordered thread lists.** Epsilon closure is a DFS that
   visits split branches in preference order (alternation: left
   first; greedy quantifier: body first; lazy: exit first), and the
   current/next lists preserve that order. Deduplication by state id
   keeps the **first** (highest-priority) thread reaching a state and
   drops later ones — that drop is sound precisely because the kept
   thread dominates on every continuation.
3. **Match cut.** When a thread reaches `MATCH` at some position,
   record its capture vector as the best match so far and **cut all
   lower-priority threads**; higher-priority threads keep running and
   may overwrite the recorded match with a preferred (not merely
   longer) one. The search ends when no threads remain. This is the
   whole leftmost-first mechanism — no backtracking, no re-scan per
   candidate start (retiring the O(n²)-worst anchored re-scan R14
   describes).

API shape (names indicative; integrator owns exact signatures, max 6
argument words, no mutable globals, state passed explicitly as today):

```text
rx_compile(pat, patlen, opts)        -> prog | 0 on parse error
rx_ngroups(prog)                     -> capture group count (excl. group 0)
rx_find_cap(prog, text, textlen, from, caps_out) -> 1 match / 0 none
    ; caps_out receives 2*(ngroups+1) offsets; caps_out[0..2) is the span
rx_search(...)                       ; boolean fast path may stay, but must
                                     ; agree with rx_find_cap on existence
```

Costs, stated plainly: copying a capture vector on SAVE makes a step
O(ngroups) in the worst case, so worst-case time is
O(states × input × ngroups) rather than O(states × input). With the
64-group cap and typical patterns (0–3 groups) this is acceptable for
a correctness step; optimisations (copy-on-write vectors, capture-free
fast path when `ngroups = 0` and only existence is needed) must not
change spans, and speed is measured separately (`docs/BENCH.md`),
never traded against span parity. Epsilon cycles (`(a?)*`, `(|a)*`)
must still terminate via the per-position visited set, now keyed by
state id with priority keeping the first arrival.

### 1.4 `-o` iteration rules (unchanged, restated against captures)

- After a non-empty match `[s, e)`, the next search starts at `e`.
  After an empty match, advance by **one unit** — one byte in byte
  mode, one Unicode scalar in Unicode mode (§3), one byte over an
  invalid UTF-8 byte. An empty match immediately at the end of the
  previous non-empty match is **not** emitted (`a*` on `aaa` prints
  `aaa` only; `x*` on `bxa` prints ``, `x`, ``) — the Step 2 §4 rule,
  which needs its golden cases landed if they have not yet.
- `-o` with `-i`/`-S` prints the **original** bytes of the span, not
  the folded form. `-o` with `-F` is unchanged (literal spans).
- `-o -c` keeps the Step 2 open decision open unless the integrator
  closes it in this step: upstream counts match **occurrences**
  *(probed under `-U` too: two `foo\nbar` matches count 2)*. If Step 3
  does not adopt occurrence counting, `-o -c` must be declared
  divergent in `docs/PARITY.md`, not quietly line-counting.

---

## 2. `-U` / `--multiline`

### 2.1 Semantics

- `-U`/`--multiline` lifts the line restriction: the **whole file
  buffer** is the search text, and a match may include `\n`.
  `foo\nbar`, `foo\s+bar`, and `[\s\S]+` can all span lines
  *(probed)*. Without `-U`, behaviour is exactly as today
  (line-oriented; a pattern cannot match across `\n`).
- **`.` still excludes `\n` under `-U`** *(probed: `-U -o '.'` on
  `a\nb\n` prints `a`, `b`)*. `--multiline-dotall` makes `.` match
  `\n` as well; per upstream it has **no effect without `-U`**, and
  the subset accepts-and-ignores it in that case rather than erroring,
  matching upstream. Inline `(?s)` remains a parse error in the
  subset (inline flags generally stay deferred, §9) — dotall is
  spelled with the CLI flag only.
- **Anchors:** `^` matches at buffer start and after every `\n`;
  `$` matches before every `\n` and at buffer end *(probed: `-U`
  `^bar` and `foo$` both match inside `foo\nbar\n`)*. That is the
  same line-anchor meaning the engine already has — `-U` changes the
  buffer, not the anchors. Step 3 additionally admits **`\A`** (buffer
  start only) and **`\z`** (buffer end only) in both modes, since
  whole-buffer search makes the distinction observable *(probed:
  `-U 'bar\z'` matches a final unterminated `bar`)*; `\Z` and `\G`
  stay parse errors. Quantifying any assertion (`^*`, `\A+`) stays a
  parse error.
- **Literal `\n` in the pattern:** upstream rejects it without `-U`
  (exit 2, message pointing at `--multiline`) *(probed)*. Today this
  project silently never-matches such a pattern line-wise. Step 3
  adopts the upstream error: a regex containing a literal newline
  byte (raw, `\n`, or `\x0a` if/when `\xHH` lands) without `-U` is a
  compile-time exit 2 naming `-U`. This is a deliberate behaviour
  change and must be called out in `docs/CLI.md`/`docs/PARITY.md` in
  the implementing change. `-F` fixed strings containing `\n` are
  likewise only meaningful under `-U`; without it, same exit 2.
- **CRLF:** `-U` searches the **raw buffer**, `\r` included — the
  line layer's one-trailing-`\r` strip does not apply, because there
  are no pre-split lines. So `foo\r\nbar` matches CRLF input and
  `foo$` does **not** match `foo\r\n` under `-U` *(both probed)*.
  `--crlf` (which makes `$` match before `\r\n` upstream) stays
  `missing`; the divergence is named in §8, not papered over by
  stripping bytes the user may be searching for.

### 2.2 Output and flag interaction

The printer becomes span-aware: a match maps to the set of lines it
touches, via a line-offset index over the buffer (start offset of
each line; binary search per match). Rules:

| Combination | Step 3 subset behaviour |
|---|---|
| `-U` (plain) | Print every line the match touches, each line once, in order; overlapping/adjacent matches never duplicate a line. A match ending exactly at a `\n` does not pull in the following line; a match that is only `\n` touches the line it terminates. |
| `-U -n` | Each printed line carries **its own** line number *(probed: `foo\nbar` match on lines 2–3 prints `2:foo`, `3:bar`)*. |
| `-U -o` | Print the match span verbatim; a span containing `\n` prints across lines, followed by one terminating `\n`. With `-n`, each line-segment of the span is prefixed with that segment's line number *(probed: `2:foo` / `3:bar`)*. Empty-match iteration follows §1.4 over the whole buffer. |
| `-U -c` | Count **matches**, not touched lines *(probed: two spanning matches count 2, though they touch 4 lines)*. This differs from plain `-c` line-counting and must be documented as such. |
| `-U -l` | Unchanged: path once if any match. |
| `-U -v` | Print lines touched by **no** match *(probed shape: `-U -v foo` on `foo\nbar\n` prints `bar`)*. Inversion is over touched-line sets, not per-line matching. |
| `-U -A/-B/-C` | Context lines around the touched-line range, merged and deduplicated with neighbouring matches, `--` separators as today. |
| `-U -m N` | **Deferred/divergent:** upstream `-m` interacts oddly here *(probed: `-U -m1 'a\nb'` over two matches printed both)*. Step 3 does not invent a meaning: either reject the combination (exit 2, named) or log it divergent — integrator picks, tests pin the pick. |
| `-U` + `-w`/`-x` | `-w` applies at span edges as today. `-x` under `-U` means the match must cover whole lines (start at a line start, end at a line end); if that cannot be honoured exactly, reject the combination rather than approximating. |
| `-U` + binary/hidden/ignore | Unchanged file selection. Binary detection still gates recursive search; an explicit binary file under `-U` is searched as a raw buffer (NULs are ordinary bytes to the engine). |

Known upstream printer quirk, **not** adopted blindly: under `-U -o`,
upstream prints nothing for a match that is exactly `^` (empty) or
exactly `\n`, though exit code is 0 *(probed)*. The subset instead
follows §1.4 uniformly (empty match prints an empty payload line; a
`\n` match prints an empty line plus terminator). This is a named,
deliberate divergence until someone decides bug-for-bug printer
parity is worth it — it must appear in `docs/PARITY.md`, and
differential tests must exclude or special-case these two shapes
rather than "fixing" the engine to match a printer accident.

### 2.3 Costs and limits

- Whole-buffer search needs the file contiguous in memory. That is
  already how this project reads files (`read_all` into a buffer), so
  `-U` adds no new I/O shape — but it removes any future streaming
  option for `-U` runs and makes peak memory O(file size) plus the
  line index. Upstream warns about exactly this *(probed `--help`)*;
  our docs must too. Stdin under `-U` is consumed to EOF before
  searching (already true here; state it in `--help` text).
- No limit on lines spanned by one match. A pattern like `[\s\S]*`
  under `-U -o` legitimately matches the whole file; that is correct
  behaviour, not a hang, and the Pike VM stays linear in buffer size
  for a fixed pattern. Catastrophic patterns remain impossible by
  construction (no backtracking) — `(a+)+$` under `-U` on a long
  non-matching buffer is a required robustness case (§7).

---

## 3. Unicode subset: folding and classes

### 3.1 The mode decision (integrator must pick, explicitly)

Upstream is Unicode-aware **by default**; `--no-unicode` selects byte
semantics. This project is byte-oriented by default today, and
flipping the default silently would change spans, class meanings, and
invalid-UTF-8 behaviour for every existing user and test. Step 3
therefore specifies:

- `--unicode` enables the subset below; `--no-unicode` selects
  today's byte semantics. Both flags are accepted in either order,
  last one wins (upstream-shaped).
- **Default stays byte mode in Step 3**, labelled as a standing
  divergence in `docs/PARITY.md` ("Unicode is opt-in here; upstream
  defaults to it"). Flipping the default is a later, separately
  announced step with its own differential-test pass — not a side
  effect of landing the tables.
- `-F` under `--unicode`: the fixed string is still matched as its
  UTF-8 byte sequence (UTF-8 is self-synchronising, so byte search
  finds exactly the scalar-sequence occurrences); only `-i`/`-S`
  folding and empty-match advance become scalar-aware. A `-F` pattern
  that is not valid UTF-8 under `--unicode` is exit 2 (upstream also
  rejects non-UTF-8 patterns, *probed* in Step 2 notes); in byte mode
  it remains accepted as raw bytes, as today.

### 3.2 Decoding rules (Unicode mode)

- Pattern and input are decoded as **strict UTF-8**: overlong forms,
  surrogate halves (U+D800–U+DFFF), and values above U+10FFFF are
  invalid. An invalid **pattern** is a compile error (exit 2, offset
  named). This needs a real decoder — the existing
  `src/st_utf8_len.prr` probe accepts overlongs/surrogates and must
  not be wired in as-is (`docs/step2/robust-utf8.md` §1).
- **Invalid input bytes never match any Unicode atom** — not `.`, not
  a negated class, not `\W`/`\D`/`\S` *(probed shape: `-o '.'` over
  `78 C3 28 0A` prints `x` and `(`; the lone `C3` is skipped)*. The
  search advances one byte past an invalid byte; literal ASCII around
  it still matches. Anchors and `\b` treat an invalid byte as a
  non-word, non-newline position. Spans therefore never begin or end
  inside a valid scalar, and `-o` output in Unicode mode never splits
  a character — closing the Step 2 byte-span divergence **in this
  mode only**.
- `.` matches one **scalar** except `\n` (with `--multiline-dotall`
  under `-U`, including `\n`). Quantifiers apply to the scalar atom:
  `é+` repeats `é` (in byte mode it still repeats the second byte —
  mode-scoped semantics, both documented). Classes are scalar sets:
  `[é]` is one scalar, `[α-ω]` a scalar range; a reversed range is a
  parse error. Nested classes and set operations (`[a-z&&[^e]]`)
  stay parse errors in the subset — note this changes today's
  "`[` inside a class is a literal" byte-mode rule **only** when the
  `&&` shape is detected; plain `[[]` handling must be pinned by a
  test either way.
- **No normalisation, ever:** precomposed `é` (U+00E9) does not match
  `e` + U+0301, in either mode. No grapheme clusters: a flag emoji or
  ZWJ sequence is several scalars and `.` matches one of them. No
  locale tailoring (Turkish `i` folds the Unicode-default way).

### 3.3 Case folding subset (`-i`, `-S`, class folding)

Folding is **simple case folding** (one scalar → one scalar), which
is what upstream's engine does: `ß` does **not** match `SS` and `ss`
does not match `ß` *(both probed)*; `ß` matches `ẞ` (U+1E9E)
*(probed)*. The Step 3 table covers, at minimum:

| Range / case | Rule |
|---|---|
| ASCII `A–Z` ↔ `a–z` | As today (both modes). |
| Latin-1 letters `À–Þ` ↔ `à–þ` (except `×`/`÷`) | Pairwise ±0x20. `ß`↔`ẞ` (U+00DF↔U+1E9E) as a special pair. |
| Latin Extended-A pairs (e.g. `Āā`, `Œœ`, `Ÿÿ`) | Pairwise table entries; `ſ` (U+017F) folds with `s`/`S`. |
| Greek `Α–Ω` ↔ `α–ω`, plus `Σ`/`σ`/`ς` all equivalent | *(probed: `-i σ` matches `Σ`, `σ`, `ς`)*. Tonos forms (`Άά` etc.) included as table pairs. |
| Cyrillic `А–Я` ↔ `а–я`, plus `Ёё` and common Extended pairs | Pairwise table entries. |
| Specials | Kelvin sign `K` (U+212A) folds with `k`/`K` *(probed)*; `İ` (U+0130) has **no** simple fold and matches only itself; `ı` (U+0131) likewise only itself/`I` per table — pin by test, do not guess. |

Anything outside the table folds to itself (matches only the identical
scalar). That is a subset limit, stated in `--help`/`docs/CLI.md`
wording as "Unicode folding for Latin/Greek/Cyrillic" — never as
"Unicode case-insensitive" unqualified. Folding applies uniformly to
literals, class members, and class ranges (`[é]` under `-i` matches
`É`, *probed*; `[a-z]` under `-i` matches `A–Z` and still not Greek,
*probed*). `-S` smart-case: "has uppercase" is decided over the same
table (a pattern containing `É` is case-sensitive under `--unicode`;
in byte mode `É` still does not trigger sensitivity, as today).

Implementation shape: a sorted range/pair table in a generated
`.prr` data module, produced by a checked-in generator script from a
**pinned Unicode version** (state the version in the generated file
header; Pirbaba std has no Unicode data — log/extend the R-series
problem for the creator chat rather than hand-maintaining tables).
Hand-editing the generated table is forbidden; regenerating with a
new Unicode version is its own reviewed change.

### 3.4 Classes subset (`\d` `\w` `\s` `\b`, `\p{...}`)

In Unicode mode:

- `\d` = Unicode `Nd` **subset**: ASCII, Arabic-Indic (U+0660–0669),
  Extended Arabic-Indic (U+06F0–06F9), Devanagari (U+0966–096F),
  Bengali (U+09E6–09EF) digits at minimum *(upstream matches all of
  these, probed for Arabic-Indic and Bengali)*. Other `Nd` blocks
  join by table regeneration, not by code change.
- `\w` = word scalar **subset**: ASCII word bytes, plus letters and
  marks and decimal digits and connector punctuation from the
  scripts the folding table covers (Latin, Greek, Cyrillic) plus
  Bengali and Devanagari blocks — so `\w+` matches `বাংলা` and `é`
  whole *(upstream shape probed)*, and `\b` no longer falls inside a
  UTF-8 sequence. Full upstream `\w` (Alphabetic + M + Nd + Pc +
  Join_Control over all scripts) is explicitly **not** claimed.
- `\s` = the Unicode `White_Space` list (25 scalars: ASCII six,
  U+0085, U+00A0, U+1680, U+2000–U+200A, U+2028, U+2029, U+202F,
  U+205F, U+3000). This one is small enough to be **complete**, and
  is claimed complete.
- `\D`/`\W`/`\S` are complements over valid scalars (invalid input
  bytes still match nothing, §3.2). Inside `[...]`, class escapes
  union as today; a class escape still cannot be a range endpoint.
- `\p{...}` / `\P{...}` **subset**, everything else exit 2 naming the
  supported set: `\pL`, `\p{L}`, `\p{Letter}`, `\p{Nd}`,
  `\p{Alphabetic}` (over the §3.4 script coverage),
  `\p{Greek}`, `\p{Bengali}`, `\p{Cyrillic}`, `\p{Latin}`,
  `\p{any}` (any scalar; under `-U` including `\n`, without `-U`
  excluding it — upstream shape, *probed* via `--help` text).
  Script properties are block-range approximations in the subset and
  must be labelled as such (e.g. `\p{Bengali}` = U+0980–U+09FF range
  check, which includes unassigned codepoints upstream would reject).
  POSIX classes `[[:alpha:]]` stay parse errors (upstream treats
  them as ASCII-only, *probed* — a trap this subset declines to
  reproduce until it can do so exactly).
- In byte mode, `\p{...}` remains a parse error exactly as today, and
  `\d`/`\w`/`\s`/`\b` keep ASCII meanings. Mode is part of the
  compiled program's options, recorded at compile time; a pattern
  compiled in one mode is never searched in the other.

### 3.5 Performance shape

ASCII fast path first: bytes < 0x80 decode as themselves, so ASCII
input in Unicode mode costs a range check per byte, not a table walk.
Required-literal prefiltering (BMH over pattern bytes) remains sound
in Unicode mode for case-sensitive search because UTF-8 byte sequences
only occur at scalar boundaries; under `-i` with non-ASCII literals
the prefilter must either fold-extract conservatively or disable
itself — a wrong prefilter silently drops matches, which is worse
than slow. Class/fold table lookups are binary searches over sorted
ranges. Any speed claim is measured (`docs/BENCH.md`) against both
byte mode and `rg --unicode`/`--no-unicode`; none is made here.

---

## 4. Interaction summary

|  | Byte mode (default) | `--unicode` |
|---|---|---|
| `-o` span choice | Leftmost-first (new) | Leftmost-first (new) |
| Capture slots | Recorded (internal) | Recorded (internal) |
| `-U` | Whole-buffer, raw bytes | Whole-buffer, scalar atoms |
| `.` | 1 byte ≠ `\n` | 1 scalar ≠ `\n` |
| `-i`/`-S` fold | ASCII | §3.3 table |
| `\d\w\s\b` | ASCII | §3.4 subset |
| `\p{...}` | Parse error | §3.4 subset |
| Invalid UTF-8 input | Ordinary bytes, matchable | Never matches an atom; skipped byte-wise |
| Empty-match advance | 1 byte | 1 scalar / 1 invalid byte |

Orthogonal and unchanged: file selection (ignore/hidden/binary/
glob/type), context merging (extended to touched-line ranges under
`-U`), exit codes 0/1/2 with 2 taking precedence, always-prefix
presentation divergence, `--sort`/parallel/`--json`/`-r` still
`missing`. Colour output, if it ever lands, must highlight the
leftmost-first span — one more consumer that boolean matching could
never have served.

## 5. Error catalogue (additions)

All exit 2, one stderr diagnostic, nothing on stdout, pattern compiled
before any file is opened — the existing contract
(`docs/REGEX_SUBSET.md` §6) extended:

| Shape | Error |
|---|---|
| 65th capture group | Capture group limit (64) exceeded |
| `(?P<n>a)`, `(?<n>a)` | Named groups not supported yet (numbered only) |
| Literal `\n` in pattern without `-U` | Literal newline requires `-U`/`--multiline` |
| Invalid UTF-8 pattern under `--unicode` | Pattern is not valid UTF-8 (offset named) |
| `\p{...}` outside §3.4 set, or in byte mode | Unicode property not supported (supported set named) |
| `[ω-α]` reversed scalar range | Invalid character class range |
| `[\w&&\S]` set operation | Class set operations not supported |
| `\Z`, `\G`, quantified assertion | As today |
| `-U -m`, `-U -x` if integrator rejects (§2.2) | Combination not supported (named) |

## 6. Sequencing inside Step 3

1. **Capture Pike VM + leftmost-first `-o`** (byte mode). Closes the
   Step 2 §1 divergence; no CLI surface change. R14 updated with the
   outcome (span API landed in-project; std-regex ask unchanged).
2. **`-U` whole-buffer + line index + printer rules**, byte mode.
   Includes the literal-`\n` error change and `\A`/`\z`.
3. **UTF-8 decoder + `--unicode`/`--no-unicode` + folding/class
   tables** (generated, pinned Unicode version), then `\p{...}`
   subset. Each table lands with its differential cases, not before.

Each step is independently shippable and independently labelled in
`docs/PARITY.md`; landing (1) does not imply (2) or (3).

## 7. Verification required before any parity claim

1. **Span/capture goldens:** every row of §1.1; capture tables for
   nested, unmatched-vs-empty, repeated-group, counted-sharing
   (`(a){3}` one group), and the `((a)|b)+` retention case — asserted
   via `-o` output where visible and via an engine-level test hook
   (selftest) where captures are internal. Empty-match table from
   Step 2 §4, in both modes (scalar advance: `-o 'x*'` over `éx`).
2. **Multiline goldens:** spanning match plain/`-n`/`-o`/`-o -n`/`-c`/
   `-l`/`-v`/context; `^`/`$`/`\A`/`\z` inside a buffer; `.` vs
   `--multiline-dotall`; CRLF raw-buffer cases (`foo\r\nbar` matches,
   `foo$` does not); literal-`\n` exit 2 without `-U`; final
   unterminated line; match ending exactly at `\n` not pulling the
   next line; `(a+)+$` robustness under `-U` with a timeout.
3. **Unicode goldens:** folding pairs per §3.3 row (incl. `ß`≠`SS`,
   `Σσς`, Kelvin, `İ` self-only); `\d`/`\w`/`\s`/`\b` over Bengali,
   Greek, Arabic-Indic fixtures; `[é]`, `[α-ω]`, reversed-range
   error; each supported `\p{...}` plus one unsupported-property
   error; invalid-input skipping (`C3 28` shape) and invalid-pattern
   exit 2; byte-mode regression: every Step 1/2 case still passes
   unchanged with no `--unicode` flag.
4. **Differential runs** against `rg --no-config --color=never
   --with-filename --sort path` in `scripts/rg_diff.sh` style, with
   `-o` output compared **unsorted** (order is the point), `--unicode`
   cases compared against upstream default and byte-mode cases
   against `rg --no-unicode`, and the two §2.2 printer-quirk shapes
   excluded by name with the reason recorded.
5. **`docs/PARITY.md`, `docs/CLI.md`, `docs/REGEX_SUBSET.md` updated
   in the implementing change**: `-o` row loses "leftmost-longest",
   `-U`/`--unicode` rows appear as `subset` with §8's limits, the
   literal-`\n` behaviour change is called out. Until then the honest
   status line is: "capture-aware leftmost-first `-o`, `-U`, and a
   Unicode subset are specified; implementation and `rg` parity
   unverified."

## 8. Parity summary

| Behaviour | `rg` 14.1.0 | Step 3 subset | Status |
|---|---|---|---|
| `-o` span choice | Leftmost-first | Leftmost-first via capture Pike VM | target, unverified |
| Capture groups | Numbered + named, exposed via `-r`/`--json` | Numbered, internal only; named = error; `-r`/`--json` missing | `subset` |
| Group count | No small cap | ≤ 64, else exit 2 | `subset` (named limit) |
| Backrefs / lookaround | `-P` only | Absent, no `-P` | `missing` (as upstream default) |
| `-U` spanning matches | Yes | Yes, whole-buffer | target, unverified |
| `.` under `-U` / dotall flag | Excludes `\n` / `--multiline-dotall` | Same | target, unverified |
| `^`/`$` under `-U`; `\A`/`\z` | Line anchors; absolute anchors | Same | target, unverified |
| Literal `\n` without `-U` | Exit 2 | Exit 2 (behaviour change) | target, unverified |
| `--crlf` | Yes | No; `-U` is raw-buffer | `missing` |
| `-U -o` empty/`\n`-only match printing | Prints nothing (quirk) | Uniform §1.4 printing | divergent by decision |
| `-U -m` | Odd (probed) | Reject-or-log, integrator picks | open decision |
| Unicode default | On (`--no-unicode` to disable) | **Off** (`--unicode` to enable) | divergent by decision |
| Case folding | Full simple folding, all scripts | Latin/Greek/Cyrillic table; `ß`≠`SS` agrees | `subset` |
| `\d`/`\w`/`\b` | Full Unicode | Script-coverage subset (§3.4) | `subset` |
| `\s` | `White_Space` | `White_Space` complete | target, unverified |
| `\p{...}` | Full property/script set | §3.4 list; scripts = block ranges | `subset` |
| Invalid UTF-8 in Unicode mode | Atoms skip invalid bytes | Same rule specified | target, unverified |
| Normalisation / graphemes | None / scalar-based | None / scalar-based | agrees |

## 9. Honest limits (the short list)

- Written is not working: this file implements nothing; every
  "target" above is unverified until CI is green on the implementing
  commit, and `rg` span parity additionally needs the §7 differential
  runs — unit goldens alone cannot prove leftmost-first.
- Captures are recorded but **not user-visible** in Step 3 (no `-r`,
  no `--json`, no named groups, 64-group cap). Anyone needing
  replacement still needs upstream.
- Unicode here means a **named script subset with simple folding**,
  opt-in, block-approximated script properties, and no
  normalisation/grapheme/locale behaviour. It will disagree with
  upstream on scripts outside the table, by design and on the record.
- `-U` trades memory for span power (whole file resident, stdin to
  EOF) and inherits two open edges (`-m` interaction, printer-quirk
  divergence) plus missing `--crlf`.
- Pirbaba platform gaps behind all of this — no std regex, no Unicode
  data, no `mmap` — remain creator-chat problems (R2/R14 family);
  this design works around them in-project and does not close them.
