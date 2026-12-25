#!/bin/bash
# Mac dev tool: tests LiveShare.swift and LiveSession.swift, with a real host and real guests on this Mac (about 40 s)
set -e
cd "$(dirname "$0")/.."
# Always the same place: the Mac's firewall asks about every program it doesn't know, and holds up the connection meanwhile
OUT="${TMPDIR:-/tmp}/scan2plan_live_selftest"
mkdir -p "$OUT"
cp tools/live_selftest.swift "$OUT/main.swift"
A=RoomPlanExampleApp/RoomPlanSimple
swiftc -O -D LIVE_TEST $A/LiveShare.swift $A/LiveSession.swift $A/PlanVersions.swift $A/Tags.swift $A/Equipment.swift $A/RoomLayout.swift $A/Router.swift $A/HeatMap.swift $A/RadiationModel.swift $A/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/live_selftest"
"$OUT/live_selftest"
