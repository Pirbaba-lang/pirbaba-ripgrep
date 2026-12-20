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
