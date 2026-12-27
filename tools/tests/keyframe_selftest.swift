// Mac test for KeyframeLookup. Run: tools/tests/run_keyframe_selftest.sh [scan_folder x y z]
import CoreGraphics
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

// cropRect: the part of the photo that shows an object's box
func box(_ c: SIMD3<Float>, _ size: Float) -> [SIMD3<Float>] {
    let h = size / 2
    return [-h, h].flatMap { x in [-h, h].flatMap { y in [-h, h].map { z in c + SIMD3(x, y, z) } } }
}
func near(_ r: CGRect?, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Bool {
    guard let r else { return false }
    return abs(r.minX - x) < 0.1 && abs(r.minY - y) < 0.1 && abs(r.width - w) < 0.1 && abs(r.height - h) < 0.1
}
// 1 m cube, front face 2.5 m away: 200 px wide, plus 15% (30 px) on each side = 260
check("crop: a centered cube gives a centered box with margin", near(look.cropRect(corners: box([0, 0, -3], 1), in: a), 370, 270, 260, 260))
check("crop: an object past the photo's edge is clipped to the photo", {
    guard let r = look.cropRect(corners: box([2.5, 0, -3], 1), in: a) else { return false }
    return r.maxX == 1000 && r.minX > 800 - 200 && r.minY >= 0 && r.maxY <= 800 }())
check("crop: a huge close object is the whole photo", near(look.cropRect(corners: box([0, 0, -3], 5.5), in: a), 0, 0, 1000, 800))
check("crop: too small to identify = nil", look.cropRect(corners: box([0, 0, -3], 0.3), in: a) == nil)
check("crop: off to the side = nil", look.cropRect(corners: box([20, 0, -3], 1), in: a) == nil)
check("crop: behind the camera = nil", look.cropRect(corners: box([0, 0, 3], 1), in: a) == nil)

// boxCorners: a 2 x 1 x 4 box moved to (5,0,0) and turned a quarter turn, so its long side runs along x
let turned = simd_float4x4(columns: ([0, 0, -1, 0], [0, 1, 0, 0], [1, 0, 0, 0], [5, 0, 0, 1]))
let bc = KeyframeLookup.boxCorners(transform: turned, size: [2, 1, 4])
check("box corners follow the object's position and turn", bc.count == 8
      && abs(bc.map(\.x).min()! - 3) < 0.001 && abs(bc.map(\.x).max()! - 7) < 0.001
      && abs(bc.map(\.z).min()! + 1) < 0.001 && abs(bc.map(\.z).max()! - 1) < 0.001)

// ScanGaze: when did the scan first see a spot? A walk along +x, one stop per meter and second
let stops: [SIMD3<Float>] = (0..<8).map { [Float($0), 0, 0] }, seconds = (0..<8).map { Double($0) }
let guessed = ScanGaze(points: stops, times: seconds, frames: [])
check("gaze: no photos = it says the look is a guess, along the walk", guessed.isGuessed && guessed.looks.allSatisfy { $0.x > 0.99 })
check("gaze: a spot far ahead is seen once it's in reach", guessed.firstSeen([7, 0, 0], room: nil).stop == 2)
check("gaze: a spot behind the walk still gets its closest stop", guessed.firstSeen([-3, 0, 0], room: nil).stop == 0)
check("gaze: a spot at the side isn't seen from ahead of it", guessed.firstSeen([6, 0, 4], room: nil).stop > 1)
var wall = RoomLayout()
wall.walls = [Segment2D(a: [4.5, -5], b: [4.5, 5])]
check("gaze: a wall blocks the view until you're past it", guessed.firstSeen([6, 0, 0], room: wall).stop == 5)
check("gaze: the wall itself is seen from this side", guessed.firstSeen([4.5, 0, 0], room: wall).stop == 0)
wall.gaps = [Segment2D(a: [4.5, -1], b: [4.5, 1])]
check("gaze: an open doorway doesn't block it", guessed.firstSeen([5, 0, 0], room: wall).stop == 0)
// With photos: the camera looks down -x (backwards) the whole walk, and photo times start at another number
func shot(_ t: Double, turn: Float) -> KeyframeLookup.Frame {
    let c = cos(turn), s = sin(turn)
    return try! JSONDecoder().decode(KeyframeLookup.Frame.self, from: Data("""
    {"index":0,"t":\(t),"file":"k.jpg","transform":[\(c),0,\(-s),0, 0,1,0,0, \(s),0,\(c),0, 0,0,0,1],"fx":500,"fy":500,"cx":500,"cy":400}
    """.utf8))
}
let back = ScanGaze(points: stops, times: seconds, frames: [shot(2, turn: .pi / 2)])
check("gaze: the photos say where it looked, not the walk", !back.isGuessed && back.looks.allSatisfy { $0.x < -0.99 })
check("gaze: walking backwards, a spot ahead is seen only when it's close", back.firstSeen([5, 0, 0], room: nil).stop == 5)
let turning = ScanGaze(points: stops, times: seconds, frames: [shot(2, turn: .pi / 2), shot(6, turn: -.pi / 2)])
check("gaze: each stop uses the photo nearest in time", turning.looks[1].x < -0.99 && turning.looks[4].x > 0.99)

// Optional real-data check: tools/tests/run_keyframe_selftest.sh <scan> x y z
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
