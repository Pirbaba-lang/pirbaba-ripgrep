# pirbaba-ripgrep

A [ripgrep](https://github.com/BurntSushi/ripgrep) clone written in
**Pirbaba (Banglish)** — dogfooding the Pirbaba language on a real,
speed-critical tool. Every problem faced is logged in
[docs/PIRBABA_PROBLEMS.md](docs/PIRBABA_PROBLEMS.md) and sent to the
Pirbaba creator chat for fixing there.
## Status (Step 14, CI green 51039513591, commit b3a1fbb)
SMP historic/modern word table (300 ranges, Unicode 15.0
Word), incremental Pike frontier (live clist state, no
candidate rescan), PCRE2 PARTIAL_HARD frontier streaming
(unbounded -U lookahead/backref, geometric refill,
lookbehind/\G/\K/verb mmap fallback). Gate verify_step14 19/19, step13 34/34, step12 64/64,
test cases 60/60, PRLIB consumer OK, Python zero.
Bench default-vs-rg 1.60/5.08/3.54/2.27x slower
(-j1 large 9.45x; earlier Step 14 runs 2.14/5.53/
3.94/2.71x and 1.71/4.73/3.60/2.62x, variance
real, no improvement claim). Step 15 CI green 51048724823 commit cb700b8: CI pins released
Pirbaba 0.13.0 exact (SIMD memchr now in the pinned compiler;
bench 3.75/4.19/3.24/2.60x slower, mixed vs Step 14). Version 0.15.0. 0.13.1 re-pin CI green 51079287244 commit aea18a7: bench 3.83/4.25/3.15/2.42x slower, -j1 5.38x, mixed/flat; PROBE R30 PASS, PROBE R31 PASS. Version 0.15.1. Step 16 CI green 51083625171 commit a93a321: BMP word exact, R30/R31 workaround removed, tagged Pike frontier, SIMD threshold 64 tried+rejected; bench 3.62/3.92/3.07/2.69x slower, -j1 5.14x, mixed. Version 0.16.0. Step 17 CI green 51116773663 commit 41e1f5d: SIMD hybrid probed+rejected by microbench (SIMD-whole fastest), startup clone/AST shrink, tentative Pike queue+shadow promotion; bench 3.14/3.35/2.89/2.38x slower, -j1 5.00x, mixed variance. Version 0.17.0. Step 18 CI green 51133953269 commit 262bc44: aa taint exemption (interval+drop) + batch drain + linked queue, bytes-aware auto spawn, AST lazy-grow + prog shrink; aa 35k 1481ms (age 20-32s), bench 1.86/2.57/2.07/1.50x slower, -j1 5.15x, variance real. Version 0.18.0. Step 19 CI green 51138881064 commit 72a9aad: worker self clone+setup parallel, capture merge zero-copy adopt, dyn generic continuation chain (reserve 24576, exact shrink); PCRE2 parallel segfault R35, sequential dispatch; bench 2.00/3.07/2.33/1.62x slower, -j1 6.00x, variance real, improvement claim na. Version 0.19.0.

## Status (Step 13, CI green 51030002142, commit d7803a2)
Word table expansion (~380 ranges, Unicode 15.0 subset),
\d\D\s\S unicode Nd/White_Space, PCRE2 (*ANYCRLF) +
always MULTILINE (lone-CR divergence fixed), builtin
unbounded -U frontier streaming exact (PCRE2 unbounded
mmap fallback). Gate scripts/verify_step13.sh 34/34,
step12 64/64, Python zero. SIMD still blocked
(released Pirbaba 0.12.0; 0.13 unreleased). Version
0.13.0. Bench default-vs-rg (4-core CI): small 3.00x,
large 5.25x, regex 4.00x, no-match 2.86x slower
(same-code first run 1.80/4.46/3.38/2.25x; CI variance,
docs/BENCH.md).


## Status (Step 12, CI green 51026813256, commit 1777d19)
CRLF engine semantics (--crlf/(?R) scoped, plain vs crlf
$/^/dot), -U -F -w/-x validation, unicode word table
neighbours + \w consumption (op25), POSIX ASCII-only,
PCRE2 unicode-always/MULTILINE/(*CRLF) + PCRE2 -U buffered
fix, exact bounded-window -U regex/PCRE2 streaming
(unbounded/lookaround mmap fallback, identical output).
Gate scripts/verify_step12.sh 64/64, word 97/97. SIMD
still blocked (released Pirbaba 0.12.0; 0.13 unreleased).
Version 0.12.0. Bench default-vs-rg (4-core CI): small
1.60x, large 4.58x, regex 3.82x, no-match 2.27x slower
(docs/BENCH.md).

## Status (Step 11, CI green 50987406575, commit 85e6edb)

Python zero (sh runners, CI gate), first-byte-set regex
skip, unicode byte mode + grapheme preview + folding
depth, types 49 -> 208, streaming residue (-o, passthru,
stop-on-nonmatch, multi-pattern, UTF-16) wired; regex/
PCRE2 multiline stays honest fallback. fix7: `-w` is the
rg half-boundary neighbour rule (engine assertion states,
PCRE2 lookarounds), `-x` exact whole-line, `-w`/`-x`
last-wins, empty-pattern semantics, plain-mode CR is part
of the line (`--crlf` strips CR-before-LF only);
verify_word 97/97. SIMD still blocked (released Pirbaba
0.12.0; 0.13 unreleased). Version 0.11.0. Bench
default-vs-rg (4-core CI): small 1.60x, large 4.73x,
regex 3.90x, no-match 2.30x slower (docs/BENCH.md).

## Status (Step 10, CI green 50976732233, commit 357386d)

Default threads are now auto (version 0.10.0, binary +
library), built with released Pirbaba 0.12.0: no `-j` (or
`-j0`) means automatic parallelism — fewer than 8 files
stays sequential, otherwise workers = min(cpu_count,
file_count/4), and fewer than 2 workers stays sequential.
Explicit `-j1` forces single-threaded, `-jN` forces N
workers. `--files`, stdin, single-file and `-q` searches
never spawn workers. Output merge stays deterministic
sorted order, so parallelism changes speed only. Bench
default-vs-rg (4-core CI): small 1.67x, large 5.23x,
regex 3.77x, no-match 2.90x slower than rg (Step 9
single-thread default: 2.57/9.33/6.75/4.92x; variance and
`-j1` baseline in docs/BENCH.md).

## Status (Step 9, CI green 50729347099, commit 6077b07)

Speed depth 2 on Pirbaba 0.11.0, version 0.9.0:
candidate-line iteration, prefix-anchored regex verify,
long-needle SWAR scan, Horspool skip precompute. Bench vs
rg 15.1.0: small 2.57x, large 9.33x, regex 6.75x, no-match
4.92x slower (Step 8 was 3.57/15.57/12.07/14.71x; absolute
ms in docs/BENCH.md). Candidate gate 22/22, all Step 8
gates still green. No SIMD yet (R32 with the creator).

## Status (Step 8, CI green 50725975741)

Step 5 (CI green run 50604973154, Pirbaba 0.11.0) wired the memchr
prefilter, Latin-1 folding and module-level std APIs into the binary:
rg_diff 122/122 + wired 41/41, bench 6.20x slower small corpus,
26.82x large. Step 6 (CI green run 50622381295, commit 600ac7f,
Pirbaba 0.11.0, vs rg 15.1.0) adds real PCRE2 execution via dlopen
(lookahead/backreference 21/21), Greek/Cyrillic Unicode folding
(35/35), true streaming plain mode for files >=16MiB, env/TTY std
API, SWAR line scan and binary-notice parity: rg_diff 122/122 +
wired 41/41 + mainpath 51/51. Speed measured 5.71x slower small,
28.62x large, 29.14x regex, 8.91x no-match — no improvement claimed
(docs/BENCH.md).

Honest Step 6 limits: flag surface ~117/190; main walk/stat still
raw syscall (32 sites), SIGPIPE ignore not wired; streaming only
plain mode >=16MiB with known defects (byte-offset wrong after first
chunk, `-q`/`-m`/`-l` scan to EOF, stats matches not updated, read
error = EOF); SIMD main scan not beyond memchr prefilter + line
scan; `--pcre2-version` refused exit 2. Step 7 (streaming defect
fixes, reusable library, walk/stat std API + SIGPIPE, wider flag
surface, speed/SIMD, docs fold) is in the current push, **unverified**
until CI is green on the exact commit.

## Step 3 base

Working subset, CI-verified only (no local-build claims). Step 3
("Sob" = all remaining) adds, on top of Step 2:

- Parallel search `-j/--threads` (per-worker state clone, capture
  buffers, deterministic sorted merge), mmap for files >= 1 MiB via
  raw syscall, whole-file read otherwise.
- Types `-t/-T`, `--type-list`, `--type-add` (incl. `include:`),
  `--type-clear`; registry (208 types: rg 203 + 5 extension), unknown type = error.
- Replace `-r` with `$0`, `$1`..`$9`, `${name}`, `$$` (capture spans
  via sequential subpattern re-match subset, documented).
- `--json` begin/match/context/end/summary event stream.
- `--sort/--sortr` path/none/modified/accessed/created, `--files`,
  `--column`, `-b/--byte-offset`, `--count-matches`,
  `--files-without-match`, `--vimgrep`, `--heading`, `-H/-I`.
- `-e` multiple patterns, `-f` pattern file, `--color/--colors`,
  `--max-columns`, `--max-filesize`, `--max-depth`, `-q`, `--null`.
- Regex: POSIX classes `[:alpha:]`/`[:^alpha:]`, `\b \B \A \z`,
  inline flags `(?i) (?s) (?m) (?x) (?-i)`, `(?:...)`, named groups
  `(?P<name>...)`/`(?<name>...)`, lazy quantifiers, leftmost-first
  `-o` spans, `\p{L}`/`\p{N}` subset, Latin-1 case folding subset.
- `-U/--multiline`, `--multiline-dotall`, `--crlf` (accepted).
- Global gitignore (XDG), `.git/info/exclude`, parent-dir ignores
  (absolute roots), `--no-require-git`, `--no-ignore-*` variants,
  `--ignore-file`, flag precedence last-wins (`-i/-S/-s`, output modes).
- `-a/--text`, `--binary`, `-z/--search-zip`, `--pre/--pre-glob`
  (fork/exec), `--encoding` utf-16le/be + BOM auto, `--stats`,
  config file via `RIPGREP_CONFIG_PATH` + `--no-config`.
- `-P/--pcre2`: accepted; at Step 3 lookaround/backreferences errored
  exit 2 "PCRE2 unavailable" — not faked (R17). Superseded by Step 6:
  real PCRE2 execution via dlopen (see Status). Other patterns run on
  the built-in engine.

Honest limits (Step 3 base; Step 6 status above supersedes where
named): subset type registry, capture-span subset, Unicode subset
(ASCII + Latin-1 + word bytes; Greek/Cyrillic folding added Step 6),
JSON elapsed/bytes_printed zeroed, binary-notice parity landed
Step 6. See
[docs/PARITY.md](docs/PARITY.md). Speed vs reference `rg` is measured
in CI bench, reported as a ratio — no parity claim beyond the
measured number.

## Build

Install Pirbaba (latest release), then:

```sh
curl -fsSL https://raw.githubusercontent.com/Pirbaba-lang/pirbaba-lang/main/install.sh | sh
pirbaba build src/main.prr pirbaba-ripgrep
./pirbaba-ripgrep -n needle tests/corpus
./pirbaba-ripgrep --selftest
```

## License

Not chosen yet — owner's choice pending. Reference ripgrep is
MIT/Unlicense; this is a clean-room-style clone written from its
documented behavior, no ripgrep source copied.

Step 6: real PCRE2 via dlopen, Greek/Cyrillic folding, plain-mode streaming >=16MiB, env/TTY std API, SWAR line scan, binary-notice parity in binary (CI green 50622381295). Flag surface ~117/190, SIMD not beyond memchr + line scan. Step 7 CI green (50676825733, 5f3faa2): streaming fixes, reusable library + .prlib proof, flags ~172/194, bench mixed 6.00/25.65/28.12/7.60x slower. See docs/PARITY.md Step 6/7 status.

Step 8 CI green (50725975741, 6f5c6d5, Pirbaba 0.11.0): glob 80/80, trim 82/82, types 56/56, flags 190/194 + 4 named refusals, streaming context/JSON/count-matches 50/50, library 0.8.0 prlib proof. Bench mixed 3.57/15.57/12.07/14.71x slower than rg. See docs/PARITY.md Step 8 status. Step 20 CI green 51221912407 commit 4c26d05: rarest-byte anchor, literal VM skip, PCRE2 candidate prefilter (sequential, R35), plain-print fast path; bench median 1.14/1.50/1.58/1.60x slower, -j1 29ms (Step 19 90ms), symmetric -j1 1.81x, variance real. Version 0.20.0. Step 21 CI green 51224689484 commit a43cf67: pair check (pair SWAR scan bench-e rejected), SWAR back-scan, open+fstat per-file; bench median 1.38/1.60/1.62/1.71x slower, -j1 38ms, symmetric 1.41x, mixed variance. Version 0.21.0. Step 22 CI green 51249991735 commit 6cd5d59: ignore mask listing, paths adopt, size cache + raw auto stat, pair-scan density probe; first-set SIMD hang-e revert (SWAR); bench median 1.33/1.13/1.36/1.42x slower, -j1 28ms, symmetric 1.17x, variance real. Version 0.22.0. Step 23 CI green 51258868755 commit f282ec2: alternation required-literal prefilter + next-hit cache + alt_exact span, span first-set skip, SWAR 32B unroll; first_set 2514ms theke 209-411ms, nomatch 965ms theke 44-71ms (runner variance), headline bench 1.25/1.50/1.53/1.53x slower, count/span alt ekhono fank. Version 0.23.0. Step 24 CI green 51262205077 commit 33201cc: alt branch-hit span, candidate count cache dedup, complex branch required-run gate, plain -o print; count 627-1225ms theke 173-219ms, span 737-805ms output-bound, complex 2268-3455ms VM fank, headline bench 1.43/1.40/1.38/1.43x slower variance real. Version 0.24.0. Step 25 CI green 51265600160 commit bcc91da: complex branch-anchored verify + span prefix-cache batching; complex 2268-3455ms theke 661ms, span 788ms flat output-bound, complex count/span 1592/1699ms fank, headline bench 1.14/1.36/1.40/1.46x slower variance real. Version 0.25.0. Step 26 CI green 51270788344 commit 92b840f: per-branch kind pure zero-VM + suffix proof, prefix-interval frontier, occurrence hit cache; complex 661ms theke 272ms, span 1699 theke 738ms, count 1592 theke 658ms, interval 13613ms fank, headline bench 1.50/1.33/1.31/1.45x slower variance real. Version 0.26.0. Step 27 CI green 51280197832 commit 3776d25: class-skip root fix (discriminator interval 15502/count 15321/nomatch 15469/dot 393ms, print na VM-i root), run-choice scoring, anchored definitive span seed, cache epoch; interval 372ms, span 32236 theke 2796ms, headline bench 1.29/1.33/1.47/1.43x slower variance real. Version 0.27.0. Step 28 CI green 51299714195 commit 33b2067: zero-VM prefix descriptor (bounded ASCII atom+run, greedy/lazy DP), runchoice_the VM skip, single-pattern alt table, span prefix/plain cache; verify_step28 52/52, headline bench 1.38/1.50/1.53/1.53x slower variance real, interval line/count desc scan ekhono fank. Version 0.28.0.
