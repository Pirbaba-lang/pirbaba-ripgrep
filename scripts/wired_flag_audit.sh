#!/usr/bin/env bash
# wired_flag_audit.sh -- Step 5 (wired) flag-surface audit.
#
# Compares the flags advertised by `prg --help` against `rg --help`
# and lists the ones prg is missing, split into long and short
# flags. Flags prg advertises that rg does not (e.g. --selftest)
# are listed separately as "extra"; they are not a failure.
#
# Extraction is over the whole help text, not just definition
# lines, because the two helps have different shapes: rg uses
# indented definition lines ("    -e PATTERN, --regexp=PATTERN")
# while prg uses compact grouped lines ("  -A/-B/-C NUM context
# -m/--max-count NUM"). Consequences, both deliberate:
#   * A flag mentioned only in rg's prose counts as part of the
#     rg surface. That includes the negation counterparts and
#     aliases rg documents in body text (--no-pre, --print0,
#     --maxdepth, ...), which rg really does accept.
#   * A flag prg implements but does not mention in --help counts
#     as missing. This audits the advertised surface; wiring a
#     flag without documenting it in --help does not pass.
# Short flags must stand alone as a token ("-e ", "-e,", "-e/",
# "/-B/"), so pattern examples like "-foo" and words like "UTF-8"
# do not produce phantom flags. "-." (--hidden) and "-0" (--null)
# are real rg short flags and are included. "--help" itself is
# added explicitly: a binary that answered --help implements it
# even if its help text never lists it. "-h" is not assumed.
#
# Usage:
#   scripts/wired_flag_audit.sh [--strict] [PRG] [RG]
#   PRG=./pirbaba-ripgrep RG=rg scripts/wired_flag_audit.sh
#
# PRG defaults to ./pirbaba-ripgrep, then <repo>/pirbaba-ripgrep,
# ./prg, <repo>/prg, then prg on PATH. RG defaults to rg on PATH.
# PRG_BIN/RG_BIN are accepted as aliases (step4_flag_audit.sh
# naming). Positional arguments override the environment.
#
# Exit status: 0 when the audit ran and (without --strict) even
# if flags are missing -- missing flags are a finding, not a
# script failure, same as step4_flag_audit.sh. With --strict,
# exit 1 if any rg flag is missing from prg --help, for use as
# a CI gate once the surface is complete. Exit 2 on usage error
# or when a binary cannot be run / prints no help.

set -u
export LC_ALL=C

usage() {
    echo "usage: scripts/wired_flag_audit.sh [--strict] [PRG] [RG]"
    echo "       PRG=./pirbaba-ripgrep RG=rg scripts/wired_flag_audit.sh [--strict]"
}

strict=0
positional=()
positional_count=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        --strict)
            strict=1
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        --)
            shift
            while [ "$#" -gt 0 ]; do
                positional+=("$1")
                positional_count=$((positional_count + 1))
                shift
            done
            break
            ;;
        -*)
            echo "wired_flag_audit: unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
        *)
            positional+=("$1")
            positional_count=$((positional_count + 1))
            ;;
    esac
    shift
done
# Counted by hand: ${#positional[@]} on an empty array trips set -u
# on bash < 4.4 (e.g. macOS system bash 3.2).
if [ "$positional_count" -gt 2 ]; then
    echo "wired_flag_audit: too many arguments" >&2
    usage >&2
    exit 2
fi

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd)
repo_dir=$(dirname -- "$script_dir")

prg_bin=${positional[0]:-${PRG:-${PRG_BIN:-}}}
rg_bin=${positional[1]:-${RG:-${RG_BIN:-rg}}}

if [ -z "$prg_bin" ]; then
    for candidate in ./pirbaba-ripgrep "$repo_dir/pirbaba-ripgrep" \
                     ./prg "$repo_dir/prg"; do
        if [ -x "$candidate" ]; then
            prg_bin=$candidate
            break
        fi
    done
    if [ -z "$prg_bin" ] && command -v prg >/dev/null 2>&1; then
        prg_bin=prg
    fi
    # Keep a concrete name for the error message below.
    [ -n "$prg_bin" ] || prg_bin=./pirbaba-ripgrep
fi

# runnable BIN -- true if BIN is an executable path or on PATH.
runnable() {
    case "$1" in
        */*) [ -x "$1" ] ;;
        *)   command -v "$1" >/dev/null 2>&1 ;;
    esac
}

if ! runnable "$prg_bin"; then
    echo "wired_flag_audit: prg binary not found or not executable: $prg_bin" >&2
    echo "wired_flag_audit: build it first (pirbaba build src/main.prr pirbaba-ripgrep)" >&2
    echo "wired_flag_audit: or pass it as argument 1 / set PRG" >&2
    exit 2
fi
if ! runnable "$rg_bin"; then
    echo "wired_flag_audit: rg binary not found or not executable: $rg_bin" >&2
    echo "wired_flag_audit: install ripgrep or pass it as argument 2 / set RG" >&2
    exit 2
fi

tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/wired_flag_audit.XXXXXX") || exit 2
trap 'rm -rf "$tmp_dir"' EXIT

# extract_flags LABEL BIN OUTFILE
# Writes the sorted, unique flags (long and short) found in
# `BIN --help` to OUTFILE. Returns non-zero if BIN prints no
# help at all; a non-zero exit with help text is warned about
# but still audited, since the text is what is being compared.
extract_flags() {
    label=$1
    bin=$2
    out=$3
    help_file="$tmp_dir/$label.help"
    err_file="$tmp_dir/$label.err"

    "$bin" --help >"$help_file" 2>"$err_file" </dev/null
    status=$?

    if [ ! -s "$help_file" ]; then
        echo "wired_flag_audit: '$bin --help' printed nothing on stdout (exit $status)" >&2
        if [ -s "$err_file" ]; then
            head -n 5 "$err_file" >&2
        fi
        return 1
    fi
    if [ "$status" -ne 0 ]; then
        echo "wired_flag_audit: warning: '$bin --help' exited $status; auditing its output anyway" >&2
    fi

    {
        # Long flags: --foo-bar, stopping before "=value"/"<ARG>".
        # Trailing dashes are trimmed and one-letter forms dropped
        # ("--x" is prose, not a long flag).
        grep -Eo -- '--[a-z][a-z0-9-]*' "$help_file" \
            | sed 's/-*$//' \
            | awk 'length($0) >= 4'
        # Short flags as standalone tokens. Separators that can
        # join or follow a flag ("/,;:()[]='\"`") become spaces,
        # then the text is split one token per line and only
        # exact "-X" tokens count. Splitting instead of a
        # boundary-matching grep matters: grep -o consumes the
        # boundary character, so "-A/-B/-C" would lose -B.
        tr "/,;:()[]='\"\`" '            ' <"$help_file" \
            | tr ' \t' '\n\n' \
            | grep -E '^-[A-Za-z0-9.]$'
        printf '%s\n' '--help'
    } | sort -u >"$out"
    return 0
}

rg_flags="$tmp_dir/rg_flags.txt"
prg_flags="$tmp_dir/prg_flags.txt"
implemented="$tmp_dir/implemented.txt"
missing="$tmp_dir/missing.txt"
missing_long="$tmp_dir/missing_long.txt"
missing_short="$tmp_dir/missing_short.txt"
extra="$tmp_dir/extra.txt"

extract_flags rg "$rg_bin" "$rg_flags" || exit 2
extract_flags prg "$prg_bin" "$prg_flags" || exit 2

# comm needs sorted input; both flag files already are (LC_ALL=C).
comm -12 "$rg_flags" "$prg_flags" >"$implemented"
comm -23 "$rg_flags" "$prg_flags" >"$missing"
comm -13 "$rg_flags" "$prg_flags" >"$extra"
grep '^--' "$missing" >"$missing_long" || true
grep -v '^--' "$missing" >"$missing_short" || true

count_lines() {
    wc -l <"$1" | tr -d '[:space:]'
}

count_long() {
    awk '/^--/ { n++ } END { print n + 0 }' "$1"
}

rg_count=$(count_lines "$rg_flags")
prg_count=$(count_lines "$prg_flags")
implemented_count=$(count_lines "$implemented")
missing_count=$(count_lines "$missing")
missing_long_count=$(count_lines "$missing_long")
missing_short_count=$(count_lines "$missing_short")
extra_count=$(count_lines "$extra")
rg_long=$(count_long "$rg_flags")
prg_long=$(count_long "$prg_flags")

if [ "$rg_count" -gt 0 ]; then
    coverage=$(awk -v i="$implemented_count" -v r="$rg_count" \
        'BEGIN { printf "%.1f", (r > 0) ? (i * 100 / r) : 0 }')
else
    coverage="0.0"
fi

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

echo "wired_flag_audit: prg=$prg_bin rg=$rg_bin"
echo "rg flags:  $rg_count ($rg_long long, $((rg_count - rg_long)) short)"
echo "prg flags: $prg_count ($prg_long long, $((prg_count - prg_long)) short)"
echo "implemented: $implemented_count/$rg_count ($coverage%)"
echo "missing: $missing_count ($missing_long_count long, $missing_short_count short)"
echo "extra in prg: $extra_count"
echo
print_list "Missing long flags ($missing_long_count):" "$missing_long"
echo
print_list "Missing short flags ($missing_short_count):" "$missing_short"
echo
print_list "Extra flags in prg, not in rg ($extra_count):" "$extra"
echo

if [ "$missing_count" -eq 0 ]; then
    echo "PASS wired_flag_audit: prg --help advertises every rg flag"
    exit 0
fi
if [ "$strict" -eq 1 ]; then
    echo "FAIL wired_flag_audit: $missing_count rg flag(s) missing from prg --help"
    exit 1
fi
echo "wired_flag_audit: $missing_count rg flag(s) missing from prg --help (report-only; --strict to fail)"
exit 0
