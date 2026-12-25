#!/bin/bash
# Mac dev tool: checks the 3D equipment models' sizes against the catalog (RealityKit on macOS)
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
cp tools/tests/equipment_model_selftest.swift "$OUT/main.swift"
A=app/RoomPlanSimple
swiftc $A/Equipment/Equipment.swift $A/Equipment/EquipmentModels.swift $A/Rooms/RoomLayout.swift $A/Tags/Tags.swift $A/Rooms/PlanVersions.swift $A/Radiation/RadiationModel.swift $A/Radiation/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/m"
"$OUT/m"
