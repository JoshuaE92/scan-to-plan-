#!/bin/bash
# Mac dev tool. See robot_selftest.swift.
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
cp tools/robot_selftest.swift "$OUT/main.swift"
A=RoomPlanExampleApp/RoomPlanSimple
swiftc -O $A/RobotSurvey.swift $A/NextFlight.swift $A/HeatMap.swift $A/RoomLayout.swift $A/RadiationModel.swift $A/SurveySimulator.swift $A/PlanVersions.swift "$OUT/main.swift" -o "$OUT/run"
"$OUT/run" "$@"
