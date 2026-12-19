# Step 2 parity spec — `-S`/`--smart-case` and `-m`/`--max-count`

> **Status: spec, not a parity claim.** Written is not working. Nothing here
> is verified until the implementation lands and CI is green on the exact
> commit (CI is the judge; no local build is proof). This document pins the
> semantics Step 2 must implement, names where the Step 2 subset deliberately
> diverges from upstream ripgrep, and gives the test matrix that proves it.
>
> Upstream reference: ripgrep's own flag definitions
> (`crates/core/flags/defs.rs`, `SmartCase` / `MaxCount`) in the local
> reference clone `~/workspace/ripgrep-ref`, cross-checked by probing the
> installed `rg 14.1.0` binary on 2026-12-20. Where a behaviour below is
> marked *(probed)* it was observed from that binary, not just read.

Current state (Step 1, `src/main.prr`): neither flag exists. `-S` and `-m`
fall into the unknown-short-flag path and exit `2`. Case handling is a
single additive flag bit (`flags = flags + 2` for `-i`/`--ignore-case`),
consumed as `flag_ache(g, 2)` by `line_match` for both the `-F` literal
path (`lit_search`) and the regex path (`rx_search`). `src/case.prr` is
ASCII-only (`case_fold`, `case_is_upper`); bytes ≥ 128 are never uppercase.
Existing Step 2 test cases already pin the core behaviour:
`tests/cases/46_smart_case.sh` and `tests/cases/47_max_count.sh`. This spec
is the contract those cases — and the additions in §5 — must satisfy.

---

## 1. `-S` / `--smart-case`

### 1.1 Upstream semantics

Search case-insensitively if the pattern is "all lowercase", otherwise
case-sensitively. Upstream's exact definition of all-lowercase:

1. The pattern contains **at least one literal character**.
   `a\w` has a literal (`a`); `\w` alone does not.
2. **None** of the pattern's literals is uppercase **according to Unicode**.
   `foo\pL` has no uppercase literal; `Foo\pL` does.

Consequences, all *(probed)* against `rg 14.1.0` on
`hello / Hello / HELLO / foo / FOO`:

| Pattern | Mode | Matches | Why |
|---|---|---|---|
| `hello` | insensitive | `hello`, `Hello`, `HELLO` | lowercase literals only |
| `Hello` | sensitive | `Hello` | one uppercase literal poisons the whole pattern |
| `hello\|FOO` | sensitive | `hello`, `FOO` | decision is per-pattern, not per-alternative |
| `[a-z]+` | insensitive | incl. `HELLO`, `FOO` | class literals are literals; folding expands the class |
| `[A-Z]+` | sensitive | `Hello`, `HELLO`, `FOO` | uppercase class literals |
| `[h]ello` | insensitive | `hello`, `Hello`, `HELLO` | single-char class counts as literal |
| `\x68ello` (`h`) | insensitive | all three | escaped literal is decoded before the check |
| `\x48ello` (`H`) | sensitive | `Hello` only | decoded literal is uppercase |
| `\w+`, `\pL+`, `\S+`, `[^a]+`, `[^A]+` | sensitive | (moot) | no positive literal to fold; decision is unobservable for these |
| `123` | insensitive | `123` | literals exist, none uppercase; unobservable for digits |
| `` (empty) | sensitive | every line | no literal; unobservable |
| `(?i)Hello` | inline flag wins | all three | `(?i)` overrides the smart decision for its group |

The decision is made **once, from the pattern alone**, before searching.
It does not adapt per file or per line.

### 1.2 Precedence: last case flag wins

`-s`/`--case-sensitive`, `-i`/`--ignore-case`, and `-S`/`--smart-case` are
three values of one mode, not independent booleans. Each occurrence
**overrides** the previous (upstream `CaseMode`, confirmed by its unit
tests and *(probed)*):

| Args | Effective mode |
|---|---|
| `-i -S` + `Hello` | smart → sensitive (`Hello` only) |
| `-S -i` + `Hello` | insensitive (all three) |
| `-s -S` + `hello` | smart → insensitive |
| `-S -s` + `hello` | sensitive (`hello` only) |

There is no `--no-smart-case` negation upstream; the way to undo `-S` is a
later `-i` or `-s`. Step 1 has no `-s` at all; Step 2 adding `-S` without
`-s` leaves `-S -i` / `-i -S` as the only override pairs that must work,
but `-s` is the natural third value and should land in the same change if
the mode is being made tri-state anyway (see §3.1). If `-s` is deferred,
say so in `docs/PARITY.md` rather than silently accepting-and-ignoring it:
an unknown flag must keep exiting `2`.

### 1.3 Step 2 subset: ASCII decision, honestly labelled

Full upstream parity needs Unicode literal extraction from the parsed
regex (decoded escapes, class contents, `\p{...}` exclusion, inline-flag
scoping). Step 1's engine is a hand-written subset with ASCII folding
only, so Step 2's decision is defined over **raw pattern bytes**:

```
smart_insensitive(pattern):
    has_lower = any byte in 'a'..'z'
    has_upper = any byte in 'A'..'Z'
    return has_lower and not has_upper
```

Applied once after `parse_args`, when the effective mode is smart: set or
clear the ignore-case bit that `line_match` already consumes. No engine
change is needed — both `lit_search` and `rx_search` already take the
icase flag, so `-S` composes with `-F` for free (upstream agrees:
`-S -F hello` is insensitive, `-S -F Hello` sensitive *(probed)*).

This byte scan agrees with upstream on the common cases (`hello`,
`Hello`, `hello|FOO`, `[a-z]+`, `[A-Z]+`, `[h]ello`, `123`, empty) and
**diverges** in named ways. Each divergence is a known subset limit, to
be recorded in `docs/PARITY.md`, not a bug to discover later:

| Pattern | Upstream | Byte scan | Effect |
|---|---|---|---|
| `\x48ello` | sensitive | insensitive (no `A-Z` byte) | over-matches `hello`/`HELLO` |
| `\W`, `\S`, `\D`, `\B` | sensitive (no literal) | sensitive (uppercase byte) | same answer, wrong reason; harmless |
| `foo\W` | insensitive | sensitive (`W` byte) | under-matches `FOO…` lines |
| `(?i)Hello` | insensitive via inline flag | sensitive; `(?i)` itself is outside the Step 1 regex subset | already a regex-subset gap, not new |
| `héllo` / `HÉLLO` (non-ASCII) | Unicode-aware | bytes ≥ 128 ignored; `H` still triggers sensitive, `É` alone would not | ASCII-only folding already documented for `-i` |
| `[^A]+` | sensitive (no positive literal) | sensitive | same answer |
| `a{2,3}` etc. | insensitive | insensitive | agrees |

If a later step teaches `rx_engine` to report its literals, the decision
should move onto the parsed program and this table should shrink. Until
then, do not claim more than "ASCII smart-case".

### 1.4 What `-S` does not change

Output format, path prefixes, `-n`, `-c`, `-l`, recursion defaults, and
exit codes are untouched: `-S` only flips the same icase bit `-i` sets.
Exit `0` iff at least one line matched under the decided mode, `1` if
none, `2` on error — exactly as Step 1.

---

## 2. `-m NUM` / `--max-count NUM`

### 2.1 Upstream semantics

Limit the number of **matching lines per file searched** to `NUM`.

- **Per file, never global.** `-m 1 needle a.txt b.txt` prints the first
  matching line of `a.txt` *and* the first of `b.txt` *(probed)*. Stdin is
  one "file" for this purpose: `-m 1` on piped input prints one line.
- **Lines, not occurrences.** A line with three matches counts once
  toward the cap and is printed once (in default mode). Multiple matches
  in one line are counted once even in multiline mode upstream; Step 2
  has no multiline mode, so the rule is simply per-line.
- **`0` is legal.** `-m 0` searches nothing: no output, exit `1`
  *(probed)* — including with `-c` and `-l`, which print nothing at all
  (no `path:0`, no filename). This is the one case where `-c`'s usual
  "print a count for every explicit file" does not apply upstream.
- **Early stop is allowed and expected.** Once a file reaches the cap,
  upstream may stop searching that file. Observable behaviour must be
  identical whether or not the implementation actually stops early —
  except that errors in the unread tail of a capped file (there are none
  in Step 1's read-whole-file model) must not surface.
- **Context can exceed the cap** upstream: with `-A`/`-C`, contextual
  lines that themselves match can print more matching lines than `NUM`
  *(probed: `-m 1 -A 1` printed the match plus the following matching
  line as context)*. Context flags are not in Step 1; whichever step
  adds them inherits this rule — the cap counts *match events that start
  a context block*, not printed lines. Recorded here so that step does
  not "fix" it into a printed-line cap.

### 2.2 Interaction with output modes

| Mode | Effect of `-m NUM` (NUM ≥ 1) |
|---|---|
| default / `-n` | First `NUM` matching lines per file, in file order, with the usual prefixes. |
| `-c` / `--count` | Printed count is capped: `-m 1 -c` on a 3-match file prints `1` *(probed)*. The cap is on the count, not just on display. |
| `--count-matches` | Counts **occurrences within the capped lines**: `-m 1` where the first matching line contains `needle` twice prints `2` *(probed)*. (Flag itself is `missing` in Step 1; rule recorded for its step.) |
| `-o` / `--only-matching` | All occurrences **in the capped lines** print: `-m 2 -o` over `needle needle` + `needle` prints 3 lines *(probed)*. (Same status as above.) |
| `-l` / `--files-with-matches` | No observable change for NUM ≥ 1 (a file with ≥ 1 match is listed once either way); may stop at the first match. With `-m 0`, nothing is listed, exit `1`. |
| `-v` / `--invert-match` | Cap applies to the inverted stream: `-m 1 -v needle` prints the first non-matching line *(probed)*. The cap counts *selected* lines, whatever the selection rule is. (`-v` is `missing` in Step 1; same recording reason.) |
| `-S` / `-i` / `-F` | Orthogonal: case/literal decisions happen per line first, the cap counts the lines that matched. `-S -m 1 hello` prints the first case-insensitive match only *(probed)*. |

Exit codes: `0` iff at least one matching line was found within the cap
(so `-m 0` is always `1`, never an error), `1` if none, `2` on error.
A file error still forces `2` even if another file matched within its
cap, per Step 1's precedence rule.

### 2.3 Argument forms and validation

Upstream accepts, and Step 2 must accept:

| Form | Notes |
|---|---|
| `-m 2` | separate value |
| `-m2` | attached value |
| `--max-count 2` | separate value |
| `--max-count=2` | attached with `=` |
| `-nm2` | combined short flags; `m` consumes the rest of the arg as its value *(probed)* |
| `-m 1 -m 2` | repeated: **last wins** (`2`) *(probed)*, same as case-mode precedence |
| `-m +1` | leading `+` accepted upstream *(probed)*; Step 2 may accept or reject, but must choose and test it — silently parsing `+1` as `0` is the failure to avoid |

Upstream rejects with exit `2` and a stderr message, and Step 2 must too
(message wording need not match upstream; Step 1's usage-error style is
fine, but the exit code and no-stdout rule are parity):

| Form | Upstream error *(probed)* |
|---|---|
| `-m` (missing value) | `rg: missing value for flag -m: …` |
| `-m abc`, `-m 1.5`, `-m -1` | `value is not a valid number: invalid digit found in string` |
| `--max-count=` | `value is not a valid number: cannot parse integer from empty string` |
| `-m2n` | value is `2n` → invalid digit (the rest of the arg is the value, `n` is not a flag) |
| `-m 999999999999999999999999` | `number too large to fit in target type` (upstream parses `u64`) |

Notes for the parser:

- `-m -1`: the `-1` is consumed as `-m`'s value and then rejected as a
  number; it is **not** treated as a flag or as the pattern. A parser
  that refuses values starting with `-` would misparse this into a
  different error (or worse, a search). Either way it must exit `2`
  without searching.
- Overflow: Pirbaba `songkhya` is i64. A value above i64 max must be a
  usage error (`2`), never a wrapped negative cap. A value between i64
  max and u64 max is legal upstream and an error here — an acceptable,
  documented subset limit, provided it errors rather than wraps.
- The value is decimal only: no hex, no suffixes (`2k`), no whitespace
  trimming beyond what argv already did. `007` is just `7`.
- `-m` before `--`: `-m 2 -- -needle file` caps the search for the
  literal pattern `-needle`; the `--` handling from Step 1 is unchanged.
  After the pattern, `-m` is a path, as with every flag in Step 1.

---

## 3. Implementation notes (Step 2, `src/main.prr`)

These are constraints from the existing code, not a design imposed from
outside. Flag bits in use: `1` = `-n`, `2` = `-i`, `4` = `-F`, `8` = `-c`,
`16` = `-l`. State buffer `G` offsets in use: `0` flags, `8` pat_ptr,
`16` pat_len, `24` prog, `32` matched, `40` error, `48` path_count,
`56` paths_buf, `64` paths_cap, `72` file_buf, `80` file_cap,
`88` pat_idx. `mul_asol` zeroes offsets `0..88` step 8 — new slots must
extend that loop or they start as garbage.

### 3.1 Case mode must become tri-state, and additive bits must go

Step 1 does `flags = flags + 2` per `-i` occurrence. That is already a
latent bug: `-ii` adds `4`, silently turning on `-F`. Smart-case makes
it untenable, because precedence is last-wins, not accumulation. Step 2
should:

- Store case mode in its own `G` slot (e.g. offset `96`): `0` sensitive
  (default), `1` insensitive, `2` smart. `-i`/`--ignore-case` sets `1`,
  `-S`/`--smart-case` sets `2`, `-s`/`--case-sensitive` (if added) sets
  `0`. Each occurrence overwrites; combined forms (`-Si`, `-iS`) apply
  left-to-right within the arg, so the last letter wins, matching
  upstream's per-occurrence override.
- Resolve smart **once**, after the pattern is known and before
  `rx_compile`/`run_search`: if mode is `2`, apply the §1.3 byte scan to
  `pat_ptr`/`pat_len` and set mode to `1` or `0`. `line_match` then
  reads "mode == 1" instead of `flag_ache(g, 2)`. Resolving before
  compile also leaves the door open to a future engine that folds at
  compile time.
- Replace every `flags = flags + BIT` with an idempotent set
  (`jodi flag_ache(...) == 0 { flags = flags + BIT }` or equivalent), so
  `-nn`, `-FF`, `-cc` stay harmless as `docs/CLI.md` promises
  ("Repeating a flag is harmless"). `-ii` must be tested explicitly —
  it is the regression this refactor exists to kill.

### 3.2 Max-count state and the search loop

- Store the cap in its own `G` slot (e.g. offset `104`), default `-1`
  meaning "no cap" (distinct from `0`, which is a real cap that matches
  nothing). Parsing writes it on each `-m` occurrence; last wins falls
  out naturally.
- `search_buf` already counts matching lines in `count` and is called
  once per file (and once for stdin) — that is exactly the per-file
  scope. The cap check belongs there: once `count` reaches the cap,
  stop scanning further lines of this buffer (early stop) or at minimum
  stop counting/printing. Because `-c` prints `count` after the loop,
  capping the loop caps the printed count for free (§2.2). `-l` prints
  from `count > 0`, so NUM ≥ 1 needs no change; `-m 0` must produce
  `count == 0` and must not set the global matched flag (`G` offset
  `32`), giving no output and exit `1` in every mode.
- Do **not** implement the cap in `run_search` or as a global counter:
  that is the global-cap bug `47_max_count.sh` is built to catch (its
  second file would vanish).
- Binary/hidden skipping happens before `search_buf` and is unaffected:
  a skipped file consumes no cap, and the cap never resurrects a skipped
  file. Explicit-file vs recursion prefix rules are unchanged.

### 3.3 Parsing `-m` in the existing arg loop

`parse_args` currently walks args, matching long flags by `arg_eq` and
short flags byte-by-byte. `-m` is the first flag that takes a value, so:

- Long forms: `--max-count` consumes the **next** arg as its value
  (missing next arg → usage error, return `-1`); `--max-count=NUM`
  needs a prefix match plus value extraction — `arg_eq` alone cannot do
  it, so a small `arg_has_prefix`/value-offset helper is needed. The
  same helper shape will serve future `--flag=value` options; keep it
  generic.
- Short form: inside the combined-flag byte loop, `m` (109) terminates
  flag scanning for that arg: if bytes remain after `m`, they are the
  value (`-m2`, `-nm2`, and `-m2n` → value `2n` → error); if `m` is the
  last byte, the next arg is the value (`-m 2`, `-nm 2`). Flags after
  `m` in the same arg are never parsed as flags.
- `-S` (83) and `-s` (115, if added) are ordinary switch bytes in the
  same loop, plus `--smart-case` / `--case-sensitive` long forms.
- Number parsing: digits only (optional leading `+` per §2.3 decision),
  at least one digit, overflow-checked accumulation against i64 max.
  Any failure → usage error exit `2`, no search. `src/st_atoi.prr`
  exists as a selftest probe; whether it is reusable as the real parser
  (error reporting, overflow) must be checked, not assumed.
- `--help` text must list `-S`/`--smart-case` and `-m`/`--max-count`
  (and `-s` if added) in the same change; help that omits a working
  flag is a parity bug of the opposite kind.

### 3.4 Docs to update in the same change

- `docs/CLI.md`: flag table rows for `-S`/`--smart-case`,
  `-m`/`--max-count` (value forms, per-file rule, `0` rule, last-wins),
  and remove both from "Not in Step 1" (retitle that section per step).
- `docs/PARITY.md`: `-i` row's "`--smart-case` is `missing`" becomes
  `subset` with the §1.3 divergence table summarised; `-m`/`--max-count`
  leaves the missing list and becomes `done` for the narrow case
  (per-file matching-line cap, all argument forms, `0`, validation),
  with the i64-vs-u64 overflow limit noted.

---

## 4. Non-goals for this slice

- Unicode case folding or Unicode literal extraction (§1.3 divergences
  stand until the engine reports literals).
- Inline regex flags `(?i)` / `(?-i)` — regex-subset work, not this.
- `--count-matches`, `-o`, `-v`, context flags: their `-m` interactions
  are recorded in §2.2 for whichever step adds them; this slice does not
  add the flags.
- `--max-count` negation (`--no-max-count` does not exist upstream) and
  config-file/environment defaults (`RIPGREP_CONFIG_PATH` remains
  `missing` per `docs/PARITY.md`).
- Performance claims. Early stop may make capped searches faster; that
  is measured by benchmarks against `rg`, never asserted from this spec.

---

## 5. Test matrix

Existing cases (already in tree, must pass unchanged):

| Case | Pins |
|---|---|
| `46_smart_case.sh` | `-S hello` matches `hello`/`Hello`/`HELLO`; `-S Hello` matches only `Hello`; exact stdout + exit `0` |
| `47_max_count.sh` | `-m 2` and `--max-count=1` cap **per file** across two files, argument order, exit `0` |

Additions required before either flag is called done (exact stdout +
exit code each, in the style of 46/47; `rg_diff.sh` differential checks
against real `rg` where the subset claims agreement):

**Smart-case**

1. `--smart-case hello` long form; `-Sn` / `-nS` combined with line numbers.
2. Precedence: `-i -S Hello` → `Hello` only; `-S -i Hello` → all three.
   (Plus `-s` pairs if `-s` lands; if it does not, `-s` exits `2`.)
3. `-ii hello` still regex (not `-F`): pattern `h.llo` with `-ii`
   matches `Hello` — the additive-bit regression.
4. `-S -F hello` insensitive, `-S -F Hello` sensitive.
5. No-lowercase patterns: `-S 123` matches `123`; `-S ''` matches every
   line; `-S '\w+'` matches word lines (decision unobservable, output
   must still be sane).
6. Class patterns: `-S '[a-z]+'` matches `HELLO`; `-S '[A-Z]+'` does not
   match `hello`.
7. Alternation poisoning: `-S 'hello|FOO'` matches `hello` and `FOO`,
   not `Hello`/`foo`.
8. Stdin: `printf 'Hello\n' | prg -S hello` matches; `-S Hello` on
   `hello` input exits `1` with no output.
9. Documented divergence, asserted as-is so it cannot drift silently:
   `-S 'foo\W'` does **not** match `FOO!` (byte-scan limit, §1.3). If
   literal extraction ever lands, this test flips deliberately with the
   spec.

**Max-count**

10. Forms: `-m2`, `--max-count 2`, `-nm2` (with line numbers),
    `-m 1 -m 2` last-wins.
11. `-m 0` in default, `-c`, and `-l` modes: no stdout, exit `1`.
12. `-m 1 -c` prints capped count `1` for a multi-match file; two files
    each print their own capped `path:1`.
13. `-m 1 -l` lists each matching file once; `-m 5` above the match
    count prints all matches (cap is a ceiling, not a quota).
14. Stdin cap: three matching lines in, `-m 2` prints two, exit `0`.
15. Directory recursion: cap applies per file inside a walked tree, not
    across the tree.
16. Validation, each exit `2` with empty stdout: `-m` (missing),
    `-m abc`, `-m -1`, `-m 1.5`, `--max-count=`, `-m2n`,
    `-m 999999999999999999999999` (overflow, no wrap).
17. `-m +1` behaves as decided in §2.3 (either `1` or exit `2`) — tested
    either way.
18. Composition: `-S -m 1 hello` over `Hello`/`HELLO` prints only the
    first; `-F -m 1` literal cap; `-m 2 -- -needle file` dash-pattern.
19. Error precedence: `-m 1 needle missing.txt real.txt` prints the
    capped match from `real.txt`, error on stderr, exit `2`.

---

## 6. Acceptance

This slice is done when, on one commit with CI green:

- `-S`/`--smart-case` and `-m`/`--max-count` behave per §1–§2 within the
  §1.3 ASCII subset, including precedence, `0`, and validation;
- cases 46/47 pass unchanged and §5 additions 1–19 are in tree and pass;
- `docs/CLI.md` and `docs/PARITY.md` are updated per §3.4, with the
  smart-case divergences and the i64 overflow limit stated, not hidden;
- no other flag's behaviour changed — in particular `-ii`/`-nn`/`-FF`
  repetition stays harmless, and unknown flags still exit `2`.

Until then: **unverified**, and `-S`/`-m` remain `missing` in the parity
matrix no matter what this spec says.
