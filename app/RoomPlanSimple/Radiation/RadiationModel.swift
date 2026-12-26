/*
Scan-to-Plan addition (not part of the original sample).

Simulated radiation, step 1: the physics and the detector. No screens, no AR, so it can be tested alone.

Two stages, the same as a real survey:
  1. PHYSICS: hidden sources -> true dose rate at a point (inverse-square law, optional wall shielding)
  2. DETECTOR: dose rate -> integer COUNTS (background + calibration + Poisson noise)
The rest of the app only ever sees counts and positions, like a real survey robot's log
(see docs/ARCHITECTURE.md, "Robot compatibility"). Everything here is SIMULATED.

Units: meters, y up (the scan frame). Dose rate in microsieverts per hour (uSv/h).
*/

import Foundation
import simd

// MARK: - Sources (the hidden answer key)

enum Isotope: String, Codable {
    // Dose-rate constant: rem/h per curie at 1 m (point source, bare).
    // Cs-137 = 0.29 (Peplow, ORNL 2020; see docs/SOURCES.md). Only add an isotope after its constant is sourced.
    case cs137 = "Cs-137"

    var remPerHourPerCurieAt1m: Double {
        switch self {
        case .cs137: return 0.29
        }
    }
}

struct RadiationSource: Codable {
    let id: String
    let isotope: Isotope
    let activityCi: Double
    let position: SIMD3<Float>      // meters, scan frame

    // Matches sources.json in docs/ARCHITECTURE.md: {"id","isotope","activity_Ci","pos":[x,y,z]}
    enum CodingKeys: String, CodingKey {
        case id, isotope
        case activityCi = "activity_Ci"
        case position = "pos"
    }
}

// MARK: - Physics: true dose rate

enum RadiationPhysics {

    static let microSievertPerRem = 10_000.0     // 1 rem = 10 mSv = 10,000 uSv
    static let minDistance = 0.3                  // m. Closer than this is treated as 0.3 m (avoids dividing by ~0)

    /// Dose rate (uSv/h) at `point` from all sources.
    /// `transmission(from, to)` returns the fraction of radiation that survives the walls between two points
    /// (1 = nothing in the way, 0.5 = half is absorbed). Default: open air.
    static func doseRate(
        at point: SIMD3<Float>,
        sources: [RadiationSource],
        transmission: (SIMD3<Float>, SIMD3<Float>) -> Double = { _, _ in 1 }
    ) -> Double {
        var total = 0.0
        for source in sources {
            let r = max(Double(simd_distance(point, source.position)), minDistance)
            let atOneMeter = source.isotope.remPerHourPerCurieAt1m * source.activityCi * microSievertPerRem
            // dose_rate = Gamma * A * e^(-mu*x) / r^2     (the e^(-mu*x) part is `transmission`)
            total += atOneMeter * transmission(source.position, point) / (r * r)
        }
        return total
    }

    /// Fraction that survives a shield of thickness x (m) with attenuation coefficient mu (1/m): e^(-mu*x)
    static func transmission(thickness x: Double, mu: Double) -> Double {
        exp(-mu * x)
    }
}

// MARK: - Detector: dose rate -> counts

/// What the survey instrument looks like to the software. The numbers are simulated and are saved next
/// to the readings (detector.json) so a reader knows how to turn counts back into dose.
struct DetectorModel: Codable {
    var dwellSeconds = 1.0            // one reading per second, like the Manchester data
    var backgroundCps = 0.5           // counts per second with no source nearby
    var cpsPerMicroSvPerHour = 3.0    // calibration: counts per second for 1 uSv/h
    var name = "simulated detector"

    // Matches detector.json in docs/ARCHITECTURE.md
    enum CodingKeys: String, CodingKey {
        case dwellSeconds = "dwell_s"
        case backgroundCps = "background_cps"
        case cpsPerMicroSvPerHour = "cps_per_uSv_h"
        case name = "detector"
    }

    /// Average counts per second the detector would see at this dose rate
    func expectedCps(doseRate: Double) -> Double {
        backgroundCps + cpsPerMicroSvPerHour * doseRate
    }

    /// One reading: a random whole number of counts (Poisson), like a real detector's dwell
    func sampleCounts<G: RandomNumberGenerator>(doseRate: Double, using rng: inout G) -> Int {
        PoissonSampler.sample(mean: expectedCps(doseRate: doseRate) * dwellSeconds, using: &rng)
    }

    /// Counts back to a dose-rate estimate (what the heat map uses). Can be slightly negative from noise.
    func doseRateEstimate(counts: Int) -> Double {
        (Double(counts) / dwellSeconds - backgroundCps) / cpsPerMicroSvPerHour
    }
}

// MARK: - Random numbers

enum PoissonSampler {
    /// A random whole number with the given average. Small means use Knuth's method (exact);
    /// big means use a bell-curve approximation (a Poisson with a large mean is almost a bell curve).
    static func sample<G: RandomNumberGenerator>(mean: Double, using rng: inout G) -> Int {
        guard mean > 0 else { return 0 }
        if mean < 30 {
            let limit = exp(-mean)
            var k = 0
            var p = 1.0
            repeat {
                k += 1
                p *= Double.random(in: 0..<1, using: &rng)
            } while p > limit
            return k - 1
        }
        let u1 = Double.random(in: Double.leastNonzeroMagnitude..<1, using: &rng)
        let u2 = Double.random(in: 0..<1, using: &rng)
        let gaussian = sqrt(-2 * log(u1)) * cos(2 * .pi * u2)     // Box-Muller
        return max(0, Int((mean + sqrt(mean) * gaussian).rounded()))
    }
}

/// A small random generator you can seed, so the same seed always gives the same "survey".
/// (Swift's built-in generator can't be seeded.) SplitMix64.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Plain words next to a dose rate, the same on every screen. Never "safe": low is only lower.
/// 50 µSv/h = above it DOE speaks of a radiation area (10 CFR 835.2). 1,000 µSv/h = above it a high radiation area.
extension String {
    /// For text on screen: a number and its unit stay on one line, and "µSv/h" doesn't break after the slash
    var unbrokenUnits: String {
        replacingOccurrences(of: " µSv", with: "\u{00A0}µSv").replacingOccurrences(of: "µSv/h", with: "µSv/\u{2060}h").replacingOccurrences(of: " mrem", with: "\u{00A0}mrem")
    }
}

enum DoseWords {
    static let raised = 50.0, high = 1000.0                 // µSv/h
    static func level(_ rate: Double) -> String { rate > high ? "high" : rate > raised ? "raised" : "low" }
    /// "1,000 µSv (100 mrem)"
    static func limit(_ microSv: Double) -> String { "\(whole(microSv)) µSv (\(whole(microSv / 10)) mrem)" }
    static func whole(_ v: Double) -> String {
        let digits = String(Int(v.rounded()))
        guard digits.count > 3 else { return digits }
        return String(digits.reversed().enumerated().flatMap { $0 > 0 && $0 % 3 == 0 ? [",", $1] : [$1] }.reversed())
    }
}
