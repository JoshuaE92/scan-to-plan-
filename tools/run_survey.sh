#!/bin/bash
# Mac dev tool: run the in-app survey simulator on a scan folder. See survey_cli.swift for usage.
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
cp tools/survey_cli.swift "$OUT/main.swift"
swiftc -O RoomPlanExampleApp/RoomPlanSimple/RadiationModel.swift RoomPlanExampleApp/RoomPlanSimple/SurveySimulator.swift RoomPlanExampleApp/RoomPlanSimple/PlanVersions.swift RoomPlanExampleApp/RoomPlanSimple/RoomLayout.swift "$OUT/main.swift" -o "$OUT/survey"
"$OUT/survey" "$@"
