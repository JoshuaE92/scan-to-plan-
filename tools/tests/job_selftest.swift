// Tests JobPlanner.swift on the Mac. Usage: tools/tests/run_job_selftest.sh   (add --json to print the runs for a preview)
import Foundation
import simd

var failed = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    print((ok ? "PASS  " : "FAIL  ") + name + (detail.isEmpty ? "" : "   [\(detail)]"))
    if !ok { failed += 1 }
}
func f(_ v: Double, _ places: Int = 1) -> String { String(format: "%.\(places)f", v) }

// The test room: 8 x 6 m, a wall with a doorway, 1 Ci of Cs-137 in the far corner (made up). Real physics from the app.
var room = RoomLayout()
let doorway = Segment2D(a: SIMD2(4, 2.5), b: SIMD2(4, 3.5))
room.walls = [Segment2D(a: SIMD2(4, 0), b: SIMD2(4, 6))]
room.passages = [doorway]
room.gaps = [doorway]
let w = 80, h = 60, src = SIMD2<Float>(7, 1), entry = SIMD2<Float>(0.5, 5.5)
let source = RadiationSource(id: "s", isotope: .cs137, activityCi: 1, position: SIMD3(src.x, 1, src.y))
func makeGrid(_ room: RoomLayout, limit: Double = 100, hotter: Double = 1) -> RouteGrid {
    let empty = HeatMapGrid(originX: 0, originZ: 0, resolution: 0.1, width: w, height: h, unit: "uSv/h", values: [], uncertainty: [], inside: [])
    let values = (0..<(w * h)).map { i -> Float in
        let c = empty.cellCenter(col: i % w, row: i / w)
        return Float(hotter * RadiationPhysics.doseRate(at: SIMD3(c.x, 1, c.y), sources: [source], transmission: room.transmission))
    }
    let heat = HeatMapGrid(originX: 0, originZ: 0, resolution: 0.1, width: w, height: h, unit: "uSv/h", values: values,
                           uncertainty: [Float](repeating: 0, count: w * h), inside: [Bool](repeating: true, count: w * h))
    var s = RouterSettings(); s.doseLimitMicroSv = limit
    return RouteGrid(heat: heat, room: room, settings: s)
}
let grid = makeGrid(room), all = JobMaterials(leadSheet: true, longTool: true)
func way(_ p: JobPlan, _ lead: Bool, _ long: Bool) -> JobWay { p.ways.first { $0.uses == JobMaterials(leadSheet: lead, longTool: long) }! }

if CommandLine.arguments.contains("--json") {
    func r(_ v: Double) -> Double { (v * 100).rounded() / 100 }
    var out: [String: Any] = [:]
    for minutes in [5, 10, 15, 20] {
        var s = JobSettings(); s.jobSeconds = Double(minutes) * 60
        let p = JobPlanner.plan(grid: grid, room: room, entry: entry, source: src, have: all, settings: s)!
        out["\(minutes)"] = p.ways.map { x -> [String: Any] in
            var keep: [JobKeyframe] = []
            for (i, k) in x.keyframes.enumerated() where i == 0 || i == x.keyframes.count - 1 || k.activity != x.keyframes[i - 1].activity || i % 4 == 0 || x.keyframes[i + 1].activity != k.activity { keep.append(k) }
            return ["name": x.name, "lead": x.uses.leadSheet, "long": x.uses.longTool, "dose": r(x.dose), "full": r(x.fullDose), "done": x.done, "work": x.workSeconds,
                    "factor": r(min(x.longestJobFactor, 99)), "at": [r(Double(x.standAt.x)), r(Double(x.standAt.y))],
                    "k": keep.map { [r($0.time), r(Double($0.position.x)), r(Double($0.position.y)), r($0.dose), $0.activity.rawValue] as [Any] }]
        }
        if minutes == 10 { out["facts"] = p.assumptions.map { [$0.kind.rawValue, $0.name, $0.value, $0.source] } }
    }
    out["rate"] = grid.heat.values.map { r(Double($0)) }
    print(String(data: try! JSONSerialization.data(withJSONObject: out, options: [.sortedKeys]), encoding: .utf8)!)
    exit(0)
}

// ---- 1. The facts
check("0.7 cm of lead lets half through, 1.4 cm a quarter, none lets everything through",
      abs(LeadShield.transmission(thickness: 0.007) - 0.5) < 1e-12 && abs(LeadShield.transmission(thickness: 0.014) - 0.25) < 1e-12 && LeadShield.transmission(thickness: 0) == 1)
// Cross-check with NIST: mu/rho = 0.1248 at 0.6 MeV and 0.0887 at 0.8 MeV, log-log to 0.662 MeV, density 11.35
let mu = exp(log(0.1248) + log(0.662 / 0.6) / log(0.8 / 0.6) * log(0.0887 / 0.1248)) * 11.35
check("the OSHA number shields a bit less than NIST's ideal-beam number (so it is the careful one)", log(2) / mu < 0.7 && log(2) / mu > 0.45, "NIST gives \(f(log(2) / mu, 2)) cm")

// ---- 2. Which ways get tried
let t0 = Date()
let p = JobPlanner.plan(grid: grid, room: room, entry: entry, source: src, have: all)!
let took = Date().timeIntervalSince(t0)
func tried(_ m: JobMaterials) -> Int { JobPlanner.plan(grid: grid, room: room, entry: entry, source: src, have: m)!.ways.count }
check("nothing: 1 way, lead only: 2, long tool only: 2, both: 4", tried(JobMaterials()) == 1 && tried(JobMaterials(leadSheet: true)) == 2 && tried(JobMaterials(longTool: true)) == 2 && p.ways.count == 4)
check("quick enough to redo on every change (under half a second here)", took < 0.5, "\(f(took * 1000, 0)) ms")

// ---- 3. Dose, worked out separately from the source strength: 1 Ci x 0.29 rem/h = 2900 uSv/h at 1 m
func byHand(_ x: JobWay) -> Double {
    func at(_ q: SIMD2<Float>) -> Double { 2900 / Double(simd_distance_squared(q, src)) }
    var d = at(x.standAt) * x.workSeconds / 3600 * (x.uses.leadSheet ? 0.25 : 1)
    if let q = x.leadPlacedFrom { d += at(q) * 60 / 3600 }
    return d
}
for x in p.ways {
    check("\(x.name): dose = work + placing by hand, plus a little walking", x.fullDose > byHand(x) && x.fullDose - byHand(x) < 6, "\(f(x.fullDose)) vs \(f(byHand(x)))")
}
check("never past the limit, and dose never drops", p.ways.allSatisfy { x in x.dose <= 100 + 1e-6 && zip(x.keyframes, x.keyframes.dropFirst()).allSatisfy { $1.dose >= $0.dose - 1e-9 && $1.time >= $0.time } })
let plain = way(p, false, false)
check("normal tools: over the limit, so they leave early at exactly the limit", !plain.fits && abs(plain.dose - 100) < 1e-6 && plain.fullDose > 200, "needs \(f(plain.fullDose)), \(f(plain.done * 100, 0))% done")

// ---- 4. Where people stand
check("normal reach and long reach are respected", p.ways.allSatisfy { simd_distance($0.standAt, src) <= ($0.uses.longTool ? 2.8 : 1.4) + 1e-4 && simd_distance($0.standAt, src) > ($0.uses.longTool ? 2.6 : 1.2) })
var tight = room                                                       // move the doorway away: the far side of the wall is now "in reach" but behind it
let nearWall = SIMD2<Float>(5, 1)
let behind = JobPlanner.plan(grid: makeGrid(tight), room: tight, entry: entry, source: nearWall, have: JobMaterials(longTool: true))!
// Crossing x = 4 is only fine inside the doorway (z 2.5...3.5). Behind the wall the rate is lowest, so a planner that ignored walls would stand there.
func crossesWall(_ q: SIMD2<Float>) -> Bool {
    guard q.x < 4 else { return false }
    let z = nearWall.y + (q.y - nearWall.y) * (nearWall.x - 4) / (nearWall.x - q.x)
    return z < 2.5 || z > 3.5
}
check("nobody works through a wall (reaching through the open doorway is fine)", behind.ways.allSatisfy { !crossesWall($0.standAt) }, behind.ways.map { "(\(f(Double($0.standAt.x))), \(f(Double($0.standAt.y))))" }.joined(separator: " "))
tight.passages = []; tight.gaps = []
check("no doorway: no plan", JobPlanner.plan(grid: makeGrid(tight), room: tight, entry: entry, source: src, have: all) == nil)

// ---- 5. The order
check("best first: fits, then least dose", zip(p.ways, p.ways.dropFirst()).allSatisfy { a, b in a.fits && !b.fits || a.fits == b.fits && (!a.fits || a.dose <= b.dose) }, p.ways.map { "\($0.name) \(f($0.fullDose))" }.joined(separator: " < "))
var quick = JobSettings(); quick.jobSeconds = 60
let short = JobPlanner.plan(grid: grid, room: room, entry: entry, source: src, have: JobMaterials(leadSheet: true), settings: quick)!
check("a 1 min job: placing lead costs more than it saves, so normal tools win", short.best?.uses == JobMaterials(), short.ways.map { "\($0.name) \(f($0.dose))" }.joined(separator: " < "))
let hot = JobPlanner.plan(grid: makeGrid(room, hotter: 10), room: room, entry: entry, source: src, have: all)!
check("10x hotter: nothing fits, and it says so instead of picking one", hot.best == nil && hot.ways.allSatisfy { !$0.fits && $0.dose <= 100 + 1e-6 })
let best = p.best!
var longer = JobSettings(); longer.jobSeconds = 600 * best.longestJobFactor * 0.999
var tooLong = JobSettings(); tooLong.jobSeconds = 600 * best.longestJobFactor * 1.001
func again(_ s: JobSettings) -> JobWay { way(JobPlanner.plan(grid: grid, room: room, entry: entry, source: src, have: all, settings: s)!, best.uses.leadSheet, best.uses.longTool) }
check("how much longer the job may take is right: just under fits, just over doesn't", again(longer).fits && !again(tooLong).fits, "\(f(best.longestJobFactor))x")
check("every estimate is listed as an estimate", p.assumptions.filter { $0.kind == .estimate }.count == 6 && p.assumptions.contains { $0.kind == .fact && $0.source == "OSHA" })

print("\nSIMULATED example: 10 min job, limit 100 uSv")
for x in p.ways { print("  \(x.name): \(f(x.dose)) uSv, \(f(x.duration / 60)) min, \(f(x.done * 100, 0))% done, whole job would take \(f(x.fullDose)), stands \(f(Double(simd_distance(x.standAt, src)), 2)) m away") }
print(failed == 0 ? "\nALL PASS" : "\n\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
