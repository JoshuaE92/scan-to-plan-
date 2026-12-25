/*
Scan-to-Plan addition (not part of the original sample).

Manual tags: a pin you place on an object (or on the floor), with a label and notes.
Saved next to the scan as tags.json (format in docs/ARCHITECTURE.md), so tags survive an app restart.
The same fields will hold AI suggestions later ("source": "ai", "status": "pending"); for now everything is human.
Pure Foundation + simd, so the math and the file format are tested on the Mac.
*/

import Foundation
import simd

struct Tag: Codable, Equatable {
    var id: String
    var label: String
    var note: String
    var position: SIMD3<Float>          // meters, scan frame (on the object's surface, or the floor)
    var anchorObjectId: String?         // RoomPlan object it sits on; nil = floor/wall
    var source: String                  // "human" now, "ai" later
    var status: String                  // "pending" | "kept" | "edited" | "rejected" (hidden, see AutoLabel.swift)
    var author: String
    var updatedAt: String               // ISO-8601
    var blocksRoute = false             // true = the router treats this spot as an obstacle (for things the scan missed)
    var avoidSize: Float = 1.6          // width in meters of the area you marked (0.8 small, 1.6 medium, 3.0 large)
    var avoidSetBy: String?             // "app" = marked by itself because of its name (Hazards.marked), "person" = someone chose, on or off
    var avoidCenter: SIMD2<Float>?      // (x, z) middle of the area, when that isn't where the pin is (a pin sits on the object's surface)

    var avoidSpot: SIMD2<Float> { avoidCenter ?? SIMD2(position.x, position.z) }
    /// Changes when the area does, so the route knows it has to be planned again
    var avoidKey: String { "\(id) \(avoidSpot.x) \(avoidSpot.y) \(avoidSize)" }

    /// The route keeps this far clear of the marked area (so it visibly goes AROUND it, not along its edge)
    static let avoidClearance: Float = 0.4
    /// Full width the router blocks and the red zone shows: the marked area plus clearance on every side
    var blockedWidth: Float { avoidSize + 2 * Tag.avoidClearance }

    // Matches tags.json in docs/ARCHITECTURE.md: "pos" is [x,y,z]
    enum CodingKeys: String, CodingKey {
        case id, label, note, source, status, author, updatedAt, blocksRoute, avoidSize, avoidSetBy, avoidCenter
        case position = "pos"
        case anchorObjectId
    }

    init(id: String, label: String, note: String, position: SIMD3<Float>, anchorObjectId: String?,
         source: String, status: String, author: String, updatedAt: String, blocksRoute: Bool = false, avoidSize: Float = 1.6) {
        self.id = id; self.label = label; self.note = note; self.position = position; self.anchorObjectId = anchorObjectId
        self.source = source; self.status = status; self.author = author; self.updatedAt = updatedAt; self.blocksRoute = blocksRoute; self.avoidSize = avoidSize
    }

    // Written by hand so tags.json files saved before blocksRoute existed still load (the key is optional on read)
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = try c.decode(String.self, forKey: .label)
        note = try c.decode(String.self, forKey: .note)
        position = try c.decode(SIMD3<Float>.self, forKey: .position)
        anchorObjectId = try c.decodeIfPresent(String.self, forKey: .anchorObjectId)
        source = try c.decode(String.self, forKey: .source)
        status = try c.decode(String.self, forKey: .status)
        author = try c.decode(String.self, forKey: .author)
        updatedAt = try c.decode(String.self, forKey: .updatedAt)
        blocksRoute = try c.decodeIfPresent(Bool.self, forKey: .blocksRoute) ?? false
        avoidSize = try c.decodeIfPresent(Float.self, forKey: .avoidSize) ?? 1.6
        avoidSetBy = try c.decodeIfPresent(String.self, forKey: .avoidSetBy)
        avoidCenter = try c.decodeIfPresent(SIMD2<Float>.self, forKey: .avoidCenter)
    }
}

enum TagStore {
    static func load(from url: URL) -> [Tag] {
        (try? JSONDecoder().decode([Tag].self, from: Data(contentsOf: url))) ?? []
    }

    static func save(_ tags: [Tag], to url: URL) throws {
        try PlanVersions.checkOpen(url)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(tags).write(to: url, options: .atomic)
    }

    /// The name on the tags you make: asked for once, when you first work together
    static let nameKey = "yourName"
    static var author: String { UserDefaults.standard.string(forKey: nameKey) ?? "me" }

    static func newTag(at position: SIMD3<Float>, anchorObjectId: String?, now: Date = Date()) -> Tag {
        Tag(id: "t" + UUID().uuidString.prefix(8).lowercased(), label: "New tag", note: "", position: position,
            anchorObjectId: anchorObjectId, source: "human", status: "kept", author: author,
            updatedAt: ISO8601DateFormatter().string(from: now))
    }
}

enum RayMath {

    /// Where a ray first hits a box (distance along the ray), or nil.
    /// `boxToWorld` is the box's transform (RoomPlan gives each object one); `size` is its full width/height/depth.
    /// Trick: move the ray into the box's own frame, where the box is a plain axis-aligned block centered at 0.
    static func hitBox(origin: SIMD3<Float>, direction: SIMD3<Float>, boxToWorld: simd_float4x4, size: SIMD3<Float>) -> Float? {
        let inverse = boxToWorld.inverse
        let o4 = inverse * SIMD4(origin, 1), d4 = inverse * SIMD4(direction, 0)
        let o = SIMD3(o4.x, o4.y, o4.z), d = SIMD3(d4.x, d4.y, d4.z)
        let half = size / 2
        var tNear: Float = 0, tFar = Float.greatestFiniteMagnitude
        for axis in 0..<3 {                                   // "slab" test: the ray must be inside all three slabs at once
            if abs(d[axis]) < 1e-9 {
                if abs(o[axis]) > half[axis] { return nil }   // parallel to this slab and outside it
            } else {
                var t1 = (-half[axis] - o[axis]) / d[axis], t2 = (half[axis] - o[axis]) / d[axis]
                if t1 > t2 { swap(&t1, &t2) }
                tNear = max(tNear, t1)
                tFar = min(tFar, t2)
                if tNear > tFar { return nil }
            }
        }
        return tNear                                          // directions are unscaled by the transform, so this is the same distance in world units
    }

    /// Distance along the ray to the point closest to `center`, if the ray passes within `radius` of it (for tapping a pin)
    static func hitSphere(origin: SIMD3<Float>, direction: SIMD3<Float>, center: SIMD3<Float>, radius: Float) -> Float? {
        let d = simd_normalize(direction)
        let t = simd_dot(center - origin, d)
        guard t > 0 else { return nil }
        return simd_length(origin + d * t - center) <= radius ? t : nil
    }
}
