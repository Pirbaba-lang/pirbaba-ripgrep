# pirbaba-ripgrep — Project Charter

## Ki eta / What this is

`pirbaba-ripgrep` is a clone of [ripgrep](https://github.com/BurntSushi/ripgrep)
(`rg`) written in **Pirbaba**, in the **Banglish** surface of the language
(`.prr` sources: `kaj`, `dhoro`, `jodi`, `jotokkhon`, `ferot`, `songkhya`,
`lekha`, …). It is not a toy and it is not a benchmark demo. It is a real,
speed-critical command-line tool — the kind of program where every wasted
allocation, every slow syscall path, and every missing standard-library piece
shows up immediately — built to put Pirbaba under load it cannot fake its way
through.

The reference ripgrep source is kept locally for parity study. The goal is
behavioural parity on a growing, honestly-measured subset of `rg`, not a
line-by-line port: Pirbaba code written the Pirbaba way, judged against `rg`'s
observable behaviour.

## Keno / Why: dogfooding Pirbaba where it hurts

Pirbaba's standing bars are: **fast as C, memory-safe as Rust, compile fast
as Go, English = Bangla = Banglish 1:1:1**. Those bars were proven so far
mostly on benches and on the compiler itself. A compiler is a forgiving
workload: it can be correct and still hide a weak standard library.

ripgrep is the opposite workload:

- **Hot inner loop.** Searching is scanning bytes. If Pirbaba's generated code
  or its string/byte handling is slow, the tool is slow, and there is nowhere
  to hide — `rg` on the same tree is the comparison, on the same machine.
- **Filesystem reality.** Recursive directory walking, ignore rules, binary
  detection, huge files, unreadable files, symlinks, FIFOs. A search tool
  meets every ugly corner of the OS in its first week.
- **Pattern engine.** Regex is a compiler inside the tool. Building one in
  Pirbaba exercises the language the way building Pirbaba itself did, but with
  a public, unforgiving spec: patterns either match what `rg` matches or they
  do not.
- **CLI surface.** `rg` has hundreds of flags and exact output conventions
  (exit codes, `--json`, context lines, colour, column numbers). Parity is
  checkable mechanically, flag by flag.

Every gap this project hits in Pirbaba — a missing std function, a slow code
path, a compiler bug, an awkward API — is a finding, not an inconvenience to
work around quietly. That is the point of the exercise: **the tool is the
test; Pirbaba is what is being tested.**

## Dui repo, ek problem-flow / Two repos, one problem flow

This project and the Pirbaba compiler live in two separate repositories:

| Repo | Role |
| --- | --- |
| `pirbaba-ripgrep` (this repo) | The clone. Written in Pirbaba Banglish. Public. |
| `pirbaba-lang` | The Pirbaba compiler + standard library. |

The flow between them is fixed and one-directional per problem:

1. **Hit it here.** A problem is discovered while building or running the
   clone: a missing std capability (e.g. directory reading, regex, mmap), a
   compiler miscompile, a performance cliff, an API that forces unsafe code
   where safe code should do.
2. **Log it here.** The problem is recorded in this repo with a minimal
   reproduction: what was attempted, what Pirbaba did, what was expected, and
   the workaround (if any) used in the clone. Workarounds are labelled as
   workarounds in the code, never silently normalised.
3. **Send it there.** The problem is reported to the Pirbaba creator side with
   a right-sized agent recommendation — small std gap, compiler bug, and
   silent miscompile are different sizes of work and are priced differently.
4. **Fix it there.** The fix lands in `pirbaba-lang` (compiler or std), with
   Pirbaba's own verification: local suite, bootstrap byte-identity
   (stage2 == stage3), and speed/compile-speed reverify.
5. **Remove the workaround here.** Once a Pirbaba release carries the fix,
   the clone deletes the workaround and uses the real capability. A workaround
   that outlives its fix is debt and is treated as a bug in this repo.

What this flow forbids:

- **No private Pirbaba forks.** The clone never carries a patched compiler or
  a vendored, modified std. If the clone needs it, Pirbaba gets it properly.
- **No silent workarounds.** Routing around a Pirbaba gap without logging it
  defeats the entire purpose of the project.
- **No fixing Pirbaba from inside this repo.** Compiler/std changes belong to
  `pirbaba-lang`, verified by Pirbaba's own gates. This repo's job is to find
  and precisely report, not to patch.

Known gaps at charter time (Step 1): Pirbaba std has no directory-reading
(readdir) API, no regex engine, and no mmap; `argv` access is via the raw
Banglish builtins `jukti_gona` / `jukti` inside `onirapod` blocks; recursive
walking may need a raw `getdents64` syscall route, which is unproven. These
are the first entries in the problem flow, not surprises to discover later.

## Prottek step-e gate / A gate at every step

Work proceeds in numbered steps. Each step has a named scope, and **the next
step's direction is the user's call at the gate** — this project does not
choose its own roadmap past the current step.

Every step closes with a gate report that states, plainly:

- **What was built** — the actual capability, in user-visible terms.
- **What was verified, and how** — CI verdicts on the exact commit (GitHub
  Actions is the judge for this repo; no local build is ever claimed as
  proof), parity checks against `rg`, and measured numbers where speed is
  claimed.
- **What is not done / not proven** — named explicitly. Written is never
  counted as working; agent counts, file counts, and line counts are never
  reported as progress.
- **Pirbaba problems found** — each one logged per the problem flow above,
  with its size recommendation.
- **The next-step choice** — options with trade-offs, brought to the user.

A step that cannot pass its gate does not get papered over with breadth. It
stays open, the blocker is named, and the user decides.

## Sotyo speed bar / The honest speed bar vs `rg`

`rg` is one of the fastest search tools ever shipped, written in Rust with
years of SIMD and memchr optimisation. Pretending parity on day one would be
dishonest, and this charter forbids it.

The speed rules:

- **Measure, then claim.** Any speed statement in this repo comes from a
  recorded measurement: same machine, same corpus, same query, `rg` version
  named, our binary named, warm/cold cache stated. No measurement, no claim.
- **Report the ratio, including when it is bad.** "3.2× slower than `rg` on
  literal search over corpus X" is a valid, publishable result. It tells the
  Pirbaba side exactly where to work. A vague "fast" is not a result.
- **Per-workload, never one number.** Literal search, regex search, recursive
  walk of a large tree, and single-file search are different workloads with
  different bottlenecks. Each is reported separately; no single geomean is
  allowed to hide a workload that crosses into unusable.
- **Correctness before speed, always.** A fast wrong answer is a bug, not a
  benchmark. Speed work never trades away parity: if an optimisation changes
  output, it does not ship.
- **The bar rises by step.** Early steps may be slower than `rg` and say so.
  The long-term bar is the Pirbaba bar itself — fast as C-class tools, with
  `rg` as the concrete yardstick — approached by closing measured gaps, in
  the order the measurements dictate, not by declaration.

The same honesty applies to compile time: Pirbaba's "compile fast as Go" bar
means this repo's build time is also a measured, reported number.

## Age core, pore breadth / Sequence: core before breadth

The standing lesson from Pirbaba's own history: breadth before core is how a
project looks busy while its gates stand still. This project sequences the
other way.

**Core first** — the smallest thing that is actually a search tool:

1. Argument handling (`argv` via `jukti_gona` / `jukti`) and exit codes.
2. Literal string search in a single file, correct line output.
3. Recursive directory walking (however the readdir gap is resolved through
   the problem flow), with sane handling of unreadable entries.
4. A regex-subset engine in Pirbaba, with a parity matrix against `rg`
   defining exactly which pattern features are in and which are out.
5. Binary-file detection and the basic output conventions users script
   against.

**Breadth later** — only after the core is correct and measured: the long
tail of `rg` flags, ignore-file semantics (`.gitignore`, `.rgignore`),
`--json` output, context flags, colour/tty behaviour, encodings, compressed
files, and the rest of the surface. Each breadth item enters through a step
gate, with its parity check defined before it is built.

Within a step, the same rule applies at smaller scale: finish and verify one
capability before starting the next. Parallel breadth that jumps the ordered
core is a violation even when each piece is individually useful.

## Standing laws inherited by this repo

- **CI is the judge.** No local builds, linters, or tests are claimed as
  proof; GitHub Actions verdicts on the exact commit are reported the moment
  they are checked, pass or fail.
- **Push once, push whole.** Work is consolidated; CI fixes go in one fix
  round, not a spray of guesses.
- **Claim only what is proven.** "Unverified" is said out loud until CI is
  green and parity is measured.
- **Banglish is the surface.** Sources are Pirbaba Banglish (`.prr`), written
  idiomatically — this repo exists partly to prove the Banglish surface can
  carry a serious tool, so English-surface shortcuts are out of scope.
- **Small functions, explicit state.** Pirbaba's current limits are respected
  as design constraints, not fought: functions stay small (the P9 silent
  miscompile came from a 114-local function), argument counts stay within
  the language limit, and state is passed explicitly rather than hidden in
  mutable globals.
- **The user's eyes are the final gate** for behaviour and feel. Green CI
  does not replace running the tool and judging it.

## Step 1 (current)

Step 1 establishes the foundation: the parity matrix against `rg`, the
regex-subset engine design in Pirbaba, literal search, file search, and the
recursion probe (can Pirbaba walk a directory tree today, and if not, exactly
what must Pirbaba gain?). Its gate report will name what works, what is
measured, which Pirbaba problems were found and sent, and the options for
Step 2 — for the user to choose.
