#!/bin/bash
# Mac dev tool: plan the default route on a scan folder. See route_cli.swift for usage.
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
cp tools/scan/route_cli.swift "$OUT/main.swift"
swiftc -O app/RoomPlanSimple/Radiation/RadiationModel.swift app/RoomPlanSimple/Radiation/SurveySimulator.swift app/RoomPlanSimple/Rooms/PlanVersions.swift app/RoomPlanSimple/Radiation/HeatMap.swift app/RoomPlanSimple/Rooms/RoomLayout.swift app/RoomPlanSimple/Planning/Router.swift app/RoomPlanSimple/Tags/Tags.swift "$OUT/main.swift" -o "$OUT/route"
"$OUT/route" "$@"
