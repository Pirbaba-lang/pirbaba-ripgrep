#!/bin/sh
# run_mainpath_selftests.sh -- per-module selftest runner.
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
# Usage: sh scripts/run_mainpath_selftests.sh <pirbaba-binary>
# The compiler path is made absolute, then the script anchors
# to its own repo root, so it works from any cwd. Build/run
# timeouts use timeout(1) when present (124 = timed out);
# without it commands run unbounded. Signal deaths report as
# 128+signal (the Python runner reported negative codes).

set -u

LABEL=MAINPATH
MODE=table
BUILD_TIMEOUT=120
RUN_TIMEOUT=30
# MODS entries: <src module>:<selftest function>:<expected value>
# MODS-BEGIN
MODS="
env_main:envmain_selftest:1
flag_surface2:flagsurf2_selftest:1
literal_fast:litfast_selftest:1
mmap_main:mmapmain_selftest:1
process_main:procmain_selftest:1
signal_main:sigmain_selftest:1
stat_main:statmain_selftest:1
stream_regex:streamregex_selftest:1
swar_main:swarmain_selftest:1
type_registry2:typereg2_selftest:1
unicode_class2:uniclass2_selftest:1
unicode_fold2:unifold2_selftest:1
pcre2_exec:pcre2exec_selftest:1
pcre2_pattern:pcre2pat_selftest:1
stream_main:streammain_selftest:1
tty_main:ttymain_selftest:1
unicode_word2:uniword2_selftest:1
bench_scan:benchscan_selftest:1
type_registry3:typereg3_selftest:1
flag_alias:flagalias_selftest:1
unicode_scripts:uniscript_selftest:1
stream_context:streamctx_selftest:1
swar_pair:swarpair_selftest:1
utf8_validate:utf8val_selftest:1
line_ending:lineend_selftest:1
glob_brace2:globbrace2_selftest:1
ansi_color2:ansicolor2_selftest:1
base64_codec:b64codec_selftest:1
bitset_ops:bitsetops_selftest:1
capture_names2:capname2_selftest:1
csv_escape:csvesc_selftest:1
duration_parse:durparse_selftest:1
hash_fnv2:hashfnv2_selftest:1
hex_codec:hexcodec_selftest:1
ignore_rules2:ignrules2_selftest:1
json_escape2:jsonesc2_selftest:1
path_norm2:pathnorm2_selftest:1
queue_ops:queueops_selftest:1
regex_classes2:rxclass2_selftest:1
ring_buffer2:ringbuf2_selftest:1
semver_parse:semver_selftest:1
stack_ops:stackops_selftest:1
url_escape:urlesc_selftest:1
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
