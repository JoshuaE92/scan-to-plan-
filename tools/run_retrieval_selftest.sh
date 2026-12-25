#!/bin/bash
# Mac dev tool: tests SourceRetrieval.swift (Play the plan: pick up the source, carry it to the container) in the mini hospital.
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
cp tools/retrieval_selftest.swift "$OUT/main.swift"
A=RoomPlanExampleApp/RoomPlanSimple
swiftc -O $A/SourceRetrieval.swift $A/Equipment.swift $A/JobPlanner.swift $A/CrewSimulation.swift $A/Router.swift $A/HeatMap.swift $A/RoomLayout.swift $A/Tags.swift $A/PlanVersions.swift $A/RadiationModel.swift $A/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/retrieval"
exec "$OUT/retrieval" "$@"
