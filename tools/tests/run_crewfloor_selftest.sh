#!/bin/bash
# Mac dev tool: tests where a teammate stands and walks (CrewFloor.swift), and the round diary (PlayLog.swift).
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
cp tools/tests/crewfloor_selftest.swift "$OUT/main.swift"
A=app/RoomPlanSimple
swiftc -O $A/Rundown/CrewFloor.swift $A/Rundown/PlayLog.swift $A/Planning/Router.swift $A/Radiation/HeatMap.swift $A/Tags/Tags.swift $A/Rooms/RoomLayout.swift $A/Rooms/PlanVersions.swift $A/Radiation/RadiationModel.swift $A/Radiation/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/floor"
"$OUT/floor"
