# Candidate problems R26+ — Step 5 wired tree (seat 99)

Status of everything in this file: **candidate, unverified**. None of
these is a proven Pirbaba bug yet. Each entry is a risk or std gap
observed while wiring the Step 5 modules against released Pirbaba
v0.11.0, written up *before* any CI run on the wired tree, with a
repro **sketch** — the smallest program or probe that would confirm
or refute it. Sketches are not run locally (this repo's proof is CI
on the released compiler); API spellings taken from the wired
modules are exact, spellings marked `(sketch)` are the obvious
guess and may themselves be the finding.

Promotion rule (per `docs/PROBLEMS_PROTOCOL.md`): a candidate becomes
a real R-number in `docs/PIRBABA_PROBLEMS.md` only when its repro
sketch, run in CI against released Pirbaba, shows the stated actual
behaviour. R26–R28 already have short candidate entries at the end
of `PIRBABA_PROBLEMS.md`; this file expands those three with repro
sketches and adds R29–R36 from the wired docs
(`docs/wired/workaround-removal.md`, `pcre2.md`, `unicode.md`,
`streaming.md`, `speed.md`) and module headers. IDs are provisional
until promotion; if triage merges or drops one, the ID is retired,
never reused.

| ID | Candidate | Category | Severity if real | Agents |
|---|---|---|---|---|
| R26 | Reserved-word expansion breaks existing identifiers again | compiler-bug / ux | major | 10 |
| R27 | Expanded-source limit returns at Step 5 scale | compiler-bug | blocker | 50 |
| R28 | `dl_dak*` arity ceiling (max 3) blocks real PCRE2 | std-gap | major | 20–30 |
| R29 | `fail_tottho` has no atime/ctime (words always 0) | std-gap | minor | 10 |
| R30 | No `&nijlekha` → `&lekha` coercion / raw-address `&lekha` | std-gap / ux | minor | 10 |
| R31 | `prokriya_*` has no `nijlekha` program-name variant | std-gap | minor | 10 (with R30) |
| R32 | No `dlerror` text surfaced by std `dl` | std-gap | minor | 10 (with R28) |
| R33 | std `unicode`: `\p{N}` is Nd-only, no full folding, 4 classes | std-gap | minor–major | 30 |
| R34 | Mutable statics have no atomic/thread-safe story (R16) | big-feature / docs | major | 20 |
| R35 | `dir_prokar` collapses symlink/fifo/socket/device/unknown | std-gap | minor | 10 |
| R36 | No fd-based streaming reader entry in std `fs` | std-gap | minor | 10 |

---

## R26 (candidate) — Reserved-word expansion breaks existing identifiers

- Context: R23. Pirbaba 0.11.0 reserved `talika`, `gun`, `prokar`,
  `bahir`, `shorashori`, `choloman`, `arg`, `opekkha`, `macro`,
  `bhul`, `argc`, `lekha`, `kaj` as identifiers; 24 modules here
  broke, including 10 previously green, with cryptic/unlocated
  errors (R10/R24 class) and no migration note or rename tool.
  Step 5 adds 39 new modules written against the current set.
- Expected: reserved additions are announced with a migration path,
  or keywords are context-sensitive so existing names keep working;
  at minimum the error names the reserved word and its location.
- Actual (risk): the next std/language expansion repeats R23 across
  255 `src/*.prr` files, and diagnosis is a per-module bisect.

Repro sketch — a probe file per plausible future keyword, compiled
in CI on each Pirbaba bump; the candidate is confirmed the first
time a previously-green probe (or module) fails:

```pirbaba
// probe: one file per candidate word, e.g. `prokriya`, `dl`,
// `iunikod`, `sthayi`, `bodlano` used as ordinary identifiers
byabohar std;
kaj probe(prokriya: songkhya) -> songkhya { ferot prokriya + 1; }
kaj prodhan() -> songkhya { ferot probe(41) - 42; }
```

- Confirm/refute: CI compile of the probe set on the next released
  Pirbaba; green on all = refuted for that release only.
- Workaround (planned): module-prefixed/suffixed identifiers in new
  code (`*_buf`, `*_gona`); rename on CI failure.
- Agents: 3 triage, then 10 if a break is confirmed.

## R27 (candidate) — Expanded-source limit returns at Step 5 scale

- Context: R22. In v0.10.1, `main` including 81 Step 3 modules
  (~52k expanded lines) failed with unlocated
  `error at 32984:35 EN: syntax error`; every module compiled
  standalone. Workaround was per-module selftest binaries. The
  wired tree is larger: `src/main.prr` alone is 4,620 lines, 255
  src files (216 tracked + 39 new), and Step 5 intends to swap the
  wired modules *into*
  the shipped binary (`docs/wired/workaround-removal.md`).
- Expected: the limit is raised/removed, or the error states the
  limit and the module that crossed it.
- Actual (risk): the wired main fails the same unlocated way and
  prefix-bisecting 39 new modules in CI is the only diagnosis.

Repro sketch — generated, not hand-written: a CI step that builds
a scratch main including every wired module's selftest entry, in
prefixes of 8/16/24/32/all, and records the first failing prefix:

```pirbaba
// generated scratch main (sketch): splice list grows per prefix
byabohar std;
// ... wired modules spliced here by the generator ...
kaj prodhan() -> songkhya {
    ferot memchr_selftest() + swar_selftest() /* + ... */ - N;
}
```

- Confirm/refute: first CI run of the full-include build on
  released 0.11.0. All prefixes green = refuted; a syntax error at
  a prefix boundary with all modules green standalone = confirmed.
- Workaround (planned): keep `scripts/run_wired_selftests.py`
  per-module binaries; if the wired main fails, split selftests
  out of the shipped binary first, then bisect.
- Agents: 3 triage, then 50 (with R22) if confirmed — blocker class.

## R28 (candidate) — `dl_dak*` arity ceiling blocks real PCRE2 calls

- Context: R17, `docs/wired/pcre2.md`. `src/pcre2_dl.prr` really
  dlopens libpcre2-8 via std `dl` (`dl_kholo`/`dl_chinno`/
  `dl_bondho`), resolves 14 symbols (12 required), and calls small
  ones via `dl_dak2`/`dl_dak3`. But `pcre2_compile_8` takes 6
  arguments and `pcre2_match_8` takes 7; std `dl` stops at 3, so
  no pattern has ever been compiled or matched. Also unverified:
  `byabohar dl` forces a dynamic PIE build via cc with
  `--link -lc`; the default static build has no dlopen. The module
  is already imported into main (selftest-only) with no `--link`
  on the CI build line, so whether 0.11 auto-links or that build
  fails — and what the shipped binary's linkage is — is unverified
  until CI runs (see `docs/wired/pcre2.md`).
- Expected: std `dl` call variants up to at least 8 args (1:1:1),
  or a documented `extern` linking path for released binaries.
- Actual (risk): dlopen support is probe-only for any C library
  whose core entry points take >3 args — most of them. `-P`
  lookaround/backreferences keep exiting 2 "PCRE2 unavailable".

Repro sketch:

```pirbaba
byabohar dl;
kaj prodhan() -> songkhya {
    // (sketch) the call PCRE2 actually needs; if dl_dak6 does
    // not exist, the compile error IS the finding — record it
    // verbatim, with its location quality (R9/R10 class?).
    onirapod {
        dhoro h: songkhya = dl_kholo(/* libpcre2-8 soname */);
        dhoro f: songkhya = dl_chinno(h, /* "pcre2_compile_8" */);
        ferot dl_dak6(f, 0, 0, 0, 0, 0, 0);
    }
}
```

- Confirm/refute: CI compile on released 0.11.0. `dl_dak6` unknown
  = confirmed as stated; if it exists undocumented, this becomes
  a docs candidate instead.
- Workaround: probe-only module; exit-2 honesty under `-P`.
- Agents: 20–30 (with R17) if confirmed.

## R29 (candidate) — `fail_tottho` has no atime/ctime

- Context: R5 row in `docs/wired/workaround-removal.md`;
  `src/fs_stat.prr` header: std `fail_tottho` words 4 (atime) and
  6 (ctime) are always 0, so `--sort accessed`/`--sort changed`
  (and `--sortr` forms) cannot be served from std; the old raw
  stat path could.
- Expected: `fail_tottho`/`fail_tottho_link` fill atime/ctime
  (seconds, matching the mtime word), 1:1:1.
- Actual (risk): silent zeros — a sort by atime would order every
  file equal and look like "no sort", not an error.

Repro sketch:

```pirbaba
byabohar fs;
kaj prodhan() -> songkhya {
    // stat a file with a known old mtime/atime (fixture created
    // by the CI step, e.g. touch -a -d @1000000000 fixture)
    // via fail_tottho, then print words 4/5/6.
    // Expected: 1000000000 <mtime> <ctime>; candidate actual:
    // 0 <mtime> 0.
    ferot 0; // (sketch body; exact struct access per fs_stat.prr)
}
```

- Confirm/refute: CI run against the fixture on released 0.11.0;
  non-zero atime/ctime matching `stat(1)` refutes it.
- Workaround: atime/ctime sort stays unserved and documented as
  such; never sort on the zero words.
- Agents: 10 (small std gap), batched with R35 if both confirm.

## R30 (candidate) — No `&nijlekha` → `&lekha` coercion, no raw-address `&lekha`

- Context: `src/fs_stat.prr` header — std path APIs take `&lekha`;
  there is no std way to build one from `&nijlekha`, so the module
  hand-builds the fat pointer (ptr, len word pair) inside
  `onirapod` (`fsstat_lekha_dhar`). Same shape in
  `docs/wired/speed.md`: std `memchr_lekha(&lekha, byte)` cannot
  be called on a raw address buffer, so the SWAR scan does the
  real work and the std path is only cross-checked.
- Expected: a safe coercion/borrow (`nijlekha` as `&lekha`, and a
  checked raw-slice constructor), 1:1:1 — or documentation that
  hand-built fat pointers are the intended, stable layout.
- Actual (risk): every std API taking `&lekha` forces unsafe
  layout-dependent code in callers; if the fat-pointer layout ever
  changes, callers break silently (miscompile class exposure).

Repro sketch:

```pirbaba
byabohar fs;
kaj prodhan() -> songkhya {
    dhoro p: nijlekha = /* "src/main.prr" (sketch literal) */;
    // (sketch) the natural call; if it type-errors and only the
    // onirapod fat-pointer construction compiles, confirmed.
    dhoro r: folafol<songkhya, songkhya> = poth_dir_ki(&p);
    ferot 0;
}
```

- Confirm/refute: CI compile; record the exact diagnostic.
- Workaround: `fsstat_lekha_dhar`-style helpers, one per module,
  each a layout bet.
- Agents: 10; 20 if triage finds the layout is undocumented *and*
  unstable across 0.10→0.11.

## R31 (candidate) — `prokriya_*` has no `nijlekha` program-name variant

- Context: R20 row in `docs/wired/workaround-removal.md`;
  `src/process_api.prr` — std `process` (`prokriya_*`) serves
  `--pre`/`-z`, but with no `nijlekha` variant for the program
  name, dispatch stays a literal match on known program names;
  an arbitrary `--pre <prog>` from the user cannot be passed
  through as an owned string.
- Expected: `prokriya_*` variants taking `nijlekha` prog/args,
  mirroring the `nijlekha` variants other std modules grew
  (cf. `regeks_toiri_nijlekha`, R2 row).
- Actual (risk): `--pre` with a user-supplied program outside the
  known list is refused or needs the raw fork/exec path kept
  alive — the R20 workaround cannot fully die.

Repro sketch:

```pirbaba
byabohar process;
kaj prodhan() -> songkhya {
    dhoro prog: nijlekha = /* argv[1] copy (sketch) */;
    // (sketch) run prog with stdin /dev/null, capture stdout;
    // compile failure / no such variant = confirmed.
    ferot prokriya_chalao_nijlekha(&prog);
}
```

- Confirm/refute: CI compile on released 0.11.0; also grep the
  released std sources in CI for a `nijlekha` process variant
  before filing (absence in docs ≠ absence in std).
- Workaround: known-program literal dispatch, documented.
- Agents: 10, batched with R30 (same std-surface theme).

## R32 (candidate) — No `dlerror` text surfaced by std `dl`

- Context: `docs/wired/pcre2.md` "No error detail": when
  `dl_kholo` fails, the caller learns only "unavailable"
  (state 2). A user whose `-P` exits 2 cannot be told whether
  libpcre2-8 is absent, the wrong architecture, or missing a
  dependency of its own.
- Expected: `dl_bhul()` (sketch name) returning the last loader
  error as `nijlekha`, 1:1:1, cleared on success.
- Actual (risk): undiagnosable "PCRE2 unavailable" in the field;
  support burden lands on this repo, not the loader.

Repro sketch:

```pirbaba
byabohar dl;
kaj prodhan() -> songkhya {
    onirapod {
        dhoro h: songkhya = dl_kholo(/* "libnope-xyz.so.0" */);
        // h == 0 here; now ask std WHY. If no such call exists,
        // confirmed. (sketch) dhoro e: nijlekha = dl_bhul();
        ferot h;
    }
}
```

- Confirm/refute: CI compile + run; the error text should name
  the missing file.
- Workaround: message lists the sonames tried; no root cause.
- Agents: 10, batched with R28 (same module, same wave).

## R33 (candidate) — std `unicode` class/folding coverage

- Context: R19 row; `docs/wired/unicode.md` limits, all traced to
  what std `unicode` (15.0.0) exposes: `\p{N}` is decimal digits
  (`Nd`) only — Roman numeral U+2167 (8551), superscript two
  (178), vulgar fraction ½ (189), Bengali currency numerator
  (2548) do not match; word characters exclude connector
  punctuation (8255) and ZWJ/ZWNJ (8205/8204) that upstream `\w`
  includes; only four classes parse (no other general categories,
  scripts, or `gc=`/long names); no full case folding (`ß` 223
  does not become `ss`, `İ` 304 unchanged, ligatures unexpanded).
- Expected: general-category query for any code point
  (`iunikod_shreni(cp) -> category id`, sketch name) so callers
  can build `\p{...}` honestly, plus full-folding mapping; 1:1:1.
- Actual (risk): `-P`-less Unicode patterns silently diverge from
  `rg` on exactly the inputs Unicode mode is chosen for; each
  divergence must be documented per class forever.

Repro sketch:

```pirbaba
byabohar unicode;
kaj prodhan() -> songkhya {
    // print iunikod_onko_ki for 8551, 178, 189, 2548 and
    // iunikod_shobdo_ki for 8255, 8205; expected (full \p{N}/\w):
    // 1 1 1 1 / 1 1. Candidate actual per unicode.md: 0 0 0 0 / 0 0.
    ferot iunikod_onko_ki(8551);
}
```

- Confirm/refute: CI run printing the six values on released
  0.11.0; also probe for a category API before filing.
- Workaround: documented subset in `docs/wired/unicode.md`;
  unsupported `\p{...}` spellings are pattern errors, never
  guessed.
- Agents: 30 (bounded std subsystem) if confirmed; the category
  query alone is a 10-agent slice that unblocks the rest.

## R34 (candidate) — Mutable statics: no atomic or thread-sharing story

- Context: R6/R16 rows. 0.11 mutable statics
  (`sthayi bodlano NAM: songkhya|bul = sthir-man;`, max 64/program,
  const init, `onirapod`-only access) are proven single-threaded
  in `src/mutable_state.prr`, but they are `static mut`-class:
  no atomic claim, no scoped-thread sharing API. Parallel search
  therefore keeps per-worker state clones + sorted merge, and the
  PCRE2 probe cache (`src/pcre2_dl.prr`) is documented
  not-thread-safe, probe-once-before-parallelism by convention.
- Expected: atomic word operations on statics (fetch-add/CAS,
  1:1:1) or documented scoped threads with explicit sharing —
  and a stated memory model, even if it is "data race = UB".
- Actual (risk): the first shared counter/flag across workers is
  a silent data race; nothing in the type or docs stops it.

Repro sketch:

```pirbaba
byabohar std;
sthayi bodlano GONA: songkhya = 0;
kaj kormi() -> songkhya {
    // (sketch) 1_000_000 increments from each of 4 threads;
    // expected total 4_000_000. Lost updates, or no way to
    // spawn/share at all, each confirm a half of this entry.
    onirapod { GONA = GONA + 1; }
    ferot 0;
}
kaj prodhan() -> songkhya { ferot 0; }
```

- Confirm/refute: CI run, repeated 20×, totals printed; also a
  docs check — if the memory model is documented and atomics
  exist under other names, this downgrades to docs.
- Workaround: per-worker clones, deterministic sorted merge,
  probe-once convention. Deterministic output is a requirement,
  not a workaround, and stays regardless.
- Agents: 20 (docs + scoped-thread/atomic guidance) after triage.

## R35 (candidate) — `dir_prokar` collapses entry types

- Context: R12 row. std `fs` `dir_prokar` distinguishes regular /
  directory, but collapses symlink, fifo, socket, device and
  unknown into one class (3). `--follow` needs symlink-ness from
  the dirent itself; today that means an extra `fail_tottho_link`
  per entry or keeping the raw `d_type` parse.
- Expected: `dir_prokar` returns the full kind set `fail_tottho`
  already uses (1 regular, 2 directory, 3 symlink, 4 fifo,
  5 char, 6 block, 7 socket, 0 unknown — `src/fs_stat.prr`
  header), with unknown preserved when the filesystem reports
  `DT_UNKNOWN`.
- Actual (risk): either a stat per entry (speed, on the hot walk
  path) or symlink handling that cannot tell a fifo from a link.

Repro sketch:

```pirbaba
byabohar fs;
kaj prodhan() -> songkhya {
    // fixture dir (CI step): one regular file, one symlink,
    // one fifo (mkfifo). Walk with dir_kholo/dir_poroborti and
    // print dir_prokar per entry. Expected: three distinct
    // kinds. Candidate actual: symlink and fifo both 3.
    ferot 0; // (sketch body per src/fs_walk.prr)
}
```

- Confirm/refute: CI run on the fixture; distinct kinds refute.
- Workaround: `fail_tottho_link` fallback for class-3 entries.
- Agents: 10, batched with R29 (same std `fs` surface).

## R36 (candidate) — No fd-based streaming reader in std `fs`

- Context: `docs/wired/streaming.md` item 6. The Step 5 streaming
  reader (`src/stream_reader.prr`) is path-based
  (`stream_fail_kholo` opens a path); stdin search and `--pre`/
  `-z` child pipes hold raw fds, so they stay on whole-buffer
  `read_all`. The gap is partly ours (a `stream_fd_ana` in this
  repo is option (a) there), but it exists because std `fs`
  offers no chunked reader over an already-open fd to build on —
  R3's chunked reader is path-shaped.
- Expected: std chunked reader constructible from an fd
  (0/pipe included), with EINTR/EOF/errno contract stated, 1:1:1.
- Actual (risk): every Pirbaba CLI streaming stdin or a child
  pipe hand-rolls `systemcall(0, fd, …)` loops — the raw-syscall
  pattern R1–R20 removal is trying to retire.

Repro sketch:

```pirbaba
byabohar fs;
kaj prodhan() -> songkhya {
    // (sketch) open the std chunked reader on fd 0 and read one
    // chunk; if the only constructor takes a path, confirmed.
    // CI step: printf 'hello\n' | ./probe  -> prints 6.
    ferot 0;
}
```

- Confirm/refute: CI compile/run with piped stdin on released
  0.11.0; grep released std for an fd constructor first.
- Workaround: stdin/`--pre`/`--search-zip` stay whole-buffer,
  and docs must not claim streaming for them.
- Agents: 10 (small std gap) if confirmed; if triage rules it
  this repo's job, close as WONTFIX here and build `stream_fd_ana`.

---

## Promotion checklist (per candidate)

- [ ] Repro sketch turned into a self-contained `.prr` + CI step
      on released Pirbaba, version pinned
- [ ] Actual output pasted verbatim; expected vs actual in numbers
- [ ] Category/severity confirmed by 3-agent triage
- [ ] Entry copied to `docs/PIRBABA_PROBLEMS.md` (R26–R28: sketch
      merged into the existing candidate entry), status OPEN
- [ ] `// WORKAROUND R<n>` marker at the workaround site in `src/`
- [ ] Creator-chat message sent with the agent count above
