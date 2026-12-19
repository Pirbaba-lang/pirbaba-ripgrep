# Step 2 speed — buffered stdout + broken-pipe handling

> Design only. Nothing here is implemented or measured yet. Every speed
> statement below is a hypothesis to be proven under `docs/BENCH.md`
> (median/median, equal output first), and every behaviour statement about
> upstream `rg` is to be confirmed against the installed `rg` before it is
> locked as spec. Written ≠ working.

## 1. Where we are (Step 1, read from source)

`src/iobuf.prr` is unbuffered: every helper is a raw `write(2)`
(`systemcall(1, fd, ptr, len)`). `search_buf` in `src/main.prr` emits one
match as a sequence of separate calls:

| Output shape | `write(2)` calls per match | Extra cost |
|---|---|---|
| `path:line` | 4 (`path`, `:`, line, `\n`) | `bahir_akkhor` allocs+frees 8 B per char |
| `path:lineno:line` (`-n`) | 6 | + `bahir_songkhya` allocs+frees 32 B |
| `-l` (per file) | 2 | 1 alloc/free |
| `-c` (per file) | up to 4 | 2 alloc/free |

So a dense-match run (10–50% of lines matching, the `dense-match` corpus in
`BENCH.md` §3.2) pays **4–6 syscalls and 2 allocator round-trips per matched
line**. At ~80-byte lines that is roughly one syscall per 15–20 output bytes.
The search itself may be the bigger cost today (Step 1 measured ~40–70×
slower than `rg` overall), but output is the one cost that scales with
*matches*, not with input, and it is pure overhead: the bytes are already in
memory, contiguous in pieces. It also caps every future speed step — a faster
matcher behind 6 writes/match still loses on dense output.

Three correctness holes ride along with the current shape, all visible in
source:

1. **Return values are discarded.** `search_buf` binds `w1`…`wc` and never
   reads them. A failed write (disk full, closed stdout, broken pipe) is
   silently swallowed and the search keeps scanning the whole corpus,
   producing nothing.
2. **Partial-write error is swallowed.** In `bahir_lekho_fd`, if a partial
   write is followed by an error, it returns the partial count `n`, not the
   errno — the caller cannot tell truncation from success. (It also recurses
   per partial write and per `EINTR`; pipe writes partial often, so depth is
   data-dependent.)
3. **Broken pipe is undefined.** `docs/PARITY.md` already names this: full
   exit-code semantics including broken-pipe behaviour are not covered. What
   happens today depends on the Pirbaba runtime's `SIGPIPE` disposition,
   which we have not probed: if default, the process is killed by signal 13
   (shell status 141) mid-scan; if ignored, `write` returns `-32` (`EPIPE`)
   and hole 1 makes us scan to the end anyway. Either way
   `pirbaba-rg pat big-tree | head -n 1` does the wrong thing — it should
   stop promptly, quietly, with a sane exit code. That is the single most
   common way a grep tool is used in a pipeline, so this is parity, not
   polish.

## 2. Goals / non-goals

Goals:

- One `write(2)` per ~64 KiB of stdout in the common case, zero allocations
  per match, zero syscalls per match amortised.
- Byte-identical stdout to Step 1 for every existing flag combination
  (`rg_diff` / golden fixtures unchanged).
- Broken pipe: stop searching promptly, no stderr noise, exit code matching
  `rg` (to be pinned by test, §7).
- Other stdout errors (`ENOSPC`, `EIO`, `EBADF`): stop, report once on
  stderr, exit 2. Never silent truncation.
- No regression on sparse/no-match/`-c`/`-l` workloads (buffer allocated
  once per run; empty flush is free).

Non-goals: colour/TTY formatting, `--json`, parallel output ordering,
`writev` as the primary mechanism (considered in §5), buffering stderr
(errors stay unbuffered and immediate), changing what is printed.

## 3. Design: one explicit output state, owned by `main`

Follows the house pattern (`docs/ARCHITECTURE.md`): no mutable globals, state
in a caller-allocated buffer passed as `songkhya`, small functions, unique
prefix per file (`bahir_` in `src/iobuf.prr`). Only two files change:
`src/iobuf.prr` (the buffer) and `src/main.prr` (threading + flush points).

### 3.1 State layout

Allocated once in `mul_asol`, pointer stored in the existing `G` state
buffer at a new offset (96; `G`'s zero-init loop must be extended past it —
it currently zeroes only `k < 96`).

| Offset | Field | Meaning |
|---|---|---|
| `ob+0` | `fd` | Always 1 in Step 2; kept explicit so tests can point it at a pipe/file. |
| `ob+8` | `buf` | `boraddo(65536)` data buffer. |
| `ob+16` | `cap` | 65536 (see §4 for sizing). |
| `ob+24` | `len` | Bytes currently buffered, `0 ≤ len ≤ cap`. |
| `ob+32` | `err` | Sticky first error: 0, or negative errno (`-32` EPIPE, `-28` ENOSPC, …). Once set, all appends are no-ops. |
| `ob+40` | `line_mode` | 1 if stdout is a TTY (flush on `\n`), else 0. |
| `ob+48` | `total` | Total bytes handed to `write(2)` (for tests/bench assertions, not printed). |

Header is a separate small `boraddo(64)`; data buffer separate, so a future
resize never moves the header other code points at.

### 3.2 API (Banglish, matching existing names)

```
// lifecycle
bahir_shuru(ob) -> songkhya        // alloc data buf, probe TTY, block SIGPIPE (§6); 0 or -errno
bahir_khali_koro(ob) -> songkhya   // flush; 0 or sticky -errno
bahir_shesh(ob) -> songkhya        // final flush + free; returns sticky err

// appends — all return 0, or the sticky -errno; all no-op once err != 0
bahir_joma(ob, ptr, len)           // append byte slice (path, matched line)
bahir_joma_akkhor(ob, c)           // append one byte (':' , '\n') — no alloc
bahir_joma_songkhya(ob, x)         // append decimal i64 — format in place, no alloc
bahir_joma_lekha(ob, s)            // append &lekha (help text, literals)
bahir_bhul(ob) -> songkhya         // read sticky err (cheap poll for search loop)
```

The old unbuffered helpers (`bahir_lekho`, `bahir_akkhor`, `bahir_songkhya`,
`bahir_lekha`) are removed, not kept as a second path — two stdout paths is
exactly how ordering bugs are born (§3.4). `truti_lekho` (stderr) stays
unbuffered as-is, except its partial-write loop becomes iterative and stops
swallowing the error (§6.3).

`bahir_joma_songkhya` formats into the buffer directly: reserve 21 bytes
(sign + 19 digits + slack), write digits backwards from the end of the
reserved span, then set `len` to the true end. The existing digit logic
(extract from the negative value, so i64-min works) carries over unchanged;
only the destination changes from a fresh `boraddo(32)` to the buffer.

### 3.3 Append algorithm

```
bahir_joma(ob, ptr, len):
    if err != 0 or len == 0: return err
    if len >= cap:                      // large slice (long line, long path)
        flush()                         // preserve ordering
        if err == 0: write_all(ptr, len)   // direct, no copy
        return err
    if len > cap - buffered: flush()
    if err != 0: return err
    copy ptr[0..len] into buf+buffered  // §5: copy cost is the open question
    buffered += len
    if line_mode and last byte appended == '\n': flush()
    return err
```

Invariants: bytes leave in exactly the order appended; a slice is never
split across the buffer boundary except by a flush (so a flush always writes
whole appended pieces, which keeps partial-write reasoning simple); buffered
data is never reordered around a direct large write.

`write_all` (the flush/direct-write core) is an **iterative** loop, replacing
the recursive `bahir_lekho_fd`:

```
write_all(ob, ptr, len):
    while len > 0:
        n = systemcall(1, fd, ptr, len)
        if n == -4 (EINTR): continue
        if n == -11 (EAGAIN): poll for POLLOUT, then continue   // §6.4
        if n < 0: err = n; return n        // first error is sticky, kept
        if n == 0: err = -5 (EIO); return err   // write returning 0 on len>0: treat as error, never spin
        ptr += n; len -= n; total += n
    return 0
```

### 3.4 Flush points (the part that breaks if forgotten)

Buffering is only safe if every exit path and every interleave flushes.
`mul_asol` currently returns from many places; Step 2 funnels them:

1. **Single exit funnel.** `mul_asol` computes a result code, then one tail:
   `err = bahir_shesh(ob)`; if `err == -32` → broken-pipe exit (§7); else if
   `err != 0` → report once, exit 2; else return the result code. No
   `ferot` bypasses the funnel after `bahir_shuru`.
2. **Help / selftest / usage.** These currently print via std
   `chhapao_line` / `bhul_chhapao_line`, bypassing `iobuf` entirely. Mixed
   std-print + buffered output reorders bytes (std writes immediately,
   buffered bytes arrive at flush). Route help/selftest stdout through
   `bahir_joma_lekha` + `bahir_joma_akkhor(10)`; usage/regex errors stay on
   stderr via `bhul_chhapao_line` (unbuffered, no interleave with stdout
   content on those paths). If std print turns out to have its own buffering
   in Pirbaba, that is a Pirbaba problem to log with a repro, not to work
   around silently.
3. **Before any stderr message during search** (cannot-open, no-such-file):
   flush first, so `2>&1` into one file/pipe keeps messages in causal order
   relative to matches already found.
4. **Before reading stdin** — not needed today (`read_all` slurps stdin
   before searching, so nothing is buffered yet), but the rule is stated now
   so a future streaming-stdin step doesn't deadlock a prompt behind a full
   buffer. Cheap to assert: `len == 0` at that point.
5. **TTY line mode:** flush when an appended piece ends the line. Matches
   appear as found, as today; a human at a terminal sees no added latency.
   Pipes/files/`/dev/null` get full buffering. Detection: `ioctl(1, TCGETS)`
   — `systemcall(16, 1, 21505, scratch)` (`TCGETS = 0x5401`); success ⇒ TTY.
   `fstat` mode is *not* sufficient (`/dev/null` is also a character
   device). If the ioctl probe fails in Pirbaba CI for an unknown reason,
   fall back to full buffering everywhere and log it — correct output, only
   terminal latency suffers; never guess.

Explicitly **not** flush points: per match, per file, per `-c`/`-l` line.
Flushing per file would hand back most of the win on many-small-files trees.

## 4. Buffer size: 64 KiB, and why not the neighbours

| Size | Writes per MiB out | Trade-off |
|---|---|---|
| 8 KiB (stdio default-ish) | 128 | Still 8× fewer than per-line, but leaves syscall cost visible on dense output. |
| 32 KiB | 32 | Fine; no advantage over 64 KiB except memory. |
| **64 KiB** | **16** | Matches the existing 64 KiB read chunk in `read_all` and the default Linux pipe capacity, so one flush ≈ one pipe buffer — `head`/consumer wakes once per flush, not per fragment. Memory cost is one fixed 64 KiB per run. |
| 256 KiB+ | ≤4 | Marginal syscall saving, worse time-to-first-byte into a pipe, more bytes discarded when the consumer closes early, worse cache behaviour for the copy. |

64 KiB is the starting point, not dogma: §8 sweeps 8/32/64/256 KiB on the
dense corpus and keeps the measured winner if it differs. The size is one
constant in `iobuf.prr`; nothing else depends on it (large-slice bypass uses
`cap`, not a literal).

## 5. The honest risk: copy cost vs syscall cost

Buffering trades syscalls for a memory copy of every output byte. That trade
is obviously right in C (`memcpy` at GB/s). In Pirbaba it depends on what a
byte-copy loop costs: if the only route is per-byte `poro8`/`lekho8`, copying
an 80-byte line is 80 load/store pairs plus loop overhead, against saving
~5 syscalls. Probably still a win; not certainly, and "probably" is not a
result.

So the design keeps two escape hatches, in order:

1. **Probe std for a bulk copy** (memcpy-equivalent) before writing the loop.
   If it exists, use it; if not, log a Pirbaba std-gap problem (protocol in
   `docs/PROBLEMS_PROTOCOL.md`) and ship the byte loop behind the same API.
2. **`writev(2)` alternative** (`systemcall(20, fd, iov, iovcnt)`): one
   syscall per match, zero copy, iovecs for `path`, `:`, `lineno`, `:`,
   line, `\n` (colon/newline/lineno from small scratch in the state buffer).
   That is 1 syscall/match instead of ~1/800 matches, but zero copy and a
   much smaller change. It is the fallback if measurement shows the copy
   eating the win — and the comparison itself is worth one bench row either
   way, because it bounds how much of the gain is "fewer syscalls" vs
   "buffering".

Hybrid note: the large-slice bypass in §3.3 already gives long lines the
zero-copy path; only short lines (the common case) pay the copy. If the copy
loses, the threshold can move (e.g. direct-write slices ≥ 512 B) without API
change — another bench knob, not a redesign.

## 6. Broken pipe and friends

### 6.1 Make `EPIPE` observable: block `SIGPIPE`

If the runtime leaves `SIGPIPE` at default disposition, the process dies
inside `write` and no error handling ever runs — exit 141, no cleanup, and
`set -o pipefail` scripts see a failure for a completely normal
`| head`. Upstream `rg` (Rust) ignores `SIGPIPE` and handles `EPIPE` as a
normal error; we match that shape.

Simplest mechanism from raw syscalls, no signal-handler struct, no restorer
trampoline: **block the signal** with `rt_sigprocmask`
(`systemcall(14, 0 /*SIG_BLOCK*/, mask_ptr, 0, 8)` — note this syscall takes
a 4th argument, `sigsetsize`; whether Pirbaba's `systemcall` surface passes
4+ args is a probe item, §9). Mask bit for signal 13 is `1 << 12`. With the
signal blocked, `write` to a closed pipe returns `-32` and we handle it in
ordinary code. We never unblock; the pending signal dies with the process at
exit. We spawn no children, so nothing inherits a surprising mask.

Fallback if 4-arg `systemcall` is unavailable: `rt_sigaction`
(`systemcall(13, 13, act, 0, 8)`) with `SIG_IGN` handler — more struct
layout risk on x86_64 (`SA_RESTORER` requirements), so it is plan B, and
whichever route works gets a CI test (§7) rather than an assumption. If
neither works, that is a blocking Pirbaba problem to log with a minimal
repro — do not ship "exit 141 and hope".

Probe first, before designing around it: run the Step 1 binary with dense
output into `head -c 10`, record `${PIPESTATUS[0]}`. 141 ⇒ default
disposition, blocking needed. Anything else ⇒ runtime already ignores it and
§6.1 is a no-op verification instead of new code.

### 6.2 Sticky error + prompt abort

Once `err` is set, appends no-op (§3.2) — but that alone still scans the
whole corpus doing useless matching, which is the real `| head` cost on a
big tree. So the search loop polls the sticky flag:

- `search_buf`: check `bahir_bhul(ob)` after each match emission (cheap:
  one load) and at least every 1024 lines even without matches (a file with
  no matches after the pipe broke should not be scanned to the end either —
  well, it must be *opened* to know; the check bounds the waste to 1024
  lines per file). On error, return a distinct code.
- Return-code plumbing: `search_buf` currently returns a match count and
  `search_file` returns `-1` for open/read errors. Add `-2` = "output dead,
  abort everything" from both; `run_search` breaks its file loop on `-2`
  immediately (no more opens, no more walk results consumed). Directory
  collection (`collect_dir`) happens before searching today, so a broken
  pipe cannot save the walk — noted as a known limit; interleaving walk and
  search is a separate step, not smuggled into this one.
- `-c` / `-l` modes emit rarely, so the pipe may break only at final flush.
  Same handling: flush error at the funnel decides the exit code. No special
  case.

### 6.3 Error taxonomy at the funnel

| Sticky err | Meaning | Stderr | Exit |
|---|---|---|---|
| `0` | clean | — | 0 match / 1 no match / 2 search error (unchanged) |
| `-32` EPIPE | consumer closed early (`head`, `grep -m1`, closed pager) | **silent** — this is normal pipeline use, not an error to report | per §7, match `rg` |
| `-28` ENOSPC, `-5` EIO, `-9` EBADF, other | real output failure; results were lost | one line: `pirbaba-ripgrep: write error` (+ errno number until we have strerror) | 2 |
| alloc failure in `bahir_shuru` (`-12`) | cannot buffer | one line, before any search | 2 |

Precedence when several things went wrong: output error (non-EPIPE) wins
over match/no-match (the user did not get the results — claiming exit 0/1
would be a lie); a pre-existing search error (exit 2, e.g. unreadable file)
and EPIPE together → §7 test decides what `rg` does; until then, EPIPE
silence must not mask an already-reported search error's exit 2. Stderr
writes themselves failing (stderr also a broken pipe) are ignored — there is
nowhere left to report to, and looping on it helps no one.

`truti_lekho` gets the same iterative partial-write loop as `write_all`
(minus stickiness): `EINTR` retried, partials continued, first real error
returned instead of swallowed. Callers may still ignore it; the helper stops
lying.

### 6.4 `EAGAIN`: inherited non-blocking stdout

If the parent set `O_NONBLOCK` on stdout (some process supervisors and
async harnesses do), `write` can return `-11` with the pipe merely full.
Treating that as fatal would truncate output that `rg` delivers. Design:
on `EAGAIN`, `poll(2)` (`systemcall(7, pollfd, 1, -1)`, `POLLOUT = 4`) and
retry. `poll` needs 3 args — inside the proven `systemcall` surface. If the
probe shows `poll` unusable, fall back to treating `EAGAIN` as a sticky
error (exit 2, reported) — still strictly better than today's silent
truncation — and log the gap. Busy-retry without `poll` is explicitly
rejected: spinning a core because a consumer is slow is worse than failing.

## 7. Exit code on broken pipe: pin it against `rg`, don't guess

Candidates: 0 (matches were being produced; consumer chose to stop — the
`grep`-family convention is murky and `rg` is our spec, not `grep`), 1, 2,
or 141 (die by signal, current accidental behaviour). This design does not
pick from memory. Acceptance test, run against the installed `rg` in CI and
recorded in `docs/PARITY.md` (updating the exit-codes row from `subset`):

```sh
# dense corpus, consumer closes after first line
rg        -n PAT corpus | head -n 1; echo "rg:  ${PIPESTATUS[0]}"
pirbaba-rg -n PAT corpus | head -n 1; echo "p-rg: ${PIPESTATUS[0]}"
# and: no-match pattern, pipe closed before any output
# and: stdout closed outright (>&-), stdout = /dev/full
```

Whatever `rg` does in each case is the spec for that case, including if it
differs between "some matches already written" and "none yet". Our funnel
(§3.4) has the information to implement either: `total > 0` and the
matched-flag in `G` distinguish the cases. The one behaviour that is *not*
acceptable regardless of `rg`: stderr noise on EPIPE, or scanning the full
corpus after the pipe is dead.

Promptness test (the actual user-visible win): corpus where matches are
dense at the start and the tail is huge; `| head -n 1` must finish in a
small fraction of the full-scan time. Assert with a generous bound in CI
(e.g. < 25% of full run, same machine, back-to-back) — loose enough to not
flake, tight enough to catch "scanned everything anyway".

## 8. Measurement plan (per `docs/BENCH.md`, no exceptions)

Correctness gate first: byte-identical stdout/stderr/exit vs Step 1 binary
and vs `rg` (`scripts/rg_diff.sh`) on every fixture, *then* timing.

Workloads (existing corpora): `dense-match` (the target), `sparse-match`,
`no-match`, `many-lines`, `long-lines`, each × {plain, `-n`, `-c`, `-l`},
stdout to `/dev/null`, and dense additionally to a pipe consumed by
`cat > /dev/null` and to a regular file (three different `write` costs;
`/dev/null` alone would flatter us). Variants: Step 1 unbuffered, buffered
8/32/64/256 KiB, `writev`-per-match if built. Interleaved ABAB, ≥10 runs,
median/median ratios with direction in words.

Syscall-count assertion (cheap, deterministic, CI-able): under
`strace -c -e trace=write` on a fixed dense fixture, `write(1, …)` count
must be ≤ `ceil(stdout_bytes / cap) + small constant` — this proves the
mechanism even on a noisy CI runner where timings prove nothing. Timing
claims only from a named quiet machine, per BENCH.md §2/§6.

Acceptance gates for the step:

- [ ] Output byte-identical to Step 1 on all fixtures/flags; `rg_diff` green.
- [ ] `write(1)` count assertion above passes in CI.
- [ ] Broken-pipe suite (§7) green: exit codes match `rg`, stderr empty,
      prompt-abort bound met; `/dev/full` → exit 2 + one stderr line;
      `>&-` → exit 2, no hang, no crash.
- [ ] Dense-match median improves vs Step 1 on the bench machine (report the
      ratio either way; if it does not improve, §5 fallbacks get measured
      before anything ships — a buffer that doesn't pay is deleted, not kept
      for looks).
- [ ] Sparse/no-match/`-c`/`-l` medians not worse beyond noise
      (indistinguishable ≠ regression, BENCH.md §8.2.6 — but say so with
      numbers).
- [ ] TTY check via `script -qec` (or equivalent pty): matches appear
      line-by-line, final output identical.

## 9. Probes owed to Pirbaba (log, don't paper over)

Each is a five-line repro before it is a design dependency; failures go to
`docs/PIRBABA_PROBLEMS.md` per protocol with an agent-count recommendation:

1. `SIGPIPE` disposition of a Pirbaba binary today (§6.1) — observation, may
   need no fix.
2. `systemcall` arity ≥ 4 (`rt_sigprocmask` needs `sigsetsize`). If capped
   at 3, plan B `rt_sigaction` also needs 4 — so this probe gates §6.1
   entirely and is the first thing to run.
3. Bulk copy in std (memcpy-equivalent) — gates §5's copy cost.
4. `ioctl(TCGETS)` and `poll(POLLOUT)` via raw `systemcall` — expected to
   work (3 args, like `getdents64` did), proven in CI or logged.
5. Whether std `chhapao_line` buffers — gates §3.4 item 2.

## 10. Implementation sequence (small, each CI-green)

1. Probes §9.1–9.2 (decides §6.1 mechanism). Record results in this doc.
2. `iobuf.prr`: state buffer, appends, iterative `write_all`, sticky err;
   keep old helpers temporarily so `main` still builds. Selftest additions:
   append/flush against a temp fd, large-slice bypass, sticky-error no-op,
   i64-min formatting into buffer.
3. `main.prr`: thread `ob` through `search_buf`/`search_file`/`run_search`
   (state via `G+96`, so signatures barely move), funnel exits, route
   help/selftest through the buffer, delete old helpers.
4. Abort plumbing (`-2` returns, loop poll) + `SIGPIPE` block in
   `bahir_shuru` + funnel taxonomy (§6.3).
5. Tests: §7 broken-pipe suite, `/dev/full`, closed stdout, strace count,
   pty line-mode; parity matrix exit-code row updated with measured `rg`
   behaviour.
6. Bench sweep §8 (sizes, `writev` comparison if copy cost is suspect);
   publish numbers in the results file, whichever way they land.

Risks, plainly: threading `ob` touches the hottest function (`search_buf`) —
keep it small, mind the P8/P9 lesson (no giant locals, no cleverness);
flush-point omissions produce *missing output*, the worst failure mode for a
grep tool, which is why the funnel is structural (one exit) rather than a
convention; and the copy-cost question (§5) can legitimately kill the
buffered design in favour of `writev` — that outcome is a success of the
measurement, not a failure of the step.
