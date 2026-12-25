#!/bin/bash
# Compiles the radiation + survey code together with the self-test and runs it (Mac only, no phone needed).
# Swift only allows top-level code in a file named main.swift, so the test is copied under that name.
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
cp tools/tests/radiation_selftest.swift "$OUT/main.swift"
swiftc -O app/RoomPlanSimple/Radiation/RadiationModel.swift app/RoomPlanSimple/Radiation/SurveySimulator.swift app/RoomPlanSimple/Rooms/PlanVersions.swift app/RoomPlanSimple/Radiation/HeatMap.swift app/RoomPlanSimple/Rooms/RoomLayout.swift app/RoomPlanSimple/Planning/Router.swift app/RoomPlanSimple/Tags/Tags.swift "$OUT/main.swift" -o "$OUT/selftest"
"$OUT/selftest"
