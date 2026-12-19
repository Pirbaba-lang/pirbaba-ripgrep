#!/bin/sh
# version_check.sh - pirbaba-ripgrep Step 1 smoke check
# Chalao: $PRG --help ; exit 0 hote hobe ebong usage e "pirbaba-ripgrep" thakte hobe.
# Usage: PRG=./pirbaba-ripgrep sh scripts/version_check.sh
#        (PRG na dile default ./pirbaba-ripgrep)

PRG="${PRG:-./pirbaba-ripgrep}"

if [ ! -x "$PRG" ]; then
    echo "version_check: FAIL - program not executable: $PRG" >&2
    exit 1
fi

out=$("$PRG" --help 2>&1)
status=$?

if [ "$status" -ne 0 ]; then
    echo "version_check: FAIL - '$PRG --help' exited with status $status (expected 0)" >&2
    echo "$out" >&2
    exit 1
fi

case "$out" in
    *pirbaba-ripgrep*)
        echo "version_check: PASS - '$PRG --help' exit 0, usage contains pirbaba-ripgrep"
        exit 0
        ;;
    *)
        echo "version_check: FAIL - usage output does not contain 'pirbaba-ripgrep'" >&2
        echo "$out" >&2
        exit 1
        ;;
esac
