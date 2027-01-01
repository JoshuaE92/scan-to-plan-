/*
Scan-to-Plan addition: everything that happened while someone led the team, so it can be played back and talked about.

    Frame    where everyone was, five times a second       ->  the replay, and "Try again from here"
    Line     what was said, and when
    Moment   something worth talking about: marked by the trainer, or noticed by the app (always kept apart)

The app only writes down what happened. Whether it was a good call is up to the people. Saved on the phone, per room.
*/

import Foundation
import simd

struct LeadSession: Codable {
    struct Person: Codable { var at, facing: SIMD2<Float>, walked: Float, dose: Double, reaching: SIMD3<Float>?, isCarrying, isPushing, isOut, isGone: Bool }
    struct Frame: Codable { var t: Double, people: [Person], source: SIMD3<Float>, isShut: Bool, container: SIMD2<Float> }
    struct Line: Codable { var t: Double, who, text: String }
    struct Reading: Codable { var t: Double, at: SIMD2<Float>, rate: Double }
    struct Moment: Codable {
        enum Kind: String, Codable { case good, talk, app }
        var t: Double, kind: Kind, what: String, thinking = "", note = ""
        var by: String { kind == .good ? "Trainer: good call" : kind == .talk ? "Trainer: talk about this" : "The app noticed" }
    }

    var date = Date(), title = "", limit = 50.0, answer = "", goal = Mission.Goal.bringOut
    var frames: [Frame] = [], lines: [Line] = [], readings: [Reading] = [], moments: [Moment] = []
    var orders = 0, named = 0, unclear = 0, questions = 0, answered = 0       // counted, never graded
    var meterDied: Double?

    static let every = 0.2                                                      // seconds between frames
    var length: Double { frames.last?.t ?? 0 }

    static func clock(_ t: Double) -> String { String(format: "%d:%02d", Int(t) / 60, Int(t) % 60) }

    /// Everyone's place at a moment, between two frames
    func frame(at t: Double) -> Frame? {
        guard let k = frames.lastIndex(where: { $0.t <= t }) ?? frames.indices.first else { return nil }
        guard k + 1 < frames.count else { return frames[k] }
        var f = frames[k]
        let next = frames[k + 1], part = Float(min(max((t - f.t) / max(next.t - f.t, 0.01), 0), 1))
        for i in f.people.indices {
            f.people[i].at = simd_mix(f.people[i].at, next.people[i].at, SIMD2(repeating: part))
            f.people[i].walked += (next.people[i].walked - f.people[i].walked) * part
            if let a = f.people[i].reaching, let b = next.people[i].reaching { f.people[i].reaching = simd_mix(a, b, SIMD3(repeating: part)) }
        }
        f.source = simd_mix(f.source, next.source, SIMD3(repeating: part)); f.container = simd_mix(f.container, next.container, SIMD2(repeating: part))
        return f
    }

    /// The round as it was at `t`, to go on from there
    func cut(at t: Double) -> LeadSession {
        var s = self
        s.date = Date()
        s.frames.removeAll { $0.t > t }; s.lines.removeAll { $0.t > t }; s.readings.removeAll { $0.t > t }; s.moments.removeAll { $0.t > t }
        if let died = meterDied, died > t { s.meterDied = nil }
        return s
    }

    // MARK: Saving

    private static func folder(for scan: URL) -> URL {
        let name = scan.pathComponents.suffix(2).joined(separator: "_")
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("LeadRounds/\(name)")
    }

    private var file: String { "\(Int(date.timeIntervalSince1970)).json" }

    func save(for scan: URL) {
        let folder = Self.folder(for: scan)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(self).write(to: folder.appendingPathComponent(file), options: .atomic)
        } catch { print("⚠️ Round not saved: \(error.localizedDescription)") }
    }

    /// The newest first
    static func saved(for scan: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder(for: scan), includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    static func load(_ url: URL) -> LeadSession? { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(LeadSession.self, from: $0) } }
}

/// Short notes kept across rounds, saved as one tiny JSON file per room (no database).
/// Habits and recent round outcomes are kept separate so round summaries never push out leader rules.
/// Never stores where the current source is hidden.
struct TeamMemory: Codable, Equatable {
    static let maxHabits = 6
    static let maxRounds = 3
    static let maxNoteLength = 120

    var rounds = 0
    var habits: [String] = []
    var recentRounds: [String] = []

    static var defaultFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LeadMemory/memory.json")
    }

    /// One file per room: its saved versions and drafts (versions/v1, drafts/d1) share the room's
    static func file(for scan: URL) -> URL {
        let above = scan.deletingLastPathComponent()
        let room = ["versions", "drafts"].contains(above.lastPathComponent) ? above.deletingLastPathComponent() : scan
        let name = room.pathComponents.suffix(2).joined(separator: "_")
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LeadMemory/\(name).json")
    }

    static func load(from url: URL = defaultFile) -> TeamMemory {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(TeamMemory.self, from: $0) } ?? TeamMemory()
    }

    func save(to url: URL = defaultFile) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(self).write(to: url, options: .atomic)
        } catch { print("⚠️ Team memory not saved: \(error.localizedDescription)") }
    }

    /// Save one standing leader habit/rule, deduping case-insensitively and keeping the newest `maxHabits`.
    mutating func remember(_ raw: String) {
        let clean = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !clean.isEmpty, !["none", "empty", "null", "n/a"].contains(clean.lowercased()) else { return }
        let note = String(clean.prefix(Self.maxNoteLength))
        habits.removeAll { $0.lowercased() == note.lowercased() }
        habits.append(note)
        if habits.count > Self.maxHabits { habits.removeFirst(habits.count - Self.maxHabits) }
    }

    /// Save a compact 1-line summary when a round ends (no extra AI call); stored apart from habits.
    mutating func recordRound(goal: String, found: Bool, ended: Bool, overLimit: [String], highestDose: (name: String, dose: Double)?, limit: Double) {
        rounds += 1
        let outcome = found ? (overLimit.isEmpty ? "succeeded" : "found, over limit (\(overLimit.joined(separator: ", ")))") : (ended ? "ended early" : "missed")
        let doseText = highestDose.map { ", max dose \($0.name) \(DoseWords.whole($0.dose))/\(DoseWords.whole(limit)) µSv" } ?? ""
        let summary = String("Round \(rounds) (\(goal)): \(outcome)\(doseText)".prefix(Self.maxNoteLength))
        recentRounds.append(summary)
        if recentRounds.count > Self.maxRounds { recentRounds.removeFirst(recentRounds.count - Self.maxRounds) }
    }
}
