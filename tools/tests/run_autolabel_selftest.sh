#!/bin/bash
# Mac dev tool: tests AutoLabel.swift (suggest, keep / rename / reject, remembered after a restart)
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
cp tools/tests/autolabel_selftest.swift "$OUT/main.swift"
A=app/RoomPlanSimple
swiftc -O $A/Tags/AutoLabel.swift $A/Tags/Tags.swift $A/Rooms/PlanVersions.swift $A/Radiation/SurveySimulator.swift $A/Radiation/RadiationModel.swift "$OUT/main.swift" -o "$OUT/a"
"$OUT/a"
