# Pirbaba Problem Protocol

How this project reports every problem it hits in the Pirbaba language,
its standard library, and its tooling — and how those problems get
fixed in the Pirbaba creator chat.

`pirbaba-ripgrep` is a dogfood project: a ripgrep clone written in
Pirbaba Banglish (`.prr`). Its second job, equal to the first, is to
find out where Pirbaba breaks under a real program. A problem that is
worked around silently is a problem Pirbaba never learns about. So:

> **Log first. Work around second. Never swallow.**

Every gap, bug, miscompile, missing std function, bad error message,
or awkward API this project hits gets an entry in
[`PIRBABA_PROBLEMS.md`](PIRBABA_PROBLEMS.md), a minimal repro, and a
message to the Pirbaba creator chat with a right-sized agent count.
The fix lands in Pirbaba itself; this project then removes the
workaround and verifies.

---

## 1. Principles

1. **One problem, one entry.** Never bundle two unrelated problems
   into one `P<n>` ID, and never split one root cause into several
   IDs. If triage finds they share a root cause, merge them and mark
   the losers `DUPLICATE` (IDs are never reused).
2. **Repro or it didn't happen.** An entry without a minimal,
   self-contained repro is a rumor. Shrink it before sending.
3. **Classify honestly.** A missing std function is not a compiler
   bug; a silent miscompile is not a small gap. The classification
   decides the agent count and the urgency (§4, §5).
4. **Workarounds are labelled, temporary, and linked.** Any code in
   this repo that exists only because of a Pirbaba problem carries a
   comment naming the problem ID, e.g.
   `// WORKAROUND P3: no readdir in std, raw getdents64 syscall`.
   When the fix lands, the workaround and its comment are removed in
   the same change that closes the entry.
5. **Never derail the creator's sequence without cause.** Routine
   gaps queue behind whatever release step the creator chat is on.
   Only a blocker (§4) or a silent miscompile interrupts.
6. **Written is not fixed.** An entry closes only when the repro
   flips from failing to passing on a named Pirbaba version/commit
   and this repo's CI is green with the workaround removed.
7. **History is append-only.** Entries are never deleted or rewritten.
   Status changes and fix notes are appended with dates, so the log
   stays a truthful record of what Pirbaba could not do, and when
   that changed.

---

## 2. Where problems live

| Artifact | Location |
| --- | --- |
| Problem log (the entries) | `docs/PIRBABA_PROBLEMS.md` in this repo |
| This protocol | `docs/PROBLEMS_PROTOCOL.md` |
| Repro programs | Inline in the entry if short; otherwise `docs/repros/p<n>-<slug>.prr` linked from the entry |
| Workaround markers | `// WORKAROUND P<n>: ...` comments at the workaround site |
| Fix | Pirbaba repo (creator chat); commit/version recorded back into the entry |

IDs are `P1`, `P2`, `P3`, … assigned in order of discovery, never
reused, never renumbered.

---

## 3. Log format

Copy this template for every new entry in `PIRBABA_PROBLEMS.md`.
Fill every field; write `unknown` rather than guessing.

````markdown
## P<n> — <one-line title, symptom first>

- **Status:** OPEN
- **Severity:** blocker | major | minor | cosmetic
- **Category:** miscompile | compiler-bug | std-gap | big-feature |
  docs | tooling | ux
- **Discovered:** <YYYY-MM-DD>, in <file/feature of this repo>
- **Pirbaba version:** <version and/or commit the repro was run on>
- **Variant:** Banglish (note if English/Bangla behave differently)
- **Agents requested:** <from the table in PROBLEMS_PROTOCOL.md §5>

### Expected

<What the code should do, and why that expectation is fair —
language spec, std documentation, or the obvious reading.>

### Actual

<What actually happens: exact compiler error, wrong output, crash,
trap, or missing function. Paste real output, not a paraphrase.>

### Minimal repro

```pirbaba
byabohar std;

kaj prodhan() -> songkhya {
    // smallest program that still shows the problem
    ferot 0;
}
```

- Build/run: <exact command, or the CI run that shows it>
- Result: <exit code and output>

### Impact on pirbaba-ripgrep

<What feature is blocked or degraded, what workaround is in place
(with file/line), and what it costs — correctness, speed, code size,
or a dropped ripgrep feature.>

### Workaround

<The workaround used here, or "none — feature blocked". Link the
`// WORKAROUND P<n>` site.>

### Updates

- <YYYY-MM-DD> — Logged; sent to creator chat (<agents> agents).
- <YYYY-MM-DD> — <triage verdict / fix commit / verification>
````

### Field rules

- **Title is the symptom**, not the suspected cause:
  `P4 — [songkhya; 120] array literal traps at runtime`, not
  `P4 — codegen bug`.
- **Actual output is pasted verbatim** — compiler diagnostics, wrong
  numbers, exit codes. Paraphrase loses the clue the fixer needs.
- **Version is mandatory.** "Latest" is not a version. A problem that
  cannot be tied to a Pirbaba version/commit cannot be verified fixed.
- **Impact is concrete.** "Annoying" is not impact; "recursive search
  needs a raw `getdents64` syscall because std has no readdir" is.

---

## 4. Severity and category

### Severity

| Severity | Meaning |
| --- | --- |
| **blocker** | A core ripgrep feature cannot be built at all, or output is silently wrong. Interrupts the creator's sequence. |
| **major** | Feature works only through a fragile/unsafe workaround, or is materially slower or less correct. |
| **minor** | Awkward API, missing convenience, poor error message. Work continues normally. |
| **cosmetic** | Docs typo, naming inconsistency, formatting. Batch these; don't send one at a time. |

### Category

| Category | Test |
| --- | --- |
| **miscompile** | Valid code compiles and runs but produces wrong results, traps, or crashes — silently. The most dangerous class: nothing tells you. |
| **compiler-bug** | Valid code is rejected, or invalid code is accepted, or the compiler itself crashes. Loud, at least. |
| **std-gap** | A small, well-defined std function/type is missing (e.g. no `readdir`, no `mmap` helper). |
| **big-feature** | A whole subsystem is missing (e.g. a regex engine, a directory-walking API with metadata). Needs design, not just code. |
| **docs** | Behaviour is correct but undocumented, misdocumented, or undiscoverable. |
| **tooling** | CLI, install, editor/LSP, packaging, CI integration problems. |
| **ux** | It works, but the API shape fights the programmer (argument limits, missing sugar, confusing names). |

If unsure between two categories, log it as the more severe one and
let triage (§6) downgrade it. Under-classifying a miscompile is the
one unforgivable error: code built on it is wrong and nobody knows.

**Miscompile stop rule:** when a silent miscompile is confirmed,
stop building on the affected construct immediately, log it as a
blocker, and send it to the creator chat the same day. Do not "code
around it and move on" without the entry existing first. (Precedent:
a 114-local function silently miscompiled in an earlier dogfood
project; this repo therefore also keeps functions small — under
~40 locals — and treats any wrong-output surprise as a suspected
miscompile until proven otherwise.)

---

## 5. Agent counts

Every problem sent to the creator chat carries a recommended agent
count, sized to the work — enough to fix it properly with tests,
not so many that coordination eats the gain.

| Work | Agents | When |
| --- | ---: | --- |
| **Triage** | **3** | Classify an unclear report, shrink the repro, confirm or refute, estimate the real fix. Always the first step when category/severity is uncertain. |
| **Small std gap** | **10** | One missing std function or small API, well-specified, no design questions (e.g. a `readdir` wrapper, a string helper). Includes tests in all three variants (English = Bangla = Banglish, 1:1:1) and docs. |
| **Compiler bug** | **20** | Wrong accept/reject, crash, bad diagnostic. Includes a regression test in both compilers (stage0 and stage1) and a check that bootstrap still holds. |
| **Silent miscompile** | **50** | Wrong code generated. Includes root-cause hunt, regression tests, a sweep for the same pattern elsewhere in codegen, and fuzz/property coverage around the trigger. Never send fewer: the fix is cheap, proving there are no siblings is the work. |
| **Big feature** | **30–50** | A new subsystem (regex engine, mmap-backed file search, full directory API). 30 for a bounded, well-understood design; 50 when it touches the compiler, all three language variants, and std at once. |

Rules:

- The count is a **recommendation to the creator chat**, stated in
  the message (§7). The creator may resize it; the log records what
  was actually run.
- Triage (3) comes first whenever the category is a guess. Do not
  request 50 agents for an unconfirmed miscompile, and do not
  request 10 for a confirmed one.
- Counts include verification: tests, trilingual parity, and — for
  compiler work — bootstrap identity. A fix without its tests is
  not done and the entry does not close.
- Cosmetic/docs items are batched into one message (triage-sized,
  3 agents) instead of sent individually.

---

## 6. Repro rules

A repro is good when a stranger can run it and see the problem in
under a minute.

1. **Minimal.** Delete lines until removing one more makes the
   problem disappear. A 200-line feature file is not a repro; the
   15 lines that still trap are.
2. **Self-contained.** One `.prr` file, `byabohar std;` only, no
   project imports, no input files unless the problem is about file
   I/O (then embed the exact bytes/commands to create the fixture).
3. **Banglish first.** This project is written in Banglish, so the
   repro is Banglish. If English/Bangla variants behave differently,
   that difference is itself part of the report — note it, since
   1:1:1 parity is a Pirbaba guarantee.
4. **Deterministic.** Same result every run. If it is intermittent,
   say so, give the failure rate, and note anything that influences
   it (input size, optimisation, local count, argument count).
5. **Expected vs actual in numbers.** For wrong output, print both:
   `expected 48, got 1397`. A repro that only prints the wrong value
   forces the fixer to guess what right looks like.
6. **Respect known limits while shrinking.** Pirbaba functions take
   at most 6 argument words and this project keeps functions under
   ~40 locals; if the problem only appears beyond a known limit,
   state the exact threshold where it starts (that threshold is
   often the bug).
7. **State how it was observed.** Exact command and Pirbaba version,
   or the CI run. This repo's proof is CI; a repro "seen locally"
   still needs the version pinned so the fix can be verified the
   same way.

If a problem cannot be shrunk (e.g. it only appears in the full
program), log it anyway with the smallest trigger found, mark the
repro `not yet minimal`, and request triage (3 agents) to shrink it.
An unshrunk entry is allowed; an unlogged problem is not.

---

## 7. Creator chat flow

The Pirbaba creator chat owns the language; this project owns the
evidence. The flow for every problem:

1. **Log.** Add the entry to `docs/PIRBABA_PROBLEMS.md` with the
   next `P<n>` ID, full template (§3), severity, category, and
   agent count (§5). Add the `// WORKAROUND P<n>` marker if a
   workaround goes in.
2. **Send.** Message the creator chat using the template below.
   One problem per message (cosmetics batched), so each can be
   scheduled, resized, or deferred independently.
3. **Triage.** The creator chat confirms or corrects the category
   and severity, and either schedules the fix, queues it behind the
   current release step, or defers it with a reason. Record the
   verdict in the entry's Updates. Routine gaps never derail a
   release sequence in progress; blockers and miscompiles do.
4. **Fix upstream.** The fix lands in Pirbaba with its tests and
   trilingual parity, at the agent count agreed in triage. The
   entry records the fix commit and the first version containing it.
5. **Verify here.** Bump this repo to that Pirbaba version, remove
   the workaround and its marker comment, and let CI judge: repro
   now passes, full suite green on the exact commit. Only then mark
   the entry `VERIFIED` and close it.
6. **If deferred or won't-fix:** record the creator's reasoning in
   the entry, keep the workaround permanently (comment updated to
   say so), and note any ripgrep feature permanently dropped or
   degraded because of it. The entry closes as `DEFERRED` or
   `WONTFIX`, never silently deleted.

### Message template (to the creator chat)

```text
pirbaba-ripgrep problem P<n> — <title>
Severity: <blocker|major|minor|cosmetic>   Category: <category>
Pirbaba version: <version/commit>          Variant: Banglish
Agents recommended: <count> (<triage|small gap|compiler bug|
                              miscompile|big feature>)

Expected: <one or two lines>
Actual:   <one or two lines, real output>

Minimal repro:
<the .prr program, or link to docs/repros/p<n>-<slug>.prr>

Impact here: <blocked/degraded feature + workaround in place>
Full entry: docs/PIRBABA_PROBLEMS.md, P<n>
```

Keep the message self-contained: the creator chat should be able to
triage from the message alone, with the log entry as the permanent
record behind it.

### Status lifecycle

```text
OPEN ──► SENT ──► TRIAGED ──► IN_PROGRESS ──► FIXED_UPSTREAM ──► VERIFIED
                      │                                            (closed)
                      ├────► DEFERRED ──► (re-triaged later) ──► ...
                      ├────► WONTFIX  (closed, reasoning recorded)
                      └────► DUPLICATE of P<m> (closed)
```

- `OPEN` — logged here, not yet sent.
- `SENT` — message delivered to the creator chat.
- `TRIAGED` — category/severity confirmed, scheduled or queued.
- `IN_PROGRESS` — fix wave running upstream.
- `FIXED_UPSTREAM` — fix commit/version known; not yet verified here.
- `VERIFIED` — workaround removed, CI green on the fixed version. Closed.
- `DEFERRED` / `WONTFIX` / `DUPLICATE` — closed with reasoning recorded.

No entry jumps from `OPEN` to closed. `FIXED_UPSTREAM` is not
`VERIFIED`: until this repo runs green on the fixed Pirbaba without
the workaround, the problem is still ours.

---

## 8. Worked examples (classification)

Known Pirbaba gaps this project already expects to hit, and how
they classify under this protocol:

| Gap | Category | Severity | Agents | Note |
| --- | --- | --- | ---: | --- |
| No `readdir` in std — recursion needs raw `getdents64` via `systemcall` inside `onirapod { }` | std-gap | major | 10 | Well-specified wrapper; workaround exists but is unsafe and Linux-shaped. |
| No regex engine in std | big-feature | blocker for `-e` parity | 30–50 | Ripgrep's core. Design first: syntax subset, backtracking vs automata, trilingual API. Until then, literal search only, labelled as such. |
| No `mmap` helper in std | std-gap | minor–major | 10 | Speed feature, not correctness; buffered `fail_poro` works meanwhile. |
| Wrong search results from valid code, no error | miscompile | blocker | 50 | Stop rule (§4): halt, log, send same day. |
| Valid Banglish rejected / compiler crash | compiler-bug | major | 20 | Paste the diagnostic verbatim. |
| `jukti_gona`/`jukti` argv access undocumented for Banglish | docs | minor | 3 (batched) | Behaviour exists; discoverability is the problem. |

These are examples of classification, not pre-logged entries: each
still gets its own `P<n>` entry with a real repro when it is
actually hit in code.

---

## 9. Checklist

Before sending a problem to the creator chat:

- [ ] Entry added to `docs/PIRBABA_PROBLEMS.md` with a fresh `P<n>` ID
- [ ] Severity and category assigned (§4); miscompile ruled in or out
- [ ] Minimal, self-contained, deterministic Banglish repro (§6)
- [ ] Expected vs actual stated, real output pasted verbatim
- [ ] Pirbaba version/commit pinned
- [ ] Impact and workaround stated; `// WORKAROUND P<n>` marker in code
- [ ] Agent count from the table (§5), triage first if unsure
- [ ] Message sent with the §7 template; status updated to `SENT`

Before closing an entry:

- [ ] Fix commit and first fixed version recorded
- [ ] Workaround and marker comment removed
- [ ] Repro passes and CI is green on the exact commit
- [ ] Status set to `VERIFIED` (or `DEFERRED`/`WONTFIX` with reasoning)
- [ ] Updates appended with dates; entry left in place as history
