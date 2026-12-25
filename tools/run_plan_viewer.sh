#!/bin/bash
# Mac dev tool: "Play the plan" and "Can it get here?" in 3D, in the made-up mini hospital. Same engines and models as the phone app.
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
cp tools/plan_viewer.swift "$OUT/main.swift"
A=RoomPlanExampleApp/RoomPlanSimple
swiftc -O $A/PlanFigures.swift $A/EquipmentModels.swift $A/EquipmentTrip.swift $A/Equipment.swift $A/SourceRetrieval.swift $A/JobPlanner.swift $A/CrewSimulation.swift $A/Router.swift $A/HeatMap.swift $A/RoomLayout.swift $A/Tags.swift $A/PlanVersions.swift $A/RadiationModel.swift $A/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/PlanViewer"
[ "$1" = "--build" ] && { cp "$OUT/PlanViewer" "$2"; exit 0; }
exec "$OUT/PlanViewer" "$@"
