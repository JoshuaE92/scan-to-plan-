#!/bin/bash
# Mac dev tool: draws a room's list picture with the in-app code. See room_picture_cli.swift.
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
cp tools/room_picture_cli.swift "$OUT/main.swift"
A=RoomPlanExampleApp/RoomPlanSimple
swiftc -O $A/RoomPicture.swift $A/PlanVersions.swift $A/RoomFacts.swift $A/AutoLabel.swift $A/Tags.swift $A/Equipment.swift $A/KeyframeLookup.swift $A/RoomLayout.swift $A/HeatMap.swift $A/Router.swift $A/RadiationModel.swift $A/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/p"
"$OUT/p" "$@"
