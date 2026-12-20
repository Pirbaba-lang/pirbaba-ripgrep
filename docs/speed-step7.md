# Speed Step 7 — scan slice (memchr / SWAR / literal)

Scope: `src/memchr_scan.prr`, `src/swar_scan.prr`,
`src/literal_fast.prr` only. `src/main.prr` untouched, no signature
changed. No local build/test/bench was run; CI is the judge and any
bench number must come from CI (`docs/BENCH.md` method). This
document makes **no speed claim** for the change below — only the
theory of why it should help, and what still caps it.

Baseline handed to this slice: 5.71× small / 28.62× large /
29.14× regex / 8.91× no-match slower than `rg`.

## 1. What the main path actually calls today

Grepped at HEAD `600ac7f`:

- `memchr_find` (`memchr_scan.prr`) is the only scan primitive on
  the wired path: newline find per line, NUL probe, whole-file
  prefilter first-byte probe (`src/main.prr`).
- `swar_scan.prr` is imported but only its selftest runs; no
  `swar_khonja_*` / `swar_gona_*` call exists in `main.prr`.
- `literal_fast.prr` is not imported by `main.prr` at all
  (`litfast_*` has no caller there; the wired literal search is
  `lit_search_tbl` in `main.prr`, outside this slice).

So the lever that can move the bench today is `memchr_find`. The
other two files were improved the same way so they are not slower
than the main primitive when wired, but wiring them is a `main.prr`
decision, not done here.

All three already scanned 8 bytes/word (SWAR) before this slice;
there was no byte loop left in the word path. The remaining
per-word costs were: one loop branch + index update per 8 bytes,
a division per word in `memchr_find` (`poro64(addr, i / 8)`),
the 6-op exact haszero mask, a shift-loop to resolve the hit
lane (up to 8 iterations of `k * 8` shift+compare, paid once per
line on the newline scan), and in `swar_scan` 2–3 function calls
plus a redundant address-validity check per word, and an 8-step
loop to count mask flags.

## 2. Changes

### `memchr_scan.prr` — `memchr_find`

1. **32-byte unrolled main loop**: 4 word loads, 4 masks, one
   `or` + one branch per 32 bytes; on a hit, words are resolved
   in order. The 4 mask chains are independent (ILP). Guarded by
   `i <= len - 32`; then the old 8-byte loop (`i <= len - 8`),
   then scalar tail. No read ever crosses `len`.
2. **Classic haszero mask** `(x - ones) & ~x & highs` instead of
   the exact mask: 5 ops and a shorter dependency chain instead
   of 6. False flags are possible, but only in lanes *after* a
   true zero lane (the borrow starts at the zero lane), so the
   first flagged lane is always a true match. `memchr_find`
   only needs the first match, so this is safe here; counting
   still needs the exact mask (`swar_scan` keeps it). Arithmetic
   is `osongkhya64`, so the subtraction wraps instead of trapping.
3. **Binary-search lane resolve**: 3 compares instead of the
   shift loop.
4. **`poro64(addr + i, 0)`** instead of `poro64(addr, i / 8)`:
   no per-word division. `addr + i + 24 < addr + len` inside the
   unrolled loop, and the existing `addr + len` overflow check
   still runs first, so the address arithmetic cannot wrap.

Selftest 23 → 25 checks: unroll boundaries (match at 24/31/32/33,
exact-32 length with and without match, earlier-block match wins,
tail match after unroll at len 33, len 31 last byte) and classic
mask false-flag cases (match followed by `target+1` lanes,
`target+1`-filled buffer with no match, alternating pattern).

### `swar_scan.prr`

1. `swar_prothom_lane`: binary search (3 compares), `-1` on
   empty mask preserved.
2. `swar_gona_mask`: multiply trick — flag bits shifted to lane
   LSBs, multiplied by `ones`, count lands in the top byte
   (per-byte sums ≤ 8, so no carries). Precondition (documented):
   mask from `swar_mask_*`, flags only in lane high bits.
3. `swar_khonja_duto` / `swar_gona_bait` loops inlined: load and
   exact-mask arithmetic directly in the loop, no per-word calls
   (`swar_poro_shobdo`, `swar_mask_chhorano`, `swar_gona_mask`,
   `swar_bait`) and no repeated validity check — the buffer is
   validated once before the loop, and `pos + 8 <= len` bounds
   every load. Helper functions remain as API/selftest surface.
   Exact mask kept: counting needs every flag true.

Selftest +check 23: every lane position as sole match, lanes
0/2/7 together (count 3), last lane only, full word (count 8).

### `literal_fast.prr`

1. `litfast_memchr2`: same 32-byte unroll + classic mask +
   binary lane as `memchr_find`. Two-target case: a false flag
   from target A implies a true A match in a lower lane of the
   same word, so the merged mask's first flag is still a true
   hit of A or B.
2. `litfast_mile`: non-icase verify compares 8-byte words first
   (`i + 8 <= nlen - 1` keeps both reads inside hay window and
   needle), scalar remainder; icase keeps the fold byte loop.

Selftest 20 → 22 checks: unroll boundaries 31/32/33, false-flag
patterns (single target and icase two-target), word-verify
mismatch in second word and in tail, exact 17-byte needle
(verify = two words, no tail).

Mask/lane/popcount arithmetic was additionally simulated outside
the repo over 200k random words (classic first-flag, two-target
merge, binary lane, popcount) — that validates the math, not the
Pirbaba code; the selftests in CI validate the code.

## 3. Why this should be faster (theory only)

- Per 32 bytes on the no-hit path: 1 branch + 1 index add instead
  of 4, and 4 independent mask chains the CPU can overlap,
  instead of one serial chain per 8 bytes.
- Per word: one fewer ALU op and a shorter dependency chain
  (classic mask), and no division (`i / 8` removed — if the
  compiler emitted a real divide, this alone was likely a large
  per-word cost; if it strength-reduced it, the change is neutral).
- Per hit (once per line on the newline scan): 3 compares
  instead of up to 8 shift/multiply/compare iterations.
- `swar_scan` per word: zero calls and zero redundant checks
  instead of 2–3 calls (whether Pirbaba inlines non-`shorashori`
  functions is unverified; manual inlining does not depend on it).

What this does **not** fix: the scan still processes 8 bytes per
lane-word where `rg`'s memchr uses 16/32-byte SIMD vectors; the
per-line `memchr_find` call and everything after it in `main.prr`
(`line_match`, output) are untouched; short lines never reach the
32-byte loop. Expect at most a constant-factor improvement in the
scan portion, to be measured by CI bench — not parity with `rg`.

## 4. SIMD in Pirbaba: evidence and limit

There is no SIMD intrinsic, vector type, or inline asm available
to this code today (read-only grep of `~/workspace/pirba` std,
docs, `LANGUAGE.md`):

- `std/fs.prr` (R13 memchr) states it directly: *"Not SIMD (no
  byte-compare/shuffle in the language yet)"* — and std's own
  memchr is slower than ours: word load, then per-byte
  shift-extract compare inside the word.
- `docs/GAP59_gap.md`: `popcnt`/`lzcnt`/`tzcnt`/`bsf`/`bsr`,
  `rdtsc`, `cpuid`, CRC32 and SIMD are all missing from the
  unsafe-builtin set; its Phase A designs the integer builtins,
  Phase B an `asm` statement; SIMD stays unreachable either way.
- `docs/GAP87_gap.md`: SIMD explicitly deferred by owner
  decision; scalar SSE2 float only, auto-vectorised C expected
  to win by a multiple on such loops.

So SWAR (8 lanes in a `u64`) is the ceiling in-language right
now. The honest limit: even a perfect SWAR scan moves 8
bytes/instruction-group against `rg`'s 16–32, before counting
per-line call and match-path costs outside this slice.

## 5. Language problem for the creator chat

**Problem:** no way to express a 16/32-byte byte-compare scan
(SIMD memchr) or even `tzcnt`/`popcnt` in Pirbaba; scan-heavy
programs (this repo: 28.62× large-literal, 8.91× no-match vs
`rg` at slice start) cap out at 8-byte SWAR with software lane
resolve. Minimal repro is this repo's `memchr_find`
(`src/memchr_scan.prr`): the fastest expressible first-byte scan
is the 32-byte-unrolled SWAR loop above; there is no spelling
for `pcmpeqb`+`pmovmskb`, `vpcmpeqb`, NEON `cmeq`, or a
`memchr16/32` builtin, and no `tzcnt` for lane resolve
(binary search is the workaround).

**Ask, smallest first:** (a) `tzcnt`/`popcnt` unsafe builtins —
already designed in GAP59 Phase A, removes resolve/count
workarounds; (b) one SIMD memchr builtin (e.g.
`simd_memchr(ptr, len, byte) -> i64`, SSE2 baseline
`movdqu`/`pcmpeqb`/`pmovmskb`, runtime AVX2 dispatch if
`cpuid` lands) or a minimal `v128` byte-compare+movemask
intrinsic set. (b) is the one that changes the bench class.
Also std-side: `std/fs.prr` R13 memchr could adopt the SWAR
mask from `memchr_scan.prr` as-is.

**Suggested agent count:** 1 agent for (a) (GAP59 design exists);
2–3 agents for (b) (stage0+stage1 builtin dispatch, own-assembler
encoders for the SSE2 forms, trilingual tests + bootstrap check),
sequenced after (a) if both are taken.


## CI correction (Step 7 fix round)

The classic haszero mask crashed `memchr_selftest` under released
Pirbaba 0.11.0 in CI (exit 101, no output): the osongkhya64
subtraction traps on underflow in the released compiler, contrary
to the wrap assumption above. `memchr_scan` and `literal_fast`
therefore keep the exact mask; the 32-byte unroll and binary lane
resolve remain. This is a language problem candidate (unsigned
wrapping subtraction) for the Pirbaba creator chat.
