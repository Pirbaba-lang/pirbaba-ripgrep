# Speed Step 8 slice 2 — main-path overhead (B4+B5+B6 + litfast wiring)

Scope: `src/main.prr` only (scan/search/read/walk hot functions)
plus `byabohar literal_fast;` import. `memchr_scan.prr` /
`literal_fast.prr` themselves untouched (Step 7 already unrolled
them). Glob/flags/trim/types/streaming/library areas untouched;
`search_buf_json`/`search_buf_multi`/`search_stream_fd` loops
untouched. No local build/test/bench; CI bench is the judge.
**No speed claim** — theory + correctness argument only.
Baseline (Step 7): 6.00× small / 25.65× large / 28.12× regex /
7.60× no-match slower than `rg`. Audit source:
`docs/speed-mainpath.md` (B4+B5+B6 mechanical first).

## Changes

1. **`g_get`/`g_set` division-free** (`poro64(g + off, 0)`).
   Every call-site offset is a multiple of 8 (grep-verified;
   variable offsets are `k * 8`), so `off / 8` was a division
   per state access — dozens per line/file. Same for
   **`flag_ache`**: `(flags & bit) != 0` instead of
   `flags / bit % 2` (all bits are powers of two).
2. **`lit_find` wrapper wires `litfast_find`** for icase==0 in
   `line_match` (fixed-string + regex prefilter),
   `find_span_line`, and the `search_buf` whole-file prefilter.
   nlen≤8 (bench needle "needle", regex prefilter literals):
   SWAR last-byte memchr instead of BMH positions each paying a
   `lit_match_at` call + per-byte fold calls; nlen>8:
   last-byte-first BMH instead of compare-from-byte-0.
   icase keeps `lit_search_tbl`: `lit_fold` (128..158) and
   `litfast_fold` (192..222) differ on high bytes, so wiring
   icase would change semantics. Result contract identical
   (first index / -1 / 0 for empty pattern).
3. **`search_buf` loop invariants hoisted** to locals
   (flags, max-count, count-matches, files-without-match,
   stats, quiet, passthru, stop-on-nonmatch, CRLF mode).
   Setters exist only in arg-parse/setup (grep-verified);
   broken-pipe (280) still re-read per line. Same hoist in
   `line_match` (flags/pat) and `collect_dir`
   (hidden/no-ignore/follow/max-filesize/one-file-system).
4. **Per-file allocs removed**: context ring allocated only
   when `ctx_b > 0` (was 4096 alloc+free per file, freed twice
   more when ctx set); `search_file` opens the `paths_push`
   copy directly (it is NUL-terminated at `len`) instead of
   `dup_bytes` alloc+copy+free per file; one `stat` serves both
   `--max-filesize` and the mmap/stream size decision (was two
   stats + two info allocs when max-filesize set; preprocessor
   path still stats only when max-filesize set, as before).
5. **`bin_probe`**: binary detection via SWAR `memchr_find`
   over `min(len, 8192)` — exactly `bin_is_binary`'s contract,
   replacing its scalar byte loop at the three main-path call
   sites (`search_buf`, mmap + read paths in `search_file`).
   `binary.prr` and the streaming call site untouched.
6. **`read_all`**: buf/cap in locals; read size = free capacity
   (was fixed 256 KiB: a 900 KiB file took 4 reads, now 1);
   grow copies via `copy_bytes` and frees the old buffer (was
   inline copy + leak). G72/G80 updated on every change, as
   callers read them after return.
7. **Output**: `out_char` appends directly to the out buffer
   when it exists and has room (was `boraddo`+`mukto` per
   char, incl. every line-number digit); capture/full/empty
   cases fall through to the old `out_write` path unchanged.
   `out_write` copy hoisted to one `copy_bytes` call (was
   per-word `g_get`×2 in the loop); `copy_bytes` itself gained
   a 32-byte unrolled loop. `paths_push`/`ign_push` path copies
   byte-loop → `copy_bytes`.
8. **Walk**: `load_ignores` `.git` probe opens the joined path
   directly (`path_join` NUL-terminates) instead of
   `path_exists2`'s dup alloc+copy per directory.

## Expected bench direction (unverified)

- small (many small files/lines): per-file/per-line fixed costs
  are the plausible dominator (audit B4+B5) — items 1,3,4,6,8
  all cut there. Expect the clearest movement here.
- large / no-match: whole-file + per-line literal scan moves
  from call-heavy BMH to SWAR (item 2) and binary probe to SWAR
  (5); scan width still 8-byte SWAR vs rg SIMD — improvement,
  not parity. See `docs/step8-simd-ask.md`.
- regex: prefilter literal scan cheaper (2) + per-line overhead
  (1,3); `rx_search` VM itself untouched (audit B3 is a later
  slice), so expect the smallest movement.

## Not done (deliberately)

- B1 candidate-line iteration (find literal hits, verify only
  those lines): biggest asymptotic lever, but context/count/
  stats/-o/lineno interaction makes it its own gated slice.
- B3 regex VM single-pass span; B7 parallel chunking; B8
  JSON/multi/stream gates (other slices' areas).
- icase literal fast path (fold-semantics mismatch, above).

## Risks / CI watchpoints

- `byabohar literal_fast;` new import in main — module
  resolution in CI build is the first check.
- `g_get` offset-multiple-of-8 invariant: a future call site
  with a non-multiple offset would read unaligned instead of
  truncating. Comment in code states the invariant.
- `search_file` open relies on `paths_push` NUL termination;
  both callers pass path-table entries (grep-verified). A
  future direct caller with a non-terminated slice would break.
- `read_all` freeing old G72: safe only because no caller
  holds the old pointer across the call (callers re-read G72).
