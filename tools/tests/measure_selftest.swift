// Mac test for Measure.swift. Run: tools/tests/run_measure_selftest.sh [scan_folder]
import Foundation
import simd

var failed = 0
func check(_ name: String, _ ok: Bool) { print(ok ? "PASS" : "FAIL", name); if !ok { failed += 1 } }
func near(_ a: Float, _ b: Float, _ tol: Float = 0.005) -> Bool { abs(a - b) <= tol }
func box(_ c: SIMD3<Float>, _ size: SIMD3<Float>, yaw: Float = 0, _ name: String) -> MeasureBox {
    var m = simd_float4x4(simd_quatf(angle: yaw, axis: [0, 1, 0]))
    m.columns.3 = SIMD4(c, 1)
    return MeasureBox(transform: m, size: size, name: name)
}

// A 4 m x 3 m room, walls 2.5 m tall, floor at y = 0. Wall along z = 0 (x from 0 to 4) has a 1 m wide, 2 m tall door at x = 2.
var s = MeasureSurfaces()
s.floorY = 0
s.walls = [box([2, 1.25, 0], [4, 2.5, 0.02], "wall"),                                  // z = 0
           box([2, 1.25, 3], [4, 2.5, 0.02], "wall"),                                  // z = 3
           box([0, 1.25, 1.5], [3, 2.5, 0.02], yaw: .pi / 2, "wall"),                  // x = 0
           box([4, 1.25, 1.5], [3, 2.5, 0.02], yaw: .pi / 2, "wall")]                  // x = 4
s.holes = [box([2, 1.0, 0], [1, 2.0, 0.02], "door")]
s.objects = [box([1, 0.4, 2], [0.6, 0.8, 0.6], "object")]
s.ceilingY = 2.5

let eye = SIMD3<Float>(3, 1.6, 1.5)
let toWall = s.hit(origin: eye, direction: [1, 0, 0], includeCeiling: true)
check("eye to the x = 4 wall: 1.00 m", toWall.map { near(simd_length($0.point - eye), 1) && $0.what == "wall" } ?? false)
let down = s.hit(origin: eye, direction: [0, -1, 0], includeCeiling: true)
check("straight down hits the floor at y 0", down.map { near($0.point.y, 0) && $0.what == "floor" } ?? false)
let up = s.hit(origin: eye, direction: [0, 1, 0], includeCeiling: true)
check("straight up hits the ceiling at 2.5 (Walkthrough)", up.map { near($0.point.y, 2.5) && $0.what == "ceiling" } ?? false)
check("no ceiling when looking from outside (Workspace)", s.hit(origin: [2, 5, 1.5], direction: [0, -1, 0], includeCeiling: false).map { $0.what == "floor" } ?? false)
let door = s.hit(origin: [2, 1, 1.5], direction: [0, 0, -1], includeCeiling: true)
check("through the doorway: no wall hit", door == nil || door!.what != "wall")
let besideDoor = s.hit(origin: [3, 1, 1.5], direction: [0, 0, -1], includeCeiling: true)
check("beside the doorway: hits the wall at z 0", besideDoor.map { near($0.point.z, 0, 0.02) && $0.what == "wall" } ?? false)
let aboveDoor = s.hit(origin: [2, 2.3, 1.5], direction: [0, 0, -1], includeCeiling: true)
check("above the doorway (y 2.3 > 2.0): hits the wall", aboveDoor.map { $0.what == "wall" } ?? false)
let obj = s.hit(origin: [1, 2, 2], direction: [0, -1, 0], includeCeiling: true)
check("down onto the box: its top at 0.8 m", obj.map { near($0.point.y, 0.8) && $0.what == "object" } ?? false)
let extra = box([3, 1, 2.5], [0.4, 2, 0.4], "Genie GS-1932")
check("placed equipment counts as a surface", s.hit(origin: [3, 1, 1.5], direction: [0, 0, 1], extra: [extra], includeCeiling: true).map { $0.what == "Genie GS-1932" && near($0.point.z, 2.3) } ?? false)

// The measurement itself
// What a teammate looks at (live workspace)
func gaze(_ from: SIMD3<Float>, _ to: SIMD3<Float>, inside: Bool) -> SIMD3<Float>? { s.lookedAt(from: from, direction: simd_normalize(to - from), inside: inside) }
check("inside: looking at the wall gives the wall", gaze(eye, [4, 1.6, 1.5], inside: true).map { near($0.x, 4) } ?? false)
check("from outside: the near wall doesn't count, the object behind it does", gaze([1, 3, -4], [1, 0.4, 2], inside: false).map { near($0.z, 1.7) } ?? false)
check("from outside, down at the floor: the floor", gaze([3, 6, -4], [3, 0, 1], inside: false).map { near($0.y, 0) && near($0.z, 1) } ?? false)
check("from outside, straight across: the far wall", gaze([3, 1, -4], [3, 1, 3], inside: false).map { near($0.z, 3, 0.03) } ?? false)
check("from outside, past the room: nothing", gaze([9, 3, -4], [20, 0, -4], inside: false) == nil)

let m = Measurement(a: [0, 0, 0], b: [3, 0, 4], whatA: "floor", whatB: "floor")
check("3-4-5: 5.00 m, all along the floor", near(m.distance, 5) && near(m.horizontal, 5) && near(m.vertical, 0))
let h = Measurement(a: [1, 0, 1], b: [1, 2.5, 1], whatA: "floor", whatB: "ceiling")
check("floor to ceiling: 2.50 m, all height", near(h.distance, 2.5) && near(h.horizontal, 0) && near(h.vertical, 2.5))
check("feet/inches: 2.50 m = 8 ft 2 in", Measurement.feetInches(2.5) == "8 ft 2 in")

// Real scan: wall height and a door width, measured by rays like a person would tap
if CommandLine.arguments.count >= 2 {
    let url = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("room.json")
    if let json = try? JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any],
       let floor = (json["floors"] as? [[String: Any]])?.first, let ft = floor["transform"] as? [NSNumber],
       let real = try? MeasureSurfaces.load(from: url, floorY: ft[13].floatValue) {
        print("real scan: \(real.walls.count) walls, \(real.holes.count) doors/openings, \(real.objects.count) objects, floor y \(real.floorY), ceiling y \(real.ceilingY ?? -1)")
        // Floor to ceiling, the way a person would tap it
        if let top = real.hit(origin: [0, real.floorY + 1.0, 0], direction: [0, 1, 0], includeCeiling: true),
           let bottom = real.hit(origin: [0, real.floorY + 1.0, 0], direction: [0, -1, 0], includeCeiling: true) {
            print(String(format: "  floor to ceiling at the origin: %.2f m (walls %.2f m tall)", top.point.y - bottom.point.y, real.walls.map { $0.size.y }.max() ?? 0))
        }
    }
}

print(failed == 0 ? "ALL PASS" : "\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
