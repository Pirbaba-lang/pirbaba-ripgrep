#!/bin/sh
# bisect_asm.sh -- function-level bisect for Pirbaba modules.
# Shell port of the former Python script (no Python in Pirbaba
# repos). For each function in each given file, builds a check
# file containing just that function (plus `ferot 0;` stubs for
# the sibling functions its body calls, and a trivial mul) and
# prints "<file> <function> PASS|FAIL [<first error lines>]",
# where error lines contain "EN:" or "error at" (at most two,
# list-formatted like the original). Run from the repo root.
# Exit 0 either way: this is a diagnostic, not a gate.
#
# Assumption (true of src/*.prr today): function headers are
# single-line, `(onirapod )?kaj name(params) -> ret {`, and a
# function body runs until the next such header at column 0.
# The Python original also accepted multi-line headers.
#
# Usage: sh scripts/bisect_asm.sh <pirbaba-binary> <file.prr>...

set -u

if [ "$#" -lt 2 ]; then
    echo "usage: bisect_asm.sh <pirbaba-binary> <file.prr>..." >&2
    exit 1
fi
compiler=$1
shift

tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/zz_bisect_XXXXXX") || exit 1
trap 'rm -rf "$tmpdir"; rm -f src/zz_check.prr' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

for fname in "$@"; do
    rm -rf "$tmpdir/fns"
    mkdir -p "$tmpdir/fns"
    # Split into one body file per function plus a meta file:
    # <index> <name> <params-with-spaces-as-\037> <return type>.
    # Params/return are single-line and contain no tab; params
    # are space-encoded so the meta stays one line per function.
    awk -v dir="$tmpdir/fns" '
        function flush(    f) {
            if (name != "") {
                f = dir "/" idx ".body"
                printf "%s", body > f
                close(f)
                gsub(/ /, "\037", params)
                if (params == "") params = "-"; if (params == "") params = "-"
                print idx, name, params, ret >> (dir "/meta")
                close(dir "/meta")
            }
            name = ""; body = ""
        }
        /^(onirapod[ \t]+)?kaj[ \t]+[a-z_0-9]+[ \t]*\([^)]*\)[ \t]*->[^{]*\{/ {
            flush()
            line = $0
            sub(/^(onirapod[ \t]+)?kaj[ \t]+/, "", line)
            name = line; sub(/[^a-z_0-9].*/, "", name)
            params = line
            sub(/^[a-z_0-9]+[ \t]*\(/, "", params)
            sub(/\).*/, "", params)
            ret = line
            sub(/^.*->[ \t]*/, "", ret)
            sub(/[ \t]*\{.*/, "", ret)
            idx++
            body = $0 "\n"
            next
        }
        /^(onirapod[ \t]+)?kaj[ \t]+/ { flush(); next }
        { if (name != "") body = body $0 "\n" }
        END { flush() }
    ' "$fname"
    [ -f "$tmpdir/fns/meta" ] || continue
    while read -r idx name params_enc ret; do
        params=$(printf '%s' "$params_enc" | tr '\037' ' ')
        [ "$params" = "-" ] && params=""
        # Stubs for sibling functions this body calls.
        stubs=""
        while read -r oidx oname oparams_enc oret; do
            [ "$oname" = "$name" ] && continue
            if grep -qE "(^|[^a-z_0-9])${oname}[[:space:]]*\(" \
                    "$tmpdir/fns/$idx.body"; then
                oparams=$(printf '%s' "$oparams_enc" | tr '\037' ' ')
                [ "$oparams" = "-" ] && oparams=""
                stubs="${stubs}onirapod kaj $oname($oparams) -> $oret { ferot 0; }
"
            fi
        done <"$tmpdir/fns/meta"
        {
            printf 'byabohar alloc;\nbyabohar io;\nbyabohar string;\n'
            printf '%s' "$stubs"
            cat "$tmpdir/fns/$idx.body"
            printf 'kaj mul() -> songkhya { ferot 42; }\n'
        } >src/zz_check.prr
        output=$("$compiler" build src/zz_check.prr /tmp/zz_bin 2>&1 </dev/null)
        rc=$?
        if [ "$rc" -eq 0 ]; then status=PASS; else status=FAIL; fi
        errs=$(printf '%s\n' "$output" \
            | grep -E 'EN:|error at' | head -n 2 \
            | sed "s/'/\\\\'/g; s/.*/'&'/" | paste -sd, - \
            | sed 's/,/, /g')
        echo "$fname $name $status [$errs]"
    done <"$tmpdir/fns/meta"
    rm -f src/zz_check.prr
done
