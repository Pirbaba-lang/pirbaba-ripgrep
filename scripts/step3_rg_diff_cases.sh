#!/bin/sh
# step3_rg_diff_cases.sh -- Step 3 differential cases for rg_diff.sh.
#
# FRAGMENT, not a standalone script: it defines no harness of its own.
# Coordinator wiring: source it (`. scripts/step3_rg_diff_cases.sh`)
# or paste it into scripts/rg_diff.sh AFTER run_case is defined, after
# the corpus variables (HELLO CASE WORDS MANY NUMBERS REGEX UNICODE
# EMPTY SUB CORPUS C2) are set, after $tmp exists, and BEFORE the
# pass/fail summary. It only adds run_case lines plus the small $tmp
# fixtures below; it does not touch pass/fail itself.
#
# Harness facts that shape these cases (see rg_diff.sh header):
#   * run_case passes the same args to both binaries; the rg side
#     additionally gets --no-config --color=never --no-heading
#     --with-filename --sort path --no-ignore.
#   * Both stdouts are CR-stripped and LC_ALL=C SORTED before diffing,
#     and exit codes are compared; stderr is not.
# Consequences, handled per-section below:
#   * --sort/--sortr order is UNOBSERVABLE through run_case (sorted
#     output, and rg already forced --sort path): sort cases are
#     commented out pending a run_case_unsorted helper.
#   * --json is EXCLUDED from active cases: summary/end carry
#     run-dependent elapsed/elapsed_total/human/bytes_printed
#     (docs/step3/replace-json.md sections 2.4 and 5), so a raw diff
#     fails between two rg runs. Commented lines below name the
#     normalising helper needed before enabling.
#   * --type-list is commented out: run_case's presentation flags do
#     not belong on a listing mode, and a full-registry diff is only
#     fair if full registry parity is claimed (a subset registry
#     needs a subset check elsewhere, not this diff).
#   * Named capture groups are excluded (documented divergence,
#     docs/step3/replace-json.md section 4.1): no (?P<name>...) /
#     (?<name>...) patterns, and $name replacement only as the
#     always-empty unknown-name case.
#   * POSIX classes are exercised on ASCII corpus only: rg's classes
#     are Unicode-aware by default, the Step 3 model
#     (src/st3_posix_class.prr) is ASCII; a unicode.txt case would
#     pin that known divergence, so it is commented, not active.
#
# Nothing in this file has been executed by its author; every case is
# a claim to be judged by the first CI/local rg_diff run that wires
# it in. Cases that pin a debatable rg behaviour say so inline --
# if one goes red, it is evidence about that behaviour, to be fixed
# or moved to the commented/divergence list, not silently deleted.

: "${tmp:?step3_rg_diff_cases: source inside rg_diff.sh after tmp is set}"

# --- fixtures under $tmp ---------------------------------------------
# Type filtering needs real extensions (tests/corpus/code.py.txt is a
# .txt file), -f needs pattern files, and a few cases need a tab, a
# '#'-leading line, or a 10-group target. All fixtures live in $tmp
# so both binaries print identical absolute paths.
s3types=$tmp/st3types
mkdir -p "$s3types/sub"
printf 'needle in py\nTODO py\n'        >"$s3types/a.py"
printf 'needle in pyi\n'               >"$s3types/e.pyi"
printf 'needle in rust\nTODO rust\n'   >"$s3types/b.rs"
printf 'needle in txt\nTODO txt\n'     >"$s3types/c.txt"
printf 'needle in md\n'                >"$s3types/d.md"
printf 'needle in xyz\n'               >"$s3types/f.xyz"
printf 'needle in sub py\n'            >"$s3types/sub/g.py"
printf '#!/usr/bin/env python\nneedle in shebang\n' >"$s3types/h"

s3target=$tmp/st3target.txt
printf 'ab\nabcdefghij\n#needle\nfoo123bar\na\tneedle b\nhello hello hello\n' \
    >"$s3target"

s3pat=$tmp/st3patterns.txt
printf 'hello\nworld\n'                >"$s3pat"
s3pat_blank=$tmp/st3patterns_blank.txt
printf 'hello\n\nworld\n'              >"$s3pat_blank"
s3pat_crlf=$tmp/st3patterns_crlf.txt
printf 'hello\r\nworld\r\n'            >"$s3pat_crlf"
s3pat_nonl=$tmp/st3patterns_nonl.txt
printf 'hello\nworld'                  >"$s3pat_nonl"
s3pat_hash=$tmp/st3patterns_hash.txt
printf '#needle\n'                     >"$s3pat_hash"
s3pat_empty=$tmp/st3patterns_empty.txt
printf ''                              >"$s3pat_empty"
s3pat_regex=$tmp/st3patterns_regex.txt
printf 'h.llo\n[0-9]+\n'               >"$s3pat_regex"

# --- file types: -t/--type, -T/--type-not, --type-add ----------------
# Directory search only: whether a type filter also applies to an
# explicitly named file is a separate behaviour, pinned separately
# if claimed (commented at the end of this section).
run_case type-py            -t py needle "$s3types"
run_case type-py-long       --type py needle "$s3types"
run_case type-py-eq         --type=py needle "$s3types"
run_case type-rust          -t rust needle "$s3types"
run_case type-txt           -t txt needle "$s3types"
run_case type-md            -t md needle "$s3types"
run_case type-union         -t py -t rust needle "$s3types"
run_case type-not-txt       -T txt needle "$s3types"
run_case type-not-long      --type-not txt needle "$s3types"
run_case type-and-not       -t py -T pyi needle "$s3types"
run_case type-todo          -t py -t rust TODO "$s3types"
run_case type-count         -t py -c needle "$s3types"
run_case type-files         -t rust -l needle "$s3types"
run_case type-nomatch       -t md zzz_no_such_word "$s3types"
run_case type-unknown       -t zzz_no_such_type needle "$s3types"
run_case type-add           --type-add 'mine:*.xyz' -t mine needle "$s3types"
run_case type-add-not       --type-add 'mine:*.xyz' -T mine needle "$s3types"
run_case type-add-multi     --type-add 'mine:*.xyz,*.md' -t mine needle "$s3types"
run_case type-corpus2-txt   -t txt needle "$C2"
# Enable only if shebang-based type detection is claimed for Step 3
# (rg matches extensionless h above as py via its first line):
#run_case type-shebang      -t py needle "$s3types/h" "$s3types"
# Enable only if type filtering of explicitly named files is claimed:
#run_case type-explicit     -t py needle "$s3types/c.txt"
# Needs a raw helper (no presentation flags) AND a full-registry
# parity claim before this diff is fair; see header:
#run_case_raw type-list     --type-list

# --- replace: -r/--replace -------------------------------------------
# Replacement is printed output only; files are never modified.
# Single quotes throughout so the shell never expands $ references.
run_case replace-basic      -r 'bye' hello "$HELLO"
run_case replace-long       --replace 'bye' hello "$HELLO"
run_case replace-eq         --replace=bye hello "$HELLO"
run_case replace-whole0     -r '[$0]' hello "$HELLO"
run_case replace-group1     -r '[$1]' '(hello) world' "$HELLO"
run_case replace-swap       -r '$2 $1' '(hello) (world)' "$HELLO"
run_case replace-repeat     -r '$1-$1-$1' '(hello)' "$HELLO"
run_case replace-braced     -r '${1}X' '(hello)' "$HELLO"
# Longest-name rule: $1a is the (unknown) group named 1a, not $1 + a,
# so it expands empty; ${1}a above is the disambiguated spelling.
run_case replace-longest    -r '[$1a]' '(hello)' "$HELLO"
run_case replace-dollar     -r '$$5' hello "$HELLO"
run_case replace-dollar-grp -r '$$$1' '(hello)' "$HELLO"
run_case replace-unknown    -r '[$9]' '(hello)' "$HELLO"
run_case replace-unknown-nm -r '[$nosuchname]' '(hello)' "$HELLO"
run_case replace-trailing   -r 'end$' hello "$HELLO"
run_case replace-empty-ref  -r '[${}]' hello "$HELLO"
run_case replace-untermin   -r '[${1]' '(hello)' "$HELLO"
# Non-participating group (untaken alternation branch) expands empty.
run_case replace-nonpart    -n -r '<$1|$2>' '(foo)|(bar)' "$REGEX"
# Quantified group expands to its last iteration.
run_case replace-last-iter  -r '[$1]' '(ab)+' "$s3target"
# $10 is group 10 (longest name), ${1}0 is group 1 then literal 0.
run_case replace-group10    -r '[$10]' '(a)(b)(c)(d)(e)(f)(g)(h)(i)(j)' "$s3target"
run_case replace-group1-0   -r '[${1}0]' '(a)(b)(c)(d)(e)(f)(g)(h)(i)(j)' "$s3target"
run_case replace-multi-line -r 'X' hello "$s3target"
run_case replace-only       -o -r '$1' 'id ([0-9]+)' "$NUMBERS"
run_case replace-only-num   -o -n -r '<$0>' '[0-9]+' "$C2/only.txt"
run_case replace-context    -C 1 -n -r 'NEEDLE' needle "$C2/context.txt"
run_case replace-fixed      -F -r 'dog' 'cat.' "$WORDS"
run_case replace-ignorecase -i -r 'bye' hello "$CASE"
run_case replace-empty-pat  -r '[]' 'x*' "$s3target"
run_case replace-nomatch    -r 'bye' zzz_no_such_word "$HELLO"
# -r with a count/list mode is a documented divergence (rg ignores
# -r there; we error, docs/step3/replace-json.md section 4.4):
#run_case replace-count-mode -c -r 'bye' hello "$HELLO"

# --- --json: EXCLUDED from active cases (see header) ------------------
# Enable only behind a run_case_json helper that normalises
# elapsed/elapsed_total/human/bytes_printed in end/summary messages
# (docs/step3/replace-json.md sections 2.4, 5) and preserves message
# order instead of sorting. Intended coverage once that exists:
#run_case_json json-basic    --json hello "$HELLO"
#run_case_json json-nomatch  --json zzz_no_such_word "$HELLO"
#run_case_json json-context  --json -C 1 needle "$C2/context.txt"
#run_case_json json-replace  --json -r 'bye' hello "$HELLO"
#run_case_json json-invert   --json -v hello "$HELLO"
#run_case_json json-nonl     --json needle "$NONL"
#run_case_json json-unicode  --json needle "$UNICODE"

# --- sort: commented pending run_case_unsorted (see header) ----------
# The helper must (a) not sort stdout, (b) not force --sort path on
# the rg side, and (c) use fixtures with distinct mtimes
# (touch -t) for modified/accessed/created. Intended coverage:
#run_case_unsorted sort-path       --sort path needle "$s3types"
#run_case_unsorted sortr-path      --sortr path needle "$s3types"
#run_case_unsorted sort-none       --sort none needle "$s3types"
#run_case_unsorted sort-modified   --sort modified needle "$s3types"
#run_case_unsorted sortr-modified  --sortr modified needle "$s3types"
#run_case_unsorted sort-accessed   --sort accessed needle "$s3types"
#run_case_unsorted sort-created    --sort created needle "$s3types"
#run_case_unsorted sort-bad        --sort zzz_no_such_key needle "$s3types"

# --- multiple patterns: -e/--regexp, -f/--file ------------------------
# With -e/-f present every positional argument is a path.
run_case regexp-one         -e hello "$HELLO"
run_case regexp-two         -e hello -e world "$HELLO"
run_case regexp-long        --regexp hello --regexp world "$HELLO"
run_case regexp-eq          --regexp=hello "$HELLO"
run_case regexp-regex       -e 'h.llo' -e '[0-9]+' "$HELLO"
run_case regexp-multi-file  -n -e needle -e hello "$MANY" "$HELLO"
run_case regexp-dash        -e -needle "$C2/dash.txt"
run_case regexp-empty       -e '' "$HELLO"
run_case regexp-fixed       -F -e 'cat.' -e 'cat?' "$WORDS"
run_case regexp-count       -c -e hello -e world "$HELLO"
run_case regexp-nomatch     -e zzz_no_such -e qqq_no_such "$HELLO"
run_case file-basic         -f "$s3pat" "$HELLO"
run_case file-long          --file "$s3pat" "$HELLO"
run_case file-eq            --file="$s3pat" "$HELLO"
run_case file-regex         -f "$s3pat_regex" "$HELLO"
# Blank pattern-file lines are ignored, not empty patterns
# (src/st3_pattern_file.prr model; this case pins it against rg).
run_case file-blank-line    -f "$s3pat_blank" "$HELLO"
run_case file-crlf          -f "$s3pat_crlf" "$HELLO"
run_case file-no-final-nl   -f "$s3pat_nonl" "$HELLO"
# '#' lines in a pattern file are patterns, not comments.
run_case file-hash          -f "$s3pat_hash" "$s3target"
run_case file-plus-regexp   -f "$s3pat" -e goodbye "$HELLO"
run_case file-twice         -f "$s3pat" -f "$s3pat_regex" "$HELLO"
run_case file-fixed         -F -f "$s3pat_regex" "$HELLO"
run_case file-empty         -f "$s3pat_empty" "$HELLO"
run_case file-missing       -f "$tmp/st3_no_such_patterns.txt" "$HELLO"
run_case file-nomatch       -f "$s3pat" "$WORDS"
# -f - reads patterns from stdin; run_case feeds /dev/null to both
# sides, so this needs a stdin-feeding helper before enabling:
#run_case_stdin file-stdin  -f - "$HELLO"

# --- column: --column --------------------------------------------------
# 1-based BYTE column of the first match on the line (tab = 1 byte,
# multibyte characters count per byte; src/st3_column_calc.prr).
run_case column-basic       --column hello "$HELLO"
run_case column-n           -n --column needle "$MANY"
run_case column-only        -o --column '[0-9]+' "$C2/only.txt"
run_case column-tab         --column needle "$s3target"
run_case column-unicode     --column needle "$UNICODE"
run_case column-context     -C 1 --column needle "$C2/context.txt"
run_case column-invert      -v --column hello "$HELLO"
run_case column-regex       --column 'w.rld' "$HELLO"
run_case column-nomatch     --column zzz_no_such_word "$HELLO"

# --- count-matches: --count-matches ------------------------------------
# Occurrences, not matching lines: differs from -c exactly where a
# line matches more than once (words.txt 'cat cat cat', hello.txt
# 'hello world hello world').
run_case count-matches      --count-matches cat "$WORDS"
run_case count-matches-hello --count-matches hello "$HELLO"
run_case count-matches-re   --count-matches '[0-9]+' "$NUMBERS"
run_case count-matches-multi --count-matches needle "$MANY" "$SUB/inner.txt"
run_case count-matches-rec  --count-matches needle "$SUB"
run_case count-matches-icase --count-matches -i case "$CASE"
run_case count-matches-word --count-matches -w cat "$WORDS"
run_case count-matches-max  --count-matches -m 2 needle "$MANY"
run_case count-matches-nomatch --count-matches zzz_no_such_word "$HELLO"
run_case count-matches-empty --count-matches hello "$EMPTY"

# --- POSIX classes: [[:name:]] -----------------------------------------
# ASCII corpus only (see header). -o cases pin match spans, plain
# cases pin line selection; both exit codes are compared.
run_case posix-alpha        -o '[[:alpha:]]+' "$REGEX"
run_case posix-digit        -o '[[:digit:]]+' "$NUMBERS"
run_case posix-alnum        -o '[[:alnum:]]+' "$REGEX"
run_case posix-upper        -o '[[:upper:]]+' "$CASE"
run_case posix-lower        -o '[[:lower:]]+' "$CASE"
run_case posix-space        -n '[[:space:]]' "$HELLO"
run_case posix-blank        -o '[[:blank:]]' "$s3target"
run_case posix-punct        -o '[[:punct:]]' "$WORDS"
run_case posix-xdigit       -o '[[:xdigit:]]+' "$NUMBERS"
run_case posix-word         -o '[[:word:]]+' "$REGEX"
run_case posix-print        -c '[[:print:]]' "$HELLO"
run_case posix-graph        -o '[[:graph:]]+' "$HELLO"
run_case posix-cntrl        '[[:cntrl:]]' "$HELLO"
run_case posix-negated      -o '[^[:digit:]]+' "$NUMBERS"
run_case posix-combined     -o '[[:alpha:]][[:digit:]]+' "$REGEX"
run_case posix-with-chars   -o '[a[:digit:]]+' "$REGEX"
run_case posix-anchored     -n '^[[:upper:]][[:lower:]]+$' "$CASE"
run_case posix-count        -c '[[:digit:]]' "$NUMBERS"
run_case posix-invalid      '[[:zzz_no_such_class:]]' "$HELLO"
# Known-divergence pin, enable only when Unicode-aware classes land:
#run_case posix-alpha-unicode -o '[[:alpha:]]+' "$UNICODE"

# --- inline flags: (?i) (?s) (?m) (?x) (?U) and scoped forms ----------
run_case inline-i           '(?i)hello' "$HELLO"
run_case inline-i-scoped    '(?i:hello) world' "$HELLO"
run_case inline-i-off       -i '(?-i)Hello' "$HELLO"
run_case inline-i-mid       'say (?i)HELLO' "$HELLO"
run_case inline-i-count     -c '(?i)case' "$CASE"
run_case inline-s           '(?s)h.llo' "$HELLO"
run_case inline-m           -n '(?m)^hello$' "$HELLO"
run_case inline-x           '(?x) h e l l o' "$HELLO"
run_case inline-x-comment   '(?x)hello # greeting' "$HELLO"
run_case inline-x-scoped    '(?x:h e l l o) world' "$HELLO"
run_case inline-U           -o '(?U)a+' "$C2/counted.txt"
run_case inline-combined    '(?is)HELLO.WORLD' "$HELLO"
run_case inline-fixed       -F '(?i)hello' "$HELLO"
run_case inline-invalid     '(?z)hello' "$HELLO"
run_case inline-nomatch     '(?i)zebra' "$CASE"
# Named groups: documented divergence, do not enable until the
# engine supports them (docs/step3/replace-json.md section 4.1):
#run_case inline-named      '(?P<greet>hello)' "$HELLO"
