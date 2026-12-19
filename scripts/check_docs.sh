#!/bin/sh
# check_docs.sh -- pirbaba-ripgrep Step 1
# Verify that the required documentation files exist and are non-empty,
# and print the list of documentation files found.
#
# Usage: sh scripts/check_docs.sh [repo-root]
#   repo-root defaults to the parent directory of this script, so the
#   script works from any current working directory (locally and in CI).
#
# Exit status: 0 = every required doc present and non-empty
#              1 = at least one required doc missing or empty
#              2 = bad usage / repo root not a directory
#
# POSIX sh only: no bashisms, no external tools beyond printf/test.

set -u

# --- Required docs (paths relative to the repo root) -----------------------
# Keep this list in sync with the docs the project promises to ship.
# Add a line here when a new required document is introduced.
REQUIRED_DOCS="
README.md
docs/CHARTER.md
docs/PARITY.md
"

# --- Resolve repo root ------------------------------------------------------
if [ "$#" -gt 1 ]; then
    printf 'usage: %s [repo-root]\n' "$0" >&2
    exit 2
fi

if [ "$#" -eq 1 ]; then
    ROOT=$1
else
    # Directory containing this script, then its parent.
    SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd) || exit 2
    ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd) || exit 2
fi

if [ ! -d "$ROOT" ]; then
    printf 'check_docs: repo root is not a directory: %s\n' "$ROOT" >&2
    exit 2
fi

printf 'check_docs: repo root: %s\n' "$ROOT"
printf '\nRequired docs:\n'

checked=0
failed=0

# Word-splitting of $REQUIRED_DOCS is intended: one path per line,
# paths must not contain spaces.
for doc in $REQUIRED_DOCS; do
    checked=$((checked + 1))
    path="$ROOT/$doc"
    if [ ! -f "$path" ]; then
        printf '  MISSING  %s\n' "$doc"
        failed=$((failed + 1))
    elif [ ! -s "$path" ]; then
        printf '  EMPTY    %s\n' "$doc"
        failed=$((failed + 1))
    else
        printf '  OK       %s\n' "$doc"
    fi
done

# --- Print every documentation file found (informational) -------------------
printf '\nDocumentation files found:\n'
found=0
for candidate in "$ROOT"/README.md "$ROOT"/README.* "$ROOT"/docs/*.md; do
    # Skip unmatched globs (POSIX sh leaves the pattern literal).
    [ -f "$candidate" ] || continue
    # README.md matches both README.md and README.* -- print it once.
    case $candidate in
        "$ROOT"/README.md)
            [ "$found" -gt 0 ] && continue
            ;;
    esac
    # Print path relative to the repo root when possible.
    case $candidate in
        "$ROOT"/*) printf '  %s\n' "${candidate#"$ROOT"/}" ;;
        *)         printf '  %s\n' "$candidate" ;;
    esac
    found=$((found + 1))
done
if [ "$found" -eq 0 ]; then
    printf '  (none)\n'
fi

# --- Verdict ----------------------------------------------------------------
printf '\ncheck_docs: %d required doc(s) checked, %d failed, %d doc file(s) found\n' \
    "$checked" "$failed" "$found"

if [ "$failed" -ne 0 ]; then
    printf 'check_docs: FAIL\n' >&2
    exit 1
fi

printf 'check_docs: PASS\n'
exit 0
