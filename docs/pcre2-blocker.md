# PCRE2 blocker — dlopen works, `call_ptr` arity does not (Step 6)

Distinct from `docs/wired/pcre2.md` (probe description): this is the
exact capability evidence and what execution needs. No code changed.

## Verdict

Loading is **not** the blocker. Calling is: std `dl` stops at
3 arguments; the two PCRE2 entry points that matter take 6 and 7.
Everything else needed is already callable. Real `-P` is therefore
blocked in Pirbaba (compiler intrinsic + std), not in this repo.

## Evidence

### Pirbaba std — `~/workspace/pirba/std/dl.prr`

| Capability | Evidence | State |
|---|---|---|
| `dlopen/dlsym/dlclose/dlerror` | `extern "C"` block, lines 48–53 | present |
| Open/sym/close/error, EN/BN/Banglish 1:1:1 | `dl_open/dl_sym/dl_close/dl_error_into` (101–138), `লাইব্রেরি_*` (148–197), `dl_kholo/dl_chinno/dl_bondho/dl_bhul_lekho` (199–248); `RTLD_NOW` (2), flags/self/String forms included | present |
| Call through symbol | `dl_call0..3` → `call_ptr/call_ptr2/call_ptr3` (139–146); Banglish `dl_dak0..3` → `thikana_dako[2/3]` (237–248) | **max 3 args** |
| `call_ptr4+` / `dl_call4+` anywhere in `pirba/std/` | grep: only `call_ptr`, `call_ptr2`, `call_ptr3` (dl, vec, thread) | **absent from std surface** |
| ABI contract | header lines 30–38: i64 words in SysV `rdi/rsi/rdx`, `rax` return, int/pointer only, no float/struct-by-value, narrow-int returns **not** sign/zero-extended, wrong signature = UB | documented |
| Linkage cost | header lines 5–18: opt-in, not in `std.prr`; `use dl;` + `--link -lc` ⇒ cc route, dynamic PIE; default static ELF has no loader and cannot dlopen | documented, CI proof still owed (R28) |
| Suggested workaround | header lines 39–42: `extern "C"` + `--link -lpcre2-8` for wide signatures | breaks runtime-optional loading (see below) |

Correction: `dl.prr:40` says compile/match "take 8 arguments".
They take **6 and 7** (`src/pcre2_dl.prr:76`, `docs/PIRBABA_PROBLEMS.md`
R28). `dl_call7` suffices; `dl_call8` is headroom, not a requirement.

### This repo — `src/pcre2_dl.prr`

- Real probe, not a model: `byabohar dl;` (line 4), tries 10 sonames
  (`libpcre2-8.so.0` first, no relative paths, no 16/32/PCRE1),
  resolves 14 symbols, 12 required; a candidate missing a required
  symbol is closed and the next soname tried; result cached.
- Real small calls in selftest (10 checks): `pcre2_config_8` via
  `dl_dak2` (VERSION/JIT/COMPILED_WIDTHS, codes 11/1/14 from
  `pcre2.h`) and `pcre2_get_error_message_8` via `dl_dak3`, with
  caller-side i32 sign-extension (`p2dl_i32`) per the std contract.
- **Never calls** `pcre2_compile_8` (idx 0, 6 args) or
  `pcre2_match_8` (idx 1, 7 args) — line 76–79 states this plainly.
- Not wired to `-P`: `src/main.prr:35` imports it, `:346` calls only
  `pcre2dl_selftest()` under `--selftest`. `-P` lookaround/backrefs
  still exit 2 "PCRE2 unavailable"; other `-P` patterns still run on
  the subset engine (the silent-approximation wart, `docs/step4/PCRE2.md` §1.1).

### Arity audit of the 14 resolved symbols

Only 2 of 14 exceed the ceiling — the rest are callable today:

| Args | Symbols | Callable via `dl_dak3`? |
|---|---|---|
| 6 | `pcre2_compile_8` | **no** |
| 7 | `pcre2_match_8` | **no** |
| ≤3 | `code_free`(1), `match_data_create_from_pattern`(2), `match_data_free`(1), `get_ovector_pointer`(1), `get_error_message`(3), `config`(2), `compile_context_create/free`(1/1), `match_context_create/free`(1/1), `jit_compile`(2, optional), `pattern_info`(3, optional) | yes |

## What execution needs, in order

1. **Pirbaba compiler (the actual blocker):** `call_ptr4..7`
   intrinsics (8 for headroom) in all three languages. Args 4–6 go
   in `rcx/r8/r9`; arg 7 (`pcre2_match_8`'s match context) goes on
   the stack under SysV — stack-slot + 16-byte alignment handling is
   new codegen, not a std-only wrapper. Keep the existing contract:
   i64 words, `rax` return, caller sign-extends narrow ints
   (`pcre2_match_8` returns `int`; compile returns a pointer).
   Proof: a test calling a known 7-arg C function through `dlsym`,
   checking every argument arrives (incl. the stack one) — not just
   that it links.
2. **Pirbaba std:** `dl_call4..7` / `লাইব্রেরি_ডাক৪..৭` /
   `dl_dak4..7` wrappers (1:1:1), header limit text updated,
   `dl.prr:40` arity corrected.
3. **This repo, wrapper:** compile (pattern ptr/len, options,
   errorcode + erroroffset out-pointers, context), match (subject,
   len, startoffset, options, match_data, context), ovector pair
   readout incl. `PCRE2_UNSET` groups, compile-error message via
   existing `dl_dak3`, empty-match advance, free order
   (match_data → code → contexts; never `pcre2dl_bondho()` while
   PCRE2 objects live). Option constants (`PCRE2_UTF/UCP/CASELESS/
   MULTILINE/DOTALL/…`) from `pcre2.h`, not guessed.
4. **This repo, `-P` wiring:** probe lazily once, before parallel
   search (probe is not thread-safe; per-thread match_data/context
   after that); `-P` + library absent ⇒ stderr + exit 2, no silent
   subset fallback; `--pcre2-version` from `config` VERSION;
   minimum-version/width gate in the probe (currently unchecked).
5. **CI:** dynamic-PIE build proof (`--link -lc`), one job with
   libpcre2-8 installed asserting real compile/match spans
   (lookahead + backreference), one without asserting clean exit 2;
   differential corpus vs `rg -P`. A green selftest alone proves
   nothing — it also passes with no library installed.

Rejected shortcut: `extern "C"` + `--link -lpcre2-8` (std's own
suggestion) makes libpcre2 a hard `DT_NEEDED` dependency — the
binary then fails to start at all where the library is absent,
including for non-`-P` searches. That trades the blocker for a
distribution regression; only acceptable if the user rules so.

## Agent estimate

**20 agents nominal (16–22)**, matching R28's 20–30 with R17:

| Slice | Agents |
|---|---|
| Compiler `call_ptr4..7/8` + stack-arg codegen + proof test | 4–6 |
| Std 1:1:1 wrappers + docs/arity fix | 2–3 |
| Ripgrep compile/match/ovector wrapper | 3–4 |
| `-P` wiring, version gate, unavailable contract | 2–3 |
| CI present/absent jobs + `rg -P` differential | 3–4 |
| Integration + review | 2 |

The `extern`-link shortcut would be ~5–8 agents but is not
recommended (above). Until slice 1 lands, no amount of ripgrep-side
work makes `-P` real; probe-only remains the honest state.
