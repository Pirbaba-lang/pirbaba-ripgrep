# Step 4 — Remaining Flag Surface Audit vs `rg --help`

> Audit date: 2026-12-20. Oracle on this machine: **ripgrep 14.1.0**
> (`+pcre2`, PCRE2 10.42). Note `docs/PARITY.md` records the Step 3
> rg_diff 122/122 against **ripgrep 15.1.0** in CI — re-run this audit
> against the CI oracle before treating any count below as final.
> Method: mechanical diff of long-flag names in `rg -h` / `rg --help`
> against the string literals recognised in `src/main.prr`, plus a
> read of the short-flag dispatch (`short_flag_bit` /
> `apply_short_bool` / value-flag table) and the Step 3 status block
> in `docs/PARITY.md`. This is a source audit, not a run: nothing
> here is a verified-working claim. CI is the judge.

## Headline numbers

| Surface | Count |
|---|---|
| Long flags in `rg -h` | 104 |
| Of those, recognised in `src/main.prr` | 73 |
| Of those, **missing** (unknown flag → usage error, exit 2) | **31** |
| Long names in full `rg --help` (incl. `--no-*` negations and aliases) | 149 |
| Of those, missing here | 73 (31 above + 42 negation/alias forms) |
| Extra here, not in `rg -h` | `--no-follow`, `--no-heading`, `--no-hidden` (all real rg negations), `--selftest` (ours only) |
| Short flags missing | `-E`, `-d`, `-.`, `-u`, `-N`, `-0`, `-p` (long forms of `-E`/`-d`/`-.`/`-N`/`-0` exist; `-u`/`-p` have no form at all) |

Status key: `missing` = not parsed; `subset` = parsed, semantics
partial (see `docs/PARITY.md`); `noop` = parsed but does nothing —
the worst kind, it silently lies; `refused` = parsed, then an honest
error for the unsupported part.

## Input options

| Flag | Status | Remaining work |
|---|---|---|
| `-e/--regexp`, `-f/--file` | subset | Multi-pattern exists (Step 3); capture-span limits for nested/alternating groups remain (PARITY). |
| `--pre`, `--pre-glob` | subset | Step 3 subset; `--no-pre` negation missing (see Negations). |
| `-z/--search-zip` | subset | Step 3 subset; `--no-search-zip` missing. |

No wholly missing input flag. This category is done at flag level.

## Search options

| Flag | Status | Remaining work |
|---|---|---|
| `-P/--pcre2` | refused (part) | Lookaround/backreferences error honestly (R17); `src/st4_pcre2_dlopen.prr` is a decision model only — no real dlopen yet. Everything else under `-P` runs on our own engine, which is **not** PCRE2 semantics. |
| `--engine` | missing | Needs `-P` honesty first: `default`/`pcre2`/`auto` selection is meaningless until a real PCRE2 route exists. |
| `--mmap` / `--no-mmap` | missing | Behaviour exists (mmap ≥ 1 MiB, Step 3) but is **uncontrollable**: no way to force or forbid it. Cheap parser fix, real semantics already there. |
| `--no-unicode` / `--unicode` | missing | Unicode is a subset (R19, no full tables); the toggle would need byte-mode semantics in classes/case-folding/`\b`. Medium. |
| `--null-data` | missing | NUL as line terminator. Touches line splitting everywhere; medium, self-contained. |
| `--stop-on-nonmatch` | missing | Stop file after first non-matching line. Small. |
| `--dfa-size-limit`, `--regex-size-limit` | missing | No DFA; a size limit could guard our own compiler, but values/semantics would not match rg's. Candidate for honest refusal rather than fake acceptance. |
| `--auto-hybrid-regex`, `--no-pcre2-unicode` | missing, deprecated upstream | Do not implement. At most recognise-and-refuse so scripts fail with a named message instead of "unknown flag". |
| `-E/--encoding` | subset | Long form parsed; **short `-E` missing**. Encoding coverage is a subset. |
| `--crlf` | subset | Parsed; `--no-crlf` missing. |
| `-U/--multiline`, `--multiline-dotall` | subset | Step 3 subset; `--no-multiline`/`--no-multiline-dotall` missing. |
| `-s/-i/-S`, `-F`, `-v`, `-x`, `-w`, `-m`, `-a/--text`, `-j/--threads` | subset | Present; negations `--no-fixed-strings`, `--no-invert-match`, `--no-text` missing. `-j` value semantics (0 = auto) unverified against rg. |

## Filter options

| Flag | Status | Remaining work |
|---|---|---|
| `-u/--unrestricted` | missing | Stackable `-uu`/`-uuu` ladder (no-ignore → +hidden → +binary). High value, small: it is pure composition of flags we already have. **Top of the cheap list.** |
| `--no-ignore-exclude` | missing | `.git/info/exclude` is honoured (Step 3) but cannot be switched off alone. Small. |
| `--no-ignore-files` | missing | `--ignore-file` exists; cannot be cancelled. Small. |
| `--glob-case-insensitive` | missing | Case-insensitive glob matching for `-g`; `--iglob` covers the common case, this is the modifier form. Small–medium. |
| `--ignore-file-case-insensitive` | missing | Same, for ignore files. Small–medium. |
| `--one-file-system` | missing | Needs `st_dev` comparison in the walker. Medium. |
| `-d/--max-depth` | subset | Long form parsed; **short `-d` missing**; `--maxdepth` alias missing. |
| `-.`/`--hidden` | subset | Long form parsed; **short `-.` missing**. |
| `-t/-T`, `--type-add`, `--type-clear`, `--type-list` | subset | Registry is not upstream's full registry (PARITY). Flag surface complete; data incomplete. |
| `-g/--glob`, `--iglob`, `--ignore-file`, `--max-filesize`, `-L/--follow`, `--binary`, `--no-ignore{,-dot,-global,-parent,-vcs}`, `--no-require-git` | subset | Present; positive forms `--ignore`, `--ignore-dot`, `--ignore-global`, `--ignore-parent`, `--ignore-vcs`, `--require-git`, `--no-binary` missing (matters when a config file set the negative and CLI must undo it). |

## Output options

| Flag | Status | Remaining work |
|---|---|---|
| `--trim` | **noop** | Parsed at `src/main.prr` and returns "handled" without setting any state. Either implement (strip leading whitespace — small) or refuse. Silent no-op is the one dishonest flag in the tree. **Fix first.** |
| `-p/--pretty` | missing | Alias for `--color=always --heading -n`. Trivial composition. |
| `--passthru` (`--passthrough`) | missing | Print non-matching lines too. Small; interacts with context/count modes — needs rg's conflict rules checked. |
| `--context-separator` | missing | Separator between context chunks (default `--`). Small. |
| `--field-context-separator`, `--field-match-separator` | missing | Separator after filename/line fields. Small. |
| `--path-separator` | missing | Print paths with a chosen separator. Small. |
| `--block-buffered`, `--line-buffered` | missing | Buffering control; needs flush points in the output buffer. Small–medium. |
| `--hyperlink-format` | missing | OSC 8 hyperlinks (PARITY already lists hyperlink formats as missing). Medium; needs `--hostname-bin` for some formats. |
| `--hostname-bin` | missing | Only meaningful with hyperlinks. Implement together or not at all. |
| `--sort-files` | missing, deprecated upstream | `--sort=path` supersedes it. Recognise-and-map or recognise-and-refuse; do not grow a second sort path. |
| `-N/--no-line-number`, `-0/--null` | subset | Long forms parsed; **shorts `-N`/`-0` missing** (`--print0` alias also missing). |
| `-A/-B/-C`, `-b/--byte-offset`, `--color`, `--colors`, `--column`, `--heading`, `-h/--help`, `--include-zero`, `-n`, `-M/--max-columns`, `--max-columns-preview`, `-o`, `-q`, `-r/--replace`, `--sort`, `--sortr`, `--vimgrep`, `-H/-I` | subset | Present. Known partials from PARITY: replace capture expansion (sequential subpattern subset), `--colors` spec coverage, sort key coverage. Negations `--no-byte-offset`, `--no-column`, `--no-include-zero`, `--no-max-columns-preview`, `--no-trim` missing. `-h` prints our short help, not rg's categorised text. |

## Output modes

| Flag | Status | Remaining work |
|---|---|---|
| `-c/--count`, `--count-matches`, `-l/--files-with-matches`, `--files-without-match`, `--json` | subset | No missing flag. JSON elapsed-time fields missing (PARITY); `--no-json` negation missing; `--json` conflict rules are ours (count/files/only-matching refused) — verify against rg, which allows some combinations we refuse. |

## Logging options

| Flag | Status | Remaining work |
|---|---|---|
| `--debug`, `--trace` | missing | No logging infrastructure to switch on. Either build a minimal stderr logger or refuse by name; accepting silently would be a second `--trim`. |
| `--no-ignore-messages` | missing | Suppress gitignore parse errors. Depends on whether we emit such errors at all — audit that first. Small if we do. |
| `--no-messages` | subset | Present; positive `--messages` missing. |
| `--stats` | subset | Present (Step 3); `--no-stats` missing; field-by-field parity with rg's stats block unverified. |

## Other behaviours

| Flag | Status | Remaining work |
|---|---|---|
| `--generate` | missing | Man page + shell completions (PARITY: both missing). Generation is easy once the flag set stops moving; doing it before the cheap flags above land means regenerating. Sequence last. |
| `--pcre2-version` | missing | Must not print a version we do not link. Until real PCRE2 lands: honest refusal naming `-P` status. |
| `--files`, `--type-list`, `-V/--version`, `--no-config` | subset | Present. `--version` output format vs rg's (features line) unverified; config-file coverage is a subset. |
| `--selftest` | ours only | Not an rg flag. Keep, but keep it out of any rg-parity claim and out of generated completions if `--generate` ever mimics rg kinds. |

## Negations and aliases (the other 42)

`rg --help` documents a `--no-*` inverse for nearly every boolean,
because config files make "undo what config set" a real need. We
have 9 (`--no-line-number`, `--no-hidden`, `--no-ignore`,
`--no-follow`, `--no-heading`, `--no-filename`, `--no-messages`,
`--no-require-git`, `--no-config`, plus the `--no-ignore-*` family).
Missing, grouped by the state they would clear — each is a
one-line parser entry **if** the underlying state is a plain toggle,
which is true for most:

- Search: `--no-binary`, `--no-crlf`, `--no-encoding`,
  `--no-fixed-strings`, `--no-invert-match`, `--no-mmap`,
  `--no-multiline`, `--no-multiline-dotall`, `--no-pcre2`,
  `--no-search-zip`, `--no-text`, `--unicode`/`--pcre2-unicode`.
- Filter: `--ignore`, `--ignore-dot`, `--ignore-exclude`,
  `--ignore-files`, `--ignore-global`, `--ignore-messages`,
  `--ignore-parent`, `--ignore-vcs`, `--require-git`,
  `--no-glob-case-insensitive`, `--no-ignore-file-case-insensitive`,
  `--no-one-file-system`.
- Output: `--no-block-buffered`, `--no-byte-offset`, `--no-column`,
  `--no-context-separator`, `--no-include-zero`, `--no-json`,
  `--no-line-buffered`, `--no-max-columns-preview`, `--no-pre`,
  `--no-sort-files`, `--no-stats`, `--no-trim`, `--messages`.
- Aliases: `--maxdepth` (= `--max-depth`), `--passthrough`
  (= `--passthru`), `--print0` (= `--null`).
- Deprecated: `--no-auto-hybrid-regex` — refusal only, per below.

Caveat: last-wins precedence (Step 3) makes negations safe to add
only where the positive form sets a single slot. Where a flag
accumulates (`-g`, `--ignore-file`, `-e`), rg's negation clears the
accumulated list — check each before wiring.

## Suggested Step 4 order (for the gate, not a promise)

1. **Honesty fixes, near-zero cost:** implement or refuse `--trim`
   (today a silent no-op); named refusals for `--engine`,
   `--pcre2-version`, `--debug`, `--trace`, and the two deprecated
   flags, so every `rg -h` name at least fails with its own name in
   the message.
2. **Cheap compositions:** `-u/--unrestricted` ladder, `-p/--pretty`,
   missing shorts `-E -d -. -N -0`, `--mmap/--no-mmap`,
   `--no-ignore-exclude`, `--no-ignore-files`, `--stop-on-nonmatch`,
   the three separator flags, `--path-separator`, `--passthru`.
3. **Negation sweep:** the 42 above, one differential case each
   (config sets X, CLI `--no-X` undoes it).
4. **Medium:** `--null-data`, `--one-file-system`,
   `--glob-case-insensitive`, `--ignore-file-case-insensitive`,
   buffering flags, `--no-unicode`.
5. **Hard / gated:** real PCRE2 (then `--engine`, `--pcre2-version`
   become honest), `--hyperlink-format` + `--hostname-bin`,
   `--generate` last, once the flag set is stable.
6. **Never:** `--auto-hybrid-regex`, `--no-pcre2-unicode`,
   `--sort-files` as separate semantics — deprecated upstream;
   refusal or alias-mapping only.

## Verification

- Counts above are a mechanical name diff (2026-12-20, rg 14.1.0
  locally vs 15.1.0 in CI per PARITY — recount on the CI oracle).
- A flag moving from `missing` to done needs: parser entry,
  differential case(s) in `scripts/rg_diff.sh` against the oracle,
  `--help`/`docs/CLI.md`/`docs/PARITY.md` updated in the same
  commit, CI green on the exact commit.
- Refusal paths are tested for: stderr names the flag, stdout
  empty, exit 2, no search performed.
