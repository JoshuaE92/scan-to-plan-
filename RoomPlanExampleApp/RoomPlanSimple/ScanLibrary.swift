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
    let name: String
    let url: URL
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

    /// Every folder in Documents/Scans that contains a room.json, newest name first
    static func list() -> [ScanFolder] {
        let items = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return items
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("room.json").path) }
            .map { ScanFolder(name: $0.lastPathComponent, url: $0) }
            .sorted { $0.name > $1.name }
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
