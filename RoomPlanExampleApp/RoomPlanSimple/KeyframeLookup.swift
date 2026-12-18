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
