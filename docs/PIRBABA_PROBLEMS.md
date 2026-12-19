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
