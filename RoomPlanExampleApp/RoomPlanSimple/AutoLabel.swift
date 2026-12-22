/*
Scan-to-Plan addition.

Auto-labeling: goes through the scanned objects and SUGGESTS labels. A person confirms every one.

`ObjectLabeler` is the swappable part. Today it's TestLabeler (a fixed rule, no AI), so the screens can be tested
before the AI is ready. Later a Groq version conforms to the same protocol and nothing else has to change much.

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
}

struct LabelSuggestion: Equatable {
    let label: String
    let reason: String                  // shown to the person who confirms it
}

protocol ObjectLabeler {
    var name: String { get }            // saved as the tag's author
    /// nil = nothing worth labeling. Throws if it couldn't answer (no internet, daily limit): tried again next time.
    func suggest(for object: ObjectToLabel) async throws -> LabelSuggestion?
}

/// Stand-in for the AI: always labels the same common things.
struct TestLabeler: ObjectLabeler {
    let name = "test labeler"
    var labels = ["sofa": "Sofa", "storage": "Storage unit"]

    func suggest(for object: ObjectToLabel) async throws -> LabelSuggestion? {
        guard let label = labels[object.category] else { return nil }
        return LabelSuggestion(label: label, reason: "TEST LABEL, no AI used: the scan calls this \"\(object.category)\".")
    }
}

enum AutoLabel {
    /// New pending tags for objects that don't have a tag yet (kept, rejected or placed by hand all count as having one).
    /// `failed` = how many objects the labeler couldn't answer for.
    static func run(objects: [ObjectToLabel], existing: [Tag], labeler: ObjectLabeler) async -> (tags: [Tag], failed: Int) {
        let alreadyTagged = Set(existing.compactMap(\.anchorObjectId))
        var tags: [Tag] = [], failed = 0
        for object in objects where !alreadyTagged.contains(object.id) {
            do {
                guard let suggestion = try await labeler.suggest(for: object) else { continue }
                var tag = TagStore.newTag(at: object.pinPosition, anchorObjectId: object.id)
                tag.label = suggestion.label
                tag.note = suggestion.reason
                tag.source = "ai"
                tag.status = "pending"
                tag.author = labeler.name
                tags.append(tag)
            } catch { failed += 1 }
        }
        return (tags, failed)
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
        t.updatedAt = ISO8601DateFormatter().string(from: now)
        return t
    }
}

extension Tag {
    var isPending: Bool { status == "pending" }
    var isRejected: Bool { status == "rejected" }
}
