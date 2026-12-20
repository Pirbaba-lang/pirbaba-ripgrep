# Step 5 — Streaming: design and `main.prr` integration points

Status: **design only — not wired into the read path.**
`src/stream_reader.prr` and `src/stream_search.prr` exist as
standalone modules with self-tests (`stream_selftest`,
`streamsearch_selftest`); `src/main.prr` imports `stream_search`
selftest-only (line 32) and does not import `stream_reader` at all,
and neither is the file/stdin/`--pre` read path. Every claim below
about the wired behaviour is unverified until the integration lands
and CI is green. This document
is based on the two module headers and on the current read path in
`main.prr`; it supersedes nothing in `docs/step4/STREAMING.md`, which
remains the Step 4 design record.

Goal: search a file, stdin, or a preprocessor pipe in fixed-size
chunks, dispatching each line as soon as it is complete, so peak
memory depends on the chunk size and the longest line — never on the
file size — and the first match can print before EOF.

## 1. The two modules, and why only one carry

Both modules solve the same boundary problem — a line (or match)
split across chunks must be neither lost nor reported twice — but at
different layers:

| | `stream_reader.prr` | `stream_search.prr` |
|---|---|---|
| Layer | I/O + line splitting | Literal search state machine |
| Input | A path, via std `fs` `failpathok`; or raw bytes via `stream_jog` | Raw chunks pushed by the caller (`ssearch_tukro_deo`) |
| Output | One complete line at a time, in place in its buffer: `stream_rekha_ptr/lomba/number/shuru`, consumed with `stream_rekha_baad` | One decision record per completed line (line no, matched, emit, match pos, line length, byte offset into its out buffer), drained after every chunk |
| Matching | None — caller decides | Literal pattern only, plus ASCII case-fold (`case_ek`) and invert (`ulta`); empty pattern matches at pos 0 |
| Carry | Partial line after the last newline stays in the accumulation buffer; next chunk is appended after it | Partial line stays in the carry (*bohon*) buffer; next chunk is joined to it |
| EOF | Carry, if any, is the final line without newline, delivered once; a trailing newline creates no extra empty line | Same, via `ssearch_shesh_deo` (returns 0 or 1 decisions) |
| CR | Kept as part of the line; stripping is the caller's decision | Stripped: decision length excludes newline and a trailing CR |
| Errors | Negative errno-style codes (`-22` invalid, `-12` out of memory, file errno passed through); `stream_rekha_ana` returns 1 = line ready, 0 = done, negative = error | `-1` and state 4 (*kharap*) on invalid input or allocation failure; recoverable per file via `ssearch_abar_shuru` |

**Integration rule: one carry per search, never both.** Stacking them
(reader splits lines, then search re-carries them) would copy every
line twice and keep two boundary invariants for no benefit. The two
sanctioned wirings are alternatives, chosen per mode:

- **Primary (all existing modes):** `stream_reader` feeds lines into
  `main.prr`'s existing per-line machinery (`line_match`,
  `print_line`, context, counts, colour, …). This is the only wiring
  that preserves regex and the full flag surface.
- **Narrow literal fast path (optional, later):** raw chunks feed
  `ssearch_tukro_deo` directly and `main.prr` prints from the decision
  batch. Only valid when the search is exactly literal + optional
  ASCII case-fold + optional invert — no regex, context, only-matching,
  replace, JSON, or multiline. In this wiring the reader's line layer
  is bypassed entirely; chunks come from the fd, not from
  `stream_rekha_ana`.

## 2. Current file read path in `main.prr` (what streaming replaces)

Read from `src/main.prr` at Step 4 close-out (`8c2139b`):

| Path | Today | Memory |
|---|---|---|
| Regular file < 1 MiB | `read_all(g, fd)` into `G72/G80` (`file_buf`/`file_cap`), starting at 1 MiB, doubling, 256 KiB per `read(2)` (`systemcall(0, …)`) | O(file size) |
| Regular file ≥ 1 MiB | Whole-file `mmap` (`systemcall6(9, …)`, threshold `fsize >= 1048576` in `search_file`), searched in place, `munmap` after | O(file size) virtual; SIGBUS if truncated mid-search |
| stdin (no path, or `-`) | `read_all(g, 0)` in `run_search`, then `search_buf` | O(input size); nothing prints before EOF |
| `--pre` / `--search-zip` | `run_preprocessor` drains the child pipe with `read_all` | O(decompressed size) |
| UTF-16 (`-E` or BOM) | `maybe_transcode` / `transcode_utf16` converts the whole buffer into a second whole buffer | O(file size) × ~2 |

All paths converge on `search_buf(g, buf, len, ppath, plen)`, which
dispatches to `search_buf_json` (`G352`) or `search_buf_multi`
(`G400`, `-U/--multiline`) or runs the normal per-line loop. That loop
already matches line-locally — `line_match(g, buf + pos, llen)` never
looks outside the line — which is the seam streaming needs. Three
assumptions in it do **not** survive streaming and are the real
integration work (§5): buffer index == absolute byte offset, the
before-context ring storing bare `(pos, llen, lineno)` offsets into a
permanent buffer, and the whole-file literal prefilter
(`memchr_find` first-byte gate + `lit_search_tbl(buf, len, …)`
early-out, Step 5).

## 3. Chunk size

- `stream_tukro_akar(chaowa)`: `chaowa <= 0` → **65536** (64 KiB)
  default; `chaowa > 1048576` → clamped to 1 MiB; anything else is
  used as given. Small chunks are explicitly allowed — boundary tests
  depend on them.
- The wiring will pass `0` from `main.prr` (default 64 KiB). There is no user-facing
  chunk flag; chunk size is an internal constant, tunable only by
  changing the call site after measurement.
- 64 KiB is deliberately smaller than today's 256 KiB `read_all`
  stride: the chunk is now also the unit of dispatch latency and of
  the decision batch in the `stream_search` wiring, and 64 KiB matches
  the existing stdout buffer. Whether a larger chunk (256 KiB) wins
  on throughput is a measurement for the wiring slice, not a guess to
  bake in now; the clamp already permits it.
- `ssearch_banao`'s `dharon` argument is **not** a chunk size: it is
  the carry buffer's initial capacity (default 4096, minimum 64). It
  grows by doubling as needed and is retained across files by
  `ssearch_abar_shuru`.

## 4. Bounded memory — the formula, stated honestly

Streaming bounds memory by chunk + longest line, not by a constant.
A file that is one 500 MB line still needs a 500 MB line buffer; that
is inherent to line-at-a-time semantics (rg has the same property)
and must not be marketed as "constant memory".

**Reader wiring.** One state block (10 words, 80 bytes) plus one
accumulation buffer. Capacity starts at `max(chunk, 16)` and doubles
(`stream_jayga_barao`) only when carry + next chunk does not fit, so:

```
peak ≈ next_pow2(longest_line + chunk)   [+ 80-byte state]
```

With the 64 KiB default and ordinary lines, that is 64–128 KiB
regardless of file size. `stream_punoray` resets counters for the
next file but **retains capacity**, so a worker's buffer is a
high-water mark of the longest line it has seen — bounded, but not
shrinking. Free it (`stream_obostha_mukto`) when the worker finishes,
not per file.

**Search wiring.** Three growable buffers — carry, out (copies of the
batch's line bytes), and decision records (6 words = 48 bytes per
line) — plus the copied pattern. Decisions and out bytes are
per-chunk batches, cleared by the next `ssearch_tukro_deo`, so:

```
peak ≈ carry(longest partial line) + out(≤ chunk + longest line)
     + 48 × (lines completed in one chunk) + pattern
```

The decision term is the one to watch: a 64 KiB chunk of `a\n` lines
completes ~32k lines ≈ 1.5 MiB of decision records. Still a function
of chunk size only (≈24× chunk worst case), never of file size — but
it is why the chunk must not be raised casually in this wiring, and
why the caller must drain the batch after **every** chunk: decisions
are invalidated by the next `ssearch_tukro_deo`/`ssearch_shesh_deo`.

**Both wirings.** Output stays on the existing 64 KiB buffered stdout
(`out_write`/`out_flush`, broken-pipe flag `G280`); heading output is
already deferred until the first printed line (`G880`), which is
streaming-friendly. Parallel workers each own a state (one per `G`
clone in `prg_worker`); states are never shared across threads, so
the bound multiplies by worker count, exactly as `G72/G80` does today.

## 5. Integration points in `main.prr`

In dependency order. Each is a separate, reviewable slice; none of
this is done yet.

1. **Import and self-test.** Half done: `stream_search` is imported
   and `streamsearch_selftest()` runs under `--selftest` (49/49).
   Still to do: add `byabohar stream_reader;` and register
   `stream_selftest()` (normalised to a 0/1 return, like the other
   49) so a boundary regression fails `--selftest` before it reaches
   `rg_diff`. Importing for the selftest is not read-path wiring.
2. **Extract per-line dispatch from `search_buf`.** Split the loop
   body into `search_line(g, ptr, llen, lineno, byteoff)` carrying
   match/invert/max-count/context/print, so `search_buf` (whole
   buffer) and the streaming loop share one implementation. `llen`
   excludes the newline and a trailing CR — the reader keeps CR, so
   the streaming caller strips it exactly as `search_buf` does today
   (`byte_at(buf, pos + llen - 1) == 13`).
3. **Context ring copies lines.** The before-context ring currently
   stores offsets into a permanent buffer; after
   `stream_rekha_baad` compacts the carry to the front, old offsets
   are meaningless. The ring must copy the last `ctx_b` lines' bytes
   (bounded by `ctx_b × longest line`, already implied by `-B`), in
   both wirings. This is the single most invasive change.
4. **Byte offset from the reader, not the buffer.** `--byte-offset`
   uses `stream_rekha_shuru(st)` (absolute file position of the line)
   instead of `pos`. The reader maintains the invariant
   `start_offset + accumulated == total_appended`; the search wiring
   has no absolute offset in its decision record, which is one more
   reason it cannot serve `--byte-offset` without a header change.
5. **`search_file` regular-file path.** Replace the
   `read_all`/mmap branch with: `stream_obostha_notun(0)` once per
   worker, then per file `stream_fail_kholo(path, &pathok, st)`,
   loop `stream_rekha_ana(&pathok, st) == 1` → dispatch
   (`stream_rekha_ptr/lomba/number/shuru`, read **before**
   `stream_rekha_baad` — the pointer is invalidated by `baad` and by
   the next append), then `stream_fail_bondho` + `stream_punoray`.
   Note the reader's file layer is path-based (`failpathok`); it does
   not take `main.prr`'s already-open fd or its `scratch` path copy,
   so open-error diagnostics (`cannot open`, `G40`, `G632` quiet flag)
   must map from `stream_fail_kholo`'s negative errno at this call
   site, preserving today's messages and exit code 2.
6. **stdin and preprocessor pipes need an fd entry point — gap.**
   The reader has no fd/stdin/pipe layer: `stream_fail_*` opens a
   path, and `run_search` (stdin) and `run_preprocessor` (child pipe)
   hold raw fds. Options, in preference order: (a) add a thin
   `stream_fd_ana(fd, st)` beside `stream_rekha_ana` that reads
   `stream_tukro_deya(st)` bytes with `systemcall(0, fd, …)` and
   feeds `stream_jog`/`stream_shesh_chinno`, mirroring
   `stream_fail_poroborti`'s contract (EINTR retry, 0 = EOF, negative
   = error recorded in state); (b) drive `stream_jog` directly from
   `main.prr`. (a) keeps the errno/EOF contract in one module and is
   recommended. Until it lands, stdin/`--pre`/`--search-zip` stay on
   `read_all` and the docs must not claim streaming for them.
7. **Binary detection moves to the first chunk.** Today
   `bin_is_binary` scans the whole buffer (or mapping) before any
   output, and `--binary` searches only up to the first NUL.
   Streaming must decide from the first chunk(s) before printing —
   but a NUL can legally appear after megabytes of text, where rg's
   behaviour is to have already printed matches. The wiring slice
   must state the chosen policy (first-chunk sniff, matching rg's
   heuristic window) and cover it in `rg_diff`; silently keeping
   whole-file semantics is impossible once output is incremental.
8. **Early exit stops reading.** `-q`, `-l`, `-m`, and broken pipe
   (`G280`) currently stop the scan but not the read, because the
   file was already fully read. In the streaming loop they must break
   out before the next `stream_rekha_ana` and close the file —
   including not draining a `--pre` child pipe to EOF (kill/close and
   reap, so the child cannot block on a full pipe or linger).
9. **Mid-stream errors are partial-output errors.** A read error
   after some lines printed cannot retract them: set `G40`, print the
   diagnostic to stderr, return `-1` from `search_file`, exit 2 —
   same codes as today, different (honest) output prefix. Allocation
   failure (`-12` from the reader, state 4 from the searcher) takes
   the same path; neither may crash or silently truncate.
10. **Modes that stay whole-buffer, explicitly.** `--json`
    (`search_buf_json` captures all output and discards it on no
    match) and `-U/--multiline` (`search_buf_multi` rescans from
    offset 0) keep `read_all`/mmap until separately redesigned;
    UTF-16 transcoding likewise stays whole-buffer. The dispatch
    condition lives where `search_buf` already branches (`G352`,
    `G400`), extended with the encoding check, so exactly one path
    is taken per file and `PARITY.md` can state which modes stream.
11. **mmap decision.** If streaming becomes the default for regular
    files, the ≥ 1 MiB mmap branch is either deleted (bounded memory
    everywhere, no SIGBUS, one read path to test) or kept as a
    measured optimisation for large files — in which case the
    bounded-memory claim must exclude it by name. Decide from the
    Step 5 bench numbers, not by inertia; do not keep both silently.
12. **Prefilter.** The whole-file early-out (`memchr_find` gate +
    `lit_search_tbl`) cannot run before the file is read. Per-chunk or per-line prefiltering
    is the replacement candidate; if it is dropped, the speed ratios
    vs rg must be re-measured and published with the regression, per
    the standing honesty rule.

## 6. Verification gates for the wiring slice

- `streamsearch_selftest` (already in `--selftest`) and
  `stream_selftest` (once registered) green there,
  including their small-chunk boundary cases (line split at every
  offset, chunk = 1, line longer than chunk, CRLF split across
  chunks, final line without newline, empty file, file ending in
  newline).
- `rg_diff` unchanged-or-better, plus new cases: match in first chunk
  of a large file with `-q`/`-l`/`-m 1` (early exit), `--byte-offset`
  and `-B`/`-A` context across a chunk boundary, binary file with NUL
  after the sniff window, stdin larger than one chunk.
- Memory measured, not asserted: peak RSS on a file ≫ RAM-friendly
  size (e.g. 1 GiB of short lines, and separately one very long line)
  reported against the §4 formula.
- Speed re-measured vs rg and vs the Step 4 numbers, including any
  prefilter/mmap regression, published plainly.
- No doc (README, `PARITY.md`, man page) claims streaming for a path
  that still calls `read_all`.
