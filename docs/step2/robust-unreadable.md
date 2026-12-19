# Step 2 robustness — unreadable files and directories (exit 2)

Scope: paths the process cannot read — a `chmod 000` file, a directory
without read/execute permission, a file under a directory without
execute permission — whether named explicitly or found in recursion.
This note is the contract those paths must satisfy. The acceptance
fixture for the explicit-file case is `tests/cases/50_unreadable.sh`;
the general rules are in `docs/CLI.md` §Exit codes and
`docs/TESTING.md` §Exit-code tests, and the measured ripgrep behaviour
is in `docs/step2-analysis/rg-exit.md`. This note states required
behaviour; it does not by itself claim a test run passed. The proof
gate remains CI on the exact commit.

## 1. The contract in one rule

An unreadable path is a **soft error**: it is reported on stderr, it
does not stop the search, and the final exit code is **`2`** —
regardless of what else matched.

| Situation | stdout | stderr | Exit |
|---|---|---|---|
| Unreadable file alone | empty | one diagnostic naming the path | `2` |
| Unreadable file + matching readable file, either order | the readable file's matches, exact | one diagnostic | `2` (not `0`) |
| Unreadable file + readable file with no match | empty | one diagnostic | `2` (not `1`) |
| Unreadable directory in recursion + matching sibling | sibling matches | one diagnostic naming the directory | `2` |
| Unreadable explicit directory | empty (nothing under it is searched) | one diagnostic | `2` |

Precedence is `2 > 0 > 1`: a match never masks an error, and an error
never looks like a plain no-match. In `src/main.prr` this is the error
word (`g+40`) checked before the matched word (`g+32`) at the end of
`run_search`. The error state is sticky: once any path has failed,
later successes do not clear it, and argument order does not matter.
Case 50 pins exactly this for an explicit file: alone, first, last,
and with `-n` — exit `2` every time, readable matches printed
byte-for-byte.

An unreadable path is never silently skipped, never treated as an
empty file (that would be exit `1`), and never fatal to the remaining
paths (that would lose matches ripgrep prints). All three failure
modes are bugs against this contract.

## 2. Where unreadability is detected

"Unreadable" surfaces at three different syscalls, and each must land
in the same contract:

1. **`stat` fails** — e.g. the file sits under a directory without
   execute permission, so the path cannot even be resolved
   (`EACCES`, not `ENOENT`). In `run_search` a failed `stat_full` on
   an explicit path prints `pirbaba-ripgrep: <path>: no such file`
   and sets the error word. Exit `2` is correct; the wording is not —
   it names the wrong reason. Fix shape (shared with
   `docs/step2-analysis/rg-exit.md` §8): report the real errno,
   `pirbaba-ripgrep: <path>: <reason> (os error <errno>)`, using the
   raw `-errno` the syscall already returns instead of discarding it.
2. **`open` fails** — the common `chmod 000` file: `stat` succeeds
   (it needs execute on the parent, not read on the file), the path
   is collected, and `search_file`'s `open` returns `-13` (`EACCES`).
   Today it prints `pirbaba-ripgrep: <path>: cannot open` and sets
   the error word. Same errno-wording fix as above; the exit
   behaviour is already the contract.
3. **`read` fails after a successful open** — e.g. a file whose
   permissions or backing store change mid-search, or a special file
   that errors on read. `read_all` returns `-1` (retrying only
   `EINTR`, `-4`) and `search_file` sets the error word and returns
   `-1`, so the exit code is `2` — but **silently**: no diagnostic is
   printed. That is a gap against §1. The fix is one stderr line
   naming the path, in the same format as the open failure. Partial
   content read before the failure must not be searched as if it were
   the whole file: a truncated search reporting "no match" would be a
   lie, so the file contributes no matches, only the error.

Directories are the fourth surface: `collect_dir` calls
`walk_shuru`, and on failure prints
`pirbaba-ripgrep: <path>: cannot open directory`, sets the error
word, and returns `-1`. The caller ignores that return value and
keeps walking siblings, which is the required "errors continue"
behaviour. Note the permission split for directories: read permission
lists names, execute permission stats/opens children. A directory
with `--x` but no `r--` cannot be listed (walk fails, error above);
a directory with `r--` but no `--x` lists names whose children then
fail `stat`/`open` one by one. Both shapes must end at exit `2` with
siblings still searched; the second must not degenerate into one
diagnostic per child being treated as success, nor into a hang.

## 3. Explicit vs. found in recursion

- **Explicitly named** unreadable file or directory: always an error
  (case 50). Naming a path is an explicit request; silently skipping
  it would hide typos and permission mistakes alike. This matches
  ripgrep and `docs/CLI.md` ("a path that does not exist or cannot
  be read" → `2`, remaining paths still searched).
- **Found in recursion**: also an error. `collect_dir` collects
  regular files by `d_type` without checking permissions, so an
  unreadable file in a tree reaches `search_file` and fails at
  `open` exactly as an explicit one does; an unreadable subdirectory
  fails at `walk_shuru`. Matches elsewhere in the tree are still
  printed, exit `2`. This is ripgrep's behaviour for soft errors
  during a walk (`docs/step2-analysis/rg-exit.md` §2, §9).
- **Filtered out before it is touched**: a file excluded by the
  hidden rule, ignore rules, or glob filters is never opened, so its
  unreadability produces **no** error — the user asked not to look at
  it. The same holds for a hidden/ignored unreadable directory: not
  descended, no diagnostic. Filtering order therefore matters: name
  filters run before any `stat`/`open` that could fail (the same
  principle `docs/step2/robust-symlink.md` §6 states for links). An
  unreadable `.gitignore`/`.ignore` file itself is the one exception
  to decide explicitly when ignore support is specified: silently
  ignoring it changes the file set, so it should be an error like any
  other unreadable input, not a silent skip — see
  `docs/step2/parity-gitignore.md`, which currently leaves it
  unspecified.

## 4. Interaction with output modes

The exit decision is match/error based, never output based:

- `-n`: readable matches keep `path:line:text`; nothing is printed
  for the unreadable file (case 50, sub-test 4).
- `-c`: counts for readable files are printed; the unreadable file
  contributes no count line — in particular not `path:0`, which would
  claim "searched, no matches". Exit `2` even when a count was
  printed.
- `-l`: readable matching paths are printed; the unreadable path is
  not listed (it is not known to match). Exit `2`.
- Binary detection does not apply: an unreadable file is an error
  before any content exists to classify, explicit or recursive.
- Stdin read failure is the same soft error with no path to name:
  exit `2`, diagnostic on stderr. Today `run_search` returns `2` for
  a stdin `read_all` failure (and sets the error word for the `-`
  path form) but prints nothing — same silent-error gap as §2.3,
  same fix.

If `-q`/`--quiet` or `--no-messages` land in a later step, they
change this contract deliberately, not accidentally: ripgrep's `-q`
with a match exits `0` despite a soft error (message still printed),
and `--no-messages` suppresses the diagnostic but keeps exit `2`
(`docs/step2-analysis/rg-exit.md` §§3, 5). Neither flag exists yet;
until one lands, every unreadable path messages once and exits `2`.

## 5. Robustness rules for the implementation

- **Exactly one diagnostic per failed path**, on stderr, naming the
  path as given (explicit) or as constructed by the walk (recursion).
  No diagnostic on stdout ever: stdout carries only matches, so
  piped consumers never ingest error text.
- **Never abort the search** for a per-path failure, and never clear
  the error word once set. Collection and search are separate phases
  (`collect_dir`, then sort, then `search_file` per path), so a file
  that becomes unreadable between collection and open is handled by
  the same `open`-failure path — no special race handling needed
  beyond not crashing.
- **Close what was opened**: on the read-failure path the fd is
  already closed before the error return in `search_file`; keep that
  ordering so a tree full of failing files cannot exhaust fds.
- **No retry** on `EACCES`: permissions do not heal mid-run. `EINTR`
  retry in `read_all` is the only retry, and it must not turn a real
  error into an infinite loop.
- **Root is not a test environment for this**: root reads `chmod 000`
  files, so case 50 skips when `id -u` is `0`. Any new fixture must
  do the same, and must restore permissions in its cleanup trap
  (`chmod 600` before `rm -rf`) so teardown cannot fail.

## 6. Test plan

Existing: case 50 (explicit unreadable file: alone / first / last /
`-n`, exact stdout, exit `2`, root skip) must keep passing. It checks
stdout and exit code only; stderr wording is deliberately not pinned
there. New fixtures, all root-skipping and trap-restoring like
case 50, asserting exit code + exact stdout + stderr non-empty:

1. **No-match + unreadable**: readable file without the pattern plus
   unreadable file → empty stdout, exit `2` (not `1`).
2. **Unreadable in recursion**: tree with a matching readable file
   and a `chmod 000` sibling → match printed, stderr names the
   unreadable path, exit `2`.
3. **Unreadable subdirectory**: `chmod 000` subdir beside a matching
   file → match printed, exit `2`; and the unreadable directory
   named explicitly → empty stdout, exit `2`.
4. **No-execute parent**: file under a directory with read but no
   execute permission (`chmod 444` dir) →
   exit `2`, sibling outside still searched. This pins the
   `stat`-failure surface (§2.1) and, once errno wording lands, that
   the message does not claim "no such file".
5. **`-c` / `-l` with unreadable**: partial output kept, no `path:0`
   count and no listing for the unreadable path, exit `2`.
6. **Filtered unreadable**: `chmod 000` hidden file (and, when ignore
   rules apply, an ignored unreadable file) in a searched tree → no
   stderr, exit decided by matches alone.
7. **Multiple unreadable paths**: two unreadable files plus one
   match → match printed once, two diagnostics, exit `2` (error
   state is sticky, not counted into a different code).

Differential coverage: `scripts/rg_diff.sh` compares stdout + exit
code against reference `rg`; an unreadable-file case belongs there
too, since exit `2`-with-matches is precisely the behaviour scripts
depend on. Stderr wording joins the comparison only when the
errno format (§2) is frozen.

## 7. Checklist

- [ ] Unreadable explicit file: stderr diagnostic, exit `2`, alone
      and mixed with matches in either order (case 50).
- [ ] Unreadable file/dir found in recursion: siblings searched,
      matches printed, exit `2`.
- [ ] No-match + unreadable exits `2`, never `1`; match + unreadable
      exits `2`, never `0`.
- [ ] `stat`, `open`, and `read` failures all message once on stderr
      naming the path — no silent soft errors (read/stdin gaps, §2.3).
- [ ] Diagnostics carry the real errno/reason, not "no such file"
      for a permission failure (§2.1).
- [ ] `-c` prints no `path:0` and `-l` lists nothing for an
      unreadable path; partial output kept, exit `2`.
- [ ] Hidden/ignored/glob-excluded unreadable paths produce no error.
- [ ] Fixtures skip as root and restore permissions on cleanup.
