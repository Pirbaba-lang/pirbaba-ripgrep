#!/bin/sh
# verify_types.sh -- Step 6 file-type verification: -t / -T /
# --type-list only (custom --type-add/--type-clear are out of
# scope here; registry-vs-rg subset is wired_type_diff.sh).
#
# Pins the docs/step3/types.md contract, cross-checked against
# rg 14.1.0: repeatable -t/--type and -T/--type-not in one
# ordered list (last matching selection wins; unmatched files
# are out if any -t is present, in if only -T), attached and
# =-joined values, bundled shorts (-nt, and -tn meaning type
# "n"), basename-only case-sensitive matching (upper.RS is not
# rust, dir.rs/inner.txt is txt), exact-name types (Makefile/
# makefile, Dockerfile, CMakeLists.txt, Cargo.lock in both
# toml and lock, composer.lock in json and lock, Gemfile in
# ruby), the python alias and the pirbaba extension type,
# -t all / -T all as recognised/unrecognised, explicit-file
# and stdin bypass, -l/-c/-n/--files composition, unknown-type
# errors (exit 2, empty stdout, stderr naming the type), and
# --type-list shape (sorted unique "name: globs" lines, no
# "all", every listed name selectable, pattern ignored, bad
# flag or unknown -t alongside still exit 2).
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_types.sh
#   sh scripts/verify_types.sh [/path/to/pirbaba-ripgrep]
#
# PRG defaults to ./pirbaba-ripgrep (caller's cwd, resolved
# before cd-ing into the temp corpus); a bare name uses PATH.
# Output contract: matches print "path:text" ("path:lineno:text"
# with -n, "path:count" with -c, paths with -l/--files), stdin
# prints bare text; exit 0 match / 1 no match / 2 error;
# stderr empty on match and no-match. Directory-walk order is
# not pinned: expected sets are compared sorted.
# RIPGREP_CONFIG_PATH is unset so a caller's config cannot
# change what is measured.
#
# Exit status: 0 = all cases passed, 1 = any case failed or
# binary missing/not executable, 2 = usage error. Last line is
# always:  VERIFY TYPES <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_types.sh [PRG]"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "verify_types: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_types.sh [PRG]" >&2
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
            echo "FAIL verify_types: PRG binary not executable: $PRG" >&2
            echo "VERIFY TYPES 0/1"
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_types: PRG binary not found: $PRG" >&2
            echo "VERIFY TYPES 0/1"
            exit 1
        fi
        ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-types.XXXXXX") || {
    echo "FAIL verify_types: cannot create temp dir" >&2
    echo "VERIFY TYPES 0/1"
    exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || {
    echo "FAIL verify_types: cannot resolve temp dir: $tmp" >&2
    echo "VERIFY TYPES 0/1"
    exit 1
}
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Corpus: every file contains "needle x"; tree/a.rs has a
# second needle line so -c counts are distinguishable.
# Unrecognised by the shipped registry: unknown.zzz, noext,
# upper.RS (case-sensitive globs), data.jsonl (not json).
ALL_PATHS='tree/CMakeLists.txt
tree/Cargo.lock
tree/Dockerfile
tree/Gemfile
tree/Makefile
tree/a.rs
tree/build.cmake
tree/c.py
tree/code.prr
tree/composer.lock
tree/conf.toml
tree/d.pyi
tree/data.jsonl
tree/dev.Dockerfile
tree/dir.rs/inner.txt
tree/e.txt
tree/f.md
tree/g.json
tree/gem.rb
tree/makefile
tree/noext
tree/sub/b.rs
tree/unknown.zzz
tree/upper.RS
tree/x.c
tree/x.cpp
tree/x.h
tree/x.hpp'
printf '%s\n' "$ALL_PATHS" | while IFS= read -r _f; do
    mkdir -p "$tmp/$(dirname -- "$_f")"
    printf 'needle x\n' >"$tmp/$_f"
done
printf 'needle x\nneedle y\n' >"$tmp/tree/a.rs"
for _f in tree/a.rs tree/sub/b.rs tree/c.py tree/Makefile \
    tree/unknown.zzz tree/upper.RS tree/dir.rs/inner.txt; do
    if [ ! -s "$tmp/$_f" ]; then
        echo "FAIL verify_types: corpus fixture missing/empty: $_f" >&2
        echo "VERIFY TYPES 0/1"
        exit 1
    fi
done
cd "$tmp" || {
    echo "FAIL verify_types: cannot cd to temp corpus: $tmp" >&2
    echo "VERIFY TYPES 0/1"
    exit 1
}

pass=0
fail=0

report_fail() {
    echo "FAIL verify_types/$1: exit $3, expected $2"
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
        echo "PASS verify_types/$_name"
        pass=$((pass + 1))
    else
        report_fail "$_name" "$_want" "$_code"
    fi
}

# check_error <name> <stderr-needle> <args...>
# Exit 2, empty stdout, non-empty stderr containing the needle
# (empty needle: only exit/stdout/non-empty stderr are pinned).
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
        echo "PASS verify_types/$_name"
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

# exp_all_except <path...>: every corpus path except these.
exp_all_except() {
    printf '%s\n' "$ALL_PATHS" >"$tmp/exp"
    for _p in "$@"; do
        grep -v -x -F -- "$_p" "$tmp/exp" >"$tmp/exp.tmp"
        mv "$tmp/exp.tmp" "$tmp/exp"
    done
}

# --- -t core: whitelist, union, value forms ---------------------------
# upper.RS (case) and dir.rs/inner.txt (directory component)
# must not leak into rust.
exp_paths tree/a.rs tree/sub/b.rs
check_sorted t_rust 0 -t rust -l needle tree
exp_paths tree/c.py tree/d.pyi
check_sorted t_py_pyi 0 -t py -l needle tree
exp_paths tree/a.rs tree/sub/b.rs tree/c.py tree/d.pyi
check_sorted t_union_rust_py 0 -t rust -t py -l needle tree
exp_paths tree/a.rs tree/sub/b.rs
check_sorted t_long_eq 0 --type=rust -l needle tree
exp_paths tree/a.rs tree/sub/b.rs
check_sorted t_attached 0 -trust -l needle tree
printf 'tree/a.rs:1:needle x\ntree/a.rs:2:needle y\ntree/sub/b.rs:1:needle x\n' \
    >"$tmp/exp"
check_sorted t_bundled_n 0 -nt rust needle tree
printf 'tree/a.rs:needle x\ntree/a.rs:needle y\ntree/sub/b.rs:needle x\n' \
    >"$tmp/exp"
check_sorted t_normal_output 0 -t rust needle tree
printf 'tree/a.rs:2\ntree/sub/b.rs:1\n' >"$tmp/exp"
check_sorted t_count 0 -c -t rust needle tree
exp_paths tree/a.rs tree/sub/b.rs
check_sorted t_files_mode 0 --files -t rust tree
: >"$tmp/exp"
check_sorted t_no_match_pattern 1 -t rust zzz_no_such_needle tree

# --- -t registry: overlaps, exact names, aliases ----------------------
exp_paths tree/x.c tree/x.h
check_sorted t_c 0 -t c -l needle tree
# x.h is cpp too (*.[ChH]); x.c is not.
exp_paths tree/x.cpp tree/x.h tree/x.hpp
check_sorted t_cpp 0 -t cpp -l needle tree
exp_paths tree/Makefile tree/makefile
check_sorted t_make 0 -t make -l needle tree
exp_paths tree/Dockerfile tree/dev.Dockerfile
check_sorted t_docker 0 -t docker -l needle tree
exp_paths tree/CMakeLists.txt tree/build.cmake
check_sorted t_cmake 0 -t cmake -l needle tree
exp_paths tree/CMakeLists.txt tree/dir.rs/inner.txt tree/e.txt
check_sorted t_txt 0 -t txt -l needle tree
exp_paths tree/Cargo.lock tree/conf.toml
check_sorted t_toml_cargo_lock 0 -t toml -l needle tree
exp_paths tree/Cargo.lock tree/composer.lock
check_sorted t_lock 0 -t lock -l needle tree
# composer.lock is json; data.jsonl is not.
exp_paths tree/composer.lock tree/g.json
check_sorted t_json 0 -t json -l needle tree
exp_paths tree/Gemfile tree/gem.rb
check_sorted t_ruby 0 -t ruby -l needle tree
exp_paths tree/c.py tree/d.pyi
check_sorted t_python_alias 0 -t python -l needle tree
exp_paths tree/code.prr
check_sorted t_pirbaba_prr 0 -t pirbaba -l needle tree

# --- bypass: explicit file and stdin are never type-filtered ----------
printf 'tree/c.py:needle x\n' >"$tmp/exp"
check_sorted t_explicit_file_bypass 0 -t rust needle tree/c.py
printf 'tree/a.rs:needle x\ntree/a.rs:needle y\n' >"$tmp/exp"
check_sorted T_explicit_file_bypass 0 -T rust needle tree/a.rs
printf -- '-:needle stdin\n' >"$tmp/exp"
printf 'needle stdin\n' | "$PRG" -t rust needle - \
    >"$tmp/out" 2>"$tmp/err"
_code=$?
if [ "$_code" -eq 0 ] && [ ! -s "$tmp/err" ] \
    && cmp -s "$tmp/exp" "$tmp/out"; then
    echo "PASS verify_types/t_stdin_bypass"
    pass=$((pass + 1))
else
    report_fail t_stdin_bypass 0 "$_code"
fi

# --- -T core and ordered last-match-wins ------------------------------
exp_all_except tree/a.rs tree/sub/b.rs
check_sorted T_rust 0 -T rust -l needle tree
exp_all_except tree/a.rs tree/sub/b.rs tree/c.py tree/d.pyi
check_sorted T_union_rust_py 0 -T rust -T py -l needle tree
exp_all_except tree/c.py tree/d.pyi
check_sorted T_long_eq 0 --type-not=py -l needle tree
exp_all_except tree/a.rs tree/sub/b.rs
check_sorted T_attached 0 -Trust -l needle tree
exp_all_except tree/c.py tree/d.pyi
check_sorted T_files_mode 0 --files -T py tree
: >"$tmp/exp"
check_sorted order_t_then_T_same 1 -t rust -T rust -l needle tree
exp_paths tree/a.rs tree/sub/b.rs
check_sorted order_T_then_t_same 0 -T rust -t rust -l needle tree
# x.h matches both c and cpp; the later selection decides.
exp_paths tree/x.c
check_sorted overlap_c_T_cpp 0 -t c -T cpp -l needle tree
exp_paths tree/x.c tree/x.h
check_sorted overlap_T_cpp_t_c 0 -T cpp -t c -l needle tree
# Unmatched files stay out once any -t is present.
exp_paths tree/a.rs tree/sub/b.rs
check_sorted t_rust_T_py 0 -t rust -T py -l needle tree

# --- all: recognised / unrecognised -----------------------------------
exp_all_except tree/data.jsonl tree/noext tree/unknown.zzz tree/upper.RS
check_sorted t_all 0 -t all -l needle tree
exp_paths tree/data.jsonl tree/noext tree/unknown.zzz tree/upper.RS
check_sorted T_all 0 -T all -l needle tree
exp_all_except tree/a.rs tree/sub/b.rs tree/data.jsonl tree/noext \
    tree/unknown.zzz tree/upper.RS
check_sorted t_all_T_rust 0 -t all -T rust -l needle tree
exp_paths tree/a.rs tree/sub/b.rs
check_sorted T_all_t_rust 0 -T all -t rust -l needle tree

# --- errors: exit 2, empty stdout, stderr names the type --------------
check_error err_t_unknown bogus_xyz -t bogus_xyz needle tree
check_error err_T_unknown bogus_xyz -T bogus_xyz needle tree
check_error err_t_case_RUST RUST -t RUST needle tree
check_error err_t_comma 'rust,py' -t 'rust,py' needle tree
check_error err_t_empty '' -t '' needle tree
check_error err_type_eq_empty '' --type= needle tree
check_error err_t_missing '' -t
check_error err_type_not_missing '' --type-not
check_error err_tn_cluster_type_n '' -tn needle tree
check_error err_one_bad_poisons bogus_xyz \
    -t rust -t bogus_xyz needle tree

# --- --type-list --------------------------------------------------------
"$PRG" --type-list >"$tmp/list.out" 2>"$tmp/list.err" </dev/null
_list_code=$?
_list_lines=$(wc -l <"$tmp/list.out" | tr -d '[:space:]')
cut -d: -f1 "$tmp/list.out" >"$tmp/list.names"
LC_ALL=C sort "$tmp/list.names" >"$tmp/list.names.sorted"
LC_ALL=C sort -u "$tmp/list.names" >"$tmp/list.names.uniq"
printf 'sorted unique name: globs lines, >=35 types, no all\n' >"$tmp/exp"
cp "$tmp/list.out" "$tmp/out"
cp "$tmp/list.err" "$tmp/err"
_ok=1
[ "$_list_code" -eq 0 ] || _ok=0
[ ! -s "$tmp/list.err" ] || _ok=0
[ "$_list_lines" -ge 35 ] || _ok=0
cmp -s "$tmp/list.names" "$tmp/list.names.sorted" || _ok=0
cmp -s "$tmp/list.names" "$tmp/list.names.uniq" || _ok=0
grep -q '^all:' "$tmp/list.out" && _ok=0
# Every line is "name: glob[, glob...]" with a non-empty glob list.
grep -v -E '^[A-Za-z0-9][A-Za-z0-9_-]*: [^ ].*' "$tmp/list.out" \
    >"$tmp/list.bad" || true
[ ! -s "$tmp/list.bad" ] || _ok=0
if [ "$_ok" -eq 1 ]; then
    echo "PASS verify_types/list_wellformed_sorted_unique_count"
    pass=$((pass + 1))
else
    report_fail list_wellformed_sorted_unique_count 0 "$_list_code"
fi

# Shared lines match upstream exactly; alias/extension lines
# match the shipped-registry contract (docs/step3/types.md s6).
printf '%s\n' \
    'rust: *.rs' \
    'py: *.py, *.pyi' \
    'python: *.py, *.pyi' \
    'pirbaba: *.prr' \
    'ruby: *.gemspec, *.rb, *.rbw, .irbrc, Gemfile, Rakefile, config.ru' \
    >"$tmp/exp"
cp "$tmp/list.out" "$tmp/out"
cp "$tmp/list.err" "$tmp/err"
_ok=1
[ "$_list_code" -eq 0 ] || _ok=0
while IFS= read -r _line; do
    grep -x -F -q -- "$_line" "$tmp/list.out" || _ok=0
done <"$tmp/exp"
if [ "$_ok" -eq 1 ]; then
    echo "PASS verify_types/list_exact_shared_lines"
    pass=$((pass + 1))
else
    report_fail list_exact_shared_lines 0 "$_list_code"
fi

# Every listed name must be selectable: -t <name> may match
# (0) or not (1) on this corpus, but never error (2).
printf 'every --type-list name selectable via -t\n' >"$tmp/exp"
: >"$tmp/out"
: >"$tmp/err"
_ok=1
[ "$_list_code" -eq 0 ] || _ok=0
while IFS= read -r _name; do
    [ -n "$_name" ] || continue
    "$PRG" -t "$_name" -l needle tree >"$tmp/sel.out" 2>"$tmp/sel.err" \
        </dev/null
    _sel_code=$?
    if [ "$_sel_code" -eq 2 ] || [ -s "$tmp/sel.err" ]; then
        printf 'not selectable: %s (exit %s)\n' "$_name" "$_sel_code" \
            >>"$tmp/out"
        cat "$tmp/sel.err" >>"$tmp/err"
        _ok=0
    fi
done <"$tmp/list.names"
if [ "$_ok" -eq 1 ]; then
    echo "PASS verify_types/list_every_name_selectable"
    pass=$((pass + 1))
else
    report_fail list_every_name_selectable 0 2
fi

# A pattern/path argument is ignored, byte for byte.
cp "$tmp/list.out" "$tmp/exp"
check_sorted list_pattern_ignored 0 --type-list needle tree
check_error err_list_unknown_t bogus_xyz -t bogus_xyz --type-list
check_error err_list_bad_flag_after '' --type-list --bogus-xyz
check_error err_list_eq_value '' --type-list=foo

total=$((pass + fail))
echo "VERIFY TYPES $pass/$total"
[ "$fail" -eq 0 ] || exit 1
exit 0
