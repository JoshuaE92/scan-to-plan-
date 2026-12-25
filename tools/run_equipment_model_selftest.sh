#!/bin/bash
# Mac dev tool: checks the 3D equipment models' sizes against the catalog (RealityKit on macOS)
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
cp tools/equipment_model_selftest.swift "$OUT/main.swift"
A=RoomPlanExampleApp/RoomPlanSimple
swiftc $A/Equipment.swift $A/EquipmentModels.swift $A/RoomLayout.swift $A/Tags.swift $A/PlanVersions.swift $A/RadiationModel.swift $A/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/m"
"$OUT/m"
