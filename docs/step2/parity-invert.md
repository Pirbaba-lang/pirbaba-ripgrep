# Step 2 Parity — `-v` / `--invert-match` vs `rg`

> **Status: specification and code-reading, not a working claim.** As read
> for this note, `src/main.prr` already wires `-v`/`--invert-match`
> (flag bit 128; combined short forms via the short-flag table),
> `search_buf` computes `selected = 1 - matched` per line, and the
> whole-file literal prefilter is explicitly disabled under invert.
> The behaviour is pinned by `tests/cases/33_invert.sh` and by the
> `invert`, `invert-n`, and `invert-count` rows of `scripts/rg_diff.sh`.
> `src/st2_invert.prr` is a selftest model of the selection rule; it is
> called only from `--selftest`, not from the search path. Nothing here
> is verified until those cases and a differential run against `rg`
> pass in CI on the exact commit. Reference behaviour was probed
> 2026-12-20 against the locally installed `rg` (ripgrep 14.1.0) with
> `--no-config --color=never --no-heading --with-filename` unless
> stated otherwise; re-probe before quoting it against a different
> `rg` version.

## 1. The core rule: invert selection, not matching

`-v` does not change what *matches*; it changes which lines are
*selected*. Per input line, the full match test runs first — regex
subset or `-F` literal, with `-i`/`-S` case handling and `-w`/`-x`
wrapping/boundary rules applied inside `line_match` — producing a
boolean `matched`. Selection is then:

```text
selected = matched        (without -v)
selected = 1 - matched    (with -v)
```

Consequences that follow from the boolean, and that tests must pin
rather than assume:

- **Match count per line is irrelevant.** A line with three matches is
  dropped under `-v` exactly like a line with one. There is no
  "partially inverted" line.
- **Every line is selected by exactly one of the two modes.**
  Normal-selected + invert-selected = total lines, always. This
  partition invariant is what `st2_invert.prr` models (§7).
- **Empty lines are ordinary lines.** An empty line does not match
  `hello`, so `-v hello` selects it and prints `path:` (case 33 pins
  this). Conversely `-v '^$'` selects every non-empty line.
- **Empty-matching patterns select nothing under `-v`.** `''`, `-F ''`,
  and `a*` match every line (including empty ones), so `rg -v ''`,
  `rg -v -F ''`, and `rg -v 'a*'` all print nothing and exit `1`.
  The project's `line_match` returns `1` for an empty `-F` pattern,
  which gives the same result by construction — but no case pins
  `-v` with an empty pattern yet (§9).
- **Case variants are decided before inversion.** `-v hello` keeps
  `Hello` and `HELLO` (case 33); `-v -i hello` drops them. Inversion
  never re-folds case.
- **Anchors, classes, alternation** keep their Step 1/2 subset
  meaning; `-v` only flips the boolean they produce. Byte orientation
  is inherited: `.` is one byte, `\w`/`\d`/`\s` are ASCII, `-i` folds
  ASCII only, where `rg` defaults to Unicode. On non-ASCII input a
  line can therefore be selected here and dropped by `rg` or vice
  versa; that is the standing byte-subset divergence, not a `-v` bug,
  and it must stay named in `docs/PARITY.md`.

## 2. Flag forms

| Form | `rg` | pirbaba-ripgrep (as read) |
|---|---|---|
| `-v` | yes | yes, flag bit 128 |
| `--invert-match` | yes | yes, long-form table in `parse_args` |
| Combined `-vn`, `-nv` | yes | yes, short-flag table (`v` → 128) |
| Repeated `-vv` / `-v -v` | idempotent — still inverted once | idempotent — bit set twice is still set; **not** a double inversion |
| `--no-invert-match` | yes; last of `-v`/`--no-invert-match` wins | **missing** — no negation flags exist; unknown long flag, exit `2` |
| `-v -- -needle` (dash pattern) | yes | yes, via the existing `--` handling (case 52 shape, unpinned with `-v`) |

The `--no-invert-match` gap matters for scripts that build a flag
list and append an override; until negation flags land, it is a
logged `missing`, not a silent approximation. Note the asymmetry
with repetition: `-vv` must never be implemented as a toggle, or
`-v -v` would silently un-invert where `rg` stays inverted.

## 3. Output contract

Per selected (non-matching) line, exactly one output line:

```text
path:text             (-v)
path:lineno:text      (-v -n)
```

- The path prefix is **always** printed for file inputs, even a
  single explicit file (case 33). This is the project's known
  presentation divergence from `rg`, which omits the filename for a
  single explicit file unless `--with-filename` is given;
  differential tests must pass `--with-filename` to the `rg` side, as
  `scripts/rg_diff.sh` already does.
- Order: file order (command-line order for explicit paths, sorted
  walk order in recursion), then line order. Duplicates are kept:
  two identical non-matching lines print twice.
- The selected bytes are printed verbatim followed by `\n`. A final
  line without a trailing newline is still a line; if selected it
  prints with a `\n` added (`rg` does the same). An empty file has
  no lines, selects nothing, exits `1` (case 33).
- **Stdin:** with no path argument, `ppath` is null and no prefix
  prints (`bye`, or `2:bye` under `-n`), matching `rg` without
  `--with-filename`. Two divergences hide here: `rg --with-filename`
  prints `<stdin>:bye` where this project has no such form, and an
  explicit `-` path prints `-:bye` here (the literal path is the
  prefix) where `rg` prints `<stdin>:bye`.
- **CRLF:** `search_buf` strips a trailing `\r` from the line length
  before both matching and printing, so a selected CRLF line prints
  without its `\r`, and `hello$` matches a `hello\r\n` line (dropping
  it under `-v`). `rg` without `--crlf` keeps the `\r` in the line:
  `-v hello` on `hello\r\nbye\r\n` prints `bye\r`, and the `\r` is
  matchable. This is the inherited CRLF divergence (effectively
  `--crlf`-like line splitting with no flag), made visible by `-v`
  because most lines print; it needs its own pinning case (§9).
- No heading, no colour, no separator lines (context separators
  excepted, §5). Errors go to stderr only.

## 4. Exit codes

The exit code is decided by **selected** lines, not matching lines:

| Situation | Exit |
|---|---|
| At least one non-matching line selected anywhere | `0` |
| Every line of every input matches (nothing selected) | `1`, empty stdout (case 33 "invert all match") |
| Empty file / empty stdin | `1`, empty stdout (case 33) |
| Empty-matching pattern (`''`, `a*`) under `-v` | `1`, empty stdout |
| `-m 0` under `-v` | `1`, empty stdout (`rg` same) |
| Error (bad flag, invalid pattern, unreadable path) | `2`, taking precedence; other paths still print their selected lines |

The middle rows are the trap for anyone wiring `-v` as a print-time
filter: "pattern matched somewhere" must not leak into the exit
code. In `search_buf` the global matched flag (`g` offset 32) is set
only when a *selected* line is counted, which is the correct shape;
case 33's all-match exit `1` is the pin.

## 5. Composition with the Step 2 surface

Inversion sits between `line_match` and everything downstream, so
each downstream feature sees selected lines as "the matches":

- **`-n`** — line numbers of the selected lines, 1-based, restarting
  per file (`invert-n` differential row). Context lines under `-v`
  use `-` separators (§5, context), selected lines use `:`.
- **`-i` / `-S`** — fold first, invert second (§1). `-S` smart-case
  decides from the pattern exactly as without `-v`.
- **`-F`** — literal test, then invert. `-v -F 'a.c'` keeps lines
  containing `abc` and drops lines containing the literal `a.c`.
- **`-w` / `-x`** — the word/line constraint is part of the match
  test, so `-v -x hello` keeps `hello world` (not a whole-line
  match) and drops only the exact line `hello`; `rg` probed
  identical. `-v -w hello` likewise keeps `helloworld`.
- **`-c`** — counts **selected** lines per file (`invert-count`
  differential row: `-v -c hello`). A file where every line matches
  has count 0 and prints **nothing at all** — not `path:0` — with
  exit `1` if no file selected anything. `rg` probed identical
  (its `-c` suppresses zero counts by default); this surprises
  people expecting `grep -c` behaviour and must stay pinned.
  Stdin `-v -c` prints the bare count (`1`), matching `rg` without
  `--with-filename`.
- **`-l`** — lists files containing at least one **selected**
  (non-matching) line. This is *not* `--files-without-match`: a
  mixed file is listed by `-v -l` and not by
  `--files-without-match`; an all-matching file is listed by
  neither `-v -l` nor `-l`; an empty file by neither. `rg` probed:
  `-v -l` over mixed/all-matching/no-matching/empty files lists
  exactly mixed and no-matching. `--files-without-match` itself is
  `missing` here (and note `rg -v --files-without-match` inverts
  again, listing all-matching files — do not approximate it with
  `-v -l`). Divergence: stdin `-v -l` prints nothing here (`ppath`
  is null, so the `-l` print is skipped) while still exiting `0`;
  `rg` prints `<stdin>`.
- **`-o`** — ignored under `-v`: whole non-matching lines print, in
  both `rg` (probed) and this project (`search_buf` routes
  `-o`+`-v` to `print_line`, not `print_only`). Two combinations
  diverge, both from code reading, neither pinned:
  - `-v -o -c`: `rg` turns `-c` into occurrence counting and prints
    `path:0` with exit `0` (selected lines contain zero matches);
    this project counts selected lines and would print the
    non-matching-line count. (Plain `--count-matches` is `missing`
    here; `rg -v --count-matches` counts selected lines, probed
    `4` on the §1 mixed file — so `rg`'s own two spellings differ
    under `-v`, and whichever behaviour is chosen must be chosen
    explicitly.)
  - `-v -o -A/-B/-C`: `rg` still prints context around selected
    lines; this project suppresses it (after-context requires `-o`
    off, and the before-context ring is not flushed on the
    `-o`+`-v` print path).
- **`-m` / `--max-count`** — counts **selected** lines per file and
  stops after that many (plus any after-context). `-v -m 1` prints
  the first non-matching line only; `-m 0` prints nothing, exit `1`
  (§4). `rg` probed identical, including `-v -m 2 -A 1` emitting
  the after-context line past the cap.
- **Context `-A`/`-B`/`-C`** — selected (non-matching) lines are the
  match lines (`:` separators); the matching lines around them
  become context (`-` separators), with `--` group separators and
  overlap merging as in `docs/step2/parity-context.md`. Probed
  `rg -v -C 1 -n` on `keep1/hello/keep2/hello/keep3` prints
  `1:keep1`, `2-hello`, `3:keep2`, `4-hello`, `5:keep3` — the
  inversion swaps which lines wear which separator, nothing else.
  The project's ring/after machinery is driven by `selected`, so it
  has the same shape; no `-v`+context case pins it yet (§9).
- **`-c` with `-l`** — `rg` takes the last of the two
  (`-v -c -l` lists the file, `-v -l -c` prints the count, probed).
  This project prints both (path, then `path:count`) regardless of
  order. That is a general `-c`/`-l` divergence, visible under `-v`
  but not caused by it; log it with the counted-output work, do not
  fix it inside `-v`.

Out of scope / `missing` (must not be silently approximated):
`--no-invert-match`, `--files-without-match`, `--count-matches`,
`--column`/`-b` under `-v`, `-r`/`--replace` with `-v` (`rg`
replaces in matching lines and prints non-matching lines whole —
a third behaviour nobody here has specified), `--json` with `-v`,
`-U`/`--multiline` inversion (a multiline match has no per-line
boolean to flip), `--passthru` (prints every line; `-v` only swaps
separators there), colour/heading forms, and multiple `-e` patterns
(`rg` inverts the union; there is no union here yet).

## 6. File selection and the prefilter trap

`-v` inverts lines, never file selection. Hidden files, ignored
files, binary files in recursion, and glob-excluded files stay
skipped under `-v` exactly as without it; inversion does not
resurrect them. The converse is the visible effect: in recursion,
`-v` selects most lines of most searched files, so output volume
explodes compared with a normal search — correct, and worth
remembering before pointing it at a large tree.

Two correctness traps follow:

- **Whole-file prefilter must be disabled under `-v`.** The literal
  prefilter skips a file containing no occurrence of the required
  literal — under `-v` that file is precisely the one where *every*
  line is selected. `search_buf` guards the skip with
  `flag_ache(g, 128) == 0` (comment: `invert-e na`); removing that
  guard would silently drop all-selected files while every
  mixed-file test still passed. Any future file-level shortcut
  (early `-l` exit, mmap scan, parallel walk) must re-derive its
  validity under inversion, not inherit it.
- **Per-line prefilter stays valid.** Inside `line_match`, absence
  of the required literal proves `matched = 0`, hence
  `selected = 1` under `-v`. The shortcut is sound because it feeds
  the boolean, not the selection.

Explicit binary files diverge as they do without `-v`: `rg -v hello`
on an explicit binary file prints the
`binary file matches (found "\0" byte around offset N)` notice
(probed, including for a pattern that occurs nowhere — under `-v`
something always "matches"); this project searches explicit files
line-wise and would print the non-matching lines, NUL bytes and
all. In recursion both skip the binary file silently. This is the
standing binary-notice gap, not new `-v` scope.

Performance is measured separately (`docs/BENCH.md`) and never
traded against selection parity. The one structural fact: `-v`
cannot early-exit a file on first match, and `-v -l` here still
scans the whole file (counting selected lines) where `rg` can stop
at the first selected line; no speed claim is made either way.

## 7. The selftest model (`src/st2_invert.prr`)

`st2_invert` models selection over a packed line set — each decimal
digit of an integer is one line's match count (0–9), lowest digit
first — with helpers `st2iv_bachai` (select one line),
`st2iv_gona` (count selected), `st2iv_prothom`/`st2iv_sesh`
(first/last selected index), and `st2iv_ber_code` (exit code from
the selected count). It pins, as executable checks:

- the one-line truth table, both modes;
- multi-match lines (`mil` = 3, 9) still count as matching;
- any non-zero invert value (5, −1) means on;
- the partition invariant `bachai(mil,0) + bachai(mil,1) = 1` for
  `mil` in 0..5, and double inversion returning the original
  selection;
- a mixed set (match counts 1 0 3 0 0 2): normal selects lines
  0, 2, 5; inverted selects 1, 3, 4; counts sum to the total;
- all-matching (inverted selects none, exit 1), none-matching
  (inverted selects all, exit 0), empty set (both select none,
  exit 1), single line both ways;
- digits beyond the declared line count are never read.

The model is **not** wired into `search_buf`, which inlines
`selected = 1 - matched`. That duplication is a drift risk: the
model can stay green while the search path changes. Either the
integrator wires selection through one shared rule or the golden
cases (§9) carry the whole weight; a green `--selftest` alone
proves the model, not the flag.

## 8. Parity summary

| Behaviour | `rg` | Step 2 subset | Status |
|---|---|---|---|
| `-v` / `--invert-match`, combined `-vn` | yes | yes | target (case 33, `invert`/`invert-n` rows), unverified |
| Repeated `-vv` idempotent | yes | yes (bit set) | by construction, unpinned |
| `--no-invert-match` (last wins) | yes | — | `missing` |
| Selection = flip of full match test (`-i`/`-F`/`-w`/`-x` first) | yes | yes | `-i`/`-F`/`-w`/`-x` combos unpinned |
| Empty line selected, prints `path:` | yes | yes | target (case 33) |
| Empty pattern / `a*` under `-v`: nothing, exit 1 | yes | by construction | unpinned |
| Exit 0 iff ≥1 selected; all-match/empty exit 1 | yes | yes | target (case 33) |
| Error exit 2 precedence, other files still print | yes | yes | unpinned with `-v` |
| `-v -c` counts selected lines; zero count prints nothing | yes | yes | target (`invert-count` row); zero case unpinned |
| `-v -l` lists files with ≥1 non-matching line | yes | yes | unpinned; stdin form divergent |
| `--files-without-match` | yes | — | `missing` (not `-v -l`) |
| `-v -o` prints whole non-matching lines | yes | yes | unpinned |
| `-v -o -c` | `path:0`, exit 0 | selected-line count | `divergent` (code reading) |
| `-v -o` + context | context printed | context suppressed | `divergent` (code reading) |
| `-v -m` caps selected lines; `-m 0` exit 1 | yes | yes | unpinned |
| `-v` + context: matching lines become `-` context | yes | same shape | unpinned |
| `-c`/`-l` together | last wins | both print | `divergent` (general, not `-v`-caused) |
| Single-file prefix | omitted unless `--with-filename` | always printed | presentation divergence, known |
| Stdin prefix / explicit `-` | none / `<stdin>:` | none / `-:` | `divergent` for `-` and `--with-filename` form |
| CRLF selected line | `\r` kept and matchable | `\r` stripped | standing CRLF divergence |
| Explicit binary file | binary notice | lines printed raw | standing binary-notice gap |
| Unicode matching under `-v` | scalar-aware | byte/ASCII subset | standing divergence |
| Replace / JSON / multiline / passthru with `-v` | various | — | `missing` / out of subset |

## 9. Verification required before any parity claim

1. Case 33 passes in CI (exact stdout + exit code): mixed file with
   case variants and an empty line, all-match exit 1, no-match
   all-selected, empty file exit 1. Plus the `invert`, `invert-n`,
   and `invert-count` differential rows in `scripts/rg_diff.sh`
   (`--no-config --color=never --no-heading --with-filename
   --sort path --no-ignore` on the `rg` side; `-v` output compared
   in order within each file — sorting across files is the harness's
   existing normalisation, not a licence to reorder lines).
2. New golden cases for the unpinned rows: `--invert-match` long
   form, `-vn`/`-nv`, `-vv` idempotence, `-v -i`, `-v -F`,
   `-v -w`, `-v -x`, `-v` with `''`/`-F ''`/`a*`/`^$`, `-v -l`
   over mixed/all/no/empty files, `-v -c` zero-count suppression,
   `-v -o`, `-v -m 1` and `-m 0`, `-v -A/-B/-C` separator swap,
   stdin forms (plain, `-n`, `-c`, `-l`, explicit `-`), CRLF
   selected line, no-trailing-newline selected line, recursive
   `-v` (all-selected file not prefilter-skipped; hidden/binary/
   ignored files still skipped), explicit binary file, and error
   precedence (missing path plus a selecting file, exit 2).
3. Explicit integrator decisions, recorded in `docs/PARITY.md`,
   for the three code-reading divergences: `-v -o -c`,
   `-v -o` + context, and stdin `-v -l` — fix to `rg` behaviour or
   log as divergent; do not leave them as accidents. Likewise
   `--no-invert-match` and `--files-without-match` stay listed as
   `missing` until implemented.
4. `docs/PARITY.md` and `docs/CLI.md` updated in the same change
   that claims the flag: `-v` moves out of the "missing" lists
   (`docs/CLI.md` still lists inverted matching under "Not in
   Step 1"), with the §8 divergences carried over verbatim until
   they are actually closed.

Until 1–2 are green in CI, the correct status line is: "`-v`
selection inversion implemented in `search_buf`, modelled in
`st2_invert`, and test-pinned for the mixed/all/none/empty core;
composition parity with `rg` unverified."
