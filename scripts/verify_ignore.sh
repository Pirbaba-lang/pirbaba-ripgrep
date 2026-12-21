#!/bin/sh
# verify_ignore.sh -- Step 6 ignore-file verification.
#
# Pins gitignore semantics end to end through the main walk:
# basename-at-any-depth, leading/mid-slash anchoring, '*'/'?'
# never crossing '/', whole-segment '**' (zero+ dirs) vs '**'
# inside a segment, dir-only 'build/' (prunes; a negation
# under it cannot resurrect) vs 'src/gen/*' + negation (can),
# comments/blanks/CRLF/trailing-space stripping, '\#'/'\!'/escaped
# space literals, case sensitivity, last-match-wins negation,
# precedence global < .git/info/exclude < .gitignore < .ignore
# and nested-over-parent, .gitignore requiring a .git dir
# (--no-require-git lifts it; .ignore never requires one),
# global gitignore via XDG_CONFIG_HOME/git/ignore and the
# HOME/.config/git/ignore fallback, --ignore-file, parent-dir
# rules for an absolute search root, the --no-ignore /
# --no-ignore-vcs / --no-ignore-dot / --no-ignore-global /
# --no-ignore-parent switches, hidden/.git interplay
# (.git needs --hidden AND --no-ignore), explicit-file bypass,
# and -l/-c/--files composition. Expected sets are hardcoded
# (cross-checked against upstream rg); no rg needed at run time.
# Character classes in ignore patterns are out of subset
# (src/ignore.prr) and deliberately not pinned. Shipped
# divergences from rg, pinned as-is: .git needs --hidden AND
# --no-ignore (rg: --hidden alone); the global gitignore and
# --ignore-file apply outside a repo (rg: repo-gated global;
# --ignore-file surviving --no-ignore was fixed in Step 8);
# an explicit file prints "path:text" (rg: bare
# text for a lone file); a relative subdir root loads no
# parent rules (rg finds the parent repo). Glob-whitelist
# override of ignore rules is the glob slice's contract,
# not pinned here.
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_ignore.sh
#   sh scripts/verify_ignore.sh [/path/to/pirbaba-ripgrep]
#
# PRG defaults to ./pirbaba-ripgrep (caller's cwd, resolved
# before cd-ing into the temp corpus); a bare name uses PATH.
# HOME and XDG_CONFIG_HOME are pointed at empty fixture dirs
# (except in the global cases) so the caller's real global
# gitignore cannot change what is measured; likewise
# RIPGREP_CONFIG_PATH is unset. Walk order is not pinned:
# expected sets are compared sorted. Exit 0 match / 1 no
# match; stderr must stay empty on both.
#
# Exit status: 0 = all cases passed, 1 = any case failed or
# binary missing/not executable, 2 = usage error. Last line is
# always:  VERIFY IGNORE <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_ignore.sh [PRG]"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "verify_ignore: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_ignore.sh [PRG]" >&2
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
            echo "FAIL verify_ignore: PRG binary not executable: $PRG" >&2
            echo "VERIFY IGNORE 0/1"
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_ignore: PRG binary not found: $PRG" >&2
            echo "VERIFY IGNORE 0/1"
            exit 1
        fi
        ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-ignore.XXXXXX") || {
    echo "FAIL verify_ignore: cannot create temp dir" >&2
    echo "VERIFY IGNORE 0/1"
    exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || {
    echo "FAIL verify_ignore: cannot resolve temp dir: $tmp" >&2
    echo "VERIFY IGNORE 0/1"
    exit 1
}
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
cd "$tmp" || {
    echo "FAIL verify_ignore: cannot cd to temp corpus: $tmp" >&2
    echo "VERIFY IGNORE 0/1"
    exit 1
}

# Isolate global-ignore lookup; global cases repoint these.
mkdir -p home xdg
HOME="$tmp/home"
XDG_CONFIG_HOME="$tmp/xdg"
export HOME XDG_CONFIG_HOME

# f <path>: fixture file containing one needle line.
f() {
    mkdir -p "$(dirname -- "$1")"
    printf 'needle x\n' >"$1"
}

# --- tree/: a repo (.git present) with every pattern shape ------------
mkdir -p tree/.git/info tree/sub
# Trailing spaces after *.tmp are stripped by gitignore rules.
cat >tree/.gitignore <<'EOF'
# comment line

*.log
!keep.log
build/
!build/keep.txt
/root.txt
doc/*.md
deep/**/leaf.txt
file?.txt
a**b.txt
*.tmp   
\#hash.txt
\!bang.txt
space\ .txt
case.LOG
MiXeD.txt
logs/**
!logs/keep.txt
src/gen/*
!src/gen/keep.rs
re.txt
!re.txt
re.txt
shared.txt
only_git.txt
!prec.txt
prec2.txt
EOF
cat >tree/.ignore <<'EOF'
!shared.txt
only_dot.txt
EOF
cat >tree/.git/info/exclude <<'EOF'
excl.txt
prec.txt
!prec2.txt
EOF
cat >tree/sub/.gitignore <<'EOF'
nested.txt
!special.log
EOF
for _p in \
    plain.txt keep.log drop.log sub/keep.log sub/drop.log \
    sub/special.log special.log \
    build/keep.txt build/other.txt \
    root.txt sub/root.txt \
    doc/a.md doc/sub/a.md other/doc/a.md \
    deep/leaf.txt deep/x/leaf.txt deep/x/y/leaf.txt deep/x/other.txt \
    file1.txt file12.txt file.txt axxb.txt a/b.txt \
    '#hash.txt' hash.txt '!bang.txt' bang.txt \
    'space .txt' space.txt case.log case.LOG MiXeD.txt mixed.txt scratch.tmp \
    logs/a.txt logs/keep.txt \
    src/gen/a.rs src/gen/keep.rs src/other.rs \
    re.txt shared.txt only_git.txt only_dot.txt excl.txt \
    prec.txt prec2.txt \
    sub/nested.txt sub/deep/nested.txt other/nested.txt \
    .hidden.txt sub/.hidden2.txt .git/inside.txt
do
    f "tree/$_p"
done
printf 'needle x\nneedle y\n' >tree/plain.txt

# Default visible set in tree/ (needle files only; harness sorts).
VISIBLE='tree/bang.txt
tree/deep/x/other.txt
tree/doc/sub/a.md
tree/file.txt
tree/file12.txt
tree/hash.txt
tree/keep.log
tree/logs/keep.txt
tree/mixed.txt
tree/other/doc/a.md
tree/other/nested.txt
tree/plain.txt
tree/prec.txt
tree/shared.txt
tree/space.txt
tree/src/gen/keep.rs
tree/src/other.rs
tree/sub/keep.log
tree/sub/root.txt
tree/sub/special.log
tree/a/b.txt'

# --- nogit/: .gitignore without .git, .ignore still honoured ----------
printf 'git_only.txt\n' >nogit.gitignore.tmp
mkdir -p nogit
mv nogit.gitignore.tmp nogit/.gitignore
printf 'dot_only.txt\n' >nogit/.ignore
f nogit/git_only.txt
f nogit/dot_only.txt
f nogit/plain.txt

# --- dironly/: 'data/' must not match a file named data ---------------
mkdir -p dironly/cache
printf 'data/\ncache/\n' >dironly/.ignore
f dironly/data
f dironly/cache/x.txt
f dironly/cachefile.txt

# --- crlf/: CRLF ignore file ------------------------------------------
mkdir -p crlf
printf '# comment\r\n\r\ncrlf.txt\r\n' >crlf/.ignore
f crlf/crlf.txt
f crlf/plain.txt

# --- parent/: rules above an absolute search root ---------------------
mkdir -p parent/.git parent/sub
printf 'from_parent.txt\n' >parent/.gitignore
f parent/sub/from_parent.txt
f parent/sub/plain.txt

# --- plain/: no local rules; global / --ignore-file target ------------
f plain/glob.txt
f plain/local.txt
f plain/plain.txt
printf '!glob.txt\n' >plain/.ignore
mkdir -p xdg_global/git home_global/.config/git
printf 'glob.txt\nlocal.txt\n' >xdg_global/git/ignore
printf 'glob.txt\nlocal.txt\n' >home_global/.config/git/ignore
printf 'glob.txt\nplain.txt\n' >custom.ignore

for _f in tree/.gitignore tree/plain.txt nogit/.ignore \
    dironly/data crlf/.ignore parent/.gitignore plain/glob.txt; do
    if [ ! -s "$_f" ]; then
        echo "FAIL verify_ignore: corpus fixture missing/empty: $_f" >&2
        echo "VERIFY IGNORE 0/1"
        exit 1
    fi
done

pass=0
fail=0

report_fail() {
    echo "FAIL verify_ignore/$1: exit $3, expected $2"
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
        echo "PASS verify_ignore/$_name"
        pass=$((pass + 1))
    else
        report_fail "$_name" "$_want" "$_code"
    fi
}

# exp_paths <path...>: expected set is exactly these lines.
exp_paths() {
    : >"$tmp/exp"
    for _p in "$@"; do
        printf '%s\n' "$_p" >>"$tmp/exp"
    done
}

exp_visible() { printf '%s\n' "$VISIBLE" >"$tmp/exp"; }

# --- default semantics in tree/ ---------------------------------------
exp_visible
check_sorted default_list 0 -l needle tree
# Normal output: one "path:needle x" per visible file, plain.txt twice.
printf '%s\n' "$VISIBLE" | sed 's/$/:needle x/' >"$tmp/exp"
printf 'tree/plain.txt:needle y\n' >>"$tmp/exp"
check_sorted default_output 0 needle tree
# Counts: plain.txt has 2 needle lines, every other visible file 1.
printf '%s\n' "$VISIBLE" | sed 's/$/:1/' >"$tmp/exp"
grep -v -x 'tree/plain.txt:1' "$tmp/exp" >"$tmp/exp.tmp"
mv "$tmp/exp.tmp" "$tmp/exp"
printf 'tree/plain.txt:2\n' >>"$tmp/exp"
check_sorted default_count 0 -c needle tree
# --files lists the same visible set (ignore files are hidden).
exp_visible
check_sorted default_files 0 --files tree
: >"$tmp/exp"
check_sorted no_match_exit1 1 -l zzz_no_such_needle tree
# Explicit ignored file bypasses ignore rules.
printf 'tree/drop.log:needle x\n' >"$tmp/exp"
check_sorted explicit_file_bypass 0 needle tree/drop.log
# Explicit relative subdir: parent rules are not loaded (that
# is the absolute-root parent case below); with
# --no-require-git the nested sub/.gitignore applies inside it
# (nested.txt out, drop.log in: root *.log was never loaded).
exp_paths tree/sub/drop.log tree/sub/keep.log tree/sub/root.txt \
    tree/sub/special.log
check_sorted explicit_subdir_nested 0 \
    --no-require-git -l needle tree/sub

# --- switches ----------------------------------------------------------
# --no-ignore: every needle file except hidden ones and .git/.
printf '%s\n' "$VISIBLE" >"$tmp/exp"
cat >>"$tmp/exp" <<'EOF'
tree/drop.log
tree/sub/drop.log
tree/special.log
tree/build/keep.txt
tree/build/other.txt
tree/root.txt
tree/doc/a.md
tree/deep/leaf.txt
tree/deep/x/leaf.txt
tree/deep/x/y/leaf.txt
tree/file1.txt
tree/axxb.txt
tree/#hash.txt
tree/!bang.txt
tree/space .txt
tree/case.LOG
tree/case.log
tree/MiXeD.txt
tree/scratch.tmp
tree/logs/a.txt
tree/src/gen/a.rs
tree/re.txt
tree/only_git.txt
tree/only_dot.txt
tree/excl.txt
tree/prec2.txt
tree/sub/nested.txt
tree/sub/deep/nested.txt
EOF
check_sorted no_ignore 0 --no-ignore -l needle tree
# --hidden: hidden files in, ignore rules and .git still applied.
exp_visible
printf 'tree/.hidden.txt\ntree/sub/.hidden2.txt\n' >>"$tmp/exp"
check_sorted hidden_still_ignores 0 --hidden -l needle tree
# --hidden --no-ignore: .git contents finally searchable.
printf '%s\n' "$VISIBLE" >"$tmp/exp"
cat >>"$tmp/exp" <<'EOF'
tree/drop.log
tree/sub/drop.log
tree/special.log
tree/build/keep.txt
tree/build/other.txt
tree/root.txt
tree/doc/a.md
tree/deep/leaf.txt
tree/deep/x/leaf.txt
tree/deep/x/y/leaf.txt
tree/file1.txt
tree/axxb.txt
tree/#hash.txt
tree/!bang.txt
tree/space .txt
tree/case.LOG
tree/case.log
tree/MiXeD.txt
tree/scratch.tmp
tree/logs/a.txt
tree/src/gen/a.rs
tree/re.txt
tree/only_git.txt
tree/only_dot.txt
tree/excl.txt
tree/prec2.txt
tree/sub/nested.txt
tree/sub/deep/nested.txt
tree/.hidden.txt
tree/sub/.hidden2.txt
tree/.git/inside.txt
EOF
check_sorted hidden_no_ignore_git 0 --hidden --no-ignore -l needle tree
# --no-ignore-vcs: .gitignore + exclude off, .ignore still on
# (only_dot.txt stays out; shared.txt was only negated, stays in).
printf '%s\n' "$VISIBLE" >"$tmp/exp"
cat >>"$tmp/exp" <<'EOF'
tree/drop.log
tree/sub/drop.log
tree/special.log
tree/build/keep.txt
tree/build/other.txt
tree/root.txt
tree/doc/a.md
tree/deep/leaf.txt
tree/deep/x/leaf.txt
tree/deep/x/y/leaf.txt
tree/file1.txt
tree/axxb.txt
tree/#hash.txt
tree/!bang.txt
tree/space .txt
tree/case.LOG
tree/case.log
tree/MiXeD.txt
tree/scratch.tmp
tree/logs/a.txt
tree/src/gen/a.rs
tree/re.txt
tree/only_git.txt
tree/excl.txt
tree/prec2.txt
tree/sub/nested.txt
tree/sub/deep/nested.txt
EOF
check_sorted no_ignore_vcs 0 --no-ignore-vcs -l needle tree
# --no-ignore-dot: .ignore off (.gitignore shared.txt now bites,
# only_dot.txt comes back), everything else default.
printf '%s\n' "$VISIBLE" | grep -v -x 'tree/shared.txt' >"$tmp/exp"
printf 'tree/only_dot.txt\n' >>"$tmp/exp"
check_sorted no_ignore_dot 0 --no-ignore-dot -l needle tree

# --- require-git --------------------------------------------------------
exp_paths nogit/git_only.txt nogit/plain.txt
check_sorted nogit_gitignore_skipped 0 -l needle nogit
exp_paths nogit/plain.txt
check_sorted nogit_no_require_git 0 --no-require-git -l needle nogit
exp_paths nogit/git_only.txt nogit/dot_only.txt nogit/plain.txt
check_sorted nogit_no_ignore 0 --no-ignore -l needle nogit

# --- dir-only and CRLF --------------------------------------------------
exp_paths dironly/data dironly/cachefile.txt
check_sorted dir_only_vs_file 0 -l needle dironly
exp_paths crlf/plain.txt
check_sorted crlf_ignore_file 0 -l needle crlf

# --- parent rules (absolute root) ---------------------------------------
exp_paths "$tmp/parent/sub/plain.txt"
check_sorted parent_gitignore 0 -l needle "$tmp/parent/sub"
exp_paths "$tmp/parent/sub/from_parent.txt" "$tmp/parent/sub/plain.txt"
check_sorted no_ignore_parent 0 --no-ignore-parent -l needle "$tmp/parent/sub"

# --- global gitignore ---------------------------------------------------
# XDG global ignores glob.txt+local.txt; plain/.ignore negates
# glob.txt back (local beats global), so only local.txt is out.
XDG_CONFIG_HOME="$tmp/xdg_global"
export XDG_CONFIG_HOME
exp_paths plain/glob.txt plain/plain.txt
check_sorted global_xdg_local_negation_wins 0 -l needle plain
exp_paths plain/glob.txt plain/local.txt plain/plain.txt
check_sorted no_ignore_global 0 --no-ignore-global -l needle plain
# HOME fallback when XDG_CONFIG_HOME is unset.
XDG_CONFIG_HOME="$tmp/xdg"
HOME="$tmp/home_global"
export XDG_CONFIG_HOME HOME
# XDG set-but-empty: no global file there, HOME not consulted
# by the shipped loader; pin the XDG-wins lookup order.
exp_paths plain/glob.txt plain/local.txt plain/plain.txt
check_sorted global_xdg_empty_shadows_home 0 -l needle plain
unset XDG_CONFIG_HOME
exp_paths plain/glob.txt plain/plain.txt
check_sorted global_home_fallback 0 -l needle plain
HOME="$tmp/home"
XDG_CONFIG_HOME="$tmp/xdg"
export HOME XDG_CONFIG_HOME

# --- --ignore-file --------------------------------------------------------
# Custom file ignores glob.txt+plain.txt; plain/.ignore negation
# of glob.txt is loaded later and wins.
exp_paths plain/glob.txt plain/local.txt
check_sorted ignore_file_local_negation_wins 0 \
    --ignore-file custom.ignore -l needle plain
# --ignore-file is not the global file: --no-ignore-global keeps it.
exp_paths plain/glob.txt plain/local.txt
check_sorted ignore_file_survives_no_global 0 \
    --no-ignore-global --ignore-file custom.ignore -l needle plain
# Step 8: --ignore-file survives --no-ignore (rg semantics;
# --no-ignore-files is the switch that disables it). The .ignore
# negation is off under --no-ignore, so only local.txt remains.
exp_paths plain/local.txt
check_sorted ignore_file_survives_no_ignore 0 \
    --no-ignore --ignore-file custom.ignore -l needle plain

total=$((pass + fail))
echo "VERIFY IGNORE $pass/$total"
[ "$fail" -eq 0 ] || exit 1
exit 0
