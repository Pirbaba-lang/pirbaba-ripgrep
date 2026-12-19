# Robustness: huge files and long lines — honest limits

> **Status snapshot, Step 2 documentation.** This note describes the code as
> inspected in `src/main.prr`, `src/line.prr`, `src/binary.prr`, and
> `src/iobuf.prr` on 2026-12-20. It is a limits statement, not a robustness
> claim and not a test result: no build or test was run for this document,
> and CI on the exact commit remains the judge. If `read_all` or
> `search_buf` changes, this file must be re-checked against the new code
> before anyone quotes it.

## Bottom line

| Question | Honest answer |
|---|---|
| Is there a fixed maximum file size? | No explicit cap in the code. The practical cap is memory: the **whole file** (or all of stdin) is read into RAM before any searching or output. |
| Is there a fixed maximum line length? | No explicit cap and no truncation in `line_len_at`/`line_next_pos`. A line can be as long as the in-memory file buffer — and a matching line is printed **in full**. |
| Does it stream? | No. Reads happen in 64 KiB chunks, but they accumulate into one growing whole-file buffer. Nothing is searched or printed until EOF. |
| Does it use `mmap`? | No. Pirbaba std has no `mmap` (problem R3 in `docs/PIRBABA_PROBLEMS.md`); this is plain `read(2)` into allocated memory, unlike ripgrep's memory-mapped fast path. |
| Is huge-file behaviour proven? | No. The largest long-line case in the tree is `tests/cases/53_long_line.sh`: one ~200 KiB line (204,800 filler bytes + `needle`) checked for exact whole-line output and `-c`. That is a correctness case at 200 KiB, not evidence about 100 MiB, 1 GiB, or memory-constrained runs. |
| What happens when memory runs out? | Not handled gracefully. Allocation failure in `read_all` is unchecked (see Failure modes); expect a crash or a bare error exit, not a clean "file too large" diagnostic. |

So: long lines are *unbounded by design* but *bounded by RAM in practice*,
and huge files work only to the extent that several times the file size
fits in memory (arithmetic below). Do not describe this tool as streaming,
memory-mapped, or large-file-proven.

## How reading actually works (`read_all` in `src/main.prr`)

- One reusable buffer lives in the global state (`file_buf`/`file_cap`).
  Every file, and stdin when no path is given, is read fully into it via
  raw `read(2)` calls of at most **65,536 bytes** each. Short reads are
  handled by looping until a read returns 0 (EOF).
- Before each read, if `len + 65536 > cap`, the buffer grows: new capacity
  is double the old, with a **131,072-byte (128 KiB) minimum**, a fresh
  `boraddo(ncap)` allocation is made, and the bytes read so far are copied
  **one byte at a time** in a Pirbaba loop.
- The old buffer is **never freed** (`mukto` is not called on growth).
  Capacity only ever grows during a run and is retained for the next file:
  one huge file pins that capacity for the rest of the process, but files
  are not accumulated — peak content memory is set by the largest single
  input, not the sum of all inputs (path-list memory aside).
- Searching starts only after EOF. For a pipe, FIFO, or a file that keeps
  growing, that means: no output at all until the writer closes, and
  memory keeps growing for as long as data arrives. There is no
  `--max-filesize`-style guard to stop it.
- A sparse file is expanded into real memory just like a dense one; there
  is no seeking, no hole detection, and no size pre-check from `stat`
  (the driver stats only to tell directories from files).

### Memory arithmetic (allocated footprint, not guaranteed RSS)

Because capacity doubles and predecessors leak, retained allocation is
roughly **twice the final capacity**, and final capacity can approach
twice the file size near a doubling boundary. Worst case is therefore on
the order of **4× the file size** in allocated buffers, before allocator
overhead, the path list, the regex program, and output:

- A file of exactly 1 GiB: capacity must exceed `len + 65536` before the
  final EOF read, so it grows 1 GiB → 2 GiB and copies 1 GiB byte-by-byte.
  Leaked predecessors sum to ~1 GiB. Retained allocation ≈ **3 GiB** for a
  1 GiB file.
- The 200 KiB long-line test file already grows 128 KiB → 256 KiB →
  512 KiB, retaining ≈ 896 KiB of buffers.
- Allocator behaviour, page reclaim, and swap decide how much of that is
  resident; this document claims the allocation arithmetic from the code,
  not a measured RSS. No RSS or timing measurement exists yet — anyone
  quoting a number must measure it in CI first.

Growth copying is also a time cost: each doubling re-copies everything
read so far, byte-by-byte, so total copy work is O(file size) with a large
constant, on top of the read itself. This is part of why large-file speed
will differ from ripgrep, separate from the missing `mmap`/parallelism.

## Long lines (`src/line.prr`, `search_buf`)

- Lines are found by scanning the in-memory buffer for `\n`; one trailing
  `\r` is stripped, and a final line without `\n` still counts. There is
  no line-length limit, no chunk-boundary splitting, and therefore no
  missed match at a 64 KiB read boundary — the whole file is present
  before matching starts. That correctness property is the upside of the
  whole-file design.
- Each line is scanned at least twice for boundaries alone
  (`line_len_at`, then `line_next_pos`), plus the matcher scan: BMH for
  `-F`, the Thompson NFA simulation per byte for regex. Both matchers stop
  at the first match in the line, but boundary scanning and output do not.
- A matching line is written whole via one `bahir_lekho` call. There is no
  `--max-columns`-style truncation in the current CLI (flags are only
  `-n -i -F -c -l` plus long forms of those). A matching 500 MiB single
  line produces 500 MiB of stdout. `-c` and `-l` avoid printing the line,
  but they still read and search the entire file: `search_buf` counts all
  matching lines and does not early-exit for `-l`, and there is no
  `-m`/`--max-count` in the current `main.prr` to stop early either.
- A file with no newline at all is one line: it is matched as one line,
  counted as one line, and printed as one line. Anchors `^`/`$` then mean
  start/end of the whole file, consistent with line semantics but worth
  knowing before pointing the tool at minified bundles or base64 blobs.

## Failure modes, stated plainly

1. **Allocation failure is unchecked in `read_all`.** The result of
   `boraddo(ncap)` is used without a null check (unlike `iobuf.prr` and
   `literal.prr`, which do check). If the *first* allocation fails, the
   subsequent `read` into a null-based address is expected to fail and the
   run exits as an error. If a *growth* allocation fails after data was
   read, the byte-copy loop writes through the null address — a crash is
   the expected outcome, not a diagnostic. Either way there is no clean
   out-of-memory message and no partial results for that file. (Exact
   behaviour depends on Pirbaba's allocator/`poro8`/`lekho8` semantics and
   is unproven until tested; the missing check is a code fact.)
2. **Read errors discard the file.** Any negative `read` result returns
   `-1` immediately: bytes already read are not searched, `EINTR` is *not*
   retried (output writes retry it; input reads do not), and no diagnostic
   is printed for the read failure itself — the file path just contributes
   to exit code 2 while other files continue. For stdin, a read error is
   exit 2 with no output.
3. **Binary skip happens after the full read.** Recursive search skips a
   file only after reading it entirely and checking the first 8,192 bytes
   for a NUL (`bin_is_binary`). A huge binary file therefore costs full
   memory and read time before being skipped, and a NUL appearing after
   byte 8,192 does not make the file "binary" at all. An explicitly named
   binary file is searched, as in ripgrep.
4. **Output errors are ignored.** `search_buf` discards every
   `bahir_lekho`/`bahir_akkhor` return value, and `bahir_lekho_fd` hides a
   partial-write-then-error as a short byte count. A closed pipe
   (`| head`), `/dev/full`, or a full disk does not stop the search, does
   not change the exit code, and produces no diagnostic — the tool keeps
   reading and matching files whose output is going nowhere. Partial
   writes are also completed by *recursion* in `bahir_lekho_fd`, so a
   giant line dribbled through a pipe in small chunks nests one stack
   frame per chunk; the safe depth is unmeasured.
5. **Overflow is theoretical but unguarded.** Lengths and capacities are
   `songkhya` (i64). `len + 65536` and `cap * 2` have no overflow checks;
   memory exhaustion (mode 1) will bite orders of magnitude earlier, so
   this is a code-review note, not the practical limit.
6. **The file can change under the reader.** There is no size snapshot:
   whatever bytes arrive before EOF are what gets searched. A file being
   appended to may be searched partially or, if it never reaches EOF,
   never searched at all (mode: unbounded growth, above).

## What is *not* claimed vs ripgrep

- No `mmap`, no streaming/chunked search, no parallel walk or search.
- No `--max-filesize`, `--max-columns`, or `--max-count` guardrails in the
  current CLI to bound memory, line output, or work.
- No early exit: `-l` still scans the whole file; the first match does
  not stop reading (reading already finished before matching starts).
- No measured large-file performance or memory numbers. Step 1 bench
  material (`docs/BENCH.md`) plans a `long-lines` corpus at ~1 KB+ lines;
  that does not cover huge files, and no ratio vs `rg` is claimed here.

## Recommended fixes, in order (proposals — none implemented here)

1. **Check `boraddo` in `read_all` and free the old buffer on growth.**
   Smallest change, removes the crash-on-OOM path and roughly halves the
   retained footprint. Add an `EINTR` retry and a real diagnostic
   (`path: cannot read`) while there.
2. **Iterative write loop + propagate output errors.** Replace recursion
   in `bahir_lekho_fd`, and let `search_buf` stop and report on
   `EPIPE`/`ENOSPC` instead of silently discarding results.
3. **Decide the large-file design explicitly:** streaming chunk reader
   with line carry-over (bounded memory, matches spanning chunks handled
   by retaining the partial line) *or* an `mmap` syscall probe like the
   `getdents64` probe — proven in CI or logged as a Pirbaba gap (R3),
   never silently approximated. Streaming is the only option that also
   fixes pipes/FIFOs and the binary-skip-after-full-read cost.
4. **Guardrail flags if parity is wanted:** `--max-filesize` and
   `--max-columns`, with semantics copied from ripgrep and named in
   `docs/PARITY.md`, not invented quietly.

## Tests needed before calling any of this robust

Generated in CI (never committed as bulk fixtures), each checked for exit
code, exact stdout or its byte count/hash, and — for the memory cases —
measured peak RSS:

- Sizes straddling the growth boundaries: 65,535 / 65,536 / 65,537 bytes,
  128 KiB, 256 KiB, and a needle placed across the 64 KiB read boundary.
- Single lines of 1 MiB and 16 MiB with the needle at start, middle, and
  end; with and without trailing newline; CRLF-terminated; `-c` and `-l`
  on the same files.
- A multi-megabyte many-line file and a no-newline file, regex and `-F`,
  match and no-match (no-match forces the full scan).
- The same inputs via stdin, including a slow pipe, to pin the
  no-output-until-EOF behaviour until streaming exists.
- A recursive tree containing a large binary file (NUL inside and beyond
  the first 8,192 bytes) to pin the skip-after-read behaviour.
- Output to a closed pipe and to `/dev/full`: currently expected to be
  silently ignored — the test should record that as known-bad until
  fix 2 lands, then assert the new behaviour.
- Allocation-failure injection if Pirbaba offers a way to force it;
  otherwise this stays an untested code path and must be labelled as such.

Until those run green in CI, the accurate one-liner is: **no fixed size or
line limit, whole-file-in-memory by design, roughly up to ~4× file size in
retained allocation near growth boundaries, graceful behaviour under
memory pressure not implemented and not proven.**
