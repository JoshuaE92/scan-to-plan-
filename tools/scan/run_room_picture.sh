#!/bin/bash
# Mac dev tool: draws a room's list picture with the in-app code. See room_picture_cli.swift.
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
cp tools/scan/room_picture_cli.swift "$OUT/main.swift"
A=app/RoomPlanSimple
swiftc -O $A/Rooms/RoomPicture.swift $A/Rooms/PlanVersions.swift $A/Rundown/RoomFacts.swift $A/Tags/AutoLabel.swift $A/Tags/Tags.swift $A/Equipment/Equipment.swift $A/Tags/KeyframeLookup.swift $A/Rooms/RoomLayout.swift $A/Radiation/HeatMap.swift $A/Planning/Router.swift $A/Radiation/RadiationModel.swift $A/Radiation/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/p"
"$OUT/p" "$@"
