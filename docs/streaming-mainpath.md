# Streaming in the `main.prr` path — design and limits (Step 8)

Scope: the streaming code wired into `src/main.prr`
(`search_stream_fd` line modes, `search_stream_multi_fd` for
`-U -F`, `stream_plain_ok` gate, dispatch in `search_file`;
re-grep line numbers, concurrent seats move them). The wired
implementation is inline in `main.prr` and uses neither
`stream_reader.prr` nor `stream_search.prr`, so boundary logic
exists in more than one place. `scripts/verify_streaming.sh`
is the gate (cases 1-22 plain/defects, 23-49 Step 8 depth).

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
"bounded memory" must never be claimed for them.

Streamed modes (Step 8): plain line search, context
`-A/-B/-C`, `--json` (including JSON context events),
`--count-matches`, and `-U/--multiline` **only with
`-F/--fixed-strings`** and a non-empty pattern. Everything
else that rides the shared per-line machinery
(regex/PCRE2, `-i/-S/-F/-w/-x/-v`, `-c`, `-l`, `-L`, `-m`,
`-q`, colour, `--replace`, `--column`, `--byte-offset`,
`--vimgrep`, `--heading`, `--max-columns`, `--trim`,
hyperlinks, `--stats`) works by construction, subject to
§Limits.

`stream_plain_ok(g)` rejects (falls back, never errors):
`--passthru` (G840), `--stop-on-nonmatch` (G848), `-o`
(flag 256), explicit UTF-16 `-E` (G576 ≥ 2), multi-pattern
`-e/-f` (G440 > 0), and multiline without `-F` or with an
empty pattern (below). `--json` takes precedence over `-U`
exactly as in `search_buf` dispatch, so `--json -U` streams
as line-mode JSON.

### Why regex multiline does not stream

A regex/PCRE2 multiline match span is unbounded (`[\s\S]*`,
dotall `.*`, lookaround), and the regex engine has no
incremental "could this match extend with more input"
signal. Searching a bounded window would silently return
shorter/different matches than the whole-buffer path at
window edges — a correctness defect, not a limit. So regex
and PCRE2 `-U` on a ≥16 MiB file use whole-file `mmap`
(O(file) virtual) and produce identical output; only the
memory bound does not apply. Fixed-string `-U -F` is exact
in a window: on no-hit the search position advances only to
`avail_end - patlen + 1`, retaining the `patlen - 1` byte
overlap a spanning match could start in, and a hit is not
printed until its final line's end is known.

## Algorithm and invariant

Line modes: one heap buffer, initial cap 2 MiB, `read(2)`
stride 1 MiB. Loop: grow (double) if `used + 1 MiB > cap`;
read; scan complete lines with `memchr_find(…, 10)`,
stripping one trailing CR per line for matching/printing
(JSON `lines` keeps the raw line including terminator, as
`search_buf_json` does); dispatch each line immediately;
compact the partial-line carry. At EOF an unterminated carry
is the final line (no extra empty line after a trailing LF).
Before-context lines are **copied** into a ring of
`ctx_b` slots (ptr/cap/len/lineno/absolute-offset/rawlen),
because compaction invalidates buffer offsets; after-context
is a countdown. `-m` stops only after the capped match's
after-context has drained; `-q`/`-l` stop at the first
selected line. JSON `begin` is emitted lazily at the first
counted match (before-context events follow it), `end` at
EOF/stop; a no-match or `-q` file emits neither, matching
`search_buf_json`'s capture-and-suppress behaviour without
buffering the file's events. Absolute offsets go through
G1016 (buffer base; ring copies set it to the line's
absolute offset), shared by `print_line` and
`json_event_line`; both stream functions reset G1016 to 0
on exit so buffered paths never inherit a base.

`-U -F`: same buffer discipline; state is `search_from`,
its line start/number, `printed_until`, and a pending hit
waiting for its last line's end. Compaction retains from
`max(line_start(search_from), min(printed_until,
search_from))`. Print/count semantics replicate
`search_buf_multi` exactly, including its divergences from
rg: `-c` counts touched lines, context and `-v` are ignored
in multiline mode, and a pattern ending in `\n` also prints
the following line. Fixing those belongs to the multiline
semantics work, not to streaming; big and small files agree.

Output goes through the shared 64 KiB buffered stdout, so
single-threaded matches print before EOF; in parallel mode
each worker streams its own files but captures all output
for the sorted merge — input is bounded, captured output is
not.

## Memory

```
line modes:  O(1 MiB chunk + longest line
               + ctx_b * retained before-context line bytes)
-U -F:       O(1 MiB chunk + longest touched line + pattern)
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
shape as `search_buf`'s ring.

## Limits

1. **Early-exit stats are prefix stats.** `-q`, `-l`, and
   `-m` (after after-context) stop reading; `--stats`
   bytes-searched and the JSON `end`/`summary`
   `bytes_searched` then report bytes actually read, and
   `-q` matched/matches counts stop at the first selected
   line. The buffered paths scan the whole file in some of
   these modes, so totals can differ by file size alone.
   Output lines and exit codes do not differ.
2. **Binary/encoding policy is first-chunk only.**
   Non-explicit, non-`--text` files are sniffed once, on
   the first read, via `bin_is_binary` (NUL in first 8,192
   bytes) and skipped with no stats update — a NUL later is
   searched and printed raw, and the binary-notice path of
   `search_buf` never runs. Explicit files are never
   sniffed. `--binary` (G520) is ignored here. Auto BOM
   transcoding is bypassed: only explicit UTF-16 is
   rejected, so a ≥16 MiB UTF-16LE file with BOM and no
   `-E` streams raw instead of transcoding.
3. **Read errors** set G40, print `path: read error`
   (unless `--no-messages`), and finish with the counts so
   far (JSON `end` is still emitted if `begin` was). There
   is no honest CI trigger for a mid-stream read error;
   `verify_streaming.sh` documents this instead of faking
   a case. Allocation failure from `boraddo` is unchecked,
   as elsewhere in `main.prr`.
4. **Inherited semantics.** Where `search_buf` /
   `search_buf_json` / `search_buf_multi` diverge from rg
   (multiline `-c`/context/`-v` above, JSON elapsed/bytes
   fields, CR stripping), streaming replicates the buffered
   path so behaviour does not change at 16 MiB. The one
   deliberate exception is limit 1.
5. **Carry compaction** copies the retained tail once per
   chunk; negligible for short lines, O(carry) per 1 MiB
   read for multi-MiB lines on top of doubling copies.

## Verification state

`scripts/verify_streaming.sh`: boundary needles vs
`grep -n`; Step 7 defect cases (absolute `-b`, `-q`/`-l`/`-m`
early exit, `--stats`); Step 8 cases 23-49 — context vs
grep byte-for-byte, context `-b` absolute offsets, `-m`
after-context drain, heading reset across two streamed
files, JSON event/offset/stats asserts (python3; skipped
with a message if absent), `--count-matches` arithmetic,
and `-U -F` spans across the chunk boundary and into an
unterminated final line, plus regex `-U` fallback output.
Not covered: peak-RSS measurement against the §Memory
formula, speed vs mmap, binary-after-8 KiB, UTF-16 BOM,
read error mid-file, parallel-mode streaming output.
Claims should stay at "plain/context/JSON/count-matches
and `-U -F` stream ≥16 MiB, bounded as §Memory; regex
multiline and `-o`/`--passthru`/`--stop-on-nonmatch` do
not" — nothing wider.
