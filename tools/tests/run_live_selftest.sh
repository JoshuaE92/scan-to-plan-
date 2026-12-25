#!/bin/bash
# Mac dev tool: tests LiveShare.swift and LiveSession.swift, with a real host and real guests on this Mac (about 40 s)
set -e
cd "$(dirname "$0")/../.."
# Always the same place: the Mac's firewall asks about every program it doesn't know, and holds up the connection meanwhile
OUT="${TMPDIR:-/tmp}/scan2plan_live_selftest"
mkdir -p "$OUT"
cp tools/tests/live_selftest.swift "$OUT/main.swift"
A=app/RoomPlanSimple
swiftc -O -D LIVE_TEST $A/Live/LiveShare.swift $A/Live/LiveSession.swift $A/Rooms/PlanVersions.swift $A/Tags/Tags.swift $A/Equipment/Equipment.swift $A/Rooms/RoomLayout.swift $A/Planning/Router.swift $A/Radiation/HeatMap.swift $A/Radiation/RadiationModel.swift $A/Radiation/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/live_selftest"
"$OUT/live_selftest"
