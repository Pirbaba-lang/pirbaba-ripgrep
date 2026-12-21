# Step 8 — SIMD / memchr builtin ask for the Pirbaba creator chat (DRAFT)

Status: draft only. The coordinator sends this to the Pirbaba
creator chat; this slice does not send it. Candidate problem ID:
next free R-number after R31 (coordinator assigns).

## Problem

Pirbaba has no way to express a 16/32-byte vector byte-compare
scan (SIMD memchr), and no `tzcnt`/`popcnt` either. Scan-heavy
programs cap out at 8-byte SWAR in a `u64` with a software
binary-search lane resolve. This repo (pirbaba-ripgrep) is the
dogfood evidence: Step 7 CI bench vs upstream `rg` was
6.00× small / 25.65× large / 28.12× regex / 7.60× no-match
slower. Step 8 removes main-path overhead (per-line/per-file
calls, divisions, allocs), but the scan itself — newline find,
literal prefilter, binary probe — stays SWAR-bound at
8 bytes per instruction group where `rg`'s memchr uses
16-byte SSE2 / 32-byte AVX2 vectors (`pcmpeqb`+`pmovmskb`,
`vpcmpeqb`+`vpmovmskb`). No amount of in-language tuning
closes that width gap.

Evidence already recorded in `docs/speed-step7.md` §4:
`std/fs.prr` R13 memchr states "Not SIMD (no byte-compare/
shuffle in the language yet)"; GAP59 designs integer builtins
(`popcnt`/`lzcnt`/`tzcnt`) but SIMD stays unreachable;
GAP87 deferred SIMD by owner decision. This ask is the
dogfood-driven request to revisit, smallest first.

## Minimal repro

Fastest first-byte scan expressible today
(`src/memchr_scan.prr`, `memchr_find`, trimmed):

```pirbaba
// 32-byte unrolled SWAR: 4 word loads, 4 exact haszero masks,
// one or + one branch per 32 bytes. This is the ceiling.
jotokkhon i <= len - 32 {
    onirapod { w0 = poro64(addr + i, 0); }
    // ... w1..w3
    dhoro x0: osongkhya64 = rupantor::<osongkhya64>(w0) ^ chhorano;
    dhoro m0: osongkhya64 = uchu ^ ((((x0 & nichu) + nichu) | x0) & uchu);
    // ... m1..m3; on hit, binary-search lane resolve (3 compares)
    i = i + 32;
}
```

There is no spelling for `movdqu`/`pcmpeqb`/`pmovmskb`, no
`v128`/`v256` byte type, no `tzcnt` for lane resolve, and
(see R30) the classic cheaper mask `(x - ones) & ~x & highs`
traps on unsigned underflow in released 0.11.0, so even SWAR
pays the exact-mask form.

## Ask, smallest first

1. **`tzcnt`/`popcnt` (and `lzcnt`) unsafe builtins** —
   already designed in GAP59 Phase A. Removes the binary-search
   lane resolve (3 compares → 1 instruction) and the lane-add
   count workaround. Small, no new types, 1:1:1 names needed.
2. **One SIMD memchr builtin**, e.g.
   `simd_memchr(ptr, len, byte) -> i64` (first index or -1),
   SSE2 baseline (`movdqu`/`pcmpeqb`/`pmovmskb`/`tzcnt`),
   AVX2 dispatch later if `cpuid` lands. A builtin avoids
   designing a full vector type system; std `memchr` and this
   repo's `memchr_find`/`litfast_memchr2` become thin wrappers.
   Two-byte variant (`simd_memchr2`) would also serve the
   icase literal prefilter, but single-byte is the ask.
   Alternative if a builtin is rejected: a minimal `v128`
   load / byte-compare / movemask intrinsic set — more design
   surface, same bench effect.
3. (Std-side, no language change) `std/fs.prr` R13 memchr
   could adopt this repo's SWAR mask as-is until (2) lands.

## Expected gain (honest, unverified)

- (1) alone: per-hit resolve cheaper; scan throughput roughly
  unchanged. Small constant-factor win on short lines.
- (2): scan width 8 → 16 bytes/instruction group on SSE2
  baseline (32 with AVX2). The scan portion of large/no-match
  workloads should roughly halve (SSE2) before other costs;
  whole-program ratio vs `rg` will not halve — per-line match
  logic, regex VM and output remain. No parity claim.
- Neither fixes regex-VM or walk overhead; those are this
  repo's own Step 8+ work.

## Suggested agent count

- (1): **1 agent** (GAP59 design exists; builtin dispatch +
  encoder + trilingual tests).
- (2): **2–3 agents** (stage0+stage1 builtin dispatch,
  own-assembler encoders for the SSE2 forms, runtime feature
  check or baseline-only decision, trilingual tests +
  bootstrap byte-identity check), sequenced after (1) since
  the builtin itself wants `tzcnt`.
- (3): **1 agent**, independent, can go any time.

## Acceptance from this repo's side

`memchr_find`/`litfast_memchr2` re-pointed at the builtin,
selftests unchanged and green in CI, bench re-run by the
`docs/BENCH.md` method; numbers published whatever they are.
