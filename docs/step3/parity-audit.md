# Step 3 — Parity audit: `docs/PARITY.md` missing list vs Step 3 scope

> Slice 96/100. Audit only: this file changes no status. It maps every
> `missing` / `subset` claim in `docs/PARITY.md` (Step 2 state) against what
> Step 3 actually contains, and gives the coordinator a checklist for updating
> `PARITY.md` **after** CI is green on the exact Step 3 commit. Until then
> every row below keeps its current Step 2 status.

## 0. Method and the one finding that governs everything

Sources read: `docs/PARITY.md`, `docs/ROADMAP.md` (Step 3 = "Context +
replace"), `docs/step3/replace-json.md`, `README.md`, `docs/CLI.md`,
`src/main.prr` flag surface, the `src/st3_*.prr` module set, `scripts/rg_diff.sh`,
`.github/workflows/ci.yml`. No build, no test run — CI is the judge.

**Finding: Step 3 so far is models, not wired features.**

- There are 63 `src/st3_*.prr` modules. Their headers say what they are:
  standalone selftest *models* of a decision/parse/format rule (e.g.
  `st3_mmap_probe.prr`: "shudhu logic model, ashol syscall ekhane [nai]" —
  logic model only, no real syscall).
- `src/main.prr` exposes exactly these long flags and no Step 3 flag:
  `--after-context --before-context --context --count --files-with-matches
  --fixed-strings --follow --glob --help --hidden --ignore-case
  --invert-match --line-number --line-regexp --max-count --no-ignore
  --only-matching --selftest --smart-case --word-regexp`.
  No `-t`, `-r`, `--json`, `--color`, `--sort`, `--files`, `-e`, `-f`, …
- CI compile-checks each `src/*.prr` standalone (`scripts/check_modules.sh`
  globs `src/*.prr`), so a green module check proves the model compiles —
  it proves nothing about the shipped binary's behaviour.
- `scripts/rg_diff.sh` still describes itself as Step 1+2 and explicitly
  excludes context, `--json`, colour, `-g`, `-t`, `-w/-x/-o/-v/-m`, `{m,n}`
  from differential testing.

**Rule for the coordinator:** a `PARITY.md` row may flip only when all four
hold for that feature — (1) wired into `main.prr` CLI, (2) a `tests/cases/`
case, (3) an `rg_diff.sh` differential case (or a stated reason it cannot be
diffed, e.g. colour/tty, JSON stats), (4) CI green on the exact commit.
Module existence alone flips nothing. Written is not working; a model is
not even written-into-the-tool.

Scope note: Step 3 as built is far wider than `ROADMAP.md` Step 3
(context + replace + `-o/-m/--max-depth/--files/--count-matches`, colour,
heading, JSON). The `st3_*` set also reaches into ROADMAP Step 4
(parallel, mmap probe) and Step 5 (`-z`, `--encoding`, regex depth).
That breadth is fine as models, but `PARITY.md` must not let it read as
Steps 4–5 delivered.

## 1. Main-matrix `missing` rows vs Step 3

| PARITY row (now) | Step 3 evidence | Verdict | Status to write after CI* |
|---|---|---|---|
| File types `-t`/`-T`, `--type-list`, `--type-add` (`missing`) | `st3_type_registry`, `st3_type_glob`, `st3_type_negate`, `st3_type_list`, `st3_type_add`, `st3_ext_extract`, `st3_filename_type`, `st3_shebang` | In scope, model-complete | `subset` — name registry coverage vs upstream's full list, state whether shebang/filename detection is wired or model-only |
| Parallel search `-j` (`missing`) | `st3_thread_pool`, `st3_work_queue`, `st3_walk_batch`, `st3_outbuf2` (merge order) | Models only; ROADMAP Step 4 | Keep `missing` unless `-j` is wired **and** output-order determinism is diffed; then `subset` with thread-count/order limits named |
| mmap (`missing`) | `st3_mmap_probe` — decision logic, explicitly no syscall; `st3_stream_chunk`, `st3_line_index` | Probe model only; ROADMAP Step 4 | Keep `missing`; note probe model exists, real `mmap` syscall unproven, buffered reads remain |
| PCRE2 `-P`, lookaround, backreferences (`missing`) | No `st3_*` module | Not in Step 3 | Keep `missing`, unchanged wording |
| Replace `-r`/`--replace` (`missing`) | `st3_replace_parse`, `st3_replace_expand`, `st3_replace_empty`, `st3_dollar_escape`, `st3_capture_slots`, `st3_capture_name`; spec `docs/step3/replace-json.md` §1/§3.1 | In scope (ROADMAP core) | `subset` — numbered `$0`–`$N`/`${N}`/`$$`; named-group status per §4 conflict below; capture-span prerequisite (Pike VM slots) must be proven, not assumed |
| JSON `--json` (`missing`) | `st3_json_event`, `st3_json_match`, `st3_json_context`, `st3_json_escape`; spec §2/§3.2 | In scope (ROADMAP "if JSON support holds") | `subset` — five message types; `binary_offset: null`, stats-shape-not-values, mode-conflict exit 2 divergences (§4 of spec) copied into the row |
| Sort `--sort`/`--sortr` (`missing`) | `st3_sort_path`, `st3_sort_mtime` | In scope as model | `subset` — path + modified/accessed only if wired; created-time and `--sortr` reversal each need their own case before being claimed |

\* "After CI" = after the four-part rule in §0 holds for that row. Rows that
don't meet it stay `missing` with a "Step 3 model exists, not wired" note —
that note is honest progress reporting, not a status flip.

## 2. Main-matrix `subset`/`done` rows Step 3 touches

| PARITY row (now) | Step 3 evidence | Coordinator action after CI |
|---|---|---|
| Recursive search (`subset`, "getdents64 unproven") | Proven in Step 2 (recursion + gitignore shipped); `st3_walk_batch` is parallel-walk model | Rewrite stale note: recursion proven, single-threaded; `--max-depth` still missing (no `st3_*` module — ROADMAP Step 3 named it, Step 3 didn't build it; say so), `--follow` shipped Step 2 |
| Regex syntax (`subset`) | §3 below | Update pointer to regex sub-matrix; drop "no counted repetitions / no lazy parity" if §3 rows flip |
| `.gitignore` (`subset`) | No new `st3_*` ignore module | Keep `subset`; global gitignore / `.git/info/exclude` / parent-dir rules / repo-required semantics remain the named gaps |
| Hidden files (`subset`) | No new module | Keep as-is |
| Binary files (`subset`) | `st3_binary_notice`, `st3_text_flag` (`-a`/`--text`) | Upgrade note only if notice wording is diffed against `rg` and `-a` wired; `--binary` modes still missing |
| `-n` (`done`; `--column`, `-b` missing) | `st3_column_calc`, `st3_byte_offset`, `st3_vimgrep` | Split `--column` and `-b`/`--byte-offset` into their own row (`subset`: byte column vs `rg` char column must be stated); `--vimgrep` own row |
| `-i`/`-S` (`subset`, ASCII only) | `st3_unicode_fold`, `st3_utf8_decode`, `st3_word_unicode` | Still `subset`; name the folding subset (simple fold ranges covered) — do not write "Unicode case folding" unqualified |
| `-F` (`done`, single pattern) | `st3_fixed_multi`, `st3_e_flag`, `st3_pattern_file` | Note multiple `-e` + `-f` if wired (see §4); `-F` with multiple patterns is its own diff case |
| `-c` (`done`; `--count-matches` missing) | **No `st3_*` count-matches module** | `--count-matches` stays `missing` — ROADMAP Step 3 said "if cheap"; it wasn't built. Say that plainly |
| `-l` (`done`; `--files-without-match` missing) | `st3_files_without` | Add `--files-without-match` as `subset`/`done` per diff result, incl. exit-code semantics |
| Context `-A/-B/-C` (`subset`, "not combined with `-o`") | `st3_json_context`; context itself shipped Step 2 | Re-test context+`-o` and context+`-r`/`--json` composition; update or keep the limitation based on cases, not hope |
| Glob `-g` (`subset`, no `--iglob`) | No `st3_*` iglob module | `--iglob` stays missing; keep row |
| Exit codes (`subset`) | `st3_files_without`, `st3_e_flag` precedence; replace-json §4.4 conflict-exit-2 divergence | Add mode-conflict divergence to the row; broken-pipe/partial-walk-error wording gaps remain |

## 3. Regex sub-matrix vs Step 3

| Syntax row (now) | Step 3 evidence | After-CI wording |
|---|---|---|
| `.` byte/ASCII (`subset`) | `st3_dotall`, `st3_utf8_decode` | `subset`: dotall `(?s)` if wired; Unicode-scalar `.` only if decode is in the engine path, else still byte-oriented |
| `* + ?` lazy not claimed (`subset`) | `st3_lazy_quant`, `st3_leftmost_first` | Lazy forms `subset` if diffed; leftmost-first vs leftmost-longest decides `-o`/`-r`/JSON span notes everywhere — one verdict, applied consistently (see §5) |
| `{m,n}` (`subset`, Step 2) | — | Keep |
| Classes: POSIX/set-ops missing (`subset`) | `st3_posix_class`, `st3_posix_negate`, `st3_class_set` | POSIX classes + nested/intersection/subtraction `subset`, each named; ASCII vs Unicode POSIX semantics stated |
| Anchors: `\A \z \b`, multiline missing (`subset`) | `st3_anchor_az`, `st3_boundary_b` (`\b \B \b{start} \b{end}`), `st3_multiline_span`, `st3_crlf_mode` | `\A/\z/\b/\B` `subset` if wired; `-U` multiline per §5 conflict; `--crlf`/`(?R)` own note |
| Groups: named/inline flags missing (`subset`) | `st3_noncapture` (`(?:…)`, `(?flags:…)`), `st3_inline_flags`, `st3_capture_slots`, `st3_capture_name` | Non-capturing + inline flags `subset`; named groups per §5 conflict — do not claim from `st3_capture_name` alone (validation model ≠ engine support) |
| `\d \w \s` ASCII; `\p{…}` missing (`subset`) | `st3_unicode_class` (`\p{L}`, `\p{N}` subset ranges), `st3_word_unicode` | Still `subset`: name exactly which `\p{…}` properties/ranges; `\w` Unicode-vs-ASCII (`(?-u)`) behaviour stated |
| Lookaround/backrefs (`missing`) | None | Keep `missing` |
| `(?i)` not claimed (`subset`) | `st3_inline_flags`, `st3_unicode_fold` | `(?i)` `subset` if wired, folding limits as §2 |

## 4. "Other surface" missing list vs Step 3

Current list: `-e`, `-f`, `--files`, `--pre`, `-z`, `--encoding`, `--crlf`,
`--max-filesize`, `--max-columns`, colour (`--color`, `--colors`),
`--heading`/`--with-filename`, `--vimgrep`, `--stats`, config file, shell
completions, man page; stdin "unproven".

| Item | Step 3 evidence | Verdict |
|---|---|---|
| `-e` multiple patterns | `st3_e_flag`, `st3_fixed_multi` | In scope → `subset` after wiring+diff (precedence `-e`/`-f`/positional) |
| `-f` pattern file | `st3_pattern_file`, `st3_e_flag` | In scope → `subset` (empty-line/CRLF pattern-file rules named) |
| `--files` listing | `st3_files_mode` | In scope → `subset` (ignore/hidden interplay diffed) |
| `--pre` preprocessor | No module | Still `missing` |
| `-z`/`--search-zip` | `st3_search_zip` (decompressor-choice model) | Model only; needs process spawn — keep `missing` unless wired and diffed with a real `.gz` fixture; ROADMAP Step 5 candidate |
| `--encoding` | `st3_encoding` (auto/BOM subset model) | Model only → `subset` at best, encodings named; transcoding depth stated |
| `--crlf` | `st3_crlf_mode` | In scope → `subset` |
| `--max-filesize` | `st3_max_filesize` | In scope → `subset` (size-suffix parse + skip semantics) |
| `--max-columns` | `st3_max_columns` (+ preview) | In scope → `subset` (truncation marker wording diffed) |
| Colour `--color`/`--colors` | `st3_color_auto`, `st3_color_codes`, `st3_color_spec` | In scope → `subset`; tty-auto behaviour cannot be rg_diffed in CI pipe — claim `--color=always` codes only, say auto is unproven in CI |
| `--heading`/`--with-filename`/`--no-filename` | `st3_heading` | In scope → `subset`; note this changes the Step 1 always-prefix contract `rg_diff.sh` normalises around |
| `--vimgrep` | `st3_vimgrep` | In scope → `subset` (implies `-n --column`, one row per match) |
| `--stats` | No module (JSON stats only, `st3_json_context`) | Still `missing`; do not let JSON `stats` object blur into a `--stats` claim |
| Config file, completions, man page | No module | Still `missing`, keep listed |
| Stdin "unproven, not claimed" | README Step 2: stdin + `-` path work; case `23_stdin.sh` exists | **Stale now, fix regardless of Step 3:** claim stdin as Step 2 shipped, with `-` semantics |

Also missing from PARITY entirely, add rows: `--max-depth` (ROADMAP Step 3,
not built), `--count-matches` (not built), `-q`/`--quiet` (mentioned only in
replace-json §4.5 — check whether it exists; if not, list `missing`),
`--iglob`, `--binary`, `-a`/`--text` (as its own row), `--column`, `-b`.

## 5. Conflicts to resolve before editing PARITY.md

1. **Named groups.** `docs/step3/replace-json.md` §4.1: named groups not
   supported, Step 3 does not change that, `$name` expands empty.
   `st3_capture_name.prr` models name validation + duplicate detection.
   Coordinator must pick one truth from the wired engine and make both docs
   agree; PARITY must not claim named groups from the model.
2. **Multiline.** replace-json §4.2: no multiline matches, engine is
   line-oriented. `st3_multiline_span.prr` models `-U` spans crossing lines.
   Same rule: wired behaviour decides; JSON/replace divergence text updated
   to match whichever ships.
3. **Span semantics.** PARITY/README: `-o` is leftmost-longest, `rg` is
   leftmost-first. `st3_leftmost_first.prr` + `st3_lazy_quant.prr` model the
   fix. If wired, the `-o`, `-r`, and JSON-submatch notes all change
   together; if not, all three keep the divergence. No mixed state.
4. **Step-boundary honesty.** Parallel/mmap (Step 4) and `-z`/`--encoding`/
   regex-depth (Step 5) models must be labelled "model only, Step N scope"
   in PARITY, or the matrix will overclaim two future steps.
5. **Header/column staleness.** PARITY header says "Step 2", columns say
   "Step 1", `done` is defined as "in Step 1 scope". All three must move to
   Step 3 in the same edit, or the matrix contradicts itself.

## 6. Coordinator checklist — after CI green, in order

- [ ] Record the exact commit, CI run id, Pirbaba version CI installed, and
      reference `rg --version` from the CI log. PARITY's verification note
      cites these; no number is carried over from Step 2.
- [ ] Confirm which `st3_*` features are actually wired in `main.prr`
      (flag present in `--help` and arg parsing), vs model-only. Build the
      wired list from the binary's behaviour in CI cases, not from filenames.
- [ ] For each wired feature: `tests/cases/` case exists **and**
      `rg_diff.sh` case exists (update its header exclusion list), or the
      row states why differential testing is impossible in CI
      (colour-auto/tty, JSON `elapsed`/`bytes_printed` normalisation,
      sort-by-mtime fixture control).
- [ ] Flip only rows passing §0's four-part rule, to the §1–§4 wording;
      default new status is `subset`, never `done`, unless the row's narrow
      case is fully diffed (types/JSON/replace/colour are `subset` by
      construction).
- [ ] Resolve §5 conflicts 1–3 from wired behaviour; edit
      `docs/step3/replace-json.md` divergences in the same commit if the
      shipped truth differs from its §4.
- [ ] Fix stale text independent of Step 3 flips: stdin claim, recursion
      "unproven" note, header/column/`done` definition (§5.5), add the
      missing rows listed at the end of §4 (`--max-depth`,
      `--count-matches`, `-q`, `--iglob`, `--binary`, `-a`, `--column`, `-b`).
- [ ] Keep the still-missing list explicit and complete: PCRE2/lookaround/
      backrefs, `--pre`, `--stats`, config file, completions, man page,
      `--max-depth`, `--count-matches`, `--iglob`, global gitignore,
      plus anything model-only from §1/§4. A shorter missing list achieved
      by deletion rather than delivery is a parity lie.
- [ ] Sync the same status into `README.md` ("Not yet:" list) and
      `docs/CLI.md` (still titled Step 1) and `docs/REGEX_SUBSET.md`
      (§3 rows) in the same commit — three docs, one truth.
- [ ] Speed claims stay separate: bench ratio from CI bench step only,
      reported as measured; no PARITY row implies speed parity, and
      parallel/mmap models imply no speedup until Step 4 measures it.
- [ ] Log any new Pirbaba problems hit during wiring in
      `docs/PIRBABA_PROBLEMS.md` (next R-number) and note them in the gate
      report; PARITY's "why the gaps are where they are" section updated
      (readdir/regex/mmap/argv entries re-checked against current Pirbaba).
- [ ] Gate report to the user: CI verdict + run id, rows flipped with their
      diff evidence, rows kept `missing`/`subset` with reasons, §5 conflict
      resolutions, proposed next step. Then wait — naming Step 4 is the
      user's call.
