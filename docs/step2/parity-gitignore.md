# Step 2 parity note — `.gitignore` / `.ignore` semantics (honest subset)

Status: **subset definition, not a parity claim and not proof of working
behaviour.** As read for this note, `src/ignore.prr` contains a standalone
single-pattern matcher (`ignore_match`), but `src/main.prr` does not call it
during directory collection and does not parse `--no-ignore`; end-to-end
ignore handling is therefore **not implemented in the tree as read**, whatever
the matcher can do in isolation. `docs/PARITY.md`, `docs/CLI.md`, and
`README.md` still describe the Step 1 state (no ignore files read) and remain
the accurate user-facing description until the wiring lands and CI is green
on the exact commit. Written is not working; test files named below are
acceptance targets, not results.

This note defines the Step 2 subset to wire up, where it matches upstream
ripgrep / gitignore semantics, and — just as important — where it deliberately
does not. Anything not listed as in-subset should be assumed **missing**, not
"probably works".

## 1. The subset in one paragraph

During recursive search of a named directory, read `.gitignore` and
`.ignore` files found in that directory and its subdirectories, apply their
rules (including `!` negation, directory-only patterns, anchored vs
unanchored patterns, `*`, `?`, and whole-segment `**`) to decide which
entries are descended into / searched, with deeper files overriding
shallower ones and the last matching rule deciding. `--no-ignore` disables
both file kinds. Explicitly named files are always searched. That is the
whole subset. Global gitignore, `.git/info/exclude`, `.rgignore`,
`--ignore-file`, parent-directory rules above the search root, and
character classes are **not** in it (see §6), even though upstream ripgrep
supports all of them and `docs/ROADMAP.md` lists global gitignore under
Step 2 — that roadmap item is not covered by this subset and must not be
reported as done on the strength of this note.

## 2. Which files are read, and where rules apply

- Only `.gitignore` and `.ignore`, only inside the searched tree: the named
  directory itself and each subdirectory actually descended into. Rules in
  parent directories **above** the named directory are not read. Upstream
  ripgrep does read parent `.ignore`/`.rgignore` files, and parent
  `.gitignore` files within the same repository; not doing so is a known
  divergence — searching a subdirectory of a repo here will miss rules that
  `rg` would apply from the repo root.
- A rule file's patterns are relative to the directory containing that file.
  A nested file's rules apply only to paths under its own directory and
  never leak upward or sideways (`tests/cases/56_nested_ignore.sh` is the
  acceptance target for this, using `sub/.ignore`).
- Ignore files inside a directory that is itself ignored (final decision:
  excluded) are never read, because that directory is not descended into.
  This matches git/ripgrep and is what makes §4's negation limit real.
- Rule files are read even though their names are hidden; reading them does
  not depend on `--hidden`. Whether `.gitignore`/`.ignore` themselves are
  *searched* is the separate hidden-file rule: skipped by default, searched
  with `--hidden` unless an ignore rule excludes them.
- No git repository is required: `.gitignore` is honoured whether or not a
  `.git` directory exists. This is a deliberate divergence from upstream
  ripgrep, which by default only respects `.gitignore` inside a repository
  (its `--no-require-git` flag lifts that). `tests/cases/42_gitignore.sh`
  pins this choice — its fixture has no `.git` on purpose. There is no
  `--require-git` / `--no-require-git` flag in the subset to change it, and
  no git index is consulted: a file git tracks is still skipped here if a
  rule matches it, exactly as ripgrep filters regardless of tracking.
- `.git` itself gets no special casing in this subset beyond being a hidden
  directory (skipped by default). Do not claim upstream's treatment of
  `.git` under `--hidden`/`--no-ignore` combinations; that interaction is
  untested here.

## 3. Pattern semantics (per line)

These are the semantics `src/ignore.prr`'s `ignore_match` is written to
implement for a single pattern against a path relative to the rule file's
directory, plus the caller obligations noted. Each bullet is a target to
prove in CI, not a verified fact.

- Blank lines match nothing. A line starting with `#` is a comment;
  `\#` is a literal leading `#`.
- Trailing spaces are stripped unless escaped (`\ ` keeps a trailing
  space). Trailing CR/LF is stripped, so CRLF rule files work.
- A leading `!` negates the pattern (re-includes); `\!` is a literal
  leading `!`. Negation is the **caller's** job: `ignore_match` does not
  handle `!` — the loader must strip it, remember the polarity, and apply
  last-match-wins ordering (§4). Passing `!keep.log` straight to the
  matcher would match a file literally named `!keep.log`.
- A trailing `/` makes the pattern directory-only: `build/` matches a
  directory named `build` (and prunes everything under it) but not a file
  named `build` or `build.txt`. Without the trailing slash, a pattern
  matches files and directories alike, and matching a parent directory
  ignores everything under it.
- A pattern with no `/` (other than a trailing one) matches the basename at
  any depth below the rule file: `*.log` ignores `app.log` and
  `src/debug.log`, but not `notes.log.txt`. A pattern with a `/` at the
  beginning or in the middle is anchored to the rule file's directory:
  `/keep.txt` and `src/keep.txt` do not match at other depths.
- `*` matches any run of bytes within one path segment and never crosses
  `/`; `?` matches exactly one byte, never `/`. Matching is byte-wise and
  case-sensitive: `?` is one **byte**, not one Unicode character (a
  divergence from upstream on non-ASCII names), and there is no
  case-folding or `--iglob`-style variant for ignore rules. `*` does match
  leading dots in a segment; the hidden-file filter is a separate rule
  applied on top.
- `**` crosses directories only as a whole path segment: `**/foo` (foo at
  any depth, including the top), `foo/**` (everything inside `foo`, but
  not `foo` itself), `a/**/b` (zero or more directories between). `**`
  inside a segment (`a**b`, `**foo`) is just two ordinary `*`s and does
  not cross `/`. This matches gitignore's rule that other consecutive
  asterisks are regular asterisks.
- `\x` escapes `x` to a literal within a segment (so `\*`, `\?`, `\#`,
  `\!`, `\ ` work). An escaped slash (`a\/b`) is **not** promised: segment
  splitting happens on raw `/` bytes. Backslash is not a path separator;
  there is no Windows-path semantics.
- Character classes are **not** in the subset: `[a-z]`, `[!a]`, `[]a]`, and
  POSIX classes (`[:alpha:]`) in an ignore pattern are treated as literal
  bytes, so `[abc].txt` matches only a file literally named `[abc].txt`.
  This is a real divergence from gitignore/ripgrep, where classes work.
  (`src/glob.prr`'s `glob_match` does implement classes, but
  `src/ignore.prr` deliberately does not call it — its `**` and anchoring
  semantics differ — so class support must not be claimed by association.)
- Lenient normalisation in the matcher (stripping a leading `./`, repeated
  trailing slashes, empty segments from `//`) is implementation slack, not
  promised semantics. Patterns like `.`, `..`, or `//` are not specified
  and must not be relied on.

## 4. Precedence and negation

Decision procedure for one path, in the subset:

1. Collect every rule that could apply: from `.gitignore` and `.ignore`
   files in each ancestor directory of the path, from the search root down
   to the path's own directory.
2. The **last matching rule in precedence order decides**: ignore if it is
   a plain pattern, include if it is a `!` negation. No match means
   include (subject to the separate hidden/binary rules).
3. Precedence order, lowest to highest: shallower directory before deeper
   directory (a deeper file's rules override a shallower file's); within
   one directory, `.gitignore` before `.ignore` (so `.ignore` wins a
   conflict in the same directory, as upstream); within one file, top line
   before bottom line (so a later line overrides an earlier one, including
   `*.log` then `!keep.log` re-including, and the reversed order
   `!keep.log` then `*.log` ignoring — both directions are acceptance
   targets in `tests/cases/43_gitignore_negation.sh`).

Two consequences that must be implemented, not just documented:

- **Directory pruning vs negation.** The decision for a directory is made
  before descending. If the final decision excludes it, the walker must
  not descend, and no negation for a file inside it can resurrect that
  file — `build/` plus `!build/keep.txt` still skips `build/keep.txt`,
  matching git ("it is not possible to re-include a file if a parent
  directory of that file is excluded"). Re-inclusion has to re-include the
  directory itself first (e.g. `build/` then `!build/`), after which its
  children are evaluated normally. An implementation that collects all
  files first and filters afterwards would get this wrong in the
  permissive direction; that is a correctness bug, not a variant.
- **Negation is exact-pattern, not prefix.** `!keep.log` re-includes
  `keep.log` at any depth (slashless rule) and nothing else — not
  `keep2.log`, and it does not stop `*.log` applying elsewhere.

Upstream precedence is wider: `--ignore-file` files (lowest), then global
gitignore, `.git/info/exclude`, `.gitignore`, `.ignore`, `.rgignore`
(highest), with command-line `-g`/`--iglob` overrides above all of those.
The subset implements only the `.gitignore` < `.ignore` slice of that
chain, per directory. Where a missing layer would have decided the
outcome upstream, results here will differ; that is expected subset
behaviour, not a bug to be surprised by.

## 5. Interaction with the rest of the CLI

- `--no-ignore` disables both `.gitignore` and `.ignore` for the whole
  search (`tests/cases/44_no_ignore.sh` is the acceptance target). It does
  **not** imply `--hidden` or binary/text overrides: hidden and binary
  skipping are separate filters and stay in force, as upstream. There are
  no granular variants in the subset — no `--no-ignore-dot`,
  `--no-ignore-vcs`, `--no-ignore-global`, `--no-ignore-exclude`,
  `--no-ignore-files`, and no `--ignore` re-enable toggle with
  last-flag-wins ordering.
- Explicitly named paths override ignore rules: a file named on the
  command line is searched even if a rule ignores it (acceptance target in
  case 43), consistent with the existing explicit-hidden/explicit-binary
  behaviour. A named directory is not itself pruned by any rule (there are
  no above-root rules to prune it anyway); rules inside it still apply to
  its children, including when the named directory is a subdirectory whose
  own `.ignore` applies (case 56, searching `sub/` directly).
- Stdin search is unaffected by ignore rules.
- Exit codes are unchanged: ignored files simply do not participate, so a
  match only in ignored files is "no match" (exit 1), not an error.
- Unreadable or malformed ignore files: **unspecified in this subset** —
  no diagnostic wording, warning, or exit-code behaviour is promised, and
  upstream's error reporting is not matched. Likewise unspecified: limits
  on rule-file size, line length, rule count, and nesting depth. Whatever
  the implementation's buffers impose must be measured and documented
  before anyone relies on large rule files; silent truncation of rules
  would be a correctness bug to fix, not a limit to discover by accident.

## 6. Explicitly missing (do not claim)

- Global gitignore (`core.excludesFile`, `$XDG_CONFIG_HOME/git/ignore`),
  `.git/info/exclude`, `.rgignore`, `--ignore-file`, and every
  `--no-ignore-*` granular flag.
- Parent-directory rule files above the search root, repository-root
  detection, `--require-git`/`--no-require-git`.
- Character classes and POSIX classes in ignore patterns (§3).
- Case-insensitive ignore matching; Unicode-aware `?`/case folding.
- Symlink-specific ignore semantics: rules are decided on the path as
  walked, not on link targets, and followed-symlink interaction with
  nested rule files is untested. (Symlink following itself is a separate
  Step 2 item; this note promises nothing about it.)
- `.gitignore` handling for `--files`-style listing or any other mode not
  yet in the CLI — the subset is about recursive search only.

## 7. What would prove the subset

Existing acceptance targets: `tests/cases/42_gitignore.sh` (slashless
`*.log` at depth, `build/` directory-only at depth, no-`.git` divergence),
`43_gitignore_negation.sh` (negation, reversed order last-wins, explicit
ignored file searched), `44_no_ignore.sh` (`--no-ignore`), and
`56_nested_ignore.sh` (nested `.ignore` scope). They cover the happy path
only. Before the subset is reported as working, CI on the exact commit
should also cover, at minimum:

- anchored patterns (`/x`, `a/b`) not matching at other depths;
- `**` forms (`**/foo`, `foo/**` not matching `foo` itself, `a/**/b` with
  zero directories) and `a**b` not crossing `/`;
- `?`, comments, `\#`/`\!`/`\ ` escapes, trailing-space and CRLF lines;
- `[abc]` treated literally (documented divergence, pinned by a test so it
  cannot silently change);
- same-directory `.ignore` overriding `.gitignore`, and a deeper file
  overriding a shallower one, in both polarities;
- excluded-directory pruning: `build/` + `!build/keep.txt` stays skipped,
  `build/` + `!build/` re-includes and children are then evaluated;
- `--no-ignore` not unhiding hidden files; ignore files read while hidden;
- rules above the search root not applied (documented divergence, pinned).

Until those run green in CI, the honest status is: matcher written,
semantics defined here, end-to-end behaviour **unverified**.
