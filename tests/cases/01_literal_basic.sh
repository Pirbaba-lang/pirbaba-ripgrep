#!/bin/sh
# Case 01: literal basic search.
# Env: PRG = path to pirbaba-ripgrep binary. Run from repo root.
# Fixtures: tests/corpus/hello.txt, tests/corpus/many.txt
# Output format: path:text without -n, path:line:text with -n.
# Exit codes: 0 = match, 1 = no match, 2 = error.

CASE="01_literal_basic"
PRG=${PRG:-./pirbaba-ripgrep}
HELLO="tests/corpus/hello.txt"
MANY="tests/corpus/many.txt"
fail=0

# check <description> <expected-exit> <expected-stdout> <actual-exit> <actual-stdout>
check() {
    if [ "$4" -ne "$2" ]; then
        echo "FAIL $CASE: $1: exit code $4, expected $2"
        fail=1
        return
    fi
    if [ "$5" != "$3" ]; then
        echo "FAIL $CASE: $1: stdout mismatch"
        echo "--- expected ---"
        printf '%s\n' "$3"
        echo "--- actual ---"
        printf '%s\n' "$5"
        echo "--- end ---"
        fail=1
        return
    fi
}

# 1. Plain literal, case-sensitive: only lowercase "hello" lines match.
expected=$(cat <<'EOF'
tests/corpus/hello.txt:hello world
tests/corpus/hello.txt:hello
tests/corpus/hello.txt:world hello
tests/corpus/hello.txt:say hello to the world
tests/corpus/hello.txt:hello 123 world
tests/corpus/hello.txt:123 hello 123
tests/corpus/hello.txt:hello world hello world
tests/corpus/hello.txt:mixed Hello and hello and HELLO
tests/corpus/hello.txt:final hello world line
EOF
)
actual=$("$PRG" hello "$HELLO" 2>/dev/null); code=$?
check "literal hello" 0 "$expected" "$code" "$actual"

# 2. Same search with -n: path:line:text.
expected=$(cat <<'EOF'
tests/corpus/hello.txt:1:hello world
tests/corpus/hello.txt:4:hello
tests/corpus/hello.txt:7:world hello
tests/corpus/hello.txt:8:say hello to the world
tests/corpus/hello.txt:10:hello 123 world
tests/corpus/hello.txt:11:123 hello 123
tests/corpus/hello.txt:15:hello world hello world
tests/corpus/hello.txt:18:mixed Hello and hello and HELLO
tests/corpus/hello.txt:19:final hello world line
EOF
)
actual=$("$PRG" -n hello "$HELLO" 2>/dev/null); code=$?
check "literal hello -n" 0 "$expected" "$code" "$actual"

# 3. Literal containing a space.
expected=$(cat <<'EOF'
tests/corpus/hello.txt:hello world
tests/corpus/hello.txt:hello world hello world
tests/corpus/hello.txt:final hello world line
EOF
)
actual=$("$PRG" "hello world" "$HELLO" 2>/dev/null); code=$?
check "literal 'hello world'" 0 "$expected" "$code" "$actual"

# 4. Substring match (not whole word / whole line): "ell" hits every
#    hello/Hello/HELLO variant line.
expected=$(cat <<'EOF'
tests/corpus/hello.txt:hello world
tests/corpus/hello.txt:Hello world
tests/corpus/hello.txt:hello
tests/corpus/hello.txt:Hello
tests/corpus/hello.txt:world hello
tests/corpus/hello.txt:say hello to the world
tests/corpus/hello.txt:hello 123 world
tests/corpus/hello.txt:123 hello 123
tests/corpus/hello.txt:hello world hello world
tests/corpus/hello.txt:Hello Hello Hello
tests/corpus/hello.txt:mixed Hello and hello and HELLO
tests/corpus/hello.txt:final hello world line
EOF
)
actual=$("$PRG" ell "$HELLO" 2>/dev/null); code=$?
check "substring ell" 0 "$expected" "$code" "$actual"

# 5. Sparse matches in a larger file, with line numbers.
expected=$(cat <<'EOF'
tests/corpus/many.txt:10:line010 needle
tests/corpus/many.txt:50:line050 needle
tests/corpus/many.txt:99:line099 needle
EOF
)
actual=$("$PRG" -n needle "$MANY" 2>/dev/null); code=$?
check "needle in many.txt -n" 0 "$expected" "$code" "$actual"

# 6. A line matching multiple times is printed once.
actual=$("$PRG" -n "Hello Hello" "$HELLO" 2>/dev/null); code=$?
expected=$(cat <<'EOF'
tests/corpus/hello.txt:16:Hello Hello Hello
EOF
)
check "repeated literal printed once" 0 "$expected" "$code" "$actual"

# 7. No match: empty stdout, exit 1.
actual=$("$PRG" zzz_no_such_literal_zzz "$HELLO" 2>/dev/null); code=$?
check "no match" 1 "" "$code" "$actual"

# 8. No match with -n: still empty stdout, exit 1.
actual=$("$PRG" -n zzz_no_such_literal_zzz "$MANY" 2>/dev/null); code=$?
check "no match -n" 1 "" "$code" "$actual"

if [ "$fail" -eq 0 ]; then
    echo "PASS $CASE"
    exit 0
else
    echo "FAIL $CASE"
    exit 1
fi
