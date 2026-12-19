#!/bin/sh
# 58_word_fixed.sh -- -F and -w together: the pattern is a literal
# fixed string AND the literal hit must be a whole word, i.e. not
# immediately preceded or followed by a word character [A-Za-z0-9_].
# Start/end of line and any non-word character (space, punctuation,
# quotes, apostrophe, hyphen) count as boundaries; letters, digits
# and underscore do not. A line whose first literal hit is embedded
# still matches when a later hit on the same line is a whole word,
# and a line with several whole-word hits is printed once.
# Env: PRG = path to pirbaba-ripgrep binary; run from repo root.
# Fixtures are created in a mktemp directory by this case.
# Output format: path:text, path:line:text with -n, path:count
# with -c, path:match with -o, bare text on stdin.
# Exit codes: 0 = match, 1 = no match, 2 = error.
#
# Plain "cat" cannot tell -F from regex, so the literal half is
# pinned with the pattern "c.t": under -F -w it matches the literal
# text c.t as a whole word only -- not cat/cut (regex dot), and not
# xc.t / c.tx / c.t1 / _c.t (embedded literal). The -F-only and
# -w-only counts on the same fixture are both larger, proving the
# two restrictions compose rather than one overriding the other.

set -u

CASE="58_word_fixed"
PRG=${PRG:-./pirbaba-ripgrep}
fail=0
checks=0

tmp=$(mktemp -d) || { echo "FAIL $CASE: mktemp failed"; exit 1; }
trap 'rm -rf "$tmp"' EXIT INT TERM

# check <name> <expected-exit> <actual-exit>
# Expected stdout must already be in "$tmp/exp", actual in "$tmp/out".
check() {
    checks=$((checks + 1))
    if [ "$3" -ne "$2" ]; then
        echo "FAIL $CASE/$1: exit $3, expected $2"
        echo "--- expected stdout ---"
        cat "$tmp/exp"
        echo "--- actual stdout ---"
        cat "$tmp/out"
        echo "--- actual stderr ---"
        cat "$tmp/err"
        fail=1
        return
    fi
    if ! cmp -s "$tmp/exp" "$tmp/out"; then
        echo "FAIL $CASE/$1: stdout differs (expected vs actual):"
        diff -u "$tmp/exp" "$tmp/out" | sed 's/^/    /'
        echo "--- actual stderr ---"
        cat "$tmp/err"
        fail=1
        return
    fi
    echo "ok $CASE/$1"
}

# Fixture 1: whole-word "cat" is on lines 1, 4, 5, 6, 7, 8, 9, 10,
# 20, 21, 22 and 24 (12 lines). Lines 2, 3, 11-17 and 23 contain
# "cat" only embedded in a larger word (concatenate, scatter, cats,
# scat, cat123, 123cat, _cat, cat_, cat_cat, catcat); lines 18-19
# are the wrong case (CAT, Cat); line 25 has no "cat" at all.
# Line 20 has a whole word before embedded hits, lines 21-22 have
# an embedded hit before the whole word, line 24 has three.
f="$tmp/words.txt"
printf '%s\n' \
    'cat' \
    'concatenate' \
    'scatter' \
    'a cat sat' \
    'cat.' \
    '.cat' \
    'cat-cat' \
    '(cat)' \
    '"cat"' \
    "cat's toy" \
    'cats' \
    'scat' \
    'cat123' \
    '123cat' \
    '_cat' \
    'cat_' \
    'cat_cat' \
    'CAT' \
    'Cat' \
    'cat concatenate scatter' \
    'concatenate cat' \
    'cats cat' \
    'catcat' \
    'cat cat cat' \
    'dog' \
    >"$f"

: >"$tmp/exp"
for line in \
    'cat' \
    'a cat sat' \
    'cat.' \
    '.cat' \
    'cat-cat' \
    '(cat)' \
    '"cat"' \
    "cat's toy" \
    'cat concatenate scatter' \
    'concatenate cat' \
    'cats cat' \
    'cat cat cat'
do
    printf '%s:%s\n' "$f" "$line" >>"$tmp/exp"
done

"$PRG" -F -w cat "$f" >"$tmp/out" 2>"$tmp/err"; code=$?
check word_fixed_cat 0 "$code"

# Flag order, combined short flags and long forms are equivalent.
"$PRG" -w -F cat "$f" >"$tmp/out" 2>"$tmp/err"; code=$?
check flag_order_reversed 0 "$code"

"$PRG" -Fw cat "$f" >"$tmp/out" 2>"$tmp/err"; code=$?
check combined_short_flags 0 "$code"

"$PRG" --fixed-strings --word-regexp cat "$f" >"$tmp/out" 2>"$tmp/err"; code=$?
check long_flags 0 "$code"

# Same search with -n: path:line:text, same 12 lines.
: >"$tmp/exp"
for line in \
    '1:cat' \
    '4:a cat sat' \
    '5:cat.' \
    '6:.cat' \
    '7:cat-cat' \
    '8:(cat)' \
    '9:"cat"' \
    "10:cat's toy" \
    '20:cat concatenate scatter' \
    '21:concatenate cat' \
    '22:cats cat' \
    '24:cat cat cat'
do
    printf '%s:%s\n' "$f" "$line" >>"$tmp/exp"
done

"$PRG" -F -w -n cat "$f" >"$tmp/out" 2>"$tmp/err"; code=$?
check word_fixed_cat_line_numbers 0 "$code"

# Count: 12 whole-word lines, versus 22 lines containing "cat" as a
# plain substring under -F alone (every line except CAT, Cat, dog).
printf '%s:12\n' "$f" >"$tmp/exp"
"$PRG" -F -w -c cat "$f" >"$tmp/out" 2>"$tmp/err"; code=$?
check word_fixed_cat_count 0 "$code"

printf '%s:22\n' "$f" >"$tmp/exp"
"$PRG" -F -c cat "$f" >"$tmp/out" 2>"$tmp/err"; code=$?
check fixed_without_word_count 0 "$code"

# Fixture 2: literal whole-word "c.t" is on lines 1, 4, 5, 13, 14.
# Lines 2-3 (cat, cut) match only if "." acts as a regex dot;
# lines 6-11, 15-16 contain the literal only embedded (xc.t, c.tx,
# c.t1, 1c.t, _c.t, c.t_, cc.t, c.tt); line 12 (c..t) contains
# neither the literal nor a regex whole word.
g="$tmp/meta.txt"
printf '%s\n' \
    'c.t' \
    'cat' \
    'cut' \
    'a c.t b' \
    '(c.t)' \
    'xc.t' \
    'c.tx' \
    'c.t1' \
    '1c.t' \
    '_c.t' \
    'c.t_' \
    'c..t' \
    'c.t c.t' \
    'cat c.t' \
    'cc.t' \
    'c.tt' \
    >"$g"

: >"$tmp/exp"
for line in \
    'c.t' \
    'a c.t b' \
    '(c.t)' \
    'c.t c.t' \
    'cat c.t'
do
    printf '%s:%s\n' "$g" "$line" >>"$tmp/exp"
done

"$PRG" -F -w 'c.t' "$g" >"$tmp/out" 2>"$tmp/err"; code=$?
check literal_dot_word 0 "$code"

# Each restriction alone admits more lines on this fixture, so the
# 5-line result above is their intersection: -F alone counts the
# 13 lines containing the literal anywhere, -w alone (regex) counts
# the 7 lines with a whole word matching c.t (c.t, cat, cut, ...).
printf '%s:5\n' "$g" >"$tmp/exp"
"$PRG" -F -w -c 'c.t' "$g" >"$tmp/out" 2>"$tmp/err"; code=$?
check literal_dot_word_count 0 "$code"

printf '%s:13\n' "$g" >"$tmp/exp"
"$PRG" -F -c 'c.t' "$g" >"$tmp/out" 2>"$tmp/err"; code=$?
check literal_dot_fixed_only_count 0 "$code"

printf '%s:7\n' "$g" >"$tmp/exp"
"$PRG" -w -c 'c.t' "$g" >"$tmp/out" 2>"$tmp/err"; code=$?
check literal_dot_word_only_count 0 "$code"

# With -o, each whole-word literal hit prints once as path:match:
# lines 1, 4, 5 once each, line 13 twice, line 14 once (its "cat"
# is not a literal hit). Embedded hits print nothing.
: >"$tmp/exp"
i=1
while [ "$i" -le 6 ]; do
    printf '%s:c.t\n' "$g" >>"$tmp/exp"
    i=$((i + 1))
done

"$PRG" -F -w -o 'c.t' "$g" >"$tmp/out" 2>"$tmp/err"; code=$?
check literal_dot_only_matching 0 "$code"

# No match: "cat" present only embedded or in the wrong case.
printf '%s\n' \
    'concatenate' \
    'scatter' \
    'cats' \
    'cat123' \
    '_cat' \
    'CAT' \
    >"$tmp/nomatch.txt"
: >"$tmp/exp"
"$PRG" -F -w cat "$tmp/nomatch.txt" >"$tmp/out" 2>"$tmp/err"; code=$?
check no_match_embedded_only 1 "$code"

# No match: regex whole words (cat, cut) and embedded literals
# (xc.t, c.tx) do not satisfy -F -w 'c.t'.
printf '%s\n' \
    'cat' \
    'cut' \
    'xc.t' \
    'c.tx' \
    >"$tmp/nomatch_meta.txt"
: >"$tmp/exp"
"$PRG" -F -w 'c.t' "$tmp/nomatch_meta.txt" >"$tmp/out" 2>"$tmp/err"; code=$?
check no_match_literal_dot 1 "$code"

# Stdin: matching lines only, no path prefix.
printf '%s\n' 'cat' 'a cat' >"$tmp/exp"
printf '%s\n' 'cat' 'concatenate' 'a cat' 'cats' \
    | "$PRG" -F -w cat >"$tmp/out" 2>"$tmp/err"; code=$?
check stdin 0 "$code"

if [ "$fail" -eq 0 ]; then
    echo "PASS $CASE ($checks checks)"
    exit 0
fi
echo "FAIL $CASE"
exit 1
