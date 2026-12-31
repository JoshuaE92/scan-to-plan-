#!/bin/bash
# Mac dev tool: tests Lead the team (TeamStatus, CrewOrders, Mission, LeadSession).
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
cp tools/tests/lead_selftest.swift "$OUT/main.swift"
A=app/RoomPlanSimple
swiftc -O \
    $A/Rundown/TeamStatus.swift \
    $A/Rundown/CrewOrders.swift \
    $A/Rundown/Mission.swift \
    $A/Rundown/TeamFacts.swift \
    $A/Rundown/LeadSession.swift \
    $A/Radiation/RadiationModel.swift \
    $A/Radiation/SurveySimulator.swift \
    $A/Rooms/RoomLayout.swift \
    $A/Rooms/PlanVersions.swift \
    "$OUT/main.swift" -o "$OUT/lead"
"$OUT/lead" "$@"
