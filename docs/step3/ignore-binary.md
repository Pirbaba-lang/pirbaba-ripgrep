# Step 3 — ignore layers (global / parent / exclude), require-git, binary modes

> **Status: Step 3 specification, not an implementation claim.**
> Nothing in this file is working until CI is green on the exact
> commit that implements it. Written is not working.
>
> **Sources.** `docs/step2-analysis/rg-ignore.md` and
> `docs/step2-analysis/rg-binary.md` (behaviour probed against
> `rg 14.1.0`, cross-checked against the reference clone at
> `~/workspace/ripgrep-ref`, version 16.0.0), plus the tree as read
> for this slice: `src/main.prr` (`load_ignores`, `ign_decision`,
> `collect_dir`, `parse_args`, `search_file`), `src/ignore.prr`,
> `src/binary.prr`, `src/st2_ignore.prr`, `docs/PARITY.md`,
> `scripts/rg_diff.sh`. Where the probed binary and the reference
> source could disagree, this file says so and names the gate.
> CI installs ripgrep from apt unpinned; pinning one oracle version
> is a precondition for any parity claim in this area (shared open
> item from both Step 2 analyses).

## 1. Where Step 2 stands, and what Step 3 changes

Step 2 wired a two-file subset: `.gitignore` + `.ignore` per
directory inside the searched tree, merged into one global rule
list, last match in load order decides; `--no-ignore` (flag bit
1024) and `--hidden` (bit 512) as set-only bits; `.git` skipped
unless both are set. Binary handling is a boolean
`bin_is_binary` over the first 8192 bytes: implicit (recursive)
files with an early NUL are skipped whole, explicit files and
stdin print raw match lines. There is no `-a`/`--text`,
`--binary`, `-u`, `.rgignore`, `--ignore-file`, global gitignore,
`.git/info/exclude`, parent-directory rules, or
`--require-git`/`--no-require-git`; all of those are usage errors
(exit 2) today, and `.gitignore` is honoured outside a git repo
as a recorded divergence (`docs/PARITY.md`).

Step 3 closes that list. The contract, in one paragraph: ignore
decisions are made per entry during the walk by **layer first,
then depth, then line** over six layers (§2), with parent,
exclude and global sources loaded under the require-git rules of
§3; flag state becomes **fields with last-wins toggles**, not
set-only bits (§5); binary handling becomes the three-mode
`Auto` / `SearchAndSuppress` / `AsText` model with exact notice
wording (§6). Two Step 2 divergences are deliberately retired and
their pinning fixtures must change in the same commit (§4.3):
`.gitignore` without a repo stops applying by default, and
explicit binary files stop printing raw lines by default.

Out of Step 3 scope, named so they are not claimed by accident:
`--ignore-file-case-insensitive`, `--no-ignore-messages` and
upstream parse-error diagnostics for malformed rules (silent
skip stays, §7), character classes in ignore patterns (still
literal bytes, pinned), Unicode-aware `?`, UTF-16 BOM
transcoding (an encoding gap, not binary), `--null-data`,
mmap-path binary artefacts (§6.4), and `.jj` as a VCS marker
(present in the 16.0.0 reference, unprobed on 14.1.0 — do not
assume it; revisit when the oracle is pinned).

## 2. Ignore precedence: layer, then depth, then line

### 2.1 The total order

For one candidate entry, the first layer with **any** matching
rule decides; a layer with no match is silent and the next layer
is consulted. Highest to lowest:

| # | Layer | Source | Pattern base |
|---|---|---|---|
| 0 | `-g`/`--iglob` overrides | command line | (see `rg-glob.md`; above everything here) |
| 1 | `.rgignore` | each ancestor + walked directory | containing directory |
| 2 | `.ignore` | each ancestor + walked directory | containing directory |
| 3 | `.gitignore` | each ancestor (to repo root) + walked directory | containing directory |
| 4 | exclude | `<repo>/.git/info/exclude` | repository root |
| 5 | global | `core.excludesFile` / XDG default (§3.3) | current working directory |
| 6 | `--ignore-file` | command line, repeatable | current working directory |

Within one layer, the **deepest** directory whose file matches
decides; shallower files in that layer are not consulted once a
deeper file has matched, in either polarity. Within one file,
the **last** matching line decides (`*.log` then `!keep.log`
re-includes; reversed, it ignores). Among several
`--ignore-file`s the **later** flag wins, last line within each
file as usual. No match anywhere means include, subject to the
hidden, glob, type and binary rules.

Parent-directory files are **not a separate layer**: a parent
`.ignore` is simply the shallowest file in layer 2, so it beats
a deeper `.gitignore` (layer 3) and loses to a deeper `.ignore`.
Depth never beats layer. The probed consequences that a merged
list gets wrong, and that Step 3 must pin:

- root `.rgignore` = `*.log`, `sub/.ignore` = `!c.log` →
  `sub/c.log` stays ignored;
- root `.ignore` = `*.log`, `sub/.gitignore` = `!c.log` (repo
  present) → `sub/c.log` stays ignored;
- exclude `*.log` with `.gitignore` `!b.log` → `b.log` included;
  global `*.log` with `.gitignore` `!b.log` → included;
- `--ignore-file` is the **lowest** layer despite `rg --help`
  wording ("applied after …"): `.gitignore` `*.log` plus an
  ignore-file containing `!b.log` leaves `b.log` ignored. Do not
  "fix" this from the help text.

### 2.2 Exact-entry decisions, pruning, negation

A rule decides only the entry it matches exactly. The current
`ignore_match` also returns a match when a pattern matches a
proper prefix (parent directory) of the path, and
`ign_decision` applies that to both polarities — wrong for
negations: `build/*` then `!build` currently re-includes
`build/keep.txt`; upstream keeps it ignored, because
whitelisting a directory does not whitelist its contents.
Step 3 fix, as already modelled in `src/st2_ignore.prr`:
matching returns exact / parent-only / none, and **only exact
matches decide**. Descendants of an ignored directory need no
parent-match rule: the directory is pruned, never descended,
and its own ignore files are never read. Hence the load-bearing
cases, all to be pinned:

- `build/` + `!build/keep.txt` → stays skipped (pruned);
- `build/*` + `!build/keep.txt` → included (`build` itself was
  never ignored);
- `build/` + `!build/` + `build/other.txt` → `keep.txt`
  included, `other.txt` ignored (re-included directory's
  children are evaluated on their own rules);
- `build/*` + `!build` → contents stay ignored.

The same pruning shape governs hidden entries (§4.2) and
explicit paths (§4.1).

### 2.3 Representation fix in `main.prr`

The merged list with load-order last-match cannot express §2.1.
Minimum change: tag every rule with its layer (1–6 above) and a
sequence number, and decide by scanning layers high-to-low,
within a layer by base depth deep-to-shallow, then by sequence
last-to-first, stopping at the first exact match. The current
48-byte rule record (pattern, length, negation, base, base
length) has a spare word; layer + sequence fit there or in one
added word — implementer's choice, but the decision must not
depend on load order ever again. Rules are currently never
popped on leaving a directory and every entry is tested against
every rule ever loaded; the `rel_off` base check keeps that
correct but O(entries × rules). Step 3 may keep the flat list
(the layer scan above is still correct on it) but must not make
it worse: parent/global/exclude rules are loaded once, not per
directory. Scoping rules to the walk stack is a speed slice,
not a correctness gate here.

Two loader bugs from the Step 2 analysis are in scope because
the new layers share the loader: escaped trailing space
(`trail\ `) is destroyed by `load_ignore_one` trimming all
trailing spaces before the matcher sees the line — trim CR and
unescaped trailing spaces only; and the 262144-byte read cap
silently drops rules past it and mangles a split line — either
raise/stream it or document the limit with a boundary test.
Silent rule loss is a correctness bug shape, not a limit.

## 3. Which sources load, and require-git

### 3.1 Parent ascent

For each named search directory, rules above the search root
apply by default: searching `sub/` from its parent, or running
inside `sub/` with no path, honours the parent's `.ignore`
(probed), with deeper files rescuing per §2.1. Ascent rules:

- `.rgignore` / `.ignore`: every ancestor up to the filesystem
  root.
- `.gitignore` / exclude: ancestors up to and including the
  repository root (the deepest ancestor containing a `.git`
  entry); above the repo root they are not consulted
  (`saw_git` in upstream `matched_ignore()`), while
  `.rgignore`/`.ignore` above the repo root still apply.
- Nested repositories: the inner repo root stops `.gitignore` /
  exclude ascent; the inner exclude beats the outer one because
  the outer is never reached.
- `--no-ignore-parent` disables ascent entirely (and, per §5,
  `--no-ignore` implies it).

Implementation consequence: candidate paths are currently
spelled as given (`sub/x.log`, `./x.log`), and `rel_off` prefix
matching cannot relate them to an ancestor base (`..`, or an
absolute parent). Step 3 needs the search root resolved to an
absolute, lexically normalised path for ignore-base purposes
(raw `getcwd` syscall, same pattern as the existing raw
`stat`/`getdents64`; no std API is assumed), while display paths
stay as spelled. Symlinked roots: decide on the walked path,
as upstream does; the same target reached via two links loads
rules twice under different bases — untested upstream parity,
do not claim it (see `rg-symlink.md`).

### 3.2 Require-git

Default is `--require-git`: layers 3–5 (`.gitignore`, exclude,
global) apply only inside a git repository. Precisely, upstream
computes `any_git = !require_git || any ancestor-or-walked
directory has a .git entry`, and consults layers 3–4 only until
the first repo root walking up, layer 5 only if `any_git`.

- `.gitignore` with no `.git` anywhere is inert by default
  (probed); a `.git` directory — even just `.git/HEAD` — turns
  it on. `.git` may be a **file** (worktrees/submodules):
  presence of the entry is the test, not directory-ness.
- Searching a subdirectory of a repo: ascent finds `.git` at
  the root, so `.gitignore` files below the search root apply
  even though no `.git` is inside the searched tree.
- `--no-require-git` lifts the restriction wholesale: layers
  3–5 apply with no repo, `.gitignore` above a repo root
  applies too (no `saw_git` stop, since `has_git` is only
  recorded when require-git is on), and the global file applies
  outside any repo. Exclude still needs an actual `.git` to
  read `info/exclude` from.
- `.rgignore` / `.ignore` / `--ignore-file` never need a repo.
- Git tracking is irrelevant: a tracked file matching a rule
  is still skipped; no index is consulted.

Exclude resolution: `<repo>/.git/info/exclude`, patterns
relative to the repo root. When `.git` is a file, follow its
`gitdir: <path>` line and that directory's `commondir` file if
present (upstream `resolve_git_commondir`); a malformed `.git`
file means no exclude matcher, not an error exit. Environment
variables such as `GIT_DIR` are not consulted upstream here and
are out of scope.

### 3.3 Global gitignore resolution

One file, resolved once per invocation, patterns relative to
the **cwd** (not the repo root — upstream
`global_gitignores_relative_to`). Resolution order per the
reference source (only the XDG/HOME default was probed on
14.1.0; the config-file chain is source-read, so pin it against
the CI oracle before claiming it):

1. `core.excludesFile` from, in order: `$GIT_CONFIG_GLOBAL`
   (replaces both of the next two), `$HOME/.gitconfig`,
   `$XDG_CONFIG_HOME/git/config` (default `~/.config/git/config`),
   then system config (`$GIT_CONFIG_SYSTEM` or `/etc/gitconfig`).
   `~/` in the value expands against `$HOME`.
2. Else `$XDG_CONFIG_HOME/git/ignore`, or
   `$HOME/.config/git/ignore` when `XDG_CONFIG_HOME` is unset
   or empty.

Step 3 implements that chain with a bounded config parser:
`[core]` section, `excludesFile` key (case-insensitive key,
last occurrence wins, optional quotes, `~` expansion). Git
config includes, conditional includes, and full INI semantics
are named divergences. A missing/unreadable global file is
silently empty, matching upstream.

Platform gap this exposes: nothing in the tree reads environment
variables today, and no std getenv is documented in
`docs/PIRBABA_PROBLEMS.md`. Before implementing, probe Pirbaba
std for an env API; if absent, log it as a new R-problem with a
right-sized agent recommendation and use a named Linux fallback
(reading `/proc/self/environ`) only as a workaround, the same
standing as raw `getdents64`/`stat`. Do not invent a std call.

## 4. Interactions

### 4.1 Explicit paths

A file named on the command line is searched even if ignored
or hidden (probed). A named directory is not itself pruned by
a rule ignoring it; rules inside it, and parent rules above
it, still apply to its children. Ignore handling never changes
exit codes beyond match/no-match: a match only in ignored files
is exit 1.

### 4.2 Hidden, whitelist resurrection, `.git`

Hidden entries are skipped by default, but a whitelist rule
resurrects them without `--hidden`: `.ignore` containing
`!.hidden` and `!.hdir/` lists `.hidden` and `.hdir/in.txt`
(probed). The whitelist must decide the hidden entry itself:
`!.hdir/in.txt` alone resurrects nothing, because `.hdir` is
still hidden-skipped and pruned (§2.2 shape). Current code runs
the hidden skip before `ign_decision`, so this is missing;
Step 3 consults the decision for hidden entries and lets an
explicit whitelist (any layer, including `--ignore-file` and
`-g` per `rg-glob.md`) win over the hidden skip, while an
ignore decision or no decision leaves the skip in place.
`--hidden`/`-.` includes hidden entries, still subject to
ignore rules.

`.git` is skipped by default (hidden). Probed upstream:
`--hidden --no-ignore`, and equally `-uuu`, **does** descend
into `.git` — no unconditional exclusion. Current code
special-cases exactly that combination. With granular toggles
(§5) the equivalent state is: hidden on, and dot/vcs/exclude/
global/parent layers all off. Keep the special case expressed
in those terms, and pin `--hidden` alone and
`--hidden --no-ignore-dot` against the oracle before claiming
either; the Step 2 analysis probed only the full combination.

### 4.3 Fixture migration (breaking changes, same commit)

- `tests/cases/42_gitignore.sh` pins the retired no-repo
  divergence: its fixture must gain a `.git` (or the case moves
  behind `--no-require-git`, with a new default-behaviour case
  beside it). Same for the `.gitignore` fixture in
  `scripts/rg_diff.sh`, which currently cannot be a pure
  differential against upstream defaults.
- `rg_diff.sh` ignore fixtures already pass
  `--no-ignore-parent --no-ignore-global` on the rg side to
  stay hermetic; Step 3 fixtures must additionally control
  `HOME`/`XDG_CONFIG_HOME` (point both at the fixture) on
  **both** sides, or the developer's real global gitignore
  leaks into one side only. The same applies to every new
  parent/global/exclude case.
- Case 22 (explicit binary) moves behind `-a`; see §6.3.

## 5. Flag precedence: fields and last-wins, not bits

The Step 2 analyses' common lesson: upstream flags write
**state fields at their position in argv**; "this flag
overrides the other" means exactly that ordering, with no
stickiness and no memory of earlier values. Set-only flag bits
cannot express any of it. Step 3 replaces bit 512/1024 handling
for this surface with fields (new `G` words; exact offsets are
the implementer's, documented in the `main.prr` header as now):

- ignore toggles: `no_ignore_dot`, `no_ignore_vcs`,
  `no_ignore_exclude`, `no_ignore_global`, `no_ignore_parent`,
  `no_ignore_files` — all default false;
- `require_git` — default true;
- `hidden` — default false;
- `binary_mode` — tri-state `0=Auto, 1=SearchAndSuppress,
  2=AsText`, default 0 (one word, not a bit);
- `unrestricted` — counter, default 0, maximum 3.

### 5.1 Ignore toggles

Each granular flag sets or clears exactly its field, last flag
wins, with a re-enable counterpart: `--no-ignore-dot` /
`--ignore-dot` (`.ignore` + `.rgignore` only),
`--no-ignore-vcs` / `--ignore-vcs` (`.gitignore`, and by the
wiring below also exclude + global), `--no-ignore-exclude` /
`--ignore-exclude`, `--no-ignore-global` / `--ignore-global`,
`--no-ignore-parent` / `--ignore-parent`,
`--no-ignore-files` / `--ignore-files`,
`--require-git` / `--no-require-git`, `--hidden` /
`--no-hidden` (plus short `-.`).

`--no-ignore` is a **macro at its position**: it sets dot,
exclude, global, parent and vcs fields true; `--ignore` sets
all five false. It does not touch `no_ignore_files`,
`require_git`, `hidden`, or binary mode. Consequences to pin:

- `--no-ignore --ignore-dot` → only dot files re-enabled;
  vcs/exclude/global/parent stay off.
- `--no-ignore-dot --ignore` → everything back on; the macro
  erases the earlier granular setting.
- `--no-ignore` does not imply `--hidden` and does not disable
  `--ignore-file` (both probed); only `--no-ignore-files`
  disables `--ignore-file`, and it does so as a **final-state
  gate**: `--no-ignore-files --ignore-file x` still ignores
  `x` (probed), while `--no-ignore-files --ignore-files
  --ignore-file x` applies it. Position of `--ignore-file`
  relative to the toggle is irrelevant; only the toggle's
  final value matters. This is the one exception to pure
  position semantics — do not "regularise" it.
- Effective layer switches, from the fields:
  dot layers on iff `!no_ignore_dot`; `.gitignore` on iff
  `!no_ignore_vcs`; exclude on iff `!no_ignore_vcs &&
  !no_ignore_exclude`; global on iff `!no_ignore_vcs &&
  !no_ignore_global`; parent ascent on iff
  `!no_ignore_parent`. So `--ignore-exclude` after
  `--no-ignore` does **not** revive exclude (vcs still off) —
  pin it, it surprises.

### 5.2 `-u` / `--unrestricted` stacking

`-u` is a counter, not a boolean, and each increment applies
its effect at its position: 1st = `--no-ignore` macro, 2nd =
`--hidden`, 3rd = `--binary`. A 4th (`-uuuu`, or `-uuu -u`) is
a usage error, exit 2. The counter never decrements and
negations do not rewind it:

- `-u --ignore -u` → ignore rules **on**, hidden on (the second
  `-u` is level 2, it does not re-apply `--no-ignore`);
- `-uuu -a` → text mode; `-uuu --no-binary` → `Auto`, not back
  to suppress; a further `-u` errors;
- bundles apply left-to-right: `-ua` and `-au` differ only in
  final binary mode (text either way here), but `-uu` inside a
  bundle counts twice.

### 5.3 Binary/text toggles

One tri-state field, last flag wins among `--binary`
(→1), `--no-binary` (→0), `-a`/`--text` (→2), `--no-text`
(→0). Negations reset to `Auto`; they never restore a previous
non-default mode: `--binary -a --no-text` = `Auto`,
`-a --no-binary` = `Auto`, `--binary --no-text` = `Auto`
(all upstream-pinned). No `--binary=…` value form exists.

Unknown flags remain usage errors. Flags after the pattern are
paths, as today — precedence is defined over the flag prefix
only, and `--` still terminates it.

## 6. Binary detection, notices, `-a` / `--binary`

### 6.1 Model

"Binary" is one signal only: a NUL byte. Invalid UTF-8 without
NUL, other control bytes, and extensions play no part (case 54
stands). Detection is a streaming heuristic combined with a
printer suppression rule, switching on explicitness **per
haystack**, not per invocation: stdin and named files (including
via an explicit symlink argument) are explicit; files found by
recursion — including under a named directory or via `--follow`
— are implicit.

| Mode | Explicit / stdin | Implicit (recursive) |
|---|---|---|
| `Auto` (default) | Convert | Quit |
| `--binary` | Convert | Convert |
| `-a`/`--text` | None | None |

- **None**: no detection; matching lines print raw, NULs
  included. This is today's explicit/stdin behaviour, correct
  only under `-a`.
- **Convert**: search to EOF, count every match, but suppress
  match/context lines once binary data has been seen and emit
  one notice instead (§6.2). The file is never filtered out,
  only its lines.
- **Quit**: stop at the first NUL; matches already sunk from
  earlier 64 KiB reader fills stay printed, the fill containing
  the NUL is never searched. This is the recursive default and
  the only case Step 2 already matches (early NUL, silence).

The 8192-byte window in `src/binary.prr` exists nowhere
upstream and is retired. What the module must provide is
`first_nul(ptr, len) -> offset or -1` over a caller-chosen
range (the notice needs the offset; a boolean is the wrong
shape), word-at-a-time if the memchr work allows — the
byte-at-a-time loop is the slow path `rg-speed.md` warns about,
and no std memchr exists (log/extend the R-problem, §7).
`bin_count_nul` is dead code; remove or use it.

### 6.2 Notice wording and output rules

Byte-exact, to **stdout**, gated on a match existing (binary
alone prints nothing, never an error):

- Convert: `[<path>: ]binary file matches (found "\0" byte around offset <k>)`
  — literal backslash-zero inside the quotes, space after the
  path colon, `<k>` the first NUL offset. Path prefix follows
  the same rule as match lines (absent for a single explicit
  file or stdin, present with multiple paths / recursion).
- Quit with a match already printed from an earlier fill:
  `<path>: WARNING: stopped searching binary file after match (found "\0" byte around offset <k>)`
  after the surviving lines.
- Quit with no match sunk before the NUL fill: silence, no
  match contribution to the exit code. No match at all:
  silence in every mode, including `--binary`.

Suppression covers every standard-printer line type: `-n`,
`-o`, `-v`, context, `-m` all collapse to the single notice
under Convert (probed). Summary modes split by strategy, and
upstream is openly inconsistent here — reproduce, don't fix:

- Convert: `-c` counts are complete and unsuppressed; `-l`
  lists the file (stdin: `<stdin>`); exit 0 on match.
- Quit: if binary data was seen, `-c` is **squashed** — no
  count line, no exit-code contribution — because counting
  reads to the NUL; but `-l`/`-q`/plain output, which can quit
  early, keep a pre-NUL-fill match (printed + `WARNING`,
  listed, exit 0). For a small file (NUL in the first fill)
  all modes agree: nothing, exit 1.

A pattern that can match NUL (`\x00`, `\0`, a class containing
NUL) is rejected with exit 2 while detection is on, with a
message naming `--text`; under `-a` it matches. This reverses
`docs/REGEX_SUBSET.md`'s documented `\x00` escape — update both
together, or name the deferral; do not silently keep matching.

Candidate selection and binary handling are independent:
`--hidden` alone does not surface a hidden binary file's
matches (still Quit-silent); `--hidden --binary` prints its
notice; `-g '*.bin'` does not make binary files text. A future
`--json` must not inherit standard-printer suppression
(upstream reports matches and puts the offset in the `end`
message).

### 6.3 What changes in `main.prr`

`search_file` currently reads the whole file, then skips
implicit files with an early NUL. Step 3, keeping the
whole-buffer architecture: pre-scan `first_nul` over the
buffer, derive the strategy from `binary_mode` × explicit,
and decide printing/counting per §6.2 before emitting lines
(`search_buf` currently prints as it matches and sets the
matched flag inline — Convert needs the binary verdict first,
Quit+`-c` must squash a count it already computed). Case 22's
expectations move behind `-a`; default explicit and stdin
output become the notice. The late-NUL leak is the regression
guard: a recursive file whose first NUL is past byte 8192 is
currently searched and printed raw; under Quit it must go
silent (match only after the NUL) or print pre-NUL matches
plus `WARNING`. Whole-buffer reading still costs full IO
before a skip — stopping the *search* at the NUL is Step 3;
stopping the *read* needs the streaming/mmap std work (§7).

### 6.4 The 64 KiB boundary: target and named divergence

Upstream behaviour past one fill depends on buffer boundaries
and on mmap-vs-reader path selection (explicit single files
are normally mmap with a 64 KiB pre-scan; recursion is always
reader/Quit). Measured artefacts: explicit match after a NUL
at offset 100000 prints the line by default but the notice
under `--no-mmap`; the boundary is exact at 65535/65536.
These are implementation artefacts, not designed semantics.

Step 3 target: **reader-path semantics exactly**, simulated
over the whole buffer — 64 KiB fills with partial-line roll,
Quit losing the NUL's fill, Convert printing lines from fills
before the NUL fill and suppressing from that fill on. That
makes small-file behaviour exact (including `-l`/`-q` Quit
silence) and far-NUL recursive behaviour match the probed
reader rows. Named divergence, excluded from `rg_diff` by
comment citing this file: the explicit-file mmap rows (NUL
past 64 KiB on a non-matching line, match printed). If fill
simulation slips, the fallback is the Step 2 analysis §9
whole-buffer simplification (Convert suppresses all lines,
Quit searches the pre-NUL prefix) with its divergences named
in `docs/PARITY.md` — integrator's call, made explicitly,
never by silently keeping the 8192 window or "fixing" it to
65536, which matches neither upstream path.

## 7. Gaps, problems to log, open gates

- **Oracle pin** (blocking any parity claim): probed 14.1.0 vs
  reference 16.0.0 vs unpinned CI apt. The global-config chain
  (§3.3), `.jj` (§1), and `.git` granular-toggle rows (§4.2)
  are the known drift candidates.
- **Pirbaba std gaps** for `docs/PIRBABA_PROBLEMS.md`, each
  with the usual right-sized agent recommendation: no env-var
  API (§3.3), no memchr-class byte search (§6.1), no
  streaming/mmap file API to stop reading at the NUL (§6.3),
  no `getcwd` (§3.1). Workarounds are raw syscalls /
  `/proc/self/environ`, named as such.
- **Diagnostics**: malformed rule (`[a-`) and unreadable rule
  files are reported upstream (stderr, search exit code
  unaffected; `--no-ignore-messages` suppresses). Step 3 keeps
  silent skip as a named divergence unless the integrator
  funds it; the 262144 cap (§2.3) must not stay silent either
  way.
- **Docs in the same commit**: `docs/PARITY.md` ignore/binary
  rows, `docs/CLI.md` explicit-binary wording,
  `docs/ARCHITECTURE.md` 8192 claim, `docs/REGEX_SUBSET.md`
  `\x00`, `--help` text. The three wrong statements named in
  `rg-binary.md`'s header must not survive the behaviour fix.

## 8. Acceptance tests Step 3 owes

Byte-exact stdout + exit code, mirrored in `rg_diff` against
the pinned oracle except rows marked divergence (excluded
there by comment citing this file). Fixtures control
`HOME`/`XDG_CONFIG_HOME` on both sides (§4.3); binary fixtures
generated with `printf` octal escapes, no committed blobs.

Ignore precedence and sources:

- layer-beats-depth both probed pairs (§2.1); same-directory
  `.rgignore` > `.ignore` > `.gitignore`; deeper-beats-shallower
  within a layer, both polarities; last-line wins;
- exclude vs `.gitignore` whitelist; global vs `.gitignore`
  whitelist; `--ignore-file` lowest, later file wins both
  orders, cwd-relative base;
- parent `.ignore` applied from parent and from inside `sub/`;
  `--no-ignore-parent` removes it; parent `.gitignore` above
  repo root inert while parent `.ignore` there still applies;
  nested-repo exclude shadowing;
- require-git: `.gitignore` inert without `.git`, active with
  `.git/HEAD`, active from a repo subdirectory, active
  everywhere under `--no-require-git`, inert again under
  `--require-git` after it; `.git` as a file with `gitdir:` +
  `commondir` exclude;
- global resolution: XDG default, `core.excludesFile` via
  `~/.gitconfig`, `~/` expansion, `--no-ignore-global`,
  global inert outside a repo by default;
- pruning/negation four cases (§2.2); `!.hidden` / `!.hdir/`
  resurrection and `!.hdir/in.txt` non-resurrection; explicit
  ignored file and directory; escaped trailing space;
  rule-file cap boundary.

Flag precedence:

- `--no-ignore --ignore-dot`; `--no-ignore-dot --ignore`;
  `--no-ignore --ignore-exclude` (exclude stays off);
  `--no-ignore` with `--ignore-file` (still applies);
  `--no-ignore-files` before and after `--ignore-file`, and
  with `--ignore-files` re-enable;
- `-u`, `-uu`, `-uuu`, `-uuuu` exit 2; `-u --ignore -u`;
  `-uuu --no-binary`; `-uuu -a`;
- binary ordering four ways (§5.3) on a recursive tree;
  `--hidden --no-hidden` and `-.` in a bundle.

Binary:

- explicit small binary: plain/`-n`/`-o`/`-v`/`-A1`/`-m1`
  notice only, `-c` full count, `-l` lists, no-match silence
  exit 1, `-a` raw (old case 22), `--binary` = default;
- recursive small binary: default silent (case 21),
  `--binary` notice with prefix, `-a` raw, `--binary -c`
  counts vs default `-c` absent, `--hidden` silent vs
  `--hidden --binary` notice;
- stdin binary: notice without prefix, `-c`, `-l` →
  `<stdin>`, `-a` raw;
- late NUL past 8192: recursive match-after silent exit 1,
  match-before prefix lines + `WARNING`, explicit notice —
  the §6.3 regression guard;
- far NUL past 64 KiB: recursive match-before/after, `-c`
  squash vs `-l` list (reader rows); explicit mmap row pinned
  as divergence, excluded from `rg_diff`;
- pattern `\x00`: exit 2 default and `--binary`, matches
  under `-a`; invalid-UTF-8-no-NUL (case 54) and
  UTF-16LE-with-BOM pinned as encoding divergence;
- multi-path mix: explicit binary + explicit text + recursive
  tree in one invocation; binary via explicit symlink vs
  `--follow` recursion.

Until those run green in CI on the implementing commit, the
honest status is: Step 3 ignore/binary semantics defined
here, end-to-end behaviour **unverified**.
