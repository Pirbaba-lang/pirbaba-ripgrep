# Step 2 — Counted Repetition `{m,n}` Parity and the Expansion Cap

Status: **specification only. Not implemented, not verified.** Written is
never counted as working; this slice is done only when CI is green on the
exact commit that implements it, including the acceptance tests in §9.

Scope of this document: one parity slice — counted repetition in the
regex engine (`src/rx_engine.prr`), and the cap that keeps its expansion
bounded. Nothing else in Step 2 is specified here.

## 1. Where we stand

- Step 1 deliberately excluded `{m,n}` (`docs/REGEX_SUBSET.md` §4.1,
  `docs/PARITY.md` regex sub-matrix: `missing`). The engine rejects it:
  `rx_brace_quant` in `src/rx_engine.prr` makes `rx_compile` return 0,
  and `src/main.prr` turns that into `regex parse error` on stderr,
  exit 2, empty stdout.
- Tests `tests/cases/38_counted_rep.sh` and
  `tests/cases/39_counted_rep_bad.sh` already encode the target
  behaviour. Case 38 (`a{2,3}b`, `a{2,}`, `a{3}`) cannot pass until
  this slice lands. Case 39 (`a{3,2}` → exit 2, empty stdout) passes
  today, but for the wrong reason — everything with braces is rejected.
  It must keep passing for the right reason (min > max is invalid).
- Upstream ripgrep (Rust `regex` crate, default engine) supports
  `{n}`, `{n,}`, `{n,m}` and their lazy forms, with no small fixed
  count limit; it bounds the *compiled size* instead (default size
  limit on the order of 10 MB), because counted repetition is the one
  construct whose compiled size is not proportional to pattern length.
  This document adopts the same shape of guard — a cap on expanded
  size — at a scale this engine can honestly serve (§5).

## 2. Syntax accepted

A counted quantifier follows exactly one quantifiable atom (literal
byte, `.`, character class, `\d`-style escape class, escaped literal,
or group — capturing or `(?:...)`):

| Form | Meaning | Equivalent |
|---|---|---|
| `x{n}` | exactly `n` copies of `x` | `x` written `n` times |
| `x{n,}` | at least `n` copies, unbounded | `x{n}` then `x*` |
| `x{n,m}` | between `n` and `m` copies inclusive | `x{n}` then `(x(x…)?)?` optional tail |
| `x{n}?`, `x{n,}?`, `x{n,m}?` | lazy forms: prefer as few copies as possible | split priority swapped (§7) |

Rules:

- `n` and `m` are unsigned decimal integers, ASCII digits only.
  Leading zeros are accepted (`a{007}` is `a{7}`). No sign, no spaces,
  no decimal point: `a{2, 3}`, `a{-1}`, `a{2.5}` are parse errors.
- `0` is a legal bound. `x{0}` matches the empty string (the atom is
  parsed and validated, then contributes nothing); `x{0,}` is `x*`,
  `x{1,}` is `x+`, `x{0,1}` is `x?`, `x{0,0}` matches empty.
- `n > m` is a parse error (`a{3,2}`, case 39). Bounds are never
  silently swapped or clamped.
- Greedy is the default; a single trailing `?` after the closing `}`
  is the lazy marker, exactly as for `*?`/`+?`/`??`.
- Matching stays byte-oriented and unanchored, as everywhere in this
  engine: `a{3}` matches inside `aaaa`, `a{2,3}b` matches `aaaab` via
  its last three `a`s (case 38). Case-insensitive search (`-i`) and
  class bitmaps apply per copy with no extra work, because copies are
  ordinary NFA states (§7).
- Under `-F`/`--fixed-strings` braces are literal text and none of
  this applies; the pattern-length limit is the only bound.

## 3. What is rejected (exit 2, empty stdout, before any file is read)

Every row below is a parse error through the existing contract:
`rx_compile` returns 0, CLI prints one stderr diagnostic, exits 2,
prints nothing on stdout, searches nothing. No silent literal
fallback, no partial output, no crash — for any byte sequence.

| Pattern shape | Why |
|---|---|
| `a{`, `a{2`, `a{2,` | unclosed counted repetition |
| `a{}`, `a{,5}` | missing lower bound — write `a{0,5}` |
| `a{x}`, `a{2x}`, `a{2,3,4}`, `foo{bar}` | not a valid decimal / malformed bounds |
| `a{3,2}` | min greater than max |
| `a{8193}`, `a{0,8193}`, `a{99999999999999999999}` | bound over the cap (§5); digit accumulation must saturate and error, never wrap or hang |
| `(ab){4097}`, `(a{91}){91}` | expanded size over the cap (§5), even though each bound is legal |
| `{2}a`, `a|{2}b`, `({2})` | quantifier with no preceding atom |
| `^{2}`, `${2}`, `\b{2}`, `\B{2}` | quantifier on a zero-width assertion (same rule as `^*` in `REGEX_SUBSET.md` §2.4) |
| `a{2}{3}`, `a*{2}`, `a{2}*`, `a{2,5}??` | stacked quantifiers — one quantifier per atom (§6) |
| `a{2,5}+` | possessive form; not in ripgrep's default engine either |

### 3.1 Behaviour change: literal braces

`REGEX_SUBSET.md` §4.1 made a `{` that does not form a well-formed
counted repetition a literal byte (`a{`, `foo{bar}`, `a{x}` matched
literally). That was **not** ripgrep parity: upstream treats `{` after
an atom as the start of a repetition quantifier and errors if what
follows is not a valid decimal (`a{,5}` included). Step 2 removes the
exception. After this slice, searching for literal braces requires
escaping (`a\{`, `foo\{bar\}`) or `-F`, exactly as with `rg`. `\{` and
`\}` remain literal-brace escapes, `[{]` inside a class remains a
literal, and a bare `}` outside a quantifier remains a literal byte.
This supersedes §4.1 and the §6.2/§6.3 rows that depend on it; updating
`REGEX_SUBSET.md` and the `{m,n}` row of `PARITY.md` (`missing` →
`subset`, cap named) is owed by the implementing change — it is not
done by this document.

## 4. Semantics notes

- **Boolean parity is the claim.** `rx_search` reports match/no-match
  per line; there is no match-span output (`-o` does not exist yet).
  Greedy vs lazy therefore cannot change *whether* a line matches,
  only which span would be reported. The expansion in §7 still wires
  split priority correctly (greedy prefers another copy, lazy prefers
  exit), so a future span feature inherits sane priorities — but span
  parity with `rg -o` is **not** claimed or tested by this slice.
- **Empty-matching atoms must terminate.** `(a?){3}`, `(|a){2,3}`,
  `(a*){2,}`, `(){100}` are legal. The Pike VM's visited-generation
  mark already breaks epsilon cycles; counted copies add splits, not
  a new loop mechanism. These shapes are in the acceptance list (§9)
  because a hang here would be a silent denial of service on a
  one-line pattern.
- **Groups carry no capture state** in this engine, so repeating a
  group copies structure only. If captures ever land, copy semantics
  (last iteration wins, as in `rg`) must be specified then; nothing
  here pre-claims it.
- **Validation is not skipped by `{0}`.** `(a{3,2}){0}` is still a
  parse error: the atom is fully parsed before its count is applied.

## 5. The expansion cap (the decision)

Counted repetition is compiled by **expansion**: `x{2,4}` becomes NFA
states for up to four copies of `x`. Expansion is where a 7-byte
pattern (`a{8192}`) becomes thousands of states, and nesting
multiplies: `(a{91}){91}` is 8,281 copies from 11 bytes. A
per-quantifier limit alone cannot bound this — each bound can be legal
while the product is not. The cap is therefore on the **total expanded
size**, with a per-bound guard only to keep parsing arithmetic sane:

> **`RX_EXPANSION_CAP = 8192` expanded NFA states** (the size of the
> compiled pattern excluding the final MATCH state), and **each bound
> `n`, `m` ≤ 8192**. A pattern over either limit is a parse error
> (exit 2), never truncated, clamped, or searched approximately.

Consequences, by construction:

- `a{8192}` compiles (8,192 states); `a{8193}` is rejected at parse.
- `(ab){4096}` compiles (2 × 4096 = 8,192 states); `(ab){4097}` is
  rejected by total size although 4097 ≤ 8192.
- `(a{90}){91}` compiles (8,190); `(a{91}){91}` is rejected (8,281).
- A plain 8,192-byte literal pattern still compiles: it expands to
  8,192 leaf states, exactly at the cap. The cap is chosen to match
  the existing pattern-length limit (`patlen ≤ 8192` in `rx_compile`)
  so no previously-legal pattern class is newly rejected by size
  alone. (Alternation-heavy patterns pay one split state per `|`, as
  they already do in state count today.)
- Memory at the cap is bounded and known: states are 12 words each,
  scratch is 5 words per state, so the program buffer is
  `24 + 8193×12 + 8193×5 + 16` words ≈ 1.1 MiB worst case, allocated
  once per run. The AST buffer stays proportional to pattern length
  (§7), it does not expand.
- Search cost is the honest reason the cap is not larger. The Pike VM
  is O(states × line bytes) per line in the worst case; `a{8192}`
  against an 8,192-byte line is tens of millions of state steps for
  one line. Upstream absorbs far larger expansions with a DFA and
  literal prefilters; this engine has neither. 8,192 keeps the worst
  case painful-but-finite instead of a hang, and covers every
  realistic grep pattern (dates, hashes `{64}`, columns, padding)
  with two orders of magnitude to spare.

**Named divergence:** upstream `rg` accepts counts and expansions far
past this cap (its compiled-size limit is ~10 MB). `a{10000}` is a
valid `rg` pattern and an exit-2 error here. That is the `subset`
status in the parity matrix, stated plainly rather than hidden. The
cap is one named constant; raising it later requires a benchmark
showing the Pike VM cost is acceptable at the new size, and lowering
it would break patterns that compile today — so 8,192 is the floor
this slice commits to, not a placeholder.

### 5.1 The second budget: expansion work

State count alone does not bound compile-time work. `(){8192}` expands
to zero states but 8,192 emit iterations, and `( (){8192} ){8192}`
would loop ~67 million times producing nothing. So the sizing pass
(§7) also computes **emit visits** — one per AST node visit, copies
counted per iteration — capped at **`RX_MAX_EMIT_VISITS = 32768`**,
over which is likewise exit 2. 32,768 is above the visit count of any
pattern legal today (an 8,192-byte pattern visits at most ~16,383 AST
nodes), so this budget only ever bites on counted-repetition blow-up,
which is exactly its job. `(){8192}` compiles; `((){200}){200}`
(40,000 visits) is rejected.

### 5.2 Alternatives considered and rejected

- **Per-quantifier cap only** (e.g. each bound ≤ 1000): nesting and
  grouping multiply straight past it; the bound that matters is the
  product. Rejected as the primary guard (kept only as the parse-level
  8192 bound check).
- **No cap / match upstream's ~10 MB**: memory is not the binding
  constraint here, Pike VM time is. Rejected until the engine has a
  faster search core.
- **Counter states instead of expansion** (one state plus a per-thread
  counter): threads in the Pike VM are bare state ids, deduplicated
  by visited-generation; counters make same-state threads distinct
  and force a redesign of the thread lists. Correct long-term answer,
  wrong size for this slice.
- **AST cloning / textual pre-expansion** (`a{2,4}` rewritten to
  `aaa?a?` before parsing): blows up the AST buffer, breaks pattern
  offsets in errors, and re-parses class/group syntax per copy.
  Expansion belongs at emit time (§7), where the AST stays small.

## 6. Stacked quantifiers

One quantifier per atom, where a quantifier is `*`, `+`, `?`, or a
counted form, each with optional lazy `?`. `a{2}{3}`, `a*{2}`,
`a{2}*`, `a**` are parse errors; write `(a{2}){3}`. This is a named
divergence — upstream accepts stacked counted repetition
(`a{5}{5}` ≡ `a{15625}` in the `regex` crate's own docs) — accepted
here because the grouped form expresses the same language, the total
cap (§5) already bounds the grouped product, and a single-quantifier
parser rule keeps the quantifier loop in `rx_parse_concat` auditable.
Note the current engine's quantifier loop actually *accepts* stacking
(`a**`, `a*+`) contrary to `REGEX_SUBSET.md` §2.6; this slice touches
that loop anyway and must bring it to the one-quantifier rule for all
quantifier kinds, not just counted forms.

## 7. Implementation shape (for the implementing change)

Non-normative in detail, normative in the invariants: AST stays
O(pattern length), expansion happens once at emit, both budgets are
checked **before** any state is emitted, and no function exceeds the
workspace limits (≤ 6 argument words, small locals, explicit state
buffer, no mutable globals).

1. **AST node type 14 (REPEAT).** `baam` = child node, `daan_dik` =
   `m` (lower bound), `argm` packs the rest: bounded form
   `argm = (n+1)×2 + lazy`; unbounded form `argm = lazy` (0 or 1).
   Decode: unbounded iff `argm < 2`; `lazy = argm % 2`;
   `n = argm/2 − 1` when bounded. Bounds ≤ 8192 keep this exact in a
   `songkhya`. One node per counted quantifier, however large the
   count — the AST buffer sizing (`maxnodes = 3×patlen + 16`) is
   unchanged.
2. **Parser.** `rx_parse_concat` gains the counted form in its
   quantifier dispatch: on `{`, parse bounds with a saturating decimal
   reader (error the moment the value exceeds 8192, however many
   digits follow), require `}` in the right place, reject `m > n`,
   consume an optional lazy `?`, emit one REPEAT node. The
   `rx_brace_quant` rejection in `rx_parse_atom` is replaced by:
   `{` in atom position is an error (quantifier with no atom).
   Zero-width atoms (`^`, `$`, `\b`, `\B`, and the `(?i)` directive,
   which returns an EMPTY node) must be distinguishable from a
   quantifiable empty group `()`: record quantifiability in a free
   header word (17) set by `rx_parse_atom`, checked before any
   quantifier is applied. While in this loop, also store the lazy
   flag in `argm` for STAR/PLUS/QUEST nodes (today it is parsed and
   discarded) and honour it in split order, so all quantifier kinds
   behave alike.
3. **Sizing pass.** One recursive walk, `rx_expanded_size`, computing
   both budgets with saturating arithmetic (sentinel = cap+1, checked
   multiplication — never compute a product that can overflow first):
   leaf (CHAR/ANY/CLASS/anchors) = 1 state; EMPTY = 0;
   CONCAT = sum; ALT = sum + 1; STAR/PLUS/QUEST = child + 1;
   REPEAT bounded = `n×child + (n−m)` (the optional tail pays one
   split per optional copy); REPEAT unbounded = `(m+1)×child + 1`
   (required copies plus one star copy and its split). Visits: 1 per
   node, REPEAT counts `copies × child_visits` (copies = `n` bounded,
   `m+1` unbounded). Pack both results in one return word
   (`states×65536 + visits`) or run two passes — either is fine, but
   the check happens before allocation of the program buffer.
4. **Buffer sizing split.** Today one `max` sizes both AST and
   states. After this slice they differ: `maxnodes` from pattern
   length as now; `maxstates` = expanded size + 1 (MATCH), ≤ 8193,
   from the sizing pass. Parse first into the AST buffer, size, then
   allocate the program buffer (`24 + maxstates×12` state words,
   scratch `maxstates×5 + 16` words after them, as the current
   formula). Header word 3 stays `maxstates`, word 12 stays
   `maxnodes`; scratch offsets in `rx_add`/`rx_search` must derive
   from `maxstates`, never from pattern length. `rx_new_state`'s
   existing bound check remains as a belt-and-braces guard: emit
   returning −1 still fails the whole compile with exit 2.
5. **Emit.** REPEAT emits iteratively over copies, recursively only
   into the child subtree, so copy count does not add call depth:
   - Bounded: build the optional tail inside-out —
     `tail = next`; repeat `n−m` times:
     `body = emit(child, tail)`; `tail = SPLIT(body, next)` greedy or
     `SPLIT(next, body)` lazy. Skipping any level exits straight to
     `next`, which gives true nested-optional priority
     (`x(x(x)?)?`), not independent optionals. Then emit `m` required
     copies: `tail = emit(child, tail)`.
   - Unbounded: create the star split first (greedy
     `SPLIT(body, next)`, lazy `SPLIT(next, body)`), emit one child
     copy looping back to it, patch the split, then emit `m` required
     copies in front. `x{0,}` degenerates to exactly the STAR shape.
   - Exact (`m = n`) is the bounded path with an empty optional tail;
     `x{0}` emits nothing and returns `next`.
6. **Errors.** The existing contract needs no change: any failure
   above returns 0 from `rx_compile` → generic `regex parse error`
   diagnostic, exit 2, empty stdout, before searching. A diagnostic
   naming the cap specifically would need an error code plumbed past
   the freed program buffer; nice-to-have, not required by this slice,
   and not to be faked by printing from inside the engine.

Known pre-existing risk this slice does not fix: parser and emit
recursion depth grows with group nesting and concatenation length
(a left-leaning CONCAT tree over 8,192 atoms recurses ~8,192 deep in
`rx_emit` today, and the sizing pass adds a walk of the same depth).
The cap bounds states and visits, not stack depth. If CI shows a
stack failure at pattern-length extremes, that is its own fix
(iterative emit / nesting limit), not a reason to shrink the cap.

## 8. Parity summary

| Behaviour | `rg` (default engine) | pirbaba-ripgrep after this slice |
|---|---|---|
| `x{n}`, `x{n,}`, `x{n,m}`, lazy forms | yes | yes — `done` for the boolean-match claim |
| `x{0}`, `x{0,}`, empty-matching atoms | yes | yes |
| malformed braces (`a{,5}`, `a{x}`, `a{2`) | parse error | parse error (behaviour change, §3.1) |
| `a{3,2}` min > max | parse error | parse error |
| literal `\{`, class `[{]`, bare `}` | literal | literal |
| counts / expansion past 8,192 states | yes (size limit ~10 MB) | **exit 2 — named divergence** |
| stacked quantifiers `a{5}{5}` | yes | **exit 2 — named divergence**, use `(a{5}){5}` |
| quantifier on assertion `^{2}` | error | error |
| greedy/lazy match *span* | leftmost-first span | not claimed (no span output yet) |
| Unicode-aware atoms under repetition | yes | no — byte-oriented, as everywhere (`\d{4}` is four ASCII digits) |

Overall row status after implementation: `subset`, with the cap and
stacking divergences named — not `done`, and not parity.

## 9. Acceptance tests (owed by the implementing change)

CI is the judge; no local run is proof. Minimum set, in the existing
`tests/cases/` style (exit code + exact stdout, stderr empty-or-
diagnostic as appropriate):

1. Cases 38 and 39 pass (38 newly, 39 for the right reason).
2. Forms: `a{0}` matches every line incl. empty; `a{0,}` ≡ `a*`;
   `a{1,}` ≡ `a+`; `a{0,1}` ≡ `a?`; `(ab){2,3}`; `[0-9]{4}` on
   dates vs 3-digit lines; `\d{2,}`; `a{007}`; lazy `a{2,4}?`
   boolean-equal to greedy on the same fixture.
3. Cap boundary: `a{8192}` matches an 8,192-`a` line, not 8,191;
   `a{8193}` exit 2 empty stdout; `(ab){4096}` compiles,
   `(ab){4097}` exit 2; `(a{90}){91}` compiles, `(a{91}){91}` exit 2;
   `(){8192}` compiles and matches empty; `((){200}){200}` exit 2
   (visit budget) and returns promptly — no hang.
4. Malformed table (§3): every row exit 2, empty stdout, including
   `a{99999999999999999999}` (no wrap, no hang) and `{2}a`.
5. Literal braces: `a\{2,3\}` matches the literal line `a{2,3}`;
   `[{]x[}]` matches `{x}`; `-F 'a{2,3}'` matches literally and
   `a{2,3}` as regex does not match that line (case 38 line 12).
6. Empty-atom termination: `(a?){3}`, `(|a){2,3}`, `(a*){2,}` against
   `b`, ``, `aaa` — correct match/no-match, no timeout.
7. Differential check against upstream `rg` (via `scripts/rg_diff.sh`
   or its successor) over the valid-pattern fixtures above; the only
   expected divergences are the two named in §8 (over-cap, stacking),
   listed explicitly in the diff harness rather than silently skipped.

## 10. Open questions for the gate

- Is 8,192 the right cap, or does the user want a smaller, faster
  worst case (e.g. 1,024) at the cost of rejecting `a{2000}`-class
  patterns `rg` accepts? This document recommends 8,192 for the
  pattern-length coherence in §5; it is a one-constant change either
  way, but lowering it after release breaks compiling patterns.
- Stacked quantifiers (§6): accept the divergence, or spend the extra
  parser complexity for full `rg` parity here? Recommendation: accept
  for this slice; revisit only if a real pattern needs it.
