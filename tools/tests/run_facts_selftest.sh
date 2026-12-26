#!/bin/bash
# Mac dev tool: tests RoomFacts.swift. With a scan folder, prints that scan's fact sheet instead.
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
cp tools/tests/facts_selftest.swift "$OUT/main.swift"
A=app/RoomPlanSimple
swiftc -O $A/Rundown/RoomFacts.swift $A/Rundown/RoomQuestions.swift $A/Tags/AutoLabel.swift $A/Tags/Tags.swift $A/Equipment/Equipment.swift $A/Rooms/PlanVersions.swift $A/Tags/KeyframeLookup.swift $A/Rooms/RoomLayout.swift $A/Radiation/HeatMap.swift $A/Planning/Router.swift $A/Radiation/RadiationModel.swift $A/Radiation/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/f"
"$OUT/f" "$@"
