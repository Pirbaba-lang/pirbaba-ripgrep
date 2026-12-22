#!/usr/bin/env bash
# verify_env_tty.sh -- Step 6 environment/TTY verification:
# NO_COLOR, TERM, RIPGREP_CONFIG_PATH and --color=auto against
# the real binary, with stdout both piped (file) and attached
# to a real PTY (util-linux script(1); stdout only, stderr a file).
# Distinct from mainpath_cases.sh, which only sees piped stdout
# and therefore cannot tell whether auto's suppressors work:
# on a pipe everything is plain either way. Here the PTY cases
# are the discriminating ones -- auto on a tty must colour,
# and NO_COLOR (any value, incl. empty/0) or TERM=dumb/unset
# must suppress it, while explicit always/ansi override both.
# TERM="" (set but empty) and TERM=DUMB (case differs) do not
# suppress: upstream checks presence and exact "dumb" only.
#
# Config cases pin RIPGREP_CONFIG_PATH: applied before argv
# (CLI wins), comments/blank lines skipped, --no-config
# ignores it (even a missing path), missing file and invalid
# config flag are exit 2 with empty stdout, empty path is
# ignored, relative paths resolve against the cwd.
#
# Usage: PRG=./pirbaba-ripgrep bash scripts/verify_env_tty.sh
# Env: PRG (default ./pirbaba-ripgrep); a positional arg
# overrides it. Missing/non-executable PRG is a FAIL. Without
# util-linux script(1) the PTY cases SKIP (counted, never
# passed). Prints PASS/FAIL/SKIP counts; exit non-zero on failure.
# Caller env hygiene: NO_COLOR/RIPGREP_CONFIG_PATH unset up
# front; every case sets TERM/NO_COLOR/config explicitly.

set -u
unset NO_COLOR RIPGREP_CONFIG_PATH

PRG="${1:-${PRG:-./pirbaba-ripgrep}}"
pass=0 fail=0 skip=0
runnable() { case "$1" in */*) [ -f "$1" ] && [ -x "$1" ] ;; *) command -v "$1" >/dev/null 2>&1 ;; esac; }
case "$PRG" in */*) case "$PRG" in /*) ;; *) PRG="$PWD/${PRG#./}" ;; esac ;; esac

if ! runnable "$PRG"; then
    echo "FAIL verify_env_tty: PRG not executable: $PRG" >&2
    echo "verify_env_tty: PASS 0 FAIL 1 SKIP 0"
    exit 1
fi
have_pty=0
# PTY via util-linux script(1) only: BSD/macOS script has
# incompatible flags, so anything else is an honest counted
# SKIP. The probe proves the child really sees a tty on stdout
# before any case is judged against it.
if command -v script >/dev/null 2>&1 \
    && script --version 2>/dev/null | grep -q 'util-linux' \
    && script -qec 'test -t 1' /dev/null </dev/null >/dev/null 2>&1; then
    have_pty=1
fi

tmp="$(mktemp -d)" || { echo "verify_env_tty: PASS 0 FAIL 1 SKIP 0"; exit 1; }
tmp="$(CDPATH= cd -- "$tmp" && pwd)" || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
cd "$tmp" || exit 1

printf 'alpha needle one\nbeta NEEDLE two\ngamma needle three\n' >a.txt
# Config fixtures.
printf '# comment line\n\n--ignore-case\n' >cfg_icase
printf -- '--color=always\n' >cfg_always
printf -- '--color=never\n' >cfg_never
printf -- '--color=auto\n' >cfg_auto
printf -- '--max-count=1\n' >cfg_max1
printf -- '--bogus-flag-xyz\n' >cfg_bad

# PTY runner (in run_pty below): script(1) attaches the
# child's stdout to a PTY; `stty raw -echo` inside kills the
# \r\n translation and echo, stderr/stdin are redirected
# inside so only stdout is the tty, and script -e propagates
# the child's exit code.

esc="$(printf '\033')"
code=0 skipped=0
# run_pipe/run_pty <env-assignments...> -- <args...>
# Env part is passed to env(1) verbatim, e.g. TERM=xterm,
# NO_COLOR=, -u TERM, RIPGREP_CONFIG_PATH=/path.
run_pipe() {
    local envs=()
    while [ "$1" != "--" ]; do envs+=("$1"); shift; done
    shift
    skipped=0
    env "${envs[@]}" "$PRG" "$@" >out 2>err </dev/null; code=$?
}
run_pty() {
    local envs=()
    while [ "$1" != "--" ]; do envs+=("$1"); shift; done
    shift
    if [ "$have_pty" -eq 0 ]; then skipped=1; code=0; : >out; : >err; return; fi
    skipped=0
    local cmd="stty raw -echo 2>/dev/null; exec" a
    for a in "$PRG" "$@"; do cmd="$cmd $(printf '%q' "$a")"; done
    cmd="$cmd 2>$(printf '%q' "$tmp/err") </dev/null"
    env "${envs[@]}" script -qec "$cmd" /dev/null >out </dev/null; code=$?
}
# judge <name> <want-exit> <esc:1|0|-> <err:empty|nonempty|any> [needle:1|0]
judge() {
    local name=$1 want=$2 wesc=$3 werr=$4 wneedle=${5:-1} why=""
    if [ "$skipped" -eq 1 ]; then
        skip=$((skip + 1)); echo "SKIP verify_env_tty/$name: no util-linux script(1) for PTY"; return
    fi
    [ "$code" -eq "$want" ] || why="exit $code want $want"
    if [ "$wesc" = 1 ]; then LC_ALL=C grep -q "$esc" out || why="$why no-ESC"; fi
    if [ "$wesc" = 0 ]; then LC_ALL=C grep -q "$esc" out && why="$why unexpected-ESC"; fi
    if [ "$werr" = empty ] && [ -s err ]; then why="$why stderr-nonempty"; fi
    if [ "$werr" = nonempty ] && [ ! -s err ]; then why="$why stderr-empty"; fi
    if [ "$wneedle" = 1 ]; then grep -qi 'needle' out || why="$why no-needle-in-stdout"; fi
    if [ "$wneedle" = 0 ] && [ -s out ]; then why="$why stdout-nonempty"; fi
    if [ -z "$why" ]; then
        pass=$((pass + 1)); echo "PASS verify_env_tty/$name"
    else
        fail=$((fail + 1)); echo "FAIL verify_env_tty/$name:$why"
        echo "--- stdout ---"; cat -v out; echo "--- stderr ---"; cat -v err; echo "--- end ---"
    fi
}

# --- piped stdout: auto/default always plain -------------------------
run_pipe TERM=xterm -- needle a.txt;                    judge pipe_default_plain 0 0 empty
run_pipe TERM=xterm -- --color=auto needle a.txt;       judge pipe_auto_plain 0 0 empty
run_pipe TERM=xterm NO_COLOR=1 -- --color=auto needle a.txt; judge pipe_auto_no_color 0 0 empty
run_pipe TERM=xterm NO_COLOR= -- --color=auto needle a.txt;  judge pipe_auto_no_color_empty 0 0 empty
run_pipe TERM=dumb -- --color=auto needle a.txt;        judge pipe_auto_term_dumb 0 0 empty
run_pipe -u TERM -- --color=auto needle a.txt;          judge pipe_auto_term_unset 0 0 empty
run_pipe TERM=xterm -- --color=never needle a.txt;      judge pipe_never_plain 0 0 empty

# --- piped stdout: always/ansi override env --------------------------
run_pipe TERM=xterm -- --color=always needle a.txt;     judge pipe_always_esc 0 1 empty
run_pipe TERM=xterm NO_COLOR=1 -- --color=always needle a.txt; judge pipe_always_beats_no_color 0 1 empty
run_pipe TERM=dumb NO_COLOR=1 -- --color=always needle a.txt;  judge pipe_always_beats_dumb 0 1 empty
run_pipe TERM=dumb NO_COLOR= -- --color=ansi needle a.txt;     judge pipe_ansi_beats_env 0 1 empty
run_pipe TERM=xterm -- --color=always --color=never needle a.txt; judge pipe_last_wins_never 0 0 empty
run_pipe TERM=xterm NO_COLOR=1 -- --color=never --color=always needle a.txt; judge pipe_last_wins_always 0 1 empty

# --- PTY stdout: auto colours, suppressors bite ----------------------
run_pty TERM=xterm -- --color=auto needle a.txt;        judge tty_auto_esc 0 1 empty
run_pty TERM=xterm -- needle a.txt;                     judge tty_default_esc 0 1 empty
run_pty TERM=xterm NO_COLOR=1 -- --color=auto needle a.txt; judge tty_auto_no_color_plain 0 0 empty
run_pty TERM=xterm NO_COLOR= -- --color=auto needle a.txt;  judge tty_auto_no_color_empty_plain 0 0 empty
run_pty TERM=xterm NO_COLOR=0 -- --color=auto needle a.txt; judge tty_auto_no_color_zero_plain 0 0 empty
run_pty TERM=dumb -- --color=auto needle a.txt;         judge tty_auto_term_dumb_plain 0 0 empty
run_pty -u TERM -- --color=auto needle a.txt;           judge tty_auto_term_unset_plain 0 0 empty
run_pty TERM= -- --color=auto needle a.txt;             judge tty_auto_term_empty_esc 0 1 empty
run_pty TERM=DUMB -- --color=auto needle a.txt;         judge tty_auto_term_DUMB_esc 0 1 empty
run_pty TERM=xterm -- --color=never needle a.txt;       judge tty_never_plain 0 0 empty
run_pty TERM=dumb NO_COLOR=1 -- --color=always needle a.txt; judge tty_always_beats_env 0 1 empty

# --- RIPGREP_CONFIG_PATH ---------------------------------------------
run_pipe TERM=xterm RIPGREP_CONFIG_PATH="$tmp/cfg_icase" -- NEEDLE a.txt
judge config_ignore_case_applied 0 0 empty
run_pipe TERM=xterm RIPGREP_CONFIG_PATH="$tmp/cfg_always" -- needle a.txt
judge config_color_always_piped_esc 0 1 empty
run_pipe TERM=xterm RIPGREP_CONFIG_PATH="$tmp/cfg_never" -- --color=always needle a.txt
judge config_cli_overrides_never 0 1 empty
run_pipe TERM=xterm RIPGREP_CONFIG_PATH="$tmp/cfg_always" -- --color=never needle a.txt
judge config_cli_overrides_always 0 0 empty
run_pipe TERM=xterm RIPGREP_CONFIG_PATH="$tmp/cfg_max1" -- needle a.txt
if [ "$(wc -l <out | tr -d '[:space:]')" -eq 1 ]; then judge config_max_count_1 0 0 empty
else code=99; judge config_max_count_1 0 0 empty; fi
run_pipe TERM=xterm RIPGREP_CONFIG_PATH="$tmp/cfg_icase" -- --no-config NEEDLE a.txt
# --no-config: NEEDLE matches only the literal uppercase line.
if grep -q 'beta NEEDLE' out && ! grep -q 'alpha' out; then judge config_no_config_ignores 0 0 empty
else code=99; judge config_no_config_ignores 0 0 empty; fi
run_pipe TERM=xterm RIPGREP_CONFIG_PATH="$tmp/no-such-config" -- --no-config needle a.txt
judge config_no_config_missing_ok 0 0 empty
run_pipe TERM=xterm RIPGREP_CONFIG_PATH="$tmp/no-such-config" -- needle a.txt
judge config_missing_exit2 2 - nonempty 0
run_pipe TERM=xterm RIPGREP_CONFIG_PATH= -- needle a.txt
judge config_empty_path_ignored 0 0 empty
run_pipe TERM=xterm RIPGREP_CONFIG_PATH=cfg_icase -- NEEDLE a.txt
judge config_relative_path 0 0 empty
run_pipe TERM=xterm RIPGREP_CONFIG_PATH="$tmp/cfg_bad" -- needle a.txt
judge config_invalid_flag_exit2 2 - nonempty 0
# Config auto + NO_COLOR on a tty: suppressor still wins.
run_pty TERM=xterm NO_COLOR=1 RIPGREP_CONFIG_PATH="$tmp/cfg_auto" -- needle a.txt
judge config_auto_no_color_tty_plain 0 0 empty
run_pty TERM=xterm RIPGREP_CONFIG_PATH="$tmp/cfg_auto" -- needle a.txt
judge config_auto_tty_esc 0 1 empty

echo "verify_env_tty: PASS $pass FAIL $fail SKIP $skip"
[ "$fail" -eq 0 ]
