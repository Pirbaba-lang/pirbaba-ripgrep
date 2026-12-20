# Flag surface audit — Step 7

Source audit, 2026-12-20. No binary built or run; nothing here is a
verified-working claim (CI is the judge). Baseline: `src/main.prr`
at HEAD `600ac7f`, parsed mechanically from `long_value_kind`,
`apply_long_bool`, `apply_short_bool`, `is_value_flag`,
`short_flag_bit`. Oracle: `~/workspace/ripgrep-ref/crates/core/flags/defs.rs`.

**Oracle version warning:** the reference tree is **ripgrep 16.0.0**
(`Cargo.toml` + `CHANGELOG.md` 2026-11-22), not 15.1.0. New in 16
and counted below: `--in`, `--in0`, `-G/--glob-not`, `--max-bytes`
(plus `--generate complete-nushell`, a value, not a flag name).
Decide explicitly whether Step 7 targets 15.1.0 or 16.0.0 surface;
this audit counts 16.0.0 and marks the 16-only names.

## Counting rule

One count per **typed name**: each `name_long`, each `name_negated`
(`--no-*` / positive undo like `--ignore`), each `aliases()` entry,
and each `name_short` counts separately, long and short tallied
apart. That gives the oracle **194 names = 152 long** (108 structs'
longs + 42 negations + 2 aliases `--maxdepth`, `--passthrough`)
**+ 42 short**. The older 190 in `docs/flag-coverage.md` came from
14.1.0 `--help` prose (149 long incl. `--print0`, which is *not* an
alias in `defs.rs` — prose mention only — and 41 short); do not mix
the two denominators.

## Headline

| Surface | Long | Short | Total |
|---|---:|---:|---:|
| rg 16.0.0 `defs.rs` names | 152 | 42 | 194 |
| Accepted by prg parser at `600ac7f` (rg names) | 83 | 34 | **117 (60.3%)** |
| Extra in prg, not in rg | 1 (`--selftest`) | 0 | 1 |
| Missing (unknown flag → exit 2) | 69 | 8 | **77** |
| (a) easy honest wire (below) | 30 | 8 | 38 |
| (b) medium — new behaviour | 35 | 0 | 35 |
| (c) hard / gated — refuse, don't fake | 4 | 0 | 4 |

Wiring all of (a) lands at **155/194 (79.9%)**; the remaining 39
are (b)+(c). Accepted long at baseline: 28 value flags in
`long_value_kind` + 56 bools in `apply_long_bool` (incl.
`--selftest`); shorts: 12 value (`A B C M e f g j m r t T`) + 22
bool. Full accepted/missing name lists are reproducible from the
extraction above; missing names are enumerated in (a)/(b)/(c).

## Things that do not exist in rg — do not add

No `--no-quiet`, no `--no-vimgrep`, no `--no-ignore-file`
(`Quiet`/`Vimgrep` assert "has no negation"; `IgnoreFile` has no
`name_negated` and accumulates paths). Value-flag negation exists
only where `defs.rs` defines it: `--no-encoding`, `--no-pre`,
`--no-context-separator`. Those are switch-form only:
`--no-encoding=utf-8` must error — automatically true if they live
in `apply_long_bool` only, since the `=value` path consults
`long_value_kind` first and finds nothing. The verify script pins
all five refusals at exit 2.

## (a) Easy honest wire — exact state change

All in `apply_long_bool` unless noted. `g_set(g, OFF, V)` /
`flag_set|flag_clear(g, BIT)` spellings match existing code.
Semantics checked against each flag's `update()` in `defs.rs`.

### Long bool negations / positive undos (25)

| Flag | State change | rg note |
|---|---|---|
| `--no-json` | `g_set(g, 352, 0)` | |
| `--no-column` | `g_set(g, 360, 0)` | `--vimgrep` sets 360 too; last flag wins |
| `--no-byte-offset` | `g_set(g, 368, 0)` | |
| `--no-stats` | `g_set(g, 504, 0)` | |
| `--no-multiline` | `g_set(g, 400, 0)` | rg leaves dotall untouched — do **not** clear 640 |
| `--no-multiline-dotall` | `g_set(g, 640, 0)` | rg leaves multiline untouched |
| `--no-binary` | `g_set(g, 520, 0)` **and** `g_set(g, 512, 0)` | rg `BinaryMode` is one enum: `--text --no-binary` → Auto, text cleared too |
| `--no-text` | `g_set(g, 512, 0)` **and** `g_set(g, 520, 0)` | mirror: `--binary --no-text` → Auto |
| `--no-include-zero` | `g_set(g, 912, 0)` | |
| `--no-max-columns-preview` | `g_set(g, 688, 0)` | |
| `--no-search-zip` | `g_set(g, 568, 0)` | |
| `--no-crlf` | `g_set(g, 648, 0)` | |
| `--no-fixed-strings` | `flag_clear(g, 4)` | |
| `--no-invert-match` | `flag_clear(g, 128)` | |
| `--ignore` | `flag_clear(g, 1024)` + `g_set` 784/792/800/808 = 0 | rg `--no-ignore` sets five sub-flags (dot/exclude/global/parent/vcs), `--ignore` clears all five; ours has master bit 1024 + four sub-slots (exclude unimplemented, see (b)). Clearing only 1024 would leave `--no-ignore-vcs --ignore` still ignoring VCS files |
| `--ignore-vcs` | `g_set(g, 784, 0)` | |
| `--ignore-dot` | `g_set(g, 792, 0)` | |
| `--ignore-global` | `g_set(g, 800, 0)` | |
| `--ignore-parent` | `g_set(g, 808, 0)` | |
| `--require-git` | `g_set(g, 656, 0)` | 656=1 is `--no-require-git` |
| `--messages` | `g_set(g, 632, 0)` | |
| `--no-encoding` | `g_set(g, 576, 0)` | rg resets to `EncodingMode::Auto` (=0 here), **not** `none` (=1): BOM sniffing must come back |
| `--no-pre` | `g_set(g, 536, 0)`, `g_set(g, 544, 0)` | rg clears the preprocessor; ours is a single slot. Adjacent gap, not this slice: rg `--pre` also clears `search_zip`, ours doesn't |
| `--sort-files` / `--no-sort-files` | `g_set(g, 320, 0/1)`, `g_set(g, 328, 0)` | deprecated upstream; 320: 0=path, 1=none |

### Compositions (3 long, incl. ladder)

| Flag | State change | rg note |
|---|---|---|
| `--pretty`, `-p` | `g_set(g, 392, 1)` (color always) + `g_set(g, 480, 1)` (heading) + `flag_set(g, 1)` (line number) | exact `Pretty::update` |
| `--unrestricted`, `-u` | needs one counter slot — G 600 is unused in `src/` (verify before taking; G is 8192 bytes, used offsets end at 1016). Ladder: 1st = `--no-ignore` (`flag_set(g, 1024)` + ideally the four sub-slots =1), 2nd = `flag_set(g, 512)` hidden, 3rd = binary search-and-suppress (`g_set(g, 520, 1)`, `g_set(g, 512, 0)` per enum), 4th = error exit 2 | rg errors past 3 repeats; `-uuu` in one token must count thrice (short loop already iterates per byte) |

### Shorts (8) and value aliases (2 long)

| Flag | Wire |
|---|---|
| `-.` | `apply_short_bool` c==46: `flag_set(g, 512)` (hidden bit; note G 512 is `--text`, the bit is in G 0) |
| `-0` | c==48: `g_set(g, 680, 1)` (`--null`) |
| `-N` | c==78: `flag_clear(g, 1)` (`--no-line-number`) |
| `-p`, `-u` | compositions above (c==112, c==117) |
| `-E` | `is_value_flag` += 69; `apply_value` kind 69 → delegate `apply_value(g, 210, p, len)` (same pattern as kind 77→207 for `-M`) |
| `-d` | `is_value_flag` += 100; kind 100 → delegate kind 205 |
| `-G` *(16.0)* | `is_value_flag` += 71; kind 71 → glob-negation push (below) |
| `--maxdepth` | `long_value_kind` → 205 (alias of `--max-depth`) |
| `--glob-not` *(16.0)* | `long_value_kind` → new kind (217 free); `glob_push` already honours a leading `!` (neg bit in glob entry +16), so kind 217 = push with neg forced — synthesize `!`+value buffer or add a `glob_push_neg` twin. Honest: `-G x` ≡ `-g '!x'` |

### Special (1)

`--pcre2-version`: coordinator wiring real dlopen version
(`src/pcre2_dl.prr` already resolves `pcre2_config_8`, question
code 11 = version line). Suggested shape: `apply_long_bool`
returns a new sentinel (e.g. -7, beside -2 help / -6 version);
main prints the library's version string and exits 0, or exits 1
with no fake version when libpcre2 is absent. rg prints e.g.
`PCRE2 10.43 ...` — the verify script asserts exit code + the
substring `PCRE2`, not an exact version.

## (b) Medium — new behaviour needed (35 long)

- **Buffering (4):** `--block-buffered/--no-block-buffered`,
  `--line-buffered/--no-line-buffered` — one `BufferMode` state +
  flush policy in the output path; negations reset to Auto, not to
  the opposite mode. Accepting as no-op would be fake: line
  buffering to a pipe is observable.
- **Glob/ignore case (4):** `--glob-case-insensitive` pair,
  `--ignore-file-case-insensitive` pair — rg applies the final
  value to all globs regardless of flag order; ours stores icase
  per glob at push time (`glob_push_icase`), so this needs a
  match-time consult, not just a slot.
- **Ignore sub-toggles (6):** `--ignore-exclude/--no-ignore-exclude`
  (`.git/info/exclude` is currently read under the 784 vcs gate,
  `main.prr:607` — needs its own slot + gate split),
  `--ignore-files/--no-ignore-files` (`.ignore`/`.rgignore` apart
  from VCS), `--ignore-messages/--no-ignore-messages` (ignore-file
  parse errors only, distinct from `--no-messages`).
- **Separators / hostname (6 value):** `--context-separator` +
  `--no-context-separator` (disable form), `--field-context-separator`,
  `--field-match-separator`, `--path-separator`, `--hostname-bin`
  (only meaningful with hyperlinks `{host}`).
- **`--mmap/--no-mmap` (2):** mmap path exists (≥1 MiB) but is
  uncontrollable; needs state + reader gate. `--no-mmap` must
  actually disable, `--mmap` force-try below the threshold.
- **`--null-data` (1):** NUL as line terminator, pattern side too.
- **`--one-file-system/--no-one-file-system` (2):** `st_dev` gate
  in the walk.
- **`--passthru/--passthrough` (2):** print non-matching lines;
  interacts with context/heading/count modes. Alias lands with it.
- **`--stop-on-nonmatch` (1):** per-file early stop; rg
  `--multiline` clears it.
- **Unicode toggle (4):** `--unicode/--no-unicode` and deprecated
  `--pcre2-unicode/--no-pcre2-unicode` (rg maps the latter onto
  the same `no_unicode` state) — byte-mode switch across fold /
  word-boundary / classes; gated on the Unicode subset honesty in
  `docs/unicode-coverage.md`.
- **16.0 additions (3):** `--in`, `--in0` (read search paths from
  a file, LF- / NUL-delimited), `--max-bytes` (per-file byte cap;
  kin to `--max-filesize`/`--max-count` machinery).

## (c) Hard / gated — named refusal, never silent accept (4)

`--debug`, `--trace` (no logger exists), `--dfa-size-limit`,
`--regex-size-limit` (no matching semantics to limit). Correct
behaviour until built: stderr names the flag, exit 2, no search.
Today they already exit 2 as unknown flags; a named refusal is a
diagnostic upgrade, not a coverage gain — don't count them.

## Coordinator wiring observed in the working tree

At audit time the working tree (uncommitted, not HEAD) already had
`--pcre2-version` (sentinel -7) + 24 long negations + `--pretty` wired,
matching the offsets above except three rg-semantics divergences
worth fixing before commit:

1. `--no-multiline` also clears G 640 — rg keeps dotall set
   (observable: `--multiline-dotall --no-multiline --multiline`
   should still dotall-match).
2. `--no-binary` / `--no-text` clear only their own slot — rg's
   single `BinaryMode` enum means each also clears the other.
3. `--no-encoding` sets G 576 = 1 (`none`) — rg resets to Auto
   (0); with 1, BOM'd UTF-16 stops being sniffed after
   `--encoding utf-16le --no-encoding`.

Not yet wired at audit time: `--ignore`, `--unrestricted/-u`,
shorts `-. -0 -N -p -E -d -G`, `--maxdepth`,
`--glob-not`. (Re-check live; this paragraph ages fast.)

## Verification

`scripts/verify_flags_step7.sh` (new, not run by this audit):
`--pcre2-version` branched on actual libpcre2 presence
(ldconfig / library dirs, `PCRE2_LIB_PRESENT` override like
`verify_pcre2.sh`), one behaviour case per (a) flag (positive then
negation on a small corpus, exact-stdout where the format is
pinned), the `-u` ladder, and exit-2 pins for `--no-quiet`,
`--no-vimgrep`, `--no-ignore-file`, `--no-encoding=<v>`,
`--no-pre=<v>`. Last line: `FLAGS STEP7 OK n/n` on full pass.
Wire it into CI beside the other `verify_*.sh` only once the (a)
flags land; before that it fails by design.
