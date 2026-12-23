# Parity Matrix — pirbaba-ripgrep vs ripgrep

> **Honest status, Step 6.** This is **not** a parity claim. pirbaba-ripgrep
> is a Step 6 clone written in Pirbaba Banglish (`.prr`): rg_diff 122/122
> against ripgrep 15.1.0 plus wired 41/41 and mainpath 51/51 (CI run
> 50622381295, commit 600ac7f, Pirbaba 0.11.0), with parallel `-j`, mmap,
> types, replace, `--json`, sort, multiline, `--engine`, `--generate`
> completions/man, `--hyperlink-format`, real `--trim`, real PCRE2
> execution via dlopen, Greek/Cyrillic Unicode folding, plain-mode
> streaming for files >=16MiB, env/TTY std API, SWAR line scan and
> binary-notice parity subsets. Flag surface is ~117/190, SIMD main
> scan goes no further than memchr prefilter + line scan, and Step 7
> work in the current push is **unverified** (no CI verdict yet).
> The Step 1-5 sections below are snapshots; Step 6 status at the end
> supersedes them where named.
> ripgrep is a mature,
> heavily optimized tool; most of its surface is **missing** here, and several
> features that exist exist only as a **subset**.
>
> Nothing in this document is a verified-working claim. Written is not
> working: every `done` below means "in Step 1 scope and intended complete
> for the narrow case named", and it stays **unverified until CI is green**
> on the exact commit (CI is the judge; no local build is proof).

## How to read this matrix

| Status | Meaning |
|---|---|
| `done` | In Step 1 scope, intended complete for the narrow case in the notes. Still unverified until CI passes. |
| `subset` | A deliberately reduced version exists or is probed; ripgrep semantics are only partly covered. The notes name what is left out. |
| `missing` | Not implemented in Step 1. Do not rely on it; the flag/behaviour either does not exist or must error. |

The "ripgrep" column describes upstream ripgrep's behaviour (default Rust
regex engine unless `-P`/PCRE2 is named). The "Step 1" column describes this
project only.

## Main matrix

| Feature | ripgrep | pirbaba-ripgrep Step 1 | Notes |
|---|---|---|---|
| Recursive directory search | Yes, default; fast parallel walker | `subset` | Recursion is a probe. Pirbaba std has no `readdir`, so walking depends on a raw `getdents64` syscall route that is unproven. No parallel walk, no symlink-loop handling parity, no `--max-depth`/`--follow` parity claimed. |
| Regex syntax (default engine) | Full Rust `regex` crate syntax, linear-time, Unicode-aware | `subset` | Small hand-written subset engine only — see the regex sub-matrix below. No Unicode classes, no counted repetitions parity, no lazy/greedy parity claimed. |
| `.gitignore` / ignore files | Yes: `.gitignore`, `.ignore`, global gitignore, `.git/info/exclude`, negations, directory rules, precedence | `subset` | Step 2: `.gitignore`/`.ignore` per directory, negation, dir-only, nested, last-match wins, `--no-ignore`. No global gitignore, `.git/info/exclude`, or parent-dir rules; `.gitignore` respected even outside a git repo (rg requires one). |
| Hidden files | Skipped by default; `--hidden` to include | `subset` | Step 2: `--hidden` includes hidden; `.git` still skipped unless `--hidden --no-ignore`. |
| Binary files | Detected and skipped in recursion with a `Binary file … matches` notice; `-a`/`--text` forces text search | `subset` | Basic NUL/binary detection and explicit-binary-file handling only. The exact ripgrep notice wording, `--binary` modes, and `-a`/`--text` parity are not claimed. |
| `-n` / `--line-number` | Yes | `done` | Narrow case: 1-based line numbers on matches. Column numbers (`--column`) and byte offsets (`-b`) are `missing`. |
| `-i` / `--ignore-case` | Yes, Unicode-aware case folding; also `-S`/`--smart-case` | `subset` | ASCII case folding only; Step 2 adds `-S`/`--smart-case`. Unicode folding missing. |
| `-F` / `--fixed-strings` | Yes, literal search, multiple patterns | `done` | Narrow case: single literal pattern treated literally, not as regex. Multiple `-e` patterns / `-f` pattern files are `missing`. |
| `-c` / `--count` | Yes, per-file match counts (matching lines; `--count-matches` for occurrences) | `done` | Narrow case: per-file count of matching lines. `--count-matches` (occurrence count) is `missing`. |
| `-l` / `--files-with-matches` | Yes; also `--files-without-match` | `done` | Narrow case: list files with at least one match. `--files-without-match` is `missing`. |
| Context `-A` / `-B` / `-C` | Yes | `subset` | Step 2: before/after/both, `--` separators, overlap merge. Context with `-o` not combined. |
| File types `-t` / `-T` | Yes, large built-in type registry, `--type-list`, custom `--type-add` | `subset` | Step 11: full rg 14.1.0 registry (203 types) + 5 extensions (`gitignore`, `pirbaba`, `proto`, `rb`, `vue`) = 208 listed, one table for matcher and `--type-list`; `sh` keeps an extra `.env` glob. rg 15.1.0 (CI reference) drift unmeasured. See `docs/type-coverage.md`; `verify_types.sh` 163 cases. |
| Glob filter `-g` / `--glob` | Yes, include/exclude globs, `--iglob` | `subset` | Step 2: include + `!` exclude, basename/path-component match. No `--iglob`. |
| Parallel search | Yes, multithreaded walk + search (`-j`/`--threads`) | `missing` | Single-threaded only. No `-j` flag, no work-stealing walker, no output-ordering guarantees under parallelism to match. (Superseded: `-j` landed Step 3; Step 10 makes auto the default — see Step 10 status below.) |
| mmap | Yes, memory-mapped files when beneficial | `missing` | Pirbaba std has no `mmap`. Files are read through ordinary file reads into memory; large-file behaviour will differ from ripgrep. |
| PCRE2 (`-P`) | Optional build feature: lookaround, backreferences, etc. | `missing` | No PCRE2, no lookaround, no backreferences. (Upstream default engine also lacks lookaround/backreferences; only `-P` adds them.) |
| Replace (`-r` / `--replace`) | Yes, replacement with capture-group expansion | `missing` | Search-and-print only. No `-r`, no in-place editing (ripgrep itself never edits in place). |
| JSON output (`--json`) | Yes, structured begin/match/context/end/summary messages | `missing` | Plain text output only. No `--json` event stream. |
| Exit codes | `0` match, `1` no match, `2` error | `subset` | The basic 0/1/2 contract is Step 1 scope (match / no match / usage-or-file error such as no args, bad flag, missing file). Full ripgrep error semantics — partial errors during a walk, broken-pipe behaviour, error message wording — are not covered. |
| Sort (`--sort` / `--sortr`) | Yes, by path/modified/accessed/created | `missing` | Output order is walk order. No `--sort`, `--sortr`, or deterministic-order guarantee. |

## Regex sub-matrix

Step 1's engine is a subset written from scratch in Pirbaba (std has no
regex). Anything not listed as `subset`/`done` here should be assumed
`missing`.

| Syntax | ripgrep (default engine) | Step 1 | Notes |
|---|---|---|---|
| Literal characters | Yes | `subset` | Plain literal matching is the core path; escaping rules are only partly covered. |
| `.` (any char) | Yes, not newline by default; Unicode scalar | `subset` | Byte/ASCII-oriented; Unicode-scalar semantics not claimed. |
| `*`, `+`, `?` | Yes, greedy; `*?` etc. lazy forms | `subset` | Basic repetition only; lazy quantifiers and possessive forms not claimed. |
| `{m,n}` counted repetition | Yes | `subset` | Step 2: `{m,n}` `{m,}` `{m}` `{,n}`, m,n<=255 AST expansion. |
| `[...]` character class | Yes, ranges, negation, nested classes, POSIX classes | `subset` | Simple classes/ranges and `[^...]` negation only. POSIX classes (`[:alpha:]` etc.) and set operations are `missing`. |
| `^`, `$` anchors | Yes; `-U`/`--multiline` for multiline mode | `subset` | Line start/end anchoring only. `\A`, `\z`, `\b` word boundaries and multiline mode are `missing`. |
| `\|` alternation, `(...)` groups | Yes, capturing and `(?:...)` non-capturing | `subset` | Basic alternation/grouping only. Named groups, flags `(?i)` etc., and capture reporting (`-o` with groups) are `missing`. |
| `\d`, `\w`, `\s` escapes | Yes, Unicode-aware by default | `subset` | ASCII digit/word/space classes only. Unicode properties (`\p{...}`) are `missing`. |
| Lookaround, backreferences | No in default engine; yes with `-P` (PCRE2) | `missing` | Missing here too, and there is no `-P` escape hatch. |
| Case-insensitive regex | Yes, `(?i)` and `-i`, Unicode folding | `subset` | Via `-i` ASCII folding only; inline `(?i)` not claimed. |

## Other ripgrep surface not in Step 1

Step 2 added `-v`, `-w`, `-x`, `-o` (leftmost-longest subset),
`-m`/`--max-count`, `--hidden`, `--no-ignore`, `--follow`
(dev/ino loop protection; same dir via two links searched once).
Still `missing`: `-e` multiple patterns,
`-f` pattern file, `--files` listing mode, `--pre` preprocessor,
`-z`/`--search-zip`, `--encoding`, `--crlf`,
`--max-filesize`, `--max-columns`, colour output
(`--color`, `--colors`), `--heading`/`--with-filename` formatting parity,
`--vimgrep`, `--stats`, config file (`RIPGREP_CONFIG_PATH`), shell
completions, and man-page parity. Stdin searching, if it works at all in
Step 1, is unproven and not claimed here.

## Why the gaps are where they are

These are Pirbaba platform gaps, not just unfinished flags. They are logged
for the Pirbaba creator chat rather than worked around silently:

- **No `readdir` in std** — recursion needs a raw `getdents64` syscall
  probe; until that is proven, recursive search is `subset` at best.
- **No regex in std** — the subset engine is hand-written in Banglish;
  full Rust-regex syntax is out of reach for Step 1.
- **No `mmap` in std** — file reading is plain reads; ripgrep's
  memory-mapped fast path cannot be matched yet.
- **argv is raw** (`jukti_gona`/`jukti` pointers) — CLI parsing is manual,
  which is why flag coverage is a small named set, not ripgrep's full CLI.

## Suggested order for closing gaps (future steps, not promises)

1. Prove the recursion route (readdir/getdents64) and gitignore semantics —
   wrong file selection silently corrupts every other result.
2. Context (`-A`/`-B`/`-C`), `-v`, `-w`, `-o`, `-m` — the most-used
   day-to-day flags after the Step 1 set.
3. `-g` globs and `-t` file types — needs the glob matcher wired to the CLI
   plus a type registry.
4. `--sort` for deterministic output; then `--json` for tooling.
5. Performance work last: parallel walk/search and mmap, both blocked on
   Pirbaba std/runtime support, and only measurable against ripgrep with
   real benchmarks — none are claimed here.

## Verification note

Statuses above describe Step 1 **scope**, not measured results. The proof
gate is CI on the exact commit; until it is green, treat every `done` and
`subset` row as unverified, and treat this file as a map of intent and
known gaps — not evidence of parity with ripgrep in behaviour or speed.

## Step 3 status (supersedes "missing" rows above where named)

Step 3 implemented the missing list as subsets, CI is the judge:
parallel `-j`, mmap >=1MiB, types `-t/-T/--type-list/--type-add`,
replace `-r` capture expansion (sequential subpattern subset),
`--json`, `--sort/--sortr`, `-e/-f`, `--column`, `-b`,
`--count-matches`, `--files-without-match`, `--files`,
`--color/--colors`, `-U` multiline, POSIX classes, `\b\B\A\z`,
inline flags, `(?:...)`, named groups, lazy quantifiers,
leftmost-first `-o`, Unicode subset, global/parent gitignore +
`.git/info/exclude`, `--no-require-git`, binary `-a/--binary`,
flag precedence last-wins, `--pre`, `-z`, `--encoding`, `--stats`,
config file, `--vimgrep`, `--heading`, `--max-columns`,
`--max-filesize`, `--max-depth`, `-q`, `--null`, `--iglob`.

Still missing / divergent, honestly: PCRE2 lookaround/backrefs
(error, R17), full type registry, full Unicode tables (R19),
capture spans for nested/alternating groups, JSON elapsed fields,
explicit-binary notice wording, shell completions, man page,
`--engine`, `--pcre2-version`, hyperlink formats.

## Step 4 status

Real in binary: `--engine`, `--auto-hybrid-regex`, `--generate`
(completions/man), `--hyperlink-format`, real `--trim`.
Model-only (84 `st4_*` modules, per-module CI selftests): PCRE2
backreference/lookaround, Unicode tables/folding, streaming chunked
search, SIMD/memchr/SWAR scan, capture nested/alternation, inline
flag scoping. Honest exit 2: `-P` lookaround/backreferences (PCRE2
not linked). Missing: full type registry parity, `--engine` PCRE2
backend, hyperlink host/wslprefix resolution beyond validation.

## Step 5 status (CI green; table is the Step 5 snapshot)

Step 5's gate was moving the Step 4 model-only rows into the shipped
binary and removing the R1–R22 workarounds with Pirbaba 0.11 std APIs
(see `docs/gate-ledger.md`). It closed CI green: run 50604973154,
docs commit de71836 (code-green 1843432 / run 50604796127), Pirbaba
0.11.0 — rg_diff 122/122 + wired 41/41, bench 6.20x small / 26.82x
large / 28.64x regex / 5.60x no-match slower than rg (no improvement
claimed). The table below is the snapshot as written during Step 5;
rows it calls pending/missing were partly closed by Step 6 — see
Step 6 status below, which supersedes it.

| Area | Step 5 status | Notes |
|---|---|---|
| Workaround removal R1–R22 | `subset` | 13 rows have a wired replacement module using the real 0.11 std API with a selftest (R1, R3–R7, R11–R13, R15, R18–R20); main swap still pending for most, so the old workaround is still the live path there. R2/R9/R10/R14/R16/R22 remain model/probe; R8/R21 are compiler-fix rows awaiting repro-flip verification. Per-row accounting: `docs/wired/workaround-removal.md`. |
| SIMD / memchr scan | `subset` | SWAR word-at-a-time scan (`src/swar_scan.prr`, `src/memchr_scan.prr`), not SIMD. `memchr_find` is called as a first-byte prefilter in `search_buf`; not yet bench-measured, so no speed claim. |
| Streaming chunked search | `subset` | `src/stream_reader.prr` + `src/stream_search.prr` exist with selftests; design/integration points in `docs/wired/streaming.md`. Not yet the file/stdin/`--pre` read path — whole-file read and ≥1 MiB mmap remain live, so peak memory is still O(file size). |
| Unicode tables / folding | `subset` | `src/unicode_fold.prr` + `src/unicode_class.prr` on std `unicode` (15.0.0, full codespace), simple 1:1 folding; see `docs/wired/unicode.md`. Imported and selftested in main, but `-i`/`-S`/`\p{...}`/`\w` behaviour swap is pending, so shipped folding is still the Step 3/4 subset. |
| PCRE2 (`-P`) | `missing` | `src/pcre2_dl.prr` is a real dlopen probe of system `libpcre2-8` (symbol resolution, cache, small config/error calls in selftest) — see `docs/wired/pcre2.md`. It compiles/matches nothing (std `dl` call width blocks `pcre2_compile_8`/`pcre2_match_8`) and is not on the `-P` path: lookaround/backreferences still exit 2 honestly. |
| Type registry / flag surface | `subset` | `src/type_registry.prr` and `src/flag_surface.prr` added as Step 5 modules; full upstream type-registry and flag parity still missing until wired and diffed against rg. |
| Capture / inline-flag scoping | `subset` | `src/capture_replace.prr` and `src/inline_flags.prr` added; nested/alternation capture spans and full inline-flag scoping remain unproven in the binary. |
| Selftest surface | `subset` | Main `--selftest` grows 40/40 → 49/49 with the nine imported wired modules (memchr, swar, stream_search, unicode_fold, unicode_class, pcre2_dl, fs_walk, env_api, tty_detect); remaining wired modules run via `scripts/run_wired_selftests.sh`. |
| rg_diff / speed | `subset` | Step 5 closed CI green (run 50604973154): rg_diff 122/122 + wired 41/41; bench 6.20x small / 26.82x large / 28.64x regex / 5.60x no-match slower, no improvement claimed. |

## Step 6 status (CI green 50622381295, commit 600ac7f, Pirbaba 0.11.0, vs rg 15.1.0)

Real in binary, CI-proven: PCRE2 execution via dlopen (lookahead/
backreference 21/21 — the Step 5 probe-only limit is closed, via a
hand-built trampoline around the std `dl` arity ceiling, R28),
Unicode folding Greek/Cyrillic (35/35), true streaming plain mode
for files >=16MiB, env/TTY via std API, SWAR line scan,
binary-notice parity. rg_diff 122/122 + wired 41/41 + mainpath
51/51. Bench: 5.71x small / 28.62x large / 29.14x regex / 8.91x
no-match slower — no improvement claimed.

Still missing / divergent, honestly: flag surface ~117/190; main
walk/stat still raw syscall at 32 sites and SIGPIPE ignore not
wired; streaming only plain mode >=16MiB, with defects — byte-offset
wrong after the first chunk, `-q`/`-m`/`-l` scan to EOF, stats
matches not updated, read error treated as EOF; SIMD main scan not
beyond memchr prefilter + line scan; `--pcre2-version` refused
exit 2; many verify_*.sh scripts are not CI gates.

## Step 7 status (unverified)

Step 7 — streaming defect fixes, reusable library, walk/stat std
API + SIGPIPE, wider flag surface, speed/SIMD, docs fold — is in
the current push with no CI verdict yet. Written is not working:
no Step 7 parity, rg_diff, or speed claim exists until CI is green
on the exact commit.

## Step 7 status (CI green 50676825733, commit 5f3faa2)
Streaming defects fixed (22/22), reusable library + prebuilt .prlib
consumer proof, walk/stat std API, SIGPIPE ignore, flag surface
~172/194 (rg 16 denominator), 20 verify scripts gated. Limits:
glob 32/80, trim 45/82, types 33/56 not gate-ready; streaming plain
mode only; package library subset; no SIMD; bench mixed (see BENCH).

## Step 8 status (unverified, CI pending)
Glob depth, speed depth, flag parity (190/194 wired + 4 named
refusals accounted), trim/types depth, library depth (Bangla
aliases, package glob classes, lib_selftest), streaming context/
JSON/count-matches/multiline-fixed modes. Written is not working
until CI green on exact commit; bench claim only from CI numbers.

## Step 8 status (CI green 50725975741, commit 6f5c6d5)
Glob 80/80, trim 82/82, types 56/56 gated; flags 190/194 +
4 named refusals; streaming context/JSON/count-matches/-U-fixed
50/50; library 0.8.0 prlib proof, Bangla facade aliases.
Bench mixed 3.57/15.57/12.07/14.71x slower. Limits in ledger.

## Step 9 status (CI green 50729347099, commit 6077b07)
Speed depth 2: candidate-line iteration (gate 22/22),
prefix-anchored regex verify + span prefilter gate,
long-needle SWAR scan, Horspool skip precompute + inline
verify bytes, regex VM leaf fast path + class-test
shift/and, sized regular-file read, word-at-a-time path
compare, 256KiB stdout buffer, bench median/min/max.
Library/binary version 0.9.0, Pirbaba 0.11.0 in CI.
Bench all four corpora faster: 2.57/9.33/6.75/4.92x slower
than rg (was 3.57/15.57/12.07/14.71x). No SIMD (R32).

## Step 10 status (CI green 50976732233, commit 357386d, Pirbaba 0.12.0)
Default threads auto (0 sentinel): no `-j` or `-j0` =
automatic, `-j1` = single-threaded, `-jN` = N workers.
Auto heuristic: file count < 8 stays sequential; workers =
min(cpu_count, count/4); workers < 2 stays sequential.
`--files`, stdin, single-file and `-q` never spawn.
Deterministic sorted merge unchanged, auto output
byte-identical to `-j1` in CI. Library/binary version
0.10.0. Bench default-vs-rg 1.67/5.23/3.77/2.90x slower
(Step 9: 2.57/9.33/6.75/4.92x; docs/BENCH.md). Pirbaba
0.12.0 re-pin done (borrow + real-CR fixes); SIMD memchr
is 0.13-dev, not in this build.

## Step 11 slice C status (CI green 50987406575, commit 85e6edb)

First-byte-set skip in the builtin regex VM (`rx_search`):
candidate positions from the NFA start closure, SWAR scan for
sets up to 8 bytes, bitmap scan up to 64, fallback for nullable
/ dot / wide-negated patterns; no-literal patterns (`cat|dog`,
`\d+`, `[0-9]+`, `^cat`, `(?i)cat`) pinned in
`scripts/verify_candidate.sh`. Unicode: `--no-unicode`/`(?-u)`
byte mode for builtin `\w`/`\W`/`\b`/`\B`/`[[:word:]]`,
grapheme-subset `--max-columns-preview` counting (combining
marks, ZWJ, regional-indicator pairs, skin tone, keycap;
not full UAX #29), and `uni_fold_cp` expansion (Latin
Extended, Cyrillic Extended, Georgian Asomtavruli-to-Nuskhuri
correction + Mtavruli, Cherokee, long s/Kelvin/micro),
pinned in `scripts/verify_unicode.sh` / `verify_word.sh`.
CI green on the exact commit above; bench in docs/BENCH.md.
fix7 also landed here: `-w` half-boundary neighbour rule
(engine assertion ops 23/24, PCRE2 lookarounds, fixed-string
neighbour check mirroring the engine byte>=128 word subset),
`-x` exact whole-line (`\A(?:pat)\z` in line mode),
`-w`/`-x` last-wins, empty-pattern `-w`/`-x` semantics, and
plain-mode CR as part of the line (`--crlf` strips
CR-before-LF only). verify_word 97/97. Residue: plain-mode
`$` is still CRLF-aware in the engine (two gated expectations
pin it), unicode word set is the byte>=128 subset.
## Step 11 slice D status (CI green 50987406575, commit 85e6edb)
Streaming residue wired in `src/main.prr`: `-o` (line mode and
`-U -F` segment form), `--passthru`, `--stop-on-nonmatch`,
multi-pattern `-e`/`-f` (combined regex, line mode), and
UTF-16/BOM decode streaming (`stream_dec_*`: explicit
utf-16le/be, auto BOM, UTF-8 BOM strip, surrogate/odd-byte
carry, decoded coordinates) for files >=16MiB, chunk-bounded
as docs/streaming-mainpath.md §Memory. Still fallback
(whole-file mmap, output preserved): regex/PCRE2 multiline
(unbounded span, no incremental engine signal — bounded
window would silently diverge), multi-pattern `-U`,
`--null-data`, `--max-bytes`. Gate:
scripts/verify_streaming_step11.sh (21 cases), wired in CI
as the Step 11 gate.
CI green on the exact commit above (streaming 50/50 +
step11 21/21).

## Step 12 status (CI green 51026813256, commit 1777d19)
CRLF semantics reach the engine: `--crlf` (G648) compiles via
`rx_compile4(..., crlf)`, `(?R)`/`(?-R)` inline with scoped
`(?R:...)` restore, plain `$` only before LF/EOF and `^` only
after LF, crlf `$` before CR or lone LF and `^` after LF or
lone CR, dot excludes CR only in crlf mode (dotall still
matches both). `-o` terminator is CRLF under `--crlf`;
multiline `-o` segments strip the internal trailing CR.
`-U -F -w`/`-x` are validated (empty pattern never matches,
overlap reject advances by one). Unicode word neighbours use
the `unicode_word2` subset table copied into `rx_engine`
(`rx_word_cp`, with 1523-1524 and 12443-12444 removed) plus
strict UTF-8 decode: `-w` fails on an invalid neighbour,
`\b`/`\B` coerce it to non-word, POSIX
word/alpha/alnum/print/graph are ASCII-only, and `\w`/`\W`
consume whole codepoints (op25 + cached dynamic CHAR chains;
explicit non-ASCII class items beside `\w` stay a subset).
PCRE2 gets UTF+UCP whenever unicode mode is on (plus
MATCH_INVALID_UTF), MULTILINE under `-U`, and `(*CRLF)` under
`--crlf`; PCRE2 `-U` buffered search now runs (it previously
found nothing). Bounded `-U` regex/PCRE2 streams exact
(bound B in G1744, horizon window); unbounded, lookaround
and backreference patterns fall back to mmap with identical
output. Gate: scripts/verify_step12.sh (64 cases). SIMD
still blocked: released Pirbaba 0.12.0, 0.13 unreleased.
Version 0.12.0 binary + library.

## Step 13 status (CI green 51030002142, commit d7803a2)
Word table expanded by ~380 ranges (Unicode 15.0
L+M+Nd+Pc+Nl + circled Other_Alphabetic; SMP historic
scripts and post-15.0 additions still non-word, honest
subset). `\d`/`\D`/`\s`/`\S` are unicode Nd/White_Space in
the builtin engine (op25 bits 8/16/32/64, class algebra,
invalid byte never matches a complement); `--no-unicode`
and `(?-u)` keep byte mode, `(?-u:...)` now scoped-restore.
POSIX classes stay ASCII-only (rg default). PCRE2 uses
`(*ANYCRLF)` under `--crlf` and MULTILINE unconditionally
(rg builder semantics), `(*LF)` pinned otherwise; the
final lone-CR `$` divergence is fixed. Builtin unbounded
`-U` patterns stream exact via decidable-frontier
(dead/final/live anchored attempts, SAFE = avail-4);
memory O(live candidate + longest line), not bounded;
PCRE2 unbounded/lookaround/backreference stays mmap
fallback with identical output. SIMD still blocked:
released Pirbaba 0.12.0, 0.13 unreleased (R32).
Version 0.13.0 binary + library.

## Step 14 status (CI green 51039513591, commit b3a1fbb)
SMP word table completed for Unicode 15.0 Word property
(300 added ranges: Linear B, cuneiform, hieroglyphs,
Anatolian, Aramaic family, Indic SMP, CJK Ext-I/J,
variation selectors; post-15.0 still non-word). Builtin
unbounded `-U` frontier is incremental: live Pike clist,
position and last-match persist across refills, so each
candidate byte steps once instead of rescanning per chunk.
PCRE2 unbounded `-U` streams via PARTIAL_HARD frontier
(PARTIAL_SOFT check for an earlier complete match,
geometric refill so partial rescans are O(candidate)
total, UTF holdback at chunk split); lookahead and
backreference included. Lookbehind, \G, \K and verb/
callout patterns stay on mmap fallback (identical
output) -- partial matching is not exact for them.
PCRE2 match limit raised to 2^30 via match context
(default 10M rejected 17MiB span matches). Limits: lookbehind/\G/\K/verb patterns mmap
fallback; builtin dead-start rescan at EOF can still
be quadratic for a+b on a^L (anchored resume only). SIMD still blocked: released Pirbaba 0.12.0,
0.13 unreleased (R32). Version 0.14.0 binary + library.
Gates: verify_step14 19/19, step13 34/34, step12
64/64, cases 60/60, PRLIB consumer OK, Python zero.

## Step 15 status (pending CI)
Re-pin to released Pirbaba 0.13.0 exact (CI asserts the
version). SIMD memchr wired (R32): memchr_find,
litfast candidate scan, swar newline/bait use
simd_memchr at len>=16 with SWAR fallback below.
Workaround removal under CI proof: R33 Bangla package
wrappers restored in src/lib.prr with prebuilt consumer
asserts; R34 compact SMP table string replaced by the
701-branch rx_in if-chain; R31 compact entry kept (only
Bangla surface added); R30 exact SWAR mask kept in the
fallback path. Version 0.15.0 binary + library.
Step 15 final: CI green 51048724823 commit cb700b8,
Pirbaba 0.13.0 exact asserted. SIMD memchr wired;
R33 Bangla prebuilt consumer and R34 701-branch
parallel gates green. Bench 3.75/4.19/3.24/2.60x
slower, -j1 large 5.41x; mixed vs Step 14.

## 0.13.1 re-pin (pending CI)
CI pins released Pirbaba 0.13.1 exact (SY1/C8/R34 fixes,
fresh-install gate passed, NOT 1.0). Version 0.15.1 binary +
library. R30/R31 removal probe report-only in CI
(scripts/probe_r30_r31.sh): classic SWAR mask/multiply wrap
and full-facade sibling-import prebuilt publish. Bench and
probe verdicts land here after the CI run; no claim before.
0.13.1 re-pin final: CI green 51079287244 commit aea18a7,
Pirbaba 0.13.1 exact asserted, all gates green, PRLIB
CONSUMER OK, Python zero. Bench 3.83/4.25/3.15/2.42x
slower, -j1 large 5.38x; Step 15 (0.13.0) was
3.75/4.19/3.24/2.60x, -j1 5.41x -- mixed/flat, no blanket
SIMD claim. PROBE R30 PASS (classic mask + multiply wrap,
exit 42); PROBE R31 PASS (full-facade sibling-import
prebuilt published). Actual workaround removal is Step 16.

## Step 16 status (pending CI)
BMP word table close: 7 ranges / 662 cps added
(U+18B0-18F5, U+2E2F, Arabic Presentation Forms-A
FB50-FBB1/FBD3-FD3D/FD50-FD8F/FD92-FDC7/FDF0-FDFB);
BMP now exact Unicode 15.0 Word (50,802/50,802, analysis
vs Perl 5.38 Unicode 15.0.0, 0 over-included). R30 removal:
classic SWAR mask in literal_fast first-lane scan, multiply
count trick in swar count (0.13.1 wrap probe PASS). R31
removal: package entry src/lib.prr is the full facade
(ripgrep_lib + siblings staged), rg_literal_contains/
literal_ache/Bangla added to facade 1:1:1, consumer asserts
regex/lines from prebuilt. Tagged multi-start Pike frontier
replaces anchored-attempt frontier (a+b on a^L linear).
SIMD threshold 16 -> 64 (bench line ~55B, per-line builtin
overhead profile). Version 0.16.0 binary + library.
Step 16 fix1: verify_step16 expectation bhul (U+FDD0 typed
for U+FDF0, -o filename prefix, leftmost-first 3 matches);
SIMD threshold 64 bench 4.14/4.33/3.79/2.92x, -j1 6.21x
vs threshold-16 re-pin 3.83/4.25/3.15/2.42x, -j1 5.38x --
tune rejected by measurement, threshold back to 16.
Step 16 final: CI green 51083625171 commit a93a321
(code 656193a red only verify_step16 expectations),
Pirbaba 0.13.1 exact, verify_step16 6/6, PRLIB CONSUMER
OK (full-facade prebuilt, regex/lines asserts), Python
zero. Bench 3.62/3.92/3.07/2.69x slower, -j1 5.14x;
re-pin 3.83/4.25/3.15/2.42x, -j1 5.38x -- mixed, no
blanket claim. Limits: word table post-15.0 non-word,
PCRE2 lookbehind/\G/\K/verb mmap fallback, SIMD
threshold 16 (64 rejected by bench).

## Step 17 status (pending CI)
SIMD hybrid hit-distance dispatch (32B SWAR prefix +
SIMD remainder, len>=48 gate so remainder stays in the
proven >=16 builtin contract), memchr microbench A/B +
startup profile in CI report-only, worker setup_clone
(prog clone instead of per-worker regex recompile, PCRE2
code shared with per-worker match_data), cpu_count
popcount. Tentative-match Pike queue: successive matches
recorded per start tag in run-length queue, per-tag cut,
dedup-drop taint check with fresh rescan, state persists
across match return and refill; a+b|a successive on a^L
linear instead of quadratic rescan. Queue/drop run cap
overflow falls back to old Pike cut + successive rescan
(correct, quadratic possible). Version 0.17.0 binary +
library. Bench/gate numbers land after CI.
Fix2: memchr_find/swar hybrid rejected by bench (upore
BENCH.md), litfast hybrid baki microbench-e. Shadow-flag
taint interval (flagged thread cut hole (owner,pos]
taint, ..|a+de|a sothik ade), max-end ring shortcut,
caller le_cache, AST alloc shrink.
Limit: a+b|aa|a boro corpus-e ekhono slow (8.64M match
timeout 120-te sesh hoy ni), per-match overhead/taint
rescan baki. a+b|a linear gate pass.
Step 17 final CI green 51116773663 commit 41e1f5d,
version 0.17.0, verify_step17 11/11, PRLIB OK, Python
zero. Hybrid rejected sob site (microbench upore),
SIMD-whole thake. Startup: setup_clone + AST shrink +
popcount. Tentative Pike queue + shadow promotion +
taint interval; a+b|a linear, ^aa|a*de|ad|a sothik,
aa tail sothik. Limit: a+b|aa|a boro corpus slow,
queue/drop overflow old-mode rescan, PCRE2 lookbehind
fallback, post-15 word non-word.

## Step 18 status (pending CI)
Match-kind taint interval exempt (entry end shadow end
perole), batch drain cap 4096 empty-match-e thamay,
auto workers min(cpu,count/4,bytes/4MiB), AST 128 theke
lazy-grow ceiling ek-i, prog shrink dyn reserve shudhu
op25-e. Version 0.18.0.
Step 18 final CI green 51133953269 commit 262bc44,
version 0.18.0, verify_step18 11/11 (aa 270k line
8640000 timeout 60 pass), step17 11/11, PRLIB OK,
Python zero. Match-kind taint exemption interval +
drop duitotei, batch drain, linked queue, bytes-aware
auto, AST lazy-grow, prog shrink. Limit: queue/drop
overflow old-mode rescan, PCRE2 lookbehind fallback,
post-15 word non-word, rg theke ekhono slower.

## Step 19 status (pending CI)
Spawn setup serial clone parallelize: template snapshot
ekbar, worker nijer G clone + setup_clone nije kore,
spawn boraddo-r sathe sathei. Capture merge: boro capture
(>=32768) copy na kore buffer adopt, out_char capture-eo
fast path (proti char boraddo nai). Dyn reserve
32768 -> 24576. Version 0.19.0. Gate/bench CI-r pore.
Dyn chain generic continuation class (key op25+clen,
proti op25 max 6 state, shrink cap exact 6*op25_count
ceiling 24576); distinct codepoint-e state khay na.
Step 19 final CI green 51138881064 commit 72a9aad,
version 0.19.0, verify_step19 16/16, step18 11/11,
step17 11/11, PRLIB OK, Python zero. Worker self
clone+setup parallel (template snapshot), capture adopt
zero-copy, out_char capture fast path, dyn generic
continuation chain + exact shrink. Limit: PCRE2 active
hole sequential (R35 concurrent exec segfault, creator
chat-e pathano), bench ratio Step 18-er cheye kharap
(variance), queue/drop overflow old-mode rescan,
post-15 word non-word, rg theke ekhono slower.

## Step 20 status (pending CI)
Speed depth: rarest-byte anchor litfast-e (strictly biral
holei, nahole Horspool), literal-only pattern-e VM skip
(^?+pre, eff==0, -w/-x off), PCRE2 eff==0 candidate
prefilter + line prefilter (exec sequential-i, R35),
plain-print fast path (bishesh mode hole purono poth).
Version 0.20.0. Gate/bench CI-r pore.
Step 20 final CI green 51221912407 commit 4c26d05,
version 0.20.0, verify_step20 32/32, step19 16/16,
PRLIB OK, Python zero. Rarest-byte anchor, literal VM
skip, PCRE2 candidate+line prefilter (argument-escape-e
pre bondho; exec sequential, R35), plain-print fast path,
symmetric -j1 bench + profile_large. Limit: anchor static
frequency (corpus bhul hole goti, fol na), PCRE2 icase
candidate na, queue/drop overflow old-mode rescan,
post-15 word non-word, rg theke ekhono slower.

## Step 21 status (pending CI)
Scan depth: two-byte pair check candidate-e (pair SWAR
scan try, CI 51223769687 bench-e rejected -j1 121 vs 29ms),
candidate line-start SWAR reverse scan (memchr_rfind),
per-file open+fstat (max-filesize na thakle; path lookup
ekbar, scratch per-G clone-reset). R35: 0.13.1-i latest,
fix release nai, PCRE2 sequential-i. Version 0.21.0.
Gate/bench CI-r pore.
Step 21 final CI green 51224689484 commit a43cf67
(fix1; c90085a run 51223769687 red pair-scan bench +
amar missing expectation), version 0.21.0,
verify_step21 15/15, step20 32/32, PRLIB OK, Python
zero. Pair check candidate-e, SWAR back-scan, open+fstat
per-file (profile_many prg -j1 15ms = rg -j1 15ms, auto
17 vs rg 12). Limit: pair SWAR scan rejected, R35
sequential PCRE2 (0.13.1-i latest), anchor static,
queue/drop overflow rescan, post-15 word, rg slower.

## Step 22 status (pending CI)
Walk depth: ignore presence mask listing theke (parent probe
thake), paths_push adopt + entry +32 cached size (sort/max/
explicit stat theke, auto loop raw stat + cache), pair-scan
early-skip rarity gate retry, first-set SIMD hang-e revert.
R35 sequential-i (fix release nai). Version 0.22.0.
Gate/bench CI-r pore.
Step 22 final CI green 51249991735 commit 6cd5d59,
version 0.22.0, verify_step22 18/18, step21 15/15,
candidate 47/47, PRLIB OK, Python zero. Ignore mask
listing theke, paths adopt, entry +32 size cache + raw
auto stat, pair-scan density-probe gate (needle corpus-e
switch hoy na). Limit: first-set SIMD hang-e revert
(SWAR-i, creator chat-e problem), first_set profile
2514ms alternation fank, R35 sequential PCRE2, anchor
static, queue/drop overflow rescan, post-15 word,
rg theke ekhono slower.

## Step 23 status (pending CI)
Alternation depth: pure-literal branch table (anchor/wrapper
shoho, icase/complex branch-e bondho), candidate next-hit
cache, line/span/whole-file alt gate, span first-set skip,
SWAR 32B unroll count<=8. R35/R36 blocked-i. Version 0.23.0.
Gate/bench CI-r pore.
Step 23 final CI green 51258868755 commit f282ec2,
version 0.23.0, verify_step23 39/39, step22 18/18,
candidate 47/47, PRLIB OK, Python zero. Alt pure-literal
branch table + next-hit cache + alt_exact VM/span skip,
span first-set skip, SWAR 32B unroll. Limit: complex/icase
fold-special branch-e alt bondho, count-matches/-o alt
per-occurrence khoroch ekhono boro (627/758ms bhalo run-e),
R35/R36 blocked, anchor static, post-15 word, rg slower.

## Step 24 status (pending CI)
Alt count/span depth: branch-hit min span, candidate
alt_hits cache theke count (cm+stats dedup), complex/icase
branch required-literal run gate (alt_exact bondho, VM
jachai). R35/R36 blocked-i. Version 0.24.0.
Gate/bench CI-r pore.
Step 24 final CI green 51262205077 commit 33201cc,
version 0.24.0, verify_step24 24/24, step23 39/39,
PRLIB OK, Python zero. Alt branch-hit span + candidate
count cache dedup + complex branch required-run gate +
plain -o print. Limit: span output-write bound (737-805ms),
complex branch VM per-line (2268-3455ms), R35/R36 blocked,
anchor static, post-15 word, rg slower.

## Step 25 status (pending CI)
Complex VM depth: branch required-run prefix eligibility
(G1776), candidate hit theke anchored verify (cand_prefix 3),
line/span anchored search + purono fallback. Span batching:
plain -o prefix cache (G1784, worker reset) + out_span25 ek
reserve. R35/R36 blocked-i. Version 0.25.0. Gate/bench CI-r pore.
Step 25 final CI green 51265600160 commit bcc91da,
version 0.25.0, verify_step25 26/26, step24 24/24,
PRLIB OK, Python zero. Complex branch-anchored verify
(prefix-run eligibility, hit theke VM, fallback purono),
span prefix cache + ek-reserve batching. Limit: span
output-bound (788ms flat), complex count/span per-occurrence
rescan (1592/1699ms), non-prefix complex fallback-i,
R35/R36 blocked, anchor static, post-15 word, rg slower.

## Step 26 status (pending CI)
Per-branch kind pure zero-VM (entry+24 packed kind/exact/
interval), prefix-interval anchored non-prefix (frontier,
width<=32), complex occurrence hit cache (G1800, worker
reset). R35/R36 blocked-i. Version 0.26.0. Gate/bench CI-r pore.
Step 26 final CI green 51270788344 commit 92b840f,
version 0.26.0, verify_step26 41/41, step25 26/26,
PRLIB OK, Python zero. Per-branch kind pure zero-VM +
suffix-optional proof, prefix-interval frontier anchored
(width<=32), occurrence hit cache. Limit: interval profile
[a-z]{0,3}dog|cat|bird|fish 13613ms fank (root Step 27),
unbounded/width>32 fallback, R35/R36 blocked, rg slower.

## Step 27 status (pending CI)
Class-prefix interval root fix (class_end save), run-choice
scoring (interval/proof/rarity/len), anchored definitive
(G1776 hole fallback scan nai, kind-0 hole purono fallback),
span-list verify-seed skip. R35/R36 blocked-i. Version
0.27.0. Gate/bench CI-r pore.
Step 27 final CI green 51280197832 commit 3776d25,
version 0.27.0, verify_step27 31/31, step26 41/41,
step25 26/26, PRLIB OK, Python zero. Class-skip root fix
(required+interval class_end), run-choice scoring,
anchored definitive + span seed skip, occurrence cache
buffer epoch (ABA stale hit fix). Limit: interval
span/cm 2796/2695ms VM frontier, runchoice_the 1694ms,
single-pattern run choice lomba-i, kind-0 fallback,
R35/R36 blocked, rg theke ekhono slower headline-e.

## Step 28 status (pending CI)
Zero-VM prefix descriptor (bounded ASCII atom<=6 hi<=32 +
run seshe, greedy/lazy DP), runchoice_the VM skip,
single-pattern alt table count 1 (run-choice scoring),
span prefix/plain cache + 1MiB out buffer. Neg-class/
group/dot/unicode/icase/-w/-x fallback anchored VM-i.
R35/R36 blocked-i. Version 0.28.0. Gate/bench CI-r pore.
Step 28 final CI green 51299714195 commit 33b2067,
version 0.28.0, verify_step28 52/52, step27 31/31,
step26 41/41, Python zero. Zero-VM prefix descriptor,
runchoice_the VM skip, single-pattern alt table,
span prefix/plain cache. Fix2: gate expectation
rg-correct (greedy dogdog ek match, [a-z]+dog khali
dog na), unicode fixture octal escape (dash printf
\xHH bojhe na). Limit: interval line/count desc scan
Step 27 anchored theke beshi, span/cm output-bound,
neg-class/group/dot/unicode/icase/-w/-x fallback,
R35/R36 blocked, rg theke ekhono slower headline-e.
