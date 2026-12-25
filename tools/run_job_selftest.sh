#!/bin/bash
# Mac dev tool: tests JobPlanner.swift (Play the plan: tries the ways to do a job with the materials you have).
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
cp tools/job_selftest.swift "$OUT/main.swift"
A=RoomPlanExampleApp/RoomPlanSimple
swiftc -O $A/JobPlanner.swift $A/CrewSimulation.swift $A/Router.swift $A/HeatMap.swift $A/RoomLayout.swift $A/Tags.swift $A/PlanVersions.swift $A/RadiationModel.swift $A/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/job"
"$OUT/job" "$@"
