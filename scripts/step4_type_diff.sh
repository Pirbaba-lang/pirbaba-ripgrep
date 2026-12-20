#!/bin/sh
# step4_type_diff.sh -- report-only diff of file-type definitions:
# pirbaba-ripgrep vs reference rg.
#
# Runs "$PRG --type-list" and "$RG --type-list", sorts each side's
# stdout (LC_ALL=C, blank lines dropped, trailing CR stripped), and
# reports:
#   - type counts for each side (unique names before the first ':')
#   - common types (present on both sides)
#   - missing types (in rg, absent from pirbaba-ripgrep)
#   - extra types (in pirbaba-ripgrep, absent from rg)
#   - common types whose definition line(s) differ between sides
#   - the full unified diff of the two sorted --type-list outputs
#
# Env:
#   PRG  path to the pirbaba-ripgrep binary
#        (default: ./pirbaba-ripgrep in the repo root, i.e. the
#        parent of scripts/; a relative path with a slash is
#        resolved against the caller's working directory, a bare
#        name is left for PATH lookup)
#   RG   reference ripgrep binary (default: rg, from PATH)
#
# This script ALWAYS exits 0. It is a measuring instrument, not a
# gate: Step 4 type coverage is expected to be incomplete while it
# is being built, and a red CI job would say less than the report
# itself. The verdict line is therefore honest instead of binary:
#   MATCH      both sides ran cleanly and the sorted outputs are
#              byte-identical
#   DIFFER     both sides ran, but the outputs differ (see counts,
#              lists and diff)
#   INCOMPLETE a binary is missing/not executable or --type-list
#              exited nonzero; counts from a failed run describe
#              whatever partial stdout it produced, and common /
#              missing counts are reported as n/a when a side
#              could not be run at all -- never as a fake zero.

set -u

# Repo root = parent of the directory holding this script, so the
# default binary path is the same no matter where the caller runs
# this from.
script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
if [ -n "$script_dir" ]; then
    repo_root=$(dirname -- "$script_dir")
else
    repo_root=$(pwd)
fi

if [ -z "${PRG:-}" ]; then
    PRG="$repo_root/pirbaba-ripgrep"
else
    case "$PRG" in
        /*) ;;                       # absolute: keep as is
        */*) PRG="$(pwd)/$PRG" ;;    # relative path: anchor at caller cwd
        *) ;;                        # bare name: PATH lookup
    esac
fi
RG=${RG:-rg}
case "$RG" in
    /*) ;;
    */*) RG="$(pwd)/$RG" ;;
    *) ;;
esac

# have_binary <path-or-name>: 0 if it can be executed.
have_binary() {
    case "$1" in
        */*) [ -x "$1" ] ;;
        *) command -v "$1" >/dev/null 2>&1 ;;
    esac
}

echo "step4_type_diff: candidate: $PRG"
echo "step4_type_diff: reference: $RG"
echo "step4_type_diff: report-only; this script always exits 0"

tmp=$(mktemp -d 2>/dev/null)
if [ -z "$tmp" ] || [ ! -d "$tmp" ]; then
    echo "step4_type_diff: INCOMPLETE: mktemp failed, cannot capture --type-list output"
    exit 0
fi
trap 'rm -rf "$tmp"' EXIT INT TERM

have_prg=0
have_rg=0
have_binary "$PRG" && have_prg=1
have_binary "$RG" && have_rg=1

prg_code="n/a (not run)"
rg_code="n/a (not run)"
: >"$tmp/prg.raw"
: >"$tmp/rg.raw"
: >"$tmp/prg.err"
: >"$tmp/rg.err"

if [ "$have_prg" -eq 1 ]; then
    "$PRG" --type-list >"$tmp/prg.raw" 2>"$tmp/prg.err" </dev/null
    prg_code=$?
else
    echo "step4_type_diff: PRG binary not executable/found: $PRG"
fi
if [ "$have_rg" -eq 1 ]; then
    "$RG" --type-list >"$tmp/rg.raw" 2>"$tmp/rg.err" </dev/null
    rg_code=$?
else
    echo "step4_type_diff: RG binary not executable/found: $RG"
fi
echo "step4_type_diff: exit codes: prg=$prg_code rg=$rg_code"

# normalize <raw-file> <sorted-file> <names-file>
# Sorted file: CR stripped, blank lines dropped, byte-sorted
# (duplicates kept, so a duplicated definition still shows in the
# diff). Names file: the unique type names, i.e. the text before
# the first ':' of each line (whole line if it has no colon),
# trailing whitespace trimmed, byte-sorted.
normalize() {
    cr=$(printf '\r')
    sed "s/$cr\$//" "$1" | grep -v '^[[:space:]]*$' | LC_ALL=C sort >"$2"
    awk '{
            idx = index($0, ":")
            name = (idx > 0) ? substr($0, 1, idx - 1) : $0
            sub(/[ \t]+$/, "", name)
            if (name != "") print name
        }' "$2" | LC_ALL=C sort -u >"$3"
}
normalize "$tmp/prg.raw" "$tmp/prg.sorted" "$tmp/prg.names"
normalize "$tmp/rg.raw" "$tmp/rg.sorted" "$tmp/rg.names"

# count_lines <file>: number of lines, 0 for an empty file.
count_lines() {
    awk 'END { print NR + 0 }' "$1"
}

# show_list <label> <file>: label with count, then indented names
# or "(none)".
show_list() {
    echo "step4_type_diff: $1: $(count_lines "$2")"
    if [ -s "$2" ]; then
        sed 's/^/    /' "$2"
    else
        echo "    (none)"
    fi
}

# show_stderr <label> <file>: only when the side wrote anything.
show_stderr() {
    if [ -s "$2" ]; then
        echo "--- $1 stderr ---"
        sed 's/^/    /' "$2"
        echo "--- end $1 stderr ---"
    fi
}

if [ "$have_prg" -eq 1 ]; then
    echo "step4_type_diff: prg types: $(count_lines "$tmp/prg.names")"
else
    echo "step4_type_diff: prg types: n/a (binary not run)"
fi
if [ "$have_rg" -eq 1 ]; then
    echo "step4_type_diff: rg types: $(count_lines "$tmp/rg.names")"
else
    echo "step4_type_diff: rg types: n/a (binary not run)"
fi

if [ "$have_prg" -eq 0 ] || [ "$have_rg" -eq 0 ]; then
    echo "step4_type_diff: common types: n/a (a side could not be run)"
    echo "step4_type_diff: missing types (in rg, not in prg): n/a"
    echo "step4_type_diff: extra types (in prg, not in rg): n/a"
    show_stderr "prg --type-list" "$tmp/prg.err"
    show_stderr "rg --type-list" "$tmp/rg.err"
    echo "step4_type_diff: INCOMPLETE (see above; exiting 0 by design)"
    exit 0
fi

LC_ALL=C comm -12 "$tmp/prg.names" "$tmp/rg.names" >"$tmp/common.names"
LC_ALL=C comm -13 "$tmp/prg.names" "$tmp/rg.names" >"$tmp/missing.names"
LC_ALL=C comm -23 "$tmp/prg.names" "$tmp/rg.names" >"$tmp/extra.names"

# Common types whose full definition line(s) differ. Definitions
# are compared verbatim (after the CR/blank normalisation above),
# so a glob added, dropped or reordered counts as differing.
awk '
    FNR == NR {
        idx = index($0, ":")
        name = (idx > 0) ? substr($0, 1, idx - 1) : $0
        sub(/[ \t]+$/, "", name)
        prg[name] = prg[name] $0 "\n"
        next
    }
    {
        idx = index($0, ":")
        name = (idx > 0) ? substr($0, 1, idx - 1) : $0
        sub(/[ \t]+$/, "", name)
        rg[name] = rg[name] $0 "\n"
    }
    END {
        for (name in prg)
            if ((name in rg) && prg[name] != rg[name])
                print name
    }
' "$tmp/prg.sorted" "$tmp/rg.sorted" | LC_ALL=C sort >"$tmp/differing.names"

common_count=$(count_lines "$tmp/common.names")
differing_count=$(count_lines "$tmp/differing.names")
same_count=$((common_count - differing_count))

echo "step4_type_diff: common types: $common_count"
echo "step4_type_diff: common types with identical definition: $same_count"
show_list "missing types (in rg, not in prg)" "$tmp/missing.names"
show_list "extra types (in prg, not in rg)" "$tmp/extra.names"
show_list "common types with differing definition" "$tmp/differing.names"

if cmp -s "$tmp/prg.sorted" "$tmp/rg.sorted"; then
    echo "step4_type_diff: sorted --type-list outputs are identical"
else
    echo "--- diff: rg --type-list (want) vs prg --type-list (got), sorted ---"
    diff -u --label "rg --type-list (sorted)" \
            --label "prg --type-list (sorted)" \
            "$tmp/rg.sorted" "$tmp/prg.sorted" | sed 's/^/    /'
    echo "--- end diff ---"
fi

show_stderr "prg --type-list" "$tmp/prg.err"
show_stderr "rg --type-list" "$tmp/rg.err"

if [ "$prg_code" != "0" ] || [ "$rg_code" != "0" ]; then
    echo "step4_type_diff: INCOMPLETE (--type-list exited nonzero; counts above describe the stdout that was produced; exiting 0 by design)"
elif cmp -s "$tmp/prg.sorted" "$tmp/rg.sorted"; then
    if [ ! -s "$tmp/prg.sorted" ]; then
        echo "step4_type_diff: MATCH (both --type-list outputs are empty; exiting 0 by design)"
    else
        echo "step4_type_diff: MATCH (exiting 0 by design)"
    fi
else
    echo "step4_type_diff: DIFFER (see counts/lists/diff above; exiting 0 by design)"
fi
exit 0
