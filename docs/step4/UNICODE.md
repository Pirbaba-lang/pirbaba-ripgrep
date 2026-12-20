# Step 4 — Unicode tables and case folding: scope, subset limits, generation plan

> **Status: specification and generation plan, not a working claim.**
> This file implements nothing. Nothing below is verified until the
> implementing commits are green in CI and the differential runs in §8
> pass against the pinned upstream `rg`; written is not working, and a
> generated table sitting in the tree is not Unicode support.
>
> **Where we stand today (Step 3):** matching in `src/main.prr` is
> byte-oriented. `-i`/`-S` folding is ASCII plus a Latin-1 byte trick
> (`fold_byte`: second UTF-8 byte `0x80`–`0x9E`, except `0x97`, `+0x20`,
> which pairs `À`–`Þ` with `à`–`þ` and nothing else); `\d`/`\w`/`\s`/`\b`
> are ASCII classes with high bytes treated as word bytes in the subset
> documented in `docs/PARITY.md`/`docs/BENCH.md` ("ASCII + Latin-1
> folding, no full tables"). The richer model in
> `docs/step3/capture-unicode.md` §3 (Latin/Greek/Cyrillic folding,
> script-subset classes, opt-in `--unicode`) was specified there; the
> shipped subset is smaller, and `src/st3_unicode_fold.prr` /
> `src/st3_unicode_class.prr` are selftest models, not tables wired into
> search. This is Pirbaba problem **R19** (`docs/PIRBABA_PROBLEMS.md`:
> no Unicode tables in std), and Step 4 is where it is closed
> in-project or honestly left open.

Step 4 replaces hand-written ranges with **generated tables from a
pinned Unicode Character Database (UCD) release**, complete for a
named set of properties, and wires them into the search engine as
scalar (Unicode code point) semantics. The subset is in *which
properties and syntax* are supported — never in silently truncating a
supported property to a few scripts. A table that claims `\p{L}` but
only covers Latin and Bengali is worse than no `\p{L}`: it fails
silently on exactly the input the user cannot see. Every limit below
is therefore either a parse error (exit 2, supported set named) or a
named divergence in `docs/PARITY.md`, landed in the same change.

---

## 1. The mode decision (gate: user ruling required before implementation)

Upstream `rg` is Unicode-aware **by default**; `--no-unicode` selects
byte semantics. This project is byte-oriented by default today, and
`docs/step3/capture-unicode.md` §3.1 deliberately kept it that way for
Step 3. Landing full tables while keeping Unicode opt-in would leave
the default invocation divergent on all non-ASCII input, which is the
main thing R19 exists to fix.

**Recommendation for Step 4:** Unicode becomes the default, matching
upstream. `--unicode` is accepted as an explicit no-op spelling of the
default, `--no-unicode` selects today's byte semantics, both may
appear and the last one wins. The flip lands as its **own final slice**
(§7, slice 4), after the tables and scalar engine are proven behind
`--unicode`, with its own differential pass and a `docs/CLI.md` /
`docs/PARITY.md` / `docs/REGEX_SUBSET.md` update calling out the
behaviour change. Byte mode is not deleted: it is the `--no-unicode`
contract, and every Step 1–3 byte-mode case must keep passing under it
unchanged.

If the user rules against flipping the default, the fallback is
Step 3's position — `--unicode` opt-in, default byte — and
`docs/PARITY.md` must keep saying so in those words. Either way the
decision is recorded before slice 1 starts; the tables and semantics
below are identical under both rulings, only the default differs.
What is not acceptable is flipping the default as a side effect of
landing the generator.

---

## 2. Scope: what the tables cover

### 2.1 Properties generated (complete for the pinned UCD version)

| Table | UCD source | Used for |
|---|---|---|
| Simple case folding map | `CaseFolding.txt`, status `C` + `S` only | `-i`, `(?i)`, `-S` resolution, class folding, `--iglob` (§3.4) |
| `Uppercase` (derived) | `DerivedCoreProperties.txt` | `-S`/`--smart-case` "has uppercase literal" test |
| `Alphabetic` (derived) | `DerivedCoreProperties.txt` | `\w`, `\p{Alphabetic}` |
| `White_Space` | `PropList.txt` | `\s`, `\p{White_Space}` |
| `Join_Control` | `PropList.txt` | `\w` (U+200C/U+200D) |
| General Category, all values | `DerivedGeneralCategory.txt` | `\p{L}`, `\p{Lu}`, `\p{Nd}`, … (§2.2) |
| Script (`sc`), all values | `Scripts.txt` | `\p{Greek}`, `\p{sc:Greek}`, … (§2.3) |

"Complete" means complete **for that property at the pinned UCD
version**: every code point the UCD assigns, in every script and
plane, including astral scripts (Deseret, Osage, Adlam, …). There is
no script allowlist and no BMP-only cut. If a property cannot be
generated complete within the size budget (§6.3), it leaves the scope
list and becomes a parse error — it does not ship truncated.

Two values are computed, not stored: `Cn` (unassigned) and
`sc=Unknown` are the complement of the assigned ranges, and
`\p{any}` / `\p{ascii}` are special cases in the parser. The
generator must still prove the partition (§6.4) so the complement is
exact.

### 2.2 General Category syntax

Supported: `\pL`, `\p{L}`, `\p{Letter}`, and likewise every one- and
two-letter category (`Lu`, `Ll`, `Lt`, `Lm`, `Lo`, `Mn`, `Mc`, `Me`,
`Nd`, `Nl`, `No`, `Pc`…`Po`, `Sm`…`So`, `Zs`, `Zl`, `Zp`, `Cc`, `Cf`,
`Cs`, `Co`, `Cn`) with their long names from
`PropertyValueAliases.txt` (`Uppercase_Letter`, `Decimal_Number`, …),
plus the explicit-key spellings upstream accepts (`\p{gc:L}`,
`\p{General_Category:Letter}` shape — the exact separator(s) are
probed against the pinned `rg` at implementation and only those are
accepted; accepting a spelling upstream rejects is also a divergence).
`\P{...}` is the complement over valid scalars (§4). Aliases are
generated from `PropertyValueAliases.txt`, not hand-typed, so a
spelling either resolves exactly or errors.

### 2.3 Script syntax

Supported: `\p{Greek}`, `\p{Bengali}`, the explicit-key spellings
upstream accepts (`\p{sc:Greek}` / `\p{Script:Greek}` shape, probed
as in §2.2), and the four-letter codes (`\p{Grek}`, `\p{Beng}`), for every script value in `Scripts.txt` plus `Common`,
`Inherited`, and computed `Unknown`. This replaces the Step 3 spec's
block-range approximation (`\p{Bengali}` = U+0980–U+09FF): Step 4
ranges are the real `sc` ranges, so unassigned code points inside a
block do **not** match, matching upstream.

Not supported (parse error naming the supported set):
`\p{scx:...}` / Script_Extensions, and every other Unicode property
— `Age`, `Block`, `Bidi_Class`, `East_Asian_Width`, `Emoji`,
`Grapheme_Cluster_Break`, `Line_Break`, `Word_Break`, numeric values,
`Case_Ignorable`, `Changes_When_*`, etc. Of the §2.1 binary
properties, `Alphabetic` and `White_Space` are also spelled
`\p{...}`; `Uppercase` and `Join_Control` are internal tables
(smart-case / `\w`) and are only exposed as `\p{...}` if the pinned
upstream accepts those spellings — probed, not assumed.
Upstream supports more of these; each absence is a `subset` row, not
a silent approximation.

### 2.4 Perl classes and boundaries (Unicode mode)

Exactly the upstream (Rust `regex` crate) definitions, built from the
§2.1 tables — no project-invented variants:

- `\d` = `Nd`. `\D` its complement over valid scalars.
- `\s` = `White_Space` (25 scalars at current UCD versions; the
  generator emits whatever the pinned version says — the count is
  reported, not assumed). `\S` complement.
- `\w` = `Alphabetic` ∪ `M` (all marks) ∪ `Nd` ∪ `Pc` ∪
  `Join_Control`. `\W` complement. This is what makes `\w+` match
  `বাংলা` whole (vowel signs are `Mc`/`Mn`, inside `M`) and keeps
  `\b` from falling inside a UTF-8 sequence.
- `\b` / `\B`: word boundary by the `\w` definition above — a
  position between a `\w` scalar and a non-`\w` scalar (or input
  edge). This is the regex-crate boundary, **not** UAX #29 word
  segmentation. `\b{start}`, `\b{end}`, `\b{start-half}` etc. stay
  parse errors unless a separate slice adds them; tables alone do
  not grant them.
- `-w`/`--word-regexp` neighbour test uses the same `\w` scalar
  definition in Unicode mode (so `-w cat` rejects `écat`), ASCII in
  byte mode, as today.
- POSIX classes `[[:alpha:]]`, `[[:digit:]]`, … keep their
  upstream ASCII-only meaning in both modes. They are not widened
  by the tables; widening them would be a divergence, not parity.

### 2.5 Atoms, classes, quantifiers

In Unicode mode the engine consumes **scalars**: `.` is one scalar
except `\n` (including `\n` only under `-U --multiline-dotall`, as
specified in Step 3); `[é]` is one scalar, `[α-ω]` a scalar range,
reversed ranges are a parse error; quantifiers repeat the scalar
atom (`é+` repeats `é`, where byte mode repeats its second byte —
mode-scoped, both documented). Class escapes (`\d`, `\p{...}`, …)
union inside `[...]` and still cannot be range endpoints. Nested
classes and set operations (`[a-z&&[^e]]`) remain whatever the
parser supports today — the tables do not add set algebra, and if
unsupported they error rather than misparse.

Unicode escapes in patterns (`\uXXXX`, `\u{...}`, `\x{...}`) are a
parser slice, not a table: if they have not landed by Step 4 they
stay parse errors and are listed as such. They must not be faked by
accepting-and-truncating.

---

## 3. Case folding scope

### 3.1 Simple folding only — this is the parity-correct choice

Folding is Unicode **simple** case folding: one scalar maps to one
scalar, from `CaseFolding.txt` status `C` (common) and `S` (simple)
mappings. Status `F` (full) and `T` (Turkic) mappings are **excluded
by design**, because that is what upstream's engine does:

- `ß` (U+00DF) does not match `SS`, and `ss` does not match `ß`.
  `ß` does match `ẞ` (U+1E9E), whose simple fold is `ß`.
- `İ` (U+0130) has no simple fold; it matches only itself. Its full
  fold (`i` + U+0307) is never produced. `ı` (U+0131) likewise folds
  only to itself; `I` folds to `i`, never to `ı` (no Turkic tailoring,
  no locale anywhere in Step 4).
- Ligatures (`ﬀ` U+FB00, …) fold only to themselves.
- Many-to-one folds are first-class: `Σ`/`σ`/`ς` all fold to `σ` and
  match each other; `K` (U+212A Kelvin) folds to `k`; `ſ` (U+017F)
  folds to `s`; `µ` (U+00B5) folds to `μ` (U+03BC). These are the
  cases the Step 3 subset got wrong or omitted, and they are named
  acceptance cases in §8, not illustrations.
- A scalar with no `C`/`S` entry folds to itself. Folding is
  idempotent (`fold(fold(cp)) == fold(cp)`) and the generator proves
  it over the whole table (§6.4).

Full folding, compatibility folding, and case *conversion*
(upper/lower/titlecase as string operations, e.g. for replacement
text) are out of scope. `-r` replacement inserts capture text
verbatim, as today; no `\U`/`\L` replacement case operators are
granted by this document.

### 3.2 Where folding applies

Uniformly, from the one generated map — no per-feature fold tables:

- **Literals** under `-i`/`(?i)` (regex and `-F`): pattern and input
  scalars compare by folded value. `-F` case-sensitive search may
  stay a byte search (UTF-8 is self-synchronising, so byte occurrences
  are scalar occurrences); `-F -i` must decode and fold per scalar —
  the Latin-1 `fold_byte` trick does not generalise and is retired
  from Unicode mode.
- **Character classes** under `-i`: `[é]` matches `É`; `[k]` matches
  `K` and `K`; `[a-z]` matches `A`–`Z` and still not Greek.
  Implementation rule: a class is stored as its folded image
  `{ fold(s) | s ∈ class }` and an input scalar matches iff
  `fold(cp)` is in that image. This handles many-to-one folds and
  ranges without enumerating fold-equivalence classes per pattern,
  and negation applies after closure (`[^k]` under `-i` rejects
  `K` and `K` too). The generator/engine tests must pin the
  range case: folding a range is folding every scalar in it, not
  folding the endpoints (`[À-Þ]` under `-i` matches `à`–`þ` except
  `÷`, and still matches `×` itself because `×` is a literal member
  of the range whose fold is itself — endpoint-folding would get
  both of those wrong).
- **`-S`/`--smart-case`:** "pattern has an uppercase literal" is
  decided with the generated `Uppercase` table over the pattern's
  literal scalars only (classes, `\p{...}`, and escapes contribute
  no literal, per upstream). Under `--unicode`, `-S 'Émile'` is
  case-sensitive; in byte mode `É` still does not trigger
  sensitivity, as today. Note `Uppercase` is the derived property,
  wider than `Lu` (it includes e.g. `Lt` and some `Nl`); using `Lu`
  instead would be a silent smart-case divergence, so the derived
  table is generated even though `Lu` already exists.
- **Inline `(?i)`** uses the same map, scoped as the inline-flag
  support already specifies; tables do not change flag scoping.

### 3.3 What folding is not

No normalisation, ever: precomposed `é` (U+00E9) does not match
`e` + U+0301 (U+0301), in either mode, under any flag in Step 4.
No grapheme clusters: a flag emoji or ZWJ sequence is several
scalars, `.` matches one of them, and there is no `\X`. No
collation, no locale, no language-specific tailoring. These agree
with upstream's default engine and are stated so nobody "fixes"
them into divergences.

### 3.4 Outside the search pattern

- `--iglob`: folding uses the generated map when both glob and
  candidate path decode as valid UTF-8; otherwise it falls back to
  today's ASCII byte folding for that comparison. Glob `?` and
  `[...]` remain byte-wise in Step 4 (named divergence; making
  glob scalar-aware is its own slice). `.gitignore` matching stays
  case-sensitive byte-wise, as upstream.
- File-type extensions, flag names, and other ASCII syntax stay
  ASCII. The tables never widen CLI syntax.
- `--column` / byte-offset reporting are unchanged by this document;
  spans stay byte offsets into the original input, scalar-aligned in
  Unicode mode (§4).

---

## 4. Decoding and invalid UTF-8

- Unicode mode decodes pattern and input as **strict UTF-8**:
  overlong forms, surrogate halves (U+D800–U+DFFF), and values above
  U+10FFFF are invalid. This needs a real decoder;
  `src/st_utf8_len.prr` accepts overlongs/surrogates and must not be
  wired in as-is (already noted in Step 3). The decoder is shared by
  pattern compilation, search, `-F -i`, `-S` scan, and `--iglob`.
- An invalid **pattern** in Unicode mode is a compile error (exit 2,
  byte offset named), including `-F` patterns — matching upstream.
  In byte mode a non-UTF-8 pattern remains accepted as raw bytes.
- **Invalid input bytes match no Unicode atom** — not `.`, not a
  negated class, not `\W`/`\D`/`\S`/`\P{...}`. Search advances one
  byte past an invalid byte; surrounding valid text still matches;
  anchors and `\b` treat the position as non-word, non-newline.
  Consequently Unicode-mode spans never begin or end inside a valid
  scalar, and `-o`/replace/JSON output never splits a character.
  Invalid input is never an error and never lossy-converted
  (no U+FFFD substitution anywhere; `docs/step2/robust-utf8.md`
  rules carry over).
- Empty-match advance in Unicode mode is one scalar, or one byte
  over an invalid byte. Byte mode advance stays one byte.
- A UTF-8 BOM is **not** stripped by this document; today's
  divergence (BOM kept as line bytes) stays named until its own
  slice. U+2028/U+2029 are `\s` but are not line terminators for
  `^`/`$`/line splitting, matching upstream.
- `--encoding`, where supported as a subset, composes as: decode to
  UTF-8 first, then Unicode semantics apply to the decoded text.
  The tables grant no new encodings.

---

## 5. Engine and performance shape

- **ASCII fast path first.** Bytes `< 0x80` are their own scalar;
  ASCII input in Unicode mode costs a range check per byte plus
  128-entry precomputed answers for fold/`\d`/`\w`/`\s`/`Uppercase`,
  not a table walk. Non-ASCII scalars binary-search the sorted range
  tables (§6.2). Any speed claim is measured per `docs/BENCH.md`
  against byte mode and upstream `--unicode`/`--no-unicode`; none is
  made here, and Unicode correctness is not traded for speed.
- **Prefilter soundness is a correctness rule.** Required-literal /
  BMH prefiltering over pattern bytes stays sound for case-sensitive
  Unicode search (a literal's UTF-8 bytes occur only at scalar
  boundaries). Under `-i` with non-ASCII literals the prefilter must
  either extract a fold-safe required literal (e.g. an ASCII run, or
  bytes common to every fold variant) or disable itself for that
  pattern. A wrong prefilter silently drops matches, which is worse
  than slow; the differential cases in §8 include `-i` non-ASCII
  searches over corpora where a naive prefilter would skip the match.
- Tables are read-only data shared by all workers; per-worker state
  stays as Step 3 left it. No table lookup may allocate.

---

## 6. Generation plan

### 6.1 Inputs: pinned, hashed, offline

- One pinned UCD version for the whole table set, chosen at slice 1
  and recorded in the generated header and `docs/PARITY.md`. The
  version is a deliberate choice, not "latest": prefer the version
  matching the pinned upstream `rg`'s Unicode data if that can be
  determined, else the newest stable UCD at implementation time.
  Mixing versions across properties is forbidden.
- Input files (exactly these): `CaseFolding.txt`,
  `DerivedCoreProperties.txt`, `PropList.txt`,
  `DerivedGeneralCategory.txt`, `Scripts.txt`,
  `PropertyValueAliases.txt`, from the official UCD distribution for
  the pinned version. Their SHA-256 hashes are checked in with the
  generator (a manifest the generator verifies before reading), so a
  swapped or truncated input fails loudly instead of generating
  plausible wrong tables.
- Generation is **offline and deterministic**: no network in CI, no
  timestamps or host data in the output, stable sort order, same
  inputs ⇒ byte-identical output. The UCD files themselves are not
  vendored into the repo unless the user rules otherwise; the
  manifest records version + hashes + source so anyone can re-fetch
  and regenerate. The Unicode licence notice is reproduced in the
  generated file header.
- Python's `unicodedata` is **not** a source of truth (its version
  is whatever the host ships — 15.0.0 on this machine — and it does
  not expose simple folding or scripts). It may be used as a
  cross-check only when its version equals the pin.

### 6.2 Generator and output shape

Future files (created by the implementing slice, not by this
document):

- `scripts/gen_unicode.py` — the generator. Reads a local UCD
  directory, verifies the hash manifest, emits the tables, and has a
  `--check` mode that regenerates in memory and diffs against the
  checked-in output (CI runs `--check`; drift fails the build).
- `src/unicode_tables.prr` — generated data only, header stating
  UCD version, input hashes, generator version, and per-table entry
  counts. **Hand-editing it is forbidden**; a wrong table is fixed in
  the generator or the pin, then regenerated. Regenerating against a
  new UCD version is its own reviewed change with its own
  differential run, never bundled into a feature change.
- A small hand-written accessor module (fold lookup, range
  membership, script/category resolution by name) — the only
  hand-written code that knows the packed format.

Packed representation, dictated by Pirbaba constraints:

- **No one-line-per-entry tables.** The expanded-source size limit
  (R22: ~52k expanded lines failed in v0.10.1) and compile time forbid
  emitting thousands of `.prr` lines or a function per range. Tables
  are packed byte-string constants, chunked into literals of a size
  proven to compile (probe first; start at ≤1 KiB per literal), read
  via `byte_at`-style accessors.
- Ranges are sorted, disjoint, adjacency-merged `(lo, hi)` scalar
  pairs, delta/varint-encoded. The fold map is sorted `(from, to)`
  pairs, delta-encoded. Identical range sets (e.g. a category that
  equals a script range set, `Alphabetic` vs a union already stored)
  are deduplicated into a shared pool with per-property
  `(offset, count)` index entries; script/category name lookup is a
  generated sorted name table, binary-searched, mapping name →
  pool index. ASCII answers are a separate 128-entry block so the
  fast path never touches varints.
- The format is versioned in the header; accessor and tables change
  together or not at all.

### 6.3 Size budget (a gate, not a hope)

Before slice 1 merges, the generator reports: packed bytes per
table, generated source lines, binary size delta, and compile-time
delta. Proposed budget: **≤192 KiB packed table data, ≤2,000
generated source lines**. These are gates to measure against, not
claims that the tables fit. If the full §2.1 set exceeds the budget,
the order of retreat is fixed: (1) tighter encoding, (2) drop Script
support to a parse error (keep GC + folding + Perl classes, which
carry `-i`/`\w`/`\d`/`\s` parity), (3) come back to the user.
Truncating a property to fewer scripts is not on the list (§2).

### 6.4 Generator self-validation (fails generation, not just tests)

- Every range endpoint is a valid scalar (≤ U+10FFFF, no surrogates);
  ranges sorted, disjoint, merged; membership spot-checked at
  `lo-1/lo/hi/hi+1` for every range against the parsed UCD input.
- General Category ranges partition the whole codespace exactly once
  (with computed `Cn`); script ranges plus computed `Unknown` do
  likewise. Overlaps or holes fail generation.
- Fold map: sources unique, only `C`/`S` statuses present, every
  target a valid scalar, `fold(fold(cp)) == fold(cp)` for all
  entries, and no entry maps a scalar to itself (identity is the
  absence of an entry).
- Known-answer pins independent of the input files: `ß`/`ẞ`, `Σσς`,
  `K`→`k`, `ſ`→`s`, `µ`→`μ`, `İ`/`ı` identity, `É`→`é`, Bengali
  digits in `Nd`, U+200D in `\w`, U+00A0/U+2028/U+3000 in `\s`,
  U+0301 in `Mn` and in `\w`. If a future UCD version legitimately
  changes one of these, the pin change is reviewed explicitly —
  that is the point of pinning them.
- `--check` in CI plus a `.prr` selftest exercising the accessors
  against generated boundary vectors (a sample per table, including
  astral ranges), so a packed-format bug cannot hide behind a
  correct generator.

### 6.5 Relationship to Pirbaba std (R19)

These tables are an in-project workaround, like the hand-written
regex engine. R19 stays open against Pirbaba std — the ask (Unicode
data / `char` classification and folding in std, generated from the
same pinned UCD) is reported to the creator chat with this document
as the spec of what was needed. If std later ships tables, this
project deletes its generated copy and re-runs §8; it does not keep
two sources of truth. Until then, nobody claims Pirbaba has Unicode
support because pirbaba-ripgrep generated tables.

---

## 7. Sequencing inside Step 4

Each slice is independently shippable, CI-green, and labelled in
`docs/PARITY.md`; landing one does not imply the next.

1. **Generator + tables + strict decoder + folding.** `--unicode`
   opt-in (default still byte), `-i`/`(?i)`/`-S`/`-F -i` scalar
   folding, ASCII fast path, prefilter rule (§5). Size budget (§6.3)
   measured and reported here.
2. **Classes.** `\d`/`\w`/`\s`/`\b`/`-w` Unicode definitions, scalar
   `.`/classes/ranges, `\p{...}` General Category + binary
   properties, invalid-input rules (§4).
3. **Scripts.** `\p{sc:...}` from real `Scripts.txt` ranges,
   `--iglob` folding (§3.4), name-alias completeness.
4. **Default flip** (only if the §1 ruling says so): Unicode by
   default, `--no-unicode` byte mode, full differential pass,
   docs/help wording updated in the same change. Help text must say
   what is true at each slice — "Unicode case folding" unqualified
   is only honest from slice 1, "`\p{...}`" only from slice 2/3.

---

## 8. Verification required before any parity claim

1. **Folding goldens:** every §3.1 case (`ß`≠`SS`, `ß`=`ẞ`, `Σσς`,
   Kelvin, `ſ`, `µ`/`μ`, `İ`/`ı` self-only), Latin Extended, Greek,
   Cyrillic, Armenian, Georgian, Cherokee, Deseret (astral) pairs;
   class folding incl. `[^k]` rejecting `K` and the `[À-Þ]` range
   case; `-S` with `É` (sensitive) vs `é` (insensitive) vs a class
   containing uppercase (no literal, insensitive).
2. **Class goldens:** `\d` over Arabic-Indic, Bengali, Devanagari,
   fullwidth digits; `\w+` over `বাংলা`, combining sequences, ZWJ;
   `\s` over NBSP/U+2028/U+3000; `\b` at scalar edges; `\p{L}`,
   `\p{Lu}`, `\p{Nd}`, `\p{Greek}`, `\p{Bengali}` (incl. an unassigned
   in-block code point **not** matching), `\p{Cn}`, one unsupported
   property error, `\p{scx:Greek}` error; POSIX `[[:alpha:]]` still
   ASCII-only.
3. **Decoding goldens:** invalid pattern exit 2 with offset (overlong,
   surrogate, truncated); invalid input bytes skipped by `.`,
   `[^a]`, `\W` (the `78 C3 28` shape); `-o` spans scalar-aligned;
   empty-match advance over `é`; byte-mode regression: the full
   Step 1–3 case suite passes under `--no-unicode` unchanged, and
   (pre-flip) with no flag.
4. **Differential runs** against pinned `rg --no-config
   --color=never` in `scripts/rg_diff.sh` style: Unicode cases vs
   upstream default, byte cases vs `rg --no-unicode`, `-o` output
   compared unsorted, `-i` non-ASCII prefilter traps (§5), and a
   generated corpus sweeping fold pairs and category boundaries
   (sampled per range, seeded, reproducible) rather than only
   hand-picked examples. The UCD version pin vs upstream's Unicode
   version is stated with the results; disagreements traceable to a
   version skew are recorded as such, not silently absorbed.
5. **Budgets reported:** packed size, source lines, binary delta,
   compile-time delta, and `docs/BENCH.md` numbers for ASCII and
   non-ASCII corpora in both modes. No speed-parity claim without
   them.
6. **`docs/PARITY.md`, `docs/CLI.md`, `docs/REGEX_SUBSET.md` updated
   in the implementing change**, and R19 annotated with the outcome
   (closed in-project / still open in std). Until then the honest
   status line is: "full generated Unicode tables are specified for
   Step 4; implementation and `rg` parity unverified; shipped subset
   remains ASCII + Latin-1 folding."

---

## 9. Honest limits (the short list)

- This file implements nothing; every "supported" above is a target
  until CI and the §8 differential runs pass on the implementing
  commit.
- Supported means: simple folding complete, GC complete, Script
  (`sc`) complete, `Alphabetic`/`White_Space`/`Uppercase`/
  `Join_Control` complete — at one pinned UCD version. Everything
  else Unicode (`scx`, other properties, graphemes, normalisation,
  full folding, locale, UAX #29 boundaries, collation) is absent by
  design, errors where it is syntax, and is listed in
  `docs/PARITY.md` as `subset`/`missing`, never approximated.
- Byte mode remains a real, tested mode (`--no-unicode`), not a
  legacy path left to rot; its divergences from Unicode mode are the
  documented Step 1–3 semantics.
- Glob matching, BOM handling, `--column` semantics, and Unicode
  escapes are not granted by the tables and keep their current
  status until their own slices.
- R19 is worked around in-project, not closed in Pirbaba std
  (§6.5). The creator-chat ask stands.
