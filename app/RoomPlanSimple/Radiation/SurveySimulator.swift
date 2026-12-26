/*
Scan-to-Plan addition (not part of the original sample).

Simulated radiation, step 2: walk the scan path like a survey robot and log detector readings.
Pure Foundation + simd (no screens), so it also compiles and is tested on the Mac.

A reading is exactly what a real survey robot logs: when, where, and how many counts.
File format = the Manchester data's columns: "timestamp","x","y","z","counts"  (see docs/ARCHITECTURE.md).
*/

import Foundation
import simd

struct PathPoint {
    let t: Double                   // seconds since the scan started
    let position: SIMD3<Float>      // meters, scan frame (y up)
}

struct Reading {
    let timestamp: Double           // seconds since the survey started
    let position: SIMD3<Float>
    let counts: Int
}

enum SurveyError: LocalizedError {
    case badFile(String)
    var errorDescription: String? {
        switch self { case .badFile(let message): return message }
    }
}

enum SurveyFiles {

    /// No scan reaches this far (meters from where it began). Farther, or not a number at all = a damaged file
    static let farthest: Float = 500
    static func isPlausible(_ p: SIMD3<Float>) -> Bool { [p.x, p.y, p.z].allSatisfy { $0.isFinite && abs($0) <= farthest } }

    /// scan_path.csv: header "t,x,y,z", then one row per path sample
    static func loadPath(from url: URL) throws -> [PathPoint] {
        let points: [PathPoint] = try rows(of: url).compactMap { f in
            guard f.count >= 4, let t = Double(f[0]), let x = Float(f[1]), let y = Float(f[2]), let z = Float(f[3]), t.isFinite, isPlausible([x, y, z]) else { return nil }
            return PathPoint(t: t, position: SIMD3(x, y, z))
        }
        guard points.count >= 2 else { throw SurveyError.badFile("\(url.lastPathComponent) has fewer than 2 usable rows") }
        return points
    }

    /// readings.csv: "timestamp","x","y","z","counts"
    static func writeReadings(_ readings: [Reading], to url: URL) throws {
        var text = "\"timestamp\",\"x\",\"y\",\"z\",\"counts\"\n"
        for r in readings {
            text += String(format: "%.3f,%.4f,%.4f,%.4f,%d\n", r.timestamp, r.position.x, r.position.y, r.position.z, r.counts)
        }
        try PlanVersions.checkOpen(url)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    static func loadReadings(from url: URL) throws -> [Reading] {
        let list: [Reading] = try rows(of: url).compactMap { f in
            guard f.count >= 5, let t = Double(f[0]), let x = Float(f[1]), let y = Float(f[2]), let z = Float(f[3]), let c = Int(f[4]), c >= 0, t.isFinite, isPlausible([x, y, z]) else { return nil }
            return Reading(timestamp: t, position: SIMD3(x, y, z), counts: c)
        }
        guard !list.isEmpty else { throw SurveyError.badFile("\(url.lastPathComponent) has no usable rows") }
        return list
    }

    /// Rows of readings.csv that can't be used (the header isn't one of them)
    static func damagedReadings(in url: URL) -> Int {
        guard let all = try? rows(of: url), let good = try? loadReadings(from: url) else { return 0 }
        return max(all.filter { !$0.joined().isEmpty && $0.first != "timestamp" }.count - good.count, 0)
    }

    static func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
        try PlanVersions.checkOpen(url)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }

    static func readJSON<T: Decodable>(_ type: T.Type, from url: URL) throws -> T {
        try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }

    /// Splits a CSV into fields, dropping quotes. Header rows fall out because their fields aren't numbers.
    private static func rows(of url: URL) throws -> [[String]] {
        try String(contentsOf: url, encoding: .utf8)
            .split(whereSeparator: \.isNewline)
            .map { $0.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")) } }
    }
}

enum SurveySimulator {

    /// The path position at each whole `interval` seconds (linear between the two nearest path samples)
    static func resample(path: [PathPoint], interval: Double) -> [PathPoint] {
        guard let first = path.first, let last = path.last, interval > 0 else { return [] }
        var out: [PathPoint] = []
        var i = 0
        var t = first.t
        while t <= last.t + 1e-9 {
            while i < path.count - 2 && path[i + 1].t < t { i += 1 }
            let a = path[i], b = path[i + 1]
            let span = b.t - a.t
            let f = span > 0 ? Float(min(max((t - a.t) / span, 0), 1)) : 0
            out.append(PathPoint(t: t - first.t, position: a.position + (b.position - a.position) * f))
            t += interval
        }
        return out
    }

    /// One reading per detector dwell along the path: physics (true dose) -> detector (random counts)
    static func simulate(
        path: [PathPoint],
        sources: [RadiationSource],
        detector: DetectorModel,
        seed: UInt64,
        transmission: (SIMD3<Float>, SIMD3<Float>) -> Double = { _, _ in 1 }
    ) -> [Reading] {
        var rng = SeededGenerator(seed: seed)
        return resample(path: path, interval: detector.dwellSeconds).map { p in
            let dose = RadiationPhysics.doseRate(at: p.position, sources: sources, transmission: transmission)
            return Reading(timestamp: p.t, position: p.position, counts: detector.sampleCounts(doseRate: dose, using: &rng))
        }
    }
}
