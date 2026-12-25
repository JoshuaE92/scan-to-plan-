#!/bin/bash
# Mac dev tool: tests CrewSimulation.swift (Play the plan: crew, dose, swaps, waiting spot).
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
cp tools/crew_selftest.swift "$OUT/main.swift"
A=RoomPlanExampleApp/RoomPlanSimple
swiftc -O $A/CrewSimulation.swift $A/Router.swift $A/HeatMap.swift $A/RoomLayout.swift $A/Tags.swift $A/PlanVersions.swift $A/RadiationModel.swift $A/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/crew"
"$OUT/crew" "$@"
