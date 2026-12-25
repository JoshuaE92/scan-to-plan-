/*
Scan-to-Plan addition.

Smart labels: goes through the scanned objects and SUGGESTS a label for each. A person confirms every one.

`ObjectLabeler` is the swappable part. Today it's StandInLabeler (made-up answers, no AI), so everything around the
AI can be built and tested first. The Groq version will conform to the same protocol and the screens stay the same.

How it runs: objects without a tag are sent in groups. Each group's labels are saved as soon as they arrive, so if
it stops halfway (no internet, daily limit) the finished ones stay and the rest are tried next time.

Suggestions are saved as normal tags (tags.json) with source "ai" and status "pending". Then a person makes them:
  "kept"      the suggestion was right
  "edited"    the person typed a different name
  "rejected"  wrong: hidden, but remembered so it isn't suggested again next time

Pure Foundation + simd so the Mac self-test can run it.
*/

import Foundation
import simd

/// What a labeler gets to know about one scanned object
struct ObjectToLabel {
    let id: String                      // RoomPlan identifier
    let category: String                // what the scan calls it: "sofa", "storage", ...
    let pinPosition: SIMD3<Float>       // middle of its top surface, scan meters
    var photo: () -> Data? = { nil }    // JPEG of the scan photo cropped to this object, upright. Made only when asked for
}

struct LabelSuggestion: Equatable {
    let label: String
    let reason: String                  // shown to the person who confirms it
}

protocol ObjectLabeler {
    var name: String { get }            // saved as the tag's author
    var groupSize: Int { get }          // how many objects go in one request
    /// Suggestions by object id. If it can't tell what something is, it should say so with a label like
    /// "Unknown object", not leave it out: an object with no answer is asked about again next time.
    /// Throws if it couldn't answer at all (no internet, daily limit).
    func suggest(for objects: [ObjectToLabel]) async throws -> [String: LabelSuggestion]
}

/// Pretends to be the AI: answers for every object, a group at a time, with a short wait like a real request.
struct StandInLabeler: ObjectLabeler {
    let name = "stand-in labeler"
    let groupSize = 6
    var secondsPerGroup = 1.5
    static let unknown = "Unknown object"
    var names = ["storage": "Cabinet", "television": "TV screen", "refrigerator": "Fridge", "washerDryer": "Washer or dryer"]

    func suggest(for objects: [ObjectToLabel]) async throws -> [String: LabelSuggestion] {
        try await Task.sleep(nanoseconds: UInt64(secondsPerGroup * 1_000_000_000))
        var answers: [String: LabelSuggestion] = [:]
        for object in objects {
            if object.photo() == nil {
                answers[object.id] = LabelSuggestion(label: Self.unknown, reason: "TEST LABEL, no AI used: no clear photo of this object. Check it in person.")
            } else {
                let label = names[object.category] ?? object.category.prefix(1).uppercased() + object.category.dropFirst()
                answers[object.id] = LabelSuggestion(label: label, reason: "TEST LABEL, no AI used: the scan calls this \"\(object.category)\".")
            }
        }
        return answers
    }
}

enum AutoLabel {
    /// Objects that still need a suggestion. Kept, rejected and hand-placed tags all count as done.
    static func unlabeled(_ objects: [ObjectToLabel], existing: [Tag]) -> [ObjectToLabel] {
        let done = Set(existing.compactMap(\.anchorObjectId))
        return objects.filter { !done.contains($0.id) }
    }

    /// Labels `objects` group by group. `onGroup` gets each group's new pending tags right away, to save and show.
    /// Stops at the first group that fails, so a daily limit isn't hit over and over. Returns that error, or nil.
    static func run(objects: [ObjectToLabel], labeler: ObjectLabeler, onGroup: @MainActor ([Tag]) -> Void) async -> Error? {
        let size = max(1, labeler.groupSize)
        for start in stride(from: 0, to: objects.count, by: size) {
            let group = Array(objects[start..<min(start + size, objects.count)])
            do {
                let answers = try await labeler.suggest(for: group)
                try Task.checkCancellation()
                await onGroup(group.compactMap { object in
                    answers[object.id].map { pendingTag(for: object, suggestion: $0, author: labeler.name) }
                })
            } catch { return error }
        }
        return nil
    }

    private static func pendingTag(for object: ObjectToLabel, suggestion: LabelSuggestion, author: String) -> Tag {
        var tag = TagStore.newTag(at: object.pinPosition, anchorObjectId: object.id)
        tag.label = suggestion.label
        tag.source = "ai"
        tag.status = "pending"
        tag.author = author
        tag.note = suggestion.reason
        return tag
    }

    /// The person's answer. `newLabel` = they typed a different name.
    static func confirm(_ tag: Tag, newLabel: String? = nil, now: Date = Date()) -> Tag {
        var t = tag
        let typed = newLabel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !typed.isEmpty, typed != tag.label { t.label = typed; t.status = "edited" } else { t.status = "kept" }
        t.updatedAt = ISO8601DateFormatter().string(from: now)
        return t
    }

    static func reject(_ tag: Tag, now: Date = Date()) -> Tag {
        var t = tag
        t.status = "rejected"
        t.blocksRoute = false           // a rejected label must not keep bending the route
        t.avoidSetBy = nil
        t.avoidCenter = nil
        t.updatedAt = ISO8601DateFormatter().string(from: now)
        return t
    }
}

extension Tag {
    var isPending: Bool { status == "pending" }
    var isRejected: Bool { status == "rejected" }
}
