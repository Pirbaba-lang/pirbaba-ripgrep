# Testing — pirbaba-ripgrep

Step 1 test strategy: a small committed **corpus**, a shell **cases
harness** with exact stdout + exit-code assertions, an **rg-diff** job
that uses real ripgrep as the oracle, dedicated **exit-code** cases, a
**selftest** mode inside the binary, and a separate **benchmark** job
that reports numbers without gating correctness.

Ground rules:

- **CI is the judge.** A test is "passing" only when the CI run on the
  exact commit is green. Local runs are for debugging; never report
  them as proof.
- **Deterministic, offline, sorted.** No network, no clock, no random
  data, no dependence on filesystem walk order. Where walk order could
  leak into output, the test either sorts before comparing or the
  binary is required to emit in a defined order (see rg-diff below).
- **Three channels, always separate.** Every case asserts stdout
  exactly, the exit code exactly, and keeps stderr out of stdout
  (usage/errors go to stderr; match output never does).
- **Divergences are written down, never silently tolerated.** If
  pirbaba-ripgrep intentionally differs from ripgrep in Step 1, the
  difference gets a named entry in the known-divergences list below
  and the rg-diff allowlist — not a loosened comparison.

## Layout

```
tests/
  corpus/            committed fixtures, read-only for tests
    hello.txt        literal / case / substring basics
    many.txt         sparse matches, line numbers (needle at 10/50/99)
    case.txt         -i ignore-case material
    words.txt        word-ish patterns, \w material
    numbers.txt      digit classes, \d material
    regex.txt        dot/star/plus/class/anchor/alternation/group
    code.rs.txt      code-shaped lines (fn, let, ->, braces)
    code.py.txt      code-shaped lines, second language shape
    unicode.txt      multi-byte UTF-8 lines (Bangla + accents)
    crlf.txt         CRLF line endings — byte-exact, do not normalize
    empty.txt        zero bytes
    nonl.txt         final line with no trailing newline
    big_lines.txt    very long lines (buffer-boundary pressure)
    binary.bin       NUL bytes — binary detection / skip / explicit file
    ignore_me.log    ignore-rule material (.gitignore-style skipping)
    .hidden.txt      hidden file — skipped in recursion, searched if named
  cases/
    NN_name.sh       one behavior per file, numbered, run in order
  run_cases.sh       harness: runs every case, summarizes, exits nonzero on any FAIL
docs/
  TESTING.md         this file
```

Corpus rules:

- Fixtures are **committed and immutable during a test run**. A case
  that needs a scratch tree (recursion, hidden dirs, ignore files)
  builds it under `mktemp -d` and removes it via `trap`; it never
  writes into `tests/corpus/`.
- Keep fixtures **small and reviewable**. `many.txt`/`big_lines.txt`
  are the size exceptions and stay line-oriented so a diff is readable.
  Generated bulk data belongs to the benchmark job, not the corpus.
- **Byte-exact fixtures stay byte-exact.** `crlf.txt`, `nonl.txt`, and
  `binary.bin` must not be "fixed" by editors or line-ending
  normalization. If a fixture is regenerated, document the exact
  `printf` that produces it in the case that uses it.
- One fixture, one job. New behavior gets a new small fixture (or a
  scratch tree in the case) rather than overloading `hello.txt`, whose
  line numbers are asserted by several cases.
- Unicode fixture lines are searched as bytes/lines in Step 1; a case
  must not assume Unicode-aware case folding or character classes
  unless that behavior is explicitly in scope and named in the case.

## Cases harness

Each `tests/cases/NN_name.sh` is a standalone POSIX `sh` script:

- **Environment:** `PRG` = path to the built pirbaba-ripgrep binary.
  Cases run from the **repo root** and address fixtures as
  `tests/corpus/...`, so expected output contains those exact paths.
- **One behavior per file**, named for it:
  `01_literal_basic`, `04_ignore_case`, `08_regex_dot`,
  `19_recursive`, `23_stdin`, `29_no_trailing_newline`, …
  Numbering gaps are fine; never renumber existing cases (CI logs and
  bug reports cite them).
- **Sub-tests inside a case** each assert both channels:
  expected exit code **and** exact expected stdout (heredoc), compared
  byte-for-byte (`cmp` on files, or string equality where trailing
  newlines cannot matter). Prefer the file/`cmp` form for stdin,
  CRLF, binary, and no-trailing-newline cases, where `$(...)` command
  substitution would strip the very bytes under test.
- **Failure output is diagnostic, not decorative:** case name,
  sub-test name, expected vs actual exit code, expected vs actual
  stdout, and captured stderr. A FAIL line must be enough to
  reproduce the failure by hand.
- **Exit contract of a case script:** `0` = all sub-tests passed
  (`PASS <case>` printed), nonzero = at least one failure
  (`FAIL <case>` printed). A missing `PRG` is a harness failure and
  exits nonzero immediately — it must never look like a pass.
- Cases must not depend on each other, on test order, or on leftover
  state; each builds and cleans its own temp files.

The harness (`tests/run_cases.sh`, invoked by CI after the build):

1. Resolves `PRG` to an absolute path and exports it.
2. Runs `tests/cases/*.sh` in lexical (numeric) order from repo root,
   each under a timeout so a hung binary fails instead of stalling CI.
3. Prints one `PASS`/`FAIL` line per case plus a final
   `passed/total` summary; on failure, the case's own diagnostics are
   shown inline (no need to download artifacts to see what broke).
4. Exits nonzero if any case failed **or if zero cases ran** — an
   empty glob is a broken harness, not a green run.

Coverage map (Step 1): literal, no-match, `-n`, `-i`, `-F` fixed
string, `-c` count, `-l` files-with-matches, regex subset (dot, star,
plus, class, negated class, `^`/`$` anchors, alternation, group,
`\d`, `\w`), recursion, hidden skip, binary skip vs explicit binary
file, stdin, `--help`, no-trailing-newline, and the exit-code cases
below. A new flag or regex construct lands **with** its case file in
the same change; behavior without a case is unverified by definition.

## rg-diff in CI (ripgrep as oracle)

The cases above assert what we *believe* the output should be.
rg-diff checks that belief against real ripgrep:

- CI installs a **pinned** ripgrep version (recorded in the workflow)
  so an upstream release cannot change the oracle under us. Upgrading
  the pin is its own change, with the diff output reviewed.
- For each entry in a fixed **diff matrix** — (pattern, flags, path)
  triples over the corpus, covering the same surface as the cases:
  literal, `-n`, `-i`, `-F`, `-c`, `-l`, each regex construct,
  recursion over a scratch tree, stdin — CI runs both binaries with
  identical argv and compares:
  - **stdout byte-for-byte**,
  - **exit code exactly**,
  - stderr only for emptiness/non-emptiness (message wording is ours).
- **Ordering:** single-file and stdin entries compare directly.
  Recursive entries either require identical order (if the walker
  guarantees sorted traversal) or sort both outputs before comparing —
  whichever the implementation contract states; the choice is recorded
  here when the walker lands, and the stricter form is preferred.
- **Color/tty:** both binaries run with output piped (not a tty) and
  color disabled (`--color never` / `TERM=dumb` as applicable), so the
  comparison is about matches, not escape codes.
- **Known divergences:** a matrix entry that intentionally differs in
  Step 1 (e.g. unsupported regex construct, different binary-file
  message, no `.gitignore` support yet) is listed in an allowlist in
  the workflow with a one-line reason and the step that will close it.
  Allowlisted entries still run and still print their diff as a
  warning, so a *new* difference inside an allowlisted entry is
  visible. Anything not allowlisted that diffs **fails the job**.
- rg-diff is a **separate CI job** from the cases job: a red rg-diff
  with green cases means "we match our spec but not ripgrep" — exactly
  the signal this job exists to produce, and it must not be masked by
  merging the two.

## Exit-code tests

Exit codes are API; scripts and CI consume them. The contract,
mirroring ripgrep:

| Code | Meaning                                             |
|------|-----------------------------------------------------|
| 0    | At least one match (or `--help`/`--version` shown)  |
| 1    | No matches, no error                                |
| 2    | Error: bad usage, bad flag, bad pattern, unreadable/missing path |

Rules asserted by dedicated cases (`02_literal_nomatch_exit1`,
`24_no_args_exit2`, `25_bad_flag_exit2`, `26_missing_file_exit2`,
plus sub-tests inside other cases):

- **Match → 0, no match → 1**, for files, recursion, and stdin alike;
  empty file and empty stdin are no-match (`1`), not errors.
- **No arguments → 2**, empty stdout, usage on stderr.
- **Unknown flag → 2**, empty stdout, error on stderr. A flag that
  Step 1 does not implement must fail this way too — never be silently
  ignored.
- **Missing/unreadable path → 2**, with the path named on stderr.
  Mixed input (one good file with a match, one missing file) is the
  subtle case: ripgrep prints the matches **and** exits 2. Step 1
  adopts that rule; a case pins it so it cannot drift.
- **Invalid regex → 2** (unclosed class/group, dangling quantifier),
  empty stdout — a pattern error must not degrade into a literal
  search.
- **`--help` → 0**, help text on stdout, nothing on stderr.
- No other exit codes, ever: no `101`-style panics, no signal deaths
  on corpus input. A crash in any case is a FAIL with the signal
  reported by the harness, not a skipped test.

Every new error path added to the binary gets an exit-code sub-test in
the same change, and rg-diff's matrix includes the error entries so
the oracle confirms the code, not just our table.

## Selftest mode

`pirbaba-ripgrep --selftest` runs built-in checks inside the binary
itself — no corpus, no filesystem fixtures, no shell harness:

- **Purpose:** prove the compiled Pirbaba program's core machinery
  (literal matcher, regex-subset engine, line splitting, case
  folding, glob/ignore matching, integer formatting) works in the
  shipped binary, on any machine, without the repo. It is the smoke
  test a user can run after installing, and the first thing CI runs
  after building, before the cases.
- **Shape:** a table of small in-memory checks — input bytes, pattern,
  flags, expected match lines / count / boolean — executed through
  the same code paths as real searches (not a parallel toy
  implementation). Each check is tiny; functions stay small (the
  ≤ ~40-locals discipline applies doubly here: a selftest that
  miscompiles silently proves nothing).
- **Output contract:** one line per check group (`ok <group>` /
  `FAIL <group>: <detail>`), a final `selftest: N/N passed` summary,
  exit `0` only if every check passed, `2` otherwise. No match-style
  output, no dependence on argv beyond the flag itself.
- **Coverage:** literal hit/miss/substring, `-i` folding, each regex
  construct in the Step 1 subset plus its invalid-pattern rejection,
  anchors, CRLF and no-trailing-newline line splitting, empty input,
  binary (NUL) detection, glob match/miss, ignore-rule match/miss.
  When a construct or flag is added, its selftest checks land in the
  same change as its case file.
- **Limits, stated plainly:** selftest proves the engine, not the
  CLI. Argv parsing, walking, exit codes, and output formatting are
  covered by cases + rg-diff; a green selftest never substitutes for
  them, and CI runs all three.

## Benchmark job

Performance is measured, reported, and **not** a correctness gate:

- A **separate, non-blocking CI job** (scheduled and/or manually
  dispatched, plus on release tags) builds the binary, generates a
  deterministic corpus at job time (seeded generator: many files,
  mixed line lengths, known needle density — never committed), and
  times a fixed set of searches: literal rare/common, `-i`, regex
  subset pattern, recursive tree search, stdin stream. Real `rg`
  (same pinned version as rg-diff) runs the identical searches on the
  identical corpus as the reference.
- **Method:** warm-up run discarded, then repeated timed runs;
  report median wall time per search for both binaries and the ratio.
  Match counts are compared first — a faster run that finds fewer
  matches is a bug report, not a benchmark result.
- **Output:** a summary table in the job log / step summary
  (search, corpus size, pirbaba-ripgrep median, rg median, ratio).
  Numbers are recorded per release so regressions are visible across
  versions; CI runner noise means small deltas are not signal.
- **No hard threshold in Step 1.** The job does not fail on slowness;
  it fails only if a search errors, hangs past its timeout, or
  returns wrong match counts. A performance budget (e.g. "within N×
  of rg on the literal search") is set only after Step 1 numbers
  exist to base it on — inventing one now would be fiction.
- Benchmarks never run in the correctness jobs: timing noise and
  generated bulk data must not slow down or destabilize the cases /
  rg-diff / selftest signal.

## Adding a test (checklist)

1. Behavior named in one sentence; case file `NN_name.sh` created
   (next free number), `PRG` env, run-from-repo-root paths.
2. Fixture: reuse corpus if it fits without disturbing asserted line
   numbers; otherwise new small fixture or `mktemp -d` scratch tree
   with `trap` cleanup.
3. Sub-tests assert exit code **and** exact stdout; byte-sensitive
   checks use files + `cmp`, not command substitution.
4. Error paths get exit-code sub-tests; new flags/constructs also get
   selftest checks and an rg-diff matrix entry (or a named allowlist
   divergence with the step that closes it).
5. CI green on the exact commit — cases, rg-diff, selftest — is the
   only "done". Report the verdict with the run reference, pass or
   fail.
