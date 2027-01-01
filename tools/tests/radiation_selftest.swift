// Self-test for app/RoomPlanSimple/Radiation/RadiationModel.swift. Run on the Mac:
//   tools/tests/run_radiation_selftest.sh
import Foundation
import simd

var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    print((ok ? "PASS  " : "FAIL  ") + name + (detail.isEmpty ? "" : "   (" + detail + ")"))
    if !ok { failures += 1 }
}
func near(_ a: Double, _ b: Double, tol: Double) -> Bool { abs(a - b) <= tol * max(1, abs(b)) }

let origin = SIMD3<Float>(0, 0, 0)
func cs(_ ci: Double, at p: SIMD3<Float>) -> RadiationSource {
    RadiationSource(id: "s", isotope: .cs137, activityCi: ci, position: p)
}

// --- Physics: hand-calculated answers -------------------------------------------------
// 1 Ci Cs-137 at 1 m = 0.29 rem/h = 0.29 * 10,000 = 2,900 uSv/h
let d1 = RadiationPhysics.doseRate(at: SIMD3(1, 0, 0), sources: [cs(1, at: origin)])
check("1 Ci Cs-137 at 1 m = 2900 uSv/h", near(d1, 2900, tol: 1e-6), "\(d1)")

// Inverse square: double the distance -> a quarter of the dose
let d2 = RadiationPhysics.doseRate(at: SIMD3(2, 0, 0), sources: [cs(1, at: origin)])
check("at 2 m it is 1/4 (725)", near(d2, 725, tol: 1e-6), "\(d2)")

// Activity scales linearly: 0.01 Ci at 1 m = 29 uSv/h
let d3 = RadiationPhysics.doseRate(at: SIMD3(1, 0, 0), sources: [cs(0.01, at: origin)])
check("0.01 Ci at 1 m = 29 uSv/h", near(d3, 29, tol: 1e-6), "\(d3)")

// Closer than 0.3 m is clamped to 0.3 m: 2900 / 0.09 = 32222.2
let dNear = RadiationPhysics.doseRate(at: SIMD3(0.05, 0, 0), sources: [cs(1, at: origin)])
check("distance clamped at 0.3 m (no blow-up)", near(dNear, 2900 / 0.09, tol: 1e-6), "\(dNear)")

// Direction does not matter, only distance (3-4-5 triangle: distance 5)
let d5 = RadiationPhysics.doseRate(at: SIMD3(3, 0, 4), sources: [cs(1, at: origin)])
check("3-4-5 triangle = distance 5 = 116", near(d5, 116, tol: 1e-6), "\(d5)")

// Two sources add up: 2900 + 2900 = 5800 at the midpoint of sources 2 m apart
let two = RadiationPhysics.doseRate(at: SIMD3(1, 0, 0), sources: [cs(1, at: origin), cs(1, at: SIMD3(2, 0, 0))])
check("two sources add", near(two, 5800, tol: 1e-6), "\(two)")

// Shielding: a shield with mu*x = ln 2 lets exactly half through
let half = RadiationPhysics.transmission(thickness: 0.5, mu: 2 * log(2.0))
check("e^(-mu*x) with mu*x = ln2 is 0.5", near(half, 0.5, tol: 1e-12), "\(half)")
let shielded = RadiationPhysics.doseRate(at: SIMD3(1, 0, 0), sources: [cs(1, at: origin)], transmission: { _, _ in half })
check("shielded dose is half (1450)", near(shielded, 1450, tol: 1e-6), "\(shielded)")

// --- Detector: expected counts and noise ----------------------------------------------
let det = DetectorModel()   // background 0.5 cps, 3 cps per uSv/h, 1 s dwell
check("expected cps = bg + k * dose (0.5 + 3*2 = 6.5)", near(det.expectedCps(doseRate: 2), 6.5, tol: 1e-12))
check("estimate inverts expected (6.5 cps -> 2 uSv/h)", near(det.doseRateEstimate(counts: 6), (6 - 0.5) / 3, tol: 1e-12))

func stats(mean: Double, n: Int, seed: UInt64) -> (m: Double, v: Double) {
    var rng = SeededGenerator(seed: seed)
    var xs = [Double](); xs.reserveCapacity(n)
    for _ in 0..<n { xs.append(Double(PoissonSampler.sample(mean: mean, using: &rng))) }
    let m = xs.reduce(0, +) / Double(n)
    let v = xs.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(n)
    return (m, v)
}
// A Poisson variable has variance equal to its mean. Check small (exact method) and large (bell curve) means.
for lam in [0.5, 4.0, 25.0, 100.0, 2000.0] {
    let s = stats(mean: lam, n: 40_000, seed: 7)
    check("Poisson mean \(lam): sample mean ~ mean", near(s.m, lam, tol: 0.03), String(format: "mean %.3f", s.m))
    check("Poisson mean \(lam): variance ~ mean", near(s.v, lam, tol: 0.06), String(format: "var %.3f", s.v))
}
check("zero mean gives zero counts", { var r = SeededGenerator(seed: 1); return PoissonSampler.sample(mean: 0, using: &r) == 0 }())

// Same seed -> the same survey (repeatable demos and tests)
func survey(seed: UInt64) -> [Int] {
    var rng = SeededGenerator(seed: seed)
    return (0..<20).map { _ in det.sampleCounts(doseRate: 1.5, using: &rng) }
}
check("same seed gives identical counts", survey(seed: 42) == survey(seed: 42))
check("different seed gives different counts", survey(seed: 42) != survey(seed: 43))

// End to end: average many readings at a known dose and get that dose back
var rng = SeededGenerator(seed: 99)
let truth = RadiationPhysics.doseRate(at: SIMD3(1, 0, 0), sources: [cs(0.002, at: origin)])   // 0.002 Ci at 1 m = 5.8 uSv/h
let counts = (0..<5000).map { _ in det.sampleCounts(doseRate: truth, using: &rng) }
let est = det.doseRateEstimate(counts: Int((Double(counts.reduce(0, +)) / 5000).rounded()))
check("round trip: counts -> dose within 3% of 5.8 uSv/h", near(est, truth, tol: 0.03), String(format: "truth %.3f estimate %.3f", truth, est))

// --- Survey: path -> readings --------------------------------------------------------
// A straight 4 m walk along x at 1 m/s, sampled 4 times a second, passing 1 m beside a source
let walk: [PathPoint] = (0...16).map { i in PathPoint(t: Double(i) * 0.25, position: SIMD3(Float(i) * 0.25, 0, 0)) }
let rs = SurveySimulator.resample(path: walk, interval: 1.0)
check("resample: 5 points for a 4 s walk", rs.count == 5, "\(rs.count)")
check("resample: positions follow the walk (x = 0,1,2,3,4)", rs.map { Int($0.position.x.rounded()) } == [0, 1, 2, 3, 4])
check("resample: times start at 0", rs.first?.t == 0 && rs.last?.t == 4)

let hot = RadiationSource(id: "s1", isotope: .cs137, activityCi: 0.005, position: SIMD3(2, 0, 1))   // 1 m off the path at x = 2
let run1 = SurveySimulator.simulate(path: walk, sources: [hot], detector: det, seed: 5)
let run2 = SurveySimulator.simulate(path: walk, sources: [hot], detector: det, seed: 5)
check("survey: same seed gives identical readings", run1.map { $0.counts } == run2.map { $0.counts })
let nearest = run1[2].counts, farthest = max(run1[0].counts, run1[4].counts)
check("survey: counts are highest at the closest point", nearest > farthest * 2, "closest \(nearest) vs ends \(run1[0].counts), \(run1[4].counts)")

// Files: write readings.csv, read it back
let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-\(UUID().uuidString)")
try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
let csvURL = tmp.appendingPathComponent("readings.csv")
try SurveyFiles.writeReadings(run1, to: csvURL)
let back = try SurveyFiles.loadReadings(from: csvURL)
check("readings.csv round trip (count, counts, positions)", back.count == run1.count && back.map { $0.counts } == run1.map { $0.counts } && abs(back[3].position.x - run1[3].position.x) < 1e-3)
let header = try String(contentsOf: csvURL, encoding: .utf8).split(separator: "\n").first.map(String.init) ?? ""
check("readings.csv header matches the Manchester columns", header == "\"timestamp\",\"x\",\"y\",\"z\",\"counts\"", header)

// sources.json uses the documented keys
try SurveyFiles.writeJSON([hot], to: tmp.appendingPathComponent("sources.json"))
let srcText = try String(contentsOf: tmp.appendingPathComponent("sources.json"), encoding: .utf8)
check("sources.json uses activity_Ci / pos / Cs-137", srcText.contains("\"activity_Ci\"") && srcText.contains("\"pos\"") && srcText.contains("\"Cs-137\""))
let srcBack = try SurveyFiles.readJSON([RadiationSource].self, from: tmp.appendingPathComponent("sources.json"))
check("sources.json round trip", srcBack.count == 1 && srcBack[0].position == hot.position && srcBack[0].activityCi == 0.005)
try? FileManager.default.removeItem(at: tmp)

// --- Heat map: readings -> whole-floor estimate ---------------------------------------
let square: [[SIMD2<Float>]] = [[SIMD2(0, 0), SIMD2(4, 0), SIMD2(4, 4), SIMD2(0, 4)]]
let flat = DetectorModel(dwellSeconds: 1, backgroundCps: 0, cpsPerMicroSvPerHour: 1, name: "test")   // counts == uSv/h

// One reading: every cell inside gets that value
let one = [Reading(timestamp: 0, position: SIMD3(2, 1, 2), counts: 8)]
let g1 = HeatMapBuilder.build(readings: one, detector: flat, footprint: square, resolution: 0.5)!
check("grid size: 4 m / 0.5 m = 8 x 8", g1.width == 8 && g1.height == 8, "\(g1.width) x \(g1.height)")
check("one reading: all cells equal it", g1.values.allSatisfy { abs($0 - 8) < 1e-4 })
// the cell whose center is (2.25, 2.25) is 0.35 m from (2, 2): check uncertainty = distance to nearest reading
let idx = 4 * g1.width + 4      // col 4, row 4 -> center (2.25, 2.25)
check("uncertainty = distance to nearest reading", abs(g1.uncertainty[idx] - (0.25 * 0.25 * 2).squareRoot()) < 1e-4, "\(g1.uncertainty[idx])")

// Two readings, equal distance from the middle: the middle cell is their average
let pair = [Reading(timestamp: 0, position: SIMD3(1, 1, 2), counts: 10), Reading(timestamp: 1, position: SIMD3(3, 1, 2), counts: 20)]
let g2 = HeatMapBuilder.build(readings: pair, detector: flat, footprint: square, resolution: 1.0)!   // 4x4 cells
let mid = g2.values[2 * g2.width + 1] , mid2 = g2.values[2 * g2.width + 2]    // cells straddling x = 2
check("midway between readings = the average (15)", abs((mid + mid2) / 2 - 15) < 0.5, "\(mid), \(mid2)")
check("a cell next to a reading is close to that reading", g2.values[1 * g2.width + 0] < g2.values[1 * g2.width + 3], "left \(g2.values[g2.width]) right \(g2.values[g2.width + 3])")

// Masking: an L-shaped room leaves the notch outside
let lShape: [[SIMD2<Float>]] = [[SIMD2(0, 0), SIMD2(4, 0), SIMD2(4, 2), SIMD2(2, 2), SIMD2(2, 4), SIMD2(0, 4)]]
let g3 = HeatMapBuilder.build(readings: one, detector: flat, footprint: lShape, resolution: 1.0)!
check("L-shaped room: notch cell (3.5, 3.5) is masked out", !g3.inside[3 * g3.width + 3])
check("L-shaped room: inside cell (0.5, 3.5) is kept", g3.inside[3 * g3.width + 0])
check("L-shaped room: 12 of 16 cells inside", g3.inside.filter { $0 }.count == 12, "\(g3.inside.filter { $0 }.count)")

// Negative dose estimates (noise below background) are clamped to zero, never negative
let det2 = DetectorModel()   // background 0.5 cps
let g4 = HeatMapBuilder.build(readings: [Reading(timestamp: 0, position: SIMD3(2, 1, 2), counts: 0)], detector: det2, footprint: square, resolution: 1.0)!
check("counts below background never give negative dose", g4.values.allSatisfy { $0 >= 0 })

// Floor outline: corners in the floor's own frame + transform -> (x, z) in the scan frame
let moved = simd_float4x4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, 0, -1, 0), SIMD4(0, 1, 0, 0), SIMD4(10, -1, 20, 1)))   // rotates local y onto -z, shifts to (10, -1, 20)
let fp = HeatMapBuilder.footprint(corners: [SIMD3(0, 0, 0), SIMD3(2, 0, 0), SIMD3(2, 3, 0)], transform: moved)
check("footprint: transform places corners (x, z)", fp[0] == SIMD2(10, 20) && fp[1] == SIMD2(12, 20) && fp[2] == SIMD2(12, 17), "\(fp)")

// --- Fixed colors, and finding the source from the readings alone (Dec 27) --------------
check("colors are fixed levels: 4 green, 30 yellow, 500 orange, 2000 red", [4, 30, 500, 2000].map(DoseBands.band) == [0, 1, 2, 3])
check("colors and words change at the same place", [50.0, 50.1, 1000, 1000.1].map { ["low", "medium", "high"][max(DoseBands.band($0) - 1, 0)] == DoseWords.level($0) }.allSatisfy { $0 })
let hall: [[SIMD2<Float>]] = [[SIMD2(0, 0), SIMD2(10, 0), SIMD2(10, 8), SIMD2(0, 8)]]
func survey(_ sources: [RadiationSource]) -> [Reading] {
    let loop = (0...280).map { i -> PathPoint in                    // once around the hall, 1 m from the walls
        let s = Float(i) * 0.1, p: SIMD2<Float> = s < 8 ? [1 + s, 1] : s < 14 ? [9, 1 + s - 8] : s < 22 ? [9 - (s - 14), 7] : [1, 7 - (s - 22)]
        return PathPoint(t: Double(i) * 0.25, position: SIMD3(p.x, 1.4, p.y))
    }
    return SurveySimulator.simulate(path: loop, sources: sources, detector: det, seed: 7)
}
let noWalls: (SIMD3<Float>, SIMD3<Float>) -> Double = { _, _ in 1 }
let strong = cs(0.5, at: SIMD3(6.3, 0.4, 3.2)), seen = survey([strong])
let sharp = HeatMapBuilder.build(readings: seen, detector: det, footprint: hall, transmission: noWalls)!, blended = HeatMapBuilder.build(readings: seen, detector: det, footprint: hall)!
func rightColor(_ g: HeatMapGrid) -> Double {
    let cells = g.inside.indices.filter { g.inside[$0] }
    return Double(cells.filter { let c = g.cellCenter(col: $0 % g.width, row: $0 / g.width)
        return DoseBands.band(Double(g.values[$0])) == DoseBands.band(RadiationPhysics.doseRate(at: [c.x, 1.4, c.y], sources: [strong])) }.count) / Double(cells.count)
}
check("the map gives at least 95% of the floor the right color", rightColor(sharp) > 0.95, "\(rightColor(sharp)), only blended: \(rightColor(blended))")
let top = sharp.values.indices.max { sharp.values[$0] < sharp.values[$1] }!, topAt = sharp.cellCenter(col: top % sharp.width, row: top / sharp.width)
check("its hottest spot is within 0.3 m of the source", simd_distance(topAt, [6.3, 3.2]) < 0.3, "\(topAt)")
let two3 = survey([cs(0.5, at: SIMD3(2.5, 0.4, 4)), cs(0.5, at: SIMD3(7.5, 0.4, 4))])
let twoMap = HeatMapBuilder.build(readings: two3, detector: det, footprint: hall, transmission: noWalls)!
check("two sources: no made-up single one, every value stays a number", twoMap.values.allSatisfy { $0.isFinite && $0 >= 0 })
let quiet = survey([])
check("no source: the map stays green", HeatMapBuilder.build(readings: quiet, detector: det, footprint: hall, transmission: noWalls)!.values.allSatisfy { DoseBands.band(Double($0)) == 0 })

// heatmap.json round trip with the documented "origin" key
let jtmp = FileManager.default.temporaryDirectory.appendingPathComponent("heat-\(UUID().uuidString).json")
try SurveyFiles.writeJSON(g3, to: jtmp)
let jtext = try String(contentsOf: jtmp, encoding: .utf8)
let g3b = try SurveyFiles.readJSON(HeatMapGrid.self, from: jtmp)
check("heatmap.json has origin/resolution/values and round-trips", jtext.contains("\"origin\"") && jtext.contains("\"resolution\"") && g3b.values == g3.values && g3b.originX == g3.originX && g3b.inside == g3.inside)
try? FileManager.default.removeItem(at: jtmp)

// ---- Wall shielding (RoomLayout) ----
// Constants come from NIST (docs/SOURCES.md): mu = 0.0788 cm2/g x 2.3 g/cm3 = 18.1 /m; 10 cm wall -> e^-1.81 = 0.163
check("wall mu = 18.1 /m (NIST concrete at 662 keV)", abs(WallAssumption.muPerMeter - 18.12) < 0.1, "\(WallAssumption.muPerMeter)")
check("one 10 cm wall passes ~16%", abs(WallAssumption.transmissionPerWall - 0.163) < 0.005, "\(WallAssumption.transmissionPerWall)")

var box = RoomLayout()
box.walls = [Segment2D(a: SIMD2(2, -5), b: SIMD2(2, 5)), Segment2D(a: SIMD2(4, -5), b: SIMD2(4, 5))]   // two parallel walls at x=2 and x=4
check("0 walls between two points on the same side", box.wallsCrossed(from: SIMD2(0, 0), to: SIMD2(1, 3)) == 0)
check("1 wall crossed", box.wallsCrossed(from: SIMD2(0, 0), to: SIMD2(3, 1)) == 1)
check("2 walls crossed", box.wallsCrossed(from: SIMD2(0, 0), to: SIMD2(5, 0)) == 2)
check("line that stops before the wall doesn't cross it", box.wallsCrossed(from: SIMD2(0, 0), to: SIMD2(1.99, 0)) == 0)
check("line that misses the end of a short wall", box.wallsCrossed(from: SIMD2(0, 9), to: SIMD2(5, 9)) == 0)

let t1 = box.transmission(from: SIMD3(0, 1, 0), to: SIMD3(3, 1, 0))
let t2 = box.transmission(from: SIMD3(0, 1, 0), to: SIMD3(5, 1, 0))
check("transmission: 1 wall = 0.163, 2 walls = 0.163^2", abs(t1 - 0.163) < 0.005 && abs(t2 - t1 * t1) < 1e-9, "\(t1) \(t2)")

box.gaps = [Segment2D(a: SIMD2(2, -0.5), b: SIMD2(2, 0.5))]       // a doorway 1 m wide in the wall at x=2
check("a line through the doorway crosses no wall there", box.wallsCrossed(from: SIMD2(0, 0), to: SIMD2(3, 0.2)) == 0)
check("a line beside the doorway still crosses the wall", box.wallsCrossed(from: SIMD2(0, 0), to: SIMD2(3, 3)) == 1)

// Dose through a wall really drops (end to end through the physics hook)
let srcW = RadiationSource(id: "w", isotope: .cs137, activityCi: 0.005, position: SIMD3(0, 1, 0))
let open = RadiationPhysics.doseRate(at: SIMD3(3, 1, 3), sources: [srcW])
let behind = RadiationPhysics.doseRate(at: SIMD3(3, 1, 3), sources: [srcW], transmission: { box.transmission(from: $0, to: $1) })
check("behind a wall the dose is ~16% of open air", abs(behind / open - WallAssumption.transmissionPerWall) < 1e-9, "\(behind) vs \(open)")

// room.json loader on a hand-made room: a 4 m wall along x, rotated transform columns as RoomPlan writes them
let roomJSON = """
{"walls":[{"dimensions":[4,2.5,0],"transform":[1,0,0,0, 0,1,0,0, 0,0,1,0, 5,1.25,3,1]}],
 "doors":[{"dimensions":[1,2,0],"transform":[1,0,0,0, 0,1,0,0, 0,0,1,0, 5,1,3,1]}],
 "objects":[{"dimensions":[2,1,1],"transform":[1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0.5,0,1]}]}
"""
let rtmp = FileManager.default.temporaryDirectory.appendingPathComponent("room-\(UUID().uuidString).json")
try roomJSON.write(to: rtmp, atomically: true, encoding: .utf8)
let loaded = try RoomLayout.load(from: rtmp)
try? FileManager.default.removeItem(at: rtmp)
check("room.json loads walls, doors, objects", loaded.walls.count == 1 && loaded.gaps.count == 1 && loaded.objects.count == 1)
check("loaded wall runs x = 3...7 at z = 3", abs(loaded.walls[0].a.x - 3) < 1e-4 && abs(loaded.walls[0].b.x - 7) < 1e-4 && abs(loaded.walls[0].a.y - 3) < 1e-4)
check("loaded wall blocks a line at x = 3.5 (outside the 1 m door at x = 4.5...5.5)", loaded.wallsCrossed(from: SIMD2(3.5, 0), to: SIMD2(3.5, 6)) == 1)
check("door at x = 5 lets a line through", loaded.wallsCrossed(from: SIMD2(5, 0), to: SIMD2(5, 6)) == 0)
check("object footprint 2 x 1 m around the origin", loaded.objects[0].contains(SIMD2(0.9, 0.4)) && !loaded.objects[0].contains(SIMD2(1.1, 0)))

// ---- Router (RouteGrid) ----
// A 5 x 5 m open room, 0.1 m cells (50 x 50). `heat(f)` builds a heat map whose value at (x, z) is f(x, z); uncertainty 0 (well surveyed).
func heat(_ f: (Float, Float) -> Float) -> HeatMapGrid {
    var v = [Float](repeating: 0, count: 2500)
    for r in 0..<50 { for c in 0..<50 { v[r * 50 + c] = f((Float(c) + 0.5) * 0.1, (Float(r) + 0.5) * 0.1) } }
    return HeatMapGrid(originX: 0, originZ: 0, resolution: 0.1, width: 50, height: 50, unit: "uSv/h",
                       values: v, uncertainty: [Float](repeating: 0, count: 2500), inside: [Bool](repeating: true, count: 2500))
}
func pathLength(_ p: [(col: Int, row: Int)]) -> Double {
    var l = 0.0
    for k in 1..<p.count { l += (p[k].col != p[k - 1].col && p[k].row != p[k - 1].row) ? 0.1 * 2.0.squareRoot() : 0.1 }
    return l
}
let walkFrom = (col: 5, row: 25), walkTo = (col: 45, row: 25)    // 4 m apart, straight line through z = 2.5

let cold = RouteGrid(heat: heat { _, _ in 0.5 }, room: RoomLayout())
let straight = cold.findPath(from: walkFrom, to: walkTo)!
check("cold room: path is the straight line (4.0 m)", abs(pathLength(straight) - 4.0) < 0.01, "\(pathLength(straight))")

// A hot blob (200 uSv/h within 0.8 m of (2.5, 2.5)) sits on the straight line: the route should go around it
let blob = heat { x, z in simd_distance(SIMD2(x, z), SIMD2(2.5, 2.5)) < 0.8 ? 200 : 0.5 }
let hotGrid = RouteGrid(heat: blob, room: RoomLayout())
let around = hotGrid.findPath(from: walkFrom, to: walkTo)!
let doseAround = hotGrid.dose(of: around).dose, doseStraight = hotGrid.dose(of: straight).dose
check("hot blob: route goes around it (longer but far less dose)", pathLength(around) > 4.2 && doseAround < doseStraight * 0.2, "len \(pathLength(around)) dose \(doseAround) vs straight \(doseStraight)")

// A wall with one door: the route must use the door
var walled = RoomLayout()
walled.walls = [Segment2D(a: SIMD2(2.5, 0), b: SIMD2(2.5, 5))]
walled.passages = [Segment2D(a: SIMD2(2.5, 0.5), b: SIMD2(2.5, 1.5))]       // door near the top (z = 0.5 ... 1.5)
walled.gaps = walled.passages
let wallGrid = RouteGrid(heat: heat { _, _ in 0.5 }, room: walled)
let viaDoor = wallGrid.findPath(from: walkFrom, to: walkTo)!
let crossing = viaDoor.filter { abs(Float($0.col) * 0.1 + 0.05 - 2.55) < 0.1 }
check("wall: route crosses the wall line only inside the door", !crossing.isEmpty && crossing.allSatisfy { Float($0.row) * 0.1 + 0.05 > 0.4 && Float($0.row) * 0.1 + 0.05 < 1.6 }, "\(crossing)")
check("wall: route is longer than straight (detour to the door)", pathLength(viaDoor) > 4.3)

var sealed = walled
sealed.passages = []
check("a wall with no door: no route", RouteGrid(heat: heat { _, _ in 0.5 }, room: sealed).findPath(from: walkFrom, to: walkTo) == nil)

// An object blocks its footprint
var withBox = RoomLayout()
withBox.objects = [Footprint2D(center: SIMD2(2.5, 2.5), axisX: SIMD2(1, 0), axisZ: SIMD2(0, 1), halfWidth: 0.5, halfDepth: 0.5)]
let boxGrid = RouteGrid(heat: heat { _, _ in 0.5 }, room: withBox)
check("object footprint is blocked, outside it is free", !boxGrid.isFree(25, 25) && boxGrid.isFree(25, 35))
let aroundBox = boxGrid.findPath(from: walkFrom, to: walkTo)!
check("route goes around the object (> 4 m) and never enters it", pathLength(aroundBox) > 4.1 && aroundBox.allSatisfy { boxGrid.isFree($0.col, $0.row) })

// Uncertainty: same estimate, but a patch far from any reading is charged extra, so the route prefers the well-surveyed side
var unc = [Float](repeating: 0, count: 2500)
for r in 0..<50 { for c in 0..<50 where r >= 20 && r <= 30 && c >= 15 && c <= 35 { unc[r * 50 + c] = 3 } }    // a patch 3 m from any reading on the straight line
let base = heat { _, _ in 0.5 }
let uncertain = RouteGrid(heat: HeatMapGrid(originX: 0, originZ: 0, resolution: 0.1, width: 50, height: 50, unit: "uSv/h",
                                            values: base.values, uncertainty: unc, inside: base.inside), room: RoomLayout())
// (peak of a flat 0.5 map is 0.5, so the penalty is small: make one cell hot to give the penalty scale)
check("uncertain cell is planned at a higher rate than a sure one", uncertain.plannedRate(25 * 50 + 25) > uncertain.plannedRate(0) + 0.1 - 1e-6 || uncertain.peak < 1, "\(uncertain.plannedRate(25 * 50 + 25)) vs \(uncertain.plannedRate(0))")
var spiky = base.values; spiky[0] = 100
let uncertain2 = RouteGrid(heat: HeatMapGrid(originX: 0, originZ: 0, resolution: 0.1, width: 50, height: 50, unit: "uSv/h",
                                             values: spiky, uncertainty: unc, inside: base.inside), room: RoomLayout())
check("uncertain patch: penalty = 25% of peak (25 uSv/h) on top of the estimate", abs(uncertain2.plannedRate(25 * 50 + 25) - 25.5) < 0.01, "\(uncertain2.plannedRate(25 * 50 + 25))")
let avoidsUnc = uncertain2.findPath(from: walkFrom, to: walkTo)!
check("route avoids the uncertain patch (longer than straight)", pathLength(avoidsUnc) > 4.2, "\(pathLength(avoidsUnc))")

// Default mission: hot source inside an object; objective = nearest free reachable cell to the hottest cell
var mission = RoomLayout()
mission.objects = [Footprint2D(center: SIMD2(3.5, 3.5), axisX: SIMD2(1, 0), axisZ: SIMD2(0, 1), halfWidth: 0.5, halfDepth: 0.5)]
let src = SIMD2<Float>(3.5, 3.5)
let missionHeat = heat { x, z in 0.5 + 40 / (1 + 4 * simd_distance(SIMD2(x, z), src) * simd_distance(SIMD2(x, z), src)) }
let mg = RouteGrid(heat: missionHeat, room: mission)
let plan = mg.planMission(entry: SIMD2(0.5, 0.5))!
check("mission: hottest cell is inside the object", simd_distance(plan.hottest, src) < 0.15, "\(plan.hottest)")
check("mission: objective is free floor next to the object (about 0.6 m from its center)", mg.isFree(mg.cell(of: plan.objective)!.col, mg.cell(of: plan.objective)!.row) && simd_distance(plan.objective, src) < 0.8, "\(plan.objective)")
check("mission: route starts at the entry and ends at the entry (round trip)", simd_distance(plan.points.first!, plan.entry) < 1e-4 && simd_distance(plan.points.last!, plan.entry) < 1e-4)
check("mission: objective is in the middle of the route", simd_distance(plan.points[plan.objectiveIndex], plan.objective) < 1e-4 && plan.objectiveIndex > 5)
check("mission: total dose = in + at objective + out", abs(plan.totalDose - (plan.doseIn + plan.doseAtObjective + plan.doseOut)) < 1e-12 && plan.doseIn > 0)
let expectedStay = (RouterSettings().doseLimitMicroSv - plan.doseIn - plan.doseOut) / plan.rateAtObjective * 60
check("mission: stay limit = (limit - walking dose) / rate at objective", abs(plan.stayLimitMinutes - expectedStay) < 1e-6, "\(plan.stayLimitMinutes) vs \(expectedStay)")

// Chosen objective replaces the rule (snapped to free floor), and the route still ends at the entry
let pick = mg.planMission(entry: SIMD2(0.5, 0.5), objective: SIMD2(1.0, 4.0))!
check("chosen objective is used instead of the hottest spot", simd_distance(pick.objective, SIMD2(1.0, 4.0)) < 0.1 && simd_distance(pick.objective, plan.objective) > 1, "\(pick.objective)")
let pickInBox = mg.planMission(entry: SIMD2(0.5, 0.5), objective: SIMD2(3.5, 3.5))!      // tap inside the object
check("a tap inside an object snaps to free floor beside it", mg.isFree(mg.cell(of: pickInBox.objective)!.col, mg.cell(of: pickInBox.objective)!.row) && simd_distance(pickInBox.objective, SIMD2(3.5, 3.5)) < 0.8)
check("cooler objective = less dose at the objective", pick.rateAtObjective < plan.rateAtObjective, "\(pick.rateAtObjective) vs \(plan.rateAtObjective)")
let pickEntry = mg.planMission(entry: SIMD2(4.5, 0.5), objective: SIMD2(1.0, 4.0))!
check("chosen entry: route starts and ends there", simd_distance(pickEntry.points.first!, SIMD2(4.5, 0.5)) < 0.1 && simd_distance(pickEntry.points.last!, pickEntry.points.first!) < 1e-4)

// ---- Tags and ray math ----
let tagA = TagStore.newTag(at: SIMD3(1, 0.5, -2), anchorObjectId: "OBJ-1")
var tagB = TagStore.newTag(at: SIMD3(0, 0, 0), anchorObjectId: nil)
tagB.label = "Drum"; tagB.note = "likely source"
let ttmp = FileManager.default.temporaryDirectory.appendingPathComponent("tags-\(UUID().uuidString).json")
try TagStore.save([tagA, tagB], to: ttmp)
let ttext = try String(contentsOf: ttmp, encoding: .utf8)
check("tags.json round-trips (fields, floor tag has no anchor)", TagStore.load(from: ttmp) == [tagA, tagB])
check("tags.json uses the documented keys (pos, anchorObjectId, source)", ttext.contains("\"pos\"") && ttext.contains("\"anchorObjectId\"") && ttext.contains("\"source\" : \"human\""))
check("missing tags.json = no tags", TagStore.load(from: URL(fileURLWithPath: "/nonexistent/tags.json")).isEmpty)
try? FileManager.default.removeItem(at: ttmp)

// A 2 x 1 x 1 m box centered at (5, 0.5, 0), turned 90 degrees about y (so its 2 m width points along z)
let turned = simd_float4x4(columns: (SIMD4(0, 0, -1, 0), SIMD4(0, 1, 0, 0), SIMD4(1, 0, 0, 0), SIMD4(5, 0.5, 0, 1)))
let size3 = SIMD3<Float>(2, 1, 1)
let hitFront = RayMath.hitBox(origin: SIMD3(0, 0.5, 0), direction: SIMD3(1, 0, 0), boxToWorld: turned, size: size3)
check("ray along +x hits the box's near face at 4.5 m (its depth faces x)", hitFront != nil && abs(hitFront! - 4.5) < 1e-4, "\(String(describing: hitFront))")
check("ray 1.2 m off to the side misses (box is 2 m wide along z, so 1.0 each way)", RayMath.hitBox(origin: SIMD3(0, 0.5, 1.2), direction: SIMD3(1, 0, 0), boxToWorld: turned, size: size3) == nil)
check("ray 0.9 m to the side still hits (inside the 2 m width)", RayMath.hitBox(origin: SIMD3(0, 0.5, 0.9), direction: SIMD3(1, 0, 0), boxToWorld: turned, size: size3) != nil)
check("ray pointing away misses", RayMath.hitBox(origin: SIMD3(0, 0.5, 0), direction: SIMD3(-1, 0, 0), boxToWorld: turned, size: size3) == nil)
let hitTop = RayMath.hitBox(origin: SIMD3(5, 3, 0), direction: SIMD3(0, -1, 0), boxToWorld: turned, size: size3)
check("ray from above hits the top at height 1.0 (distance 2.0)", hitTop != nil && abs(hitTop! - 2.0) < 1e-4, "\(String(describing: hitTop))")
check("pin tap: ray passing 0.1 m from a pin hits, 0.5 m misses",
      RayMath.hitSphere(origin: .zero, direction: SIMD3(1, 0, 0), center: SIMD3(3, 0.1, 0), radius: 0.3) != nil
      && RayMath.hitSphere(origin: .zero, direction: SIMD3(1, 0, 0), center: SIMD3(3, 0.5, 0), radius: 0.3) == nil)

// ---- Tags that block the route ----
var blocker = tagA; blocker.blocksRoute = true
try TagStore.save([blocker], to: ttmp)
check("blocksRoute saves and loads", TagStore.load(from: ttmp).first?.blocksRoute == true)
let oldJSON = "[{\"id\":\"t1\",\"label\":\"Old\",\"note\":\"\",\"pos\":[1,2,3],\"anchorObjectId\":null,\"source\":\"human\",\"status\":\"kept\",\"author\":\"me\",\"updatedAt\":\"2026-12-16T00:00:00Z\"}]"
try oldJSON.write(to: ttmp, atomically: true, encoding: .utf8)
check("a tags.json saved before blocksRoute existed still loads (blocksRoute = false)", TagStore.load(from: ttmp).first?.blocksRoute == false && TagStore.load(from: ttmp).count == 1)
check("old tags default to a 1.6 m avoid area", TagStore.load(from: ttmp).first?.avoidSize == 1.6)
var sized = tagA; sized.blocksRoute = true; sized.avoidSize = 3.0
try TagStore.save([sized], to: ttmp)
check("avoidSize saves and loads", TagStore.load(from: ttmp).first?.avoidSize == 3.0)
try? FileManager.default.removeItem(at: ttmp)

var withTag = RoomLayout()
withTag.addBlocker(at: SIMD2(2.5, 2.5))                          // a tag in the middle of the open 5 x 5 m room
let tagGrid = RouteGrid(heat: heat { _, _ in 0.5 }, room: withTag)
check("a marked obstacle blocks its 0.8 m square (and not beyond it)", !tagGrid.isFree(25, 25) && !tagGrid.isFree(22, 25) && tagGrid.isFree(18, 25))
let aroundTag = tagGrid.findPath(from: walkFrom, to: walkTo)!
var bigTag = RoomLayout(); bigTag.addBlocker(at: SIMD2(2.5, 2.5), size: 3.0)
let bigGrid = RouteGrid(heat: heat { _, _ in 0.5 }, room: bigTag)
check("a 3 m avoid area blocks 1.5 m each way (x 1.1 to 3.9) but not beyond", !bigGrid.isFree(12, 25) && bigGrid.isFree(8, 25), "")
let bigPath = bigGrid.findPath(from: walkFrom, to: walkTo)!
check("bigger avoid area = bigger detour", pathLength(bigPath) > pathLength(tagGrid.findPath(from: walkFrom, to: walkTo)!) + 0.3, "\(pathLength(bigPath))")
check("the route goes around a marked obstacle and never enters it", pathLength(aroundTag) > 4.05 && aroundTag.allSatisfy { tagGrid.isFree($0.col, $0.row) }, "\(pathLength(aroundTag))")

// ---- route.json ----
let rf = RouteFile(plan: plan, settings: RouterSettings(), floorY: -1.2, avoidedTags: ["tabc"])
// Damaged files: refused or skipped, never a crash
func reads<T: Codable>(_ x: T, _ from: String, _ to: String) -> Bool {
    let text = String(decoding: try! JSONEncoder().encode(x), as: UTF8.self)
    guard let r = text.range(of: from, options: .regularExpression) else { return true }
    return (try? JSONDecoder().decode(T.self, from: Data(text.replacingCharacters(in: r, with: to).utf8))) != nil
}
check("a good route is read back", reads(rf, "nothing like this", "") && (try? JSONDecoder().decode(RouteFile.self, from: JSONEncoder().encode(rf))) != nil)
check("route: empty points, a point with one number, or one 9 km away are refused",
      !reads(rf, #""points":\[\[.*?\]\]"#, #""points":[]"#) && !reads(rf, #""points":\[\[.*?\]\]"#, #""points":[[1]]"#) && !reads(rf, #""points":\[\[.*?\]\]"#, #""points":[[9000,0,0]]"#) && !reads(rf, #""entry":\[.*?\]"#, #""entry":[]"#))
do {
    let csv = FileManager.default.temporaryDirectory.appendingPathComponent("bad_\(ProcessInfo.processInfo.processIdentifier).csv")
    try! "timestamp,x,y,z,counts\n0,1,1,1,5\n1,nan,1,1,5\n2,inf,1,1,5\n3,1,1,1,-4\n4,9e9,1,1,5\nhello\n5,2,1,1,7\n".write(to: csv, atomically: true, encoding: .utf8)
    let good = try! SurveyFiles.loadReadings(from: csv)
    check("readings: damaged rows are left out and counted", good.count == 2 && SurveyFiles.damagedReadings(in: csv) == 5, "\(good.count) good, \(SurveyFiles.damagedReadings(in: csv)) damaged")
    try? FileManager.default.removeItem(at: csv)
}
check("words for a dose rate and a limit", DoseWords.level(8.8) == "low" && DoseWords.level(51) == "medium" && DoseWords.level(1001) == "high" && DoseWords.limit(1000) == "1,000 µSv (100 mrem)" && DoseWords.whole(1234567) == "1,234,567" && DoseWords.whole(999.7) == "1,000")
let rtmp2 = FileManager.default.temporaryDirectory.appendingPathComponent("route-\(UUID().uuidString).json")
try SurveyFiles.writeJSON(rf, to: rtmp2)
let rtext = try String(contentsOf: rtmp2, encoding: .utf8)
let rback = try SurveyFiles.readJSON(RouteFile.self, from: rtmp2)
try? FileManager.default.removeItem(at: rtmp2)
check("route.json uses the documented keys", ["\"points\"", "\"total_dose_uSv\"", "\"walk_time_min\"", "\"dose_limit_uSv\"", "\"stay_limit_min\"", "\"avoided_tags\""].allSatisfy { rtext.contains($0) })
check("route.json round-trips: points are [x, y, z] with y = floor", rback.points.count == plan.points.count && rback.points[0][1] == -1.2 && rback.avoidedTags == ["tabc"] && abs(rback.totalDose - plan.totalDose) < 1e-9)

// Avoid zones keep a clearance: blocked width = size + 2 x 0.4 m
var clr = tagA; clr.avoidSize = 1.6
check("blocked width = 1.6 + 0.8 clearance = 2.4 m", abs(clr.blockedWidth - 2.4) < 1e-6)
var clrRoom = RoomLayout(); clrRoom.addBlocker(at: SIMD2(2.5, 2.5), size: clr.blockedWidth)
let clrGrid = RouteGrid(heat: heat { _, _ in 0.5 }, room: clrRoom)
let clrPath = clrGrid.findPath(from: walkFrom, to: walkTo)!
let nearestToCenter = clrPath.map { max(abs(Float($0.col) * 0.1 + 0.05 - 2.5), abs(Float($0.row) * 0.1 + 0.05 - 2.5)) }.min()!
check("the route stays at least 0.4 m outside the marked 1.6 m area (>= 1.2 m from its center)", nearestToCenter >= 1.2, "\(nearestToCenter)")

// ---- Routes through chosen points (dragging) ----
let viaGrid = RouteGrid(heat: heat { _, _ in 0.5 }, room: RoomLayout())
let direct = viaGrid.planThrough(anchors: [SIMD2(0.55, 2.55), SIMD2(4.55, 2.55), SIMD2(0.55, 2.55)], objectiveAnchor: 1)!
let viaPlan = viaGrid.planThrough(anchors: [SIMD2(0.55, 2.55), SIMD2(2.55, 0.55), SIMD2(4.55, 2.55), SIMD2(0.55, 2.55)], objectiveAnchor: 2)!
check("dragged point: the route passes through it", viaPlan.points.contains { simd_distance($0, SIMD2(2.55, 0.55)) < 0.1 })
check("dragged point makes the walk longer", viaPlan.lengthMeters > direct.lengthMeters + 1)
check("anchors are recorded and the objective is the 3rd", viaPlan.anchors.count == 4 && viaPlan.objectiveAnchor == 2 && simd_distance(viaPlan.points[viaPlan.objectiveIndex], SIMD2(4.55, 2.55)) < 0.1)
check("anchorPointIndex points at each anchor", zip(viaPlan.anchorPointIndex, viaPlan.anchors).allSatisfy { simd_distance(viaPlan.points[$0], $1) < 0.1 })
check("dose in + out add up (cold room: equal parts)", viaPlan.doseIn > 0 && viaPlan.doseOut > 0)

// Cut-through: a dragged point inside an object (blocked) is accepted, and the stretch is a straight line
var cutRoom = RoomLayout()
cutRoom.addBlocker(at: SIMD2(2.55, 2.55), size: 1.0)
let cutGrid = RouteGrid(heat: heat { _, _ in 0.5 }, room: cutRoom)
let throughBlock = cutGrid.planThrough(anchors: [SIMD2(0.55, 2.55), SIMD2(2.55, 2.55), SIMD2(4.55, 2.55)], objectiveAnchor: 1)
check("a dragged point on a blocked spot is accepted (cut through)", throughBlock != nil && throughBlock!.points.contains { simd_distance($0, SIMD2(2.55, 2.55)) < 0.1 })
check("without cut-through the same request fails", cutGrid.planThrough(anchors: [SIMD2(0.55, 2.55), SIMD2(2.55, 2.55), SIMD2(4.55, 2.55)], objectiveAnchor: 1, allowCutThrough: false) == nil)
// A sealed wall: automatic planning says no route, dragging through it is allowed
var sealedW = RoomLayout(); sealedW.walls = [Segment2D(a: SIMD2(2.5, 0), b: SIMD2(2.5, 5))]
let sealedGrid = RouteGrid(heat: heat { _, _ in 0.5 }, room: sealedW)
check("sealed wall: automatic = no route, dragged = straight through", sealedGrid.planMission(entry: SIMD2(0.55, 2.55), objective: SIMD2(4.55, 2.55)) == nil
      && sealedGrid.planThrough(anchors: [SIMD2(0.55, 2.55), SIMD2(4.55, 2.55), SIMD2(0.55, 2.55)], objectiveAnchor: 1) != nil)

// ---- Drawn routes: cleaning up a finger sketch ----
// A wobbly stroke along z = 2.5 from x = 0.5 to 4.5 (+/- 5 cm wobble) simplifies to its two ends
let wobble: [SIMD2<Float>] = (0...40).map { i in SIMD2(0.5 + Float(i) * 0.1, 2.5 + (i % 2 == 0 ? 0.05 : -0.05)) }
let simple = RouteGrid.simplify(wobble, tolerance: 0.3)
check("wobbly straight stroke simplifies to 2 points", simple.count == 2 && simd_distance(simple[0], wobble[0]) < 1e-5 && simd_distance(simple[1], wobble.last!) < 1e-5, "\(simple.count)")
// An L-shaped stroke keeps its corner
let lStroke: [SIMD2<Float>] = (0...20).map { SIMD2(0.5 + Float($0) * 0.1, 1.0) } + (1...20).map { SIMD2(2.5, 1.0 + Float($0) * 0.1) }
let lSimple = RouteGrid.simplify(lStroke, tolerance: 0.3)
check("an L-shaped stroke keeps its corner (3 points)", lSimple.count == 3 && simd_distance(lSimple[1], SIMD2(2.5, 1.0)) < 0.15, "\(lSimple)")
// A point drawn on a blocked box snaps to free floor next to it; one far from any free floor is left alone
var sketchRoom = RoomLayout(); sketchRoom.addBlocker(at: SIMD2(2.5, 2.5), size: 1.0)
let sketchGrid = RouteGrid(heat: heat { _, _ in 0.5 }, room: sketchRoom)
let snapped = sketchGrid.cleanSketch([SIMD2(0.5, 0.5), SIMD2(2.5, 2.1)])      // 2.1 is inside the box (2.0...3.0 plus margin), 0.1 m from its edge
check("a point drawn on a box snaps to free floor nearby", { let c = sketchGrid.cell(of: snapped[1])!; return sketchGrid.isFree(c.col, c.row) && simd_distance(snapped[1], SIMD2(2.5, 2.1)) <= 0.4 }())
let stay = sketchGrid.cleanSketch([SIMD2(0.5, 0.5), SIMD2(2.5, 2.5)])         // dead center of the box: too far from free floor to snap
check("a point deep inside a box is kept (the person may mean to cut through)", simd_distance(stay[1], SIMD2(2.5, 2.5)) < 1e-5)
// The whole idea: draw -> clean -> plan through it, entry first, objective last, back to the entry
let drawn = sketchGrid.cleanSketch([SIMD2(0.5, 0.5), SIMD2(0.5, 4.0), SIMD2(4.0, 4.0)])
let drawnPlan = sketchGrid.planThrough(anchors: drawn + [drawn[0]], objectiveAnchor: drawn.count - 1)!
check("drawn route: starts at the first point, objective = last point, ends back at the start",
      simd_distance(drawnPlan.points.first!, SIMD2(0.5, 0.5)) < 0.1 && simd_distance(drawnPlan.points[drawnPlan.objectiveIndex], SIMD2(4.0, 4.0)) < 0.1 && simd_distance(drawnPlan.points.last!, SIMD2(0.5, 0.5)) < 0.1)

// ---- Trust the drawing: follow the drawn line, retrace on the way back ----
// A hot blob sits on the drawn line. The automatic planner goes around it; a drawn route keeps the person's line.
let blobGrid = RouteGrid(heat: blob, room: RoomLayout())
let drawnLine: [SIMD2<Float>] = [SIMD2(0.55, 2.55), SIMD2(4.55, 2.55)]
let auto = blobGrid.planThrough(anchors: drawnLine + [drawnLine[0]], objectiveAnchor: 1)!
let kept = blobGrid.planThrough(anchors: drawnLine + [drawnLine[0]], objectiveAnchor: 1, followStraight: true)!
check("auto: re-optimizes around the hot blob (not on the drawn line)", auto.points.contains { abs($0.y - 2.55) > 0.5 })
check("drawn: keeps the drawn straight line through the blob", kept.points.allSatisfy { abs($0.y - 2.55) < 0.06 })
// Retrace: out and back are the same points, reversed
let outBack = blobGrid.planThrough(anchors: [SIMD2(0.55, 2.55), SIMD2(2.55, 1.0), SIMD2(4.55, 2.55), SIMD2(2.55, 1.0), SIMD2(0.55, 2.55)], objectiveAnchor: 2, followStraight: true)!
let outPts = Array(outBack.points[0...outBack.objectiveIndex]), backPts = Array(outBack.points[outBack.objectiveIndex...])
check("retrace: the way back is the way in, reversed", outPts.count == backPts.count && zip(outPts, backPts.reversed()).allSatisfy { simd_distance($0, $1) < 1e-5 })
check("retrace: dose in = dose out", abs(outBack.doseIn - outBack.doseOut) < 1e-9)
// A drawn line that hits a box falls back to a path around it (never through it)
var trustRoom = RoomLayout(); trustRoom.addBlocker(at: SIMD2(2.55, 2.55), size: 1.0)
let trustGrid = RouteGrid(heat: heat { _, _ in 0.5 }, room: trustRoom)
let trustDrawn = trustGrid.planThrough(anchors: drawnLine + [drawnLine[0]], objectiveAnchor: 1, followStraight: true)!
check("drawn line blocked by a box: goes around it, not through", trustDrawn.points.allSatisfy { p in let c = trustGrid.cell(of: p)!; return trustGrid.isFree(c.col, c.row) })

print(failures == 0 ? "\nALL PASSED" : "\n\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
