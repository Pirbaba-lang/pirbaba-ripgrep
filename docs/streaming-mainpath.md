# Streaming in the `main.prr` path — design and limits (Step 6)

Scope: the streaming code actually wired into `src/main.prr`
(`search_stream_fd` L4148, `stream_plain_ok` L4289, dispatch in
`search_file` L4301; line numbers at 4,870-line `main.prr`,
2026-12-20 — re-grep, concurrent seats move them). This supersedes
the "design only — not wired" status in `docs/wired/streaming.md`
for this path only: the wired implementation is inline in
`main.prr` and uses neither `stream_reader.prr` nor
`stream_search.prr` (the latter is still imported selftest-only),
so the boundary logic now exists in three places. No behaviour
below was re-run for this note; it is read from source, plus
`scripts/verify_streaming.sh` as the existing gate.

## Routing: when a file streams, and when it does not

`search_file` decides per file, in this order:

| Case | Path | Memory |
|---|---|---|
| `--pre` / `--search-zip` match | `run_preprocessor` → `read_all` pipe drain → `search_buf` | O(output) |
| `fsize >= 16 MiB` (`16777216`, from `stat_full`) **and** `stream_plain_ok` | `search_stream_fd` | O(longest line + 1 MiB), §Memory |
| `fsize >= 1 MiB`, not streamable | whole-file `mmap` → `search_buf` (fallback `read_all` if map fails) | O(file) virtual |
| smaller, or `stat_full` failed (`fsize = -1`) | `read_all` → `search_buf` | O(file) |
| stdin (no path or `-`, in `run_search`) | `read_all(g, 0)` → `search_buf` | O(input); nothing prints before EOF |

Consequences: streaming is a large-file optimisation, not the
default read path. The 16 MiB gate is a `stat` snapshot — a file
that grows past it after `stat` still mmaps/`read_all`s, and a
streamed file is read to real EOF regardless of `fsize` (the
parameter is otherwise unused inside `search_stream_fd`).
Excluded modes on a huge file fall back to whole-file `mmap`,
so "bounded memory" must never be claimed for them.

`stream_plain_ok(g)` rejects (falls back, never errors):
`--json` (G352), `-U/--multiline` (G400), context `-A/-B/-C`
(G104/G112 — the ring stores offsets into a permanent buffer),
`-o` (flag 256), `--count-matches` (G376),
`--files-without-match` (G384), explicit UTF-16 `-E` (G576 ≥ 2),
and multi-pattern `-e/-f` (G440 > 0). Everything else rides the
shared per-line machinery (`line_match` + `print_line`), so
regex/PCRE2, `-i/-S/-F/-w/-x/-v`, `-c`, `-l`, `-m`, colour,
`--replace`, `--column`, `--vimgrep`, `--heading`,
`--max-columns`, `--trim`, hyperlinks work by construction —
subject to the limits below, which are exactly the places where
"by construction" fails because `search_buf` state was assumed.

## Algorithm and invariant

One heap buffer, initial cap 2 MiB, `read(2)` stride 1 MiB
(`systemcall(0, …)` raw, no std wrapper). Loop: grow (double,
`copy_bytes`, free old) if `used + 1 MiB > cap`; read into
`buf + used`; scan complete lines with `memchr_find(…, 10)`,
stripping one trailing CR per line; dispatch each line
immediately (match, invert flip, `-m` cap, print unless `-c/-l`);
compact the partial-line carry to `buf[0..]` byte-by-byte;
repeat. At EOF a non-empty carry is the final unterminated line
(CR stripped); a trailing LF creates no extra line. Line
terminator is LF only. Output goes through the shared 64 KiB
buffered stdout, so single-threaded matches print before EOF;
in parallel mode each worker streams its own files but captures
all output for the sorted merge — input is bounded, captured
output is not.

## Memory

```
peak ≈ next_pow2(longest_line + 1 MiB),  floor 2 MiB, per worker
```

Not constant: a single 500 MB line needs a ≥512 MiB buffer
(inherent to line semantics; rg shares this). The buffer is
allocated and freed per streamed file (no cross-file retention,
unlike `G72/G80`), and there is no whole-file literal prefilter
on this path — every line goes through `line_match`, where
`search_buf` can skip the file on a `lit_search_tbl` miss.
Whether that costs speed vs the mmap path is unmeasured here;
do not claim parity without a bench run.

## Limits and known defects (read from source, unfixed)

1. **`-b/--byte-offset` (and `--vimgrep` offsets) are wrong past
   the first chunk.** `print_line` passes its `pos` argument to
   `print_prefix2` as the byte offset; streaming passes the
   offset inside the compacted chunk buffer, not the absolute
   file offset. No absolute-offset state is kept. `--column` is
   line-relative and unaffected. Fix shape: track
   `carry_start_offset` and pass `carry_start + pos` — needs a
   `print_line` signature change shared with `search_buf`.
2. **`-q/--quiet` is not honoured inside the stream.** G624 is
   never checked: matching lines print (unless `-c/-l`) and the
   whole file is scanned; only the caller stops between files.
   `search_buf` returns on first match. Same early-exit gap,
   milder: `-m` caps counting/printing but still reads and scans
   to EOF, and `-l` scans to EOF before printing the path
   (necessary for `-c`, not for `-l/-m/-q`). Broken pipe (G280)
   is the one early exit that does stop reading, checked per line.
3. **`--heading` state is not reset per streamed file.**
   `search_buf` clears G880 on entry; `search_stream_fd` does
   not, so after the first headed file, later streamed files
   print no heading (and a streamed file after a buffered one
   inherits its state).
4. **`--stats` undercounts.** Files/bytes/matched-lines
   (G712/G720/G728) are updated, but matches (G736) never is —
   `search_buf` adds `count_occurrences` when G504 is set.
   Binary-skipped streamed files count nothing at all (early
   `return 0` before the stats update), and bytes-searched is
   bytes actually read, so a broken-pipe stop reports a partial
   total.
5. **Read errors are silent truncation.** `r <= 0` is EOF:
   EINTR (`-4`, retried by `read_all`), EIO, etc. all end the
   search with no diagnostic, no G40, exit code as if the file
   simply ended, partial output already printed. Allocation
   failure from `boraddo` is likewise unchecked.
6. **Binary/encoding policy is first-chunk only, with holes.**
   Non-explicit, non-`--text` files are sniffed once, on the
   first read, via `bin_is_binary` (NUL in first 8,192 bytes) —
   a NUL later is searched and printed raw. Explicit files are
   never sniffed. `--binary` (G520, search-to-first-NUL on the
   buffered path) is ignored here. Auto BOM transcoding is also
   bypassed: `stream_plain_ok` rejects only explicit UTF-16
   (G576 ≥ 2), so a ≥16 MiB UTF-16LE file with BOM and no `-E`
   streams raw instead of transcoding as `maybe_transcode`
   would on every other path.
7. **Carry compaction is byte-at-a-time** (`byte_put` loop) once
   per chunk; negligible for short lines, but a file of
   multi-MiB lines pays O(carry) copying per 1 MiB read on top
   of the doubling copies. No measurement exists yet.

## Verification state

`scripts/verify_streaming.sh` is the gate: one 17,825,809-byte
fixture, needle straddling 64 KiB/1 MiB/2 MiB/…/16 MiB boundaries
and in an unterminated final line, byte-compared against
`grep -n`. It covers boundary correctness only. Not covered by
any streaming-specific case found: `-q/-l/-m` early exit,
`--byte-offset`, `--heading` across two large files, `--stats`,
binary-after-8 KiB, UTF-16 BOM, read error mid-file, peak-RSS
measurement against the formula above, and speed vs the mmap
path. Until those exist, claims for this path should stay at
"plain modes, ≥16 MiB, bounded by longest line" — nothing wider.
