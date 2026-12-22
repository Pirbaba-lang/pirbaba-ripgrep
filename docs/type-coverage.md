# Type registry coverage — `-t`/`-T`/`--type-list` vs upstream `rg`

Snapshot as of Step 11 (types depth), diffed against
`rg 14.1.0 --type-list` (**203 types**) read locally. Audit only: no
`prg` binary was built or run for this slice; behaviour below is
as-coded in `src/main.prr`, to be proven by CI
(`scripts/verify_types.sh`, 163 cases). The CI reference `rg` is
15.1.0, whose registry may differ slightly from 14.1.0 — a name or
glob added upstream after 14.1.0 is **not** claimed here until the
table is re-diffed against that version (`scripts/step4_type_diff.sh`
in CI is report-only and will show any such drift).

**Verdict: full rg 14.1.0 registry plus five documented extensions.**
One table drives the matcher (`type_code`/`type_builtin_match`) and
`--type-list` (`type_list_print`); the two cannot drift apart in
names or globs. Step 6's subset verdict (49 listed names, 168
upstream names missing, matcher/printer/spec disagreement) is
superseded by this snapshot; the Step 6 audit text is in git history.

## The registry

| | Names | Notes |
|---|---|---|
| rg 14.1.0 built-ins | 203 | Every name and glob list as `rg --type-list` prints them, with two deviations below |
| Extensions (not in rg) | 5 | `gitignore` (`.gitignore`, `.ignore`), `pirbaba` (`*.prr`), `proto` (= `protobuf`), `rb` (= `ruby`), `vue` (`*.vue`, also in `js` as upstream) |
| `--type-list` total | **208 lines** | Sorted, unique, no `all`; every listed name selectable |
| Aliases sharing a definition | — | `python`=`py`, `ruby`=`rb`, `typescript`=`ts`, `markdown`=`md`, `csharp`=`cs`, `protobuf`=`proto`, `vimscript`=`vim`, `batch`/`cmd` overlap `bat`, etc., as upstream |

Deviations from rg 14.1.0, deliberate and pinned by
`verify_types.sh`:

- `sh` carries one extra glob, `.env` (Step 8 extension, kept).
- The five extension names above succeed here and are
  unknown-type errors in `rg`.
- `elixir` now includes `*.livemd` (was the one missing glob in
  the Step 8 subset); with that, every shared definition is
  byte-identical to rg 14.1.0 except `sh`.

## Encoding

`type_code` maps a name to a code (`all` = 1, Step 8 types keep
2–44, Step 11 types are 45–203 in rg order; aliases share a code).
`type_builtin_match` holds each code's globs as one space-separated
string matched against the **basename** with the case-sensitive
`glob_match` (classes and ranges included, e.g. `*.[chH]`,
`man: *.[0-9][cEFMmpSx]`); no rg glob contains a space, quote or
brace, so the encoding needs no escaping. `-t all` is the union of
codes 2–203, so recognition grew with the table: e.g. `data.jsonl`
is recognised (`jsonl`) where the Step 8 subset left it out.
`type_list_print` prints the same definitions in `name: glob, …`
form, sorted by name.

Cost note: `type_code` is a linear `bytes_eq` chain (length checked
first) and `-t all` tries every code per file; both were already
the shape at 49 types and are now ~4× longer. No perf claim is
made for this slice; the bench gate owns that verdict.

## Verification pinned in `verify_types.sh` (163 cases)

- The Step 6/8 contract unchanged in expectation: ordered
  last-match-wins `-t`/`-T`, attached/`=`/bundled values,
  basename-only case-sensitive matching, exact-name types,
  explicit-file and stdin bypass, unknown-type errors, `--type-list`
  shape. Three expectations moved with the registry, deliberately:
  `data.jsonl` is recognised (`-t all`/`-T all`), and `alire.toml`
  joined the corpus so `-t toml` includes it.
- Step 11 additions: 103 explicit `-t <type>` corpus cases
  (overlaps included — `a.vue` is `js` and `vue`, `gem.rb` is
  `puppet`/`rb`/`ruby`, `x.h` is `c`/`cpp`/`h`/`objc`/`objcpp`/`sv`),
  `-T ada`, the `gitignore` extension probed under `--hidden`
  (dotfiles live outside the main corpus), `--type-list` pinned at
  exactly 208 lines with exact shared/extension lines, all 203
  rg 14.1.0 names present, and a full-table loop proving every
  type's matcher set over the 281-file corpus (`gitignore`
  excepted, covered by the `--hidden` case).

## Known limits / not claimed

- rg 15.1.0 (CI reference) registry drift is unmeasured; re-diff
  before claiming parity with it.
- `scripts/wired_type_diff.sh` (subset check, not a CI gate) will
  now report the five extension types and the `sh` `.env` glob as
  subset violations; it needs an extension allowlist to be useful
  again. `scripts/step4_type_diff.sh` (CI, report-only) will show
  the same five names as "extra types".
- Completions (`completions/`) carry their own type-name lists,
  untouched by this slice; they neither gain the new names nor
  lose stale ones.
- `--type-add`/`--type-clear`/`include:` semantics are outside
  this slice; `verify_types.sh` still scopes itself to
  `-t`/`-T`/`--type-list`.
