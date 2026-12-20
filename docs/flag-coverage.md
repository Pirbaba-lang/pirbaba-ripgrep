# Flag coverage — `rg` surface vs `pirbaba-ripgrep` (Step 6)

Source audit, 2026-12-20. No binary built or run; nothing here is a
verified-working claim (CI is the judge). Oracle: local **ripgrep
14.1.0** `rg --help` — recount against the CI oracle (15.1.0 per
`docs/PARITY.md`) before treating counts as final. `prg` side read
from `src/main.prr`: advertised = `help_chhapao()` text, parsed =
`long_value_kind` / `apply_long_bool` / `apply_short_bool` /
`is_value_flag` dispatch. Missing-long grouping cross-checked
against `src/flag_surface2.prr` kinds 1–5 and
`docs/step4/FLAG_AUDIT.md` (which Step 4's `--engine`/`--generate`/
`--hyperlink-format`/`--trim` work partly supersedes).

**Verdict: 117/190 rg flag names parse (61.6%); only 65/190 (34.2%)
are advertised in `--help`.** The help text, still headed "(Step 4)",
understates the parser by 52 flags. Parsed ≠ parity: see caveats.

## Headline counts

| Surface | Long | Short | Total | vs rg |
|---|---:|---:|---:|---:|
| `rg --help` (incl. `--no-*` negations/aliases in prose) | 149 | 41 | 190 | — |
| Advertised in prg `--help` (rg names only) | 38 | 27 | 65 | 34.2% |
| Accepted by prg parser (rg names only) | 83 | 34 | 117 | 61.6% |
| Parsed but **not** advertised | 45 | 7 | 52 | help gap |
| Missing (unknown flag → usage error, exit 2) | 66 | 7 | 73 | 38.4% |
| Extra in prg, not in rg | 1 | 0 | 1 | `--selftest` |

`scripts/wired_flag_audit.sh` compares help texts only, so it
reports 125 missing (190 − 65) + 1 extra; that is the advertised
surface, deliberately. This doc adds the parser column it cannot
see. Its `--strict` gate cannot pass until help catches up *and*
the 73 below land.

## Coverage table

| Status | Count | Flags |
|---|---:|---|
| Advertised + parsed | 65 | Long: `--auto-hybrid-regex --binary --byte-offset --color --colors --column --count-matches --encoding --engine --files --files-without-match --follow --generate --glob --heading --help --hidden --hyperlink-format --json --max-count --max-depth --multiline --no-ignore --no-trim --pcre2 --pre --quiet --replace --search-zip --sort --sortr --stats --text --threads --trim --type-add --type-list --vimgrep`. Short: `-A -B -C -F -P -S -T -U -a -b -c -e -f -g -i -j -l -m -n -o -q -r -t -v -w -x -z` |
| Parsed, not advertised | 52 | Long: `--after-context --before-context --case-sensitive --context --count --crlf --file --files-with-matches --fixed-strings --iglob --ignore-case --ignore-file --include-zero --invert-match --line-number --line-regexp --max-columns --max-columns-preview --max-filesize --multiline-dotall --no-auto-hybrid-regex --no-config --no-filename --no-follow --no-heading --no-hidden --no-ignore-dot --no-ignore-global --no-ignore-parent --no-ignore-vcs --no-line-number --no-messages --no-pcre2 --no-require-git --null --only-matching --pre-glob --regexp --smart-case --type --type-clear --type-not --version --with-filename --word-regexp`. Short: `-H -I -L -M -V -h -s` |
| Missing: supportable bool / new state (kind 1) | 23 | `--block-buffered --glob-case-insensitive --ignore-exclude --ignore-file-case-insensitive --ignore-files --ignore-messages --line-buffered --mmap --no-block-buffered --no-glob-case-insensitive --no-ignore-exclude --no-ignore-file-case-insensitive --no-ignore-files --no-ignore-messages --no-line-buffered --no-mmap --no-one-file-system --no-unicode --null-data --one-file-system --passthru --stop-on-nonmatch --unicode` |
| Missing: negation / positive undo (kind 2) | 24 | `--ignore --ignore-dot --ignore-global --ignore-parent --ignore-vcs --messages --no-binary --no-byte-offset --no-column --no-context-separator --no-crlf --no-encoding --no-fixed-strings --no-include-zero --no-invert-match --no-json --no-max-columns-preview --no-multiline --no-multiline-dotall --no-pre --no-search-zip --no-stats --no-text --require-git` |
| Missing: alias / composition (kind 3) | 7 | `--maxdepth` (=`--max-depth`), `--passthrough` (=`--passthru`), `--print0` (=`--null`), `--pretty` (color+heading+`-n`), `--unrestricted` (`-u` ladder), `--sort-files`/`--no-sort-files` (deprecated, map to `--sort=path`) |
| Missing: value flags (kind 4) | 5 | `--context-separator --field-context-separator --field-match-separator --path-separator --hostname-bin` (last only with hyperlinks) |
| Missing: refuse/gate, do not fake (kind 5) | 7 | `--debug --trace` (no logger), `--dfa-size-limit --regex-size-limit` (no matching semantics), `--pcre2-version` (must not print an unlinked version), `--pcre2-unicode --no-pcre2-unicode` (deprecated upstream) |
| Missing short | 7 | `-.`=`--hidden`, `-0`=`--null`, `-E`=`--encoding`, `-N`=`--no-line-number`, `-d`=`--max-depth` (long forms parse; shorts don't), `-p`=`--pretty`, `-u`=`--unrestricted` (no form at all — cheapest high-value add) |
| Extra (ours only) | 1 | `--selftest` — keep out of parity claims and generated completions |

Cheapest order (from the Step 4 audit, still valid): missing shorts
`-E -d -. -N -0`, `-u`/`-p` compositions, `--mmap/--no-mmap`
(behaviour exists ≥1 MiB, currently uncontrollable), kind-2 negation
sweep (one differential case each: config sets X, CLI undoes it —
watch accumulating flags, whose rg negation clears the list),
separators, then kind-1 state flags. Kind 5 gets named refusals
(stderr names the flag, exit 2, no search), never silent acceptance.

## Parsed ≠ parity (subsets and refusals inside the 117)

| Flag(s) | State |
|---|---|
| `-P/--pcre2`, `--engine=pcre2/auto`, `--auto-hybrid-regex` | **Refused in part:** lookaround/backreferences exit 2; other `-P` patterns run on the subset engine, which is not PCRE2 semantics. Real execution blocked on Pirbaba `call_ptr` arity — `docs/pcre2-blocker.md`. |
| `-i/-S/-w`, `--unicode` absent | Unicode subset: hand-written fold ranges, ASCII smart-case/word boundary — `docs/unicode-coverage.md`. No `--no-unicode` byte-mode toggle. |
| `-t/-T/--type-add/--type-clear/--type-list` | Flag surface complete; built-in registry is not upstream's full registry. |
| `--encoding` | Only `auto`, `none`, `utf-8`, `utf-16le`, `utf-16be` accepted; rg takes many more labels. |
| `--color/--colors` | `auto/always/ansi/never`; `--colors` only `match/path/line` fg in 8 named colours + bold/nobold. |
| `--hyperlink-format` | `{path}/{line}/{column}` substituted; `{host}/{wslprefix}` validated but not resolved (`--hostname-bin` missing). |
| `--generate` | Kinds exist (`complete-bash/zsh/fish`, `man`) but output is a stub subset: bash lists ~50 long flags, zsh/fish list 5, man says "See --help". Regenerate once the flag set settles. |
| `--json`, `--stats`, `--replace`, `--sort/--sortr`, `--pre/-z`, `-a/--binary`, `--version` | Subsets: JSON elapsed fields and some rg-legal mode combinations missing/refused; stats fields unverified vs rg; replace capture spans limited for nested/alternating groups; sort keys `path/none/modified/accessed/created`; `--version` format unverified vs rg's features line. Detail: `docs/PARITY.md`. |
| Value limits | `--threads` >256 is an error; `--max-filesize` suffixes only `K/M/G` (either case); `--ignore-file`/`--pre-glob` are single slots (repeat overwrites) where rg accumulates. |

## Keeping this honest

A flag moves rows only with: parser entry, differential case(s)
against the oracle, `--help` updated in the same commit (else it
lands in the 52 and the audit script still counts it missing), and
CI green on the exact commit. Re-extract mechanically — rg help
names vs `help_chhapao()` strings vs parser dispatch — rather than
hand-editing counts; concurrent seats move `main.prr` under this
table, so re-grep before quoting it.
