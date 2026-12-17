/*
Scan-to-Plan addition (not part of the original sample).

The room as plain 2D geometry (x, z in meters, y is up and ignored), read straight from room.json.
Pure Foundation + simd, so the Mac tests and the app share it. Two users:
  - wall SHIELDING (this file): how much radiation survives the walls between two points
  - the ROUTER (Router.swift): which grid cells are blocked

ASSUMPTION (labeled, SIMULATED): RoomPlan walls have ZERO thickness, so the wall material and thickness
below are our own choice, not measured. Value source: NIST, see docs/SOURCES.md ("Wall shielding").
Doors, windows and openings are treated as GAPS (no shielding) - a simplification.
*/

import Foundation
import simd

/// A line in the floor plan, from a to b
struct Segment2D {
    let a: SIMD2<Float>
    let b: SIMD2<Float>
}

/// An object's footprint: a rotated rectangle
struct Footprint2D {
    let center: SIMD2<Float>
    let axisX: SIMD2<Float>      // unit vector along the box's width
    let axisZ: SIMD2<Float>      // unit vector along the box's depth
    let halfWidth: Float
    let halfDepth: Float

    func contains(_ p: SIMD2<Float>, margin: Float = 0) -> Bool {
        let d = p - center
        return abs(simd_dot(d, axisX)) <= halfWidth + margin && abs(simd_dot(d, axisZ)) <= halfDepth + margin
    }
}

/// The assumed wall (labeled assumption, see file header and docs/SOURCES.md)
enum WallAssumption {
    static let material = "ordinary concrete (NIST), assumed"
    static let thicknessMeters = 0.10          // ASSUMED: a 10 cm concrete-equivalent wall
    static let densityGPerCm3 = 2.300          // NIST Table 2, Concrete, Ordinary
    /// Cs-137 (662 keV) mass attenuation coefficient, cm^2/g. NIST XCOM table for Concrete, Ordinary:
    /// 0.6 MeV = 0.08236, 0.8 MeV = 0.07227; log-log interpolated to 0.662 MeV = 0.0788.
    static let massAttenuationCm2PerG = 0.0788
    /// Linear coefficient mu (1/m) = (mu/rho) * rho, converted from 1/cm to 1/m
    static var muPerMeter: Double { massAttenuationCm2PerG * densityGPerCm3 * 100 }
    /// Fraction that gets through ONE wall
    static var transmissionPerWall: Double { RadiationPhysics.transmission(thickness: thicknessMeters, mu: muPerMeter) }
}

struct RoomLayout {
    var walls: [Segment2D] = []
    var gaps: [Segment2D] = []           // doors, windows, openings (centerline of each): radiation passes
    var passages: [Segment2D] = []       // doors and openings only: people can walk through (windows are not)
    var objects: [Footprint2D] = []
    var gapHalfDepth: Float = 0.3        // how far from a wall's plane a gap still counts as in that wall

    // MARK: - Load room.json (a CapturedRoom saved as JSON)

    static func load(from url: URL) throws -> RoomLayout {
        guard let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] else {
            throw SurveyError.badFile("\(url.lastPathComponent) is not a room")
        }
        var g = RoomLayout()
        for item in json["walls"] as? [[String: Any]] ?? [] {
            if let (c, ax, _, dims) = frame(of: item) { g.walls.append(line(c, ax, dims.x)) }
        }
        for key in ["doors", "windows", "openings"] {
            for item in json[key] as? [[String: Any]] ?? [] {
                guard let (c, ax, _, dims) = frame(of: item) else { continue }
                g.gaps.append(line(c, ax, dims.x))
                if key != "windows" { g.passages.append(line(c, ax, dims.x)) }
            }
        }
        for item in json["objects"] as? [[String: Any]] ?? [] {
            if let (c, ax, az, dims) = frame(of: item) {
                g.objects.append(Footprint2D(center: c, axisX: ax, axisZ: az, halfWidth: dims.x / 2, halfDepth: dims.z / 2))
            }
        }
        return g
    }

    /// Center (x,z), unit x-axis and z-axis projected on the floor, and dimensions of one room.json item
    private static func frame(of item: [String: Any]) -> (SIMD2<Float>, SIMD2<Float>, SIMD2<Float>, SIMD3<Float>)? {
        guard let t = (item["transform"] as? [NSNumber])?.map({ $0.floatValue }), t.count == 16,
              let d = (item["dimensions"] as? [NSNumber])?.map({ $0.floatValue }), d.count == 3 else { return nil }
        func unit(_ v: SIMD2<Float>) -> SIMD2<Float> { simd_length(v) > 1e-6 ? simd_normalize(v) : v }
        return (SIMD2(t[12], t[14]), unit(SIMD2(t[0], t[2])), unit(SIMD2(t[8], t[10])), SIMD3(d[0], d[1], d[2]))
    }

    private static func line(_ center: SIMD2<Float>, _ axis: SIMD2<Float>, _ width: Float) -> Segment2D {
        Segment2D(a: center - axis * (width / 2), b: center + axis * (width / 2))
    }

    /// A square obstacle the scan didn't find (a tag with "route avoids this"). `size` = side length in meters.
    mutating func addBlocker(at p: SIMD2<Float>, size: Float = 0.8) {
        objects.append(Footprint2D(center: p, axisX: SIMD2(1, 0), axisZ: SIMD2(0, 1), halfWidth: size / 2, halfDepth: size / 2))
    }

    // MARK: - Shielding

    /// How many walls the straight line p -> q crosses. A crossing inside a door/window/opening doesn't count.
    func wallsCrossed(from p: SIMD2<Float>, to q: SIMD2<Float>) -> Int {
        var count = 0
        for w in walls {
            guard let hit = RoomLayout.intersection(p, q, w.a, w.b) else { continue }
            if !isInGap(hit) { count += 1 }
        }
        return count
    }

    /// Fraction of radiation surviving from `from` to `to` (3D scan-frame points; height is ignored).
    /// Same shape as the `transmission:` hook in RadiationPhysics.doseRate.
    func transmission(from: SIMD3<Float>, to: SIMD3<Float>) -> Double {
        let n = wallsCrossed(from: SIMD2(from.x, from.z), to: SIMD2(to.x, to.z))
        return n == 0 ? 1 : pow(WallAssumption.transmissionPerWall, Double(n))
    }

    private func isInGap(_ p: SIMD2<Float>) -> Bool {
        RoomLayout.near(p, in: gaps, within: gapHalfDepth)
    }

    /// Is the point on one of these segments (within `depth` sideways)? Used for doorways.
    static func near(_ p: SIMD2<Float>, in list: [Segment2D], within depth: Float) -> Bool {
        for g in list {
            let along = g.b - g.a
            let len = simd_length(along)
            guard len > 1e-6 else { continue }
            let axis = along / len
            let d = p - g.a
            let s = simd_dot(d, axis)
            let off = abs(d.x * axis.y - d.y * axis.x)      // distance from the gap's line
            if s >= 0 && s <= len && off <= depth { return true }
        }
        return false
    }

    /// Where segment p-q crosses segment a-b (nil if they don't)
    static func intersection(_ p: SIMD2<Float>, _ q: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> SIMD2<Float>? {
        let r = q - p, s = b - a
        let denom = r.x * s.y - r.y * s.x
        guard abs(denom) > 1e-9 else { return nil }              // parallel
        let ap = a - p
        let t = (ap.x * s.y - ap.y * s.x) / denom
        let u = (ap.x * r.y - ap.y * r.x) / denom
        guard t >= 0, t <= 1, u >= 0, u <= 1 else { return nil }
        return p + r * t
    }
}
