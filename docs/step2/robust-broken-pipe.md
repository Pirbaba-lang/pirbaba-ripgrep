# Step 2 — Robust broken-pipe handling

> **Status: design + code snapshot, 2026-12-20.** Inspected:
> `src/main.prr` (buffered stdout, `g+280`), `src/iobuf.prr`
> (`bahir_lekho_fd`), `tests/cases/55_broken_pipe.sh`,
> `docs/step2/speed-outbuf.md` §6–§7, `docs/step2-analysis/rg-exit.md` §6,
> and `docs/PIRBABA_PROBLEMS.md` R11. No build or test was run for this
> document; CI on the exact implementing commit is the proof gate. Where
> this document and `speed-outbuf.md` §6.3 disagree on non-`EPIPE` write
> errors, this document wins: it follows the later measured-`rg` analysis
> in `rg-exit.md` §6/§8.

Broken pipe is not an exotic failure for a grep tool; `| head`, `| grep -m1`,
and quitting a pager early are normal use. The contract is therefore:
**stop promptly, say nothing, exit `0`** — never hang, never crash, never
die by signal, and never keep scanning a corpus whose output has nowhere
to go.

## 1. The contract

| Situation | Stdout | Stderr | Exit |
|---|---|---|---|
| Consumer closes stdout early (`EPIPE`, `-32`) after matches | Whatever the consumer took | **Silent** — this is normal pipeline use | `0` |
| `EPIPE` after a search error was already reported (e.g. a missing path, either order) | Matches printed before the break | The earlier diagnostic only; nothing about the pipe | `2` — the pipe must not mask a real error |
| Other stdout write failure (`ENOSPC` `/dev/full`, `EBADF` `>&-`, `EIO`, …) | Partial, as written | Silent (measured `rg` parity, §2) | By the normal formula: `2` error / `0` match / `1` no match |
| `EAGAIN` on inherited non-blocking stdout | Complete output, delivered after waiting | Silent | By formula — a full pipe is backpressure, not failure (§5) |
| `--help \| head -1` | First line(s) | Silent | `0` |
| Stderr itself is a broken pipe (`2>&1 \| head`) | As above | Nowhere to report; do not loop or crash trying | As above for the stdout side |
| Output-buffer allocation failure | — | One diagnostic | `2` (internal failure, not a pipe event) |

Further rules:

- **No death by `SIGPIPE`.** Exit `141` (128+13) is not acceptable in the
  finished design, even though case 55 tolerates it today (§3). Under
  `set -o pipefail`, 141 turns a normal `| head` into a script failure.
- **Prompt stop.** Once a write failure is *discovered*, no new file is
  opened, no new root is walked, and the current buffer scan stops at the
  next poll point (§4). Work already done before discovery — directory
  collection, sorting, reading the current file whole — is a stated limit
  (§6), not silently claimed away.
- **No duplicate or replayed output.** A partially written buffer is never
  retried from the start; the write helper owns the offset (§4).
- **Sticky.** After the first stdout failure, appends are no-ops and no
  further `write(1, …)` is attempted. One failure, one decision.

## 2. What `rg` does, and the one deliberate divergence

From `docs/step2-analysis/rg-exit.md` §6 (installed `rg 14.1.0` probed
directly; upstream `crates/core/main.rs` for intent):

- Upstream intent: a top-level `BrokenPipe` error exits **`0`** silently,
  "matching what an unhandled SIGPIPE would have done" without the signal
  death. Rust ignores `SIGPIPE`; `EPIPE` arrives as an ordinary error.
- Measured 14.1.0: dense search `| head -1` exits **`1`**, no stderr,
  repeatable — the early stop reports through the no-match path. Not `0`,
  not `2`, no signal death. `--files | head -1` exits `0`.
- Measured: `rg hello a.txt > /dev/full` exits `0`, silent;
  `rg zzz a.txt > /dev/full` exits `1`. Closed stdout (`>&-`) behaves the
  same: match `0`, no-match `1`, silent.

Decision: implement the **source intent (`0`)**, not 14.1.0's measured `1`.
The exact code on `EPIPE` is version-dependent trivia in `rg` itself, `0`
is what `docs/PIRBABA_PROBLEMS.md` R11 already records as our behaviour
("raw write returns -EPIPE; handled manually in output buffer, search
stops, exit 0"), and a consumer that closed the pipe after receiving
matches is a success from the caller's side. What must match `rg` exactly
is the stable part: no stderr noise, no exit `2` for the pipe itself, no
hang, no signal kill. Non-`EPIPE` write failures follow the measured
behaviour (silent, exit by formula) rather than `speed-outbuf.md` §6.3's
earlier exit-`2`-plus-diagnostic proposal; if that is ever revisited, it
is a parity decision to record in `docs/PARITY.md`, not a drive-by change.

## 3. Where the code stands today

Already in `src/main.prr` (Step 2 buffered stdout):

- Output accumulates in a 64 KiB buffer (`g+168/176/184`); slices
  `>= 65536` bypass it after a flush. `out_flush` / the bypass path set
  the boolean at `g+280` (`broken_pipe`) on any negative write result.
- `out_write` no-ops once `g+280` is set; `search_buf` polls it once per
  line and stops; `run_search` skips remaining collected files; both the
  stdin and file paths then exit `0` if it is set.
- `bahir_lekho_fd` in `src/iobuf.prr` retries `EINTR` (`-4`) and continues
  partial writes — by recursion.
- `tests/cases/55_broken_pipe.sh` pipes 100,000 matching lines through a
  FIFO to `head -n 1` under `timeout 10`, asserts head got exactly the
  first line, and accepts exit `0` **or `141`**.

Holes, by inspection (each is a §4 fix item):

1. **Partial-write-then-error is masked.** In `bahir_lekho_fd`, if a write
   partially succeeds and the recursive remainder fails, the helper
   returns the positive short count (`jodi baki < 0 { ferot n; }`).
   `out_flush` only checks `n < 0`, so an `EPIPE` after a partial write
   never sets `g+280`: the buffer is dropped, searching continues, and
   every later flush retries the dead pipe. This is the common case, not
   an edge case — pipe writes partial routinely. A `write` returning `0`
   is likewise returned as `0` and treated as success.
2. **All write errors are conflated.** `g+280` is a boolean: `EPIPE`,
   `ENOSPC`, `EBADF`, and `EAGAIN` all become "broken pipe", all exit
   `0`. `/dev/full` with no match exits `0` today (formula says `1`);
   a momentarily full non-blocking pipe truncates output and exits `0`.
3. **`EPIPE` masks prior search errors.** `run_search` checks `g+280`
   before the error word `g+40`, so `pirbaba-ripgrep needle missing big
   | head -1` exits `0` even though a diagnostic was printed. §1 requires
   `2`.
4. **Repeated writes to a dead pipe.** `out_flush` does not check
   `g+280` before writing, so the final flush retries. In `out_write`,
   if the pre-bypass or overflow flush fails and sets `g+280`, execution
   still direct-writes the large slice, or copies into the buffer for a
   later doomed flush. Harmless only while `SIGPIPE` stays ignored;
   wrong regardless.
5. **Allocation failure is unchecked.** `boraddo(65536)` for the output
   buffer is stored without a null check; the copy loop then writes
   through it. Same class as the `read_all` gap in `robust-huge.md`.
6. **Help/selftest bypass the mechanism.** `help_chhapao` /
   `selftest_chalao` print via std `chhapao_line` and return `0`/`1`
   unconditionally; what std does on `EPIPE` (ignore, error, signal) is
   unproven. `--help | head -1` is untested.
7. **Poll points are incomplete.** `search_buf` polls per line, but
   `print_only` (`-o`) keeps searching spans within a dense line after
   the break, the context ring keeps printing, and the `-c`/`-l`
   emission at the end of `search_buf` runs regardless (harmless no-op
   writes, but the scan that produced the count already happened). In
   `run_search`, an explicit `-` (stdin) is searched inline during the
   root loop; if the pipe breaks there, remaining roots are still
   `stat`ed, walked, and sorted before the file loop notices.
8. **Case 55 asserts less than the contract.** It accepts `141`, and on
   the passing path never asserts stderr is empty (stderr is only dumped
   on failure). It also cannot distinguish "stopped promptly" from
   "scanned all 100,000 lines writing into a dead pipe" — both finish
   well inside `timeout 10`.

And the open platform question (R11): there is **no Pirbaba std signal
API**, and whether the runtime ignores `SIGPIPE` by default is asserted
in R11 ("raw write returns -EPIPE") but pinned by no test that would fail
on `141`. If any path (help, stderr, a future direct write) dies by
signal, case 55 as written would still pass.

## 4. Implementation spec

Small, in dependency order. State stays in the `g` buffer; signatures
barely move.

1. **`g+280` stores the errno, not a boolean.** Rename in the header
   comment to `out_err`: `0` clean, otherwise the negative errno of the
   first stdout failure (`-32`, `-28`, `-9`, `-12`, …). First failure
   wins; never overwritten. Every existing `g_get(g, 280) == 1` check
   becomes `!= 0`; exit decisions read the value (§1 table).
2. **Iterative `write_all` in `iobuf.prr`.** Replace recursion in
   `bahir_lekho_fd` with a loop over `(ptr + done, len - done)`:
   `EINTR` retries, partials advance `done`, `EAGAIN` waits (§5), any
   other negative returns that errno **even if `done > 0`**, and a `0`
   return for `len > 0` is reported as `-5` (`EIO`) rather than success
   or an infinite loop. Return `len` only when every byte is written.
   Callers must never retry a failed buffer themselves — the helper has
   already written a prefix.
3. **Guard every write path.** `out_flush` returns immediately if
   `out_err` is set (and clears `out_len`); `out_write` re-checks
   `out_err` after any flush it triggers, before the bypass write or the
   buffer copy. Check the `boraddo(65536)` result: on null set
   `out_err = -12`, print one diagnostic to stderr, and let the exit
   decision return `2`.
4. **Exit decision in one place.** Both `run_search` exits (stdin and
   files) compute, after the final flush:
   `out_err == -32 && error word clear → 0`;
   `out_err == -12 || error word set → 2`;
   otherwise matched `→ 0`, else `1`. (Non-`EPIPE` `out_err` thus falls
   through to the formula, per §2.) No diagnostic is printed for
   `out_err` itself except the `-12` case.
5. **Complete the poll points.** `print_only` checks `out_err` each span
   iteration; the context-ring print loop checks before each line;
   `search_buf` skips `-c`/`-l` emission if `out_err` is set (the count
   is moot once output is dead); `run_search` checks `out_err` at the top
   of the root loop and breaks out entirely — no `stat`, walk, or sort
   of remaining roots after an inline-stdin break. The per-line poll in
   `search_buf` stays: one load per line is the promptness bound for the
   common path.
6. **Route help/selftest through checked writes.** Print help via
   `bahir_lekho` (or pass `g` and use `out_write`/`out_flush`) and treat
   `-32` as silent exit `0`; selftest keeps its `0`/`1` verdict unless
   the write itself breaks, in which case `EPIPE` is silent `0` and
   other errors keep the verdict. Do not rely on std `chhapao_line`
   behaviour on a dead pipe.
7. **Diagnostics respect a dead stdout.** Before printing a search-phase
   diagnostic (`cannot open`, `no such file`, …), if `out_err == -32`
   and stderr might be the same pipe (`2>&1`), skip the message but
   still set the error word — exit `2` per §1, without writing into the
   broken pipe. `truti_lekho` keeps ignoring its own result; there is
   nowhere left to report a stderr failure, and it must never retry in
   a loop.

## 5. `SIGPIPE` disposition and `EAGAIN`

**`SIGPIPE`.** The design requires `write` to return `-32`, i.e. the
signal ignored or blocked. R11 records that raw writes do return `-EPIPE`
on Pirbaba v0.10.1, but that is an observation, not a guarantee, and
there is no std API to enforce it. Therefore:

- Case 55 is tightened to require exit exactly `0` (§7), making CI the
  tripwire: a runtime change to default disposition fails loudly instead
  of passing as `141`.
- If that ever fires, the fix is at process start, before any output:
  block the signal via raw `rt_sigprocmask`
  (`systemcall(14, 0, mask_ptr, 0, 8)`, mask bit `1 << 12` for signal
  13) — which needs a 4-argument `systemcall`, itself a probe item
  (`speed-outbuf.md` §6.1/§9) — or `rt_sigaction` with `SIG_IGN` as plan
  B. Whichever route is needed gets logged under R11 with a minimal
  repro; "exit 141 and hope" is not a fallback. We spawn no children, so
  an inherited blocked mask surprises nobody.

**`EAGAIN`.** A parent may hand us non-blocking stdout; a full pipe then
returns `-11` with the consumer alive and reading. Treating that as
fatal truncates output `rg` delivers. In `write_all`, on `-11` wait with
`poll` (`systemcall(7, pollfd, 1, -1)`, `POLLOUT = 4` for fd 1), retry
on `POLLOUT`, treat `POLLERR`/`POLLHUP` as the subsequent write's errno
to decide, and retry `poll` itself on `EINTR`. `poll` is 3-argument,
inside the proven `systemcall` surface; if the probe fails in CI, fall
back to sticky `out_err = -11` (formula exit, silent) and log the gap —
never busy-retry. A slow-but-alive consumer on blocking stdout is
ordinary backpressure: blocking in `write` is correct and unbounded.

## 6. Promptness limits, stated plainly

Discovery is bounded by buffering and by the collect-then-search shape;
do not claim more:

- Output is discovered dead only at a flush: when 64 KiB accumulate, on a
  `>= 64 KiB` slice, or at final flush. Sparse matches across a huge
  tree therefore walk and search until the first 64 KiB is produced —
  but the consumer has also seen nothing until then, so `head` has not
  closed anything yet. `-c`/`-l` emit once per file, so discovery can
  lag a whole file's scan; that is inherent to counting.
- Directory collection and path sorting for all roots complete before
  the first file is searched, and each file (or stdin) is read whole
  before searching (`robust-huge.md`). A pipe that breaks during output
  cannot retroactively save that work, and a stdin producer is consumed
  to EOF before the first match prints. Interleaving walk/search and
  streaming input are separate steps; this design only guarantees that
  work stops at the first poll point *after* discovery.
- One huge matching line is one write (bypass path); if the consumer
  closes mid-line, the partial-write rule (§4.2) is what saves us, and
  the remainder of that line is discarded, not rescanned.

## 7. Test plan

Tighten case 55, then add cases in the same style (FIFO + background
`head` so the producer's own status is captured, `timeout`-guarded,
fixtures generated in `mktemp -d`):

1. **55, tightened:** exit exactly `0` (drop the `141` acceptance),
   stderr asserted empty, head output exactly the first line. This is
   also the `SIGPIPE`-disposition tripwire (§5).
2. **Promptness:** dense matches in the first file, followed by a second
   input whose full scan is expensive (e.g. a large no-match file);
   `| head -n 1` must finish in a small fraction of the full-run time
   (generous bound, back-to-back on the same machine, per
   `speed-outbuf.md` §7) — loose enough not to flake, tight enough to
   catch scan-everything.
3. **Partial-write `EPIPE`:** one matching line far larger than the pipe
   buffer (e.g. 1 MiB) to `head -c 10`: exit `0`, silent, prompt. This
   pins hole §3.1, which the many-small-lines case may not reach.
4. **Precedence:** match + missing path + `| head -1`, both argument
   orders: diagnostic on stderr, exit `2`. Missing path with output to
   `/dev/full`: exit `2`.
5. **Non-`EPIPE` failures:** `/dev/full` match → `0`, no-match → `1`,
   silent; `>&-` match → `0`, no-match → `1`, silent, no hang.
6. **Modes:** dense `-c`, `-l`, `-o` (many spans on few lines), `-n`,
   and `-A/-B/-C` context, each `| head -n 1`: exit `0`, silent, prompt.
7. **Stdin:** dense stdin `| head -n 1` → `0` silent; mixed roots
   `- dir` where stdin breaks the pipe: remaining dir not searched
   (assert via promptness or a sentinel match that must not appear —
   noting output is dead, promptness is the observable).
8. **Help and merged stderr:** `--help | head -n 1` → `0`, silent;
   `2>&1 | head -n 1` over dense matches plus a missing path → no hang,
   no crash, exit per §1.
9. **Non-blocking stdout:** a harness that sets `O_NONBLOCK` on the
   pipe write end, reads slowly, and asserts complete, untruncated
   output and formula exit. If the harness needs more than POSIX sh,
   it is a small Python case beside the shell cases, still CI-run.
10. **Selftest:** `write_all` against a pipe with no readers returns
    `-32`; against a full non-blocking pipe it waits and completes;
    sticky `out_err` makes appends no-ops. (Fd-injecting helpers, in the
    `st2_outbuf` style.)

Until these run green in CI, the accurate one-liner is: **buffered
stdout stops the scan and exits `0` on a discovered write failure, but
partial-write `EPIPE` is masked, all errnos are conflated, `SIGPIPE`
disposition is unpinned, and promptness is unmeasured.**

## 8. Non-goals

- No `141`/die-by-signal compatibility mode; no user-facing flag for
  pipe behaviour (ripgrep has none).
- No streaming input or interleaved walk/search in this slice (§6);
  those change when output starts, not what a broken pipe means.
- No change to stderr wording or to the `0`/`1`/`2` search formula
  beyond the precedence in §1; `--no-messages`/`-q` interactions belong
  to `rg-exit.md` §8 when those flags land (note: `-q` produces no
  stdout, so it has no broken-pipe case).
- Windows/macOS pipe semantics are out of scope (Linux x86-64 only, as
  today); errno values and syscall numbers above are Linux's.
