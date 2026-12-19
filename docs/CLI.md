# pirbaba-ripgrep — CLI Reference (Step 1)

`pirbaba-ripgrep` is a ripgrep clone written in Pirbaba (Banglish, `.prr`).
It searches files, directories (recursively), or standard input for lines
matching a pattern and prints the matching lines.

This document describes the Step 1 command-line surface only. Anything not
listed here — other flags, configuration files, environment variables,
colour output, context lines, ignore-file handling — is not part of Step 1.

## Usage

```
pirbaba-ripgrep [FLAGS] PATTERN [PATH ...]
pirbaba-ripgrep --help
```

- `PATTERN` is required. By default it is a regular expression (the Step 1
  regex subset); with `-F` it is a literal fixed string.
- `PATH ...` is zero or more files or directories. See
  [Input sources](#input-sources) for what happens when no path is given.
- Flags come before `PATTERN`. After `PATTERN`, every argument is treated
  as a path, even if it starts with `-` (the single exception is `-`
  itself, which means standard input).
- Short flags may be combined: `-in`, `-Fli`, and `-i -n` are equivalent
  forms. Repeating a flag is harmless.
- An empty pattern (`""`) matches every line.

Examples:

```sh
pirbaba-ripgrep 'fn main' src/          # search a directory recursively
pirbaba-ripgrep -n 'TODO' README.md     # one file, with line numbers
pirbaba-ripgrep -i -F 'error:' log.txt  # literal text, any case
pirbaba-ripgrep -l 'needle' .           # only the names of matching files
pirbaba-ripgrep -c 'needle' a.txt b.txt # match counts per file
cat log.txt | pirbaba-ripgrep -n 'WARN' # search standard input
```

## Flags

| Flag | Long form | Effect |
|------|-----------|--------|
| `-n` | — | Prefix each matching line with its 1-based line number. |
| `-i` | — | Case-insensitive matching. Applies to both regex and `-F` literal patterns. |
| `-F` | — | Treat `PATTERN` as a fixed literal string, not a regular expression. Regex metacharacters (`.`, `*`, `(`, …) match themselves. |
| `-c` | — | Print only the count of matching **lines** per file, not the lines themselves. A line with several matches still counts once. |
| `-l` | — | Print only the path of each file that contains at least one match, once per file. |
| — | `--help` | Print usage information to stdout and exit `0` without searching. |

Notes:

- `-l` takes precedence over `-c` if both are given.
- `-n` has no effect together with `-c` or `-l`, since no matching lines
  are printed in those modes.
- There are no other long flags in Step 1. An unknown flag (short or
  long), a missing `PATTERN`, or an invalid regular expression is a usage
  error: a message is printed to stderr and the exit code is `2`.

## Input sources

### Explicit files

Each `PATH` that is a file is searched exactly as named, in the order
given on the command line. Explicitly named files are always searched —
the hidden-file and binary-file skipping described under
[Recursion defaults](#recursion-defaults) does **not** apply to them. A
hidden file (`.env`) or a binary file named on the command line is
searched, and its matching lines are printed as-is.

A path that does not exist or cannot be read produces an error message on
stderr and exit code `2`, but the remaining paths are still searched.

### Directories

A `PATH` that is a directory is searched recursively; see
[Recursion defaults](#recursion-defaults). Naming a hidden directory
explicitly (for example `.config/`) searches it, although hidden entries
inside it are still skipped.

### Standard input

- If no `PATH` is given and standard input is piped or redirected (not a
  terminal), standard input is searched.
- If no `PATH` is given and standard input is a terminal, the current
  directory (`.`) is searched recursively.
- The path `-` always means standard input and may be combined with file
  and directory paths: `pirbaba-ripgrep -n WARN - app.log`. Standard
  input is read once; a second `-` sees end-of-file immediately.

Standard input is never skipped as hidden or binary; it is searched as
given.

## Output format

Matches are printed to stdout, one per line, in plain text with no colour,
headings, or context lines. Within a file, lines appear in file order. A
final line without a trailing newline is still searched and is printed
with a newline added. The line terminator itself is not part of the text
being matched.

Whether a path prefix is printed depends on how many sources are searched:

| Sources | Default | With `-n` | With `-c` | With `-l` |
|---------|---------|-----------|-----------|-----------|
| One explicit file | `line` | `number:line` | `count` | `path` |
| Standard input only | `line` | `number:line` | `count` | `<stdin>` |
| Several paths, or any directory | `path:line` | `path:number:line` | `path:count` | `path` |

Paths are printed as constructed from the argument given: searching `src`
prints `src/main.prr`, searching `.` prints `./src/main.prr`, and an
explicitly named file prints exactly the name given.

With `-c`, a count is printed for every explicitly named file and for
standard input, including a count of `0`. During directory recursion,
only files with at least one match get a count line. With `-l`, only
files with at least one match are listed, each exactly once.

Error messages always go to stderr, never to stdout, so stdout can be
piped safely.

## Recursion defaults

When a directory is searched recursively, Step 1 applies these defaults:

- **Hidden entries are skipped.** Any file or directory whose name begins
  with `.` (for example `.git/`, `.env`, `.hidden.txt`) is skipped, and
  hidden directories are not descended into.
- **Binary files are skipped.** A file whose contents contain a NUL byte
  (`\0`) is treated as binary and skipped.
- **Sorted paths.** Results are ordered by path in lexicographic (byte)
  order, regardless of the order the filesystem returns directory
  entries. Output is therefore deterministic across runs and machines.
  Explicitly named paths keep their command-line order; sorting applies
  within each recursively searched directory.
- **Symlinked directories are not descended into** during recursion. A
  symlink named explicitly as a `PATH` is followed.

Step 1 does **not** read `.gitignore`, `.ignore`, or any other ignore
file, and has no flags to change the defaults above (no `--hidden`,
`--no-ignore`, or `--binary` in Step 1). To search a hidden or binary
file, name it explicitly.

## Exit codes

| Code | Meaning |
|------|---------|
| `0` | At least one match was found. Also the exit code for `--help`. |
| `1` | No matches were found, and no error occurred. |
| `2` | An error occurred: unknown flag, missing pattern, invalid regular expression, or a path that does not exist or cannot be read. |

Exit code `2` takes precedence: if some paths match and others error, the
matches are still printed, the errors are reported on stderr, and the
exit code is `2`. With `-c` and `-l`, the `0`/`1` decision is based on
whether any file contained a match, exactly as in the default mode.

## Not in Step 1

For the avoidance of doubt, Step 1 does not include: inverted matching
(`-v`), word matching (`-w`), context lines (`-A`/`-B`/`-C`), file-type
filters (`-t`), replacement (`-r`), multiline matching, colour or
heading output, `.gitignore` support, configuration files, or flags to
override the hidden/binary recursion defaults. Unknown flags are rejected
with exit code `2` rather than ignored.
