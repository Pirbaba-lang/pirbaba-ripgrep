#!/bin/sh
# verify_invert.sh -- Step 6 invert-match verification.
#
# Pins -v/--invert-match as whole-line selection negation: a line
# is printed iff the pattern matches nowhere in it (one occurrence
# excludes the line, duplicates/order/blank and whitespace-only
# lines are preserved, a final unterminated inverted line gains a
# newline). Repeated -v is idempotent, never a toggle;
# --no-invert-match exists and last of -v/--no-invert-match wins.
# Empty-match patterns ('', 'x*', '^', '$') match every line, so
# inversion prints nothing and exits 1, while '.' inverts to just
# the empty lines and '^$' to every non-empty line. Negation is
# over the union for alternation/-e/-f (a blank pattern-file line
# or -e '' poisons the union; an empty pattern file selects
# nothing, inverted or not), and composes with -i/-S/-F, -o/-r
# (whole inverted line, unreplaced), --passthru (matching lines
# demoted to context rows), -q, -l/--files-without-match (double
# negation: files with no inverted lines), heading/-I/-N, stdin,
# --sort/--sortr over a tree, CRLF (--crlf moves the $ anchor,
# \r bytes are preserved, doubled on the unterminated last line),
# --null-data records, binary files (notice, or lines under
# -a/--text), invalid UTF-8 bytes, and -U --multiline-dotall
# (span lines excluded; --multiline-dotall without -U stays
# linewise). Distinct from verify_count.sh (-c/--count-matches),
# verify_context.sh (-A/-B/-C swap), verify_only.sh (column/
# byte-offset), verify_color.sh/verify_hyperlink.sh (rows),
# verify_max.sh (-m cap), verify_word.sh (-w/-x), and
# verify_multiline.sh (explicit-\n spans): expected stdout here
# is hardcoded byte-exact, no rg needed at run time.
#
# Pinned contract is rg 14.1.0 parity (validated PRG=rg: all
# pass). Known prg divergences this exposes (by src/main.prr
# reading; cases pin rg and will FAIL until fixed):
# --no-invert-match, --passthru and --null-data are unparsed;
# line scans strip a trailing \r unconditionally, so CRLF rows
# and 'needle$' without --crlf diverge.
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_invert.sh
#   sh scripts/verify_invert.sh [/path/to/pirbaba-ripgrep]
#
# PRG defaults to ./pirbaba-ripgrep (caller's cwd, resolved
# before cd-ing into the temp corpus); a bare name uses PATH.
# RIPGREP_CONFIG_PATH is unset. Exit 0 = all passed, 1 = any
# failed or binary missing, 2 = usage error. Last line is always:
#   VERIFY INVERT <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_invert.sh [PRG]"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "verify_invert: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_invert.sh [PRG]" >&2
    exit 2
fi
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in
    /*) ;;
    */*) PRG="$(pwd)/$PRG" ;;
    *) ;;
esac
case "$PRG" in
    */*)
        if [ ! -f "$PRG" ] || [ ! -x "$PRG" ]; then
            echo "FAIL verify_invert: PRG binary not executable: $PRG" >&2
            echo "VERIFY INVERT 0/1"
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_invert: PRG binary not found: $PRG" >&2
            echo "VERIFY INVERT 0/1"
            exit 1
        fi
        ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-invert.XXXXXX") || {
    echo "FAIL verify_invert: cannot create temp dir" >&2
    echo "VERIFY INVERT 0/1"
    exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || {
    echo "FAIL verify_invert: cannot resolve temp dir: $tmp" >&2
    echo "VERIFY INVERT 0/1"
    exit 1
}
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# a.txt: matches for 'needle' are lines 2,7; line 8 unterminated.
printf 'alpha\nbeta needle\ngamma\n\n  \nNEEDLE\nneedle needle\ndelta' >"$tmp/a.txt"
printf 'needle\nonly\n' >"$tmp/b.txt"
printf 'needle\nneedle\n' >"$tmp/all.txt"
printf '' >"$tmp/empty.txt"
printf '\n\n' >"$tmp/blanks.txt"
printf 'keep\nkeep\nneedle\nkeep\n' >"$tmp/dup.txt"
printf -- '-needle\nkeep\n' >"$tmp/dash.txt"
printf 'keep.\nkeepx\n' >"$tmp/dot.txt"
printf 'keep1\r\nneedle\r\nkeep2\nlast\r' >"$tmp/c.txt"
printf 'keep\0needle\0tail\0' >"$tmp/nul.txt"
printf 'keep\nnee\0dle\nplain\n' >"$tmp/bin.txt"
printf 'caf\303\251\nneedle\n\377bad\n' >"$tmp/u.txt"
printf 'needle\ngamma\n' >"$tmp/p.txt"
printf '\n' >"$tmp/pempty.txt"
printf '' >"$tmp/pzero.txt"
mkdir "$tmp/tree"
printf 'a2\nneedle\n' >"$tmp/tree/a.txt"
printf 'a1\nneedle\n' >"$tmp/tree/b.txt"
printf 'needle\n' >"$tmp/tree/c.txt"
for f in a.txt b.txt all.txt blanks.txt dup.txt dash.txt dot.txt \
         c.txt nul.txt bin.txt u.txt p.txt pempty.txt \
         tree/a.txt tree/b.txt tree/c.txt; do
    if [ ! -s "$tmp/$f" ]; then
        echo "FAIL verify_invert: corpus fixture missing/empty: $f" >&2
        echo "VERIFY INVERT 0/1"
        exit 1
    fi
done
cd "$tmp" || {
    echo "FAIL verify_invert: cannot cd to temp corpus: $tmp" >&2
    echo "VERIFY INVERT 0/1"
    exit 1
}

pass=0
fail=0

# check <name> <want-exit> <expected-stdout> <args...>
# Expected uses \n/\r/\0/octal escapes; byte-exact, stderr empty.
check() {
    _name=$1; _want=$2; _exp=$3; shift 3
    printf '%b' "$_exp" >"$tmp/exp"
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_invert/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_invert/$_name: exit $_code (want $_want)"
        echo "--- expected stdout ---"; cat -v "$tmp/exp"; echo
        echo "--- actual stdout ---"; cat -v "$tmp/out"; echo
        echo "--- actual stderr ---"; cat -v "$tmp/err"
        fail=$((fail + 1))
    fi
}

# check_stdin <name> <want-exit> <expected> <input> <args...>
check_stdin() {
    _name=$1; _want=$2; _exp=$3; _in=$4; shift 4
    printf '%b' "$_exp" >"$tmp/exp"
    printf '%b' "$_in" | "$PRG" "$@" >"$tmp/out" 2>"$tmp/err"
    _code=$?
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_invert/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_invert/$_name: exit $_code (want $_want)"
        echo "--- expected stdout ---"; cat -v "$tmp/exp"; echo
        echo "--- actual stdout ---"; cat -v "$tmp/out"; echo
        echo "--- actual stderr ---"; cat -v "$tmp/err"
        fail=$((fail + 1))
    fi
}

# check_err <name> <args...>: exit 2, empty stdout, stderr free.
check_err() {
    _name=$1; shift
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq 2 ] && [ ! -s "$tmp/out" ] && [ -s "$tmp/err" ]; then
        echo "PASS verify_invert/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_invert/$_name: exit $_code (want 2)"
        echo "--- actual stdout ---"; cat -v "$tmp/out"; echo
        echo "--- actual stderr ---"; cat -v "$tmp/err"
        fail=$((fail + 1))
    fi
}

# check_mixed <name> <expected-stdout> <args...>: exit 2 (a path
# errored) but stdout still byte-exact, stderr non-empty.
check_mixed() {
    _name=$1; _exp=$2; shift 2
    printf '%b' "$_exp" >"$tmp/exp"
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq 2 ] && [ -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_invert/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_invert/$_name: exit $_code (want 2)"
        echo "--- expected stdout ---"; cat -v "$tmp/exp"; echo
        echo "--- actual stdout ---"; cat -v "$tmp/out"; echo
        echo "--- actual stderr ---"; cat -v "$tmp/err"
        fail=$((fail + 1))
    fi
}

INV='a.txt:1:alpha\na.txt:3:gamma\na.txt:4:\na.txt:5:  \na.txt:6:NEEDLE\na.txt:8:delta\n'
MATCH='a.txt:2:beta needle\na.txt:7:needle needle\n'
ALLA='a.txt:1:alpha\na.txt:2:beta needle\na.txt:3:gamma\na.txt:4:\na.txt:5:  \na.txt:6:NEEDLE\na.txt:7:needle needle\na.txt:8:delta\n'
INV_I='a.txt:1:alpha\na.txt:3:gamma\na.txt:4:\na.txt:5:  \na.txt:8:delta\n'
INV_NG='a.txt:1:alpha\na.txt:4:\na.txt:5:  \na.txt:6:NEEDLE\na.txt:8:delta\n'

# --- basics: forms, idempotence, --no-invert-match, prefixes -------
check basic             0 "$INV" -H -n -v needle a.txt
check long_flag         0 "$INV" -H -n --invert-match needle a.txt
check repeated_idempotent 0 "$INV" -H -n -v -v needle a.txt
check cluster_vn        0 "$INV" -H -vn needle a.txt
check cluster_nv        0 "$INV" -H -nv needle a.txt
check flag_after_pattern 0 "$INV" -H -n needle -v a.txt
check no_invert_alone   0 "$MATCH" -H -n --no-invert-match needle a.txt
check v_then_no         0 "$MATCH" -H -n -v --no-invert-match needle a.txt
check no_then_v         0 "$INV" -H -n --no-invert-match -v needle a.txt
check no_filename       0 '1:alpha\n3:gamma\n4:\n5:  \n6:NEEDLE\n8:delta\n' -I -n -v needle a.txt
check no_line_number    0 'a.txt:alpha\na.txt:gamma\na.txt:\na.txt:  \na.txt:NEEDLE\na.txt:delta\n' -H -N -v needle a.txt
check heading_j1        0 'a.txt\n1:alpha\n3:gamma\n4:\n5:  \n6:NEEDLE\n8:delta\n\nb.txt\n2:only\n' -j1 --heading -n -v needle a.txt b.txt all.txt
check multi_file_j1     0 "${INV}b.txt:2:only\n" -j1 -H -n -v needle a.txt b.txt all.txt empty.txt

# --- empty-match and anchor patterns --------------------------------
check empty_pattern     1 '' -H -n -v '' a.txt
check empty_e           1 '' -H -n -v -e '' a.txt
check x_star            1 '' -H -n -v 'x*' a.txt
check caret             1 '' -H -n -v '^' a.txt
check dollar            1 '' -H -n -v '$' a.txt
check dot_only_blanks   0 'a.txt:4:\n' -H -n -v '.' a.txt
check empty_line_pat    0 'a.txt:1:alpha\na.txt:2:beta needle\na.txt:3:gamma\na.txt:5:  \na.txt:6:NEEDLE\na.txt:7:needle needle\na.txt:8:delta\n' -H -n -v '^$' a.txt
check blanks_kept       0 'blanks.txt:1:\nblanks.txt:2:\n' -H -n -v needle blanks.txt
check blanks_none       1 '' -H -n -v '^$' blanks.txt
check dup_preserved     0 'dup.txt:1:keep\ndup.txt:2:keep\ndup.txt:4:keep\n' -H -n -v needle dup.txt
check empty_file        1 '' -H -n -v needle empty.txt
check all_match_none    1 '' -H -n -v needle all.txt
check none_match_all    0 "$ALLA" -H -n -v zzzqqq a.txt

# --- union negation: alternation, -e, -f, dash patterns -------------
check alternation       0 "$INV_NG" -H -n -v 'needle|gamma' a.txt
check multi_e           0 "$INV_NG" -H -n -v -e needle -e gamma a.txt
check multi_e_empty_poisons 1 '' -H -n -v -e needle -e '' a.txt
check pattern_file      0 "$INV_NG" -H -n -v -f p.txt a.txt
check pattern_file_blank 1 '' -H -n -v -f pempty.txt a.txt
check pattern_file_zero 1 '' -H -n -v -f pzero.txt a.txt
check dash_pat_dashdash 0 'dash.txt:2:keep\n' -H -n -v -- -needle dash.txt
check dash_pat_e        0 'dash.txt:2:keep\n' -H -n -v -e -needle dash.txt

# --- case and fixed strings ------------------------------------------
check ignore_case       0 "$INV_I" -H -n -v -i needle a.txt
check smart_lower       0 "$INV_I" -H -n -v -S needle a.txt
check smart_upper_sensitive 0 "$ALLA" -H -n -v -S Needle a.txt
check fixed_dot         0 'dot.txt:2:keepx\n' -H -n -v -F 'keep.' dot.txt
check regex_dot_none    1 '' -H -n -v 'keep.' dot.txt

# --- mode composition --------------------------------------------------
check only_whole_line   0 "$INV" -H -n -v -o needle a.txt
check replace_unchanged 0 "$INV" -H -n -v -r REPL needle a.txt
check passthru          0 'a.txt:1:alpha\na.txt-2-beta needle\na.txt:3:gamma\na.txt:4:\na.txt:5:  \na.txt:6:NEEDLE\na.txt-7-needle needle\na.txt:8:delta\n' -H -n -v --passthru needle a.txt
check quiet_some        0 '' -H -n -v -q needle a.txt
check quiet_none        1 '' -H -n -v -q '^$' blanks.txt
check files_with        0 'a.txt\nb.txt\n' -j1 -H -n -v -l needle a.txt b.txt all.txt empty.txt
check files_without_double 0 'all.txt\nempty.txt\n' -j1 -H -n -v --files-without-match needle b.txt all.txt a.txt empty.txt
check sort_path_tree    0 'tree/a.txt:1:a2\ntree/b.txt:1:a1\n' --sort path -H -n -v needle tree
check sortr_path_tree   0 'tree/b.txt:1:a1\ntree/a.txt:1:a2\n' --sortr path -H -n -v needle tree
check multiline_simple  0 "$INV" -H -n -v -U needle a.txt
check dotall_no_u_linewise 0 "$ALLA" -H -n -v --multiline-dotall 'alpha.*gamma' a.txt
check dotall_u_span     0 'a.txt:4:\na.txt:5:  \na.txt:6:NEEDLE\na.txt:7:needle needle\na.txt:8:delta\n' -H -n -v -U --multiline-dotall 'alpha.*gamma' a.txt

# --- CRLF, NUL records, binary, invalid UTF-8 -------------------------
check crlf_preserved    0 'c.txt:1:keep1\r\nc.txt:3:keep2\nc.txt:4:last\r\n' -H -n -v needle c.txt
check crlf_anchor_plain 0 'c.txt:1:keep1\r\nc.txt:2:needle\r\nc.txt:3:keep2\nc.txt:4:last\r\n' -H -n -v 'needle$' c.txt
check crlf_anchor_crlf  0 'c.txt:1:keep1\r\nc.txt:3:keep2\nc.txt:4:last\r\r\n' -H -n -v --crlf 'needle$' c.txt
check null_data         0 'nul.txt:1:keep\0nul.txt:3:tail\0' -H -n --null-data -v needle nul.txt
check null_data_exclude 0 'nul.txt:2:needle\0nul.txt:3:tail\0' -H -n --null-data -v keep nul.txt
check binary_notice     0 'bin.txt: binary file matches (found "\\0" byte around offset 8)\n' -H -n -v needle bin.txt
check binary_text_all   0 'bin.txt:1:keep\nbin.txt:2:nee\0dle\nbin.txt:3:plain\n' -H -n -a -v needle bin.txt
check binary_text_exclude 0 'bin.txt:1:keep\nbin.txt:3:plain\n' -H -n --text -v dle bin.txt
check invalid_utf8_kept 0 'u.txt:1:caf\303\251\nu.txt:3:\377bad\n' -H -n -v needle u.txt

# --- stdin --------------------------------------------------------------
check_stdin stdin_basic 0 'x\ny\n' 'x\nneedle\ny\n' -v needle
check_stdin stdin_label 0 '<stdin>:1:x\n<stdin>:3:y\n' 'x\nneedle\ny\n' -H -n -v needle -
check_stdin stdin_none  1 '' 'needle\n' -v needle
check_stdin stdin_empty 1 '' '' -v needle
check_stdin stdin_nonl  0 'x\n' 'x' -v needle

# --- errors ---------------------------------------------------------------
check_err err_invert_eq_value -H -n --invert-match=true needle a.txt
check_err err_no_invert_eq_value -H -n --no-invert-match=true needle a.txt
check_err err_bad_regex -H -n -v '[' a.txt
check_err err_missing_only -H -n -v needle missing.txt
check_mixed missing_mixed "$INV" -H -n -v needle missing.txt a.txt

total=$((pass + fail))
echo "VERIFY INVERT $pass/$total"
[ "$fail" -eq 0 ]
