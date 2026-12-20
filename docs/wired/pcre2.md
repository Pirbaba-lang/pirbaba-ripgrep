# PCRE2 via dlopen — `src/pcre2_dl.prr`

> **Status: real dlopen probe, not a working PCRE2 engine.**
> `src/pcre2_dl.prr` (Step 5, seat 11) genuinely opens the system
> `libpcre2-8` through Pirbaba's std `dl` module, resolves its symbols,
> caches the result, and — in its selftest — actually calls two small
> PCRE2 functions. It does **not** compile or match any pattern, and it
> is **not wired into the `-P` search path**: `src/main.prr` imports
> it (line 35) and calls only `pcre2dl_selftest()` under
> `--selftest`, so `-P`/`--pcre2` behaviour is unchanged by this
> module. The other caller is the wired-modules selftest harness
> (`scripts/run_wired_selftests.py`, entry `('pcre2_dl', 'pcre2dl', 1)`).
> This document is written from reading the source; this seat ran no
> build, so no run result is claimed here.

This supersedes the "plan only / never attempted" status in
`docs/step4/PCRE2.md` for the dlopen step specifically. The Step 4
models (`src/st3_pcre2_probe.prr`, `src/st4_pcre2_dlopen.prr`) remain
pure-arithmetic decision models; this module is the first code that
touches a real loader and a real library.

## What is real

- **Loading.** `pcre2dl_probe()` calls `dl_kholo` (`dl_open`) on real
  sonames (order below), then `dl_chinno` (`dl_sym`) for each of the
  14 symbols in the table below. No handle or address is ever
  fabricated: failure is `0`, success is the loader's own handle.
- **Rejection of incomplete libraries.** If a library opens but any of
  the 12 required symbols is missing, it is closed with `dl_bondho`
  (`dl_close`), the symbol words are cleared, and the next soname is
  tried. A library is accepted only with all 12 required symbols.
- **Caching.** The first probe's outcome is cached in module state
  (a 128-byte / 16-word buffer: word 0 = handle, words 1–14 = symbol
  addresses for indices 0–13). Later probes return the same handle,
  or `0` again if unavailable, without re-opening anything.
- **Real calls, small ones.** The selftest calls `pcre2_config_8`
  (via `dl_dak2`) for VERSION, COMPILED_WIDTHS and JIT, and
  `pcre2_get_error_message_8` (via `dl_dak3`) for the no-match code
  `-1`, and sanity-checks what comes back (version string starts with
  a digit and contains a dot; widths value is odd, i.e. the 8-bit bit
  is set; JIT is 0/1 and, if 1, the JIT symbol must exist; error
  message is non-empty and fits the buffer).
- **Close and re-probe.** `pcre2dl_bondho()` closes the handle,
  clears the cached words and state, and a later probe loads again.
  The selftest exercises exactly that round trip.

## What is not real (yet)

- **No compile, no match.** `pcre2_compile_8` takes six arguments and
  `pcre2_match_8` takes seven; std `dl` only provides calls up to
  `dl_dak3`. So this module resolves and stores those two symbols but
  never calls them. No pattern has ever been compiled or matched
  through PCRE2 in this program. Closing that gap needs a wider call
  primitive (or an `extern` route) from Pirbaba — a later seat's work,
  and the single hard blocker for a real `-P`.
- **Not connected to the CLI.** `src/main.prr` imports this module
  for its selftest only; no production code calls the probe. `-P`
  still runs on the built-in subset engine with the
  lookaround/backreference refusal described in `docs/step4/PCRE2.md`
  §1.1, `--pcre2-version` is still not answered from the library, and
  "library unavailable ⇒ exit 2 under `-P`" is a decision for the
  call site that does not exist yet. This module only reports
  availability; it sets no exit code.
- **No version gate.** The probe accepts any library that exports the
  12 required symbols. It does not check the PCRE2 version (the
  selftest reads VERSION but only checks its shape), so the
  minimum-version question left open in `docs/step4/PCRE2.md` §1.2 is
  still open and unenforced.
- **No error detail.** When loading fails, the caller learns only
  "unavailable" (state 2). No `dlerror` text is captured or surfaced,
  so a user cannot be told *why* PCRE2 is missing.
- **Optional symbols may be absent.** `pcre2_jit_compile_8` and
  `pcre2_pattern_info_8` (indices 12–13) are allowed to resolve to
  `0`; any future caller must check before use. Their absence does
  not reject the library.
- **Linux sonames only.** The search list is ELF/Linux paths. There is
  no macOS `.dylib` or Windows DLL name, and no `libpcre2-16`/`-32`
  (wrong width) or `libpcre.so` (PCRE1, different ABI) fallback —
  deliberately.

## API

All functions are `onirapod kaj` (unsafe): call them inside an
`onirapod` block, like `mul_asol`.

| Function | Returns |
|---|---|
| `pcre2dl_probe()` | Library handle if available, else `0`. First call searches; later calls return the cached outcome. |
| `pcre2dl_paowa_kina()` | `1` if available, else `0` (probes first). |
| `pcre2dl_obostha()` | State after probing: `1` available, `2` unavailable. (`0` only if the state buffer itself could not be allocated — see Limits.) |
| `pcre2dl_sym_at(idx)` | Address of symbol `idx` (0–13), or `0` if unavailable, out of range, or an absent optional symbol. Probes first if needed. |
| `pcre2dl_sym_gona()` | `14` (total symbols). |
| `pcre2dl_dorkari_gona()` | `12` (required symbols). |
| `pcre2dl_soname_gona()` | `6` (sonames tried). |
| `pcre2dl_bondho()` | `0` if the handle was closed and the cache cleared; `-1` if there was nothing to close (or `dl_close` itself failed — the cache is cleared either way, so the handle is not retried). |
| `pcre2dl_selftest()` | `1` if all 10 checks pass, else `0`. |

## Soname search order

Bare sonames first, so the platform loader's own search path decides;
then absolute paths as fallbacks. Relative paths are never tried, so
the working directory cannot choose what code gets loaded.

1. `libpcre2-8.so.0`
2. `libpcre2-8.so`
3. `/usr/lib/x86_64-linux-gnu/libpcre2-8.so.0`
4. `/usr/lib64/libpcre2-8.so.0`
5. `/usr/lib/libpcre2-8.so.0`
6. `/usr/local/lib/libpcre2-8.so.0`

## Symbol table (8-bit width, `_8` suffix)

| idx | Symbol | Required? | Called here? |
|---|---|---|---|
| 0 | `pcre2_compile_8` | yes | no — 6 args, beyond `dl_dak3` |
| 1 | `pcre2_match_8` | yes | no — 7 args, beyond `dl_dak3` |
| 2 | `pcre2_code_free_8` | yes | no |
| 3 | `pcre2_match_data_create_from_pattern_8` | yes | no |
| 4 | `pcre2_match_data_free_8` | yes | no |
| 5 | `pcre2_get_ovector_pointer_8` | yes | no |
| 6 | `pcre2_get_error_message_8` | yes | yes, selftest (`dl_dak3`) |
| 7 | `pcre2_config_8` | yes | yes, selftest (`dl_dak2`) |
| 8 | `pcre2_compile_context_create_8` | yes | no |
| 9 | `pcre2_compile_context_free_8` | yes | no |
| 10 | `pcre2_match_context_create_8` | yes | no |
| 11 | `pcre2_match_context_free_8` | yes | no |
| 12 | `pcre2_jit_compile_8` | optional | no |
| 13 | `pcre2_pattern_info_8` | optional | no |

`pcre2_config_8` question codes are taken from `pcre2.h`: JIT = 1,
VERSION = 11, COMPILED_WIDTHS = 14. (The earlier model file had JIT
and WIDTHS wrong — 2 is JITTARGET, 13 is NEVER_BACKSLASH_C; this
module uses the header values and its selftest pins them.)

## Selftest — what the 10 checks actually prove

`pcre2dl_selftest()` sums 10 checks and returns `1` only at 10/10:

1. Probe consistency: two probes agree; handle/state/`paowa_kina`
   agree with each other in both the available and unavailable cases.
2. Counts and config codes match the header values above.
3. Symbol classification: 12 required, 2 optional, out-of-range = -1.
4. Symbol addresses match availability: all required non-zero (and
   compile/match/config pairwise distinct) when loaded; all zero when
   not; out-of-range indices return 0.
5. A bogus symbol name resolves to 0; lookup on a null handle is 0.
6. A bogus soname does not open, out-of-range soname ranks return 0,
   and neither disturbs the cached probe result.
7. `pcre2_config_8` VERSION returns a plausible version string.
8. COMPILED_WIDTHS has the 8-bit bit; JIT is 0/1 and consistent with
   the JIT symbol's presence.
9. `pcre2_get_error_message_8(-1, …)` returns a real message.
10. Close-and-reprobe round trip (last, deliberately): after
    `pcre2dl_bondho()` the cache is empty, a second close returns -1,
    and a fresh probe restores handle and required symbols. If the
    library is absent: close returns -1 and probe still returns 0.

Honest caveat: **a machine without libpcre2 also passes.** Checks
7–9 pass trivially when the handle is 0, because the claim under test
is "the probe reports the truth", not "PCRE2 is installed". So a green
selftest alone does not prove PCRE2 was present on that machine; check
`pcre2dl_paowa_kina()` / `pcre2dl_obostha()` for that. Note also that
check 10 leaves the library loaded again when it is present — the
selftest is meant to run before any pattern is compiled, not as
cleanup.

## Limits and rules for callers

- **Build requirement — open gate.** Per the module header,
  `byabohar dl` means a dynamic PIE build via the cc path with
  `--link -lc`; the default static build has no dlopen. The module
  is now imported by `main.prr`, yet the CI build line still has no
  `--link -lc` (`pirbaba build src/main.prr pirbaba-ripgrep`).
  Whether released 0.11 auto-links on `byabohar dl` or that build
  fails is **unverified until CI runs** — do not claim either way
  before that run, and record the shipped binary's linkage there.
- **Probe once, before parallelism.** The probe is not thread-safe.
  Call it once on the main thread before any parallel search starts;
  the cache is that one call's result.
- **Close only when nothing PCRE2-owned is alive.** Once a later seat
  compiles patterns or creates match data, `pcre2dl_bondho()` must not
  run while those objects exist — their code and data would dangle.
  Free patterns/match data/contexts first, then close.
- **Allocation failure is a third outcome.** If the 128-byte state
  buffer cannot be allocated, `pcre2dl_probe()` returns 0 but the
  state stays 0 (not 2): that is memory exhaustion, not a missing
  library, and the next probe retries. Callers distinguishing "no
  PCRE2" from "out of memory" must look at `pcre2dl_obostha()`, not
  just the handle. The buffer itself is never freed.
- **Absence is not an error in this module.** No library ⇒ probe 0,
  state 2, selftest still passes. Whether `-P` then exits 2 (the
  upstream-shaped behaviour) is the future call site's decision.

## What remains before `-P` is real

1. A way to call 6- and 7-argument functions (`pcre2_compile_8`,
   `pcre2_match_8`) — wider `dl_dakN` or an `extern` route in Pirbaba.
2. Wiring into the `-P` path in `src/main.prr` (the import and
   selftest call already exist): engine selection, exit 2 when `-P`
   is requested but the library is unavailable, `--pcre2-version`
   from `pcre2_config_8` VERSION, and settling the dynamic-build
   question above with CI evidence.
3. A version gate (minimum PCRE2) enforced in the probe, settling the
   Step 4 §1.2 disagreement, plus `dlerror` detail for the
   unavailable message.
4. Match-loop integration: ovector handling, empty-match advance,
   UTF/UCP options, JIT policy — none of which exists yet.
5. Differential tests against upstream `rg -P` once patterns actually
   run; until then PCRE2 parity claims stay at "probe only".
