# FAQ — pirbaba-ripgrep

Frequently asked questions, in English and Banglish.
Bar bar jiggesh kora proshno, English ar Banglish e.

---

## English

### What is this project?

`pirbaba-ripgrep` is a clone of the `ripgrep` (`rg`) command-line search
tool, written in Pirbaba in its Banglish form (`.prr` files). It is being
built step by step, starting with Step 1: a parity matrix against the
reference tool, a regex-subset engine, literal/file search, and a probe
for recursive directory walking.

It is **not** a finished, drop-in replacement for ripgrep. Anything not
yet implemented, or implemented only as a subset, is meant to be stated
plainly in the parity documentation — not hidden behind the name.

### Why Pirbaba? Why Banglish?

Two reasons, both deliberate:

1. **Dogfooding.** Pirbaba is a young language. The fastest way to find
   its real gaps — missing standard-library pieces, compiler bugs,
   awkward APIs — is to build a real, demanding program with it instead
   of toy examples. A fast recursive text search tool exercises string
   handling, file I/O, directory traversal, argument parsing, pattern
   matching, and performance-sensitive inner loops all at once. Every
   problem this project hits in Pirbaba is a problem worth logging and
   fixing in Pirbaba itself.

2. **The 1:1:1 promise.** Pirbaba is designed so that English, Bangla,
   and Banglish are equal, first-class ways to write the same program —
   not translations bolted on afterwards. Writing this clone in Banglish
   (`kaj`, `dhoro`, `jodi`, `jotokkhon`, `ferot`, `songkhya`, `lekha`,
   …) is a direct test of that promise on a program large enough to hurt
   if the promise is only skin-deep.

Pirbaba's own design goals — speed in the class of C, memory safety in
the class of Rust, and compile times in the class of Go — are goals for
the language. They are not results claimed by this repository. See the
next question.

### Is it faster than ripgrep? Slower?

**No claim either way until it is measured.** That is the rule for this
project, and it applies to every speed statement in this repository:

- "Faster" and "slower" are only ever stated with numbers from an actual
  benchmark run: same machine, same corpus, same query, same flags, both
  binaries measured the same way, with the method written down next to
  the numbers.
- A single run proves almost nothing. Timing noise, page-cache state,
  and machine load can flip a small difference, so small differences are
  reported as noise, not victory.
- Written code is not working code, and working code is not fast code.
  A feature counts toward parity only when it is verified, and a speed
  claim counts only when it is measured.
- If a benchmark shows this clone is slower — on some workload, or on
  all of them — that result gets published as-is, with the workload
  named. Losing honestly is useful; it points at the exact loop,
  algorithm, or missing language feature to fix next. Winning by
  cherry-picking a friendly corpus is worthless.

So: if you read anywhere that pirbaba-ripgrep is "faster than ripgrep"
without a reproducible measurement attached, treat it as a bug in the
documentation and report it.

### Why might it be slower, at least at first?

Honest expectations for a Step 1 clone:

- The reference ripgrep is a mature, heavily optimised program. Years of
  work went into its search strategies (literal prefiltering, SIMD
  acceleration, parallel directory walking, memory mapping, ignore-rule
  handling). A first-step clone implements a subset of that, in a young
  language whose optimiser is also young.
- Some standard-library pieces a search tool wants — for example
  directory reading, a regex engine, and memory mapping — have known
  gaps in Pirbaba today, so this project has to build or work around
  them. Workarounds are rarely the fastest path.
- Correctness and parity come first in the sequence. Optimising a search
  that returns the wrong matches would be pointless. Speed work follows
  measured hotspots, not guesses.

None of that is an excuse prepared in advance; it is the list of things
benchmarks are expected to expose, one by one.

### Why might it get faster over time?

Only for measured reasons: a better algorithm for a named workload, a
hot loop the Pirbaba compiler learns to compile tighter, a missing
standard-library piece landing in a fast form, or parallelism where the
workload actually rewards it. Each such change should arrive with
before/after numbers on the same corpus. If the numbers do not move, the
change is not a speed improvement, whatever it looks like in the source.

### What licence is this project under?

**Pending the owner's choice.** No licence has been selected for
pirbaba-ripgrep yet, and none should be assumed.

Until the owner picks one and a licence file is added to the repository:

- Do not treat this code as MIT, Unlicense, or any other specific
  licence just because the reference tool uses one (see below). The
  reference project's licence covers the reference project's code; it
  does not automatically choose this project's licence.
- If you want to reuse, redistribute, or build on this code, ask the
  owner first.
- When the choice is made, this FAQ and the repository will say so
  explicitly, with the licence text included in the repo.

### How is the original ripgrep credited?

This project exists because ripgrep exists. It is a clone built by
studying the reference tool's behaviour and aiming at parity with it,
and the credit for the original design, behaviour, and performance bar
belongs to the ripgrep project and its contributors.

The reference ripgrep is dual-licensed under the **MIT licence** and the
**Unlicense** — users of the original may choose either. That dual
licence applies to the original ripgrep code. If any material from the
reference project is ever copied or adapted into this repository, it
will be identified as such and kept under its original MIT/Unlicense
terms with its notices preserved; this project's own licence decision
(above) is a separate question for the owner.

If you want the mature, full-featured tool today, use the original
ripgrep. This clone is, for now, a language proving ground measured
against it.

### Is this affiliated with the ripgrep project?

No. pirbaba-ripgrep is an independent clone and learning/dogfooding
project. It is not made by, endorsed by, or affiliated with the ripgrep
project. The name describes what it clones and what it is written in —
nothing more.

### How do I know what actually works?

Trust the parity matrix and the test/CI verdicts, not this FAQ. The
parity documentation records, feature by feature, what matches the
reference, what is a subset, and what is missing. A feature that is
written but not verified is reported as unverified. If the docs and the
binary disagree, the binary's measured behaviour wins and the docs are
the bug.

---

## Banglish

### Ei project ta ki?

`pirbaba-ripgrep` holo `ripgrep` (`rg`) command-line search tool er ekta
clone, Pirbaba language er Banglish form e lekha (`.prr` file). Kaj ta
step by step hocche, Step 1 diye shuru: reference tool er sathe parity
matrix, ekta regex-subset engine, literal/file search, ar recursive
directory walking er probe.

Eta ekhono ripgrep er finished, drop-in replacement **na**. Ja ekhono
implement hoy nai, ba shudhu subset hishebe ache, sheta parity
documentation e shoja-shoji bola thakbe — naam er arale lukano hobe na.

### Keno Pirbaba? Keno Banglish?

Dui ta karon, duitai iccha kore neya:

1. **Dogfooding.** Pirbaba ekta notun language. Er ashol gap gulo —
   standard library te ki nai, compiler e ki bug ache, kon API ta
   awkward — ber korar shobcheye druto upay holo toy example na baniye
   ekta ashol, kothin program banano. Ekta fast recursive text search
   tool ekshathe string handling, file I/O, directory traversal,
   argument parsing, pattern matching, ar performance-sensitive inner
   loop — shob e exercise kore. Ei project Pirbaba te je problem ei
   porbe, shetai Pirbaba te log kore fix korar moto problem.

2. **1:1:1 promise.** Pirbaba emon bhabe design kora jeno English,
   Bangla, ar Banglish — tin tai ek e program lekhar soman, first-class
   upay hoy; pore jora deya translation na. Ei clone ta Banglish e lekha
   (`kaj`, `dhoro`, `jodi`, `jotokkhon`, `ferot`, `songkhya`, `lekha`,
   …) shei promise er e direct test, emon ekta program diye jeta jotheshto
   boro — promise ta shudhu upore-upore hole ekhanei dhora porbe.

Pirbaba r nijer design goal — C er class er speed, Rust er class er
memory safety, Go er class er compile time — egulo language er goal.
Ei repository shegulo result hishebe claim kore na. Porer proshno ta
dekho.

### Eta ki ripgrep er cheye fast? Naki slow?

**Measure na kore kono claim e na — fast o na, slow o na.** Ei project
er niyom etai, ar repository r prottek speed statement er khetre eta
projojjo:

- "Fast" ba "slow" shudhu tokhon e bola hobe jokhon ashol benchmark run
  er number thakbe: ek e machine, ek e corpus, ek e query, ek e flag,
  dui binary e ek e bhabe measure kora, ar number er pashe method lekha.
- Ekta matro run pray kichui prove kore na. Timing noise, page-cache er
  obostha, machine er load — chhoto difference ultiye dite pare. Tai
  chhoto difference ke joy na bole noise bola hobe.
- Lekha code manei chola code na, ar chola code manei fast code na.
  Ekta feature parity te tokhon e count hobe jokhon verified, ar speed
  claim tokhon e count hobe jokhon measured.
- Benchmark jodi dekhay ei clone slow — kono ekta workload e hok, ba
  shob gulotei hok — shei result tai publish hobe, workload er naam
  shoho. Shoth bhabe hara upokari; eta dekhiye dey thik kon loop,
  algorithm, ba missing language feature ta er pore fix korte hobe.
  Subidha moto corpus bechhe niye jeta mulyohin.

Tai: kothao jodi poro pirbaba-ripgrep "ripgrep er cheye fast", kintu
pashe reproducible measurement nai, shetake documentation er bug dhore
report koro.

### Shurute slow hote pare keno?

Step 1 clone er khetre shoth expectation:

- Reference ripgrep ekta mature, heavily optimised program. Er search
  strategy gulor pichone bochorer por bochor kaj ache (literal
  prefiltering, SIMD acceleration, parallel directory walking, memory
  mapping, ignore-rule handling). First-step clone shetar ekta subset
  implement kore, ekta notun language e, jar optimiser o notun.
- Search tool er dorkari kichu standard-library piece — jemon directory
  reading, regex engine, memory mapping — Pirbaba te ekhon known gap.
  Tai ei project ke shegulo banate ba workaround korte hocche.
  Workaround kokhonoi shobcheye fast path hoy na.
- Sequence e correctness ar parity age. Bhul match ferot deya search
  optimise kore labh nai. Speed er kaj hobe measured hotspot dhore,
  onuman dhore na.

Egulo age theke banano ojuhot na; egulo shei list ja benchmark ek ek
kore ber kore anbe bole asha kora hocche.

### Pore fast hote pare kivabe?

Shudhu measured karone: naam deya workload er jonno bhalo algorithm,
Pirbaba compiler er aro tight kore compile korte shekha hot loop,
missing standard-library piece er fast form e asha, ba jekhane workload
asholei labh pay shekhane parallelism. Prottek emon change er sathe ek e
corpus e before/after number thaka uchit. Number na norle, source e
jotoi sundor laguk, sheta speed improvement na.

### Ei project er licence ki?

**Owner er choice ekhono pending.** pirbaba-ripgrep er jonno ekhono kono
licence bechhe neya hoy nai, ar konotai dhore neya uchit na.

Owner licence bechhe niye repository te licence file jog na kora
porjonto:

- Reference tool ekta licence use kore bole (niche dekho) ei code ke
  MIT, Unlicense, ba onno kono nirdishto licence er under e dhoro na.
  Reference project er licence reference project er code ke cover kore;
  eta nije theke ei project er licence thik kore dey na.
- Ei code reuse, redistribute, ba er upor build korte chaile age owner
  ke jiggesh koro.
- Choice hoye gele, ei FAQ ar repository shoja-shoji sheta bolbe,
  licence er text repo te shoho.

### Original ripgrep ke credit deya hocche kivabe?

Ei project ache karon ripgrep ache. Eta reference tool er behaviour
study kore, er sathe parity r lokkho niye banano ekta clone, ar original
design, behaviour, ar performance bar er credit ripgrep project ar er
contributor der e.

Reference ripgrep dual-licensed: **MIT licence** ar **Unlicense** —
original er user jekono ekta bechhe nite pare. Ei dual licence original
ripgrep code er khetre projojjo. Reference project theke kono material
kokhono ei repository te copy ba adapt kora hole, sheta shohoj bhabe
chinnito thakbe ar tar original MIT/Unlicense terms ar notice shoho
rakha hobe; ei project er nijer licence decision (upore) owner er jonno
alada proshno.

Ajkei mature, full-featured tool chaile original ripgrep use koro. Ei
clone apatoto ekta language proving ground, ja or biporite measure kora
hocche.

### Eta ki ripgrep project er sathe affiliated?

Na. pirbaba-ripgrep ekta independent clone ar learning/dogfooding
project. Eta ripgrep project er banano na, tader endorsed na, tader
sathe affiliated o na. Naam ta shudhu bole eta ki clone kore ar ki diye
lekha — er beshi kichu na.

### Ki ashole kaj kore, bujhbo kivabe?

Ei FAQ ke na, parity matrix ar test/CI verdict ke biswas koro. Parity
documentation feature dhore dhore likhe rakhe ki reference er sathe
mile, ki subset, ar ki nai. Lekha kintu verified na, emon feature ke
unverified bola hobe. Docs ar binary r moddhe mil na thakle, binary r
measured behaviour tai thik, ar docs tai bug.
