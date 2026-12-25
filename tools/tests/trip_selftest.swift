// Tests EquipmentTrip.swift on the Mac, in the mini hospital and in simple rooms. Usage: tools/tests/run_trip_selftest.sh
import Foundation
import simd

var failed = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    print((ok ? "PASS  " : "FAIL  ") + name + (detail.isEmpty ? "" : "   [\(detail)]"))
    if !ok { failed += 1 }
}
func f(_ v: Double, _ n: Int = 1) -> String { String(format: "%.\(n)f", v) }
let hospital = try! RoomLayout.load(from: URL(fileURLWithPath: "data/mini_hospital/room.json"))
let genie = EquipmentCatalog.genieGS1932, brokk = EquipmentCatalog.brokk200Plus, door = SIMD2<Float>(0, 6.1)
func put(_ s: EquipmentSpec, _ x: Float, _ z: Float, _ degrees: Float) -> EquipmentPlacement { .new(spec: s, at: SIMD2(x, z), yaw: degrees * .pi / 180) }

/// Checked separately from the search: in small steps, does the real footprint (no spare space) ever touch anything?
func clean(_ r: TripResult, _ s: EquipmentSpec, _ room: RoomLayout, skip: Int? = nil) -> Bool {
    let c = s.configurations[0], walls = room.wallSegmentsWithDoorways()
    for i in 0...Int(r.duration / 0.05) {
        let q = r.pose(at: Double(i) * 0.05)!, g = put(s, q.x, q.z, q.yaw * 180 / .pi).footprint(c)
        if walls.contains(where: { g.touches($0) }) || room.objects.enumerated().contains(where: { $0.offset != skip && g.overlaps($0.element) }) { return false }
    }
    return true
}
func smooth(_ r: TripResult) -> Bool { zip(r.path, r.path.dropFirst()).allSatisfy { hypot($1.x - $0.x, $1.z - $0.z) < 0.36 && abs(remainder($1.yaw - $0.yaw, 2 * .pi)) < 0.31 } }
var slowest = 0.0
func trip(_ p: EquipmentPlacement, _ room: RoomLayout, others: [EquipmentPlacement] = [], from e: SIMD2<Float> = door) -> TripResult {
    let t = Date(), r = EquipmentTrip.check(p, in: room, others: others, entrance: e); slowest = max(slowest, Date().timeIntervalSince(t)); return r
}

// ---- The hospital: which machine gets into which room?
let rooms: [(String, SIMD2<Float>, Float)] = [("Hallway", SIMD2(9, 6.1), 0), ("Reception", SIMD2(2.5, 3.6), 90), ("Exam room", SIMD2(7.4, 2.6), 90), ("Supplies", SIMD2(12, 2.6), 90),
    ("Office", SIMD2(16, 3), 90), ("Ward A", SIMD2(3, 8.6), 0), ("Ward B", SIMD2(9, 8.6), 0), ("Treatment room", SIMD2(14.0, 8.9), 270)]
for s in [genie, brokk] { for (name, at, yaw) in rooms {
    let p = put(s, at.x, at.y, yaw), r = trip(p, hospital)
    print("      \(s.model) to \(name): \(r.message) \(f(r.duration)) s")
    if !r.path.isEmpty { check("\(s.model), \(name): never touches a wall or furniture, moves smoothly", clean(r, s, hospital) && smooth(r)) }
    if r.arrives { check("\(s.model), \(name): ends exactly where it was placed", abs(r.path.last!.x - p.x) < 1e-3 && abs(r.path.last!.z - p.z) < 1e-3 && abs(remainder(r.path.last!.yaw - p.yaw, 2 * .pi)) < 1e-3) }
} }
let treat = SIMD2<Float>(14.0, 8.9)
check("Ward B: a tight way in that a rough search misses is found", trip(put(brokk, 9, 8.6, 0), hospital).arrives)
check("the Genie gets into the treatment room", trip(put(genie, treat.x, treat.y, 270), hospital).arrives)

// ---- Simple rooms where the answer is known: an L-shaped hallway, both parts `w` wide. A thin rod of length L gets around only if L <= 2.83 w
func ell(_ w: Float) -> RoomLayout {
    var r = RoomLayout()
    r.walls = [Segment2D(a: [0, 0], b: [6 + w, 0]), Segment2D(a: [6 + w, 0], b: [6 + w, 6 + w]), Segment2D(a: [6 + w, 6 + w], b: [6, 6 + w]), Segment2D(a: [6, 6 + w], b: [6, w]), Segment2D(a: [6, w], b: [0, w]), Segment2D(a: [0, w], b: [0, 0])]
    r.passages = [Segment2D(a: [0, 0.02], b: [0, w - 0.02])]; r.gaps = r.passages; r.passageHeights = [2.5]; r.wallHeight = 2.8
    r.floors = [Footprint2D(center: [(6 + w) / 2, w / 2], axisX: [1, 0], axisZ: [0, 1], halfWidth: (6 + w) / 2, halfDepth: w / 2), Footprint2D(center: [6 + w / 2, (6 + w) / 2], axisX: [1, 0], axisZ: [0, 1], halfWidth: w / 2, halfDepth: (6 + w) / 2)]
    return r
}
func around(_ s: EquipmentSpec, _ w: Float) -> TripResult { trip(put(s, 6 + w / 2, w + 3.5, 270), ell(w), from: [0, w / 2]) }
/// By geometry: a rectangle length L, width W turning through a corner needs, at 45 degrees, w = (L/2 + W) / sqrt(2)
func needed(_ s: EquipmentSpec) -> Float { let c = s.configurations[0]; return ((c.length + 0.1) / 2 + c.width + 0.1) / Float(2).squareRoot() }
for s in [genie, brokk] {
    let n = needed(s)
    check("\(s.model): an L hallway narrower than geometry allows (\(f(Double(n), 2)) m) never works, a roomy one does", !around(s, max(n - 0.05, s.configurations[0].width + 0.15)).arrives && around(s, n + 0.6).arrives)
}
check("the reason for the L hallway is the turn, not the door", around(brokk, needed(brokk) - 0.1).blockedBy == .noRoomToTurn, around(brokk, needed(brokk) - 0.1).message)

func box(door width: Float, height: Float = 2.1, objects: [Footprint2D] = []) -> RoomLayout {      // two rooms, 5 x 5 m each, one door between them
    var r = RoomLayout()
    r.walls = [Segment2D(a: [0, 0], b: [10, 0]), Segment2D(a: [10, 0], b: [10, 5]), Segment2D(a: [10, 5], b: [0, 5]), Segment2D(a: [0, 5], b: [0, 0]), Segment2D(a: [5, 0], b: [5, 5])]
    r.passages = [Segment2D(a: [0, 1.5], b: [0, 3.5]), Segment2D(a: [5, 2.5 - width / 2], b: [5, 2.5 + width / 2])]; r.gaps = r.passages; r.passageHeights = [2.5, height]; r.wallHeight = 2.8
    r.floors = [Footprint2D(center: [5, 2.5], axisX: [1, 0], axisZ: [0, 1], halfWidth: 5, halfDepth: 2.5)]; r.objects = objects
    return r
}
let inside = put(genie, 7.5, 2.5, 0), e0 = SIMD2<Float>(0, 2.5)
check("a 1.0 m door lets the Genie through", trip(inside, box(door: 1.0), from: e0).arrives)
let narrow = trip(inside, box(door: 0.75), from: e0)
if case .doors(let needs, let widest, _, _) = narrow.blockedBy { check("a 0.75 m door: too narrow, with the right numbers", abs(needs - 0.91) < 0.001 && abs(widest - 0.75) < 0.001, narrow.message) } else { check("a 0.75 m door: too narrow", false, narrow.message) }
let lowDoor = trip(inside, box(door: 1.2, height: 1.9), from: e0)
if case .doors(_, _, let h, let t) = lowDoor.blockedBy { check("a 1.9 m high door: too low", h == 2.0 && abs(t - 1.9) < 0.001 && lowDoor.message.contains("too low"), lowDoor.message) } else { check("a 1.9 m high door: too low", false, lowDoor.message) }
let cabinet = Footprint2D(center: [4.2, 2.5], axisX: [1, 0], axisZ: [0, 1], halfWidth: 0.3, halfDepth: 0.4)
let chair = Footprint2D(center: [9, 0.5], axisX: [1, 0], axisZ: [0, 1], halfWidth: 0.25, halfDepth: 0.25)
let blocked = trip(inside, box(door: 1.0, objects: [chair, cabinet]), from: e0)
check("a cabinet in front of the door: names the cabinet, not the chair", blocked.blockedBy == .object(1), blocked.message)
check("placed on top of the cabinet: the spot doesn't fit", trip(put(genie, 4.2, 2.5, 0), box(door: 1.0, objects: [cabinet]), from: e0).blockedBy == .spotDoesNotFit)
check("another machine parked in the doorway blocks it", !trip(inside, box(door: 1.0), others: [put(brokk, 4.5, 2.5, 90)], from: e0).arrives)
// What the engineer found (Dec 25): height needs a margin too, and the reason must be the real one
func door2(_ w: Float, _ h: Float, objects: [Footprint2D] = [], others: [EquipmentPlacement] = [], inner: Float = 1.0) -> TripResult {
    var r = box(door: inner, objects: objects); r.passages[0] = Segment2D(a: [0, 2.5 - w / 2], b: [0, 2.5 + w / 2]); r.gaps = r.passages; r.passageHeights[0] = h
    return trip(inside, r, others: others, from: e0)
}
func isDoor(_ r: TripResult) -> Bool { if case .doors = r.blockedBy { return true }; return false }
check("a door 5 mm higher than the machine is too low", isDoor(trip(inside, box(door: 1.2, height: 2.005), from: e0)))
check("a door with no height in the scan: gets there, but says to measure it", { let r = trip(inside, box(door: 1.2, height: 0), from: e0); return r.arrives && r.message.contains("measure it") }())
check("entrance too narrow or too low: blames the entrance door, not the turn", isDoor(door2(0.75, 2.5)) && isDoor(door2(2, 1.9)), door2(0.75, 2.5).message)
let seat = { (x: Float, z: Float) in Footprint2D(center: [x, z], axisX: [1, 0], axisZ: [0, 1], halfWidth: 0.25, halfDepth: 0.25) }
check("a chair in the entrance: names the chair", door2(1.2, 2.5, objects: [seat(0.3, 2.5)]).blockedBy == .object(0), door2(1.2, 2.5, objects: [seat(0.3, 2.5)]).message)
check("two things, one on each side of the inner door: says more than one", door2(2, 2.5, objects: [seat(4.6, 2.5), seat(5.4, 2.5)]).blockedBy == .severalThings, door2(2, 2.5, objects: [seat(4.6, 2.5), seat(5.4, 2.5)]).message)
check("a machine parked in the door: says another machine", door2(2, 2.5, others: [put(brokk, 4.5, 2.5, 90)]).blockedBy == .otherMachine)
check("a spot right behind the dividing wall, narrow door: blames the door", isDoor(trip(put(genie, 6.01, 1.0, 0), box(door: 0.75), from: e0)))
check("quick enough (under 3 seconds here)", slowest < 3, "\(f(slowest, 2)) s at most")
print(failed == 0 ? "\nALL PASS" : "\n\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
