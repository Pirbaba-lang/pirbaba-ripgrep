# Step 3 — file types: `-t`/`-T`/`--type-list`/`--type-add`/`--type-clear`

> **Status: spec, not implementation.** Through Step 2 there is no type
> registry and no `-t`/`-T` (`docs/PARITY.md`: `missing`; README "Not yet").
> This document defines the Step 3 subset: the semantics that must match
> upstream ripgrep, the deliberately reduced built-in registry we ship
> (§6), the named divergences that reduction causes, and the tests that
> prove it. Nothing here is a verified-working claim until CI is green on
> the exact commit.
>
> Upstream behaviour was probed empirically against local `rg 14.1.0`
> (`rg --help`, `rg --type-list`, fixture trees, 2026-12-20). Re-verify
> against the `rg` version CI uses before claiming parity; the type
> registry grows between upstream releases, so the oracle version is part
> of any parity claim.

## 1. CLI surface (subset)

```sh
pirbaba-ripgrep -t rust PATTERN [PATH ...]
pirbaba-ripgrep -trust PATTERN [PATH ...]          # attached value
pirbaba-ripgrep --type rust PATTERN [PATH ...]
pirbaba-ripgrep --type=rust PATTERN [PATH ...]
pirbaba-ripgrep -T rust PATTERN [PATH ...]         # --type-not
pirbaba-ripgrep --type-not=rust PATTERN [PATH ...]
pirbaba-ripgrep --type-list                        # no PATTERN, §5
pirbaba-ripgrep --type-add 'foo:*.foo' -t foo PATTERN [PATH ...]
pirbaba-ripgrep --type-clear rust --type-add 'rust:*.txt' -t rust PATTERN .
```

- `-t`/`--type` and `-T`/`--type-not` are **repeatable** and form **one
  ordered selection list**; interleaving order is preserved and decides
  conflicts (§2). `--type-add`/`--type-clear` are likewise repeatable and
  apply in command-line order (§5).
- A short flag with a value consumes the rest of its token, else the next
  argument: `-nt rust` is `-n -t rust`; `-tn` selects type `n` (and
  errors, §7). A missing value (`-t` last) is a usage error, exit `2`.
- Flags stay before `PATTERN`, per the Step 1 CLI contract
  (`docs/CLI.md`). **Divergence:** upstream accepts flags after the
  pattern/paths; here `-t` after `PATTERN` is a path. Named, not hidden —
  same divergence as `-g` (`docs/step2/parity-glob.md` §1).
- Type names are **case-sensitive** and matched exactly: `-t RUST` is an
  unknown type, exit `2` (§7). There is no comma list (`-t rust,py` is
  one unknown name) and no `!` negation (`-t '!rust'` is unknown; use
  `-T`). The one special name is `all` (§3).
- Type settings are **per-invocation only**. Nothing is persisted; there
  is no config file in this subset, so `--type-add` must be repeated on
  every run (upstream says the same, with `RIPGREP_CONFIG_PATH` as its
  workaround — config files are out of scope here, §9).

## 2. Decision algorithm (the core semantics)

A *type* is a name bound to a set of filename globs (§4). Each candidate
file found by recursion is decided by the ordered selection list:

1. Find the **last** selection (`-t` or `-T`) whose type's globs match
   the candidate's basename.
   - Last match is `-t` → candidate is **in**.
   - Last match is `-T` → candidate is **out**.
2. If **no** selection matches:
   - If the list contains **any** `-t` → candidate is **out** (a `-t`
     list is a whitelist: unmatched means excluded).
   - If the list contains **only** `-T` → candidate is **in** (a `-T`
     list is a blacklist: unmatched means included).
   - Empty list → no type filtering at all.

This is the same shape as the `-g` decision
(`docs/step2/parity-glob.md` §2), with types in place of globs. Worked
examples (all probed upstream; fixture: `a.rs`, `b.py`, `c.txt`, `x.h`,
where `x.h` matches both `c` and `cpp`):

| Selections | `a.rs` | `b.py` | `c.txt` | `x.h` | Why |
|---|---|---|---|---|---|
| `-t rust` | in | out | out | out | whitelist |
| `-t rust -t py` | in | in | out | out | `-t`s union |
| `-T rust` | out | in | in | in | blacklist |
| `-t rust -T rust` | out | out | out | out | last match wins; unmatched out |
| `-T rust -t rust` | in | out | out | out | order flipped, `a.rs` back in |
| `-t c -T cpp` | out | out | out | out | `x.h` matches both; later `-T` wins |
| `-T cpp -t c` | out | out | out | in | later `-t` wins for `x.h` |
| `-t rust -T py` | in | out | out | out | `c.txt` unmatched, `-t` present ⇒ out |

Notes:

- A file may match several types at once (overlapping globs, aliases in
  §6); there is no "the" type of a file. Only the selection list decides.
- Selecting the same type twice is harmless; the later occurrence is the
  one that can win.
- Directories are never type-matched for descent: a directory whose name
  happens to match a type glob is still descended (or pruned) by the
  ignore/hidden rules, not by types. Types decide **files**. (Probed:
  `--type-add 'foo:.hdir' -t foo` did not rescue a hidden directory;
  see §4 for the hidden-file asymmetry.)

## 3. The special type `all`

`-t all` behaves as if `-t` were given for **every type in the registry
at that point on the command line** (built-ins §6 plus any `--type-add`
already seen, minus any `--type-clear` already seen); `-T all` likewise
with `-T`. It is an expansion into the selection list at its position,
not a flag:

- `-t all` = whitelist mode: only files recognised by some type are
  searched. `d.RS` (uppercase extension, matches nothing) and `y.zzz`
  are out; `Makefile`, `e.md`, `a.rs` are in.
- `-T all` = blacklist mode: only **unrecognised** files are searched
  (`d.RS`, `y.zzz` in; everything typed out).
- Position matters: `-t all -T rust` searches recognised non-Rust files;
  `-T all -t rust` searches only Rust files (the later `-t rust` is the
  last match for `a.rs`, and unmatched files stay out because a `-t`
  exists). Both probed.
- Expansion is a snapshot of **names**: `--type-add 'foo:*.zzz' -t all`
  recognises `*.zzz`; `-t all --type-add 'foo:*.zzz'` does not (the
  expansion happened before `foo` existed). But the globs behind a name
  are the **final** registry's: `-t rust --type-add 'rust:*.txt'`
  searches `*.txt` too, and `-t all --type-clear rust` is an
  unknown-type error (§7), because the expanded `rust` selection no
  longer resolves.
- `all` is not itself a registry entry: it never appears in
  `--type-list`, `--type-add 'all:*.zzz'` is an invalid definition
  (exit `2`), and `--type-clear all` is a silent no-op (clearing an
  unknown name, §5).
- Degenerate case: if the registry is empty when `all` expands (every
  shipped type cleared, §5), the expansion is zero selections and there
  is **no type filtering** — probed upstream by clearing all 203 types:
  `-t all` then searched everything. Subset: replicate; it falls out of
  the expansion model for free. Do not special-case it into an error.

## 4. What a type glob matches, and precedence

- **Basename only, case-sensitive.** Type globs are matched against the
  file's basename at any depth, never against directory components:
  `rust: *.rs` matches `sub/f.rs`; a custom `foo:sub/*.rs` matches
  nothing (the basename contains no `/`), while `foo:f.rs` matches
  `sub/f.rs` and `foo:**/*.rs` matches every `*.rs` (probed). Glob
  syntax is the Step 2 glob subset (`*`, `?`, `[...]`, `{a,b}`, `\x`
  escapes — `foo:*.{txt,md}` probed working); a glob containing `/`
  is accepted but can only match via a leading `**/`-style pattern.
  Case is exact: `*.rs` does not match `d.RS`; `foo:*.RS` matches only
  `d.RS`. There is no `--iglob` equivalent for types.
- **Precedence** (highest first), per upstream help ("lower precedence
  than both the `-g/--glob` flag and any rules found in ignore files")
  and probing; this is the walker order already recorded in
  `docs/step2-analysis/rg-glob.md` §6:
  1. **Explicit command-line paths bypass types entirely.**
     `-t rust needle c.txt` and `-T rust needle a.rs` both search the
     named file. Stdin (`-` or piped) is never type-filtered. An
     explicitly named *directory* is descended and types apply to its
     contents normally.
  2. **`-g`/`--iglob` decision** — a glob match beats types in both
     directions: `-g '*.py' -t rust` searches the `.py` files;
     `-g '*.rs' -T rust` still searches the `.rs` files (both probed).
     "Both filters must pass" is **not** upstream behaviour.
  3. **Ignore files** (`.ignore`, `.gitignore`, …) — an ignored file is
     not rescued by `-t`: with `b.py` gitignored, `-t py` searched only
     `sub/g.py` (probed). Conversely a type exclusion does not override
     an ignore whitelist; ignore decides first, types only see
     candidates ignore let through (or made no decision on).
  4. **Type selection** (§2).
  5. **Hidden** — only reached when types made no whitelist decision.
     Consequence, probed: a hidden *file* matching a `-t` type **is**
     searched without `--hidden` (`-t rust` found `.hidden.rs`), exactly
     like a `-g` whitelist match; a hidden *directory* is still pruned
     (`.hdir/x.rs` needed `--hidden`), because the directory itself
     matches no type and types never decide descent (§2). With only
     `-T`, hidden files stay hidden.
- **Binary files:** types decide whether a file is a candidate; binary
  detection still decides whether its lines print. `-t` including a
  binary file does not make it text (upstream needs `-a`/`--text`).
- Types compose with every output mode unchanged (`-l`, `-c`, `-n`,
  context, `--files` if/when it lands): they only shrink the candidate
  set. Exit codes are the Step 1 contract: `0` match, `1` no match
  (including "type filter excluded everything"), `2` error, `2` wins.

## 5. `--type-list`, `--type-add`, `--type-clear`

### `--type-list`

- Prints the **effective registry** — built-ins (§6) as modified by every
  `--type-add`/`--type-clear` on the command line, in whatever position
  they appear — one type per line, sorted by name:
  `name: glob1, glob2, …` (comma+space separated, globs in registry
  order). Example lines: `rust: *.rs`, `py: *.py, *.pyi`.
- It is a special mode: no search, no `PATTERN` required, and a pattern
  or path argument is ignored (`--type-list needle` lists types, probed).
  But parsing is all-or-nothing first: `--type-list --bogus` and
  `-t bogus --type-list` are exit `2` with empty stdout (probed) — the
  list does not rescue a bad flag or an unknown selected type.
- Exit code: `0` if at least one type was printed, `1` if the effective
  registry is empty (every type cleared — reachable in this subset by
  clearing the §6 list; upstream needs all 203 cleared, probed exit `1`,
  empty stdout). Errors remain `2`.
- Subset output will differ from upstream's by design (§6): fewer lines,
  plus the `pirbaba` extension line. `rg_diff` must compare `--type-list`
  against a golden file for **our** registry, never byte-compare with
  upstream; individual shared lines (e.g. `rust: *.rs`) must match
  upstream exactly.

### `--type-add TYPESPEC`

- Form: `name:glob` — exactly one glob per flag; repeat the flag to add
  more (`--type-add 'foo:*.txt' --type-add 'foo:*.md'` gives
  `foo: *.txt, *.md`, probed). A comma in the glob is a literal comma,
  not a separator (`foo:*.txt,*.md` matches neither file, probed).
- If `name` is new, a new type is created; if it exists (built-in or
  previously added), the glob is **appended** to its set:
  `--type-add 'rust:*.txt'` makes `rust: *.rs, *.txt` and `-t rust`
  search both (probed). Duplicate globs are not deduplicated upstream;
  subset may keep duplicates — matching is unaffected, only
  `--type-list` shows them twice.
- **Include directive:** `name:include:other1,other2` copies the
  *current* globs of the named types into `name` (further `--type-add`s
  may append more). It is a **snapshot at that point**: 
  `--type-add 'src:include:rust' --type-add 'rust:*.txt' -t src` does
  **not** search `*.txt`, while adding to `rust` *before* the include
  does (both probed). `--type-list` shows the expanded globs, never the
  directive (`src: *.py, *.pyi, *.rs` for `include:rust,py` — sorted
  glob order in list output is upstream's; subset must pin one order in
  its golden file and keep it stable).
- Name rules: Unicode letters/digits only upstream; subset restricts to
  ASCII `[A-Za-z0-9]+` (named divergence — a non-ASCII type name errors
  here, works upstream). `all` is rejected as a name (§3). The included
  names must already exist at that point: including an unknown, cleared,
  or not-yet-defined type — including `name` itself — is an invalid
  definition, exit `2` (all probed). Empty glob, empty name, missing
  `:`, `include:` with an empty or trailing-comma list: invalid
  definition, exit `2`.
- The glob is validated at parse time with the Step 2 glob rules:
  `--type-add 'foo:['` is exit `2` naming the glob
  (`error parsing glob '[': unclosed character class…` upstream),
  before any searching, empty stdout.
- Position vs selections: a type may be selected before it is defined
  (`-t foo --type-add 'foo:*.txt'` works, probed) — selection names are
  validated against the **final** registry (§7). Only `all`-expansion
  (§3) and `include:` snapshots are position-sensitive.

### `--type-clear TYPE`

- Removes `TYPE` and all its globs from the registry at that point.
  Later `--type-add` may redefine it from scratch:
  `--type-clear rust --type-add 'rust:*.txt' -t rust` searches only
  `*.txt` (probed). Clearing after adding removes the additions too.
- Clearing a name that does not exist (never defined, already cleared,
  or `all`) is a **silent no-op**, exit unaffected (probed:
  `--type-clear bogus` searched normally). It is not an unknown-type
  error — that error is only for `-t`/`-T` selections (§7).
- If the final registry has no such type, selecting it anywhere on the
  line is unknown-type exit `2`, whether the selection came before or
  after the clear (probed both orders). Clearing also shrinks `all`
  expansions that come after it (§3) and removes the `--type-list` line.

## 6. Built-in registry we ship (subset scope)

Upstream `rg 14.1.0` ships **203 types**. We ship **35**: the types this
project's own tree and its users' day-to-day searches need, with glob
sets copied from upstream's `--type-list` output for those names (so a
shared name means the same files), plus one extension. This table is
the contract; `--type-list` prints exactly these lines (sorted by name)
when no `--type-add`/`--type-clear` is given.

| Type | Globs |
|---|---|
| `asm` | `*.S`, `*.asm`, `*.s` |
| `c` | `*.[chH]`, `*.[chH].in`, `*.cats` |
| `cpp` | `*.[ChH]`, `*.[ChH].in`, `*.[ch]pp`, `*.[ch]pp.in`, `*.[ch]xx`, `*.[ch]xx.in`, `*.cc`, `*.cc.in`, `*.hh`, `*.hh.in`, `*.inl` |
| `cs` | `*.cs` |
| `csharp` | `*.cs` (alias of `cs`) |
| `css` | `*.css`, `*.scss` |
| `csv` | `*.csv` |
| `docker` | `*Dockerfile*` |
| `go` | `*.go` |
| `h` | `*.h`, `*.hh`, `*.hpp` |
| `html` | `*.ejs`, `*.htm`, `*.html` |
| `java` | `*.java`, `*.jsp`, `*.jspx`, `*.properties` |
| `js` | `*.cjs`, `*.js`, `*.jsx`, `*.mjs`, `*.vue` |
| `json` | `*.json`, `*.sarif`, `composer.lock` |
| `kotlin` | `*.kt`, `*.kts` |
| `lock` | `*.lock`, `package-lock.json` |
| `lua` | `*.lua` |
| `make` | `*.mak`, `*.mk`, `[Gg][Nn][Uu]makefile`, `[Gg][Nn][Uu]makefile.am`, `[Gg][Nn][Uu]makefile.in`, `[Mm]akefile`, `[Mm]akefile.am`, `[Mm]akefile.in` |
| `markdown` | `*.markdown`, `*.md`, `*.mdown`, `*.mdwn`, `*.mdx`, `*.mkd`, `*.mkdn` |
| `md` | same as `markdown` (alias) |
| `php` | `*.php`, `*.php3`, `*.php4`, `*.php5`, `*.php7`, `*.php8`, `*.pht`, `*.phtml` |
| `pirbaba` | `*.prr` — **extension**: unknown upstream; dogfooding this repo's own language. Named divergence, excluded from `rg_diff`. |
| `py` | `*.py`, `*.pyi` |
| `python` | `*.py`, `*.pyi` (alias of `py`) |
| `ruby` | `*.gemspec`, `*.rb`, `*.rbw`, `.irbrc`, `Gemfile`, `Rakefile`, `config.ru` |
| `rust` | `*.rs` |
| `sh` | `*.bash`, `*.bashrc`, `*.csh`, `*.cshrc`, `*.ksh`, `*.kshrc`, `*.sh`, `*.tcsh`, `*.zsh`, `.bash_login`, `.bash_logout`, `.bash_profile`, `.bashrc`, `.cshrc`, `.kshrc`, `.login`, `.logout`, `.profile`, `.tcshrc`, `.zlogin`, `.zlogout`, `.zprofile`, `.zshenv`, `.zshrc`, `bash_login`, `bash_logout`, `bash_profile`, `bashrc`, `profile`, `zlogin`, `zlogout`, `zprofile`, `zshenv`, `zshrc` |
| `sql` | `*.psql`, `*.sql` |
| `toml` | `*.toml`, `Cargo.lock` |
| `ts` | `*.cts`, `*.mts`, `*.ts`, `*.tsx` |
| `typescript` | same as `ts` (alias) |
| `txt` | `*.txt` |
| `xml` | `*.dtd`, `*.rng`, `*.sch`, `*.xhtml`, `*.xjb`, `*.xml`, `*.xml.dist`, `*.xsd`, `*.xsl`, `*.xslt` |
| `yaml` | `*.yaml`, `*.yml` |
| `zig` | `*.zig` |

Consequences of the subset, stated plainly:

- **The other ~168 upstream names are unknown types here** (`ada`,
  `haskell`, `license`, `tf`, …): `-t ada` is exit `2` (§7) where
  upstream searches. This is the subset's biggest divergence and must
  be named in `docs/PARITY.md` when types land; `rg_diff` cases may
  only use §6 names (plus custom `--type-add` names). Growing the table
  is a data-only change — add the upstream line verbatim, extend the
  `--type-list` golden file — and needs no semantics change.
- `-t all` / `-T all` recognise strictly fewer files than upstream
  (e.g. `*.hs`, `LICENSE` are "unrecognised" here, recognised there),
  and `pirbaba` makes `*.prr` recognised here only. `all` cases in
  `rg_diff` must use fixture files whose recognition agrees, or be
  excluded by comment citing this section.
- Aliases are independent registry entries with identical globs, as
  upstream: `--type-clear py` leaves `python` intact, and
  `--type-add 'py:*.pyw'` does not extend `python`. No aliasing
  mechanism exists or is needed.
- Overlapping entries are intentional (`x.h` ∈ `c` ∩ `cpp` ∩ `h`;
  `Cargo.lock` ∈ `toml` ∩ `lock`; `composer.lock` ∈ `json` ∩ `lock`).
  §2's last-match rule is what makes overlaps well-defined.

## 7. Errors and exit codes

All type errors are usage errors: message on **stderr naming the
offending name/spec**, **empty stdout**, **exit `2`**, and **no search
performed** — validate the whole command line (all selections against
the final registry, all `--type-add` specs) before searching, so a bad
type never yields partial output. Exact wording need not match
upstream; the upstream forms probed in 14.1.0 are:

| Case | Upstream stderr | Subset |
|---|---|---|
| unknown selected type `-t bogus` / `-T bogus` | `rg: unrecognized file type: bogus` | **must** exit `2`, name the type |
| unknown because cleared (`--type-clear rust -t rust`, either order) | `rg: unrecognized file type: rust` | **must** match |
| upstream-only name (`-t ada`) | (searches) | **divergence:** exit `2` as unknown (§6) |
| case mismatch `-t RUST`, empty `-t ''`/`--type=`, `-t rust,py`, `-t '!rust'` | `unrecognized file type: <value>` | **must** match |
| missing value (`-t`/`-T`/`--type-add`/`--type-clear` last) | `rg: missing value for flag -t: …` | **must** exit `2` |
| malformed spec (`--type-add bogus`, `foo:`, `:*.txt`, `foo-bar:*.x`, `all:*.x`) | `rg: invalid definition (format is type:glob, e.g., html:*.html)` | **must** exit `2`, name the spec |
| bad include (`include:bogus`, `include:` empty, self-include, include of cleared type) | same `invalid definition` | **must** exit `2` |
| invalid glob in spec (`foo:[`) | `rg: error parsing glob '[': unclosed character class; missing ']'` | **must** exit `2`, name the glob |
| `--type-clear bogus` | (silent no-op) | **must** match — not an error |
| type filter matches no file | empty output, exit `1` | **must** match — never an error |
| `--type-list`, registry non-empty / empty | exit `0` / `1` | **must** match (§5) |
| matches / none / error in search | `0` / `1` / `2`, `2` wins | unchanged Step 1 contract |

One bad selection poisons the line even if others are fine
(`-t rust -t bogus` → exit `2`, no output), and even alongside
`--type-list` (§5). There is no "warn and continue" mode.

## 8. Acceptance tests

Step 3 types are not done until cases pin, at minimum (mirrored in
`rg_diff` against the pinned oracle where the subset claims parity;
§6 divergences excluded by comment citing this file):

1. Whitelist/blacklist core: `-t rust`, `-t rust -t py`, `-T rust`,
   unmatched-file behaviour in each; `-t` matching nothing → exit `1`.
2. Last-match-wins both orders: `-t rust -T rust` vs `-T rust -t rust`;
   overlapping types `-t c -T cpp` vs `-T cpp -t c` on `x.h`.
3. `all`: `-t all` excludes `d.RS`/`y.zzz`, includes `Makefile`;
   `-T all` the inverse; `-t all -T rust` and `-T all -t rust`;
   `--type-add` before vs after `-t all` (snapshot); clear-everything
   then `-t all` (no filtering) and `--type-list` exit `1`.
4. Matching rules: basename at depth (`sub/f.rs`), case sensitivity
   (`d.RS` not `rust`), exact-name globs (`Makefile`, `Cargo.lock` ∈
   `toml` and `lock`), alias independence (`--type-clear py` keeps
   `python`).
5. Precedence: explicit file and stdin bypass; `-g '*.py' -t rust`
   and `-g '*.rs' -T rust` (glob wins); gitignored `b.py` not rescued
   by `-t py`; hidden file rescued by `-t rust`, hidden directory not
   rescued without `--hidden`.
6. `--type-list`: golden file equals §6 exactly (35 lines, sorted,
   `name: globs` format); reflects `--type-add` (new + appended +
   include-expanded) and `--type-clear`; pattern argument ignored;
   bad flag / unknown `-t` alongside → exit `2`, empty stdout.
7. `--type-add`/`--type-clear`: new type, append to built-in, redefine
   after clear, clear-after-add, clear-unknown no-op, include snapshot
   both orders, select-before-define, `-t pirbaba` on `*.prr`
   (extension case, not in `rg_diff`).
8. Errors, each exit `2` with empty stdout: `-t bogus`, `-T bogus`,
   `-t RUST`, `-t ''`, missing value, `--type-add bogus`, `foo:`,
   `all:*.x`, `foo:[`, `include:bogus`, self-include,
   cleared-then-selected.

## 9. Out of scope for Step 3 (named, not silent)

The remaining ~168 upstream built-in types (data-only growth path in
§6); config-file persistence of type definitions
(`RIPGREP_CONFIG_PATH`); non-ASCII type names; `--pre-glob` (needs
`--pre`); any case-insensitive type matching; Windows path-separator
handling (targets are Linux until Pirbaba's other targets are
run-verified). Flags-after-pattern remains the standing CLI divergence
(§1), shared with `-g`.
