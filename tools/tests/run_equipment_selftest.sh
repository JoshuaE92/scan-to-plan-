#!/bin/bash
# Mac dev tool: tests Equipment.swift (catalog, footprints, fit checks, save/load). Optional: <scan_folder>
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
cp tools/tests/equipment_selftest.swift "$OUT/main.swift"
A=app/RoomPlanSimple
swiftc -O $A/Equipment/Equipment.swift $A/Rooms/RoomLayout.swift $A/Tags/Tags.swift $A/Rooms/PlanVersions.swift $A/Radiation/RadiationModel.swift $A/Radiation/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/eq"
"$OUT/eq" "$@"
