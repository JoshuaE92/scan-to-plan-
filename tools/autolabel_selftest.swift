// Mac test for AutoLabel. Run: tools/run_autolabel_selftest.sh
import Foundation
import simd

var failed = 0
func check(_ name: String, _ ok: Bool) { print(ok ? "PASS" : "FAIL", name); if !ok { failed += 1 } }

struct BrokenLabeler: ObjectLabeler {
    let name = "broken"
    func suggest(for object: ObjectToLabel) async throws -> LabelSuggestion? { throw CocoaError(.fileNoSuchFile) }
}
let objects = [("A", "sofa"), ("B", "storage"), ("C", "chair"), ("D", "storage")].map {
    ObjectToLabel(id: $0.0, category: $0.1, pinPosition: [1, 2, 3])
}
let first = await AutoLabel.run(objects: objects, existing: [], labeler: TestLabeler())
check("labels sofas and storage, leaves the chair alone", first.tags.map(\.label) == ["Sofa", "Storage unit", "Storage unit"] && first.failed == 0)
check("suggestions start as pending, from ai, on their object", first.tags.allSatisfy { $0.isPending && $0.source == "ai" && $0.author == "test labeler" } && first.tags[0].anchorObjectId == "A" && first.tags[0].position == [1, 2, 3])

let kept = AutoLabel.confirm(first.tags[0]), edited = AutoLabel.confirm(first.tags[1], newLabel: " Steel drum "), rejected = AutoLabel.reject(first.tags[2])
check("keep", kept.status == "kept" && kept.label == "Sofa")
check("change name", edited.status == "edited" && edited.label == "Steel drum")
check("saving the same name, or an empty one, just keeps it", AutoLabel.confirm(first.tags[0], newLabel: "Sofa").status == "kept" && AutoLabel.confirm(first.tags[0], newLabel: "  ").label == "Sofa")
check("reject", rejected.isRejected && rejected.id == first.tags[2].id)

let file = FileManager.default.temporaryDirectory.appendingPathComponent("autolabel_\(UUID().uuidString).json")
try TagStore.save([kept, edited, rejected], to: file)
let reopened = TagStore.load(from: file)
check("answers survive a restart", reopened == [kept, edited, rejected])
let second = await AutoLabel.run(objects: objects, existing: reopened, labeler: TestLabeler())
check("reopening the scan suggests nothing twice, even rejected ones", second.tags.isEmpty)
let hand = TagStore.newTag(at: [0, 0, 0], anchorObjectId: "A")
let third = await AutoLabel.run(objects: objects, existing: [hand], labeler: TestLabeler())
check("an object you tagged by hand is left alone", !third.tags.contains { $0.anchorObjectId == "A" } && third.tags.count == 2)
let broken = await AutoLabel.run(objects: objects, existing: [], labeler: BrokenLabeler())
check("a labeler that fails adds no tags and is counted", broken.tags.isEmpty && broken.failed == 4)
try? FileManager.default.removeItem(at: file)

print(failed == 0 ? "ALL PASS" : "\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
