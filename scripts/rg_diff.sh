#!/bin/sh
# rg_diff.sh -- differential parity check: pirbaba-ripgrep vs reference rg.
#
# Runs a FIXED list of pattern/flag combinations over tests/corpus with
# both binaries, sorts each side's stdout (LC_ALL=C), and diffs them.
# Exit codes are compared too (0 = match, 1 = no match, 2 = error).
# Stderr is NOT compared: error-message wording is not Step 1 parity.
#
# Env:
#   PRG  path to the pirbaba-ripgrep binary (default: ./pirbaba-ripgrep)
#   RG   reference ripgrep binary           (default: rg, from PATH)
#
# If the reference rg is absent this script prints SKIP and exits 0:
# parity against rg cannot be judged without rg, and CI images without
# it must not go red for that reason alone. A missing PRG binary is a
# FAIL (exit 1), not a skip -- that means the build did not happen.
#
# Step 1+2 subset combinations appear below, mirroring tests/cases/:
# literal search, -n, -i/--ignore-case, -F/--fixed-strings, -c, -l,
# regex subset (. * + ? [class] [^class] ^ $ | (group) \d \w),
# recursive directory search with hidden/binary files skipped,
# multiple explicit files, CRLF and no-trailing-newline files,
# unicode literal. Deliberately excluded (not Step 1): stdin,
# explicit binary file, context (-A/-B/-C), --json, colour/tty,
# ignore-file semantics, -g/--glob, -t/--type, -w, -x, -o, -v, -m,
# {m,n} repetition, backreferences, lookaround.
#
# Normalisations applied to the rg side only, to line its defaults up
# with the Step 1 output contract (they change presentation, never
# which lines match):
#   --sort path       deterministic file order (output is sorted
#                     again below, so traversal order cannot flake)
#   --no-heading      path:text per line, no grouped headings
#   --with-filename   always prefix the path, even for one file
#                     (rg omits it for a single explicit file;
#                     pirbaba-ripgrep always prints it)
#   --color=never     no ANSI escapes if rg is configured for colour
#   --no-config       ignore any user/system ripgrep config file
#   --no-ignore       Step 1 has no .gitignore/.rgignore semantics,
#                     so rg must not apply them either; hidden-file
#                     and binary-file skipping stay ON (rg defaults),
#                     matching Step 1 recursion behaviour
# Normalisation applied to BOTH sides before sorting:
#   trailing CR stripped per line -- pirbaba-ripgrep treats CRLF as
#   the line terminator and prints LF only (case 28), while rg echoes
#   the \r as part of the line. Without this, every CRLF hit would
#   diff on a byte that is a known, accepted presentation difference.

PRG=${PRG:-./pirbaba-ripgrep}
RG=${RG:-rg}

if ! command -v "$RG" >/dev/null 2>&1; then
    echo "SKIP rg_diff: reference rg ('$RG') not found in PATH"
    exit 0
fi

# Resolve a relative PRG against the caller's cwd before we cd to the
# repo root, so `PRG=./pirbaba-ripgrep sh scripts/rg_diff.sh` works
# from anywhere.
case $PRG in
    /*) ;;
    */*) PRG=$(pwd)/$PRG ;;
esac

case $PRG in
    */*)
        if [ ! -x "$PRG" ]; then
            echo "FAIL rg_diff: PRG binary not executable: $PRG"
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL rg_diff: PRG binary not found: $PRG"
            exit 1
        fi
        ;;
esac

# Run from the repo root (parent of scripts/) so corpus paths in the
# output are identical no matter where the script was invoked from.
script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd) || exit 1
repo_root=$(dirname -- "$script_dir")
cd "$repo_root" || exit 1

if [ ! -d tests/corpus ]; then
    echo "FAIL rg_diff: tests/corpus not found under $repo_root"
    exit 1
fi

echo "rg_diff: reference: $("$RG" --version 2>/dev/null | head -n 1)"
echo "rg_diff: candidate: $PRG"

tmp=$(mktemp -d) || { echo "FAIL rg_diff: mktemp failed"; exit 1; }
trap 'rm -rf "$tmp"' EXIT INT TERM

cr=$(printf '\r')
pass=0
fail=0

# normalize <raw-file> <sorted-file>
# Strip one trailing CR per line, then byte-sort.
normalize() {
    sed "s/$cr\$//" "$1" | LC_ALL=C sort >"$2"
}

# run_case <name> <args...>
# The same args go to both binaries; rg additionally gets the
# presentation flags documented in the header.
run_case() {
    name=$1
    shift

    "$RG" --no-config --color=never --no-heading --with-filename \
        --sort path --no-ignore "$@" \
        >"$tmp/rg.raw" 2>"$tmp/rg.err" </dev/null
    rg_code=$?

    "$PRG" "$@" >"$tmp/prg.raw" 2>"$tmp/prg.err" </dev/null
    prg_code=$?

    normalize "$tmp/rg.raw" "$tmp/rg.sorted"
    normalize "$tmp/prg.raw" "$tmp/prg.sorted"

    if [ "$rg_code" -ne "$prg_code" ]; then
        echo "FAIL rg_diff/$name: exit code rg=$rg_code prg=$prg_code (args: $*)"
        fail=$((fail + 1))
        return
    fi
    if ! cmp -s "$tmp/rg.sorted" "$tmp/prg.sorted"; then
        echo "FAIL rg_diff/$name: sorted stdout differs (args: $*)"
        echo "--- diff: rg (want) vs pirbaba-ripgrep (got) ---"
        diff -u "$tmp/rg.sorted" "$tmp/prg.sorted" | sed 's/^/    /'
        if [ -s "$tmp/prg.err" ]; then
            echo "--- pirbaba-ripgrep stderr ---"
            sed 's/^/    /' "$tmp/prg.err"
        fi
        echo "--- end rg_diff/$name ---"
        fail=$((fail + 1))
        return
    fi
    echo "ok rg_diff/$name"
    pass=$((pass + 1))
}

HELLO=tests/corpus/hello.txt
CASE=tests/corpus/case.txt
WORDS=tests/corpus/words.txt
MANY=tests/corpus/many.txt
NUMBERS=tests/corpus/numbers.txt
REGEX=tests/corpus/regex.txt
CRLF=tests/corpus/crlf.txt
NONL=tests/corpus/nonl.txt
UNICODE=tests/corpus/unicode.txt
EMPTY=tests/corpus/empty.txt
SUB=tests/corpus/sub
CORPUS=tests/corpus

# --- literal search -------------------------------------------------
run_case literal            hello "$HELLO"
run_case literal-n          -n hello "$HELLO"
run_case literal-space      "hello world" "$HELLO"
run_case literal-substring  ell "$HELLO"
run_case literal-sparse-n   -n needle "$MANY"
run_case literal-cat        cat "$WORDS"
run_case literal-nomatch    zzz_no_such_literal_zzz "$HELLO"
run_case literal-empty-file hello "$EMPTY"
run_case literal-multi-file -n needle "$MANY" "$SUB/inner.txt"
run_case literal-unicode    needle "$UNICODE"
run_case literal-crlf       -n needle "$CRLF"
run_case literal-nonl       -n needle "$NONL"

# --- ignore case ----------------------------------------------------
run_case ignore-case-n      -i -n case "$CASE"
run_case ignore-case-long   --ignore-case HELLO "$HELLO"
run_case ignore-case-c      -i -c case "$CASE"
run_case ignore-case-l      -i -l hello "$HELLO" "$WORDS"
run_case ignore-case-nomatch -i zebra "$CASE"

# --- fixed strings --------------------------------------------------
run_case fixed-dot          -F 'cat.' "$WORDS"
run_case fixed-dot-n        -F -n '3.14' "$NUMBERS"
run_case fixed-long         --fixed-strings 'cat?' "$WORDS"
run_case fixed-nomatch      -F 'zzz.*' "$REGEX"

# --- count / files-with-matches -------------------------------------
run_case count              -c hello "$HELLO"
run_case count-multi        -c needle "$MANY" "$SUB/deep/deeper.txt" "$SUB/inner.txt"
run_case count-nomatch      -c zzzqqqnomatch "$HELLO"
run_case files-with-matches -l hello "$HELLO" "$WORDS" "$SUB/inner.txt"
run_case files-nomatch      -l zzz_no_such_word "$HELLO" "$WORDS"

# --- regex subset ---------------------------------------------------
run_case regex-dot          'a.c' "$REGEX"
run_case regex-star         'colou*r' "$REGEX"
run_case regex-plus         'a+b' "$REGEX"
run_case regex-optional     'colo(u)?r' "$REGEX"
run_case regex-class        '[0-9][0-9]' "$NUMBERS"
run_case regex-negclass     -n 'a[^b]c' "$REGEX"
run_case regex-anchor-start '^hello' "$HELLO"
run_case regex-anchor-end   'world$' "$HELLO"
run_case regex-anchors      -n '^(start|end)$' "$REGEX"
run_case regex-alternation  -n 'foo|bar' "$REGEX"
run_case regex-group        '(foo|bar) baz' "$REGEX"
run_case regex-digit        '\d+' "$NUMBERS"
run_case regex-word         -n '\w+' "$REGEX"
run_case regex-count        -c 'foo|bar' "$REGEX"
run_case regex-nomatch      'qqq_no_such|zzz_no_such' "$REGEX"

# --- recursion ------------------------------------------------------
# sub/ contains a hidden file with "needle" (must be skipped by both)
# and nested deep/deeper.txt; the whole-corpus runs additionally cross
# binary.bin (skipped by both), crlf.txt, nonl.txt, unicode.txt and
# ignore_me.log (searched by both: no ignore-file semantics in Step 1).
run_case recursive          needle "$SUB"
run_case recursive-n        -n needle "$SUB"
run_case recursive-c        -c needle "$SUB"
run_case recursive-l        -l needle "$SUB"
run_case recursive-corpus   needle "$CORPUS"
run_case recursive-corpus-l -l hello "$CORPUS"
run_case recursive-hidden-only   "hidden inside sub" "$SUB"
run_case recursive-binary-only   "tail needle again" "$CORPUS"
run_case recursive-nomatch  zzz_no_such_word "$SUB"


# --- Step 2 parity ---------------------------------------------------
C2=tests/corpus2
run_case word-regexp        -w cat "$WORDS"
run_case word-fixed         -F -w cat "$C2/word.txt"
run_case line-regexp        -x hello "$HELLO"
run_case invert             -v hello "$HELLO"
run_case invert-n           -v -n needle "$C2/invert.txt"
run_case only-matching      -o '[0-9]+' "$NUMBERS"
run_case only-matching-n    -o -n 'a+' "$C2/counted.txt"
run_case only-literal       -F -o needle "$C2/invert.txt"
run_case context-after      -A 1 -n needle "$C2/context.txt"
run_case context-before     -B 1 -n needle "$C2/context.txt"
run_case context-both       -C 1 -n needle "$C2/context.txt"
run_case context-overlap    -C 2 -n needle "$C2/context.txt"
run_case context-nonum      -A 1 needle "$C2/context.txt"
run_case counted-rep        'a{2,3}b' "$C2/counted.txt"
run_case counted-rep-open   'a{2,}b' "$C2/counted.txt"
run_case counted-rep-exact  'a{3}b' "$C2/counted.txt"
run_case counted-rep-bad    'a{3,2}b' "$C2/counted.txt"
run_case smart-lower        -S hello "$C2/smart.txt"
run_case smart-upper        -S Hello "$C2/smart.txt"
run_case max-count          -m 2 needle "$MANY"
run_case max-count-long     --max-count=1 needle "$MANY"
run_case glob-include       -g '*.txt' needle "$C2"
run_case glob-exclude       -g '!*.log' needle "$C2"
run_case glob-log-only      -g '*.log' needle "$C2"
run_case hidden-flag        --hidden needle "$SUB"
run_case no-ignore-flag     --no-ignore needle "$CORPUS"
run_case empty-pattern      '' "$HELLO"
run_case dash-pattern       -- -needle "$C2/dash.txt"
run_case invert-count       -v -c hello "$HELLO"
run_case word-count         -w -c cat "$WORDS"

# ignore-file fixtures (rg side must NOT get --no-ignore here)
run_case_ig() {
    name=$1
    shift
    "$RG" --no-config --color=never --no-heading --with-filename \
        --sort path --no-ignore-parent --no-ignore-global "$@" \
        >"$tmp/rg.raw" 2>"$tmp/rg.err" </dev/null
    rg_code=$?
    "$PRG" "$@" >"$tmp/prg.raw" 2>"$tmp/prg.err" </dev/null
    prg_code=$?
    normalize "$tmp/rg.raw" "$tmp/rg.sorted"
    normalize "$tmp/prg.raw" "$tmp/prg.sorted"
    if [ "$rg_code" -ne "$prg_code" ]; then
        echo "FAIL rg_diff/$name: exit code rg=$rg_code prg=$prg_code (args: $*)"
        fail=$((fail + 1))
        return
    fi
    if ! cmp -s "$tmp/rg.sorted" "$tmp/prg.sorted"; then
        echo "FAIL rg_diff/$name: sorted stdout differs (args: $*)"
        diff -u "$tmp/rg.sorted" "$tmp/prg.sorted" | sed 's/^/    /'
        fail=$((fail + 1))
        return
    fi
    echo "ok rg_diff/$name"
    pass=$((pass + 1))
}
ig="$tmp/igfix"
mkdir -p "$ig/build" "$ig/sub"
printf '*.log\n!keep.log\nbuild/\n' >"$ig/.ignore"
printf 'needle a\n' >"$ig/a.txt"
printf 'needle log\n' >"$ig/x.log"
printf 'needle keep\n' >"$ig/keep.log"
printf 'needle build\n' >"$ig/build/b.txt"
printf 'needle sub\n' >"$ig/sub/s.txt"
printf 's.txt\n' >"$ig/sub/.ignore"
run_case_ig ignore-file needle "$ig"
run_case_ig ignore-no-ignore --no-ignore needle "$ig"
ig2="$tmp/igfix2"
mkdir -p "$ig2"
printf 'ignored.txt\n' >"$ig2/.gitignore"
printf 'needle yes\n' >"$ig2/yes.txt"
printf 'needle ignored\n' >"$ig2/ignored.txt"
if command -v git >/dev/null 2>&1; then
    git init -q "$ig2" 2>/dev/null
    run_case_ig gitignore-file needle "$ig2"
fi
# symlink follow fixture
ln -s "$repo_root/$HELLO" "$tmp/link_hello.txt" 2>/dev/null
mkdir -p "$tmp/linkdir"
printf 'needle linked\n' >"$tmp/linkdir/inner.txt"
ln -s "$tmp/linkdir" "$tmp/link_to_dir" 2>/dev/null
run_case follow-link --follow hello "$tmp/link_hello.txt"
run_case follow-dir --follow needle "$tmp/link_to_dir"


# --- Step 3 parity ---------------------------------------------------
C3=tests/corpus3
run_case type-rust          -t rust needle "$C3"
run_case type-not-rust      -T rust needle "$C3"
run_case type-py-json       -t py -t json needle "$C3"
run_case type-add           --type-add 'mine:*.txt' -t mine needle "$C3"
run_case replace-group      -r 'X$1Y' '(n..dle)' "$HELLO"
run_case replace-whole      -r '[$0]' 'needle' "$MANY"
run_case replace-named      -r '$who@x' '(?P<who>\w+)@example' "$C3/replace.txt"
run_case replace-dollar     -r '$$1' 'needle' "$C3/note.txt"
run_case sort-path          --sort path needle "$C3"
run_case sortr-path         --sortr path needle "$C3"
run_case multi-e            -e hello -e world "$HELLO"
run_case multi-e-path       -e needle "$C3/note.txt" "$HELLO"
run_case pattern-file       -f "$C3/patterns.txt" "$HELLO"
run_case column             --column -n needle "$MANY"
run_case byte-offset        -b -n needle "$MANY"
run_case count-matches      --count-matches needle "$MANY"
run_case files-without      --files-without-match needle "$HELLO" "$WORDS"
run_case files-mode         --files "$C2"
run_case posix-alpha        -o '[[:alpha:]]+' "$WORDS"
run_case posix-neg          -o '[[:^digit:]]+' "$NUMBERS"
run_case inline-i           '(?i)hello' "$CASE"
run_case noncapture         '(?:hello|world)' "$HELLO"
run_case named-only         -o '(?P<x>hello)' "$HELLO"
run_case lazy-only          -o 'a+?' "$C3/lf.txt"
run_case leftmost-first     -o 'a|ab' "$C3/lf.txt"
run_case anchor-text        '\Ahello' "$HELLO"
run_case anchor-z           'world\z' "$HELLO"
run_case not-boundary       -o '\B..' "$WORDS"
run_case multiline          -U 'hello\nworld' "$C3/multi.txt"
run_case multiline-only     -U -o 'hello\nworld' "$C3/multi.txt"
run_case case-precedence    -i -s HELLO "$CASE"
run_case case-precedence2   -s -i HELLO "$CASE"
run_case threads2           -j 2 needle "$CORPUS"
run_case max-depth          --max-depth 1 needle "$C3"
run_case vimgrep            --vimgrep needle "$MANY"
run_case iglob              --iglob '*.TXT' needle "$C2"
run_case word-unicode       -w needle "$UNICODE"

echo "rg_diff: $pass passed, $fail failed"
if [ "$fail" -ne 0 ]; then
    echo "FAIL rg_diff"
    exit 1
fi
echo "PASS rg_diff"
exit 0
