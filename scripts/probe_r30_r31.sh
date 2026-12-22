#!/bin/sh
# probe_r30_r31.sh -- report-only CI proof attempt for removing the
# R30 exact-mask and R31 compact-entry workarounds on the pinned
# compiler. Exit 0 either way: the printed PROBE lines are the
# evidence; a FAIL keeps the workaround, honestly.
#   sh scripts/probe_r30_r31.sh "$PIRBABA_BIN"
set -u
BIN=${1:-${PIRBABA_BIN:-}}
if [ -z "$BIN" ] || [ ! -x "$BIN" ]; then
    echo "PROBE R30 FAIL no compiler"
    echo "PROBE R31 FAIL no compiler"
    exit 0
fi
case "$BIN" in /*) ;; *) BIN=$(pwd)/$BIN ;; esac
if [ -z "${PIRBABA_HOME:-}" ] && [ -d "$(dirname "$BIN")/std" ]; then
    PIRBABA_HOME=$(dirname "$BIN"); export PIRBABA_HOME
fi
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT INT TERM

# R30: classic SWAR haszero mask needs (0 - ones) to wrap, and the
# multiply count trick needs ones*ones to wrap. Exit 42 = both wrap.
cat >"$TMP/r30.prr" <<'EOF'
byabohar alloc;
byabohar io;
byabohar string;
onirapod kaj mul() -> songkhya {
    dhoro ones: osongkhya64 = 72340172838076673;
    dhoro highs: osongkhya64 = ones * rupantor::<osongkhya64>(128);
    dhoro x: osongkhya64 = 0;
    dhoro mask: osongkhya64 = (x - ones) & (x ^ rupantor::<osongkhya64>(0 - 1)) & highs;
    jodi mask != highs { ferot 1; }
    dhoro namano: osongkhya64 = (mask >> 7) & ones;
    dhoro gun: osongkhya64 = namano * ones;
    jodi (gun >> 56) != 8 { ferot 2; }
    ferot 42;
}
EOF
if (cd "$TMP" && timeout 60 "$BIN" build r30.prr r30probe) >"$TMP/r30build.out" 2>&1; then
    timeout 10 "$TMP/r30probe" >"$TMP/r30run.out" 2>&1; rc=$?
    if [ "$rc" = 42 ]; then
        echo "PROBE R30 PASS classic-mask+multiply wrap (exit 42)"
    else
        echo "PROBE R30 FAIL run exit $rc (trap/wrong: workaround stays)"
        cat "$TMP/r30run.out"
    fi
else
    echo "PROBE R30 FAIL build rejected (workaround stays)"
    cat "$TMP/r30build.out"
fi

# R31: publish --prebuilt on the full facade entry with sibling
# module imports (ripgrep_lib + glob/ignore/literal/line/rx_engine/
# memchr_scan/iobuf), not the compact subset. PASS = partition
# accepts larger sibling-importing entries on this compiler.
STAGE=$TMP/stage; mkdir -p "$STAGE/src"
printf '[package]\nname = "ripgrep_lib"\nversion = "0.15.1"\nentry = "src/lib.prr"\n' >"$STAGE/pirbaba.toml"
cat >"$STAGE/src/lib.prr" <<'EOF'
byabohar alloc;
byabohar io;
byabohar string;
byabohar ripgrep_lib;
onirapod kaj rg_probe_regex(text: &lekha, pat: &lekha, icase: songkhya) -> songkhya {
    ferot rg_regex_search(text, pat, icase);
}
EOF
for m in ripgrep_lib glob ignore literal line rx_engine memchr_scan iobuf; do
    cp "$ROOT/src/$m.prr" "$STAGE/src/$m.prr"
done
if (cd "$STAGE" && timeout 120 "$BIN" publish --prebuilt --registry "$TMP/registry") \
        >"$TMP/r31.out" 2>&1; then
    if [ -f "$TMP/registry/ripgrep_lib/0.15.1/prebuilt/x86_64-linux-elf-abi1.prlib" ]; then
        echo "PROBE R31 PASS facade sibling-import prebuilt published"
    else
        echo "PROBE R31 FAIL publish ok but artifact missing (workaround stays)"
        cat "$TMP/r31.out"; find "$TMP/registry" -type f | head -20
    fi
else
    echo "PROBE R31 FAIL facade prebuilt rejected (workaround stays)"
    cat "$TMP/r31.out"
fi
exit 0
