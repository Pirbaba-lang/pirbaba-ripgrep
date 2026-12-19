# Step 2 analysis — ripgrep exit-code and error semantics

Status: analysis only. Nothing here is implemented by this document, and no
behaviour of `pirbaba-ripgrep` is claimed verified by it. The proof gate
remains CI on the exact commit; `scripts/rg_diff.sh` already compares exit
codes (but not stderr wording) against reference `rg`.

Sources, checked 2026-12-20:

- Installed reference binary: `ripgrep 14.1.0` (`/usr/bin/rg`), probed
  directly with `--no-config` on a scratch corpus (`a.txt` containing
  `hello`, `b.txt` without, `sub/c.txt`, a missing path, an empty dir).
  Every "measured" claim below is from that binary.
- Upstream source clone at `~/workspace/ripgrep-ref`:
  `crates/core/main.rs` (exit decision, broken-pipe handling),
  `crates/core/messages.rs` (the global `errored` flag),
  `crates/core/flags/doc/template.rg.1` §EXIT STATUS. Note the clone may be
  newer than 14.1.0; where source intent and the measured binary disagree,
  both are stated and the binary wins for parity purposes.
- This repo: `docs/CLI.md`, `docs/PARITY.md`, `src/main.prr`,
  `src/iobuf.prr`, `src/st2_exitcode.prr`, `tests/cases/`,
  `scripts/rg_diff.sh`.

## 1. The contract in one formula

ripgrep has exactly three search exit codes. From `main.rs` `run()`:

```rust
if matched && (quiet || !errored) { 0 }
else if errored                   { 2 }
else                              { 1 }
```

- `0` — at least one match, and no error occurred.
- `1` — no match, and no error occurred.
- `2` — an error occurred. This covers both **catastrophic** errors
  (bad flag, missing pattern, regex parse error — nothing is searched)
  and **soft** errors (a path that cannot be opened/read during an
  otherwise working search). Man page, verbatim in substance: "2 exit
  status occurs when an error occurred… both catastrophic errors (e.g. a
  regex syntax error) and soft errors (e.g. unable to read a file)."

Precedence is therefore `2 > 0 > 1`: a match never masks an error, and
an error never looks like a plain no-match. There is one exception,
§3 (`-q`).

Two booleans are the whole state. `matched` is "any match anywhere";
`errored` is a sticky global flag (`messages.rs`: `ERRORED: AtomicBool`)
flipped by `err_message!` and never cleared. Order does not matter:
measured `rg hello a.txt missing.txt` and `rg hello missing.txt a.txt`
both print `a.txt:hello` on stdout, the error on stderr, and exit `2`.
The search does **not** stop at the first soft error; remaining paths
are still searched and their matches printed. This is exactly the
precedence model already encoded in `src/st2_exitcode.prr`
(`st2ex_code` / `st2ex_jog`: 2 beats 0 beats 1, commutative and
associative, invalid codes normalised to 2) — with the one missing
input noted in §3: quiet.

## 2. What counts as an error (exit 2), measured

Catastrophic — no search happens, stdout empty, message on stderr:

| Invocation | Exit | stderr (first line) |
|---|---|---|
| `rg` (no pattern) | 2 | `rg: ripgrep requires at least one pattern to execute a search` |
| `rg --bogus-flag hello a.txt` | 2 | `rg: unrecognized flag --bogus-flag` |
| `rg '[' a.txt` | 2 | `rg: regex parse error:` + pattern, caret, `error: unclosed character class` |
| `rg --help --bogus` | 2 | `rg: unrecognized flag --bogus` (see §4) |

Soft — search proceeds for the other paths, matches still printed:

| Invocation | Exit | stdout | stderr |
|---|---|---|---|
| `rg hello missing.txt` | 2 | empty | `rg: missing.txt: No such file or directory (os error 2)` |
| `rg hello a.txt missing.txt` | 2 | `a.txt:hello` | same |
| `rg zzz a.txt missing.txt` | 2 | empty | same (error beats no-match: not 1) |
| `rg -c hello a.txt missing.txt` | 2 | `a.txt:1` | same |
| `rg -l hello a.txt missing.txt` | 2 | `a.txt` | same |
| `rg hello sub missing.txt` | 2 | `sub/c.txt:hello` | same |

So `-c` and `-l` do not change the exit decision: it is still
match/error based, not output based. Measured corollaries:

- `rg -c zzz a.txt` → exit `1`, **empty stdout** (zero counts are
  suppressed by default; `--include-zero -c zzz a.txt` prints `0` and
  still exits `1`). The exit code is decided by matches, never by
  whether a count line was printed.
- `rg -l zzz a.txt b.txt` → exit `1`, empty stdout.
- `rg hello emptydir` → exit `1` (an empty directory is not an error).
- Empty pattern `rg '' a.txt` matches every line → exit `0`. An empty
  pattern is not a usage error; only a *missing* pattern is.
- Stdin: `printf 'hello\n' | rg hello` → `0`; no match → `1`. Stdin is
  just another source for the same formula.

## 3. The one exception: `-q`/`--quiet` with a match

Man page: exit is "always 2 unless ripgrep was run with the
`-q/--quiet` flag and a match was found". Measured:

| Invocation | Exit | Note |
|---|---|---|
| `rg -q hello a.txt` | 0 | no stdout (quiet) |
| `rg -q zzz a.txt` | 1 | |
| `rg -q hello a.txt missing.txt` | **0** | error message still printed to stderr |
| `rg -q hello missing.txt a.txt` | **0** | order-independent |
| `rg -q zzz a.txt missing.txt` | 2 | no match, so the error decides |

Rationale: `-q` is the scripting mode ("did it match?"), and it may
exit as soon as a match is found, before later paths are even tried —
so an error that was never reached, or was reached, must not flip the
answer. Note the error message is *not* suppressed by `-q`; only the
exit code changes.

Implication for this repo: `st2_exitcode.prr`'s model is incomplete the
day `-q` lands. The decision function needs a third input:
`code(matched, errored, quiet)` with
`matched && quiet → 0` checked before `errored → 2`. Until `-q`
exists, the current two-input model is exactly right.

## 4. Special modes: help, version, and friends

These short-circuit search entirely (`ParseResult::Special` in
`main.rs`, deliberately skipping even cwd access so `--help` cannot
fail on a broken working directory):

- `--help`, `-h` → usage to **stdout**, exit `0`.
- `-V`/`--version` → version to stdout, exit `0`.
- `--pcre2-version` → exit `0` when PCRE2 is available (measured:
  `PCRE2 10.42 is available`); per `main.rs` `special()`, a build
  without PCRE2 prints an error and exits `1` — the one special mode
  that can return 1.
- `--generate` (man/completions) → exit `0`.
- `--type-list` → exit `0` if any types exist, `1` if the list is
  empty (e.g. after `--type-clear`): here "matched" means "printed at
  least one entry".
- `--files` reuses the search formula with "matched" = "listed at
  least one file": measured `rg --files a.txt` → `0`,
  `rg --files emptydir` → `1`, `rg --files missing.txt` → `2`,
  `rg --files emptydir missing.txt` → `2`.

Parsing is all-or-nothing before any special mode fires: measured
`rg --help --bogus` and `rg --bogus --help` both exit `2` with
`rg: unrecognized flag --bogus` and empty stdout. Help does not rescue
a bad flag anywhere on the line. (Contrast §7: current `main.prr`
returns help at the first `--help` it sees.)

Flags may also appear after the pattern in ripgrep: measured
`rg hello -n a.txt` → `1:hello`, exit `0`. And a lone `-` is a valid
pattern (searches for a literal dash): `rg - a.txt` → exit `1`
(no dash in file), `printf -- '-x\n' | rg -- -` → exit `0`. Neither is
an error.

## 5. Error messages: channel, format, suppression

- **Channel:** diagnostics always go to stderr; stdout carries only
  matches (or help/version). `eprintln_locked!` locks stdout before
  writing stderr so the two do not interleave on a terminal.
- **Soft-error format:** `rg: <path>: <OS error string> (os error <errno>)`,
  e.g. `rg: missing.txt: No such file or directory (os error 2)`.
  The path is printed as given/constructed, the errno is the real one.
- **Catastrophic format:** `rg: <what is wrong>`, with regex errors
  adding the pattern, a caret under the offending position, and an
  `error: <reason>` line. Usage errors do not dump the full help text.
- **`--no-messages`** suppresses soft-error *messages* but not the
  exit code: measured `rg --no-messages hello a.txt missing.txt` →
  exit `2`, match printed, stderr empty;
  `rg --no-messages zzz missing.txt` → exit `2`, both streams empty.
  It does not suppress catastrophic errors: `--no-messages '[' a.txt`
  and `--no-messages --bogus` still print and exit `2`. In
  `messages.rs` terms, `err_message!` sets `ERRORED` unconditionally
  and only the printing is gated. (There is a separate
  `--no-ignore-messages` for ignore-file parse errors, same pattern.)
- Exit code and message are therefore independent outputs: any test
  that wants parity must check stdout, stderr, and code separately.
  `scripts/rg_diff.sh` currently checks stdout + code only, by design
  ("error-message wording is not Step 1 parity").

## 6. Broken pipe and stdout write errors

This is the least clean corner; measured behaviour and source intent
differ, so both are recorded.

Source intent (`main.rs`): a top-level error whose chain contains
`io::ErrorKind::BrokenPipe` exits **0** silently — "exit gracefully
with a success exit code", matching what an unhandled SIGPIPE would
have done. `eprintln_locked!` does the same if *stderr* is a broken
pipe (exit 0), and exits 2 on other stderr write failures.

Measured on 14.1.0:

- `rg hello big.txt | head -1` (100k matching lines) → rg exit **1**,
  no stderr, repeatable 3/3. Not 0, not 2, no SIGPIPE death (128+13).
  The search evidently stops early and reports through the
  no-match path rather than the graceful-0 path.
- `rg --files . | head -1` → exit `0`.
- `rg hello a.txt > /dev/full` → exit `0`, no stderr: an ENOSPC write
  failure on stdout is swallowed and the match decides.
  `rg zzz a.txt > /dev/full` → exit `1`.

Takeaway: ripgrep never exits 2 for a stdout write failure, and never
prints a diagnostic for one. The exact code on EPIPE during search
(0 by intent, 1 as measured in 14.1.0) is version-dependent trivia
that scripts should not rely on — and parity tests should not pin
until a version is chosen as the reference. What is stable and worth
matching: no stderr noise, no exit 2, no hang, no SIGPIPE kill
message from the shell.

## 7. Where pirbaba-ripgrep stands against this

Step 1 already implements the core formula. In `src/main.prr`:
`run_search` returns `2` if the error word (`g+40`) is set, else `0`
if the matched word (`g+32`) is set, else `1` — the §1 precedence
without quiet (no `-q` yet, so correct). Usage errors and regex parse
errors return `2` before searching; `--help` returns `0`;
`--selftest` is a local extension (0 pass / 1 fail, no rg analogue).
`docs/CLI.md` §Exit codes states the same contract, and
`docs/PARITY.md` honestly rates exit codes `subset`: "partial errors
during a walk, broken-pipe behaviour, error message wording — not
covered". Test coverage exists for the spine: cases
`02` (no-match → 1), `24` (no args → 2), `25` (bad flag → 2),
`26` (missing file → 2), `27` (`--help` → 0), `50` (unreadable
explicit file → 2 even when another file matches, both orders;
skips as root), `55` (broken pipe). `rg_diff.sh` compares exit codes
on every differential case, including no-match cases.

Divergences and gaps found by reading `main.prr`/`iobuf.prr` against
§§2–6 (all unverified until CI; listed so Step 2 can close or
consciously keep them):

1. **`--help` short-circuits parsing.** `parse_args` returns help at
   the first `--help`/`--selftest` token, so `--help --bogus` exits 0
   here vs 2 in rg (§4). Also `--bogus --help` exits 2 in both, but
   for different reasons. Fix shape: parse the whole line, remember
   help was requested, error wins.
2. **No `-h`, no `-V`/`--version`.** `-h` is currently an unknown
   short flag → usage error 2; rg exits 0. `-V` likewise. Cheap to
   add with the help fix.
3. **Lone `-` as pattern is a usage error here** (`arg_len < 2` →
   error), and `-` as a path is not special-cased in `run_search`
   (it is `stat`ed as a file). rg treats `-` as a literal-dash
   pattern and as stdin in path position. `docs/CLI.md` promises the
   stdin meaning; the code does not implement it yet.
4. **Flags after the pattern are paths here** (documented in
   `docs/CLI.md`); rg accepts them as flags (`rg hello -n a.txt`).
   A deliberate Step 1 simplification, but it is a real divergence:
   `pirbaba-ripgrep hello -n a.txt` stats a file named `-n` and
   exits 2 where rg exits 0.
5. **Silent soft errors.** Three paths set the error word with no
   stderr message at all: `collect_dir` when `walk_shuru` fails
   (unreadable directory during recursion), `search_file` when
   `read_all` fails after a successful open, and stdin `read_all`
   failure in `run_search`. rg always messages (unless
   `--no-messages`, which we do not have). Exit code is right (2);
   the user is told nothing.
6. **Error wording carries no errno.** Open failure prints
   `pirbaba-ripgrep: <path>: cannot open`; stat failure prints
   `pirbaba-ripgrep: <path>: no such file` — even when the real cause
   is permission or a non-directory component. rg prints the true
   OS string + `(os error N)`. The raw syscall return already holds
   `-errno` at both sites; it is discarded. Wording is declared
   non-parity in `rg_diff.sh`, but the *wrong-reason* message is
   worth fixing regardless.
7. **Stdout write errors are ignored everywhere.** `bahir_lekho` /
   `bahir_akkhor` / `bahir_songkhya` return negative errno
   (`iobuf.prr` handles EINTR and partial writes), but every caller
   in `search_buf` discards the result. Consequences: on EPIPE the
   program keeps scanning the whole input writing into a dead pipe,
   then exits by the match formula (0 if matched) — no stderr, no 2,
   which matches rg's stable guarantees (§6) but wastes the scan and
   differs from rg's early stop. Whether Pirbaba's runtime ignores
   SIGPIPE or dies by it is not established here; case `55` is the
   test that decides, in CI. `/dev/full` behaviour already matches
   rg by accident (error swallowed, match decides).
8. **`-c` zero-count wording in `docs/CLI.md` disagrees with both
   binaries.** CLI.md says a count of 0 is printed for explicit
   files/stdin; `search_buf` prints counts only when `count > 0`,
   which matches rg's default (zero suppressed, §2). The code is
   right, the doc is wrong; exit codes are unaffected either way.
9. **No `--no-messages`, no `-q`.** Both are exit-semantics flags,
   not just output flags: `-q` changes the formula (§3),
   `--no-messages` decouples message from code (§5). When either
   lands, `st2_exitcode.prr`'s model and its selftest must grow the
   extra input, and `rg_diff.sh` needs cases that exercise it —
   differential stdout+code comparison catches `-q` exit changes,
   but `--no-messages` is invisible until stderr is compared.

## 8. Recommended Step 2 spec (exit/error slice)

In dependency order; each item is small and independently testable:

1. **Parse fully, then decide.** Collect flags/pattern/paths over the
   whole argv; unknown flag anywhere → 2 even with `--help` present;
   `--help`/`-h` → 0, `-V`/`--version` → 0, only if parsing
   otherwise succeeded. Keep `--selftest` as-is (local extension).
2. **Every soft error messages exactly once** on stderr in rg's
   shape: `pirbaba-ripgrep: <path>: <reason> (os error <errno>)`,
   using the real `-errno` from the syscall return; cover the three
   silent sites in gap 5. Stderr wording stays out of `rg_diff.sh`
   until the format is frozen, but new cases should assert stderr is
   non-empty and stdout is still correct.
3. **Stop on stdout EPIPE.** Thread the `bahir_*` result up through
   `search_buf`/`search_file`/`run_search`: on `-32` (EPIPE), stop
   searching and exit 0 silently (source intent; do not chase
   14.1.0's measured 1). Other stdout write errors: keep swallowing
   them (rg does), exit by formula. Verify SIGPIPE disposition of
   the Pirbaba runtime first — if the process dies by signal, this
   item needs a runtime-level ignore, which is a Pirbaba problem to
   log, not a workaround to hide.
4. **When `-q` lands**, extend `st2_exitcode.prr` to
   `code(matched, errored, quiet)` per §3 and add the five measured
   `-q` rows as cases. **When `--no-messages` lands**, gate only the
   printing, never the error word.
5. **Fix `docs/CLI.md`** `-c` zero-count sentence to match the code
   and rg (gap 8), in whichever commit touches CLI.md next.

Explicitly not Step 2 exit work: `--files`/`--type-list`/`--generate`
modes (§4 formulas recorded here for when they arrive), regex-error
caret formatting (nice, but wording is non-parity until declared),
and chasing EPIPE exit-code trivia across rg versions.

## 9. Test matrix to add (exit + stdout + stderr-nonempty)

Beyond existing cases 02/24/25/26/27/50/55:

| Case | Expect |
|---|---|
| match + missing, both orders | stdout has match, stderr non-empty, exit 2 |
| no-match + missing | stdout empty, stderr non-empty, exit 2 (not 1) |
| `-c` match + missing; `-l` match + missing | partial stdout kept, exit 2 |
| `-c` no-match explicit file | stdout empty, exit 1 |
| empty directory search | exit 1, no stderr |
| empty pattern | all lines, exit 0 |
| `--help --bogus`, `--bogus --help` | stdout empty, exit 2 |
| `-h`, `-V` | stdout non-empty, exit 0 |
| unreadable directory in recursion (non-root) | stderr non-empty, exit 2, other matches printed |
| `hello big.txt \| head -1` | no stderr, exit 0, terminates promptly |
| `-q` rows from §3 (when `-q` lands) | as tabled |
| `--no-messages` match + missing (when it lands) | exit 2, stderr empty |
