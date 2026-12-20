# Wired Unicode — case folding and character classes

Step 5 modules:

- `src/unicode_fold.prr` — prefix `unifold_`: Unicode case folding over
  raw byte buffers (addresses and lengths are `songkhya`; address `0`
  means no buffer).
- `src/unicode_class.prr` — prefix `uniclass_`: regex Unicode classes
  `\p{L}`, `\p{N}`, `\p{Lu}` and a word-character class, plus a parser
  for those class tokens in a pattern.

Both modules take their data from Pirbaba std `unicode` (Unicode
15.0.0 tables, full codespace) instead of the hand-written subset
ranges of the Step 3/4 models, so Greek, Cyrillic, Arabic, Hebrew,
CJK, Hangul, Bengali and every other script are covered by the same
code path as ASCII. Both also import std `alloc` and `string`.

These files are library modules: they define no CLI flag and no search
behaviour by themselves. `src/main.prr` imports both (lines 33–34)
and calls only their selftests under `--selftest`; the shipped
`-i`/`-S` folding, `\p{...}` atoms and `\w`/`\b` tests still run
the Step 3/4 ASCII + Latin-1 subset until a caller swaps them in,
honouring the error and limit rules below. Nothing here claims upstream `rg`
parity; the known divergences are named in
[Limits and divergences](#limits-and-divergences).

Conventions used by both modules:

- Results are `songkhya`: `1` yes, `0` no, `-1` for an invalid
  argument where the entry point says so.
- A valid code point is `0..1114111` excluding the surrogate range
  `55296..57343`. Invalid code points belong to no class and fold to
  `-1` (see each API).

## Case folding (`unicode_fold.prr`)

Folding here is **simple (1:1) folding**: each code point maps to
exactly one code point. The base map is the std lowercase mapping
(`iunikod_chhotohater_koro`), plus three fold-specific mappings where
the lowercase form would stay itself but case folding must change it:

| Input | Folds to | Why |
|---|---|---|
| `181` micro sign `µ` | `956` Greek small mu `μ` | micro sign equals `Μ`/`μ` |
| `383` long s `ſ` | `115` `s` | long s equals `s`/`S` |
| `962` final sigma `ς` | `963` sigma `σ` | `Σ` (931), `σ` (963) and `ς` (962) are all equal |

Case-insensitive search therefore folds pattern and text with the
same map and then compares bytes, or compares two buffers directly
with `unifold_soman_bait`.

### Code-point API

| Function | Returns |
|---|---|
| `unifold_cp(cp)` | Folded code point; `-1` if `cp` is invalid. |
| `unifold_cp_soman(a, b)` | `1` if `a` and `b` fold to the same code point, else `0`. An invalid code point equals nothing, not even itself. |
| `unifold_boro_kina(cp)` | `1` if std classifies `cp` as uppercase, else `0` (including invalid `cp`). |
| `unifold_chhoto_kina(cp)` | `1` if std classifies `cp` as lowercase, else `0` (including invalid `cp`). |
| `unifold_bodlay_kina(cp)` | `1` if folding changes `cp`, else `0` (including invalid `cp`). |
| `unifold_boidho_kina(cp)` | `1` if `cp` is a valid code point (range above), else `0`. |

Examples pinned by the selftest: `65 -> 97` (`A -> a`), `192 -> 224`
(`À -> à`), `931 -> 963` and `962 -> 963` (both sigmas), `1040 -> 1072`
(Cyrillic), `8490 -> 107` (Kelvin sign `K -> k`), `7838 -> 223`
(`ẞ -> ß`), `570 -> 11365`. The signs `215` (`×`) and `247` (`÷`) do
not change and are not letters; `223` (`ß`) and `304` (`İ`) fold to
themselves (see limits).

### Byte-buffer API

| Function | Returns |
|---|---|
| `unifold_fold_dorkar(src, lomba)` | Byte length of the folded form of `src[0..lomba]`, so the caller can size the destination first. `-1` on a negative length, or a null `src` with a positive length. Empty input returns `0` and `src` may be `0`. |
| `unifold_fold_bait(src, lomba, dst, dharon)` | Folds `src[0..lomba]` into `dst`, which has `dharon` bytes of room; returns the folded byte length. `-1` on invalid arguments, insufficient room, or overlapping `src`/`dst`. On `-1` the contents of `dst` are unspecified. |
| `unifold_soman_bait(a, a_lomba, b, b_lomba)` | `1` if the two buffers are equal after folding, `0` if they differ, `-1` on invalid arguments (negative length, or null buffer with positive length). Empty equals only empty. |

Caller obligations:

- Size `dst` with `unifold_fold_dorkar` first. The folded form can be
  shorter or longer than the input: Kelvin `8490` goes from three
  bytes to one (`k`), long s `383` from two bytes to one (`s`), while
  `570` goes from two bytes to three (`11365`) and an invalid byte
  expands to three (below).
- `src` and `dst` must not overlap, not even partially; overlap is
  `-1`. Because folding can grow or shrink the data, writing in place
  could destroy input that has not been read yet.
- Check for `-1` before using a length or the destination buffer.

### Invalid UTF-8

The two buffer operations treat invalid UTF-8 differently, on
purpose:

- `unifold_fold_bait` / `unifold_fold_dorkar` follow the std string
  rule: each invalid byte becomes one U+FFFD (`65533`, bytes
  `239 191 189`) and decoding advances one byte. An overlong pair
  (`192 128`), a truncated sequence (a lone `195`) and a surrogate
  sequence (`237 160 128`) therefore expand byte by byte. Folding is
  lossy for invalid input: distinct invalid bytes fold to the same
  replacement character.
- `unifold_soman_bait` preserves invalid bytes exactly: an invalid
  byte keeps its own identity, so byte `255` does not equal byte
  `254`, and an invalid byte does not equal a genuine U+FFFD in the
  other buffer. Identical invalid bytes do compare equal. Use this
  when equality must not merge distinct invalid input.

## Character classes (`unicode_class.prr`)

Four classes, identified by a numeric id:

| Id | Token | Meaning |
|---|---|---|
| `1` | `\p{L}` | Letter (`L*`), from std `iunikod_borno_ki` |
| `2` | `\p{N}` | Number — **decimal digits only (`Nd`)**, from std `iunikod_onko_ki` (see limits) |
| `3` | `\p{Lu}` | Uppercase letter (`Lu`), from std `iunikod_borohater_ki` |
| `4` | `\p{word}` | Word character: letter + `Nd` digit + mark (`M*`) + underscore (`95`), from std `iunikod_shobdo_ki` |

`\P{...}` is the negation of the same class. A parse result packs id
and negation into one number, `id * 10 + ulta`, where `ulta` is `0`
for `\p` and `1` for `\P`: `\p{L}` is `10`, `\P{Lu}` is `31`,
`\p{word}` is `40`.

### Membership API

| Function | Returns |
|---|---|
| `uniclass_l_kina(cp)` / `uniclass_n_kina(cp)` / `uniclass_lu_kina(cp)` / `uniclass_word_kina(cp)` | `1` if `cp` is in that class, else `0`. Invalid code points are in no class. |
| `uniclass_id_kina(cp, id)` | Membership by class id `1..4`; `-1` for an invalid id. |
| `uniclass_code(cp)` | All four classes packed as bits: `L` adds `1`, `N` adds `2`, `Lu` adds `4`, word adds `8`. E.g. `A` (65) is `13`, `a` (97) is `9`, `5` (53) is `10`, `_` (95) is `8`, space (32) and any invalid code point are `0`. |
| `uniclass_mile_kina(cp, id, ulta)` | `1` if `cp` matches the class, inverted when `ulta` is `1` (the `\P` form). `-1` for an invalid id or an `ulta` other than `0`/`1`. |
| `uniclass_fol_mile_kina(cp, code)` | Same match test, taking a packed parse code (`id * 10 + ulta`); `-1` for an invalid code. |
| `uniclass_gona(lo, hi, id)` | Count of code points in the inclusive range `lo..hi` that are in class `id`; `-1` for an invalid id or `hi < lo`. Cost is proportional to the range size — the caller chooses the range. |
| `uniclass_boundary_kina(baam_cp, daan_cp)` | `1` if exactly one side is a word character (a word boundary between them), else `0`. Pass `-1` for an input edge; it counts as non-word, as does any invalid code point. |

Membership examples pinned by the selftest: Bengali letters (`2437`,
`2453`, `2478`), Arabic (`1575`), Hebrew (`1488`), CJK (`20013`) and
Hangul (`44032`) are `L`; Bengali (`2534`, `2543`), Arabic-Indic
(`1633`), Devanagari (`2407`) and fullwidth (`65301`) digits are `N`;
Kelvin sign (`8490`) is `Lu`. Marks are word characters but not
letters: combining acute (`769`) and the Bengali vowel sign (`2494`)
and virama (`2509`) are word, not `L` — so there is no word boundary
between a Bengali letter and its vowel sign.

Counts pinned by the selftest: ASCII (`0..127`) has `52` letters,
`10` digits, `26` uppercase, `63` word characters; the Bengali block
(`2432..2559`) has `55` letters, `10` digits, `0` uppercase and `85`
word characters (55 letters + 10 digits + 20 marks); the Greek block
(`880..1023`) has `129` letters and `60` uppercase.

### Parsing class tokens

| Function | Returns |
|---|---|
| `uniclass_parse(buf, mot, pos)` | Packed code (`id * 10 + ulta`) for the class token starting at byte `pos` in the `mot`-byte buffer at `buf`; `-1` if there is no valid token there (null buffer, out-of-range `pos`, missing backslash, unknown name, unclosed brace, …). |
| `uniclass_token_lomba(buf, mot, pos)` | Byte length of that token, so the pattern parser can advance past it; `-1` if the token is invalid. |
| `uniclass_fol_id(code)` / `uniclass_fol_ulta(code)` | The id / negation flag unpacked from a parse code; `-1` for an invalid code (e.g. `19`, `50`). |
| `uniclass_id_boidho_kina(id)` | `1` if `id` is `1..4`, else `0`. |

Accepted spellings are exactly these, case-sensitively:

- Brace forms: `\p{L}`, `\p{N}`, `\p{Lu}`, `\p{word}` and the negated
  `\P{L}`, `\P{N}`, `\P{Lu}`, `\P{word}` (token lengths 5, 5, 6, 8).
- Short forms: `\pL`, `\pN`, `\PL`, `\PN` (token length 3). There is
  no short form for `Lu` or `word`.

Everything else is invalid and returns `-1`: `\p{Ll}`, `\p{Z}`,
`\p{LU}`, `\p{Word}`, script names, `gc=` forms, empty braces
`\p{}`, an unclosed `\p{Lu`, a trailing `\p`, or a missing backslash.
The parser scans to the first closing brace and validates the name
inside; a token may sit anywhere in the buffer, with ordinary bytes
before and after it.

## Limits and divergences

These are deliberate, named limits of the two modules — mostly the
limits of what std `unicode` exposes. Do not document or claim more
than this:

Folding:

- **No full folding.** `ß` (`223`) does not become `ss`, dotted
  capital I `İ` (`304`) does not change, and ligatures (e.g. `64256`)
  do not expand. Those code points are not equal to their expanded
  forms.
- Beyond the three mappings in the table above, symbol variants
  (e.g. Greek symbol forms) follow only the std lowercase rule.
- **No Turkic tailoring and no locale**: folding never depends on
  language settings.
- **No normalisation**: a precomposed character and a decomposed
  sequence are equal only if folding alone makes them equal.

Classes:

- **`\p{N}` is `Nd` only.** Letter numbers (`Nl`) and other numbers
  (`No`) are missing because std's digit class is `Nd`: Roman numeral
  `8551`, superscript two `178`, vulgar fraction one half `189` and
  the Bengali currency numerator `2548` do **not** match `\p{N}`
  here, although a full regex `\p{N}` matches them.
- **Word characters exclude connector punctuation and join
  controls.** The definition is letter + `Nd` + mark + underscore.
  Connector punctuation `8255` and ZWJ/ZWNJ (`8205`/`8204`) are not
  word characters here, although upstream `\w` includes them. This
  also affects `uniclass_boundary_kina`.
- **`\p{Lu}` is `Lu` only.** Titlecase `Lt` (`453`) is a letter but
  not `Lu`; Bengali letters are `Lo`, so they are `L` but never `Lu`.
- **Only four classes parse.** No other general categories, no
  scripts, no `gc=`/long names; unsupported spellings are `-1` from
  the parser, and the caller must turn that into a pattern error
  rather than guessing.

## Selftests

Each module carries 12 checks and one entry point that returns `1`
only if all 12 pass, else `0`:

- `unifold_selftest()` — ASCII/Latin-1, Greek/Cyrillic and invalid
  code points; ASCII, Latin-1 and Greek/Cyrillic byte folding;
  length-changing folds; invalid UTF-8 expansion; argument/overlap/
  capacity edges; folded equality including invalid bytes; and a
  sweep over code points `0..1400` checking that folding is
  idempotent, stays valid, and (except `304`) never yields an
  uppercase result, plus a mixed-buffer double-fold round trip.
- `uniclass_selftest()` — `L` over ASCII/Latin-1 and other scripts,
  `N`, `Lu` and word membership, invalid code points, packed codes,
  negated matching, parsing of the positive, negated and embedded
  token forms, rejection of invalid tokens, and the pinned
  range counts and word-boundary cases quoted above.

This document describes the source as written; it is not itself a
test result. A parity or "working" claim still needs the selftests
run against the built modules and differential checks against
upstream `rg` for the wired behaviour.
