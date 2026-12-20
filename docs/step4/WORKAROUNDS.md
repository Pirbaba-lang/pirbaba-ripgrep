# Step 4 — R1–R22 workaround removal checklist (Pirbaba 0.11 gate)

Purpose: when Pirbaba **0.11 is released**, remove every workaround this
repo carries for problems R1–R22 (logged in `docs/PIRBABA_PROBLEMS.md`),
one item at a time, and prove each removal. A workaround that outlives
its fix is debt (`docs/CHARTER.md` step 5); a workaround removed before
its fix is in a **released** binary is a regression. This file is the
checklist that keeps those two errors apart.

Status at writing: **nothing below is checked.** All R1–R22 workarounds
were written against Pirbaba v0.10.1. Fixes reported on an unreleased
branch, in a local build, or in a creator-chat report do **not** tick
any box here — only the released 0.11 binary, verified as in §1, does.

---

## 1. The 0.11 release gate (applies before any removal)

No item in §3 may be started until every box here is ticked, in order:

- [ ] Pirbaba 0.11 is a published release (not a branch, tag-only
      snapshot, or local build), and its exact version string, release
      commit, and artifact checksum are recorded in the change that
      first bumps this repo to it.
- [ ] This repo's CI installs that released 0.11 artifact — the same
      artifact a user would install — and the CI log shows the 0.11
      version. CI must not silently fall back to v0.10.1 or to a
      from-source build; if the installer cannot pin 0.11, stop and log
      that as a new problem instead of proceeding.
- [ ] Baseline first: with **no workaround removed yet**, CI is green
      on 0.11 (build, `--selftest`, case suite, `rg_diff` parity suite,
      Step 3 cases/JSON check). Record the run ID and the parity count.
      If the untouched tree already fails on 0.11, that failure is a
      0.11 regression report, not a reason to start deleting code.
- [ ] Bench baseline on 0.11 with workarounds intact is recorded
      (same corpora/fixtures as the Step 3 numbers in `docs/BENCH.md`),
      so each removal's speed effect is measured, not asserted.
- [ ] For each R-item, the 0.11 release notes / creator-chat report
      explicitly claim the fix. An item 0.11 does not claim stays
      untouched and keeps its workaround, however related fixes look.

## 2. Rules for every removal

1. **Repro flips first.** Before deleting anything, run the item's
   minimal repro from `docs/PIRBABA_PROBLEMS.md` against released 0.11
   and show it now behaves as "Expected" said. If the repro still
   fails, the item is not fixed in 0.11: keep the workaround, append
   the dated result to the R-entry, and move on. Do not "remove and
   see".
2. **One item per change.** Each R-item's removal is its own commit
   (related items named as one slice in the log — R1/R5/R12,
   R7/R13, R11/R18 — may share a change only if the repro for each
   flipped individually). A red CI then names exactly one removal.
3. **Delete, don't bypass.** Removal means the workaround code, its
   helper functions, and any marker comment are deleted and replaced
   by the real 0.11 capability — not left in place behind a flag,
   and not kept "just in case" without a logged reason.
4. **Parity is the judge.** After each removal: full case suite,
   `rg_diff` parity (count must not drop below the §1 baseline),
   `--selftest`, and Step 3 cases/JSON check, all green in CI on the
   exact commit. Written is not verified; local runs are not the gate.
5. **Speed claims are measured.** Items marked *(speed)* below also
   re-run the bench fixtures; report the ratio vs `rg` before/after.
   A removal that makes search materially slower is reported as such
   and needs an explicit decision, not a silent merge.
6. **Close the log entry.** Only after 1–5: append to the R-entry in
   `docs/PIRBABA_PROBLEMS.md` the fix version (0.11), the removal
   commit, and the green CI run; mark it `VERIFIED` per
   `docs/PROBLEMS_PROTOCOL.md`. Entries are never deleted or rewritten.
7. **New breakage = new problem.** Anything 0.11 breaks or any gap
   found while removing gets a fresh R-number (R23+) with a minimal
   repro, sent to the creator chat. Never fold it into an old item to
   make the checklist look complete.

## 3. Per-item checklist

### Compiler / diagnostics — verify the fix, then drop the defensive shape

- [ ] **R7 — Bitwise/shift operators** *(speed)*. Repro: `a | b`,
      `a & b`, `a ^ b`, `1 << n` compile and compute correctly in
      Banglish on 0.11 (include shift-by-0, shift-by-31, negative
      operands). Then delete the arithmetic pow2 division/modulo
      bit set/test helpers and subtraction-xor tricks; use real
      operators at every site. Verify: class-bitmap/NFA closure tests
      and full suite green; bench re-run.
- [ ] **R8 — Assembler error on ordinary while-loops** (HIGH).
      Repro: the two original functions (`bahir_lekho_fd`,
      `st6x_ongko_gona` shapes: while + nested branch + early return +
      `systemcall`; `while 9 < n { n = n / 10 }`) compile on 0.11, or
      fail with a located diagnostic. Then restore the natural
      iterative forms where the recursive rewrites exist only for R8,
      one function at a time. Verify: output/itoa behaviour unchanged
      (case suite + selftest), no stack-depth regression on large
      output.
- [ ] **R9 — Error positions unmapped**. Repro: plant a deliberate
      error in a spliced module; 0.11 reports original
      `file:line:col` (and ideally a snippet), not expanded-source
      coordinates. Then retire `scripts/check_modules.sh` from CI
      (keep it only if it still catches something the compiler does
      not — say what, in the commit). Verify: CI still fails loudly
      on a planted error in a scratch change before the script goes.
- [ ] **R10 — Reserved names fail cryptically**. Repro: variables
      named `arg`, `na`, `thik`, `doirgho`, `out`, `left`, `right`
      each produce a diagnostic naming the reserved word (or are
      accepted where 0.11 says they should be). No code removal is
      forced — existing renames may stay — but the rename-only
      convention is dropped from new code, and any comment blaming
      R10 for a name is deleted. Verify: repro diagnostics quoted in
      the closing log entry.
- [ ] **R21 — Assembler error on literal-left comparison** (HIGH).
      Repro: `jodi 90 < cp { ... }` and `jodi 65 <= c { ... }`
      compile and branch correctly on 0.11, including in a large
      spliced program, not only standalone. Then the "never write
      literal-left" rule is lifted; swapped comparisons may be
      restored to natural form where readability gains, but a mass
      scripted un-swap is **not** required and must not be done
      blind — each touched site is reviewed. Verify: full suite +
      `rg_diff` green; boundary cases (equal, ±1) covered.
- [ ] **R22 — Expanded-source size limit** (HIGH). Repro: a main
      including all Step 3 selftest modules (the ~52k expanded-line
      shape that failed at module 92) compiles on 0.11, or fails with
      a stated limit and a located error. Then fold the Step 3
      selftests back into the main `--selftest` path and retire the
      per-module binary runner (`scripts/run_st3_selftests.py`) from
      CI. Verify: selftest count in CI equals the sum previously run
      per-module — no module silently dropped in the fold-back.

### std gaps — replace raw syscalls / hand-rolled code with the 0.11 API

For each: confirm the 0.11 API exists in the **released** std with
1:1:1 (English/Bangla/Banglish) naming, use the Banglish form in this
repo, and delete the raw route. If 0.11 ships only part of an API
(e.g. listing without entry types), remove only the covered part and
keep the rest labelled.

- [ ] **R1 — No readdir**. Replace raw `getdents64` (217) +
      `O_DIRECTORY` + hand-parsed `linux_dirent64` in `src/walk.prr`
      with the std directory-listing API. Verify: recursive search,
      hidden-file skipping, unreadable-directory and empty-directory
      cases; `rg_diff` unchanged.
- [ ] **R5 — No stat**. Replace raw `stat` syscall + mode-bit parsing
      (`stat_mode()` and callers) with the std stat API. Verify:
      file-vs-directory decisions, `--sort` by modified/accessed,
      `--max-filesize`, explicit-file vs recursive paths.
- [ ] **R12 — lstat / d_type / symlink loop protection** (extends
      R1/R5). Replace hand-parsed `d_type`, `stat`/`lstat` struct
      offsets, and dev/ino extraction with the std equivalents.
      Verify: `--follow` on symlinked files/dirs, symlink-loop case
      terminates, dangling symlink behaviour matches `rg`.
- [ ] **R3 — No mmap / streaming read** *(speed)*. Replace the
      growing-buffer whole-file read and the raw-syscall mmap route
      with the std mmap/chunked-reader API, whichever 0.11 ships;
      keep the ≥1 MiB mmap threshold behaviour unless bench data says
      otherwise. Verify: huge-file case, no-trailing-newline, binary
      detection, `-j` parallel output identical; bench re-run with
      memory use noted. If 0.11 ships mmap but no streaming reader,
      whole-file fallback for small files stays and the log entry
      says so — R3 closes only for the shipped half.
- [ ] **R4 — argv raw pointers only**. Replace `jukti_gona()` /
      `jukti(i)` byte loops and the `arg_ptr`/`arg_len`/`arg_eq`
      helpers with the std args API. Verify: no-args exit 2, bad-flag
      exit 2, patterns starting with `-`, non-UTF8 argument bytes
      (behaviour must not silently change), `--help`.
- [ ] **R15 — No env API**. Replace hand-reading `/proc/self/environ`
      with the std getenv API. Verify: `RIPGREP_CONFIG_PATH`,
      `HOME`/`XDG_CONFIG_HOME` global-ignore lookup, `--no-config`,
      unset vs set-but-empty variables.
- [ ] **R18 — No isatty**. Replace raw `ioctl` TCGETS with the std
      terminal API. Verify: `--color auto` colours on a tty and not
      when piped (CI captures both), `--color always/never`
      unaffected.
- [ ] **R11 — No SIGPIPE / signal API**. Replace manual `-EPIPE`
      handling in the output buffer with the std signal route 0.11
      documents (ignore/handle), keeping the observed contract:
      piping to `head -1` stops search promptly and exits 0.
      Verify: broken-pipe case under `head`, large-output-to-closed-
      pipe does not hang or spin, exit codes unchanged.
- [ ] **R20 — No fork/exec/pipe process API**. Replace raw syscalls
      57/59/22/33/61 and manual `PATH` search behind `--pre` / `-z`
      with the std process API. Verify: `--pre` with a real
      preprocessor, `-z` on a compressed fixture, missing
      preprocessor = honest error exit (not a hang, not empty
      success), child failure propagation, no zombie processes.
- [ ] **R13 — No memchr / SIMD byte scan** *(speed)* (extends R7).
      Only after R7 is verified: adopt the std memchr (or word-at-a-
      time scan) in the literal-search hot path; keep
      Boyer-Moore-Horspool + required-literal prefilter if bench data
      still favours them — those are algorithms, not workarounds.
      Verify: bench fixtures before/after, no-match and match-heavy
      corpora, correctness on patterns at buffer boundaries.
- [ ] **R19 — No Unicode tables**. Replace ASCII + Latin-1 folding
      and the `>=128` word-byte subset with std Unicode
      folding/classes. Verify: `-i`/`-S` on non-Latin-1 text,
      `\p{L}`/`\p{N}`, `\w`/`\b` around multibyte characters,
      `rg_diff` Unicode cases; update `docs/PARITY.md` and README
      honest-limits wording in the same change — the subset claim
      must not outlive the subset. If 0.11 tables are partial, name
      the remaining subset exactly instead of closing R19.
- [ ] **R17 — No dlopen/FFI for libpcre2**. Only if 0.11 ships a
      documented dynamic-loading (or extern-linking) story that works
      in the released-binary build: link libpcre2-8, make `-P`
      lookaround/backreferences actually search, and delete the
      "PCRE2 unavailable" exit-2 path. Verify: `-P` lookahead/
      backreference cases vs `rg -P`, behaviour when libpcre2 is
      absent at runtime (honest error, never a crash or fake match),
      CI no longer merely probes `ldconfig`. If 0.11 does not ship
      this, R17 stays open and the exit-2 honesty stays — that is a
      correct outcome, not a failed checklist.

### Design-shaped items — remove only on proven parity, never on hope

- [ ] **R2 — No regex in std**. The in-repo Thompson NFA
      (`src/rx_engine.prr`) is deleted **only if** 0.11 std regex
      covers the documented subset in `docs/REGEX_SUBSET.md`
      (classes, anchors, alternation, counted repetition, POSIX
      classes, `\b\B\A\z`, inline flags, named/non-capturing groups,
      lazy quantifiers) at equal-or-better bench speed. Otherwise
      the engine stays, R2 stays open or closes as "std regex exists
      but subset/speed insufficient" with the measured gap logged —
      deleting a working engine for an unproven one is forbidden.
      Verify either way: full regex case suite + `rg_diff` + bench.
- [ ] **R14 — No capture/priority span API** (extends R2). Replace
      the anchored re-scan span search (`rx_find_span`, O(n²) worst)
      with leftmost-first capture spans from std regex (or a span API
      on the in-repo engine if R2 stays). Verify: `-o` output vs `rg`
      on alternation/lazy/nested-group patterns, `-r` capture
      expansion, `--json` match offsets; the known capture-span
      subset wording in README/PARITY updated to match reality.
- [ ] **R6 — No mutable globals**. If 0.11 documents mutable
      global/static state (or explicitly blesses the state-buffer
      pattern as the intended design): in the first case, migrate
      the offset-addressed state buffer to real globals in small,
      separately-verified slices; in the second, close R6 as
      answered-by-design and delete comments calling the pattern a
      workaround. Verify: full suite after each slice; function
      sizes stay small (the P9-adjacent risk R6 noted does not come
      back through giant functions).
- [ ] **R16 — Thread worker state sharing** (extends R6). If 0.11
      documents scoped threads / safe shared state: replace
      per-worker state clones and recompiled program scratch with the
      documented sharing where it is actually safe, keeping
      deterministic sorted merge. Verify: `-j1` vs `-j4` output
      byte-identical on the large corpus, repeated runs stable (no
      race-dependent ordering), bench scaling re-measured. If 0.11
      only documents the current pattern, close as answered-by-design
      as with R6.

## 4. Final 0.11 verification (after the last removal)

- [ ] Every R1–R22 entry is in exactly one state, recorded in
      `docs/PIRBABA_PROBLEMS.md`: `VERIFIED` (workaround removed, CI
      green on released 0.11), still open with a dated "not in 0.11"
      note and its workaround intact, or closed as
      answered-by-design / deferred with the creator's reasoning.
      No item is silently missing from this accounting: 22 in, 22
      accounted for.
- [ ] No orphan workaround code: searching the tree for each removed
      item's raw route (syscall numbers, `/proc/self/environ`,
      pow2-bit helpers, per-module selftest runner, module-check
      script) finds nothing that the closing entries claim was
      deleted — or the claim is corrected.
- [ ] Docs tell the new truth in the same final change: README
      status/honest-limits, `docs/PARITY.md`, `docs/BENCH.md`
      (0.11 numbers, ratios vs `rg`, no parity claim beyond the
      measured number), and this file's boxes ticked with commit/CI
      references. Stale "subset/unavailable" wording for a capability
      0.11 delivered is a bug; so is claiming one it did not.
- [ ] One clean CI run on the final commit, installing released
      0.11, green across build, selftest, cases, `rg_diff`, Step 3
      cases/JSON, and bench — run ID recorded here: ____________
- [ ] Anything found during removal that 0.11 did not fix is logged
      as R23+ and sent to the creator chat with a right-sized agent
      count, per protocol. Step 4 does not close by hiding its
      leftovers.

## 5. Explicit non-goals

- No removal against an unreleased Pirbaba, however green its local
  suite is; this repo's CI judges released artifacts only.
- No private Pirbaba fork, vendored std, or patched compiler to make
  a removal "work" (`docs/CHARTER.md`).
- No behaviour change smuggled in with a removal: if using the real
  0.11 capability changes observable behaviour vs `rg`, that change
  is called out, parity-tested, and decided on its own merits.
- No speed-parity claim with `rg` beyond measured bench ratios, at
  any point in this checklist.
