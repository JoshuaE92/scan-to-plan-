#!/bin/bash
# Mac dev tool: asks the robot every question in many made-up rooms (rooms_selftest.swift). Usage: run_rooms_selftest.sh [rooms] [first seed]
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
cp tools/tests/rooms_selftest.swift "$OUT/main.swift"
A=app/RoomPlanSimple
swiftc -O $A/Rundown/RoomFacts.swift $A/Rundown/RoomQuestions.swift $A/Rundown/GuideSpots.swift $A/Rundown/Presentation.swift $A/Rundown/Training.swift $A/Planning/WhatIf.swift $A/Planning/SourceRetrieval.swift $A/Planning/JobPlanner.swift $A/Planning/CrewSimulation.swift $A/Equipment/Equipment.swift $A/Tags/AutoLabel.swift $A/Tags/Tags.swift $A/Rooms/PlanVersions.swift $A/Tags/KeyframeLookup.swift $A/Rooms/RoomLayout.swift $A/Radiation/HeatMap.swift $A/Planning/Router.swift $A/Radiation/RadiationModel.swift $A/Radiation/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/rooms"
cp "$OUT/rooms" "${ROOMS_BIN:-$OUT/rooms_copy}"
"$OUT/rooms" "$@"
