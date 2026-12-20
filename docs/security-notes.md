# Security notes

Scope: `pirbaba-ripgrep` searching untrusted trees, patterns, and config.
This is a threat-model note, not an audit verdict; no guarantee below is
claimed verified unless a test or CI run named elsewhere proves it.

## Trust boundaries

- **Pattern and flags are code-like input.** A caller who controls them
  controls what is read and printed. Never splice untrusted text into a
  shell command line; pass argv directly, and use `--` before a pattern
  or path that could start with `-`.
- **Config is code-like input.** `RIPGREP_CONFIG_PATH` can add flags
  (potentially including preprocessor/hyperlink options). Only point it
  at files the invoking user owns; use `--no-config` in scripts and CI
  for reproducibility. Do not honour config found inside a searched tree.
- **Searched tree is untrusted data.** Filenames, file contents, ignore
  files, symlinks, and `.git` metadata may be attacker-controlled.
  Matches printed to a terminal can carry ANSI/control bytes from file
  content or filenames — pipe through a sanitiser, or use `--json` /
  `--null`-style delimited output, when displaying untrusted results.
- **Ignore files affect disclosure, not just noise.** `.gitignore`,
  global excludes, and `--ignore-file` decide what is skipped. A hostile
  tree can hide files from a search; for audits use the `--no-ignore*`
  / `--hidden` variants deliberately and state which were used.

## Execution surfaces — highest risk

- `--pre <cmd>` (and `--pre-glob`) runs an external program per file.
  Treat `<cmd>` as fully trusted code: never take it from config, a
  searched tree, or untrusted input. It inherits the environment and
  the invoking user's privileges; there is no sandbox.
- `-z/--search-zip` similarly delegates decompression to external
  tools. Same rule: trusted tools only, and expect decompression bombs
  (small archive, huge output) to cost time/memory.
- `--hyperlink-format` embeds paths into terminal hyperlink escapes.
  A crafted filename/format could break out of the intended link;
  do not enable it for untrusted trees or untrusted format strings.
- `--generate` writes completions/man text: review before installing
  into a shell startup path, as with any generated shell code.

## Filesystem hazards

- Symlinks: following links (`-L/--follow`) can escape the intended
  root and read outside it, and link loops must not hang the walk.
  Default (no-follow) is the safer audit posture; if following, bound
  it with `--max-depth` and expect out-of-tree reads.
- Special files: FIFOs, devices, and sockets can block or stream
  forever. Search regular files; treat an explicit special-file path
  argument as an operator decision, not a default.
- Races (TOCTOU): a tree being mutated during search can swap a file
  for a symlink between listing and reading. Results are a snapshot,
  not proof of what was on disk at any single instant.
- Permissions: unreadable files/directories should be reported or
  skipped per flags, never silently treated as "no match" in an audit.
  Running as root defeats ignore/permission expectations — don't.
- Resource exhaustion: huge files, very long lines, binary blobs, and
  deep trees cost memory/time. Bound with `--max-filesize`,
  `--max-columns`, `--max-count`, and `--max-depth` where relevant;
  whole-file/mmap reads mean file size is a memory input.

## Regex hazards

- Catastrophic backtracking: the built-in engine is a subset engine,
  not a linear-time guarantee for every pattern. Untrusted patterns
  are a denial-of-service input; time-box searches over untrusted
  patterns and prefer fixed-string search (`-F`) when possible.
- `-P/--pcre2` lookaround/backreferences currently error out (exit 2,
  "PCRE2 unavailable") rather than running — do not paper over that
  error in scripts; a silent fallback would change match semantics.
- Case folding / Unicode handling is a documented subset (ASCII +
  Latin-1); do not rely on it for security filtering (e.g. blocklists)
  where a missed fold variant is a bypass.

## Output and privacy

- Matches can contain secrets from the searched tree. Treat output,
  `--json` streams, and CI logs of a search as sensitive as the tree.
- `--files` / `--files-with-matches` leak names and existence even
  when contents are withheld.
- Binary detection is a heuristic, not a classification guarantee;
  `--text`/`-a` forces printing binary content, control bytes included.

## Safe defaults for scripts / CI

```sh
pirbaba-ripgrep --no-config --max-depth 32 --max-filesize 10M \
  -F -- "$needle" "$root"
```

Add `--no-ignore --hidden` only for deliberate audits, `-L` only when
escaping `$root` via symlinks is acceptable, and never add `--pre`,
`-z`, or `--hyperlink-format` from untrusted input.

## Known non-goals / open items

- No sandboxing of `--pre`/decompressors, no privilege dropping.
- No guarantee against regex DoS from hostile patterns.
- No redaction of secrets in matches.
- Fresh-install and real-tree behaviour are the owner's verdict gate;
  green CI alone is not a security claim.
