#!/bin/bash
# Mac dev tool: tests SurfaceHint.swift (what to say while looking for a surface)
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
cp tools/tests/surfacehint_selftest.swift "$OUT/main.swift"
swiftc app/RoomPlanSimple/Workspace/SurfaceHint.swift "$OUT/main.swift" -o "$OUT/t"
"$OUT/t"
