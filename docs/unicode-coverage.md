# Unicode coverage — folding and classes vs upstream `rg`

Snapshot of the source as read 2026-12-20 (Step 6). This is an audit,
not a test result: no binary was built or run for it. `rg` behaviour
below is upstream default (Unicode mode on; spot-checked against
ripgrep 14.1.0). Verdict up front: **subset, not parity.** The main
search path folds a hand-written range list for `-F` line selection
only; the regex engine is byte-oriented; the fuller Unicode modules
in `src/` are models/selftests, not wired into search.

## What the main path actually folds

`uni_fold_cp` in `src/main.prr` is the only code-point folding in the
shipped search path. It maps exactly these ranges (everything else is
identity):

| Range | Folds to | Notes |
|---|---|---|
| `A-Z` (U+0041–005A) | `a-z` | |
| U+00C0–00DE except `×` U+00D7 | +0x20 (`À-Þ` → `à-þ`) | Plus `µ`→`μ`, `Ÿ`→`ÿ`, `ſ`→`s` (Step 11) |
| U+0391–03A1, U+03A3–03AB | +0x20 (`Α-Ρ`, `Σ-Ϋ` → `α-ρ`, `σ-ϋ`) | No tonos capitals (`Ώ` U+038F ≁ `ώ` U+03CE), no final sigma (`ς` U+03C2 ≁ `σ`/`Σ`), no Greek Extended |
| U+0400–040F, U+0410–042F | +0x50 / +0x20 (`Ѐ-Џ`, `А-Я`) | Incl. `Ё`/`ё`; no Cyrillic Extended (`Ґ` U+0490, archaic, …) |
| U+0531–0556 | +0x30 (`Ա-Ֆ` → `ա-ֆ`) | Armenian main block only |
| U+10A0–10C5, U+10C7, U+10CD | +0x1C60 (Asomtavruli → Nuskhuri) | Step 11 corrected the old wrong fold to Mkhit' |
| U+1C90–1CBF | −0xBC0 (Mtavruli → Mkhit') | Except unassigned U+1CBB/U+1CBC |
| Latin Extended-A/B subset, Latin Extended Additional pairs | +1 pair ranges | Step 11; `İ` U+0130 still no simple fold, digraphs included |
| Cyrillic Extended pairs U+0460–052E | +1 pair ranges | Step 11; incl. `Ґ`/`ґ` |
| Cherokee U+AB70–ABBF | −0x97D0 (small → capital block) | Step 11; Cherokee folds upward |
| U+FF21–FF3A | +0x20 (`Ａ-Ｚ` → `ａ-ｚ`) | Folds within fullwidth only, never to ASCII — same as `rg` |
| U+212A, U+212B, U+1E9E | `k`, `å`, `ß` | Kelvin, Angstrom, capital sharp s |

Still missing vs `rg`'s simple (1:1) case folding: Deseret,
Osage, Adlam, Greek polytonic, most Latin Extended-B/C/D
singletons, Cyrillic/Greek symbol variants, and every other
cased script not listed above. Correctly *not* folded, matching `rg`: `ß` ≁ `ss`,
`İ` (U+0130) ≁ `i`, ligatures do not expand, no normalisation
(NFC ≁ NFD), no Turkic tailoring, no grapheme handling.

Where it is wired — and where it is not:

- **Wired:** `line_match` only, for `-F` with effective `-i`/`-S`
  and a non-ASCII pattern. Line selection (`-c`, `-l`, `-v`, context)
  therefore sees the table above.
- **Not wired:** `find_span_line` (so `-o`, `--count-matches`,
  `--replace`, column/span output) still uses the byte literal search
  (`lit_fold`: ASCII + continuation-byte trick, below). A Greek `-i -F`
  search can select a line whose span `-o` then fails to find.
- **Smart case is ASCII-only:** `pattern_has_upper` checks bytes
  `A-Z`, so `-S 'ΑΛΦΑ'` and `-S 'Αλφα'` wrongly turn case-insensitive;
  `rg` treats any uppercase letter as making smart case sensitive.
- **`-w` boundary is ASCII-only** (`case_is_word`): a non-ASCII letter
  next to the match counts as a non-word neighbour, unlike `rg`.
- UTF-8 decoding in this path does not validate overlong forms,
  surrogates, or values above U+10FFFF; invalid bytes fall back to
  single-byte identity. `rg` never matches inside an invalid sequence
  as if it were a scalar.

## Regex engine: bytes, not scalars

`src/rx_engine.prr` compiles to 256-byte class bitmaps and matches one
byte at a time. Consequences vs `rg`:

- `.` matches one **byte**, not one Unicode scalar (`^.$` fails on
  `é`; `rg` matches). Quantifiers count bytes. A class or `.` can
  match half a character, so `-o` can emit invalid UTF-8 fragments.
- `[...]` ranges are byte ranges: `[α-ω]` is parsed as the bytes of
  `α`, `-`, `ω`, not the code-point range. It does not mean what it
  means in `rg`, in either direction.
- Case-insensitive regex (`-i`, `(?i)`) uses `rx_fold`/`rx_swap_case`:
  ASCII plus "continuation byte 128–158 (except 151) → +32". That is
  the Latin-1 second-byte trick (`À-Þ`/`à-þ` under lead `C3`); it
  coincidentally folds some Greek/Cyrillic pairs sharing a lead byte
  and misses the rest (`Φ`/`φ`, `Ё`/`ё`, all Armenian, all fullwidth).
  It can also equate distinct characters that share a lead byte.
  `(?i)` is global-only in effect (no scoped restore), and `(?u)` /
  `(?-u)` are parsed and ignored; there is no `--unicode` /
  `--no-unicode` flag in the main path.
- `\d` is `[0-9]` only (`rg`: all `Nd`, e.g. Bengali `৫`).
  `\s` is ASCII whitespace only (`rg`: `\p{White_Space}`, incl. NBSP).
  `\w`/`\b` are ASCII word bytes **plus every byte ≥ 128** — so
  non-ASCII punctuation, symbols, combining marks and invalid bytes
  all count as word characters, where `rg` uses the UTS#18 word set.
  Step 11: `--no-unicode` (and inline `(?-u)`, unscoped like `(?i)`)
  switches builtin `\w`/`\W`/`\b`/`\B`/`[[:word:]]` to byte mode —
  bytes ≥ 128 are non-word, matching `rg --no-unicode`. Default
  (Unicode) mode keeps the overbroad subset above; `(?u)` after
  `--no-unicode` re-enables it for later-parsed classes/assertions.
- POSIX classes `[[:alpha:]]` etc. (13 names) are byte predicates.
  In `rg` these are ASCII-only; here `alpha`/`alnum`/`print`/`graph`/
  `word` additionally accept every byte ≥ 128 (overbroad), while
  `upper`/`lower`/`punct`/`space`/`blank`/`xdigit`/`cntrl`/`digit`
  are ASCII and effectively agree.
- `\p{...}` is a first-letter stub: only `L` (alpha+≥128 bytes),
  `N` (ASCII digit), `l` (ASCII lower), `u` (ASCII upper) exist, and
  the rest of the name is ignored — `\p{Lu}`, `\p{Ll}` and
  `\p{Letter}` all behave as `\p{L}`. `\P{...}` supports only `L`/`N`.
  Scripts, other categories, `gc=` names and `\p` inside `[...]`
  are parse errors. `rg` supports the full Unicode property set.
- The PCRE2 path (`-P`) passes only the caseless option — no UTF/UCP
  options — so it is byte-mode too, where `rg -P` is Unicode-aware
  by default.

## Model modules (not search behaviour)

These exist and selftest, but nothing in `main.prr`/`rx_engine.prr`
calls them for searching; do not cite them as coverage:

- `src/unicode_fold.prr` + `src/unicode_class.prr` — imported by
  `main.prr` for `--selftest` only. Full-codespace via Pirbaba std
  `unicode` 15.0.0, simple folding incl. `ς`→`σ`, `µ`→`μ`, `ſ`→`s`,
  Cherokee direction; classes `\p{L}`, `\p{N}` (**`Nd` only**, no
  `Nl`/`No`), `\p{Lu}`, word (no connector punctuation, no ZWJ/ZWNJ).
  See `docs/wired/unicode.md`.
- `src/unicode_fold2.prr`, `src/unicode_class2.prr`,
  `src/unicode_word2.prr` — Step 6 hand-table models, not imported by
  main at all. Wider folding (Latin Extended-A, Greek tonos/final
  sigma, Cyrillic extensions, Georgian Mtavruli) and category/word
  range subsets over named blocks only; outside those blocks they
  return "no match" whatever the real category is.

`docs/PARITY.md` and `docs/REGEX_SUBSET.md` predate the `-F` folding
above and still describe ASCII/Latin-1-only behaviour; this file is
the current statement until they are updated.

## Verification status

`scripts/verify_unicode.sh` pins the Step 6 target: Greek (incl.
final sigma and tonos), Cyrillic (incl. `Ё`), Armenian and fullwidth
folding as `-i -F` and as regexes (classes, ranges, `(?i)`), with
lookalike negatives. Several of those cases exceed the code audited
here — final-sigma and tonos folding, and every non-ASCII regex
class/range case — so the script is a target to reach, not evidence
of current behaviour, until a CI run of it is reported green.

## Step 11 slice C (written, unverified — CI is the judge)

- **First-byte-set skip** in `rx_search` (`src/rx_engine.prr`): the
  set of bytes a match can start with is computed from the NFA
  start epsilon/assertion closure (alternation, classes, `\d\w\s`
  bitmaps, `(?i)` folding all exact via the VM's own state test),
  cached in the prog header, and scanned SWAR (≤8 bytes) or by
  bitmap (≤64 bytes) whenever no Pike thread is live. Fallback to
  the old per-position loop: nullable patterns (empty match),
  dot/dotall, sets over 64 bytes (negated classes, `\W`/`\S`,
  Unicode-mode `\w`), unknown ops. Backreference/lookaround never
  reach the builtin VM (PCRE2 path). No bench claim until CI.
- **`--no-unicode` byte mode** for builtin `\w`/`\b` as above.
- **Grapheme-aware `--max-columns-preview`** subset: combining
  marks (named ranges), variation selectors, emoji skin tones,
  keycap, ZWNJ count 0; ZWJ joins the next code point; regional
  indicators pair up. Not full UAX #29: Hangul Jamo sequences,
  Indic conjuncts/spacing marks and prepend characters still
  count per code point. The `--max-columns` threshold itself
  stays byte length, as before.
- **Folding expansion** in `uni_fold_cp` per the table above,
  including the Georgian correction. `-i -F` patterns containing
  `s`/`k` now take the code-point fold scan (long s / Kelvin
  equivalents) and skip the candidate-line byte scan.

## Honest summary

| Area | vs `rg` |
|---|---|
| `-i -F` line selection | Subset: table above only |
| `-o` / spans / `--count-matches` / `--replace` under `-i` | ASCII + Latin-1 byte trick only |
| `-S` smart case, `-w` boundary | ASCII-only detection |
| Regex literals/classes/`.` under `-i` | Byte semantics; Latin-1 trick, accidental partial Greek/Cyrillic |
| `\d` `\s` | ASCII only |
| `\w` `\b` | Overbroad in Unicode mode; byte mode under `--no-unicode`/`(?-u)` (Step 11) |
| POSIX classes | ASCII-correct except `alpha/alnum/print/graph/word` overbroad |
| `\p{...}` | 4-letter stub, name tail ignored |
| Full folding/class tables | Model/selftest only, not wired |

Closing the gap means wiring one of the model modules into
`line_match`, `find_span_line`, smart-case and word-boundary checks,
and making the regex engine scalar-aware (or compiling classes to
code-point ranges) — in that order, since span output currently
disagrees with line selection.

## Step 12 update (CI green 51026813256, commit 1777d19)
Word neighbours and `\w`/`\W` consumption now use the
`unicode_word2` subset table wired into `rx_engine`
(`rx_word_cp`; corrections: 1523-1524 and 12443-12444 are
not word) with strict UTF-8 decoding (overlong, surrogate,
>U+10FFFF and truncated sequences are invalid). `-w` fails
beside an invalid neighbour; `\b`/`\B` coerce invalid to
non-word. `\w`/`\W` consume whole codepoints via op25 and
cached dynamic CHAR chains, standalone and inside classes;
explicit non-ASCII class items combined with `\w` in one
class are still byte-subset. POSIX
word/alpha/alnum/print/graph are ASCII-only (rg default).
The table is still a subset: blocks outside Latin,
Combining/Greek/Cyrillic, Hebrew/Arabic, Devanagari/Bangla,
Thai, general punctuation/symbols, Roman Nl, CJK/kana,
CJK ideographs, Hangul and variation/presentation/fullwidth
report non-word whatever their real category. `\d`/`\s`
remain ASCII-only in the builtin engine; PCRE2 mode is
UTF+UCP whenever unicode mode is on (MATCH_INVALID_UTF for
invalid subjects), so PCRE2 `\w` is full UCP, not UTS#18.

## Step 13 update (CI green 51030002142, commit d7803a2)
Word table expanded (~380 ranges, Unicode 15.0
L+M+Nd+Pc+Nl + circled Other_Alphabetic): Armenian,
Georgian, Ethiopic, Mongolian, Tibetan, Myanmar, Khmer,
Lao, Sinhala, Malayalam and the rest of Indic, Latin
Extended Additional, Greek Extended, Syriac, Hangul Jamo,
CJK Ext-A/compat, Yi, math alphanumeric, Adlam, CJK
Ext-B+ now word. Still subset: most SMP historic scripts,
Arabic Ext-B/C, Kana Ext, Tangut/Nushu, post-15.0.
`\d` = Nd (Unicode 15.0 pin), `\s` = White_Space (25 cp)
in builtin unicode mode, standalone and in classes;
complements never match an invalid byte. `--no-unicode` /
`(?-u)` byte mode unchanged; `(?-u:...)` scoped restore.

## Step 14 update (CI green 51037716121, commit 86cd0a4)
SMP word table completed: 300 ranges added so `rx_word_cp`
matches the Unicode 15.0 Word property across the SMP
(Linear B, cuneiform, Egyptian hieroglyphs, Anatolian,
Imperial Aramaic/Palmyrene/Nabataean/Hatran/Pahlavi,
Old Turkic/Hungarian, Manichaean, Avestan, Indic SMP,
Tangut/Nushu components in Word, CJK Ext-I/J, variation
selectors). Remaining subset gaps are post-Unicode-15.0
additions and BMP blocks outside the Step 12/13 table.
