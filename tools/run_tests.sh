#!/bin/bash
# Runs every Mac self-test, four at a time. Prints one line per test, and the full output of any that fails.
cd "$(dirname "$0")/.."
one() {
    name=$(basename "$1" .sh); out=$("$1" 2>&1)
    if [ $? -eq 0 ] && ! grep -q "FAIL" <<< "$out"; then echo "pass  $name"; else printf 'FAIL  %s\n%s\n' "$name" "$out"; exit 1; fi
}
export -f one
ls tools/tests/run_*_selftest.sh | xargs -P 4 -I{} bash -c 'one {}' && echo "All tests pass." || { echo "Something failed, see above."; exit 1; }
