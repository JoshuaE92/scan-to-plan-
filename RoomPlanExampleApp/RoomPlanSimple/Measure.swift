/*
Scan-to-Plan addition: the measure tool's math (tap two points → distance). Shared by Workspace and Walkthrough.

A tap becomes a ray in the scan frame; `MeasureSurfaces.hit` finds the first scanned surface it touches: a wall
(not through a door or opening), an object box, the floor, the ceiling (Walkthrough only; Workspace looks from
outside, where a ceiling would block everything), or a placed machine. Meters, scan frame, y up.

Accuracy = the scan's: RoomPlan walls and boxes are simplified, so expect a few cm on walls and more on objects.
Pure Foundation + simd so the Mac self-test can run it.
*/

import Foundation
import simd

/// A box in the scan frame: transform (box → scan) and full size
struct MeasureBox {
    var transform: simd_float4x4
    var size: SIMD3<Float>
    var name: String

    /// Is a scan-frame point inside this box's x/y rectangle (any depth up to `depth`)?
    func containsInPlane(_ p: SIMD3<Float>, depth: Float) -> Bool {
        let l = transform.inverse * SIMD4(p, 1)
        return abs(l.x) <= size.x / 2 && abs(l.y) <= size.y / 2 && abs(l.z) <= depth
    }
}

struct MeasureSurfaces {
    var walls: [MeasureBox] = []
    var holes: [MeasureBox] = []          // doors and openings: a ray passes through the wall there
    var objects: [MeasureBox] = []
    var floorY: Float = 0
    var ceilingY: Float?                  // top of the tallest wall

    static func load(from url: URL, floorY: Float) throws -> MeasureSurfaces {
        guard let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] else {
            throw SurveyError.badFile("\(url.lastPathComponent) is not a room")
        }
        func boxes(_ key: String, name: String, minDepth: Float) -> [MeasureBox] {
            (json[key] as? [[String: Any]] ?? []).compactMap { item in
                guard let t = (item["transform"] as? [NSNumber])?.map({ $0.floatValue }), t.count == 16,
                      let d = (item["dimensions"] as? [NSNumber])?.map({ $0.floatValue }), d.count == 3 else { return nil }
                let m = simd_float4x4(columns: (SIMD4(t[0], t[1], t[2], t[3]), SIMD4(t[4], t[5], t[6], t[7]),
                                                SIMD4(t[8], t[9], t[10], t[11]), SIMD4(t[12], t[13], t[14], t[15])))
                return MeasureBox(transform: m, size: SIMD3(d[0], d[1], max(d[2], minDepth)), name: name)
            }
        }
        var s = MeasureSurfaces()
        s.floorY = floorY
        s.walls = boxes("walls", name: "wall", minDepth: 0.02)                       // RoomPlan walls are 0 thick
        s.holes = boxes("doors", name: "door", minDepth: 0.02) + boxes("openings", name: "opening", minDepth: 0.02)
        s.objects = boxes("objects", name: "object", minDepth: 0.02)
        s.ceilingY = s.walls.map { $0.transform.columns.3.y + $0.size.y / 2 }.max()
        return s
    }

    /// First surface the ray touches, or nil
    func hit(origin o: SIMD3<Float>, direction d: SIMD3<Float>, extra: [MeasureBox] = [], includeCeiling: Bool) -> (point: SIMD3<Float>, what: String)? {
        var best: (t: Float, what: String)?
        func consider(_ t: Float?, _ what: String) {
            if let t, t > 1e-4, t < (best?.t ?? .infinity) { best = (t, what) }
        }
        for w in walls {
            guard RayMath.hitBox(origin: o, direction: d, boxToWorld: w.transform, size: w.size) != nil else { continue }
            // RoomPlan walls have no thickness (we pad them to 2 cm so a ray can hit them): measure to the wall's own plane
            let l = w.transform.inverse
            let o4 = l * SIMD4(o, 1), d4 = l * SIMD4(d, 0)
            guard abs(d4.z) > 1e-6 else { continue }
            let t = -o4.z / d4.z
            let p = o + d * t
            if holes.contains(where: { $0.containsInPlane(p, depth: 0.3) }) { continue }     // through the doorway
            consider(t, "wall")
        }
        for b in objects + extra { consider(RayMath.hitBox(origin: o, direction: d, boxToWorld: b.transform, size: b.size), b.name) }
        if abs(d.y) > 1e-6 {
            consider((floorY - o.y) / d.y, "floor")
            if includeCeiling, let c = ceilingY { consider((c - o.y) / d.y, "ceiling") }
        }
        return best.map { (o + d * $0.t, $0.what) }
    }

    /// What someone is looking at. From outside, the near walls are see-through on screen, so they don't count:
    /// it's the object or the floor inside, or else the wall at the far side.
    func lookedAt(from o: SIMD3<Float>, direction d: SIMD3<Float>, inside: Bool, extra: [MeasureBox] = []) -> SIMD3<Float>? {
        if inside { return hit(origin: o, direction: d, extra: extra, includeCeiling: true)?.point }
        var open = self
        open.walls = []
        let first = open.hit(origin: o, direction: d, extra: extra, includeCeiling: false)
        if let first, first.what != "floor" || isInRoom(first.point) { return first.point }
        let far = walls.compactMap { w in RayMath.hitBox(origin: o, direction: d, boxToWorld: w.transform, size: w.size) }.filter { $0 > 0 }.max()
        return far.map { o + d * $0 }
    }

    /// Within the rectangle around all walls
    private func isInRoom(_ p: SIMD3<Float>) -> Bool {
        let ends = walls.flatMap { w in [-0.5, 0.5].map { (w.transform * SIMD4(w.size.x * $0, 0, 0, 1)) } }
        guard let x0 = ends.map(\.x).min(), let x1 = ends.map(\.x).max(), let z0 = ends.map(\.z).min(), let z1 = ends.map(\.z).max() else { return true }
        return p.x >= x0 && p.x <= x1 && p.z >= z0 && p.z <= z1
    }
}

/// One measurement between two points
struct Measurement {
    var a: SIMD3<Float>, b: SIMD3<Float>
    var whatA: String, whatB: String

    var distance: Float { simd_length(b - a) }
    var horizontal: Float { simd_length(SIMD2(b.x - a.x, b.z - a.z)) }
    var vertical: Float { abs(b.y - a.y) }

    var text: String {
        String(format: "%.2f m  (%@)\nfrom %@ to %@ · along the floor %.2f m · height difference %.2f m",
               distance, Self.feetInches(distance), whatA, whatB, horizontal, vertical)
    }

    static func feetInches(_ m: Float) -> String {
        let inches = Int((m / 0.0254).rounded())
        return "\(inches / 12) ft \(inches % 12) in"
    }
}
