#!/bin/bash
# Compiles RadiationModel.swift together with the self-test and runs it (Mac only, no phone needed).
# Swift only allows top-level code in a file named main.swift, so the test is copied under that name.
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
cp tools/radiation_selftest.swift "$OUT/main.swift"
swiftc -O RoomPlanExampleApp/RoomPlanSimple/RadiationModel.swift "$OUT/main.swift" -o "$OUT/selftest"
"$OUT/selftest"
