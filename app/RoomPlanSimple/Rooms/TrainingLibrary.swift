/*
Scan-to-Plan addition: trainings (PRD S7).

A training is made from ONE finished version of a room with a kept job (job.json). It's a small file of its own that points at that version:

    Documents/Trainings/<id>.json      {"scan":"scan_2026...","version":1,"title":"...","by":"...","made":"ISO-8601"}

A finished version never changes, so neither does the training: editing the room afterwards makes version 2, and this one still plays version 1.
Deleting a training deletes only this file, never the room.
Pure Foundation, so the Mac self-test runs it (tools/tests/run_versions_selftest.sh).
*/

import Foundation

struct Training: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var scan: String                        // the room's folder name
    var version: Int
    var title: String
    var by: String?                         // who made the plan, if they said so
    var made: String                        // ISO-8601
}

struct TrainingLibrary {
    static let jobFile = "job.json"
    let root: URL                           // Documents/Trainings
    let scans: URL                          // Documents/Scans

    static var app: TrainingLibrary {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return TrainingLibrary(root: docs.appendingPathComponent("Trainings", isDirectory: true), scans: docs.appendingPathComponent("Scans", isDirectory: true))
    }

    /// The finished version it was made from. nil = the room is gone
    func source(of t: Training) -> PlanVersions.Saved? {
        PlanVersions.all(in: scans.appendingPathComponent(t.scan, isDirectory: true)).first { $0.plan.version == t.version && Self.canTrain($0.url) }
    }

    /// Only a finished version with a kept job
    static func canTrain(_ version: URL) -> Bool {
        PlanVersions.isClosed(version) && FileManager.default.fileExists(atPath: version.appendingPathComponent(jobFile).path)
    }

    /// Newest first. One whose room is gone isn't shown
    func list() -> [Training] {
        let files = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(Training.self, from: Data(contentsOf: $0)) }
            .filter { source(of: $0) != nil }
            .sorted { ($0.made, $0.id) > ($1.made, $1.id) }
    }

    func existing(scan: String, version: Int) -> Training? { list().first { $0.scan == scan && $0.version == version } }

    func save(_ t: Training) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(t).write(to: root.appendingPathComponent(t.id + ".json"), options: .atomic)
    }

    func delete(_ t: Training) throws { try FileManager.default.removeItem(at: root.appendingPathComponent(t.id + ".json")) }
}
