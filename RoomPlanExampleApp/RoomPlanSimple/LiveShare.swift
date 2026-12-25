/*
Scan-to-Plan addition.

Live workspace, the part without a network: what gets sent, and how tag changes from several people become one list.
The connection is LiveSession.swift. Pure Foundation, so the Mac self-test runs it (tools/run_live_selftest.sh).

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
    var looksAt: SIMD3<Float>?          // the spot on the floor in the middle of their screen
    var isInside: Bool                  // in Walkthrough (standing in the room), not looking at the model from outside
}

struct TagChanges: Codable, Equatable {
    var changed: [Tag] = []
    var deleted: [String] = []
    var isEmpty: Bool { changed.isEmpty && deleted.isEmpty }

    static func between(_ old: [Tag], _ new: [Tag]) -> TagChanges {
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), ids = Set(new.map(\.id))
        return TagChanges(changed: new.filter { before[$0.id] != $0 }, deleted: old.map(\.id).filter { !ids.contains($0) })
    }

    func applied(to tags: [Tag]) -> [Tag] {
        let gone = Set(deleted)
        var out = tags.filter { !gone.contains($0.id) }
        for tag in changed {
            if let i = out.firstIndex(where: { $0.id == tag.id }) { out[i] = tag } else { out.append(tag) }
        }
        return out
    }
}

enum LiveMessage: Codable {
    case hello(name: String)            // guest -> host: may I come in?
    case refused
    case people([String: String])       // host -> guest: who else is here, id and name
    case pose(from: String, LivePose)   // `from` is filled in by the host
    case tags(TagChanges)
    case allTags([Tag])                 // host -> someone who just opened the room: exactly this list
    case opened(photos: [String])       // guest -> host: the room is open, and these photos are already here
    case ended                          // the host stopped
    case left                           // a guest is going. Said out loud: noticing a dead line takes a while
}

/// The room as one file: the plan first, so it opens at once. The photos follow one by one (they're over 95% of the size).
struct RoomPackage: Codable {
    var folder: String                  // scan_2026...
    var title: String
    var files: [String: Data]

    /// Only these are sent, and only these are accepted, so a package can never write anywhere else.
    /// Not sources.json: that's the simulation's answer key.
    static let allowed: Set<String> = ["room.json", "tags.json", "route.json", "equipment.json", "plan.json", "heatmap.json", "readings.csv",
                                       "detector.json", "survey_version.txt", "scan_path.csv", "keyframes.json"]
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
        let package = try PropertyListDecoder().decode(RoomPackage.self, from: data)
        guard isFolder(package.folder), package.files["room.json"] != nil, package.files.keys.allSatisfy(allowed.contains) else { throw Problem.notARoom }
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
        try fm.createDirectory(at: home.appendingPathComponent(photos), withIntermediateDirectories: true)
        try RoomInfo(name: "\(package.title) (with \(host))", copiedFrom: package.folder).save(to: home)
        return name
    }
}
