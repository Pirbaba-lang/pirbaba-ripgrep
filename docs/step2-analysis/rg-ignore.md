# Step 2 analysis — ripgrep ignore-file semantics

> **Status: analysis only.** This file defines what upstream `rg` does
> and where the current Pirbaba code stands against it. Nothing here is
> a working claim: written is not working, and every behaviour below
> stays unverified until CI is green on the exact commit.
>
> **Sources.** Behaviour was probed empirically against the local
> `rg 14.1.0` on fixture trees (2026-12-20, `--files --sort path` for
> deterministic file sets, `HOME`/`XDG_CONFIG_HOME` pointed at the
> fixture so global rules could not leak in), and cross-checked
> against the upstream reference clone at `~/workspace/ripgrep-ref`
> (`crates/ignore/src/dir.rs` `matched()` / `matched_ignore()`,
> `crates/ignore/src/gitignore.rs`, `crates/core/flags/hiargs.rs`).
> That clone's `Cargo.toml` says version **16.0.0** — newer than the
> probed binary — and CI installs ripgrep from apt unpinned, so the
> CI oracle version is whatever the runner image ships. Where the
> probed binary and the reference source could disagree, this file
> says so; pin one oracle version before claiming parity.
>
> **Corrections to `docs/step2/parity-gitignore.md`.** That note is
> partly stale and partly wrong, and implementers should follow this
> file where they conflict:
>
> 1. Its header says `src/main.prr` does not call `ignore_match` and
>    does not parse `--no-ignore`. That is no longer true of the tree
>    as read for this analysis: `load_ignores` / `ign_decision` are
>    wired into `collect_dir`, and `--no-ignore` / `--hidden` are
>    parsed (flag bits 1024 / 512). The subset it defines is still the
>    right scope statement; its "not implemented" framing is not.
> 2. Its §4 precedence ("shallower before deeper; within one
>    directory `.gitignore` before `.ignore`") describes a single
>    merged rule list. Upstream precedence is **by file type first,
>    then by depth within that type** (§3 below): a shallow
>    `.rgignore` beats a deeper `.ignore`, and a shallow `.ignore`
>    beats a deeper `.gitignore` (both probed). The note's model
>    gives the opposite answer in those cases.
> 3. Its §2 says `.git` gets "no special casing beyond being a hidden
>    directory" and leaves `--hidden`/`--no-ignore` interaction
>    untested. Probed upstream: `--hidden --no-ignore` (and `-uuu`)
>    **does** descend into `.git` (§5). The current Pirbaba code
>    matches that combination; the note just doesn't say so.
> 4. Its §4 upstream chain puts `--ignore-file` lowest, which is
>    correct — but `rg --help` says those patterns "are applied after
>    the patterns found in .gitignore, .rgignore and .ignore", which
>    reads as highest. Probed: lowest wins the argument (§3). Do not
>    "fix" the note from the help text.

## 1. The one-sentence model

Ignore handling is not a filter over a collected file list. It is a
**per-entry decision made during the walk**, for files and
directories alike, where each directory carries a stack of matchers
(one per ignore-file type per ancestor directory), the decision is
the first non-empty answer in a fixed type-precedence order, an
ignored directory is **pruned** (never descended, its own ignore
files never read), and a whitelist (`!`) answer can additionally
resurrect a hidden entry. Almost every surprising behaviour below
falls out of those clauses: pruning vs negation, type-before-depth
precedence, and hidden whitelisting.

Upstream shape, for orientation: `crates/ignore/src/dir.rs` builds an
`Ignore` node per directory, linked to its parent; each node holds
separate matchers for `.rgignore` (custom ignore filenames),
`.ignore`, `.gitignore`, `.git/info/exclude`, plus shared explicit
(`--ignore-file`) and global-gitignore matchers. `matched()` checks
`-g` overrides first (highest, see `rg-glob.md`), then
`matched_ignore()`, then file types. The walker consults it for
every entry before descending.

## 2. Which files are read, and when

| Source | Read when | Notes (probed / source) |
|---|---|---|
| `.rgignore` | always (unless `--no-ignore` / `--no-ignore-dot`) | ripgrep-specific; highest ignore-file precedence. No git repo needed. |
| `.ignore` | always (unless `--no-ignore` / `--no-ignore-dot`) | No git repo needed (probed). |
| `.gitignore` | only inside a git repository, by default | Probed: a `.gitignore` with `*.log` and no `.git` anywhere is **ignored as a file** — `b.log` and `sub/c.log` are listed. `--no-require-git` makes it apply. A `.git` directory (even just `.git/HEAD`) in the tree turns it on. |
| `.git/info/exclude` | inside a git repository | Per-repository, not per-directory. |
| Global gitignore | inside a git repository | `core.excludesFile`, defaulting to `$XDG_CONFIG_HOME/git/ignore` (probed via fixture `HOME`). |
| `--ignore-file PATH` | when given, repeatable | Patterns matched relative to the **current working directory**, not the search root. Lowest precedence (§3). Not disabled by `--no-ignore`; only `--no-ignore-files` disables it (both probed). |
| Parent-directory files | by default | Rules above the search root apply: searching `sub/` from the parent still honours the parent's `.ignore` (probed: `sub/keep.log` dropped, `sub/c.log` rescued by `sub/.ignore`), and running inside `sub/` with no path argument honours the parent's `.ignore` too. `--no-ignore-parent` turns this off. For `.gitignore`, ascent stops at the repository root (`saw_git` in `matched_ignore()`): a `.gitignore` above the repo root does not apply. |

Further reading rules:

- A rule file's patterns are relative to the directory containing
  that file (for `--ignore-file`, relative to the cwd). Nested files
  apply only under their own directory.
- Ignore files inside a pruned directory are never read — the
  directory is not descended into. This is what makes §4's negation
  limit real.
- Rule files are read even though their names are hidden; reading
  does not depend on `--hidden`. Whether `.ignore` itself is
  *searched* is the separate hidden rule: skipped by default,
  listed with `--hidden`/`-uu` (probed) unless a rule excludes it.
- Git tracking is irrelevant: a tracked file matching a rule is
  still skipped. No git index is consulted.
- `.git` may be a file (worktrees/submodules); upstream checks for a
  `.git` entry, not specifically a directory. The 16.0.0 reference
  also recognises `.jj` (Jujutsu) as a VCS marker (`has_jj` in
  `dir.rs`); whether 14.1.0 does was not probed — do not assume it.

## 3. Precedence: type first, then depth, then line

The decision for one path, upstream (`matched_ignore()` in
`dir.rs`, confirmed by probes):

1. `-g`/`--iglob` overrides decide first, above everything here
   (probed both ways: `-g b.log` resurrects an ignored file;
   `-g '!b.log'` excludes a whitelisted one). See `rg-glob.md`.
2. Otherwise the first of these layers that has **any** matching
   rule decides, highest to lowest:
   `.rgignore` → `.ignore` → `.gitignore` → `.git/info/exclude` →
   global gitignore → `--ignore-file`.
3. **Within one layer**, the deepest directory whose file matches
   decides; shallower files in the same layer are not consulted
   once a deeper file has matched (the code iterates parents
   deepest-first and keeps the first non-`None` per layer).
4. **Within one file**, the last matching line decides:
   `*.log` then `!keep.log` re-includes; reversed, it ignores.
5. No match anywhere means include (subject to hidden/binary/type
   rules).

Consequences that a merged-list implementation gets wrong, all
probed on 14.1.0:

- Root `.rgignore` = `*.log`, `sub/.ignore` = `!c.log`:
  `sub/c.log` stays **ignored**. Depth does not beat type.
- Root `.ignore` = `*.log`, `sub/.gitignore` = `!c.log` (with
  `.git` present): `sub/c.log` stays **ignored**, same reason.
- Same directory: `.gitignore` `*.log`, `.ignore` `!b.log`,
  `.rgignore` `b.log` → `b.log` ignored (`.rgignore` layer wins);
  without the `.rgignore`, `b.log` is included (`.ignore` beats
  `.gitignore`).
- `.git/info/exclude` `*.log` with `.gitignore` `!b.log` →
  `b.log` included (`.gitignore` layer above exclude); global
  gitignore `*.log` with `.gitignore` `!b.log` → included, same
  shape.
- `--ignore-file` is the **lowest** layer despite the help wording:
  `.gitignore` `*.log` plus `--ignore-file` containing `!b.log`
  leaves `b.log` ignored. Among several `--ignore-file`s, the
  **later** flag wins (probed both orders: `r1`=`b.log`,
  `r2`=`!b.log` → included; swapped → ignored), and within each
  file the last matching line wins as usual.

## 4. Pattern semantics (per line)

Standard gitignore syntax, as probed; this is the part the current
matcher mostly implements (§7 names the gaps):

- Blank lines match nothing. `#` starts a comment; `\#` is a
  literal leading `#` (probed: `\#hash` ignores a file named
  `#hash`). A leading `!` negates (whitelists); `\!` is a literal
  leading `!` (probed).
- Trailing spaces are stripped unless escaped with a backslash:
  `a.txt ` (trailing space in the rule) ignores `a.txt`, while
  `trail\ ` ignores a file named `trail ` (both probed). Leading
  spaces are literal: ` lead.txt` ignores ` lead.txt`, not
  `lead.txt` (probed). Trailing CR is stripped, so CRLF rule files
  work (probed).
- A trailing `/` makes the pattern directory-only: `build/` prunes
  a directory `build` but does not match a file named `build`
  (probed). Without it, a pattern matches files and directories
  alike.
- No `/` (other than trailing) → matches the basename at any depth
  below the rule file. A `/` at the start or in the middle anchors
  to the rule file's directory: `/b.log` ignores `./b.log` but not
  `x/b.log`; `sub/c.log` is anchored likewise (probed).
- `*` matches any run within one segment, never crossing `/`,
  and does match leading dots (`*` + `!a.txt` leaves only `a.txt`,
  dotfiles included in the `*` sweep — probed). `?` matches one
  character, never `/`. Character classes work: `[ab].txt` and
  `[!a].log` both matched as classes (probed), including ranges
  and POSIX classes upstream. Matching is case-sensitive by
  default; `--ignore-file-case-insensitive` makes all ignore files
  case-insensitive (probed: `B.LOG` then ignores `b.log`), at a
  documented performance cost.
- `**` crosses directories only as a whole segment: `**/keep.log`
  (any depth, including top), `build/**` (everything inside
  `build`, but not `build` itself — so `build` is still descended
  and only its contents are dropped; probed), `a/**/b` (zero or
  more directories). `**` inside a segment is two ordinary `*`s.
- `\x` escapes `x` to a literal within a segment.

### Pruning vs negation (the load-bearing rule)

The decision for a directory is made before descending. If it is
ignored, the walker prunes it and **no negation for anything inside
can resurrect it**, because the inside is never evaluated and nested
rule files are never read:

- `build/` + `!build/keep.txt` → `build/keep.txt` stays skipped
  (probed).
- `build/*` + `!build/keep.txt` → `build/keep.txt` is included
  (probed): `build` itself was never ignored, only its children.
- `build/` + `!build/` + `build/other.txt` → `keep.txt` included,
  `other.txt` ignored (probed): re-including the directory makes
  children be evaluated normally, each on its own rules.
- `build/*` + `!build` → contents stay ignored (probed):
  whitelisting a directory does **not** whitelist its contents.
  Negation is exact-entry, not prefix: `!build` decides `build`
  only. An implementation whose matcher treats a parent-directory
  match as deciding descendants (prefix semantics) gets this case
  wrong in the permissive direction.

## 5. Interaction with the rest of the CLI

- **Hidden.** Hidden entries are skipped by default, but a
  whitelist rule resurrects them without `--hidden`: `.ignore`
  containing `!.hidden` and `!.hdir/` lists `.hidden` and
  `.hdir/in.txt` (probed). The whitelist must decide the hidden
  entry itself: `!.hdir/in.txt` alone does **not** resurrect
  anything, because `.hdir` is still hidden-skipped and pruned
  (probed) — the same pruning shape as §4. `--hidden`/`-.` includes
  hidden entries, still subject to ignore rules.
- **`.git`.** Skipped by default (hidden). With `--hidden
  --no-ignore`, and equally with `-uuu`, `.git/config` **is**
  listed (probed on 14.1.0) — there is no unconditional `.git`
  exclusion in the probed binary, whatever the `-u` help text
  implies about "the only filtering still done".
- **`--no-ignore`** disables `.rgignore`, `.ignore`, `.gitignore`,
  exclude, global, and parent rules. It does **not** disable
  `--ignore-file` (probed: `--no-ignore --ignore-file extra.rules`
  still applies `extra.rules`), does not imply `--hidden`
  (probed), and does not affect binary detection.
- **Granular toggles**, each with a re-enable counterpart and
  last-flag-wins ordering (probed for dot): `--no-ignore-dot`
  (`.ignore`/`.rgignore` only), `--no-ignore-vcs` (`.gitignore`
  and friends; also implies no parent VCS rules),
  `--no-ignore-exclude`, `--no-ignore-global`,
  `--no-ignore-parent`, `--no-ignore-files` (kills `--ignore-file`
  even if it appears later on the command line — probed),
  `--require-git` / `--no-require-git`,
  `--ignore-file-case-insensitive`, `--no-ignore-messages`.
  `--ignore` re-enables after `--no-ignore`, last toggle wins.
- **`-u`/`--unrestricted`** stacks: `-u` = `--no-ignore`;
  `-uu` = `--no-ignore --hidden` (probed: `.ignore` itself listed);
  `-uuu` adds `--binary`.
- **Explicit paths override ignore rules.** A file named on the
  command line is searched even if ignored (probed), and likewise
  if hidden. A named directory is not itself pruned by a rule
  ignoring it (probed: `.ignore` = `sub/`, searching `sub` lists its
  contents); rules inside it still apply to its children, and
  parent rules above it still apply too (§2).
- **Exit codes** are unchanged: a match only in ignored files is
  "no match" (exit 1). `--files` listing an empty set also exits 1
  (probed in the parent-rules fixture).
- **Malformed rules** are diagnosed, not fatal: `[a-` in `.ignore`
  prints `rg: ./.ignore: line 1: error parsing glob '[a-': unclosed
  character class; missing ']'` to stderr, the rest of the file
  still applies, and the exit code reflects the search result, not
  the parse error (probed, exit 0). `--no-ignore-messages`
  suppresses these. Unreadable rule files are likewise reported
  upstream rather than silently treated as empty.

## 6. What Step 2 claims, and what it does not

Per `docs/PARITY.md`, the Step 2 subset is: `.gitignore`/`.ignore`
per directory, negation, dir-only, nested, last-match wins,
`--no-ignore`, `--hidden` with `.git` skipped unless
`--hidden --no-ignore`. Deliberate divergences already recorded
there: no global gitignore, no `.git/info/exclude`, no parent-dir
rules, and `.gitignore` respected even outside a git repo (upstream
requires one). This analysis adds the following to the "missing,
do not claim" list, whether or not they were named before:
`.rgignore`, `--ignore-file`, every granular `--no-ignore-*` /
re-enable toggle, `-u` stacking, `--require-git` /
`--no-require-git`, `--ignore-file-case-insensitive`,
`--no-ignore-messages`, hidden-whitelist resurrection (§5),
character classes in ignore patterns (§4), and upstream's
parse-error diagnostics. `docs/ROADMAP.md` listing global gitignore
under Step 2 does not make it part of the subset; it must not be
reported as done on the strength of the roadmap line.

## 7. Gap map against the current Pirbaba code

As read for this analysis (`src/main.prr`, `src/ignore.prr`,
`src/st2_ignore.prr`); "current" means the tree at reading time,
not a CI verdict.

What is wired: `collect_dir` calls `load_ignores` on entry to each
directory (`.gitignore` first, then `.ignore`), appends rules to one
global list with their base directory and polarity, and consults
`ign_decision` for every entry before descending or collecting.
`--no-ignore` (bit 1024) suppresses both loading and deciding;
`--hidden` (bit 512) lifts the hidden skip; `.git` is skipped
unless both flags are set, matching the probed upstream
combination. Explicit files bypass the walk entirely. That covers
the §6 subset's spine: nested files, negation by last-match in load
order, dir-only, anchoring, `*`/`?`/whole-segment `**`, comments,
CRLF, pruning of ignored directories.

Where it diverges or is fragile, in rough severity order:

1. **Prefix negation.** `ignore_match` returns 1 when a pattern
   matches a proper prefix of the path (parent-directory match),
   and `ign_decision` applies that to both polarities. For plain
   patterns this is harmless extra reach (the walker prunes the
   directory anyway), but for negations it is wrong: `build/*`
   followed by `!build` would re-include `build/keep.txt` here,
   where upstream keeps it ignored (§4, probed). The
   `st2_ignore.prr` model already encodes the correct exact-entry
   rule (match returns 1 exact / 2 parent-only, and only exact
   matches decide); `main.prr` does not use that distinction.
   Fix direction: decision needs the exact/parent distinction, not
   a boolean.
2. **Precedence is load order, not type-then-depth.** One merged
   list, last match wins, means a deeper `.gitignore` beats a
   shallower `.ignore` here; upstream does the opposite (§3).
   Within the §6 subset (only `.gitignore` + `.ignore`, no
   `.rgignore`) this is still observable and should either be
   fixed (tag each rule with its layer, decide layer-first) or
   recorded as a named divergence with a pinning test. Rules are
   also never popped when leaving a directory; correctness relies
   on `rel_off` prefix checks against each rule's base, so the
   list grows for the whole walk and every entry is tested against
   every rule ever loaded — O(entries × rules) with no early exit
   on layer. Fine at Step 2 scale, but it is the first thing to
   hurt on a large tree, and sibling subtrees pay for each other's
   rules.
3. **Hidden whitelist missing.** The hidden skip in `collect_dir`
   runs before `ign_decision`, so `!.hidden` in `.ignore` cannot
   resurrect a hidden entry (§5). Either implement (consult the
   decision for hidden entries and let an explicit whitelist win)
   or list it as missing — currently it is neither, it is silent.
4. **Escaped trailing space broken by the loader.**
   `load_ignore_one` trims all trailing spaces and CRs before
   `ignore_match` sees the line, so `trail\ ` loses its escaped
   space and becomes `trail\`; the matcher's own trailing-space
   handling (which respects `\ `) never gets the chance. `\#` and
   `\!` survive because the loader only special-cases a raw leading
   `#`/`!`. Leading spaces are preserved, matching upstream.
5. **Character classes are literal bytes.** `[abc].txt` matches
   only a file literally named `[abc].txt`; upstream treats it as
   a class (§4). `src/glob.prr` implements classes but
   `ignore.prr` deliberately does not call it. Pin the divergence
   with a test so it cannot change silently.
6. **Silent truncation.** `load_ignore_one` reads at most 262144
   bytes of a rule file and stops; rules past the cap are silently
   dropped, and a line split at the cap is silently mangled.
   Upstream has no such cap and reports parse errors (§5). At
   minimum this needs a documented limit and a test at the
   boundary; silent rule loss is a correctness bug shape, not a
   limit to discover by accident. Unreadable rule files are
   likewise silently treated as absent (open failure returns 0).
7. **`.gitignore` without a repo** is honoured here, not upstream
   (§2) — already recorded in `docs/PARITY.md` as a deliberate
   divergence; keep the pinning fixture (`tests/cases/42_*`) so it
   stays deliberate. Same for parent rules above the search root:
   not read here, read upstream; recorded, keep pinned.
8. **Byte-wise matching.** `?` is one byte, not one character, and
   there is no case folding; upstream is Unicode-aware for `?` and
   offers `--ignore-file-case-insensitive`. Divergence on
   non-ASCII names only; name it, don't chase it in Step 2.
9. **Symlinked directories** (under `--follow`): the ignore
   decision is made on the link path, and rule files inside the
   target are loaded under the link path as base. Upstream decides
   on the walked path too, but the interaction (same target reached
   via two links, rules loaded twice under different bases) is
   untested here. See `rg-symlink.md`; do not claim parity.

## 8. Acceptance tests Step 2 owes for ignore handling

Existing targets: `tests/cases/42_gitignore.sh`,
`43_gitignore_negation.sh`, `44_no_ignore.sh`,
`45_hidden_flag.sh`, `56_nested_ignore.sh`, plus the ignore
fixtures in `scripts/rg_diff.sh` (which correctly withholds
`--no-ignore` from the rg side there, and adds
`--no-ignore-parent --no-ignore-global` to keep the oracle
hermetic — note it does not withhold the fixture from a parent
`.rgignore`/`.ignore` above the temp dir, nor set
`--no-require-git`; the `.gitignore` fixture there relies on this
project's no-repo divergence, so that case cannot be a pure
differential against upstream defaults and should say so).

Before the subset is reported as working, CI on the exact commit
should also cover, at minimum:

- anchored patterns (`/x`, `a/b`) not matching at other depths;
  slashless patterns matching at depth; `build/` not matching a
  file named `build`;
- `**` forms (`**/foo`, `foo/**` not matching `foo` itself,
  `a/**/b` with zero directories) and `a**b` not crossing `/`;
- `?`, comments, `\#`/`\!`/`\ ` escapes (the last one currently
  fails per §7.4 — test first, then fix), leading-space pattern,
  trailing-space and CRLF lines;
- `[abc]` treated literally (documented divergence, pinned);
- same-directory `.ignore` overriding `.gitignore`, deeper file
  overriding shallower within the same layer, both polarities;
  and the §7.2 cross-layer case pinned whichever way it is decided
  (fixed to upstream, or divergence named in `docs/PARITY.md`);
- pruning: `build/` + `!build/keep.txt` stays skipped;
  `build/*` + `!build/keep.txt` included; `build/*` + `!build`
  contents stay ignored (currently fails per §7.1);
- `--no-ignore` not unhiding hidden files; ignore files read while
  hidden; `.git` listed only under `--hidden --no-ignore`;
  `!.hidden` behaviour pinned (§7.3);
- explicit ignored file searched; explicit ignored directory
  descended with inner rules applied;
- rules above the search root not applied (documented divergence,
  pinned); `.gitignore` honoured without `.git` (documented
  divergence, pinned);
- rule file larger than the loader cap (§7.6) — behaviour measured
  and documented, whatever it is.

Until those run green in CI, the honest status is: subset wired,
semantics defined here, end-to-end behaviour **unverified**.

## 9. Out of scope / open decisions

- Whether Step 2 grows `.rgignore` (cheap: one more filename, but
  it forces the layer-tagged decision of §7.2 to be correct) or
  stays with the two-file subset. Integrator's call; do not add it
  by accident via a filename list.
- Whether hidden-whitelist resurrection (§5) is in Step 2 scope.
  It is the one upstream behaviour in this file that users of
  `.ignore` commonly rely on (`!.env.example` style rules); if it
  stays out, say so in `docs/PARITY.md`, not just here.
- Oracle pinning: probed 14.1.0 vs reference 16.0.0 vs unpinned CI
  apt. The `.jj` question (§2) is exactly the kind of thing that
  drifts between those; pick the version CI actually runs and
  re-probe the §3/§5 tables against it before any parity claim.
