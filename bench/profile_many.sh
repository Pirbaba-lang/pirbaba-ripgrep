#!/bin/sh
# profile_many.sh -- Step 21 report-only: per-file overhead
# (1000 small file, prg -j1 vs rg -j1, median ms).
set -u
PRG=${PRG:-./pirbaba-ripgrep}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/prg-many.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT
i=1
while [ "$i" -le 1000 ]; do
    printf 'the quick brown fox\nneedle %s\nlazy dog\n' "$i" >"$tmp/f$i.txt"
    i=$((i + 1))
done
now_ms() { echo $(( $(date +%s%N) / 1000000 )); }
med() {
    _label=$1; shift
    "$@" >/dev/null 2>&1
    _times=""
    _r=0
    while [ "$_r" -lt 5 ]; do
        _s=$(now_ms); "$@" >/dev/null 2>&1; _e=$(now_ms)
        _times="$_times $((_e - _s))"; _r=$((_r + 1))
    done
    _m=$(printf '%s\n' $_times | sort -n | awk 'NR == 3 { print }')
    echo "profile_many $_label: ${_m} ms median (times:$_times)"
}
med "prg -j1 needle" "$PRG" -j 1 needle "$tmp"
med "prg auto needle" "$PRG" needle "$tmp"
med "prg -j1 nomatch" "$PRG" -j 1 zzz_no_such "$tmp"
if command -v rg >/dev/null 2>&1; then
    med "rg -j1 needle" rg -j 1 needle "$tmp"
    med "rg auto needle" rg needle "$tmp"
fi
