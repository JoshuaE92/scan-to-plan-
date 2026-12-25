#!/bin/bash
# Mac dev tool: tests RoomFacts.swift. With a scan folder, prints that scan's fact sheet instead.
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
cp tools/facts_selftest.swift "$OUT/main.swift"
A=RoomPlanExampleApp/RoomPlanSimple
swiftc -O $A/RoomFacts.swift $A/AutoLabel.swift $A/Tags.swift $A/PlanVersions.swift $A/KeyframeLookup.swift $A/RoomLayout.swift $A/HeatMap.swift $A/Router.swift $A/RadiationModel.swift $A/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/f"
"$OUT/f" "$@"
