#!/bin/bash
# Mac dev tool: run the in-app survey simulator on a scan folder. See survey_cli.swift for usage.
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
cp tools/scan/survey_cli.swift "$OUT/main.swift"
swiftc -O app/RoomPlanSimple/Radiation/RadiationModel.swift app/RoomPlanSimple/Radiation/SurveySimulator.swift app/RoomPlanSimple/Rooms/PlanVersions.swift app/RoomPlanSimple/Rooms/RoomLayout.swift "$OUT/main.swift" -o "$OUT/survey"
"$OUT/survey" "$@"
