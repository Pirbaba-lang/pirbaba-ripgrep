#!/bin/sh
# run_feature_selftests.sh -- per-module selftest runner.
# Shell port of the former Python runner (no Python in Pirbaba
# repos). Each module gets its own small binary: a check file
# importing only that module, whose mul() exits 42 iff the
# module selftest returns its expected full-pass value (1 for
# boolean selftests, the pass count for counting ones). On a
# run failure a diagnostic binary prints the selftest value
# and each *_check_*() result; the verdict is already recorded
# by then. Prints PASS/FAIL per module and a final
# "<LABEL> SELFTEST <passed>/<total>"; exit 0 iff all pass.
#
# Usage: sh scripts/run_feature_selftests.sh <pirbaba-binary>
# The compiler path is made absolute, then the script anchors
# to its own repo root, so it works from any cwd. Build/run
# timeouts use timeout(1) when present (124 = timed out);
# without it commands run unbounded. Signal deaths report as
# 128+signal (the Python runner reported negative codes).

set -u

LABEL=FEATURE
MODE=table
BUILD_TIMEOUT=120
RUN_TIMEOUT=30
# MODS entries: <src module>:<selftest function>:<expected value>
# MODS-BEGIN
MODS="
capture_replace:caprep_selftest:18
inline_flags:inflag_selftest:18
json_stats:jsonstat_selftest:10
binary_notice:binnotice_selftest:10
passthru_mode:passthru_selftest:1
null_data:nulldata_selftest:1
one_filesystem:onefs_selftest:1
mmap_flag:mmapflag_selftest:1
buffered_out:bufout_selftest:1
debug_trace:dbgtrace_selftest:16
separator_flags:sepflag_selftest:1
unrestricted_mode:unrestr_selftest:1
encoding_detect:encdet_selftest:1
stats_report:statsrep_selftest:1
config_file:cfgfile_selftest:1
hyperlink_fmt2:hyper2_selftest:12
engine_select:engsel_selftest:12
word_boundary2:wb2_selftest:12
crlf_mode:crlfmode_selftest:1
glob_brace:globbrace_selftest:1
"
# MODS-END

lower=$(printf '%s' "$LABEL" | tr 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' 'abcdefghijklmnopqrstuvwxyz')

# Resolve compiler and repo root before cd'ing anywhere.
compiler=""
if [ "$#" -eq 1 ]; then
    compiler=$1
    case "$compiler" in
        /*) ;;
        */*) compiler="$PWD/$compiler" ;;
    esac
fi
script_path=$0
case "$script_path" in
    */*) ;;
    *) script_path=$(command -v "$script_path" 2>/dev/null || printf '%s' "$script_path") ;;
esac
script_dir=$(CDPATH= cd -- "$(dirname -- "$script_path")" && pwd) || exit 1
repo_root=$(dirname -- "$script_dir")
cd "$repo_root" || exit 1

if [ "$MODE" = glob ]; then
    # Glob mode: every src/<GLOB>.prr, entry function is the
    # module name itself, expected value 1. Sorted by the shell.
    MODS=""
    for _f in src/$GLOB.prr; do
        [ -e "$_f" ] || continue
        _name=$(basename -- "$_f" .prr)
        MODS="$MODS $_name:$_name:1"
    done
fi
total=0
for _entry in $MODS; do total=$((total + 1)); done

if [ "$#" -ne 1 ]; then
    echo "usage: run_${lower}_selftests.sh <pirbaba-binary>" >&2
    echo "$LABEL SELFTEST 0/$total"
    exit 1
fi
runnable=0
case "$compiler" in
    */*) [ -f "$compiler" ] && [ -x "$compiler" ] && runnable=1 ;;
    *) command -v "$compiler" >/dev/null 2>&1 && runnable=1 ;;
esac
if [ "$runnable" -eq 0 ]; then
    echo "FAIL compiler not executable: $compiler"
    echo "$LABEL SELFTEST 0/$total"
    exit 1
fi

# Per-process check file: parallel runs must not clobber each
# other, and a pre-existing src/zz_check.prr is never touched.
# Fresh temp dir per run, one output path per module: a build
# that produces nothing can never re-run a stale binary.
check_src="src/zz_check_$$.prr"
tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/zz_${lower}_XXXXXX") || {
    echo "$LABEL SELFTEST 0/$total"
    exit 1
}
trap 'rm -rf "$tmpdir"; rm -f "$check_src"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# run_t <timeout-seconds|0> <cmd...>: sets $output (stdout+stderr)
# and $rc. 124 from timeout(1) is reported as a timeout.
output=""
rc=0
run_t() {
    _t=$1
    shift
    if [ "$_t" -gt 0 ] && command -v timeout >/dev/null 2>&1; then
        output=$(timeout "$_t" "$@" 2>&1)
        rc=$?
        if [ "$rc" -eq 124 ]; then
            output="$output
timeout after ${_t}s"
        fi
    else
        output=$("$@" 2>&1)
        rc=$?
    fi
}

write_check() {
    # write_check <module> <mul-body>
    printf 'byabohar alloc;\nbyabohar io;\nbyabohar string;\nbyabohar %s;\nkaj mul() -> songkhya {%s }\n' \
        "$1" "$2" >"$check_src"
}

passed=0
failed=0
for entry in $MODS; do
    name=${entry%%:*}
    rest=${entry#*:}
    call=${rest%%:*}
    expected=${rest#*:}
    if [ ! -e "src/$name.prr" ]; then
        echo "FAIL missing $name"
        failed=$((failed + 1))
        continue
    fi
    out="$tmpdir/$name"
    write_check "$name" \
        " dhoro bodlano r: songkhya = 0; onirapod { r = $call(); } jodi r == $expected { ferot 42; } ferot 1;"
    run_t "$BUILD_TIMEOUT" "$compiler" build "$check_src" "$out"
    if [ "$rc" -ne 0 ]; then
        printf 'FAIL compile %s %.500s\n' "$name" "$output"
        failed=$((failed + 1))
        continue
    fi
    if [ ! -f "$out" ]; then
        echo "FAIL compile $name no output produced"
        failed=$((failed + 1))
        continue
    fi
    run_t "$RUN_TIMEOUT" "$out"
    if [ "$rc" -eq 42 ]; then
        passed=$((passed + 1))
        echo "PASS $name"
        continue
    fi
    if [ "$MODE" = glob ]; then
        echo "FAIL run $name exit $rc"
    else
        echo "FAIL run $name exit $rc expected selftest $expected"
        if [ -n "$output" ]; then
            printf '%.500s\n' "$output"
        fi
    fi
    failed=$((failed + 1))
    # Diagnostic only: actual selftest value (table mode) and
    # each *_check_*() result, deduplicated in source order.
    body=""
    if [ "$MODE" != glob ]; then
        body=" dhoro bodlano r: songkhya = 0; onirapod { r = $call(); } dhoro p: songkhya = chhapao(\"$call=\"); dhoro q: songkhya = songkhya_chhapao(r); dhoro s: songkhya = chhapao_line(\"\");"
    fi
    checks=$(grep -oE 'kaj [a-z0-9_]*_check_[a-z0-9_]*\(\)' "src/$name.prr" \
        | sed 's/^kaj //; s/()$//' | awk '!seen[$0]++')
    i=0
    for c in $checks; do
        body="$body dhoro bodlano r$i: songkhya = 0; onirapod { r$i = $c(); } dhoro p$i: songkhya = chhapao(\"$c=\"); dhoro q$i: songkhya = songkhya_chhapao(r$i); dhoro s$i: songkhya = chhapao_line(\"\");"
        i=$((i + 1))
    done
    write_check "$name" "$body ferot 42;"
    diag_out="$tmpdir/${name}_diag"
    run_t "$BUILD_TIMEOUT" "$compiler" build "$check_src" "$diag_out"
    if [ "$rc" -eq 0 ] && [ -f "$diag_out" ]; then
        run_t "$RUN_TIMEOUT" "$diag_out"
        printf '%s\n' "$output"
        echo "diag exit $rc"
    else
        printf 'diag compile fail %.500s\n' "$output"
    fi
done

echo "$LABEL SELFTEST $passed/$total"
[ "$failed" -eq 0 ] && [ "$passed" -eq "$total" ]
