/*
Scan-to-Plan addition.

Live workspace, the part without a network: what gets sent, and how changes from several people become one plan.
The connection is LiveSession.swift. Pure Foundation, so the Mac self-test runs it (tools/tests/run_live_selftest.sh).

One person starts it (the host). The others join and get the room. Everyone has a full copy on their own device.

WHO WINS when two people change the same tag at the same moment? The host's order does. A change goes to the host, the host
puts it in its list and sends it on to EVERYONE, also back to the person who made it. So all lists end up the same as the host's.
(Figma does the same with its server: the last change the server gets wins.)
*/

import Foundation
import simd

/// Where someone is, in the room's own coordinates (scan frame, meters), so it's right at any model size
struct LivePose: Codable, Equatable {
    var eye: SIMD3<Float>
    var look: SIMD3<Float>              // which way they look, length 1
    var looksAt: SIMD3<Float>?          // the first thing in the middle of their screen: an object, a wall, the floor
    var isInside: Bool                  // in Walkthrough (standing in the room), not looking at the model from outside
    var at = ProcessInfo.processInfo.systemUptime       // when, on the sender's own clock
}

/// Smooth movement. Positions arrive about 20 times a second and unevenly, the screen draws 60 times a second.
/// So we show everyone a moment late: then the next position is already here, and we can glide between two known ones.
struct LiveTrack {
    static let delay = 0.15
    private var poses: [LivePose] = []
    private var clocks = 0.0            // our clock minus theirs, plus the quickest trip so far

    mutating func add(_ pose: LivePose, now: Double) {
        let gap = now - pose.at
        if let last = poses.last {
            if abs(gap - clocks) > 2 { poses = [] }                  // they restarted, or were away: begin again
            else if pose.at <= last.at { return }
        }
        // Slow trips are just bad luck; only follow them a little, in case the two clocks drift apart
        clocks = poses.isEmpty || gap < clocks ? gap : clocks + (gap - clocks) * 0.001
        poses.append(pose)
        while poses.count > 2, poses[1].at < pose.at - 1 { poses.removeFirst() }
    }

    func pose(now: Double) -> LivePose? {
        let t = now - clocks - Self.delay
        guard let next = poses.firstIndex(where: { $0.at > t }) else { return poses.last }
        guard next > 0 else { return poses[0] }
        let a = poses[next - 1], b = poses[next]
        let k = Float((t - a.at) / (b.at - a.at))
        var p = b
        p.eye = a.eye + (b.eye - a.eye) * k
        let look = a.look + (b.look - a.look) * k
        if simd_length(look) > 1e-3 { p.look = simd_normalize(look) }
        if let from = a.looksAt, let to = b.looksAt { p.looksAt = from + (to - from) * k }
        return p
    }
}

/// Something in the plan that has an id: a tag, a machine
protocol LiveItem: Codable, Equatable {
    var id: String { get }
    /// Someone else's newer copy of this. What has to survive from ours?
    func merged(into newer: Self) -> Self
}
extension LiveItem { func merged(into newer: Self) -> Self { newer } }
extension EquipmentPlacement: LiveItem {}
extension Tag: LiveItem {
    /// The newer copy wins, except notes: those only add up, so two people writing at once both keep theirs
    func merged(into newer: Tag) -> Tag {
        var out = newer
        let known = Set(newer.notes.map(\.id))
        out.notes = (newer.notes + notes.filter { !known.contains($0.id) }).sorted { ($0.at, $0.id) < ($1.at, $1.id) }
        return out
    }
}

/// What's different between two lists of tags or machines
struct ListChanges<Item: LiveItem>: Codable, Equatable {
    var changed: [Item] = []
    var deleted: [String] = []
    var isEmpty: Bool { changed.isEmpty && deleted.isEmpty }

    static func between(_ old: [Item], _ new: [Item]) -> ListChanges {
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), ids = Set(new.map(\.id))
        return ListChanges(changed: new.filter { before[$0.id] != $0 }, deleted: old.map(\.id).filter { !ids.contains($0) })
    }

    func applied(to items: [Item]) -> [Item] {
        let gone = Set(deleted)
        var out = items.filter { !gone.contains($0.id) }
        for item in changed {
            if let i = out.firstIndex(where: { $0.id == item.id }) { out[i] = out[i].merged(into: item) } else { out.append(item) }
        }
        return out
    }
}
typealias TagChanges = ListChanges<Tag>

/// The whole route each time: it's one line, so it can't be merged. The last one wins.
struct LiveRoute: Codable {
    var file: RouteFile?                // nil = there's no way through any more
    var problem: String?                // ...and why
    var isMoving = false                // a finger is still dragging it
}

/// Everything two people can change in a room
struct LivePlan: Codable {
    var tags: [Tag]
    var equipment: [EquipmentPlacement]
    var route: RouteFile?
    var team: Team
}

enum LiveChange: Codable {
    case tags(TagChanges)
    case equipment(ListChanges<EquipmentPlacement>)
    case route(LiveRoute)
    case plan(LivePlan)                 // host -> someone who just opened the room: exactly this
}

extension LiveChange {
    /// The same change with the right name on it. `who` = the person on that line; `plan` = what the host has now.
    /// What was there before keeps its author, everything new gets theirs. Impossible positions and endless texts don't get in.
    func signed(by who: String, over plan: LivePlan?) -> LiveChange {
        switch self {
        case .tags(var change):
            let known = Dictionary((plan?.tags ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            change.changed = change.changed.filter { SurveyFiles.isPlausible($0.position) }.map { tag in
                var t = tag
                let was = known[t.id], notes = Dictionary((was?.notes ?? []).map { ($0.id, $0.author) }, uniquingKeysWith: { a, _ in a })
                t.label = String(t.label.prefix(Tag.longestLabel))
                if let was { t.author = was.author } else if t.source == "human" { t.author = who }
                if t.changedBy != nil, t.changedBy != was?.changedBy { t.changedBy = who }
                t.notes = t.notes.prefix(200).map { var n = $0; n.author = notes[n.id] ?? who; n.text = String(n.text.prefix(Tag.longestNote)); return n }
                return t
            }
            return .tags(change)
        case .equipment(var change):
            let known = Dictionary((plan?.equipment ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            change.changed = change.changed.filter { SurveyFiles.isPlausible([$0.x, 0, $0.z]) && $0.yaw.isFinite }.map { machine in
                var m = machine
                let was = known[m.id]
                m.author = was == nil ? who : was?.author
                if m.changedBy != nil, m.changedBy != was?.changedBy { m.changedBy = who }
                return m
            }
            return .equipment(change)
        case .route(var route):
            if route.file?.by != nil { route.file?.by = who }
            return .route(route)
        case .plan: return self
        }
    }
}

/// What someone is busy with right now. Shown to the others, saved nowhere.
struct LiveMark: Codable, Equatable {
    var doing: String?                  // "drawing a route"
    var measure: [SIMD3<Float>] = []    // the points they measure between
    var draw: [SIMD2<Float>] = []       // the line under their finger (x, z)
}

/// team.json: everyone who worked on this room, their color, and what they did. Belongs to the room, not to a version.
struct Team: Codable, Equatable {
    struct Entry: Codable, Equatable { var who: String; var what: String; var at: Date }
    var colors: [String: Int] = [:]     // name -> which color (LiveUI.colors)
    var activity: [Entry] = []          // oldest first

    static let fileName = "team.json"
    static let colorCount = 6

    /// `folder`: the room, or one of its versions (versions/v2), which has the room two levels up
    static func load(near folder: URL) -> Team {
        for home in [folder, folder.deletingLastPathComponent().deletingLastPathComponent()] {
            if let data = try? Data(contentsOf: home.appendingPathComponent(fileName)), let team = try? JSONDecoder().decode(Team.self, from: data) { return team }
        }
        return Team()
    }

    func save(to room: URL) {
        do { try JSONEncoder().encode(self).write(to: room.appendingPathComponent(Self.fileName), options: .atomic) }
        catch { print("⚠️ Could not save team.json: \(error)") }
    }

    /// Everyone a different color, and the same one next time
    static func giveColor(to name: String, in colors: inout [String: Int]) {
        guard colors[name] == nil else { return }
        let used = Set(colors.values)
        colors[name] = (0..<colorCount).first { !used.contains($0) } ?? colors.count % colorCount
    }

    /// Doing the same thing again within a minute (turning a machine five times) is one line
    mutating func log(_ who: String, _ what: String, now: Date = Date()) {
        if let last = activity.last, last.who == who, last.what == what, now.timeIntervalSince(last.at) < 60 { activity[activity.count - 1].at = now; return }
        activity.append(Entry(who: who, what: what, at: now))
        if activity.count > 200 { activity.removeFirst(activity.count - 200) }
    }
}

/// Changes in words: "added the tag Drum"
enum LiveWords {
    static func tags(_ old: [Tag], _ new: [Tag]) -> [String] {
        let change = TagChanges.between(old, new), before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func name(_ t: Tag) -> String { t.label.isEmpty ? "a tag" : t.label }
        var lines: [String] = [], suggested = 0
        for tag in change.changed {
            guard let was = before[tag.id] else {
                if tag.status == "pending" { suggested += 1 } else { lines.append("added the tag \(name(tag))") }
                continue
            }
            let known = Set(was.shownNotes.map(\.id))
            for note in tag.shownNotes where !known.contains(note.id) { lines.append("wrote on \(name(tag)): \(note.text.prefix(80))") }
            if tag.shownNotes.count < was.shownNotes.count { lines.append("took back a note on \(name(tag))") }
            if tag.status == "rejected", was.status != "rejected" { lines.append("rejected the name \(name(was))") }
            else if was.status == "pending", tag.status != "pending" { lines.append(tag.label == was.label ? "confirmed the name \(name(tag))" : "named an object \(name(tag))") }
            else if tag.label != was.label { lines.append("renamed \(name(was)) to \(name(tag))") }
            if tag.status != "rejected", tag.avoidSetBy != "app", tag.blocksRoute != was.blocksRoute || (tag.blocksRoute && tag.avoidSize != was.avoidSize) {
                lines.append(tag.blocksRoute ? "marked \(name(tag)) for the route to avoid" : "let the route pass \(name(tag)) again")
            }
        }
        lines += change.deleted.compactMap { before[$0] }.map { "removed the tag \(name($0))" }
        if suggested > 0 { lines.append("got suggested names for \(suggested) object\(suggested == 1 ? "" : "s")") }
        return lines.count > 4 ? ["changed \(change.changed.count + change.deleted.count) tags"] : lines
    }

    static func equipment(_ old: [EquipmentPlacement], _ new: [EquipmentPlacement]) -> [String] {
        let change = ListChanges.between(old, new), before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return change.changed.compactMap { p in
            guard let was = before[p.id] else { return "placed the \(p.name)" }
            if was.x != p.x || was.z != p.z { return "moved the \(p.name)" }
            if was.yaw != p.yaw { return "turned the \(p.name)" }
            return was.configurationId != p.configurationId ? "changed the pose of the \(p.name)" : nil
        } + change.deleted.compactMap { before[$0] }.map { "removed the \($0.name)" }
    }
}

enum LiveMessage: Codable {
    case hello(name: String)            // guest -> host: may I come in?
    case refused
    case you(name: String, seat: String, key: Data)     // host -> guest: you're in. The name everyone sees, and what you need to come back
    /// Coming back after the line broke. Guest -> host, then host -> guest. The key itself is never sent, only a proof of having it,
    /// good for this one connection. `got`: how many of your changes the host has.
    case back(seat: String, proof: Data, got: Int)
    case people([String: String], colors: [String: Int])       // host -> guest: who else is here (id and name), everyone's color by name
    case pose(from: String, LivePose)   // `from` is filled in by the host
    case mark(from: String, LiveMark)   // the same
    case change(by: String, LiveChange) // `by`: the name, filled in by the host, so nobody can sign for someone else
    case opened(photos: [String])       // guest -> host: the room is open, and these photos are already here
    case ended(why: String?)            // the host stopped
    case left                           // a guest is going. Said out loud: noticing a dead line takes a while
}

/// The room as one file: the plan first, so it opens at once. The photos follow one by one (they're over 95% of the size).
struct RoomPackage: Codable {
    var folder: String                  // scan_2026...
    var title: String
    var files: [String: Data]

    /// Only these are sent, and only these are accepted, so a package can never write anywhere else.
    /// Not sources.json: that's the simulation's answer key.
    static let allowed: Set<String> = ["room.json", "tags.json", "route.json", "equipment.json", "plan.json", "job.json", "heatmap.json", "readings.csv",
                                       "detector.json", "survey_version.txt", "scan_path.csv", "keyframes.json", Team.fileName]
    static let photos = "keyframes"

    static func isPhoto(_ name: String) -> Bool { name.range(of: "^[0-9]{1,6}\\.jpg$", options: .regularExpression) != nil }

    static func isFolder(_ name: String) -> Bool { name.range(of: "^[A-Za-z0-9_-]{1,100}$", options: .regularExpression) != nil }

    static func pack(_ folder: URL, name: String, title: String) throws -> Data {
        var files: [String: Data] = [:]
        for file in allowed { if let data = try? Data(contentsOf: folder.appendingPathComponent(file)) { files[file] = data } }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(RoomPackage(folder: name, title: title, files: files))
    }

    enum Problem: LocalizedError {
        case notARoom
        var errorDescription: String? { "What came in isn't a room this app can open." }
    }

    static func unpack(_ data: Data) throws -> RoomPackage {
        var package = try PropertyListDecoder().decode(RoomPackage.self, from: data)
        guard isFolder(package.folder), package.files["room.json"] != nil, package.files.keys.allSatisfy(allowed.contains) else { throw Problem.notARoom }
        // A damaged heat map or route stays out: the app makes a new heat map from the readings, and a route can be planned again
        if let d = package.files["heatmap.json"], (try? JSONDecoder().decode(HeatMapGrid.self, from: d)) == nil { package.files["heatmap.json"] = nil }
        if let d = package.files["route.json"], (try? JSONDecoder().decode(RouteFile.self, from: d)) == nil { package.files["route.json"] = nil }
        package.title = String(package.title.prefix(RoomInfo.longestName))
        return package
    }

    /// Puts the room in `rooms` as a room of its own, never on top of yours: joining the same room twice updates that same copy,
    /// and what you changed in it in between is kept as a draft. Returns the folder's name.
    static func save(_ package: RoomPackage, in rooms: URL, from host: String) throws -> String {
        let fm = FileManager.default
        let name = package.folder.hasSuffix("_live") ? package.folder : package.folder + "_live"
        let home = rooms.appendingPathComponent(name, isDirectory: true)
        let incoming = rooms.appendingPathComponent(".incoming", isDirectory: true)
        try? fm.removeItem(at: incoming)
        try fm.createDirectory(at: incoming, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: incoming) }
        for (file, data) in package.files { try data.write(to: incoming.appendingPathComponent(file)) }
        if fm.fileExists(atPath: home.appendingPathComponent("room.json").path) {
            try PlanVersions.restore(incoming, in: home, keeping: [photos])
        } else {
            try? fm.removeItem(at: home)
            try fm.moveItem(at: incoming, to: home)
        }
        if let team = package.files[Team.fileName] { try team.write(to: home.appendingPathComponent(Team.fileName), options: .atomic) }
        try fm.createDirectory(at: home.appendingPathComponent(photos), withIntermediateDirectories: true)
        try RoomInfo(name: "\(package.title) (with \(host))", copiedFrom: package.folder).save(to: home)
        return name
    }
}
