# Type registry coverage — `-t`/`-T`/`--type-list` vs upstream `rg`

Snapshot of the source as read 2026-12-20 (Step 6), diffed against
`rg 14.1.0 --type-list` (**203 types**). Audit only: no `prg` binary was
built or run; claims below are read from `src/main.prr` and the model
modules, so behaviour is *as-coded*, unverified live. The Step 3 contract
is `docs/step3/types.md`; `scripts/verify_types.sh` pins that contract and
`scripts/wired_type_diff.sh` checks the listed subset against `rg`.

**Verdict: subset, and internally inconsistent.** There are effectively
three registries — the matcher, the `--type-list` printer, and the spec —
and no two agree. The fuller Step 6 model registries cover every upstream
name on paper but are not wired into the search path at all.

## The three (four) registries

| Registry | Where | Names | vs `rg` 203 |
|---|---|---|---|
| Matcher (`type_code`/`type_builtin_match`) | `src/main.prr` | 40 codes = `all` + 39 | 35 upstream names, 4 invented, **168 missing** |
| `--type-list` printer (`type_list_print`) | `src/main.prr` | 37 lines, hardcoded | 36 upstream names + `vue`; 14 lines byte-identical to `rg`, 2 more (`cmake`, `ts`) same glob set, different order |
| Spec §6 (`docs/step3/types.md`) | docs | 35 | 34 upstream + `pirbaba` (`*.prr`) extension |
| Models `type_registry2.prr` + `type_registry3.prr` | `src/`, **not imported by `main.prr`** | 119 + 95 = 214, disjoint | all 203 upstream names + 11 invented (below) |

Matcher vs printer, concretely:

- Selectable but never listed: `rb`, `gitignore`, `proto` (plus `all`,
  correctly unlisted — `rg` does not list it either).
- Listed but **not selectable**: `ruby` — `--type-list` prints it, but
  `type_code` only knows `rb`, so `-t ruby` is an unknown-type error.
  This alone fails `verify_types.sh`'s "every listed name selectable".
- Spec names the matcher lacks: `asm`, `cs`, `csharp`, `h`, `markdown`,
  `pirbaba`, `python`, `ruby`, `typescript` — so the documented aliases
  (`python`, `typescript`, `markdown`, `csharp`) and the `pirbaba`
  extension all error today, while 13 matcher names (`cmake`, `dart`,
  `elixir`, `erlang`, `gitignore`, `graphql`, `haskell`, `license`,
  `proto`, `rb`, `scala`, `swift`, `vue`) are outside the spec.
- Invented names (unknown upstream, so `-t <name>` diverges by succeeding
  here and erroring in `rg`): matcher `rb` (upstream: `ruby`), `proto`
  (upstream: `protobuf`), `gitignore`, `vue` (upstream folds `*.vue`
  into `js`). None is documented as an extension the way `pirbaba` is.

## Missing upstream names (168 of 203)

Selecting any of these is exit 2 here, a search in `rg`. This is the
subset's main divergence and also shrinks `-t all` recognition (below).

`ada agda aidl alire amake asciidoc asm asp ats avro awk bat batch bazel
bitbake brotli buildstream bzip2 cabal candid carp cbor ceylon clojure cmd
cml coffeescript config coq creole crystal cs csharp cshtml csproj cuda
cython d devicetree dhall diff dita dockercompose dts dvc ebuild edn
elisp elm erb fennel fidl fish flatbuffers fortran fsharp fut gap gn gprbuild
gradle groovy gzip h haml hare hbs hs hy idris janet jinja jl jsonl julia
jupyter k lean less lilypond lisp log lz4 lzma m4 mako man markdown matlab
meson minified mint mk ml motoko msbuild nim nix objc objcpp ocaml org
pants pascal pdf perl po pod postscript prolog protobuf ps puppet purs
python qmake qml r racket raku rdoc readme reasonml red rescript robot rst
ruby sass slim smarty sml solidity soy spark spec stylus sv svg swig
systemd taskpaper tcl tex texinfo textile tf thrift twig typescript
typoscript usd v vala vb vcl verilog vhdl vim vimscript webidl wiki xz
yacc yang z zsh zstd`

Notable day-to-day losses: `python`/`markdown`/`typescript`/`ruby`
(long-form aliases of shipped short names), `asm`, `cs`/`csharp`, `h`,
`perl`, `r`, `tex`, `vim`, `fish`, `zsh`, `diff`, `log`, `readme`,
`protobuf`, and the archive types (`gzip`, `bzip2`, `xz`, `zstd`).

## Shared names: glob sets still differ

Even where the name exists, the matcher is an extension list
(`ext_in_list` on the final extension) plus a few exact basenames — it
cannot express multi-dot globs (`*.[chH].in`, `*.xml.dist`,
`package-lock.json`), substring globs (`*Dockerfile*`), or most
exact-name globs. Against `rg`'s definition for the same name:

- **Exact** (modulo the case bug below): `rust`, `py`, `go`, `kotlin`,
  `lua`, `swift`, `yaml`, `zig`, `dart`, `erlang`; `cmake` is exact as
  a set. That is 11 of the 35 shared names.
- **Strict subsets** (files `rg` recognises, `prg` misses): `c` (no
  `*.cats`, `*.[chH].in`), `cpp` (no `*.inl`, `*.cc.in`, `*.[ChH]`),
  `java` (no `*.jsp`, `*.properties`), `html` (no `*.ejs`), `js` (no
  `*.vue`), `json` (no `*.sarif`, `composer.lock`), `md` (no `*.mdx`,
  `*.mdown`, …), `php` (no `*.php3`–`*.php8`, `*.phtml`), `sh` (3 of 33
  globs; no `.bashrc`, `*.ksh`, …), `sql` (no `*.psql`), `toml` (no
  `Cargo.lock`), `lock` (no `package-lock.json`), `xml` (3 of 10),
  `haskell` (no `*.hsc`, `*.c2hs`), `elixir` (no `*.eex`, `*.heex`),
  `graphql` (no `*.graphqls`), `docker` (exact `Dockerfile` +
  `*.dockerfile` only; no `Dockerfile.dev`), `make` (no lowercase
  `makefile`, no `Makefile.am`/`.in`), `license` (`LICENSE`/`LICENCE`
  only, of ~31 globs), `rb` vs `ruby` (no `Gemfile`, `Rakefile`,
  `config.ru`, `*.rbw`; `*.rake` is invented).
- **Supersets / cross-type leaks** (files `prg` claims that `rg` puts
  elsewhere or nowhere): `css` also takes `*.sass`, `*.less` (upstream
  `sass`/`less` types); `json` also `*.jsonl` (upstream `jsonl`);
  `csv` also `*.tsv`; `txt` also `*.text`; `scala` also `*.sc`
  (upstream `lisp`); `graphql` also `*.gql`.
- **Case-insensitive extension match — wrong direction.** `ext_in_list`
  folds the file's extension (`fold_byte`: `A-Z` → `a-z`) before
  comparing, so `upper.RS` *is* `rust` and `X.PY` *is* `py` here.
  `rg` type globs are case-sensitive (`*.rs` ≁ `d.RS`); the spec and
  `verify_types.sh` both pin case-sensitivity. The fold also makes
  `*.[chH]`-style distinctions unexpressible.
- The printer's glob lists disagree with the matcher too: e.g. it prints
  `css: *.css, *.scss` (matcher also `sass`/`less`), `json: *.json`
  (matcher also `jsonl`), `make: [Mm]akefile, …` (matcher rejects
  lowercase `makefile`), `scala: *.scala` (matcher also `sc`). So
  `--type-list` cannot be trusted as the matcher's definition, and
  `wired_type_diff.sh` (which only checks listed ⊆ upstream) passes
  lines the matcher does not implement.

## Semantics: what matches `rg`, what does not

Correct as coded: `-t`/`-T` repeatable in one ordered list, **last
matching selection wins**, unmatched files out if any `-t` is present,
in if only `-T` (`type_decision`); attached/`=`/bundled values
(`-trust`, `--type=rust`, `-nt rust`, `-tn` = type `n`); unknown,
mis-cased, comma-joined and empty names error with exit 2; stdin is
never type-filtered; ignore files are consulted before types.

Divergent as coded:

- **`all` matches everything.** Code 1 returns 1 unconditionally, so
  `-t all` searches unrecognised files (`y.zzz`, `noext`) and `-T all`
  searches nothing. `rg`: `all` expands to every registry type at that
  point — `-t all` = recognised only, `-T all` = unrecognised only,
  position-sensitive vs `--type-add`/`--type-clear`. None of that
  expansion exists here.
- **Explicit files are type-filtered.** `run_search` applies
  `type_decision` to named file arguments; `rg` (and the spec) bypass
  types for explicit paths (`-t rust needle c.py` searches `c.py`).
- **`-g` does not beat types.** The walk requires glob *and* type to
  pass; `rg` gives the glob decision precedence in both directions
  (`-g '*.py' -t rust` searches the `.py` files).
- **Hidden files are not rescued.** Hidden entries are skipped before
  types are consulted; `rg` searches `.hidden.rs` under `-t rust`
  without `--hidden` (hidden directories stay pruned in both).
- **Unknown-type errors name nothing.** Selection validation is
  immediate (`type_known` at parse time) and failure is the generic
  `usage error, try --help`; `rg` prints `unrecognized file type: <name>`
  and `verify_types.sh` requires the name on stderr. Immediate
  validation also breaks select-before-define: `-t foo --type-add
  'foo:*.txt'` errors here, works in `rg` (names resolve against the
  final registry).
- **`--type-list` is a constant.** It ignores `--type-add`/`--type-clear`
  (custom types never appear, cleared types never leave), always exits
  0 (empty registry should exit 1), and — because it is just a parse
  mode — a pattern argument is ignored, matching `rg`; a bad flag or
  unknown `-t` alongside still errors first, also matching.

## `--type-add` / `--type-clear` / `include:`

Present in the CLI, partially effective:

- New custom type + later `-t foo`: works; matching is by
  `glob_match_path` on the path, so custom globs get real glob syntax
  (unlike built-ins) — but also match against directory components,
  where `rg` matches type globs against the basename only.
- **Appending to a built-in does nothing:** `type_entry_match` returns
  the built-in verdict before consulting custom definitions, so
  `--type-add 'rust:*.txt' -t rust` never searches `*.txt`.
- **`--type-clear` does nothing observable:** built-ins stay known and
  matching (`type_code` is consulted first); cleared custom definitions
  are marked kind 9, but both `type_known` and `type_entry_match` test
  `kind >= 2`, so a cleared custom type remains selectable and matching.
  Clear-then-redefine and clear-then-select-error are both unreachable.
- **`include:` is single-name, built-in-only, unvalidated:**
  `name:include:other` resolves `other` through `type_code` at match
  time (not a snapshot of its globs at definition time, as `rg` does);
  `include:rust,py` (comma list), including a custom type, including an
  unknown/cleared/self name — none is rejected, they just never match.
- **Spec validation is minimal:** only empty name/glob and missing `:`
  are rejected. `all` as a name, names with `-`/non-ASCII, and invalid
  globs (`foo:[`) are accepted here, exit 2 in `rg`.

## The unwired models (`type_registry2/3.prr`)

These are the Step 6 growth path, currently dead code from `main.prr`'s
point of view (no `byabohar` import; lookup-by-name API only, no
enumeration, so they cannot yet print `--type-list` or expand `all`):

- `type_registry3.prr`: 95 types, **all 95 glob lists byte-identical to
  `rg 14.1.0`** (order included). Clean.
- `type_registry2.prr`: 119 types — 75 exact, 26 strict subsets
  (`asciidoc`, `bzip2`, `clojure`, `elixir`, `gradle`, `groovy`,
  `gzip`, `haskell`, `jinja`, `license`, `m4`, `meson`, `nim`,
  `ocaml`, `org`, `pascal`, `perl`, `puppet`, `r`, `readme`, `sh`,
  `tex`, `vim`, `wiki`, `xz`, `zsh`), 7 differing both ways (`bat`
  adds `*.cmd`; `bazel`, `fortran`, `graphql`, `lisp`, `scala`, `tf`
  drop upstream globs and/or add non-upstream ones, e.g. `scala: *.sc`,
  `graphql: *.gql`), and 11 names `rg` does not have (`bib`, `glsl`,
  `handlebars`, `ipynb`, `powershell`, `proto`, `purescript`, `svelte`,
  `tsv`, `vue`, `zip`).
- Union: every upstream name present, 170/203 definitions exact, 33
  not, 11 extra names. Wiring these in is therefore not a pure
  "203/203" claim: the 33 definitions and 11 extras must be fixed or
  named as extensions first, and the matcher must move from
  extension-lists to real basename glob matching (multi-dot and
  exact-name globs) with case-sensitive comparison.

## Bottom line for Step 6

1. One registry, one source of truth: matcher, `--type-list`, and spec
   must be generated from the same table; today `ruby`/`rb` alone prove
   they are not.
2. Fix the semantics that are wrong at any registry size: `all`
   expansion, explicit-file bypass, `-g` precedence, hidden-file
   rescue, case-sensitive matching, named unknown-type errors,
   select-before-define, working `--type-clear`/append/`include:`.
3. Then grow the table from `type_registry2/3.prr` after reconciling
   their 33 non-exact definitions and 11 extra names against the
   pinned `rg` version — data-only once (1) and (2) hold.
