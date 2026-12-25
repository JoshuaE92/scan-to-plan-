// Mac test for Equipment.swift (catalog numbers, footprints, fit checks, save/load). Run: tools/tests/run_equipment_selftest.sh [scan_folder]
import Foundation
import simd

var failed = 0
func check(_ name: String, _ ok: Bool) { print(ok ? "PASS" : "FAIL", name); if !ok { failed += 1 } }
func near(_ a: Float, _ b: Float, _ tol: Float = 0.005) -> Bool { abs(a - b) <= tol }

// 1. Catalog configurations match the documented numbers (no silent distortion)
let genie = EquipmentCatalog.spec("genie-gs1932")!
let gs = genie.configuration("stowed"), ge = genie.configuration("extended"), gr = genie.configuration("raised")
check("Genie stowed = 1.88 x 0.81 x 2.00 m (2024 sheet)", near(gs.length, 1.88) && near(gs.width, 0.81) && near(gs.height, 2.00))
check("Genie deck extended = 2.79 m long (2024 sheet)", near(ge.length, 2.79))
check("Genie raised = 5.64 + 1.10 = 6.74 m", near(gr.height, 6.74))
let brokk = EquipmentCatalog.spec("brokk-200plus")!
let bt = brokk.configuration("transport"), bw = brokk.configuration("working")
check("Brokk transport = 2.963 x 0.78 x 1.351 m", near(bt.length, 2.963, 0.01) && near(bt.width, 0.78) && near(bt.height, 1.351))
check("Brokk working reach front = 5.10 m from the turntable", near(bw.maxX, 5.10))
check("every verified number has a source, every estimate says 'estimated'",
      EquipmentCatalog.all.allSatisfy { s in s.verified.allSatisfy { !$0.source.isEmpty } && s.estimated.allSatisfy { $0.source.hasPrefix("estimated") } })

// 2. Footprint orientation matches RealityKit (yaw 90 deg turns the front from +x to -z)
var p = EquipmentPlacement.new(spec: genie, at: [2, 3])
let f0 = p.footprint(gs)
check("yaw 0: length along x", near(f0.halfWidth, 0.94) && near(f0.axisX.x, 1))
p.yaw = .pi / 2
let f90 = p.footprint(ge)                                           // extended: center shifts toward the front
check("yaw 90: front points to -z, center moves forward", near(f90.axisX.y, -1) && f90.center.y < 3)

// 3. Fit checks in a 4 x 3 m room (walls 2.5 m tall), door 0.9 m wide x 2.0 m tall in the wall x = 4
var room = RoomLayout()
room.walls = [Segment2D(a: [0, 0], b: [4, 0]), Segment2D(a: [4, 0], b: [4, 3]), Segment2D(a: [4, 3], b: [0, 3]), Segment2D(a: [0, 3], b: [0, 0])]
room.passages = [Segment2D(a: [4, 1.05], b: [4, 1.95])]
room.passageHeights = [2.0]
room.gaps = room.passages
room.floors = [Footprint2D(center: [2, 1.5], axisX: [1, 0], axisZ: [0, 1], halfWidth: 2, halfDepth: 1.5)]
room.wallHeight = 2.5
room.objects = [Footprint2D(center: [1, 1], axisX: [1, 0], axisZ: [0, 1], halfWidth: 0.3, halfDepth: 0.3)]

var open = EquipmentPlacement.new(spec: genie, at: [2.5, 2.2])
check("open floor: no issues", EquipmentFit.issues(for: open, in: room, others: []).isEmpty)
var wall = EquipmentPlacement.new(spec: genie, at: [3.5, 0.5])       // front end at x = 4.44: through the wall
check("through a wall: crossesWall", EquipmentFit.issues(for: wall, in: room, others: []).contains(.crossesWall))
wall.yaw = 0; wall.x = 4.2; wall.z = 1.5                             // straddling the doorway: not a wall crossing
let inDoor = EquipmentFit.issues(for: wall, in: room, others: [])
check("in the doorway: no wall crossing (sticks out of the floor instead)", !inDoor.contains(.crossesWall) && inDoor.contains(.outsideScannedFloor))
let onBox = EquipmentPlacement.new(spec: genie, at: [1.2, 1.1])
check("on the scanned box: overlapsObject", EquipmentFit.issues(for: onBox, in: room, others: []).contains(.overlapsObject(0)))
let second = EquipmentPlacement.new(spec: genie, at: [2.8, 2.2])
check("two lifts overlapping: overlapsEquipment", EquipmentFit.issues(for: open, in: room, others: [second]).contains(.overlapsEquipment(second.id)))
open.configurationId = "raised"
check("raised lift in a 2.5 m room: tallerThanCeiling", EquipmentFit.issues(for: open, in: room, others: []).contains(.tallerThanCeiling(height: 6.74, ceiling: 2.5)))

let genieDoor = EquipmentFit.doors(for: gs, in: room)[0]
check("Genie (0.81 m wide, 2.00 m tall) vs 0.90 x 2.00 m door: width fits by 9 cm, height does not", genieDoor.fitsWidth && near(genieDoor.margin, 0.09) && !genieDoor.fitsHeight)
let brokkDoor = EquipmentFit.doors(for: bt, in: room)[0]
check("Brokk transport (0.78 x 1.351) fits a 0.90 x 2.00 door", brokkDoor.fitsWidth && brokkDoor.fitsHeight)
check("Brokk working (outriggers 2.184 m) does not", !EquipmentFit.doors(for: bw, in: room)[0].fitsWidth)

// 4. Tap test: a ray from above hits the lift, a ray beside it misses
let target = EquipmentPlacement.new(spec: genie, at: [2, 1.5])
let box = target.envelopeTransform(gs, floorY: 0)
check("ray down onto the lift hits its top (2.00 m)", RayMath.hitBox(origin: [2, 5, 1.5], direction: [0, -1, 0], boxToWorld: box, size: [gs.length, gs.height, gs.width]).map { near($0, 3.0) } ?? false)
check("ray beside it misses", RayMath.hitBox(origin: [2, 5, 2.5], direction: [0, -1, 0], boxToWorld: box, size: [gs.length, gs.height, gs.width]) == nil)

// 5. Save + load round trip, ids kept, file separate from room.json
let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
let items = [open, second]
try! EquipmentStore.save(items, scanFolder: dir)
let back = EquipmentStore.load(scanFolder: dir)
check("save + load: same items, same ids, same poses", back == items)

// 6. Optional: a real scan
if CommandLine.arguments.count >= 2 {
    let folder = URL(fileURLWithPath: CommandLine.arguments[1])
    if let layout = try? RoomLayout.load(from: folder.appendingPathComponent("room.json")) {
        print("real scan: \(layout.walls.count) walls, wall height \(layout.wallHeight ?? -1) m, \(layout.floors.count) floor(s), \(layout.passages.count) doorways")
        for (s, c) in [(genie, gs), (brokk, bt), (brokk, bw)] {
            let d = EquipmentFit.doors(for: c, in: layout)
            print("  \(s.name) \(c.name): " + d.map { String(format: "%.2fx%.2f %@", $0.doorWidth, $0.doorHeight, $0.fitsWidth && $0.fitsHeight ? "fits" : "NO") }.joined(separator: ", "))
        }
    }
}

print(failed == 0 ? "ALL PASS" : "\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
