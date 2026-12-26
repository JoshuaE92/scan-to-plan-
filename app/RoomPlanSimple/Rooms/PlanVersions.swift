/*
Scan-to-Plan addition.

A room's whole life, as files. Autosave keeps your work; Finish keeps a version forever (like a git commit).

    scan_2026.../            the working copy (what you edit, saved all the time)
        room.json, tags.json, route.json (if there is one), ...
        info.json            the room's name (belongs to the room, not to a version)
        editing              an empty file: someone tapped Edit after a Finish, so the room opens in the working copy
        versions/v1/         what was agreed: the same files, complete, plus finished.json
        drafts/d1/           work that wasn't finished, kept because someone went back to an older version

  - Edit:          the working copy opens again. Finish then makes the next version.
  - Restore:       the working copy becomes that version again. What was there is kept in drafts first, so nothing is ever lost.
  - Make a copy:   a new room of its own, without the old versions.

finished.json is what makes a folder closed. The app's save functions ask checkOpen first and refuse to write next to one,
so nothing that saves by itself when a scan opens (heat map, readings, labels, route) can change a finished plan.
Pure Foundation, so the Mac self-test runs it (tools/tests/run_versions_selftest.sh).
*/

import Foundation

/// finished.json
struct FinishedPlan: Codable, Equatable {
    let scan: String
    let version: Int                    // drafts are numbered by themselves
    let finished: String                // ISO-8601
    var draft: Bool? = nil              // true = unfinished work that was kept, not something the team agreed on
    var isDraft: Bool { draft == true }

    /// "Version 1 · finished Dec 22, 2026 at 7:40 PM"
    var label: String {
        let when = ISO8601DateFormatter().date(from: finished)?.formatted(date: .abbreviated, time: .shortened) ?? finished
        return isDraft ? "Unfinished work · kept \(when)" : "Version \(version) · finished \(when)"
    }
}

enum PlanVersionError: LocalizedError {
    case closed(String)

    var errorDescription: String? {
        switch self {
        case .closed(let file): return "This plan is finished, so \(file) wasn't changed."
        }
    }
}

/// info.json
struct RoomInfo: Codable, Equatable {
    static let longestName = 60
    var name: String?
    var copiedFrom: String?             // the folder name of the room this is a copy of

    static let fileName = "info.json"

    static func load(from room: URL) -> RoomInfo {
        (try? Data(contentsOf: room.appendingPathComponent(fileName))).flatMap { try? JSONDecoder().decode(RoomInfo.self, from: $0) } ?? RoomInfo()
    }

    func save(to room: URL) throws {
        try JSONEncoder().encode(self).write(to: room.appendingPathComponent(Self.fileName), options: .atomic)
    }

    /// The name someone gave it, or "Room, Dec 15 at 9:03 PM" from a folder called scan_20261215_210354
    static func title(of room: URL) -> String {
        if let name = load(from: room).name, !name.isEmpty { return name }
        let folder = room.lastPathComponent, parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyyMMdd_HHmmss"
        guard folder.hasPrefix("scan_"), let date = parser.date(from: String(folder.dropFirst(5).prefix(15))) else { return folder }
        return "Room, " + date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}

enum PlanVersions {
    typealias Saved = (plan: FinishedPlan, url: URL)

    static let marker = "finished.json"
    static let folderName = "versions"
    static let draftsName = "drafts"
    static let editingName = "editing"
    /// About the room as a whole, so never part of a version. The fact sheet is worked out again each time.
    private static let leftOut: Set<String> = [folderName, draftsName, editingName, RoomInfo.fileName, "team.json", marker, "facts.json", ".DS_Store"]

    static func isClosed(_ folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(marker).path)
    }

    /// Every save function calls this first. Throws if the file belongs to a finished plan.
    static func checkOpen(_ file: URL) throws {
        if isClosed(file.deletingLastPathComponent()) { throw PlanVersionError.closed(file.lastPathComponent) }
    }

    /// The finished versions of a scan, oldest first
    static func all(in room: URL) -> [Saved] { saved(in: room.appendingPathComponent(folderName, isDirectory: true)) }

    /// Unfinished work that was kept, oldest first
    static func drafts(in room: URL) -> [Saved] { saved(in: room.appendingPathComponent(draftsName, isDirectory: true)) }

    private static func saved(in folder: URL) -> [Saved] {
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return items.compactMap { url in
            guard let data = try? Data(contentsOf: url.appendingPathComponent(marker)),
                  let plan = try? JSONDecoder().decode(FinishedPlan.self, from: data) else { return nil }
            return (plan, url)
        }.sorted { $0.plan.version < $1.plan.version }
    }

    // MARK: - Edit

    /// Never finished, or someone tapped Edit since the last Finish
    static func isEditing(_ room: URL) -> Bool {
        FileManager.default.fileExists(atPath: room.appendingPathComponent(editingName).path) || all(in: room).isEmpty
    }

    static func startEditing(_ room: URL) throws {
        try Data().write(to: room.appendingPathComponent(editingName))
    }

    // MARK: - Finish

    /// Closes the plan: copies the working files into the next version folder.
    /// A route is optional: a plan can be just what was marked. `withRoute` false leaves a saved route out of the finished copy.
    static func finish(_ room: URL, withRoute: Bool = true, now: Date = Date()) throws -> Saved {
        guard !isClosed(room) else { throw PlanVersionError.closed(room.lastPathComponent) }
        let done = try keep(room, in: folderName, letter: "v", after: all(in: room), leaving: withRoute ? [] : ["route.json"], draft: nil, now: now)
        try? FileManager.default.removeItem(at: room.appendingPathComponent(editingName))
        return done
    }

    /// Copies the working files into versions/v2 or drafts/d1.
    /// Built under a hidden name and renamed at the end, so an app that dies halfway never leaves half a version.
    private static func keep(_ room: URL, in folder: String, letter: String, after: [Saved], leaving: Set<String> = [], draft: Bool?, now: Date) throws -> Saved {
        let fm = FileManager.default
        let plan = FinishedPlan(scan: room.lastPathComponent, version: (after.last?.plan.version ?? 0) + 1,
                                finished: ISO8601DateFormatter().string(from: now), draft: draft)
        let parent = room.appendingPathComponent(folder, isDirectory: true)
        let building = parent.appendingPathComponent(".building", isDirectory: true)
        let done = parent.appendingPathComponent("\(letter)\(plan.version)", isDirectory: true)
        try? fm.removeItem(at: building)                    // left over from one that was cut off
        try fm.createDirectory(at: building, withIntermediateDirectories: true)
        do {
            for name in try files(in: room) where !leaving.contains(name) {
                try fm.copyItem(at: room.appendingPathComponent(name), to: building.appendingPathComponent(name))
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(plan).write(to: building.appendingPathComponent(marker))
            try fm.moveItem(at: building, to: done)
        } catch {
            try? fm.removeItem(at: building)
            throw error
        }
        return (plan, done)
    }

    // MARK: - Restore

    /// Makes the working copy the same as an older version, ready to edit.
    /// `keeping`: files that stay even though the version doesn't have them.
    /// What was there is kept as a draft first, unless a version already has exactly that. Returns that draft.
    @discardableResult
    static func restore(_ version: URL, in room: URL, keeping: Set<String> = [], now: Date = Date()) throws -> Saved? {
        let fm = FileManager.default
        let known = all(in: room) + drafts(in: room)
        let draft = known.contains { same(room, $0.url) } ? nil
            : try keep(room, in: draftsName, letter: "d", after: drafts(in: room), draft: true, now: now)
        try startEditing(room)                              // before the files change: if the app dies halfway, the draft is safe and the room still opens
        let wanted = try files(in: version)
        for name in wanted {
            let from = version.appendingPathComponent(name), to = room.appendingPathComponent(name)
            if fm.contentsEqual(atPath: from.path, andPath: to.path) { continue }       // the scan and its photos never change
            let fresh = room.appendingPathComponent(".restoring")
            try? fm.removeItem(at: fresh)
            try fm.copyItem(at: from, to: fresh)
            if fm.fileExists(atPath: to.path) { _ = try fm.replaceItemAt(to, withItemAt: fresh) } else { try fm.moveItem(at: fresh, to: to) }
        }
        for name in try files(in: room) where !wanted.contains(name) && !keeping.contains(name) { try fm.removeItem(at: room.appendingPathComponent(name)) }
        return draft
    }

    // MARK: - Make a copy

    /// A new room from what's in `source` (a working copy or any version), without its versions
    static func copy(_ source: URL, of room: URL, to destination: URL, name: String) throws {
        let fm = FileManager.default
        let building = destination.deletingLastPathComponent().appendingPathComponent(".copying", isDirectory: true)
        try? fm.removeItem(at: building)
        try fm.createDirectory(at: building, withIntermediateDirectories: true)
        do {
            for file in try files(in: source) { try fm.copyItem(at: source.appendingPathComponent(file), to: building.appendingPathComponent(file)) }
            try RoomInfo(name: name, copiedFrom: room.lastPathComponent).save(to: building)
            try fm.moveItem(at: building, to: destination)
        } catch {
            try? fm.removeItem(at: building)
            throw error
        }
    }

    /// "House copy", then "House copy 2", ...
    static func copyName(of title: String, taken: [String]) -> String {
        let first = "\(title) copy"
        guard taken.contains(first) else { return first }
        return (2...).lazy.map { "\(first) \($0)" }.first { !taken.contains($0) }!
    }

    // MARK: - Pieces

    /// The files that make up the plan
    private static func files(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { !leftOut.contains($0) && !$0.hasPrefix(".") }
    }

    /// The same plan? (plan.json only says which layers are on, and when that was saved)
    private static func same(_ a: URL, _ b: URL) -> Bool {
        guard let x = try? Set(files(in: a)).subtracting(["plan.json"]), let y = try? Set(files(in: b)).subtracting(["plan.json"]), x == y else { return false }
        return x.allSatisfy { FileManager.default.contentsEqual(atPath: a.appendingPathComponent($0).path, andPath: b.appendingPathComponent($0).path) }
    }
}
