#!/bin/bash
# Mac dev tool: tests the walking collision in RoomLayout.swift
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
cp tools/walk_selftest.swift "$OUT/main.swift"
swiftc -O RoomPlanExampleApp/RoomPlanSimple/RoomLayout.swift RoomPlanExampleApp/RoomPlanSimple/RadiationModel.swift RoomPlanExampleApp/RoomPlanSimple/SurveySimulator.swift RoomPlanExampleApp/RoomPlanSimple/PlanVersions.swift "$OUT/main.swift" -o "$OUT/walk"
"$OUT/walk"
