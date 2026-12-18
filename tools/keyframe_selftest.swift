// Mac test for KeyframeLookup. Run: tools/run_keyframe_selftest.sh [scan_folder x y z]
import Foundation
import simd

var failed = 0
func check(_ name: String, _ ok: Bool) { print(ok ? "PASS" : "FAIL", name); if !ok { failed += 1 } }

// A camera at the origin looking down -z (identity pose), 1000x800 image, focal 500 px
// `turn` = radians around y (0 = looking down -z, +pi/2 = looking down -x)
func cam(_ i: Int, at p: SIMD3<Float>, turn: Float = 0) -> KeyframeLookup.Frame {
    let c = cos(turn), s = sin(turn)
    let json = """
    {"index":\(i),"t":0,"file":"keyframes/\(i).jpg","transform":[\(c),0,\(-s),0, 0,1,0,0, \(s),0,\(c),0, \(p.x),\(p.y),\(p.z),1],"fx":500,"fy":500,"cx":500,"cy":400}
    """
    return try! JSONDecoder().decode(KeyframeLookup.Frame.self, from: json.data(using: .utf8)!)
}

let a = cam(0, at: [0, 0, 0])
let center = KeyframeLookup.project([0, 0, -2], in: a)!
check("straight ahead lands at the image center", abs(center.pixel.x - 500) < 0.01 && abs(center.pixel.y - 400) < 0.01 && abs(center.depth - 2) < 0.01)
let upRight = KeyframeLookup.project([1, 1, -2], in: a)!
check("up-right in the room = right and UP in the image (v smaller)", upRight.pixel.x > 500 && upRight.pixel.y < 400)
check("behind the camera = nil", KeyframeLookup.project([0, 0, 2], in: a) == nil)

// Two cameras: one sees the point near the center, the other off to the side. Pick the centered one.
let b = cam(1, at: [1.2, 0, 0])
let look = KeyframeLookup(imageWidth: 1000, imageHeight: 800, frames: [b, a])
check("picks the photo where the point is most centered", look.best(for: [0, 0, -3])?.frame.index == 0)

// A wall between camera a and the point (wall along x at z = -1): a is rejected, b is too (also behind it)
var room = RoomLayout()
room.walls = [Segment2D(a: [-5, -1], b: [5, -1])]
check("a wall in between rejects the photo", look.best(for: [0, 0, -3], room: room) == nil)

// Head-on vs side: both photos see the point dead center from 3 m. Which one wins depends on where I stand.
let front = cam(10, at: [0, 0, 0])                      // looks down -z at (0,0,-3)
let side = cam(11, at: [3, 0, -3], turn: .pi / 2)       // looks down -x at (0,0,-3)
check("side camera really sees the point centered", { let r = KeyframeLookup.project([0, 0, -3], in: side)!; return abs(r.pixel.x - 500) < 0.01 && abs(r.depth - 3) < 0.01 }())
let both = KeyframeLookup(imageWidth: 1000, imageHeight: 800, frames: [side, front])
check("standing in front picks the head-on photo", both.best(for: [0, 0, -3], viewFrom: [0, 0, 1])?.frame.index == 10)
check("standing at the side picks the side photo", both.best(for: [0, 0, -3], viewFrom: [2.5, 0, -3])?.frame.index == 11)

// Optional real-data check: tools/run_keyframe_selftest.sh <scan> x y z
let args = CommandLine.arguments
if args.count >= 5, let x = Float(args[2]), let y = Float(args[3]), let z = Float(args[4]) {
    let folder = URL(fileURLWithPath: args[1])
    let room = try? RoomLayout.load(from: folder.appendingPathComponent("room.json"))
    if let look = KeyframeLookup.load(scanFolder: folder), let m = look.best(for: [x, y, z], room: room) {
        print("real scan: \(m.frame.file) pixel \(m.pixel) distance \(m.distance) m")
    } else { print("real scan: no photo found") }
}

print(failed == 0 ? "ALL PASS" : "\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
