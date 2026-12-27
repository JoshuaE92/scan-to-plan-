/*
Scan-to-Plan addition.

"Which saved scan photo shows this spot?" Used by tap-to-see-the-photo (Walkthrough) and later by AI identify
(Checkpoint C), which needs the same answer for an object's box.

The keyframes were saved during the scan with the camera pose and lens numbers (keyframes.json, written by
KeyframeRecorder), in the SAME coordinates as room.json. So for a 3D point we can work out where it lands in
every photo (a pinhole camera projection), throw out photos where it's off-screen, behind the camera or behind
a wall, and keep the one where it's closest to the middle and not too far away.

Pure Foundation + simd so the Mac self-test can run it.
*/

import Foundation
import simd

struct KeyframeLookup {

    struct Frame: Decodable {
        let index: Int
        let t: Double
        let file: String
        let transform: [Float]     // camera-to-world, column-major
        let fx: Float, fy: Float, cx: Float, cy: Float

        var cameraToWorld: simd_float4x4 {
            let c = transform
            return simd_float4x4(columns: (SIMD4(c[0], c[1], c[2], c[3]), SIMD4(c[4], c[5], c[6], c[7]),
                                           SIMD4(c[8], c[9], c[10], c[11]), SIMD4(c[12], c[13], c[14], c[15])))
        }
        var cameraPosition: SIMD3<Float> { SIMD3(transform[12], transform[13], transform[14]) }
    }

    private struct File: Decodable { let imageWidth: Int; let imageHeight: Int; let frames: [Frame] }

    /// The best photo of a point: which frame, where the point is in the image (pixels), and how far away it was
    struct Match {
        let frame: Frame
        let pixel: SIMD2<Float>
        let distance: Float
    }

    let imageWidth: Float
    let imageHeight: Float
    let frames: [Frame]

    init(imageWidth: Float, imageHeight: Float, frames: [Frame]) {
        self.imageWidth = imageWidth; self.imageHeight = imageHeight; self.frames = frames
    }

    /// nil if the scan has no keyframes.json (older scans)
    static func load(scanFolder: URL) -> KeyframeLookup? {
        guard let data = try? Data(contentsOf: scanFolder.appendingPathComponent("keyframes.json")),
              let f = try? JSONDecoder().decode(File.self, from: data), !f.frames.isEmpty else { return nil }
        return KeyframeLookup(imageWidth: Float(f.imageWidth), imageHeight: Float(f.imageHeight), frames: f.frames)
    }

    /// Where `p` (scan meters) lands in this photo, or nil if it's behind the camera.
    /// ARKit camera: x right, y up, looking down -z. Image: u right, v DOWN, so y flips.
    static func project(_ p: SIMD3<Float>, in f: Frame) -> (pixel: SIMD2<Float>, depth: Float)? {
        let c = f.cameraToWorld.inverse * SIMD4(p, 1)
        let depth = -c.z
        guard depth > 0.05 else { return nil }
        return (SIMD2(f.cx + f.fx * c.x / depth, f.cy - f.fy * c.y / depth), depth)
    }

    /// The 8 corners of a RoomPlan object's box, in scan meters
    static func boxCorners(transform: simd_float4x4, size: SIMD3<Float>) -> [SIMD3<Float>] {
        let half = size / 2
        var corners: [SIMD3<Float>] = []
        for x in [-half.x, half.x] {
            for y in [-half.y, half.y] {
                for z in [-half.z, half.z] {
                    let p = transform * SIMD4(x, y, z, 1)
                    corners.append(SIMD3(p.x, p.y, p.z))
                }
            }
        }
        return corners
    }

    /// The part of the photo that shows an object, given the 8 corners of its box (scan meters).
    /// In raw image pixels, so crop BEFORE turning the photo upright.
    /// nil if the object isn't really in this photo, or the piece would be too small to identify.
    func cropRect(corners: [SIMD3<Float>], in f: Frame, margin: Float = 0.15, minSize: Float = 200) -> CGRect? {
        // Where each corner lands in the photo. compactMap drops the ones behind the camera.
        let pixels = corners.compactMap { Self.project($0, in: f)?.pixel }
        guard let left = pixels.map(\.x).min(), let right = pixels.map(\.x).max(),
              let top = pixels.map(\.y).min(), let bottom = pixels.map(\.y).max() else { return nil }

        // Grow first, then clip to the photo: clipping last guarantees the result is never outside it
        let growX = (right - left) * margin, growY = (bottom - top) * margin
        let x0 = max(0, left - growX), x1 = min(imageWidth, right + growX)
        let y0 = max(0, top - growY), y1 = min(imageHeight, bottom + growY)

        // Also catches an object completely off to one side (x1 - x0 comes out negative)
        let width = x1 - x0, height = y1 - y0
        guard width >= minSize, height >= minSize else { return nil }
        let origin = CGPoint(x: CGFloat(x0), y: CGFloat(y0))
        return CGRect(origin: origin, size: CGSize(width: CGFloat(width), height: CGFloat(height)))
    }

    /// The best photo of point `p`. `room` (optional) rejects photos taken from the other side of a wall.
    /// `viewFrom` (optional) = where the person looking is standing: photos taken from a similar direction win,
    /// so looking at something head-on prefers a head-on photo over a side shot.
    func best(for p: SIMD3<Float>, room: RoomLayout? = nil, viewFrom: SIMD3<Float>? = nil, maxDistance: Float = 6) -> Match? {
        var best: (score: Float, match: Match)?
        let margin: Float = 0.05                          // ignore the outer 5% of the image
        for f in frames {
            guard let (px, depth) = Self.project(p, in: f), depth <= maxDistance,
                  px.x >= imageWidth * margin, px.x <= imageWidth * (1 - margin),
                  px.y >= imageHeight * margin, px.y <= imageHeight * (1 - margin) else { continue }
            if let room {
                // Back the target off 15 cm toward the camera so a point ON a wall doesn't count that wall
                let cam = f.cameraPosition
                let toCam = simd_normalize(cam - p)
                let q = p + toCam * min(0.15, depth * 0.5)
                if room.wallsCrossed(from: SIMD2(cam.x, cam.z), to: SIMD2(q.x, q.z)) > 0 { continue }
            }
            // 0 = dead center, ~1 = at the edge; plus a gentle preference for closer photos
            let off = simd_length((px - SIMD2(imageWidth, imageHeight) / 2) / (SIMD2(imageWidth, imageHeight) / 2))
            var score = off + depth / 8
            if let eye = viewFrom, simd_length(p - eye) > 1e-3 {
                // Angle between "me -> spot" and "photo camera -> spot": 0 = same direction, pi = opposite side.
                // Weighted so a 90 degree side view costs about as much as the spot sitting near the photo's edge.
                let mine = simd_normalize(p - eye), theirs = simd_normalize(p - f.cameraPosition)
                let angle = acos(max(-1, min(1, simd_dot(mine, theirs))))
                score += angle / (.pi / 2)
            }
            if best == nil || score < best!.score { best = (score, Match(frame: f, pixel: px, distance: depth)) }
        }
        return best?.match
    }
}

/// "When did the scan first see this spot?" Used by ScanReplay, so the room builds up the way it was scanned.
/// The scan is a list of stops, each with a place and the way the camera looked from there.
struct ScanGaze {
    let points: [SIMD3<Float>], looks: [SIMD3<Float>]     // same count; looks have length 1
    let isGuessed: Bool                                    // no saved photos: we assume the camera looked where it was going
    let reach: Float = 5                                   // meters: RoomPlan's own range
    let near: Float = 0.8                                  // this close counts as seen whichever way the camera looked
    private let minCos: Float

    /// `times` and the photos' own times both start at the beginning of the scan, but not at the same number, so each counts from its first
    init(points: [SIMD3<Float>], times: [Double], frames: [KeyframeLookup.Frame]) {
        self.points = points
        let usable = frames.filter { $0.transform.count == 16 && $0.transform.allSatisfy(\.isFinite) }
        isGuessed = usable.isEmpty
        if let first = usable.first, let start = times.first {
            var k = 0
            looks = times.map { t in
                while k + 1 < usable.count, abs(usable[k + 1].t - first.t - (t - start)) <= abs(usable[k].t - first.t - (t - start)) { k += 1 }
                let back = usable[k].cameraToWorld.columns.2                    // the camera looks down its own -z
                return simd_normalize(-SIMD3(back.x, back.y, back.z))
            }
            minCos = cos(40 * .pi / 180)
        } else {
            var last = SIMD3<Float>(0, 0, 1)
            looks = points.indices.map { i in
                let way = points[min(i + 4, points.count - 1)] - points[max(i - 2, 0)], flat = SIMD3(way.x, 0, way.z)
                if simd_length(flat) > 0.05 { last = simd_normalize(flat) }
                return last
            }
            minCos = cos(50 * .pi / 180)
        }
    }

    /// The first stop with `p` in view, and how far away it was. Walls block the view, open doorways don't.
    /// A spot that was never in view gets the closest stop (on this side of the walls if there is one), so nothing stays missing.
    func firstSeen(_ p: SIMD3<Float>, room: RoomLayout?) -> (stop: Int, distance: Float) {
        func isClear(_ from: SIMD3<Float>, _ d: Float) -> Bool {
            guard let room, d > 0.2 else { return true }
            let q = p + (from - p) * min(0.2 / d, 0.5)                          // a little back, so a spot ON a wall doesn't count that wall
            return room.wallsCrossed(from: SIMD2(from.x, from.z), to: SIMD2(q.x, q.z)) == 0
        }
        var closest = (stop: 0, distance: Float.greatestFiniteMagnitude), closestClear: (stop: Int, distance: Float)?
        for i in points.indices {
            let way = p - points[i], d = simd_length(way)
            if d < closest.distance { closest = (i, d) }
            let inView = d <= reach && (d < near || simd_dot(way, looks[i]) >= minCos * d)
            guard inView || d < (closestClear?.distance ?? .greatestFiniteMagnitude), isClear(points[i], d) else { continue }
            if inView { return (i, d) }
            closestClear = (i, d)
        }
        return closestClear ?? closest
    }
}
