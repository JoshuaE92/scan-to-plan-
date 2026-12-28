/*
Scan-to-Plan addition (not part of the original sample).

Manual tags: a pin you place on an object (or on the floor), with a label and notes.
Saved next to the scan as tags.json (format in docs/ARCHITECTURE.md), so tags survive an app restart.
The same fields will hold AI suggestions later ("source": "ai", "status": "pending"); for now everything is human.
Pure Foundation + simd, so the math and the file format are tested on the Mac.
*/

import CoreGraphics
import Foundation
import simd

/// One note on a tag. Each has its own author, so two people can write at the same time without losing anything.
struct TagNote: Codable, Equatable, Identifiable {
    var id = "n" + UUID().uuidString.prefix(8).lowercased()
    var author: String
    var text: String                    // empty = its author took it back (kept, so it can't return from someone else's copy)
    var at: String                      // ISO-8601
}

struct Tag: Codable, Equatable, Identifiable {
    static let longestLabel = 60, longestNote = 1000            // characters; a pasted page would push the buttons off the screen
    var id: String
    var label: String { didSet { if label != oldValue { flaggedAs = nil; isUnsure = false } } }       // renamed: the person's name decides
    var flaggedAs: String?              // "gas cylinder": the AI thinks the photo may show this hazard
    var isUnsure = false                // the AI couldn't see what it is; the name, if any, is the scanner's guess
    var notes: [TagNote] = []
    var position: SIMD3<Float>          // meters, scan frame (on the object's surface, or the floor)
    var anchorObjectId: String?         // RoomPlan object it sits on; nil = floor/wall
    var source: String                  // "human" now, "ai" later
    var status: String                  // "pending" | "kept" | "edited" | "rejected" (hidden, see AutoLabel.swift)
    var author: String
    var updatedAt: String               // ISO-8601
    var changedBy: String?              // who changed it last (for a suggested name: who confirmed it)
    var blocksRoute = false             // true = the router treats this spot as an obstacle (for things the scan missed)
    var avoidSize: Float = 1.6          // width in meters of the area you marked (0.8 small, 1.6 medium, 3.0 large)
    var avoidSetBy: String?             // "app" = marked by itself because of its name (Hazards.marked), "person" = someone chose, on or off
    var avoidCenter: SIMD2<Float>?      // (x, z) middle of the area, when that isn't where the pin is (a pin sits on the object's surface)

    /// All notes as one text. Setting it replaces them with one note.
    var note: String {
        get { shownNotes.map(\.text).joined(separator: " ") }
        set { notes = newValue.isEmpty ? [] : [TagNote(id: id + "-note", author: author, text: newValue, at: updatedAt)] }
    }
    var shownNotes: [TagNote] { notes.filter { !$0.text.isEmpty } }

    /// Whose tag it is, for the color of the pin. nil = nobody we know the name of (made alone, or a suggestion nobody confirmed)
    var owner: String? {
        let who = source == "human" ? author : status == "pending" ? nil : changedBy
        return who == "me" ? nil : who
    }

    /// Someone just changed it
    mutating func touch() {
        changedBy = TagStore.author
        updatedAt = ISO8601DateFormatter().string(from: Date())
    }

    var avoidSpot: SIMD2<Float> { avoidCenter ?? SIMD2(position.x, position.z) }
    /// Changes when the area does, so the route knows it has to be planned again
    var avoidKey: String { "\(id) \(avoidSpot.x) \(avoidSpot.y) \(avoidSize)" }

    /// The route keeps this far clear of the marked area (so it visibly goes AROUND it, not along its edge)
    static let avoidClearance: Float = 0.4
    /// Full width the router blocks and the red zone shows: the marked area plus clearance on every side
    var blockedWidth: Float { avoidSize + 2 * Tag.avoidClearance }

    // Matches tags.json in docs/ARCHITECTURE.md: "pos" is [x,y,z]
    enum CodingKeys: String, CodingKey {
        case id, label, note, notes, source, status, author, updatedAt, changedBy, blocksRoute, avoidSize, avoidSetBy, avoidCenter, flaggedAs, isUnsure
        case position = "pos"
        case anchorObjectId
    }

    init(id: String, label: String, note: String, position: SIMD3<Float>, anchorObjectId: String?,
         source: String, status: String, author: String, updatedAt: String, blocksRoute: Bool = false, avoidSize: Float = 1.6) {
        self.id = id; self.label = label; self.position = position; self.anchorObjectId = anchorObjectId
        self.source = source; self.status = status; self.author = author; self.updatedAt = updatedAt; self.blocksRoute = blocksRoute; self.avoidSize = avoidSize
        self.note = note
    }

    // Written by hand so tags.json files saved before blocksRoute existed still load (the key is optional on read)
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = try c.decode(String.self, forKey: .label)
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
        changedBy = try c.decodeIfPresent(String.self, forKey: .changedBy)
        flaggedAs = try c.decodeIfPresent(String.self, forKey: .flaggedAs)
        isUnsure = try c.decodeIfPresent(Bool.self, forKey: .isUnsure) ?? false
        // Files from before notes had authors: the one note belongs to whoever made the tag
        if let list = try c.decodeIfPresent([TagNote].self, forKey: .notes) { notes = list } else { note = try c.decodeIfPresent(String.self, forKey: .note) ?? "" }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(label, forKey: .label)
        try c.encode(note, forKey: .note)               // for people reading the file; the app reads `notes`
        try c.encode(notes, forKey: .notes)
        try c.encode(position, forKey: .position)
        try c.encodeIfPresent(anchorObjectId, forKey: .anchorObjectId)
        try c.encode(source, forKey: .source)
        try c.encode(status, forKey: .status)
        try c.encode(author, forKey: .author)
        try c.encode(updatedAt, forKey: .updatedAt)
        try c.encodeIfPresent(changedBy, forKey: .changedBy)
        try c.encode(blocksRoute, forKey: .blocksRoute)
        try c.encode(avoidSize, forKey: .avoidSize)
        try c.encodeIfPresent(avoidSetBy, forKey: .avoidSetBy)
        try c.encodeIfPresent(avoidCenter, forKey: .avoidCenter)
        try c.encodeIfPresent(flaggedAs, forKey: .flaggedAs)
        if isUnsure { try c.encode(true, forKey: .isUnsure) }
    }
}

enum TagStore {
    /// The tags that can be read. If some can't, the damaged file is kept as it is under another name, because the next save replaces tags.json
    static func load(from url: URL) -> [Tag] {
        guard let data = try? Data(contentsOf: url) else { return [] }       // no file yet
        let all = try? JSONDecoder().decode([Readable].self, from: data), tags = (all ?? []).compactMap(\.tag)
        if all == nil || tags.count < all!.count {
            let kept = damagedCopy(of: url)
            if !PlanVersions.isClosed(url.deletingLastPathComponent()), !FileManager.default.fileExists(atPath: kept.path) { try? data.write(to: kept, options: .atomic) }
        }
        return tags
    }

    /// Where a tags.json that couldn't be read completely is kept
    static func damagedCopy(of url: URL) -> URL { url.deletingLastPathComponent().appendingPathComponent("tags_damaged.json") }

    /// One tag that can't be read doesn't take the others with it
    private struct Readable: Decodable {
        let tag: Tag?
        init(from decoder: Decoder) throws {
            tag = (try? Tag(from: decoder)).flatMap { SurveyFiles.isPlausible($0.position) ? $0 : nil }
        }
    }

    static func save(_ tags: [Tag], to url: URL) throws {
        try PlanVersions.checkOpen(url)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(tags).write(to: url, options: .atomic)
    }

    /// The name on the tags you make: asked for once, when you first work together
    static let nameKey = "yourName"
    static var author: String { liveName ?? UserDefaults.standard.string(forKey: nameKey) ?? "me" }
    /// While a room is live: the name everyone sees you by. The host makes it "Josh 2" if there's a Josh already.
    static var liveName: String?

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

/// Which pin did you tap? Decided on the screen, in points, so what you see is what you hit, at any model size.
/// (Before, every pin had a big invisible ball in the room and the one closest to the camera won: you got the chair next to your tag.)
struct PinOnScreen {
    let id: String
    let parts: [CGRect]             // its label and its ball
    let isPending: Bool
    let depth: Float                // meters from the camera

    static let reach: CGFloat = 22  // a finger is about 44 points wide

    /// The pins under your finger. More than one = they overlap right there, so ask. Nothing right under it: the nearest within reach.
    static func tapped(_ point: CGPoint, _ pins: [PinOnScreen]) -> [String] {
        func gap(_ pin: PinOnScreen) -> CGFloat {
            pin.parts.map { r in hypot(max(r.minX - point.x, 0, point.x - r.maxX), max(r.minY - point.y, 0, point.y - r.maxY)) }.min() ?? .infinity
        }
        let under = pins.filter { gap($0) == 0 }
        guard under.isEmpty else {  // tags people made or confirmed first, then the closest to the camera
            return under.sorted { ($0.isPending ? 1 : 0, $0.depth) < ($1.isPending ? 1 : 0, $1.depth) }.map(\.id)
        }
        return pins.map { (gap($0), $0) }.filter { $0.0 <= reach }.min { $0.0 < $1.0 }.map { [$0.1.id] } ?? []
    }
}
