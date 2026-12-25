#!/bin/bash
# Compiles the radiation + survey code together with the self-test and runs it (Mac only, no phone needed).
# Swift only allows top-level code in a file named main.swift, so the test is copied under that name.
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
cp tools/radiation_selftest.swift "$OUT/main.swift"
swiftc -O RoomPlanExampleApp/RoomPlanSimple/RadiationModel.swift RoomPlanExampleApp/RoomPlanSimple/SurveySimulator.swift RoomPlanExampleApp/RoomPlanSimple/PlanVersions.swift RoomPlanExampleApp/RoomPlanSimple/HeatMap.swift RoomPlanExampleApp/RoomPlanSimple/RoomLayout.swift RoomPlanExampleApp/RoomPlanSimple/Router.swift RoomPlanExampleApp/RoomPlanSimple/Tags.swift "$OUT/main.swift" -o "$OUT/selftest"
"$OUT/selftest"
