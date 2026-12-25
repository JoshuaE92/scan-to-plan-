#!/bin/bash
# Mac dev tool: tests AutoLabel.swift (suggest, keep / rename / reject, remembered after a restart)
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
cp tools/autolabel_selftest.swift "$OUT/main.swift"
A=RoomPlanExampleApp/RoomPlanSimple
swiftc -O $A/AutoLabel.swift $A/Tags.swift $A/PlanVersions.swift "$OUT/main.swift" -o "$OUT/a"
"$OUT/a"
