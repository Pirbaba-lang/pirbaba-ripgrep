# Step 2 parity — `-g`/`--glob`/`--iglob` semantics subset

> **Status: spec, not implementation.** Step 1 has no `-g` CLI filtering
> (`docs/PARITY.md`: `missing`). `src/glob.prr` is an internal matcher probe,
> not CLI parity. This document defines the Step 2 subset: what must match
> upstream ripgrep, what is deliberately deferred, and the tests that prove
> it. Nothing here is a verified-working claim until CI is green on the
> exact commit.
>
> Upstream behaviour below was probed empirically against local
> `rg 14.1.0` (`rg --help` + fixture trees, 2026-12-20) and cross-checked
> against the Step 2 roadmap scope (`docs/ROADMAP.md`: "`-g/--glob`
> include/exclude, `--iglob`"). Re-verify against the `rg` version CI uses
> before claiming parity; glob semantics are stable across recent ripgrep,
> but the version gap must not be silently assumed away.

## 1. CLI surface (subset)

Accepted forms, repeatable, order preserved across all of them in **one**
ordered list (`-g` and `--iglob` interleave; position in the list is what
matters for precedence, §2):

```sh
pirbaba-ripgrep -g '*.txt' PATTERN [PATH ...]
pirbaba-ripgrep -g'*.txt' PATTERN [PATH ...]      # attached value
pirbaba-ripgrep --glob '*.txt' PATTERN [PATH ...]
pirbaba-ripgrep --glob='*.txt' PATTERN [PATH ...]
pirbaba-ripgrep --iglob='*.TXT' PATTERN [PATH ...]  # case-insensitive, §5
pirbaba-ripgrep -g '*.txt' -g '!b.txt' PATTERN .   # include, then exclude
```

- A glob value may start with `-` when given as a separate argument
  (`-g '-foo*'`); it is consumed as the value, not parsed as a flag.
- Missing value (`-g` with nothing after it) is a usage error: message on
  stderr, exit `2`, no search. Same for an invalid glob (§6) — validate
  **all** globs before searching, so a bad glob never yields partial output.
- Flags stay before `PATTERN`, per the Step 1 CLI contract
  (`docs/CLI.md`). **Divergence:** upstream accepts flags interspersed
  after the pattern/paths (`rg needle . -g '*.txt'` works upstream); here
  `-g` after `PATTERN` is a path. Named, not hidden.
- `--glob-case-insensitive` / `--no-glob-case-insensitive` are **deferred**
  (upstream: makes every `-g` behave as `--iglob`). Unknown-flag exit `2`
  until a later step names them.

## 2. Decision algorithm (the core semantics)

Each candidate file/directory found by recursion is decided by the ordered
glob list. A glob is **positive** (include) or **negative** (leading `!`,
exclude; `\!` is a literal `!`, §4).

1. Find the **last** glob in command-line order that matches the candidate.
   - Last match positive → candidate is **in**.
   - Last match negative → candidate is **out**.
2. If **no** glob matches:
   - If the list contains **any** positive glob → candidate is **out**
     (an include list is a whitelist: unmatched means excluded).
   - If the list contains **only** negative globs → candidate is **in**
     (an exclude list is a blacklist: unmatched means included).

Worked examples (all probed upstream):

| Globs | `a.txt` | `sub/b.txt` | `a.log` | Why |
|---|---|---|---|---|
| `-g '*.txt'` | in | in | out | positive list, `a.log` unmatched |
| `-g '!*.log'` | in | in | out | negative-only list |
| `-g '*.txt' -g '!b.txt'` | in | out | out | later glob wins for `b.txt` |
| `-g '!b.txt' -g '*.txt'` | in | in | out | order flipped, `b.txt` back in |
| `-g '*.txt' -g '*.log'` | in | in | in | positives union |
| `-g '!*.txt' -g 'a.txt'` | in | out | out | positive present ⇒ unmatched out |
| `-g '!sub/**' -g 'sub/b.txt'` | out | in | out | re-include under excluded tree (§3) |

Special values:

- `-g ''` (empty) is a **no-op**: it matches nothing, does not count as a
  positive glob, and does not turn the list into a whitelist. (Probed:
  `-g ''` alone behaves like no glob at all.)
- `-g '!'` alone excludes everything upstream. **Subset divergence:**
  treat bare `!` as an invalid glob, exit `2`. Nobody writes it on
  purpose; erroring beats silently searching nothing. Named here so the
  `rg_diff` harness excludes it deliberately, not by accident.
- `-g '#foo'` — upstream treats a leading `#` as a gitignore-style
  comment: the glob is ignored entirely (probed: `-g '#hash.txt'` searched
  everything, including `#hash.txt`). Subset: **match upstream** — ignore
  `#`-leading globs; `\#` matches a literal leading `#`. This is cheap
  and prevents a silent whitelist surprise.

## 3. What the glob is matched against

Globbing rules are gitignore rules (upstream help, verbatim intent:
"Globbing rules match .gitignore globs").

- **No `/` in the pattern** (other than a trailing one): matches the
  **basename at any depth**. `*.txt` matches `a.txt` and `sub/deep/c.txt`;
  `b.txt` matches `sub/b.txt`. This is the case
  `tests/cases/40_glob_include.sh` already pins down.
- **A `/` anywhere else** (leading or middle): the pattern is **anchored**
  to the current working directory. The candidate path is taken relative
  to the CWD with any leading `./` stripped. Consequences, all probed:
  - `sub/*.txt` matches `./sub/b.txt` but **not** `sub/deep/c.txt`
    (`*` does not cross `/`), and not `tree/sub/y.txt` when searching
    root `tree` — for that you need `-g 'tree/sub/*.txt'`. Anchoring is
    to the CWD, **not** to the search root. This is the single most
    surprising upstream behaviour; tests must pin it (§7).
  - A leading `/` is stripped and anchors: `/a.txt` matches `./a.txt`
    only, never `sub/a.txt`.
- **Trailing `/`** makes the pattern **directory-only**: `-g '!sub/'`
  prunes the `sub` directory; `-g '!a.txt/'` does not exclude the file
  `a.txt` (probed). An include of a bare directory does **not** include
  its contents: `-g 'foo'` and `-g 'sub/'` find nothing, because every
  file under the directory is itself tested and does not match `foo`.
  Use `-g 'foo/**'` (upstream help says exactly this).
- **Directories are candidates too.** An excluded directory is pruned —
  not descended — so a later include cannot resurrect files under it:
  `-g '!sub' -g 'sub/b.txt'` finds nothing (probed), while
  `-g '!sub/**' -g 'sub/b.txt'` finds `sub/b.txt`, because `sub` itself
  was never excluded. Conversely, a directory that merely fails to match
  a positive glob is still descended (otherwise `-g '*.txt'` could never
  reach `sub/b.txt`); only the *files* are whitelisted.
- **Absolute search roots:** upstream matched `-g 'sub/*.txt'` under an
  absolute root path in probing, i.e. anchoring there is not purely
  CWD-lexical. **Subset:** basename patterns must work under absolute
  roots; anchored patterns under absolute roots are a **known divergence**
  until probed further — do not claim them, and keep them out of
  `rg_diff` until specified.

## 4. Pattern syntax (subset)

| Syntax | Meaning | Subset |
|---|---|---|
| `*` | any run of bytes within one path segment; never crosses `/` | **must** |
| `**` as a whole segment | zero or more whole segments: `**/b.txt` matches `sub/b.txt` **and** `b.txt`; `sub/**/b.txt` matches `sub/b.txt` (zero dirs) and `sub/deep/b.txt`; `foo/**` matches everything under `foo` | **must** |
| `?` | exactly one byte, never `/` | **must** |
| `[abc]`, `[a-z]` | one byte from the class / range | **must** |
| `[!abc]`, `[^abc]` | negated class (both spellings; upstream accepts both) | **must** |
| `]` as first class byte, `-` at class start/end | literal (`[]a]`, `[-a]`, `[a-]`) | **must** |
| `\x` | literal `x` (`\!`, `\#`, `\[`, `\\`, `\ ` …), inside classes too | **must** |
| `{a,b}` alternation | `-g '*.{txt,log}'` ≡ two globs in place; single level, comma-separated, no empty alternative | **must** (expand at parse time, preserving list order) |
| `**` inside a segment (`a**`, `**a`, `a/**b`) | upstream: `a**` behaves like `a*`; `**a` and `a/**b` match nothing (probed, no error) | **deferred** — treat a run of 2+ `*` inside a segment as one `*`; divergence for `**a`/`a/**b` named, excluded from `rg_diff` |
| nested `{a,{b,c}}`, empty alternative `{,c}` | upstream: nested is an error (exit `2`); empty alternative worked in 14.1.0 despite help text saying unsupported | nested → error **must**; empty alternative **deferred** (error, divergence named) |
| POSIX classes `[[:alpha:]]` | upstream supports | **deferred** (parsed as ordinary class bytes; divergence named) |
| non-ASCII names | upstream `?`/classes are character-aware; matching here is byte-wise | **subset**: byte-wise, consistent with `src/glob.prr`; `?` matches one *byte* of a UTF-8 sequence. Named divergence |

Notes against the existing code, so the implementer does not inherit
probe semantics by accident:

- `src/glob.prr` treats any run of 2+ `*` as segment-crossing and
  `a/**/b` does **not** match `a/b`. Both contradict the table above.
  Step 2 must fix the matcher (or supersede it), not just wire it to the
  CLI. Its class handling (`[!…]`/`[^…]`, first-`]` literal, `\x`
  escapes) already matches the subset; its unclosed-`[`-is-literal rule
  does not (§6).
- `src/ignore.prr` already implements gitignore anchoring, basename-at-
  any-depth, directory-only patterns, and `**`-segment zero-or-more-dirs,
  but has no character classes and leaves `!` ordering to the caller.
  The Step 2 glob decision (§2) is exactly that caller, shared with
  ignore-file handling where possible — one anchoring implementation,
  not two that drift.

## 5. Case sensitivity and `--iglob`

- `-g`/`--glob` match **case-sensitively**: `-g '*.TXT'` matches `A.TXT`
  only (probed).
- `--iglob` matches **case-insensitively**, ASCII folding only in this
  subset (consistent with Step 1 `-i`): `--iglob '*.TXT'` matches every
  `.txt` file. Unicode folding is deferred, same as `-i`.
- `--iglob` participates in the same ordered list and the same §2
  algorithm: `-g '*.txt' --iglob '!B.TXT'` excludes `sub/b.txt`;
  `-g '!*.txt' --iglob '*.TXT'` re-includes all `.txt` files (both
  probed). The `!` prefix and `#` comment rule apply to `--iglob`
  identically.
- Case folding applies to the whole pattern including classes
  (`--iglob '[A-C].txt'` matches `b.txt`); implement by folding pattern
  and candidate bytes, not by rewriting ranges.

## 6. Interaction with ignore rules, hidden, explicit paths

- **Globs override ignore logic** (upstream help: "This always overrides
  any other ignore logic"). A file excluded by `.gitignore` but included
  by `-g` is searched (`-g '*.log'` finds gitignored logs, probed); a
  file whitelisted by `.gitignore` but excluded by `-g` is not searched.
  Precedence order for a recursive candidate, highest first:
  explicit path (§ below) → `-g`/`--iglob` decision → ignore files →
  hidden/binary defaults. Where §2 says "no glob matched", the decision
  falls through to ignore/hidden rules **only** in the negative-only-list
  case; with a positive list present, unmatched is out, full stop.
- **Hidden files:** an include glob whitelists a hidden *file*:
  `-g '*.txt'` searches `.hidden.txt` (probed). A hidden *directory* is
  rescued only if a glob matches the directory itself or everything:
  `-g '.hiddenDir/**'` alone finds nothing (the directory is pruned
  before its contents are tested), while `-g '**'` and
  `-g '.hiddenDir' -g '.hiddenDir/**'` do search it (all probed).
  Subset must reproduce this asymmetry; it falls out of §3 directory
  pruning if hidden-pruning is applied per-directory before descent and
  a glob match on the directory overrides it.
- **Explicitly named files bypass globs entirely** (upstream: "File
  paths specified on the command line override glob and ignore rules"):
  `rg -g '!*.txt' needle a.txt` and `rg -g '*.log' needle a.txt` both
  search `a.txt` (probed). Same for stdin (`-` or piped): globs never
  filter stdin. An explicitly named *directory* is descended, and globs
  apply to its contents normally.
- Binary-file skipping is unaffected by globs: `-g` can include a binary
  file by name, but the Step 1/2 binary rule still decides whether its
  lines print. (Upstream likewise needs `-a`/`--text` for that.)

## 7. Errors and exit codes

| Case | Upstream | Subset |
|---|---|---|
| missing value (`-g` last) | exit `2`, stderr | **must** match |
| unclosed class `-g '['`, `-g '[]'`, `-g '[!]'` | exit `2`: `error parsing glob '[': unclosed character class` | **must** exit `2` before searching; exact wording need not match, but must name the offending glob |
| unclosed alternation `-g '{a,b'`, nested `-g '{a,{b}}'` | exit `2` | **must** exit `2` |
| dangling escape `-g 'a\'` | exit `2`: `dangling '\'` | **must** exit `2` (note: `src/glob.prr` currently treats trailing `\` as literal — fix) |
| reversed range `-g '[z-a]'` | exit `2`: `invalid range; 'z' > 'a'` | **must** exit `2` |
| bare `-g '!'` | excludes everything, exit `1` | **divergence:** exit `2` (§2) |
| glob matches no file | empty output, exit `1` (plain no-match) | **must** match — never an error |
| matches found / none / error | `0` / `1` / `2`, `2` wins over matches | unchanged from Step 1 contract |

## 8. Acceptance tests

`tests/cases/40_glob_include.sh` already covers the basename-whitelist
core (`-g '*.txt'` at every depth, `-n`/`-l`/`-c` shapes, no-match exit
`1`, `tricky.txt.log` suffix trap). Step 2 is not done until cases also
pin, at minimum:

1. Exclude-only list (`-g '!*.log'` searches everything else) and
   last-match-wins in both orders (§2 table rows 3–4).
2. Anchoring: `sub/*.txt` vs `sub/deep/c.txt`; `/a.txt` vs `sub/a.txt`;
   CWD-anchoring with a named root (`-g 'tree/sub/*.txt'` works,
   `-g 'sub/*.txt'` with root `tree` finds nothing).
3. `**` zero-directory cases: `**/a.txt` at top level, `sub/**/b.txt`
   matching `sub/b.txt`; `foo` finds nothing, `foo/**` finds contents.
4. Directory pruning vs re-include: `-g '!sub' -g 'sub/b.txt'` (nothing)
   vs `-g '!sub/**' -g 'sub/b.txt'` (found); `-g '!a.txt/'` (file kept).
5. Syntax: `?`, `[a-c]`, `[!a]` and `[^a]`, `*.{txt,log}`, `\!bang.txt`,
   `\#hash.txt`, `-g '#comment'` no-op, `-g ''` no-op.
6. `--iglob` case folding and mixed `-g`/`--iglob` ordering (§5 examples).
7. Overrides: gitignored file included by `-g`; `.hidden.txt` included by
   `-g '*.txt'`; `.hiddenDir/**` alone finds nothing; explicit file and
   stdin bypass globs.
8. Errors: missing value, `[`, `{a,b`, `a\`, `[z-a]` → exit `2`, empty
   stdout; glob matching nothing → exit `1`.

Each case runs against upstream `rg` in the `rg_diff` harness where the
subset claims parity; the named divergences (bare `!`, `**a`/`a/**b`,
empty alternation, POSIX classes, byte-wise `?`, anchored globs under
absolute roots, flags-after-pattern) are excluded there explicitly, with
a comment citing this file — excluded by decision, not by omission.

## 9. Out of scope for Step 2 (named, not silent)

`--glob-case-insensitive`, `--pre-glob` (needs `--pre`, Step 5 candidate),
glob interaction with `-t`/`-T` type filters beyond "both filters must
pass" (types are their own Step 2 spec), Unicode case folding in
`--iglob`, and Windows path-separator handling (targets are Linux until
Pirbaba's other targets are run-verified).
