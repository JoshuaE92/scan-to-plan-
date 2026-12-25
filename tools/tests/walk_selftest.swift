// Mac test for walking collision (RoomLayout.walk). Run: tools/tests/run_walk_selftest.sh
import Foundation
import simd

var failed = 0
func check(_ name: String, _ ok: Bool) { print(ok ? "PASS" : "FAIL", name); if !ok { failed += 1 } }

// A 4 x 4 m room (x 0..4, z 0..4) with a 1 m wide door in the wall z = 4, centered at x = 2.
var room = RoomLayout()
room.walls = [Segment2D(a: [0, 0], b: [4, 0]), Segment2D(a: [4, 0], b: [4, 4]),
              Segment2D(a: [4, 4], b: [0, 4]), Segment2D(a: [0, 4], b: [0, 0])]
room.passages = [Segment2D(a: [1.5, 4], b: [2.5, 4])]
room.gaps = room.passages
room.objects = [Footprint2D(center: [1, 1], axisX: [1, 0], axisZ: [0, 1], halfWidth: 0.3, halfDepth: 0.3)]
let b = room.blockingSegments()
let r = RoomLayout.walkerRadius

// 1. Walking at a wall stops at radius distance
let hit = RoomLayout.walk(from: [3, 2], by: [2, 0], blockers: b)
check("stops at the east wall (x = 4 - r)", abs(hit.x - (4 - r)) < 0.01 && abs(hit.y - 2) < 0.01)

// 2. A huge move can't tunnel through a thin wall
let big = RoomLayout.walk(from: [3, 2], by: [50, 0], blockers: b)
check("no tunneling on a 50 m move", big.x < 4.0)

// 3. Diagonal into a wall slides along it
let slide = RoomLayout.walk(from: [3, 2], by: [2, 1], blockers: b)
check("slides along the wall (z grew, x stuck)", slide.y > 2.5 && abs(slide.x - (4 - r)) < 0.01)

// 4. The doorway lets you through
let through = RoomLayout.walk(from: [2, 3], by: [0, 2], blockers: b)
check("walks through the 1 m door", through.y > 4.5)

// 5. Beside the door, the wall still blocks
let beside = RoomLayout.walk(from: [3, 3], by: [0, 2], blockers: b)
check("wall next to the door blocks", beside.y < 4.0)

// 6. A door narrower than the walker (0.4 m < 0.5 m) can't be used
var narrow = room
narrow.passages = [Segment2D(a: [1.8, 4], b: [2.2, 4])]
let nb = narrow.blockingSegments()
let squeeze = RoomLayout.walk(from: [2, 3], by: [0, 2], blockers: nb)
check("a 0.4 m door is too narrow for a 0.5 m person", squeeze.y < 4.0)

// 7. Objects block
let obj = RoomLayout.walk(from: [1, 2], by: [0, -2], blockers: b)
check("stops at the box", abs(obj.y - (1 + 0.3 + r)) < 0.01)

print(failed == 0 ? "ALL PASS" : "\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
