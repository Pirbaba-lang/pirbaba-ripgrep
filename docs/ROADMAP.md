# pirbaba-ripgrep — Roadmap

A clone of [ripgrep](https://github.com/BurntSushi/ripgrep) (`rg`), written in
**Pirbaba Banglish** (`.prr` source). This document is the plan, not a promise:
every step below is **gated**. No step starts until the previous step's gate is
checked and the user explicitly names the next step. Naming one step revives
no other, and a don't-stop order on another program does not move this one.

## Ground rules (all steps)

- **Language:** Pirbaba Banglish only for the clone's own code. English/Bangla
  parity is Pirbaba's concern; this repo dogfoods the Banglish surface.
- **Proof:** GitHub Actions CI is the judge. No local build/test/compile is
  claimed as proof. A step is "done" only when CI is green on the exact commit
  *and* the step's own acceptance checks below pass in CI.
- **Honest limits:** written is never counted as working. Where Pirbaba's std
  lacks something (at Step 1 start: no `readdir`, no regex, no `mmap` in std),
  the gap is logged as a Pirbaba problem for the Pirbaba creator chat — not
  papered over with a silent workaround that pretends parity.
- **Compiler-safety limits (learned the hard way):** max 6 argument words per
  function, functions kept small (under ~40 locals — the P9 silent miscompile
  was a 114-local function), no mutable globals, state passed explicitly as a
  buffer address (`songkhya`), unique function-name prefix per file.
- **Parity reference:** upstream ripgrep behaviour is the spec. Where we
  deliberately diverge (subset regex, missing flags), the divergence is named
  in the parity matrix, never hidden.
- **Gate discipline:** at each gate, report (1) what CI proved, (2) what is
  still missing or unproven, (3) the proposed next step — then **ask the user**
  and wait. The user may reorder, shrink, or stop the program at any gate.

---

## Step 1 — Core subset (current)

**Goal:** a working `rg`-shaped tool for the common case: search files for a
pattern and print matching lines, fast enough to be honest about it.

In scope:

- CLI: pattern + optional paths from `jukti_gona()` / `jukti(i)` argv.
- Literal search and a **regex-subset engine written in Pirbaba** (the subset
  is defined in the parity matrix — e.g. literals, `.`, `*`, `+`, `?`,
  character classes, anchors; whatever ships is listed, whatever doesn't is
  listed as missing).
- File reading via std (`fail_poro`, `fail_ache`) and line-by-line matching
  with `path:line:content` output; exit codes matching `rg` (0 = match,
  1 = no match, 2 = error).
- Recursive directory walk — std has no `readdir`, so this probes the raw
  `getdents64` syscall route inside `onirapod { }`. **Unproven until CI runs
  it**; if the probe fails, Step 1 ships file-list search only and recursion
  becomes a logged Pirbaba std gap, not a faked feature.
- Basic flags that cost little: line numbers, count, files-with-matches,
  ignore-case, fixed-strings — only those actually implemented and tested.
- Parity matrix doc: feature-by-feature against upstream `rg`, with
  done / partial / missing stated plainly.
- CI: build with Pirbaba, run the test suite (fixture files + expected
  output), on every push.

Out of scope for Step 1: `.gitignore` handling, glob/type filters, context
lines, replace, parallelism, `mmap`, PCRE2, colour/TTY polish beyond the
basics, Windows/macOS targets.

**Gate 1 — ask the user:** CI verdict on the exact commit; parity matrix as
shipped; recursion probe result (proven or gap-logged); known divergences.
Propose Step 2 and wait for the user's word.

---

## Step 2 — `.gitignore` + glob + types

**Goal:** search a real repo the way `rg` does — respecting ignore rules
instead of drowning in `target/` and `.git/`.

In scope:

- `.gitignore`, `.ignore`, and global gitignore parsing, including negation
  (`!pattern`), directory-only patterns (`build/`), anchored vs unanchored
  patterns, and nested ignore files per directory.
- Hidden-file and binary-file handling matching `rg` defaults, with
  `--hidden`, `--no-ignore`, `--text` / `-a` style overrides.
- Glob filters: `-g/--glob` include/exclude, `--iglob`.
- File-type filters: `-t/--type` and `-T/--type-not` for a built-in type
  table (rust, py, js, … — the table's coverage stated honestly vs upstream's
  full list), plus `--type-list`.
- Ignore-rule correctness tests: fixture trees where the expected file set is
  known, checked in CI.

Risks: ignore semantics are subtle (precedence between nested files, global
vs local, whitelisting inside ignored directories). Tests must cover the
tricky cases, not just the happy path.

**Gate 2 — ask the user:** CI verdict; ignore/glob/type parity vs upstream,
including cases we still get wrong; any Pirbaba std gaps hit. Propose Step 3
and wait.

---

## Step 3 — Context + replace

**Goal:** the output-shaping features people use daily.

In scope:

- Context lines: `-A/--after-context`, `-B/--before-context`,
  `-C/--context`, with `--` group separators and correct merging of
  overlapping context groups.
- Replace: `-r/--replace` with capture-group references (`$1`, `$0`, named
  groups if the Step 1 engine supports them — if not, that limit is stated
  and named-group support is scoped explicitly here).
- `--only-matching` (`-o`), `--max-count` (`-m`), `--max-depth`,
  `--files` listing mode, `--count-matches` if cheap.
- Match highlighting / colour control (`--color auto|always|never`) and
  `--heading` / `--with-filename` / `--no-filename` output shapes.
- JSON output (`--json`) if the Pirbaba JSON support (dogfood problem P2,
  since fixed in Pirbaba) holds up under CI tests here.

Risks: context merging and replace-with-captures both stress the regex
engine's match-span bookkeeping; a span bug corrupts output silently, so
golden-output tests are mandatory for every flag added.

**Gate 3 — ask the user:** CI verdict; output parity on golden fixtures;
replace/context edge cases still divergent. Propose Step 4 and wait.

---

## Step 4 — Parallel + mmap probe

**Goal:** speed, measured — not claimed. This step exists only if Steps 1–3
are correct; parallelism over a wrong search is worthless.

In scope:

- **Benchmark first:** a repeatable bench corpus (large tree, known match
  counts) run in CI, comparing our binary against upstream `rg` on the same
  corpus. Publish the numbers either way — including if we lose badly.
- Parallel directory walk + search across Pirbaba threads, with
  deterministic output ordering where `rg` guarantees it (or the divergence
  named where it doesn't).
- **`mmap` probe:** std has no `mmap`; probe the raw `mmap` syscall via
  `systemcall(...)` inside `onirapod { }`, with the same honesty rule as the
  Step 1 `getdents64` probe — proven in CI or logged as a Pirbaba gap.
  Fallback stays buffered file reads.
- Memory discipline: bounded buffers, no whole-corpus residency; large-file
  and binary-file behaviour tested, not assumed.

Risks: thread-safety of Pirbaba std under real load is itself a dogfood
question; races here are Pirbaba problems to log with minimal repros, not
bugs to hide with retries or sleeps.

**Gate 4 — ask the user:** CI verdict; measured bench numbers vs upstream
(same corpus, same machine class, stated plainly); mmap probe result;
threading gaps logged. Propose Step 5 and wait.

---

## Step 5 — PCRE-ish extras

**Goal:** close the remaining feature gap where it's worth the cost — chosen
by the user at Gate 4, not assumed.

Candidate scope (pick at the gate, not all by default):

- Regex depth: lookahead/lookbehind, backreferences, non-greedy quantifiers,
  word boundaries (`\b`, `-w`), multiline mode (`-U/--multiline`,
  `--multiline-dotall`), Unicode classes — each is engine work with its own
  correctness tests; "PCRE-ish" means the subset we actually implement and
  prove, never a `-P/--pcre2` flag that silently approximates.
- `--pre` preprocessor, `--search-zip` (`-z`) for compressed files, if
  Pirbaba std/process support makes them honest.
- Config file support (`RIPGREP_CONFIG_PATH` equivalent), shell completions,
  man page.
- Release packaging: versioned release with checksums read back and verified,
  install instructions tested from a clean environment in CI.
- Wider targets (Windows/macOS) only if Pirbaba's targets are run-verified
  there — subset targets that were never run do not count.

**Gate 5 — ask the user:** CI verdict; final parity matrix; measured speed;
what remains missing and whether it matters. The user decides: release,
continue, or park. No 1.0 claim without the user's ratification — the same
rule Pirbaba itself lives under.

---

## What this roadmap deliberately does not promise

- Full upstream parity. ripgrep is years of work; this clone closes the gap
  step by step and names what is still open at every gate.
- Speed parity with upstream. Step 4 measures; it does not guarantee.
- Any step starting on its own. Each gate ends with a question to the user,
  and silence is an answer to respect, not a gap to fill with the next wave.
