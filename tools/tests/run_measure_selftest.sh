#!/bin/bash
# Mac dev tool: tests Measure.swift (ray → scanned surface, distances). Optional: <scan_folder>
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
cp tools/tests/measure_selftest.swift "$OUT/main.swift"
A=app/RoomPlanSimple
swiftc -O $A/Workspace/Measure.swift $A/Rooms/RoomLayout.swift $A/Tags/Tags.swift $A/Rooms/PlanVersions.swift $A/Radiation/RadiationModel.swift $A/Radiation/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/m"
"$OUT/m" "$@"
