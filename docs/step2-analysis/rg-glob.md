# Step 2 analysis — `rg -g/--glob` (and `--iglob`) semantics

> **Status: analysis only.** Step 1 has no `-g` CLI filtering
> (`docs/PARITY.md`: `missing`); `src/glob.prr` is an internal matcher
> probe, not CLI parity. Nothing here is a working claim until CI is
> green on the exact commit that implements it.
>
> **Sources, and a version warning.** Behaviour was probed empirically
> against the local `rg 14.1.0` on fixture trees (2026-12-20,
> `--files --sort path` for deterministic file sets, plus plain search
> where exit codes/output shape matter), and cross-checked against the
> upstream reference clone at `~/workspace/ripgrep-ref`
> (`crates/core/flags/{defs,hiargs}.rs`, `crates/ignore/src/{overrides,
> gitignore,dir,walk}.rs`, `crates/globset/src/{lib,glob}.rs`,
> `GUIDE.md`, `tests/{misc,regression}.rs`). That clone's
> `Cargo.toml` says version **16.0.0** — newer than the probed binary,
> and CI installs ripgrep from apt unpinned
> (`.github/workflows/ci.yml`), so the CI oracle version is whatever
> the runner image ships. Where 14.1.0 and the reference source
> disagree, this file says so explicitly (§8). Pick one oracle version
> and pin it before claiming parity; do not silently average them.
>
> **Correction to `docs/step2/parity-glob.md`.** That spec (§1, §5)
> states `-g` and `--iglob` interleave in one ordered list. They do
> not upstream: all `-g` globs are registered first, then all
> `--iglob` globs, regardless of command-line order (§5, probed).
> Its §4 claims about `**a`/`a/**b` matching nothing and POSIX
> classes being supported are also wrong for 14.1.0 (§4, §8), and its
> §9 "both filters must pass" for `-t`/`-T` is wrong upstream (§6).
> Implementers: follow this file on those points, or name the
> divergence deliberately.

## 1. The one-sentence model

`-g` is not a file-name filter bolted onto search. It is an
**override matcher** built from gitignore-style globs, consulted for
**every directory entry during the walk** (files and directories),
with the **highest precedence** of any ignore logic, where a plain
glob means *include*, a `!`-prefixed glob means *exclude*, the
**last matching glob wins**, and the presence of any include glob
turns the whole list into a whitelist (unmatched files are out).
Almost every surprising behaviour below falls out of those clauses:
directory entries being candidates, pruning, and whitelist-by-default.

Upstream construction, for orientation: CLI flags collect two string
lists (`globs`, `iglobs`); `hiargs::globs()` feeds them into
`ignore::overrides::OverrideBuilder` rooted at the **current working
directory**; `Override` is a thin inversion layer over a `Gitignore`
matcher (hence gitignore glob rules, and hence `!` meaning the
opposite of gitignore: in an override, `!` excludes). The walker
checks overrides before ignore files, types, and hidden filtering
(`crates/ignore/src/dir.rs: matched()`, `walk.rs` "Ignore rules").

## 2. CLI surface

| Form | Notes (probed / source) |
|---|---|
| `-g GLOB`, `--glob GLOB`, `--glob=GLOB` | repeatable; order among `-g`s preserved |
| `-gGLOB` (attached) | `-g'*.rs'` works; in a short-flag bundle `-g` consumes the rest of the token: `-ng '*.rs'` = `-n` + glob `*.rs`, but `-gn '*.rs'` = glob `n`, pattern `*.rs` (regex error, exit 2) |
| `-g '-foo*'` | a value starting with `-` is consumed as the value, not parsed as a flag |
| `--iglob GLOB`, `--iglob=GLOB` | no short form; case-insensitive (§5); ordering quirk in §5 |
| `--glob-case-insensitive` / `--no-glob-case-insensitive` | makes every `-g` behave as `--iglob`; last toggle wins; present in 14.1.0 |
| `-G GLOB`, `--glob-not GLOB` | **not in 14.1.0** (`rg --help` has no such flag); exists in the 16.0.0 reference source as sugar for `-g '!GLOB'`, with `-G '!foo'` un-negating to an include. Step 2 scope (`docs/ROADMAP.md`) names only `-g/--glob` + `--iglob`; adding `-G` is a deliberate extra, not parity with the probed oracle |
| missing value (`rg -g`, `rg --glob`) | exit `2`, stderr `rg: missing value for flag -g: …`, no search |
| flags after pattern/paths | upstream accepts interspersed flags (`rg needle a.rs -g '!*.rs'` parses; the explicit file still bypasses, §6). Step 1's contract is flags-before-pattern (`docs/CLI.md`); keeping that is a named divergence, already recorded in `parity-glob.md` §1 |

Validation timing: all globs are compiled before the walk starts, so
an invalid glob (§7) aborts with exit `2` and **no partial output**,
even if earlier globs were fine.

## 3. Normalisation: from CLI string to matcher glob

Each `-g` value goes through the gitignore-line pipeline
(`GitignoreBuilder::add_line`) before glob compilation. In order:

1. **Comment / empty:** a value starting with `#` is a comment and is
   dropped entirely (`-g '#hash.rs'` searched everything the ignore
   rules allowed — it did not whitelist `#hash.rs`). An empty value
   `-g ''` is likewise a no-op: it matches nothing, does not count
   as an include glob, and does not create a whitelist. `\#` and `\!`
   at the start escape to literal leading `#` / `!`
   (`-g '\!bang.rs'` matched the file `!bang.rs`).
2. **Trailing spaces** are trimmed unless escaped (gitignore rule):
   `-g 'sp ace.rs '` matched `sp ace.rs`.
3. **Negation:** a leading `!` marks the glob *exclude* and is
   stripped. (In gitignore terms this sets "whitelist", and the
   override layer inverts the verdict — the double inversion is why
   reading `overrides.rs` alone confuses; net effect is simply:
   `!` = exclude.)
4. **Directory-only:** a trailing `/` marks the glob directory-only
   and is stripped: `-g '!a.rs/'` does **not** exclude the file
   `a.rs`; `-g '!build/'` prunes the `build` directory.
5. **Anchoring:** a leading `/` is stripped and anchors the glob to
   the CWD. Otherwise, if the remaining pattern contains **no `/`
   at all**, it is rewritten with a `**/` prefix — i.e. it matches
   the basename at any depth (`*.rs`, `a.rs` match at every level).
   If it contains a `/` anywhere else, it is anchored as-is
   (`src/*.rs` matches `src/lib.rs`, not `src/sub/deep.rs`, not
   `tree/src/lib.rs`).
6. **`/**` suffix:** a glob ending in `/**` gets `/*` appended
   internally, so `foo/**` matches everything *inside* `foo` but
   not `foo` itself. This is why `-g 'foo'` and `-g 'foo/**'` are
   different tools: the first whitelists the directory entry only
   and finds nothing (every file under it is itself tested and
   fails the whitelist); the second whitelists the contents.
   Upstream help says exactly this ("if you only want to search in
   a particular directory `foo`, `-g foo` is incorrect … use
   `-g 'foo/**'`").

Traps inside the pipeline:

- **Anchoring is decided on the whole raw glob, before `{a,b}`
  expansion.** `-g '{src/lib.rs,c}'` matched `src/lib.rs` and
  top-level `c`, but **not** `src/c`: the raw glob contains a `/`,
  so both alternatives are anchored. An implementer who expands
  alternates first and then anchors per-alternative gets `src/c`
  wrong. Same for negation/dir-only: they apply to the whole glob.
- **No path normalisation of the pattern.** `-g './src/lib.rs'`,
  `-g 'src//lib.rs'`, `-g 'src/./lib.rs'`, `-g 'src/../a.rs'` all
  matched nothing. Segments are literal.
- **Bare `!` / `/`:** in 14.1.0, `-g '!'` excluded everything
  (exit 1, no output) and `-g '/'`, `-g '//'` matched nothing.
  The reference source has since added a guard making a bare `!`
  (or `/`) a no-op, with a comment explaining the old behaviour
  compiled to a match-everything glob. Version-dependent; §8.
  `parity-glob.md` §2 proposes exit `2` for bare `!` as a named
  divergence — defensible, but it matches neither version.

## 4. Pattern syntax (after normalisation)

Compiled by `globset` with `literal_separator(true)`,
`backslash_escape(true)`, `allow_unclosed_class(false)` for
overrides. Matching is over the candidate path (§6), anchored at
both ends (full-path match of the normalised glob).

| Syntax | Meaning |
|---|---|
| `*` | any run of characters **within one segment**; never crosses `/`. `*.rs` (→ `**/*.rs`) matches at any depth; `src/*.rs` does not reach `src/sub/` |
| `**` as a whole segment | `**/x` = `x` at any depth including top level (`**/a.rs` matched `a.rs`); `x/**` = everything under `x`, not `x`; `a/**/b` = zero or more directories (`src/**/lib.rs` matched `src/lib.rs`) |
| `**` inside a segment | **not** an error and **not** segment-crossing: it degrades to two ordinary `*`s. Probed 14.1.0: `**a.rs` matched `a.rs`, `a**.rs` matched `a.rs`, `src/**b.rs` matched `src/lib.rs`. (Reference `glob.rs: parse_star` does the same.) |
| `*` or `**` alone | matches **everything**, directories included: `-g '*'` and `-g '**'` listed hidden and ignore-excluded files too, because every entry is whitelist-matched (§6). `*` normalises to `**/*` |
| `?` | exactly one character, never `/` (`?.rs` matched `a.rs` and `deep/a/b/c.rs`, nothing longer) |
| `[abc]`, `[a-z]` | one character from the set/range; never `/` — a positive class containing `/` has the `/` filtered out, a negated class implicitly excludes `/` |
| `[!abc]`, `[^abc]` | negated class; **both** spellings work (`[!a].rs` and `[^a].rs` both matched `1.rs`, `c.rs`, not `a.rs`) |
| `[]a]`, `[-a]`, `[a-]` | `]` first, `-` at either end: literal. `[]a].rs` and `[a-].rs` both matched `a.rs` |
| `[[]`, `[]]` | class-notation escaping: `-g '[[]br[]].rs'` matched the file `[br].rs` |
| `\x` | literal `x`, inside classes too (`star\*.rs` matched `star*.rs`). Before a non-meta character the backslash is dropped. A trailing lone `\` is an **error** (§7), not a literal |
| `{a,b}` | alternation, arbitrary glob fragments: `*.{rs,py}`, `{src,deep}/**/*.rs` both work. Equivalent to splicing the alternatives into the glob list **at that position**, sharing the glob's negation/case/anchoring (§3 trap) |
| `{a,{b,c}}` nested | **error in 14.1.0** (`nested alternate groups are not allowed`, exit 2); supported in the reference source (§8) |
| `{,c}` / `{c,}` empty alternative | help text says unsupported, but 14.1.0 accepted it and the empty alternative simply never matched (`*.{rs,}` ≡ `*.rs`, did not degrade to `*.`) |
| `[[:alpha:]]` POSIX classes | **not supported in 14.1.0**: `[[:alpha:]].rs` and `[[:digit:]].rs` matched nothing (parsed as ordinary class bytes). The reference `globset` documents ASCII POSIX classes as supported (§8) |
| non-ASCII | upstream matching is character-aware (globset compiles to a Unicode-aware regex over the path); a byte-wise matcher makes `?` consume one *byte* of a UTF-8 sequence. Named subset divergence if Step 2 stays byte-wise, consistent with `src/glob.prr` |

## 5. Decision algorithm and precedence among globs

For each candidate entry (file or directory) reached by the walk:

1. Find the **last** glob, in registration order, that matches it.
   Include → in; exclude (`!`) → out. The decision is final:
   no ignore file, type filter, or hidden rule is consulted (§6).
2. If **no** glob matches:
   - candidate is a **file** and at least one include glob exists
     anywhere in the list → **out** (whitelist default);
   - candidate is a **directory** → **no decision**; fall through
     to ignore/hidden rules, and if not pruned there, descend.
     This asymmetry is load-bearing: it is what lets `-g '*.rs'`
     descend into `src/` (unmatched directory) to find `src/lib.rs`,
     while unmatched files are excluded;
   - only exclude globs exist → no decision; fall through (an
     exclude-only list is a blacklist).

Worked consequences, all probed:

| Globs | Result | Why |
|---|---|---|
| `-g '*.rs'` | `.rs` files at all depths, incl. hidden `.dot.rs` | whitelist; hidden file itself matched |
| `-g '!*.rs'` | everything else | blacklist |
| `-g '*.rs' -g '!*.rs'` | nothing, exit 1 | last match wins |
| `-g '!*.rs' -g '*.rs'` | all `.rs` | order flipped |
| `-g '!deep/**' -g '*.rs'` | deep `.rs` still excluded | `deep/a` directory matches `!deep/**` and is **pruned**; the later include never sees the files under it |
| `-g '!src' -g 'src/lib.rs'` | nothing | `src` pruned |
| `-g '!src/**' -g 'src/lib.rs'` | `src/lib.rs` found | `src` itself never excluded; file's last match is the include |
| `-g 'src'` | nothing | directory whitelisted, contents unmatched → whitelist default excludes them |
| `-g 'build/'` | nothing | dir-only include, same reason |

**The `--iglob` ordering quirk (probed, and visible in
`hiargs::globs()`).** Registration order is: every `-g` glob in
command-line order, then every `--iglob` glob in command-line
order. Interleaving on the command line is lost. Proof:

- `--iglob '!*.rs' -g '*.rs'` → **nothing** (the earlier `--iglob`
  exclude wins over the later `-g` include);
- `--iglob '*.rs' -g '!*.rs'` → **all `.rs`** (the earlier
  `--iglob` include wins over the later `-g` exclude).

`--iglob` is otherwise identical to `-g` (negation, anchoring,
dir-only, comment rule) except case-insensitive matching of the
whole pattern, directory segments and classes included
(`--iglob 'SRC/*.RS'` matched `src/lib.rs`; `-g 'SRC/*.rs'`
matched nothing). `-g` is case-sensitive (`-g '*.HTML'` matched
`a.HTML`; `-g '*.html'` would not). `--glob-case-insensitive`
flips all `-g` globs to insensitive; it does not affect the
registration-order quirk.

Step 2 decision needed: replicate the quirk (cheap: keep two lists,
evaluate `-g` list then `--iglob` list, last match across both) or
diverge with true interleaving. Replicating is the parity claim;
diverging must be named in `docs/PARITY.md` and excluded from
`rg_diff`. What is not acceptable is `parity-glob.md`'s current
state: claiming interleaving as if it were upstream behaviour.

## 6. What candidates are matched against, and interaction with everything else

**Candidate path.** The path as walked, made relative to the CWD:
leading `./` stripped; an absolute candidate under the CWD has the
CWD prefix stripped; a relative candidate keeps its form
(`../rg-glob-probe/src/lib.rs` is matched as exactly that, so
`-g 'src/*.rs'` fails under root `../rg-glob-probe/src` while
`-g '../rg-glob-probe/src/*.rs'` works). Anchoring is to the
**CWD, not the search root**: searching root `tree`,
`-g 'sub/*.rs'` found nothing and `-g 'tree/sub/*.rs'` worked;
searching `./src`, `-g 'src/*.rs'` worked; searching the absolute
path of `src` from its parent, `-g 'src/*.rs'` worked. An
absolute *pattern* never works: the leading `/` is stripped in
normalisation (§3), so `-g '/tmp/.../src/*.rs'` matched nothing
from any CWD. Basename globs (no `/`) are immune to all of this,
which is why the common `-g '*.rs'` case feels root-relative.

**Precedence** (highest first), per `dir.rs: matched()` /
`matched_dir_entry()` and probing:

1. **Explicit command-line paths bypass globs entirely.**
   `rg needle -g '!*.rs' a.rs` and `rg needle -g '*.py' a.rs`
   both searched `a.rs`; `--files -g '*.rs' src/lib.rs a.py`
   listed both. (Walker: depth-0 entries are never skipped.)
   An explicitly named *directory* is descended and globs apply
   to its contents normally — naming `build` explicitly plus
   `-g '*.rs'` searched `build/out.rs` even though `build/` was
   ignore-excluded. Stdin is never glob-filtered
   (`echo needle | rg -g '!*.rs' needle` matched).
2. **Glob override decision** (§5), if any glob matched, or the
   whitelist default fired for a file.
3. **Ignore files** (`.ignore`, `.gitignore`, …) — only reached
   when the override made no decision.
4. **Type filters** `-t`/`-T` — likewise. Note the consequence:
   a glob include **beats** a type exclude. Probed:
   `-g '*.rs' -Trust` still searched all `.rs`;
   `-g '*.py' -trust` still searched `a.py`. "Both filters must
   pass" is not upstream behaviour.
5. **Hidden** filtering — only if nothing above whitelisted the
   entry.

**The pruning caveat — "overrides any other ignore logic" is only
true for entries the walk actually reaches.** A directory pruned
by an earlier decision is never descended, so its children are
never glob-tested:

- With `.ignore` containing `build/`: `-g 'build/**'` found
  **nothing** (the `build` directory itself matches no glob →
  no override decision → ignore rule prunes it). Adding
  `-g 'build'` (either order) rescued it: the directory is
  whitelist-matched, descended, and contents match `build/**`.
- Same shape for hidden: `-g '.hidden/**'` and
  `-g '.hidden/*.rs'` found nothing; `-g '.hidden' -g '.hidden/**'`
  found `.hidden/h.rs`. But a hidden *file* needs no rescue:
  `-g '*.rs'` searched `.dot.rs`, because the file entry itself
  is whitelist-matched before the hidden check.
- A gitignored/ignored *file* is rescued directly:
  `-g '*.py'` searched `a.py` despite `.ignore` excluding it.
- Conversely `-g '*'` / `-g '**'` rescue everything, because
  every directory entry is whitelist-matched and descended.

So the implementable rule is per-entry, top-down: decide each
directory before descending; a whitelist match on the directory
is the only way past an ignore/hidden prune. Any design that
collects all files first and filters afterwards (Step 1's
`collect_dir` shape) must reproduce this exactly — in particular
it must **not** resurrect children of a pruned directory just
because a glob would have matched them, and it must still descend
unmatched-but-unpruned directories under a whitelist.

**Binary files:** globs decide *whether a file is a candidate*;
binary detection still decides whether its lines print. Including
a binary file by glob does not make it text (upstream needs
`-a`/`--text`).

**Symlinks:** not probed here; glob matching applies to the entry
path as walked, and Step 2's symlink scope is its own spec.
Do not claim `-g` + `--follow` interaction parity unprobed.

## 7. Errors and exit codes

Invalid globs are usage errors: message on stderr naming the glob,
exit `2`, no search, no stdout. Probed 14.1.0 messages:

| Input | stderr (abridged) |
|---|---|
| `-g '[abc'` | `error parsing glob '[abc': unclosed character class; missing ']'` |
| `-g '{a,b'` | `error parsing glob '{a,b': unclosed alternate group; missing '}' …` |
| `-g '*.{rs,{py,html}}'` | `error parsing glob …: nested alternate groups are not allowed` |
| `-g '[z-a].rs'` | `error parsing glob '[z-a].rs': invalid range; 'z' > 'a'` |
| `-g 'foo\'` | `error parsing glob 'foo\': dangling '\'` |
| `-g` (missing value) | `missing value for flag -g: …` |

Not errors: `-g 'a}b'` (unmatched `}` is literal in 14.1.0;
matched nothing, exit 1 — the reference source has an
`UnopenedAlternates` error kind, so check the oracle), empty
alternatives, `**` inside a segment, globs matching no file
(plain no-match: empty output, exit `1`). Exit-code contract is
otherwise Step 1's: `0` match, `1` no match, `2` error, `2` wins.

Exact stderr wording need not match upstream, but the exit code,
empty stdout, and naming the offending glob should; `rg_diff`
compares stdout/exit, so wording is free unless a case pins it.

## 8. Version skew: 14.1.0 (probed) vs reference source (16.0.0)

| Behaviour | 14.1.0 | Reference source |
|---|---|---|
| `-G` / `--glob-not` | absent | present, sugar for `-g '!…'` |
| nested `{a,{b,c}}` | error, exit 2 | supported (`NestedAlternates` deprecated; depth cap instead) |
| POSIX classes `[[:alpha:]]` | not supported (literal class bytes) | supported, ASCII definitions |
| bare `-g '!'` | excludes everything | no-op (guard added) |
| `-g 'a}b'` | literal, no error | `UnopenedAlternates` error kind exists in globset |
| empty alternative `{,c}` | accepted, never matches | accepted, filtered out unless `empty_alternates` enabled (help text still says unsupported in both) |
| core model (§§1, 3, 5, 6) | as probed | same construction in source; no contradiction found |

CI's apt-installed `rg` decides which column `rg_diff` enforces.
Until the version is pinned and recorded, every `-g` parity claim
should name its oracle. The roadmap gate ("ignore/glob/type parity
vs upstream, including cases we still get wrong") needs that name.

## 9. Gap map against the current Pirbaba code

- **`src/main.prr`** — no `-g` parsing at all: `parse_args` knows
  `-n -i -F -c -l` and a few long forms, flags-before-pattern only,
  combined shorts iterate byte-by-byte (a `-g` value form needs the
  consume-rest-of-token / consume-next-arg logic of §2).
  `collect_dir` prunes hidden entries by name and collects files
  for later sorting/searching; `glob` and `ignore` are imported
  but never called. The per-entry top-down decision of §6 has to
  be wired into `collect_dir` (decide directory → descend or
  prune; decide file → collect or skip), including the
  explicit-path bypass (depth-0 entries: the roots handed to
  `run_search` are explicit, their children are not) and the
  CWD-relative candidate construction (§6) — Step 1 paths are
  `root/name/…` joins, which coincide with the candidate only
  when the root is given relative to the CWD without `./`.
  Getting the CWD itself needs a syscall probe (`getcwd`, 79) —
  std surface unknown; log as a Pirbaba problem if absent rather
  than faking anchoring.
- **`src/glob.prr`** (`glob_match`) — closest matcher, wrong in
  load-bearing places: any run of 2+ `*` crosses `/` (upstream:
  only a whole-segment `**` does; `a**b` stays in-segment), and
  `a/**/b` does **not** match `a/b` (upstream: zero directories
  allowed). Unclosed `[` is literal (upstream override: error);
  trailing `\` is literal (upstream: error); no `{a,b}`; no
  case-insensitive mode; class handling (`[!…]`/`[^…]`, first-`]`
  literal, ranges, `\x`) already matches §4. Recursive
  backtracking per `*` is exponential on adversarial patterns
  (`*a*a*a*…b` vs long names) — upstream compiles to a regex;
  Step 2 should at minimum bound or memoise, since pattern and
  path are both user-controlled.
- **`src/ignore.prr`** (`ignore_match`) — already implements the
  gitignore anchoring/basename/dir-only/`**`-segment rules and
  parent-prefix matching, but has no character classes, no
  alternates, and leaves `!` ordering to the caller. The §5
  decision loop is exactly that caller. One anchoring
  implementation shared by ignore files and `-g` is the right
  shape; two that drift is how §3's traps get reintroduced.
  Note its parent-prefix rule ("matching a parent directory
  ignores everything under it") is ignore-file semantics, **not**
  `-g` semantics: for `-g`, `foo` must not match `foo/bar`
  (§3.6). Do not reuse that clause for overrides.
- **`src/st2_globmatch.prr`** — Step 2 selftest model with only
  `*`/`?`, where `**` explicitly does not cross `/`. That
  contradicts both `glob.prr` and upstream whole-segment `**`.
  Three matchers, three `**` semantics: Step 2 must converge on
  one (§4) and make the selftests assert it, or the probes will
  keep passing while the CLI diverges.
- **`src/case.prr`** — ASCII `case_fold`/`case_eq` exist, enough
  for `--iglob` ASCII folding (fold pattern and candidate bytes;
  do not rewrite class ranges). Unicode folding is a named
  divergence, same as Step 1 `-i`.
- **State/constraints** (`docs/ARCHITECTURE.md`, roadmap): no
  mutable globals, ≤6 argument words, small functions. The glob
  list fits the existing state-buffer pattern: new `G` offsets
  for two lists (or one list + kind flag, evaluated `-g`s first
  per §5) of records `(ptr, len, flags)` where flags carry
  exclude / icase / dir-only / anchored; argv pointers live for
  the whole run, but normalisation (§3) rewrites the pattern, so
  store the normalised copy, validated once at parse time.
  Alternate expansion happens at parse time into extra records
  sharing flags — with anchoring decided pre-expansion (§3).

## 10. Acceptance tests Step 2 owes for `-g`

`tests/cases/40_glob_include.sh` pins only the basename-whitelist
core. Before Gate 2 can claim glob parity, cases (each mirrored
in `rg_diff` against the pinned oracle, divergences excluded by
comment citing this file) must pin at minimum:

1. Exclude-only list; last-match-wins in both orders; whitelist
   default; `-g ''` and `-g '#comment'` no-ops.
2. Anchoring: `src/*.rs` vs `src/sub/…`; `/a.rs` vs `sub/a.rs`;
   CWD-not-root (`tree` root, `sub/*.rs` empty, `tree/sub/*.rs`
   hits); `./src` root; `../` root; absolute root under CWD.
3. `**`: `**/a.rs` at top level, `src/**/lib.rs` zero-directory,
   `foo` empty vs `foo/**` contents, `**a.rs`/`src/**b.rs`
   in-segment degradation.
4. Pruning: `!src` + `src/lib.rs` (empty) vs `!src/**` +
   `src/lib.rs` (hit); `!deep/**` before `*.rs` (still excluded);
   dir-only `!a.rs/` keeps the file.
5. Syntax: `?`, `[a-c]`, `[!a]` and `[^a]`, `[]a]`, `*.{rs,py}`,
   `{src/lib.rs,c}` anchoring trap, `\!bang.rs`, `\#hash.rs`,
   trailing-space trim.
6. `--iglob` folding incl. directory segments; the §5 ordering
   quirk in both directions (or the named divergence).
7. Interactions: ignored file rescued by `-g`; ignored/hidden
   directory **not** rescued by `dir/**` alone, rescued by
   `dir` + `dir/**`; hidden file rescued by `*.rs`; explicit
   file and stdin bypass; explicit directory contents filtered;
   `-g` include beats `-T` (if types land in the same step).
8. Errors: missing value, `[abc`, `{a,b`, `[z-a]`, `foo\` →
   exit 2, empty stdout; no-match glob → exit 1.

## 11. Out of scope / open decisions

- `--pre-glob` (needs `--pre`), `RIPGREP_CONFIG_PATH` glob
  injection, Windows separators — not Step 2.
- Decisions for the gate: oracle version pin (§8); replicate or
  diverge on the `--iglob` ordering quirk (§5); bare `!`
  behaviour (§3); `-G`/`--glob-not` and `--glob-case-insensitive`
  in or out (§2); byte-wise vs character-wise `?`/classes (§4).
