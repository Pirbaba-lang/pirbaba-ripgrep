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
code, removes the copy, and prints `LIBRARY CONSUMER OK 11/11`.

Expected consumer output:

```
glob:1
ignore:1
literal:6
regex:1
byte:2
class:1
count:3
bangla:1
selftest:1
src/main.prr:42:hello ripgrep world
```

## API

Conventions: text/pattern/path arguments are `&lekha`; `icase == 1`
folds ASCII case; match predicates return `1`/`0`; index searches
return the first match index or `-1`; `rg_regex_search` returns `-1`
when the pattern does not compile. The compiled regex program is
freed inside the facade — the caller owns nothing.

| English | Banglish alias | Bangla alias | Delegates to | Returns |
| --- | --- | --- | --- | --- |
| `rg_literal_search(text, pat, icase)` | `khonjo_literal` | `আক্ষরিক_খোঁজো` | `literal.prr` `lit_search` (BMH) | first index, `-1` absent, `0` empty pattern |
| `rg_regex_search(text, pat, icase)` | `khonjo_regex` | `রেজেক্স_খোঁজো` | `rx_engine.prr` `rx_compile` + `rx_search` | `1` match, `0` no match, `-1` bad pattern |
| `rg_find_byte(text, byte)` | `bait_khonjo` | `বাইট_খোঁজো` | `memchr_scan.prr` `memchr_find` (SWAR) | first index, `-1` absent |
| `rg_line_matches_literal(line, pat, icase)` | `line_mile_literal` | `লাইন_মিলে_আক্ষরিক` | `rg_literal_search` | `1`/`0` |
| `rg_line_matches_regex(line, pat, icase)` | `line_mile_regex` | `লাইন_মিলে_রেজেক্স` | `rg_regex_search` | `1`/`0`/`-1` bad pattern |
| `rg_literal_count(text, pat, icase)` | `literal_gono` | `আক্ষরিক_গোনো` | repeated `lit_search` on suffix | non-overlapping occurrences, `0` empty pattern |
| `rg_glob_match(pat, name)` | `glob_mile` | `গ্লব_মিলে` | `glob.prr` `glob_match` | `1`/`0` whole-name match |
| `rg_ignore_match(pat, path, isdir)` | `upekkha_mile` | `উপেক্ষা_মিলে` | `ignore.prr` `ignore_match` | `1` ignored, `0` not |
| `rg_first_line_len(text)` | `prothom_line_doirgho` | `প্রথম_লাইন_দৈর্ঘ্য` | `line.prr` `line_len_at` | bytes excluding `\n` and one trailing `\r` |
| `rg_next_line_offset(text, pos)` | `porer_line_shuru` | `পরের_লাইন_শুরু` | `line.prr` `line_next_pos` | offset of next line, or text length |
| `rg_line_count(text)` | `line_gono` | `লাইন_গোনো` | `rg_next_line_offset` loop | lines incl. final unterminated, `0` empty |
| `rg_format_match(out, path, lineno, line_ptr, line_len)` | `match_sajao` | `ম্যাচ_সাজাও` | facade formatting | bytes written for `path:lineno:line\n` (`lineno <= 0` omits the number), caller buffer must hold path+line+32 (6-arg-word cap, no outcap param); `-1` on null buffer |
| `rg_print_match(path, lineno, line)` | `match_chhapao` | `ম্যাচ_ছাপাও` | `rg_format_match` + `iobuf.prr` `bahir_lekho` | bytes written to stdout, `-1` on failure |
| `ripgrep_lib_selftest()` | `ripgrep_lib_nijporikkha` | `রিপগ্রেপ_নিজপরীক্ষা` | all of the above | `1` every assertion held, `0` otherwise |

The selftest asserts real behaviour, not presence: glob hit/miss,
`*` not crossing `/`, character classes and `\x` escapes, ignore
hit/miss and directory-only patterns, literal hit index/miss/
case-fold/count, regex hit/miss/uncompilable pattern, byte scan,
line length/offset/count, Bangla-alias calls, and the exact printer
format bytes including the null-buffer `-1`.

## Prebuilt package (`src/lib.prr`) and registry publish

`pirbaba.toml` publishes `ripgrep_lib` 0.15.0 with entry
`src/lib.prr`: a compact, self-contained subset (no sibling-module
imports) with the same names where present — `rg_glob_match` /
`glob_mile` (now with `[abc]`/`[^abc]`/`[!abc]`
classes, ranges, first-`]` and edge-`-` literals, `\x` escapes and
unclosed-`[` literal, mirroring `glob.prr`), `rg_ignore_match` /
`upekkha_mile`, `rg_literal_search` / `khonjo_literal`,
`rg_literal_contains` / `literal_ache`, `rg_literal_count` /
`literal_gono`, and `lib_selftest()` / `lib_nijporikkha()`.
Bangla-script aliases are facade-only for now: released 0.12.0
prebuilt partition emits invalid asm symbols for Bangla-named
package functions (R33), so the package entry stays
English+Banglish until that is fixed and CI-proven. Regex, byte scan, line helpers and the printer
stay facade-only (source path): the package entry has no verified
English store/alloc primitive to format into a caller buffer with,
and every added byte counts against the released-0.12.0 prebuilt
partition limit (R31, below).

Publish is staged — publishing the whole repo tree is
prebuilt-ineligible on released Pirbaba because the tree carries
decl/extern probe modules — exactly as `scripts/verify_prlib.sh`
does it in CI:

```sh
stage=$(mktemp -d); mkdir -p "$stage/src"
printf '[package]\nname = "ripgrep_lib"\nversion = "0.15.0"\nentry = "src/lib.prr"\n' > "$stage/pirbaba.toml"
cp src/lib.prr "$stage/src/lib.prr"
(cd "$stage" && pirbaba publish --prebuilt --registry <registry>)
pirbaba inspect <registry>/ripgrep_lib/0.15.0/prebuilt/x86_64-linux-elf-abi1.prlib
```

Consume from another project:

```sh
pirbaba add 'ripgrep_lib@^0.15.0' --registry <registry>
# then `byabohar ripgrep_lib;` and call rg_glob_match(...) etc.
pirbaba build   # prints "prebuilt ripgrep_lib 0.15.0" on the prebuilt path
```

`scripts/verify_prlib.sh "$PIRBABA_BIN"` runs this whole flow in CI
(publish, inspect, add, build, run a consumer asserting
glob/ignore/literal/contains/class/escape/count/Bangla-alias/
selftest lines, exit 42) and fails honestly if the build silently
falls back to source. There is no hosted/public registry configured
for this package; `<registry>` is a directory the publisher owns.
Nothing here fakes a registry the compiler does not support.

## Honest limits

- **Two consumption paths.** (1) Source-module: the consumer build
  needs `ripgrep_lib.prr` plus the modules it uses (`glob`,
  `ignore`, `literal`, `line`, `rx_engine`, `memchr_scan`, `iobuf`)
  resolvable from the same directory as the consumer file
  (`scripts/verify_library.sh`). (2) Prebuilt package: `pirbaba.toml`
  publishes `ripgrep_lib` 0.15.0 with entry `src/lib.prr` (glob /
  ignore / literal subset, same names); `pirbaba publish --prebuilt`
  stores a `.prlib` and a consumer `pirbaba add`s it and links the
  prebuilt object without recompiling library source on exact
  target/ABI/compiler match (`scripts/verify_prlib.sh`, CI proof).
  Mismatch falls back to source; source always ships with the
  package. Until CI is green on this commit, both paths are
  unverified.
- **Bangla-script aliases follow pirbaba-clap precedent, unverified
  here until CI.** `কাজ আদেশ_নতুন(name: &লেখা)` and
  `examples/demo_bn` are CI-green in pirbaba-clap, and `অনিরাপদ` is
  the grammar keyword for `onirapod`; the facade wrappers use that
  form, the package entry uses plain `কাজ ... -> সংখ্যা { ফেরত ...; }`
  for its five Bangla names. If released 0.12.0 rejects any of it,
  CI shows the exact error and that is the minimal repro for the
  Pirbaba creator — the English/Banglish names do not change either
  way.
- **R31 size/surface risk on the package entry.** Released 0.11.0
  `publish --prebuilt` rejected a ~10KB trilingual entry with
  selftest as "ineligible surface" while each half published fine
  (`docs/PIRBABA_PROBLEMS.md` R31; the partition fix is in
  pirbaba-lang main, unreleased). Step 8 grows `src/lib.prr` from
  3,359 to about 7.6KB (classes/escapes, count, `lib_selftest`,
  five Bangla aliases) — deliberately kept compact and comment-free
  for this reason, but the exact threshold is unknown. If CI
  rejects it, that failure is the R31 repro and the first trim is
  the selftest/Bangla surface, not a silent source fallback
  (`verify_prlib.sh` already fails on fallback).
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
