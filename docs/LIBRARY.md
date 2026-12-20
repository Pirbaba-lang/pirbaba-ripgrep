# pirbaba-ripgrep as a reusable library

`src/ripgrep_lib.prr` is a library facade over the ripgrep core
modules. A consumer program does `byabohar ripgrep_lib;` and calls a
small `lekha`-level API instead of the core's raw
`(address, length)` pairs. Every facade function delegates to a real
core function — there is no reimplemented matching logic in the
facade.

## Usage

```pirbaba
byabohar alloc;
byabohar io;
byabohar string;
byabohar ripgrep_lib;

kaj mul() -> songkhya {
    onirapod {
        jodi rg_glob_match("*.prr", "main.prr") == 1 {
            dhoro n: songkhya = rg_print_match("src/main.prr", 42, "hello ripgrep world");
            ferot 0;
        }
        ferot 1;
    }
}
```

A complete, runnable consumer is `examples/consumer.prr`. Build and
run it the way CI does:

```sh
PIRBABA_BIN=/path/to/pirbaba sh scripts/verify_library.sh
# or: sh scripts/verify_library.sh /path/to/pirbaba
```

The script copies `examples/consumer.prr` into `src/` for the build
(the compiler resolves `byabohar` modules from the directory of the
file being built — the same pattern `scripts/check_modules.sh`
uses), runs the result, asserts the exact output lines and exit
code, removes the copy, and prints `LIBRARY CONSUMER OK 8/8`.

Expected consumer output:

```
glob:1
ignore:1
literal:6
regex:1
byte:2
selftest:1
src/main.prr:42:hello ripgrep world
```

## API

Conventions: text/pattern/path arguments are `&lekha`; `icase == 1`
folds ASCII case; match predicates return `1`/`0`; index searches
return the first match index or `-1`; `rg_regex_search` returns `-1`
when the pattern does not compile. The compiled regex program is
freed inside the facade — the caller owns nothing.

| English | Banglish alias | Delegates to | Returns |
| --- | --- | --- | --- |
| `rg_literal_search(text, pat, icase)` | `khonjo_literal` | `literal.prr` `lit_search` (BMH) | first index, `-1` absent, `0` empty pattern |
| `rg_regex_search(text, pat, icase)` | `khonjo_regex` | `rx_engine.prr` `rx_compile` + `rx_search` | `1` match, `0` no match, `-1` bad pattern |
| `rg_find_byte(text, byte)` | `bait_khonjo` | `memchr_scan.prr` `memchr_find` (SWAR) | first index, `-1` absent |
| `rg_line_matches_literal(line, pat, icase)` | `line_mile_literal` | `rg_literal_search` | `1`/`0` |
| `rg_line_matches_regex(line, pat, icase)` | `line_mile_regex` | `rg_regex_search` | `1`/`0`/`-1` bad pattern |
| `rg_glob_match(pat, name)` | `glob_mile` | `glob.prr` `glob_match` | `1`/`0` whole-name match |
| `rg_ignore_match(pat, path, isdir)` | `upekkha_mile` | `ignore.prr` `ignore_match` | `1` ignored, `0` not |
| `rg_first_line_len(text)` | `prothom_line_doirgho` | `line.prr` `line_len_at` | bytes excluding `\n` and one trailing `\r` |
| `rg_next_line_offset(text, pos)` | `porer_line_shuru` | `line.prr` `line_next_pos` | offset of next line, or text length |
| `rg_format_match(out, path, lineno, line_ptr, line_len)` | `match_sajao` | facade formatting | bytes written for `path:lineno:line\n` (`lineno <= 0` omits the number), caller buffer must hold path+line+32 (6-arg-word cap, no outcap param); `-1` on null buffer |
| `rg_print_match(path, lineno, line)` | `match_chhapao` | `rg_format_match` + `iobuf.prr` `bahir_lekho` | bytes written to stdout, `-1` on failure |
| `ripgrep_lib_selftest()` | `ripgrep_lib_nijporikkha` | all of the above | `1` every assertion held, `0` otherwise |

The selftest asserts real behaviour, not presence: glob hit/miss and
`*` not crossing `/`, ignore hit/miss and directory-only patterns,
literal hit index/miss/case-fold, regex hit/miss/uncompilable
pattern, byte scan, line length/offset (LF and CRLF), and the exact
printer format bytes including the null-buffer `-1`.

## Honest limits

- **Two consumption paths.** (1) Source-module: the consumer build
  needs `ripgrep_lib.prr` plus the modules it uses (`glob`,
  `ignore`, `literal`, `line`, `rx_engine`, `memchr_scan`, `iobuf`)
  resolvable from the same directory as the consumer file
  (`scripts/verify_library.sh`). (2) Prebuilt package: `pirbaba.toml`
  publishes `ripgrep_lib` 0.7.0 with entry `src/lib.prr` (glob /
  ignore / literal subset, same names); `pirbaba publish --prebuilt`
  stores a `.prlib` and a consumer `pirbaba add`s it and links the
  prebuilt object without recompiling library source on exact
  target/ABI/compiler match (`scripts/verify_prlib.sh`, CI proof).
  Mismatch falls back to source; source always ships with the
  package. Until CI is green on this commit, both paths are
  unverified.
- **Bangla-script identifiers are not used.** No file in `src/` uses
  a Bangla-script identifier, and whether the language accepts one
  cannot be verified without a build, so the Bangla side of the
  1:1:1 API is the Banglish alias column above. If Bangla-script
  identifiers are proven, aliases can be added without changing the
  English or Banglish names.
- **Subset semantics are the core's semantics.** Glob, ignore and
  regex behaviour (including what they deliberately do not support —
  e.g. ignore negation ordering stays the caller's job, regex is the
  `rx_engine.prr` subset) are exactly the core modules' documented
  rules; the facade adds no features and hides no gaps.
- **No streaming/file API yet.** The facade searches in-memory
  `lekha` text. Walking directories, reading files, and the CLI's
  flag surface stay in `main.prr` and are not part of this library
  slice.
- **Verification is CI's job.** `scripts/verify_library.sh` is
  written to run in CI with `$PIRBABA_BIN` (or `$1`); it has not
  been run locally, per this repo's CI-only rule. Until CI runs it,
  the consumer build is unverified.
