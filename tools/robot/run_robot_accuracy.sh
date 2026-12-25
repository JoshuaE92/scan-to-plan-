#!/bin/bash
# Mac dev tool. See robot_accuracy.swift.
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
cp tools/robot/robot_accuracy.swift "$OUT/main.swift"
A=app/RoomPlanSimple
swiftc -O $A/RobotSurvey/RobotSurvey.swift $A/Radiation/HeatMap.swift $A/Rooms/RoomLayout.swift $A/Radiation/RadiationModel.swift $A/Radiation/SurveySimulator.swift $A/Rooms/PlanVersions.swift "$OUT/main.swift" -o "$OUT/run"
"$OUT/run" "$@"
