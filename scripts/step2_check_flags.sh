#!/bin/sh
# step2_check_flags.sh -- check that "$PRG --help" mentions every
# Step 2 flag.
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/step2_check_flags.sh
#   sh scripts/step2_check_flags.sh [/path/to/pirbaba-ripgrep]
#
# PRG defaults to ./pirbaba-ripgrep in the repo root (parent of
# scripts/). A relative PRG with a slash is resolved against the
# caller's working directory; a bare name is left for PATH lookup.
# An optional positional argument overrides PRG.
#
# Only stdout is checked: help text is the stdout contract, so a
# flag named only in a stderr error message does not count.
# Flags are matched as whole tokens, not substrings, so e.g. "-S"
# inside a longer word does not pass, while the grouped forms the
# help actually prints ("-A/-B/-C", "-m/--max-count",
# "-g/--glob") do. Long forms the parser accepts but the help
# does not print (e.g. --smart-case, --after-context) are
# deliberately not required here.
#
# Exit status: 0 if --help exits 0 and mentions every Step 2
# flag, 1 if the binary is missing/not executable, --help exits
# nonzero or prints nothing, or any flag is missing, 2 on usage
# error.

set -u

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/step2_check_flags.sh [PRG]"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "step2_check_flags: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/step2_check_flags.sh [PRG]" >&2
    exit 2
fi
if [ "$#" -eq 1 ]; then
    PRG=$1
fi

# Repo root = parent of the directory holding this script, so the
# default binary path is the same no matter where the caller runs
# this from.
script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd) || exit 2
repo_root=$(dirname -- "$script_dir")

if [ -z "${PRG:-}" ]; then
    PRG="$repo_root/pirbaba-ripgrep"
else
    case "$PRG" in
        /*) ;;                       # absolute: keep as is
        */*) PRG="$(pwd)/$PRG" ;;    # relative path: anchor at caller cwd
        *) ;;                        # bare name: PATH lookup
    esac
fi

case "$PRG" in
    */*)
        if [ ! -x "$PRG" ]; then
            echo "FAIL step2_check_flags: PRG binary not executable: $PRG" >&2
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL step2_check_flags: PRG binary not found: $PRG" >&2
            exit 1
        fi
        ;;
esac

# Capture stdout only; stderr stays on the script's stderr so CI
# logs show it, but it cannot satisfy a flag check.
out=$("$PRG" --help)
status=$?

if [ "$status" -ne 0 ]; then
    echo "FAIL step2_check_flags: '$PRG --help' exited with status $status (expected 0)" >&2
    if [ -n "$out" ]; then
        printf '%s\n' "$out" >&2
    fi
    exit 1
fi
if [ -z "$out" ]; then
    echo "FAIL step2_check_flags: '$PRG --help' printed nothing on stdout" >&2
    exit 1
fi

# Normalise separators that can join or follow a flag in help text
# ("-A/-B/-C", "--max-count=NUM", "-S,") to spaces, then pad both
# ends, so each flag can be matched as a whole space-delimited
# token with a case pattern.
normalized=" $(printf '%s' "$out" | tr '/,;:()[]=\t\r\n' '            ') "

# Step 2 flags, as printed by --help: smart case, word/line
# regexp, invert, only-matching, context, max-count, glob,
# hidden, no-ignore, follow. (Step 1 flags -n -i -F -c -l are
# not this script's job.)
flags="-S -w -x -v -o -A -B -C -m --max-count -g --glob --hidden --no-ignore --follow"

pass=0
fail=0
missing=""
for flag in $flags; do
    case "$normalized" in
        *" $flag "*)
            echo "ok step2_check_flags: $flag"
            pass=$((pass + 1))
            ;;
        *)
            echo "FAIL step2_check_flags: --help does not mention $flag" >&2
            fail=$((fail + 1))
            missing="$missing $flag"
            ;;
    esac
done

total=$((pass + fail))
echo "step2_check_flags: $pass/$total Step 2 flags mentioned by '$PRG --help'"
if [ "$fail" -ne 0 ]; then
    echo "FAIL step2_check_flags: missing:$missing" >&2
    printf '%s\n' "--- $PRG --help (stdout) ---" "$out" "--- end ---" >&2
    exit 1
fi
echo "PASS step2_check_flags"
exit 0
