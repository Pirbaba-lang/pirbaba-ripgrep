#!/bin/sh
# run_cases.sh -- test harness for pirbaba-ripgrep.
#
# Runs every tests/cases/*.sh case script (or only the case files named on
# the command line) from the repo root, passing the program under test via
# the PRG environment variable. Each case exits 0 on pass, nonzero on fail
# and prints its own PASS/FAIL lines; this harness counts them, prints a
# summary, and exits nonzero if any case failed (or none ran).
#
# Usage:
#   scripts/run_cases.sh [case.sh ...]
#   PRG=/path/to/pirbaba-ripgrep scripts/run_cases.sh
#
# PRG defaults to ./pirbaba-ripgrep in the repo root. A relative PRG with
# a slash is resolved against the caller's working directory before this
# script changes into the repo root, so `PRG=./pirbaba-ripgrep` works from
# anywhere. A bare name (no slash) is left for PATH lookup.

set -u

# Repo root = parent of the directory holding this script.
script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd) || exit 2
repo_root=$(dirname -- "$script_dir")

# Resolve PRG before cd, while relative paths still mean what caller meant.
if [ -z "${PRG:-}" ]; then
    PRG="$repo_root/pirbaba-ripgrep"
else
    case "$PRG" in
        /*) ;;                       # absolute: keep as is
        */*) PRG="$(pwd)/$PRG" ;;    # relative path: anchor at caller cwd
        *) ;;                        # bare name: PATH lookup
    esac
fi
export PRG

# Cases use repo-root-relative fixture paths (tests/corpus/...).
cd "$repo_root" || {
    echo "run_cases: cannot cd to repo root: $repo_root" >&2
    exit 2
}

echo "run_cases: PRG=$PRG"
echo "run_cases: repo=$repo_root"

pass=0
fail=0
failed_cases=""

run_case() {
    case_file=$1
    case_name=$(basename -- "$case_file" .sh)
    echo "--- $case_name ---"
    if sh "$case_file"; then
        pass=$((pass + 1))
    else
        code=$?
        echo "FAIL $case_name (harness: case exited $code)"
        fail=$((fail + 1))
        failed_cases="$failed_cases $case_name"
    fi
}

if [ "$#" -gt 0 ]; then
    for case_file in "$@"; do
        if [ -f "$case_file" ]; then
            run_case "$case_file"
        elif [ -f "tests/cases/$case_file" ]; then
            run_case "tests/cases/$case_file"
        elif [ -f "tests/cases/$case_file.sh" ]; then
            run_case "tests/cases/$case_file.sh"
        else
            echo "FAIL $case_file (harness: no such case file)"
            fail=$((fail + 1))
            failed_cases="$failed_cases $case_file"
        fi
    done
else
    found=0
    for case_file in tests/cases/*.sh; do
        # Unmatched glob stays literal in POSIX sh; skip it.
        [ -f "$case_file" ] || continue
        found=1
        run_case "$case_file"
    done
    if [ "$found" -eq 0 ]; then
        echo "run_cases: no case files found under tests/cases/" >&2
    fi
fi

total=$((pass + fail))
echo "=== Summary: $pass passed, $fail failed, $total total ==="
if [ "$fail" -gt 0 ]; then
    echo "Failed cases:$failed_cases"
fi

if [ "$total" -eq 0 ]; then
    echo "run_cases: nothing ran; treating as failure" >&2
    exit 2
fi
if [ "$fail" -gt 0 ]; then
    exit 1
fi
exit 0
