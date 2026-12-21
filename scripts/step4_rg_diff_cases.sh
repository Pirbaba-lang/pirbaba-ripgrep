#!/usr/bin/env bash
# Step 4 diff cases vs rg: --trim, --engine default, --type-list (subset),
# and --json summary-field presence.
#
# Usage: PRG=./path/to/pirbaba-ripgrep bash scripts/step4_rg_diff_cases.sh
# Optional: RG=rg (default), CORPUS=tests/corpus (default).
# Prints the pass count; exits non-zero if any case fails.

set -u
set -f # type-list globs (*.rs) must not expand against the cwd

PRG="${PRG:-./pirbaba-ripgrep}"
RG="${RG:-rg}"
CORPUS="${CORPUS:-tests/corpus}"

count=0
pass=0
fail=0

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

record() { # record <0=pass|1=fail> <name>
    count=$((count + 1))
    if [ "$1" -eq 0 ]; then
        pass=$((pass + 1))
        printf 'ok %d - %s\n' "$count" "$2"
    else
        fail=$((fail + 1))
        printf 'not ok %d - %s\n' "$count" "$2"
    fi
}

# Exact stdout diff (sorted: traversal order is not part of the contract)
# plus exit-code diff, PRG vs rg on identical arguments.
run_diff() { # run_diff <name> <args...>
    name="$1"
    shift
    "$PRG" "$@" >"$tmp/prg.out" 2>"$tmp/prg.err"
    prc=$?
    "$RG" "$@" >"$tmp/rg.out" 2>"$tmp/rg.err"
    rrc=$?
    # Trailing CR stripped both sides: known accepted presentation
    # difference (rg echoes \r, pirbaba-ripgrep prints LF only),
    # same normalisation as scripts/rg_diff.sh.
    sed 's/\r$//' "$tmp/prg.out" | LC_ALL=C sort >"$tmp/prg.sorted"
    sed 's/\r$//' "$tmp/rg.out" | LC_ALL=C sort >"$tmp/rg.sorted"
    if [ "$prc" -eq "$rrc" ] && cmp -s "$tmp/prg.sorted" "$tmp/rg.sorted"; then
        record 0 "$name"
    else
        record 1 "$name (exit prg=$prc rg=$rrc)"
        diff -u "$tmp/rg.sorted" "$tmp/prg.sorted" | head -n 50 >&2
    fi
}

# --- --trim ---------------------------------------------------------------
run_diff "trim: leading whitespace stripped" --trim '.' "$CORPUS"
run_diff "trim: with line numbers" --trim -n '.' "$CORPUS"

# --- --engine default ------------------------------------------------------
run_diff "engine default: space form" --engine default '.' "$CORPUS"
run_diff "engine default: equals form" --engine=default '.' "$CORPUS"

# --- --type-list: PRG types must be a subset of rg's -----------------------
# Subset, not equality: PRG may define fewer types, and fewer globs per
# type, but every type it names and every glob it lists for that type must
# exist in rg's --type-list. Named extensions beyond rg
# (pirbaba *.prr, rb/proto/gitignore aliases) are allowed explicitly.
check_type_list_subset() {
    "$PRG" --type-list >"$tmp/prg_types.txt" 2>"$tmp/prg_types.err"
    prc=$?
    "$RG" --type-list >"$tmp/rg_types.txt" 2>"$tmp/rg_types.err"
    rrc=$?

    if [ "$prc" -eq 0 ] && [ "$rrc" -eq 0 ] &&
        [ -s "$tmp/prg_types.txt" ] && [ -s "$tmp/rg_types.txt" ]; then
        record 0 "type-list: both non-empty, exit 0"
    else
        record 1 "type-list: both non-empty, exit 0 (exit prg=$prc rg=$rrc)"
    fi

    subset_ok=0
    while IFS= read -r line || [ -n "$line" ]; do
        [ -n "$line" ] || continue
        type_name="${line%%:*}"
        prg_globs="${line#*:}"
        rg_line="$(awk -F': ' -v n="$type_name" '$1 == n { print; exit }' \
            "$tmp/rg_types.txt")"
        case "$type_name" in
            pirbaba|rb|proto|gitignore) continue ;;
        esac
        if [ -z "$rg_line" ]; then
            printf 'type-list: type %s missing from rg\n' "$type_name" >&2
            subset_ok=1
            continue
        fi
        rg_globs=",$(printf '%s' "${rg_line#*:}" | tr -d '[:space:]'),"
        old_ifs="$IFS"
        IFS=','
        # shellcheck disable=SC2086 # splitting on commas is the point
        set -- $prg_globs
        IFS="$old_ifs"
        for glob in "$@"; do
            glob="$(printf '%s' "$glob" | tr -d '[:space:]')"
            [ -n "$glob" ] || continue
            case "$rg_globs" in
            *",$glob,"*) ;;
            *)
                printf 'type-list: glob %s for type %s missing from rg\n' \
                    "$glob" "$type_name" >&2
                subset_ok=1
                ;;
            esac
        done
    done <"$tmp/prg_types.txt"
    record "$subset_ok" "type-list: PRG types/globs subset of rg"
}
check_type_list_subset

# --- --json: summary message and its fields must be present ----------------
# Values (timings, byte counts) legitimately differ, so this checks field
# presence in both outputs rather than diffing the summary line.
check_json_summary() {
    "$PRG" --json '.' "$CORPUS" >"$tmp/prg.json" 2>"$tmp/prg_json.err"
    "$RG" --json '.' "$CORPUS" >"$tmp/rg.json" 2>"$tmp/rg_json.err"

    summary_re='"type"[[:space:]]*:[[:space:]]*"summary"'
    prg_summary="$(grep -E "$summary_re" "$tmp/prg.json" | tail -n 1)"
    rg_summary="$(grep -E "$summary_re" "$tmp/rg.json" | tail -n 1)"

    if [ -n "$prg_summary" ] && [ -n "$rg_summary" ]; then
        record 0 "json: summary message present"
    else
        record 1 "json: summary message present"
    fi

    for field in elapsed_total stats elapsed searches searches_with_match \
        bytes_searched bytes_printed matched_lines matches; do
        field_re="\"$field\"[[:space:]]*:"
        if printf '%s' "$prg_summary" | grep -Eq "$field_re" &&
            printf '%s' "$rg_summary" | grep -Eq "$field_re"; then
            record 0 "json summary field: $field"
        else
            record 1 "json summary field: $field"
        fi
    done
}
check_json_summary

printf 'step4_rg_diff_cases: %d/%d passed (%d failed)\n' \
    "$pass" "$count" "$fail"
[ "$fail" -eq 0 ]
