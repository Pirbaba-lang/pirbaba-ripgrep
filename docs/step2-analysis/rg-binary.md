# Step 2 analysis — ripgrep binary-file detection and suppression

> **Status: analysis only.** Nothing here is implemented by this
> document, and no behaviour of `pirbaba-ripgrep` is claimed verified
> by it. The proof gate remains CI on the exact commit;
> `scripts/rg_diff.sh` currently excludes the explicit-binary case by
> name and only crosses binary handling in recursion over
> `tests/corpus` (where the NUL is early, the one case we already
> agree on).
>
> **Sources, and a version warning.** Behaviour was probed
> empirically against the local `rg 14.1.0` (`/usr/bin/rg`,
> `--no-config --color=never -j1`, scratch trees, 2026-12-20) and
> cross-checked against the upstream reference clone at
> `~/workspace/ripgrep-ref` (`crates/core/flags/{defs,hiargs,
> lowargs}.rs`, `crates/core/search.rs`,
> `crates/searcher/src/{line_buffer.rs,searcher/{mod,glue,core,
> mmap}.rs}`, `crates/printer/src/{standard,summary}.rs`). That
> clone's `Cargo.toml` says version **16.0.0** — newer than the
> probed binary, and CI installs ripgrep from apt unpinned, so the
> CI oracle version is whatever the runner image ships. No
> contradiction between 14.1.0 behaviour and the reference source
> was found for the model below, but every "measured" claim is
> 14.1.0's. This repo: `src/binary.prr`, `src/main.prr`
> (`search_file`, `search_buf`, `parse_args`), `docs/CLI.md`,
> `docs/PARITY.md`, `docs/ARCHITECTURE.md`,
> `tests/cases/{21,22,54}_*.sh`, `tests/corpus/binary.bin`.
>
> **Corrections to our own docs.** Three statements in this repo
> are wrong as descriptions of ripgrep, and Step 2 must not build
> on them. (1) `src/binary.prr` / `docs/ARCHITECTURE.md`: "a NUL
> byte within the first 8192 bytes makes the file binary" is not
> ripgrep's heuristic — there is no 8192 anywhere upstream; the
> window that exists is 64 KiB and it is a buffer size, not a
> classification rule (§4). (2) `docs/CLI.md`: an explicitly named
> binary file is **not** "searched, and its matching lines are
> printed as-is" upstream — it is searched, but matching lines are
> suppressed behind a `binary file matches` notice (§5); printing
> them as-is is `-a`/`--text` behaviour, which we do not have.
> (3) `docs/PARITY.md`'s "detected and skipped in recursion with a
> `Binary file … matches` notice" conflates two different
> notices: recursion by default prints **no** notice at all, and
> the notice that exists is lowercase `binary file matches …`
> (§5). Case 22's expectations (explicit binary lines printed,
> `-c` = 2, `-l` lists it) therefore encode our Step 1 divergence,
> not parity — except `-c`/`-l`, which coincidentally agree.

## 1. The one-sentence model

Binary handling is not a file classification done once at open
time; it is a **streaming heuristic inside the searcher** — "a NUL
byte was seen at offset *k*" — combined with a **suppression rule
in the printer**, and both halves switch on whether the file was
named explicitly or found by recursion. There are three CLI modes
(`BinaryMode` in `lowargs.rs`) and three searcher strategies
(`BinaryDetection::{None, Quit, Convert}` in `line_buffer.rs`):

| CLI mode | Explicit file / stdin | Found by recursion (implicit) |
|---|---|---|
| default (`Auto`) | `Convert(NUL)` | `Quit(NUL)` |
| `--binary` (`SearchAndSuppress`) | `Convert(NUL)` | `Convert(NUL)` |
| `-a`/`--text` (`AsText`) | `None` | `None` |

(`hiargs.rs: BinaryDetection::from_low_args`; `--null-data` also
forces `None`, §2. `search.rs` picks explicit vs implicit per
haystack; stdin counts as explicit.) The strategies:

- **`Quit`** — the reader truncates the input at the first NUL and
  acts as if EOF occurred there. Matches already sunk from earlier
  buffer fills stay printed; the fill containing the NUL is never
  searched (§4). This is the "skip binary files" filter, and it is
  a filter on *output and exit code*, not just speed (§5).
- **`Convert`** — searching continues to EOF (in the reader, NUL
  bytes are rewritten to line terminators so line lengths stay
  bounded), every match is counted, but the standard printer
  suppresses match/context lines once binary data has been seen
  and instead emits one notice at end of file (§5). The file is
  always fully searched: an explicit file is never filtered out,
  only its lines are.
- **`None`** — no detection at all; NUL bytes are ordinary bytes
  and matching lines print raw, NULs included.

Almost every surprise below — a match before the NUL vanishing, a
count that disagrees with `-l`, a far-away NUL being ignored —
falls out of which strategy ran and where the 64 KiB buffer
boundaries fell.

## 2. CLI surface

| Form | Effect (probed / source) |
|---|---|
| `--binary` | `Auto → SearchAndSuppress`: recursion switches `Quit → Convert`. No short form. Explicit/stdin unchanged (already `Convert`). |
| `--no-binary` | Back to `Auto`, whatever came before. |
| `-a`, `--text` | `AsText`: detection off everywhere. |
| `--no-text` | Back to `Auto`. |
| `-uuu` (`--unrestricted` ×3) | Implies `--binary` (measured: binary notices appear in recursion; `-u`/`-uu` alone do not). |
| `--null-data` | Line terminator becomes NUL and detection is forced `None` (measured: the whole NUL-separated record prints). Out of Step 2 scope, but it shares the mode switch. |
| `--crlf` | No effect on binary handling (measured). |

Precedence is **last flag wins**, with no stickiness: measured
`--binary --no-binary` = default, `-a --no-text` = default,
`--binary -a` = text (raw lines print), `-a --binary` = suppress
(notices print). The doc strings' "this flag overrides the other"
means exactly this ordering, nothing stronger (`defs.rs` tests
`test_binary`/`test_text` pin it). There is no `--binary=…` value
form and no way to name a different binary byte; it is always
`b'\x00'`.

A pattern that can match NUL is rejected while detection is on:
measured `rg '\x00' file` and `rg --binary '\x00' file` both exit
2 with `rg: pattern contains "\0" but it is impossible to match`
plus advice to use `--text`; `rg -a '\x00' file` works and prints
the raw line. Upstream this is `ban_byte(Some(b'\x00'))` on the
regex builder whenever the mode is not `None` (`hiargs.rs`). Our
regex subset currently does the opposite: `docs/REGEX_SUBSET.md`
documents `\x00`/`\0` as a matching NUL escape.

## 3. What "binary" means: one byte, no other signal

- **NUL is the only signal.** Measured: a file of
  `\x80\x81\xff needle …` (invalid UTF-8, no NUL) is searched and
  printed raw, explicit and recursive alike. File extension,
  control bytes other than NUL, and invalid UTF-8 play no part.
  Case 54's premise (invalid UTF-8 ≠ binary) is correct upstream.
- **BOM sniffing is a separate, adjacent mechanism.** Measured:
  a UTF-16LE file with BOM (`FF FE …`, NULs throughout) is
  transcoded and its lines print as text, with and without `-a`;
  a UTF-8 BOM is stripped. This is the searcher's encoding layer
  (`slice_needs_transcoding`, decoder), not binary detection, and
  we have no equivalent — a UTF-16 file is, to us, a binary file
  full of NULs. Name it as an encoding gap, do not fold it into
  the binary work. (Case 54's `\377\376` mid-file does not trigger
  it; only a BOM at offset 0 does — measured both ways.)
- **Empty and NUL-only files** are unremarkable: no match, exit
  1, no notice, every mode (measured). A notice requires a match
  (§5); binary-ness alone never prints anything and is never an
  error — exit 2 is not involved anywhere in this document except
  the NUL-pattern rejection above.

## 4. Where detection runs: reader fills vs mmap slice

This is the part that makes "first N bytes" formulations wrong.
Upstream has two search paths and they detect differently:

**Reader path** (stdin, preprocessor/decompressor output, and —
by the mmap heuristic below — essentially all recursive search):
the line buffer fills in chunks of `DEFAULT_BUFFER_CAPACITY` =
64 KiB (`line_buffer.rs`), rolling unconsumed partial lines
forward and growing for over-long lines. Each fill is scanned for
NUL (`find_byte`, i.e. memchr):

- `Quit`: the buffer is truncated at the NUL, the offset is
  recorded, and `ReadByLine::fill` then refuses to search that
  fill at all (`should_binary_quit` in `glue.rs`). Consequence:
  **matches in the same fill as the first NUL are lost**, even if
  they precede it; matches sunk from earlier fills survive.
- `Convert`: NULs in the fill are rewritten to `\n`, the first
  offset is recorded, searching continues. Consequence: match
  lines from fills *before* the first NUL fill print normally;
  from that fill on, the printer suppresses (§5).

**Slice path** (mmap): `SliceByLine::run` pre-scans only the
first `min(len, 64 KiB)` for NUL. After that, detection happens
only inside `sink_matched`/`sink_*_context` — i.e. only on lines
that are about to be printed. A NUL on a non-matching line past
64 KiB is never seen. `Convert` on a slice does not rewrite
anything (documented as ignored); suppression is purely the
printer's. `Quit` on a slice stops at the first printed-line
range containing NUL.

**Which path runs is itself a heuristic** (`hiargs.rs`): mmap
`Auto` is enabled only when there are ≤ 10 path arguments and
every one is a file. A directory argument — i.e. all recursion —
disables mmap, so recursive search is reader/`Quit` streaming
over the whole file. A single explicit file is normally
slice/`Convert` with the 64 KiB pre-scan. `--mmap`/`--no-mmap`
force the choice, and measured behaviour changes with them,
which proves these are implementation artefacts, not semantics
anyone designed as a spec:

- Explicit file, `needle` after a NUL at offset 100000 on a
  non-matching line: default (mmap) prints `needle after`, exit
  0; `--no-mmap` prints the `binary file matches` notice instead.
  The boundary is exact: NUL at 65535 → notice, NUL at 65536 →
  line prints (measured).
- Same file found by recursion: default (reader/`Quit`) prints
  nothing, exit 1 — the search quit at the NUL long before the
  match; `--mmap` prints `tree/f.bin:needle after`, exit 0.
- Match before a far NUL, recursion: `needle before` prints,
  then the `WARNING` line (§5), exit 0 — but only if the match
  was sunk from an earlier fill than the NUL. Measured with
  short lines: NUL at ~65530 (same fill as the match) → silent,
  exit 1; NUL at 65536 → match + `WARNING`, exit 0.

Any parity claim must therefore say which path it claims. The
small-file behaviour (§§5–6, everything under one fill) is stable
and is what users actually depend on; the >64 KiB boundary
behaviour is buffer-size-dependent and differs between explicit
and recursive invocation of the same file.

## 5. Output semantics: notices, suppression, and the summary split

Exact notice wording (standard printer,
`write_binary_message`; measured byte-for-byte, note the literal
backslash-zero inside quotes and the space after the path colon):

- `Convert`, match found: `<path>: binary file matches (found "\0" byte around offset <k>)`
  where `<k>` is the first NUL offset. Without a path prefix
  (single explicit file, stdin) it is just
  `binary file matches (found "\0" byte around offset <k>)`;
  `-H`/`--with-filename` and multiple explicit files add the
  `<path>: ` prefix; `--heading` does not change it (measured).
- `Quit`, match already printed before the NUL fill:
  `<path>: WARNING: stopped searching binary file after match (found "\0" byte around offset <k>)`,
  printed after the surviving match lines.
- `Quit`, no match sunk before the NUL fill: **silence**. No
  notice, no warning, exit 1 if nothing else matched. This is
  the common recursive case and the only one we currently match.
- No match at all: silence in every mode, even `--binary`
  (measured). The notice is gated on `has_match`, not on
  binary-ness.
- Notices go to **stdout**, not stderr (measured; stderr empty
  in every probe). They are part of the result stream and
  `rg_diff` will diff them.

Suppression applies to every standard-printer line type:
measured explicit/`--binary` with `-n`, `-o`, `-v`, `-A 1`,
`-m 1` all collapse to the single notice line — no line numbers,
no spans, no context, no inverted lines. (In `-v` the "matches"
are the non-matching lines; they are suppressed the same way.)
Match lines sunk *before* binary data was seen are not
retracted: measured stdin/`--no-mmap`/`-uuu` with a match in an
early fill and NUL at offset ~200014 prints `needle before`
followed by the `binary file matches` notice.

The **summary printer** (`-c`, `-l`, `-q`, `--count-matches`,
`--files-without-match`) behaves differently per strategy, and
this is where upstream is openly inconsistent
(`summary.rs: finish` carries a comment accepting the bug):

- `Convert` (explicit, stdin, `--binary` recursion): counts are
  complete and unsuppressed. Measured `-c` on
  `needle before / \0binary / needle after` = `2` in all three
  positions; `-l` lists the file; stdin `-l` prints `<stdin>`.
  So `-c`/`-l` agree with our current explicit behaviour while
  plain output does not.
- `Quit` (default recursion): if binary data was seen, the
  summary result is **squashed** — match count forced to 0,
  nothing printed, and the file does not contribute a match to
  the exit code — *unless* the printer quit early before seeing
  the NUL. Measured, match before a far NUL in recursion: plain
  output prints the match + `WARNING`, exit 0; `-l` lists the
  file, exit 0; `-q` exits 0; but `-c` and `--count-matches`
  print nothing and exit **1**, because counting must read to
  the NUL. `--files-without-match` on the same tree prints
  nothing yet exits 0. For a small binary file (NUL in the first
  fill) all of `-c`/`-l`/`-q`/plain agree: nothing, exit 1.
- `-c` zero-count suppression is unchanged by binary handling:
  no-match explicit binary `-c` prints nothing, exit 1
  (measured), same as text.

Exit codes otherwise follow the usual contract (see
`rg-exit.md`): a suppressed-but-matched explicit/`--binary` file
exits 0; a quit-squashed recursive file contributes no match.

## 6. Measured matrix (small file, one fill)

Fixture `a.bin` = `needle before\n\0binary\nneedle after\n`
(first NUL at offset 14), plus `bin_first` = `\0binary\nneedle
after\n` and a same-line variant `nee\0dle needle\n…`. All
measured, `rg 14.1.0 --no-config --color=never -j1`:

| Invocation | stdout | exit |
|---|---|---|
| `rg needle tree/` (recursive) | text files only; binary files silent | 0 (1 if only binary matches) |
| `rg --binary needle tree/` | `tree/a.bin: binary file matches (found "\0" byte around offset 14)` per matching binary file | 0 |
| `rg -a needle tree/` | raw match lines, NULs included where on the line | 0 |
| `rg needle a.bin` (explicit) | `binary file matches (found "\0" byte around offset 14)` | 0 |
| `rg --binary needle a.bin` | identical to explicit default | 0 |
| `rg -a needle a.bin` | `needle before`, `needle after` | 0 |
| `rg needle bin_first` / same-line NUL | notice with offset 0 / 3 | 0 |
| `rg zzz a.bin` | empty | 1 |
| `rg -c needle a.bin` / `--binary -c` recursion | `2` / `tree/a.bin:2` | 0 |
| `rg -c needle tree/` | binary files absent entirely | — |
| `rg -l needle a.bin` / `--binary -l` recursion | path listed | 0 |
| `rg -l needle tree/` | binary files absent | — |
| `printf '…\0…' \| rg needle` (stdin) | notice, no path prefix | 0 |
| stdin `-c` / `-l` | `2` / `<stdin>` | 0 |
| `rg -o/-v/-A1/-m1 needle a.bin` | notice only | 0 |

Far-NUL (>64 KiB) rows are in §4–§5; they are the ones that
depend on mmap-vs-reader and fill boundaries.

## 7. Interactions

- **Hidden / ignore / glob / type are candidate selection;
  binary is not.** A file must first be selected by the walker,
  then binary strategy decides what its matches look like.
  Measured: `--hidden` alone does not surface a hidden binary
  file's matches (still `Quit`-silent); `--hidden --binary`
  prints its notice; `-g '*.bin'` alone likewise does not make
  binary files text — `--binary`/`-a` is still required for
  output. (Glob whitelist rescuing hidden files is `rg-glob.md`
  §6 territory; it does not rescue binary suppression.)
- **Explicitness is per haystack, not per invocation.** Measured
  `rg needle a.bin b.txt`: `a.bin` gets the notice with path
  prefix, `b.txt` prints normally. A binary file reached through
  an explicitly named directory is implicit (`Quit`); through an
  explicit symlink argument it is explicit (`Convert` notice),
  and under `--follow` recursion it is implicit again — the
  `rg-symlink.md` §1.2/§1.3 split applies unchanged.
- **`-m`/`--max-count`, context, `-o`, `-v`** do not weaken
  suppression (§5). Upstream docs note `-m`/`-c` interact with
  `Quit` inconsistently for the same early-exit reason as `-l`;
  measured `-m 1` explicit = notice only.
- **`--json`** (out of scope) reports matches normally and puts
  the binary offset in the `end` message; measured explicit
  `--json` prints the match events that plain mode suppresses.
  Do not let a future JSON mode inherit standard-printer
  suppression.
- **Colour/tty** does not change the notice text (probed with
  `--color=never`; upstream colours only the path/match spans).

## 8. Gap map against the current Pirbaba code

- **`src/binary.prr`** — `bin_is_binary(ptr, len)` scans
  `min(len, 8192)` bytes byte-by-byte (`poro8` loop) and returns
  a boolean. Wrong window (8192 exists nowhere upstream, §4),
  wrong shape (upstream needs the first-NUL **offset** for the
  notice, and a mode, not a boolean), and `bin_count_nul` is
  dead code — no caller in `src/`. The scan is also the slow
  path `rg-speed.md` §3 warns about: no memchr, though 8192
  bytes bounds the damage. What Step 2 needs from this module is
  `first_nul(ptr, len) -> offset or -1` over a caller-chosen
  range, ideally word-at-a-time.
- **`src/main.prr: search_file`** — reads the **entire** file via
  `read_all` first, then `if explicit == 0 and bin_is_binary:
  return 0`. Divergences, in user-visible order:
  1. Explicit binary files print raw match lines including NUL
     bytes (case 22 pins this). Upstream prints the notice.
     `-c`/`-l`/exit already agree by accident.
  2. Stdin (`search_buf` directly, no binary check) prints raw
     lines. Upstream prints the notice; `-c` agrees, `-l`
     upstream prints `<stdin>`.
  3. Recursive file with first NUL **after** byte 8192 is
     searched and printed raw. Upstream `Quit` silences it
     (match only after NUL), or prints pre-NUL matches plus
     `WARNING` (match before, earlier fill), and squashes `-c`.
     This is the largest silent-wrong-answer gap: a mostly-text
     file with a late NUL (logs with embedded binary, UTF-16
     fragments) currently leaks binary lines into recursive
     output.
  4. No `-a`/`--text`/`--binary`/`--no-binary`/`--no-text`/`-u`
     parsing: `short_flag_bit` has no `a` (97) and `parse_args`
     no such long forms, so all of them are usage errors,
     exit 2. There is no binary-mode state in the `G` buffer
     and no free flag bit is reserved for it (bits 1–4096 used;
     mode is tri-state and last-wins, so it wants its own word,
     not a bit).
  5. Pattern `\x00`/`\0` matches NUL instead of exiting 2
     (§2). Fixing this is a regex-compile check gated on mode,
     and it will break `docs/REGEX_SUBSET.md`'s documented
     escape — update both together.
  6. Performance shape: full read before skip means a huge
     binary file costs full IO + memory before being skipped
     (already noted in `docs/step2/robust-huge.md`). Upstream
     `Quit` stops reading at the NUL fill. Our whole-buffer
     architecture cannot stop the read without a streaming
     rework, but it can at least stop the *search* at the first
     NUL for implicit files instead of scanning every line.
- **`search_buf`** has no notion of suppression: it prints as it
  matches, counts as it goes, and sets the global matched flag
  (`G+32`) inline. `Convert` semantics need the opposite order
  for standard output — know whether binary data exists (and
  where) *before* deciding to print a line — while `-c` must
  still count every match and `Quit`+`-c` must squash a count
  it already computed. With the whole buffer in memory this is
  a pre-scan (`first_nul` over the buffer) plus per-mode
  decisions in the print/count paths; the prefilter
  (`lit_search_tbl` whole-file skip) already proves a pre-pass
  is acceptable here, but note it must not skip `-v` or the
  notice logic.
- **Tests**: case 21 (recursive early-NUL skip) is the only
  binary behaviour that is upstream-true. Case 22 encodes the
  explicit divergence. `rg_diff.sh` excludes explicit binary
  and has no `--binary`/`-a`/late-NUL/stdin-binary rows, so CI
  currently cannot catch any of §8.1–8.3.

## 9. Recommended Step 2 spec (binary slice)

Decide the oracle first (pin the CI ripgrep version, per
`rg-glob.md` §8), then implement the **small-file semantics
exactly** and name the >64 KiB divergence instead of simulating
buffer accidents:

1. **Mode state**: one `G` word, `0=Auto, 1=SearchAndSuppress,
   2=AsText`, last flag wins among `--binary`, `--no-binary`,
   `-a`, `--text`, `--no-text`. (`-u` counting is a separate
   slice; if it lands, `-uuu` sets mode 1 at its position in
   the order.) Unknown-flag behaviour for the rest is unchanged.
2. **Per-file strategy** from mode × explicit (stdin =
   explicit), exactly the §1 table.
3. **`None`**: current behaviour, raw lines. This makes today's
   explicit/stdin output correct *under `-a`* — case 22's
   expectations move behind `-a`, they are not deleted.
4. **`Convert`** (explicit/stdin default, `--binary` recursion):
   pre-scan `first_nul` over the whole buffer. Count/list/quiet
   exactly as now (complete counts). Standard output: if a NUL
   exists and at least one line is selected (including `-v`
   selections), print **only** the notice
   `[<path>: ]binary file matches (found "\0" byte around offset <k>)`
   with the path prefix following the same rule as match lines;
   else print lines as now. Known divergence: upstream prints
   match lines from fills before the first NUL fill (and, for
   explicit mmap, lines when the NUL is past 64 KiB on a
   non-matching line); we suppress all of them. Acceptable only
   if named in `docs/PARITY.md` and excluded in `rg_diff` by
   comment citing this file.
5. **`Quit`** (default recursion): search only the prefix before
   the first NUL. If a match exists in the prefix, print those
   match lines, then the `WARNING` line; `-l` lists the file;
   exit contributes a match. `-c`/`--count-matches`-equivalent
   squashes: no count line, no match contribution, **whenever a
   NUL exists in the file**, matching upstream's counted-to-NUL
   behaviour. If no match in the prefix: silence, no match
   contribution, regardless of matches after the NUL. Known
   divergences: upstream loses prefix matches that share the
   NUL's 64 KiB fill (we print them + `WARNING`, and list under
   `-l` where upstream small-file `-l` is silent — this one
   *is* small-file-visible, so either simulate the first-fill
   rule for `-l`/`-q`/plain when the whole file is one fill, or
   name it); upstream `-q` exits 0 on a pre-NUL match we also
   exit 0 on, so `-q` needs no special case beyond the prefix
   rule.
6. **NUL pattern**: if mode ≠ `AsText` and the compiled pattern
   can match NUL (`\x00`, `\0`, a class containing NUL, `.`
   under any future dotall), exit 2 before searching, message
   naming `--text`. If that check is deferred, name it — do
   not silently keep matching.
7. **Docs**: fix the three corrections in the header
   (`ARCHITECTURE.md` 8192, `CLI.md` explicit-as-is, `PARITY.md`
   notice wording) in the same commit as the behaviour, and
   state the §9.4/§9.5 divergences in `PARITY.md` instead of
   the current `subset` hand-wave.

If the integrator instead wants exact >64 KiB parity, that is a
different, larger slice: simulate 64 KiB reader fills (with
line-roll and long-line growth) for implicit/stdin, and the
64 KiB pre-scan + printed-line detection for explicit files,
including the ≤10-file mmap heuristic. Say so explicitly; do
not let it creep in as "fix the window to 65536", which would
match neither path.

## 10. Test matrix to add

Each row: exit code + byte-exact stdout (notices included),
mirrored in `rg_diff` against the pinned oracle except rows
marked divergence, which are excluded there by comment citing
this file. Fixtures generated with `printf` octal escapes like
case 54 — no committed binary blobs beyond `binary.bin`.

1. Explicit small binary (NUL early): plain/`-n`/`-o`/`-v`/
   `-A1`/`-m1` → notice only, exit 0; `-c` = full count;
   `-l` lists; no-match → empty, exit 1; `-a` → raw lines
   (today's case 22 output); `--binary` = default.
2. Recursive small binary: default silent (case 21, keep);
   `--binary` → notice with path prefix; `-a` → raw lines;
   `--binary -c` counts, default `-c` absent; `--hidden`
   alone still silent, `--hidden --binary` notice.
3. Stdin binary: notice without prefix; `-c` full count;
   `-l` → `<stdin>` (or named divergence); `-a` raw.
4. Flag ordering: `--binary --no-binary`, `-a --no-text`,
   `--binary -a`, `-a --binary` on a recursive tree (four
   distinct outcomes, §2).
5. Late NUL (first NUL past 8192, still small): recursive
   match-only-after → silent exit 1; match-before → prefix
   lines + `WARNING` (divergence row vs upstream same-fill
   silence, §9.5); explicit → notice. This row is the §8.3
   regression guard.
6. Far NUL (>64 KiB, generated): explicit match-after,
   recursive match-before/after, `-c` squash vs `-l` list —
   pinned as *our* documented behaviour, excluded from
   `rg_diff`, so a future exact-parity slice has to change
   them deliberately.
7. No-NUL invalid UTF-8 (case 54, keep) and UTF-16LE-with-BOM
   file: pinned as encoding divergence, not binary.
8. Pattern `\x00`: exit 2 default and `--binary`, matches
   under `-a` (or named deferral per §9.6).
9. Multi-path mix: explicit binary + explicit text + recursive
   tree in one invocation — notice prefixing and per-haystack
   strategy (§7); binary file via explicit symlink vs
   `--follow` recursion.

## 11. Open questions for the integrator

- Oracle version pin (shared with `rg-glob.md` §8): which
  ripgrep does CI's apt actually install, and do we pin it?
- Accept the §9 named divergences (whole-buffer `Convert`
  suppression; `Quit` prefix printing) as Step 2 parity, or
  fund the exact fill/slice simulation? Recommendation: accept
  and name them; the small-file semantics are the user-visible
  contract, the fill boundaries are not.
- `-l`/`-q` under `Quit` for one-fill files (§9.5): simulate
  the first-fill silence, or name the divergence? It is the
  only divergence a corpus-sized fixture can see.
- Does `-uuu` land in Step 2 at all? If yes, its interaction
  with flag ordering (§2) must be specified, not assumed.
- Pirbaba std gaps this exposes for `docs/PIRBABA_PROBLEMS.md`:
  no memchr-class byte search in std (the `poro8` loop in
  `binary.prr` is the dogfood evidence; `st2_memchr` is a
  selftest model, not a std call), and no streaming/mmap file
  API that would let `Quit` stop reading at the NUL. Log both
  with the usual right-sized agent recommendation.
