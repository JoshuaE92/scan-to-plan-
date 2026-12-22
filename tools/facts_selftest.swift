// Mac test for RoomFacts. Run: tools/run_facts_selftest.sh [scan_folder]   (with a folder it prints that scan's fact sheet)
import Foundation
import simd

if CommandLine.arguments.count > 1 {
    let sheet = RoomFacts.build(try FactInputs.load(from: URL(fileURLWithPath: CommandLine.arguments[1])))
    print("AT A GLANCE"); sheet.facts.forEach { print("-", $0.question, "\n   ", $0.answer) }
    print("RUNDOWN (as spoken)"); Rundown.steps(try FactInputs.load(from: URL(fileURLWithPath: CommandLine.arguments[1]))).forEach { print("-", $0.spoken) }
    print("CHECK BEFORE ENTRY"); sheet.checks.forEach { print("-", $0.text, "\n   ", $0.why) }
    exit(0)
}
var failed = 0
func check(_ name: String, _ ok: Bool) { print(ok ? "PASS" : "FAIL", name); if !ok { failed += 1 } }

func box(_ id: String, _ x: Float, _ z: Float) -> ScannedObject {
    var m = matrix_identity_float4x4; m.columns.3 = SIMD4(x, 0.5, z, 1)
    return ScannedObject(id: id, category: "storage", lowConfidence: id == "far", transform: m, size: [1, 1, 1])
}
func tag(_ object: String, _ label: String, _ status: String) -> Tag {
    var t = TagStore.newTag(at: .zero, anchorObjectId: object); t.label = label; t.status = status; t.source = "ai"; return t
}
/// 10 x 10 m room, highest cell at (2.05, 2.05), readings only on the x < 5 half
func room(peak: Float = 8) -> FactInputs {
    var f = FactInputs()
    f.floorOutlines = [[[0, 0], [10, 0], [10, 10], [0, 10]]]
    f.objects = [box("near", 3, 2), box("wall", 2, 3.2), box("route", 6, 8), box("far", 9, 1)]
    f.layout.walls = [Segment2D(a: [0, 2.5], b: [10, 2.5])]
    f.layout.passages = [Segment2D(a: [5, 2.5], b: [5.8, 2.5]), Segment2D(a: [0, 5], b: [0, 6.2])]
    var v = [Float](repeating: 1, count: 10_000); v[20 * 100 + 20] = peak
    f.heat = HeatMapGrid(originX: 0, originZ: 0, resolution: 0.1, width: 100, height: 100, unit: "uSv/h", values: v,
                         uncertainty: (0..<10_000).map { $0 % 100 < 50 ? 0.5 : 3 }, inside: [Bool](repeating: true, count: 10_000))
    return f
}
func route(dose: Double, avoided: [String] = []) throws -> RouteFile {
    let json: [String: Any] = ["points": [[1, 0, 9], [4, 0, 9], [6, 0, 9], [7, 0, 9]], "total_dose_uSv": dose, "walk_time_min": 2.0, "dose_limit_uSv": 100.0, "stay_limit_min": 30.0,
                               "entry": [1, 9], "objective": [7, 9], "avoided_tags": avoided, "anchors": [[1, 9]], "objective_anchor": 0, "edited": false, "simulated": true]
    return try JSONDecoder().decode(RouteFile.self, from: JSONSerialization.data(withJSONObject: json))
}
func answer(_ s: FactSheet, _ id: String) -> String { s.facts.first { $0.id == id }!.answer }
func has(_ s: FactSheet, _ text: String) -> Bool { s.checks.contains { $0.text.contains(text) } }

var f = room(); f.route = try route(dose: 12)
let s = RoomFacts.build(f)
check("five questions, each with a reason and a source", s.facts.count == 5 && s.facts.allSatisfy { !$0.why.isEmpty && !$0.source.isEmpty })
check("highest estimate, labeled SIMULATED", answer(s, "radiation").hasPrefix("SIMULATED: highest estimate 8.0 µSv/h"))
check("distance to the object's edge, 0.45 m", abs(f.objects[0].distance(to: [2.05, 2.05]) - 0.45) < 0.001)
check("an object behind a wall isn't called near", !s.checks.contains { $0.objectId == "wall" })
check("most urgent first: near the estimate, then the route", s.checks.compactMap(\.objectId) == ["near", "route"])
check("the rest are one line", has(s, "2 other objects not confirmed"))
check("doorways: count and narrowest", answer(s, "access") == "About 100 m² of floor, 2 doorways and openings, narrowest 0.8 m.")
check("dose against the budget", answer(s, "plan").contains("12 of 100 µSv"))
check("half the floor and route far from readings", answer(s, "unknowns").contains("50% of the floor is over 2.0 m") && has(s, "50% of the route"))
check("no photos is said out loud", has(s, "no photos"))
f.tags = [tag("near", "Steel drum", "kept"), tag("route", "Cabinet", "pending"), tag("far", "Unknown object", "kept"), tag("wall", "Sofa", "rejected")]
let t = RoomFacts.build(f)
check("only a person's real name counts as confirmed", answer(t, "objects").hasPrefix("1 of 4"))
check("confirming takes it off the list", !t.checks.contains { $0.objectId == "near" })
check("a pending name is marked", has(t, "Cabinet (not confirmed)"))
check("a rejected name isn't used", !String(describing: t).contains("Sofa"))
var blocked = f; blocked.tags[0].blocksRoute = true
check("route older than the avoid areas is flagged", has(RoomFacts.build(blocked), "changed after the route") && !has(t, "changed after the route"))
var hot = room(peak: 60); hot.route = try route(dose: 150)
let h = RoomFacts.build(hot)
check("over 50 µSv/h and over budget are flagged", has(h, "above 50") && has(h, "over the dose budget") && !has(s, "above 50"))
let empty = RoomFacts.build(FactInputs())
check("an empty scan gives unknowns, not zeros", answer(empty, "radiation").hasPrefix("Unknown") && answer(empty, "plan").hasPrefix("Unknown") && has(empty, "No radiation readings") && has(empty, "no doorway"))
check("never says safe", ![s, t, h, empty].contains { String(describing: $0).range(of: #"\bsafe\b"#, options: .regularExpression) != nil })
let back = try JSONDecoder().decode(FactSheet.self, from: JSONEncoder().encode(s))
check("saves and loads (for the AI later)", back == s)
// The rundown. `f` has: near = kept "Steel drum", route = pending "Cabinet", far + wall not confirmed
var fresh = room(); fresh.route = try route(dose: 12)
let r1 = Rundown.steps(fresh)
check("rundown: radiation, two objects, route, unknowns", r1.count == 5 && r1.map(\.asksAbout) == [nil, "near", "route", nil, nil] && r1[3].target == .route)
check("rundown points at the highest cell", { if case .spot(let p) = r1[0].target { return simd_distance(p, [2.05, 2.05]) < 0.01 }; return false }())
check("the last step lights up only what wasn't asked about", r1[4].target == .objects(["wall", "far"]) && r1[4].text.hasPrefix("2 other objects aren't confirmed"))
let r2 = Rundown.steps(f)
check("a confirmed object isn't asked about; a suggestion is named", r2.compactMap(\.asksAbout) == ["route"] && r2[1].text.contains("Cabinet"))
var done = f; done.tags = fresh.objects.map { tag($0.id, "Steel drum", "kept") }
let r3 = Rundown.steps(done)
check("all confirmed: names the closest, doesn't call it the source", r3.count == 4 && r3[1].text.contains("Steel drum, 0.5") && r3[1].text.contains("doesn't make it the source") && r3[3].target == .none)
let r4 = Rundown.steps(FactInputs())
check("empty scan: says unknown", r4.count == 3 && r4[0].text.contains("unknown") && r4[1].text.contains("No route"))
check("written for a voice", r1[0].spoken.contains("8.0 microsieverts per hour, simulated") && r1[1].spoken.contains("0.5 meters") && !r1.contains { $0.spoken.contains("µ") })
check("rundown never says safe", ![r1, r2, r3, r4].joined().contains { $0.text.range(of: #"\bsafe\b"#, options: .regularExpression) != nil })
print(failed == 0 ? "ALL PASS" : "\(failed) FAILED"); exit(failed == 0 ? 0 : 1)
