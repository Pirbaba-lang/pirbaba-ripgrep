# Flag surface — Step 8 slice 3 (flag parity depth)

Source audit + wiring, 2026-12-21. No binary built or run locally;
nothing here is a verified-working claim (CI is the judge).
Baseline `e2b614b`: 129/152 long + 42/42 short = **171/194**
typed names accepted (counting rule in `docs/flag-step7.md`;
oracle rg 16.0.0 `defs.rs`). The 23 missing long names are all
accounted for below: **19 wired + 4 named refusals**, landing at
**190/194 wired, 194/194 accounted**. Separators
(`--context-separator`/`--no-context-separator`,
`--field-context-separator`, `--field-match-separator`,
`--path-separator`) were already wired in Step 7 (kinds 218–221)
and are not re-done here.

## Wired (19)

| Flag | Slot / kind | Behaviour |
|---|---|---|
| `--null-data` | G1104 | NUL line terminator in `search_buf`, JSON and multiline paths; printed records end with NUL (incl. `-o`, vimgrep, context separator, heading). Implies `--text` (G512), clears `--crlf`; `--crlf` after it clears null-data, `--no-crlf` does not (rg order semantics). No negation in rg; `--no-null-data` stays exit 2. Streaming path gated off (whole-file fallback). |
| `--unicode` / `--no-unicode` | G1112 | Byte mode: non-ASCII pattern no longer routes to PCRE2 for UTF/UCP, explicit `-P` compiles without UTF/UCP options, fixed-string Unicode case fold off. ASCII fold unchanged. |
| `--pcre2-unicode` / `--no-pcre2-unicode` | G1112 | Deprecated alias pair onto the same state (rg). |
| `--ignore-exclude` / `--no-ignore-exclude` | G1176 | `.git/info/exclude` split out of the VCS gate: rg `git_exclude = !no_ignore_vcs && !no_ignore_exclude`. |
| `--ignore-files` / `--no-ignore-files` | G1184 | Disables `--ignore-file` arguments wherever the flag appears (rg meaning — *not* `.ignore` files; that is `--no-ignore-dot`). `--ignore-file` now also survives `--no-ignore`, as in rg. |
| `--ignore-messages` / `--no-ignore-messages` | G1192 | A missing `--ignore-file` now prints an error and sets exit 2; `--no-ignore-messages` (or `--no-messages`) silences both. |
| `--ignore-file-case-insensitive` / `--no-…` | G1200 | Ignore-rule matching folds case (ASCII/Latin-1 byte fold) at decision time, so flag order does not matter. |
| `--in` / `--in0` | kinds 222/223, list G1216 | Paths read LF- (CRLF stripped) / NUL-terminated from a file or `-` (stdin), expanded in order before positional paths, dirs walked, `--files` honoured. NUL byte in an `--in` file is an error naming `--in0` (rg). Missing list file: message + exit 2. |
| `--max-bytes` | kind 224, G1208 | Per-file/stream byte cap applied in `search_buf` (covers stdin, JSON, multiline, preprocessor); 0 searches nothing; last value wins. Streaming gated off when set. |
| `--hostname-bin` | kind 225, G1240 | `{host}` in `--hyperlink-format` now substitutes: the named executable is run once (PATH lookup `/usr/bin`, `/bin`), stdout trimmed; empty value clears. Without the flag, `{host}` is the `uname` nodename (previously dropped). |
| `--no-include-zero` | G912=0 | Undo of `--include-zero`. |
| `--no-stats` | G504=0 | Undo of `--stats`. |

## Named refusals (4) — exit 2, flag named, no search

`--debug`, `--trace` (no logger exists), `--dfa-size-limit`,
`--regex-size-limit` (no matching semantics to limit; both
`--flag value` and `--flag=value` forms). Message:
`pirbaba-ripgrep: <flag> is not supported by pirbaba-ripgrep yet`.
These are **not** counted as wired.

## Ignore-model change (needed for honest sub-toggles)

`--no-ignore`/`--ignore`/`-u` step 1 now set/clear the five rg
sub-slots (vcs 784, dot 792, global 800, parent 808, exclude
1176) in addition to master bit 1024, and the loaders /
`ign_decision` gate on the sub-slots instead of the master bit.
Consequences, all rg-ward: `--ignore-file` survives
`--no-ignore` (one `verify_ignore.sh` case flipped from the
pinned divergence to rg behaviour); global gitignore now also
requires `!no_ignore_vcs`; `.rgignore` is loaded after `.ignore`
under the dot gate. Master bit 1024 remains only for the `.git`
directory skip rule.

## G-slot move

`--glob-case-insensitive` state moved from offset 1024 to
**1096** (verified free; used offsets ended at 1088, then
1120+). Offset 1024 was not a memory conflict with the
no-ignore *bit* 1024 in G0, but the identical number invited
exactly that misreading. New slots: 1104 null_data, 1112
no_unicode, 1176/1184/1192/1200 ignore toggles, 1208 max_bytes
(init −1 in `mul_asol`), 1216/1224/1232 in-list, 1240/1248
hostname-bin, 1256/1264/1272 host cache. All < 2048, inside the
zeroed region.

## Known limits (honest, not faked)

- `--no-unicode`: builtin regex `\w`/`\b` still treat bytes
  ≥128 as word bytes (pre-existing approximation, both modes);
  only the PCRE2 UTF/UCP routing and fixed-string fold gate.
  `-o` span-finding for Unicode-folded fixed strings was already
  byte-based before this slice.
- `--in`/`--in0` after the pattern are not parsed — flags after
  the first positional are paths in this parser generally
  (pre-existing). Order relative to positionals is exact only
  for `--in` before the pattern. A `-` entry after `--in -`
  is skipped silently (rg errors: stdin already consumed).
- `--null-data` + `--binary` after it: text slot stays set, so
  text wins (binary-mode enum last-wins is a Step 7 residue).
- `--hostname-bin` failure (missing/non-executable) yields an
  empty `{host}`, no diagnostic (rg warns).
- `--max-bytes` caps bytes searched, not bytes read: a huge
  file is still read/mmap'd whole before the cap applies.

## Verification

`scripts/verify_flags_step8.sh` (new, not run locally): one or
more behaviour cases per wired flag above (exact stdout incl.
NUL bytes where pinned), the four refusals in both value forms,
and `--no-null-data` refusal. Last line `FLAGS STEP8 OK n/n`.
Coordinator: wire into CI beside `verify_flags_step7.sh`.
