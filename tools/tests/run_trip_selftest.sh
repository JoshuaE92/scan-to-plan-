#!/bin/bash
# Mac dev tool: tests EquipmentTrip.swift ("Can it get here?") in the mini hospital and in simple rooms with known answers.
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
cp tools/tests/trip_selftest.swift "$OUT/main.swift"
A=app/RoomPlanSimple
swiftc -O $A/Equipment/EquipmentTrip.swift $A/Equipment/Equipment.swift $A/Planning/Router.swift $A/Radiation/HeatMap.swift $A/Rooms/RoomLayout.swift $A/Tags/Tags.swift $A/Rooms/PlanVersions.swift $A/Radiation/RadiationModel.swift $A/Radiation/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/trip"
exec "$OUT/trip"
