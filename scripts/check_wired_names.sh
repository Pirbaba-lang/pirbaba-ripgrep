#!/bin/sh
# check_wired_names.sh -- pirbaba-ripgrep naming audit
#
# Rule: NEW files get descriptive, professional names -- never
# step-numbered ones. A wired module is named for what it does
# (src/stream_search.prr, scripts/wired_cases.sh), not for the wave
# that produced it (src/st5_stream.prr, scripts/step5_cases.sh).
#
# Legacy st2_*/st3_*/st4_* modules and step2_*/step3_*/step4_* scripts
# are grandfathered: they are already tracked, so they are not "new"
# and this audit does not flag them. Renaming them is a separate job.
# What this gate stops is any NEW step-numbered name entering the tree,
# whatever the number -- st5, step5, step-5, step_5, foo_st5, a
# step5/ directory, and likewise seat93-style agent-numbered names.
#
# What counts as new:
#   * files added or renamed-to in the working tree vs HEAD
#     (staged, unstaged, and untracked), plus
#   * with --base REF, files added or renamed-to in REF...HEAD
#     (use this in CI, where the working tree is clean after commit),
#     plus
#   * any paths given explicitly on the command line (treated as new
#     and audited as names; they need not exist, so this also works
#     pre-creation -- do not pass the whole tree, legacy names in it
#     would rightly fail).
#
# Usage:
#   sh scripts/check_wired_names.sh [--base REF] [--] [path ...]
#   WIRED_NAMES_BASE=REF sh scripts/check_wired_names.sh
#
# Exit status: 0 = no new step-numbered names
#              1 = at least one new step-numbered name found
#              2 = bad usage / not a git work tree / unknown base ref
#
# POSIX sh only.

set -u

BASE=${WIRED_NAMES_BASE:-}
EXPLICIT=""

while [ "$#" -gt 0 ]; do
    case $1 in
        --base)
            if [ "$#" -lt 2 ]; then
                printf 'check_wired_names: --base needs a ref\n' >&2
                exit 2
            fi
            BASE=$2
            shift 2
            ;;
        --base=*)
            BASE=${1#--base=}
            shift
            ;;
        -h|--help)
            printf 'usage: %s [--base REF] [--] [path ...]\n' "$0"
            printf 'Audit new files for step-numbered names (st5/step5/...).\n'
            exit 0
            ;;
        --)
            shift
            break
            ;;
        -*)
            printf 'check_wired_names: unknown option: %s\n' "$1" >&2
            printf 'usage: %s [--base REF] [--] [path ...]\n' "$0" >&2
            exit 2
            ;;
        *)
            break
            ;;
    esac
done

# Remaining arguments are explicit paths, one per line.
for path in "$@"; do
    EXPLICIT="$EXPLICIT$path
"
done

# --- Collect the candidate list ---------------------------------------------
LIST=$(mktemp "${TMPDIR:-/tmp}/check_wired_names.XXXXXX") || exit 2
trap 'rm -f "$LIST" "$LIST.sorted"' EXIT INT TERM
: > "$LIST"

if [ -n "$EXPLICIT" ]; then
    printf '%s' "$EXPLICIT" >> "$LIST"
fi

# Git collection is needed unless the caller gave explicit paths only.
if [ -z "$EXPLICIT" ] || [ -n "$BASE" ]; then
    SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd) || exit 2
    ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd) || exit 2

    if ! git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        printf 'check_wired_names: not a git work tree: %s\n' "$ROOT" >&2
        exit 2
    fi

    if git -C "$ROOT" rev-parse --verify --quiet 'HEAD^{commit}' >/dev/null; then
        # Added or renamed-to vs HEAD (staged + unstaged), plus untracked.
        git -C "$ROOT" diff --name-only --diff-filter=AR --find-renames HEAD -- >> "$LIST"
        git -C "$ROOT" ls-files --others --exclude-standard >> "$LIST"
    else
        # No commit yet: every tracked or untracked file is new.
        git -C "$ROOT" ls-files --cached --others --exclude-standard >> "$LIST"
    fi

    if [ -n "$BASE" ]; then
        if ! git -C "$ROOT" rev-parse --verify --quiet "$BASE^{commit}" >/dev/null; then
            printf 'check_wired_names: unknown base ref: %s\n' "$BASE" >&2
            exit 2
        fi
        git -C "$ROOT" diff --name-only --diff-filter=AR --find-renames \
            "$BASE...HEAD" -- >> "$LIST"
    fi
fi

sort -u "$LIST" > "$LIST.sorted"

# --- Audit -------------------------------------------------------------------
# A step-numbered token starts a path component or follows a delimiter
# (so test5/list5/first5 are fine), is st/step/seat with an optional
# - or _ and a number (st5, step-5, step_5, seat93), or is step with a
# spelled-out number (step_five). Case-insensitive: paths are lowered
# before matching. Directory components count, not just the basename.
PATTERN='(^|[/_.-])((st|step|seat)[-_]?[0-9]+|step[-_](one|two|three|four|five|six|seven|eight|nine|ten)([/_.-]|$))'

checked=0
failed=0
skipped=0

while IFS= read -r path || [ -n "$path" ]; do
    [ -n "$path" ] || continue

    # Build/cache artefacts are not authored files; never audit them.
    case $path in
        .git/*|.pirbaba-cache/*|*/.pirbaba-cache/*|target/*|*/target/*|\
        __pycache__/*|*/__pycache__/*)
            skipped=$((skipped + 1))
            continue
            ;;
    esac

    checked=$((checked + 1))
    lowered=$(printf '%s' "$path" | tr '[:upper:]' '[:lower:]')
    if printf '%s\n' "$lowered" | grep -Eq "$PATTERN"; then
        printf 'FAIL step-numbered new file: %s\n' "$path" >&2
        failed=$((failed + 1))
    fi
done < "$LIST.sorted"

printf 'check_wired_names: %d new file(s) checked, %d step-numbered, %d artefact(s) skipped\n' \
    "$checked" "$failed" "$skipped"

if [ "$failed" -ne 0 ]; then
    printf 'check_wired_names: FAIL -- rename to a descriptive name (what it does, not which step made it)\n' >&2
    exit 1
fi

printf 'check_wired_names: PASS\n'
exit 0
