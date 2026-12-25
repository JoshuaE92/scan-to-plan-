#!/bin/bash
# Mac dev tool: tests Equipment.swift (catalog, footprints, fit checks, save/load). Optional: <scan_folder>
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
cp tools/equipment_selftest.swift "$OUT/main.swift"
A=RoomPlanExampleApp/RoomPlanSimple
swiftc -O $A/Equipment.swift $A/RoomLayout.swift $A/Tags.swift $A/PlanVersions.swift $A/RadiationModel.swift $A/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/eq"
"$OUT/eq" "$@"
