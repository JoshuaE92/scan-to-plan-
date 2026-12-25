#!/bin/bash
# Mac dev tool: tests CrewSimulation.swift (Play the plan: crew, dose, swaps, waiting spot).
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
cp tools/tests/crew_selftest.swift "$OUT/main.swift"
A=app/RoomPlanSimple
swiftc -O $A/Planning/CrewSimulation.swift $A/Planning/Router.swift $A/Radiation/HeatMap.swift $A/Rooms/RoomLayout.swift $A/Tags/Tags.swift $A/Rooms/PlanVersions.swift $A/Radiation/RadiationModel.swift $A/Radiation/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/crew"
"$OUT/crew" "$@"
