#!/bin/bash
# Mac dev tool: build heatmap.json for a scan folder with the in-app code. See heatmap_cli.swift.
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
cp tools/scan/heatmap_cli.swift "$OUT/main.swift"
swiftc -O app/RoomPlanSimple/Radiation/RadiationModel.swift app/RoomPlanSimple/Radiation/SurveySimulator.swift app/RoomPlanSimple/Rooms/PlanVersions.swift app/RoomPlanSimple/Radiation/HeatMap.swift "$OUT/main.swift" -o "$OUT/heatmap"
"$OUT/heatmap" "$@"
