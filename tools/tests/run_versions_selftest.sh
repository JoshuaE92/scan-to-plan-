#!/bin/bash
# Mac dev tool: tests PlanVersions.swift (Finish makes a complete copy; opening a finished plan changes none of its files)
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
cp tools/tests/versions_selftest.swift "$OUT/main.swift"
A=app/RoomPlanSimple
swiftc -O $A/Rooms/PlanVersions.swift $A/Rooms/TrainingLibrary.swift $A/Rundown/RoomFacts.swift $A/Tags/AutoLabel.swift $A/Tags/Tags.swift $A/Equipment/Equipment.swift $A/Tags/KeyframeLookup.swift $A/Rooms/RoomLayout.swift $A/Radiation/HeatMap.swift $A/Planning/Router.swift $A/Radiation/RadiationModel.swift $A/Radiation/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/v"
"$OUT/v"
