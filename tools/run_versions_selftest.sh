#!/bin/bash
# Mac dev tool: tests PlanVersions.swift (Finish makes a complete copy; opening a finished plan changes none of its files)
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
cp tools/versions_selftest.swift "$OUT/main.swift"
A=RoomPlanExampleApp/RoomPlanSimple
swiftc -O $A/PlanVersions.swift $A/RoomFacts.swift $A/AutoLabel.swift $A/Tags.swift $A/Equipment.swift $A/KeyframeLookup.swift $A/RoomLayout.swift $A/HeatMap.swift $A/Router.swift $A/RadiationModel.swift $A/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/v"
"$OUT/v"
