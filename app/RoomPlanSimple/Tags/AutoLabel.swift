/*
Scan-to-Plan addition.

Smart labels: goes through the scanned objects and SUGGESTS a label for each. A person confirms every one.

`ObjectLabeler` is the swappable part. MacLabeler asks Qwen on your Mac, once Settings knows where it is.
Until then it's StandInLabeler (made-up answers, no AI). The screens are the same for both.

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
    var flaggedAs: String? = nil        // "gas cylinder": the AI thinks the photo may show this hazard, whatever it called it
    var isUnsure = false                // the AI couldn't see what it is, even if there's a name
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
    static let author = "stand-in labeler"
    let name = StandInLabeler.author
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

/// The objects still waiting for a name. Someone asks about one: it goes next, and by itself, because one photo is quicker than a group
@MainActor final class LabelLine {
    private var waiting: [ObjectToLabel]
    private var asked: [String] = []

    init(_ objects: [ObjectToLabel]) { waiting = objects }

    func moveToFront(_ id: String) {
        if waiting.contains(where: { $0.id == id }), !asked.contains(id) { asked.append(id) }       // not there = already being looked at, or done
    }

    func next(_ size: Int) -> [ObjectToLabel] {
        if let id = asked.first, let i = waiting.firstIndex(where: { $0.id == id }) {
            asked.removeFirst()
            return [waiting.remove(at: i)]
        }
        let group = Array(waiting.prefix(max(1, size)))
        waiting.removeFirst(group.count)
        let ids = Set(group.map(\.id))
        asked.removeAll { ids.contains($0) }
        return group
    }
}

enum AutoLabel {
    /// Objects that still need a suggestion. Kept, rejected and hand-placed tags all count as done.
    static func unlabeled(_ objects: [ObjectToLabel], existing: [Tag]) -> [ObjectToLabel] {
        let done = Set(existing.compactMap(\.anchorObjectId))
        return objects.filter { !done.contains($0.id) }
    }

    /// A made-up label nobody answered. The real AI goes over these again.
    static func isTestLabel(_ tag: Tag) -> Bool { tag.isPending && tag.author == StandInLabeler.author }

    /// Adds new suggestions. Anything that got a real tag while the labeler was working stays; a test label makes room.
    static func adding(_ new: [Tag], to tags: [Tag]) -> [Tag] {
        let tagged = Set(tags.filter { !isTestLabel($0) }.compactMap(\.anchorObjectId))
        let fresh = new.filter { !tagged.contains($0.anchorObjectId ?? "") }, ids = Set(fresh.compactMap(\.anchorObjectId))
        return tags.filter { !(isTestLabel($0) && ids.contains($0.anchorObjectId ?? "")) } + fresh
    }

    /// Labels `objects` group by group. `onGroup` gets each group's new pending tags right away, to save and show.
    /// Stops at the first group that fails, so a daily limit isn't hit over and over. Returns that error, or nil.
    static func run(objects: [ObjectToLabel], labeler: ObjectLabeler, onGroup: @MainActor ([Tag]) -> Void) async -> Error? {
        await run(line: LabelLine(objects), labeler: labeler, onGroup: onGroup)
    }

    static func run(line: LabelLine, labeler: ObjectLabeler, onGroup: @MainActor ([Tag]) -> Void) async -> Error? {
        while true {
            let group = await line.next(labeler.groupSize)
            if group.isEmpty { return nil }
            do {
                let answers = try await labeler.suggest(for: group)
                try Task.checkCancellation()
                await onGroup(group.compactMap { object in
                    answers[object.id].map { pendingTag(for: object, suggestion: $0, author: labeler.name) }
                })
            } catch { return error }
        }
    }

    private static func pendingTag(for object: ObjectToLabel, suggestion: LabelSuggestion, author: String) -> Tag {
        var tag = TagStore.newTag(at: object.pinPosition, anchorObjectId: object.id)
        tag.label = suggestion.label
        tag.flaggedAs = suggestion.flaggedAs         // after the label: a new label clears it
        tag.isUnsure = suggestion.isUnsure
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
    /// Nobody could say what this is yet
    var isOpenQuestion: Bool { isPending && !AutoLabel.isTestLabel(self) && !blocksRoute && flaggedAs == nil && (isUnsure || label == StandInLabeler.unknown) }
    /// A suggestion a person should look at: a possible hazard, or something the AI couldn't make out. The ordinary rest can stay as it is
    var needsLook: Bool { isPending && !AutoLabel.isTestLabel(self) && (blocksRoute || flaggedAs != nil || isOpenQuestion) }
}
