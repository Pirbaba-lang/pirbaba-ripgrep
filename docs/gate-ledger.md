# Gate ledger

| Step | Commit | CI | rg_diff | Speed vs rg | Wired | Model-only |
|---|---|---|---|---|---|---|
| 1 | 214535d | 50523108234 green | 50/50 | ~40-70x slower | NFA regex, getdents recursion, CLI subset | - |
| 2 | 5422956 | 50524899443 green | 85/85 | 6.1-6.9x small, 29-33x large | gitignore, glob, context, {m,n}, robustness | - |
| 3 | f6562e9 | 50529832582 green | 122/122 | 4.67x small, 21.3x large | parallel -j, mmap, types, replace, json, sort, multiline | PCRE2, Unicode full, streaming |
| 4 | 8c2139b | 50592976351 green | 122/122+16/16 | 6.0x small, 26.45x large | --engine, --generate, hyperlink, --trim | PCRE2 FFI, Unicode, streaming, SIMD |
| 5 | 1843432 (docs de71836) | 50604973154 green | 122/122+41/41 wired | 6.20x small, 26.82x large | memchr prefilter, Latin-1 fold, module-level std APIs | PCRE2 execution, full Unicode folding, true streaming main path, SIMD main scan |
| 6 | 600ac7f | 50622381295 green | 122/122+41/41 wired+51/51 mainpath | 5.71x small, 28.62x large | PCRE2 dlopen execution, Greek/Cyrillic folding, streaming >=16MiB plain mode, env/TTY std API, SWAR line scan, binary-notice parity | SIMD beyond memchr prefilter + line scan; flag surface ~117/190 |

Problems: R1-R22 fixed in Pirbaba 0.11.0 release; R23-R25 fixed in pirbaba-lang main, unreleased at Step 5 launch. R28/R29 fixed in pirbaba-lang main a902831e (suite 1459/1459), unreleased — CI still installs Pirbaba 0.11.0, so their workarounds stay live here.

## Step 5 gate
Move model-only to WIRED in shipped binary + remove R1-R22 workarounds with Pirbaba 0.11 std APIs.
- [ ] workaround removal per-item CI-proven
- [ ] streaming chunked search wired
- [ ] Unicode tables/folding wired
- [ ] SIMD/memchr scan wired + measured
- [ ] PCRE2 FFI/dlopen or honest exit 2
- [ ] fuller type registry/flag surface

## Step 5 result (CI green 50604796127, commit 1843432, Pirbaba 0.11.0)
- rg_diff 122/122, wired_rg_diff 41/41, SELFTEST OK 49/49, WIRED 19/19, FEATURE 20/20
- Speed measured: small 6.20x slower, large 26.82x, regex 28.64x, no-match 5.60x (no improvement claimed)
- Wired in binary: memchr prefilter, SWAR/streaming/unicode/pcre2-dl/fs_walk/env/tty selftests in-binary (49), Latin-1 fold in literal search
- Module-level wired (per-module CI): fs/stat/args/env/tty/signal/mmap/stream/process/dl/unicode/type/flag + 20 feature modules
- Still model/not in main search path: full Unicode search folding beyond Latin-1, true streaming main path, PCRE2 match execution (dlopen probe only, -P lookaround exit 2), SIMD main scan beyond memchr prefilter
- Workarounds: new std-API modules exist and compile/run in CI; main walk/stat/env raw syscalls not yet replaced in main path
- Docs close-out commit de71836, CI green run 50604973154 (code-green 1843432 / run 50604796127 above)

## Step 6 result (CI green 50622381295, commit 600ac7f, Pirbaba 0.11.0, vs rg 15.1.0)
- rg_diff 122/122, wired 41/41, mainpath 51/51
- PCRE2 real execution via dlopen: lookahead/backreference 21/21
- Unicode folding Greek/Cyrillic 35/35
- True streaming for plain mode, files >=16MiB
- env/TTY via std API, SWAR line scan, binary-notice parity
- Speed measured: small 5.71x slower, large 28.62x, regex 29.14x, no-match 8.91x (no improvement claimed; CI runner noise, large/regex/no-match ratios worse than Step 5)
- Limits, honestly: flag surface ~117/190; main walk/stat still raw syscall at 32 sites, SIGPIPE ignore not wired; streaming only plain mode >=16MiB, with defects — byte-offset wrong after first chunk, `-q`/`-m`/`-l` scan to EOF, stats matches not updated, read error treated as EOF; SIMD main scan not beyond memchr prefilter + line scan; `--pcre2-version` refused exit 2; many verify_*.sh scripts are not CI gates

## Step 7 gate (in this push, CI verdict pending — unverified)
Written is not working: nothing below is proven until CI is green on the exact commit.
- [ ] streaming defect fixes (byte-offset, `-q`/`-m`/`-l` early exit, stats matches, read-error handling)
- [ ] reusable library slice
- [ ] walk/stat std API in main path + SIGPIPE ignore wired
- [ ] flag surface widened beyond ~117/190
- [ ] speed/SIMD work, measured in CI bench (no claim without numbers)
- [ ] docs fold (this ledger, BENCH, PARITY, README, PIRBABA_PROBLEMS)

## Step 7 result (CI green)
- Commit `5f3faa2`, CI run `50676825733` GREEN, Pirbaba 0.11.0, reference rg 15.1.0.
- Counts: selftest 49/49, ST3 81/81, cases 60/60, rg_diff 122/122,
  wired 41/41, mainpath 51/51, streaming 22/22, flags-step7 50/50,
  library consumer 8/8, prlib consumer OK (prebuilt ripgrep_lib 0.7.0).
- Verify gates: 20 scripts + flags in CI. Not gate-ready, measured:
  glob 32/80, trim 45/82, types 33/56 (honest failing lists kept).
- Bench vs rg: small 6.00x, large 25.65x, regex 28.12x, no-match
  7.60x slower. Mixed vs Step 6 (5.71/28.62/29.14/8.91): no blanket
  speed-improvement claim.
- Flag surface ~172/194 rg-16 names (117 baseline + 38 easy + 17 medium).
- Limits: streaming plain mode only; library package entry is compact
  self-contained subset (glob/ignore/literal, no class/escape in
  package glob, no lib_selftest) because released 0.11.0 prebuilt
  partition rejects larger/sibling-importing entries (R31); Bangla
  script aliases absent; SIMD absent (SWAR unroll only); raw stat
  remains for atime/ctime.

## Step 8 gate (in this push, CI verdict pending — unverified)
- [ ] glob verify gate (was 32/80)
- [ ] speed measured vs Step 7 6.00/25.65/28.12/7.60x
- [ ] flag parity 190/194 + 4 named refusals, verify_flags_step8 gate
- [ ] trim (was 45/82) + types (was 33/56) verify gates
- [ ] library depth + prlib consumer proof (0.8.0)
- [ ] streaming context/JSON/count-matches/-U-fixed verify gate

## Step 8 result (CI green)
- Code commit `6f5c6d5`, CI run `50725975741` GREEN, Pirbaba
  released 0.11.0 (0.12 not yet released; no repin), rg 15.1.0.
- Counts: selftest 49/49, cases 60/60, rg_diff 122/122, wired
  41/41, streaming 50/50, glob 80/80 (was 32/80), trim 82/82
  (was 45/82), types 56/56 (was 33/56), flags-step8 58/58,
  library consumer 11/11, prlib consumer OK (0.8.0).
- Bench vs rg slower: small 3.57x, large 15.57x, regex 12.07x,
  no-match 14.71x. Vs Step 7 (6.00/25.65/28.12/7.60): small,
  large, regex better; no-match ratio worse (rg 14ms floor).
  Mixed, no blanket claim. No SIMD (R32 ask sent).
- Flags 190/194 wired + 4 named refusals accounted.
- Limits: streaming regex/PCRE2 multiline, -o, passthru,
  stop-on-nonmatch, UTF-16, multi-pattern fallback; package
  Bangla aliases facade-only (R33); types 49 names vs rg 203;
  unicode preview codepoints not graphemes.

## Step 9 gate (CI green 50729347099, commit 6077b07, Pirbaba 0.11.0)
- [x] candidate-line iteration, verify_candidate 22/22
- [x] prefix-anchored verify + span prefilter gate
- [x] long-needle SWAR scan (no-match 206->64ms)
- [x] Horspool skip precompute + inline verify bytes
- [x] regex VM leaf fast path + class shift/and
- [x] sized read / path_cmp word prefix / 256KiB out buffer
- [x] bench median/min/max; vs Step 8 3.57/15.57/12.07/
      14.71x now 2.57/9.33/6.75/4.92x, absolute ms in BENCH
- [x] all gates green (cases 60/60, rg_diff 122/122, wired
      41/41, mainpath 51/51, streaming 50/50, glob 80/80,
      trim 82/82, types 56/56, flags-step8 58/58, library
      11/11, prlib consumer OK 0.9.0, candidate 22/22)
- Limits: no SIMD in 0.11.0 (R32 queued); candidate path
  excludes context/invert/passthru/stop/PCRE2/JSON/multi/
  streaming; no-required-literal patterns still full VM
  (first-byte-set skip is next regex slice); osongkhya64
  overflow/underflow traps (R30) bar classic SWAR mask and
  multiply popcount.

## Step 10 gate (CI green 50976732233, commit 357386d, Pirbaba 0.12.0)
- [x] default threads auto (0 sentinel; `-j1` single,
      `-jN` explicit, `-j0`/no `-j` auto)
- [x] auto heuristic: count<8 sequential,
      workers=min(cpu_count, count/4), <2 sequential
- [x] `--files`/stdin/single-file/`-q` never spawn workers
- [x] deterministic sorted merge; output identical
      auto vs `-j1` vs `-jN` (CI cmp on large corpus)
- [x] version 0.10.0 (binary + library), prlib consumer OK
- [x] all prior gates still green (rg_diff 122/122, wired
      41/41, streaming 50/50, glob 80/80, trim 82/82,
      types 56/56, flags-step8 58/58, library 11/11,
      candidate 22/22)
- [x] bench default-vs-rg measured 1.67/5.23/3.77/2.90x
      vs Step 9 2.57/9.33/6.75/4.92x; `-j1` large 132ms
      vs auto 68ms (docs/BENCH.md, variance noted)
- [x] Pirbaba 0.12.0 re-pin: borrow fix + real-CR (R29)
      library expectation; first push red at library
      selftest, fix1 green — both runs on record

## Step 11 gate (CI green 50987406575, commit 85e6edb)
- [x] Python zero: 7 runners rewritten sh, embedded python3
      (PTY/JSON) replaced, code.py fixture renamed, CI gate
- [x] first-byte-set skip rx_search + unicode byte mode /
      grapheme preview / folding expansion (candidate 47/47,
      unicode 64/64)
- [x] types 49 -> 208 listed (rg 14.1.0 203 + 5 extension;
      CI rg 15.1.0 drift report-only; types 163/163)
- [x] streaming residue -o/passthru/stop/multi/UTF-16 wired
      (streaming 50/50 + step11 21/21);
      regex/PCRE2 multiline honest fallback
- [x] fix7 word/line/CR: `-w` half-boundary assertions,
      `-x` exact, last-wins, empty pattern, plain CR in
      line / `--crlf` strip-before-LF (verify_word 97/97;
      first fix7 push red at flags-step8 null_data_then_crlf,
      fix7b green — both runs on record)
- [x] bench default-vs-rg 1.60/4.73/3.90/2.30x slower
      (docs/BENCH.md, variance noted)
- [ ] SIMD blocked: released 0.12.0 has none, 0.13 unreleased (R32)
- [x] version 0.11.0 binary + library, PRLIB CONSUMER OK

## Step 12 gate (CI green 51026813256, commit 1777d19)
- [x] CRLF engine semantics: --crlf/(?R) scoped, plain vs
      crlf $/^/dot, -o CRLF terminator + internal CR strip;
      verify_flags_step7 no-crlf pin flipped 0 -> 1 (rg)
- [x] -U -F -w/-x validation (empty/overlap/crlf matrix)
- [x] unicode word table neighbours + op25 \w consumption,
      POSIX ASCII-only, invalid asymmetry -w vs \b
- [x] PCRE2 unicode-always + MULTILINE + (*CRLF), PCRE2 -U
      buffered fix
- [x] bounded-window -U streaming exact; unbounded/
      lookaround fallback mmap, stats-bytes discriminator
- [x] verify_step12 64/64, word 97/97, flags-step7 50/50;
      bench 1.60/4.58/3.82/2.27x slower (docs/BENCH.md);
      first push red at 28_crlf plain-$ pins, fix1 --crlf;
      fix2/fix3 verify_step12 expected values — all on record
- [ ] SIMD blocked: released 0.12.0, 0.13 unreleased (R32)
- [x] version 0.12.0 binary + library, PRLIB CONSUMER OK

## Step 13 gate (CI green 51030002142, commit d7803a2)
- [x] word table expansion: ~380 ranges (Unicode 15.0
      L+M+Nd+Pc+Nl + circled Other_Alphabetic), still subset
      (SMP historic scripts, post-15.0 non-word)
- [x] \d\D\s\S unicode Nd/White_Space op25 bits 8/16/32/64,
      --no-unicode byte mode, (?-u) scoped restore
- [x] PCRE2 (*ANYCRLF) + always MULTILINE, (*LF) pin;
      lone-CR divergence fixed
- [x] builtin unbounded -U frontier streaming exact,
      O(live candidate + longest line); PCRE2 unbounded
      mmap fallback
- [x] verify_step13 gate wired in CI
- [ ] SIMD blocked: released 0.12.0, 0.13 unreleased (R32)
- [x] version 0.13.0 binary + library

## Step 14 gate (CI green 51039513591, commit b3a1fbb)
- [x] SMP word table: 300 ranges, Unicode 15.0 Word complete
      for SMP (post-15.0 non-word)
- [x] incremental Pike frontier state across refills
- [x] PCRE2 PARTIAL_HARD frontier streaming unbounded -U
- [x] verify_step14 gate wired in CI
- [ ] SIMD blocked: released 0.12.0, 0.13 unreleased (R32)
- [x] version 0.14.0 binary + library
- [x] bench 2.14/5.53/3.94/2.71x slower, -j1 11.06x;
      prior same-code run 1.71/4.73/3.60/2.62x (variance,
      no improvement claim)
- [x] red chain recorded: 51034002475 + 51034399298
      parallel recursive segfault (300-range if-chain;
      compact table fix, R34), 51035095115 lekha_ptr
      unknown in rx_engine, 51035396282 prlib staged
      version, 51035849160 lookaround stats expectation,
      51036392763 PCRE2 match limit + discriminator,
      51037114203 greedy-span discriminator
- [x] fix8/fix9 safety subset: PCRE2 lookbehind/\G/\K/
      verb mmap fallback, PARTIAL_HARD without
      NOTEOL/NOTBOL, UTF holdback, rc<-2 error stop,
      Pike EOF final; verify_step14 19/19, CI green
      51039513591 commit b3a1fbb (fix8 red 51039297259
      extra brace)

## Step 15 gate (pending CI)
- [ ] CI exact Pirbaba 0.13.0 pin + version assert
- [ ] SIMD memchr wired main/prefilter/line/candidate
- [ ] R33 Bangla prebuilt consumer proof
- [ ] R34 701-branch rx_word_cp parallel proof
- [ ] bench default-vs-rg + -j1 recorded
- [x] version 0.15.0 binary + library
Step 15 final: CI green 51048724823 commit cb700b8.
- [x] exact 0.13.0 pin/assert, SIMD memchr wired
- [x] R33 Bangla prebuilt + R34 701-branch proof
- [x] bench 3.75/4.19/3.24/2.60x, -j1 5.41x (mixed)

## 0.13.1 re-pin gate (pending CI)
- [ ] CI exact Pirbaba 0.13.1 pin + version assert
- [ ] all gates green on 0.13.1
- [ ] bench default-vs-rg + -j1 recorded
- [ ] R30/R31 probe verdict recorded
- [x] version 0.15.1 binary + library
0.13.1 re-pin final: CI green 51079287244 commit aea18a7.
- [x] exact 0.13.1 pin/assert, all gates, PRLIB OK
- [x] bench 3.83/4.25/3.15/2.42x, -j1 5.38x (mixed)
- [x] PROBE R30 PASS, PROBE R31 PASS (removal Step 16)

## Step 16 gate (pending CI)
- [ ] BMP word close verify_step16
- [ ] R30 classic mask/multiply gates green
- [ ] R31 full-facade prebuilt consumer (regex/lines)
- [ ] tagged Pike frontier linear discriminator
- [ ] SIMD threshold 64 bench recorded
- [x] version 0.16.0 binary + library
Step 16 final: CI green 51083625171 commit a93a321.
- [x] BMP word close, verify_step16 6/6
- [x] R30 classic mask/multiply, R31 full-facade PRLIB
- [x] tagged Pike linear + leftmost gates
- [x] SIMD threshold 64 tried, rejected, 16 kept
- [x] bench 3.62/3.92/3.07/2.69x, -j1 5.14x (mixed)
