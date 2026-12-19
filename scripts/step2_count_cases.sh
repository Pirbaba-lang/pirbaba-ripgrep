#!/bin/sh
# step2_count_cases.sh -- count Step 2 test cases and selftest modules.
#
# Counts, without running anything:
#   cases            tests/cases/*.sh
#   selftest_st      src/st_*.prr   (Step 1 selftest modules)
#   selftest_st2     src/st2_*.prr  (Step 2 selftest modules)
#   selftest_modules selftest_st + selftest_st2
#
# Usage:
#   sh scripts/step2_count_cases.sh [--list]
#
# Output is stable key=value lines (one per count), suitable for CI
# logs and for other scripts to parse. With --list, the counted file
# names are printed first, one per line, prefixed by their group:
#   case <name>
#   selftest <name>
# followed by the same key=value summary.
#
# Exit status: 0 if both groups are non-empty, 1 if either group is
# empty (a missing/empty directory is a broken tree, not a zero to
# report as success), 2 on usage error or if the repo root cannot be
# resolved. This script never builds or runs the binary under test;
# it only counts files, so it is safe to run before a build exists.

set -u

list=0
case "${1:-}" in
    "") ;;
    --list) list=1 ;;
    -h|--help)
        echo "usage: sh scripts/step2_count_cases.sh [--list]"
        exit 0
        ;;
    *)
        echo "step2_count_cases: unknown argument: $1" >&2
        echo "usage: sh scripts/step2_count_cases.sh [--list]" >&2
        exit 2
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "step2_count_cases: too many arguments" >&2
    echo "usage: sh scripts/step2_count_cases.sh [--list]" >&2
    exit 2
fi

# Repo root = parent of the directory holding this script, so the
# counts are the same no matter where the caller runs it from.
script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd) || exit 2
repo_root=$(dirname -- "$script_dir")

cases=0
for f in "$repo_root"/tests/cases/*.sh; do
    # Unmatched glob stays literal in POSIX sh; skip it.
    [ -f "$f" ] || continue
    cases=$((cases + 1))
    if [ "$list" -eq 1 ]; then
        echo "case $(basename -- "$f")"
    fi
done

selftest_st=0
for f in "$repo_root"/src/st_*.prr; do
    [ -f "$f" ] || continue
    selftest_st=$((selftest_st + 1))
    if [ "$list" -eq 1 ]; then
        echo "selftest $(basename -- "$f")"
    fi
done

selftest_st2=0
for f in "$repo_root"/src/st2_*.prr; do
    [ -f "$f" ] || continue
    selftest_st2=$((selftest_st2 + 1))
    if [ "$list" -eq 1 ]; then
        echo "selftest $(basename -- "$f")"
    fi
done

selftest_modules=$((selftest_st + selftest_st2))

echo "cases=$cases"
echo "selftest_st=$selftest_st"
echo "selftest_st2=$selftest_st2"
echo "selftest_modules=$selftest_modules"

if [ "$cases" -eq 0 ]; then
    echo "step2_count_cases: no case files found under tests/cases/" >&2
    exit 1
fi
if [ "$selftest_modules" -eq 0 ]; then
    echo "step2_count_cases: no selftest modules found under src/ (st_*.prr, st2_*.prr)" >&2
    exit 1
fi
exit 0
