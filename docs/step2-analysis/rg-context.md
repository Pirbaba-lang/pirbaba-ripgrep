# Step 2 analysis — ripgrep context semantics (`-A` / `-B` / `-C`)

Status: analysis only. Nothing here is implemented by this document, and no
behaviour of `pirbaba-ripgrep` is claimed verified by it. The proof gate
remains CI on the exact commit. This document is the deep analysis behind
`docs/step2/parity-context.md` (the Step 2 spec): where the two disagree,
this one records the newer measurement and says so.

Sources, checked 2026-12-20:

- Installed reference binary: `ripgrep 14.1.0` (`/usr/bin/rg`), probed
  directly with `--no-config -j1` on scratch corpora (an 8-line file with
  matches on lines 3 and 7, plus CRLF / no-trailing-newline / binary /
  multi-occurrence variants). Every "measured" claim below is from that
  binary, stdout piped (non-tty).
- Upstream source clone at `~/workspace/ripgrep-ref`:
  `crates/core/flags/lowargs.rs` (`ContextMode`, the precedence model),
  `crates/core/flags/defs.rs` (`-A`/`-B`/`-C` flag definitions),
  `crates/searcher/src/sink.rs` (`Sink::context` / `context_break`),
  `crates/printer/src/standard.rs` (separator emission). The clone may be
  newer than 14.1.0; where source intent and the measured binary
  disagree, both are stated and the binary wins for parity purposes.
- This repo: `src/main.prr` (`set_value_flag`, `search_buf`,
  `print_line`/`print_prefix`/`print_only`, `parse_num`),
  `src/st2_context.prr` (selftest model), `docs/step2/parity-context.md`,
  `docs/PARITY.md`, `tests/cases/35,36,37,57`, `scripts/rg_diff.sh`,
  `bench/step2_context.sh`.

## 1. The upstream model: three slots, not two numbers

The single most important fact about ripgrep context is that `-A`, `-B`
and `-C` do **not** write into two `before`/`after` variables as they are
parsed. `lowargs.rs` keeps three independent optional slots:

```rust
enum ContextMode { Passthru, Limited(ContextModeLimited) }
struct ContextModeLimited {
    before: Option<usize>,   // set only by -B/--before-context
    after:  Option<usize>,   // set only by -A/--after-context
    both:   Option<usize>,   // set only by -C/--context
}
fn get(&self) -> (usize, usize) {
    let (mut before, mut after) =
        self.both.map(|n| (n, n)).unwrap_or((0, 0));
    if let Some(n) = self.before { before = n; }  // always wins over both
    if let Some(n) = self.after  { after  = n; }  // always wins over both
    (before, after)
}
```

Consequences, all measured on 14.1.0 (matches on lines 3 and 7 of 8):

| Invocation | Effective (before, after) | Evidence |
|---|---|---|
| `-A5 -C1` | (1, 5) | lines 2–8 contiguous; line 2 proves before=1, lines 4–6 prove after=5 |
| `-C1 -A5` | (1, 5) | byte-identical output — order does not matter |
| `-A0 -C2` | (2, 0) | lines 1–3, `--`, 5–7; no after-context despite `-C2` coming last |
| `-C2 -A0` | (2, 0) | byte-identical |
| `-A1 -A2` | after=2 | same slot: last repeat wins |
| `-C1 -C2` | both=2 | same slot: last repeat wins |

So precedence is **slot-based, not order-based**: `-A`/`-B` partially
override `-C` in either order, because they are different slots resolved
after parsing. `Some(0)` vs `None` is load-bearing: an explicit `-A0`
must override `-C2`, while an absent `-A` must not. Any implementation
that stores only final `(before, after)` integers and lets `-C` write
both (as `src/main.prr` `set_value_flag` currently does — see §7, gap 1)
cannot express this and gets exactly half the orderings wrong.

`--passthru` is a fourth state of the same enum, and here order **does**
matter, because setting any limited slot replaces `Passthru` wholesale
(and vice versa). Measured:

| Invocation | Result |
|---|---|
| `--passthru -n MATCH` | every line; matches `3:MATCH1`, others `1-a1` style |
| `--passthru -A0 -n MATCH` | matches only (limited replaces passthru) |
| `-A1 --passthru -n MATCH` | every line (passthru replaces limited) |
| `--passthru -C0 -n MATCH` | matches only |

Correction to `docs/step2/parity-context.md` §1/§5: "any of `-A`/`-B`/`-C`
overrides `--passthru`" is only half true — the **last** of
{passthru, any limited flag} wins. The parity doc should be amended when
`--passthru` is scheduled; it is not Step 2 scope.

## 2. Value syntax and errors

Accepted forms, measured: `-A1`, `-A 1`, `-nA1` (value consumes the rest
of the combined short flag), `-A=1`, `-A+1`, `-A01`, `--after-context=1`,
`--after-context 1`. The value is a Rust `usize`: `+1` and leading zeros
parse, and `-A 18446744073709551615` (usize::MAX) is legal and simply
clips at EOF — upstream never allocates proportionally to the requested
context (see §6).

Errors are catastrophic (nothing searched, stdout empty, exit 2):

| Invocation | stderr (measured) |
|---|---|
| `-A foo` | `rg: error parsing flag -A: value is not a valid number: invalid digit found in string` |
| `-A -1` | same (the `-1` is consumed as the value, then rejected) |
| `-A 99999999999999999999` | `… value is not a valid number: number too large to fit in target type` |
| `--after-context MATCH f.txt` | `rg: error parsing flag --after-context: value is not a valid number: …` (pattern consumed as value) |

Note `-A -1` does not become "flag `-1`": a value flag always consumes
the next argv element verbatim. Abbreviated long flags are not accepted
upstream (no `--after=1`); unknown flag, exit 2.

## 3. Window semantics

For a match on line `m`, the printed window is `[m-B, m+A]` clipped to
the file. The rules that matter, measured and as specified in
`parity-context.md` §2 (confirmed, not repeated in full here):

- Windows union; overlapping **or exactly touching** windows merge (no
  omitted line between them ⇒ no separator). Merging is transitive.
- Each line prints at most once, in file order. A line that is a match
  prints as a match (`:` fields) even inside another match's window —
  classification is a property of the line, not of why it was reached.
- A match inside after-context **extends** the window from itself
  (countdown resets, does not add). This falls out of the union model;
  an implementation with an `after_left` counter must reset, not
  accumulate, on each new match.
- No match ⇒ no output at all, exit 1. Context never invents a match,
  and exit codes are untouched by context (0/1/2 as usual).
- Oversized `NUM` clips silently at BOF/EOF (`-C100` on 8 lines prints
  the file once, no separator, exit 0).

Architecturally upstream splits this in two: the **searcher** decides
which lines are match/context and calls `Sink::context` for context
lines and `Sink::context_break` between non-contiguous groups; the
**printer** only formats. The separator is therefore a searcher-level
event ("a gap happened"), not something the printer infers from line
numbers. That distinction matters for §7, gap 4: inferring gaps from
`lineno > last_printed + 1` works within one file but needs extra state
across files and breaks entirely for `-o`, where several output lines
share one line number.

## 4. Separators: three different things

Context touches three separator mechanisms; conflating them is the usual
source of bugs.

**Field separators** delimit the prefix fields on each printed line and
are chosen by line kind: `--field-match-separator` (default `:`) on
match lines, `--field-context-separator` (default `-`) on context lines,
applied to *every* field on the line. Measured:
`-n -C1 --field-context-separator=~ --field-match-separator=|` gives
`1~a1`, `2|MATCH1`, `3~a3`. With neither path nor `-n`, no separator
appears at all and match/context lines are indistinguishable bare text —
upstream behaviour, not a bug. Field separators apply even with no
context flag (match separator on plain output). Escapes (`\t`, `\x7F`)
are interpreted; unknown escapes stay literal.

**Group separator** (`--context-separator`, default `--`) prints on its
own line between non-contiguous groups: never before the first or after
the last, never between merged/touching groups, and — measured —
**between files** too in the default format: two files with one group
each under `-C1` print `…f.txt-4-a4`, `--`, `g.txt-1-b1…`. A no-match
file contributes no group and no separator. Three distinct settings,
measured: `--context-separator=` prints a **blank line** (separator
empty, line terminator still emitted — `standard.rs`
`write_context_separator` writes the separator bytes then the line
term), `--no-context-separator` prints nothing, custom `===` prints
`===`. Last of the pair wins, either order. The separator is emitted
only when context is in effect (before+after > 0, or passthru — where
nothing is ever omitted so no break occurs): measured `-C0` across two
files prints no `--` anywhere, and `--context-separator=XX` without a
context flag has no effect at all.

**Heading format** changes the between-files rule only: with `--heading`
and multiple files, each path prints on its own line, files are
separated by one blank line, no `--` between files, but `--` still
separates groups within a file (measured). A single explicit file gets
no heading and no path prefix upstream. Heading is also the tty
default; piped output (all parity testing) never sees it unless asked.

Known Step 1 divergence, unchanged: pirbaba-ripgrep always prints the
path prefix for files (single explicit file included) where rg
suppresses it. Context tests 35–37 encode `path:line:text` /
`path-line-text`; filename-suppression parity is a separate change and
must not be smuggled into context work (`parity-context.md` §3).

## 5. Interactions with other modes (measured)

| Mode | With context | Measured note |
|---|---|---|
| `-c`, `--count-matches` | context ignored | `-c -C2` → `2`; `--count-matches -C1` on `MATCH MATCH` → `2` |
| `-l`, `--files-without-match` | context ignored | `--files-without-match -C2` on a matching file → empty, exit 1 |
| `-q` | context irrelevant | `-q -C2` → empty, exit 0 |
| `-o` | context lines print **in full**; match line prints once per occurrence, context not repeated | `MATCH MATCH` line with `-o -C1`: `1:MATCH`, `1:MATCH`, `2-next`; before-context prints once before the first occurrence |
| `-v` | roles swap | `-v -C1`: non-matching lines are `:` matches, `MATCH` lines become `-` context; windows union over the inverted selection |
| `-m NUM` | after-context of last allowed match prints in full, **including match lines inside it, classified as matches** | `-m1 -A2` on `MATCH1/MATCH2/after/more` → `1:MATCH1`, `2:MATCH2`, `3-after`. The second match does not extend the window (no `more`), but it is not suppressed either |
| `-r` replace | match lines only | `-C1 -r REPL`: `2-a2`, `3:REPL1`, `4-a4` |
| `-U` multiline | context is around the whole multi-line match | `-U -C1 'MATCH1\na4'`: `2-a2`, `3:MATCH1`, `4:a4`, `5-a5` — both matched lines are match lines |
| `-M/--max-columns` | applies to context lines too | `-M 8 -C1`: `[Omitted long context line]` / `[Omitted long matching line]`, each with its kind's separator |
| `--json` | context = `{"type":"context",…,"submatches":[]}` events in line order | no separator events; `begin`/`end`/`summary` unchanged; stats count matched lines only |
| `--stats` | context output, blank line, stats block | context lines do not count as matches/matched lines |
| binary | context changes nothing | explicit binary file (`MATCH\0bin` line) with `-C1`: no output, exit 1 measured; `-a` prints `1-pre`, `2:MATCH\0bin`, `3-post` verbatim |

The `-m` row is the subtlest: max-count limits how many matches
**start** windows, not which lines may print. Once a window is open,
every line in it prints with its true classification. An implementation
that stops scanning at the count, or suppresses selected lines after
the count, diverges (see §7, gap 3).

## 6. Byte-level edges and cost model

- **CRLF**: line text prints verbatim including the trailing `\r`, match
  and context alike (measured bytes: `1-pre\r\n2:MATCH\r\n3-post\r\n`).
  `--crlf` affects matching, not these printed bytes.
- **No trailing newline**: final line prints with a newline added, as
  match or context (`1-pre\n2:MATCH\n` measured).
- **Empty lines** in a window print as prefix + separator + nothing;
  never dropped.
- **Order**: strictly line order within a file. Across files upstream
  is parallel/nondeterministic without `-j1`/`--sort`; differential
  tests must use one file, `-j1`, or sorted comparison.
- **Cost**: upstream memory is O(before-context) lines in the searcher
  line buffer, independent of the *requested* number beyond what the
  file actually contains — `-B 18446744073709551615` on a small file is
  instant, because nothing is pre-allocated per requested line. Time is
  O(file + printed output); context does not re-scan. The expensive
  cases are output-bound (dense matches, wide windows — almost every
  line printed), which is what `bench/step2_context.sh` measures: sparse
  `-A/-B/-C`, wide `-C10`, dense overlap, absent-needle full scan, each
  gated on an independently computed exact output-line count before
  timing. That gate is the right shape: a context bug that drops or
  duplicates lines changes the count and fails instead of looking fast.

## 7. Current implementation audit (`src/main.prr`, code-read, unverified)

What exists: `-A/-B/-C` short (attached/separate/combined) and long
(`--after-context` etc., `=` and separate) forms; before-context via a
ring of `(pos, llen, lineno)` entries flushed on match with a
`last_local` dedup guard; after-context via an `after_left` countdown
reset per match; `:`/`-` field separators in `print_prefix`; `--` group
separator in `print_line` inferred from `lineno > last_printed + 1` or a
`file_changed` flag, gated on `ctx_b + ctx_a > 0`; context correctly
suppressed under `-c`/`-l`; `-v` composes through the inverted
`selected` flag. Cases 35/36/37/57 and `rg_diff.sh` context rows cover
the centre. Gaps found by reading, in severity order:

1. **Precedence is order-dependent (wrong half the time).**
   `set_value_flag` lets `-C` write both `ctx_b` (offset 104) and
   `ctx_a` (offset 112) immediately. So `-C2 -A0` is right but
   `-A0 -C2` yields (2, 2) instead of rg's (2, 0), and `-A5 -C1`
   yields (1, 1) instead of (1, 5). Fix is the §1 three-slot model:
   store `before`/`after`/`both` plus a present-bit each (offsets are
   free after 288), resolve once after parsing. Small, self-contained,
   and `st2_argparse.prr` already models flag identity separately.
2. **`-o` + context prints no context at all.** The `print_only` branch
   never flushes the before-ring, and the after-context branch is
   gated on `flag 256 == 0`. rg prints full context lines around the
   occurrence lines (§5). `docs/PARITY.md` already records "Context
   with `-o` not combined" as subset — honest, but it is the largest
   user-visible context gap. It also needs separator handling:
   `print_only` bypasses `print_line`, so no `--` is ever emitted in
   `-o` mode, between groups or files.
3. **`-m` suppresses match lines inside the final after-window.**
   When `count` reaches `max_count`, a subsequent selected line hits
   `maxed == 1` and prints nothing — but rg prints it as a match line
   (§5: `2:MATCH2`). It also fails to decrement `after_left`, so the
   window silently extends by one line per suppressed match. Fix:
   once the count is reached, selected lines inside an open window
   print as matches and consume after-context like any line; they
   just do not reset the countdown or flush before-context.
4. **Separator inference is fragile.** `print_line` derives `--` from
   line-number gaps plus `file_changed`. Within one file that is
   equivalent to upstream's `context_break` event; across files it
   depends on `printed_any`/`file_changed` bookkeeping in
   `search_buf`, and it cannot serve `-o` (gap 2) or a future
   `--context-separator`/`--no-context-separator` without threading
   the separator string through. The upstream shape — an explicit
   "group break" decision at the point a window opens after a gap —
   is cleaner and is what `st2_context.prr`'s `st2cx_should_merge` /
   gap arithmetic already models in the selftest.
5. **Before-ring is a shifting array, O(B) per non-match line.** When
   full, every new line shifts all `ctx_b` entries (3 words each).
   `-B 1000` over a 200k-line file is ~200M entry copies before any
   matching cost; `bench/step2_context.sh` only exercises `-C3`/`-C10`,
   so this is invisible in current numbers. `st2_context.prr` models a
   true circular ring (`st2cx_next`/`st2cx_head_after_push`) — the
   selftest is ahead of the implementation. Making `search_buf` use
   head/count indexing is a contained change; add a `-B 100` sparse
   bench case so it stays measured.
6. **Ring allocation is proportional to requested `-B`, unchecked.**
   `ring = boraddo(ctx_b * 24 + 24)` with `parse_num` accepting up to
   100,000,000 ⇒ a `-B 100000000` invocation attempts a ~2.4 GB
   allocation for a possibly tiny file. rg accepts usize::MAX and
   allocates nothing proportional (§6). Cap the ring at
   `min(ctx_b, lines actually seen)` growth, or at file size; the
   whole file is already resident in `search_buf`, so entries could
   even be recomputed from offsets. Also `parse_num` rejects `+1` and
   `-A=1` forms rg accepts, and rejects values > 100M that rg accepts
   (exit 2 either way for overflow, but the boundary differs).
7. **CRLF bytes diverge.** `search_buf` strips a trailing `\r` from
   `llen` before both matching and printing, so context (and match)
   lines print without the `\r` rg preserves (§6). This may be a
   deliberate Step 1 choice (case 28 covers CRLF), but it is a
   byte-level divergence from rg in exactly the output context tests
   compare with `cmp`; whichever way it is ruled, context output must
   follow the same rule as match output, and the ruling belongs in
   `docs/PARITY.md`.
8. **Missing separator options.** No `--context-separator`,
   `--no-context-separator`, `--field-match-separator`,
   `--field-context-separator`, `--passthru`, `--heading`. All are
   "should/later" tier in `parity-context.md` §7; none blocks core
   context parity. When they land: empty-string separator ≠ disabled
   (§4), escapes are interpreted, last-of-pair wins, and passthru
   precedence is last-wins against limited flags (§1 correction).

None of gaps 1–7 is covered by an existing case: 35/36/37/57 test
single-flag context, overlap merge, touching groups, stdin, BOF/EOF
clipping for `-A`/`-B`; `rg_diff.sh` has five context rows
(after/before/both/overlap/no-number), all single-flag. Precedence,
multi-file separators, `-o`/`-m` composition and value-syntax edges
are untested.

## 8. Recommended Step 2 spec (context slice)

In dependency order; each item independently testable:

1. **Three-slot precedence** (§1): `before`/`after`/`both` + present
   bits, resolved after parsing; `-A0 -C2` ≡ `-C2 -A0` ≡ (2, 0).
   Amend `parity-context.md` §1 passthru sentence per §1 above.
2. **`-m` window rule** (§5): matches inside the final open window
   print as matches, consume after-context, do not extend it.
3. **`-o` context** (§5): flush before-ring once, print after-context
   in full, emit `--` between groups/files; context not repeated per
   occurrence. Update `docs/PARITY.md` context row when done.
4. **Circular before-ring** (§7 gap 5) + allocation cap (gap 6);
   accept `+NUM` and `-A=NUM` value forms; keep exit 2 on garbage.
5. **Rule on CRLF printing** (gap 7) and record it in `PARITY.md`;
   apply uniformly to match and context lines.
6. Separator options (`--context-separator` incl. empty-string blank
   line, `--no-context-separator`, field separators) as the "should"
   tier; `--passthru`/`--heading`/tty defaults stay later.

Explicitly not Step 2 context work: `--json` context events, `-U`
multiline windows, `--max-columns` omission, colour/heading tty
defaults, filename-suppression parity. Their measured behaviour is
recorded in §4–§5 so later work does not contradict it silently.

## 9. Test matrix to add (byte-exact stdout + exit code)

Beyond existing cases 35/36/37/57 and the five `rg_diff.sh` rows.
Multi-file rows need the existing path-prefix rule (§4), not rg's
suppression; differential rows against rg need `-j1` or single file.

| Case | Expect |
|---|---|
| `-A0 -C2` and `-C2 -A0` | identical; before=2, after=0, `--` between groups |
| `-A5 -C1` and `-C1 -A5` | identical; before=1, after=5 |
| `-A1 -A2`, `-C1 -C2` | last repeat wins |
| `-C0` two files | matches only, no `--` between files |
| `-C1` two files, one group each | `--` between files; no-match file between them adds nothing |
| `-C100` small file | whole file once, no separator, exit 0 |
| `-m1 -A2`, second match inside window | both match lines (`:`), after line (`-`), window not extended |
| `-m1 -B1` | before-context of the one allowed match only |
| `-o -C1`, two occurrences on the match line | context once, occurrence lines repeated, `--` between groups |
| `-v -C1` | inverted selection, pattern lines as `-` context |
| `-c -C2`, `-l -C2` | counts/paths only, no context, no separator |
| `-A+1`, `-A=1`, `-nA1`, `--after-context=1` | all ≡ `-A1` |
| `-A foo`, `-A -1`, `-A1x`, `-A 99999999999999999999` | empty stdout, exit 2 |
| `-B 100000000` tiny file | correct output, no giant allocation (time/memory sanity) |
| CRLF file `-C1` | per §8 item 5 ruling, byte-exact |
| no-trailing-newline match/context | newline added, exit 0 |
| stdin `-C1 -n` | `line-text` context, `line:text` match, no path |
| no match `-C3` | empty stdout, exit 1 |
