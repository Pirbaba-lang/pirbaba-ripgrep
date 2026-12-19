# pirbaba-ripgrep

A [ripgrep](https://github.com/BurntSushi/ripgrep) clone written in
**Pirbaba (Banglish)** — dogfooding the Pirbaba language on a real,
speed-critical tool. Every problem faced is logged in
[docs/PIRBABA_PROBLEMS.md](docs/PIRBABA_PROBLEMS.md) and sent to the
Pirbaba creator chat for fixing there.

## Status (Step 2, honest)

Working subset, CI-verified only (no local-build claims):

- Regex search via a Thompson NFA engine written in Pirbaba
  (`src/rx_engine.prr`): literals, `. * + ? {m,n}`, classes, `^ $`,
  alternation, groups, `\d \w \s \D \W \S \b`. No backrefs,
  no lookahead — see [docs/REGEX_SUBSET.md](docs/REGEX_SUBSET.md).
- Literal search (`-F`, Boyer-Moore-Horspool with prebuilt table),
  required-literal prefilter for regex, buffered output.
- Flags: `-n -i -S -F -c -l -w -x -v -o`, context `-A/-B/-C`,
  `-m/--max-count`, `-g/--glob`, `--hidden`, `--no-ignore`,
  `--follow` (symlink loop protection), `--help`, `--selftest`,
  exit codes 0/1/2.
- Recursive directory search via raw `getdents64` syscall (Pirbaba std
  has no directory listing yet), `.gitignore`/`.ignore` respected
  (negation, dir patterns, nested), hidden + binary skipped by
  default, paths sorted (quicksort). Explicit files searched even
  if binary/hidden/ignored.
- Stdin search when no path is given; `-` path reads stdin.

Not yet: type filters (`-t`), replace, parallel search, mmap,
PCRE2, JSON output, colour, `--sort` variants. `-o` spans are
leftmost-longest subset (rg is leftmost-first). See
[docs/PARITY.md](docs/PARITY.md) and [docs/ROADMAP.md](docs/ROADMAP.md).
Speed vs reference `rg` is measured in CI bench, reported as a ratio —
no parity claim beyond the measured number.

## Build

Install Pirbaba (latest release), then:

```sh
curl -fsSL https://raw.githubusercontent.com/turjaun985123/pirbaba-lang/main/install.sh | sh
pirbaba build src/main.prr pirbaba-ripgrep
./pirbaba-ripgrep -n needle tests/corpus
./pirbaba-ripgrep --selftest
```

## License

Not chosen yet — owner's choice pending. Reference ripgrep is
MIT/Unlicense; this is a clean-room-style clone written from its
documented behavior, no ripgrep source copied.
