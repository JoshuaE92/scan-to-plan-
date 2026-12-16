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

print(failures == 0 ? "\nALL PASSED" : "\n\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
