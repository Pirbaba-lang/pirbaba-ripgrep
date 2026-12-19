# Step 2 analysis — ripgrep symlink follow / loop semantics

Status: analysis only. Nothing here is implemented or verified in
pirbaba-ripgrep yet; `--follow` stays unclaimed until cases 48/49 (and the
extra cases proposed in §7) pass in CI on the exact commit.

Reference behaviour below is upstream ripgrep's documented `-L/--follow`
contract, cross-checked against a locally installed `rg 14.1.0`
(`rg --help` text plus throwaway fixtures in `/tmp`). Where the two could
differ by version, the documented contract wins and the fixture result is
noted as observed, not guaranteed.

## 1. The semantics to match

### 1.1 Default: symlinks found during recursion are not followed

- A symlink encountered while walking a directory — to a file, to a
  directory, broken, or part of a chain loop — is skipped silently. No
  output, no stderr, no effect on the exit code. In particular a broken
  link inside a searched tree is **not** an error by default.
- This is what makes loops impossible without `--follow`: the walk only
  ever descends into real directories.

### 1.2 Explicit paths are always followed, flag or not

- A symlink named explicitly as a `PATH` argument is followed regardless
  of `-L`: a link to a file is searched as that file, a link to a
  directory is recursed into. Results are reported under the path as
  given / constructed from the link path, never resolved to the target
  path.
- An explicitly named broken link, or a link chain that loops
  (`a -> b -> a`), is an error: message on stderr, exit `2`, other paths
  still searched. This is the kernel resolving the path and failing
  (`ENOENT` / `ELOOP`, "Too many levels of symbolic links"), not
  walk-level loop detection.
- Explicit-path privileges apply through the link: an explicitly named
  link to a binary/hidden file is searched (binary notice / matches as
  for an explicit binary file), exactly as if the target had been named.

### 1.3 `-L` / `--follow`: follow links found during recursion

- `-L` and `--follow` are the same flag. `--no-follow` disables it.
  Observed: when both appear, the **last one wins**
  (`-L --no-follow` = default, `--no-follow -L` = follow). This matters
  for config-file/alias layering upstream; here it just means the flag
  must be set/cleared, not accumulated (see §5.1).
- A followed link to a regular file is searched and reported under the
  link path. A followed link to a directory is descended into, and
  everything under it is reported under `<link-path>/...`. Chains
  (link → link → file/dir) resolve transparently; relative and absolute
  targets behave identically.
- Filtering applies to the path as traversed, not to the target:
  - a link whose **name** is hidden (`.link`) is skipped unless
    `--hidden`; a non-hidden link to a hidden target file **is**
    searched;
  - a link whose name is gitignored is not followed (observed);
  - inside a followed directory, hidden entries are still skipped and
    binary files are still skipped, same as in a real directory;
  - a followed link to a binary file is skipped in recursion (it is not
    "explicit"), same as a real binary file.
- A followed link to a non-regular, non-directory target (FIFO, socket,
  device) is skipped silently — observed for FIFO. It must never be
  opened: opening a FIFO for reading blocks.
- Broken links and chain-loop links found during recursion become
  errors under `-L`: stderr message per link, search continues, final
  exit `2` even if matches were found (`2 > 0 > 1`). Upstream wording
  is e.g. `rg: <path>: No such file or directory (os error 2)` and
  `... Too many levels of symbolic links (os error 40)`; exact wording
  is not part of our parity claim, but path + reason + stderr + exit 2
  are. (`--no-messages` suppresses the messages upstream but the exit
  code stays `2`; that flag is out of scope here unless named.)

### 1.4 Directory loops: ancestor detection, not global visited

This is the subtle part. Under `-L`, a directory link that points to one
of its own **ancestors** in the current descent (including itself:
`root/self -> .`, `root/sub/up -> ..`) is a file-system loop:

- the link is not descended into (the walk terminates, and the real
  files are reported exactly once — not once per trip around the loop);
- it is reported as an error on stderr — upstream:
  `rg: File system loop found: <link> points to an ancestor <ancestor>`;
- the final exit code is `2`, even when matches were found and printed.
  Case 49 currently accepts `0` or `2`; matching ripgrep means `2`, and
  the case should be tightened to `2` when `-L` lands.

Equally important is what is **not** a loop — there is no global
"already visited" set and no deduplication of any kind:

- **Diamond:** two sibling links to the same directory are both
  descended into; the same file is reported under both link paths.
  Same for two links to the same file, a link plus the real file, and
  hard links. All duplicates are reported.
- **Overlapping explicit roots** (`rg -L pat real/ tree/link-to-real`,
  or the same file named twice) are searched once per root/argument.
  Loop state must therefore be per-descent, reset between roots.
- A link to a directory that was visited earlier but is no longer an
  ancestor (a cousin subtree) is descended into again.

So the correct model is an **ancestor stack**: push each directory's
identity before descending into its children, pop it when the descent
returns, and refuse (with the loop error) only a directory whose
identity is already on the stack. A global visited set would pass case
49 and silently break the diamond case — the classic wrong
implementation.

### 1.5 Two different "loops", two different mechanisms

| Kind | Example | Detected by | Result under `-L` |
|---|---|---|---|
| Directory ancestor loop | `root/sub/up -> ../..` | walker, identity vs ancestor stack | not descended, stderr, exit 2 |
| Symlink chain loop | `a -> b -> a` (file or dir link) | kernel, `ELOOP` on `stat`/`open` | cannot resolve, stderr, exit 2 |
| Broken link | `link -> missing` | kernel, `ENOENT` on `stat` | stderr, exit 2 (silent without `-L` in recursion; always error if explicit) |

Chain loops need no code beyond treating a failed `stat` under `-L` as
an error — the kernel caps chain resolution (40 levels on Linux)
itself. Only the ancestor loop needs walker state, because each
individual resolution succeeds; it is the composition that diverges.

### 1.6 Identity: `(st_dev, st_ino)` of the resolved directory

- Directory identity is the `(st_dev, st_ino)` pair from `stat`
  (following links), not the path string: `root/self -> .`,
  `root/sub/up -> ..`, and an absolute link back to `root` are the same
  directory by identity and different by string. String comparison
  also false-positives on `a/../a`-style spellings of non-loop paths.
- Both halves are required: inode numbers are only unique within one
  filesystem (`st_dev`), and one filesystem holds many directories.
- The identity pushed must be the **resolved target's**, for real and
  linked directories alike: a cycle can pass through a mix
  (`real/ -> link -> real2/ -> link -> real/`), and a link can point at
  a real ancestor directory that was never itself reached via a link.
  Checking only linked directories, or pushing the link's own
  `lstat` identity, misses both.
- Bind mounts produce the same aliasing without any symlink; uniform
  ancestor checking on every descended directory covers that for free.

## 2. Where pirbaba-ripgrep stands today

- `src/walk.prr`: `walk_type_map` maps `DT_REG=8 → 1`, `DT_DIR=4 → 2`,
  everything else → `3` ("other"). Symlinks (`DT_LNK=10`) are
  indistinguishable from FIFOs, sockets, and `DT_UNKNOWN=0`.
- `src/main.prr`: `collect_dir` recurses on type 2, collects type 1,
  silently drops type 3. That is exactly ripgrep's **default** for
  links (and FIFOs), so default behaviour is already right; there is
  simply no `-L` flag — `--follow`/`-L` are currently usage errors
  (exit 2), which is the honest Step 1 state recorded in
  `docs/PARITY.md` / `docs/CLI.md` ("symlinked directories are not
  descended into; a symlink named explicitly is followed").
- Explicit links already work by construction: `run_search` classifies
  each `PATH` with `stat_mode` (syscall 4 = `stat`, follows links), so
  an explicit link to a directory goes to `collect_dir` (whose
  `open(O_RDONLY|O_DIRECTORY)` also follows) and a link to a file is
  collected as explicit. An explicit broken/looping link fails `stat`
  and already produces stderr + exit 2. §1.2 needs tests, not code.
- `stat_mode` already reads the x86_64 `struct stat` layout
  (`st_mode` u32 at byte 24, read as word 3). The same buffer gives
  `st_dev` at byte 0 (word 0) and `st_ino` at byte 8 (word 1) — no new
  syscall is needed for identity, only a wider return than mode alone.
- `src/st2_symlink.prr` (Step 2 selftest module) models the
  `(dev, ino)` table: insert returns `1` new / `0` already present
  (loop) / `-1` invalid-or-full, plus remove-on-exit. That is the
  ancestor-stack model of §1.4, including the crucial remove
  (`st2sy_muchho`) that makes diamonds work. It is a model only — not
  wired into `main.prr` / `collect_dir` yet.

## 3. Gaps in the `st2_symlink` model before it can be the real stack

1. **Capacity 16 is a depth limit, not a table size.** As an ancestor
   stack, entries live only for the current descent, so the table size
   caps directory depth. Real trees exceed 16 easily (observed fixture:
   40-deep nesting with a loop link at the bottom is handled by rg).
   The production version must grow (or be sized from a depth budget
   far above realistic trees) and "full" must never silently skip a
   directory or, worse, descend unchecked. Failing the whole search
   with exit 2 on overflow is acceptable; silently treating a new
   directory as a loop (or as safe) is not. Note the model's
   duplicate-check-before-full-check ordering is right and should be
   kept: on a full table an actual loop is still reported as a loop.
2. **Signedness.** `st_dev`/`st_ino` are unsigned 64-bit; Pirbaba
   `songkhya` is signed. Equality comparison is unaffected, but the
   model's validity rule (`dev >= 0`, `ino >= 1`, `-1` = empty slot)
   rejects legitimate identities whose high bit is set and collides
   with the empty sentinel. In practice dev/ino values are small, but
   the production table should track occupancy separately (count /
   explicit used-flag) instead of overloading `-1`, and drop the
   sign-based validity check. `ino == 0` should still be treated as
   "no identity" (some filesystems report it for synthetic entries);
   a directory with no usable identity cannot be loop-checked — the
   safe options are descend-with-depth-cap or error, never descend
   forever.
3. **It is a set, not a stack.** Insert/remove by value is fine for
   correctness (ancestors are unique by construction — a duplicate is
   refused before pushing), but the caller discipline is the contract:
   push before descending, pop on **every** exit path from
   `collect_dir`, including error paths. A missed pop turns the stack
   into a global visited set and breaks diamonds; a missed push breaks
   loop detection. Making push/pop a matched pair around the recursive
   call, in one place, is the whole game.

## 4. Design for wiring `-L` in

### 4.1 Flag

- New flag bit `32` (existing: 1 `-n`, 2 `-i`, 4 `-F`, 8 `-c`, 16 `-l`).
  Parse `-L` in combined short flags, `--follow`, and `--no-follow`.
- Set/clear idempotently, last wins. Note the existing parser
  accumulates with `flags = flags + bit`, so repeating a flag corrupts
  neighbouring bits (`-n -n` reads as `-i`); `--follow --no-follow`
  cannot be expressed that way at all. Add set/clear helpers and use
  them at least for bit 32 — fixing all bits is the same three lines
  and removes a latent bug, but is a separate, named change.
- Update `--help`, `docs/CLI.md`, `docs/PARITY.md` in the same change;
  until then `--follow` must keep erroring rather than half-working.

### 4.2 Walker type

- `walk_type_map`: add `DT_LNK=10 → 4` (symlink). Type 3 remains
  FIFO/socket/device/unknown and is always skipped in recursion.
- `DT_UNKNOWN=0` filesystems: entries arrive as type 3 and are skipped
  today (known Step 1 limitation). Under `-L` this also hides links.
  The fix, when taken, is an `lstat` (syscall 6) fallback for type 3
  to reclassify — needed for default-mode correctness on such
  filesystems too, so it should not be smuggled in as part of `-L`;
  name it separately. Until then, `-L` inherits the limitation and
  the docs must say so.

### 4.3 `collect_dir` under `-L`

For each entry, after the existing hidden-name check (which applies to
the link name, §1.3) and any ignore/glob check on the joined path:

- type 1 (regular file): collect as today (`explicit = 0`).
- type 2 (real directory): ancestor-check its resolved identity, push,
  recurse, pop. (Checking real directories too is what catches
  link → real-ancestor and bind-mount cycles, §1.6.)
- type 4 (symlink), **without** `-L`: skip silently, no `stat` at all
  (default mode pays nothing for links).
- type 4, **with** `-L`: `stat` the joined path (follows the chain):
  - `stat` fails (`ENOENT` broken, `ELOOP` chain loop, `EACCES`, …):
    stderr `pirbaba-ripgrep: <path>: ...`, set error (exit 2),
    continue with siblings. Distinguishing the errno in the message is
    nice-to-have; path + failure is the contract. (Current
    `stat_mode` collapses all failures to `-1`; returning the raw
    negative errno is a small change if wording parity is wanted.)
  - target is a regular file: collect with `explicit = 0` (binary
    skip applies, §1.3), reported under the link path.
  - target is a directory: ancestor-check the **target's**
    `(dev, ino)`; if present, loop error (stderr naming link and
    ancestor path if tracked, §4.4), set error, do not descend;
    otherwise push, recurse on the joined link path, pop.
  - target is anything else: skip silently (never open a FIFO).
- The root of each explicit directory argument is pushed before
  walking it and popped after, so `root/self -> .` is caught at depth
  1, and overlapping roots (§1.4) each start from an empty stack.
  This applies with and without `-L`? Without `-L` no link is
  followed, so no cycle is possible through links — but a bind-mount
  cycle is. Keeping the check always-on costs one `stat` per
  directory; restricting it to `-L` matches ripgrep's documented
  contract ("will check for symbolic link loops" is stated under
  `--follow`). Recommendation: always-on if the per-directory `stat`
  is already being paid for other reasons, otherwise `-L`-only, and
  say which in `docs/CLI.md`. Do not leave it accidental.

### 4.4 Ancestor stack storage

- One stack per run, stored in the `G` state buffer (new offsets:
  stack ptr / depth / capacity), passed implicitly via `g` like
  everything else — `collect_dir(g, p, len)` keeps its signature.
- Entry: `dev`, `ino`, and optionally the path ptr/len of the
  directory as descended, so the loop error can name the ancestor the
  way upstream does. Path storage must outlive the descent: the
  joined-path buffers in `collect_dir` already live exactly that long
  (freed after the recursive call returns), so storing the pointer is
  safe if — and only if — pop happens before that free. Order the
  code so this is obvious.
- Grow geometrically like `paths_push` does; on allocation failure,
  error exit 2 rather than descending unchecked (§3.1).
- Depth is also bounded by C-stack recursion in `collect_dir` and by
  the 423-byte walk path scratch (`walk_shuru` rejects longer paths).
  A deep-but-legitimate tree, or a loop-free chain of directory links
  each lengthening the path, hits the path cap before any loop check:
  that must stay a loud error (exit 2), never truncation — which
  would search the wrong directory. Note the cap also bounds how
  pathological a missed loop could get, but it is not a substitute
  for detection: `root/self/self/self/...` grows the path each level
  and would error on length after reporting the same file dozens of
  times. Case 49's exact-once stdout check catches that failure mode.

### 4.5 Races (TOCTOU), honestly

`stat`-then-descend is inherently racy: a link can be repointed
between the identity check and the `open` in `walk_shuru`, and a
directory can be swapped for a link after classification. Upstream
(and every `find -L`-style walker) has the same window; closing it
needs `openat`/`O_NOFOLLOW` fd-relative traversal, which is out of
scope. The guarantee we claim is: **a static tree cannot make the
walk diverge or repeat files through a loop.** A concurrently mutated
tree can produce errors or missed/duplicated results, bounded by the
path-length cap. State this in the docs rather than implying more.

## 5. Exit-code and error summary

| Situation | Default | `-L` | Explicit path |
|---|---|---|---|
| Link to file/dir in tree | skipped, silent | searched under link path | searched (either mode) |
| Broken / chain-loop link in tree | skipped, silent | stderr, exit 2, continue | stderr, exit 2, continue |
| Directory ancestor loop | impossible via links | not descended, stderr, exit 2, real files once | root link itself is descended once; inner loop links as per `-L` column |
| Link to FIFO/socket/device | skipped, silent | skipped, silent, never opened | (existing explicit-file behaviour; unchanged) |
| Diamond / duplicate links | skipped | both searched, duplicates reported | overlapping roots searched per root |
| Matches found + any above error | — | exit 2 (matches still printed) | exit 2 |

## 6. What cases 48/49 already pin down

- `tests/cases/48_follow_symlink.sh`: default skips link-to-file and
  link-to-dir (exit 1 for target-only phrases); `--follow` finds both,
  reported under link paths, in sorted order, across plain/`-n`/`-l`/
  `-c`; `--follow` no-match is exit 1. This covers §1.1 and the happy
  path of §1.3. Note it uses `--follow` only — `-L` and `--no-follow`
  are untested.
- `tests/cases/49_symlink_loop.sh`: self link (`root/self -> .`) plus
  ancestor link (`root/sub/up -> ..`) under `--follow`; 10 s timeout
  guard; stdout must be the real file exactly once; exit `0` or `2`.
  Covers termination + no-repeat for §1.4. To match ripgrep, tighten
  exit to exactly `2` and assert the loop is mentioned on stderr when
  `-L` lands — as written, a silently-skipping implementation passes,
  which is a defensible subset but not parity, and `docs/PARITY.md`
  should say which one we ship.

## 7. Proposed additional cases (not yet written)

1. `-L` short form and `--no-follow` last-wins both orders
   (`-L --no-follow` skips, `--no-follow -L` follows); `-Ln` combined.
2. Explicit link to file and to directory **without** `-L` (searched,
   reported under link path); explicit broken link and explicit
   chain-loop link (stderr, exit 2) with and without `-L`.
3. Broken link and chain-loop link (`a -> b -> a`) inside a tree:
   silent exit 0/1 by default; stderr + exit 2 under `-L`, with the
   real match still printed.
4. Diamond: two sibling dir links + two file links to one target
   under `-L` — all four paths reported, exit 0, no loop error.
   This is the case a global-visited implementation fails.
5. Cousin revisit: link to a subtree already walked via another
   branch — searched again, no error.
6. Overlapping explicit roots under `-L` (real dir + link to it):
   contents reported under both roots, no loop error.
7. Hidden link name skipped under `-L`; non-hidden link to hidden
   file searched; hidden file inside a followed directory skipped;
   binary target of a followed file link skipped in recursion but
   searched when named explicitly.
8. Link to FIFO inside tree under `-L`: skipped, terminates (timeout
   guard), no error. Guards against opening non-regular targets.
9. Deep tree (>16 levels) with a loop link at the bottom under `-L`:
   terminates, file reported once, exit 2. Guards the §3.1 capacity
   trap in the `st2_symlink` model.
10. Link chain to a directory (link → link → dir) and relative-target
    links (`../sibling`) under `-L`; absolute link back to an
    ancestor (identity, not string, detection).
11. Loop error does not stop siblings: tree with a loop link, a broken
    link, and matches in two real subdirectories — all matches
    printed, exit 2.

## 8. Open questions for the integrator

- Ship loop-as-error (exit 2, ripgrep parity) or loop-as-silent-skip
  (case 49's weaker allowance)? Recommendation: parity, exit 2.
- Ancestor checking always-on vs `-L`-only (§4.3, bind mounts vs one
  `stat` per directory in default mode).
- `DT_UNKNOWN` `lstat` fallback: separate named change, or bundled?
  It affects default mode on some filesystems, so separate.
- Error message wording: keep our `pirbaba-ripgrep: <path>: ...`
  shape, or mirror upstream's `File system loop found: ... points to
  an ancestor ...`? `rg_diff.sh` comparisons may care; decide before
  writing case assertions on stderr.
- Pirbaba std gaps this exposes for `docs/PIRBABA_PROBLEMS.md`: no
  `readdir` (already logged), no `stat`/`lstat` wrapper exposing
  dev/ino/mode (raw syscalls 4/6 + hand-read struct layout), no
  errno stringification. Each is a dogfooding data point for the
  creator chat, with the usual right-sized agent recommendation.
