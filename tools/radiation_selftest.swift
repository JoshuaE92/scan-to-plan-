// Self-test for RoomPlanExampleApp/RoomPlanSimple/RadiationModel.swift. Run on the Mac:
//   tools/run_radiation_selftest.sh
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

// heatmap.json round trip with the documented "origin" key
let jtmp = FileManager.default.temporaryDirectory.appendingPathComponent("heat-\(UUID().uuidString).json")
try SurveyFiles.writeJSON(g3, to: jtmp)
let jtext = try String(contentsOf: jtmp, encoding: .utf8)
let g3b = try SurveyFiles.readJSON(HeatMapGrid.self, from: jtmp)
check("heatmap.json has origin/resolution/values and round-trips", jtext.contains("\"origin\"") && jtext.contains("\"resolution\"") && g3b.values == g3.values && g3b.originX == g3.originX && g3b.inside == g3.inside)
try? FileManager.default.removeItem(at: jtmp)

print(failures == 0 ? "\nALL PASSED" : "\n\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
