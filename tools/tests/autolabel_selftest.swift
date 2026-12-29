// Mac test for AutoLabel. Run: tools/tests/run_autolabel_selftest.sh
import Foundation
import simd

var failed = 0
func check(_ name: String, _ ok: Bool) { print(ok ? "PASS" : "FAIL", name); if !ok { failed += 1 } }

/// Answers one object per group, then breaks (like hitting a daily limit). Leaves out ids in `silent`.
final class ShakyLabeler: ObjectLabeler {
    let name = "shaky", groupSize = 2
    var groupsLeft: Int, calls = 0
    let silent: Set<String>
    init(groupsLeft: Int, silent: Set<String> = []) { self.groupsLeft = groupsLeft; self.silent = silent }
    func suggest(for objects: [ObjectToLabel]) async throws -> [String: LabelSuggestion] {
        calls += 1
        if groupsLeft == 0 { throw CocoaError(.fileNoSuchFile) }
        groupsLeft -= 1
        return Dictionary(uniqueKeysWithValues: objects.filter { !silent.contains($0.id) }.map { ($0.id, LabelSuggestion(label: "Thing", reason: "")) })
    }
}
let objects = [("A", "sofa"), ("B", "storage"), ("C", "chair"), ("D", "storage"), ("E", "table"), ("F", "bed"), ("G", "chair")].map {
    ObjectToLabel(id: $0.0, category: $0.1, pinPosition: [1, 2, 3], photo: { Data([1]) })
}
@MainActor func label(_ list: [ObjectToLabel], _ labeler: ObjectLabeler) async -> (groups: [[Tag]], error: Error?) {
    var groups: [[Tag]] = []
    let error = await AutoLabel.run(objects: list, labeler: labeler) { groups.append($0) }
    return (groups, error)
}
let standIn = StandInLabeler(secondsPerGroup: 0)
let first = await label(objects, standIn)
let tags = first.groups.flatMap { $0 }
check("every object gets a label, in groups of 6", first.groups.map(\.count) == [6, 1] && tags.compactMap(\.anchorObjectId) == ["A", "B", "C", "D", "E", "F", "G"] && first.error == nil)
check("suggestions start as pending, from ai, on their object", tags.allSatisfy { $0.isPending && $0.source == "ai" && $0.author == "stand-in labeler" } && tags[0].position == [1, 2, 3] && tags[0].label == "Sofa" && tags[1].label == "Cabinet")
let blind = await label([ObjectToLabel(id: "X", category: "sofa", pinPosition: .zero)], standIn)
check("no photo = says it doesn't know", blind.groups.first?.first?.label == StandInLabeler.unknown)

let kept = AutoLabel.confirm(tags[0]), edited = AutoLabel.confirm(tags[1], newLabel: " Steel drum "), rejected = AutoLabel.reject(tags[2])
check("keep", kept.status == "kept" && kept.label == "Sofa")
check("change name", edited.status == "edited" && edited.label == "Steel drum")
check("saving the same name, or an empty one, just keeps it", AutoLabel.confirm(tags[0], newLabel: "Sofa").status == "kept" && AutoLabel.confirm(tags[0], newLabel: "  ").label == "Sofa")
check("reject", rejected.isRejected && rejected.id == tags[2].id)

let file = FileManager.default.temporaryDirectory.appendingPathComponent("autolabel_\(UUID().uuidString).json")
try TagStore.save([kept, edited, rejected], to: file)
do {      // a damaged tags.json: what can be read stays, and the file is kept under another name
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("tags_\(UUID().uuidString)"), f = home.appendingPathComponent("tags.json")
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    let good = String(decoding: try JSONEncoder().encode(TagStore.newTag(at: [1, 2, 3], anchorObjectId: nil)), as: UTF8.self)
    let broken = "[" + good + ",{\"id\":5}]"
    try broken.write(to: f, atomically: true, encoding: .utf8)
    let left = TagStore.load(from: f), kept = try? String(contentsOf: TagStore.damagedCopy(of: f), encoding: .utf8)
    try TagStore.save(left, to: f)
    let whole = TagStore.load(from: f).count
    try "not json".write(to: f, atomically: true, encoding: .utf8)
    let none = TagStore.load(from: f).count
    print(left.count == 1 && kept == broken && whole == 1 && none == 0 ? "PASS" : "FAIL", "a damaged tags.json keeps the good tags, and the first damaged file")
    try? FileManager.default.removeItem(at: home)
}
let reopened = TagStore.load(from: file)
try? FileManager.default.removeItem(at: file)
check("answers survive a restart", reopened == [kept, edited, rejected])
check("reopening only asks about objects without a tag, not rejected ones", AutoLabel.unlabeled(objects, existing: reopened).map(\.id) == ["D", "E", "F", "G"])
check("an object you tagged by hand is left alone", !AutoLabel.unlabeled(objects, existing: [TagStore.newTag(at: .zero, anchorObjectId: "A")]).contains { $0.id == "A" })

// Someone asks "what's this?" while it's still naming the room
do {
    let line = LabelLine(objects)
    var groups: [[String]] = []
    let error = await AutoLabel.run(line: line, labeler: ShakyLabeler(groupsLeft: 99)) { new in
        groups.append(new.compactMap(\.anchorObjectId))
        if groups.count == 1 { line.moveToFront("F"); line.moveToFront("F"); line.moveToFront("A"); line.moveToFront("nope") }
    }
    check("the one you ask about goes next, by itself, and nothing is named twice or skipped", groups == [["A", "B"], ["F"], ["C", "D"], ["E", "G"]] && error == nil)
}

let limited = ShakyLabeler(groupsLeft: 2)
let half = await label(objects, limited)
let saved = half.groups.flatMap { $0 }
check("stopping halfway keeps the finished labels and reports why", saved.count == 4 && half.error != nil)
check("it stops asking after a failure", limited.calls == 3)
let rest = await label(AutoLabel.unlabeled(objects, existing: saved), ShakyLabeler(groupsLeft: 9))
check("next time it does only the rest", rest.groups.flatMap { $0 }.compactMap(\.anchorObjectId) == ["E", "F", "G"])
let gap = await label(objects, ShakyLabeler(groupsLeft: 9, silent: ["B"])).groups.flatMap { $0 }
check("an object the AI skipped is asked about again", AutoLabel.unlabeled(objects, existing: gap).map(\.id) == ["B"])

func pin(_ id: String, _ x: CGFloat, pending: Bool = false, depth: Float = 2) -> PinOnScreen {
    PinOnScreen(id: id, parts: [CGRect(x: x, y: 0, width: 60, height: 20), CGRect(x: x + 20, y: 30, width: 20, height: 40)], isPending: pending, depth: depth)
}
let myTag = pin("mine", 100), chair = pin("chair", 165, pending: true, depth: 1)       // the chair is closer to the camera
check("tap: the pin under your finger, not a closer one next to it", PinOnScreen.tapped(CGPoint(x: 155, y: 10), [chair, myTag]) == ["mine"])
check("tap: the chair when you do tap the chair", PinOnScreen.tapped(CGPoint(x: 200, y: 10), [chair, myTag]) == ["chair"])
check("tap: just next to a pin still counts, far away doesn't", PinOnScreen.tapped(CGPoint(x: 85, y: 10), [chair, myTag]) == ["mine"] && PinOnScreen.tapped(CGPoint(x: 60, y: 10), [chair, myTag]).isEmpty)
check("tap: two on top of each other = both, yours first", PinOnScreen.tapped(CGPoint(x: 130, y: 10), [pin("chair", 110, pending: true, depth: 1), myTag]) == ["mine", "chair"])

print(failed == 0 ? "ALL PASS" : "\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
