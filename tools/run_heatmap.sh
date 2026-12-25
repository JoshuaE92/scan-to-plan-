#!/bin/bash
# Mac dev tool: build heatmap.json for a scan folder with the in-app code. See heatmap_cli.swift.
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
cp tools/heatmap_cli.swift "$OUT/main.swift"
swiftc -O RoomPlanExampleApp/RoomPlanSimple/RadiationModel.swift RoomPlanExampleApp/RoomPlanSimple/SurveySimulator.swift RoomPlanExampleApp/RoomPlanSimple/PlanVersions.swift RoomPlanExampleApp/RoomPlanSimple/HeatMap.swift "$OUT/main.swift" -o "$OUT/heatmap"
"$OUT/heatmap" "$@"
