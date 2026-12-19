# Robustness: invalid UTF-8 — byte semantics, stated exactly

> **Status snapshot, Step 2 documentation.** This note describes the code as
> inspected in `src/main.prr`, `src/rx_engine.prr`, `src/case.prr`,
> `src/literal.prr`, `src/line.prr`, `src/binary.prr`, and `src/glob.prr`,
> plus the acceptance case `tests/cases/54_invalid_utf8.sh`, on 2026-12-20.
> It is a semantics statement, not a test result: no build or test of this
> project was run for this document, and CI on the exact commit remains the
> judge. Upstream comparisons marked *(probed)* were observed from the
> installed `rg 14.1.0` on the same date. If the search, line-splitting, or
> output path changes, this file must be re-checked before anyone quotes it.

## Bottom line

pirbaba-ripgrep does not decode UTF-8 at all. There is no validator, no
lossy conversion, and no encoding detection anywhere in the search path:
input, pattern, paths, and output are byte sequences, and a byte that
cannot be part of valid UTF-8 is an ordinary byte with value `0x80`–`0xFF`.

| Question | Answer |
|---|---|
| Does invalid UTF-8 abort the search or exit `2`? | No. Invalid bytes alone are never an error. Exit is `0`/`1` by matches, exactly as for ASCII input. |
| Is a line or file containing invalid bytes skipped? | No. Skipping is decided only by the binary rule (a NUL in the first 8,192 bytes, recursive search only — §5). Invalid UTF-8 without NUL is searched even in recursion. |
| Are invalid bytes replaced (U+FFFD), stripped, or escaped on output? | No. Matched lines, context lines, and `-o` spans are written byte-for-byte as read (the only output edits are the line layer's: one trailing `\r` stripped, a final `\n` supplied — §4). |
| Can a pattern match invalid bytes? | Yes: as raw pattern bytes, via `.`, via negated/complement classes, and via byte ranges in `[...]`. One documented spelling does **not** work today: `\xHH` (§3.3). |
| Is valid UTF-8 treated as characters? | No. It is matched as its byte sequence. `.` consumes one byte, not one codepoint; there is no normalization and no Unicode case folding (§3.2). |
| Is a BOM honoured / UTF-16 transcoded? | No. `EF BB BF`, `FF FE`, and `FE FF` are just bytes in the first line. This diverges from `rg` *(probed)* — §6. |

So the accurate one-liner is: **arbitrary bytes in, arbitrary bytes out;
UTF-8 validity is never consulted.** That is a deliberate subset choice
(`docs/REGEX_SUBSET.md` §5), and its divergences from upstream's
Unicode-aware default are named in §7 rather than hidden.

## 1. What counts as "invalid" here — and why it does not matter

All of the following are invalid UTF-8, and all are treated identically:
as the literal bytes shown, with no resynchronisation, no error, and no
special match behaviour.

| Shape | Example bytes |
|---|---|
| Lone continuation byte | `80`, `BF` |
| Never-valid lead byte | `C0`, `C1`, `F5`–`FF` (includes `FE`, `FF`) |
| Truncated sequence (lead byte, then ASCII / `\n` / EOF) | `C3 28`, `E0 A6` at end of line, `F0 9F 98` at EOF |
| Overlong encoding | `C0 AF`, `E0 80 AF` |
| UTF-16 surrogate half | `ED A0 80` (U+D800), `ED BF BF` (U+DFFF) |
| Beyond U+10FFFF | `F4 90 80 80`, `F5 80 80 80` |
| Valid lead + non-continuation inside the sequence | `E0 28 A1`, `F0 28 8C BC` |

There is no code path that could distinguish these cases. `read_all`
copies raw `read(2)` bytes into the file buffer; `search_buf` splits that
buffer on `0x0A` only; the matchers compare bytes (`poro8` reads, 256-bit
class bitmaps); `print_line`/`print_only` write buffer slices with
`out_write`. The one UTF-8-aware code in the tree, `src/st_utf8_len.prr`,
is a selftest probe: it is reachable only from `--selftest`, never from
searching. It must also not be wired in as a validator as-is — it checks
lead-byte length and continuation shape only, so it accepts overlong
forms, surrogates, and values above U+10FFFF.

## 2. Input side: where invalid bytes can appear

- **Explicit file, stdin, recursive file:** all searched byte-wise.
  Case 54 pins the explicit-file shape: `FF FE needle 80 81` and
  `C3 28 needle FF` both match `needle`, print byte-for-byte, and count
  under `-c`/`-l`; an absent needle on the same file is exit `1`, not `2`.
- **Line splitting is `0x0A` only.** A truncated sequence at end of line
  or end of file is just the last bytes of that line; a final line with
  no `\n` is still searched and printed (with `\n` added). No other byte
  is a line boundary: not `\r` alone, not `0x85` (NEL), not the
  `E2 80 A8`/`E2 80 A9` sequences (U+2028/U+2029), not `0x0B`/`0x0C`.
  Consequently a pattern cannot match across a `\n`: bytes `C3 0A A9`
  are two lines, and a pattern containing `C3 A9` — or containing a raw
  `0x0A` byte itself, in regex or `-F` mode — matches neither.
- **One trailing `\r` is stripped** from each line before matching and
  printing (CRLF handling in `search_buf`/`src/line.prr`). Invalid bytes
  elsewhere in the line are untouched, but a pattern ending in `FF 0D`
  does not match a line ending `FF 0D 0A`, and `FF$` does match it,
  because the `\r` is already gone when the matcher runs.
- **Paths are bytes too.** An explicitly named file whose name contains
  invalid UTF-8 is opened and printed as given: `print_prefix` writes the
  path slice with its byte length, no sanitising. Glob matching
  (`src/glob.prr`) is byte-wise, so glob `?` consumes one byte of a name
  (not one character) and a raw high byte in a `-g` pattern matches that
  byte in a name. The same byte rule applies to ignore-file patterns.

## 3. Pattern side

### 3.1 Raw high bytes in the pattern are accepted

The pattern is taken from `argv` as a byte string (`arg_ptr`/`arg_len`
scan to the terminating NUL), so it may contain any byte `0x01`–`0xFF`,
valid UTF-8 or not, in both regex and `-F` mode. A pattern consisting of
the single byte `FF` searches for byte `FF`. This diverges from upstream:
`rg` rejects a non-UTF-8 pattern argument with
`rg: pattern given is not valid UTF-8`, exit `2`, in both modes
*(probed)*. The one byte a pattern can never contain raw is NUL (argv
cannot carry it); in regex mode `\0` spells it, and it matches a NUL byte
in the input. There is no `-F` spelling for a NUL pattern byte.

### 3.2 Matching rules over high bytes

| Construct | Semantics |
|---|---|
| Literal byte (regex or `-F`) | Exact byte equality. A multi-byte character is that many literal bytes and matches only the identical sequence: precomposed `é` (`C3 A9`) does not match `e` + combining acute (`65 CC 81`), and vice versa. No normalization, ever. |
| `.` | Exactly one byte, any value except `0x0A` — including `FF`, lone continuations, and NUL. `.` over `é` matches `C3` alone; `..` matches the pair (or any two bytes). |
| `[...]` / `[^...]` | 256-bit byte bitmap. Ranges are byte-value ranges, so a class containing raw bytes `80`–`FF` as a range matches every high byte. Negated classes include high bytes and NUL. `[é]` is a class of two bytes — it matches `C3` **or** `A9`, i.e. half a character. |
| `\d \w \s` | ASCII only (`src/case.prr`, `rx_is_*` in `src/rx_engine.prr`). Every byte `>= 0x80` is a non-digit, non-word, non-space byte. |
| `\D \W \S` | Complements over all 256 bytes: they **do** match invalid bytes (and valid multi-byte sequences byte by byte). |
| `\b` / `\B`, `-w` | ASCII word boundary. A boundary can fall inside a UTF-8 sequence or next to an invalid byte: in `FF needle`, there is a boundary before `n`; between `C3` and `A9` there is none only because both sides are non-word. |
| Quantifiers | Apply to the preceding **byte** atom. `é?` is `C3` followed by optional `A9`, so it matches a lone truncated `C3`; `é+` repeats `A9` only. Group to repeat a sequence: `(é)+`. Counted forms behave the same way. |
| `^` / `$`, `-x` | Line start/end in bytes (after the `\r` strip of §2). `-x` additionally requires byte-length equality with the pattern. |
| `-i`, `-S` | ASCII fold only: `A`–`Z` ↔ `a`–`z` (`case_fold`/`rx_fold`/`lit_fold`); bytes `>= 0x80` compare exactly. `É` never matches `é`. Under `-S`, "has uppercase" means an ASCII `A`–`Z` byte, so a pattern of `FF 61` is case-insensitive (matches `FF 41`) while `FF 41` is sensitive. |
| Prefilter | The required-literal extraction in `src/main.prr` and the BMH literal search operate on the same bytes, so high bytes in a required run neither break nor bypass matching. |

### 3.3 Known gap: `\xHH` is specified but not implemented

`docs/REGEX_SUBSET.md` §2.1/§5 promises `\xHH` (e.g. `\xFF`, `\x00`), but
`rx_escape_char` in `src/rx_engine.prr` has no `x` case: `x` is a word
byte, so `\xFF` is an unknown-escape parse error, exit `2`, inside and
outside character classes. Until that is fixed (or the spec amended),
the only way to spell a high byte in a pattern is the raw byte itself,
which is awkward from a shell and impossible to write in a text fixture
without `printf` octal escapes. This also means the natural test pattern
for §3.2's class range cannot be written as `[\x80-\xff]` today.
Upstream note: even where `rg` accepts `\xff` syntactically, its default
Unicode mode does not match invalid bytes with it *(probed, §7)* — so
implementing `\xHH` here is byte-subset behaviour, not upstream parity.

## 4. Output side

- **Whole-line output** (default, `-n`, `-v`, context `-A`/`-B`/`-C`,
  `-m`): the line's bytes are written exactly as read, invalid sequences,
  control bytes, and NULs included, followed by `\n`. Nothing is escaped
  for the terminal; piping stdout preserves the bytes, and a terminal
  will render whatever the bytes do — sanitising is the caller's choice,
  as with `rg`'s plain output. The two line-layer edits of §2 (trailing
  `\r` removed, final `\n` supplied) are the only differences from the
  file bytes.
- **`-o` spans are byte spans.** `print_only` writes
  `buf[pos+mstart .. pos+mend)` and resumes at `mend` (advancing one
  **byte** after an empty match). So `-o .` over `FF FE` prints two
  one-byte lines; `-o` with a high-byte class prints each maximal run of
  high bytes; a span may begin or end in the middle of a valid UTF-8
  sequence (e.g. `-o .` over `é` prints `C3`, then `A9`, each on its own
  line — invalid UTF-8 output produced from valid input). That is the
  standing byte-subset divergence already named in
  `docs/step2/parity-only-matching.md` §6.
- **`-c` counts matching lines, `-l` lists paths, `-m` caps selected
  lines.** None of them counts bytes, codepoints, or occurrences, and
  invalid bytes change none of the arithmetic. `-v` inverts per line: a
  line of pure invalid bytes that does not match is selected and printed
  raw.
- **Exit codes are unaffected by validity:** `0` match, `1` no match,
  `2` only for the usual errors (bad flag, regex parse error such as
  `\xFF` today, unreadable path). A file that is entirely invalid bytes
  with no match is `1`, with empty stdout and empty stderr.

## 5. Invalid UTF-8 is not "binary"

These are separate axes and must not be conflated:

- Binary detection (`bin_is_binary`) looks for one thing: a NUL byte in
  the first `min(len, 8192)` bytes. A recursive file full of `FF FE 80`
  with no NUL is **searched**, and its matching lines print raw.
- A file with a NUL in that window is skipped in recursion even if the
  rest is perfect UTF-8; a NUL after byte 8,192 does not make it binary.
- An explicitly named file and stdin are searched regardless of NULs,
  and matching lines print with the NULs in them. Upstream instead
  prints a `binary file matches` notice for an explicit binary file
  *(probed)*; that notice gap is already recorded in `docs/PARITY.md`
  and is not changed by anything in this note.
- Case 54 deliberately contains no NUL, so it tests invalid UTF-8 and
  not binary detection. Keep that separation in future fixtures: a
  fixture with both proves neither behaviour cleanly.

## 6. BOMs and encodings: no detection, no transcoding

There is no `--encoding`, no BOM sniffing, and no UTF-16 handling:

- `EF BB BF needle` (UTF-8 BOM): the BOM is three bytes at the start of
  line 1. `needle` matches and the printed line begins with the BOM
  bytes; `^needle` does **not** match. Upstream strips the BOM before
  searching and printing *(probed)*.
- `FF FE` + UTF-16LE text, or `FE FF` + UTF-16BE text: searched as raw
  bytes. An ASCII pattern does not match the interleaved-NUL text; in
  recursion the file is normally skipped as binary (NULs inside the
  first 8,192 bytes); named explicitly, patterns can match its raw byte
  sequences, and lines split on the `0A 00` / `00 0A` byte pairs only
  where a `0x0A` byte occurs. Upstream detects the BOM, transcodes to
  UTF-8, and searches/prints the decoded text *(probed)*.
- Latin-1 and other single-byte encodings are likewise just bytes:
  `caf E9 needle` matches `needle` and prints `E9` unchanged — which
  happens to agree with upstream's plain-output behaviour on the same
  input *(probed)*, for the different reason that neither tool
  transcodes it.

Fixture warning: case 54's `FF FE` sits at the start of line 2, after a
plain first line, so upstream also treats that file as bytes and the two
tools agree. Moving those bytes to offset 0 would turn the fixture into
a BOM test where the tools deliberately disagree; do not add such a case
to `scripts/rg_diff.sh` expecting equality.

## 7. Divergence summary vs upstream `rg` (14.1.0, probed)

Agreement first, because it is the common case: on input with invalid
bytes away from offset 0 and an ASCII needle, `rg` also searches the
file (explicit, stdin, and recursive), prints matching lines
byte-for-byte, counts them under `-c`, and exits `1` with no output when
the needle is absent. Case 54's expectations are consistent with that.

| Behaviour | `rg` default *(probed)* | pirbaba-ripgrep | Status |
|---|---|---|---|
| Invalid bytes around an ASCII needle | Searched, printed raw | Same | agree |
| `.` under `-o` over invalid bytes | Invalid bytes are skipped (no match emitted for them); a valid `é` is emitted whole | One output line per byte, invalid or half-of-character | divergent (byte subset) |
| `\xff`, `[\x80-\xff]+` matching invalid bytes | No match on invalid bytes; the class matches a valid `é` as a character. `--no-unicode` makes the class match raw high-byte runs | `\xHH` unimplemented (exit `2`); raw-byte class/range matches invalid runs | divergent; gap §3.3 |
| `\w`, `\d`, `\s`, `\b`, `-i` on non-ASCII | Unicode-aware | ASCII only; high bytes are non-word/non-digit/non-space | divergent (byte subset) |
| Non-UTF-8 pattern argument | Error, exit `2` | Accepted as raw bytes | divergent |
| UTF-8 BOM | Stripped | Kept as line bytes; `^` sees it | divergent |
| UTF-16LE/BE BOM | Transcoded, searched as text | Raw bytes; usually binary-skipped in recursion | divergent |
| Explicit binary file | `binary file matches` notice | Matching lines printed raw, NULs included | divergent (known, `docs/PARITY.md`) |

None of these rows is a robustness failure of the byte design; each is a
place where "byte subset" and "Unicode-aware default" observably differ.
They belong in `docs/PARITY.md` as named subset/divergent rows, and no
parity claim may silently include them.

## 8. What is pinned, and tests still needed

Pinned by `tests/cases/54_invalid_utf8.sh` (explicit file, generated with
`printf` octal escapes, compared byte-for-byte with `cmp`, `od -c` shown
on failure): `FF FE` + lone continuations around a needle, a truncated
`C3 28`, an invalid-only line, default/`-n`/`-c`/`-l` output, and
no-match exit `1`. `tests/cases/30_unicode_literal.sh` pins the valid
UTF-8 side (Bangla/emoji/accented literals printed intact).

Not pinned anywhere yet — add generated fixtures (never committed binary
blobs; never capture output in `$(...)`, which strips NULs and trailing
newlines) before claiming more than §8's first paragraph:

- Same invalid content via **stdin** and via **recursive** search
  (no NUL, so it must be searched), and with a NUL added (binary rule
  takes over in recursion only).
- **Raw high-byte pattern** in regex and `-F` mode; pattern that is a
  lone continuation byte; `-i`/`-S` with high bytes (§3.2 table).
- **`.` / class / complement / `\b` / `-w` / `-x` / quantifier-on-last-
  byte** cases from §3.2, including `[é]` matching half a character and
  `é?` matching a truncated `C3`.
- **`-o` byte spans** over invalid runs and over a valid multi-byte
  character; `-v`, context, and `-m` with invalid lines selected and
  unselected.
- **Every invalid shape in §1** (overlong, surrogate, `> U+10FFFF`,
  truncated at EOF without `\n`, truncated before `\n`), plus a line
  containing all bytes `01`–`FF` except `0A` (and a variant with `00`
  named explicitly).
- **BOM at offset 0** for `EF BB BF`, `FF FE`, `FE FF`, asserting this
  tool's byte behaviour (§6) — as a project case, not an `rg_diff` case.
- **Invalid bytes in a filename** (explicit and recursive) and in a `-g`
  glob, asserting byte-exact path output.
- **`\xHH`**: a case asserting today's exit `2` would pin a bug; instead
  implement `\xHH` per `docs/REGEX_SUBSET.md` (both in and out of
  classes, `\x00` included) or amend the spec, then pin whichever
  behaviour is chosen. This is the one place where the current code
  contradicts its own written spec on this topic.

## 9. Rules for future work

1. **Never add lossy conversion silently.** If a Unicode-aware mode is
   ever added, it is opt-in, and its invalid-input rule (skip byte,
   substitute U+FFFD, or error) is specified and tested before it ships.
   The byte mode's behaviour in this note does not change.
2. **BOM/encoding support is a parity decision, not a bug fix.** Adding
   BOM stripping or UTF-16 transcoding changes match positions, `^`
   semantics, and output bytes; it needs its own spec and fixtures, and
   `docs/PARITY.md` updated in the same change.
3. **Keep the binary axis separate.** Any change to NUL detection must
   not start treating high bytes as binary, and vice versa.
4. **Fixtures stay generated and byte-compared.** Invalid-UTF-8 fixtures
   are built with `printf` octal escapes in the case script (as case 54
   does), expected output likewise, compared with `cmp`; editors and
   heredocs must never be trusted to preserve these bytes.
