# Step 4 — True Streaming Search: Bounded Memory, Chunk Overlap, `main.prr` Integration

Status: **design only, nothing in this document is implemented yet.**
Every claim about current behaviour below was read from `src/main.prr`
(Step 3) on 2026-12-20; every claim about the proposed
design is unverified until the slices in §11 land and CI is green.

Goal in one line: search a file, stdin, or a preprocessor pipe by
reading it in fixed-size chunks and dispatching each line as soon as
it is complete, so peak memory depends on the chunk size and the
longest line — never on the file size — and the first match can be
printed before EOF.

---

## 1. Where we are today (Step 3, verified by reading the code)

| Path | Current behaviour | Memory |
|---|---|---|
| Regular file < 1 MiB | `read_all` reads the whole file into `G72/G80` (`file_buf`/`file_cap`), doubling from 1 MiB, 256 KiB per `read(2)` | O(file size) |
| Regular file ≥ 1 MiB | Whole-file `mmap` (`systemcall6(9, …)`), searched in place, `munmap` after | O(file size) virtual; RSS is page-cache driven, plus SIGBUS exposure if the file is truncated mid-search |
| stdin (no path, or `-`) | `read_all(g, 0)` then `search_buf` | O(input size); nothing printed until EOF |
| `--pre` / `--search-zip` | `run_preprocessor` drains the child pipe with `read_all` | O(decompressed size) |
| UTF-16 (`-E` or BOM) | `transcode_utf16` converts the whole buffer into a second whole buffer | O(file size) × ~2 |

Known defects this design must also close (all in `read_all`):

1. On growth the old buffer is **never freed** (`mukto` is not called),
   so a growing read leaks every intermediate buffer — peak allocated
   is roughly 2× the final capacity on top of the file itself.
2. `boraddo` failure is unchecked; allocation failure is a crash or a
   bare error, not a diagnostic.
3. No early exit from *reading*: `-q`, `-l`, `-m` and broken pipe stop
   the scan inside `search_buf`, but the whole file was already read.
   `-l` still scans the entire buffer even after the first match.
4. A read error discards the file silently (error flag set, no output,
   no message) — acceptable only because nothing was printed yet.

What already exists to build on:

- `src/st3_stream_chunk.prr` — a pure-arithmetic model of exactly this
  design (carry = *bohon*, complete region up to last newline, offset
  invariants `joma_shuru + joma_lomba = porha`), with self-tests. The
  arithmetic is proven; it is just not wired to a real fd.
- `src/st2_chunk.prr` — fixed-overlap window arithmetic
  (`st2ch_step/chunks/carry`). Useful for §5.2, **not** the primary
  mechanism.
- Output is already buffered (`out_write`/`out_flush`, 64 KiB buffer
  at `G168/G176/G184`, broken-pipe flag `G280`), and heading output is
  already deferred until the first printed line (`G880`), which is
  streaming-friendly.
- Per-line matching is already line-local: `line_match(g, p, len)`,
  `find_span_line`, `count_occurrences`, `print_line`,
  `print_line_body`, `print_only` all take `(buf, pos, llen)` and
  never look outside the line. That is the seam streaming needs.

The three whole-buffer searchers are the obstacle:

- `search_buf` — normal mode.
- `search_buf_json` — `--json`; additionally captures
  *all* of its output into a growing buffer and discards it if the
  file had no match. That capture alone defeats bounded memory.
- `search_buf_multi` — `-U/--multiline`; rescans
  from offset 0 in `line_no_at` and assumes random access to the
  whole file.

All three assume: (a) one contiguous buffer for the whole file,
(b) buffer index == absolute byte offset (used for `--byte-offset`
via `print_prefix2(…, byteoff)`), and (c) the before-context ring can
store bare `(pos, llen, lineno)` offsets into that buffer forever.
Streaming breaks all three assumptions; §6 is the refactor that
removes them.

---

## 2. Goals and non-goals

Goals:

1. **Bounded input memory** on the streaming path, with the bound
   stated as a formula (§3), not as "small".
2. **Incremental output**: a match in chunk 1 is printable before
   chunk 2 is read (subject to output buffering and the binary/JSON
   rules in §7).
3. **Early termination of reading** for `-q`, `-l`, `-m` (once
   after-context is drained) and broken pipe.
4. **No parity regression**: identical stdout/stderr/exit code to
   Step 3 on the existing `rg_diff` suite (122/122 at Step 3) for
   every mode that streams, plus new boundary cases (§12).
5. stdin, `-`, `--pre` and `--search-zip` pipes stream through the
   same code path as regular files.

Non-goals for this step:

- Segmented matching of a single line longer than memory (needs an
  incremental NFA state API from `rx_engine`; see §3.2).
- Streaming `--multiline` for unbounded patterns (§5.3, §7.5).
- Bounding the parallel workers' captured output (§3.3) or the
  collected path list — both are pre-existing and separate.
- Intra-file parallel search (splitting one huge file across
  threads). Streaming is single-reader per file.

---

## 3. The memory bound, stated honestly

### 3.1 Formula for the streaming path

Per file being searched, per worker thread:

```
peak ≈ stream_buf_cap                      (chunk + carry, §4)
     + Σ lengths of before-context lines   (only if -B/-C > 0, §6.3)
     + 64 KiB output buffer                (existing, G168)
     + O(1) state                          (G, search state, ring headers)
```

with

```
stream_buf_cap ≤ max(2 × CHUNK, next_pow2(longest_line + CHUNK))
CHUNK = 262144 (256 KiB, same read size read_all uses today)
```

So for ordinary text (lines ≪ 256 KiB, no `-B`), peak input memory
is **≤ 512 KiB regardless of file size** — a 10 GiB log and a 10 KiB
file cost the same. That is the claim Step 4 may make, and only for
paths that actually stream (§8 decision tree).

### 3.2 The longest-line term is real and cannot be designed away here

A line is dispatched only when complete (§5.1), because everything
downstream needs the whole line: `line_match` (anchors `^`/`$`,
`-w`, `-x`), span finding for `-o`/colour/`--replace`/vimgrep,
column calculation, and printing the line itself. Therefore a
single 2 GiB line with no `\n` will grow the stream buffer to
~2 GiB. This matches ripgrep's own behaviour class (it also grows
its line buffer), but it must be documented, not hidden:

- The bound is **O(CHUNK + longest line + context bytes)**, never
  plain O(1).
- Growth is by doubling with the old buffer freed (§4.3), so the
  transient peak during a grow is old + new ≈ 3× the line length,
  not the current leak-multiplied figure.
- A hard cap with truncation/spill-to-tempfile is explicitly
  rejected for Step 4: it would silently change match semantics.
  If a cap is ever wanted it needs a user-visible flag and rg-parity
  analysis first. `--max-columns` already bounds *printing*, not
  matching, and stays as is.
- True O(CHUNK) even for pathological lines requires the regex
  engine to expose resumable state (feed bytes, get spans) and a
  segmented printer. That is a Pirbaba/`rx_engine` project, logged
  as future work, not smuggled into this step.

### 3.3 What streaming does **not** bound (pre-existing, named so nobody over-claims)

| Consumer | Bound today | Step 4 change |
|---|---|---|
| Parallel capture (`G616=1`, `out_write` grow-path) | O(total output of the worker's files) | None. Input bound multiplies by thread count; captured output does not shrink. A bounded ordered-emitter queue is a separate design. |
| Path collection (`G48/G56/G64`) | O(number of candidate files) | None. |
| `--json` per-file capture | O(file's JSON output) | **Removed** by delayed-begin (§7.4). This one streaming does fix. |
| mmap path (≥ 1 MiB regular files, if kept) | O(file size) virtual | Policy decision in §8.2; until then the bounded claim excludes mmap'd files and docs must say so. |
| `-U/--multiline`, UTF-16 (phase 1) | O(file size) via `read_all` fallback | Fallback is explicit and listed in §7.5/§7.6; never silently approximated. |

---

## 4. The stream buffer

### 4.1 Layout: head/tail window, not compact-per-chunk

One reusable buffer per worker, stored in the existing `G72/G80`
slots (`file_buf`/`file_cap`) so `run_parallel`'s per-clone reset of
those slots already gives each thread its own.
New per-search state lives in a separate state buffer `S` (§6.1),
allocated once per `search_file`/`search_stream` call — the
established state-buffer pattern (`docs/ARCHITECTURE.md`), and it
keeps locals out of the big functions (P8/P9 frame-size history).

```
buf:  [ consumed | complete lines | carry (partial line) | free ]
       0          head             complete_end           tail   cap
```

- `head` — index of the first undispatched byte.
- `tail` — index one past the last byte read.
- `buf_base` — absolute file offset of `buf[0]`. Absolute offset of
  any byte = `buf_base + index`. This is the value `--byte-offset`
  and JSON `absolute_offset` must use; buffer index alone is wrong
  the moment compaction happens.
- `scan_pos` — first index not yet scanned for `\n`. Only newly read
  bytes are scanned for the last newline; rescanning the carry on
  every chunk would make a long line quadratic.
- `last_nl` — index of the last `\n` in `[head, tail)`, or -1.

Invariants (the `st3sc_` model, restated for head/tail):

```
0 ≤ head ≤ complete_end ≤ tail ≤ cap
complete_end = last_nl + 1        (or head if last_nl < head)
carry_len    = tail - complete_end
bytes_read   = buf_base + tail    (monotonic; carry is never re-read)
next_line_abs_offset = buf_base + head
```

### 4.2 Read/dispatch cycle

```
prime (§7.1 binary/encoding decision) if required
loop:
    if tail == cap: compact or grow (§4.3)
    r = read(fd, buf + tail, min(CHUNK, cap - tail))   ; EINTR retry
    if r < 0: read-error path (§7.3); break
    if r == 0: EOF; break
    tail += r; bytes_read += r
    scan [scan_pos, tail) for last '\n'; scan_pos = tail
    dispatch every complete line in [head, complete_end)  (§6.2)
    head = complete_end
    if stop predicate (§7.2): break        ; do not read again
    if source is stdin/pipe: out_flush     ; latency, §7.7
at EOF (not early-stop, not error):
    if head < tail: dispatch [head, tail) as final line (no '\n')
finish (§6.4): counts, -l/-c/files-without emission, stats, frees
```

Short reads are normal (pipes, `/proc`, terminals): the cycle does
not assume `r == CHUNK`. A chunk containing no `\n` dispatches
nothing and simply extends the carry — correct, and the reason
`scan_pos` exists.

### 4.3 Compaction and growth

- **Compact** when `tail == cap` and `head > 0`: `copy_bytes(buf,
  buf + head, tail - head)`, then `buf_base += head; tail -= head;
  scan_pos -= head; last_nl -= head; head = 0`. Forward copy with
  `dst < src` is overlap-safe for `copy_bytes`' 8-byte word loop
  (each word is read before any write that could reach it, since
  `dst + k + 8 ≤ src + k + 8`). Compaction happens only when the
  buffer is full, so total copy work is O(file size) amortised —
  not O(carry) per chunk. This matters for slow pipes delivering
  small reads against a large carry.
- **Grow** only when `tail == cap` and `head == 0`, i.e. one line
  (plus not-yet-dispatched complete lines, which cannot exist when
  `head == 0` and dispatch ran — so: one line) fills the buffer:
  double `cap`, allocate, copy `[0, tail)`, **`mukto` the old
  buffer**, update `G72/G80`. Check `boraddo` result and `cap * 2`
  overflow; on failure set the error flag, emit a diagnostic, exit
  path 2 — never dereference 0.
- **Initial cap** = `2 × CHUNK` = 512 KiB, allocated lazily on first
  streaming search and reused across files (as `file_buf` is today).
- **Release oversized buffers**: if `cap > 8 MiB` at finish (a
  pathological line inflated it), `mukto` it and reset `G72/G80` to
  0 so one huge line does not pin RSS for the rest of the run. The
  next file reallocates at 512 KiB.
- The same free-on-grow + checked-alloc fix applies to `read_all`
  itself, which remains for the fallbacks (§8.3).

### 4.4 Chunk size and the test hook

`CHUNK = 262144` in production (matches today's read size; the
`st3sc_tukro_akar` clamp range 4096…1048576 is the sanctioned
envelope). Boundary correctness cannot be tested with 256 KiB
fixtures alone, so Step 4 adds a **test-only override**:
environment variable `PIRBABA_RG_CHUNK` (via existing `env_get`)
forcing the chunk size, allowed down to 8 bytes, and
`PIRBABA_RG_NO_MMAP=1` forcing the streaming path. These are
documented as unstable test hooks, not user flags; without them the
boundary matrix in §12 is impractical, and with them every boundary
case is a tiny fixture. (If env hooks are rejected, the alternative
is a hidden `--chunk-size` flag — same purpose, more CLI surface.
Env is preferred.)

---

## 5. Chunk overlap: three different problems, three answers

"Overlap" is used for three distinct mechanisms. Conflating them is
how streaming searchers lose or duplicate matches.

### 5.1 Line mode (the default): dynamic carry overlap — no fixed overlap

The overlap between consecutive chunks is exactly the **carry**: the
partial line at the end of the buffer is retained and the next chunk
is appended after it. A match that spans a chunk boundary is found
because the line containing it is reassembled whole before
`line_match` ever sees it. There is no fixed overlap window and no
deduplication logic, because dispatch is watermark-based: bytes
below `head` are dispatched exactly once and never revisited, bytes
at/above `complete_end` are dispatched zero times until their line
completes. Exactly-once follows from the invariants in §4.1, which
is what the `st3sc_` self-tests already prove arithmetically.

Boundary cases this handles by construction, each pinned by a test
in §12:

- Match starting in chunk *n*, ending in chunk *n+1* (or *n+5*).
- Line length exactly `CHUNK-1`, `CHUNK`, `CHUNK+1`, `3×CHUNK`.
- Chunk ending exactly at `\n` → carry 0, no phantom empty line.
- `\r\n` split across chunks (`\r` last byte of chunk, `\n` first of
  next): the line is not dispatched until `\n` arrives, so the
  existing trailing-`\r` strip in the dispatch code sees the same
  bytes as whole-file mode. A final line ending in bare `\r` at EOF
  strips identically to today.
- UTF-8 sequence split across chunks: matching and columns are
  byte-based today, so nothing changes; no decoder state exists to
  break. (UTF-16 is different — §7.6.)
- Empty file, file of only `\n`s, no trailing newline: EOF dispatch
  of `[head, tail)` iff non-empty; a file ending in `\n` produces
  no extra empty final line — same as `search_buf` today.
- Pattern containing `\n` in line mode: cannot match within a line
  today, cannot match in streaming either. No change.

### 5.2 Raw-byte window search: fixed overlap, only for bounded match length

If a future fast path searches raw bytes across chunk boundaries
(e.g. a literal prefilter over the whole window, or bounded
multiline), the correct scheme is the `st2_chunk` arithmetic:
window advances by `step = CHUNK - overlap`, with
`overlap ≥ max_match_len - 1`, and a match is **owned** by the
window in which its *start* falls in `[window_start,
window_start + step)`. Ownership-by-start is what prevents
duplicates; `overlap ≥ max_match_len - 1` is what prevents misses.

Step 4 does **not** need this for line mode and must not use it
there. It is specified here only so nobody reaches for fixed
overlap as a substitute for carry: for a general regex
(`.*foo`, `a{1,100000}`, alternations) `max_match_len` is unbounded
or unknown, and any fixed overlap silently misses matches. A
fixed-overlap path is legal only when a proven bound exists
(fixed-string `-F` with known pattern length is the obvious case).

### 5.3 Multiline (`-U`): no honest bounded scheme for unbounded patterns

`search_buf_multi` can match across arbitrarily many lines; the
leftmost match may extend into data not yet read, so no prefix of
the stream can be safely emitted or discarded without a match-length
bound. Options, in order of preference for Step 4:

1. **Keep whole-file fallback for `-U`** (phase 1, §7.5). Documented
   in `--help`/PARITY as non-streaming. Correct, bounded claim
   excludes it.
2. Later: pattern analysis producing a proven `max_match_len`
   (bounded quantifiers, no unbounded `.*`/`[\s\S]*`), then §5.2
   window ownership with line-number tracking by counting `\n` in
   the discarded prefix (replacing `line_no_at` rescans).
3. Rejected: a capped window (e.g. 16 MiB) that errors or falls
   back mid-file. Mid-stream fallback after partial output cannot
   reproduce whole-file output; erroring on valid input is a parity
   break. Do not ship either silently.

### 5.4 Prefilter interaction

`search_buf` today runs a whole-file literal prefilter
(`lit_search_tbl` over the entire buffer) and
returns 0 without scanning lines if the literal is absent. That
shortcut has no streaming equivalent that is both safe and simple:
absence of the literal in chunk *n* says nothing about chunk *n+1*,
and even within a chunk, skipping line dispatch is only legal when
there is no invert, no before/after context state to maintain, and
line numbers are still advanced by counting `\n`. Phase 1 therefore
**drops the whole-file prefilter on the streaming path** and relies
on the per-line prefilter already inside `line_match`. This is a measured-risk item (§13): if the
no-match large-corpus bench regresses materially, phase 2 adds a
per-complete-region prefilter under exactly those preconditions
(not invert, `ctx_b == 0`, `after_left == 0`, literal contains no
`\n`), counting newlines in the skipped region to keep `lineno`
exact. The carry region is never prefiltered — its lines are not
complete yet.

---

## 6. Refactor: from `search_buf*` to an init/feed/finish sink

Streaming must not become a fourth copy of the search logic. The
per-line state machine currently duplicated in `search_buf` and
`search_buf_json` is extracted once; whole-buffer and streaming
drivers both feed it.

### 6.1 Search state `S` (new state buffer, ~512 bytes, one per search)

Fields (8-byte words, offsets documented at the allocation site,
per house style):

```
0   g            8   ppath        16  plen         24  explicit
32  lineno       40  count        48  matches      56  after_left
64  last_local   72  ring         80  ring_n       88  ring_cap
96  bytes_read   104 bytes_searched (dispatched)  112 stop (bool)
120 json_begun   128 binary_mode state            136 …spare
```

`G` offsets are **not** extended for this: `G` is allocated 8192
bytes but only the first 1024 are zeroed in `mul_asol` and copied per worker in `run_parallel`, and usage already reaches `G920`. Anything new
in `G` beyond 1024 would silently not be cloned/zeroed. `S` avoids
the trap entirely; if `G` must grow, both loops change in the same
commit and a test proves clone correctness.

### 6.2 `srch_feed_line(S, buf, pos, llen, rawlen, abs_off)`

One complete line: `buf+pos` valid for `rawlen` bytes (including
`\n` if present — JSON needs it), `llen` after `\r` strip,
`abs_off = buf_base + pos`. Body is the existing per-line logic
lifted verbatim from `search_buf`/`search_buf_json`, with three
mechanical changes:

1. `print_line`/`print_only`/`json_event_line` gain an `abs_off`
   parameter; `print_prefix2`'s `byteoff` argument receives
   `abs_off` (or `abs_off + ms` for `-o`/vimgrep) instead of the
   buffer index `pos`. Column stays line-relative, unchanged.
2. Before-context ring entries become owned copies (§6.3).
3. After updating counts, evaluate the stop predicate (§7.2) and
   set `S.stop`; drivers check it between lines and between chunks.

Mode differences (normal vs JSON emission, count/files/quiet
suppression) stay as branches inside feed/finish exactly where they
are today — this is a move, not a redesign, so parity is preserved
by construction and any diff in `rg_diff` is a bug in the move.

### 6.3 Before-context ring: owned copies

Today ring entries are `(pos, llen, lineno)` into the whole-file
buffer. In streaming that buffer is compacted and
overwritten, so entries must own their bytes:

```
entry = { ptr, rawlen, llen, lineno, abs_off }   ; 40 bytes
```

- Push (non-selected line, `ctx_b > 0`, not in after-context):
  allocate `rawlen`, copy, evict+`mukto` the oldest when full.
  Copy cost is paid only when `-B/-C` is used.
- Flush on match: print from the copies (JSON: `json_event_line`
  over the copy), then `mukto` each and reset `ring_n = 0`.
- Finish: `mukto` all remaining entries and the ring itself, on
  every exit path including read error and early stop.
- Memory term is the `Σ context line lengths` in §3.1. The
  alternative — pinning the stream window back to the oldest context
  line — avoids copies but couples buffer growth to context span
  and complicates compaction; rejected.

### 6.4 `srch_init` / `srch_finish`

- `srch_init(S, g, ppath, plen, explicit)`: resets per-file `G`
  state exactly as `search_buf` does today (`G880` heading,
  `G296/G304` current path, `G272` file-changed if `G264`,
  `G896` occurrence count), zeroes `S`, allocates the ring iff
  `ctx_b > 0`.
- `srch_finish(S)`: end-of-file emission that today sits at the tail
  of `search_buf` — `-l` path, `--files-without-match` path, `-c` /
  `--count-matches` lines, JSON `end` event (iff begun, §7.4),
  stats accumulation (`G712` files, `G720` bytes, `G728` lines,
  `G736` matches, `G920` searches-with-match), ring/buffer frees.
  Returns the selected-line count, same contract as `search_buf`.
- Whole-buffer driver becomes: init → feed each line of the buffer
  (`abs_off = pos`) → finish. It remains for mmap and fallbacks,
  so both drivers share one semantics implementation.

### 6.5 `search_stream(g, fd, ppath, plen, explicit) -> count | -1`

The §4.2 cycle driving init/feed/finish over an fd. Used for
regular files (non-mmap), stdin, `-`, and preprocessor pipes.
Returns -1 on read/alloc error after setting `G40` (error), with
partial output already emitted standing (§7.3).

---

## 7. Semantics that streaming changes or must carefully preserve

### 7.1 Binary detection: decide before first output

Today: non-explicit, non-`-a` files are skipped if a NUL appears in
the first 8192 bytes (`bin_is_binary`, `src/binary.prr`), checked
after the whole read/mmap. Streaming must reach the same decision
**before printing anything** for that file, or a binary file would
emit matches and then be "skipped". Therefore a priming phase:
when binary detection applies, fill the buffer until 8192 bytes are
available or EOF/error, run `bin_is_binary` over the primed bytes,
and only then start dispatch. With `CHUNK = 256 KiB` priming is
normally satisfied by the first read; the loop exists for pipes and
short reads. Explicit files and `-a/--text` skip priming and
dispatch from the first chunk. stdin/`-` are explicit today (no
binary check) and stay so.

`--binary` mode (`G520`): today searches only up to the first NUL.
Streaming: scan each newly read region for NUL; if found, truncate
`tail` at the NUL, dispatch complete lines plus the partial segment
as the final line, finish, and do not read further. (Whether a
"binary file matches" notice is owed is a pre-existing parity
question — the Step 3 comment promises one, the code does not print
it; streaming neither adds nor removes it.)

### 7.2 Early stop predicate (stop reading, not just stop scanning)

Checked after each fed line; when true, the driver stops reading,
runs finish, and closes/returns. Conditions, preserving today's
counting semantics exactly:

| Mode | Stop when |
|---|---|
| `-q/--quiet` | first selected line counted (today returns from `search_buf`; streaming additionally stops the read and, via existing `run_search` logic, subsequent files) |
| `-l` (without `-c`) | first selected line counted — **new**: today scans the whole buffer. Output (the path, at finish) is unchanged; only work is saved. If `-l` is combined with context/count modes that need full counts, do not stop; enumerate combinations in the implementing commit against `rg_diff`. |
| `-m N` | `count ≥ N` **and** `after_left == 0` (after-context lines beyond the Nth match are still printed, as today) |
| Broken pipe (`G280`) | immediately; also stops subsequent files via existing checks |

Stats under early stop: `bytes_searched` (`G720`) accumulates bytes
actually read (`S.bytes_read`), not the file size. This is a
visible `--stats`/JSON-summary change versus Step 3 for `-q/-l/-m`
runs; it is the honest number (ripgrep likewise reports what it
searched), and the implementing commit must call it out in
PARITY/BENCH rather than letting it slip in silently.

Preprocessor child on early stop: close the pipe read end, then
`waitpid` (existing `systemcall(61, …)`); the child gets SIGPIPE on
its next write. Do not drain — draining a decompressor to EOF
defeats early stop. A child killed by SIGPIPE due to our stop must
not be reported as a search error. stdin on early stop: simply stop
reading; the producer gets SIGPIPE, matching rg.

### 7.3 Read errors mid-stream

Today a read error discards the file with no output and no message.
Streaming may already have printed matches from earlier chunks;
those stand (they are real matches), the error flag `G40` is set
(exit 2 wins over match, per existing precedence), finish still
runs so `-c`/`-l`/JSON-`end` are emitted consistently for the
partial content, and — new but required for honesty — a diagnostic
is printed unless `--no-messages` (`G632`): `pirbaba-ripgrep:
<path>: read error`. Files-searched stats count the file (it was
searched, partially). This is a deliberate, documented behaviour
change from Step 3, in the direction of rg.

### 7.4 JSON: delayed begin instead of capture-and-discard

Replace `search_buf_json`'s whole-output capture with: emit the
`begin` event lazily, immediately before the first `match`/`context`
event for the file; emit `end` at finish iff `begin` was emitted.
A file with no match emits nothing — byte-identical to today's
observable output, with O(1) instead of O(output) memory, and
events stream as lines are found. `bytes_searched` in the `end`
event is `S.bytes_read` (full file size on a complete read, as
today's `len`). The parallel-capture interaction is unchanged:
events go through `out_write`, captured per worker as today.

### 7.5 Multiline fallback

`-U` (`G400`) keeps `read_all` + `search_buf_multi` in phase 1
(§5.3). `search_file` routes to it explicitly; PARITY.md lists
`-U` as non-streaming. No partial streaming, no window cap.

### 7.6 Encoding: UTF-16 fallback first, stateful transcoder second

Phase 1: if `-E utf-16le/be` is forced, or priming detects a UTF-16
BOM, fall back to `read_all` + `maybe_transcode` + whole-buffer
driver. Note the routing subtlety: BOM detection needs the first
2 bytes before dispatch, so priming (§7.1) also covers the encoding
decision whenever encoding is `auto`; primed bytes are handed to
the fallback without re-reading (fallback reads the *rest* of the
fd and prepends — implement as `read_all` variant seeded with the
primed prefix, or simpler: decide encoding from a 2-byte peek read
before choosing the path, then let the chosen path own the fd from
that point with the peeked bytes as its initial carry).

Phase 2 (separate slice, only if wanted): stateful transcoder
feeding decoded bytes into the same line splitter — carry state is
one odd byte plus a pending high surrogate split across chunks;
decoded chunk ≤ 1.5× input chunk; byte offsets then refer to the
decoded stream, which must be checked against rg's `--byte-offset`
behaviour under `-E` before claiming parity.

### 7.7 Output latency and flushing

`out_write` buffers 64 KiB; a match found in chunk 1 of a slow pipe
must not wait for 64 KiB of output or EOF. Rule: after dispatching
a chunk, `out_flush` when the source is stdin/a pipe (not a regular
file), and always flush at finish (existing). Regular-file search
keeps pure buffer-full flushing for speed. TTY line-buffering is
not added in this step; if colour-auto TTY detection already exists
it may gate an additional flush, but that is optional polish, not
correctness.

### 7.8 Files that change size, special files

- Growing file / pipe / `/proc` (size 0, content present): streaming
  reads until EOF; size from `stat` is never trusted for the read
  loop. `--max-filesize` (`G464`) keeps its existing stat-based
  pre-check in `search_file`.
- Shrinking regular file: read returns what exists; no SIGBUS
  (unlike the mmap path — one more argument in §8.2).
- Directory fd, unreadable file: open/stat errors keep today's
  paths and messages; streaming starts only after a successful open.

---

## 8. `main.prr` integration plan

### 8.1 Touch points

| Site | Change |
|---|---|
| `read_all` | Free old buffer on grow; check `boraddo`; overflow-check doubling. Kept for fallbacks. |
| `search_buf` + `search_buf_json` | Extract per-line body into `srch_feed_line`; heads become whole-buffer drivers (§6.4). JSON capture removed (§7.4). |
| `print_line`, `print_only`, `json_event_line` | Gain `abs_off` parameter; all callers updated (whole-buffer callers pass `pos`). |
| `search_file` | Decision tree §8.2; binary/encoding priming moves into `search_stream`/peek; `--binary` truncation §7.1. |
| `run_preprocessor` | Child pipe fd goes to `search_stream` instead of `read_all`+`search_buf`; early-stop child handling §7.2. Return contract changes from "length" to "count/-1" — update both call sites (pre and zip share this function). |
| `run_search` stdin sites | `search_stream(g, 0, …)`; `-` path label preserved. |
| `run_parallel` | No structural change: clones already reset `G72/G80/G168…`; each worker streams its own files into its capture buffer. Verify clone `S` is per-search allocated inside the worker, never shared. |
| `mul_asol` | No change if §6.1 is followed (no new `G` offsets ≥ 1024). |
| Self-test entry | Register `st4_stream` model tests (§12) alongside `st3_stream_chunk`. |

New code placement: `search_stream`, `srch_*` and the buffer cycle
live in `main.prr` next to the searchers they replace (they need
`G`, `print_*`, `line_match`); the pure arithmetic model stays in
`src/st3_stream_chunk.prr` extended by `src/st4_stream.prr`
self-tests. A separate `stream.prr` module is rejected for phase 1:
every helper it needs is `main.prr`-local, and Pirbaba module
boundaries would force either duplication or a wide export surface.
Revisit if/when a std streaming reader exists upstream (R3).

### 8.2 `search_file` decision tree (proposed)

```
stat / max-filesize / type / glob decisions     (unchanged)
preprocessor or zip  → search_stream(child pipe fd)
-U multiline         → read_all + search_buf_multi        (fallback)
forced UTF-16        → read_all + transcode + whole-buffer (fallback)
peek 2 bytes (auto-encoding) → UTF-16 BOM → fallback as above
regular file ≥ 1 MiB, mmap allowed, not PIRBABA_RG_NO_MMAP
                     → mmap + whole-buffer driver         (existing)
otherwise            → search_stream(fd)                  (new default)
```

The mmap question is a **policy decision to be made from bench
numbers, not in this document**: mmap is currently the large-file
fast path in a binary still ~21× slower than rg on the large corpus
(Step 3), and removing it before streaming speed is measured could
regress the headline number; keeping it means the bounded-memory
claim excludes large regular files. Step 4 therefore: (1) lands
streaming as default for everything except the existing mmap case,
(2) benches stream vs mmap vs `read_all` on `one-huge`/`few-huge`/
`dense-match` (existing `docs/step3/bench-plan.md` corpora) with RSS
recorded, (3) brings the keep/drop/threshold choice to the user
with those numbers. A user-facing `--mmap/--no-mmap` pair (rg has
both) is the likely end state either way; the env hook is only the
test interim.

### 8.3 What stays whole-file, explicitly

`-U` multiline; UTF-16 (phase 1); mmap'd large regular files (until
§8.2 decision); pattern-file (`-f`) loading and ignore-file loading
(small, bounded by configuration, not corpus). Everything else —
regular files under the mmap threshold, stdin, `-`, pipes,
preprocessor/zip output — streams.

---

## 9. Worked example

`CHUNK = 262144`, file of 80-byte lines, match on line 100000
(offset ≈ 8 MB), `-B 2`:

- Buffer allocated once at 512 KiB. Each cycle reads 256 KiB,
  dispatches ~3276 complete lines, carry < 80 bytes, compaction
  when full. Peak input memory ≈ 512 KiB + 2 context copies
  (~160 B) + 64 KiB output buffer, from first chunk to last.
- The match is printed after reading ≈ 8.25 MB, not after EOF.
- With `-q` instead: reading stops in the chunk containing line
  100000; the remaining file is never read.
- Same file as one 8 MB line, match at the end: buffer doubles
  512 KiB → 1 → 2 → 4 → 8 → 16 MiB (old freed each time), line
  dispatched at EOF. Peak ≈ 24 MiB transient. Documented §3.2
  behaviour, tested §12, not a surprise.

---

## 10. Failure modes checklist for the implementing slices

- `boraddo` returns 0 anywhere (stream buffer, grow, ring entry,
  `S`): diagnostic + error flag + unwind freeing everything owned;
  no partial-line dispatch after a failed grow.
- `cap * 2` overflow on absurd line length: checked before multiply.
- Read error after partial output: §7.3 exactly; exit 2.
- Early stop inside context flush / JSON event: stop is only
  evaluated between lines, never mid-line, so no torn output.
- Ring copies freed on every path: match flush, eviction, finish,
  error, early stop. (Leak-check by repeated `-B` searches in one
  run under the huge-fixture test; RSS must plateau.)
- `abs_off` correctness after many compactions: byte-offset test
  with forced tiny chunk (§12) is the guard; buffer-index leakage
  into `byteoff` is the single most likely bug in this refactor.
- Parallel workers: no shared `S`, ring, or stream buffer; clone
  reset of `G72/G80` already ensures the last, verify the rest.
- Broken pipe during priming/first chunk: `G280` set, no further
  reads, exit 0 per existing precedence.

---

## 11. Implementation slices (each independently CI-green, `rg_diff` unchanged)

1. **Sink extraction**: `srch_init/feed_line/finish` + owned-copy
   ring + `abs_off` parameters; whole-buffer drivers only. No
   streaming yet. Gate: full suite + `rg_diff` 122/122, byte-identical
   output on context/JSON/byte-offset cases.
2. **`search_stream` core**: buffer cycle, carry, compaction/growth,
   EOF line; route stdin/`-` and sub-mmap-threshold regular files.
   Env test hooks. Gate: §12 boundary matrix at chunk sizes
   8/16/64/4096/262144.
3. **Priming + binary/`--binary` + encoding peek/fallback routing.**
4. **Early stop** (`-q/-l/-m`/broken pipe stop reading) +
   preprocessor/zip pipes through `search_stream` + child reaping.
5. **JSON delayed-begin** (may fold into slice 1 if the extraction
   makes it natural; listed separately because it changes emission
   timing).
6. **`read_all` hardening** (free-on-grow, checked alloc) — can land
   first, independently, as a bug fix.
7. **Bench + mmap policy decision** (§8.2) brought to the user with
   numbers; docs (ARCHITECTURE/PARITY/BENCH/README) updated in the
   same push as whichever policy is chosen — never before, so docs
   never claim streaming that the binary does not do.

Ordering rule: slice 1 before 2 (one semantics implementation),
6 anytime, 7 last. No slice merges with a red or skipped gate.

---

## 12. Tests

Self-test model (`src/st4_stream.prr`, extending `st3sc_`):
head/tail/compaction invariants over randomised chunk/line-length
schedules — dispatched bytes exactly-once and in order, `buf_base +
head` monotonic, carry equals the partial-line suffix.

`rg_diff`/case additions (all with `PIRBABA_RG_NO_MMAP=1` and forced
`PIRBABA_RG_CHUNK` ∈ {8, 16, 64} unless noted):

- Match spanning boundary at every start offset modulo chunk size;
  line lengths chunk−1/chunk/chunk+1/3·chunk; match in final
  unterminated line; empty file; only-newlines; CRLF split at
  boundary; bare-`\r` final line.
- `-B/-C` context where context and match fall in different chunks;
  context separator `--` across chunks; `-A` draining across chunks
  under `-m`.
- `--byte-offset`, `--column`, `-o`, `--vimgrep`, `--replace`,
  colour spans on lines after ≥ 100 compactions (abs_off guard).
- `--json` match/context/end across chunks; no-match file emits no
  events; `bytes_searched` equals file size on full read.
- `-c`, `--count-matches`, `-l`, `--files-without-match`, `-v`,
  `-w`, `-x`, `-i/-S`, `-F` spanning boundary.
- Binary: NUL at offset 8191 (skip), 8192 (search), in primed pipe
  with short reads; explicit binary file searched; `--binary`
  truncation at NUL in a later chunk.
- Early stop: `-q`/`-l`/`-m` against a FIFO whose writer blocks
  after N bytes — search must exit without consuming the rest;
  broken pipe via `| head -1` on a large generated file exits
  promptly with code 0.
- stdin slow-pipe latency: first match observable before writer
  closes (timeout-guarded).
- Huge line (10 MiB, no newline) and huge file (≥ 256 MiB generated
  fixture) at production chunk size: correct result, and peak RSS
  asserted below a stated ceiling (e.g. < 32 MiB for the huge-file
  normal-line case) via `/usr/bin/time -v` in the bench script —
  the bounded claim is tested, not asserted.
- Preprocessor (`--pre cat`, `--search-zip` on a `.gz` fixture)
  streaming + early stop reaps the child (no zombie, no hang).

---

## 13. Risks and open questions

1. **Speed regression without whole-file prefilter** (§5.4) and from
   per-line dispatch overhead. Mitigation: bench in slice 7 (and a
   smoke bench after slice 2); phase-2 region prefilter specified
   if needed. Streaming must not be declared done on correctness
   alone while the large-corpus ratio silently worsens.
2. **Pirbaba frame/locals limits (P8/P9 history)** in
   `srch_feed_line`/`search_stream`: state in `S`, small helpers,
   no deep nesting. If the assembler objects, that is a Pirbaba
   problem report with a minimal repro, per protocol — not a
   workaround that re-duplicates logic.
3. **`boraddo` failure semantics** (returns 0? aborts?) must be
   verified against the current Pirbaba before slice 2 relies on
   checking it; same for `env_get` behaviour when unset.
4. **mmap policy** (§8.2): user decision after bench. Until then,
   all external wording scopes the bounded claim to the streaming
   path.
5. **UTF-16 phase 2** and **bounded multiline** (§5.3 option 2):
   future slices, each needing its own parity analysis; neither
   blocks Step 4's core claim as scoped in §3.
6. **Parallel output capture** remains unbounded (§3.3). If Step 4
   wants a whole-program memory claim under `-j`, that needs the
   bounded ordered-emitter design as its own document.

---

## 14. Acceptance criteria for "Step 4 streaming is done"

- [ ] Slices 1–6 merged, CI green on the exact commits, `rg_diff`
      ≥ Step 3's 122/122 plus the §12 boundary cases.
- [ ] Peak RSS on the huge-file fixture measured and published
      (bench doc), consistent with the §3.1 formula.
- [ ] First-match latency on a slow pipe demonstrated by test.
- [ ] Early-stop tests prove reading stops (FIFO), not just scanning.
- [ ] Fallbacks (`-U`, UTF-16, mmap policy) listed in PARITY.md and
      `--help` exactly as implemented; no doc claims streaming for
      a path that still calls `read_all`.
- [ ] Speed ratios vs rg re-measured and published plainly,
      including any regression from dropping the whole-file
      prefilter, with the phase-2 decision recorded.
