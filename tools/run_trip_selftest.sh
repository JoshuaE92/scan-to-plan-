#!/bin/bash
# Mac dev tool: tests EquipmentTrip.swift ("Can it get here?") in the mini hospital and in simple rooms with known answers.
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
cp tools/trip_selftest.swift "$OUT/main.swift"
A=RoomPlanExampleApp/RoomPlanSimple
swiftc -O $A/EquipmentTrip.swift $A/Equipment.swift $A/Router.swift $A/HeatMap.swift $A/RoomLayout.swift $A/Tags.swift $A/PlanVersions.swift $A/RadiationModel.swift $A/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/trip"
exec "$OUT/trip"
