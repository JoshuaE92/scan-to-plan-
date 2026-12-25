#!/bin/bash
# Mac dev tool: tests JobPlanner.swift (Play the plan: tries the ways to do a job with the materials you have).
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
cp tools/tests/job_selftest.swift "$OUT/main.swift"
A=app/RoomPlanSimple
swiftc -O $A/Planning/JobPlanner.swift $A/Planning/CrewSimulation.swift $A/Planning/Router.swift $A/Radiation/HeatMap.swift $A/Rooms/RoomLayout.swift $A/Tags/Tags.swift $A/Rooms/PlanVersions.swift $A/Radiation/RadiationModel.swift $A/Radiation/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/job"
"$OUT/job" "$@"
