#!/usr/bin/env bash
# wired_type_diff.sh -- prg --type-list vs rg subset check (Step 5, wired).
#
# prg ships a subset type registry, so its --type-list output is NOT
# expected to equal rg's. The contract checked here is subset, in both
# dimensions:
#   1. every type name prg lists exists in rg's --type-list, and
#   2. every glob prg lists for a type is listed by rg for that same type.
# Types/globs rg has that prg lacks are reported as information only.
#
# Usage:
#   scripts/wired_type_diff.sh [PRG_BINARY] [RG_BINARY]
#   PRG=./pirbaba-ripgrep RG=rg scripts/wired_type_diff.sh
#
# Exit status: 0 = subset holds, 1 = subset violated / malformed output,
#              2 = a binary is missing or --type-list itself failed.

set -u

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
    sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'
    exit 0
fi
if [ "$#" -gt 2 ]; then
    printf 'ERROR: too many arguments\n' >&2
    printf 'usage: scripts/wired_type_diff.sh [PRG_BINARY] [RG_BINARY]\n' >&2
    exit 2
fi

PRG="${1:-${PRG:-./pirbaba-ripgrep}}"
RG="${2:-${RG:-rg}}"

fail=0
note() { printf '%s\n' "$*"; }
bad() { printf 'FAIL: %s\n' "$*" >&2; fail=1; }

command -v "$PRG" >/dev/null 2>&1 || [ -x "$PRG" ] || {
    printf 'ERROR: prg binary not found/executable: %s\n' "$PRG" >&2
    exit 2
}
command -v "$RG" >/dev/null 2>&1 || [ -x "$RG" ] || {
    printf 'ERROR: rg binary not found/executable: %s (subset cannot be verified)\n' "$RG" >&2
    exit 2
}

work="$(mktemp -d)" || exit 2
trap 'rm -rf "$work"' EXIT

# Run --type-list with --no-config on both sides so no user config file
# can add/remove types; no type customisation flags are passed.
if ! "$PRG" --no-config --type-list \
        >"$work/prg.raw" 2>"$work/prg.err"; then
    printf 'ERROR: %s --type-list failed:\n' "$PRG" >&2
    cat "$work/prg.err" >&2
    exit 2
fi
if ! "$RG" --no-config --type-list \
        >"$work/rg.raw" 2>"$work/rg.err"; then
    printf 'ERROR: %s --type-list failed:\n' "$RG" >&2
    cat "$work/rg.err" >&2
    exit 2
fi

# Normalise "name: glob1, glob2, ..." lines into sorted unique
# "name<TAB>glob" pairs. Malformed lines are reported on stderr and
# make awk exit nonzero; blank lines are ignored.
normalise() {
    awk '
        /^[[:space:]]*$/ { next }
        {
            line = $0
            sub(/\r$/, "", line)
            colon = index(line, ":")
            if (colon == 0) {
                printf "malformed (no colon): %s\n", line > "/dev/stderr"
                bad = 1
                next
            }
            name = substr(line, 1, colon - 1)
            rest = substr(line, colon + 1)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", name)
            if (name !~ /^[A-Za-z0-9][A-Za-z0-9_-]*$/) {
                printf "malformed type name: %s\n", line > "/dev/stderr"
                bad = 1
                next
            }
            if (name in seen) {
                printf "duplicate type: %s\n", name > "/dev/stderr"
                bad = 1
            }
            seen[name] = 1
            n = split(rest, globs, ",")
            count = 0
            for (i = 1; i <= n; i++) {
                glob = globs[i]
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", glob)
                if (glob == "") continue
                printf "%s\t%s\n", name, glob
                count++
            }
            if (count == 0) {
                printf "type with no globs: %s\n", name > "/dev/stderr"
                bad = 1
            }
        }
        END { exit bad }
    ' "$1" >"$work/.normalise.tmp"
    _awk_status=$?
    LC_ALL=C sort -u "$work/.normalise.tmp"
    # Pipeline exit status would be sort's, masking awk's malformed
    # verdict; return awk's status so callers actually see it.
    return "$_awk_status"
}

if ! normalise "$work/prg.raw" >"$work/prg.pairs" 2>"$work/prg.norm.err"; then
    bad "prg --type-list output is malformed:"
    cat "$work/prg.norm.err" >&2
fi
if ! normalise "$work/rg.raw" >"$work/rg.pairs" 2>"$work/rg.norm.err"; then
    bad "rg --type-list output is malformed:"
    cat "$work/rg.norm.err" >&2
fi

cut -f1 "$work/prg.pairs" | LC_ALL=C sort -u >"$work/prg.types"
cut -f1 "$work/rg.pairs" | LC_ALL=C sort -u >"$work/rg.types"

prg_types="$(wc -l <"$work/prg.types" | tr -d ' ')"
rg_types="$(wc -l <"$work/rg.types" | tr -d ' ')"
prg_pairs="$(wc -l <"$work/prg.pairs" | tr -d ' ')"
rg_pairs="$(wc -l <"$work/rg.pairs" | tr -d ' ')"

note "prg --type-list: $prg_types types, $prg_pairs type/glob pairs"
note "rg  --type-list: $rg_types types, $rg_pairs type/glob pairs"

[ "$prg_types" -gt 0 ] || bad "prg --type-list listed no types"
[ "$rg_types" -gt 0 ] || bad "rg --type-list listed no types"

# 1. Type-name subset: prg types rg does not know.
LC_ALL=C comm -23 "$work/prg.types" "$work/rg.types" >"$work/extra.types"
if [ -s "$work/extra.types" ]; then
    bad "prg lists types rg does not have:"
    sed 's/^/  /' "$work/extra.types" >&2
fi

# 2. Per-type glob subset: (type, glob) pairs rg does not list.
#    This also catches a known glob filed under the wrong type.
LC_ALL=C comm -23 "$work/prg.pairs" "$work/rg.pairs" >"$work/extra.pairs"
if [ -s "$work/extra.pairs" ]; then
    bad "prg lists type/glob pairs rg does not have:"
    sed 's/\t/: /; s/^/  /' "$work/extra.pairs" >&2
fi

# Information only: how much of rg's registry prg does not cover yet.
missing_types="$(LC_ALL=C comm -13 "$work/prg.types" "$work/rg.types" | wc -l | tr -d ' ')"
note "info: $missing_types rg types not in prg (subset registry, not a failure)"

if [ "$fail" -ne 0 ]; then
    note "wired_type_diff: FAIL"
    exit 1
fi
note "wired_type_diff: PASS (prg --type-list is a subset of rg --type-list)"
exit 0
