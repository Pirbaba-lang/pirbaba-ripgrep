# Gate ledger

| Step | Commit | CI | rg_diff | Speed vs rg | Wired | Model-only |
|---|---|---|---|---|---|---|
| 1 | 214535d | 50523108234 green | 50/50 | ~40-70x slower | NFA regex, getdents recursion, CLI subset | - |
| 2 | 5422956 | 50524899443 green | 85/85 | 6.1-6.9x small, 29-33x large | gitignore, glob, context, {m,n}, robustness | - |
| 3 | f6562e9 | 50529832582 green | 122/122 | 4.67x small, 21.3x large | parallel -j, mmap, types, replace, json, sort, multiline | PCRE2, Unicode full, streaming |
| 4 | 8c2139b | 50592976351 green | 122/122+16/16 | 6.0x small, 26.45x large | --engine, --generate, hyperlink, --trim | PCRE2 FFI, Unicode, streaming, SIMD |

Problems: R1-R22 fixed in Pirbaba 0.11.0 release; R23-R25 fixed in pirbaba-lang main, unreleased at Step 5 launch.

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
