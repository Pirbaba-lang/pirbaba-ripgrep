# Contributing

How to land a change here. The *why* is in `docs/CHARTER.md`, the test
design in `docs/TESTING.md`, current parity in `docs/PARITY.md` — this
file is only the workflow, and does not repeat them.

## Before you start

- **One slice, named scope.** Work proceeds in numbered steps with a
  gate between them; the next step's direction is the owner's call.
  A bug fix or a missing case needs no permission. A new flag, engine
  feature, or anything that widens scope: agree it first, then build.
- **Core before breadth.** Finish and verify one capability before
  starting the next. Parallel breadth that jumps the ordered core is
  rejected even when each piece is useful on its own.
- **Check parity first.** Read the relevant row in `docs/PARITY.md`
  and `docs/flag-coverage.md` so you know whether the behaviour is
  wired, model-only, subset, or absent before you touch it.
- **License is not chosen yet** (see README). Small fixes are welcome;
  before a large contribution, confirm terms with the owner.

## Setup

Install Pirbaba and build as in the README's Build section, then:

```sh
./pirbaba-ripgrep -n needle tests/corpus
./pirbaba-ripgrep --selftest
```

Local runs are for debugging. **CI is the judge**: nothing is
"working" until the GitHub Actions run on the exact commit is green.
Say "unverified" until then, and report the verdict either way.

## Writing code

- **Banglish surface.** Sources are Pirbaba Banglish (`.prr`:
  `kaj`, `dhoro`, `jodi`, `ferot`, …), written idiomatically.
  English-surface shortcuts are out of scope — proving the Banglish
  surface can carry a serious tool is part of the point.
- **Small functions.** Well under ~40 locals, at most 6 argument
  words. Need more state? It goes in an explicit state buffer passed
  as an argument, not in more locals or hidden globals. (This is a
  correctness rule, not style: see the P9 constraint in
  `docs/ARCHITECTURE.md`.)
- **Unique module prefix.** Each `src/*.prr` file owns a function-name
  prefix (`walk_`, `lit_`, `glob_`, …) so modules compose without
  collisions. A new module picks a fresh prefix and documents its
  state-buffer layout at the top of the file.
- **Bytes, not text.** Patterns, paths, and file contents are
  `(address, length)` byte buffers. Do not assume NUL termination or
  UTF-8 validity except where the code already establishes it.
- **Wired beats modelled.** A standalone `src/st*_*.prr` or model
  module proves an idiom; it is not a feature. A feature counts when
  it is reachable from `src/main.prr` on the real search path and a
  `scripts/verify_*.sh` / rg-diff case exercises it through the
  binary. Never describe model-only work as shipped.
- **No silent fakes.** Unsupported behaviour fails loudly (error on
  stderr, exit 2), the way `-P` lookaround does today. Accepting a
  flag and ignoring it is a bug.

## When Pirbaba is the problem

This repo dogfoods Pirbaba; gaps found here are findings, not
inconveniences to route around quietly.

1. Log it in `docs/PIRBABA_PROBLEMS.md` with a minimal repro and the
   Pirbaba version, per `docs/PROBLEMS_PROTOCOL.md`.
2. Label any workaround in code with the problem ID; remove the
   workaround in the same change that verifies the upstream fix.
3. Do not patch the compiler or vendor a modified std here. Fixes
   land in `pirbaba-lang`, verified by its own gates.

## Tests for every change

Behaviour without a case is unverified by definition. In the same
change as the code:

- a case asserting **exact stdout and exact exit code** (0 match /
  1 no match / 2 error), stderr kept separate — see `docs/TESTING.md`
  for the harness rules and the adding-a-test checklist;
- an rg-diff entry against real `rg`, or a named known-divergence
  with the step that will close it — never a loosened comparison;
- selftest checks when a regex construct or core idiom is added;
- byte-sensitive fixtures (CRLF, binary, no trailing newline) stay
  byte-exact; scratch trees are built under `mktemp -d`, never
  written into `tests/corpus/`.

Speed claims follow `docs/bench-method.md`: state workload, gate
result, runs, statistic, machine/CI, and versions — or do not quote
the number. Correctness first; a faster wrong answer is a bug.

## Docs move with code

If your change alters a flag or output format, update in the same
change: `docs/CLI.md`, `docs/PARITY.md`, `man/prg.1`, and
`completions/` where they cover it. A parity row that overstates
what the binary does is treated as a bug in the change.

## Submitting

Keep the change consolidated — one coherent slice, not a spray of
guesses. The description states, plainly:

- what changed, in user-visible terms;
- how it was verified (CI run, cases/rg-diff added), or "unverified";
- what is **not** done or not proven, named explicitly;
- any Pirbaba problem found, with its log ID.

Written is never counted as working, and file/line counts are never
reported as progress. The owner's eyes on the running tool are the
final gate; green CI does not replace them.
