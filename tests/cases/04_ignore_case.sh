#!/bin/sh
# Case 04: ignore case (-i / --ignore-case)
# Env: PRG = path to pirbaba-ripgrep binary; run from repo root.
# Compares exact stdout and exit code for each sub-check.

PRG=${PRG:-./pirbaba-ripgrep}
CASE_NAME="04_ignore_case"
fail=0

tmp_out=$(mktemp) || exit 1
tmp_exp=$(mktemp) || exit 1
trap 'rm -f "$tmp_out" "$tmp_exp"' EXIT INT TERM

# check <label> <expected-exit> ; expected stdout is read from heredoc
# into $tmp_exp before calling, actual stdout is in $tmp_out, and
# actual exit code is in $got_code.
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

# --- 1. -i with -n on corpus/case.txt: every line but line 12 matches ---
cat > "$tmp_exp" <<'EOF'
tests/corpus/case.txt:1:case
tests/corpus/case.txt:2:Case
tests/corpus/case.txt:3:CASE
tests/corpus/case.txt:4:CaSe
tests/corpus/case.txt:5:cAsE
tests/corpus/case.txt:6:casE
tests/corpus/case.txt:7:CASe
tests/corpus/case.txt:8:lowercase case here
tests/corpus/case.txt:9:Upper CASE here
tests/corpus/case.txt:10:Mixed CaSe here
tests/corpus/case.txt:11:Title Case here
tests/corpus/case.txt:13:CASECASE
tests/corpus/case.txt:14:casecase
tests/corpus/case.txt:15:CaseCase
tests/corpus/case.txt:16:a case in point
tests/corpus/case.txt:17:A CASE IN POINT
tests/corpus/case.txt:18:A Case In Point
tests/corpus/case.txt:19:snake_case_identifier
tests/corpus/case.txt:20:SCREAMING_CASE_IDENTIFIER
tests/corpus/case.txt:21:camelCaseIdentifier
tests/corpus/case.txt:22:PascalCaseIdentifier
tests/corpus/case.txt:23:CASE at start
tests/corpus/case.txt:24:at end CASE
tests/corpus/case.txt:25:casecasecase
EOF
"$PRG" -i -n case tests/corpus/case.txt > "$tmp_out" 2>/dev/null
got_code=$?
check "short-flag-line-numbers" 0

# --- 2. --ignore-case, no -n: format is path:text ---
cat > "$tmp_exp" <<'EOF'
tests/corpus/hello.txt:hello world
tests/corpus/hello.txt:Hello world
tests/corpus/hello.txt:HELLO WORLD
tests/corpus/hello.txt:hello
tests/corpus/hello.txt:Hello
tests/corpus/hello.txt:HELLO
tests/corpus/hello.txt:world hello
tests/corpus/hello.txt:say hello to the world
tests/corpus/hello.txt:hello 123 world
tests/corpus/hello.txt:123 hello 123
tests/corpus/hello.txt:hello world hello world
tests/corpus/hello.txt:Hello Hello Hello
tests/corpus/hello.txt:mixed Hello and hello and HELLO
tests/corpus/hello.txt:final hello world line
EOF
"$PRG" --ignore-case HELLO tests/corpus/hello.txt > "$tmp_out" 2>/dev/null
got_code=$?
check "long-flag-no-line-numbers" 0

# --- 3. -i -c counts all case variants; without -i only exact case ---
cat > "$tmp_exp" <<'EOF'
tests/corpus/case.txt:24
EOF
"$PRG" -i -c case tests/corpus/case.txt > "$tmp_out" 2>/dev/null
got_code=$?
check "ignore-case-count" 0

cat > "$tmp_exp" <<'EOF'
tests/corpus/case.txt:7
EOF
"$PRG" -c CASE tests/corpus/case.txt > "$tmp_out" 2>/dev/null
got_code=$?
check "case-sensitive-count-baseline" 0

# --- 4. -i -l prints path only, only for files with a match ---
cat > "$tmp_exp" <<'EOF'
tests/corpus/hello.txt
EOF
"$PRG" -i -l hello tests/corpus/hello.txt tests/corpus/words.txt > "$tmp_out" 2>/dev/null
got_code=$?
check "ignore-case-files-with-matches" 0

# --- 5. stdin with -i: matching lines only, no path prefix ---
cat > "$tmp_exp" <<'EOF'
Hello
HELLO
hElLo world
EOF
printf 'Hello\nbye\nHELLO\nhElLo world\n' | "$PRG" -i hello > "$tmp_out" 2>/dev/null
got_code=$?
check "stdin-ignore-case" 0

# --- 6. stdin with -i -n: format is line:text ---
cat > "$tmp_exp" <<'EOF'
1:Hello
3:HELLO
4:hElLo world
EOF
printf 'Hello\nbye\nHELLO\nhElLo world\n' | "$PRG" -i -n hello > "$tmp_out" 2>/dev/null
got_code=$?
check "stdin-ignore-case-line-numbers" 0

# --- 7. No match even with -i: empty stdout, exit 1 ---
: > "$tmp_exp"
"$PRG" -i zebra tests/corpus/case.txt > "$tmp_out" 2>/dev/null
got_code=$?
check "ignore-case-no-match" 1

if [ "$fail" -eq 0 ]; then
    echo "PASS: $CASE_NAME"
    exit 0
else
    echo "FAIL: $CASE_NAME"
    exit 1
fi
