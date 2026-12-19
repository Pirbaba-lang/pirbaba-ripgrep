#!/bin/sh
# Case 30: unicode literal search.
# Env: PRG = path to pirbaba-ripgrep binary. Run from repo root.
# Fixture: tests/corpus/unicode.txt (UTF-8: Bangla, emoji, accented
# Latin, Greek, CJK). Unicode pattern bytes must match as a literal
# substring and matched lines must be printed byte-for-byte intact.
# Format without -n: path:text; with -n: path:line:text;
# -c: path:count; -l: path only; stdin: matching lines only.
# Exit codes: match 0, no match 1, error 2.
# Exact stdout (heredoc) and exit code are compared per sub-test.

CASE="30_unicode_literal"
failures=0
UNI="tests/corpus/unicode.txt"

if [ -z "${PRG:-}" ]; then
    echo "FAIL: $CASE (PRG is not set)"
    exit 1
fi

tmp=$(mktemp -d) || { echo "FAIL: $CASE (mktemp failed)"; exit 1; }
trap 'rm -rf "$tmp"' 0

# report NAME EXPECTED_EXIT ACTUAL_EXIT
# Compares $tmp/expected against $tmp/actual byte for byte.
report() {
    if [ "$2" -eq "$3" ] && cmp -s "$tmp/expected" "$tmp/actual"; then
        echo "PASS: $CASE/$1"
    else
        echo "FAIL: $CASE/$1 (expected exit $2, got $3)"
        echo "--- expected stdout ---"
        cat "$tmp/expected"
        echo "--- actual stdout ---"
        cat "$tmp/actual"
        echo "--- stderr ---"
        cat "$tmp/stderr"
        echo "-----------------------"
        failures=$((failures + 1))
    fi
}

# 1. Bangla literal substring: matches inside longer words too
#    (বাংলায়, বাংলাদেশের), not only the standalone word বাংলা.
"$PRG" 'বাংলা' "$UNI" >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
tests/corpus/unicode.txt:আমি বাংলায় গান গাই
tests/corpus/unicode.txt:ঢাকা বাংলাদেশের রাজধানী
tests/corpus/unicode.txt:বাংলা needle বাংলা
tests/corpus/unicode.txt:🇧🇩 বাংলাদেশের পতাকা
EOF
report bangla-literal 0 "$code"

# 2. Same Bangla literal with -n: path:line:text, text intact.
"$PRG" -n 'বাংলা' "$UNI" >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
tests/corpus/unicode.txt:1:আমি বাংলায় গান গাই
tests/corpus/unicode.txt:2:ঢাকা বাংলাদেশের রাজধানী
tests/corpus/unicode.txt:9:বাংলা needle বাংলা
tests/corpus/unicode.txt:17:🇧🇩 বাংলাদেশের পতাকা
EOF
report bangla-literal-n 0 "$code"

# 3. Single Bangla word occurring on exactly one line.
"$PRG" -n 'ঢাকা' "$UNI" >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
tests/corpus/unicode.txt:2:ঢাকা বাংলাদেশের রাজধানী
EOF
report bangla-single 0 "$code"

# 4. Emoji literal (4-byte UTF-8): line printed once even though
#    the emoji occurs twice on it.
"$PRG" -n '🔥' "$UNI" >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
tests/corpus/unicode.txt:8:🔥 needle 🔥
EOF
report emoji-literal 0 "$code"

# 5. Accented Latin literal (2-byte UTF-8 sequences).
"$PRG" 'café' "$UNI" >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
tests/corpus/unicode.txt:café naïve résumé
EOF
report accented-literal 0 "$code"

# 6. Greek literal.
"$PRG" -n 'αβγ' "$UNI" >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
tests/corpus/unicode.txt:19:αβγ δευ ζην needle
EOF
report greek-literal 0 "$code"

# 7. CJK literal (3-byte UTF-8), occurring twice on the line.
"$PRG" -n '中文' "$UNI" >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
tests/corpus/unicode.txt:20:中文测试 needle 中文
EOF
report cjk-literal 0 "$code"

# 8. Fixed-string mode (-F) with a unicode pattern.
"$PRG" -F -n 'বাংলা' "$UNI" >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
tests/corpus/unicode.txt:1:আমি বাংলায় গান গাই
tests/corpus/unicode.txt:2:ঢাকা বাংলাদেশের রাজধানী
tests/corpus/unicode.txt:9:বাংলা needle বাংলা
tests/corpus/unicode.txt:17:🇧🇩 বাংলাদেশের পতাকা
EOF
report bangla-fixed-string 0 "$code"

# 9. Count mode (-c) with a unicode pattern: path:count.
"$PRG" -c 'বাংলা' "$UNI" >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
tests/corpus/unicode.txt:4
EOF
report bangla-count 0 "$code"

# 10. Files-with-matches mode (-l) with a unicode pattern: path only.
"$PRG" -l '🔥' "$UNI" >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
tests/corpus/unicode.txt
EOF
report emoji-files-with-matches 0 "$code"

# 11. ASCII needle inside unicode lines: every such line is printed
#     intact, counted once per line (15 lines).
"$PRG" -c needle "$UNI" >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
tests/corpus/unicode.txt:15
EOF
report needle-count-in-unicode 0 "$code"

# 12. Unicode pattern on stdin: matching lines only, no path prefix.
printf '%s\n' 'প্রথম লাইন' 'বাংলা এখানে' 'শেষ লাইন' \
    | "$PRG" 'বাংলা' >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
বাংলা এখানে
EOF
report stdin-unicode 0 "$code"

# 13. Unicode pattern on stdin with -n: line:text, no path prefix.
printf '%s\n' 'প্রথম লাইন' 'বাংলা এখানে' 'শেষ লাইন' \
    | "$PRG" -n 'বাংলা' >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
2:বাংলা এখানে
EOF
report stdin-unicode-n 0 "$code"

# 14. Absent unicode literal: empty stdout, exit 1.
"$PRG" '🦄🦄' "$UNI" >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
EOF
report unicode-no-match 1 "$code"

if [ "$failures" -eq 0 ]; then
    echo "PASS: $CASE"
    exit 0
else
    echo "FAIL: $CASE ($failures sub-test(s) failed)"
    exit 1
fi
