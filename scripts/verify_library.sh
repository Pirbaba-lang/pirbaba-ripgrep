#!/bin/sh
# verify_library.sh -- build and run the library consumer example
# (examples/consumer.prr) against the ripgrep_lib facade and assert
# its exact output. This is the reusable-library proof: a separate
# program that only does `byabohar ripgrep_lib;`.
#
# Usage:
#   PIRBABA_BIN=/path/to/pirbaba sh scripts/verify_library.sh
#   sh scripts/verify_library.sh [/path/to/pirbaba]
#
# The compiler resolves `byabohar` modules from the directory of the
# file being built (the check_modules.sh pattern), so the consumer is
# copied into src/ for the build and the copy is removed afterwards,
# pass or fail. That copy step is the current honest state of module
# resolution. The prebuilt .prlib package path is proven separately
# by scripts/verify_prlib.sh (docs/LIBRARY.md).
#
# Exit status: 0 = all assertions passed, 1 = any failure.
# Last line is always:  LIBRARY CONSUMER OK <passed>/<total>
# (or LIBRARY CONSUMER FAIL <passed>/<total> on failure).

set -u
BIN=${1:-${PIRBABA_BIN:-pirbaba}}
cd "$(dirname "$0")/.." || exit 1

total=11
passed=0
copy=src/zz_consumer.prr
out_bin=/tmp/zz_consumer_bin
out_txt=/tmp/zz_consumer_out.txt

cleanup() {
    rm -f "$copy" "$out_bin" "$out_txt"
}
trap cleanup EXIT INT TERM

cp examples/consumer.prr "$copy" || {
    echo "FAIL copy examples/consumer.prr into src/"
    echo "LIBRARY CONSUMER FAIL 0/$total"
    exit 1
}

if PIRBABA_HOME="${PIRBABA_HOME:-}" "$BIN" build "$copy" "$out_bin" > "$out_txt" 2>&1; then
    passed=$((passed + 1))
    echo "PASS consumer builds against ripgrep_lib"
else
    echo "FAIL consumer builds against ripgrep_lib"
    head -20 "$out_txt"
    echo "LIBRARY CONSUMER FAIL $passed/$total"
    exit 1
fi

"$out_bin" > "$out_txt" 2>&1
rc=$?
cat "$out_txt"

check_line() {
    if grep -qx "$1" "$out_txt"; then
        passed=$((passed + 1))
        echo "PASS output line: $1"
    else
        echo "FAIL output line missing: $1"
    fi
}

check_line "glob:1"
check_line "ignore:1"
check_line "literal:6"
check_line "regex:1"
check_line "byte:2"
check_line "class:1"
check_line "count:3"
check_line "bangla:1"
check_line "selftest:1"
check_line "src/main.prr:42:hello ripgrep world"

# Assertions: 1 build + 10 output lines = 11. The exit code is checked
# separately below; it is 0 only when every printed value matched.
if [ "$rc" -ne 0 ]; then
    echo "FAIL consumer exit code $rc (expected 0)"
    echo "LIBRARY CONSUMER FAIL $passed/$total"
    exit 1
fi

if [ "$passed" -eq "$total" ]; then
    echo "LIBRARY CONSUMER OK $passed/$total"
    exit 0
fi
echo "LIBRARY CONSUMER FAIL $passed/$total"
exit 1
