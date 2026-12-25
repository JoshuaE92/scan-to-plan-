#!/bin/bash
# Mac dev tool: plan the default route on a scan folder. See route_cli.swift for usage.
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
cp tools/route_cli.swift "$OUT/main.swift"
swiftc -O RoomPlanExampleApp/RoomPlanSimple/RadiationModel.swift RoomPlanExampleApp/RoomPlanSimple/SurveySimulator.swift RoomPlanExampleApp/RoomPlanSimple/PlanVersions.swift RoomPlanExampleApp/RoomPlanSimple/HeatMap.swift RoomPlanExampleApp/RoomPlanSimple/RoomLayout.swift RoomPlanExampleApp/RoomPlanSimple/Router.swift RoomPlanExampleApp/RoomPlanSimple/Tags.swift "$OUT/main.swift" -o "$OUT/route"
"$OUT/route" "$@"
