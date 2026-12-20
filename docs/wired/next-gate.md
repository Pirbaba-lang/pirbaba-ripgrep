# Next gate — options after Step 5

> **For the user's decision at Gate 5. Nothing here starts on its own.**
> Naming one option revives no other program, and silence is an answer
> to respect, not a gap to fill with the next wave.

## Where Step 5 leaves us (state this before choosing)

- Step 4 closed CI-green at `8c2139b` (run 50592976351, Pirbaba 0.11.0):
  rg_diff 122/122 + 16/16, measured **6.0× slower (small) / 26.45×
  slower (large)** than upstream `rg`. That gap is measured, not hidden.
- Step 5's job was to move the model-only items (PCRE2 FFI, full
  Unicode, true streaming, SIMD/memchr) into the wired binary and
  remove the R1–R22 workarounds using Pirbaba 0.11 std APIs
  (`docs/gate-ledger.md`, `docs/wired/workaround-removal.md`).
- **Step 5 is not proven until CI is green on the exact Step 5 commit**
  and the gate-ledger checklist is ticked with evidence: workaround
  removal per-item CI-proven, streaming wired, Unicode wired,
  SIMD/memchr wired **and measured**, PCRE2 FFI/dlopen or honest
  exit 2, fuller type registry/flag surface. Written modules,
  standalone selftests, and this document are not that proof.
- Known open limits carried into any next step, whichever is chosen:
  - `-P`/PCRE2: dlopen probe resolves libpcre2-8 symbols, but std `dl`
    calls cap at 3 arguments while `pcre2_compile_8` takes 6 and
    `pcre2_match_8` takes 7 (candidate R28, unverified until CI;
    R29–R36 in `docs/wired/problems-r26.md` are likewise candidates).
    Until that ceiling moves, real `-P` cannot compile or match;
    honest exit 2 is the only correct behaviour.
  - R23–R25 were fixed in pirbaba-lang main but unreleased at Step 5
    launch; R26–R36 are unverified candidates, not findings
    (only R26–R28 are entered in `docs/PIRBABA_PROBLEMS.md` so far).
  - Speed parity with upstream was never promised by the roadmap;
    Step 4 measured, it did not guarantee.

## The options

### A. Speed step — close the measured gap (recommended if continuing)

- **Goal:** attack the 6.0× / 26.45× numbers with the wired
  memchr/SWAR scan actually in the hot path (newline scan + literal
  prefilter), then re-measure on the same corpus/method as
  `docs/BENCH.md`. Publish the new ratio either way.
- **In scope:** wire `swar_*` into the line loop (today only the
  whole-file prefilter gate calls `memchr_find`), profile where the
  remaining time goes (walk, read, regex verify, output), fix the
  top measured cost only — one bottleneck at a time, re-measure after
  each.
- **Gate:** CI green, rg_diff count does not drop, bench ratio stated
  plainly next to the Step 4/5 numbers. No "fast as rg" claim unless
  the measurement says so on a named machine; CI timings are smoke
  checks, not publishable ratios.
- **Risk:** codegen for mask arithmetic may eat the SWAR win; the
  honest outcome may be "2× better, still slower." That is a result,
  not a failure to hide.
- **Size:** ~20–30 agents (scan wiring, bench, audit), not 100 —
  the bottleneck is sequential measurement, not breadth.

### B. PCRE2 step — real `-P`, gated on Pirbaba FFI

- **Goal:** lookahead/lookbehind/backreferences via real libpcre2,
  or a documented, tested exit-2 surface if the platform cannot.
- **Blocked on:** Pirbaba std `dl` call arity (R28 candidate).
  This option cannot start honestly until either wider `dl_dak*`
  calls (≥7 args, 1:1:1) land in a released Pirbaba, or the user
  accepts a different linking route. Starting before that produces
  another probe, not an engine.
- **Gate:** `-P` patterns with lookaround/backreferences match
  upstream output in rg_diff, missing-library behaviour is exit 2
  with a clear message, and the shipped binary's linkage (dynamic
  PIE vs static) is CI-proven.
- **Size:** 20–30 agents once unblocked (with R17); 3-agent triage
  first to confirm the arity ceiling in the released std.

### C. Release step — package what exists, prove the install

- **Goal:** versioned release of the Step 5 binary with checksums
  read back and verified, completions/man page shipped, install
  instructions tested from a clean environment in CI — the same
  fresh-install gate Pirbaba itself is held to (`-h` works, binary
  runs outside the repo, no missing-std surprises).
- **Gate:** downloaded release artifact (not the build tree) passes
  the smoke suite; SHA256SUMS verified on read-back; parity matrix
  and README state the subset and the speed numbers as measured.
- **Note:** a release is not a 1.0 claim and not a parity claim.
  Version number is the user's call.
- **Size:** ~10–15 agents. Small, finishable, leaves a usable tool
  even if the program then parks.

### D. Parity step — remaining flag/type/Unicode surface

- **Goal:** close the next tranche of named divergences: fuller type
  registry wiring (`-t`/`-T`/`--type-list`/`--type-add` parser rows),
  remaining missing long flags from the flag audit, Unicode folding
  in `-i`/`-S` and `\p{...}` atoms in the live engine, streaming
  for stdin/`--pre` pipes.
- **Gate:** each flag lands with golden-output tests and rg_diff
  cases; the parity matrix shrinks by named rows, not by adjectives.
- **Risk:** breadth before the speed core — the recurring failure
  mode. Only choose this if daily-use coverage matters more than
  the measured gap.
- **Size:** ~30–50 agents, sequenced flag-family by flag-family.

### E. Park — stop here, keep the state

- **Goal:** none. Step 5's CI verdict and limits are reported, the
  repo stays as-is, no watchdog/schedule is created, and nothing
  resumes until the user names it again.
- **When this is right:** if the dogfood value (R1–R36 problems
  surfaced for Pirbaba) was the point, it has largely been extracted;
  Pirbaba's own gates may matter more than this clone's next tranche.

### F. Wider targets — Windows/macOS (not recommended yet)

- Only honest if Pirbaba's targets are run-verified on real
  Windows/macOS hardware; subset targets never run do not count.
  Until then this option would manufacture unverified claims.
  Listed so the refusal is explicit, not forgotten.

## Recommendation

**C first if a usable artifact is wanted soon; otherwise A.**
Release packaging (C) is small and proves the install path while
Step 5 is fresh. The speed step (A) is the only option that moves
the headline measured number. B waits on Pirbaba FFI arity — log it,
don't fake it. D only on an explicit breadth-over-speed ruling.
E is always available and costs nothing.

## Gate 5 report checklist (before any option starts)

1. CI verdict on the exact Step 5 commit — run ID, green or red.
2. rg_diff counts vs Step 4's 122/122 + 16/16 — no silent drop.
3. Measured speed vs Step 4's 6.0× / 26.45×, same corpus and method.
4. Gate-ledger checklist ticked per item with evidence, or the
   unticked items named as still model-only/unproven.
5. R26–R36 confirmed in CI or withdrawn as candidates; any new
   Pirbaba problems logged with minimal repros and agent counts.
6. Then the question to the user: **A, B (when unblocked), C, D,
   E — or stop?** Wait for the word.
