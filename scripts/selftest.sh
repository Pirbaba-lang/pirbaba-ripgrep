#!/bin/sh
# selftest.sh -- run the pirbaba-ripgrep binary's built-in self test.
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/selftest.sh
#
# Passes only when "$PRG --selftest" exits 0 AND its output contains
# a line with: SELFTEST OK
# The program output is echoed either way so CI logs show what ran.

if [ -z "$PRG" ]; then
    echo "selftest: PRG is not set (path to the pirbaba-ripgrep binary)" >&2
    exit 1
fi

if [ ! -x "$PRG" ]; then
    echo "selftest: PRG is not executable: $PRG" >&2
    exit 1
fi

# Capture combined output; keep the exit status of the program itself.
out=$("$PRG" --selftest 2>&1)
status=$?

printf '%s\n' "$out"

if [ "$status" -ne 0 ]; then
    echo "selftest: FAIL -- $PRG --selftest exited with status $status (expected 0)" >&2
    exit 1
fi

case "$out" in
    *"SELFTEST OK"*)
        echo "selftest: PASS"
        exit 0
        ;;
    *)
        echo "selftest: FAIL -- output did not contain 'SELFTEST OK'" >&2
        exit 1
        ;;
esac
