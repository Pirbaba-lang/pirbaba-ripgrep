# pirbaba-ripgrep

A [ripgrep](https://github.com/BurntSushi/ripgrep) clone written in
**Pirbaba (Banglish)** — dogfooding the Pirbaba language on a real,
speed-critical tool. Every problem faced is logged in
[docs/PIRBABA_PROBLEMS.md](docs/PIRBABA_PROBLEMS.md) and sent to the
Pirbaba creator chat for fixing there.

## Status (Step 4, honest)

Step 4 adds `--engine`, `--generate` (bash/zsh/fish completions + man),
`--hyperlink-format` and a real `--trim` to the binary; PCRE2 FFI, full
Unicode, true streaming and SIMD are model-only (84 `st4_*` modules).
CI run 50592784314 (Pirbaba 0.11.0): rg_diff 122/122, Step 4 rg-diff
16/16, cases 60+80+37, selftests 40+81+84. Speed vs rg 15.1.0 measured
6.00x slower small corpus, 26.45x large (docs/BENCH.md).

## Step 3 base

Working subset, CI-verified only (no local-build claims). Step 3
("Sob" = all remaining) adds, on top of Step 2:

- Parallel search `-j/--threads` (per-worker state clone, capture
  buffers, deterministic sorted merge), mmap for files >= 1 MiB via
  raw syscall, whole-file read otherwise.
- Types `-t/-T`, `--type-list`, `--type-add` (incl. `include:`),
  `--type-clear`; subset registry (~40 types), unknown type = error.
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
- `-P/--pcre2`: accepted; lookaround/backreferences error exit 2
  "PCRE2 unavailable" — not faked (R17). Other patterns run on the
  built-in engine.

Honest limits: subset type registry, capture-span subset, Unicode
subset (ASCII + Latin-1 + word bytes), JSON elapsed/bytes_printed
zeroed, explicit binary files print matching lines (rg prints a
notice), no shell completions/man parity. See
[docs/PARITY.md](docs/PARITY.md). Speed vs reference `rg` is measured
in CI bench, reported as a ratio — no parity claim beyond the
measured number.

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

Step 4: --engine/--generate/--hyperlink-format/real --trim in binary; completions+man in repo; 84 st4 model modules in CI. PCRE2/Unicode/streaming/SIMD model-only, -P lookaround honest exit 2. See docs/PARITY.md Step 4 status.
