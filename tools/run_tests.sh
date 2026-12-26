#!/bin/bash
# Runs every Mac self-test, four at a time. Prints one line per test, and the full output of any that fails.
cd "$(dirname "$0")/.."
one() (
    name=$(basename "$1" .sh); out=$("$1" 2>&1)
    if [ $? -eq 0 ] && ! grep -q "FAIL" <<< "$out"; then echo "pass  $name"; else printf 'FAIL  %s\n%s\n' "$name" "$out"; exit 1; fi
)
export -f one
# The live test makes real connections, and on a very busy Mac those can get stuck: it runs by itself, at the end
ls tools/tests/run_*_selftest.sh | grep -v run_live | xargs -P 4 -I{} bash -c 'one {}'; others=$?
one tools/tests/run_live_selftest.sh && [ $others -eq 0 ] && echo "All tests pass." || { echo "Something failed, see above."; exit 1; }
