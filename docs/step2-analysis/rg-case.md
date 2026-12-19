# Step 2 analysis — ripgrep case semantics (`-s` / `-i` / `-S`, `(?i)`)

> **Status: analysis only.** Nothing here is implemented by this
> document, and no behaviour of `pirbaba-ripgrep` is claimed verified
> by it. The proof gate remains CI on the exact commit; written is
> not working.
>
> **Sources, checked 2026-12-20.** Installed reference binary
> `ripgrep 14.1.0` (`features:-simd-accel,+pcre2`), probed directly
> with `--no-config` on scratch corpora; every "probed" claim below
> is from that binary. Upstream source clone at
> `~/workspace/ripgrep-ref` (its `Cargo.toml` says **16.0.0**, newer
> than the probed binary): `crates/core/flags/{defs,lowargs,hiargs}.rs`
> (`CaseMode`), `crates/regex/src/{config,ast}.rs` (smart-case
> decision), `crates/pcre2/src/matcher.rs`. CI installs ripgrep from
> apt unpinned, so the CI oracle version is whatever the runner
> ships; where 14.1.0 and the reference source could disagree, the
> binary wins for parity purposes. This repo: `src/main.prr`,
> `src/case.prr`, `src/literal.prr`, `src/rx_engine.prr`,
> `docs/PARITY.md`, `docs/step2/parity-smart-max.md`,
> `tests/cases/04_ignore_case.sh`, `tests/cases/46_smart_case.sh`,
> `scripts/rg_diff.sh`.
>
> **Correction to `docs/step2/parity-smart-max.md`.** Its §1.1 table
> classifies `-S '[^a]+'` as sensitive ("no positive literal"). That
> is wrong, probed and by source: the AST analysis walks into
> bracketed classes without regard to negation, so `[^a]` contains
> a lowercase literal and no uppercase one, and the search **is**
> case-insensitive — `-S '[^a]'` matches neither `a` nor `A` (§3).
> Its proposed byte-scan subset (§1.3) would also get this case
> right only by accident (no `A-Z` byte present). Implementers:
> follow this file on that point.

## 1. The one-sentence model

Case is **one tri-state mode**, not three booleans: `Sensitive`
(default), `Insensitive` (`-i`), or `Smart` (`-S`), and **the last
case flag on the command line wins** — each of `-s`/`-i`/`-S`
overrides the previous two. Smart resolves **once, from the pattern
set alone, before searching**, into sensitive or insensitive; after
that resolution there is no per-file, per-line, or per-alternative
adaptation. Inline regex flags `(?i)` / `(?-i)` are a separate,
scoped layer inside the pattern and override the CLI mode for their
scope in either direction.

Upstream construction, for orientation: `lowargs::CaseMode` is a
single enum field; each flag's `update` assigns it
(`args.case = CaseMode::Sensitive/Insensitive/Smart`), which is the
whole precedence mechanism — there is no negation flag and no
memory of earlier values. `hiargs` maps the final mode onto the
matcher builder (`caseless(false/true)` or `case_smart(true)` for
PCRE2; `case_insensitive(false/true)` or `case_smart(true)` for the
Rust engine). The smart decision itself lives in the regex crate
(`config.rs::is_case_insensitive` over an `AstAnalysis`), not in
the CLI layer.

## 2. CLI surface

| Form | Notes (probed / source) |
|---|---|
| `-s`, `--case-sensitive` | default mode, named explicitly; overrides `-i`/`-S` |
| `-i`, `--ignore-case` | Unicode simple case folding (§4); overrides `-s`/`-S` |
| `-S`, `--smart-case` | §3; overrides `-s`/`-i` |
| `--no-ignore-case`, `--no-smart-case`, `--no-case-sensitive` | **do not exist**; exit `2`, `rg: unrecognized flag …` with similar-flag suggestions. The only way to undo a case flag is a later case flag |
| `--ignore-case=1` (value attached) | exit `2`: `unexpected argument for option '--ignore-case': "1"`. These are switches, never take a value |
| bundles `-iS`, `-Si`, `-is`, `-si`, `-in`, `-Sn` | each letter applied left-to-right, so bundle order is precedence order: `-iS Hello` is smart→sensitive, `-Si Hello` is insensitive (probed) |
| repetition `-ii`, `-SS`, `-i -i` | harmless; same assignment repeated |
| case flag after the pattern | upstream still parses flags after the first positional: `rg hello -i file` searches case-insensitively (probed). This is general upstream argv behaviour, not case-specific — see the argv analysis; this clone treats everything after `PATTERN` as a path (`docs/CLI.md`), a pre-existing divergence that also swallows case flags |
| config file (`RIPGREP_CONFIG_PATH`) | a `--smart-case` in config is prepended to argv, so a later CLI `-s` overrides it (man-page example). This clone has no config file; named here only so "last wins" is understood to span config+argv upstream |

Precedence, all probed on `hello / Hello / HELLO`:

| Args | Pattern | Effective | Matches |
|---|---|---|---|
| *(none)* | `hello` | sensitive | `hello` |
| `-i -S` | `Hello` | smart → sensitive | `Hello` |
| `-S -i` | `Hello` | insensitive | all three |
| `-s -S` | `hello` | smart → insensitive | all three |
| `-S -s` | `hello` | sensitive | `hello` |
| `-i -s` | `hello` | sensitive | `hello` |
| `-s -i` | `hello` | insensitive | all three |

## 3. Smart case: the exact decision

Upstream rule (`config.rs`): insensitive iff the parsed pattern
**contains at least one literal** and **no literal is uppercase**
(Unicode `char::is_uppercase`). "Literal" is an AST notion
(`ast.rs::AstAnalysis`), and its inclusions/exclusions are the
whole game:

- Plain literal characters count, **after escape decoding**:
  `\x68ello` (`h…`) is insensitive, `\x48ello` (`H…`) is sensitive
  (probed). The raw bytes `\`, `x`, `4`, `8` are irrelevant.
- Literals **inside bracketed classes count, including negated
  classes and range endpoints**: `[a-z]+` insensitive (folding then
  expands the class, so it matches `HELLO`), `[A-Z]+` sensitive,
  `[h]ello` insensitive, `[^a]` **insensitive** (matches neither
  `a` nor `A`; probed), `[^A]` sensitive (matches `a`, not `A`).
  The analysis does not look at the negation flag at all.
- Perl/Unicode classes and assertions contribute **no literal**:
  `\w+`, `\pL+`, `\S+`, `\W`, `\d+` alone have `any_literal ==
  false`, so smart resolves **sensitive** (mostly unobservable —
  these classes already match both cases — except where negation
  or a following literal makes it visible).
- An uppercase letter that is **not a literal does not poison**:
  `foo\W` is insensitive (matches `FOO!`; probed), `foo\pL` likewise
  by source. Conversely one uppercase literal anywhere poisons the
  **whole pattern**, across alternations: `hello|FOO` is sensitive
  as a unit; there is no per-branch decision (probed in
  `parity-smart-max.md`, consistent with source).
- Digits/punctuation are literals but never uppercase: `123`,
  `foo!` resolve insensitive (unobservable for the digits
  themselves). The **empty pattern** has no literal → sensitive
  (unobservable; matches every line either way).
- Non-ASCII literals use Unicode uppercase: `-S 'émile'` matches
  `Émile`, `-S 'Émile'` matches only `Émile` (probed).
- **Multiple patterns** (`-e`/`-f`, missing in this clone): all
  patterns are joined into one alternation AST before analysis, so
  the decision is over the union — `-S -e hello -e FOO` is sensitive
  for both, `-S -e hello -e foo` insensitive for both (probed).
  One uppercase literal in any pattern poisons all of them.
- **`-F` fixed strings**: the pattern is escaped and parsed as
  literals, so smart applies to the literal text itself:
  `-F -S hello` insensitive, `-F -S Hello` sensitive (probed).
  Regex metacharacters in a `-F` pattern are literals and count as
  such (never uppercase, so they never poison).
- Inline flags do not feed the decision (`Ast::Flags` is skipped by
  the analysis) and are not overridden by it: `-S '(?i)HELLO'` and
  `-S '(?-i)hello'` both follow the inline flag (probed). §5.

## 4. Insensitive matching: Unicode simple folding

`-i` (and smart-resolved-insensitive) uses **Unicode "simple" case
folding** in the default engine (flag help, probed):

- ASCII folds as expected, in literals, classes, and negated
  classes: `-i '[^a]'` matches neither `a` nor `A`; `-i '[a]'`
  matches `A`.
- Non-ASCII folds by simple (1:1 codepoint) mapping: `-i 'é'`
  matches `É`; `-i 'k'` matches `K` **and U+212A KELVIN SIGN**;
  `-i 'σ'` and `-i 'ς'` each match `Σ`, `σ`, and `ς` (all probed).
- Simple folding never changes length: `-i 'straße'` does **not**
  match `STRASSE`, `-i 'strasse'` does not match `straße`, and
  `-i 'ﬀ'` (U+FB00) does not match `FF`, nor `-i 'ff'` the ligature
  (probed). Full folding (`ß`→`ss`) is not performed.
- `-i 'i'` does not match `İ` (U+0130) or `ı` (U+0131) (probed) —
  no locale/Turkish special-casing.
- Folding applies to the pattern, not to the text as printed:
  output lines are always the original bytes; `-o` prints the
  matched text in its original case (`-o -i HEL` prints `hel`,
  `Hel`, `HEL`; probed).
- PCRE2 (`-P`, missing in this clone) takes the same three modes;
  its smart check is a separate implementation
  (`has_uppercase_literal` over the pattern string) and its folding
  is PCRE2's, so exact equivalence with the default engine is not
  claimed upstream either. Out of Step 2 scope; named so nobody
  treats `-P` case behaviour as already analysed.

## 5. Inline flags `(?i)` / `(?-i)`

- `(?i)` turns folding on from that point to the end of the
  enclosing group; `(?i:…)` scopes it to the group; `(?-i)` /
  `(?-i:…)` turn it off. This layer **beats the CLI mode in both
  directions**: `-s '(?i)Hello'` matches all three cases,
  `-i '(?-i)Hello'` matches only `Hello`, `-i '(?-i:HEL)lo'`
  matches only `HELLO` (all probed).
- Scoping is lexical and nestable; sibling alternatives do not
  leak into each other. `(?i:HEL)lo` matches `hello` and `Hello`
  but not `HELLO` (probed).
- This is regex syntax, so it is meaningless under `-F` (there
  `(?i)` is literal text) and it composes with `-w`/`-x` wrapping
  upstream because the wrap is around the parsed pattern.

## 6. Composition with the rest of the surface

Case mode is orthogonal to output shaping; it only changes which
lines (or spans) match:

- `-w`/`-x`: boundary/whole-line checks apply around the
  case-folded match (`-w -i hello`, `-x -i hello` match all three
  cases; probed). Word-character definition is its own axis
  (Unicode-aware upstream) and does not change with case mode.
- `-v`: inverts after case resolution (`-v -i hello` drops all
  three cases; probed). `-c`/`-l`/`-m` count/list/cap the lines
  that matched under the resolved mode; `-o` prints original-case
  spans (§4). Context lines are printed verbatim regardless.
- `--iglob` / `--glob-case-insensitive` are **path** matching, a
  separate axis from pattern case: `-i` does not make `-g`
  case-insensitive and `--iglob` does not affect the pattern
  (see `docs/step2-analysis/rg-glob.md` §5). Same for ignore-file
  matching (`--ignore-file-case-insensitive`, upstream only).
- Exit codes are untouched by case mode: `0` iff something matched
  under the resolved mode, `1` if not, `2` on error — including
  the unknown-flag errors of §2. A case flag never turns a
  no-match into an error or vice versa.

## 7. Where pirbaba-ripgrep stands today

Read from source, not from a run; all of it unverified until CI.

- **Two independent bits, OR-ed — no tri-state, no `-s`.**
  `src/main.prr` keeps `-i` as flag bit `2` and `-S` as bit `2048`;
  `setup_search` computes `eff = (bit2) OR (bit2048 AND no uppercase
  byte in pattern)` into `eff_icase` (offset 248), consumed by both
  the `-F` path (`lit_search_tbl`) and the regex path
  (`rx_search`/`rx_find_span`). Consequences: `-i -S Hello` is
  **insensitive here, sensitive upstream** (the headline
  divergence); `-S -i` agrees only by accident; `-s` /
  `--case-sensitive` fall into the unknown-flag path and exit `2`
  where upstream searches. `flag_set` is idempotent, so `-ii`/`-SS`
  repetition is already harmless.
- **Smart decision is a raw-byte scan, weaker than even the
  `parity-smart-max.md` §1.3 subset.** `pattern_has_upper` checks
  only for an `A-Z` byte; there is no "at least one literal/lower"
  condition. So `-S '123'`, `-S ''`, `-S '\d+'`, `-S '[0-9]+'` all
  resolve insensitive here vs sensitive upstream — unobservable
  for those patterns, but the same missing condition is what makes
  the scan's reasoning wrong in general. Observable divergences:
  `-S 'foo\W'` sensitive here (the `W` byte), insensitive upstream;
  `-S '[^a]'` insensitive in both, here by accident (no `A-Z`
  byte), upstream by class-literal analysis; `-S '[^A]'` sensitive
  in both. Escaped literals cannot diverge yet only because the
  engine rejects `\x` outright (`rx_escape_char`: unknown
  alphanumeric escape is an error) where upstream decodes it.
  Non-ASCII uppercase never triggers sensitivity (`É` is bytes
  ≥ 128; `case_is_upper` is ASCII-only), so `-S 'Émile'` is
  insensitive here, sensitive upstream.
- **Folding is ASCII-only, byte-wise.** `case_fold`/`lit_fold`/
  `rx_fold` map `A-Z`→`a-z` and nothing else; bytes ≥ 128 never
  fold. So `-i 'é'` does not match `É`, `-i 'k'` does not match
  U+212A, Greek sigma variants do not fold — all documented as
  subset in `docs/PARITY.md` ("ASCII case folding only; Unicode
  folding missing"), and consistent across literal, regex-literal,
  and class paths. The class path is the careful one:
  `rx_state_matches` tests the swapped-case byte against the
  bitmap, with a both-cases-must-be-in-bitmap rule for negated
  classes, which is exactly upstream's `-i '[^a]'` behaviour for
  ASCII. The BMH skip table and the required-literal prefilter are
  built with the same `eff_icase`, so folding cannot be bypassed
  by the fast paths — as long as `eff` is resolved before
  `extract_prefilter`, which it currently is.
- **`(?i)` exists but is global and one-way.** `rx_group_prefix`
  accepts `(?i)` and `(?i:…)` and sets `pat_icase` (header slot
  15) for the **whole program**; `rx_search` ORs it with the CLI
  `eff`. So `(?i:HEL)lo` folds `lo` too (matches `HELLO`, upstream
  does not), a mid-pattern `(?i)` folds text before it, and there
  is no `(?-i)` at all — it is a regex error (exit `2`) where
  upstream searches sensitively, including the `-i '(?-i)Hello'`
  override. `docs/PARITY.md` currently says inline `(?i)` is "not
  claimed", which understates what the code does and hides the
  scoping divergence; one of the two should be corrected.
- **Tests pin only the core.** `tests/cases/04_ignore_case.sh`
  covers `-i`/`--ignore-case` over ASCII corpus, count, `-l`,
  stdin, no-match. `tests/cases/46_smart_case.sh` covers exactly
  two checks (`-S hello`, `-S Hello`). `scripts/rg_diff.sh` diffs
  five `-i` cases and two `-S` cases (`smart-lower`, `smart-upper`)
  against reference `rg`. Nothing pins precedence, `-s`, bundles,
  negated classes under `-S`/`-i`, `foo\W`, `(?i)` scoping, or any
  non-ASCII folding — i.e. every divergence above is currently
  invisible to the suite.

## 8. Recommended Step 2 spec (case slice)

In dependency order; each step is small and separately testable.

1. **Make case a tri-state.** Replace bits `2`/`2048` as
   independent booleans with one mode value (0 sensitive, 1
   insensitive, 2 smart) written by every occurrence of
   `-s`/`--case-sensitive`, `-i`/`--ignore-case`,
   `-S`/`--smart-case`, in argv order, bundles included. Resolve
   smart once in `setup_search`, before prefilter/table building,
   into the existing `eff_icase`. This fixes `-i -S` and adds `-s`
   in one change; unknown `--no-*case*` forms keep exiting `2`.
2. **Tighten the smart scan to the named ASCII subset.** Require
   at least one literal-ish byte and no uppercase literal, where
   the scan at minimum: skips the letter after `\` when it names a
   class/assertion (`d w s D W S b B A z`), so `foo\W` resolves
   insensitive; counts class contents (negated or not) as
   literals, so `[^a]`/`[^A]` resolve as upstream; treats digits
   as literals (`123` insensitive, agreeing observably). Record
   the remaining divergences in `docs/PARITY.md` rather than
   hiding them: decoded escapes (`\x48`, unsupported syntax
   anyway), `\p{...}` (unsupported), non-ASCII uppercase (`É`
   does not poison), and any future `-e` union rule.
3. **Scope `(?i)` or label it.** Either carry a per-node icase bit
   through the AST (and add `(?-i)`), or explicitly document
   global-one-way `(?i)` as a subset divergence in
   `docs/PARITY.md` with a diff case that pins current behaviour
   so it cannot drift silently. Do not leave PARITY saying
   "not claimed" while the code implements a divergent version.
4. **Leave Unicode folding missing, honestly.** ASCII-only folding
   stays the Step 2 subset; `docs/PARITY.md` already says so. If
   any non-ASCII case is ever added, it needs a UTF-8 decode +
   simple-folding table decision of its own — not a byte hack.
5. **Docs in the same commit:** `docs/CLI.md` flag rows for
   `-s`/`-S` and the last-wins rule (CLI.md still describes the
   Step 1 surface), `docs/PARITY.md` `-i` row updated from
   "Step 2 adds `-S`" to the tri-state actually implemented, help
   text gains `-s`.

## 9. Test matrix to add

Fixture: `hello / Hello / HELLO / foo! / FOO! / A / B / a / 123`
plus, for the labelled-divergence cases, `Émile / émile`. Exact
stdout + exit code per check; add the upstream-agreeing rows to
`scripts/rg_diff.sh` so the oracle enforces them.

**Precedence (the §7 headline bug)**

1. `-i -S Hello` → only `Hello`; `-S -i Hello` → all three.
2. `-s hello` → only `hello`; `--case-sensitive hello` likewise.
3. `-S -s hello` → only `hello`; `-s -S hello` → all three;
   `-i -s hello` → only `hello`; `-s -i hello` → all three.
4. Bundles: `-iS Hello` → only `Hello`; `-Si Hello` → all three;
   `-is hello` → only `hello`; `-si hello` → all three.
5. `--no-ignore-case hello`, `--no-smart-case hello`,
   `--ignore-case=1 hello` → exit `2`, empty stdout.

**Smart decision**

6. `-S hello` → all three; `-S Hello` → only `Hello`;
   `-S 'hello|FOO'` → `hello`, `FOO!` (whole-pattern poisoning).
7. `-S '[a-z]+'` matches `HELLO`; `-S '[A-Z]+'` does not match
   `hello`; `-S '[h]ello'` → all three.
8. `-S '[^a]'` matches `B`, `123`, but neither `A` nor `a` line;
   `-S '[^A]'` matches `a`, not `A`. (Pins the §3 correction.)
9. `-S 'foo\W'` → `foo!` and `FOO!`; `-S '\W'` → `foo!`, `FOO!`
   (sensitive, same output, different reason — pin anyway).
10. `-S '123'` → `123`; `-S ''` → every line; `-F -S hello` → all
    three; `-F -S Hello` → only `Hello`; `-F -S 'foo!'` → both
    `foo!`/`FOO!`.
11. Labelled divergence, asserted as-is until §8.2/§8.4 land:
    `-S 'Émile'` currently matches both `Émile` and `émile`
    (upstream: only `Émile`). Flip deliberately with the spec.

**Insensitive matching**

12. `-i '[^a]'` matches `B`, not `A`/`a`; `-i '[a]'` matches `A`;
    `-i -F HELLO` → all three; `-i -w hello`, `-i -x hello` → all
    three; `-v -i hello` → everything except the three cases.
13. `-o -i HEL` → `hel`, `Hel`, `HEL` (original case preserved);
    `-c -i hello` → `3`; `-i zebra` → exit `1`, empty stdout.
14. Labelled divergence: `-i 'é'` currently matches only `émile`
    (upstream: both). Assert as-is; do not add to `rg_diff.sh`.

**Inline flags**

15. `(?i)Hello` → all three; `-s '(?i)Hello'` → all three
    (inline beats CLI). Until §8.3 lands, pin current scoping as a
    labelled divergence: `(?i:HEL)lo` currently matches `HELLO`
    too, and `(?-i)Hello` currently exits `2`; upstream matches
    `hello`/`Hello` only and searches sensitively respectively.
    These two rows flip when per-node icase lands — they must not
    be added to `rg_diff.sh` before then.

Until §8 lands with CI green on the exact commit: **unverified**,
and the parity matrix should keep `-i`/`-S` at `subset` with the
precedence and `-s` gaps named, not implied away.
