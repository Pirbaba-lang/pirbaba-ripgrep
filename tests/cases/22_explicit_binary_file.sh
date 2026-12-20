#!/bin/sh
# Case 22: explicit binary file.
# Env: PRG = path to pirbaba-ripgrep binary. Run from repo root.
# Fixture: tests/corpus/binary.bin
#   line 1: binary corpus fixture            (plain text)
#   line 2: <NUL><01><02><NUL><FF><FE> needle
#   line 3: <NUL><NUL> tail needle again
#   line 4: <NUL> end
# Recursion skips binary files, but a binary file named explicitly on the
# command line must be searched. Line-printing modes print the rg binary
# notice instead of raw lines (bare notice: single explicit file, no -H);
# -c prints path:count, -l path only. First NUL is at offset 22.
# Exit codes: 0 = match, 1 = no match, 2 = error.
# Note: exact-stdout checks use the plain-text line, -c and -l so no raw
# NUL/binary bytes have to round-trip through shell variables.

CASE="22_explicit_binary_file"
PRG=${PRG:-./pirbaba-ripgrep}
BIN="tests/corpus/binary.bin"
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

# 1. Explicit binary file is searched: match prints the binary notice.
expected='binary file matches (found "\0" byte around offset 22)' 
actual=$("$PRG" "binary corpus" "$BIN" 2>/dev/null); code=$?
check "explicit binary, plain line" 0 "$expected" "$code" "$actual"

# 2. Same with -n: still the notice, no line number.
expected='binary file matches (found "\0" byte around offset 22)' 
actual=$("$PRG" -n "binary corpus" "$BIN" 2>/dev/null); code=$?
check "explicit binary, plain line -n" 0 "$expected" "$code" "$actual"

# 3. Matches on lines that also contain NUL/binary bytes are found:
#    "needle" is on lines 2 and 3, so -c reports 2.
expected=$(cat <<'EOF'
tests/corpus/binary.bin:2
EOF
)
actual=$("$PRG" -c needle "$BIN" 2>/dev/null); code=$?
check "explicit binary, needle -c" 0 "$expected" "$code" "$actual"

# 4. -l lists the explicit binary file once.
expected=$(cat <<'EOF'
tests/corpus/binary.bin
EOF
)
actual=$("$PRG" -l needle "$BIN" 2>/dev/null); code=$?
check "explicit binary, needle -l" 0 "$expected" "$code" "$actual"

# 5. Text after the binary bytes on line 3 is searchable too ("tail"
#    occurs once, on a line starting with NUL bytes).
expected=$(cat <<'EOF'
tests/corpus/binary.bin:1
EOF
)
actual=$("$PRG" -c tail "$BIN" 2>/dev/null); code=$?
check "explicit binary, tail after NULs -c" 0 "$expected" "$code" "$actual"

# 6. No match in the explicit binary file: empty stdout, exit 1.
actual=$("$PRG" zzz_no_such_literal_zzz "$BIN" 2>/dev/null); code=$?
check "explicit binary, no match" 1 "" "$code" "$actual"

# 7. Contrast: recursion over the corpus directory skips the binary file,
#    so its unique plain-text line is NOT found there (exit 1, no output),
#    even though naming the file explicitly (check 1) finds it.
actual=$("$PRG" "binary corpus" tests/corpus 2>/dev/null); code=$?
check "recursion skips binary" 1 "" "$code" "$actual"

if [ "$fail" -eq 0 ]; then
    echo "PASS $CASE"
    exit 0
else
    echo "FAIL $CASE"
    exit 1
fi
