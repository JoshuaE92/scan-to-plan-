// Tests where a teammate stands, which way they walk and why (CrewFloor), and the round diary (PlayLog), on the Mac.
// Usage: tools/tests/run_crewfloor_selftest.sh
import Foundation
import simd

var failed = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    print((ok ? "PASS  " : "FAIL  ") + name + (detail.isEmpty ? "" : "   [\(detail)]"))
    if !ok { failed += 1 }
}
typealias P = SIMD2<Float>
func wall(_ a: P, _ b: P) -> Segment2D { Segment2D(a: a, b: b) }
func thing(_ x: Float, _ z: Float, _ w: Float, _ d: Float) -> Footprint2D { Footprint2D(center: P(x, z), axisX: P(1, 0), axisZ: P(0, 1), halfWidth: w / 2, halfDepth: d / 2) }
let outside = [wall(P(0, 0), P(8, 0)), wall(P(8, 0), P(8, 6)), wall(P(8, 6), P(0, 6)), wall(P(0, 6), P(0, 0))]
func floor(_ room: RoomLayout, from start: P, cell r: Float = 0.1, shift: Float = 0) -> CrewFloor {
    let w = Int(8 / r), h = Int(6 / r), n = w * h
    let heat = HeatMapGrid(originX: 0, originZ: shift, resolution: r, width: w, height: h, unit: "uSv/h", values: .init(repeating: 0, count: n), uncertainty: .init(repeating: 0, count: n), inside: .init(repeating: true, count: n))
    let g = RouteGrid(heat: heat, room: room)
    return CrewFloor(grid: g, room: room, reachable: g.reachable(from: g.nearestFreeCell(to: start)!))
}
func at(_ f: CrewFloor, _ c: (col: Int, row: Int)) -> P { f.grid.heat.cellCenter(col: c.col, row: c.row) }

// ---- Two rooms, a wall at z = 3 with a door at the far right. Cabinets against the wall, on the near side (z < 3)
var two = RoomLayout()
two.walls = outside + [wall(P(0, 3), P(8, 3))]
two.passages = [wall(P(7, 3), P(7.8, 3))]; two.gaps = two.passages
let me = P(2, 1)
var oldWrong = 0, newWrong = 0, tried = 0
for depth in stride(from: Float(0.05), through: 0.8, by: 0.05) { for shift in stride(from: Float(0), to: 0.1, by: 0.02) {
    var r = two
    let c = P(2, 3 - depth / 2)
    r.objects = [thing(c.x, c.y, 1, depth)]
    let f = floor(r, from: me, shift: shift); tried += 1
    let old = f.reachable.indices.filter { f.reachable[$0] }.map { f.grid.heat.cellCenter(col: $0 % f.grid.width, row: $0 / f.grid.width) }.min { simd_distance($0, c) < simd_distance($1, c) }!
    if old.y > 3 { oldWrong += 1 }
    if at(f, f.standing(by: c, from: me)!).y > 3 { newWrong += 1 }
} }
print("      cabinet against a wall, \(tried) sizes and grids: the old rule sent them behind the wall \(oldWrong) times, the new one \(newWrong)")
check("the old rule really had this mistake", oldWrong > 0)
check("a cabinet against a wall: they stand on its own side", newWrong == 0)

two.objects = [thing(2, 2.7, 1, 0.6)]
let f2 = floor(two, from: me)
let toCabinet = f2.way(from: me, to: f2.standing(by: P(2, 2.7), from: me)!)!
check("straight ahead is straight ahead", CrewFloor.long(toCabinet) < 1.6 && f2.detour(of: toCabinet) == nil, "\(CrewFloor.long(toCabinet)) m")
let across = f2.way(from: me, to: f2.standing(by: P(2, 4.5), from: me)!)!, why = f2.detour(of: across)
check("to the other room, past a cabinet: the wall is why", why?.blocker == .wall && CrewFloor.long(across) > 8, "\(String(describing: why))")
var bare = two; bare.objects = []
let fb = floor(bare, from: me), around = fb.way(from: me, to: fb.standing(by: P(2, 4.5), from: me)!)!
check("to the other room, nothing on the wall: the wall is why", fb.detour(of: around)?.blocker == .wall)

// ---- One room, furniture in the way
var one = RoomLayout(); one.walls = outside
one.objects = [thing(4, 2.5, 1, 5)]                                         // a long counter from the top wall, 1 m left at the bottom
let f1 = floor(one, from: P(2, 1)), past = f1.way(from: P(2, 1), to: f1.standing(by: P(6, 1), from: P(2, 1))!)!
check("a counter in the way: names it", f1.detour(of: past)?.blocker == .thing(P(4, 2.5)))
one.objects = [thing(4, 1, 1, 1.9), thing(4, 3.6, 1, 3.2)]                  // 5 cm between them, and a way around at the bottom
let ft = floor(one, from: P(2, 2)), slow = ft.way(from: P(2, 2), to: ft.standing(by: P(6, 2), from: P(2, 2))!)!
if case .tight? = ft.detour(of: slow)?.blocker { check("a gap nobody fits through: says it's too tight", true) } else { check("a gap nobody fits through: says it's too tight", false, "\(String(describing: ft.detour(of: slow)))") }

// ---- A thing in the middle: the side that's closest to walk to
one.objects = [thing(4, 3, 1, 1)]
let fm = floor(one, from: P(1, 3))
check("free-standing: stops at the near side, from the left", at(fm, fm.standing(by: P(4, 3), from: P(1, 3))!).x < 3.6)
check("free-standing: stops at the near side, from the right", at(fm, fm.standing(by: P(4, 3), from: P(7, 3))!).x > 4.4)
let tap = P(2.03, 4.07)
check("a tap on open floor stays where you tapped", simd_distance(at(fm, fm.standing(by: tap, from: P(7, 1))!), tap) < 0.08)
check("nothing within 1.5 m: no", fm.standing(by: P(20, 20)) == nil)

// ---- The diary
let dir = FileManager.default.temporaryDirectory.appendingPathComponent("playlog-\(UUID().uuidString)")
for k in 0..<33 { PlayLog(in: dir, at: Date(timeIntervalSince1970: Double(k) * 60)).add(0, "ROUND", "\(k)") }
let kept = try! FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).sorted { $0.lastPathComponent < $1.lastPathComponent }
check("keeps the newest 30", kept.count == 30 && (try! String(contentsOf: kept[29], encoding: .utf8)).hasSuffix("32\n"), "\(kept.count)")
let open = PlayLog(in: dir, at: Date(timeIntervalSince1970: 9_000_000))
open.add(72, "YOU SAID", "Enrico,\ngo to the sink"); open.add(73, "Enrico", "Going.")
let text = try! String(contentsOf: open.file, encoding: .utf8)
check("written right away, one line each", text == "1:12  YOU SAID     Enrico, go to the sink\n1:13  Enrico       Going.\n", text)
try? FileManager.default.removeItem(at: dir)

print(failed == 0 ? "\nALL PASS" : "\n\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
