#!/bin/bash
# Mac dev tool: tests Measure.swift (ray → scanned surface, distances). Optional: <scan_folder>
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
cp tools/measure_selftest.swift "$OUT/main.swift"
A=RoomPlanExampleApp/RoomPlanSimple
swiftc -O $A/Measure.swift $A/RoomLayout.swift $A/Tags.swift $A/PlanVersions.swift $A/RadiationModel.swift $A/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/m"
"$OUT/m" "$@"
