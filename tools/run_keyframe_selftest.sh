#!/bin/bash
# Mac dev tool: tests KeyframeLookup (which scan photo shows a point). Optional: <scan_folder> x y z
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
cp tools/keyframe_selftest.swift "$OUT/main.swift"
swiftc -O RoomPlanExampleApp/RoomPlanSimple/KeyframeLookup.swift RoomPlanExampleApp/RoomPlanSimple/RoomLayout.swift RoomPlanExampleApp/RoomPlanSimple/RadiationModel.swift RoomPlanExampleApp/RoomPlanSimple/SurveySimulator.swift RoomPlanExampleApp/RoomPlanSimple/PlanVersions.swift "$OUT/main.swift" -o "$OUT/kf"
"$OUT/kf" "$@"
