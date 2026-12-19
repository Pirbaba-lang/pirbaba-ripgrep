# Step 2 analysis — ripgrep counted repetition `{m,n}`

Status: analysis only. This document implements nothing and claims no
behaviour of `pirbaba-ripgrep` verified. Current-code claims below are
from reading the source, not from running a build; the proof gate
remains CI on the exact commit.

Sources, checked 2026-12-20:

- Installed reference binary `ripgrep 14.1.0` (`/usr/bin/rg`), probed
  directly with `--no-config -o` on scratch input. Every "measured"
  claim about upstream is from that binary.
- This repo: `src/rx_engine.prr` (the live engine), `src/st2_counted.prr`
  (a model selftest, not the engine), `src/main.prr` (error exit,
  literal prefilter), `docs/REGEX_SUBSET.md`, `docs/PARITY.md`,
  `docs/step2/parity-counted.md`, `tests/cases/38_counted_rep.sh`,
  `tests/cases/39_counted_rep_bad.sh`, `scripts/rg_diff.sh`.

Headline finding: counted repetition **is implemented** in the engine
(AST expansion, bounds ≤ 255), but the repo carries **three
inconsistent specifications** of it — engine cap 255 with `{,n}`
accepted, `st2_counted.prr` model cap 1000 with `{,n}` rejected, and
`docs/step2/parity-counted.md` proposing cap 8192 expanded states with
stacked quantifiers and assertion quantifiers rejected — while
`REGEX_SUBSET.md` §4.1 still says `{m,n}` is excluded. Measured
upstream behaviour also contradicts two of parity-counted's premises
(§4). Reconciling to one spec is the work; the boolean core already
matches.

## 1. What upstream rg accepts, measured

Default engine (Rust `regex` crate), no `-P`:

| Form | rg 14.1.0 | Notes |
|---|---|---|
| `a{3}`, `a{2,}`, `a{2,3}` | yes | exact / at-least / range |
| `a{2,3}?`, `a{3}?`, `a{2,}?` | yes | lazy: fewest copies that still match; `a{1,3}?` on `aaa` reports `a` under `-o` |
| `a{0}`, `a{0,0}`, `a{0,1}`, `a{0,}` | yes | `{0}` matches empty at every position |
| `a{007}`, `a{02,003}` | yes | leading zeros fine |
| `a{ 2 , 3 }`, `a{\t2}`, `a{2,\n3}` | **yes** | ASCII whitespace (space, tab, LF, VT, FF, CR) is skipped around the numbers and comma |
| `a{,3}`, `a{}`, `a{,}`, `a{ ,3}` | exit 2 | "repetition quantifier expects a valid decimal" — no `{,n}` form |
| `a{`, `a{2`, `a{2,`, `a{x}`, `foo{bar}`, `a{-1}`, `a{+2}`, `a{2.5}`, `a{2,,3}` | exit 2 | `{` after an atom always starts a quantifier; there is **no literal-brace fallback** |
| `a{3,2}` | exit 2 | min > max, never swapped or clamped |
| `{2}a`, `{2}` | exit 2 | quantifier with no preceding atom |
| `a{2}{3}`, `a*{2}`, `a{2}*`, `a{2}+`, `a+{2}`, `a{2}??` | **yes** | quantifiers stack: `a{2}{3}` is six `a`s, `a{2}+` is possessive-looking but just stacked `+` |
| `^{2}`, `${2}`, `\b{2}`, `\B{2}`, `\A{2}` | **yes** | zero-width assertions may be quantified (harmlessly) |
| `(){2}`, `(?:){2}`, `(a\|){2}`, `(a*){2}` | yes | empty-matching atoms repeat and terminate |
| `(?i){2}a` | exit 2 | a flag directive is not a quantifiable atom |
| `(?i:a){2}`, `(?i)a{2}` | yes | flags scope as usual |
| `\{2\}`, `[{]{2}`, `[a{]{2}` | yes | escaped / in-class braces are literal |
| `a{256}`, `a{10000}`, `a{100000}`, `(a{255}){255}` | yes | no small count cap |
| `a{2147483647}` | exit 2 | "compiled regex exceeds size limit of 104857600" — the bound is compiled size (`--regex-size-limit`), not the count |
| `a{4294967296}` | exit 2 | "decimal literal invalid" — bounds are u32 |

Two consequences worth stating plainly:

1. **Literal braces need escaping or `-F`.** `foo{bar}` is an error in
   rg, not a search for the literal text. Any literal-brace fallback
   is a divergence, however convenient for grepping source.
2. **The only size guard is total compiled size.** A per-bound cap
   like 255 is a subset divergence from the first pattern that
   exceeds it (`a{256}` is an ordinary valid rg pattern), and nesting
   multiplies: `(a{100}){100}` compiles upstream.

## 2. Where pirbaba-ripgrep stands (source audit)

The live path is `rx_parse_concat` → `rx_brace_quant` /
`rx_apply_brace` / `rx_repeat` in `src/rx_engine.prr`. The atom AST
node is **shared** across copies; `rx_repeat` builds `m` concat nodes
for the required copies, a STAR node for `{m,}`, or a nested-optional
tail `(a(a(a)?)?)?` for the `n−m` optional copies. Emit then walks
the shared subtree once per copy, so NFA states are the product while
AST nodes are roughly the sum. Compile failure returns 0 from
`rx_compile`; `src/main.prr` prints `pirbaba-ripgrep: regex parse
error` and exits 2 with empty stdout, before searching.

What already matches rg:

- `a{3}`, `a{2,}`, `a{2,3}`, `{0}`, `{0,0}`, `{0,1}`, leading zeros,
  unanchored substring semantics (`a{3}` matches inside `aaaa`).
- `a{3,2}` rejected (case 39); `{2}a` rejected; `a{2`, `a{2x}`,
  `a{2,3,4}` rejected.
- Group/class/escape atoms: `(ab){2}`, `[ab]{2}`, `\d{2}`, `.{2}`,
  `[{]{2}`, `a\{2}` (literal) all take the ordinary atom path.
- Stacked quantifiers accepted by the quantifier loop (`a{2}{3}`,
  `a*{2}`, `a{2}*`, also `a**`) — accidentally rg-parity, see §4.
- Assertion quantifiers accepted (`^{2}`, `\b{2}` expand to copies
  of the assertion state) — also rg-parity, see §4.
- Empty-matching atoms terminate: the Pike VM visited-generation
  mark breaks epsilon cycles, counted copies add splits, not loops.
- Validation is not skipped by `{0}`: `(a{3,2}){0}` still errors,
  because the inner quantifier is parsed before the outer count.
- Digit accumulation cannot overflow: `rx_brace_num` errors the
  moment the value passes 255, so `a{99999999999999999999}` is a
  clean exit 2, never a wrap or hang.
- The literal prefilter in `src/main.prr` is conservative around
  `{...}`: it drops the preceding byte from the required-literal run
  and skips to `}`, so `{0,...}` can never make the prefilter demand
  a byte the pattern does not require.

## 3. Divergences, ranked

### 3.1 Syntax accepted/rejected the wrong way

| Pattern | rg | pirbaba-ripgrep today | Why |
|---|---|---|---|
| `a{,3}` | exit 2 | accepted as `a{0,3}` | `rx_brace_quant` treats `{`+`,`+digit as a quantifier; `rx_apply_brace` maps missing `m` to 0. `PARITY.md` even documents `{,n}` as a feature — it is a divergence, not a feature |
| `a{`, `a{}`, `a{x}`, `foo{bar}` | exit 2 | literal-brace match | `rx_brace_quant` only fires on digit or `,digit`; anything else falls through to a literal `{` atom (the Step 1 `REGEX_SUBSET.md` §4.1 exception, still live) |
| `a{ 2}`, `a{ ,3}` | `aa` / exit 2 | literal text `a{ 2}` | whitespace after `{` defeats `rx_brace_quant`, so the whole thing is literal |
| `a{2, 3}`, `a{2 }`, `a{ 2 , 3 }` | `aaa` / `aa` | exit 2 | quantifier fires, then `rx_apply_brace` demands `}` where rg skips whitespace |
| `(?i){2}a` | exit 2 | accepted | `(?i)` returns an EMPTY node, indistinguishable from `()`; the quantifier loop happily repeats it. (Separately, `(?i:a){2}` leaks icase to the whole pattern via the global `pat_icase` word — a flag-scoping bug counted repetition merely exposes) |
| `a{256}` … `a{100000}` | yes | exit 2 | per-bound cap 255 in `rx_brace_num` |

The literal-brace rows are the dangerous kind of divergence: the
search succeeds and returns plausible-looking lines for a pattern rg
rejects, so scripts comparing exit codes or users moving patterns
between tools get silent disagreement. `{,n}` is the same shape in
reverse (accepted here, error there).

### 3.2 Lazy forms parsed, then discarded

`rx_parse_concat` consumes the lazy `?` after `}` (and after
`*`/`+`/`?`) and throws it away; the expansion is always greedy.
Boolean match/no-match per line is unaffected — lazy and greedy
accept the same language — so cases 38/39 cannot see this. It is
visible the moment spans are reported: `-o` here is leftmost-longest
(`rx_match_end_at` records the last accepting position), so
`a{1,3}?` on `aaa` reports `aaa` where rg reports `a`, and
`a{0,2}?` reports `aa` where rg reports empty. `PARITY.md` already
names `-o` a leftmost-longest subset; counted repetition inherits
that divergence, it does not create it. Fixing it means priority-
ordered Pike VM threads (split order honoured, first-accept wins),
not a counted-repetition change — but the lazy flag should be stored
in the AST now so the information stops being destroyed at parse.

Note `a{2}??` works out the same on both sides by accident: rg reads
lazy-then-optional, this engine reads lazy-marker-then-`?`-quantifier;
boolean and longest span agree. `a{1,3}??` does not agree on span.

### 3.3 The cap is three caps, and the real one is accidental

- Engine: each bound ≤ 255 (`rx_brace_num`).
- `src/st2_counted.prr`: a standalone bounds-parser model with cap
  1000, `{,n}` rejected, lazy flag recorded — wired only into the
  selftest sum in `main.prr`, never into the engine. It specifies a
  different language from the one that ships.
- `docs/step2/parity-counted.md`: proposes bounds ≤ 8192 and an
  8192-expanded-state budget checked before emit.
- The binding limit in practice is none of these: AST nodes and NFA
  states share one budget, `max = patlen*32 + 4096`, so the effective
  expanded-state ceiling **depends on pattern length**.
  `(a{255}){17}` (4,335 states, 12-byte pattern, budget 4,480)
  compiles by the arithmetic; `(a{255}){18}` (4,590 states) fails
  compile with the generic parse error — yet appending a dead
  alternation branch (`(a{255}){18}|zzz`, 16 bytes, budget 4,608)
  makes the identical expansion compile. A size limit that junk
  padding can raise is not a limit anyone chose; it is also
  undocumented, so the failure reads as a parse error in a valid
  pattern. Failure is at least clean: `rx_new_state` bounds-checks,
  emit returns −1, exit 2, no truncation, no partial search.
- AST size is not O(pattern length) either: `rx_repeat` allocates a
  concat/quest node per copy, so `a{0,255}` is ~509 AST nodes from
  7 bytes. Sharing the atom keeps nesting additive in the AST, which
  is why the state budget, not the node budget, is what bites.

Search cost at the current ceiling is bounded but real: the Pike VM
is O(states × line bytes), and `a{255}` gets no literal prefilter
(the prefilter drops the quantified byte), so a long line of `a`s is
scanned with up to ~255 live states per byte. That is the honest
argument for keeping some explicit expanded-state budget well below
upstream's 100 MB compiled-size limit — but it should be one named
constant, checked before emit, with the divergence stated in
`PARITY.md`, as parity-counted §5 argues. Its specific numbers
(8192 states / 32768 emit visits) are a gate decision; what is not
optional is replacing the patlen-coupled accident.

### 3.4 Stale documentation

- `REGEX_SUBSET.md` §4.1/§6.2/§7 still say `{m,n}` is a parse error
  with a literal-brace exception. Both halves are now wrong.
- `PARITY.md` regex sub-matrix says `subset`, "`{m,n}` `{m,}` `{m}`
  `{,n}`, m,n<=255 AST expansion" — accurate about the code,
  including the divergent `{,n}` — while its main matrix still says
  "no counted repetitions parity". One of those rows must move.
- `scripts/rg_diff.sh` header lists `{m,n}` as deliberately excluded
  while the script runs four counted cases (`counted-rep`,
  `counted-rep-open`, `counted-rep-exact`, `counted-rep-bad`) over
  the 4-line `tests/corpus2/counted.txt`. The cases are the truth;
  the header is stale.
- Coverage is exactly those four differential cases plus cases
  38/39: no `{0}`, no lazy, no group/class atom, no malformed-brace
  row, no cap boundary, no literal-brace row. Every divergence in
  §3.1 is currently untested in both directions.

## 4. Corrections to docs/step2/parity-counted.md

That document is a good spec shape (one REPEAT node, sizing pass
before emit, named cap) but three premises fail against measured rg
14.1.0 and should not be implemented as written:

1. **"No spaces" (§2) is wrong.** rg skips ASCII whitespace around
   bounds and the comma. Rejecting `a{2, 3}` is a divergence, not
   strictness.
2. **Stacked quantifiers (§6) and assertion quantifiers (§3) are
   legal upstream.** Rejecting `a{2}{3}`, `a*{2}`, `^{2}`, `\b{2}`
   would *introduce* divergence where the current engine already
   matches rg. The grouped workaround argument does not apply to
   patterns copied from rg usage. Keep accepting them; the total
   expanded-state budget already bounds stacked products
   (`(a{255}){255}` and `a{255}{255}` are the same blow-up).
3. **"No span output yet" (§4) is stale.** `-o` exists and is
   leftmost-longest, so greedy/lazy *is* observable today (§3.2).
   Either the slice stores the lazy flag and names the span
   divergence, or span parity becomes its own slice — but it can no
   longer be deferred as unobservable.

Its §3.1 (remove the literal-brace exception) and §5 (explicit
expanded-size budget) stand, and §3.1 is a behaviour change the gate
should approve explicitly: patterns like `foo{bar}` that match
literally today become exit 2, exactly as in rg.

## 5. Recommended Step 2 spec (counted slice)

In priority order; items 1–3 are small parser changes, 4 is the
decision, 5 is bookkeeping:

1. **One grammar, rg-shaped.** After an atom, `{` always opens a
   counted quantifier: skip ASCII whitespace, require decimal `m`,
   optional comma + optional decimal `n` (whitespace skipped around
   both), require `}`, reject `m > n`, optional lazy `?`. `{,n}`,
   `{}`, `{x}`, unclosed forms are exit 2. In atom position `{`
   followed by a quantifier shape is exit 2 (already true); a bare
   `{` that cannot start a quantifier after an atom is exit 2, not
   literal. `\{`, `[{]`, bare `}` stay literal. This deletes
   `rx_brace_quant`'s literal fallback and the `{,n}` acceptance.
2. **Keep stacking and assertion quantification** (rg parity,
   already the behaviour); reject quantifying a flag directive —
   `(?i)` must not produce a quantifiable EMPTY node. That needs
   quantifiability recorded per atom (parity-counted §7.2's header
   word) or a distinct node type for the directive.
3. **Store the lazy flag** in the AST node for counted and
   `*`/`+`/`?` quantifiers alike, even before span priority is
   honoured, and name the `-o` leftmost-longest divergence in
   `PARITY.md` until the Pike VM is priority-ordered.
4. **Replace the cap accident with one named budget.** Decide at the
   gate: parity-counted's 8192 expanded states + emit-visit budget,
   or a smaller explicit number — but per-bound 255, model 1000, and
   `patlen*32 + 4096` cannot all survive. Whichever number wins,
   check it in a sizing pass before emit, make the error message
   distinguish over-budget from malformed if an error code can be
   plumbed out, and delete or align `st2_counted.prr` so the selftest
   models the shipped grammar (same cap, same `{,n}` verdict).
5. **Update the stale docs in the same change**: `REGEX_SUBSET.md`
   §4.1/§6, both `PARITY.md` rows (drop `{,n}`, name the cap),
   `rg_diff.sh` header.

Explicitly not claimed after this slice: counts/expansions past the
chosen budget (rg accepts `a{100000}`), lazy/greedy span parity
under `-o`, Unicode atoms under repetition (`\d{4}` is four ASCII
digits), capture semantics for repeated groups (no captures exist).

## 6. Test matrix to add

Each row: exit code + exact stdout; differential rows mirrored in
`rg_diff` against the reference binary, named divergences excluded
by comment citing this file.

1. Forms: `a{0}` matches every line incl. empty; `a{0,}` ≡ `a*`;
   `a{1,}` ≡ `a+`; `a{0,1}` ≡ `a?`; `(ab){2,3}`; `[0-9]{4}`;
   `\d{2,}`; `a{007}`; `a{ 2 , 3 }`; `x{0}y` matches `y`.
2. Malformed, all exit 2 empty stdout: `a{,3}`, `a{}`, `a{`, `a{2`,
   `a{x}`, `foo{bar}`, `a{-1}`, `a{2.5}`, `a{2,,3}`, `{2}a`,
   `(?i){2}a`, `a{99999999999999999999}` (no wrap/hang).
3. Literal braces: `a\{2,3\}` matches literal `a{2,3}`; `[{]x[}]`
   matches `{x}`; `-F 'a{2,3}'` literal; regex `a{2,3}` does not
   match that line (case 38 line 12 already pins half of this).
4. Stacking/assertions: `a{2}{3}` needs six; `a*{2}`, `a{2}*`,
   `^{2}a`, `\b{2}` match as in rg; `(){100}` and `(a?){3}`,
   `(a*){2,}` terminate with correct match/no-match.
5. Cap boundary, at whatever budget §5.4 chooses: largest compiling
   expansion matches, one past it exits 2 empty stdout, nested
   product over budget exits 2, and the same expansion with a dead
   alternation branch appended gives the **same** verdict (the
   patlen-coupling regression test).
6. Lazy/span: until priority-ordered spans land, pin the current
   divergence explicitly (`-o 'a{1,3}?'` on `aaa` → `aaa`, rg → `a`)
   so fixing it is a deliberate test change, not a surprise.
