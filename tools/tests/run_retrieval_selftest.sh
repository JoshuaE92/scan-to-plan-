#!/bin/bash
# Mac dev tool: tests SourceRetrieval.swift (Play the plan: pick up the source, carry it to the container) in the mini hospital.
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
cp tools/tests/retrieval_selftest.swift "$OUT/main.swift"
A=app/RoomPlanSimple
swiftc -O $A/Planning/SourceRetrieval.swift $A/Planning/WhatIf.swift $A/Planning/Lesson.swift $A/Equipment/Equipment.swift $A/Planning/JobPlanner.swift $A/Planning/CrewSimulation.swift $A/Planning/Router.swift $A/Radiation/HeatMap.swift $A/Rooms/RoomLayout.swift $A/Tags/Tags.swift $A/Rooms/PlanVersions.swift $A/Radiation/RadiationModel.swift $A/Radiation/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/retrieval"
exec "$OUT/retrieval" "$@"
