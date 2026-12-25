#!/bin/bash
# Mac dev tool: tests LiveShare.swift and LiveSession.swift, with a real host and real guests on this Mac (about 20 s)
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
cp tools/live_selftest.swift "$OUT/main.swift"
A=RoomPlanExampleApp/RoomPlanSimple
swiftc -O $A/LiveShare.swift $A/LiveSession.swift $A/PlanVersions.swift $A/Tags.swift $A/Equipment.swift $A/RoomLayout.swift $A/Router.swift $A/HeatMap.swift $A/RadiationModel.swift $A/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/l"
"$OUT/l"
