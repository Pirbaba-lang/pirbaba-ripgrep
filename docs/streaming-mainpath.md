# Streaming in the `main.prr` path — design and limits (Step 8, Step 11 D)

Scope: the streaming code wired into `src/main.prr`
(`search_stream_fd` line modes, `search_stream_multi_fd` for
`-U -F`, `stream_dec_*` UTF-16/BOM decode layer,
`stream_plain_ok` gate, dispatch in `search_file`; re-grep
line numbers, concurrent seats move them). The wired
implementation is inline in `main.prr` and uses neither
`stream_reader.prr` nor `stream_search.prr`, so boundary logic
exists in more than one place. `scripts/verify_streaming.sh`
is the Step 8 gate (cases 1-22 plain/defects, 23-49 Step 8
depth); `scripts/verify_streaming_step11.sh` is the Step 11 D
gate (21 cases: `-o`, `--passthru`, `--stop-on-nonmatch`,
multi-pattern, UTF-16/BOM, `-U -F -o`, regex `-U` fallback
output). The Step 11 script is **not wired into CI yet** — the
coordinator must add it next to `verify_streaming.sh` in
`.github/workflows/ci.yml`. Until CI is green on the exact
commit, Step 11 D is written, not working.

## Routing: when a file streams, and when it does not

`search_file` decides per file, in this order:

| Case | Path | Memory |
|---|---|---|
| `--pre` / `--search-zip` match | `run_preprocessor` → `read_all` pipe drain → `search_buf` | O(output) |
| `fsize >= 16 MiB` (`16777216`, from `stat_full`) **and** `stream_plain_ok` | `search_stream_fd` | bounded, §Memory |
| `fsize >= 1 MiB`, not streamable | whole-file `mmap` → `search_buf` (fallback `read_all` if map fails) | O(file) virtual |
| smaller, or `stat_full` failed (`fsize = -1`) | `read_all` → `search_buf` | O(file) |
| stdin (no path or `-`, in `run_search`) | `read_all(g, 0)` → `search_buf` | O(input); nothing prints before EOF |

Streaming is a large-file optimisation, not the default read
path. The 16 MiB gate is a `stat` snapshot — a file that grows
past it after `stat` still mmaps/`read_all`s, and a streamed
file is read to real EOF regardless of `fsize` (the parameter
is otherwise unused inside the stream functions). Excluded
modes on a huge file fall back to whole-file `mmap`, so
"bounded memory" must never be claimed for them. Note the
`mmap` fallback does **not** transcode: a ≥16 MiB UTF-16 file
in a non-streamable mode (regex `-U`, `--null-data`,
`--max-bytes`) is searched raw, unlike the small-file
`read_all` path. That pre-existing divergence is not fixed
here.

Streamed modes: plain line search, context `-A/-B/-C`,
`--json` (including JSON context events), `--count-matches`,
`-o/--only-matching`, `--passthru`, `--stop-on-nonmatch`,
multi-pattern `-e`/`-f`, UTF-16/BOM decoding (explicit
`-E utf-16le/be`, auto BOM, UTF-8 BOM strip), and
`-U/--multiline` **only with `-F/--fixed-strings`** and a
non-empty pattern (including `-U -F -o`). Everything else
that rides the shared per-line machinery (regex/PCRE2,
`-i/-S/-F/-w/-x/-v`, `-c`, `-l`, `-L`, `-m`, `-q`, colour,
`--replace`, `--column`, `--byte-offset`, `--vimgrep`,
`--heading`, `--max-columns`, `--trim`, hyperlinks,
`--stats`) works by construction, subject to §Limits.

`stream_plain_ok(g)` rejects (falls back, never errors) only:
`--null-data` (G1104), `--max-bytes` (G1504 ≥ 0), and
multiline without `-F` or with an empty pattern (below).
`--json` takes precedence over `-U` exactly as in
`search_buf` dispatch, so `--json -U` streams as line-mode
JSON; in JSON mode `-o`/`--passthru`/`--stop-on-nonmatch`
are ignored, exactly as `search_buf_json` ignores them.
Multi-pattern needs no separate streaming engine:
`build_combined_pattern` has already joined `-e`/`-f`
patterns into one combined regex (escaping and clearing the
`-F` bit for `-F`) before any file is searched, so line-mode
streaming sees the same single pattern as the buffered path.
The corollary: multi-pattern `-U` is a combined *regex*
multiline and falls back with regex `-U`, even under `-F`.

### Why regex/PCRE2 multiline does not stream

A regex/PCRE2 multiline match span is unbounded (`[\s\S]*`,
dotall `.*`, lookaround, backreferences), and neither engine
has an incremental "could this match extend with more input"
signal (`rx_find_span_from` / `pcre2exec_match` answer only
for the buffer they are given). No bounded overlap window is
exact: for any window/overlap bound W, `a[\s\S]*b` with the
`b` more than W past the `a` either misses the match or
returns a shorter span than the whole-buffer path, and a
greedy match ending inside the window can still extend past
it when more input arrives. Searching a bounded window
would silently return different matches at window edges — a
correctness defect, not a limit. So regex and PCRE2 `-U` on
a ≥16 MiB file use whole-file `mmap` (O(file) virtual) and
produce identical output to the buffered path; only the
memory bound does not apply. (Buffered `search_buf_multi`
itself runs the builtin rx engine even under `-P`; streaming
fallback preserves whatever that does.) Fixed-string
`-U -F` is exact in a window: on no-hit the search position
advances only to `avail_end - patlen + 1`, retaining the
`patlen - 1` byte overlap a spanning match could start in,
and a hit is not printed until its final line's end is
known.

## Algorithm and invariant

Line modes: one heap buffer, initial cap 2 MiB, fill stride
≤1 MiB of output via `stream_dec_fill` (below). Loop: grow
(double) if `used + 1 MiB > cap`; fill; scan complete lines
with `memchr_find(…, 10)`, stripping one trailing CR per
line for matching/printing — except transcoded plain mode,
where CR is kept, mirroring `search_buf`'s `sb_crlf`/G1144
rule (JSON strips, as `search_buf_json` does; JSON `lines`
keeps the raw line including terminator); dispatch each line
immediately; compact the partial-line carry. At EOF an
unterminated carry is the final line (no extra empty line
after a trailing LF). Before-context lines are **copied**
into a ring of `ctx_b` slots
(ptr/cap/len/lineno/absolute-offset/rawlen), because
compaction invalidates buffer offsets; after-context is a
countdown. `-m` stops only after the capped match's
after-context has drained; `-q`/`-l` stop at the first
selected line. JSON `begin` is emitted lazily at the first
counted match (before-context events follow it), `end` at
EOF/stop; a no-match or `-q` file emits neither, matching
`search_buf_json`'s capture-and-suppress behaviour without
buffering the file's events. Absolute offsets go through
G1016 (buffer base; ring copies set it to the line's
absolute offset), shared by `print_line`, `print_only`, and
`json_event_line`; both stream functions reset G1016 to 0
on exit so buffered paths never inherit a base.

Step 11 D line-mode additions replicate `search_buf` order:
`-o` prints match spans via `print_only` for selected lines
(whole line under `-v`; ring/after-context lines still
`print_line`; suppress modes `-c`/`-l`/`-L`/`-q`/
`--count-matches` print nothing, as buffered).
`--passthru` zeroes local context (buffered rule) and prints
non-selected lines with `is_match=0` (so `-n` shows the `-`
separator); it does not print in suppress modes or JSON.
`--stop-on-nonmatch` stops after the first non-selected
line that follows at least one selected line, but only
after that line's passthru/after-context/ring handling —
the buffered order, so a passthru non-match line prints and
an after-context line prints before the stop, and a
before-context ring entry for it is discarded unflushed.

`-U -F`: same buffer discipline; state is `search_from`,
its line start/number, `printed_until`, and a pending hit
waiting for its last line's end. Compaction retains from
`max(line_start(search_from), min(printed_until,
search_from))`. Print/count semantics replicate
`search_buf_multi` exactly, including its divergences from
rg: `-c` counts touched lines, context/`-v`/`--passthru`/
`--stop-on-nonmatch` are ignored in multiline mode, and a
pattern ending in `\n` also prints the following line.
`-o` prints one segment per match line touched (first
segment column = match offset in its line, later segments
column 0, byte-offset = segment start; a trailing empty
segment prints when the match ends just after a LF;
`--replace` prints one replaced span), mirroring
`search_buf_multi`. Fixing the rg divergences belongs to
the multiline semantics work, not to streaming; big and
small files agree.

Decode layer (`stream_dec_init/fill/free`, state in G slots
1704 mode / 1712 scratch / 1720 carry len / 1728 pending
high surrogate / 1736 transcoded): the first fill gathers
≥3 bytes (short-read safe) and decides mode in
`maybe_transcode` order — UTF-16 BOM (either endian) wins
over any label, then UTF-8 BOM strip, then explicit
`-E utf-16le/be`; `-E none` is raw from the start, auto/
utf-8 with no BOM is raw. Raw fills read ≤1 MiB directly
into the line buffer. UTF-16 fills read ≤698,000 raw bytes
into a 1 MiB scratch and decode complete units to UTF-8
(3/2 worst-case expansion stays ≤1 MiB of output, preserving
the caller's `used + 1 MiB ≤ cap` invariant); an odd trailing
byte carries in scratch and a high surrogate carries in
G1728 across fills, so pairs split at any boundary join
exactly. Lone surrogates and a truncated final unit become
U+FFFD (both together: two U+FFFD), as `transcode_utf16`
does. All offsets, line numbers, JSON `bytes_searched`, and
`--stats` bytes are in decoded UTF-8 coordinates, matching
the buffered transcoded buffer. The transcoded flag is
per-file (reset by `stream_dec_init`); the buffered path's
G1144 flag leaks across files — streaming deliberately does
not reproduce that leak into later files.

Output goes through the shared buffered stdout, so
single-threaded matches print before EOF; in parallel mode
each worker streams its own files but captures all output
for the sorted merge — input is bounded, captured output is
not. Decode state is per-worker (G slots < 2048, cloned)
and re-initialised per file.

## Memory

```
line modes:  O(1 MiB chunk + longest line
               + ctx_b * retained before-context line bytes
               + 1 MiB decode scratch unless -E none)
-U -F:       O(1 MiB chunk + longest touched line + pattern
               + 1 MiB decode scratch unless -E none)
per worker; buffer cap is the next power of two above need,
floor 2 MiB.
```

Not constant: a single 500 MB line needs a ≥512 MiB buffer
(inherent to line semantics; rg shares this), and
`-B 100000` retains that many lines by definition — the
bound is in terms of what the user asked to see. Buffers
are allocated and freed per streamed file. There is no
whole-file literal prefilter on this path — every line goes
through `line_match`, where `search_buf` can skip the file
on a `lit_search_tbl` miss; speed vs the mmap path is
unmeasured here, do not claim parity without a bench run.
Ring slot buffers are reused across evictions (capacity
grows to the longest retained line), so steady-state
context streaming does not allocate per line; eviction
shifts slot structs, O(ctx_b) per non-selected line, same
shape as `search_buf`'s ring. `--passthru` output is
O(file) by definition (captured output in parallel mode
likewise); input stays chunk-bounded.

## Limits

1. **Early-exit stats are prefix stats.** `-q`, `-l`, `-m`
   (after after-context), and `--stop-on-nonmatch` stop
   reading; `--stats` bytes-searched and the JSON
   `end`/`summary` `bytes_searched` then report bytes
   actually read (decoded bytes when transcoding, at fill
   granularity — up to ~1 MiB read ahead of the stopping
   line), and matched/matches counts stop at the stopping
   line. The buffered paths scan the whole file in some of
   these modes, so totals can differ by file size alone.
   Output lines and exit codes do not differ.
2. **Binary policy is first-chunk only.** Non-explicit,
   non-`--text` files are sniffed once, on the first fill's
   output (decoded output when transcoding), via
   `bin_is_binary` (NUL in first 8,192 bytes) and skipped
   with no stats update — a NUL later is searched and
   printed raw, and the binary-notice path of `search_buf`
   never runs. Explicit files are never sniffed. `--binary`
   (G520) is ignored here.
3. **Read errors** set G40, print `path: read error`
   (unless `--no-messages`), and finish with the counts so
   far (JSON `end` is still emitted if `begin` was; a
   pending surrogate/odd byte is not flushed). There is no
   honest CI trigger for a mid-stream read error;
   `verify_streaming.sh` documents this instead of faking
   a case. Allocation failure from `boraddo` is unchecked,
   as elsewhere in `main.prr`.
4. **Inherited semantics.** Where `search_buf` /
   `search_buf_json` / `search_buf_multi` diverge from rg
   (multiline `-c`/context/`-v`/`--passthru`/
   `--stop-on-nonmatch` above, JSON ignoring
   `-o`/`--passthru`/`--stop-on-nonmatch`, JSON
   elapsed/bytes fields, transcoded CR kept), streaming
   replicates the buffered path so behaviour does not
   change at 16 MiB. Deliberate exceptions: limit 1, and
   the per-file transcoded flag (no G1144 leak).
5. **Carry compaction** copies the retained tail once per
   chunk; negligible for short lines, O(carry) per 1 MiB
   read for multi-MiB lines on top of doubling copies.
6. **Non-streamable modes on UTF-16** (regex/PCRE2 `-U`,
   `--null-data`, `--max-bytes`) fall back to raw `mmap`
   without transcoding (see Routing) — output can differ
   from the small-file path, not just memory.

## Verification state

`scripts/verify_streaming.sh`: boundary needles vs
`grep -n`; Step 7 defect cases (absolute `-b`, `-q`/`-l`/`-m`
early exit, `--stats`); Step 8 cases 23-49 — context vs
grep byte-for-byte, context `-b` absolute offsets, `-m`
after-context drain, heading reset across two streamed
files, JSON event/offset/stats asserts (awk/grep structural;
always run), `--count-matches` arithmetic, and `-U -F` spans
across the chunk boundary and into an unterminated final line,
plus regex `-U` fallback output. `scripts/verify_streaming_step11.sh` (21 cases, CI gate): `-o` vs grep incl. `-n -b` absolute and `-B1`
context, `--passthru` byte-exact over 270,000 lines,
`--passthru --stop-on-nonmatch`, `--stop-on-nonmatch` with
prefix-stats bound, multi-pattern `-e`/`-f`/`-F -c` vs grep,
`-U -F -o` segments with absolute offsets, `-U -F
--passthru` ignored, UTF-16LE explicit/auto-BOM/BOM-over-
label, UTF-16BE explicit, decoded `-o` offsets, transcoded
CR kept, UTF-8 BOM strip, regex `-U` fallback output.
Not covered: peak-RSS measurement against the §Memory
formula, speed vs mmap, binary-after-8 KiB, surrogate pair
split exactly at a fill boundary (carry logic is by
construction; no fixture places one there), read error
mid-file, parallel-mode streaming output.
Claims should stay at "plain/context/JSON/count-matches/
`-o`/`--passthru`/`--stop-on-nonmatch`/multi-pattern/
UTF-16-BOM decode and `-U -F` (incl. `-o`) stream ≥16 MiB,
bounded as §Memory; regex/PCRE2 multiline, `--null-data`,
and `--max-bytes` do not" — nothing wider, and Step 11 D
only once its gate is CI-green.

## Step 12 update (CI green 51026813256, commit 1777d19)
Bounded `-U` regex/PCRE2 now streams exact for files
>=16MiB: setup computes a max match length bound B
(`rx_max_match_len` DFS over the compiled program, op25
cost 4, cycle = unbounded; PCRE2 bound is 4x the rx bound
of the pre-`-w`-wrap pattern, `\p`/`[:` in the pattern or
an rx-compile failure means unbounded) stored in G1744.
`stream_plain_ok` admits `-U` non-JSON when `-F` has a
non-empty pattern or 0 <= B <= 1048576 (still rejecting
`--null-data`/`--max-bytes`). The window search only
accepts matches starting at or before
horizon = avail_end - B - 4 pre-EOF (span plus neighbour
bytes are inside the window, PCRE2 NOTEOL pre-EOF), then
advances `search_from` to horizon+1 and refills; compaction
retains from line start with one context byte. Unbounded,
lookaround and backreference patterns fall back to mmap
with identical output (stats bytes searched shows the
difference under `-q`). `-U -F -w`/`-x` validate at pending
resolution, reject advancing by one. Gate:
scripts/verify_step12.sh streaming cases.
