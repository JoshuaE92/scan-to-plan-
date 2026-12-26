#!/bin/bash
# Mac dev tool: tests DoseAlarm.swift (when Walkthrough buzzes, how long you can stay)
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
cp tools/tests/alarm_selftest.swift "$OUT/main.swift"
swiftc -O app/RoomPlanSimple/Planning/DoseAlarm.swift "$OUT/main.swift" -o "$OUT/alarm"
exec "$OUT/alarm"
