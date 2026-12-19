# Step 2 — Robust symlink following and loop protection

Design only. Nothing in this document is implemented or verified yet; the
proof gate remains CI on the exact commit that implements it. It specifies
`-L` / `--follow` / `--no-follow` for pirbaba-ripgrep: how symlinks are
classified, when they are followed, how filesystem loops are detected
without hanging, duplicating, or silently escaping the searched tree, and
what errors and exit codes result.

Existing test cases this design must satisfy:

- `tests/cases/48_follow_symlink.sh` — default recursion skips a symlinked
  file and a symlinked directory; `--follow` searches both, reporting them
  under the **link paths** (not target paths), in sorted path order, with
  `-n` / `-l` / `-c` behaving as for regular files.
- `tests/cases/49_symlink_loop.sh` — `--follow` over `root/self -> .` and
  `root/sub/up -> ..` terminates promptly, reports the one real file
  exactly once, and exits `0` or `2`. This design chooses **`2`**: a loop
  is reported on stderr (ripgrep parity), the match is still printed.

## 1. Where Step 1 stands

Grounded in the current tree, so the implementation delta is explicit:

- `src/walk.prr` maps `d_type` to `1` file (`DT_REG=8`), `2` dir
  (`DT_DIR=4`), `3` other. Symlinks (`DT_LNK=10`), FIFOs, sockets, devices,
  and `DT_UNKNOWN=0` are all collapsed into `3`, and `collect_dir` in
  `src/main.prr` only recurses into `2` and only collects `1`. Symlinks are
  therefore skipped in recursion today, which also makes loops impossible
  (`docs/ARCHITECTURE.md`, "Directory walking").
- An explicitly named `PATH` is already followed: `run_search` classifies
  it with `stat_mode` (raw `stat`, syscall 4 — follows links), and
  `search_file` opens by path. `docs/CLI.md` promises this; keep it.
- There is no `--follow` flag, no `lstat`, and no file-identity
  (`st_dev`/`st_ino`) handling anywhere. `stat_mode` returns only the mode
  word (offset 24 of the x86-64 `struct stat`, which is correct) and
  copies the path into a fixed 4096-byte buffer **without a length
  check** — a long explicit path overflows it. The new stat helper must
  fix that, not copy the pattern.
- Flag bits in `parse_args` are `1` (`-n`), `2` (`-i`), `4` (`-F`), `8`
  (`-c`), `16` (`-l`), accumulated by addition. Addition is not
  idempotent: `-i -i` adds `4` and silently becomes `-F`. Adding a
  negatable flag on top of that arithmetic is unsafe; see §7.
- Collection and search are separate phases: `collect_dir` gathers paths,
  `paths_sort` sorts them, then `search_file` opens each by path. Output
  order is therefore deterministic, but a collected path is re-resolved at
  open time (see §8, races).
- Path length is capped at 423 bytes by the walk scratch buffer
  (`st+600`); deeper trees error rather than truncate. Symlink following
  makes long *display* paths easy to reach (link prefix + target subtree),
  so this cap will be hit in normal `--follow` use unless addressed (§8).

## 2. Semantics contract

| Situation | Default (no `-L`) | `-L` / `--follow` |
|---|---|---|
| Symlink to file, found in recursion | Skipped silently | Searched; reported under link path |
| Symlink to dir, found in recursion | Not descended, silent | Descended; children reported under link path |
| Symlink named explicitly as `PATH` (file or dir) | **Followed** (Step 1 behaviour, ripgrep parity) | Followed |
| Broken symlink in recursion | Skipped silently | Error on stderr, exit `2`, other paths still searched |
| Broken symlink named explicitly | Error, exit `2` (as today: `stat` fails) | Error, exit `2` |
| Dir symlink forming a loop (§3) | Not descended, silent | Error on stderr, not descended, exit `2`, siblings still searched |
| Link chain to a file/dir (`a -> b -> c`) | Skipped in recursion | Resolved by the kernel in one `stat`; searched once under the first link's path |
| Link chain loop (`a -> b -> a`, or >40 links) | Skipped in recursion | `stat` fails `ELOOP`; error, exit `2` |
| Symlink to FIFO / socket / device | Skipped silently | Skipped silently — **never opened** (§5) |
| Two links to the same dir/file (diamond) | Skipped | Searched **twice**, once under each link path (§3) |
| Link to a sibling subtree (not an ancestor) | Skipped | Descended; duplicates under both paths are correct |
| Hidden symlink (name starts with `.`) | Skipped (hidden rule) | Still skipped unless hidden files are enabled; the *target's* name/location does not matter |
| Ignored symlink (ignore/glob rules match the link path) | Skipped | Skipped, and **no error** even if broken or looping (§6) |
| Link into a hidden/ignored target dir from a visible name | Skipped | Descended; ignore rules then apply to traversal paths inside, and ignore files found in the target dir are read relative to the link path |
| Unreadable target dir (permission) | Not descended, silent | Error, exit `2`, siblings still searched |
| Binary file reached via link | — | Same binary skip as a regular collected file; explicit link to binary is searched, as an explicit binary file is today |

Further rules:

- `--follow` is opt-in escape from the searched tree. There is no
  confinement/canonicalisation sandbox: a followed link may point anywhere
  the process can read. That is ripgrep parity and must be stated in
  `docs/CLI.md`, not implied safe.
- Each explicit root is independent. Overlapping roots (`rg -L pat . ./sub`,
  or the same link twice) are searched per root, duplicates included, as
  ripgrep does. Loop state never leaks between roots.
- Depth limits, if/when `--max-depth` lands, count a followed link as one
  level, same as a real directory. A dir link at the depth boundary is not
  descended and produces no loop error (no descent was attempted); a file
  link at the boundary is still searched.
- Exit-code precedence is unchanged: error (`2`) over match (`0`) over
  no-match (`1`). A loop or broken link with no matches anywhere exits
  `2`, never `1`. Matches found before/after an error are still printed.

## 3. Loop protection: ancestor identity, not visited-set

### 3.1 The rule

Maintain a stack of the **ancestors of the directory currently being
walked**, identified by `(st_dev, st_ino)` pairs. Before descending into
any directory — real or reached via symlink — `stat` it (following links)
and compare its identity against every entry on the ancestor stack:

- **Match → loop.** Do not descend. Report
  `pirbaba-ripgrep: File system loop found: <child> points to an ancestor <ancestor>`
  on stderr (ripgrep's wording), set the error flag (exit `2`), continue
  with siblings. Each looping link is reported once, when encountered;
  in case 49 that is two errors (`self`, `sub/up`) and one stdout line.
- **No match → descend**, pushing the identity (and display path, for the
  error message) before recursing and popping it on return.

Checking real directories too, not only links, also catches bind-mount
loops (`mount --bind` of an ancestor into itself), which loop even
without `-L`. Cost is one `stat` per directory descended — acceptable;
regular files are never `stat`ed for loop purposes.

### 3.2 Why not the alternatives

- **Global visited-set** (never descend the same `(dev,ino)` twice) is
  wrong: it breaks diamonds and sibling links, which ripgrep searches
  under each path (verified against upstream behaviour and implied by
  case 48's link-path reporting). Only *ancestry* makes traversal
  non-terminating; revisiting a subtree via a different branch is finite
  and is the user's explicit request under `-L`.
- **Path-string / canonicalisation comparison** (`readlink`, realpath,
  `..` collapsing) is fragile: the same directory has many spellings
  (`.`, `..`, absolute, through other links, bind mounts), canonicalising
  is itself racy, and Pirbaba has no realpath in std. `(st_dev, st_ino)`
  is the kernel's identity: spelling-independent, mount-aware. `st_ino`
  alone is insufficient (inode numbers collide across filesystems);
  `st_dev` alone is meaningless. Both words, compared as unsigned 64-bit.
  Do not use `d_ino` from `getdents64`: for a symlink it is the *link's*
  inode, not the target's, and it carries no device.
- **Depth cap alone** turns a loop into a huge duplicate-reporting walk
  that eventually errors (or hits the 423-byte path cap and errors for
  the wrong reason). A depth/resource guard is still needed as a safety
  valve (§8), but it is not loop detection.

### 3.3 Seeding the stack: ancestors above the root

The stack for a root directory is seeded with the root itself **and its
physical ancestors up to `/`**. A link inside the root pointing at the
root's parent (or higher) is therefore a loop immediately, not after
walking everything above the root once and re-entering. This matches
current upstream `ignore`-crate behaviour (`check_symlink_loop`
deliberately does not stop at the traversal root); older ripgrep releases
walk the above-root tree once before erroring — we deliberately diverge
from that, because escaping the named root and reporting files outside it
is the surprising, less robust outcome. Case 49 is unaffected either way.

Seeding without canonicalisation: start from the root path, repeatedly
append `/..` and `stat`, collecting identities until an identity repeats
its predecessor (that is `/`, whose parent is itself). The kernel resolves
each `..` physically, including when the root itself was reached through
a symlink, so the chain is the true physical ancestry. Cap the iterations
(e.g. 4096) and treat exceeding it as an error, never a silent partial
seed. Display paths for above-root ancestors are the constructed
`root/../..` spellings — adequate for an error message; exact wording
parity with ripgrep here is not claimed.

For an explicit root that is a symlink to a directory, the seed is built
from the *target's* ancestry (the `stat`/`..` walk does this naturally),
and the root is descended whether or not `-L` was given (§2). Links
*inside* it still require `-L`.

### 3.4 What ancestor checking does not bound

A DAG of links can still cause exponential re-traversal without any
ancestor repeat (each level links twice into the level below). That is
inherent to ripgrep's semantics too; `--max-depth` is the user's tool.
This design adds resource guards so the failure mode is a clear error,
not a hang or crash (§8), but does not invent a visited-set or file-count
cap that would silently change results.

## 4. Classification: `d_type` first, `stat` only when needed

Extend `walk_type_map` so the caller can distinguish the cases it must
treat differently. Proposed return values (only `collect_dir` consumes
them today):

| Value | Meaning | Source |
|---|---|---|
| `0` | end of entries | — |
| `1` | regular file | `DT_REG=8` |
| `2` | directory | `DT_DIR=4` |
| `3` | other special (FIFO, socket, device) | `DT_FIFO=1`, `DT_SOCK=12`, `DT_CHR=2`, `DT_BLK=6` |
| `4` | symlink | `DT_LNK=10` |
| `5` | unknown | `DT_UNKNOWN=0` |

Caller policy per entry (after hidden/ignore filtering, §6):

- `1` → collect as today. No `stat`.
- `2` → `stat` for identity, ancestor check (§3), descend.
- `3` → skip silently. Never open: opening a FIFO blocks, opening
  `/dev/zero` never ends. This applies with and without `-L`.
- `4` → without `-L`: skip silently (no `stat`, so broken/hidden/ignored
  links cost nothing and error never). With `-L`: `stat` the link path
  (kernel resolves the whole chain):
  - `ENOENT`/`ENOTDIR` → broken-link error, exit `2`.
  - `ELOOP` → chain-loop error (`too many levels of symbolic links`),
    exit `2`. Distinct message from the ancestor-loop message: the link
    never resolves to a directory at all.
  - `EACCES` and other errnos → error with the path, exit `2`.
  - regular file → collect under the link path.
  - directory → ancestor check, then descend under the link path.
  - special → skip silently, never open (§5).
- `5` (`DT_UNKNOWN`, some filesystems) → `lstat` to classify, then apply
  the same policy as the resulting type (including: if it is a symlink
  and `-L` is off, skip). This also fixes the Step 1 limitation noted in
  `docs/ARCHITECTURE.md` where unknown-type regular files are skipped in
  recursion. `lstat` failure here (entry vanished mid-walk) is an error,
  exit `2`, siblings continue.

Mode decoding from `st_mode`: mask `S_IFMT = 0o170000 = 61440`;
`S_IFREG = 32768`, `S_IFDIR = 16384`, `S_IFLNK = 40960`,
`S_IFIFO = 4096`, `S_IFSOCK = 49152`, `S_IFCHR = 8192`,
`S_IFBLK = 24576`. Note the existing `is_dir_mode` computes
`mode / 16384 % 16 == 1`, which is equivalent for directories; new code
should use explicit mask arithmetic via the `st_bitops` idioms (Pirbaba
has no bitwise operators in current usage) and be covered by a self-test
over all seven type values.

Syscalls (x86-64 Linux, the only target today): `stat=4`, `lstat=6`,
`fstat=5`. All take `(path, buf)`; `struct stat` is 144 bytes with
`st_dev` at offset 0, `st_ino` at 8, `st_mode` (u32) at 24 — the offset
`stat_mode` already reads. The new helper returns the raw negative errno
on failure (`-2`, `-13`, `-20`, `-36`, `-40`, …) so the caller can pick
the message; it must not collapse failures to `-1` the way `stat_mode`
does, because broken vs chain-loop vs permission are distinct contract
rows in §2.

## 5. Special files are never opened from recursion

The single most dangerous follow bug is opening whatever a link points
at. A link to a FIFO blocks `open` until a writer appears; a link to
`/dev/zero` or a device produces unbounded input; a link to a socket
errors. Therefore:

- Classification (§4) is by `st_mode` **before** any open, and only
  `S_IFREG` is ever collected from recursion, link or not.
- The same applies to real special files found in recursion (type `3`):
  skip silently, with or without `-L`.
- Explicitly named special paths keep today's behaviour (they are pushed
  as explicit files and opened) — changing that is out of scope here, but
  it must not be *extended*: `--follow` must not make recursion open
  specials. If explicit-FIFO handling is ever revisited, it is its own
  decision with its own test (timeout-guarded, like case 49).

## 6. Filtering order: hidden/ignore before follow errors

A link the user has filtered out must not produce errors. Upstream fixed
exactly this (ignored broken symlink under `-L` reporting an error);
adopt the fixed behaviour:

1. **Name/path filters first**: hidden check, ignore rules, and glob
   filters are evaluated against the link's traversal path/name. If
   filtered → skip silently, no `stat`, no error — broken, looping, or
   otherwise. (Without `-L` this is automatic since links are never
   `stat`ed; the rule matters under `-L`.)
2. **Then `stat`** (only under `-L`, or for `DT_UNKNOWN` classification).
   Broken/chain-loop/permission errors are reported only for links that
   survived filtering.
3. **Directory-only ignore patterns** (`link/`) can only be decided once
   the target is known to be a directory, i.e. after step 2. So after
   `stat`, re-check dir-only rules against the link path; if ignored,
   skip descent silently — including suppressing the loop error for an
   ignored looping link. Loop checking (§3) runs after this, immediately
   before descent.

Ignore semantics inside a followed directory follow the traversal path,
not the canonical target: patterns are matched against
`link/sub/file`, and `.gitignore`/`.ignore` files physically inside the
target are loaded as if at `link/`. Two links to the same directory may
therefore legitimately yield different file sets if path-based rules
differ. That is ripgrep's model; do not canonicalise paths for matching.

## 7. Flag parsing

- New bit: `32`. `-L` and `--follow` set it; `--no-follow` clears it.
  **Last occurrence wins** (`-L --no-follow` = off, `--no-follow -L` =
  on), matching ripgrep's negated-flag convention. `-L` combines with
  other short flags (`-Ln`, `-nL`).
- Replace additive accumulation with idempotent set/clear helpers for
  **all** flags (`flag_set(g, bit)` / `flag_clear(g, bit)` built on the
  existing `flag_ache` test), fixing the `-i -i` → `-F` corruption noted
  in §1. Repeating any flag, including `-LL`, is harmless. This is a
  prerequisite, not an optional cleanup: `--follow --follow` under
  addition would set bit `64` and silently disable following.
- `--help` text gains `-L/--follow` (and `--no-follow`); unknown-flag
  handling is unchanged (exit `2`). `--follow` after the pattern is a
  path, as with every flag today.
- No environment variable or config file involvement in Step 2.

## 8. Robustness beyond the loop check

### 8.1 Races (TOCTOU)

Collection and search are separate phases and paths are re-resolved at
open time, so a link (or its target) can be swapped between `stat` during
the walk and `open` during search — e.g. replaced by a FIFO (hang) or a
different file (wrong results reported under the collected path). In
decreasing order of strength:

1. **Record identity at collection**: extend the collected-path record
   (today `ptr, len, explicit`, 24 bytes in `paths_push`) with
   `dev, ino` for recursion-collected files (from the §4 `stat` for
   links/`DT_UNKNOWN`; regular files would need a `stat` too if this is
   applied uniformly — decide explicitly: links-only is cheaper and
   covers the new surface, uniform is simpler to reason about).
2. **Validate at open**: open with `O_RDONLY|O_NONBLOCK|O_CLOEXEC`
   (`0|2048|524288`), `fstat` the fd, require `S_IFREG` and, where
   recorded, matching `(dev,ino)`; on mismatch, error exit `2` and do
   not search. `O_NONBLOCK` makes a swapped-in FIFO open succeed
   immediately instead of blocking, so the `fstat` check can reject it;
   it is harmless for regular files. Explicit paths keep current open
   semantics unless separately decided.
3. **Fd-relative traversal** (end state, larger change): walk with
   `openat(dirfd, name, O_RDONLY|O_DIRECTORY|O_NOFOLLOW)` for real dirs
   and without `O_NOFOLLOW` for followed links, `newfstatat` for
   classification, `getdents64` on the fd. This removes path-length caps
   from traversal, makes each descent atomic w.r.t. the parent directory
   actually walked, and makes ancestor seeding a `..`-fd chain. It needs
   4-argument syscalls (`openat=257`, `newfstatat=262`) via Pirbaba's
   `systemcall6` — that route must be probed in CI like `getdents64` was,
   and logged as a Pirbaba problem if it fails, not assumed.

Recommendation: Step 2 implements §3–§7 with path-based traversal plus
(1)+(2) for followed links, and treats (3) as the named follow-up if the
423-byte cap or race window bites in practice. Whichever is chosen, the
doc/test contract in §2 does not change.

### 8.2 Resource guards (fail loudly, never hang or crash)

- **Depth**: `collect_dir` recursion keeps the parent walk fd open while
  descending, so depth consumes fds (soft `RLIMIT_NOFILE` is commonly
  1024), 16 KiB walk buffers, and call stack. Add an explicit depth
  counter with a ceiling (propose 512) that errors
  (`directory nesting too deep`, exit `2`) instead of dying on `EMFILE`
  or stack overflow. The constant is a safety valve, not semantics; state
  it in `docs/CLI.md` if shipped.
- **Path length**: display paths are heap-built in `collect_dir` already;
  the 423-byte walk scratch cap is the binding constraint. Either raise
  the scratch (walk state is 16 KiB with the getdents buffer at `st+1024`;
  growing scratch means moving that buffer — a layout change to document
  in `walk.prr`) or go fd-relative (§8.1.3). Until then, exceeding the cap
  under `--follow` must remain a clean error, never truncation (today's
  behaviour), and a test must pin that.
- **Ancestor stack**: heap-grown doubling buffer like `paths_push`;
  allocation failure is an error exit `2`, never a silently skipped loop
  check. Skipping the check on OOM would reintroduce the hang this design
  exists to prevent — fail closed.
- **EINTR**: retry `stat`/`lstat`/`open` on `-4`, as `walk_bhoro` already
  retries `getdents64`.

### 8.3 Determinism

Stdout stays deterministic via collect-then-sort (case 48 depends on it).
Stderr error order currently follows `getdents64` order and is **not**
guaranteed; tests must not depend on it (case 49 correctly doesn't).
Sorting entries per directory before processing would make traversal and
error order deterministic too, at the cost of buffering each directory's
entries; note as an optional follow-up, not a Step 2 requirement.

## 9. Implementation sketch (for the implementing step)

New module `src/symlink.prr`, prefix `sym_`, state-buffer style, small
functions, ≤6 args, no mutable globals (P8/P9 rules in
`docs/ARCHITECTURE.md`):

- `sym_stat(path, len, follow, out)` — `stat`/`lstat` into a caller
  buffer; writes `dev, ino, mode` words; returns `0` or negative errno.
  Allocates `len+1+144` (or uses fd-relative names if §8.1.3 lands);
  length-checked copy, fixing the `stat_mode` overflow. `stat_mode`
  becomes a wrapper or is replaced at its one call site.
- `sym_mode_kind(mode)` — `1` file, `2` dir, `3` special, `4` link,
  from the `S_IFMT` mask.
- Ancestor stack in a state buffer: header words `count, cap, entries`;
  each entry 32 bytes: `dev, ino, path_ptr, path_len` (path copy owned by
  the entry, freed on pop, kept only for the error message).
  `sym_anc_push(st, dev, ino, path, len)`, `sym_anc_pop(st)`,
  `sym_anc_find(st, dev, ino)` → index or `-1`.
- `sym_seed_ancestors(st, root, len)` — §3.3 `..` chain.
- Error emitters in `main.prr` style (`truti_lekho`): loop, broken,
  chain-loop, generic `path: cannot stat`. Set `g` error word (`g+40`)
  in every case; never abort the walk for a per-entry error.

`main.prr` changes: flag bit `32` + set/clear helpers (§7);
`collect_dir` gains the ancestor-stack address (store it in `g` at a new
offset, e.g. `g+96`, with depth at `g+104`, rather than widening every
signature); entry policy per §4/§6; `run_search` seeds a fresh stack per
explicit root directory and frees it after. `walk.prr` changes:
`walk_type_map` returns `4`/`5` per §4, header comment updated.

Ordering inside `collect_dir` per entry: hidden check → ignore/glob
check → classify/`stat` → dir-only ignore re-check → ancestor check →
descend or collect. Every early exit from a descent pops the ancestor
entry; push/pop pairing must hold on error paths too (a leaked entry
causes false loop errors for later siblings — test for it, §10).

## 10. Test plan

Existing: cases 48 and 49 must pass unchanged. New cases (timeout-guarded
wherever a hang is the failure mode, fixtures in `mktemp -d`, skip
gracefully if `ln -s` is unavailable, following case 48's pattern):

1. **Loop shapes**: self-link; ancestor link at depth ≥2; mutual links
   `a/to_b -> ../b`, `b/to_a -> ../a` (each subtree reported once, loop
   errors, exit `2`); link to root via absolute path, via `..` spelling,
   and via a chain through another link; link above the root (§3.3:
   immediate loop error, nothing outside the root reported); root given
   as `.` with an `up -> ..` link.
2. **No false loops**: diamond dir links (searched twice); sibling link
   to a subdir (duplicates under both paths); two links to the same file;
   same explicit root given twice; overlapping roots. All exit `0`, exact
   stdout pinned.
3. **Broken/chain**: broken link under `-L` (exit `2`, matches still
   printed); broken link default (silent, exit by matches); chain
   `a->b->file` and `a->b->dir` under `-L`; chain loop `a->b->a` (`ELOOP`
   error, exit `2`); broken/loop with no matches (exit `2`, not `1`).
4. **Specials**: link to a FIFO and a real FIFO in the tree, with and
   without `-L` — terminates, silent, FIFO never opened (timeout guard is
   the assertion); link to `/dev/null` skipped silently.
5. **Filtering**: hidden link to outside file/dir under `-L` (skipped;
   found when hidden enabled if that flag exists in the step); ignored
   broken link and ignored looping link under `-L` (no stderr, exit by
   matches); dir-only ignore pattern `link/` suppressing descent and
   loop error; visible link into a hidden-named target dir (descended).
6. **Explicit roots**: link-to-dir and link-to-file as `PATH` without
   `-L` (followed, as today); broken explicit link (exit `2`); explicit
   link-to-dir containing an inner link (inner requires `-L`).
7. **Flags**: `-L`, `--follow`, `--no-follow` last-wins both orders,
   `-Ln` combined, `-LL` and `--follow --follow` idempotent, `-i -i`
   regression (must not become `-F`), `--follow` after pattern treated
   as path.
8. **Errors continue**: unreadable target dir (`chmod 000`, skip if
   running as root) plus a matching sibling — match printed, exit `2`;
   loop link ordered before and after a matching file (both reported).
9. **Stack hygiene**: a looping link in one subtree must not cause false
   loop errors in a later sibling subtree (push/pop pairing); deep real
   tree (e.g. 100 levels) with a link back to the root at the bottom.
10. **Limits**: display path longer than 423 bytes via link prefix —
    clean error or success per §8.2 decision, never truncation/hang;
    self-test (`st_*` style) for `sym_mode_kind` over all `S_IFMT`
    values and ancestor push/find/pop, so a compiler-level regression
    localises without the full walk.

## 11. Non-goals and open decisions

- No `--one-file-system`, `--max-depth`, or `--no-messages` in this
  design; they interact (§2) but are separate flags/steps. If
  `--no-messages` lands later, it suppresses loop/broken messages but
  the exit code question (still `2`?) must be decided then — ripgrep
  keeps the error status.
- No global deduplication, no canonical-path output, no confinement.
- Windows/macOS symlink semantics are out of scope (Linux x86-64 only,
  as today); the `struct stat` offsets in §4 are x86-64-specific and
  must be re-derived per target, not assumed portable.
- Open for the implementing step to decide and record: identity recording
  for all collected files vs links only (§8.1); depth ceiling value
  (§8.2); raise walk scratch vs fd-relative traversal (§8.1.3/§8.2);
  per-directory entry sorting (§8.3). None of these change the §2
  contract; all change cost. Bring the choice to the gate with CI
  evidence, per roadmap discipline.
- Pirbaba std gaps this exposes (log via `docs/PROBLEMS_PROTOCOL.md`, do
  not silently work around): no `stat`/`lstat` API (R5 already logged),
  no `openat`/`newfstatat` helper, `systemcall6` route unproven in this
  repo. A std `fail_tothyo`-style stat returning dev/ino/mode would
  delete most of `sym_stat`.
