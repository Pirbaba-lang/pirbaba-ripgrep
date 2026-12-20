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
