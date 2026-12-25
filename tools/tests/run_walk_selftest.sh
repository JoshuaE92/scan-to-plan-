#!/bin/bash
# Mac dev tool: tests the walking collision in RoomLayout.swift
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
cp tools/tests/walk_selftest.swift "$OUT/main.swift"
swiftc -O app/RoomPlanSimple/Rooms/RoomLayout.swift app/RoomPlanSimple/Radiation/RadiationModel.swift app/RoomPlanSimple/Radiation/SurveySimulator.swift app/RoomPlanSimple/Rooms/PlanVersions.swift "$OUT/main.swift" -o "$OUT/walk"
"$OUT/walk"
