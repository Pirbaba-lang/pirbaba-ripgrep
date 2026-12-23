# Pirbaba problems faced building pirbaba-ripgrep

Protocol: minimal repro, expected vs actual, version, severity,
workaround, right-sized agent count (triage 3 first). Parent forwards
to the Pirbaba creator chat; this repo never patches the compiler.

## R1 — No directory listing in std (readdir)

- Repro: `byabohar std;` — `std/file.prr` has only
  `fail_poro/fail_ache/fail_lekho/fail_muchho`; no way to list a directory.
- Expected: `dir_poro(path)` iterator or equivalent 1:1:1 API.
- Actual: recursive search impossible through std.
- Version: v0.10.0/v0.10.1. Severity: high for CLI tools.
- Workaround: raw `systemcall` getdents64 (217) + O_DIRECTORY in
  `src/walk.prr`, parsing linux_dirent64 by hand.
- Agents: 10 (small std gap) after 3-agent triage.

## R2 — No regex in std

- Repro: no regex module in std.
- Expected: std regex (compile/search) 1:1:1.
- Actual: wrote Thompson NFA engine in this repo (`src/rx_engine.prr`).
- Version: v0.10.x. Severity: medium (ecosystem gap).
- Workaround: own engine; candidate to upstream into std later.
- Agents: 30–50 (big std feature) if upstreamed.

## R3 — No mmap / streaming file read in std

- Repro: `fail_poro` reads whole file into String only.
- Expected: mmap or chunked reader for large files.
- Actual: whole-file read via raw open/read syscalls in `src/main.prr`.
- Version: v0.10.x. Severity: medium (speed/memory on huge files).
- Workaround: growing buffer read loop.
- Agents: 10–20.

## R4 — argv is raw pointers only

- Repro: `jukti_gona()`/`jukti(i)` return argc/argv pointers;
  no std args API returning strings.
- Expected: std args returning `vektor<nijlekha>` or iterator 1:1:1.
- Actual: manual byte loops over argv pointers in `src/main.prr`.
- Version: v0.10.x. Severity: medium (every CLI hits this).
- Workaround: arg_ptr/arg_len/arg_eq helpers.
- Agents: 10.

## R5 — No stat API in std

- Repro: cannot ask "is this path a directory?" through std.
- Expected: `fail_tothyo(path)` stat wrapper 1:1:1.
- Actual: raw `systemcall(4, ...)` stat + mode bit parsing.
- Version: v0.10.x. Severity: medium.
- Workaround: stat_mode() in `src/main.prr`.
- Agents: 10 (with R1, one fs-metadata slice).

## R6 — No mutable globals

- Repro: no apparent mutable global state; state must thread through
  every call as a buffer address.
- Expected: documented global/static mutable state, or clear guidance.
- Actual: one allocated state buffer, offset-addressed, passed everywhere.
- Version: v0.10.x. Severity: low-medium (design friction, P9-adjacent:
  large functions with many locals are risky, state buffer helps).
- Workaround: state buffer pattern, small functions.
- Agents: 3 triage to confirm intended design, then 10–20 if feature.

## R7 — Bitwise/shift operators are a syntax error (v0.10.1)
- Repro: `dhoro x: songkhya = old | (1 << (c % 32));` in a Banglish
  program; also `a ^ b`, `a & b`.
- Expected: LANGUAGE.md §2 lists bitwise/shift in the target subset.
- Actual: `error at ... EN: syntax error`, no hint which operator.
- Severity: medium. Workaround: arithmetic bit set/test via pow2
  division/modulo; xor-with-all-ones via subtraction.
- Recommended agents: 20 (compiler bug class), triage 3 first.

## R8 — Assembler error on two ordinary while-loop functions (v0.10.1)
- Repro: function-level bisect in CI (scripts/bisect_asm.sh) isolated
  `bahir_lekho_fd` (while loop + nested nahole + ferot inside loop +
  systemcall) and `st6x_ongko_gona` (while 9 < n { n = n / 10 }).
  Each alone with stubs: `EN: assembler error`, no location.
- Expected: compile, or a located diagnostic.
- Actual: unlocated assembler error. Recursive rewrites of both
  functions compile and pass all tests.
- Severity: high (silent codegen failure class; cf. P9).
- Recommended agents: 50 (miscompile/codegen class), triage 3 first
  with the two repro functions from git history (pre-40de2cb).

## R9 — Error positions are expanded-source line:col, unmapped (v0.10.1)
- Repro: any error in a spliced module reports e.g. `error at 1629:43`
  in the post-splice source; no file name, no source snippet.
- Expected: original file:line:col.
- Actual: coordinator had to simulate the splice and add a CI
  per-module compile-check step to locate errors.
- Severity: medium (DX). Workaround: scripts/check_modules.sh.
- Recommended agents: 10-20.

## R10 — Keyword/builtin names as identifiers fail cryptically
- Repro: variables/params named `arg`, `argc`, `na`, `thik`, `doirgho`,
  `out`, `left`, `right` produced syntax/type errors at unrelated
  positions; `thik` is Ok, `na` is not, `doirgho` is len in Banglish.
- Expected: "reserved word" diagnostic naming the identifier.
- Actual: generic syntax error. Workaround: rename.
- Severity: low-medium. Recommended agents: 10.

## R11 — No SIGPIPE / signal handling API (Step 2)
- Repro: output piped to `head -1`; no std way to ignore/handle SIGPIPE.
- Expected: signal API 1:1:1 or documented default.
- Actual: raw write returns -EPIPE; handled manually in output buffer,
  search stops, exit 0.
- Version: v0.10.1. Severity: low-medium. Workaround: EPIPE check.
- Agents: 10.

## R12 — d_type symlink + lstat raw only (Step 2, extends R1/R5)
- Repro: --follow needs symlink detection + dev/ino loop protection;
  std has no lstat/stat/readdir entry type API.
- Actual: raw getdents64 d_type + stat/lstat syscalls, mode/dev/ino
  parsed by hand from struct stat offsets (Linux x86_64 specific).
- Severity: medium. Agents: 10 (with R1/R5 fs slice).

## R13 — No memchr / SIMD byte scan, bitwise ops missing (extends R7)
- Repro: speed-critical scan wants word-at-a-time/SIMD memchr;
  no std memchr, and `| & ^ <<` are syntax errors (R7), so SWAR
  tricks are arithmetic-only and slow.
- Actual: Boyer-Moore-Horspool skip + required-literal prefilter.
- Severity: medium for speed tools. Agents: 20 (with R7).

## R14 — NFA has no capture/priority span API (Step 2 -o)
- Repro: -o needs leftmost-first match spans like Rust regex;
  our Thompson NFA (written because std has no regex, R2) only
  answers existence; span search is leftmost-longest subset.
- Actual: rx_find_span anchored re-scan per start (O(n^2) worst).
- Severity: low-medium. Agents: 30-50 if std regex (R2) lands with spans.

## R15 — No env API in std (Step 3)
- Repro: HOME/XDG_CONFIG_HOME/RIPGREP_CONFIG_PATH needed for global
  ignore + config; std has no getenv.
- Actual: read /proc/self/environ by hand (Linux-only).
- Version: v0.10.1. Severity: medium. Agents: 10.

## R16 — Thread worker must be safe fn, state sharing unclear (Step 3)
- Repro: parallel search needs worker sharing pattern/paths; no mutable
  globals (R6), onirapod state buffer passed as scalar address.
- Actual: per-worker G clone + capture buffer, contiguous chunks,
  sorted merge. Prog scratch is per-worker (recompiled).
- Severity: medium. Agents: 20 (docs + scoped-thread guidance).

## R17 — No dlopen/FFI dynamic loading story for libpcre2 (Step 3)
- Repro: -P PCRE2 needs libpcre2-8 at runtime; extern "C" import
  linking story for a released-binary build is unclear.
- Actual: -P accepted; lookaround/backreferences error exit 2
  "PCRE2 unavailable", never faked. CI probes ldconfig.
- Severity: medium. Agents: 30-50.

## R18 — No isatty / terminal API (Step 3)
- Repro: --color auto needs isatty(1).
- Actual: raw ioctl TCGETS syscall.
- Severity: low-medium. Agents: 10 (with R11 signal/tty slice).

## R19 — No Unicode tables in std (Step 3)
- Repro: Unicode case folding / \p{L} / \w need tables.
- Actual: ASCII + Latin-1 byte folding + >=128 word-byte subset,
  documented limits.
- Severity: medium. Agents: 30-50.

## R20 — No fork/exec/pipe process API in std (Step 3)
- Repro: --pre / -z decompressors need fork+exec+pipe+wait.
- Actual: raw syscalls 57/59/22/33/61, manual PATH search.
- Severity: medium. Agents: 20-30.

## R1-R14 status at Step 3
- Latest released Pirbaba still v0.10.1 (checked 2026-12-20); no
  R-fix release yet, so all workarounds remain. Local pirba main has
  unreleased std/fs+regex+json modules; CI installs released only,
  so this repo does not depend on them.

## R21 — Assembler error on literal-left comparison (Step 3, HIGH)
- Repro: `onirapod kaj f(cp: songkhya) -> songkhya { jodi 90 < cp { ferot 0; } ferot 1; }`
  and `jodi 65 <= c { ... }` in v0.10.1.
- Actual: unlocated `EN: assembler error`; swapping to `cp > 90` /
  `c >= 65` compiles. Bisected per-function in CI (run 50527528027):
  every failing simple predicate had literal-left `<`/`<=` against a
  variable; 77/81 Step 3 modules hit it.
- Workaround: never write literal-left comparisons; script-swapped
  across src/. Reserved identifiers `thik`/`bhul`/`arg`/`na`/`out`
  as variables also error cryptically (R10 class) — renamed.
- Severity: high (ordinary code, no location). Agents: 50.

## R22 — Expanded-source size limit, unlocated syntax error (Step 3)
- Repro: main including 81 Step 3 selftest modules (~52k expanded
  lines) fails `error at 32984:35 EN: syntax error` in v0.10.1;
  prefix-bisect in CI: adding st3_lookaround_model as 92nd module
  first fails, every module compiles standalone.
- Workaround: Step 3 selftest modules run as per-module binaries in
  CI (scripts/run_st3_selftests.sh); main --selftest keeps 40/40.
- Severity: high (no limit stated, error unlocated). Agents: 50.

## Step 4 note

R1-R22 fixes are in released Pirbaba v0.11.0. This repo's workarounds
(raw getdents64/stat syscalls, /proc/self/environ, ioctl isatty) are
removed only where CI proves the new std APIs in the shipped binary;
until then they remain, tracked per-problem above. PCRE2 dlopen
(R17), Unicode tables (R19), and memchr/SIMD (R13) remain the
blockers for the model-only modules.

## R23 — 0.11 reserved-word expansion breaks existing code (Step 4)
- Repro: code valid under 0.10.1 using identifiers `talika`, `gun`,
  `prokar`, `bahir`, `shorashori`, `choloman`, `arg`, `opekkha`,
  `macro`, `bhul`, `argc`, `lekha`, `kaj` as variable/function names
  fails to compile under 0.11.0 (24 modules in this repo, incl. 10
  previously-green Step 3 modules). No migration note or rename tool.
- Expected: reserved-word additions announced with a migration path,
  or context-sensitive keywords that do not break existing names.
- Workaround: renamed all occurrences in this repo (`talika_buf`,
  `gunok`, ...). Severity: medium. Agents: 10.

## R24 — `fn_` inside an identifier: unlocated syntax error (Step 4)
- Repro: functions named `st4pa_fn_arg_gona` / `st4pa_fn_code` in
  v0.11.0 fail with a bare syntax error at the call site; renaming to
  `st4pa_kaj_*` compiles. `fn` appears to be lexed as a keyword even
  inside a longer identifier, or the error is mislocated.
- Expected: identifiers containing `fn_` compile, or a located error
  naming the reserved fragment.
- Workaround: renamed. Severity: medium. Agents: 20.

## R25 — `poro64`/`lekho64` index semantics undocumented (Step 4)
- Repro: `poro64(buf, i)` / `lekho64(buf, i, v)` take a word index,
  not a byte offset; this is stated only in docs/ARCHITECTURE.md, not
  where the builtins are documented for users. Code written with byte
  offsets (`i * 8`) silently writes 8x past the allocation (heap
  corruption, segfault in st4_flag_suggest).
- Expected: builtin reference states word-index semantics loudly, or
  byte-offset variants exist with distinct names.
- Workaround: fixed call site. Severity: medium. Agents: 5.

## Step 5 candidates (R26+) — UNVERIFIED until CI

The entries below were candidates logged during Step 5 wiring,
before any CI run on the wired tree. R28 has since been confirmed
and fixed in pirbaba-lang main (unreleased; see its entry). The
R26/R27 candidates still need a minimal repro confirmed in CI
(released Pirbaba only) before forwarding as real findings; until
then, treat them as risks with planned workarounds, not findings.
(Note: the R26/R27 entries at the end of this file are separate
Step 5 findings that reused those numbers — numbering collision
left as-is, not silently renumbered.)

## R26 (candidate, unverified) — Reserved-word expansion may break new Step 5 modules
- Context: R23 — 0.11.0 reserved-word additions (`talika`, `gun`,
  `prokar`, `bahir`, `shorashori`, `choloman`, `arg`, `opekkha`,
  `macro`, `bhul`, `argc`, `lekha`, `kaj`) broke 24 modules here,
  incl. 10 previously-green ones, with no migration note or rename
  tool. Step 5 adds ~36 new wired modules (`src/buffered_out.prr`,
  `src/cli_args.prr`, `src/pcre2_dl.prr`, `src/type_registry.prr`,
  ...) written against the current reserved set.
- Risk: the next reserved-word expansion (new std modules landing
  with new keywords/builtins) can break these modules the same way,
  and unlocated/cryptic errors (R10/R21/R24 class) make the breakage
  expensive to bisect across 249 src files.
- Expected: reserved additions announced with a migration path, a
  rename/check tool, or context-sensitive keywords that do not
  break existing identifiers; at minimum a located error naming
  the reserved word.
- Workaround (planned): keep new-module identifiers prefixed/
  suffixed (`*_buf`, `*_gona`, module prefixes) and away from
  plausible future keywords; rename on CI failure.
- Severity: medium if it recurs. Agents: 10 (after 3-agent triage),
  only if CI confirms a break.

## R27 (candidate, unverified) — Expanded-source limit risk returns at Step 5 scale
- Context: R22 — main including 81 Step 3 modules (~52k expanded
  lines) failed with unlocated `error at 32984:35 EN: syntax error`
  in v0.10.1; every module compiled standalone. Workaround was
  per-module selftest binaries in CI.
- Risk: Step 5 wires the new modules into the shipped binary
  (`src/main.prr` 4,574 lines; 249 src files, ~160k lines total in
  tree). If the expanded-source limit still exists in the released
  compiler at this scale, the wired build fails the same unlocated
  way, and prefix-bisecting 36 new modules in CI is the only
  diagnosis path.
- Expected: limit raised/removed, or a located error stating the
  limit and the module that crossed it.
- Workaround (planned): keep per-module selftest binaries
  (`scripts/run_wired_selftests.sh`); if the wired main fails,
  split selftests out of the shipped binary first, then bisect.
- Severity: high if it recurs (blocks the wired binary).
  Agents: 50 (with R22) if CI confirms; 3-agent triage first.

## R28 — std `dl` call arity ceiling (<=3 args) blocks real PCRE2 calls (Step 5/6, fixed in main, unreleased)
- Context: R17 — no dlopen/FFI story for libpcre2. Step 5 seat 11
  (`src/pcre2_dl.prr`) now probes libpcre2-8 via std `dl`
  (`dl_kholo`/`dl_chinno`/`dl_bondho`, `dl_dak2`/`dl_dak3` small
  calls) and resolves 14 symbols (12 required). But std `dl` only
  offers calls up to 3 arguments: `pcre2_compile_8` takes 6 and
  `pcre2_match_8` takes 7, so the probe can resolve symbols and
  call small ones (`pcre2_config_8`, error message) yet cannot
  compile or match — real -P stays unavailable.
- Risk/limit: without a wider call_ptr (dl_dak6/dl_dak7 or a
  variadic/typed FFI call), dlopen support is probe-only for any
  C library whose core entry points take >3 args, which is most
  of them. Also unverified: `byabohar dl` forces a dynamic PIE
  build via cc with `--link -lc`; the default static build has no
  dlopen, so the shipped binary's linkage story needs CI proof.
- Expected: std `dl` call variants up to at least 8 args (1:1:1),
  or a documented extern-linking path for released binaries.
- Workaround: Step 5 probe-only module (-P lookaround/backreferences
  error exit 2 "PCRE2 unavailable", never faked); Step 6 real PCRE2
  execution via a hand-built trampoline around the arity ceiling
  (lookahead/backreference 21/21, CI green 50622381295).
- Severity: medium (blocked R17 closure until the trampoline).
  Agents: 20-30 (with R17).
- Status: **fixed in pirbaba-lang main a902831e** (suite 1459/1459),
  unreleased — CI here still installs Pirbaba 0.11.0, so the
  trampoline workaround stays live until a release carries the fix
  and CI proves the wider std `dl` calls in this binary.

## R26 (medium, 10 agents): no nijlekha -> &lekha coercion / slice-from-String API
Building a nijlekha path then calling std fs APIs taking &lekha fails type mismatch; fat-slice construction via dhar_thikana also type-errors. Workaround used: internal fs_i_* ptr APIs. Repro: src/fs_stat.prr history Step 5 fix5/fix6.
## R27 (medium, 10 agents): overflow panics in checked arithmetic helpers
ager+delta and mot*100 overflow-panic (exit 101) before guard can run; guards must pre-check bounds. Found in stats_report selftest.

## R29 — No `\r` escape in string literals (Step 6)
- Repro: a string literal containing `"\r"` does not produce a CR
  (0x0D) byte; the escape is missing from the literal escape set.
- Expected: `"\r"` yields the carriage-return byte, like the other
  standard escapes, 1:1:1.
- Actual: no CR byte from the literal; code needing CR (CRLF
  handling, binary/line-ending checks) cannot write it directly.
- Version: Pirbaba 0.11.0 (CI). Severity: low-medium (escape
  completeness; silent wrong bytes if unnoticed).
- Workaround: construct the CR byte numerically instead of via a
  string literal escape.
- Status: **fixed in pirbaba-lang main a902831e** (suite 1459/1459,
  same commit as R28), unreleased — CI here still installs Pirbaba
  0.11.0, so the workaround stays until a release carries the fix
  and CI proves `"\r"` in this binary.
## R30 — osongkhya64 arithmetic traps on overflow/underflow (released 0.11.0)

- Found: Step 7 speed slice, CI run 50655046290. Classic SWAR
  haszero mask `(x - ones) & ~x & highs` in `memchr_find` crashed
  `--selftest` (exit 101, no output) at `memchr_selftest`.
- Expected: unsigned 64-bit arithmetic wraps, as SWAR idioms
  require (haszero subtraction borrow, multiply-trick count);
  or documented wrapping builtins.
- Actual: trap (exit 101) in released Pirbaba 0.11.0 — memchr
  classic mask and swar multiply-count both crashed --selftest
  in CI (runs 50655046290, 50655431562).
- Workaround: exact mask (no subtraction), lane-add count (no
  multiply); 32-byte unroll kept.
- Status: open, to send to Pirbaba creator chat. Suggested agents: 3 triage.

## R31 — released 0.11.0 prebuilt partition rejects larger library entries
`pirbaba publish --prebuilt` on a self-contained English entry with
sibling-module imports, or a larger entry (~10KB with selftest), fails
"ineligible surface" on released 0.11.0, while minimal packages and
each half of the entry publish fine. Workaround in Step 7: compact
self-contained subset entry (glob/ignore/literal, staged publish).
Trilingual/large-library partition fix exists in pirbaba-lang main
(932bff42) but is unreleased; CI receives 0.11.0. Suggested: 3 triage
agents to confirm the exact size/surface threshold and release it.

## R32 — No SIMD/vector intrinsic or memchr builtin (Step 8 ask)
SWAR 8-byte scan is the ceiling vs rg SIMD memchr; bench Step 7
6.00/25.65/28.12/7.60x slower. Ask smallest-first: (1) tzcnt/
popcnt builtins (1 agent), (2) simd_memchr(ptr,len,byte) SSE2
baseline builtin (2-3 agents), (3) std memchr adopt SWAR mask
(1 agent). Detail + minimal repro: docs/step8-simd-ask.md.
Status: to send to Pirbaba creator chat with Step 8 report.

## R33 — Bangla-named package functions break prebuilt partition (0.11.0)
Step 8 CI run 50725180077: `pirbaba publish --prebuilt` on
src/lib.prr with Bangla wrappers (কাজ গ্লব_মিলে etc.) fails
"assembler error (compiler bug: emitted asm rejected)", symbol
fn___pir_pkg_...__fn__xe0_xa6..._(text: &লেখা, ...) — signature
leaks into asm symbol. Source build of same Bangla aliases in
facade works (consumer bangla:1). Workaround: package entry
English+Banglish only, Bangla facade-only. Suggested: 3-5 agents
(symbol mangling for non-ASCII idents in partition codegen).

## R34 — Parallel recursive search segfaults after large if-chain addition (0.12.0)
Step 14 CI runs 51034002475 and 51034399298: adding 300
`rx_in(cp, lo, hi)` if-branches to `rx_word_cp` (401 -> 701
branches; split into a second 300-branch function also
failed) made auto-parallel recursive searches segfault
(exit 139) in 4 test cases (19/20/22/41), while sequential
search and selftest passed. Workaround shipped: SMP ranges
as a compact sorted decimal table string parsed in a loop
inside `rx_word_cp`, plus frontier helper functions inlined
(rx_engine function count back near Step 13); CI green
51037716121. Minimal repro shape: module with a ~700-branch
if-chain function + thread workers (suta_chalu) searching
>=8 files recursively. Suggested: 3-5 agents (codegen
branch-offset / function-table / thread-stack triage).
Status: to send to Pirbaba creator chat with Step 14 report.

Step 15 update (pending CI proof): R32 SIMD memchr is in
released 0.13.0 and wired here; R33 Bangla package
wrappers restored; R34 root cause was the 0.12
frame-placeholder flush bug, fixed in 0.13.0, compact
table replaced by the 701-branch chain. R30 exact mask
and R31 compact entry stay until separately proven.

0.13.1 re-pin update (CI green 51079287244, commit aea18a7):
PROBE R30 PASS -- osongkhya64 classic-mask subtraction and
multiply count now wrap (exit 42 probe). PROBE R31 PASS --
full-facade sibling-import entry publishes --prebuilt.
Workaround removal itself lands in Step 16 under gate proof.

Step 16 update (CI green 51083625171, commit a93a321):
R30 workaround removed (classic mask + multiply count in
shipped code, gates green). R31 workaround removed
(package entry is full facade, prebuilt consumer asserts
regex/lines). Both closed on released 0.13.1.

## R35 — Concurrent PCRE2 dl_dak exec segfaults in worker threads (0.13.1)
Step 19 gate parallel_pcre2: -j4 -P 'needl(?=e)' over
40 files x 2000 lines segfaults (exit 139, empty stdout),
-j1 correct. CI 51136801861 red 15/16; fix1 serial
match_data precreate (ee59cf1) CI 51138040009-o eki
segfault, tai match_data creation na, concurrent
pcre2exec_match-i doshi: per-worker match_data + per-match
context, shared compiled code, dl_dak3 trampoline stub
shared. PCRE2 C API ei shape-e thread-safe howar kotha;
sandeho Pirbaba dl_dak/thread stack (worker 1MiB) ba
trampoline reentrancy. Workaround Step 19: PCRE2 active
hole sequential dispatch (output ek-i, speed limit).
Minimal repro: pirbaba-ripgrep -j4 -P 'needl(?=e)' many/
(40 file, proti 2000 needle line) vs -j1. Suggested:
3-5 agents (dl_dak codegen/thread-stack/FFI triage).
Status: creator chat-e pathano Step 19 report-e.

## R36 — simd_memchr in rx_first_find hangs (0.13.1, Step 22)
First-byte-set scan-e simd_memchr bosale hang: count 2..4
chunked min-of-N (128B chunk, porer scan sera hit-e seemito)
candidate gate first_long_count (-c 'cat|dog' nl2.txt, 4000x
line) timeout CI 51246189102; count 1-only SIMD-o stream
unbounded frontier (-U -q --stats 'needle[0-9]*' big.txt)
timeout CI 51248726272. SWAR scan-e eki case thik. Onno
jaygay (literal_fast/memchr_scan) simd_memchr thik chole.
Sandeho: rx_engine module-e intrinsic codegen / nested loop
+ onirapod intrinsic interaction. Workaround: SWAR-i thake.
Minimal repro: Step 22 commit eb287c3/6006147, verify_
candidate first_long_count / verify_step12 stream_stats_
unbounded_frontier. Suggested: 3 agents (codegen triage,
minimal .prr repro, intrinsic audit).
Status: creator chat-e pathano Step 22 report-e.
