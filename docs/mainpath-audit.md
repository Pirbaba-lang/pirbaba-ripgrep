# main.prr raw-systemcall audit (Step 6)

Snapshot: `grep -c systemcall src/main.prr` = **32** sites (31 `systemcall` +
1 `systemcall6`), `src/main.prr` 4,576 lines, 2026-12-20. Concurrent seats were
migrating main during this audit (first grep: 35 sites / 4,620 lines; env+tty
landed mid-audit), so line numbers drift — re-grep before each slice.
Counts by number: close(3)×11, open(2)×6, execve(59)×3, read(0)×2,
munmap(11)×2, mmap6(9), pipe(22), fork(57), dup2(33), wait4(61),
exit_group(231), sched_getaffinity(204), stat/lstat via `nr` (4/6) ×1 each.
Grouping below is by purpose (open/close charged to their owner), sums to 32.

| group | direct sites | replacement module (exists?) | risk |
|---|---:|---|---|
| env | 0 | `env_api.prr` (`envapi_get`) — **wired** | low |
| stat | 1 | `fs_stat.prr` (`fsstat_tottho`) — not imported | **high** |
| walk | 0 (+3 indirect) | `fs_walk.prr` (`walk_list_dir`) — imported, unused | medium |
| tty | 0 | `tty_detect.prr` (`tty_stdout_ki`) — **wired** | low |
| signal | 0 | `signal_api.prr` (`sigapi_shuru`) — not imported | medium (gap, not migration) |
| process | 13 | `process_api.prr` — not imported | **high** |
| mmap | 5 | `mmap_file.prr` (`mmapf_*`) + `mmap_flag.prr` — not imported | **high** |
| read | 13 | `stream_reader.prr` (std `failpathok`) / std fs — not imported | medium |

## env — 0, done
`main_env_get` (~L1115) is now a one-line `envapi_get` shim; the old
open/read/close of `/proc/self/environ` (3 sites) is gone. Residual risk:
presence-vs-empty semantics (`NO_COLOR`, `RIPGREP_CONFIG_PATH` via
`load_config`): `envapi_get` returns 0 for set-but-empty, -1 for absent —
callers treating `<=0` as absent must be checked per variable, not assumed.

## stat — 1 (`stat_full`, ~L1128, `systemcall(nr,…)` nr=4 stat / 6 lstat)
Replacement `fsstat_tottho(p,len,info,follow)` keeps word order
dev/ino/mode/size/atime/mtime/ctime. Risks, in order:
1. **Buffer size**: main callers allocate `boraddo(64)` for info;
   `fs_stat` requires ≥80 bytes (10 words: +kind/follow/perm). Wiring
   without enlarging every caller (6 `stat_full` call sites) = heap overwrite.
2. **atime/ctime are always 0** in std `failtottho` (documented in
   fs_stat header). Main uses info+32 (atime) and info+48 (ctime) as
   `--sort accessed/changed` keys (~L1215-16): those sorts silently
   degrade to all-equal. Needs a std gap filed or sort modes gated.
3. Mode word: main masks `mode % 2^32` and `mode_kind` derives kind from
   it; verify fs_stat's mode/perm split reproduces kind 4 (dir) / 8 (file)
   checks in `collect_dir` symlink branch before deleting `mode_kind`.

## walk — 0 direct, 3 indirect via `walk.prr`
`collect_dir` (~L1287) still calls `walk_shuru/walk_poroborti/walk_shesh`;
the raw sites live in `walk.prr`: getdents64(217), open(2, O_DIRECTORY),
close(3). `fs_walk` is imported in main but no `walk_list_*` call exists.
Risk: interface shape change, not syscall swap — fs_walk materialises the
whole listing (`walk_list_dir` into caller state) vs walk.prr's streaming
iterator whose state buffer main reads directly (`st+64` name, `st+24`
nlen, return kind 1/2/3). `collect_dir` recurses *while* the iterator is
open; list-then-recurse changes memory profile, entry order (fs_walk:
filesystem order, unsorted — main sorts paths later, verify), error timing
(unreadable dir mid-walk), and kind mapping for symlink/fifo/socket (all 3;
follow-mode re-stats via `stat_full`, so stat slice should land first or
together). Name-length cap: walk.prr truncates at 512, fs_walk packs full
names — long-name behaviour changes (for the better, but test it).

## tty — 0, done
`color_on` (~L2470) now returns `tty_stdout_ki()`; raw ioctl(16, 1, 21505
TCGETS) gone. Residual: only fd 1 is probed (correct for colour/heading);
any future `--line-buffered` auto decision must reuse this, not re-probe.

## signal — 0 sites, and that is the bug
No `rt_sigaction`/kill anywhere in main; `signal_api.prr` (`sigapi_shuru`,
SIGPIPE-ignore via std fs) exists but is not imported or called. Main has a
`broken_pipe` flag (G+280) set on write error, but with default SIGPIPE
disposition the process dies (exit 141) before write returns EPIPE — the
flag is unreachable on a closed pipe. Risk of wiring: low mechanically
(one call at startup, idempotent), medium behaviourally: exit code on
`| head` changes 141 → 0 (ripgrep parity, but rg_diff/pipefail tests must
be updated deliberately). No handler support in std — ignore/default only,
so SIGINT cleanup remains out of scope.

## process — 13, all in `run_preprocessor` (~L3905-3990) + `cpu_count`
pipe(22), fork(57), dup2(33), close(3)×4, execve(59)×3, exit_group(231),
wait4(61); plus sched_getaffinity(204) in `cpu_count` (~L3997, no
replacement module yet — std thread count or keep raw; affinity-mask
popcount caps at 64, fallback 4). Replacement `process_api.prr` (std
`prokriya_*`). Highest-risk group; behaviour changes are mostly fixes but
each needs a parity decision:
- **Environment**: raw exec passes empty envp; std passes merged parent
  env. `--pre`/`-z` decompressors gain PATH/HOME/etc. — closer to rg,
  observable difference.
- **PATH search**: raw tries prog as-is, then `/usr/bin/`, `/bin/` only;
  std searches full PATH. A `--pre` in `~/bin` starts working.
- **Exec failure**: raw child exits 127, parent discards wait status,
  empty output looks like no-match; std returns real -errno and exit
  status. Error/exit-code paths in `search_file` must be reworked, not
  just re-pointed.
- **Stdio**: raw child inherits stdin+stderr; std gives stdin /dev/null,
  stderr inherit. A preprocessor reading stdin breaks (rg parity, still).
- **Known std gap** (documented in process_api header): prog is `&lekha`,
  runtime-built command strings are `nijlekha`, no coercion — the module
  works around it; verify arbitrary `--pre 'cmd args'` (space-split only,
  max 30 tokens raw) survives the workaround.
- Output still lands via `read_all` into G72 — process and read slices
  share that buffer contract; sequence them.

## mmap — 5, in `search_file` (~L4067-4107)
open(2), mmap6(9, PROT_READ, MAP_PRIVATE), close(3) after map,
munmap(11)×2 (binary-skip early return + post-search). Threshold ≥1 MiB,
success test `mapped > 4096` (raw -errno passes as small negative).
Replacement `mmap_file.prr` (`mmapf_kholo/bondho/nokol`) + `mmap_flag.prr`
for --mmap/--no-mmap policy (main currently has no flag control).
Risks:
- **Zero-copy loss**: `search_buf` consumes a raw ptr+len; std
  `failmanchitro` exposes byte/nokol (copy) access, no raw pointer.
  Copying into G72 defeats mmap's purpose for the ≥1 MiB path — either
  search must learn the mmapf accessor (hot loop, perf risk) or this
  slice is a deliberate perf regression. Measure before/after (bench/).
- Path is ptr+len in main, `&lekha` in mmapf — same nijlekha gap as
  process; NUL-terminated scratch already exists here, reuse it.
- Empty/short files, map failure fallback to `read_all`, and the
  binary-check early-unmap path must keep exact exit/return values;
  double-close of fd (closed after map, again on fallback) is the
  classic slip — audit each branch.
- File mutated/truncated while mapped: raw path can SIGBUS; std wrapper
  does not change that. Note, don't claim fixed.

## read — 13 (read(0)×2, open(2)×5, close(3)×6)
`read_fd_all` (~L484) serves ignore files, `-f` pattern file, config;
`read_all` (~L3820) serves search input + preprocessor pipe, growing G72
in 256 KiB chunks. Open/close pairs: `load_ignore_one`, `path_exists2`,
`load_ignore_path`, `pats_push_file`, `load_config`, plus `search_file`
fallback close. Replacement: `stream_reader.prr` (`stream_fail_kholo/
poroborti/bondho` over std `failpathok`) for file input; `fsstat_ache_ki`
for `path_exists2`. Risks:
- **Silent truncation caps**: `read_fd_all` stops at caller cap
  (256 KiB ignore/config, 1 MiB `-f`) with no error. Streaming reader
  removes the cap — behaviour change for huge ignore/pattern files;
  decide cap-vs-stream per caller.
- **EINTR**: `read_fd_all` treats any `r<=0` as EOF (interrupted read =
  truncated file, silently); `read_all` retries -4. Unify on retry.
- **stdin**: `-f -` and stdin search use fd 0 and must not be closed
  (guarded today by `fd > 0`); std path-based open cannot express stdin —
  keep an fd path or special-case.
- **`path_exists2` opens the file**: blocks on FIFO, fails on
  unreadable-but-existing. `fsstat_ache_ki` fixes both; check callers
  don't rely on openability.
- Whole-buffer contract: search/transcode/binary-check all assume G72
  holds the entire file; adopting stream_reader for search input is an
  architecture change (line-carry), not a syscall swap. Scope this slice
  to ignore/config/`-f` first; search input last, with bench.

## Suggested order
signal (1 call, fixes 141) → stat (with 80-byte info + sort-gap decision)
→ walk (after stat) → read (ignore/config/-f, then search) → process →
mmap (only with perf measurement). Env/tty already landed; delete nothing
else until its replacement is wired and rg_diff stays green.
