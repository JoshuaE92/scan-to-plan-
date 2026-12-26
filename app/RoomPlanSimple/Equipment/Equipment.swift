/*
Scan-to-Plan addition: equipment you can place in a scanned room (catalog, placements, fit checks).

ONE data model shared by every view: Workspace (AR on a table), life-size AR and Walkthrough all read the same
placements from equipment.json and build the same entities (EquipmentModels.swift). The scan files are never changed.

Coordinates: the SAME scan frame as room.json (meters, y up). A placement is a spot on the floor (x, z) plus a turn
around the vertical axis (yaw). Equipment is never scaled to fit: `scale` is always 1 and exists only to say so
in the saved file. When the room is shown at 1:10 the equipment shrinks WITH it, because it is a child of the room.

Local frame of every model: origin = center of the machine's base on the floor, +x = front (the "length"),
+z = width, +y = up. Footprints are rectangles in that frame.

Pure Foundation + simd so the Mac self-test can run it. NOT an engineering tool: overlaps and fits shown here are a
geometric visualization from approximate scan geometry, not proof of clearance, floor capacity or safety.
*/

import Foundation
import simd

// MARK: - Catalog

/// One measured or estimated dimension, with where it came from
struct EquipmentDimension {
    let name: String
    let meters: Float
    let source: String                 // a URL / document for verified values, "estimated: how" for the rest
}

/// One pose of a machine (stowed, deck extended, raised, outriggers down...). Sizes are the overall envelope.
struct EquipmentConfiguration {
    let id: String
    let name: String
    let minX: Float                    // footprint along the length (local x), rear end (negative)
    let maxX: Float                    // front end
    let width: Float                   // footprint width (local z), centered
    let height: Float                  // overall height above the floor
    let note: String

    var length: Float { maxX - minX }
}

struct EquipmentSpec {
    let id: String                     // stable id saved in equipment.json, e.g. "genie-gs1932"
    let manufacturer: String
    let model: String
    let category: String
    let summary: String
    let configurations: [EquipmentConfiguration]   // the first one is the default
    let verified: [EquipmentDimension]
    let estimated: [EquipmentDimension]
    let limitations: [String]
    let sources: [String]
    let assetOrigin: String

    var name: String { "\(manufacturer) \(model)" }
    func configuration(_ id: String) -> EquipmentConfiguration { configurations.first { $0.id == id } ?? configurations[0] }
}

/// All equipment the app knows. Adding a machine = one more spec here + one builder in EquipmentModels.swift.
/// Full source notes per machine: docs/equipment/.
enum EquipmentCatalog {
    static let all: [EquipmentSpec] = [genieGS1932, brokk200Plus]
    static func spec(_ id: String) -> EquipmentSpec? { all.first { $0.id == id } }

    // Genie GS-1932: Genie's official 2024 product specification sheet (AS 1418.10, revision 08/24).
    // The 2026 PDF and product page linked in the feature request returned 404 on Dec 18, 2026.
    static let genieSheet = "Genie GS-1932 product specifications 2024 (08/24): https://www.genielift.com/docs/default-source/product-specifications/slab-scissor-lifts-(ansi)-or-electric-and-bi-energy-lifts-(ce)/en-au/2024/next-generation/gs-1932-product-specifications-2024.pdf"

    static let genieGS1932 = EquipmentSpec(
        id: "genie-gs1932",
        manufacturer: "Genie",
        model: "GS-1932",
        category: "Electric slab scissor lift",
        summary: "Narrow electric scissor lift for indoor work. 0.81 m wide, platform up to 5.64 m, slide-out extension deck.",
        configurations: [
            EquipmentConfiguration(id: "stowed", name: "Stowed", minX: -0.94, maxX: 0.94, width: 0.81, height: 2.00,
                                   note: "Fixed guardrails, deck retracted (sheet: length 1.88 m, width 0.81 m, height 2.00 m)"),
            EquipmentConfiguration(id: "extended", name: "Deck extended", minX: -0.94, maxX: 1.85, width: 0.81, height: 2.00,
                                   note: "Slide-out deck out 0.91 m to the front (sheet: length 2.79 m)"),
            EquipmentConfiguration(id: "raised", name: "Raised (max)", minX: -0.94, maxX: 0.94, width: 0.81, height: 6.74,
                                   note: "Platform at its 5.64 m max + 1.10 m guardrail = 6.74 m overall (derived from the sheet)"),
        ],
        verified: [
            EquipmentDimension(name: "Length, stowed", meters: 1.88, source: genieSheet),
            EquipmentDimension(name: "Length, stowed, deck extended", meters: 2.79, source: genieSheet),
            EquipmentDimension(name: "Width", meters: 0.81, source: genieSheet),
            EquipmentDimension(name: "Machine height, stowed (fixed guardrails)", meters: 2.00, source: genieSheet),
            EquipmentDimension(name: "Platform height, stowed", meters: 0.89, source: genieSheet),
            EquipmentDimension(name: "Platform height, max", meters: 5.64, source: genieSheet),
            EquipmentDimension(name: "Platform length, outside", meters: 1.88, source: genieSheet),
            EquipmentDimension(name: "Platform width, outside", meters: 0.78, source: genieSheet),
            EquipmentDimension(name: "Extension deck length", meters: 0.91, source: genieSheet),
            EquipmentDimension(name: "Guardrail height", meters: 1.10, source: genieSheet),
            EquipmentDimension(name: "Toeboard height", meters: 0.15, source: genieSheet),
            EquipmentDimension(name: "Wheelbase", meters: 1.55, source: genieSheet),
            EquipmentDimension(name: "Ground clearance, center", meters: 0.10, source: genieSheet),
            EquipmentDimension(name: "Tire diameter", meters: 0.31, source: genieSheet),
            EquipmentDimension(name: "Tire width", meters: 0.11, source: genieSheet),
            EquipmentDimension(name: "Turning radius, outside", meters: 1.80, source: genieSheet),
        ],
        estimated: [
            EquipmentDimension(name: "Chassis top height", meters: 0.55, source: "estimated: from the stowed side view on the sheet"),
            EquipmentDimension(name: "Chassis length", meters: 1.80, source: "estimated: slightly shorter than the platform in the side view"),
            EquipmentDimension(name: "Scissor stages", meters: 4, source: "estimated: counted in the raised drawing on the sheet"),
            EquipmentDimension(name: "Scissor arm length", meters: 1.50, source: "estimated: fits under the 1.88 m platform when folded"),
            EquipmentDimension(name: "Guardrail post spacing", meters: 0.62, source: "estimated: 4 bays per side, for looks only"),
        ],
        limitations: [
            "Built from simple shapes sized to the published numbers; no manufacturer CAD was found.",
            "The numbers in the feature request (1.83 m long, 1.80/2.16 m tall, 1.32 m wheelbase) do not match Genie's current sheet; the app uses the sheet. They likely describe an older model with fold-down rails.",
            "Raised pose shows the platform at its maximum only (no in-between heights yet).",
            "Ladder, controls, battery tray and pothole guards are not modeled.",
        ],
        sources: [genieSheet],
        assetOrigin: "Procedural model made in this app from simple shapes (no third-party 3D files, nothing copied).")

    // Brokk 200+: the product page publishes min width / min height / reach only. The three dimensioned technical
    // drawings on brokk.com are labeled "Brokk 200" (file names and the "200" badge); their width (780 mm) and
    // height (1351 mm) match the 200+'s published values, but they are not stated to be the 200+.
    static let brokkPage = "Brokk 200+ product page and product sheet: https://www.brokk.com/product/brokk-200/"
    static let brokkSide = "Brokk 200 technical drawing, side view (labeled Brokk 200): https://www.brokk.com/wp-content/uploads/2018/03/brokk200_drawings-02.svg"
    static let brokkFront = "Brokk 200 technical drawing, front view (labeled Brokk 200): https://www.brokk.com/wp-content/uploads/2018/03/brokk200_drawings-03.svg"
    static let brokkReach = "Brokk 200 reach diagram, 1 m grid (labeled Brokk 200): https://www.brokk.com/wp-content/uploads/2018/03/brokk200_drawings_rityta-1.svg"

    static let brokk200Plus = EquipmentSpec(
        id: "brokk-200plus",
        manufacturer: "Brokk",
        model: "200+",
        category: "Remote-controlled demolition robot",
        summary: "Tracked demolition robot on outriggers with a 3-part arm and hydraulic breaker. 0.78 m wide, 2,100 kg.",
        configurations: [
            EquipmentConfiguration(id: "transport", name: "Transport (arm folded)", minX: -1.09, maxX: 1.87, width: 0.78, height: 1.351,
                                   note: "Length 2.963 m from the Brokk 200 side drawing; width and height published for the 200+"),
            EquipmentConfiguration(id: "working", name: "Working (outriggers out, arm reaching)", minX: -1.09, maxX: 5.10, width: 2.184, height: 1.60,
                                   note: "Outriggers 2.184 m wide (Brokk 200 front drawing); horizontal reach 5.10 m incl. breaker (200+ published), measured from the turntable"),
        ],
        verified: [
            EquipmentDimension(name: "Width, minimum (200+)", meters: 0.780, source: brokkPage),
            EquipmentDimension(name: "Height, minimum (200+)", meters: 1.351, source: brokkPage),
            EquipmentDimension(name: "Horizontal reach incl. breaker (200+)", meters: 5.100, source: brokkPage),
            EquipmentDimension(name: "Vertical reach incl. breaker (200+)", meters: 5.450, source: brokkPage),
            EquipmentDimension(name: "Length, transport (Brokk 200 drawing)", meters: 2.963, source: brokkSide),
            EquipmentDimension(name: "Outrigger spread, length (Brokk 200 drawing)", meters: 2.182, source: brokkSide),
            EquipmentDimension(name: "Width, tracks extended (Brokk 200 drawing)", meters: 1.080, source: brokkFront),
            EquipmentDimension(name: "Width, outriggers out (Brokk 200 drawing)", meters: 2.184, source: brokkFront),
            EquipmentDimension(name: "Tail swing diameter (Brokk 200 drawing)", meters: 1.545, source: brokkFront),
        ],
        estimated: [
            EquipmentDimension(name: "Track length", meters: 1.34, source: "estimated: measured off the Brokk 200 side drawing (scaled by its 2963 mm length)"),
            EquipmentDimension(name: "Track height", meters: 0.32, source: "estimated: side drawing"),
            EquipmentDimension(name: "Body (power unit) length", meters: 1.46, source: "estimated: side drawing"),
            EquipmentDimension(name: "Body top height", meters: 1.16, source: "estimated: side drawing"),
            EquipmentDimension(name: "Turntable (slew center) from rear outrigger", meters: 1.09, source: "estimated: middle of the tracks in the side drawing"),
            EquipmentDimension(name: "Arm pivot height", meters: 1.25, source: "estimated: side drawing"),
            EquipmentDimension(name: "Working pose arm height", meters: 1.10, source: "estimated: reach diagram (1 m grid), arm drawn level"),
        ],
        limitations: [
            "Dimensioned drawings are for the Brokk 200 (not stated to be the 200+); only width, height and reach are published for the 200+. Values from each are labeled.",
            "Overall length is not published for the 200+; the 2.963 m comes from the Brokk 200 drawing.",
            "Arm segment lengths and breaker (BHB 305) size are not published; the arm is shaped to match the drawings, not measured.",
            "Working pose shows one arm position (level, full reach); the real arm moves through the whole reach diagram.",
            "No manufacturer CAD/STEP/BIM downloads were found on brokk.com.",
        ],
        sources: [brokkPage, brokkSide, brokkFront, brokkReach],
        assetOrigin: "Procedural model made in this app from simple shapes (no third-party 3D files, nothing copied).")
}

// MARK: - Placements (saved in equipment.json, next to the scan's own files)

struct EquipmentPlacement: Codable, Equatable, Identifiable {
    var id: String                     // persistent UUID, never an array index
    var specId: String
    var manufacturer: String           // copied from the catalog so the file reads on its own
    var model: String
    var configurationId: String
    var x: Float                       // scan frame, meters (floor spot of the model's origin)
    var z: Float
    var yaw: Float                     // radians around +y
    var scale: Float = 1               // always 1: equipment is never resized to fit
    var created: String
    var updated: String
    var author: String?                // who placed it, and who changed it last (nil = made alone, no name known)
    var changedBy: String?

    enum CodingKeys: String, CodingKey {
        case id, specId = "spec_id", manufacturer, model, configurationId = "configuration"
        case x, z, yaw = "yaw_radians", scale, created, updated, author, changedBy = "changed_by"
    }

    /// What people call it: "Brokk 200+". The model alone is only a number
    var name: String { manufacturer.isEmpty ? model : "\(manufacturer) \(model)" }
    var spec: EquipmentSpec? { EquipmentCatalog.spec(specId) }
    var configuration: EquipmentConfiguration? { spec?.configuration(configurationId) }

    static func new(spec: EquipmentSpec, at p: SIMD2<Float>, yaw: Float = 0) -> EquipmentPlacement {
        let now = ISO8601DateFormatter().string(from: Date())
        return EquipmentPlacement(id: UUID().uuidString, specId: spec.id, manufacturer: spec.manufacturer, model: spec.model,
                                  configurationId: spec.configurations[0].id, x: p.x, z: p.y, yaw: yaw, created: now, updated: now, author: me)
    }

    private static var me: String? { TagStore.author == "me" ? nil : TagStore.author }

    mutating func touch() {
        updated = ISO8601DateFormatter().string(from: Date())
        changedBy = Self.me
    }

    /// Local x axis (the machine's front) and z axis in the scan's floor plane. Matches RealityKit's rotation
    /// simd_quatf(angle: yaw, axis: [0,1,0]), which turns (1,0,0) into (cos yaw, 0, -sin yaw).
    var axisX: SIMD2<Float> { SIMD2(cos(yaw), -sin(yaw)) }
    var axisZ: SIMD2<Float> { SIMD2(sin(yaw), cos(yaw)) }

    /// The rectangle the machine covers on the floor in this configuration
    func footprint(_ c: EquipmentConfiguration) -> Footprint2D {
        let mid = (c.minX + c.maxX) / 2
        return Footprint2D(center: SIMD2(x, z) + axisX * mid, axisX: axisX, axisZ: axisZ, halfWidth: c.length / 2, halfDepth: c.width / 2)
    }

    /// Box-to-scan transform of the overall envelope (for tap tests). Box size = (length, height, width).
    func envelopeTransform(_ c: EquipmentConfiguration, floorY: Float) -> simd_float4x4 {
        let f = footprint(c)
        var m = matrix_identity_float4x4
        m.columns.0 = SIMD4(axisX.x, 0, axisX.y, 0)
        m.columns.1 = SIMD4(0, 1, 0, 0)
        m.columns.2 = SIMD4(axisZ.x, 0, axisZ.y, 0)
        m.columns.3 = SIMD4(f.center.x, floorY + c.height / 2, f.center.y, 1)
        return m
    }
}

struct EquipmentFile: Codable {
    var note = "Scan-to-Plan equipment placements. Scan frame, meters, y up. Not part of the RoomPlan scan (room.json is never changed). Geometric visualization only, not an engineering check."
    var items: [EquipmentPlacement] = []
}

enum EquipmentStore {
    static let fileName = "equipment.json"

    static func load(scanFolder: URL) -> [EquipmentPlacement] {
        guard let data = try? Data(contentsOf: scanFolder.appendingPathComponent(fileName)),
              let file = try? JSONDecoder().decode(EquipmentFile.self, from: data) else { return [] }
        return file.items
    }

    static func save(_ items: [EquipmentPlacement], scanFolder: URL) throws {
        try PlanVersions.checkOpen(scanFolder.appendingPathComponent(fileName))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(EquipmentFile(items: items)).write(to: scanFolder.appendingPathComponent(fileName), options: .atomic)
    }
}

// MARK: - Footprint geometry

extension Footprint2D {
    var corners: [SIMD2<Float>] {
        let x = axisX * halfWidth, z = axisZ * halfDepth
        return [center - x - z, center + x - z, center + x + z, center - x + z]
    }
    var edges: [Segment2D] { let c = corners; return (0..<4).map { Segment2D(a: c[$0], b: c[($0 + 1) % 4]) } }

    /// Do two rotated rectangles overlap? (separating axis test). `shrink` ignores touching edges.
    func overlaps(_ o: Footprint2D, shrink: Float = 0.01) -> Bool {
        for axis in [axisX, axisZ, o.axisX, o.axisZ] {
            func extent(_ f: Footprint2D) -> Float { abs(simd_dot(f.axisX, axis)) * f.halfWidth + abs(simd_dot(f.axisZ, axis)) * f.halfDepth }
            let gap = abs(simd_dot(o.center - center, axis)) - extent(self) - extent(o)
            if gap > -shrink { return false }
        }
        return true
    }

    /// Does a line segment cross or sit inside this rectangle?
    func touches(_ s: Segment2D) -> Bool {
        if contains(s.a, margin: -0.005) || contains(s.b, margin: -0.005) { return true }
        return edges.contains { RoomLayout.intersection(s.a, s.b, $0.a, $0.b) != nil }
    }
}

extension RoomLayout {
    /// The same room with the placed machines standing in it, so nobody walks or carries anything through them
    /// The machines this path runs through
    static func machines(on path: [SIMD2<Float>], _ machines: [EquipmentPlacement]) -> [EquipmentPlacement] {
        machines.filter { m in
            guard let c = m.configuration else { return false }
            let f = m.footprint(c)
            return zip(path, path.dropFirst()).contains { a, b in (0...10).contains { f.contains(a + (b - a) * (Float($0) / 10)) } }
        }
    }

    func avoiding(_ machines: [EquipmentPlacement]) -> RoomLayout {
        var room = self
        for m in machines { if let c = m.configuration { var f = m.footprint(c); f.top = c.height; room.objects.append(f) } }
        return room
    }
}

// MARK: - Fit checks (visual aid only)

enum EquipmentFitIssue: Equatable {
    case crossesWall
    case overlapsObject(Int)                       // index into RoomLayout.objects (scan boxes)
    case overlapsEquipment(String)                 // other placement id
    case outsideScannedFloor
    case tallerThanCeiling(height: Float, ceiling: Float)

    var text: String {
        switch self {
        case .crossesWall: return "Crosses a wall"
        case .overlapsObject: return "Overlaps a scanned object"
        case .overlapsEquipment: return "Overlaps other equipment"
        case .outsideScannedFloor: return "Sticks out past the scanned floor"
        case .tallerThanCeiling(let h, let c): return String(format: "Taller than the walls (%.2f m vs %.2f m)", h, c)
        }
    }
}

struct DoorFit {
    let doorWidth: Float
    let doorHeight: Float
    let fitsWidth: Bool
    let fitsHeight: Bool
    var margin: Float                              // width spare (negative = too narrow), meters
}

enum EquipmentFit {

    static func issues(for p: EquipmentPlacement, in room: RoomLayout, others: [EquipmentPlacement]) -> [EquipmentFitIssue] {
        guard let c = p.configuration else { return [] }
        let f = p.footprint(c)
        var out: [EquipmentFitIssue] = []
        if room.wallSegmentsWithDoorways().contains(where: { f.touches($0) }) { out.append(.crossesWall) }
        for (i, o) in room.objects.enumerated() where f.overlaps(o) { out.append(.overlapsObject(i)) }
        for o in others where o.id != p.id {
            if let oc = o.configuration, f.overlaps(o.footprint(oc)) { out.append(.overlapsEquipment(o.id)) }
        }
        if !room.floors.isEmpty, f.corners.contains(where: { corner in !room.floors.contains { $0.contains(corner, margin: 0.02) } }) {
            out.append(.outsideScannedFloor)
        }
        if let ceiling = room.wallHeight, c.height > ceiling + 0.005 { out.append(.tallerThanCeiling(height: c.height, ceiling: ceiling)) }
        return out
    }

    /// Would the machine, in this configuration, pass through each doorway / opening (width and height only)?
    static func doors(for c: EquipmentConfiguration, in room: RoomLayout) -> [DoorFit] {
        zip(room.passages, room.passageHeights).map { seg, h in
            let w = simd_length(seg.b - seg.a)
            return DoorFit(doorWidth: w, doorHeight: h, fitsWidth: c.width < w, fitsHeight: h <= 0 || c.height < h, margin: w - c.width)
        }
    }
}
