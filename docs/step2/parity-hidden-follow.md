# Step 2 parity note — `--hidden`, `--follow`, `--no-ignore` (honest subset)

Status: **subset definition grounded in `src/main.prr` as read, not a parity
claim and not proof of working behaviour.** The three flags exist in the
tree as long forms only (`--hidden` bit 512, `--no-ignore` bit 1024,
`--follow` bit 4096 in `parse_args`), wired into `collect_dir` /
`load_ignores` / `ign_decision`. Written is not working: everything below
stays **unverified until CI is green on the exact commit**. Test cases
named below are acceptance targets, not results.

Two neighbouring docs describe intentions, not this tree, and must not be
read as current behaviour: `docs/step2/robust-symlink.md` designs `-L`,
ancestor-stack loop detection, and loop/broken-link errors — none of that
is implemented as read (see §4 for what is). The header of
`docs/step2/parity-gitignore.md` says ignore handling is unwired; that is
stale relative to the current `main.prr`, which does load and apply
`.gitignore`/`.ignore`. This note follows the code.

## 1. The subset in one paragraph

By default, recursive search of a named directory skips hidden entries
(basename starting with `.`), respects `.gitignore`/`.ignore` rules found
inside the searched tree, and does not follow symlinks found during
recursion. `--hidden` lifts only the hidden skip, `--no-ignore` lifts
only ignore rules, and `--follow` follows symlinks found during
recursion (files searched, directories descended, both under the link
path), with a global visited-directory set as loop protection. The one
interaction: an entry named `.git` is entered only under
`--hidden --no-ignore` together. Explicitly named paths bypass all three
defaults regardless of flags. That is the whole subset — no `-L`, no
`-u`/`-uu`/`-uuu`, no negated forms, no granular ignore switches.

## 2. Flag surface

- Long forms only: `--hidden`, `--no-ignore`, `--follow`. There is no
  `-L` (upstream's follow short flag), no `-u` family (upstream:
  `-u` = `--no-ignore`, `-uu` adds `--hidden`, `-uuu` adds binary/text
  override), and no `--no-hidden` / `--no-follow` / `--ignore`
  negations or last-wins toggling. Unknown flags are a usage error,
  exit `2`.
- Flags are recognised only before the pattern; after the pattern they
  are paths, as with every flag here. Repeating a flag is harmless
  (`flag_set` is idempotent), but there is no way to turn one back off.
- No config file or environment variable involvement.
- None of the three implies another, and none lifts the recursive
  binary-file skip or `-g`/`--glob` filtering. In particular
  `--hidden --no-ignore --follow` together is still **not** upstream
  `-uuu`: binary files found in recursion are still skipped (there is
  no `-a`/`--text`/`--binary` override in the subset).

## 3. `--hidden` and `--no-ignore`

### Hidden rule

- The check is per entry during recursion (`collect_dir` +
  `path_is_hidden` in `src/path.prr`): an entry whose **name** has
  length ≥ 2 and starts with `.` is skipped — files not searched,
  directories not descended. `.` and `..` never reach the check (the
  walker drops them). The target of a symlink is irrelevant; only the
  link's own name decides (see §4).
- `--hidden` lifts exactly that check. It does not lift ignore rules:
  a hidden file matched by a `.gitignore` rule is still skipped under
  `--hidden` alone. It does not follow links and does not un-skip
  binary files.
- `.gitignore`/`.ignore` files are *read* regardless of `--hidden`
  (rule loading does not depend on the hidden rule); whether they are
  *searched* is the hidden rule — skipped by default, searched under
  `--hidden` unless an ignore rule or glob excludes them.

### `.git` special case

- An entry named exactly `.git`, at any depth, is skipped unless
  **both** `--hidden` and `--no-ignore` are given. `--hidden` alone
  does not enter it; `--no-ignore` alone does not either (it is still
  hidden). Under both, it is walked like any directory, still subject
  to glob filtering of its files, the binary skip, and — if it is a
  symlink — `--follow` for descent.
- This matches the upstream-observed combination behaviour recorded in
  `docs/PARITY.md`, but no test case pins it yet (§6).

### Ignore rule

- `--no-ignore` disables ignore handling wholesale: `load_ignores`
  returns immediately (no `.gitignore`/`.ignore` in the tree is read)
  and `ign_decision` always allows. It lifts nothing else — hidden
  entries stay skipped (except the `.git` interaction above), links
  stay unfollowed, binary/glob filtering stays.
- There are no granular switches: no `--no-ignore-vcs`,
  `--no-ignore-dot`, `--no-ignore-global`, `--no-ignore-parent`,
  `--no-ignore-exclude`, and no `--ignore-file`. Correspondingly the
  subset never reads global gitignore, `.git/info/exclude`,
  `.rgignore`, or rules from parent directories above the named root —
  `--no-ignore` has nothing extra to disable there. Pattern semantics
  themselves are `docs/step2/parity-gitignore.md`'s subject, including
  the deliberate divergence that `.gitignore` is honoured without a
  git repository (upstream requires one unless `--no-require-git`).
- Filtering order in `collect_dir`: hidden/`.git` check first, then
  ignore decision, then type dispatch (descend / collect / follow).
  A filtered-out entry is skipped silently — in particular a hidden
  or ignored symlink is never `stat`ed, so a broken or looping one
  produces no error (matching upstream's fixed behaviour here).

## 4. `--follow`

### What is followed

- The walker (`src/walk.prr`) maps `d_type` to `1` file, `2` dir,
  `3` other — symlinks, FIFOs, sockets, devices, and `DT_UNKNOWN` are
  all `3`. Without `--follow`, type `3` entries found in recursion
  are skipped silently. With `--follow`, each surviving type `3`
  entry is classified by `stat` (syscall 4, follows the whole link
  chain in one call) via `stat_full`/`mode_kind` in `main.prr`:
  - regular file → collected under the **link path**, subject to
    `-g` glob filtering and the recursive binary skip, exactly like a
    real file;
  - directory → descended under the link path, after a second ignore
    check with `isdir=1` (the first check saw only `d_type`, so
    directory-only ignore patterns like `link/` are decided here) and
    the visited check below. Ignore files physically inside the
    target are then loaded relative to the link path, and rules match
    traversal paths (`link/sub/file`), never canonicalised targets;
  - anything else (FIFO, socket, device) → skipped silently, never
    opened. This is load-bearing: opening a FIFO would block.
- Side effect of the type-`3` collapse: a `DT_UNKNOWN` regular file or
  directory (some filesystems) is skipped in recursion without
  `--follow`, and only rescued by the `stat` classification with it.
  Upstream classifies unknown types regardless; this is a known
  divergence, not a feature.
- `--follow` is an opt-in escape from the searched tree: a followed
  link may point anywhere the process can read. There is no
  confinement or canonicalisation. That is upstream parity, stated
  plainly so it is not mistaken for safety.
- File links are not deduplicated: two links to one file, or a link
  plus the real file, are each searched and reported under each path.

### Loop protection: global visited set, not ancestor stack

This is the largest honest divergence from upstream. `vis_seen_add`
keeps a **global, never-popped** set of `(st_dev, st_ino)` directory
identities for the whole run, shared across all named roots. Under
`--follow`: each explicit root directory is seeded into the set, and
every real or link-reached directory is checked-and-added before
descent; an already-seen directory is not descended again.

Consequences, all deliberate subset behaviour, none upstream parity:

- Loops terminate: `root/self -> .` and `root/sub/up -> ..` resolve to
  already-seen identities and are skipped **silently** — no stderr
  message, exit by matches (`0`/`1`), never `2` for the loop itself.
  Upstream reports `File system loop found: …` and exits `2`.
  `tests/cases/49_symlink_loop.sh` accepts `0` or `2`; this
  implementation is the `0` shape.
- Diamonds are searched **once**, not once per path: two links to the
  same directory, a link to a sibling subtree, or a link plus the real
  directory — whichever is encountered first in `getdents64` order
  wins, the rest are silently skipped. Which link path reports the
  matches is therefore filesystem-order-dependent; output sorting
  happens after collection and does not fix this. Upstream searches
  each path. (`docs/PARITY.md` records this as "same dir via two
  links searched once".)
- The set leaks across roots: overlapping roots (`pat . ./sub`) or the
  same root twice under `--follow` do not re-descend already-seen
  subdirectories, though files directly in a re-named root are still
  collected again (the root itself is always walked; only descent
  into seen children is suppressed). Without `--follow` there is no
  visited set at all and overlapping roots duplicate fully.
- Without `--follow`, bind-mount loops are not detected either; the
  only backstop is the depth cap: `collect_dir` past depth 64 sets
  the error flag (exit `2`, no message). The cap also bounds
  `--follow` walks, though the visited set makes it hard to reach.

### Errors under `--follow` (mostly: silence)

- Broken symlink, link-chain loop (`a -> b -> a`, `ELOOP`), or any
  other `stat` failure on a type `3` entry: skipped silently, no
  stderr, no exit-`2`. Upstream errors on each. A tree whose only
  match is behind a broken link exits `1` here, `2` upstream.
- A real directory whose `stat` fails under `--follow` is descended
  anyway (the visited check is skipped); failure then surfaces, if at
  all, as the generic `cannot open directory` error from the walk.
- An unreadable followed directory errors like an unreadable real
  one: message on stderr, error flag set, siblings still searched,
  exit `2`.

## 5. Explicit paths bypass all three

- A path named on the command line is classified with following
  `stat` and is always searched/descended, with or without any of
  the three flags: explicit hidden file, explicit ignored file, and
  explicit symlink to file or directory all work by default
  (`tests/cases/20_recursive_hidden_skip.sh` pins the hidden-file
  case). Explicit files also bypass glob filtering and the binary
  skip. An explicit `.git` directory is walked; its children are
  then subject to the normal recursion rules.
- The bypass is only for the named path itself: inside an explicitly
  named directory, hidden/ignored/linked children still need their
  respective flags.
- A broken explicit symlink (or any nonexistent explicit path)
  errors: `no such file` on stderr, exit `2`, other paths still
  searched.
- Honest edge: an explicitly named non-directory that is not a
  regular file (FIFO, device) is pushed as an explicit file and
  opened. Recursion never opens specials (§4), but the explicit
  path can block on a FIFO. Upstream parity is not claimed here;
  changing it is its own decision.

## 6. Combinations at a glance

| Flags | Hidden | Ignored | `.git` | Links in recursion | Binary in recursion |
|---|---|---|---|---|---|
| (none) | skipped | skipped | skipped | skipped | skipped |
| `--hidden` | searched | skipped | skipped | skipped | skipped |
| `--no-ignore` | skipped | searched | skipped | skipped | skipped |
| `--follow` | skipped | skipped | skipped | followed (visited-once) | skipped |
| `--hidden --no-ignore` | searched | searched | **entered** | skipped | skipped |
| `--hidden --follow` | searched | skipped | skipped | followed, incl. hidden-named links | skipped |
| `--no-ignore --follow` | skipped | searched | skipped | followed, incl. ignored-named links | skipped |
| all three | searched | searched | entered | followed | skipped |

"searched"/"followed" always remain subject to glob filtering, the
binary skip, and (for directories under `--follow`) the visited set.

## 7. Verification targets and gaps

Existing cases this note must stay consistent with:
`20_recursive_hidden_skip` (default hidden skip, explicit hidden file),
`42_gitignore` / `43_gitignore_negation` / `56_nested_ignore` (ignore
rules), `44_no_ignore`, `45_hidden_flag` (hidden files and directories,
`-n`/`-l`/`-c`), `48_follow_symlink` (link file + link dir under link
paths, sorted), `49_symlink_loop` (termination, file reported once,
exit `0` or `2`). `scripts/rg_diff.sh` diffs `--hidden` and
`--no-ignore` against upstream in recursion, but its `--follow` cases
name the link explicitly — recursive follow is not diffed there.

Not pinned by any case yet, and therefore not claimed: the `.git`
both-flags rule; diamond/sibling-link searched-once; broken or
chain-loop link silence and exit code; hidden-named or ignored-named
link under `--follow` with/without the other flags; visible link into
a hidden/ignored target directory; absence of `-L`/`-u` (usage error);
flag-after-pattern treated as path; overlapping roots under
`--follow`. Each needs a case before its row above is called verified,
and the whole note remains unverified until CI is green on the exact
commit that carries it.
