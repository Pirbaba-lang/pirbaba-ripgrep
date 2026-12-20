# Release checklist — fresh install only

Scope: prove a new user can install and run the release from a clean
environment. Parity, speed, and step gates live in `PARITY.md`,
`BENCH.md`, and `gate-ledger.md` — do not re-litigate them here.
Any unchecked box = not releasable. Record OS/arch, Pirbaba version,
and the exact artifact/checksum tested beside the release notes.

## 1. Clean environment

- [ ] Fresh machine/container or empty temp `HOME`; no prior
      `pirbaba-ripgrep`/`prg` on `PATH`, no build artifacts reused.
- [ ] `RIPGREP_CONFIG_PATH` and shell aliases/functions for `prg`
      unset; default shell config only.
- [ ] Install the pinned Pirbaba release per `README.md`; record its
      version. Verify the published checksum if one is provided.
- [ ] Build from a pristine copy of the release source:
      `pirbaba build src/main.prr pirbaba-ripgrep` succeeds with no
      edits, no network fetches beyond the Pirbaba install itself.

## 2. Installed binary stands alone

- [ ] Copy only the binary into an empty prefix on `PATH`; run it
      from an unrelated directory, by name (not `./` path).
- [ ] It still works after the source tree is renamed/removed —
      no runtime dependence on repo files or Pirbaba std sources.
- [ ] File is executable by a non-root user; no leftover files
      outside the chosen prefix.

## 3. First-run smoke (exact exit codes)

- [ ] `--help` and `-h`: usage on stdout, nothing on stderr, exit 0.
- [ ] `--version` and `-V`: exit 0; version matches the release tag,
      `README.md`, and `man/prg.1` (no stale step label).
- [ ] `--selftest` passes on the installed binary.
- [ ] Match: `prg -n needle <dir>` prints the line, exit 0.
- [ ] No match: prints nothing, exit 1.
- [ ] Bad flag / bad regex: error on stderr naming the problem,
      exit 2 — never a crash, hang, or silent success.
- [ ] Stdin: `printf 'needle\n' | prg needle` matches, exit 0.
- [ ] No-argument run does not hang waiting on a terminal.

## 4. Completions and man page

- [ ] `--generate complete-bash|complete-zsh|complete-fish|man`
      each exit 0 and emit non-empty output matching the shipped
      `completions/` files and `man/prg.1`.
- [ ] In a fresh shell with the completion installed, tab-completion
      actually offers flags for `prg` (test it, don't just source it).
- [ ] `man prg` (or `man ./man/prg.1`) renders without groff errors
      and documents only flags the binary accepts.

## 5. Reinstall / removal

- [ ] Installing again over the same prefix succeeds and the smoke
      checks above still pass (idempotent upgrade path).
- [ ] Removing the binary, completions, and man page leaves the
      shell working and no broken `PATH`/completion references.
