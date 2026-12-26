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
    var top: Float = .infinity   // how high it reaches above the floor, in meters. Unknown = treat it as tall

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
    var passageHeights: [Float] = []     // same order as `passages` (0 = unknown)
    var floors: [Footprint2D] = []       // floor rectangles (RoomPlan floors; non-rectangular floors are approximated)
    var wallsStop = true                 // false = pretend the walls stop nothing (thin walls instead of the assumed concrete)
    var wallHeight: Float?               // tallest wall = the room's height (no ceiling in RoomPlan)

    // MARK: - Load room.json (a CapturedRoom saved as JSON)

    static func load(from url: URL) throws -> RoomLayout {
        guard let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] else {
            throw SurveyError.badFile("\(url.lastPathComponent) is not a room")
        }
        var g = RoomLayout()
        for item in json["walls"] as? [[String: Any]] ?? [] {
            if let (c, ax, _, dims) = frame(of: item) {
                g.walls.append(line(c, ax, dims.x))
                g.wallHeight = max(g.wallHeight ?? 0, dims.y)
            }
        }
        // Floors lie flat: their local x and y axes are the floor plane (local z points up/down)
        for item in json["floors"] as? [[String: Any]] ?? [] {
            guard let t = (item["transform"] as? [NSNumber])?.map({ $0.floatValue }), t.count == 16,
                  let d = (item["dimensions"] as? [NSNumber])?.map({ $0.floatValue }), d.count == 3 else { continue }
            let ax = SIMD2(t[0], t[2]), ay = SIMD2(t[4], t[6])
            guard simd_length(ax) > 0.5, simd_length(ay) > 0.5 else { continue }
            g.floors.append(Footprint2D(center: SIMD2(t[12], t[14]), axisX: simd_normalize(ax), axisZ: simd_normalize(ay),
                                        halfWidth: d[0] / 2, halfDepth: d[1] / 2))
        }
        for key in ["doors", "windows", "openings"] {
            for item in json[key] as? [[String: Any]] ?? [] {
                guard let (c, ax, _, dims) = frame(of: item) else { continue }
                g.gaps.append(line(c, ax, dims.x))
                if key != "windows" { g.passages.append(line(c, ax, dims.x)); g.passageHeights.append(dims.y) }
            }
        }
        // A scan's floor is not at height 0: it is where the walls start
        let height = { (item: [String: Any]) in (item["transform"] as? [NSNumber]).flatMap { $0.count == 16 ? $0[13].floatValue : nil } }
        let floorY = (json["walls"] as? [[String: Any]] ?? []).compactMap { w in frame(of: w).flatMap { f in height(w).map { $0 - f.3.y / 2 } } }.min()
        for item in json["objects"] as? [[String: Any]] ?? [] {
            if let (c, ax, az, dims) = frame(of: item) {
                var top = Float.infinity
                if let floorY, let y = height(item) { top = y + dims.y / 2 - floorY }
                g.objects.append(Footprint2D(center: c, axisX: ax, axisZ: az, halfWidth: dims.x / 2, halfDepth: dims.z / 2, top: top))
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
        guard wallsStop else { return 1 }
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

// MARK: - Walking (Walkthrough experiment)
/*
How a person collides with the room. The standard answer in games and walkthrough tools is a kinematic
capsule "character controller" that moves, then slides along what it hits (Unity CharacterController,
Unreal, Apple's RealityKit CharacterControllerComponent). From above, a capsule is a circle, and our room
is already 2D, so we do the 2D version ourselves: it runs on the Mac tests and on the iOS 17.1 phone.

Each small step: move the circle, then push it back out of anything it overlaps. The push-out is along the
surface normal, so the part of the motion INTO a wall is removed and the part ALONG it stays = sliding.
Steps are small (half a radius) so a fast move can't jump through a thin wall ("tunneling").

Blockers = wall segments (with door/opening gaps cut out; windows stay solid) + each object's 4 sides.
RoomPlan walls have zero thickness, so the circle's radius is the only "thickness" a wall has.
*/
extension RoomLayout {

    static let walkerRadius: Float = 0.25      // meters: shoulder width ~0.5 m

    /// Everything a walker can't pass: walls minus the doorways, plus the object outlines
    func blockingSegments() -> [Segment2D] {
        var out = wallSegmentsWithDoorways()
        for o in objects {
            let x = o.axisX * o.halfWidth, z = o.axisZ * o.halfDepth
            let c = [o.center - x - z, o.center + x - z, o.center + x + z, o.center - x + z]
            for i in 0..<4 { out.append(Segment2D(a: c[i], b: c[(i + 1) % 4])) }
        }
        return out
    }

    /// Is this door or opening in this wall (not in another one that ends next to it)?
    func isIn(_ wall: Segment2D, _ passage: Segment2D) -> Bool {
        let along = wall.b - wall.a, axis = along / max(simd_length(along), 1e-6)
        return [passage.a, passage.b].allSatisfy { let p = $0 - wall.a; return abs(p.x * axis.y - p.y * axis.x) <= gapHalfDepth }
    }

    /// The walls with door and opening gaps cut out (windows stay solid)
    func wallSegmentsWithDoorways() -> [Segment2D] {
        var out: [Segment2D] = []
        for w in walls {
            let along = w.b - w.a
            let len = simd_length(along)
            guard len > 1e-6 else { continue }
            let axis = along / len
            // Doorway intervals (distance along this wall) that sit on this wall
            var cuts: [(Float, Float)] = []
            for p in passages {
                let pa = p.a - w.a, pb = p.b - w.a
                let offA = abs(pa.x * axis.y - pa.y * axis.x), offB = abs(pb.x * axis.y - pb.y * axis.x)
                guard max(offA, offB) <= gapHalfDepth else { continue }
                let s0 = simd_dot(pa, axis), s1 = simd_dot(pb, axis)
                cuts.append((max(0, min(s0, s1)), min(len, max(s0, s1))))
            }
            cuts.sort { $0.0 < $1.0 }
            var cursor: Float = 0
            for (c0, c1) in cuts where c1 > c0 {
                if c0 > cursor { out.append(Segment2D(a: w.a + axis * cursor, b: w.a + axis * c0)) }
                cursor = max(cursor, c1)
            }
            if cursor < len { out.append(Segment2D(a: w.a + axis * cursor, b: w.b)) }
        }
        return out
    }

    /// Where a walker standing at `p` ends up after trying to move by `delta` (meters).
    /// Pass `blockers` from `blockingSegments()` once (not every frame).
    static func walk(from p: SIMD2<Float>, by delta: SIMD2<Float>, blockers: [Segment2D], radius: Float = walkerRadius) -> SIMD2<Float> {
        let dist = simd_length(delta)
        guard dist > 1e-7 else { return p }
        let steps = max(1, Int((dist / (radius * 0.5)).rounded(.up)))
        let step = delta / Float(steps)
        var pos = p
        for _ in 0..<steps {
            let before = pos
            pos += step
            for _ in 0..<3 {                                   // 3 passes settle corners (two walls at once)
                var pushed = false
                for s in blockers {
                    let c = closestPoint(on: s, to: pos)
                    let d = pos - c
                    let l = simd_length(d)
                    if l < radius {
                        // Exactly on the line: push away from where we came from
                        let n = l > 1e-6 ? d / l : (simd_length(step) > 0 ? -simd_normalize(step) : SIMD2(0, 1))
                        pos = c + n * radius
                        pushed = true
                    }
                }
                if !pushed { break }
            }
            // Still overlapping after the push-outs = squeezed between two walls (a gap narrower than the
            // person): refuse this step instead of letting the last push-out win and pop through
            if blockers.contains(where: { simd_length(pos - closestPoint(on: $0, to: pos)) < radius - 0.01 }) { pos = before }
        }
        return pos
    }

    static func closestPoint(on s: Segment2D, to p: SIMD2<Float>) -> SIMD2<Float> {
        let ab = s.b - s.a
        let len2 = simd_dot(ab, ab)
        guard len2 > 1e-12 else { return s.a }
        let t = max(0, min(1, simd_dot(p - s.a, ab) / len2))
        return s.a + ab * t
    }

    /// Widths (meters) of the doorways and openings people can walk through
    var passageWidths: [Float] { passages.map { simd_length($0.b - $0.a) } }
}

extension Footprint2D {
    /// Its four sides, seen from above
    var sides: [Segment2D] {
        let w = axisX * halfWidth, d = axisZ * halfDepth, c = [center + w + d, center + w - d, center - w - d, center - w + d]
        return (0..<4).map { Segment2D(a: c[$0], b: c[($0 + 1) % 4]) }
    }
}
