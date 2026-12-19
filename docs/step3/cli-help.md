# Step 3 — `--help` text draft (all flags, grouped)

> **Status: draft for integration, not a working claim.** The Step 2 flags
> below are the wired set in `src/main.prr` (`help_chhapao()` today prints a
> 9-line summary). The Step 3 flags are scoped by `docs/ROADMAP.md` Step 3
> and the `src/st3_*.prr` selftest models (replace/JSON, types, colour,
> heading, vimgrep, column/byte-offset, `--files`, sort, max-columns,
> max-filesize, multiline, CRLF, `-a/--text`, `-e/-f` patterns); a model
> existing is **not** the flag being wired into the CLI. **Integrator rule:
> a flag line may enter the shipped `--help` only in the same commit that
> wires the flag and passes CI golden/differential tests for it.** Until
> then, delete its line — help that advertises a flag the binary rejects
> (exit 2) or silently ignores is worse than short help. Nothing here is
> verified until CI is green on the exact commit.

## 1. The draft `--help` output (verbatim)

Design constraints: plain ASCII, ≤ 80 columns, no colour codes (help must
be pipe-safe), one flag per line so lines can be deleted independently as
above, grouped the way `rg --help` groups (pattern / matching / output /
files / search behaviour), defaults stated inline, subset limits stated in
the footer rather than hidden. `-h` is **not** claimed: in `rg`, `-h` is
`--help` only in some builds and `--no-filename` is `-I`; Step 2 wires
`--help` only, so the draft lists `--help` only. Add `-h` only if wired.

```text
pirbaba-ripgrep — ripgrep clone in Pirbaba Banglish (Step 3 subset)
Usage: pirbaba-ripgrep [OPTIONS] PATTERN [PATH...]
       pirbaba-ripgrep [OPTIONS] -e PATTERN [-e PATTERN...] [PATH...]
       pirbaba-ripgrep --files [OPTIONS] [PATH...]
       pirbaba-ripgrep --type-list

PATTERN is a regular expression (subset, see NOTES). With no PATH, stdin
is searched if piped, else the current directory recursively. A PATH of
"-" means stdin. Directories are searched recursively: .gitignore and
.ignore are respected, hidden and binary files are skipped by default,
and results are sorted by path. Explicitly named files are always
searched, even if hidden, binary or ignored.

Pattern:
  -e, --regexp PATTERN    Add a pattern; repeatable. A line matching any
                          pattern is a match. With -e/-f, the first
                          positional argument is a PATH, not a pattern.
  -f, --file FILE         Read patterns from FILE, one per line.
                          "-" reads patterns from stdin.
  -F, --fixed-strings     Treat patterns as literal strings, not regex.

Matching:
  -i, --ignore-case       Case-insensitive matching (ASCII folding;
                          Unicode folding is a subset, see NOTES).
  -S, --smart-case        Case-insensitive only if the pattern has no
                          uppercase letter. Overrides -i if given later.
  -w, --word-regexp       Match only whole words (\b on both sides).
  -x, --line-regexp       Match only whole lines.
  -v, --invert-match      Print lines that do NOT match.
  -U, --multiline         Allow matches to span multiple lines.
      --multiline-dotall  With -U, "." also matches newline.
      --crlf              Treat CRLF as the line terminator for "$".
  -m, --max-count NUM     Stop after NUM matching lines per file.

Output:
  -n, --line-number       Prefix matches with the 1-based line number.
      --no-line-number    Do not print line numbers.
      --column            Prefix matches with the 1-based column of the
                          first match on the line (implies -n).
  -b, --byte-offset       Prefix matches with the 0-based byte offset
                          of the line within its file.
  -o, --only-matching     Print only the matched text, one per line.
  -r, --replace TEXT      Print lines with each match replaced by TEXT.
                          $0 = whole match, $1..$9, ${name} = capture
                          groups, $$ = literal $. Output only; files
                          are never modified.
  -c, --count             Print only the count of matching lines
                          per file.
      --count-matches     Print only the count of matches (not lines)
                          per file.
  -l, --files-with-matches
                          Print only paths of files with a match.
      --files-without-match
                          Print only paths of files with no match.
      --vimgrep           Print path:line:column:text, one line per
                          match (implies -n and --column).
      --json              Print JSON Lines events (begin, match,
                          context, end, summary) instead of text.
  -A, --after-context NUM
                          Print NUM lines of context after each match.
  -B, --before-context NUM
                          Print NUM lines of context before each match.
  -C, --context NUM       Print NUM lines of context around each match.
                          Context groups are separated by "--".
      --heading           Group matches under a filename heading.
      --no-heading        Do not group matches under headings (default
                          when output is not a terminal).
  -H, --with-filename     Always prefix matches with the file path.
  -I, --no-filename       Never prefix matches with the file path.
      --color WHEN        Colour matches: auto (default, terminal
                          only), always, never, ansi.
      --colors SPEC       Custom colours, e.g. match:fg:red,
                          path:fg:blue, line:fg:green. Repeatable.
  -M, --max-columns NUM   Omit lines longer than NUM columns; 0 = no
                          limit (default).
      --max-columns-preview
                          With -M, preview long lines instead of
                          omitting them.

Files and filtering:
      --files             List files that would be searched; no
                          pattern is needed and nothing is searched.
      --hidden            Search hidden files and directories too
                          (.git is still skipped unless --no-ignore
                          is also given).
      --no-ignore         Do not respect .gitignore/.ignore files.
      --follow            Follow symlinks (loops are detected; a
                          directory reached twice is searched once).
  -g, --glob GLOB         Only search files matching GLOB; prefix with
                          "!" to exclude. Repeatable.
      --iglob GLOB        Like --glob, but case-insensitive.
  -t, --type TYPE         Only search files of type TYPE (see
                          --type-list). Repeatable.
  -T, --type-not TYPE     Do not search files of type TYPE. Repeatable.
      --type-add SPEC     Define or extend a type: NAME:GLOB, or
                          NAME:include:OTHER. Repeatable.
      --type-clear TYPE   Clear all globs for type TYPE.
      --type-list         List known file types and exit.
      --max-depth NUM     Do not descend more than NUM directories
                          below each PATH (0 = no limit, default).
      --max-filesize SIZE Skip files larger than SIZE (e.g. 10M, 1G;
                          plain number = bytes).
  -a, --text              Search binary files as if they were text.
      --sort FIELD        Sort results ascending: path, modified,
                          accessed, created, none.
      --sortr FIELD       Sort results descending (same fields).

General:
      --help              Print this help and exit 0.
      --selftest          Run the built-in selftests and exit.

Exit codes: 0 = at least one match, 1 = no match, 2 = error (unknown
flag, bad pattern, unreadable path). Errors go to stderr; matches found
before an error are still printed, and the exit code is still 2.

NOTES (honest subset): this is not full ripgrep. The regex engine is a
subset: literals, . * + ? {m,n} (incl. lazy forms), classes and POSIX
classes, ^ $, \b, alternation, groups incl. (?:...) and named groups,
\d \w \s and negations. No lookaround, no backreferences, no PCRE2
(-P). Case folding and \p{...} Unicode classes cover a subset only.
-o spans follow the engine's match choice, which may differ from rg on
ambiguous patterns. Not supported: -P/--pcre2, -z/--search-zip,
--pre, --encoding, --stats, --passthru, config files
(RIPGREP_CONFIG_PATH), shell completions, man page. Unknown flags are
an error (exit 2), never silently ignored. See docs/PARITY.md.
```

## 2. Grouping and wording decisions

- **Order follows the user's task, not the alphabet**: what to search for
  (Pattern), how it matches (Matching), what gets printed (Output), which
  files are visited (Files and filtering), then General. This mirrors
  `rg --help` closely enough that `rg` users can scan it, without copying
  upstream text.
- **Every value-taking flag names its value** (`NUM`, `PATTERN`, `GLOB`,
  `SPEC`, `SIZE`, `WHEN`, `FIELD`) and every repeatable flag says so —
  repeatability (`-e`, `-g`, `-t`, `--colors`, `--type-add`) is the thing
  users most often guess wrong.
- **Defaults are stated where they surprise**: `--color auto` is
  terminal-only, `--no-heading` off-terminal, `-M 0` and `--max-depth 0`
  mean "no limit", `.git` survives `--hidden` alone, explicit files
  bypass hidden/binary/ignore skipping. These five are the top sources
  of "why did it (not) print that" confusion in `rg` itself.
- **Side effects are denied where users fear them**: `-r` says "files are
  never modified" in the help itself; `--files` says "nothing is
  searched". `-r` is replace, not recursive — recursion is the default,
  stated in the preamble so nobody reaches for `-r` to recurse.
- **Implications are stated**: `--column` implies `-n`, `--vimgrep`
  implies `-n --column`, `-e/-f` turn the first positional into a path.
  Precedence that is *not* yet decided (e.g. last-mode-flag-wins among
  `-c`/`-l`/`--json`/`--files`, `-l` over `-c` from Step 1) must not be
  promised here until the integrator settles and tests it; add one line
  to Output when settled.
- **The NOTES footer is part of `--help`, not just this doc.** A clone
  that hides its subset limits in a repo doc while `--help` implies full
  parity will be (correctly) called dishonest by the first user who
  tries `-P`. Keep the footer short, keep it in the binary.

## 3. Honest subset notes (what each line does not promise)

| Flag(s) | Limit the help line must not overstate |
|---|---|
| `-i` / `-S` | ASCII folding is the proven base; Unicode simple folding (`st3_unicode_fold`) is a subset model — do not claim full Unicode case folding. |
| `-e` / `-f` + `-F` | Multiple literal patterns are modelled (`st3_fixed_multi`); empty pattern lines in `-f` files and a missing `-f` file's exit behaviour need golden tests before the line ships. |
| `-U` / `--multiline-dotall` / `--crlf` | Span model only (`st3_multiline_span`, `st3_crlf_mode`); interaction with `-o`, `-r`, context and `--json` is the risky surface — ship the lines only with those combinations tested or explicitly erroring. |
| `-o` | Step 2 spans are leftmost-longest subset; `st3_leftmost_first` models the `rg` choice but until wired+proven the footer caveat stays. |
| `-r` | Capture expansion semantics are specified in `docs/step3/replace-json.md` §1 (longest-name, unknown → empty, `$$`); named groups depend on the engine's named-capture support landing. |
| `--json` | Schema in `docs/step3/replace-json.md` §2 (five event types, `text`/`bytes`, summary always last); `elapsed`/`human` fields make byte-identical golden output impossible — tests must normalise them. |
| `--color` / `--colors` | `auto` needs a TTY probe; if Pirbaba std cannot prove isatty, `auto` must degrade to `never` when unsure, never spray ANSI into pipes. Spec grammar is `type:kind:value` (`st3_color_spec`); unknown kinds must error, not be ignored. |
| `-t` / `-T` / `--type-*` | Built-in registry is a subset of upstream's (`st3_type_registry`); `--type-list` output is the honest inventory — help must not name example types that are not in it. Shebang/filename detection (`st3_shebang`, `st3_filename_type`) likewise subset. |
| `--sort` / `--sortr` | `path` sort is Step 2-proven; `modified`/`accessed`/`created` need stat fields (`st3_sort_mtime` model) — drop those field names from the line until each is wired. Sorting also forces collecting all results; say nothing about streaming. |
| `--max-filesize` | Suffix grammar (`K/M/G`, plain bytes) from `st3_max_filesize` model; whether stdin is exempt must be decided and, if surprising, stated. |
| `-a` / `--text` | Binary detection is NUL-based subset; no `--binary` modes are claimed. |
| `--follow` | Step 2: dev/ino loop protection, same dir via two links searched once — keep that exact promise, no more. |
| `--iglob`, `--max-depth`, `--no-line-number`, `-H`/`-I`, `--heading` | Small flags, but each still needs its own golden case; `--heading` default flipping on TTY is untestable in CI pipes — test via `--heading`/`--no-heading` explicitly. |
| *(absent)* `-j/--threads`, mmap | Parallel search and mmap are Roadmap Step 4 probes (`st3_thread_pool`/`st3_mmap_probe` are models). **No `-j` line in Step 3 help**; adding one before the probe is proven would be a false claim. |
| *(absent)* `--version` | Step 2 has no version flag wired; the draft omits it rather than invent one. Add `-V, --version` only when wired, printing name + step, no fabricated semver. |

## 4. Integration checklist (for whoever wires this into `help_chhapao()`)

1. Replace the 9-line Step 2 summary with the §1 text, deleting lines for
   any Step 3 flag not wired in the same commit (see status box).
2. One `chhapao_line(...)` per help line (or one embedded string if the
   language proves multi-line literals); mind Pirbaba string escaping for
   `\b`, `\d`, quotes and the `--` separator line.
3. Keep functions small (Roadmap compiler-safety limits): split printing
   by group if a single function grows past ~40 locals.
4. Golden test: `--help` exits 0, prints to stdout, nothing to stderr;
   every flag named in help is accepted by the parser (script the
   cross-check, cf. `scripts/step2_check_flags.sh`), and every accepted
   flag appears in help. Both directions, in CI.
5. Update `docs/CLI.md` and `docs/PARITY.md` in the same commit — help,
   CLI doc and parity matrix must never disagree about the flag set.
