/*
Scan-to-Plan addition (not part of the original sample).

The app's own library of scans for the Workspace screen. A "scan" is a folder made by
"Export ALL formats" (room.json, keyframes/, scan_path.csv, ...). Imported scans are copied
into Documents/Scans/, so they survive an app restart and show up in the Files app
(Files > On My iPhone > RoomPlanSimple > Scans).
*/

import Foundation
import RoomPlan

struct ScanFolder {
    let name: String                        // the room's folder, scan_2026...
    let url: URL                            // a finished plan: its own folder, versions/v1 (PlanVersions.swift)
    var finished: FinishedPlan?             // set = closed: look, don't change
    var isClosed: Bool { finished != nil }
    var home: URL { ScanLibrary.root.appendingPathComponent(name, isDirectory: true) }       // the room's own folder, whichever version this is
    var title: String { RoomInfo.title(of: home) }

    /// What you can do with what's on screen
    enum NextStep { case finish, edit, restore }
    var nextStep: NextStep {
        guard let finished else { return .finish }
        let isNewest = !finished.isDraft && finished.version == PlanVersions.all(in: home).last?.plan.version
        return isNewest && !PlanVersions.isEditing(home) ? .edit : .restore
    }

    /// The line under the name: "Editing · changed today at 9:59 PM", "Version 1 · finished ..."
    var status: String {
        if let finished { return finished.label }
        let changed = ["tags.json", "route.json", "equipment.json", "plan.json", "job.json", "room.json"].compactMap {
            (try? url.appendingPathComponent($0).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        }.max()
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        let last = PlanVersions.all(in: home).last.map { " · version \($0.plan.version) kept" } ?? ""
        return "Editing" + (changed.map { " · changed \(formatter.string(from: $0))" } ?? "") + last
    }
}

enum ScanLibraryError: LocalizedError {
    case noRoomJSON(String)

    var errorDescription: String? {
        switch self {
        case .noRoomJSON(let name):
            return "\"\(name)\" has no room.json. Pick the scan folder itself (the one that contains room.json)."
        }
    }
}

enum ScanLibrary {

    /// Documents/Scans (created on first use)
    static var root: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = docs.appendingPathComponent("Scans", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Every folder in Documents/Scans that contains a room.json, newest name first.
    /// A finished one opens its newest version; one that's being edited opens the working copy.
    static func list() -> [ScanFolder] {
        let items = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return items
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .filter { !$0.lastPathComponent.hasPrefix(".") }           // a save that was cut off
            .filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("room.json").path) }
            .map { current(of: $0.lastPathComponent) }
            .sorted { $0.name > $1.name }
    }

    /// How a room opens
    static func current(of name: String) -> ScanFolder {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        guard !PlanVersions.isEditing(folder), let last = PlanVersions.all(in: folder).last else { return ScanFolder(name: name, url: folder) }
        return ScanFolder(name: name, url: last.url, finished: last.plan)
    }

    /// Opens the working copy again. The finished version stays as it is.
    static func edit(_ scan: ScanFolder) throws -> ScanFolder {
        try PlanVersions.startEditing(scan.home)
        return current(of: scan.name)
    }

    /// Goes back to this version (or draft), ready to edit
    static func restore(_ scan: ScanFolder) throws -> ScanFolder {
        try PlanVersions.restore(scan.url, in: scan.home)
        return current(of: scan.name)
    }

    /// A new room from what's on screen, without the old versions
    static func copy(_ scan: ScanFolder) throws -> ScanFolder {
        var name = newFolderName()
        while FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path) { name += "_copy" }
        try PlanVersions.copy(scan.url, of: scan.home, to: root.appendingPathComponent(name, isDirectory: true),
                              name: PlanVersions.copyName(of: scan.title, taken: list().map(\.title)))
        return current(of: name)
    }

    static func rename(_ scan: ScanFolder, to name: String) throws {
        var info = RoomInfo.load(from: scan.home)
        info.name = name
        try info.save(to: scan.home)
    }

    private static func newFolderName() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return "scan_\(formatter.string(from: Date()))"
    }

    /// Closes the plan and returns the finished version
    static func finish(_ scan: ScanFolder, withRoute: Bool = true) throws -> ScanFolder {
        let done = try PlanVersions.finish(scan.url, withRoute: withRoute)
        return ScanFolder(name: scan.name, url: done.url, finished: done.plan)
    }

    /// Puts a scan that was just made straight into Documents/Scans, so the Workspace can open it without an export and import.
    /// Same files as Export ALL, minus the 3D models. Built under a hidden name and renamed at the end, so there's never half a scan.
    @MainActor
    static func save(_ room: CapturedRoom, keyframes: KeyframeRecorder) throws -> ScanFolder {
        let fm = FileManager.default
        let name = newFolderName()
        let building = root.appendingPathComponent(".building", isDirectory: true)
        let done = root.appendingPathComponent(name, isDirectory: true)
        try? fm.removeItem(at: building)                    // left over from a save that was cut off
        try fm.createDirectory(at: building, withIntermediateDirectories: true)
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(room).write(to: building.appendingPathComponent("room.json"))
            if keyframes.keyframeCount > 0 { try keyframes.write(to: building) }
            try fm.moveItem(at: building, to: done)
        } catch {
            try? fm.removeItem(at: building)
            throw error
        }
        return ScanFolder(name: name, url: done)
    }

    /// Copies a folder picked in the Files picker into Documents/Scans.
    /// If a scan with the same name is already there it is reused (scan names contain a timestamp).
    static func importFolder(from picked: URL) throws -> ScanFolder {
        // Folders chosen in the picker live outside the app, so we must ask for temporary access
        let scoped = picked.startAccessingSecurityScopedResource()
        defer { if scoped { picked.stopAccessingSecurityScopedResource() } }

        guard FileManager.default.fileExists(atPath: picked.appendingPathComponent("room.json").path) else {
            throw ScanLibraryError.noRoomJSON(picked.lastPathComponent)
        }

        let destination = root.appendingPathComponent(picked.lastPathComponent, isDirectory: true)
        if !FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.copyItem(at: picked, to: destination)
        }
        return ScanFolder(name: destination.lastPathComponent, url: destination)
    }

    /// Reads room.json back into a CapturedRoom. This is the round-trip test of the saved file.
    static func loadRoom(from scan: ScanFolder) throws -> CapturedRoom {
        let data = try Data(contentsOf: scan.url.appendingPathComponent("room.json"))
        return try JSONDecoder().decode(CapturedRoom.self, from: data)
    }
}
