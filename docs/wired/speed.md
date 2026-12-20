# Step 5 — Speed: memchr / SWAR design and bench plan

Status: **modules written, partially wired, speed unmeasured.**
`src/memchr_scan.prr` (Step 5 seat 7) and `src/swar_scan.prr` both
implement a real word-at-a-time byte scan using the Pirbaba 0.11
bitwise operators (`& | ^ << >>`) — these are not the Step 4
arithmetic models (`st2_memchr`, `st4_memchr2`, `st4_swar_scan`).
`src/main.prr` imports both modules and runs `memchr_selftest()` /
`swar_selftest()` in its selftest block, and exactly one search-path
call site exists today: the whole-file prefilter gate in
`search_buf`, which returns 0 early when
`memchr_find(buf, len, byte_at(g_get(g, 216), 0)) < 0` (first byte of
the required literal absent from the whole buffer). No `swar_*`
search function is called from the search loop yet, and no timing in
this document is a result: every number below is either a constant
from the source headers or an explicitly labelled gate. Written is
not working, and working is not fast — §6 is how the speed claim, if
any, gets earned. Method follows `docs/BENCH.md`; this document
supersedes nothing in `docs/step4/SPEED.md`, which remains the
Step 4 plan record.

## 1. Why a byte scan is the speed lever

ripgrep-class search spends most of its reject-path time answering
two one-byte questions over and over:

1. Where is the next newline (byte 10)? — line splitting.
2. Where is the next occurrence of the literal's first byte? —
   prefiltering: positions that fail this cannot start a match, so
   the expensive verify (literal compare, regex) never runs there.

A scalar loop pays one iteration per byte for both. SWAR (SIMD
Within A Register) tests 8 bytes per 64-bit word with a handful of
integer ops, so the reject path gets up to ~8× fewer loop iterations
before any real SIMD exists in Pirbaba. That "up to" is the whole
point of §6: loop-iteration count is not wall time, the compiler's
codegen for the mask arithmetic and the function-call structure
(§4) decide what fraction of it survives.

## 2. The two modules

Both modules share one design and differ in surface. That overlap is
itself a finding (§4.1).

| | `memchr_scan.prr` | `swar_scan.prr` |
|---|---|---|
| Prefix / entry points | helpers `msc_`; `memchr_find`, `memchr_selftest` | helpers and API all `swar_`; `swar_selftest` |
| Targets per scan | One byte | One byte, or two bytes in one pass |
| Find API | `memchr_find(addr, len, byte) -> songkhya` | `swar_khonja_bait`, `swar_khonja_newline`, `swar_khonja_duto(a, b)`, `swar_newline_ba_prothom(first)` |
| Count API | None | `swar_gona_bait`, `swar_gona_newline` (exact-mask flag count) |
| Mask exposed | No — internal to the loop | Yes — `swar_mask_bait`, `swar_mask_duto`, `swar_prothom_lane`, `swar_gona_mask`, `swar_broadcast` |
| Std path | `msc_std_khonjo(text, byte)` delegates to std fs `memchr_lekha(&lekha, byte)`; raw-address path cannot build a `&lekha`, so SWAR does the real work there and the selftest cross-checks both paths agree | None |
| Word read | `poro64(addr, i / 8)` — second argument is a word index, `i` always a multiple of 8 | `poro64(addr + pos, 0)` — byte position folded into the address, index 0 |
| Hit resolution | Rescans the hit word lane by lane with `(w >> (k * 8)) & 255` | `swar_prothom_lane(mask)` walks flag bits 128, 128·256, … |
| Selftest | 19 checks | 17 checks |

Shared contract, from both headers:

- Raw-address API: `addr` is a byte address (`songkhya`), `len` a
  byte count. Lane 0 is the lowest byte of the word, i.e. the first
  byte in little-endian memory; lane 7 is the highest.
- Return is the index of the first match (`0 .. len-1`), or `-1`
  when absent, when `len <= 0`, or when `addr <= 0`. Count
  functions return `0` on empty/invalid input instead.
- The target byte is masked with `& 255` first, matching std
  behaviour: searching for `256 + 10` searches for `10`.
- The caller guarantees `addr .. addr+len` is readable; a bad
  address is undefined behaviour, not a checked error. These are
  `onirapod` (unsafe) functions and the contract says so.

## 3. The exact haszero mask (the core trick)

Broadcast the target byte into all 8 lanes, xor with the word:
matching lanes become zero, all others non-zero. Finding zero lanes
is the classic haszero problem, and both modules deliberately use
the **exact** mask rather than the classic subtraction form:

```
ones  = 0x0101010101010101 = 72340172838076673   (1 per lane)
low7  = 0x7f7f7f7f7f7f7f7f = 9187201950435737471 (127 per lane)
highs = 0x8080808080808080 = low7 + ones          (128 per lane)

x    = word ^ (target * ones)          // zero lane = match
mask = ~(((x & low7) + low7) | x) & highs
```

`memchr_scan.prr` writes the same mask as
`uchu ^ (t & uchu)` with `t = ((x & nichu) + nichu) | x`; the two
forms are algebraically identical and must stay that way (§4.1).

Why exact, per both headers:

- **No false flags.** Adding 127 to the low 7 bits of a lane yields
  at most 254, so no carry ever crosses a lane boundary. The high
  bit of `((x & low7) + low7) | x` is therefore clear in exactly the
  zero lanes, and `mask` flags precisely the matching lanes. The
  classic `(x - ones) & ~x & highs` lets a borrow from a zero lane
  set a false flag in the next lane — tolerable for find-first
  (rescan confirms), fatal for counting and for last-position.
  Because this mask is exact, `swar_gona_*` counting and any future
  last-match scan are sound without a confirmation rescan.
- **No checked-arithmetic trap.** The classic form subtracts, and
  under Pirbaba's checked arithmetic an underflow traps. All mask
  arithmetic here runs in `osongkhya64` (unsigned): `(x & low7) +
  low7` peaks at `0xfefe…`, which would overflow signed `songkhya`
  and trap, and broadcasting a high byte (≥128) has the same
  problem. `rupantor` conversions preserve the bit pattern
  (std-verified: `-1` → all bits 1), so the public `songkhya` API
  is unchanged while the internals never trap. Broadcast is also
  safe at the boundary: `255 * ones` is exactly all-bits-1, the
  `osongkhya64` maximum, never past it.

## 4. Design findings to resolve before wiring further

### 4.1 One scan, two implementations

`memchr_find` and `swar_khonja_bait` are the same algorithm with
different hit resolution and different word-read spelling
(`poro64(addr, i / 8)` vs `poro64(addr + pos, 0)` — both rely on
`poro64`'s second argument being a word index; if that std semantic
ever changes, both break, in two places, differently). Wiring rule:
**one canonical scan in the search path.** `swar_scan.prr` is the
superset (two-target, counting, exposed mask), so it is the natural
survivor; `memchr_find` stays only if §6 shows its hoisted-constant
loop (§4.2) measurably beats the `swar_*` call structure, in which
case the hoisting moves into `swar_scan.prr` and `memchr_scan.prr`
shrinks to the std-delegation path (`msc_std_khonjo`) plus its
cross-check selftest. Keeping both loops in production because each
has a selftest is how they drift.

### 4.2 Per-word recomputation in `swar_scan.prr`

`memchr_find` hoists everything loop-invariant: `ekok`, `nichu`,
`uchu`, and the broadcast `chhorano` are computed once, and the
inner loop is load → xor → and/add/or → and/xor → compare.
`swar_khonja_duto` instead calls `swar_mask_duto` per word, which
calls `swar_mask_bait` twice, each of which calls `swar_broadcast`,
`swar_low7_u` (twice), and `swar_highs_u` — and `swar_low7_u` /
`swar_highs_u` each recompute `swar_ones_u() * 127` / `* 128` per
call. Unless Pirbaba inlines and constant-folds all of that (not
established — measure, §6), the two-target scan pays several
function calls and multiplies per 8 bytes to recompute constants.
The fix, if the bench confirms the cost, is mechanical: hoist
broadcasts and constants out of the word loop exactly as
`memchr_find` does, and pass them in. Note also that
`swar_khonja_bait` is `swar_khonja_duto(addr, len, lokkho, lokkho)`
— the single-target case computes the identical mask twice and ORs
it with itself. A dedicated single-target loop (or a `a == b`
shortcut) removes half the mask work on the most common path.

### 4.3 Safety invariants both modules already hold

These are properties of the written code, verified by the
selftests, and any refactor (§4.1, §4.2) must preserve them:

- **Never reads past `len`.** The word loop runs only while
  `pos <= len - 8` (written that way, not `pos + 8 <= len`, so a
  `len` near the `songkhya` limit cannot overflow the comparison);
  the final 0–7 bytes are read one at a time with `poro8`. A buffer
  ending exactly at a page boundary is therefore safe — no
  speculative word read into an unmapped page. This is the
  conservative choice; the faster overlapping-final-word trick
  (re-read the last 8 bytes) is only sound with a readability
  guarantee past `len` that this API does not have.
- **Unaligned addresses work.** x86-64 permits unaligned word
  loads, so `addr` need not be 8-aligned (selftest check 17 in
  `memchr_scan.prr`: `memchr_find(buf + 1, 63, 10) == 62`). The
  cost of unaligned loads that straddle cache lines is a bench
  question (§6), not a correctness one. This assumption is
  x86-64-specific and must be revisited for any other target.
- **Sign-bit words are fine.** A word with byte 200 in lane 7 is a
  negative `songkhya`; `rupantor` preserves bits into
  `osongkhya64` and the mask logic is sign-blind (selftests cover
  this in both modules, plus target 255, target 0/NUL, and the
  borrow-trap lane pattern `0,1,1,1,1,1,1,1`).
- **Boundary honesty.** A match at or past `len` is never reported,
  including in the tail (selftest checks 9/11 in `memchr_scan.prr`,
  12/15 in `swar_scan.prr`); first of several matches wins.

## 5. Wiring plan (search path)

In order, each step gated by §6 before the next:

1. **Keep the one existing gate.** The `memchr_find` whole-file
   prefilter in `search_buf` is the cheapest possible win: one
   SWAR pass replaces discovering absence line by line. It is
   already conditioned correctly (guard set in
   `docs/wired/main-wiring-audit.md` §1: not under `-v`, `-c`,
   `--count-matches` or `--files-without-match`, only when a
   required literal of length ≥ 2 exists, skipped when
   case-insensitive — including inline `(?i)`/`(?x)`, which disable
   the prefilter — and `--json`/`-U` return before it) — bench it
   as-is before touching it (§6.2, `memchr-absent`).
2. **Line splitting via `swar_khonja_newline`.** Replace the scalar
   newline search in the per-line loop. This is the highest-
   frequency scan in the program: every line of every file pays it,
   match or not.
3. **Dual-target single pass via `swar_newline_ba_prothom`.** When a
   required literal exists, one pass finds whichever comes first —
   newline or literal-first-byte — so line splitting and
   prefiltering stop being two passes over the same bytes. The
   caller checks which byte was hit (`swar_bait`) and either closes
   the line or attempts verification. This is the architectural
   step; steps 1–2 are loop replacements. It interacts with the
   streaming design (`docs/wired/streaming.md`): whichever carry
   owns line splitting owns this scan, never both.
4. **Counting via `swar_gona_newline`** where a line count is
   needed without per-line work (e.g. stats), sound only because
   the mask is exact (§3).

Explicit non-goals for this step: real SIMD (no Pirbaba surface for
it yet — SWAR is the ceiling until std exposes vector ops or a
`memchr` intrinsic), multi-byte literal search inside the scan
(BMH/`lit_search_tbl` keeps that job; SWAR only finds candidate
first bytes), and case-insensitive scanning (two targets can cover
one letter's two cases via `swar_khonja_duto`, but that spends the
dual-target budget — bench before promising).

## 6. Bench plan

No result exists until this runs. Two layers: micro (is the loop
fast?) and end-to-end (does the program get faster?), because a fast
loop wired into a pass the program doesn't bottleneck on is a
rounding error with a selftest.

### 6.1 Microbench — the scan in isolation

Variants, same buffer, same target, correctness (returned index /
count) asserted equal across all variants before any timing:

| Variant | What it isolates |
|---|---|
| Scalar byte loop (pre-Step-5 behaviour) | Baseline |
| `memchr_find` as written | Hoisted-constant SWAR |
| `swar_khonja_bait` as written | Call-structure cost (§4.2), incl. double mask |
| `swar_khonja_duto` (newline + first byte) | Dual-target cost vs two single passes |
| Hoisted `swar_*` (only if §4.2 fix lands) | Whether the fix closes the gap to `memchr_find` |
| `swar_gona_bait` | Counting path (no early exit) |

Dimensions, each reported separately, never averaged together:

- **Size:** 64 B, 4 KiB, 64 KiB, 1 MiB, 16 MiB (fits L1 / L2 / L3 /
  RAM regimes; the 64 B row exposes fixed overhead, which decides
  whether short lines should stay scalar).
- **Hit position:** first byte, middle, last byte, absent. Absent
  is the pure-throughput row; first-byte is the overhead row.
- **Density (counting / dual-target):** target every ~80 bytes
  (line-like), every 8 bytes, every byte.
- **Alignment:** `addr` offset 0..7 — unaligned and cache-line-
  straddling loads (§4.3).
- **Tail length:** `len mod 8` ∈ 0..7 at a small size, confirming
  the scalar tail doesn't dominate short buffers.

Report ns/byte and GB/s per cell, median of repeated runs per
`docs/BENCH.md` §7, on a named quiet machine. CI timings are
smoke-grade only (`BENCH.md` §2) and are labelled as such if quoted.

### 6.2 End-to-end — the program

Use `bench/wired_bench.sh`, whose memchr cases already encode the
right shapes, against reference `rg`, output verified equal before
timing (`BENCH.md` §5 correctness gate):

- `memchr-sparse` — `-F needle_wired` planted every 10,000 lines:
  prefilter reject path dominates.
- `memchr-absent` — absent needle sharing the `needl` prefix:
  whole-file gate (§5 step 1) should end the search in one pass;
  exit 1, zero matches.
- `memchr-regex` — regex `needl._wired` on the same haystack:
  required-literal prefilter feeding the regex engine.

Plus the standing `BENCH.md` corpus set (small/large fixtures,
`one-big-file`, `many-lines`, `dense-match`, `no-match`) so a scan
win that regresses dense-match output cost or many-small-files
per-file overhead is visible. Report `-j1` vs `-j1` (engine speed)
and default vs default (user-felt) as separate rows; per-workload
ratios in words ("N× slower"), no blended score. Before/after pairs
are same-session, same corpus, same flags, one wiring step (§5)
at a time — a combined before/after cannot attribute the delta.

### 6.3 Gates

A wiring step lands only if all of these hold:

1. **Correctness:** `memchr_selftest` / `swar_selftest` green,
   `rg_diff` at its current full count or growing, bench outputs
   byte-equal to `rg` on every timed workload.
2. **Target workload improves** by median, beyond run-to-run noise
   (report the spread, not just the median).
3. **No other workload regresses > 5%** by median. A regression
   with a understood cause is written down next to the number; an
   unexplained one blocks the step.
4. **Claim discipline:** until 1–3 are measured, the only permitted
   statement is "SWAR scan written and selftested; speed
   unmeasured." After measurement, claims name the workload, the
   machine, and the ratio — never "fast as ripgrep", never a
   single cherry-picked row.

### 6.4 Open questions the bench must answer

- Does Pirbaba inline/constant-fold the `swar_*` helper calls, or is
  §4.2 a real per-word tax? (Microbench variant rows 2 vs 3.)
- Below what buffer/line length does scalar beat SWAR setup cost?
  That threshold, if it exists, becomes a dispatch rule, not a
  guess.
- Does the dual-target pass (§5 step 3) beat two single-target
  passes once verify attempts on false first-byte hits are counted?
  First-byte density in real text decides this; the sparse corpus
  flatters it, `near-match` punishes it.
- Unaligned-load penalty at offsets 1..7 on the target machine —
  if material, an align-up prologue (scalar to the next 8-boundary)
  is the standard fix, at the cost of the §4.3 simplicity.
