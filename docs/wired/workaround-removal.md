# Workaround removal — R1–R22 against Pirbaba 0.11 (Step 5)

Source of problems: `docs/PIRBABA_PROBLEMS.md`. Its Step 4 note states
R1–R22 fixes are in released Pirbaba v0.11.0, and that this repo's
workarounds are removed only where CI proves the new std APIs in the
shipped binary. This table is that accounting, one row per problem:
the workaround carried, the 0.11 API that replaces it, the module
that carries the replacement, and its status.

Status vocabulary (honest, no row overclaims):

- **wired** — a Step 5 module uses the real 0.11 std API (not a
  numeric model) and carries a selftest run by
  `scripts/run_wired_selftests.sh`. "Wired" does **not** by itself
  mean swapped into the live path: nine Step 5 modules are imported
  by `src/main.prr` (lines 30–38) and run under `--selftest`
  (49/49), but eight of them are selftest-only there; only
  `memchr_find` (R13) has a production call site. `main.prr` still
  contains 35 `systemcall` sites and `src/walk.prr` 3. Deletion of
  each old workaround from `main.prr` is the pending integration
  step, gated on CI parity (`rg_diff` count must not drop) per
  `docs/step4/WORKAROUNDS.md`. Rows whose module is imported
  selftest-only say so; see `docs/wired/main-wiring-audit.md`.
- **model** — only a numeric/probe model exists; the workaround is
  still the live path in `main.prr`. Nothing may be deleted yet.
- **compiler fix** — no std API involved; 0.11 fixes the compiler
  behaviour. Removal = verify the original repro flips on released
  0.11, then drop the defensive code shape. Until that verification
  is recorded in CI, the defensive shape stays.

| # | Workaround carried (v0.10.x) | 0.11 API | Module | Status |
|---|---|---|---|---|
| R1 | Raw `systemcall` getdents64 (217) + `O_DIRECTORY`, hand-parsed `linux_dirent64` in `src/walk.prr` | std `fs`: `dir_kholo` / `dir_poroborti` / `dir_talika`, `dir_prokar`, `dir_inode`, `dir_bondho` (`.`/`..` skipped by std) | `src/fs_walk.prr` | wired — imported selftest-only; main swap pending (`walk.prr` still live) |
| R2 | Own Thompson NFA engine `src/rx_engine.prr` (no std regex) | std `regex`: `regeks_notun`, `regeks_toiri` / `regeks_toiri_nijlekha`, `regeks_mil_ki`, `regeks_khojo`, `regeks_prothom_khojo`, `regeks_mukto` | `src/std_regex_probe.prr` (probe); live engine still `src/rx_engine.prr` | model — probe only, by its own header; engine deletion gated on subset + speed parity vs `docs/REGEX_SUBSET.md` |
| R3 | Whole-file read via raw open/read, growing buffer in `src/main.prr` | std `fs` mmap: `failmanchitro_notun` / `failmanchitro_kholo` / `failmanchitro_doirgho` / `failmanchitro_bait` / `failmanchitro_nokol` / `failmanchitro_bondho`; chunked reader on std `fs` | `src/mmap_file.prr`, `src/stream_reader.prr` (+ `src/stream_search.prr`) | wired — main swap pending |
| R4 | Raw argv pointers `jukti_gona()` / `jukti(i)`, manual byte loops, `arg_ptr`/`arg_len`/`arg_eq` helpers in `src/main.prr` | std args: `juktisomuho_gona`, `jukti_doirgho`, `jukti_nokol` (owned `nijlekha` copy; out-of-range = length −1, no crash) | `src/cli_args.prr` | wired — main swap pending |
| R5 | Raw `systemcall(4, …)` stat + mode-bit parsing, `stat_mode()` in `src/main.prr` | std `fs`: `fail_tottho`, `poth_dir_ki`, `poth_fail_ki` | `src/fs_stat.prr` | wired — main swap pending; known std gap: no atime/ctime in `fail_tottho` (words 4/6 always 0), so sort-by-atime/ctime stays unserved |
| R6 | One allocated offset-addressed state buffer threaded through every call (no mutable globals) | Language: `sthayi bodlano NAM: songkhya\|bul = sthir-man;` top-level mutable statics (max 64/program, const init, access inside `onirapod` only) | `src/mutable_state.prr` | wired — real mutable globals proven in module; migrating main's state buffer is a separate, sliced change (function sizes stay small) |
| R7 | Bitwise/shift operators were a syntax error; arithmetic pow2 division/modulo bit set/test, subtraction-xor | Language: real `\| & ^ << >>` operators in 0.11 | `src/swar_scan.prr` (real-operator scan; supersedes `st4_swar_scan` model) | wired in scan module; pow2 helpers elsewhere in `src/` still to be deleted site by site |
| R8 | Recursive rewrites of `bahir_lekho_fd` and `st6x_ongko_gona` (ordinary while-loops → unlocated assembler error) | Compiler fix (no API); expected: compile, or located diagnostic | — (sites in `src/main.prr` / output code) | compiler fix — repro-flip verification on released 0.11 not yet recorded; recursive forms stay until then |
| R9 | Error positions in expanded-source line:col; `scripts/check_modules.sh` per-module compile-check in CI to locate errors | Compiler fix: original `file:line:col` diagnostics | `src/st4_error_map.prr` (Step 4 model) | model — no wired replacement; `check_modules.sh` stays until a planted-error CI check proves 0.11 locations |
| R10 | Renaming variables that collided with reserved words (`arg`, `na`, `thik`, `doirgho`, `out`, `left`, `right`); cryptic errors | Compiler fix: diagnostic naming the reserved word | `src/st4_error_msg.prr` (Step 4 model) | model — renames may stay permanently; note R23: 0.11 expanded the reserved set and broke existing names, so this row is not closed by 0.11 alone |
| R11 | Manual `-EPIPE` handling in output buffer (no signal API); search stops, exit 0 | std `fs`: `signal_upekkha` (ignore SIGPIPE up front), `signal_sadharon` (restore default) | `src/signal_api.prr` | wired — main swap pending; contract to preserve: pipe to `head -1` stops promptly, exit 0 |
| R12 | Hand-parsed `d_type`, raw stat/lstat struct offsets for mode/dev/ino (Linux x86_64-specific) for `--follow` loop protection | std `fs`: `dir_prokar` + `dir_inode` (entry type/inode), `fail_tottho_link`, `poth_link_ki` (lstat side) | `src/fs_walk.prr`, `src/fs_stat.prr` | wired — main swap pending; note `dir_prokar` collapses symlink/fifo/socket/device/unknown to one class (3) |
| R13 | No memchr/SIMD scan and no bitwise ops; Boyer-Moore-Horspool skip + required-literal prefilter only | Real bitwise ops (R7) enabling SWAR word-at-a-time scan; no std SIMD memchr claimed | `src/memchr_scan.prr`, `src/swar_scan.prr` | wired — SWAR (8 bytes/word), not SIMD; `memchr_find` is in `main.prr`'s whole-file prefilter, `swar_scan` is selftest-only there; BMH + prefilter are algorithms, not workarounds, and stay if bench favours them |
| R14 | `rx_find_span` anchored re-scan per start (O(n²) worst), leftmost-longest subset, for `-o` | std `regex`: `regeks_prothom_khojo` (leftmost-first span), `regeks_khojo` (leftmost-longest), `regeks_shuru`/`regeks_shesh`, `*_theke` from-offset forms (`nijlekha` only) | `src/std_regex_probe.prr` (probe); live span code `src/st2_span.prr` | model — depends on R2 adoption; `-o`/`-r`/`--json` offsets must match `rg` before the re-scan is deleted |
| R15 | Hand-read `/proc/self/environ` (Linux-only) for `HOME` / `XDG_CONFIG_HOME` / `RIPGREP_CONFIG_PATH` | std `env`: `poribesh_nao`, `poribesh_achhe_ki`, `poribesh_gona`, overlay `poribesh_bosao` / `poribesh_muchho` | `src/env_api.prr` | wired — imported selftest-only; main swap pending; unset vs set-but-empty must stay distinct |
| R16 | Per-worker state clone + capture buffer, recompiled program scratch, contiguous chunks + sorted merge (sharing unclear, extends R6) | Mutable statics (R6) exist but are race-prone across threads (`static mut` class, no atomic claim); no scoped-thread sharing API wired | `src/mutable_state.prr` (single-thread/externally-joined use); models `src/st3_thread_pool.prr`, `src/st4_parallel_tune.prr` | model — per-worker clone stays; deterministic sorted merge is a requirement, not a workaround |
| R17 | `-P` accepted, lookaround/backreferences exit 2 "PCRE2 unavailable", never faked; CI only probes `ldconfig` | std `dl`: `dl_kholo` (= `dl_open`), `dl_chinno` (= `dl_sym`), `dl_bondho` (= `dl_close`), `dl_dak2` / `dl_dak3` | `src/pcre2_dl.prr` | wired probe — real dlopen of libpcre2-8 with symbol check + cache, explicitly not a model; imported into main selftest-only, `-P` search itself not yet wired, exit-2 honesty stays until it is |
| R18 | Raw `ioctl` TCGETS syscall for `--color auto` isatty(1) | std `env`: `terminal_ki(fd)`, `in_terminal_ki` / `aut_terminal_ki`, `terminal_prostho` / `terminal_uchchota` (winsize) | `src/tty_detect.prr` | wired — imported selftest-only; main swap pending (`color_on` raw ioctl still live) |
| R19 | ASCII + Latin-1 byte folding, `>=128` word-byte subset for Unicode case/`\p{L}`/`\w` | std `unicode` (15.0.0, full codespace): `iunikod_chhotohater_koro`, `iunikod_chhotohater_ki`, `iunikod_borohater_ki`, `iunikod_borno_ki`, `iunikod_onko_ki`, `iunikod_shobdo_ki` | `src/unicode_fold.prr`, `src/unicode_class.prr` | wired — imported selftest-only; main swap pending; README/PARITY subset wording must be updated in the same change that swaps main |
| R20 | Raw syscalls 57/59/22/33/61 (fork/execve/pipe/dup2/wait4) + manual PATH search for `--pre` / `-z` | std `process`: `prokriya_*` (PATH search, merged env to child, stdin `/dev/null`, stdout pipe, exec failure as −errno via close-on-exec pipe, child reaped, exit 0–255 or 128+signal) | `src/process_api.prr` | wired — main swap pending; known std gap: no `nijlekha` variant for prog name, so known-program literal dispatch remains until std adds one |
| R21 | Never write literal-left comparisons (`90 < cp` → unlocated assembler error); script-swapped to `cp > 90` across `src/` | Compiler fix (no API) | — (rule lifted; sites across `src/`) | compiler fix — swapped forms are correct code and may stay; no mass un-swap; restore natural form only where touched and reviewed |
| R22 | Per-module selftest binaries in CI (`scripts/run_st3_selftests.sh`); main `--selftest` capped at 40/40 (~52k expanded lines failed at module 92) | Compiler fix: raised/stated expanded-source limit with located error | `scripts/run_wired_selftests.sh` continues the per-module pattern for Step 5 wired modules | model — partial fold-back only: main `--selftest` now lists 49 (40 + 9 wired, static count, CI-unverified); the other 30 Step 5 modules stay per-module until a full-include build compiles on released 0.11 in CI |

## Accounting

22 in, 22 accounted for:

- **Wired module, main swap pending (13):** R1, R3, R4, R5, R6, R7,
  R11, R12, R13, R15, R18, R19, R20. (Within these, R13's
  `memchr_find` is already a production call in `main.prr`; its
  `swar_scan` half and the R1/R15/R18/R19 modules are imported
  selftest-only. No other row's workaround is deleted yet.)
- **Wired probe, feature not yet live (1):** R17.
- **Model only, workaround still live (6):** R2, R9, R10, R14, R16,
  R22.
- **Compiler fix, verification/removal pending (2):** R8, R21.

13 + 1 + 6 + 2 = 22. No row is deleted from
`docs/PIRBABA_PROBLEMS.md`; each closes there only after its removal
commit and green CI run on released 0.11 are appended to its entry.

## Removal order and gates

1. Swap wired modules into `main.prr` one R-item (or one named slice:
   R1/R5/R12, R7/R13, R11/R18) per change; delete the raw route in
   the same change, never bypass it behind a flag.
2. After each swap: full case suite, `rg_diff` parity not below the
   Step 4 baseline, `--selftest` (49/49), wired selftests — green in CI on
   the exact commit. Speed rows (R3, R7, R13) also re-run bench
   fixtures and report the ratio vs `rg` before/after.
3. Model rows (R2/R14 regex adoption, R9/R10 diagnostics, R16 thread
   sharing, R22 size limit) need their own proof first — subset and
   speed parity for regex, planted-error location for R9,
   full-include compile for R22 — before any workaround code goes.
4. Compiler-fix rows (R8, R21): record the flipped repro on released
   0.11 in CI, then drop the defensive shape where it costs clarity.
5. New breakage found while removing gets a fresh R-number (R23+,
   already the case for the 0.11 reserved-word expansion), never
   folded into an old row to make this table look complete.
