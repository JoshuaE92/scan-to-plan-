#!/bin/bash
# Mac dev tool: "Play the plan" and "Can it get here?" in 3D, in the made-up mini hospital. Same engines and models as the phone app.
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
cp tools/hospital/plan_viewer.swift "$OUT/main.swift"
A=app/RoomPlanSimple
swiftc -O $A/Planning/PlanFigures.swift $A/Equipment/EquipmentModels.swift $A/Equipment/EquipmentTrip.swift $A/Equipment/Equipment.swift $A/Planning/SourceRetrieval.swift $A/Planning/JobPlanner.swift $A/Planning/CrewSimulation.swift $A/Planning/Router.swift $A/Radiation/HeatMap.swift $A/Rooms/RoomLayout.swift $A/Tags/Tags.swift $A/Rooms/PlanVersions.swift $A/Radiation/RadiationModel.swift $A/Radiation/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/PlanViewer"
[ "$1" = "--build" ] && { cp "$OUT/PlanViewer" "$2"; exit 0; }
exec "$OUT/PlanViewer" "$@"
