#!/bin/sh
# Case 16: regex group (parentheses)
# Env: PRG = path to pirbaba-ripgrep binary. Run from repo root.
# A quantifier after ')' applies to the whole group, not just the last
# atom: '(ab)+' repeats "ab", unlike 'ab+' which repeats only "b".
# Groups may nest, contain '.'/alternation, and be optional with '?'.
# Output format: path:text without -n, path:line:text with -n,
# path:count with -c, path only with -l; stdin lines have no path
# prefix (line:text with -n). Exit: 0 match, 1 no match, 2 error.

PRG=${PRG:-./pirbaba-ripgrep}
CASE_NAME="16_regex_group"
REGEX="tests/corpus/regex.txt"
HELLO="tests/corpus/hello.txt"
fail=0

tmp_out=$(mktemp) || exit 1
tmp_exp=$(mktemp) || exit 1
trap 'rm -f "$tmp_out" "$tmp_exp"' EXIT INT TERM

# check <label> <expected-exit> ; expected stdout is in $tmp_exp,
# actual stdout is in $tmp_out, actual exit code is in $got_code.
check() {
    label=$1
    want_code=$2
    if [ "$got_code" -ne "$want_code" ]; then
        echo "FAIL: $CASE_NAME/$label exit code: got $got_code, want $want_code"
        fail=1
        return
    fi
    if ! cmp -s "$tmp_exp" "$tmp_out"; then
        echo "FAIL: $CASE_NAME/$label stdout differs (expected vs actual):"
        diff "$tmp_exp" "$tmp_out" || true
        fail=1
        return
    fi
    echo "ok: $CASE_NAME/$label"
}

# --- 1. Plain group is transparent: '(hello) (world)' = 'hello world' ---
cat > "$tmp_exp" <<'EOF'
tests/corpus/hello.txt:1:hello world
tests/corpus/hello.txt:15:hello world hello world
tests/corpus/hello.txt:19:final hello world line
EOF
"$PRG" -n '(hello) (world)' "$HELLO" > "$tmp_out" 2>/dev/null
got_code=$?
check "plain-group" 0

# --- 2. '+' repeats the whole group: '(abc)+' hits abc inside longer
#        lines too, but not aXc/axc/ABC123 ---
cat > "$tmp_exp" <<'EOF'
tests/corpus/regex.txt:abc123
tests/corpus/regex.txt:abc
tests/corpus/regex.txt:123abc456
EOF
"$PRG" '(abc)+' "$REGEX" > "$tmp_out" 2>/dev/null
got_code=$?
check "plus-group" 0

# --- 3. Anchored repeated group: '^(ab)+$' matches only the bare 'ab'
#        line, not aaab/aab/b ---
cat > "$tmp_exp" <<'EOF'
tests/corpus/regex.txt:7:ab
EOF
"$PRG" -n '^(ab)+$' "$REGEX" > "$tmp_out" 2>/dev/null
got_code=$?
check "anchored-plus-group" 0

# --- 4. Optional group: 'colo(u)?r' matches color and colour, but not
#        colr (missing 'o') or colouur (extra 'u') ---
cat > "$tmp_exp" <<'EOF'
tests/corpus/regex.txt:9:color
tests/corpus/regex.txt:10:colour
EOF
"$PRG" -n 'colo(u)?r' "$REGEX" > "$tmp_out" 2>/dev/null
got_code=$?
check "optional-group" 0

# --- 5. '.' inside a repeated group: '(a.c)+' ---
cat > "$tmp_exp" <<'EOF'
tests/corpus/regex.txt:1:abc123
tests/corpus/regex.txt:2:abc
tests/corpus/regex.txt:3:aXc
tests/corpus/regex.txt:4:axc
tests/corpus/regex.txt:25:123abc456
EOF
"$PRG" -n '(a.c)+' "$REGEX" > "$tmp_out" 2>/dev/null
got_code=$?
check "dot-in-group" 0

# --- 6. Alternation branch lengths inside a group: '^(aa|a)b$' matches
#        aab and ab, but not aaab or b ---
cat > "$tmp_exp" <<'EOF'
tests/corpus/regex.txt:6:aab
tests/corpus/regex.txt:7:ab
EOF
"$PRG" -n '^(aa|a)b$' "$REGEX" > "$tmp_out" 2>/dev/null
got_code=$?
check "alternation-in-group" 0

# --- 7. Nested groups with quantifiers: '((foo|bar) )+(baz)' matches
#        every foo/bar ... baz line, but not 'foo bar' (no baz) ---
cat > "$tmp_exp" <<'EOF'
tests/corpus/regex.txt:13:foo bar baz
tests/corpus/regex.txt:14:foo baz
tests/corpus/regex.txt:15:bar baz foo
EOF
"$PRG" -n '((foo|bar) )+(baz)' "$REGEX" > "$tmp_out" 2>/dev/null
got_code=$?
check "nested-groups" 0

# --- 8. -c counts lines matching a group pattern: '(ab)+' is in
#        abc123, abc, aaab, aab, ab and 123abc456 ---
cat > "$tmp_exp" <<'EOF'
tests/corpus/regex.txt:6
EOF
"$PRG" -c '(ab)+' "$REGEX" > "$tmp_out" 2>/dev/null
got_code=$?
check "group-count" 0

# --- 9. -l prints only paths of files with a group match ---
cat > "$tmp_exp" <<'EOF'
tests/corpus/regex.txt
EOF
"$PRG" -l '(xyz)' "$REGEX" "$HELLO" > "$tmp_out" 2>/dev/null
got_code=$?
check "group-files-with-matches" 0

# --- 10. stdin: '^(ab)+$' repeats the pair; aab/abb must not match.
#         No path prefix on stdin output. ---
cat > "$tmp_exp" <<'EOF'
abab
ab
ababab
EOF
printf 'abab\nab\nababab\naab\nabb\n' | "$PRG" '^(ab)+$' > "$tmp_out" 2>/dev/null
got_code=$?
check "stdin-plus-group" 0

# --- 11. stdin with -n: '^(ab)*$' also matches the empty line
#         (zero repetitions); format is line:text ---
cat > "$tmp_exp" <<'EOF'
1:ab
2:
3:abab
EOF
printf 'ab\n\nabab\naab\nb\n' | "$PRG" -n '^(ab)*$' > "$tmp_out" 2>/dev/null
got_code=$?
check "stdin-star-group-line-numbers" 0

# --- 12. No match for a group pattern: empty stdout, exit 1 ---
: > "$tmp_exp"
"$PRG" '(zzz|yyy)+' "$REGEX" > "$tmp_out" 2>/dev/null
got_code=$?
check "group-no-match" 1

# --- 13. Unbalanced '(' is a regex error: empty stdout, exit 2 ---
: > "$tmp_exp"
"$PRG" '(foo' "$REGEX" > "$tmp_out" 2>/dev/null
got_code=$?
check "unclosed-group-error" 2

# --- 14. Unbalanced ')' is a regex error: empty stdout, exit 2 ---
: > "$tmp_exp"
"$PRG" 'foo)' "$REGEX" > "$tmp_out" 2>/dev/null
got_code=$?
check "unmatched-close-paren-error" 2

if [ "$fail" -eq 0 ]; then
    echo "PASS: $CASE_NAME"
    exit 0
else
    echo "FAIL: $CASE_NAME"
    exit 1
fi
