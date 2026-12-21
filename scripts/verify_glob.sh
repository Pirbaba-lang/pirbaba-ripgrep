#!/bin/sh
# verify_glob.sh -- Step 6 glob verification: -g/--glob and
# --iglob only (--glob-case-insensitive and --pre-glob are out
# of scope; ignore-file semantics proper are verify_ignore.sh).
#
# Pins the docs/step2/parity-glob.md contract, cross-checked
# against rg 14.1.0: last-match-wins within -g, with every
# --iglob registered after every -g (upstream ordering quirk,
# docs/step2-analysis/rg-glob.md s5), whitelist default when any positive glob is
# present, blacklist fall-through for negative-only lists,
# empty and '#'-comment no-ops, '\!'/'\#' literals, basename
# matching at any depth vs CWD-anchored patterns containing
# '/', '**' as a whole segment, directory pruning vs
# re-inclusion, dir-only trailing '/', ?, classes (both
# negations, first-']' and edge-'-' literals), {a,b}
# alternation, escapes, --iglob ASCII folding of pattern,
# directory segments and classes, hidden-file whitelist vs
# hidden-directory pruning, ignore override, explicit-file
# and stdin bypass, and invalid-glob errors (exit 2, empty
# stdout, stderr naming the glob; bare '!' is the spec's
# named divergence from upstream and also exits 2).
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_glob.sh
#   sh scripts/verify_glob.sh [/path/to/pirbaba-ripgrep]
#
# PRG defaults to ./pirbaba-ripgrep (caller's cwd, resolved
# before cd-ing into the temp corpus); a bare name uses PATH.
# Output contract: matches print "path:text" ("path:count"
# with -c, paths with -l/--files), stdin prints bare text;
# exit 0 match / 1 no match / 2 error; stderr empty on match
# and no-match. Directory-walk order is not pinned: expected
# sets are compared sorted. RIPGREP_CONFIG_PATH is unset so a
# caller's config cannot change what is measured.
#
# Exit status: 0 = all cases passed, 1 = any case failed or
# binary missing/not executable, 2 = usage error. Last line
# is always:  VERIFY GLOB <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_glob.sh [PRG]"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "verify_glob: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_glob.sh [PRG]" >&2
    exit 2
fi
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in
    /*) ;;                       # absolute: keep as is
    */*) PRG="$(pwd)/$PRG" ;;    # relative path: anchor at caller cwd
    *) ;;                        # bare name: PATH lookup
esac
case "$PRG" in
    */*)
        if [ ! -f "$PRG" ] || [ ! -x "$PRG" ]; then
            echo "FAIL verify_glob: PRG binary not executable: $PRG" >&2
            echo "VERIFY GLOB 0/1"
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_glob: PRG binary not found: $PRG" >&2
            echo "VERIFY GLOB 0/1"
            exit 1
        fi
        ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-glob.XXXXXX") || {
    echo "FAIL verify_glob: cannot create temp dir" >&2
    echo "VERIFY GLOB 0/1"
    exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || {
    echo "FAIL verify_glob: cannot resolve temp dir: $tmp" >&2
    echo "VERIFY GLOB 0/1"
    exit 1
}
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Corpus: every file contains "needle x"; tree/a.txt has a
# second needle line so -c counts are distinguishable.
# VISIBLE is the no-glob recursive set for root tree (hidden
# file and hidden directory excluded); TXT adds the hidden
# file a '*.txt' whitelist rescues; ITXT is the --iglob set.
VISIBLE='tree/#hash.txt
tree/!bang.txt
tree/-foo.txt
tree/Makefile
tree/Mixed.Txt
tree/SUB/g.txt
tree/UP.TXT
tree/a.txt
tree/a1.txt
tree/a12.txt
tree/b.log
tree/noext
tree/readme.md
tree/star*.txt
tree/sub/c.txt
tree/sub/d.log
tree/sub/deep/e.txt
tree/sub/deep/f.log
tree/x[1].txt'
TXT='tree/#hash.txt
tree/!bang.txt
tree/-foo.txt
tree/.hidden.txt
tree/SUB/g.txt
tree/a.txt
tree/a1.txt
tree/a12.txt
tree/star*.txt
tree/sub/c.txt
tree/sub/deep/e.txt
tree/x[1].txt'
ITXT='tree/#hash.txt
tree/!bang.txt
tree/-foo.txt
tree/.hidden.txt
tree/Mixed.Txt
tree/SUB/g.txt
tree/UP.TXT
tree/a.txt
tree/a1.txt
tree/a12.txt
tree/star*.txt
tree/sub/c.txt
tree/sub/deep/e.txt
tree/x[1].txt'
printf '%s\n' "$VISIBLE" "$TXT" 'tree/.hdir/inner.txt' \
    'ign/keep.txt' 'ign/skip.log' | while IFS= read -r _f; do
    mkdir -p "$tmp/$(dirname -- "$_f")"
    printf 'needle x\n' >"$tmp/$_f"
done
printf 'needle x\nneedle y\n' >"$tmp/tree/a.txt"
printf '*.log\n' >"$tmp/ign/.ignore"
for _f in tree/a.txt tree/UP.TXT tree/.hidden.txt \
    tree/.hdir/inner.txt ign/skip.log ign/.ignore; do
    if [ ! -s "$tmp/$_f" ]; then
        echo "FAIL verify_glob: corpus fixture missing/empty: $_f" >&2
        echo "VERIFY GLOB 0/1"
        exit 1
    fi
done
cd "$tmp" || {
    echo "FAIL verify_glob: cannot cd to temp corpus: $tmp" >&2
    echo "VERIFY GLOB 0/1"
    exit 1
}

pass=0
fail=0

report_fail() {
    echo "FAIL verify_glob/$1: exit $3, expected $2"
    echo "--- expected stdout ---"
    head -c 4096 "$tmp/exp"
    echo "--- actual stdout ---"
    head -c 4096 "$tmp/out"
    echo "--- actual stderr ---"
    head -c 4096 "$tmp/err"
    echo "--- end ---"
    fail=$((fail + 1))
}

# check_sorted <name> <want-exit> <args...>
# Expected stdout is already in "$tmp/exp"; both sides sorted
# before a byte-exact compare, stderr must be empty.
check_sorted() {
    _name=$1
    _want=$2
    shift 2
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    LC_ALL=C sort "$tmp/exp" >"$tmp/exp.sorted"
    LC_ALL=C sort "$tmp/out" >"$tmp/out.sorted"
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] \
        && cmp -s "$tmp/exp.sorted" "$tmp/out.sorted"; then
        echo "PASS verify_glob/$_name"
        pass=$((pass + 1))
    else
        report_fail "$_name" "$_want" "$_code"
    fi
}

# check_error <name> <stderr-needle> <args...>
# Exit 2, empty stdout, non-empty stderr containing the
# needle (empty needle: only exit/stdout/stderr are pinned).
check_error() {
    _name=$1
    _needle=$2
    shift 2
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    printf 'error naming: %s\n' "$_needle" >"$tmp/exp"
    _ok=1
    [ "$_code" -eq 2 ] || _ok=0
    [ ! -s "$tmp/out" ] || _ok=0
    [ -s "$tmp/err" ] || _ok=0
    if [ -n "$_needle" ]; then
        grep -F -q -- "$_needle" "$tmp/err" || _ok=0
    fi
    if [ "$_ok" -eq 1 ]; then
        echo "PASS verify_glob/$_name"
        pass=$((pass + 1))
    else
        report_fail "$_name" 2 "$_code"
    fi
}

# exp_paths <path...>: expected set is exactly these paths.
exp_paths() {
    : >"$tmp/exp"
    for _p in "$@"; do
        printf '%s\n' "$_p" >>"$tmp/exp"
    done
}

# exp_set <set>: expected set is a newline list ($VISIBLE...).
exp_set() {
    printf '%s\n' "$1" >"$tmp/exp"
}

# exp_set_except <set> <path...>: set minus the given paths.
exp_set_except() {
    printf '%s\n' "$1" >"$tmp/exp"
    shift
    for _p in "$@"; do
        grep -v -x -F -- "$_p" "$tmp/exp" >"$tmp/exp.tmp"
        mv "$tmp/exp.tmp" "$tmp/exp"
    done
}

# --- forms and core whitelist ------------------------------------------
exp_set "$TXT"
check_sorted glob_txt 0 -g '*.txt' -l needle tree
exp_set "$TXT"
check_sorted glob_long 0 --glob '*.txt' -l needle tree
exp_set "$TXT"
check_sorted glob_long_eq 0 --glob='*.txt' -l needle tree
exp_set "$TXT"
check_sorted glob_attached 0 -g'*.txt' -l needle tree
exp_set "$TXT"
check_sorted glob_attached_eq 0 -g='*.txt' -l needle tree
exp_set "$TXT"
check_sorted glob_bundled_lg 0 -lg '*.txt' needle tree
# A value starting with '-' is consumed as the glob.
exp_paths tree/-foo.txt
check_sorted glob_dash_value 0 -g '-foo*' -l needle tree
printf 'tree/a.txt:needle x\ntree/a.txt:needle y\n' >"$tmp/exp"
check_sorted glob_normal_output 0 -g 'a.txt' needle tree
printf '%s\n' "$TXT" | while IFS= read -r _p; do
    if [ "$_p" = tree/a.txt ]; then
        printf '%s:2\n' "$_p"
    else
        printf '%s:1\n' "$_p"
    fi
done >"$tmp/exp"
check_sorted glob_count 0 -c -g '*.txt' needle tree
exp_set "$TXT"
check_sorted glob_files_mode 0 --files -g '*.txt' tree
: >"$tmp/exp"
check_sorted glob_no_file_matches 1 -g '*.zzz' -l needle tree
: >"$tmp/exp"
check_sorted glob_no_match_pattern 1 -g '*.txt' zzz_no_such_needle tree

# --- ordered list: union, negation, last-match-wins --------------------
exp_set "$TXT"
printf '%s\n' tree/b.log tree/sub/d.log tree/sub/deep/f.log >>"$tmp/exp"
check_sorted glob_union_txt_log 0 -g '*.txt' -g '*.log' -l needle tree
# Negative-only: unmatched files fall through to the defaults
# (hidden stays hidden), matched .log files are out.
exp_set_except "$VISIBLE" tree/b.log tree/sub/d.log tree/sub/deep/f.log
check_sorted glob_neg_only 0 -g '!*.log' -l needle tree
exp_set_except "$TXT" tree/a.txt
check_sorted order_pos_then_neg 0 -g '*.txt' -g '!a.txt' -l needle tree
exp_set "$TXT"
check_sorted order_neg_then_pos 0 -g '!a.txt' -g '*.txt' -l needle tree
exp_paths tree/a.txt
check_sorted order_neg_all_then_pos 0 -g '!*.txt' -g 'a.txt' -l needle tree
: >"$tmp/exp"
check_sorted order_pos_then_neg_all 1 -g 'a.txt' -g '!*.txt' -l needle tree
# Empty and '#'-comment globs are no-ops, not whitelists.
exp_set "$VISIBLE"
check_sorted glob_empty_noop 0 -g '' -l needle tree
exp_paths tree/b.log tree/sub/d.log tree/sub/deep/f.log
check_sorted glob_empty_plus_pos 0 -g '' -g '*.log' -l needle tree
exp_set "$VISIBLE"
check_sorted glob_hash_comment_noop 0 -g '#hash.txt' -l needle tree
exp_paths 'tree/#hash.txt'
check_sorted glob_hash_escaped 0 -g '\#hash.txt' -l needle tree
exp_paths 'tree/!bang.txt'
check_sorted glob_bang_escaped 0 -g '\!bang.txt' -l needle tree

# --- pattern syntax ------------------------------------------------------
exp_paths tree/a1.txt
check_sorted syntax_qmark 0 -g 'a?.txt' -l needle tree
exp_paths tree/a.txt tree/a1.txt tree/a12.txt tree/sub/c.txt
check_sorted syntax_class_range 0 -g '[a-c]*.txt' -l needle tree
exp_set_except "$TXT" tree/a.txt tree/a1.txt tree/a12.txt
check_sorted syntax_class_neg_bang 0 -g '[!a]*.txt' -l needle tree
exp_set_except "$TXT" tree/a.txt tree/a1.txt tree/a12.txt
check_sorted syntax_class_neg_caret 0 -g '[^a]*.txt' -l needle tree
exp_paths tree/a.txt tree/a1.txt tree/a12.txt
check_sorted syntax_class_first_bracket 0 -g '[]a]*.txt' -l needle tree
exp_paths tree/-foo.txt tree/a.txt tree/a1.txt tree/a12.txt
check_sorted syntax_class_edge_dash 0 -g '[a-]*.txt' -l needle tree
exp_set "$TXT"
printf '%s\n' tree/b.log tree/sub/d.log tree/sub/deep/f.log >>"$tmp/exp"
check_sorted syntax_brace 0 -g '*.{txt,log}' -l needle tree
exp_paths tree/sub/c.txt tree/sub/d.log
check_sorted syntax_brace_anchored 0 -g 'tree/sub/*.{txt,log}' -l needle tree
exp_paths 'tree/x[1].txt'
check_sorted syntax_escape_bracket 0 -g 'x\[1\].txt' -l needle tree
exp_paths 'tree/star*.txt'
check_sorted syntax_escape_star 0 -g 'star\*.txt' -l needle tree
exp_paths tree/Makefile
check_sorted syntax_exact_name 0 -g 'Makefile' -l needle tree

# --- anchoring, '**', directory candidates ------------------------------
# '/' in the pattern anchors to the CWD, not the search root.
: >"$tmp/exp"
check_sorted anchor_sub_no_match 1 -g 'sub/*.txt' -l needle tree
exp_paths tree/sub/c.txt
check_sorted anchor_tree_sub 0 -g 'tree/sub/*.txt' -l needle tree
exp_paths tree/a.txt
check_sorted anchor_leading_slash 0 -g '/tree/a.txt' -l needle tree
exp_paths tree/sub/c.txt
check_sorted anchor_starstar_sub 0 -g '**/sub/*.txt' -l needle tree
exp_set "$TXT"
check_sorted anchor_tree_starstar_txt 0 -g 'tree/**/*.txt' -l needle tree
# '*' never crosses '/': only tree's direct .txt children.
exp_paths 'tree/#hash.txt' 'tree/!bang.txt' tree/-foo.txt \
    tree/.hidden.txt tree/a.txt tree/a1.txt tree/a12.txt \
    'tree/star*.txt' 'tree/x[1].txt'
check_sorted anchor_star_one_segment 0 -g '*/*.txt' -l needle tree
# Including a bare directory does not include its contents.
: >"$tmp/exp"
check_sorted dir_bare_no_contents 1 -g 'sub' -l needle tree
exp_paths tree/sub/c.txt tree/sub/d.log \
    tree/sub/deep/e.txt tree/sub/deep/f.log
check_sorted dir_contents_starstar 0 -g 'tree/sub/**' -l needle tree
# An excluded directory is pruned: no resurrection under it.
: >"$tmp/exp"
check_sorted dir_pruned_no_resurrect 1 \
    -g '!tree/sub' -g 'tree/sub/c.txt' -l needle tree
# Excluding contents only leaves the directory descendable.
exp_paths tree/sub/c.txt
check_sorted dir_contents_reinclude 0 \
    -g '!tree/sub/**' -g 'tree/sub/c.txt' -l needle tree
# Trailing '/' is directory-only: the file a.txt is kept.
exp_set "$VISIBLE"
check_sorted dir_only_neg_keeps_file 0 -g '!a.txt/' -l needle tree
exp_set_except "$VISIBLE" tree/sub/c.txt tree/sub/d.log \
    tree/sub/deep/e.txt tree/sub/deep/f.log
check_sorted dir_only_neg_prunes 0 -g '!sub/' -l needle tree

# --- --iglob -------------------------------------------------------------
exp_set "$ITXT"
check_sorted iglob_txt 0 --iglob '*.txt' -l needle tree
exp_set "$ITXT"
check_sorted iglob_upper_pattern 0 --iglob '*.TXT' -l needle tree
exp_set "$ITXT"
check_sorted iglob_eq 0 --iglob='*.TXT' -l needle tree
exp_paths tree/UP.TXT
check_sorted glob_case_sensitive_upper 0 -g '*.TXT' -l needle tree
exp_paths tree/Makefile tree/b.log tree/noext tree/readme.md \
    tree/sub/d.log tree/sub/deep/f.log
check_sorted iglob_neg_only 0 --iglob '!*.txt' -l needle tree
# Folding covers directory segments, both cases at once.
exp_paths tree/SUB/g.txt tree/sub/c.txt
check_sorted iglob_dir_segments 0 --iglob 'TREE/SUB/*.TXT' -l needle tree
exp_paths tree/a.txt tree/a1.txt tree/a12.txt tree/sub/c.txt
check_sorted iglob_class_fold 0 --iglob '[A-C]*.txt' -l needle tree
exp_set_except "$TXT" tree/a.txt
check_sorted mixed_glob_iglob_neg 0 \
    -g '*.txt' --iglob '!A.TXT' -l needle tree
exp_set "$ITXT"
check_sorted mixed_neg_iglob_pos 0 \
    -g '!*.txt' --iglob '*.TXT' -l needle tree
# Ordering quirk: --iglob registers after -g regardless of
# command-line order, so the include wins over '!a.txt'.
exp_set "$ITXT"
check_sorted mixed_iglob_registered_last 0 \
    --iglob '*.txt' -g '!a.txt' -l needle tree
exp_set "$VISIBLE"
check_sorted iglob_hash_comment_noop 0 --iglob '#x' -l needle tree
exp_set "$ITXT"
printf '%s\n' tree/b.log tree/sub/d.log tree/sub/deep/f.log >>"$tmp/exp"
check_sorted iglob_brace 0 --iglob '*.{TXT,LOG}' -l needle tree

# --- interactions: hidden, ignore, explicit paths -----------------------
exp_paths tree/.hidden.txt
check_sorted hidden_file_whitelisted 0 -g '.hidden.txt' -l needle tree
# A contents glob alone cannot rescue a hidden directory...
: >"$tmp/exp"
check_sorted hidden_dir_contents_alone 1 \
    -g 'tree/.hdir/**' -l needle tree
# ...matching the directory itself can.
exp_paths tree/.hdir/inner.txt
check_sorted hidden_dir_rescued 0 \
    -g 'tree/.hdir' -g 'tree/.hdir/**' -l needle tree
exp_paths ign/keep.txt
check_sorted ignore_control 0 -l needle ign
exp_paths ign/skip.log
check_sorted ignore_overridden_by_glob 0 -g '*.log' -l needle ign
# Negative-only fall-through: skip.log is ignored, keep.txt
# is glob-excluded, so nothing remains.
: >"$tmp/exp"
check_sorted ignore_fallthrough_neg_only 1 -g '!*.txt' -l needle ign
printf 'tree/a.txt:needle x\ntree/a.txt:needle y\n' >"$tmp/exp"
check_sorted explicit_file_bypass_pos 0 -g '*.log' needle tree/a.txt
printf 'tree/a.txt:needle x\ntree/a.txt:needle y\n' >"$tmp/exp"
check_sorted explicit_file_bypass_neg 0 -g '!*.txt' needle tree/a.txt
exp_paths tree/a.txt
check_sorted explicit_file_bypass_files 0 \
    --files -g '*.log' tree/a.txt
exp_paths tree/sub/d.log tree/sub/deep/f.log
check_sorted explicit_dir_filtered 0 -g '*.log' -l needle tree/sub
printf -- '-:needle stdin\n' >"$tmp/exp"
printf 'needle stdin\n' | "$PRG" -g '*.log' needle - \
    >"$tmp/out" 2>"$tmp/err"
_code=$?
if [ "$_code" -eq 0 ] && [ ! -s "$tmp/err" ] \
    && cmp -s "$tmp/exp" "$tmp/out"; then
    echo "PASS verify_glob/stdin_bypass"
    pass=$((pass + 1))
else
    report_fail stdin_bypass 0 "$_code"
fi

# --- errors: exit 2, empty stdout, stderr names the glob ----------------
check_error err_missing_g '' -g
check_error err_missing_glob '' --glob
check_error err_missing_iglob '' --iglob
check_error err_unclosed_class '[abc' -g '[abc' needle tree
check_error err_unclosed_brace '*.{txt,log' -g '*.{txt,log' needle tree
check_error err_nested_brace '{txt,{log,md}}' \
    -g '*.{txt,{log,md}}' needle tree
check_error err_dangling_escape 'foo\' -g 'foo\' needle tree
check_error err_reversed_range '[z-a]' -g '[z-a]*.txt' needle tree
check_error err_bare_bang '!' -g '!' needle tree
check_error err_iglob_unclosed_class '[abc' --iglob '[abc' needle tree
# All globs are validated before searching: no partial output.
check_error err_bad_glob_no_partial '[abc' \
    -g '*.txt' -g '[abc' needle tree

total=$((pass + fail))
echo "VERIFY GLOB $pass/$total"
[ "$fail" -eq 0 ] || exit 1
exit 0
