#!/bin/sh
# bisect_main.sh -- prefix-compile bisect for src/main.prr.
# Shell port of the former Python script (no Python in Pirbaba
# repos). Builds src/zz_check.prr importing main's modules one
# prefix at a time (modules in `byabohar <name>;` order, plus a
# trivial mul) and stops at the first prefix that fails,
# printing "PREFIX FAIL <0-based index> <module>" and the first
# 500 chars of compiler output; otherwise "ALL PREFIX PASS <n>".
# Run from the repo root. Exit 0 either way, like the original:
# this is a diagnostic, not a gate.
#
# Usage: sh scripts/bisect_main.sh <pirbaba-binary>

set -u

if [ "$#" -ne 1 ]; then
    echo "usage: bisect_main.sh <pirbaba-binary>" >&2
    exit 1
fi
compiler=$1

mods=$(sed -n 's/^byabohar \([a-z0-9_]*\);.*/\1/p' src/main.prr)
trap 'rm -f src/zz_check.prr' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

i=0
prefix=""
for mod in $mods; do
    prefix="${prefix}byabohar $mod;
"
    printf '%skaj mul() -> songkhya { ferot 42; }\n' "$prefix" \
        >src/zz_check.prr
    output=$("$compiler" build src/zz_check.prr /tmp/zz_bin 2>&1 </dev/null)
    rc=$?
    if [ "$rc" -ne 0 ]; then
        echo "PREFIX FAIL $i $mod"
        printf '%.500s\n' "$output"
        exit 0
    fi
    i=$((i + 1))
done
echo "ALL PREFIX PASS $i"
