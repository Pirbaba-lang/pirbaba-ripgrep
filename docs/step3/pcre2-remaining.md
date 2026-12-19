# Step 3 slice 90 — `-P`/PCRE2 probe plan and the remaining surface

> **Status: plan and parity record, not a working claim.** Every feature in
> this document is `missing` in pirbaba-ripgrep today (`docs/PARITY.md`,
> "Other ripgrep surface"; `docs/ROADMAP.md` puts PCRE2-ish extras,
> `--pre`, `-z`, config file, completions and man page in Step 5, chosen
> at Gate 4). This slice does not move them into Step 3 scope; it records
> (a) how `-P` must behave honestly while PCRE2 is unavailable, (b) the
> probe that would decide whether real PCRE2 is reachable from Pirbaba at
> all, and (c) the exact upstream semantics of `--pre`, `-z`,
> `--encoding`, `--stats`, the config file, and completions/man, so a
> later step implements against a spec instead of rediscovering it.
>
> Upstream behaviour was probed against the installed oracle
> `ripgrep 14.1.0` (`features:-simd-accel,+pcre2`,
> `PCRE2 10.42 is available (JIT is available)`) on 2026-12-20 and
> cross-checked with `rg --help`. Nothing here is verified for this
> clone until differential tests pass in CI on the exact commit.

## 0. Summary table

| Feature | Upstream `rg` | pirbaba-ripgrep today | Blocker class |
|---|---|---|---|
| `-P`/`--pcre2`, `--engine=pcre2\|auto`, `--no-pcre2` | Optional build feature; lookaround, backrefs, lazy quantifiers | `missing` — unknown flag, generic usage error, exit 2 | No FFI/linking route proven to libpcre2; own engine is Thompson NFA (no backtracking) |
| `--pcre2-version` | Prints version + JIT, exit 0; error + exit 1 if not compiled in | `missing` — unknown flag, exit 2 | Same; but the *unavailable* answer can be implemented without PCRE2 (§1.2) |
| `--pre CMD`, `--pre-glob`, `--no-pre` | Spawn `CMD PATH` per file, search its stdout | `missing` | No process-spawn/pipe API used in this repo; Pirbaba gap to log |
| `-z`/`--search-zip`, `--no-search-zip` | Decompress gzip/bzip2/xz/LZ4/LZMA/Brotli/Zstd via external binaries | `missing` | Same spawn gap, plus extension table + error plumbing |
| `-E`/`--encoding`, `--no-encoding` | `auto` (BOM sniff), `none`, or any WHATWG label; transcode to UTF-8 | `missing` — raw bytes only, no BOM handling | Transcoder tables (UTF-16 at minimum); interacts with binary detection and offsets |
| `--stats`, `--no-stats` | Aggregate block on stdout after results; implied by `--json` | `missing` | Cheap: counters + a clock. No platform blocker known |
| Config file `RIPGREP_CONFIG_PATH`, `--no-config` | One flag per line, prepended to argv | `missing` — env var ignored entirely | Needs env access (`environ`/`getenv`) from Pirbaba; unproven in this repo |
| `--generate man\|complete-*` | roff man page; bash/zsh/fish/PowerShell completions, exit 0 | `missing`; `--help` is a short hand-written summary | Content must track the real flag set; generation vs checked-in files decision |

"Unknown flag, exit 2" is the current behaviour for all of the above:
`src/main.prr` `parse_args` recognises a fixed long-flag list and a fixed
short-flag bit table (`-P`, `-z`, `-E` have no bit), and anything else
returns the usage error. That is safe — nothing silently approximates —
but it is not yet *honest* in the upstream sense: the message does not
say *which* feature is unavailable or why. §1.2 fixes that for `-P`
without needing PCRE2; the same pattern applies to the rest (§7).

## 1. `-P` / PCRE2

### 1.1 What upstream does

- `-P`/`--pcre2` swaps the default Rust `regex` engine for PCRE2 for
  **all** patterns. It is exactly `--engine=pcre2`; `--engine` accepts
  `default`, `pcre2`, `auto` (auto = try default, fall back to PCRE2
  when the pattern needs it), and `-P`/`--engine`/`--auto-hybrid-regex`
  override each other, last wins. `--no-pcre2` disables it again.
  An unrecognised engine is a parse error, exit 2
  (`rg: error parsing flag --engine: unrecognized regex engine 'bogus'`).
- What it buys: lookahead/lookbehind (`foo(?=123)`, `(?<=foo)123`),
  backreferences (`(foo)\1`), lazy/possessive quantifiers, atomic
  groups, conditionals, `\K`, PCRE2 named groups, etc. — the full PCRE2
  syntax, with PCRE2 (leftmost-first, backtracking) match semantics,
  including for `-o` spans and `-r` capture expansion.
- `-F` still wins over the engine choice: `rg -P -F 'foo(?=123)'`
  searches the literal text and does not match `foo123` (probed).
- Case flags (`-i`/`-S`/`-s`), `-w`/`-x`, `-U`/`--multiline` are handed
  to PCRE2 as compile options; equivalence with the default engine is
  PCRE2's, not bit-identical (e.g. Unicode tables differ).
- Known upstream wart, named in `--help`: a `\n` in a PCRE2 pattern
  without `-U` silently matches nothing instead of erroring like the
  default engine. Parity means reproducing or explicitly diverging.
- PCRE2 is an **optional build feature** upstream. A build without it
  prints an error and exits when `-P`/`--engine=pcre2` is used, and
  `--pcre2-version` prints an error and exits **1** (the one special
  mode that does not exit 0/2 — see `docs/step2-analysis/rg-exit.md`).
  That unavailable-build behaviour is the model for §1.2.

### 1.2 Honest unavailable handling (implementable now, no PCRE2 needed)

Until the probe in §1.3 proves a real route, `-P` must be *recognised
and refused specifically*, never silently approximated by the subset
NFA and never fallen back to the default engine. Roadmap rule: "never
a `-P/--pcre2` flag that silently approximates."

Required behaviour:

1. Recognise `-P`, `--pcre2`, `--no-pcre2`, `--engine=...` /
   `--engine ...`, `--pcre2-version` in the parser (including inside a
   short-flag bundle, e.g. `-Pn`), so they stop being "unknown flag".
2. If the final engine selection is PCRE2 (last of `-P`/`--engine`/
   `--no-pcre2` wins, matching upstream override order), print to
   **stderr** and exit **2** before searching anything, e.g.:

   ```
   pirbaba-ripgrep: PCRE2 is not available in this build (no -P/--pcre2 support yet); see docs/PARITY.md
   ```

   No partial search, no results on stdout, no fallback. This holds
   even if the pattern would also parse in the subset engine —
   `rg -P foo` semantics are PCRE2 semantics; answering with NFA
   leftmost-longest spans would be a silent divergence.
3. `--engine=auto`: upstream would use the default engine when the
   pattern allows and PCRE2 otherwise. Honest subset: either refuse
   `auto` the same way, or accept it **only** when the pattern compiles
   in the subset engine and refuse (exit 2, same message) when it
   needs PCRE2 features. The second is closer to upstream but must be
   tested to prove the "needs PCRE2" detection never misclassifies a
   pattern the subset engine would match differently. Default
   recommendation: refuse `auto` too until that test exists; revisit
   at the gate. `--engine=default` and `--no-pcre2` are accepted as
   no-ops (they select what we already do), `--engine=bogus` is a
   parse error exit 2 naming the bad value.
4. `--pcre2-version`: mirror upstream's no-PCRE2 build — error message
   on stderr stating PCRE2 is not available, exit **1**. Not exit 0
   with a fake version, not exit 2 unknown-flag. (If/when PCRE2 lands,
   it prints the real linked version and JIT availability, exit 0.)
5. `--help` lists `-P` as unavailable rather than omitting it, so the
   refusal is discoverable; `docs/CLI.md`/`docs/PARITY.md` updated in
   the same change.
6. Differential cases (CI, vs oracle behaviour *for a no-PCRE2 build*,
   which the installed oracle is not — assert our specified strings/
   codes directly): `-P foo file`, `-Pn`, `--pcre2`, `--engine=pcre2`,
   `--engine=auto` (per decision 3), `--engine=default` (searches),
   `-P --no-pcre2` (searches), `--no-pcre2 -P` (refuses),
   `--pcre2-version` (exit 1), `-P` with missing pattern / bad path
   (refusal vs usage-error precedence pinned), `-P -- --help` (pattern
   is `--help`, still refuses: engine selection precedes pattern use).

### 1.3 Probe plan: can Pirbaba reach real PCRE2?

Three routes, in descending fidelity. The probe answers feasibility
only; choosing a route is a gate decision for the user, because each
changes what this program *is* (single static binary vs dynamically
linked vs own engine).

**Route A — link libpcre2 via Pirbaba FFI.**
Pirbaba has `extern "C"` + header generation (v0.10.1 era, per
`docs/PIRBABA_PROBLEMS.md` context and the Pirbaba chronicle), but this
repo has never linked a C library: the binary is produced by Pirbaba's
own assembler/ELF writer with no `as`/`ld`/`cc` in the loop. Unknowns
to probe, each as a minimal Pirbaba program built and run **in CI**:

1. Can a Pirbaba program declare and call `pcre2_compile_8` /
   `pcre2_match_8` / `pcre2_code_free_8` (the 8-bit API) at all —
   i.e. does the linker emit `DT_NEEDED` for `libpcre2-8.so.0`, PLT
   relocations, and a working dynamic entry, or is FFI limited to
   statically linked `.prlib`/object code?
2. ABI details: PCRE2's opaque structs (`pcre2_code`,
   `pcre2_match_data`, compile/match contexts) are pointer-only from
   the caller side, which suits raw `songkhya` handles; but
   `pcre2_match_data_create_from_pattern`, ovector access
   (`pcre2_get_ovector_pointer`), error message buffers
   (`pcre2_get_error_message`), and option bitflags (PCRE2_UTF,
   PCRE2_UCP, PCRE2_CASELESS, PCRE2_MULTILINE, PCRE2_DOTALL,
   PCRE2_MATCH_INVALID_UTF, …) need exact constants — obtainable from
   `pcre2.h` in CI, not from memory.
3. If dynamic linking is impossible: `dlopen`/`dlsym` route — needs
   libc linkage for those two symbols at least, function-pointer calls
   through raw addresses, and graceful absence handling when
   `libpcre2-8.so.0` is not installed (which then *is* the §1.2
   unavailable path, at runtime). Also probe: does Pirbaba code run
   with a libc-linked startup at all, or is it freestanding syscall-only
   (this repo's `getdents64`/`write` raw-syscall style suggests the
   latter — a libc dependency would be an architecture change).
4. Static linking of a prebuilt `libpcre2-8.a`: needs Pirbaba's own
   ET_REL linker to absorb a large C archive (relocations, TLS,
   `__errno_location`, malloc/free from libc) — almost certainly out
   of reach; probe only if A1–A3 fail and record the verdict.
5. Distribution/licence: PCRE2 is BSD-3-Clause with an exception;
   linking it makes the shipped binary's licence story depend on
   dynamic-vs-static. This repo has **no licence chosen yet**
   (README) — owner decision, flagged, not assumed.
6. CI cost: `libpcre2-dev` install step, version pinning (oracle is
   10.42; CI runner's version will differ — differential tests must
   tolerate version-string differences and any syntax deltas), JIT
   availability variance (`pcre2_jit_compile` may be absent; upstream
   works without JIT, slower).

Probe success criterion: a CI-run Pirbaba program that compiles
`foo(?=123)` and `(a+)\1` via libpcre2, matches against a buffer,
reads ovector spans, frees everything, and prints the PCRE2 version —
plus the same program failing cleanly (named error, no crash) when the
library is absent, if the dlopen route is the one that works.

**Route B — own backtracking engine in Pirbaba ("PCRE-ish").**
Extend/replace the Thompson NFA with a backtracking matcher supporting
lookaround + backrefs. Honest limits: exponential worst cases (PCRE2
has match limits; a naive backtracker is a ReDoS footgun), capture
semantics, Unicode tables, and the full PCRE2 syntax are each large;
it would **not** be PCRE2 and must not be sold as `-P` parity — at most
a documented subset under the same flag with divergences named, which
the roadmap's "never silently approximates" rule makes a hard sell.
Estimate only after Route A verdict; do not start B to avoid probing A.

**Route C — stay unavailable.** Keep §1.2 permanently, document `-P`
as a known missing feature (as upstream no-PCRE2 builds do), and spend
the effort on default-engine depth instead. Legitimate end state;
the parity matrix already frames it that way.

Whichever route: log the platform findings in
`docs/PIRBABA_PROBLEMS.md` (next R-number) with agent-count
recommendation per `docs/PROBLEMS_PROTOCOL.md` — FFI/linking is a
Pirbaba-creator-chat item, not something to hack around silently here.

### 1.4 If PCRE2 lands: semantics checklist

- Compile options mapping: `-i`→CASELESS (+UCP for Unicode folding),
  `-S` resolved before compile, `-w`/`-x` wrapping, `-U`→MULTILINE +
  DOTALL only with `--multiline-dotall`, `--crlf`→newline convention,
  `-F` bypasses engine entirely.
- UTF mode: upstream enables PCRE2_UTF/UCP unless `--no-unicode`;
  invalid UTF-8 in subject needs MATCH_INVALID_UTF handling consistent
  with `docs/step2/robust-utf8.md` (currently raw bytes).
- Match limits / JIT: set explicit match/depth limits so pathological
  patterns error instead of hanging; error → exit 2 with PCRE2's
  message, pinned by tests.
- `-o`/`-r`/context/`--json` spans come from the ovector;
  non-participating groups are `PCRE2_UNSET` (see
  `docs/step3/replace-json.md` §1.1 rule 3).
- Differential corpus vs oracle `-P`: lookahead/behind (fixed and
  variable length), backrefs, named groups both syntaxes, lazy/
  possessive/atomic, `\K`, conditionals, recursion `(?R)` (error or
  support — pin it), empty matches, CRLF subjects, invalid UTF-8,
  catastrophic pattern timing guard.

## 2. `--pre` preprocessor

Upstream semantics (probed + `--help`):

- `--pre CMD`: for every file searched, spawn `CMD PATH` (CMD is a
  program path or PATH lookup, **not** a shell string — no shell
  splitting/quoting), with the file also connected to the child's
  stdin; search the child's stdout instead of the file contents.
  Reported path/line numbers refer to the preprocessed stream.
- `--pre-glob GLOB` (repeatable, `!` excludes, gitignore glob rules):
  only matching files go through CMD; others are searched raw.
  No effect without `--pre`.
- Empty `--pre ''` or `--no-pre` disables. Last of `--pre`/`-z` wins:
  probed `--pre cat -z` searches the gzip decompressed, `-z --pre cat`
  searches `cat`'s output (raw compressed bytes, no match).
- Not run for stdin. Run unconditionally per file otherwise —
  upstream warns about the per-file spawn cost.
- Failure: unspawnable CMD is a per-file error on stderr
  (`rg: /tmp/p.txt: preprocessor command could not start: '"/nonexistent-prog" "/tmp/p.txt"': No such file or directory (os error 2)`)
  and exit 2, other files still searched. Child exiting non-zero /
  writing to stderr: upstream surfaces it; exact framing to pin by
  differential test when implemented (compare `-z` corrupt-file
  framing in §3).

Blocker here: this repo spawns no processes. Needs fork/execve (or
posix_spawn), pipe, dup2, waitpid — via Pirbaba std if it grows them,
else raw syscalls in `onirapod` like `getdents64`. That is a Pirbaba
problem to log (process API), with the security note that `--pre` is
arbitrary command execution **by the user's own flag** — same trust as
upstream; the risk to avoid is a config file (§6) smuggling `--pre`
into a search the user didn't type, which is upstream's accepted
behaviour too but worth naming in our docs when both land.
Streaming: child output must be consumed incrementally or bounded —
whole-output buffering reintroduces the huge-file problem
(`docs/step2/robust-huge.md`); broken-pipe/child-killed handling
interacts with R11 (no SIGPIPE API).

Until then: recognise `--pre`/`--pre-glob`/`--no-pre` and refuse
specifically (exit 2, "preprocessor not supported yet") rather than
unknown-flag — a user scripting `--pre pdftotext` deserves to know the
search did not happen, which unknown-flag already guarantees, but the
named message prevents "maybe it searched raw" doubt. Same for §3–§6.

## 3. `-z` / `--search-zip`

- Detection is by **file extension**, not magic bytes (probed: gzip
  content renamed `.txt` is not decompressed; plain text named `.gz`
  is handed to gzip and errors). Supported: gzip, bzip2, xz, LZ4,
  LZMA, Brotli, Zstd — each by spawning the external decompression
  binary from PATH (`gzip -d -c`-style), i.e. `-z` is a built-in
  `--pre` table. Archives are not walked as trees; one stream per file.
- Missing decompressor binary: silently no error by default upstream
  (visible with `--debug`) — the file is effectively not searched.
  Divergence candidate: we may prefer a named error; decide at gate,
  pin either way.
- Corrupt compressed file: error on stderr with the child's stderr
  framed between dashed lines (probed), exit 2, other files continue.
- `--no-search-zip` disables; last of `-z`/`--pre` wins (§2).
  Plain files under `-z` are searched normally (probed).
- Binary detection applies to the *decompressed* stream.

Blocker: identical spawn/pipe gap as `--pre`; implement `--pre`
machinery first, `-z` is then an extension→command table plus tests
(each format: fixture compressed in CI, corrupt fixture, missing-binary
PATH manipulation, `.tgz`/`.tar.gz` double-extension handling pinned
against oracle).

## 4. `--encoding` / `-E`

- Values: `auto` (default: BOM sniffing only — UTF-8 BOM stripped,
  UTF-16 LE/BE BOM triggers transcoding; no other detection),
  `none` (raw bytes, BOM kept — probed: UTF-8 BOM printed back),
  or any WHATWG encoding label (`utf-16le`, `shift_jis`, `latin1`
  aliases, …) applied to **all** files. `--no-encoding` reverts to
  `auto`. Unknown label is a parse error exit 2
  (`rg: error parsing flag --encoding: grep config error: unknown encoding: bogus-xyz`).
- Transcoded output is UTF-8 (probed: UTF-16LE file searched with
  `--encoding utf-16le` prints UTF-8 line; without it, no match).
  Byte offsets/`-b`, `--json` offsets, and `-o` spans then refer to
  the transcoded stream upstream — pin before implementing.
- This clone today: raw bytes everywhere, no BOM sniffing
  (`docs/step2/robust-utf8.md` §6) — i.e. current behaviour ≈
  `--encoding none` for UTF-8 BOM files, and UTF-16 files are
  binary-skipped in recursion (NUL bytes) / unmatchable explicitly.
  That divergence exists **without** the flag, so BOM handling is the
  first slice even before `-E`: strip UTF-8 BOM, transcode UTF-16
  BOM'd files, or explicitly document divergence.
- Full WHATWG label set = encoding_rs-sized tables; realistic subset:
  `auto`, `none`, `utf-8`, `utf-16le`, `utf-16be`, `iso-8859-1`/
  `windows-1252`, maybe `shift_jis`/`euc-jp`/`gbk` later. Anything
  outside the subset must error as *unsupported here* (named, exit 2),
  not as unknown-encoding and never as silent raw bytes. Replacement
  character (U+FFFD) policy for invalid sequences must match upstream
  per encoding; test with truncated UTF-16 units and lone surrogates.

## 5. `--stats`

- After normal output, a blank line then the block on **stdout**
  (probed):

  ```
  2 matches
  2 matched lines
  1 files contained matches
  1 files searched
  19 bytes printed
  19 bytes searched
  0.000048 seconds spent searching
  0.003468 seconds
  ```

  i.e. matches (occurrences, `-o` counts separately from matched
  lines), matched lines, files with matches, files searched, bytes
  printed, bytes searched, search time, total time. Singular/plural
  is not adjusted upstream ("1 files"). `--no-stats` disables.
- Implied by `--json` (summary message instead of the text block;
  see `docs/step3/replace-json.md`). No effect with `--files`;
  upstream `--help` says no effect with `-l`/`--files-without-match`,
  but probed 14.1.0 `-l --stats` **does** print the block (with
  `0 bytes printed`) — trust the probe, pin it, note help/oracle drift.
- With `-c`, counts print, then block, `bytes printed` excludes the
  count lines themselves (probed `0`). With `-v`, matches/matched
  lines are 0 even though lines printed (probed) — stats count pattern
  matches, not printed lines. Context lines likewise don't count
  (`docs/step2/parity-context.md`). Exit code unchanged (no-match
  still 1, block still printed — probed).
- Cheapest item in this document: counters in the search loop + a
  monotonic clock (raw `clock_gettime` syscall if std lacks one;
  format seconds with 6 decimals). Timing lines make golden tests
  regex-normalised, never exact. `bytes printed` must be defined
  against our buffered output (`st2_outbuf`) — count bytes handed to
  the printer for match output, excluding stats block itself, and pin
  the `-c`/`-l`/context/heading cases differentially.
- Recommended order: land `--stats` first among §2–§6; it also gives
  bench work (`docs/BENCH.md`) an in-tool cross-check.

## 6. Config file

- Upstream reads **only** the file named by `RIPGREP_CONFIG_PATH`
  (no default location). Format: one argument per line; blank lines
  and `#` comment lines ignored; leading/trailing whitespace trimmed
  (probed); **no** inline comments (`--ignore-case # trailing?` is an
  unrecognised flag — probed), no quoting/shell splitting: a line is
  one argv element, so `--pre` value with spaces needs two lines.
- Config args are **prepended** to CLI argv: CLI wins on
  last-wins flags (probed: config `--ignore-case` applies;
  `--no-config` ignores the file entirely). A pattern can come from
  config, shifting CLI positionals to paths (probed).
- Missing/unreadable config file: error on stderr
  (`rg: failed to read the file specified in RIPGREP_CONFIG_PATH: /nonexistent: No such file or directory (os error 2)`),
  exit 1 (probed — note: 1, not 2). Empty env var = no config (probed).
  Bad flag inside config: same parse error as CLI, exit 2 (probed).
- `--no-config` in config itself / config containing `--generate` or
  `--help`: pin against oracle before implementing (special modes
  interact with config parsing upstream).
- Blocker here: reading an environment variable. argv is raw pointers
  (R4); `environ` access from Pirbaba is unproven in this repo —
  probe: can a Pirbaba program read `RIPGREP_CONFIG_PATH` (std API,
  or `environ` symbol, or stack layout past argv/auxv via raw
  pointers)? Log as Pirbaba problem if absent. Security note: config
  can inject `--pre` (command execution) — upstream accepts this
  because the env var is user-set; our docs must say never point it
  at an untrusted file, and `--no-config` must be honoured even when
  it appears after other flags.
- Naming decision for the gate: honour `RIPGREP_CONFIG_PATH` verbatim
  (drop-in compatibility, scripts keep working) vs own
  `PIRBABA_RIPGREP_CONFIG_PATH` (no surprise inheritance of an rg
  config full of flags we refuse). Recommendation: honour upstream
  name but refuse unsupported config flags with the §1.2-style named
  error identifying the config file as source — silent divergence is
  the failure mode, not compatibility. User decides.

## 7. Completions and man page

- Upstream: `--generate man|complete-bash|complete-zsh|complete-fish|complete-powershell`
  prints to stdout and exits 0 without searching; unknown kind is a
  parse error exit 2 (probed). Generated from the same flag definitions
  as `--help`, so they cannot drift from the binary.
- Here: no man page, no completions, `--help` is a 7-line hand-written
  summary in `src/main.prr` (`help_chhapao`) that already needs manual
  updating per flag (`scripts/step2_check_flags.sh` guards Step 2
  flags). Parity status: **missing**, and the honest interim state is
  that `--help` + `docs/CLI.md` are the only references.
- Options when scheduled: (a) checked-in static files
  (`man/pirbaba-ripgrep.1`, `completions/*`) + `--generate` printing
  embedded copies — embedding needs the text in the binary (string
  literals; size and Pirbaba string limits to probe) or files beside
  the binary (install-layout decision); (b) generate from a flag
  table in Pirbaba — only sane once flag definitions are data rather
  than hand-coded parser branches, which they are not today.
  Recommendation: (a) static, generated **by a script from one source
  list** in-repo and diff-checked in CI (`check_docs.sh` pattern), so
  drift fails CI; completions must list only flags that actually work
  (including refused-but-recognised ones from §1.2, marked as such if
  the shell format allows descriptions — zsh/fish do, bash does not).
- Man page content = `docs/CLI.md` scope, roff format, name/synopsis
  `pirbaba-ripgrep` (not `rg`); do not copy upstream's man text —
  clean-room rule from README applies to docs too.

## 8. Suggested sequencing (for the gate, not a promise)

1. §1.2 honest refusals for `-P`/`--engine`/`--pcre2-version` and
   named refusals for `--pre`/`-z`/`-E`/`--stats`/config/`--generate`
   — small parser change, immediate honesty win, no platform blocker.
2. `--stats` (§5) — self-contained, useful for bench cross-checks.
3. PCRE2 Route A probe (§1.3) + env-access probe (§6) + process-spawn
   probe (§2) as three minimal CI programs; log Pirbaba problems with
   verdicts. These decide everything else.
4. Config file (§6) if env probe passes; `--pre` then `-z` (§2–§3)
   if spawn probe passes; BOM/`--encoding` subset (§4) independent.
5. Completions/man (§7) once the flag set stabilises for a release;
   generating them for a moving flag set is churn.
6. PCRE2 proper only on Route A success + licence decision; otherwise
   Route C with §1.2 as the permanent, documented behaviour.

## 9. Verification

- Every behaviour above marked "probed" was run against
  `ripgrep 14.1.0` + PCRE2 10.42 on 2026-12-20; re-probe at
  implementation time (oracle version in CI may differ).
- Implementation slices land with differential cases in `tests/cases/`
  + `scripts/rg_diff.sh` entries, `--help`/`docs/CLI.md`/
  `docs/PARITY.md` updated in the same commit, and CI green on the
  exact commit before any status moves from `missing`.
- Refusal paths (§1.2, §8.1) are tested for: stderr non-empty, stdout
  empty, exact exit code, and no search performed (fixture that would
  match must not print).
