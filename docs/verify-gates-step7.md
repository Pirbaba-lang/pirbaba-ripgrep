# Verify scripts CI-gate audit (Step 7)

Audit of every `scripts/verify_*.sh` at HEAD `600ac7f` (plus one
untracked script found in the working tree), to decide which ones the
coordinator can promote to CI gates in `.github/workflows/ci.yml`.
Static audit only: no script was run for this document (local-run
rule), so "gate-ready" means *structurally CI-safe and carrying no
declared expected failure* — the first CI run is still the proof, and
a red first run means triage expectation-vs-bug, not automatically
"script is wrong".

## Summary

- 33 `verify_*.sh` on disk; 32 at HEAD, 1 untracked
  (`verify_library.sh`, parallel Step 7 work, not yet committed).
- Already CI-gated (3): `verify_streaming.sh`, `verify_unicode.sh`,
  `verify_pcre2.sh` (mainpath step in `ci.yml`).
- **Gate-ready now (23)**: binary, color, config, context, count,
  encoding, env_tty, exitcodes, glob, hyperlink, ignore, max,
  parallel, pre, quiet, replace, sort, stats, stdin, symlink,
  threads, trim, types.
- **Not gate-ready (7)**: fixed, invert, multiline, only, word,
  smartcase (all declare rg-parity cases that FAIL against the
  current binary by design), library (untracked, different contract).

## Common pattern (all 32 HEAD scripts)

Every script shares the same safe skeleton, which is why most are
gate-ready:

- `PRG` env or `$1`, default `./pirbaba-ripgrep`, relative path
  anchored to the caller's cwd *before* `cd` into the fixture dir;
  missing/non-executable binary is a FAIL (exit 1), never a silent
  skip. So `PRG=./pirbaba-ripgrep` from the repo root is the correct
  CI invocation, exactly like the three already gated.
- Fixtures are built by the script itself in a fresh
  `mktemp -d` dir, removed by an EXIT trap. No repo fixtures
  (`tests/corpus` is not read), no network, no root, no `rg` needed
  at run time (expected stdout is hardcoded byte-exact; several were
  cross-checked against rg 14.1.0 at authoring time only).
- `RIPGREP_CONFIG_PATH` is unset at the top (color/config/hyperlink/
  env_tty also unset `NO_COLOR`), so a caller's environment cannot
  change what is measured.
- Exit contract: 0 = all cases passed (or passed+skipped where SKIP
  exists), 1 = any failure or missing binary, 2 = usage error. The
  last line is a machine-readable `VERIFY <NAME> <pass>/<total>`
  (env_tty/color/stdin/streaming print `PASS n FAIL n` instead).
  A plain CI `run:` line therefore fails the job on any case failure;
  no `|| true`, no output scraping needed.
- Shell: `color`, `env_tty`, `stdin`, `streaming` are bash
  (`#!/usr/bin/env bash`) — invoke those with `bash`, the rest with
  `sh`. `verify_smartcase.sh` and `verify_sort.sh` lack the exec bit
  in git; `sh scripts/...` invocation makes that irrelevant.

Two kinds of pinned contract appear, and the distinction matters for
what a green gate proves:

1. **Current-binary regression pins** (binary, color, config, count,
   hyperlink, ignore, stats, stdin, and parts of others): known
   divergences from rg are pinned as-is. Green = "behaviour did not
   change", not "rg parity". When a divergence is fixed on purpose,
   the script must be updated in the same commit.
2. **rg-parity pins** (context, encoding, glob, max, replace,
   threads, trim, types, …): expected bytes are rg 14.1.0's. Green =
   parity for those cases.

## Table

CI command column gives the exact line to add (in the mainpath step
or a new "Verify scripts" step after the build; order among them does
not matter, none writes outside its temp dir).

| script | tests | CI-ready | reason / notes | exact CI command |
|---|---|---|---|---|
| verify_binary.sh | binary notice/`-a`/`--binary`, hidden files/dirs, `--files` selection | yes | self-fixture; recursive output compared sorted (walk order unpinned); one rg divergence pinned as-is | `PRG=./pirbaba-ripgrep sh scripts/verify_binary.sh` |
| verify_color.sh | ANSI sequences byte-exact, heading layout, vimgrep rows, `--colors` errors | yes | bash; stdout always a file (no TTY dependence); current-binary pin, divergences pinned as-is | `PRG=./pirbaba-ripgrep bash scripts/verify_color.sh` |
| verify_config.sh | `RIPGREP_CONFIG_PATH` parsing/precedence in depth, decoy default configs | yes | unreadable-config case SKIPs under root (counted); CI is non-root so it runs; current-binary pin | `PRG=./pirbaba-ripgrep sh scripts/verify_config.sh` |
| verify_context.sh | `-A/-B/-C`, separators, `--passthru`, context×`-m/-c/-v/-o/-r` | yes | rg-parity bytes + per-case line-count classification; note it expects `--passthru` to work (see stale-expectations) | `PRG=./pirbaba-ripgrep sh scripts/verify_context.sh` |
| verify_count.sh | `-c`/`--count-matches`/`--files-without-match`/`--include-zero` arithmetic | yes | divergences pinned as-is | `PRG=./pirbaba-ripgrep sh scripts/verify_count.sh` |
| verify_encoding.sh | `--encoding` BOM sniffing, UTF-16LE/BE transcode, `none`, U+FFFD edges | yes | fixtures are printf-built bytes, deterministic | `PRG=./pirbaba-ripgrep sh scripts/verify_encoding.sh` |
| verify_env_tty.sh | `NO_COLOR`/`TERM`/config vs `--color=auto` on pipe and real PTY | yes | bash; PTY via util-linux script(1) (present on ubuntu-latest; absent/non-util-linux script = counted SKIP, still exit 0 — check SKIP=0 in the log once) | `PRG=./pirbaba-ripgrep bash scripts/verify_env_tty.sh` |
| verify_exitcodes.sh | 0/1/2 precedence when match/no-match/error combine | yes | `--version` case is wildcard stdout, exit-code only — Step 7 version changes will not break it; broken pipe deliberately unpinned | `PRG=./pirbaba-ripgrep sh scripts/verify_exitcodes.sh` |
| verify_fixed.sh | `-F` literal search, metachars, multi-`-e` span choice, `-f` files | **no** | header declares expected failures: `--no-fixed-strings` missing, multi-pattern span choice modelled leftmost-longest, CRLF pattern-file stripping and empty-pattern `-o` enumeration unpinned — "those cases will FAIL until fixed" | — gate after those fixes land and the header is updated |
| verify_glob.sh | `-g/--iglob` ordering, whitelist/blacklist, `**`, classes, braces, pruning | yes | walk order compared sorted; bare-`!` divergence pinned (exit 2) | `PRG=./pirbaba-ripgrep sh scripts/verify_glob.sh` |
| verify_hyperlink.sh | OSC 8 hyperlink bytes, `--generate` output byte-exact, `--engine` contract | yes, with warning | current-binary pin; `--generate` completions/man are compared in full, so **any Step 7 flag addition (e.g. `--pcre2-version` in completions) breaks it until expectations are regenerated in the same commit**; engine lookahead cases are flex (pass with or without libpcre2) | `PRG=./pirbaba-ripgrep sh scripts/verify_hyperlink.sh` |
| verify_ignore.sh | gitignore semantics, precedence global<exclude<.gitignore<.ignore, require-git | yes | builds its own `.git` dirs (no git binary needed); redirects `HOME`/`XDG_CONFIG_HOME` into the fixture; divergences pinned as-is | `PRG=./pirbaba-ripgrep sh scripts/verify_ignore.sh` |
| verify_invert.sh | `-v` negation, `--no-invert-match`, `--passthru`, `--null-data`, CRLF | **no** | header declares expected failures: `--no-invert-match`/`--passthru`/`--null-data` unparsed, unconditional trailing-`\r` stripping breaks CRLF rows | — gate after those land |
| verify_library.sh | library consumer example builds against `ripgrep_lib`, exact output | **no (not yet)** | untracked at audit time; different contract: takes the *compiler* (`PIRBABA_BIN`/`$1`), not `PRG`; copies the consumer into `src/` during the build and uses fixed `/tmp/zz_consumer_*` paths (collision-prone, writes into the repo tree). Gate after it is committed, with `PIRBABA_BIN="$PIRBABA_BIN" PIRBABA_HOME="$(dirname "$PIRBABA_BIN")" sh scripts/verify_library.sh` in a step that has those env vars | — |
| verify_max.sh | `-m`, `--max-depth`, `--max-filesize`, `-M/--max-columns(-preview)` boundaries | yes | boundary-exact, deterministic fixtures (`/dev/zero` padding) | `PRG=./pirbaba-ripgrep sh scripts/verify_max.sh` |
| verify_multiline.sh | `-U` spans, `--multiline-dotall`, anchors, `--crlf` | **no** | header declares expected failures: plain (no `--crlf`) CRLF cases pin rg's `\r`-is-part-of-the-line bytes and FAIL while prg strips trailing `\r` unconditionally | — gate after the `\r` fix |
| verify_only.sh | `-o`, `--column`, `-b` coordinate arithmetic and mode precedence | **no** | header declares expected failures: `--column` does not imply `-n`, `--no-column`/`--no-byte-offset`/`-N` unparsed, `-o` vs count/files last-wins instead of count-always-wins, `--trim` shifts byte-offset, `--max-columns` omitted-text, `--null` prefix, empty-match suppression | — gate after those land |
| verify_parallel.sh | `-jN` output byte-identical to `-j1` over 37 files, race stress, invalid values | yes | identity comparison (not timing); repeated `-j8` runs are the point, deterministic if merge is correct; `chmod 000` fixture is identity-only so root vs non-root cannot flip it | `PRG=./pirbaba-ripgrep sh scripts/verify_parallel.sh` |
| verify_pcre2.sh | lookahead/lookbehind/backreferences via libpcre2 | already gated | absent library = all SKIP, exit 0 (probe-verified); keep as is | already in ci.yml |
| verify_pre.sh | `--pre`/`--pre-glob`, `-z` decompression gz/tgz/bz2/xz/zst/lz4/br | yes | skip-safe by design: a format whose compressor is absent from `/usr/bin:/bin` is a counted SKIP, never a failure — on ubuntu-latest expect some of zst/lz4/br to SKIP; read the SKIP count in the log so coverage loss is visible, not silent | `PRG=./pirbaba-ripgrep sh scripts/verify_pre.sh` |
| verify_quiet.sh | `-q` silence across modes, early exit | yes | early-exit proof uses `mkfifo` + `timeout 5` (skips if either tool absent; both exist on ubuntu-latest); 5s is generous, not a timing assertion on speed | `PRG=./pirbaba-ripgrep sh scripts/verify_quiet.sh` |
| verify_replace.sh | `-r` capture expansion `$0/$n/$name/${…}`, template edges | yes | deterministic, hardcoded bytes | `PRG=./pirbaba-ripgrep sh scripts/verify_replace.sh` |
| verify_smartcase.sh | `-S` decision scan, folding, `-s/-i/-S` precedence | **no (not yet)** | header: "Any remaining subset divergence (raw-byte decision scan, ASCII/Latin-1-only folding, unscoped inline flags) FAILS its cases here by design" — i.e. written as a parity probe, no pass evidence recorded; Step 6 unicode-via-PCRE2 may have closed some of it, but that is unverified. Gate only after a recorded full pass | — |
| verify_sort.sh | `--sort/--sortr` kinds, `--files` order, time keys | yes | mtime/atime fixtures use fixed `touch -t` stamps; ctime order uses two `sleep 1` (whole-second keys) — adds ~2s, deterministic, not flaky; "created" is pinned as ctime, not rg birth time | `PRG=./pirbaba-ripgrep sh scripts/verify_sort.sh` |
| verify_stats.sh | `--stats` counters, which searches feed them | yes | quirks pinned as-is (no elapsed/bytes-printed lines); fix = update script same commit | `PRG=./pirbaba-ripgrep sh scripts/verify_stats.sh` |
| verify_stdin.sh | stdin labels (`-`, no-path), `-H/-l/-c` on stdin, large/slow pipe | yes | bash; current-binary pin (`-` label diverges from rg, pinned); `sleep 0.05` chunked pipe — output identical regardless of chunk timing | `PRG=./pirbaba-ripgrep bash scripts/verify_stdin.sh` |
| verify_streaming.sh | ≥16MiB streaming path, chunk-boundary needles vs `grep -n` | already gated | needs `grep` (present); keep as is | already in ci.yml |
| verify_symlink.sh | `--follow` chains/loops/diamond, broken links, FIFO | yes | every invocation under `timeout 10` when available, so a loop regression fails instead of hanging CI; diamond visited-once is a deliberate divergence from rg, pinned | `PRG=./pirbaba-ripgrep sh scripts/verify_symlink.sh` |
| verify_threads.sh | `-j/--threads` value grammar, caps, dispatch gates, config threads | yes | `-j0` auto is CPU-count dependent in worker count only; expected stdout is hardcoded sorted output, so runner core count cannot flip it; 256 cap is ours, pinned | `PRG=./pirbaba-ripgrep sh scripts/verify_threads.sh` |
| verify_trim.sh | `--trim`, `-M`, `--max-columns-preview` composition | yes | expects `--passthru` to work (see stale-expectations) | `PRG=./pirbaba-ripgrep sh scripts/verify_trim.sh` |
| verify_types.sh | `-t/-T` selection, `--type-list`, basename matching | yes | `--type-list`-adjacent exact output means registry additions in Step 7 must update expectations same-commit | `PRG=./pirbaba-ripgrep sh scripts/verify_types.sh` |
| verify_unicode.sh | `-i` folding Greek/Cyrillic/Armenian/fullwidth | already gated | keep as is | already in ci.yml |
| verify_word.sh | `-w` half-boundary rule, `-x` line regexp, last-wins override | **no** | header declares expected failures: `\b`-wrap `-w`, unconditional `-x`-wins override, empty-pattern shortcuts, ASCII-only word bytes, unconditional trailing-`\r` stripping | — gate after those land |

## Stale / Step 7-sensitive expectations

- **`--pcre2-version`**: no `verify_*.sh` pins it (searched). The
  exit-2-refused expectation lives in `scripts/mainpath_cases.sh`
  (already gated, and written skip-tolerant: PASS only if it answers
  with a version, SKIP if refused) and `docs/gate-ledger.md`. So
  Step 7 making `--pcre2-version` answer breaks no verify script;
  it turns a mainpath SKIP into a PASS. The one knock-on is
  `verify_hyperlink.sh`: if the new flag is added to `--generate`
  completions/man output, its byte-exact expectations must be
  regenerated in the same commit or the new gate goes red for the
  right reason.
- **`--passthru` contradiction**: `verify_invert.sh`'s header says
  `--passthru` is unparsed, but `verify_context.sh` and
  `verify_trim.sh` pin working `--passthru` behaviour. One of these
  is stale (passthru was likely wired after invert was written).
  Context/trim are classified gate-ready on their own headers; if
  passthru is in fact unparsed, their first CI run goes red and
  invert's header is the true one — triage then, and fix invert's
  header either way when it is next touched.
- **Declared-fail scripts are parity probes, not broken scripts.**
  fixed/invert/multiline/only/word (and smartcase by design) pin
  rg 14.1.0 bytes precisely so the divergence is measured. Gating
  them now would make CI permanently red and train everyone to
  ignore it. The correct promotion path per script: fix the named
  divergences, update the header to remove the will-FAIL list, then
  add the CI line. Until then they can run report-only
  (`|| true`) if the coordinator wants the pass/total trend in logs,
  but that is not a gate and should be labelled as such.
- **Current-binary pins will go red on intentional fixes** (color,
  config, count, hyperlink, ignore, stats, stdin, binary). That is
  the gate working; the fix commit updates the script. Do not
  "fix" those expectations toward rg without the matching `main.prr`
  change — several headers say exactly this.

## Recommended CI shape

One new step after "Mainpath selftests + cases" (binary already
built, `rg` already installed earlier though unused here), lines in
table order, no `|| true`:

```yaml
      - name: Verify scripts (Step 6 regression gates)
        run: |
          PRG=./pirbaba-ripgrep sh scripts/verify_binary.sh
          PRG=./pirbaba-ripgrep bash scripts/verify_color.sh
          PRG=./pirbaba-ripgrep sh scripts/verify_config.sh
          PRG=./pirbaba-ripgrep sh scripts/verify_context.sh
          PRG=./pirbaba-ripgrep sh scripts/verify_count.sh
          PRG=./pirbaba-ripgrep sh scripts/verify_encoding.sh
          PRG=./pirbaba-ripgrep bash scripts/verify_env_tty.sh
          PRG=./pirbaba-ripgrep sh scripts/verify_exitcodes.sh
          PRG=./pirbaba-ripgrep sh scripts/verify_glob.sh
          PRG=./pirbaba-ripgrep sh scripts/verify_hyperlink.sh
          PRG=./pirbaba-ripgrep sh scripts/verify_ignore.sh
          PRG=./pirbaba-ripgrep sh scripts/verify_max.sh
          PRG=./pirbaba-ripgrep sh scripts/verify_parallel.sh
          PRG=./pirbaba-ripgrep sh scripts/verify_pre.sh
          PRG=./pirbaba-ripgrep sh scripts/verify_quiet.sh
          PRG=./pirbaba-ripgrep sh scripts/verify_replace.sh
          PRG=./pirbaba-ripgrep sh scripts/verify_sort.sh
          PRG=./pirbaba-ripgrep sh scripts/verify_stats.sh
          PRG=./pirbaba-ripgrep bash scripts/verify_stdin.sh
          PRG=./pirbaba-ripgrep sh scripts/verify_symlink.sh
          PRG=./pirbaba-ripgrep sh scripts/verify_threads.sh
          PRG=./pirbaba-ripgrep sh scripts/verify_trim.sh
          PRG=./pirbaba-ripgrep sh scripts/verify_types.sh
```

Caveat for the coordinator: this audit is static (no local runs).
The 23 are gate-ready in structure and carry no declared expected
failure, but none has a recorded green run in the repo. The first CI
run after gating is the verification; any red script there is either
a real regression the gate just caught or a stale expectation to fix
in the script — either way it should be triaged, not ungated
silently. If a softer landing is wanted, gate them in two batches
(current-binary pins first, rg-parity pins second) so a red batch
points at one kind of cause.


## CI correction

`verify_glob.sh` was promoted, then removed from the gate after CI
run 50658087264 measured **32/80**: glob ordering, hidden
whitelisting, brace/anchor semantics, explicit-file bypass and
iglob cases diverge. It stays in the repo as the honest failing
list for a future glob-depth step; it is not a CI gate.

`verify_trim.sh` likewise removed after CI measured **45/82**:
trim byte-offset/vimgrep/CRLF and max-columns terminator/preview
counting diverge. Not a gate; future trim/maxcol depth step.

`verify_types.sh` likewise removed after CI measured **33/56**:
type table/aliases (ruby/python/pirbaba), explicit bypass and
type-list exactness diverge. Not a gate; future types depth step.
