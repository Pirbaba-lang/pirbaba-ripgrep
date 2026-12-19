#!/bin/sh
# Compile-check each src module standalone (wrapper with mul) in CI.
# $1 = pirbaba binary. Prints PASS/FAIL per module, exits 1 if any fail.
set -u
BIN=${1:-pirbaba}
fail=0
for f in src/*.prr; do
  name=$(basename "$f" .prr)
  [ "$name" = "main" ] && continue
  printf 'byabohar alloc;\nbyabohar io;\nbyabohar string;\nbyabohar %s;\nkaj mul() -> songkhya { ferot 42; }\n' "$name" > src/zz_check.prr
  if PIRBABA_HOME="${PIRBABA_HOME:-}" "$BIN" build src/zz_check.prr /tmp/zz_check_bin > /tmp/zz_out.txt 2>&1; then
    echo "PASS $name"
  else
    echo "FAIL $name"
    head -5 /tmp/zz_out.txt
    fail=1
  fi
done
rm -f src/zz_check.prr
exit $fail
