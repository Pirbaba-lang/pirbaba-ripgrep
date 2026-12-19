#!/bin/sh
# 05_fixed_string.sh -- -F/--fixed-strings: pattern is a literal string,
# regex metacharacters (. ? * $ [ ] ( ) etc.) must NOT act as regex.
# Env: PRG = path to pirbaba-ripgrep binary; run from repo root.
# Exit 0 = pass, 1 = fail. Match exit 0, no-match exit 1.

CASE="05_fixed_string"
FAILURES=0
CHECKS=0

if [ -z "${PRG:-}" ]; then
    echo "FAIL $CASE: PRG env var is not set"
    exit 1
fi

TMP=$(mktemp -d) || { echo "FAIL $CASE: mktemp failed"; exit 1; }
trap 'rm -rf "$TMP"' EXIT INT TERM

# run_check <name> <expected-exit> <expected-stdout-file> <cmd...>
run_check() {
    _name=$1; _want_code=$2; _want_out=$3; shift 3
    CHECKS=$((CHECKS + 1))
    "$@" >"$TMP/got" 2>"$TMP/err"
    _got_code=$?
    if [ "$_got_code" -ne "$_want_code" ]; then
        echo "FAIL $CASE: $_name (exit $_got_code, want $_want_code)"
        FAILURES=$((FAILURES + 1))
        return
    fi
    if ! cmp -s "$_want_out" "$TMP/got"; then
        echo "FAIL $CASE: $_name (stdout differs; -want +got)"
        diff -u "$_want_out" "$TMP/got" | sed 's/^/    /'
        FAILURES=$((FAILURES + 1))
        return
    fi
    echo "PASS $CASE: $_name"
}

# run_check_stdin <name> <expected-exit> <expected-file> <stdin-file> <cmd...>
run_check_stdin() {
    _name=$1; _want_code=$2; _want_out=$3; _in=$4; shift 4
    CHECKS=$((CHECKS + 1))
    "$@" <"$_in" >"$TMP/got" 2>"$TMP/err"
    _got_code=$?
    if [ "$_got_code" -ne "$_want_code" ]; then
        echo "FAIL $CASE: $_name (exit $_got_code, want $_want_code)"
        FAILURES=$((FAILURES + 1))
        return
    fi
    if ! cmp -s "$_want_out" "$TMP/got"; then
        echo "FAIL $CASE: $_name (stdout differs; -want +got)"
        diff -u "$_want_out" "$TMP/got" | sed 's/^/    /'
        FAILURES=$((FAILURES + 1))
        return
    fi
    echo "PASS $CASE: $_name"
}

WORDS=tests/corpus/words.txt
NUMBERS=tests/corpus/numbers.txt
REGEX=tests/corpus/regex.txt
CODE=tests/corpus/code.rs.txt

# 1. Literal dot: 'cat.' matches only lines containing a real dot after cat
#    (regex 'cat.' would match almost every line of words.txt).
cat >"$TMP/exp" <<'EOF'
tests/corpus/words.txt:cat.
tests/corpus/words.txt:.cat.
EOF
run_check "literal-dot" 0 "$TMP/exp" "$PRG" -F 'cat.' "$WORDS"

# 2. Same with -n: path:line:text (cat. is line 4, .cat. is line 36).
cat >"$TMP/exp" <<'EOF'
tests/corpus/words.txt:4:cat.
tests/corpus/words.txt:36:.cat.
EOF
run_check "literal-dot-line-numbers" 0 "$TMP/exp" "$PRG" -F -n 'cat.' "$WORDS"

# 3. Literal '?': regex 'cat?' would match every 'ca'/'cat'; fixed matches one.
cat >"$TMP/exp" <<'EOF'
tests/corpus/words.txt:cat?
EOF
run_check "literal-question" 0 "$TMP/exp" "$PRG" -F 'cat?' "$WORDS"

# 4. Literal parentheses: '(cat)' is not a capture group under -F.
cat >"$TMP/exp" <<'EOF'
tests/corpus/words.txt:(cat)
EOF
run_check "literal-parens" 0 "$TMP/exp" "$PRG" -F '(cat)' "$WORDS"

# 5. No literal match where regex would match: 'a.c' (regex hits abc/aXc/axc)
#    and 'cat*' (regex hits every cat) must both be no-match, exit 1, no stdout.
: >"$TMP/exp"
run_check "dot-no-match" 1 "$TMP/exp" "$PRG" -F 'a.c' "$REGEX"
run_check "star-no-match" 1 "$TMP/exp" "$PRG" -F 'cat*' "$WORDS"

# 6. Literal '$' + dot: '$9.99' is not an end-anchor under -F.
cat >"$TMP/exp" <<'EOF'
tests/corpus/numbers.txt:price $9.99
EOF
run_check "literal-dollar-dot" 0 "$TMP/exp" "$PRG" -F '$9.99' "$NUMBERS"

# 7. Dotted quad: every dot literal, only the exact address matches.
cat >"$TMP/exp" <<'EOF'
tests/corpus/numbers.txt:192.168.0.1
EOF
run_check "literal-ip" 0 "$TMP/exp" "$PRG" -F '192.168.0.1' "$NUMBERS"

# 8. Literal brackets/quotes/semicolon from code: 'args[1]' is not a
#    character class, and the println! line matches verbatim with -n.
cat >"$TMP/exp" <<'EOF'
tests/corpus/code.rs.txt:    let pattern = &args[1];
EOF
run_check "literal-brackets" 0 "$TMP/exp" "$PRG" -F 'args[1]' "$CODE"

cat >"$TMP/exp" <<'EOF'
tests/corpus/code.rs.txt:8:    println!("hello from main");
EOF
run_check "literal-code-line" 0 "$TMP/exp" "$PRG" -F -n 'println!("hello from main");' "$CODE"

# 9. -c counts literal matches only: 'cat.' occurs on exactly 2 lines.
cat >"$TMP/exp" <<'EOF'
tests/corpus/words.txt:2
EOF
run_check "count" 0 "$TMP/exp" "$PRG" -F -c 'cat.' "$WORDS"

# 10. -l prints the path only, once.
cat >"$TMP/exp" <<'EOF'
tests/corpus/words.txt
EOF
run_check "files-with-matches" 0 "$TMP/exp" "$PRG" -F -l 'cat.' "$WORDS"

# 11. Long form --fixed-strings behaves like -F.
cat >"$TMP/exp" <<'EOF'
tests/corpus/words.txt:cat.
tests/corpus/words.txt:.cat.
EOF
run_check "long-flag" 0 "$TMP/exp" "$PRG" --fixed-strings 'cat.' "$WORDS"

# 12. stdin: matching lines only, no path prefix; 'a.c' literal, so the
#     regex-only line 'abc' must not appear. With -n: line:text.
cat >"$TMP/in" <<'EOF'
abc
a.c
axc
x a.c y
EOF
cat >"$TMP/exp" <<'EOF'
a.c
x a.c y
EOF
run_check_stdin "stdin" 0 "$TMP/exp" "$TMP/in" "$PRG" -F 'a.c'

cat >"$TMP/exp" <<'EOF'
2:a.c
4:x a.c y
EOF
run_check_stdin "stdin-line-numbers" 0 "$TMP/exp" "$TMP/in" "$PRG" -F -n 'a.c'

# 13. stdin no-match: exit 1, empty stdout.
: >"$TMP/exp"
run_check_stdin "stdin-no-match" 1 "$TMP/exp" "$TMP/in" "$PRG" -F 'a.*c'

if [ "$FAILURES" -eq 0 ]; then
    echo "PASS $CASE ($CHECKS checks)"
    exit 0
fi
echo "FAIL $CASE ($FAILURES of $CHECKS checks failed)"
exit 1
