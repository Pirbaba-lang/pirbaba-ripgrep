#!/usr/bin/env bash
# step4_flag_audit.sh -- compare long flags in `rg --help` vs `prg --help`.
#
# Report-only: prints implemented/missing counts and lists, always exits 0
# (missing flags are a finding, not a script failure).
#
# Usage:
#   step4_flag_audit.sh [RG_BIN] [PRG_BIN]
#   RG_BIN=rg PRG_BIN=./prg step4_flag_audit.sh
#
# Defaults: rg/prg from PATH; prg also falls back to ./prg and
# <repo>/prg / <repo>/target/release/prg relative to this script.

set -u

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd)
repo_dir=$(dirname -- "$script_dir")

rg_bin=${1:-${RG_BIN:-rg}}
prg_bin=${2:-${PRG_BIN:-prg}}

# Resolve prg fallback locations when it is not on PATH.
if [ "$prg_bin" = "prg" ] && ! command -v prg >/dev/null 2>&1; then
    for candidate in ./prg "$repo_dir/prg" "$repo_dir/target/release/prg"; do
        if [ -x "$candidate" ]; then
            prg_bin=$candidate
            break
        fi
    done
fi

tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/step4_flag_audit.XXXXXX") || exit 0
trap 'rm -rf "$tmp_dir"' EXIT

# extract_flags BINARY OUTFILE
# Writes the sorted, unique long flags (--foo-bar) found in `BINARY --help`.
# Returns non-zero if the binary cannot be run at all.
extract_flags() {
    bin=$1
    out=$2
    help_file="$tmp_dir/help.txt"

    if ! "$bin" --help >"$help_file" 2>&1; then
        # Some tools print help but exit non-zero; only treat it as a
        # failure when nothing was printed.
        if [ ! -s "$help_file" ]; then
            : >"$out"
            return 1
        fi
    fi

    # Long-flag tokens; stops before any "=value" or "<ARG>" suffix.
    # --help is added explicitly: a binary that answered --help implements
    # it even if its help text does not list it.
    {
        grep -Eo -- '--[a-z][a-z0-9-]*[a-z0-9]' "$help_file" || true
        printf '%s\n' '--help'
    } | sort -u >"$out"
    return 0
}

rg_flags="$tmp_dir/rg_flags.txt"
prg_flags="$tmp_dir/prg_flags.txt"
implemented="$tmp_dir/implemented.txt"
missing="$tmp_dir/missing.txt"

rg_ok=1
prg_ok=1
extract_flags "$rg_bin" "$rg_flags" || rg_ok=0
extract_flags "$prg_bin" "$prg_flags" || prg_ok=0

if [ "$rg_ok" -eq 0 ] || [ "$prg_ok" -eq 0 ]; then
    echo "Flag audit: rg --help vs prg --help"
    [ "$rg_ok" -eq 0 ] && echo "ERROR: could not run '$rg_bin --help' (set RG_BIN or pass it as argument 1)"
    [ "$prg_ok" -eq 0 ] && echo "ERROR: could not run '$prg_bin --help' (set PRG_BIN or pass it as argument 2)"
    echo "Implemented: unknown"
    echo "Missing: unknown"
    exit 0
fi

# comm needs sorted input; both flag files already are.
comm -12 "$rg_flags" "$prg_flags" >"$implemented"
comm -23 "$rg_flags" "$prg_flags" >"$missing"

count_lines() {
    # Trim whitespace from wc output for clean numbers.
    wc -l <"$1" | tr -d '[:space:]'
}

rg_count=$(count_lines "$rg_flags")
prg_count=$(count_lines "$prg_flags")
implemented_count=$(count_lines "$implemented")
missing_count=$(count_lines "$missing")

print_list() {
    title=$1
    file=$2
    echo "$title"
    if [ -s "$file" ]; then
        sed 's/^/  /' "$file"
    else
        echo "  (none)"
    fi
}

echo "Flag audit: $rg_bin --help vs $prg_bin --help"
echo "rg long flags:  $rg_count"
echo "prg long flags: $prg_count"
echo "Implemented: $implemented_count"
echo "Missing:     $missing_count"
echo
print_list "Implemented flags ($implemented_count):" "$implemented"
echo
print_list "Missing flags ($missing_count):" "$missing"

exit 0
