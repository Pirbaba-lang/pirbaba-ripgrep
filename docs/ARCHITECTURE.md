# pirbaba-ripgrep — Architecture

Step 1 is a ripgrep clone written in Pirbaba Banglish (`.prr`): literal and
regular-expression search over files, stdin, and recursively walked directory
trees, with ripgrep-compatible exit codes (`0` = match, `1` = no match,
`2` = error). It is a single native Linux x86-64 program; there is no runtime
dependency beyond Pirbaba's own `std` and raw syscalls where `std` has no
equivalent (directory reading, unbuffered output).

This document describes how the pieces fit together and, just as importantly,
the constraints that shaped them. Two of those constraints are Pirbaba
compiler bugs found while dogfooding (P8 and P9, see the last section); the
architecture is deliberately built so that neither can bite silently.

## Design principles

1. **Bytes, not text.** Patterns, paths, and file contents are raw byte
   buffers addressed as `(address: songkhya, length: songkhya)` pairs.
   Nothing assumes NUL termination except at syscall boundaries, where a
   NUL-terminated copy is made explicitly. UTF-8 passes through byte-wise;
   case folding and character classes are ASCII-only in Step 1.
2. **No mutable globals.** Pirbaba code here keeps no global mutable state.
   Every piece of shared state lives in a caller-allocated *state buffer*
   whose address (`songkhya`) is passed explicitly to every function that
   needs it. See "State buffers" below.
3. **Small functions, unique prefixes.** Each file owns a unique
   function-name prefix (`walk_`, `lit_`, `glob_`, …) so modules can be
   concatenated into one translation unit without collisions. Functions
   stay small — well under ~40 locals, at most 6 arguments — for P9 safety.
4. **No backtracking in the regex engine.** Regex search is a Thompson NFA
   simulation (Pike VM style, boolean result), so match time is
   `O(line_length × program_size)` and pathological patterns such as
   `(a+)+$` cannot blow up.
5. **Literal search is Boyer-Moore-Horspool**, not a naive scan, whenever
   the pattern is a fixed string (`-F`, or a regex that is purely literal).
6. **CI is the judge.** Nothing in this design is claimed working from a
   local build; the GitHub Actions workflow compiles the program and runs
   the `tests/cases/*.sh` parity cases against `tests/corpus/`.

## Data flow

```
argv ──► args/options ──► pattern ──► compile once ──► BMH table  (literal)
   (jukti_gona/jukti)        │                      └► NFA program (regex)
                             ▼
              paths ──► file / stdin / directory walk (getdents64)
                             │   hidden entries skipped, ignore rules applied
                             ▼
                       read file bytes ──► binary? (NUL in first 8192)
                             ▼
                       split into lines ──► match each line
                             ▼
              output: [path:] [line-number:] line   /   count   /   filename
                             ▼
              exit status: 0 match · 1 no match · 2 error
```

The pattern is compiled exactly once, before any file is touched, so a bad
pattern fails fast with exit code 2. Files are then processed one at a time;
per-file state (match count, binary flag, line number) is reset per file,
while the compiled pattern and options live for the whole run.

## Module map (`src/*.prr`)

### Core modules

| File | Prefix | Responsibility |
| --- | --- | --- |
| `src/walk.prr` | `walk_` | Directory iterator over raw `getdents64`. One entry at a time; see below. |
| `src/literal.prr` | `lit_` | Boyer-Moore-Horspool literal search (`lit_search`), ASCII case-insensitive option, naive fallback if the skip table cannot be allocated. |
| `src/line.prr` | `line_` | Line iteration over a byte buffer: `line_len_at`, `line_next_pos`. Lines end at `\n`; one trailing `\r` is stripped so CRLF and LF files report the same line. A final line without `\n` still counts. |
| `src/binary.prr` | `bin_` | Binary detection, ripgrep heuristic: a NUL byte within the first `min(len, 8192)` bytes makes the file binary. |
| `src/case.prr` | `case_` | ASCII helpers: `case_fold`, `case_eq`, `case_is_upper/digit/word/space`. Bytes ≥ 128 are never upper/digit/word. |
| `src/path.prr` | `path_` | Path byte helpers: `path_join` (no double slash, NUL-terminates for `open(2)`), `path_is_hidden`, `path_basename_off`, `path_has_ext`. |
| `src/glob.prr` | `glob_` | Glob matching for `-g`-style filters: `*` and `?` stay inside one path segment, `**` crosses `/`, `[...]` classes with ranges and negation, `\x` escapes. |
| `src/ignore.prr` | `ign_`, `ignore_match` | Gitignore-subset matching: trailing `/` = directory-only, slashless patterns match a basename at any depth, leading/middle `/` anchors, whole-segment `**` crosses directories, matching a parent directory ignores everything under it. Negation (`!`) ordering and character classes are the caller's / a later step's concern. |
| `src/iobuf.prr` | `out_`, `err_` | Unbuffered output via raw `write(2)` syscall: `out_write`, `err_write`, `out_ch`, `out_i64`, `out_str`. Partial writes are looped to completion; `EINTR` (`-4`) is retried. Return value is bytes written or a negative errno. |

The integration layer (argument parsing, the regex compiler/simulator, the
per-file search driver, and `main`) sits on top of these modules and owns
the top-level state buffer described below. It is the only layer allowed to
know about all the others; core modules never call "up" into it, and core
modules are written to be usable standalone (e.g. `ignore.prr` deliberately
does not call `glob_match`, so each can be tested in isolation).

### Self-test modules (`src/st_*.prr`)

The `st_*.prr` files are standalone probes/self-tests, each with its own
numbered prefix (`st5_`, `st8_`, `st11_`, …) and a `st_<name>()` entry
returning a pass/fail count. They exist to prove a Pirbaba idiom works —
arena allocation (`st_arena`), bit operations without bitwise operators
(`st_bitops`), a BMH probe (`st_bmh_probe`), class bitmaps
(`st_class_bitmap`), queues/stacks/ring buffers, sorting, hashing
(`st_fnv_hash`, `st_crc32`), UTF-8 length, path splitting, and so on —
before that idiom is trusted inside the search path. They are not part of
the shipped program's call graph; they are executable documentation of the
building blocks, and a failing self-test in CI localises a compiler or
idiom problem far better than a failing end-to-end case.

## State buffers: living without mutable globals

Pirbaba has no mutable globals in this codebase's usage, and the program
needs plenty of shared mutable state (options, compiled pattern, counters,
walk position, NFA thread sets). The solution used everywhere is the
**state buffer**:

- The owner allocates a fixed-size block with `boraddo(bytes)` and keeps
  its address in a `songkhya`.
- Fields live at documented byte offsets inside the block. Word-sized
  fields are 8 bytes (`songkhya`); byte regions (names, tables, buffers)
  occupy their own offset ranges.
- The address is passed explicitly as the first argument (`st`) to every
  function that reads or writes the state. There is no hidden state: if a
  function mutates something, the buffer it mutates is in its signature.
- The owner frees the block with `mukto(ptr)` when done. Sub-buffers with
  independent lifetimes (the BMH skip table, a file's contents) are
  allocated and freed by their own owner, not carved out of a parent
  buffer, so lifetimes stay obvious.

Field access goes through tiny per-module helpers. Note the addressing
convention: `poro64`/`lekho64` take a *word index* as their second
argument, so a field at byte offset `off` is read as `poro64(st + off, 0)`
to keep the documented byte layout exact:

```pirbaba
kaj walk_pao(st: songkhya, off: songkhya) -> songkhya {
  onirapod { ferot poro64(st + off, 0); }
}
kaj walk_rakho(st: songkhya, off: songkhya, val: songkhya) -> songkhya {
  onirapod { lekho64(st + off, 0, val); }
  ferot 0;
}
```

Every state buffer's layout is documented in a comment at the top of its
owning file, and only that file's prefixed helpers touch the offsets.
Callers use the module's API, never raw offsets into someone else's buffer.

This design has three payoffs beyond "globals don't exist":

- **Reentrancy.** Recursion (directory descent) and nested use are safe:
  each level allocates its own state buffer instead of clobbering a shared
  one. The walk below depends on this.
- **Testability.** A self-test can allocate a buffer, drive the API, and
  inspect results without resetting global state between cases.
- **P9 headroom.** State that would otherwise be dozens of locals in one
  big function lives in the buffer; functions stay small (see P8/P9).

The top-level program state follows the same pattern: options/flags,
pattern address+length, the compiled matcher (BMH table address or NFA
program address), running totals (files searched, lines matched), and the
accumulated exit status all live in one buffer owned by `main` and passed
down. Exit-status accumulation is explicit: any match sets "matched", any
error (unreadable file, bad path) sets "error", and at the end error wins
over match wins over no-match (`2` > `0` > `1`), matching ripgrep.

## Directory walking with `getdents64`

Pirbaba's `std` has no readdir, so `src/walk.prr` talks to the kernel
directly. It is an iterator, not a recursive walker — recursion policy
(hidden files, ignore rules, depth) belongs to the caller:

- `walk_shuru(st, path, pathlen)` — copy the path into scratch space,
  NUL-terminate it, and `open(2)` it with `O_RDONLY|O_DIRECTORY`
  (flags `0|65536`). An empty path means `"."`. Returns `0` or `-1`.
- `walk_poroborti(st)` — return the next entry: `1` = regular file,
  `2` = directory, `3` = other (symlink, fifo, socket, unknown), `0` =
  end. `"."` and `".."` are skipped internally.
- `walk_shesh(st)` — `close(3)` the fd and clear the state.

The caller-owned state buffer must be at least 16384 bytes:

| Offset | Field |
| --- | --- |
| `st+0` | fd (`-1` when closed) |
| `st+8` | pos — offset of next dirent in the getdents buffer |
| `st+16` | len — valid bytes in the getdents buffer |
| `st+24` | name_len — length of current entry name |
| `st+32` | type — mapped type of current entry (same as return value) |
| `st+64` | name — current entry name bytes, NUL-terminated, max 512 |
| `st+600` | scratch — NUL-terminated copy of the path, max 423 bytes |
| `st+1024` | getdents buffer, 8192 bytes |

Mechanics:

- When the buffer is exhausted, `systemcall(217, fd, st + 1024, 8192)`
  (`getdents64`) refills it; `EINTR` is retried, `0`/negative means end.
- Each `linux_dirent64` record is parsed in place: `d_reclen` is the u16
  at byte 16, `d_type` the u8 at byte 18, `d_name` starts at byte 19.
  `d_type` maps `DT_REG=8 → 1`, `DT_DIR=4 → 2`, everything else `→ 3`.
- A corrupt record (`d_reclen < 20`, or running past the valid bytes)
  discards the rest of the chunk and refills, rather than looping forever
  on a zero `d_reclen`.
- The entry name is copied out to `st+64` (capped at 511 bytes) before
  returning, so the caller sees a stable name even though the underlying
  chunk will be overwritten by the next refill.

Caller-side recursion rules built on this iterator:

- **Copy before you descend.** The name at `st+64` is only valid until the
  next `walk_poroborti` call on the same buffer. The driver copies the
  name (via `path_join` into a fresh path buffer) before recursing, and
  each recursion level uses its **own** walk state buffer — that is what
  makes depth-first descent safe without globals.
- **Hidden entries are skipped** during recursive search (`path_is_hidden`:
  name starts with `.` and is longer than one byte), unless the user asked
  for hidden files or named the path explicitly. Explicitly named files and
  directories are always searched, hidden or not.
- **Ignore rules** (`ignore.prr`) and glob filters (`glob.prr`) are
  consulted before descending into a directory and before searching a
  file, so an ignored directory is never opened at all.
- **Symlinks are type 3 ("other") and are not followed** in Step 1, which
  also makes symlink loops impossible. A known Step 1 limitation: on
  filesystems that report `DT_UNKNOWN`, regular files also arrive as
  type 3 and are skipped during recursion; a `stat`-based fallback is the
  natural fix when that matters.
- Path length is capped by the walk scratch space (423 bytes) and the
  driver's path buffers; exceeding it is an error (exit 2), never a silent
  truncation.

## Regex: Thompson NFA simulation

The regex engine compiles the pattern once into a small instruction
program in a state buffer, then simulates it per line. There is no
backtracking and no recursion in the matcher.

### Supported subset (Step 1)

Literals, `.` (any byte except the line terminator), `*`, `+`, `?`,
alternation `|`, grouping `(...)`, character classes `[...]` / `[^...]`
with ranges, anchors `^` / `$`, and the escapes `\d`, `\w`, `\s` (plus
escaped metacharacters as literals). Matching is unanchored by default —
a match anywhere in the line counts — and case-insensitive mode folds
ASCII letters in both the program and the input. Capture groups are not
reported in Step 1; the result is boolean per line, which is all the
output modes (matching lines, `-c` count, `-l` files-with-matches) need.

### Program representation

The compiled program is an array of fixed-size instruction records in a
`boraddo`-allocated buffer, addressed by instruction index. Each record
holds an opcode, an operand (byte value or class-table index), and one or
two successor indices (`out`, `out1`). Opcodes:

| Opcode | Meaning |
| --- | --- |
| `CHAR c` | Consume one byte equal to `c` (after case folding), go to `out`. |
| `ANY` | Consume one byte (not `\n`), go to `out`. |
| `CLASS k` | Consume one byte present in class bitmap `k`, go to `out`. |
| `SPLIT` | Epsilon: continue at both `out` and `out1` (alternation, `*`, `?`). |
| `JMP` | Epsilon: continue at `out`. |
| `BOL` / `EOL` | Epsilon assertions: pass only at line start / line end. |
| `MATCH` | Accept. |

Character classes are 256-bit bitmaps (32 bytes each) stored alongside the
program, so `CLASS` is one bitmap test per byte. Compilation is a
recursive-descent parse over the pattern bytes emitting instructions with
patch lists for dangling successors — split into small functions per
grammar level (alternation → concatenation → repetition → atom) to respect
the P9 local-count limit. A malformed pattern (unbalanced `(`, unterminated
`[`, dangling `\` or quantifier) is a compile error: message on stderr,
exit 2, no files searched.

### Simulation (Pike VM, boolean)

For each line, the simulator maintains two thread sets — *current* and
*next* — each a list of instruction indices with a generation-stamped
"seen" array so a state is added at most once per step and sets never need
clearing. The algorithm:

1. Seed the current set with the epsilon closure of instruction 0
   (following `SPLIT`/`JMP`/`BOL`/`EOL` without consuming input).
2. For each byte position in the line (including the position past the
   last byte, so `$` and empty matches work): if any thread in the
   current set is `MATCH`, the line matches. Otherwise step every
   consuming instruction that accepts the byte into the next set
   (epsilon-closing each successor), then swap sets. Because search is
   unanchored, the start state's closure is re-seeded at every position
   unless the pattern begins with `^`.
3. If the set empties and re-seeding is disabled (`^`-anchored), the line
   cannot match; stop early.

Epsilon closure is iterative with an explicit work stack in the state
buffer, never recursive, so deeply nested patterns cannot overflow a call
stack. Worst-case cost is `O(line_length × program_size)` time and
`O(program_size)` extra space — the guarantee that distinguishes this from
a backtracking engine, and the reason a hostile pattern is a performance
non-event. The simulator's thread sets, seen-stamps, and work stack live
in the matcher's state buffer and are reused across lines and files;
nothing is allocated per line.

## Literal search: Boyer-Moore-Horspool

`src/literal.prr` implements BMH for fixed-string search (`-F`, and plain
literal patterns):

- `lit_build_table(pat, patlen, icase)` allocates a 256-entry skip table
  (one `songkhya` per byte value, 2048 bytes). Default shift is `patlen`;
  for each pattern byte except the last, the shift for that byte is
  `patlen - 1 - i`, so the *last* occurrence in the pattern wins. With
  `icase`, bytes are ASCII-folded before indexing, and the text byte is
  folded the same way at search time.
- `lit_search(text, textlen, pat, patlen, icase)` aligns the pattern at
  `pos`, compares the window with `lit_match_at`, and on mismatch jumps
  `pos` forward by the skip value for the text byte under the pattern's
  last position. Most alignments are rejected by a single table lookup,
  and whole windows are skipped when the byte does not occur in the
  pattern at all.
- Edge cases: empty pattern matches at index 0; pattern longer than text
  returns `-1`; if the table allocation fails, search degrades to the
  naive `lit_naive` scan instead of failing. The table is freed with
  `mukto` before returning.

Step 1 rebuilds the table per `lit_search` call; hoisting it into the
matcher state buffer (build once per run, like the NFA program) is a
pure optimisation that changes no semantics, and is the obvious first
performance step once correctness is pinned by tests. The same applies to
using a required-literal prefilter in front of the NFA: extract a literal
substring every match must contain, BMH-scan for it first, and only run
the simulator on lines that pass. That is ripgrep's central trick; the
module boundary here (`lit_search` over raw buffers) is already shaped
for it.

## Per-file search and output

For each candidate file the driver reads the whole file into a buffer
(Step 1 is whole-file, not streaming; very large files are bounded by
memory, and a streaming reader is a later step), then:

1. **Binary check** (`bin_is_binary`): if the file is binary and was found
   by recursion, it is skipped (or reported as a binary match, per mode);
   an explicitly named binary file is searched, matching ripgrep.
2. **Line split** (`line_len_at` / `line_next_pos`): each line is matched
   independently, so `^`/`$` mean line boundaries and `.` never crosses
   lines. The trailing `\r` of CRLF files is excluded from the line.
3. **Match** via BMH or the NFA simulator, honouring case sensitivity.
4. **Output** through `iobuf.prr` raw writes: optional `path:` prefix
   (when searching more than one file or recursing), optional
   `line-number:` prefix (`-n`), then the line bytes and `\n`. `-c`
   prints only the per-file count of matching lines; `-l` prints only the
   path, once, at the first match. Stdin is searched when no path is given
   and stdin is not a terminal, or when the path is `-`.

## P8 / P9 constraints (why the code looks like this)

Two Pirbaba compiler bugs found during dogfooding impose hard rules on
every module. They are recorded in the trading-bot project's
`docs/PIRBABA_PROBLEMS.md` and summarised here because violating them
produces wrong answers, not error messages.

### P9 — silent miscompile in large functions

A function with ~114 locals was silently miscompiled (a Wilder ATR
computation returned 1397 instead of 48 on Pirbaba v0.9.0): no error, just
wrong code. Rules that follow:

- **Keep functions small: well under ~40 locals.** Split by grammar level,
  pipeline stage, or helper (`walk_pao`/`walk_rakho`, `lit_byte`/`lit_fold`)
  instead of growing one function. If a function needs more state, the
  state goes in a state buffer, not in more locals.
- **At most 6 argument words per function.** Wider interfaces pass a state
  buffer address plus a few scalars — another reason the state-buffer
  pattern is universal here.
- **Never trust "it compiled" as "it is correct."** Every module carries
  behavioural tests (`tests/cases/*.sh`, `st_*.prr` self-tests) with known
  expected outputs, run in CI, precisely because this class of bug is
  invisible to the compiler.

### P8 — large array literals / accessors

An accessor over many/large fixed arrays (`[songkhya; N]` literals and
indexing, e.g. the `[songkhya; 120]` literal that trapped at runtime in
P7 and the 480-candle/8-array accessor that produced an unlocated type
mismatch in P8) is unreliable in current Pirbaba. Rules that follow:

- **No large array literals and no array-of-arrays state.** Tables,
  bitmaps, thread sets, dirent buffers, and file contents all live in
  `boraddo`-allocated raw buffers addressed by `songkhya` + offset, read
  and written with `poro8`/`lekho8`/`poro64`/`lekho64` inside `onirapod`.
- **One flat buffer per structure**, with documented offsets, instead of
  nested aggregates. This is also why the NFA program, class bitmaps, and
  BMH table are flat records rather than Pirbaba structs/vectors.
- Where a small fixed array is unavoidable, keep it tiny and cover the
  exact shape with a self-test before depending on it.

Both constraints push in the same direction as the rest of the design —
flat buffers, explicit state, small prefixed functions — which is why the
architecture looks uniform across modules that otherwise have nothing in
common. When Pirbaba fixes P8/P9 upstream, the code remains correct; the
rules can then be relaxed deliberately, module by module, with tests
proving nothing changed.
