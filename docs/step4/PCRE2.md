# Step 4 — PCRE2 FFI/dlopen probe: plan and honest status

> **Status: plan only. No real PCRE2 has ever run in this program.**
> Nothing in this repo calls `dlopen`, `dlsym`, or any `pcre2_*`
> function. What exists is two pure-arithmetic decision models
> (`src/st3_pcre2_probe.prr`, `src/st4_pcre2_dlopen.prr`) and a CI step
> that prints whether `libpcre2` exists in the runner image. This
> document records what is true today, the probe that would prove a
> real route, the exit-2 fallback that must hold until then, and what
> Pirbaba 0.11 must provide before any of it can be wired in.
> Background: `docs/step3/pcre2-remaining.md` §1 (upstream semantics,
> probed against ripgrep 14.1.0 + PCRE2 10.42 on 2026-12-20),
> `docs/PIRBABA_PROBLEMS.md` R17.

## 1. Honest status today

| Piece | State | Evidence |
|---|---|---|
| `-P`/`--pcre2` flag | Recognised (incl. short bundles, e.g. `-Pn`); sets one state word | `src/main.prr` parser, state offset 528 |
| Lookaround / backreference pattern under `-P` | Refused: stderr message, **exit 2**, no search | `pcre2_unsupported()` in `src/main.prr`; CI asserts exit 2 for `-P 'foo(?=bar)'` |
| Any other pattern under `-P` | **Runs on the built-in subset engine** | README status line; `mul_asol()` only gates on `pcre2_unsupported()` |
| `--engine=...`, `--no-pcre2`, `--pcre2-version` | **Missing** — unknown-flag usage error, exit 2 | No parser branch exists |
| `dlopen`/`dlsym`/FFI call into libpcre2 | **Never attempted**, in CI or anywhere | No `extern "C"` import in `src/`; R17: linking story "unclear" |
| Decision models | Written, self-checked arithmetic only; touch no library, pointer, or loader | `st3_pcre2_probe.prr` (8 checks), `st4_pcre2_dlopen.prr` (12 checks) |
| CI libpcre2 presence | Printed, not asserted: `ldconfig -p \| grep -i pcre2 \|\| echo ...` cannot fail the job | `.github/workflows/ci.yml`, "Step 3 cases + JSON check + PCRE2 probe" step |
| Pirbaba release CI uses | Latest released, v0.10.1 era; CI installs released only, never local main | `docs/PIRBABA_PROBLEMS.md` R1–R14 status note |

### 1.1 The uncomfortable part: current `-P` is a partial silent approximation

`docs/ROADMAP.md` says "never a `-P/--pcre2` flag that silently
approximates", and `docs/step3/pcre2-remaining.md` §1.2 recommends
refusing **all** PCRE2 selection until PCRE2 is real. The shipped
behaviour is weaker than that recommendation, and this document does
not pretend otherwise:

- `-P foo` searches with the subset NFA. Span choice (leftmost-first
  vs the subset engine's rules), Unicode tables, and error behaviour
  can differ from PCRE2 without any signal to the user.
- The refusal detector is a raw byte scan for `(?=`, `(?!`, `(?<=`,
  `(?<!`, and `\1`–`\9` only. PCRE2-only syntax it does **not** catch
  includes atomic groups `(?>...)`, possessive quantifiers (`a++`),
  `\K`, conditionals `(?(...)...)`, recursion `(?R)`, `\g{...}`, and
  named backreferences `(?P=name)` — these either error as subset
  parse errors or, worse, match with different meaning.
- The scan has false positives too: `[(?=]` inside a character class
  is refused even though it is literal text in both engines.
- `-F` does not bypass the refusal, although upstream `-F` wins over
  engine choice (probed, step3 doc §1.1): `-P -F 'foo(?=bar)'` should
  search literally; today it exits 2.
- `--files` returns before the check, so `-P --files` never refuses.

None of this is faked PCRE2 — lookaround/backrefs honestly error —
but "accepted; other patterns run on the built-in engine" (README) is
a documented divergence, not parity. §4 gives the fallback options;
the choice is the user's gate call, not this document's.

### 1.2 Model disagreements to settle before wiring

The two models were written in different steps and disagree; a real
probe must pick one behaviour and pin it with tests:

- **Version gate:** Step 3 model accepts any version ≥ 10.32
  (including a hypothetical 11.x); Step 4 model accepts only the
  10.x line ≥ 10.32 and rejects a different major as unknown ABI.
  Recommendation: Step 4's — an untested major is not guessed at.
- **`--pcre2-version` unavailable exit:** both models say exit 2;
  upstream's no-PCRE2 build exits **1** (step3 doc §1.1/§1.2).
  Recommendation: mirror upstream (1) once the flag exists; until
  then it is an unknown flag and exits 2 like any other.
- **Candidate list:** Step 3 tries two bare sonames
  (`libpcre2-8.so.0`, then `libpcre2-8.so`); Step 4 adds absolute
  fallbacks (`/usr/lib/x86_64-linux-gnu/`, `/usr/lib64/`, `/usr/lib/`,
  `/usr/local/lib/`) and an explicit environment override tried first,
  with no fall-through if the override fails. Relative paths, wrong
  widths (`-16`/`-32`), PCRE1 (`libpcre.so.3`), and wrong-OS names are
  hard rejects in the Step 4 model. The override variable has **no
  name yet** — naming it (e.g. `PIRBABA_RIPGREP_PCRE2_PATH`) is a
  decision, and it needs env access, which this repo has not proven
  either (step3 doc §6).
- **Symbol set:** Step 3 requires 8 symbols; Step 4 requires 12
  (adds compile/match context create/free) and resolves
  `pcre2_config_8` first so version/width can reject a candidate
  before any compile/match entry point is trusted. Optional in both:
  `pcre2_jit_compile_8`, `pcre2_pattern_info_8` — JIT is claimed only
  when the symbol resolves **and** `pcre2_config_8` reports JIT.

## 2. The probe: prove the route before wiring `-P`

Three routes exist (step3 doc §1.3): **A** link/dlopen real libpcre2,
**B** own backtracking engine (not PCRE2, must never be sold as `-P`
parity), **C** stay unavailable permanently. This plan probes A only;
B is not started to avoid probing A, and C remains a legitimate end
state. Each stage is a minimal Pirbaba program built and run **in CI**
(no local-build claims, per repo law), smallest first, and a stage
that fails stops the probe and becomes a Pirbaba problem entry
(next R-number, agent count per `docs/PROBLEMS_PROTOCOL.md`) — not a
workaround hacked into this repo.

| Stage | Program proves | Pass criterion | If it fails |
|---|---|---|---|
| P0 | A Pirbaba program can declare `extern "C"` imports for `dlopen`/`dlsym`/`dlerror`/`dlclose` and the produced ELF actually loads (dynamic entry, `DT_NEEDED` for libc, PLT relocations) | Binary starts, calls `dlerror()` with no prior error, prints the result, exits 0 | FFI/linking is not reachable from a released-binary build → R17 stays open, route A dead until 0.11 (§5) |
| P1 | `dlopen("libpcre2-8.so.0", RTLD_NOW \| RTLD_LOCAL)` returns a handle in CI where the library is installed (§3), and a clean named error where it is not | Handle non-null + no crash with library present; `dlerror()` text printed and exit 2 with it absent | Loader flags/ABI wrong, or startup is freestanding syscall-only and cannot host libc — architecture decision for the user |
| P2 | `dlsym` resolves the 12 required `_8` symbols (Step 4 order), with the clear-`dlerror`-before / check-after protocol | All 12 resolve; a deliberately bogus symbol name is reported missing, not a null call | Function-pointer values cannot be held/called safely → 0.11 requirement (§5) |
| P3 | Calling through resolved pointers: `pcre2_config_8` version + compiled-widths + JIT queries; version gate (10.x ≥ 10.32) and 8-bit width gate applied to real values | Printed version matches the CI-installed library; gates accept it; a truncated version buffer is rejected, never parsed | ABI mismatch (argument widths, `size_t`, return handling) — record exact signature that broke |
| P4 | End-to-end match: compile `foo(?=123)` and `(a+)\1` via `pcre2_compile_8`, match with `pcre2_match_8`, read ovector spans via `pcre2_get_ovector_pointer_8`, free code/match-data/contexts | Correct spans for both patterns (lookahead span excludes `123`; backref span covers both halves); compile error for `(` reported via `pcre2_get_error_message_8`, exit 2, no crash | The route is a demo, not an engine: do not wire `-P` |
| P5 | Absence and abuse paths: library missing, override path invalid (no fall-through), too-old/wrong-width candidate rejected and closed before next try, result cached per process | Every failure is stderr + exit 2 + empty stdout + no search; default-engine search without `-P` unaffected | Fallback contract (§4) cannot be honoured → `-P` stays refused |

Only after P0–P5 pass in CI on the exact commit may `-P` be wired to
the library, and then only with the semantics checklist in step3 doc
§1.4 (compile-option mapping for `-i`/`-S`/`-w`/`-x`/`-U`/`--crlf`,
`-F` bypass, UTF/UCP mode, match/depth limits so pathological
patterns error instead of hanging, `PCRE2_UNSET` groups in
`-o`/`-r`/`--json`) and a differential corpus against oracle `-P`.
Parallel search (`-j`) additionally needs per-worker match data and
match contexts; whether a compiled pattern may be shared across
threads is verified against PCRE2 documentation during wiring, not
assumed here.

## 3. libpcre2 in CI

Current state: the runner is `ubuntu-latest`, CI `apt-get install`s
`ripgrep` for the differential step, and the PCRE2 step only *prints*
`ldconfig -p | grep -i pcre2` (non-failing) plus asserts today's
exit-2 refusal. Whether the oracle's PCRE2 comes from a system
library or is bundled is not recorded, and the printed probe result
is not captured anywhere durable — so today CI proves nothing about
libpcre2 availability. The probe stages above need:

1. **Explicit install, pinned by name:** `sudo apt-get install -y
   libpcre2-dev` (headers + unversioned `libpcre2-8.so` symlink; the
   runtime `libpcre2-8-0` package provides `libpcre2-8.so.0`). The
   step prints `dpkg -l | grep pcre2` and the `pcre2_config_8`
   version from the probe program itself, so the exact library under
   test is in the log. The oracle is PCRE2 10.42; the runner's
   version will differ — differential tests must tolerate
   version-string differences and any syntax deltas.
2. **Present/absent as two asserted configurations, not one print:**
   - *Present:* after install, P1–P4 must pass; `ldconfig -p` grep
     becomes an assertion (`test -n`), not an `|| echo`.
   - *Absent:* the exit-2 fallback (§4) is asserted with the library
     unreachable — via the invalid-override path once it exists
     (override failure must not fall through to the system library),
     or a job/container without the package. Uninstalling mid-job is
     fragile; do not rely on it.
3. **No silent green:** if `libpcre2-dev` cannot install, the probe
   job fails loudly. A probe that skips itself when the library is
   missing proves the opposite of what it claims.
4. **JIT variance:** `pcre2_jit_compile_8` may resolve while JIT is
   unavailable in the build, or vice versa. CI asserts only the
   double gate (symbol **and** config); matching must pass with JIT
   off, since upstream works without it, slower.
5. **Licence/distribution note:** PCRE2 is BSD-3-Clause with an
   exception; `dlopen` at runtime keeps it out of the shipped binary,
   direct linking changes the licence story. This repo has no licence
   chosen yet (README) — owner decision, flagged, not assumed.
   `dlopen` also keeps the default search working on machines without
   libpcre2, which direct `DT_NEEDED` linking would not.

## 4. Exit-2 fallback contract (until P0–P5 pass, and after if absent)

The fallback is a contract, tested for stderr non-empty, stdout
empty, exact exit code, and no search performed (a fixture that would
match must not print):

1. **Refusal, never approximation, never silent fallback.** Once
   `-P`/`--engine=pcre2` is the final engine selection and PCRE2 is
   unavailable, the program prints one named error to stderr and
   exits **2** before searching anything. It does not fall back to
   the subset engine — lookaround/backreference patterns would change
   meaning. (Both decision models encode this: fallback is never
   allowed once `-P` was requested.)
2. **The error names the cause**, per failure kind: library not
   found (with `dlerror()` text), required symbol missing (named),
   version too old (found vs minimum 10.32), 8-bit width absent,
   invalid override path. "PCRE2 unavailable" alone is the interim
   message; cause-specific text lands with the probe.
3. **`--pcre2-version`** mirrors upstream's no-PCRE2 build: error on
   stderr, exit **1** (see §1.2 disagreement). It never prints a fake
   version. When PCRE2 is real it prints the actual loaded version
   and JIT availability, exit 0.
4. **`--engine` handling:** `default` and `--no-pcre2` are accepted
   no-ops; `pcre2` follows rule 1; `auto` is refused the same way
   until a test proves "pattern needs PCRE2" detection never
   misclassifies; an unrecognised engine is a parse error, exit 2,
   naming the bad value. Last of `-P`/`--engine`/`--no-pcre2` wins,
   matching upstream override order.
5. **Lazy and cached:** the probe runs only when `-P` or
   `--pcre2-version` is requested, once per process. A machine
   without libpcre2 runs default searches exactly as today; a failed
   candidate handle is closed before the next try; the ready handle
   closes only when no compiled pattern or match data remains.
6. **Interim tightening decision (user's gate call):** today's
   behaviour (§1.1) accepts `-P` and runs non-lookaround patterns on
   the subset engine. Options: (a) tighten now to rule 1 for **all**
   `-P` patterns — honest, breaks anyone relying on `-P foo` working;
   (b) keep the documented divergence until the probe verdict, with
   README/PARITY wording unchanged. This document recommends (a) if
   Step 4 does not land real PCRE2, because the roadmap rule already
   decided the principle; either way the detector's false
   positives/negatives and the `-F`/`--files` gaps in §1.1 get
   differential cases pinning whichever behaviour is chosen.

## 5. What Pirbaba 0.11 must provide

CI builds with the latest **released** Pirbaba only, so nothing here
is usable until it ships in a release (0.11 or later) — local-main
features do not count. In dependency order:

1. **A documented dynamic-linking story for released-binary builds:**
   `extern "C"` imports that produce a working dynamic ELF
   (`DT_NEEDED`, PLT/GOT relocations, interpreter) via Pirbaba's own
   assembler/ELF writer, **or** a stated verdict that binaries are
   freestanding syscall-only and libc hosting is out of scope. Either
   answer unblocks planning; silence does not. (R17, 30–50 agents.)
2. **Build-CLI linking controls:** a way to name libraries to link
   (e.g. `-l pcre2-8` / `--link`) and, if `dlopen` is the route, to
   link libc/`-ldl` for `dlopen`/`dlsym`/`dlerror`/`dlclose`
   (glibc ≥ 2.34 has them in libc; older glibc and static/musl builds
   may not — absence must be a clean "unavailable", never a fake
   "available").
3. **Callable function pointers with typed signatures:** hold a
   `dlsym` result and call it under the System V AMD64 convention
   with up to 8 arguments (`pcre2_match_8` takes 8), pointer /
   `size_t` / 32-bit option-word argument widths kept distinct, and
   pointer, integer, and `size_t` returns. Opaque PCRE2 structs
   (`pcre2_code`, match data, contexts) are pointer-only from the
   caller side, which suits raw handles — no struct-by-value is
   needed for the 12 required symbols, and 0.11 should say so
   explicitly if that is the supported subset.
4. **C string and buffer interop:** NUL-terminated pattern/soname/
   symbol-name strings, writable error-message and version buffers
   with length returns honoured (truncated version text rejected,
   never parsed), and reading the ovector as an array of `size_t`
   pairs including `PCRE2_UNSET`.
5. **Exact constants without guessing:** PCRE2 option/config values
   (`PCRE2_UTF`, `PCRE2_UCP`, `PCRE2_CASELESS`, `PCRE2_MULTILINE`,
   `PCRE2_DOTALL`, `PCRE2_MATCH_INVALID_UTF`, `PCRE2_CONFIG_*`, …)
   obtained from `pcre2.h` in CI or a header-import mechanism —
   not copied from memory into source.
6. **Environment access:** read one named variable for the override
   path (and `RIPGREP_CONFIG_PATH` generally, step3 doc §6) — std API
   or documented `environ` access, proven by a CI program.
7. **Thread-safety statement:** what FFI calls and shared handles are
   safe under `-j` workers, so per-worker match data/contexts can be
   built on a stated guarantee instead of hope.
8. **Failure diagnostics:** when an import or link cannot be
   satisfied, a named compile/link error identifying the symbol or
   library — not a crash, not a silently dropped import.

If 0.11 provides 1–4, stages P0–P4 can run and route A gets a real
verdict. If it provides none of them, the honest Step 4 outcome is
route C for now: §4 fallback tightened, `-P` documented `missing` in
`docs/PARITY.md`, and effort spent on default-engine depth instead.
What must not happen is a third state: `-P` wired to something that
is not PCRE2 and described as if it were.

## 6. Verification

- Every "today" claim above is from reading `src/main.prr`,
  `README.md`, `docs/PARITY.md`, `docs/PIRBABA_PROBLEMS.md` (R17), and
  `.github/workflows/ci.yml` on 2026-12-20; upstream behaviour is from
  the step3 probe record (ripgrep 14.1.0, PCRE2 10.42). Nothing here
  is verified for this clone until CI is green on the exact commit.
- Probe stages land as CI steps with the pass criteria in §2 asserted,
  not printed; the fallback contract in §4 lands with differential
  cases (`-P foo`, `-Pn`, `--pcre2`, `--engine=pcre2|auto|default|bogus`,
  `-P --no-pcre2`, `--no-pcre2 -P`, `--pcre2-version`, `-P -F 'foo(?=bar)'`,
  `-P -- --help`) asserting stderr/stdout/exit code.
- `docs/PARITY.md` keeps PCRE2 `missing` until P4 passes and the
  differential corpus is green; model self-checks passing moves
  nothing.
