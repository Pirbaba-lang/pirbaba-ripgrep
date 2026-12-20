#!/bin/sh
# verify_prlib.sh -- end-to-end proof that pirbaba-ripgrep publishes
# as a reusable prebuilt (.prlib) Pirbaba library and that a separate
# consumer project can add, build and run against it.
#
#   sh scripts/verify_prlib.sh [pirbaba-binary]
#
# The compiler is $1, else $PIRBABA_BIN. CI is the judge: this script
# is meant to run there (publish/add/build all happen in temp dirs;
# the only repo-root writes are the compiler's own .pirbaba-lib*
# scratch files during publish, removed afterwards).
#
# Flow (commands verified against Pirbaba LANGUAGE.md package section
# + tests/run.sh prebuilt block):
#   1. pirbaba publish --prebuilt --registry <tmp>/registry   (repo root)
#   2. assert <tmp>/registry/ripgrep_lib/0.7.0/prebuilt/
#      x86_64-linux-elf-abi1.prlib exists; pirbaba inspect it
#   3. scaffold a temp consumer (pirbaba.toml + src/main.prr) that
#      really calls the library API (glob/ignore/literal/selftest)
#   4. pirbaba add 'ripgrep_lib@^0.7.0' --registry <tmp>/registry
#   5. pirbaba build; assert the build took the prebuilt path
#      ("prebuilt ripgrep_lib 0.7.0" line), not a silent source
#      fallback -- a fallback here is a failure of this proof
#   6. run the consumer; assert output lines and exit code 42
# Prints "PRLIB CONSUMER OK" on success. Any step failing prints the
# captured compiler output (so the CI log shows the reason, e.g. a
# released-compiler limit with this trilingual library surface) and
# exits 1 -- honest failure, never a faked pass.

set -u

BIN=${1:-${PIRBABA_BIN:-}}
if [ -z "$BIN" ]; then
    echo "FAIL verify_prlib: no compiler given (arg 1 or PIRBABA_BIN)" >&2
    exit 1
fi
case "$BIN" in
    /*) ;;
    *) BIN=$(pwd)/$BIN ;;
esac
if [ ! -x "$BIN" ]; then
    echo "FAIL verify_prlib: compiler not executable: $BIN" >&2
    exit 1
fi
# Installed-layout std discovery, same as CI: PIRBABA_HOME = bin dir
# when that dir carries std/. Respect an already-set PIRBABA_HOME.
if [ -z "${PIRBABA_HOME:-}" ] && [ -d "$(dirname "$BIN")/std" ]; then
    PIRBABA_HOME=$(dirname "$BIN")
    export PIRBABA_HOME
fi

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
PKG=ripgrep_lib
VER=0.7.0
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT INT TERM
REG=$TMP/registry
PRLIB=$REG/$PKG/$VER/prebuilt/x86_64-linux-elf-abi1.prlib

fail() {
    echo "FAIL verify_prlib: $1" >&2
    shift
    for f in "$@"; do
        if [ -f "$f" ]; then
            echo "--- $f ---" >&2
            cat "$f" >&2
        fi
    done
    exit 1
}

# Stage the package: publish copies the whole tree, and the repo
# tree carries decl/extern probe modules that make the surface
# prebuilt-ineligible on released Pirbaba. The published package is
# pirbaba.toml + src/lib.prr (+ LICENSE), staged verbatim.
STAGE=$TMP/stage
mkdir -p "$STAGE/src"
cp "$ROOT/pirbaba.toml" "$STAGE/pirbaba.toml"
cp "$ROOT/src/lib.prr" "$STAGE/src/lib.prr"
cp "$ROOT/LICENSE" "$STAGE/LICENSE" 2>/dev/null || true
# Diagnostic: minimal known-good package publish in same env.
mkdir -p "$TMP/mini/src"
printf '[package]\nname = "mini_lib"\nversion = "0.1.0"\nentry = "src/lib.prr"\n' > "$TMP/mini/pirbaba.toml"
printf 'fn mini_answer() -> i64 { return 42; }\nfn mini_greet(s: &str) -> i64 { return s.len(); }\n' > "$TMP/mini/src/lib.prr"
if (cd "$TMP/mini" && "$BIN" publish --prebuilt --registry "$TMP/minireg") >"$TMP/mini.out" 2>&1; then
    echo "DIAG mini publish OK"
else
    echo "DIAG mini publish FAIL"; cat "$TMP/mini.out"
fi
for variant in unsafe recursion mutparam; do
  mkdir -p "$TMP/$variant/src"
  printf '[package]\nname = "%s_lib"\nversion = "0.1.0"\nentry = "src/lib.prr"\n' "$variant" > "$TMP/$variant/pirbaba.toml"
done
printf 'fn vb(s: &str, i: i64) -> i64 { unsafe { return load8(str_ptr(s), i); } }\n' > "$TMP/unsafe/src/lib.prr"
printf 'fn vr(n: i64) -> i64 { if n <= 0 { return 0; } return vr(n - 1) + 1; }\n' > "$TMP/recursion/src/lib.prr"
printf 'fn vm(mut n: i64) -> i64 { n = n + 1; return n; }\n' > "$TMP/mutparam/src/lib.prr"
for variant in unsafe recursion mutparam; do
  if (cd "$TMP/$variant" && "$BIN" publish --prebuilt --registry "$TMP/${variant}reg") >"$TMP/$variant.out" 2>&1; then
    echo "DIAG $variant publish OK"
  else
    echo "DIAG $variant publish FAIL"; cat "$TMP/$variant.out"
  fi
done
mkdir -p "$TMP/manyfn/src"
printf '[package]\nname = "manyfn_lib"\nversion = "0.1.0"\nentry = "src/lib.prr"\n' > "$TMP/manyfn/pirbaba.toml"
i=0; : > "$TMP/manyfn/src/lib.prr"
while [ $i -lt 16 ]; do printf 'fn mf%s(n: i64) -> i64 { return n + %s; }\n' "$i" "$i" >> "$TMP/manyfn/src/lib.prr"; i=$((i+1)); done
if (cd "$TMP/manyfn" && "$BIN" publish --prebuilt --registry "$TMP/manyfnreg") >"$TMP/manyfn.out" 2>&1; then
  echo "DIAG manyfn publish OK"
else
  echo "DIAG manyfn publish FAIL"; cat "$TMP/manyfn.out"
fi
mkdir -p "$TMP/nocomment/src"
cp "$STAGE/pirbaba.toml" "$TMP/nocomment/pirbaba.toml"
grep -v '^//' "$STAGE/src/lib.prr" > "$TMP/nocomment/src/lib.prr"
if (cd "$TMP/nocomment" && "$BIN" publish --prebuilt --registry "$TMP/nocommentreg") >"$TMP/nocomment.out" 2>&1; then
  echo "DIAG nocomment publish OK"
else
  echo "DIAG nocomment publish FAIL"; cat "$TMP/nocomment.out"
fi
for spec in "halfa 17 122" "halfb 17 21" "halfc 232 264"; do
  set -- $spec; vname=$1; lo=$2; hi=$3
  mkdir -p "$TMP/$vname/src"
  printf '[package]\nname = "%s_lib"\nversion = "0.1.0"\nentry = "src/lib.prr"\n' "$vname" > "$TMP/$vname/pirbaba.toml"
  if [ "$vname" = halfb ]; then
    sed -n '17,21p;126,231p' "$STAGE/src/lib.prr" > "$TMP/$vname/src/lib.prr"
  elif [ "$vname" = halfc ]; then
    sed -n '17,21p;232,264p' "$STAGE/src/lib.prr" > "$TMP/$vname/src/lib.prr"
  else
    sed -n "${lo},${hi}p" "$STAGE/src/lib.prr" > "$TMP/$vname/src/lib.prr"
  fi
  if (cd "$TMP/$vname" && "$BIN" publish --prebuilt --registry "$TMP/${vname}reg") >"$TMP/$vname.out" 2>&1; then
    echo "DIAG $vname publish OK"
  else
    echo "DIAG $vname publish FAIL"; cat "$TMP/$vname.out"
  fi
done
mkdir -p "$TMP/noself/src"
printf '[package]\nname = "noself_lib"\nversion = "0.1.0"\nentry = "src/lib.prr"\n' > "$TMP/noself/pirbaba.toml"
sed -n '17,264p' "$STAGE/src/lib.prr" > "$TMP/noself/src/lib.prr"
if (cd "$TMP/noself" && "$BIN" publish --prebuilt --registry "$TMP/noselfreg") >"$TMP/noself.out" 2>&1; then
  echo "DIAG noself publish OK"
else
  echo "DIAG noself publish FAIL"; cat "$TMP/noself.out"
fi
echo "== publish --prebuilt $PKG $VER (registry: $REG)"
if ! (cd "$STAGE" && "$BIN" publish --prebuilt --registry "$REG") \
        >"$TMP/publish.out" 2>&1; then
    fail "publish --prebuilt failed" "$TMP/publish.out"
fi
cat "$TMP/publish.out"

if [ ! -f "$PRLIB" ]; then
    echo "registry tree:" >&2
    find "$REG" -type f | head -50 >&2
    fail "prebuilt artifact missing: $PRLIB" "$TMP/publish.out"
fi
echo "== inspect $PRLIB"
if ! "$BIN" inspect "$PRLIB" >"$TMP/inspect.out" 2>&1; then
    fail "inspect failed" "$TMP/inspect.out"
fi
cat "$TMP/inspect.out"
grep -q '^target=x86_64-linux-elf$' "$TMP/inspect.out" \
    || fail "inspect target is not x86_64-linux-elf" "$TMP/inspect.out"

echo "== consumer project"
mkdir -p "$TMP/consumer/src"
cat >"$TMP/consumer/pirbaba.toml" <<'EOF'
[package]
name = "prlib_consumer"
version = "0.1.0"
entry = "src/main.prr"
output = "prlib_consumer"
EOF
cat >"$TMP/consumer/src/main.prr" <<'EOF'
// Temp consumer generated by scripts/verify_prlib.sh: proves the
// published ripgrep_lib package API works from another project.
// Prints one "name:value" line per call; exit 42 = all as expected.
byabohar alloc;
byabohar io;
byabohar string;
byabohar ripgrep_lib;

onirapod kaj prlib_consumer_asol() -> songkhya {
    dhoro bodlano truti: songkhya = 0;

    dhoro g: songkhya = rg_glob_match("*.prr", "main.prr");
    dhoro a1: songkhya = chhapao("glob:");
    dhoro a2: songkhya = songkhya_chhapao(g);
    dhoro a3: songkhya = chhapao_line("");
    jodi g != 1 { truti = truti + 1; }

    dhoro ig: songkhya = upekkha_mile("*.log", "build/app.log", 0);
    dhoro b1: songkhya = chhapao("ignore:");
    dhoro b2: songkhya = songkhya_chhapao(ig);
    dhoro b3: songkhya = chhapao_line("");
    jodi ig != 1 { truti = truti + 1; }

    dhoro lit: songkhya = khonjo_literal("hello ripgrep world", "ripgrep", 0);
    dhoro c1: songkhya = chhapao("literal:");
    dhoro c2: songkhya = songkhya_chhapao(lit);
    dhoro c3: songkhya = chhapao_line("");
    jodi lit != 6 { truti = truti + 1; }

    dhoro has: songkhya = rg_literal_contains("hello ripgrep world", "ripgrep", 0);
    dhoro d1: songkhya = chhapao("contains:");
    dhoro d2: songkhya = songkhya_chhapao(has);
    dhoro d3: songkhya = chhapao_line("");
    jodi has != 1 { truti = truti + 1; }

    dhoro st: songkhya = lib_selftest();
    dhoro e1: songkhya = chhapao("selftest:");
    dhoro e2: songkhya = songkhya_chhapao(st);
    dhoro e3: songkhya = chhapao_line("");
    jodi st != 1 { truti = truti + 1; }

    jodi truti == 0 { ferot 42; }
    ferot 1;
}

kaj mul() -> songkhya {
    onirapod { ferot prlib_consumer_asol(); }
}
EOF

echo "== add $PKG@^$VER"
if ! (cd "$TMP/consumer" && "$BIN" add "$PKG@^$VER" --registry "$REG") \
        >"$TMP/add.out" 2>&1; then
    fail "add failed" "$TMP/add.out"
fi
cat "$TMP/add.out"

echo "== build consumer"
if ! (cd "$TMP/consumer" && "$BIN" build) >"$TMP/build.out" 2>&1; then
    fail "consumer build failed" "$TMP/build.out"
fi
cat "$TMP/build.out"
if ! grep -q "^prebuilt $PKG $VER" "$TMP/build.out"; then
    fail "build did not take the prebuilt path (source fallback?)" \
        "$TMP/build.out" "$TMP/add.out"
fi

echo "== run consumer"
"$TMP/consumer/prlib_consumer" >"$TMP/run.out" 2>&1
rc=$?
cat "$TMP/run.out"
if [ "$rc" != 42 ]; then
    fail "consumer exit code $rc, expected 42" "$TMP/run.out"
fi
for want in 'glob:1' 'ignore:1' 'literal:6' 'contains:1' 'selftest:1'; do
    grep -qx "$want" "$TMP/run.out" \
        || fail "consumer output missing line: $want" "$TMP/run.out"
done

echo "PRLIB CONSUMER OK"
