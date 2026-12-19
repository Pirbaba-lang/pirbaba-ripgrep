# Step 3 — Draft Pirbaba problems (R15+ placeholders)

> **Status: DRAFT ONLY — nothing here is logged or sent.**
> These are problems Step 3 work is *likely* to hit (parallel search,
> `mmap`, PCRE2 via dynamic loading, environment/config handling,
> TTY/colour detection, Unicode semantics). None has been hit in code
> yet, so none belongs in `docs/PIRBABA_PROBLEMS.md` and none goes to
> the Pirbaba creator chat in this form.
>
> Protocol (`docs/PROBLEMS_PROTOCOL.md`): *repro or it didn't happen.*
> An entry below is promoted only when the gap is actually hit, at
> which point the integrator:
>
> 1. confirms the next free `R<n>` ID in `docs/PIRBABA_PROBLEMS.md`
>    (R14 was last at draft time — the R15–R20 numbers below are
>    provisional placeholders, not reservations; IDs are never reused
>    once an entry is sent),
> 2. replaces every `<TBD: …>` with a minimal, self-contained,
>    deterministic Banglish repro, the pinned Pirbaba version/commit,
>    and the verbatim actual output,
> 3. re-checks severity/category and the agent count against
>    protocol §4–§5 (triage 3 first whenever the category is a guess),
> 4. adds the `// WORKAROUND R<n>:` marker at any workaround site,
> 5. sends it to the creator chat with the protocol §7 template and
>    flips the status to `SENT`.
>
> Entries never hit are deleted from this draft, not promoted.
> Desired-API sketches below are illustrative shapes only — they are
> not claims that such Pirbaba names exist. English = Bangla =
> Banglish 1:1:1 parity is assumed in every "Expected".

| Draft ID | Likely problem | Category (guess) | Severity (guess) | Agents (protocol §5) |
| --- | --- | --- | --- | ---: |
| R15 | Threads cannot safely share mutable state | big-feature | major | 3 triage, then 30–50 |
| R16 | No safe `mmap` in std (extends R3) | std-gap | minor–major | 3 triage, then 10 |
| R17 | No `dlopen`/`dlsym` FFI for runtime libraries | big-feature | major | 3 triage, then 30–50 |
| R18 | No environment-variable API in std | std-gap | minor–major | 3 triage, then 10 |
| R19 | No `isatty` in std | std-gap | minor | 10 |
| R20 | No Unicode tables (folding, classes, boundaries) | big-feature | major | 3 triage, then 30–50 |

---

## R15 — Threads cannot safely share mutable state (placeholder)

- **Status:** DRAFT — not hit, not logged, not sent
- **Severity:** major (blocker for `-j`/`--threads` parity if confirmed)
- **Category:** big-feature (guess — triage first)
- **Discovered:** <TBD: date, file/feature — expected in parallel
  walk/search work>
- **Pirbaba version:** <TBD: version/commit the repro ran on>
- **Variant:** Banglish <TBD: note if English/Bangla differ>
- **Agents requested:** 3 triage, then 30–50 (big feature: touches
  compiler, all three variants, and std at once). Escalate to 50 and
  apply the protocol §4 miscompile stop rule immediately if shared
  state turns out to be *silently* racy or miscompiled rather than
  merely missing.

### Expected

A documented way for worker threads to share the state a parallel
search needs — work queue, result/output buffer, match counters,
early-exit flag — with the language enforcing (or at least stating)
what may cross a thread boundary: e.g. mutex/channel/atomics plus
Send/Sync-style rules, a thread-safe allocator, and defined behaviour
for closures capturing shared state. Illustrative shape only:

```pirbaba
// desired shape, not an existing API
dhoro sajha = sajha_obostha_notun();      // shared state
suta_chalu(kaj() { /* kaj kore, sajha-te fol lekhe */ });
```

### Actual

<TBD: verbatim — missing std names, rejected program, or observed
race/crash. Note the known adjacent gap R6 (no mutable globals): if
state must be one offset-addressed buffer passed everywhere, say
exactly what breaks when two threads hold it.>

### Minimal repro

<TBD: smallest Banglish program — two threads incrementing one
counter / pushing to one buffer, printing expected vs actual.
Deterministic, or state the failure rate over N runs.>

- Build/run: <TBD: exact command / CI run>
- Result: <TBD: exit code and verbatim output>

### Impact on pirbaba-ripgrep

Parallel walk/search (`-j`) is ripgrep's headline speed feature and
is `missing` in `docs/PARITY.md`. Without safe shared state we either
stay single-threaded or hand-roll synchronisation over raw syscalls
(futex/clone) inside `onirapod` — fragile, Linux-shaped, and exactly
the unsafe workaround class the protocol flags as major.

### Workaround

<TBD: none yet — single-threaded search. If a raw-syscall workaround
lands, link the `// WORKAROUND R15:` site here.>

### Updates

- 2026-12-20 — Drafted as a Step 3 placeholder; not hit, not sent.

---

## R16 — No safe `mmap` in std (placeholder, extends R3)

- **Status:** DRAFT — not hit in this form, not logged, not sent
- **Severity:** minor–major (speed/memory, not correctness — unless
  the failure mode is a crash, see Actual)
- **Category:** std-gap (guess — triage first; R3 already logs the
  basic absence, so this entry is only promoted for what R3 does not
  cover: a *safe* mapping API with lifetime/`munmap` discipline)
- **Discovered:** <TBD: date, file/feature — expected in the mmap
  probe / large-file path>
- **Pirbaba version:** <TBD: version/commit the repro ran on>
- **Variant:** Banglish <TBD: note if English/Bangla differ>
- **Agents requested:** 3 triage (merge into R3 if triage finds one
  root cause — protocol §1, IDs never reused), then 10 (small std
  gap). Re-size to 30 only if the safe API needs borrow/lifetime
  integration in the compiler, not just a std wrapper.

### Expected

A std mapping API 1:1:1 — map a file read-only, get a byte slice
whose lifetime is tied to the mapping, unmap on drop — with defined
behaviour for empty files, files that shrink under the mapping
(SIGBUS), and non-regular files. Illustrative shape only:

```pirbaba
// desired shape, not an existing API
dhoro map = fail_map_koro(path)?;   // bytes valid while map lives
```

### Actual

<TBD: verbatim — today R3 records whole-file `fail_poro`/raw
open+read only. Record what the raw `systemcall` mmap (9) probe
actually shows: alignment, error returns, crash on truncated file,
no way to tie slice lifetime to the mapping, etc.>

### Minimal repro

<TBD: smallest Banglish program mapping a fixture file and printing
a checksum, plus the failing case (empty file / truncated file /
use-after-unmap) with expected vs actual.>

- Build/run: <TBD: exact command / CI run>
- Result: <TBD: exit code and verbatim output>

### Impact on pirbaba-ripgrep

`mmap` is `missing` in `docs/PARITY.md`; buffered reads work but cost
a copy and full-file residency on huge files, which is where ripgrep
is fastest. A raw-syscall mapping without lifetime discipline risks
silent use-after-unmap — worse than slow.

### Workaround

<TBD: growing-buffer read loop (R3). Link any
`// WORKAROUND R16:` raw-mmap site here if one lands.>

### Updates

- 2026-12-20 — Drafted as a Step 3 placeholder extending R3; not
  hit, not sent.

---

## R17 — No `dlopen`/`dlsym` FFI for runtime libraries (placeholder)

- **Status:** DRAFT — not hit, not logged, not sent
- **Severity:** major for `--pcre2` parity; minor otherwise
- **Category:** big-feature (guess — triage first)
- **Discovered:** <TBD: date, file/feature — expected if/when PCRE2
  support is attempted>
- **Pirbaba version:** <TBD: version/commit the repro ran on>
- **Variant:** Banglish <TBD: note if English/Bangla differ>
- **Agents requested:** 3 triage, then 30–50 (big feature: dynamic
  loading + calling through function pointers + C struct layout,
  across all three variants). Drop to 10–20 if triage finds the
  pieces exist and only a std wrapper is missing.

### Expected

A documented way to load a shared library at runtime and call into
it — `dlopen`/`dlsym` equivalents, callable function pointers with
typed signatures, C-compatible struct layout/packing rules, and a
stated story for callbacks from C back into Pirbaba. This is what
`rg --pcre2` needs: libpcre2 is loaded dynamically, not linked.
Illustrative shape only:

```pirbaba
// desired shape, not an existing API
dhoro lib = granthagar_kholo("libpcre2-8.so")?;
dhoro compile = lib.chinho("pcre2_compile_8")?;
```

### Actual

<TBD: verbatim — which piece is missing: no dlopen in std, function
pointers not callable, no way to describe a C struct, callback
rejected, etc. Do not guess which; record the first wall hit.>

### Minimal repro

<TBD: smallest Banglish program that loads a system library and
calls one trivial function (e.g. `strlen` from libc), printing
expected vs actual. No PCRE2 needed to prove the gap.>

- Build/run: <TBD: exact command / CI run>
- Result: <TBD: exit code and verbatim output>

### Impact on pirbaba-ripgrep

Without runtime loading, `--pcre2` (lookaround, backreferences) is
unbuildable and stays `missing` in `docs/PARITY.md`; the only
alternatives are statically linking a C library (packaging/licence
questions) or growing our own engine to cover PCRE2 syntax (a much
bigger feature). Note R2: std has no regex at all, so PCRE2-via-FFI
and std-regex are competing answers — triage should say which the
creator prefers before either is sized for real.

### Workaround

<TBD: none — feature blocked / dropped, stated in PARITY.md.>

### Updates

- 2026-12-20 — Drafted as a Step 3 placeholder; not hit, not sent.

---

## R18 — No environment-variable API in std (placeholder)

- **Status:** DRAFT — not hit, not logged, not sent
- **Severity:** minor–major (blocks config-file and colour-env parity)
- **Category:** std-gap (guess — triage first; adjacent to R4, raw
  argv: if env is likewise raw-pointer-only, triage may merge or
  sequence the two as one process-API slice)
- **Discovered:** <TBD: date, file/feature — expected in
  `RIPGREP_CONFIG_PATH` / `NO_COLOR` / `TERM` / `COLUMNS` handling>
- **Pirbaba version:** <TBD: version/commit the repro ran on>
- **Variant:** Banglish <TBD: note if English/Bangla differ>
- **Agents requested:** 3 triage, then 10 (small std gap, including
  trilingual parity and docs).

### Expected

Std access to the process environment 1:1:1: get one variable by
name (distinguishing unset from set-but-empty), iterate all
variables, and a stated rule for non-UTF-8 values (ripgrep paths in
env vars are bytes, not guaranteed UTF-8). Illustrative shape only:

```pirbaba
// desired shape, not an existing API
dhoro cfg = poribesh_pao("RIPGREP_CONFIG_PATH");  // none vs "" distinct
```

### Actual

<TBD: verbatim — missing std name, or raw `environ` pointer walking
required, or non-UTF-8 value mangled/rejected.>

### Minimal repro

<TBD: smallest Banglish program printing one variable set three
ways — unset, empty, and a non-UTF-8 byte value — with expected vs
actual for each.>

- Build/run: <TBD: exact command, including how the variable is set>
- Result: <TBD: exit code and verbatim output>

### Impact on pirbaba-ripgrep

`rg` behaviour is environment-driven: `RIPGREP_CONFIG_PATH` (config
file), `NO_COLOR`/`TERM` (colour), `COLUMNS` (width), `HOME`
(config discovery). Without an env API each is either dropped
(parity loss, stated in `docs/PARITY.md`) or hand-parsed from raw
pointers like argv in R4 — repeated fragile byte-loop code in every
CLI program, not just this one.

### Workaround

<TBD: none yet / raw pointer walk. Link any
`// WORKAROUND R18:` site here.>

### Updates

- 2026-12-20 — Drafted as a Step 3 placeholder; not hit, not sent.

---

## R19 — No `isatty` in std (placeholder)

- **Status:** DRAFT — not hit, not logged, not sent
- **Severity:** minor (major only if TTY detection silently defaults
  the wrong way — wrong colour/heading output or wrong stdin-vs-cwd
  search choice)
- **Category:** std-gap
- **Discovered:** <TBD: date, file/feature — expected in
  colour/heading defaults and stdin detection>
- **Pirbaba version:** <TBD: version/commit the repro ran on>
- **Variant:** Banglish <TBD: note if English/Bangla differ>
- **Agents requested:** 10 (small std gap). Batch with R18 if both
  are promoted together — one process-API message, triage 3 first.

### Expected

A std predicate 1:1:1 answering "is this fd a terminal?" for at
least stdin/stdout/stderr, with defined behaviour for closed or
invalid fds. Illustrative shape only:

```pirbaba
// desired shape, not an existing API
jodi terminal_ki(1) { /* rong chalu */ }
```

### Actual

<TBD: verbatim — missing std name, or raw `ioctl(TCGETS)` /
`fstat` mode-bit probing required. Record which fd and what the
probe returned under a real TTY, a pipe, and a redirect.>

### Minimal repro

<TBD: smallest Banglish program printing the predicate for fds
0/1/2, run three ways: interactive terminal, piped, redirected to
a file — expected vs actual for each.>

- Build/run: <TBD: exact commands for the three runs>
- Result: <TBD: exit codes and verbatim output>

### Impact on pirbaba-ripgrep

`rg` keys defaults off TTY-ness: colour and headings on only for a
terminal stdout; no path argument means "search stdin" if stdin is
piped, "search cwd" if it is a terminal. Getting this wrong is
user-visible on every interactive run, and a raw ioctl workaround
is Linux-shaped in a way std should own (cf. R1/R5/R12).

### Workaround

<TBD: none yet / raw ioctl. Link any `// WORKAROUND R19:` site
here.>

### Updates

- 2026-12-20 — Drafted as a Step 3 placeholder; not hit, not sent.

---

## R20 — No Unicode tables in std (placeholder)

- **Status:** DRAFT — not hit, not logged, not sent
- **Severity:** major for regex/case parity; minor for ASCII-only use
- **Category:** big-feature (guess — triage first; the tables, their
  Unicode version, and their size are design decisions, not a
  wrapper)
- **Discovered:** <TBD: date, file/feature — expected in Unicode
  `\w`/`\d`/`\s`/`\b`, `-i`/`-S` folding, `\p{…}` classes>
- **Pirbaba version:** <TBD: version/commit the repro ran on>
- **Variant:** Banglish <TBD: note if English/Bangla differ — note
  Bangla text itself is a first-class test case here, not an edge
  case>
- **Agents requested:** 3 triage, then 30–50 (big feature: generated
  tables + scalar decoding + folding rules across all three
  variants). Depends on / feeds R2 (std regex): if std regex lands,
  these tables belong inside it; triage should sequence the two.

### Expected

Std Unicode support 1:1:1 with a pinned Unicode version: UTF-8
scalar decoding/validation, case folding (including multi-scalar
folds), character classes/properties (`\w`, `\d`, `\s`, `\p{…}`),
and word-boundary rules — as data the regex engine and `-i` can
share, with a stated binary-size cost. Illustrative shape only:

```pirbaba
// desired shape, not an existing API
jodi unicode_shobdo_ki(scalar) { /* \w match */ }
dhoro bhaj = unicode_case_bhaj(scalar);
```

### Actual

<TBD: verbatim — today `docs/PARITY.md` records ASCII-only folding
and classes. Record the concrete failure when hit: e.g. `-i` misses
a folded match, `\w` rejects a Bangla letter, `\b` fires mid-word,
invalid UTF-8 handling undefined. One symptom per promoted entry —
split this placeholder if triage finds separate root causes.>

### Minimal repro

<TBD: smallest Banglish program (or search fixture) showing one
symptom with expected vs actual in numbers/codepoints, e.g.
`expected match at byte 0, got no match` for a named scalar.>

- Build/run: <TBD: exact command / CI run>
- Result: <TBD: exit code and verbatim output>

### Impact on pirbaba-ripgrep

Ripgrep is Unicode-aware by default; ASCII-only semantics are a
stated `subset` divergence across `-i`, `-S`, `\d`/`\w`/`\s`, `.`
and `\b` in `docs/PARITY.md`. Hand-rolling tables in this repo
duplicates data every Pirbaba text program needs, risks version
drift from `rg`, and bloats the binary without std owning the
compression/sharing story.

### Workaround

<TBD: ASCII-only classes/folding, labelled as such. Link any
`// WORKAROUND R20:` site here.>

### Updates

- 2026-12-20 — Drafted as a Step 3 placeholder; not hit, not sent.
