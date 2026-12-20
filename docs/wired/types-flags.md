# Wired types and flag surface — registry and parser model

Step 5 modules:

- `src/type_registry.prr` — prefix `typereg_`, entry point
  `type_match`: a file-type registry in the style of `rg -t`, larger
  than the earlier 16-type model.
- `src/flag_surface.prr` — prefix `flagsurf_`, entry point
  `flagsurf_selftest`: a numeric model of the remaining `rg` flag
  surface, sourced from `docs/step4/FLAG_AUDIT.md` (the `rg` 14.1.0
  oracle audit, where 31 long flags were still missing).

Both are library/model modules. Neither defines a CLI flag, parses
argv, walks files, searches, or prints anything by itself, and
neither is referenced from `src/main.prr` yet. In particular, neither
module contains the type flags themselves: there is no `-t`/`-T`,
`--type`/`--type-not`, `--type-list`, `--type-add` or `--type-clear`
row or state slot in `flag_surface.prr`, so wiring `type_match` into
the CLI still needs parser rows and state outside these two files.
Nothing here claims upstream `rg` parity; the known divergences are
named under each module. Status codes below describe the `main.prr`
parser, not module existence: some status-0 flags already have
standalone Step 5 feature modules (e.g. `null_data`,
`one_filesystem`, `buffered_out`, `hyperlink_fmt2`, `debug_trace`)
that `main.prr` does not parse or dispatch yet — a module existing
does not move its row's status.

Conventions shared by both modules:

- Names, paths and buffers are raw byte addresses plus byte lengths,
  all `songkhya`; address `0` means no buffer.
- Results are `songkhya`: `1` yes, `0` no, and `-1` for an invalid
  argument where the entry point says so.
- Both files import std `alloc`, `io` and `string`, and use Banglish
  identifiers throughout.

## File types (`type_registry.prr`)

### API

| Function | Returns |
|---|---|
| `type_match(nam, n_lomba, poth, p_lomba)` | `1` if the path `poth[0..p_lomba]` belongs to type `nam[0..n_lomba]`, else `0`. `-1` on invalid input: a null name or path address, a length below `1`, or a failed allocation for the data blob. |
| `typereg_selftest()` | How many of its 27 checks pass (`27` when all pass), **not** a `1`/`0` verdict. `0` also results if its scratch allocation fails. |
| `typereg_mot()` | Number of records in the registry: `48`. |
| `typereg_blob_lomba()` | Byte length of the packed data blob: `760`. |

The remaining `typereg_` functions are internal helpers (blob
construction `typereg_banao`, byte accessors, basename/extension
scanning, record/entry matching, the `all` test). Callers should use
`type_match`; the helpers take offsets into the private blob format
described below.

An unknown type name returns `0`, exactly like a known type that does
not match the path. The caller therefore cannot use `type_match` to
reject a misspelled `-t` value the way `rg` does; name validation, if
wanted, has to happen elsewhere. There is also no enumeration API, so
`--type-list` output cannot be produced from this module.

### Matching rules

- The registry is 48 records packed as `nam:entry,entry;` in a byte
  blob. A plain entry matches the path's **extension**: the part of
  the basename after its last dot. An entry starting with `=` matches
  the **whole basename** exactly (for example `=Makefile`,
  `=Cargo.lock`, `=.vimrc`).
- The basename is what follows the last `/` in the path; directory
  components never contribute an extension, so `dir.rs/file` is not
  `rust` and `src/Makefile` is `make`.
- A dot at the very start of the basename (a hidden file such as
  `.rs`) or at the very end (`file.`) means no extension, so `.rs`
  is not `rust`; but `.hidden.rs` is, and an exact entry still
  matches a hidden file (`.vimrc` is `vim`). A path ending in `/`
  has an empty basename and matches nothing.
- Matching is case-sensitive, like `rg` globs: `main.RS` is not
  `rust` and `DOCKERFILE` is not `docker`, while `a.R` is `r` and
  `a.S` is `asm` because those uppercase extensions are listed.
- Only the last dot counts: `archive.tar.gz` has extension `gz`, and
  `Dockerfile.dev` is not `docker` (extension `dev`, basename not
  exactly `Dockerfile`), whereas `foo.dockerfile` is `docker` via
  the plain `dockerfile` entry.
- The name `all` is special and is not one of the 48 records: it
  returns `1` if any record matches (`Makefile` yes) and `0` if none
  does (`a.zzz` no), mirroring `rg -t all`.
- One path can belong to several types: `Cargo.lock` is both `toml`
  and `lock`; `a.h` is `c` but not `cpp`.

Each `type_match` call rebuilds the 760-byte blob in a fresh
allocation, scans it linearly (every record for `all` or an unknown
name), and frees it before returning. There is no cached handle, so
calling it once per file per requested type repeats that work; a
caller that needs speed must batch or cache above this API.

### The 48 records

Entries are extensions unless prefixed with `=`, which means an exact
basename. This is a subset of upstream's 200-plus types, taken from
`rg --type-list`; `python` is an alias record for `py` and is not an
upstream type name.

| Type | Entries | Type | Entries |
|---|---|---|---|
| `rust` | `rs` | `elixir` | `ex`, `exs` |
| `py` | `py`, `pyi` | `erlang` | `erl`, `hrl` |
| `python` | `py`, `pyi` (alias of `py`) | `clojure` | `clj`, `cljs`, `cljc`, `edn` |
| `js` | `js`, `mjs`, `cjs`, `jsx` | `docker` | `dockerfile`, `=Dockerfile` |
| `ts` | `ts`, `tsx`, `mts`, `cts` | `make` | `mk`, `mak`, `=Makefile`, `=makefile`, `=GNUmakefile` |
| `c` | `c`, `h` | `cmake` | `cmake`, `=CMakeLists.txt` |
| `cpp` | `cpp`, `cc`, `cxx`, `hpp`, `hh`, `hxx` | `lock` | `lock`, `=Cargo.lock`, `=package-lock.json` |
| `go` | `go` | `log` | `log` |
| `java` | `java` | `csv` | `csv` |
| `html` | `html`, `htm`, `xhtml` | `tex` | `tex`, `bib`, `sty`, `cls` |
| `css` | `css`, `scss`, `sass`, `less` | `vim` | `vim`, `=.vimrc` |
| `json` | `json`, `jsonl` | `zig` | `zig` |
| `md` | `md`, `markdown`, `mkd` | `nim` | `nim` |
| `sh` | `sh`, `bash`, `zsh`, `ksh` | `crystal` | `cr` |
| `toml` | `toml`, `=Cargo.lock` | `d` | `d` |
| `yaml` | `yaml`, `yml` | `asm` | `asm`, `s`, `S` |
| `xml` | `xml`, `xsl`, `xsd`, `svg` | `proto` | `proto` |
| `sql` | `sql` | `graphql` | `graphql`, `gql` |
| `ruby` | `rb`, `erb`, `rake`, `=Gemfile`, `=Rakefile` | `vue` | `vue` |
| `php` | `php` | `svelte` | `svelte` |
| `swift` | `swift` | `kotlin` | `kt`, `kts` |
| `scala` | `scala`, `sc` | `haskell` | `hs`, `lhs` |
| `lua` | `lua` | `perl` | `pl`, `pm` |
| `r` | `r`, `R` | `dart` | `dart` |

### Limits

- **Subset only.** 48 records against upstream's 200-plus; a type
  that upstream knows but this table lacks behaves like a misspelling
  (`0` for every path).
- **No glob entries.** Multi-extension globs (`*.tar.gz`),
  substring globs (`*Dockerfile*`) and `include:` of another type
  cannot be expressed; entries are one extension or one exact
  basename.
- **No user types.** `--type-add` / `--type-clear` have no storage or
  API here, and the blob is rebuilt from constants on every call.
- **No negation or combination logic.** `-T` exclusion, multiple
  `-t` union, and interaction with `-g` globs are the caller's job.

## Flag surface (`flag_surface.prr`)

A table of 67 rows (ids `1..67`), one per remaining flag, so the main
parser can take category, value kind, status, cost, pairing, short
code, state slot and slot value from one place — and so it is decided
in advance which flags are accepted plainly and which are refused by
name. Flag **names are not stored**: they appear only in source
comments, so the parser must map each name (and short form) to its id
itself. There is no name lookup, help text, or value validation here.

### Row fields

Each row packs eight fields into one decimal number
(`flagsurf_pack` + `flagsurf_purno`); `flagsurf_ongsho(id, konta)`
decodes field `konta`, and there is a named accessor per field.
Out-of-range field values make the pack functions return `-1`, and
accessors return `-1` for an invalid id.

| # | Field (accessor) | Codes |
|---|---|---|
| 1 | category, `flagsurf_bivag` | `1` search (23 rows), `2` filter/walk (15), `3` output (22), `4` logging (5), `5` meta (2). Category is subject only; deprecation is carried by status. |
| 2 | value kind, `flagsurf_man_dhoron` | `0` bool, no value (50 rows); `1` value required (12); `2` optional value, `=` form only (0 rows — supported by pack/decode/`flagsurf_man_grohon` for future `--color`-style rows); `3` stackable bool (1: `-u`); `4` alias bool (3); `5` alias with value (1: `--maxdepth`). |
| 3 | status, `flagsurf_ostha` | `0` missing, to implement (13); `1` cheap path, small composition or alias map (19); `2` unused, kept empty (0); `3` refuse by name (5); `4` deprecated, refuse (3); `5` noop fix — parser knows it but it does nothing, fix first (1: `--trim`); `6` negation sweep, one-line inverse form for cancelling config values from the CLI (26). |
| 4 | cost, `flagsurf_khoroch` | `1` cheap (50 rows), `2` medium (13), `3` hard or gated (4: `--engine`, `--hyperlink-format`, `--hostname-bin`, `--generate`). |
| 5 | pair, `flagsurf_jora` | Id of the inverse form, or for an alias its target row; `0` = no pair (38 rows). Pairs exist only where the audit had the inverse form: no inverse was invented for `--passthru`, `--null-data`, `--debug`, `--trace` or `--stop-on-nonmatch`. |
| 6 | short code, `flagsurf_short_code` | ASCII code of the one-character short form, else `0`. Seven rows have one: `-u` (117), `-p` (112), `-E` (69), `-d` (100), `-.` (46), `-N` (78), `-0` (48). |
| 7 | state slot, `flagsurf_slot` | Which state cell the value lands in (table below). `0` = no state (only `--pcre2-version`). |
| 8 | slot value, `flagsurf_slot_man` | Value written to the slot. Bool toggles: `1` on, `0` off. Tri-state slots differ per slot (below). For value-taking flags `1` is only a presence marker; the parser stores the actual value separately. |

State slots used: `1` passthru, `2` null-data, `3` one-file-system,
`4` mmap, `5` buffered, `6` log level, `7` unicode, `8`
unrestricted, `9` pretty, `10` stop-on-nonmatch, `11`
glob-case-insensitive, `12` ignore-file-case-insensitive, `13` trim,
`14` ignore-exclude, `15` ignore-files, `16` context-separator, `17`
field-context-separator, `18` field-match-separator, `19`
path-separator, `20` engine, `21` dfa-size-limit, `22`
regex-size-limit, `23` pcre2-unicode, `24` auto-hybrid-regex, `25`
hyperlink-format, `26` hostname-bin, `27` generate, `28` sort, `29`
null, `30` max-depth, `34` ignore-messages, `40` binary, `41` crlf,
`42` multiline, `43` fixed-strings, `44` invert-match, `45` text,
`46` pcre2, `47` search-zip, `48` json, `49` stats, `50` pre, `51`
messages, `52` require-git, `53` encoding, `54` hidden, `55`
line-number. No row uses slots `31..33` or `35..39`.

Tri-state and asymmetric slot values to get right when wiring:

- mmap (slot `4`): `--mmap` writes `1` (force), `--no-mmap` writes
  `2` (never); `0` (auto) is the caller's default — no row writes it.
- buffered (slot `5`): `--line-buffered` writes `1`,
  `--block-buffered` writes `2`, and both `--no-line-buffered` and
  `--no-block-buffered` write `0` (back to auto; oracle check below).
- log level (slot `6`): `--debug` writes `1`, `--trace` writes `2`;
  `0` (off) is the caller's default.
- unicode (slot `7`) and the deprecated pcre2-unicode /
  auto-hybrid-regex slots (`23`, `24`) use `1` on / `2` off, **not**
  `0` for off.
- `--sort-files` is an alias bool onto the sort slot (`28`) with
  presence value `1`; that it means `--sort=path` is not encoded in
  the row and no separate sort path is opened for it. Likewise
  `--print0` aliases the null slot (`29`) and `--maxdepth` the
  max-depth slot (`30`); only `--passthrough` carries a pair pointer
  (to `--passthru`, id `26`), the other aliases pair with `0` and
  reach their target through the slot alone.

### The 67 rows

`cat`/`val`/`st`/`cost` are the field codes above; `pair` is the
paired row id (`-` = none); `slot=val` is the state slot and the
value written. Rows `63..67` are short-only forms, not long flags.

| id | flag | cat | val | st | cost | pair | slot=val |
|---|---|---|---|---|---|---|---|
| 1 | `--mmap` | 1 | 0 | 1 | 1 | 2 | 4=1 |
| 2 | `--no-mmap` | 1 | 0 | 6 | 1 | 1 | 4=2 |
| 3 | `--null-data` | 1 | 0 | 0 | 2 | - | 2=1 |
| 4 | `--unicode` | 1 | 0 | 0 | 2 | 5 | 7=1 |
| 5 | `--no-unicode` | 1 | 0 | 0 | 2 | 4 | 7=2 |
| 6 | `--stop-on-nonmatch` | 1 | 0 | 1 | 1 | - | 10=1 |
| 7 | `--engine` | 1 | 1 | 3 | 3 | - | 20=1 |
| 8 | `--dfa-size-limit` | 1 | 1 | 3 | 2 | - | 21=1 |
| 9 | `--regex-size-limit` | 1 | 1 | 3 | 2 | - | 22=1 |
| 10 | `--pcre2-unicode` | 1 | 0 | 3 | 2 | 11 | 23=1 |
| 11 | `--no-pcre2-unicode` | 1 | 0 | 4 | 1 | 10 | 23=2 |
| 12 | `--auto-hybrid-regex` | 1 | 0 | 4 | 1 | 13 | 24=1 |
| 13 | `--no-auto-hybrid-regex` | 1 | 0 | 4 | 1 | 12 | 24=2 |
| 14 | `-u` / `--unrestricted` | 2 | 3 | 1 | 1 | - | 8=1 |
| 15 | `--ignore-exclude` | 2 | 0 | 6 | 1 | 16 | 14=1 |
| 16 | `--no-ignore-exclude` | 2 | 0 | 6 | 1 | 15 | 14=0 |
| 17 | `--ignore-files` | 2 | 0 | 6 | 1 | 18 | 15=1 |
| 18 | `--no-ignore-files` | 2 | 0 | 6 | 1 | 17 | 15=0 |
| 19 | `--glob-case-insensitive` | 2 | 0 | 0 | 2 | 20 | 11=1 |
| 20 | `--no-glob-case-insensitive` | 2 | 0 | 6 | 1 | 19 | 11=0 |
| 21 | `--ignore-file-case-insensitive` | 2 | 0 | 0 | 2 | 22 | 12=1 |
| 22 | `--no-ignore-file-case-insensitive` | 2 | 0 | 6 | 1 | 21 | 12=0 |
| 23 | `--one-file-system` | 2 | 0 | 0 | 2 | 24 | 3=1 |
| 24 | `--no-one-file-system` | 2 | 0 | 6 | 1 | 23 | 3=0 |
| 25 | `--maxdepth` | 2 | 5 | 1 | 1 | - | 30=1 |
| 26 | `--passthru` | 3 | 0 | 1 | 1 | - | 1=1 |
| 27 | `--passthrough` | 3 | 4 | 1 | 1 | 26 | 1=1 |
| 28 | `-p` / `--pretty` | 3 | 0 | 1 | 1 | - | 9=1 |
| 29 | `--trim` | 3 | 0 | 5 | 1 | 30 | 13=1 |
| 30 | `--no-trim` | 3 | 0 | 6 | 1 | 29 | 13=0 |
| 31 | `--context-separator` | 3 | 1 | 1 | 1 | 32 | 16=1 |
| 32 | `--no-context-separator` | 3 | 0 | 6 | 1 | 31 | 16=0 |
| 33 | `--field-context-separator` | 3 | 1 | 1 | 1 | - | 17=1 |
| 34 | `--field-match-separator` | 3 | 1 | 1 | 1 | - | 18=1 |
| 35 | `--path-separator` | 3 | 1 | 1 | 1 | - | 19=1 |
| 36 | `--block-buffered` | 3 | 0 | 0 | 2 | 38 | 5=2 |
| 37 | `--line-buffered` | 3 | 0 | 0 | 2 | 39 | 5=1 |
| 38 | `--no-block-buffered` | 3 | 0 | 6 | 1 | 36 | 5=0 |
| 39 | `--no-line-buffered` | 3 | 0 | 6 | 1 | 37 | 5=0 |
| 40 | `--hyperlink-format` | 3 | 1 | 0 | 3 | - | 25=1 |
| 41 | `--hostname-bin` | 3 | 1 | 0 | 3 | - | 26=1 |
| 42 | `--sort-files` | 3 | 4 | 1 | 1 | - | 28=1 |
| 43 | `--print0` | 3 | 4 | 1 | 1 | - | 29=1 |
| 44 | `--debug` | 4 | 0 | 0 | 2 | - | 6=1 |
| 45 | `--trace` | 4 | 0 | 0 | 2 | - | 6=2 |
| 46 | `--no-ignore-messages` | 4 | 0 | 1 | 1 | 47 | 34=0 |
| 47 | `--ignore-messages` | 4 | 0 | 6 | 1 | 46 | 34=1 |
| 48 | `--generate` | 5 | 1 | 0 | 3 | - | 27=1 |
| 49 | `--pcre2-version` | 5 | 0 | 3 | 1 | - | 0=0 |
| 50 | `--no-binary` | 1 | 0 | 6 | 1 | - | 40=0 |
| 51 | `--no-crlf` | 1 | 0 | 6 | 1 | - | 41=0 |
| 52 | `--no-multiline` | 1 | 0 | 6 | 1 | - | 42=0 |
| 53 | `--no-fixed-strings` | 1 | 0 | 6 | 1 | - | 43=0 |
| 54 | `--no-invert-match` | 1 | 0 | 6 | 1 | - | 44=0 |
| 55 | `--no-text` | 1 | 0 | 6 | 1 | - | 45=0 |
| 56 | `--no-pcre2` | 1 | 0 | 6 | 1 | - | 46=0 |
| 57 | `--no-search-zip` | 1 | 0 | 6 | 1 | - | 47=0 |
| 58 | `--no-json` | 3 | 0 | 6 | 1 | - | 48=0 |
| 59 | `--no-stats` | 3 | 0 | 6 | 1 | - | 49=0 |
| 60 | `--no-pre` | 1 | 0 | 6 | 1 | - | 50=0 |
| 61 | `--messages` | 4 | 0 | 6 | 1 | - | 51=1 |
| 62 | `--require-git` | 2 | 0 | 6 | 1 | - | 52=1 |
| 63 | `-E` (encoding) | 1 | 1 | 1 | 1 | - | 53=1 |
| 64 | `-d` (max-depth) | 2 | 1 | 1 | 1 | - | 30=1 |
| 65 | `-.` (hidden) | 2 | 0 | 1 | 1 | - | 54=1 |
| 66 | `-N` (no line number) | 3 | 0 | 1 | 1 | - | 55=0 |
| 67 | `-0` (null) | 3 | 0 | 1 | 1 | - | 29=1 |

Note the inverted pair at ids `46`/`47`: `--no-ignore-messages` is
the cheap-path row writing `0`, and `--ignore-messages` is its
negation-sweep counterpart writing `1`. Rows `50..62` are the
negation sweep for flags whose positive form already exists in the
parser, so they carry no pair back-link; `--messages` (61) and
`--require-git` (62) write `1` because they are the positive forms
cancelling a config `--no-messages` / `--no-require-git`.

### Applying rows

| Function | Behaviour |
|---|---|
| `flagsurf_mot()` / `flagsurf_check_mot()` | Row count `67`; selftest check count `12`. |
| `flagsurf_sari(id)` | The packed row, or `-1` for an id outside `1..67`. |
| `flagsurf_boidho(id)` | `1` if the id is in range and its row packs, else `0`. |
| `flagsurf_alias_kina(id)` | `1` for value kinds `4`/`5`, `0` otherwise, `-1` for an invalid id. |
| `flagsurf_refuse_kina(id)` | `1` for status `3`/`4` (refuse by name / deprecated), `0` otherwise, `-1` for an invalid id. |
| `flagsurf_man_grohon(id, rup)` | Whether value form `rup` is accepted: `0` bare flag, `1` `=`-joined value, `2` separate next argument. Bool, stackable and alias-bool rows accept only form `0`; required-value and alias-value rows accept `1`/`2`, not `0`; optional-value rows (none yet) accept `0`/`1`, never `2`, because the next argument may be a pattern or path. Returns `1`/`0`, or `-1` for an invalid id or form. |
| `flagsurf_proyog(id, ager)` | The slot's new value after applying the flag, given the previous value `ager`. Last occurrence wins, so ordinary rows return their slot value regardless of `ager`. The one exception is `-u`/`--unrestricted` (id `14`): it increments the level, capped at `3` (the `-u`/`-uu`/`-uuu` ladder has no fourth step), and an `ager` outside `0..3` is `-1`. Refused rows (status `3`/`4`) and invalid ids return `-1`: the caller keeps the previous value and reports the flag by name instead of silently accepting it. |
| `flagsurf_short_id(code)` | Row id for a short-form ASCII code, `0` if no row has it, `-1` for a code outside `1..127`. |
| `flagsurf_bivag_gona(bivag)` / `flagsurf_ostha_gona(ostha)` | Rows in a category / status; `-1` for an out-of-range argument. |
| `flagsurf_jora_mil()` | `1` if pairing is consistent: paired rows share a slot, non-alias pairs point back at each other, and an alias target is never itself an alias. |
| `flagsurf_short_unique()` | `1` if every short code resolves back to its own row. |
| `flagsurf_suchi_banao()` / `flagsurf_suchi_poro(buf, id)` / `flagsurf_suchi_mil()` | Build a buffer holding each packed row in one word, read a row back, and check the buffer against the table. `poro64`/`lekho64` take a **word index**, not a byte offset, so id `1` is index `0` and id `67` is index `66`. `flagsurf_suchi_banao` returns `0` on allocation failure and the caller frees the buffer; `flagsurf_suchi_poro` returns `-1` for a null buffer or invalid id. |

`flagsurf_proyog` does not validate the flag's value payload, check
the value form, or perform any side effect; it only computes the new
slot value. Value syntax and semantics — engine names, size-limit
numbers, separator escapes, generate targets, encoding names,
max-depth numbers — remain the parser's job.

### Refusals, noops and sequencing

- **Refused by name** (status `3`): `--engine`, `--dfa-size-limit`,
  `--regex-size-limit`, `--pcre2-unicode`, `--pcre2-version`.
  **Deprecated, also refused** (status `4`): `--no-pcre2-unicode`,
  `--auto-hybrid-regex`, `--no-auto-hybrid-regex`. Note the asymmetry
  in the pcre2-unicode pair: both forms refuse, but under different
  statuses.
- **`--trim` (status `5`) is the first fix**: the parser recognises
  it but no state is set, so it is currently a silent noop.
  `flagsurf_proyog(29, ...)` returning `1` describes the target
  state, not present behaviour.
- **`--debug` / `--trace` (status `0`)** sit in the log-level slot as
  the target state, but until a real logger exists the parser must
  refuse them by name rather than accept them as noops.
  `flagsurf_refuse_kina` does **not** flag them, so the caller must
  gate them explicitly; their slot values are not evidence of a
  working logger.
- **Missing, to implement** (status `0`, 13 rows): `--null-data`,
  `--unicode`, `--no-unicode`, `--glob-case-insensitive`,
  `--ignore-file-case-insensitive`, `--one-file-system`,
  `--block-buffered`, `--line-buffered`, `--hyperlink-format`,
  `--hostname-bin`, `--debug`, `--trace`, `--generate`.
- **`--generate` comes last** (cost `3`): completions/man output
  generated before the flag list is stable would have to be
  regenerated.

### Oracle checks still owed

These behaviours are assumed by the model, not proven; each needs an
`rg_diff` case pinned against the oracle before the wired behaviour
is claimed:

- How `--passthru` combines with count, files and context modes.
- Whether `--no-block-buffered` / `--no-line-buffered` really return
  buffering to auto (the model's `0`), or leave the other mode set.
- Whether `--debug` and `--trace` in sequence are last-wins (the
  model), or trace keeps debug behaviour.
- Whether `--null-data` combines with crlf or multiline modes.

## Selftests

- `typereg_selftest()` — 27 checks over extension and exact-basename
  matches, the `python` alias, case sensitivity, unknown names,
  `all`, hidden files, directory components, and invalid input;
  returns the pass count.
- `flagsurf_selftest()` — 12 checks (row/category/status counts,
  core rows, value-form acceptance, pack/decode round trip and range
  rejection, pairing and aliases, mmap/buffered tri-states, log level
  and the unrestricted ladder, the refuse set, short codes, the word
  buffer, status counts including the `--trim` noop, and negation
  application); returns `1` only if all 12 pass, else `0`.

This document describes the source as written; it is not itself a
test result. A parity or "working" claim still needs the selftests
run against the built modules and differential checks against
upstream `rg` for the wired behaviour.
