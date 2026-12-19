#!/bin/sh
# Case 18: regex word escape (\w and its negation \W).
# \w matches exactly one word character: [A-Za-z0-9_].
# \W matches exactly one non-word character (space, punctuation, ...).
# Env: PRG = path to pirbaba-ripgrep binary; run from repo root.

case_name="18_regex_word_escape"
fail=0

if [ -z "$PRG" ]; then
    echo "FAIL $case_name: PRG is not set"
    exit 1
fi

tmpdir=$(mktemp -d) || exit 1
trap 'rm -rf "$tmpdir"' EXIT INT TERM
out="$tmpdir/out"
expected="$tmpdir/expected"

# check <description> <expected-exit-code>
# Compares $out against $expected exactly and the last exit code in $code.
check() {
    if [ "$code" -ne "$2" ]; then
        echo "FAIL $case_name: $1: exit code $code, expected $2"
        fail=1
    fi
    if ! cmp -s "$expected" "$out"; then
        echo "FAIL $case_name: $1: stdout differs (expected vs actual):"
        diff "$expected" "$out" || true
        fail=1
    fi
}

# 1. ^\w+$ on regex.txt: only lines made purely of word characters.
#    Lines containing a space (13-20, 28-30) must not match, while
#    digit/letter mixes (abc123, 123abc456, ABC123, a1b2c3) must.
"$PRG" -n '^\w+$' tests/corpus/regex.txt >"$out"
code=$?
cat >"$expected" <<'EOF'
tests/corpus/regex.txt:1:abc123
tests/corpus/regex.txt:2:abc
tests/corpus/regex.txt:3:aXc
tests/corpus/regex.txt:4:axc
tests/corpus/regex.txt:5:aaab
tests/corpus/regex.txt:6:aab
tests/corpus/regex.txt:7:ab
tests/corpus/regex.txt:8:b
tests/corpus/regex.txt:9:color
tests/corpus/regex.txt:10:colour
tests/corpus/regex.txt:11:colr
tests/corpus/regex.txt:12:colouur
tests/corpus/regex.txt:21:end
tests/corpus/regex.txt:22:start
tests/corpus/regex.txt:23:xstart
tests/corpus/regex.txt:24:endx
tests/corpus/regex.txt:25:123abc456
tests/corpus/regex.txt:26:ABC123
tests/corpus/regex.txt:27:a1b2c3
tests/corpus/regex.txt:31:xyz
EOF
check "-n ^\\w+\$ on regex.txt" 0

# 2. \W on regex.txt: only lines containing a non-word character,
#    which in this fixture means exactly the lines containing a space
#    (note line 29 has two spaces).
"$PRG" -n '\W' tests/corpus/regex.txt >"$out"
code=$?
cat >"$expected" <<'EOF'
tests/corpus/regex.txt:13:foo bar baz
tests/corpus/regex.txt:14:foo baz
tests/corpus/regex.txt:15:bar baz foo
tests/corpus/regex.txt:16:foo bar
tests/corpus/regex.txt:17:start of line
tests/corpus/regex.txt:18:at start
tests/corpus/regex.txt:19:start end
tests/corpus/regex.txt:20:the end
tests/corpus/regex.txt:28:hello world
tests/corpus/regex.txt:29:hello  world
tests/corpus/regex.txt:30:aaa bbb ccc
EOF
check "-n \\W on regex.txt" 0

# 3. \w\W\w on words.txt: a word char, a non-word char, a word char.
#    This hits hyphen/apostrophe/space separators (cat-cat, cat's toy,
#    a cat sat) but not underscore (cat_cat, _cat_ are all \w), and not
#    a trailing punctuation mark with nothing after it (cat., cat!).
"$PRG" -n '\w\W\w' tests/corpus/words.txt >"$out"
code=$?
cat >"$expected" <<'EOF'
tests/corpus/words.txt:5:a cat sat
tests/corpus/words.txt:9:cat-cat
tests/corpus/words.txt:16:the cat, the dog
tests/corpus/words.txt:19:cat's toy
tests/corpus/words.txt:23:a scatter of cats
tests/corpus/words.txt:24:concatenate strings
tests/corpus/words.txt:25:cat concatenate scatter
tests/corpus/words.txt:27:bird cat fish
tests/corpus/words.txt:37:cat cat cat
EOF
check "-n \\w\\W\\w on words.txt" 0

# 4. Count of all-word lines in words.txt: 21 of 39 lines are ^\w+$
#    (cat_cat, cat123, 123cat, _cat_ count; cat., cat-cat, (cat) do not).
"$PRG" -c '^\w+$' tests/corpus/words.txt >"$out"
code=$?
cat >"$expected" <<'EOF'
tests/corpus/words.txt:21
EOF
check "-c ^\\w+\$ on words.txt" 0

# 5. Stdin, single word character: lowercase, uppercase, digit and
#    underscore each match ^\w$; hyphen, space and two letters do not.
#    Stdin output has no path prefix.
printf '%s\n' 'a' 'Z' '1' '_' '-' ' ' 'ab' | "$PRG" '^\w$' >"$out"
code=$?
cat >"$expected" <<'EOF'
a
Z
1
_
EOF
check "^\\w\$ on stdin" 0

# 6. Stdin, all non-word characters: ---, three spaces and !@# match
#    ^\W+$; abc, a-b and _a do not (underscore is a word character).
printf '%s\n' '---' '   ' '!@#' 'abc' 'a-b' '_a' | "$PRG" '^\W+$' >"$out"
code=$?
cat >"$expected" <<'EOF'
---
   
!@#
EOF
check "^\\W+\$ on stdin" 0

# 7. No match: no line of regex.txt consists solely of non-word
#    characters, so ^\W+$ prints nothing and exits 1.
"$PRG" '^\W+$' tests/corpus/regex.txt >"$out"
code=$?
: >"$expected"
check "^\\W+\$ on regex.txt (no match)" 1

if [ "$fail" -eq 0 ]; then
    echo "PASS $case_name"
    exit 0
fi
echo "FAIL $case_name"
exit 1
