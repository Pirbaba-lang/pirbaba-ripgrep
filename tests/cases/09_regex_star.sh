#!/bin/sh
# 09_regex_star: '*' means zero or more of the preceding atom.
# Covers zero/one/many repetitions, star after '.', star after a
# space, greedy backtracking, -n, -c, stdin, and no-match exit 1.
# Env: PRG = path to pirbaba-ripgrep binary; run from repo root.

PRG=${PRG:-./pirbaba-ripgrep}
CASE=09_regex_star
fail=0

# check <label> <expected-exit> <expected-stdout> <actual-exit> <actual-stdout>
check() {
    if [ "$2" -ne "$4" ] || [ "$3" != "$5" ]; then
        fail=1
        echo "FAIL $CASE: $1 (expected exit $2, got $4)" >&2
        echo "--- expected stdout ---" >&2
        printf '%s\n' "$3" >&2
        echo "--- actual stdout ---" >&2
        printf '%s\n' "$5" >&2
    fi
}

# 1. colou*r: u zero times (color), once (colour), twice (colouur);
#    colr must not match.
expected=$(cat <<'EOF'
tests/corpus/regex.txt:color
tests/corpus/regex.txt:colour
tests/corpus/regex.txt:colouur
EOF
)
actual=$("$PRG" 'colou*r' tests/corpus/regex.txt); code=$?
check 'colou*r' 0 "$expected" "$code" "$actual"

# 2. Same pattern with -n: path:line:text, lines 9, 10, 12.
expected=$(cat <<'EOF'
tests/corpus/regex.txt:9:color
tests/corpus/regex.txt:10:colour
tests/corpus/regex.txt:12:colouur
EOF
)
actual=$("$PRG" -n 'colou*r' tests/corpus/regex.txt); code=$?
check '-n colou*r' 0 "$expected" "$code" "$actual"

# 3. aa*b: at least one 'a' before 'b' (aaab, aab, ab);
#    bare 'b' and 'aaa bbb ccc' must not match.
expected=$(cat <<'EOF'
tests/corpus/regex.txt:abc123
tests/corpus/regex.txt:abc
tests/corpus/regex.txt:aaab
tests/corpus/regex.txt:aab
tests/corpus/regex.txt:ab
tests/corpus/regex.txt:123abc456
EOF
)
actual=$("$PRG" 'aa*b' tests/corpus/regex.txt); code=$?
check 'aa*b' 0 "$expected" "$code" "$actual"

# 4. -c with a star pattern prints path:count.
expected=$(cat <<'EOF'
tests/corpus/regex.txt:6
EOF
)
actual=$("$PRG" -c 'aa*b' tests/corpus/regex.txt); code=$?
check '-c aa*b' 0 "$expected" "$code" "$actual"

# 5. hello *world: star after a space; one space and two spaces match.
expected=$(cat <<'EOF'
tests/corpus/regex.txt:hello world
tests/corpus/regex.txt:hello  world
EOF
)
actual=$("$PRG" 'hello *world' tests/corpus/regex.txt); code=$?
check 'hello *world' 0 "$expected" "$code" "$actual"

# 6. a.*c: star after '.' spans any run (including digits/spaces).
expected=$(cat <<'EOF'
tests/corpus/regex.txt:abc123
tests/corpus/regex.txt:abc
tests/corpus/regex.txt:aXc
tests/corpus/regex.txt:axc
tests/corpus/regex.txt:123abc456
tests/corpus/regex.txt:a1b2c3
tests/corpus/regex.txt:aaa bbb ccc
EOF
)
actual=$("$PRG" 'a.*c' tests/corpus/regex.txt); code=$?
check 'a.*c' 0 "$expected" "$code" "$actual"

# 7. Stdin, zero repetitions: ab*c matches ac (zero b) as well as
#    abc and abbc, but not adc. Stdin output has no path prefix.
expected=$(cat <<'EOF'
ac
abc
abbc
EOF
)
actual=$(printf 'ac\nabc\nabbc\nadc\n' | "$PRG" 'ab*c'); code=$?
check 'stdin ab*c' 0 "$expected" "$code" "$actual"

# 8. Stdin, a*b matches bare b (zero a); plain a and c do not match.
expected=$(cat <<'EOF'
b
ab
aab
aaab
EOF
)
actual=$(printf 'b\nab\naab\naaab\nc\na\n' | "$PRG" 'a*b'); code=$?
check 'stdin a*b' 0 "$expected" "$code" "$actual"

# 9. Greedy backtracking: a*ab must give back an 'a' so the literal
#    'ab' can match; bare b must not match.
expected=$(cat <<'EOF'
aaab
aab
ab
EOF
)
actual=$(printf 'aaab\naab\nab\nb\n' | "$PRG" 'a*ab'); code=$?
check 'stdin a*ab backtrack' 0 "$expected" "$code" "$actual"

# 10. No match: aaaaa*b needs at least four a's before b (corpus has
#     at most three). Empty stdout, exit 1.
expected=''
actual=$("$PRG" 'aaaaa*b' tests/corpus/regex.txt); code=$?
check 'aaaaa*b no match' 1 "$expected" "$code" "$actual"

if [ "$fail" -eq 0 ]; then
    echo "PASS $CASE"
    exit 0
else
    echo "FAIL $CASE"
    exit 1
fi
