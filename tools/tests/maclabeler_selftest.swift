// Mac test for MacLabeler.swift, talking to the real server code with a fake Qwen. Run: tools/tests/run_maclabeler_selftest.sh
import Foundation
import simd
var failed = 0
func check(_ name: String, _ ok: Bool) { print(ok ? "PASS" : "FAIL", name); if !ok { failed += 1 } }

let port = CommandLine.arguments[1]
check("address: with or without http and port", MacLink(address: " http://MacBook.local/ ", code: "123 456")?.address == "MacBook.local:8791" && MacLink(address: "192.168.1.5:9000", code: "123456")?.address == "192.168.1.5:9000")
check("not an address, or not a code", MacLink(address: "", code: "123456") == nil && MacLink(address: "my mac", code: "123456") == nil && MacLink(address: "a.local/x", code: "123456") == nil
      && MacLink(address: "a.local", code: "12345") == nil && MacLink(address: "a.local", code: "12345a") == nil && MacLink(address: "me@a.local", code: "123456") == nil)

let link = MacLink(address: "127.0.0.1:\(port)", code: "123456")!, wrong = MacLink(address: "127.0.0.1:\(port)", code: "000000")!, gone = MacLink(address: "127.0.0.1:1", code: "123456")!
func problem(_ work: () async throws -> Void) async -> MacError? { do { try await work(); return nil } catch { return error as? MacError } }
let p1 = await problem { try await link.check() }, p2 = await problem { try await wrong.check() }, p3 = await problem { try await gone.check() }
check("connection check: fine, wrong code, nobody there", p1 == nil && p2 == .wrongCode && p3 == .notReached)

func object(_ id: String, _ photo: String?) -> ObjectToLabel { ObjectToLabel(id: id, category: "storage", pinPosition: .zero) { photo.map { Data([0xff, 0xd8]) + Data($0.utf8) } } }
func label(_ list: [ObjectToLabel], _ link: MacLink) async -> ([Tag], Error?) {
    var tags: [Tag] = []; let e = await AutoLabel.run(objects: list, labeler: MacLabeler(link: link)) { tags += $0 }; return (tags, e)
}
let (tags, error) = await label([object("A", "chair"), object("B", "tank"), object("C", nil), object("D", "boom"), object("E", "mystery"), object("F", "nothing")], link)
func named(_ id: String) -> Tag? { tags.first { $0.anchorObjectId == id } }
check("an ordinary thing gets its name, for a person to confirm", named("A")?.label == "Chair" && named("A")?.flaggedAs == nil && named("A")?.isPending == true && named("A")?.author == "Qwen on your Mac")
check("a hazard keeps its flag and a careful reason", named("B")?.label == "Tank" && named("B")?.flaggedAs == "gas cylinder" && named("B")?.note == "Possible gas cylinder. Check it in person.")
check("no photo: unknown, without asking the Mac", named("C")?.label == "Unknown object")
check("a photo the AI fails on is skipped, the rest go on", named("D") == nil && error == nil && tags.count == 5)
check("no name but maybe a hazard: says which", named("E")?.label == "Possible drum" && named("E")?.flaggedAs == "drum")
check("no name, no hazard: unknown", named("F")?.label == "Unknown object" && named("F")?.flaggedAs == nil)
let told = await label([object("G", "what")], link).0
check("the scan's own word goes along", told.first?.label == "Guess was storage")
let (none, stopped) = await label([object("A", "chair"), object("B", "tank")], wrong)
check("wrong code stops the run and says so", none.isEmpty && stopped as? MacError == .wrongCode)

check("what a person has to look at: the possible hazards and what nobody could make out", tags.filter(\.needsLook).compactMap(\.anchorObjectId).sorted() == ["B", "C", "E", "F"])
let blur = await label([object("H", "blur")], link).0.first!
check("a name that's only the scanner's guess needs a look", blur.label == "Storage" && blur.isUnsure && blur.isOpenQuestion && blur.needsLook)
check("answered or renamed: no longer open", !AutoLabel.confirm(blur).needsLook && !AutoLabel.confirm(blur, newLabel: "Crate").isUnsure)
let b = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); try TagStore.save([blur], to: b)
check("unsure survives a restart", TagStore.load(from: b) == [blur]); try? FileManager.default.removeItem(at: b)

let choice = try await link.choose(for: "any ladders?"), refused = await problem { _ = try await wrong.choose(for: "x") }
check("a question goes to the Mac, and comes back as one of the app's answers", choice == MacChoice(tool: "findThing", thing: "ladder") && refused == .wrongCode)

// What the flag does in the room
func thing(_ id: String) -> ScannedObject { ScannedObject(id: id, category: "storage", lowConfidence: false, transform: matrix_identity_float4x4, size: [1, 1, 1]) }
let tank = named("B")!, things = [thing("A"), thing("B")]
check("a flagged thing is marked red even with an ordinary name", Hazards.marked([named("A")!, tank], objects: things).map(\.blocksRoute) == [false, true])
var f = FactInputs(); f.objects = things; f.tags = [named("A")!, tank]
check("and it's on the hazard list, not confirmed", Hazards.find(f).map(\.title) == ["Tank"] && Hazards.find(f)[0].confirmed == false)
let kept = AutoLabel.confirm(tank), renamed = AutoLabel.confirm(tank, newLabel: "Water tank")
check("keep: still flagged. Renamed: the person decides", kept.flaggedAs == "gas cylinder" && renamed.flaggedAs == nil && Hazards.marked([renamed], objects: things)[0].blocksRoute == false)
let u = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); try TagStore.save([kept], to: u)
check("the flag survives a restart", TagStore.load(from: u) == [kept]); try? FileManager.default.removeItem(at: u)

// Test labels make room for real ones
func test(_ id: String) -> Tag { var t = TagStore.newTag(at: .zero, anchorObjectId: id); t.label = "Cabinet"; t.source = "ai"; t.status = "pending"; t.author = StandInLabeler.author; return t }
let mine = TagStore.newTag(at: .zero, anchorObjectId: "B")
check("a real name replaces an unanswered test label", AutoLabel.adding([named("A")!], to: [test("A"), test("Z")]).map(\.author) == [StandInLabeler.author, "Qwen on your Mac"])
check("a tag you placed or kept stays", AutoLabel.adding([tank], to: [mine]) == [mine] && AutoLabel.adding([named("A")!], to: [AutoLabel.confirm(test("A"))]).count == 1)
print(failed == 0 ? "ALL PASS" : "\(failed) FAILED"); exit(failed == 0 ? 0 : 1)
