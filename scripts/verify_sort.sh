#!/bin/sh
# verify_sort.sh -- Step 6 --sort/--sortr + --files order.
#
# Distinct from step3_cases.sh (3 sort cases) and from the
# set-comparing verify_*.sh scripts: here stdout order IS the
# contract, so every expected output is compared byte-exact
# in order, never sorted first (--sort none excepted: its
# order is unspecified, so only the set is pinned).
#
# Pinned contract (src/main.prr paths_qsort/entry_cmp):
#   kinds: path, none, modified, accessed, created; the
#   --sort=kind / --sortr=kind and spaced forms; last flag
#   wins across --sort/--sortr (each resets direction);
#   default (no flag) is ascending path, unlike rg's none.
#   Path order is full-path byte order, NOT rg's per-
#   directory segment order: tree/a.txt < tree/a/b.txt and
#   tree/a+.txt < tree/a.txt here, rg orders a/b first.
#   Time keys are whole seconds (stat atime/mtime/ctime;
#   nsec ignored), ties break by path, and --sortr negates
#   the whole comparison including the tie-break. "created"
#   is ctime (inode change), not rg's birth time: the
#   fixture chmods files in z,m,a order so ctime order
#   differs from both path and creation order.
#   Sorting applies to the collected file list, so it
#   governs plain/-l/-c/--files-without-match/--files
#   alike, explicit file arguments included (duplicates
#   kept), and -jN preserves it. Stdin ('-') is searched
#   inline while paths are collected, so its output always
#   precedes the sorted files, even under --sortr.
#   --files lists searchable files without reading them
#   (binary listed, hidden skipped unless --hidden, glob
#   still filters, explicit files bypass the glob), needs
#   no pattern, exits 0 listing / 1 empty / 2 on error
#   with partial listing still printed in sorted order.
#   Invalid kind (incl. wrong case, empty, missing value)
#   is exit 2, empty stdout, non-empty stderr, in either
#   order against a valid sort flag. --sort-files is
#   model-only (flag_alias.prr) and deliberately not pinned.
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_sort.sh
#   sh scripts/verify_sort.sh [/path/to/pirbaba-ripgrep]
# PRG defaults to ./pirbaba-ripgrep (caller's cwd); a bare
# name uses PATH. RIPGREP_CONFIG_PATH is unset.
# Exit: 0 all passed, 1 any failed/binary missing, 2 usage.
# Last line is always:  VERIFY SORT <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_sort.sh [PRG]"
        exit 0 ;;
esac
if [ "$#" -gt 1 ]; then
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_sort.sh [PRG]" >&2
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
            echo "FAIL verify_sort: PRG binary not executable: $PRG" >&2
            echo "VERIFY SORT 0/1"; exit 1
        fi ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_sort: PRG binary not found: $PRG" >&2
            echo "VERIFY SORT 0/1"; exit 1
        fi ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-sort.XXXXXX") || {
    echo "FAIL verify_sort: cannot create temp dir" >&2
    echo "VERIFY SORT 0/1"; exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Corpus. tree/a.txt has two needle lines (within-file order
# and -c count); tree/nope.txt never matches.
mkdir -p "$tmp/tree/a" "$tmp/tree/sub" "$tmp/times" "$tmp/ties" \
    "$tmp/created" "$tmp/listing/sub" "$tmp/empty" || exit 1
printf 'needle B\n' >"$tmp/tree/B.txt"
printf 'needle aplus\n' >"$tmp/tree/a+.txt"
printf 'needle a1\nneedle a2\n' >"$tmp/tree/a.txt"
printf 'needle ab\n' >"$tmp/tree/a/b.txt"
printf 'needle c\n' >"$tmp/tree/sub/c.txt"
printf 'needle z\n' >"$tmp/tree/z.txt"
printf 'nothing here\n' >"$tmp/tree/nope.txt"
# Times: mtime and atime orders are opposite, so modified
# and accessed cannot pass by agreeing with each other.
# Atimes are future-dated so relatime reads during the run
# do not rewrite them before a later case stats them.
for f in old mid new; do printf 'needle %s\n' "$f" >"$tmp/times/$f.txt"; done
touch -m -t 202001010000 "$tmp/times/old.txt"
touch -m -t 202101010000 "$tmp/times/mid.txt"
touch -m -t 202201010000 "$tmp/times/new.txt"
touch -a -t 203201010000 "$tmp/times/old.txt"
touch -a -t 203101010000 "$tmp/times/mid.txt"
touch -a -t 203001010000 "$tmp/times/new.txt"
# Ties: identical mtime, path must break the tie.
printf 'needle x\n' >"$tmp/ties/x.txt"
printf 'needle y\n' >"$tmp/ties/y.txt"
touch -m -t 202001010000 "$tmp/ties/x.txt" "$tmp/ties/y.txt"
# Created (=ctime): chmod in z,m,a order, >1s apart so the
# whole-second ctime keys are strictly ordered z < m < a.
for f in z m a; do printf 'needle %s\n' "$f" >"$tmp/created/$f.txt"; done
chmod 600 "$tmp/created/z.txt"; sleep 1
chmod 600 "$tmp/created/m.txt"; sleep 1
chmod 600 "$tmp/created/a.txt"
# Listing: binary listed, hidden skipped by default.
printf 'needle a\n' >"$tmp/listing/a.txt"
printf 'needle\0binary\n' >"$tmp/listing/bin.dat"
printf 'needle m\n' >"$tmp/listing/sub/m.txt"
printf 'needle z\n' >"$tmp/listing/z.txt"
printf 'needle hidden\n' >"$tmp/listing/.hidden.txt"
cd "$tmp" || exit 1
for f in tree/a.txt times/new.txt created/a.txt listing/bin.dat; do
    [ -s "$f" ] || { echo "FAIL verify_sort: fixture missing: $f" >&2
        echo "VERIFY SORT 0/1"; exit 1; }
done

pass=0; fail=0
report_fail() { # <name> <want-exit> <got-exit>
    echo "FAIL verify_sort/$1: exit $3, expected $2"
    echo "--- expected stdout ---"; head -c 2048 "$tmp/exp"
    echo "--- actual stdout ---"; head -c 2048 "$tmp/out"
    echo "--- actual stderr ---"; head -c 2048 "$tmp/err"
    echo "--- end ---"
    fail=$((fail + 1))
}
# check <name> <want-exit> <expected-stdout-\n-escapes> <args...>
# Byte-exact, in order; stderr must be empty.
check() {
    _n=$1; _w=$2; printf '%b' "$3" >"$tmp/exp"; shift 3
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null; _c=$?
    if [ "$_c" -eq "$_w" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_sort/$_n"; pass=$((pass + 1))
    else report_fail "$_n" "$_w" "$_c"; fi
}
# check_set <name> <want-exit> <expected> <args...>: --sort none
# only; order unspecified, compare sorted sets.
check_set() {
    _n=$1; _w=$2; printf '%b' "$3" >"$tmp/exp"; shift 3
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null; _c=$?
    LC_ALL=C sort "$tmp/exp" >"$tmp/exp.s"; LC_ALL=C sort "$tmp/out" >"$tmp/out.s"
    if [ "$_c" -eq "$_w" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp.s" "$tmp/out.s"; then
        echo "PASS verify_sort/$_n"; pass=$((pass + 1))
    else report_fail "$_n" "$_w" "$_c"; fi
}
# check_err <name> <args...>: exit 2, empty stdout, stderr set.
check_err() {
    _n=$1; shift; : >"$tmp/exp"
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null; _c=$?
    if [ "$_c" -eq 2 ] && [ ! -s "$tmp/out" ] && [ -s "$tmp/err" ]; then
        echo "PASS verify_sort/$_n"; pass=$((pass + 1))
    else report_fail "$_n" 2 "$_c"; fi
}

ASC='tree/B.txt\ntree/a+.txt\ntree/a.txt\ntree/a/b.txt\ntree/sub/c.txt\ntree/z.txt\n'
DESC='tree/z.txt\ntree/sub/c.txt\ntree/a/b.txt\ntree/a.txt\ntree/a+.txt\ntree/B.txt\n'
PLAIN_ASC='tree/B.txt:needle B\ntree/a+.txt:needle aplus\ntree/a.txt:needle a1\ntree/a.txt:needle a2\ntree/a/b.txt:needle ab\ntree/sub/c.txt:needle c\ntree/z.txt:needle z\n'
PLAIN_DESC='tree/z.txt:needle z\ntree/sub/c.txt:needle c\ntree/a/b.txt:needle ab\ntree/a.txt:needle a1\ntree/a.txt:needle a2\ntree/a+.txt:needle aplus\ntree/B.txt:needle B\n'

# --- path: forms, default, modes ---------------------------------
check sort_path_l        0 "$ASC" --sort path -l needle tree
check sort_path_eq       0 "$ASC" --sort=path -l needle tree
check sortr_path_l       0 "$DESC" --sortr path -l needle tree
check sortr_path_eq      0 "$DESC" --sortr=path -l needle tree
check default_is_path    0 "$ASC" -l needle tree
check sort_path_plain    0 "$PLAIN_ASC" --sort path needle tree
check sortr_path_plain   0 "$PLAIN_DESC" --sortr path needle tree
check sort_path_count    0 'tree/B.txt:1\ntree/a+.txt:1\ntree/a.txt:2\ntree/a/b.txt:1\ntree/sub/c.txt:1\ntree/z.txt:1\n' \
    --sort path -c needle tree
check sortr_files_without 0 'tree/nope.txt\n' \
    --sortr path --files-without-match needle tree
check sort_path_nomatch  1 '' --sort path -l zzz_no_such_needle tree
check sortr_path_j4      0 "$PLAIN_DESC" -j4 --sortr path needle tree
# Explicit arguments are sorted too, whatever their given order.
check explicit_reversed  0 'tree/a.txt\ntree/sub/c.txt\ntree/z.txt\n' \
    --sort path -l needle tree/z.txt tree/sub/c.txt tree/a.txt
check explicit_sortr     0 'tree/z.txt\ntree/sub/c.txt\ntree/a.txt\n' \
    --sortr path -l needle tree/a.txt tree/sub/c.txt tree/z.txt
check explicit_default   0 'tree/z.txt\ntree/a.txt\n' \
    -l needle tree/z.txt tree/a.txt
check explicit_dup_kept  0 'tree/a.txt\ntree/a.txt\n' \
    --sort path -l needle tree/a.txt tree/a.txt
check two_roots_sorted   0 'listing/a.txt\ntree/B.txt\ntree/z.txt\n' \
    --sort path -l needle tree/z.txt listing/a.txt tree/B.txt

# --- none + last-wins ---------------------------------------------
check_set sort_none_set  0 "$ASC" --sort none -l needle tree
check_set sortr_none_set 0 "$ASC" --sortr none -l needle tree
check_set none_overrides_sortr 0 "$ASC" \
    --sortr path --sort none -l needle tree
check last_sort_wins     0 "$ASC" --sortr path --sort path -l needle tree
check last_sortr_wins    0 "$DESC" --sort path --sortr path -l needle tree
check last_kind_wins     0 "$ASC" --sort modified --sort path -l needle tree
check sortr_then_sort_time 0 'times/old.txt\ntimes/mid.txt\ntimes/new.txt\n' \
    --sortr modified --sort modified -l needle times

# --- time kinds -----------------------------------------------------
check sort_modified      0 'times/old.txt\ntimes/mid.txt\ntimes/new.txt\n' \
    --sort modified -l needle times
check sortr_modified     0 'times/new.txt\ntimes/mid.txt\ntimes/old.txt\n' \
    --sortr modified -l needle times
check sort_accessed      0 'times/new.txt\ntimes/mid.txt\ntimes/old.txt\n' \
    --sort accessed -l needle times
check sortr_accessed     0 'times/old.txt\ntimes/mid.txt\ntimes/new.txt\n' \
    --sortr accessed -l needle times
check sort_created_ctime 0 'created/z.txt\ncreated/m.txt\ncreated/a.txt\n' \
    --sort created -l needle created
check sortr_created      0 'created/a.txt\ncreated/m.txt\ncreated/z.txt\n' \
    --sortr created -l needle created
check time_tie_path_asc  0 'ties/x.txt\nties/y.txt\n' \
    --sort modified -l needle ties
check time_tie_sortr_desc 0 'ties/y.txt\nties/x.txt\n' \
    --sortr modified -l needle ties
check modified_plain     0 'times/old.txt:needle old\ntimes/mid.txt:needle mid\ntimes/new.txt:needle new\n' \
    --sort=modified needle times

# --- --files ---------------------------------------------------------
FILES_ASC='listing/a.txt\nlisting/bin.dat\nlisting/sub/m.txt\nlisting/z.txt\n'
FILES_DESC='listing/z.txt\nlisting/sub/m.txt\nlisting/bin.dat\nlisting/a.txt\n'
check files_default_asc  0 "$FILES_ASC" --files listing
check files_sort_path    0 "$FILES_ASC" --files --sort path listing
check files_sortr_path   0 "$FILES_DESC" --files --sortr path listing
check files_hidden       0 'listing/.hidden.txt\nlisting/a.txt\nlisting/bin.dat\nlisting/sub/m.txt\nlisting/z.txt\n' \
    --files --hidden --sort path listing
check files_glob_sorted  0 'listing/.hidden.txt\nlisting/a.txt\nlisting/sub/m.txt\nlisting/z.txt\n' \
    --files -g '*.txt' --sort path listing
check files_tree_incl_nomatch 0 'tree/B.txt\ntree/a+.txt\ntree/a.txt\ntree/a/b.txt\ntree/nope.txt\ntree/sub/c.txt\ntree/z.txt\n' \
    --files --sort path tree
check files_explicit_sorted 0 'listing/a.txt\nlisting/sub/m.txt\nlisting/z.txt\n' \
    --files --sort path listing/z.txt listing/sub/m.txt listing/a.txt
check files_explicit_dup 0 'listing/a.txt\nlisting/a.txt\n' \
    --files --sort path listing/a.txt listing/a.txt
check files_explicit_glob_bypass 0 'listing/bin.dat\n' \
    --files -g '*.txt' --sort path listing/bin.dat
check files_modified     0 'times/old.txt\ntimes/mid.txt\ntimes/new.txt\n' \
    --files --sort modified times
check_set files_none_set 0 "$FILES_ASC" --files --sort none listing
check files_empty_dir    1 '' --files empty
check files_null_sortr   0 'listing/z.txt\0listing/a.txt\0' \
    --files --null --sortr path listing/a.txt listing/z.txt
# Partial listing on error: sorted, exit 2, stderr set.
printf '%b' "$FILES_ASC" >"$tmp/exp"
"$PRG" --files --sort path listing no_such_path_xyz \
    >"$tmp/out" 2>"$tmp/err" </dev/null; _c=$?
if [ "$_c" -eq 2 ] && [ -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
    echo "PASS verify_sort/files_partial_on_error"; pass=$((pass + 1))
else report_fail files_partial_on_error 2 "$_c"; fi
# Same for search: matches sorted, missing path still exit 2.
printf '%b' "$ASC" >"$tmp/exp"
"$PRG" --sort path -l needle tree no_such_path_xyz \
    >"$tmp/out" 2>"$tmp/err" </dev/null; _c=$?
if [ "$_c" -eq 2 ] && [ -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
    echo "PASS verify_sort/search_partial_on_error"; pass=$((pass + 1))
else report_fail search_partial_on_error 2 "$_c"; fi

# --- stdin precedes sorted files ------------------------------------
printf '%b' '-:needle stdin\ntree/z.txt:needle z\ntree/a.txt:needle a1\ntree/a.txt:needle a2\n' >"$tmp/exp"
printf 'needle stdin\n' | "$PRG" --sortr path needle tree/a.txt - tree/z.txt \
    >"$tmp/out" 2>"$tmp/err"; _c=$?
if [ "$_c" -eq 0 ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
    echo "PASS verify_sort/stdin_before_sorted"; pass=$((pass + 1))
else report_fail stdin_before_sorted 0 "$_c"; fi

# --- invalid kinds ----------------------------------------------------
check_err err_sort_bogus   --sort bogus -l needle tree
check_err err_sortr_bogus  --sortr bogus -l needle tree
check_err err_sort_case    --sort PATH -l needle tree
check_err err_sort_empty   --sort '' -l needle tree
check_err err_sort_eq_empty --sort= -l needle tree
check_err err_sort_missing --sort
check_err err_sortr_missing --sortr
check_err err_sort_prefix  --sort pat -l needle tree
check_err err_valid_then_bad --sort path --sort bogus -l needle tree
check_err err_bad_then_valid --sort bogus --sort path -l needle tree
check_err err_files_bad_kind --files --sort bogus listing

total=$((pass + fail))
echo "VERIFY SORT $pass/$total"
[ "$fail" -eq 0 ] || exit 1
exit 0
