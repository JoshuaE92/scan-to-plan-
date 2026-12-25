#!/bin/bash
# Mac dev tool: tests KeyframeLookup (which scan photo shows a point). Optional: <scan_folder> x y z
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
cp tools/tests/keyframe_selftest.swift "$OUT/main.swift"
swiftc -O app/RoomPlanSimple/Tags/KeyframeLookup.swift app/RoomPlanSimple/Rooms/RoomLayout.swift app/RoomPlanSimple/Radiation/RadiationModel.swift app/RoomPlanSimple/Radiation/SurveySimulator.swift app/RoomPlanSimple/Rooms/PlanVersions.swift "$OUT/main.swift" -o "$OUT/kf"
"$OUT/kf" "$@"
