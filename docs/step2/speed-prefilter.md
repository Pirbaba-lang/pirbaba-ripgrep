# Step 2 design note — required-literal prefilter (honest limits)

Status: **design only. Not implemented, not measured, no speed claim.**
This note describes a proposed optimisation for the regex path and, just
as importantly, where it cannot help and how it can go wrong. Any number
attached to it later must come from the method in `docs/BENCH.md`, with
output verified equal; until then the only honest statement is "unproven".

## 1. Where we are today (Step 1, as read in the source)

- `src/main.prr` `line_match` dispatches per line: `-F` goes to
  `lit_search` (Boyer-Moore-Horspool, `src/literal.prr`); everything else
  goes to `rx_search`, the Thompson NFA simulator in `src/rx_engine.prr`,
  on **every** line, matching or not.
- The NFA is linear-time-safe, `O(line_length × program_size)`, but it
  still touches every byte of every line with thread-set bookkeeping.
  On a corpus where almost no line can possibly match, that is the waste
  a prefilter exists to remove. That is the whole case for this work;
  there is no other.
- `lit_search` currently **rebuilds its 256-entry BMH skip table on every
  call** (`lit_build_table`: `boraddo(2048)`, 256 initialising writes,
  `mukto` on exit). Per line, that setup alone would swamp any saving
  from skipping the NFA on short lines. So the prefilter is not
  "call `lit_search` first" — it requires hoisting the table (and the
  extracted literal) into matcher state built **once per run**, exactly
  as `docs/ARCHITECTURE.md` already flags for the `-F` path. Without
  that hoist, this optimisation is expected to make things slower, and
  a bench that shows that must be reported as such.

## 2. The idea

Extract, at pattern-compile time, a **required literal**: a byte string
`L` such that *every* match of the regex necessarily contains `L` as a
contiguous substring. Then, per line:

1. BMH-scan the line for `L` (table prebuilt once).
2. Absent → the regex cannot match; skip `rx_search` entirely.
3. Present → run `rx_search` exactly as today. It alone decides.

The prefilter is a *necessary* condition, never a sufficient one.
False positives (literal present, regex does not match) cost a wasted
scan and are fine. **False negatives (literal absent, regex would have
matched) are correctness bugs** — silently missing lines, the worst
failure mode a grep can have. Every extraction rule below is therefore
conservative: when in doubt, extract nothing and run the NFA.

Example: `error: [0-9]+` → required literal `error: ` (7 bytes). Lines
without it never reach the NFA. `foo.*bar` → candidates `foo` and `bar`;
either one alone is required, so pick one (see §4) — note the match must
contain both, but the prefilter only needs one to reject a line.

## 3. Extraction rules (soundness first)

Extraction walks the parsed AST (node types already in `rx_engine.prr`:
`CHAR`, `ANY`, `CLASS`, `BOL`/`EOL`/`WB`/`NWB`, `EMPTY`, `CONCAT`, `ALT`,
`STAR`, `PLUS`, `QUEST`) and computes, per node, either a required
literal or "none". Proposed rules:

| Node | Required literal |
|---|---|
| `CHAR c` | the single byte `c` |
| `CONCAT(a, b)` | the longer/better of the two sides' literals, extended by merging when one side's literal is a suffix/prefix run of `CHAR`s adjacent to the other (see below) |
| `ALT(a, b)` | only a literal required by **both** branches (in practice: usually none; identical literals, or a common required substring, may be kept) |
| `PLUS(a)` | whatever `a` requires (at least one occurrence happens) |
| `STAR(a)`, `QUEST(a)` | **none** — zero occurrences is legal |
| `ANY` (`.`), `CLASS` | none (a class is a set, not a byte string; even `[a]` is left alone in v1 — see limits) |
| `BOL`/`EOL`/`WB`/`NWB`, `EMPTY` | none (zero-width; they constrain position, not content) |

Concatenation merging is where useful literals come from: `e`,`r`,`r`,
`o`,`r`,`:` as separate `CHAR`s must coalesce into `error:` rather than
competing as 1-byte candidates. Implementation sketch: for each node
compute (a) the best required literal anywhere inside it, (b) its
*start-run* — the byte string every match of the node begins with,
possibly empty — (c) its *end-run*, likewise for how every match ends,
and (d) whether it is nullable (can match empty). Then `CONCAT(a, b)`
may join `a`'s end-run with `b`'s start-run into one required literal,
because in any match those bytes really are adjacent. The runs
themselves need nullable care: `CONCAT`'s start-run extends into `b`
only if `a` is an exact literal (start-run = whole match), and
symmetrically at the end; if either side is nullable, the naive join
is unsound and must not happen. `PLUS` keeps its child's runs but is
not exact unless the child is a single fixed byte repeated — in
general `b+` has start-run and end-run `b`, never `bb`. `STAR`/`QUEST`
have empty runs and are nullable; `ALT` keeps a run only if both
branches guarantee the same one. When any of this is in doubt, the
run is empty: a shorter literal is a smaller win, a wrong one is a bug.
This is deliberately the simple, auditable version of what upstream
`regex`'s literal extraction does; we are not reimplementing its full
prefix/suffix/inner-literal machinery in Step 2.

Hard rules, no exceptions:

- **Nullable pattern → no prefilter.** If the pattern can match the
  empty string (`a*`, `x?`, `a|`, ``), every line matches and any
  required literal is a lie. Extraction must return none. (`STAR`/
  `QUEST` returning none covers most of this, but `ALT` with an empty
  branch must too.)
- **Alternation is the trap.** `cat|dog` has no single required
  literal. Picking `cat` would silently drop every `dog` line.
  Multi-literal prefilters (scan for any of a set, e.g. Aho-Corasick)
  are a later step, not this one; v1 extracts nothing here unless both
  branches share a required literal (e.g. `(cat|dog)food` → `food`).
- **Case-insensitivity (`-i`, `(?i)`)**: the literal scan must fold
  ASCII exactly as `lit_search`/`rx_search` do today (`lit_fold`,
  A–Z ↔ a–z only). A literal containing folded letters is fine *only*
  if the scan folds both sides; a case-sensitive scan of a folded
  pattern is a false-negative factory. Bytes ≥ 0x80 are never folded
  (byte-oriented engine, `docs/REGEX_SUBSET.md` §5).
- **Escaped literals are literals.** `\.` `\\` `\n` `\t` `\xHH`-style
  bytes that parse to a single fixed byte are `CHAR`s and may join a
  run. `\d \w \s \D \W \S` are classes and break runs.
- **Anchors don't create literals, but don't destroy them either.**
  `^error:` still requires `error:`; the prefilter may use it (position
  is the NFA's problem). Conversely the prefilter must never *assume*
  position: finding `error:` mid-line proves nothing, it merely fails
  to reject.
- **Line scope.** Search is per line (`line_len_at` strips `\n` and one
  trailing `\r`), so a required literal containing `\n` can never be
  found in the searched buffer even though the pattern "requires" it —
  such a pattern simply never matches a line today, and the prefilter
  must not change that verdict in either direction. Safest v1 rule:
  if the extracted literal contains `\n`, drop the prefilter. Same
  caution for a trailing `\r` interacting with CRLF stripping.
- **Length floor.** A 1-byte required literal (e.g. `a.c`, `[0-9]x`)
  rejects little and still costs a scan of every line. Whether to
  require ≥ 2 or ≥ 3 bytes is a measured decision, not a guess; v1
  should make the floor a named constant so the bench can move it.

## 4. Choosing among candidates

`foo.*bar` offers `foo` and `bar`. Longer is usually more selective,
but selectivity is about byte rarity in real text, not just length
(` the ` is long and everywhere; `zxq` is short and rare). V1 heuristic:
longest literal wins; ties broken by fewest common bytes (space, `e`,
`t`, …) if that stays simple, else first-found. This heuristic will be
wrong on some corpora; that is acceptable for a heuristic and must be
stated as one. It must never affect correctness — any candidate is
sound, only its rejection rate varies.

## 5. Where it helps, where it does nothing, where it hurts

Helps (expected, unmeasured): regex patterns with a long, rare required
literal over a large corpus where matches are sparse — the
`sparse-match` / `no-match` shapes in `docs/BENCH.md` §3.2. The NFA
then runs on a tiny fraction of lines, and BMH skips most bytes of the
rest in table-lookup strides.

Does nothing:

- Patterns with no extractable literal: `.*`, `[0-9]+`, `\w+@\w+`,
  `cat|dog`, `a*`, `^$`. These run exactly as today, plus extraction
  cost once at compile time. A large share of real-world regexes are
  in this bucket; claiming a general "regex is faster" from prefilter
  wins on literal-bearing patterns would be cherry-picking.
- `-F` searches: already BMH; the prefilter is the search.
- Dense-match corpora: if most lines contain the literal, most lines
  still run the NFA, and output cost dominates anyway.

Hurts (must be benched, not assumed away):

- **Double scanning.** Lines that pass the prefilter are scanned twice
  (BMH, then NFA). On short lines, or when the literal is common
  (`the.*` on English text), the prefilter is pure overhead.
- **Short lines.** Per-line fixed costs (function call, table pointer
  chase) are amortised over few bytes. The `many-lines` corpus shape
  exists to expose exactly this.
- **Adversarial/near-match text.** BMH's worst case is quadratic-ish on
  crafted input (e.g. literal `aaaa…ab` over `aaaa…` text): every
  alignment compares deep before shifting by 1. The NFA alone does not
  have this failure mode, so the prefilter *adds* a worst case the
  engine currently doesn't have. Mitigation options (cap comparisons,
  fall back to NFA-only past a budget) are design work for the
  implementation step, and the `near-match` corpus must be in the bench.
- **Compile-time cost** on tiny inputs: extraction + table build is
  once per run, but for `echo hi | pirbaba-ripgrep 'error: [0-9]+'`
  it is all overhead. Small, but measured startup is part of honesty.

## 6. What this is not

- Not SIMD/memchr acceleration. BMH in Pirbaba byte-at-a-time is still
  a scalar loop; upstream `rg`'s prefilter sits on SIMD literal search,
  mmap, and parallel walking, none of which Step 2 has. Closing the
  ratio to `rg` is not a claim this note makes or implies.
- Not a multi-literal (Aho-Corasick) or class prefilter (`[0-9]` →
  "line must contain a digit" via a byte-set scan). Both are plausible
  later steps; each needs its own soundness argument.
- Not a change to match semantics, output, exit codes, or the regex
  subset. If any parity case changes result with the prefilter on,
  that is a bug in extraction, full stop — there is no "mostly equal".

## 7. Verification plan (before any speed sentence is written)

1. **Differential correctness:** every existing parity case
   (`tests/cases/`, `scripts/rg_diff.sh`) must produce byte-identical
   output and exit code with the prefilter enabled and disabled
   (a debug env/flag switch to force-disable is worth its weight here).
2. **Extraction unit cases:** a table of pattern → expected literal
   (or none), covering §3's traps: `cat|dog` → none, `(cat|dog)food`
   → `food`, `a*`/`a|`/`` → none, `ab*c` → `a` or `c` but never `abc`
   (`ac` matches!), `ab+c` → `ab`/`bc`/`b` are sound, `abc` is not
   (`abbc` has no `abc` — wait, it does contain `bc` and `ab`; the
   point stands: only runs guaranteed contiguous may merge, and
   `PLUS` guarantees one occurrence, not adjacency to both neighbours
   as a single string unless the run logic proves it).
   The `ab*c` case is the canonical soundness test: merging across a
   `STAR` is the easiest way to ship silent false negatives.
3. **Bench per `docs/BENCH.md`:** sparse / dense / no-match /
   near-match / many-lines shapes, patterns with and without
   extractable literals, prefilter on vs off vs `rg`, ratios published
   including the workloads where it loses. CI timings labelled as
   smoke only, per that document.

## 8. Open questions for the implementation step

- Extraction on the AST (needs the AST to outlive parsing, or extract
  during compile before it is freed) vs. a separate pattern scan
  (simpler to bolt on, easier to get subtly wrong vs. the real parse).
  AST is the sound choice; cost is plumbing.
- Where matcher state lives: extend the global state buffer in
  `main.prr` (literal addr/len, table addr, icase, enabled flag) vs.
  inside the `rx_engine` program buffer. Either way: built once,
  freed once, no per-line allocation.
- Pirbaba constraints from `docs/ARCHITECTURE.md` (P8/P9) apply as
  usual: small functions, no large array literals, state in buffers.
  Extraction recursion over the AST must be depth-bounded or iterative,
  like the NFA closure already is.
- Does a Pirbaba std gap surface here (e.g. no `memchr`)? If so it
  goes in `docs/PIRBABA_PROBLEMS.md` with a repro, per protocol —
  not worked around silently.

## 9. Bottom line

A required-literal prefilter is the right *shape* of optimisation for
this engine — it attacks the real waste (NFA on lines that cannot
match) with machinery (`lit_search`) the project already has — but it
is sound only under conservative extraction, profitable only on
sparse-match workloads with a decent literal, and a liability on
dense, short-line, and near-match workloads until measured otherwise.
Implement it behind a switch, prove output-identical, publish the
ratios that hurt as well as the ones that help.
