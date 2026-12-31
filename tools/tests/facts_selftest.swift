// Mac test for RoomFacts. Run: tools/tests/run_facts_selftest.sh [scan_folder]   (with a folder it prints that scan's fact sheet)
//   ... <scan_folder> pretend   calls each object a "Steel drum" in turn and checks the route goes around it. Changes no files.
import Foundation
import simd

if CommandLine.arguments.count > 2, CommandLine.arguments[2] == "pretend" {
    let folder = URL(fileURLWithPath: CommandLine.arguments[1])
    let f = try FactInputs.load(from: folder), first = try SurveyFiles.loadReadings(from: folder.appendingPathComponent("readings.csv"))[0].position
    let start = SIMD2(first.x, first.z), before = RouteGrid(heat: f.heat!, room: f.layout).planMission(entry: start)!
    print(String(format: "no hazards: %.1f m, %.4f µSv SIMULATED", before.lengthMeters, before.totalDose))
    var inTheWay = 0, noRoute = 0, bad = 0
    for o in f.objects {
        var t = TagStore.newTag(at: o.center, anchorObjectId: o.id); t.label = "Steel drum"
        let tags = Hazards.marked([t], objects: f.objects)
        if !tags[0].blocksRoute { bad += 1; print("NOT MARKED", o.category); continue }
        // the old route against the full red square (area + clearance)
        let hit = before.points.contains { let d = abs($0 - tags[0].avoidSpot); return max(d.x, d.y) < tags[0].blockedWidth / 2 }
        if hit { inTheWay += 1 }
        let grid = RouteGrid(heat: f.heat!, room: f.layout.avoiding(tags))
        guard let after = grid.planMission(entry: start) else { noRoute += 1; print("no way around", o.category); continue }
        let clear = after.points.allSatisfy { let d = abs($0 - tags[0].avoidSpot); return max(d.x, d.y) >= tags[0].blockedWidth / 2 }
        if !clear || (!hit && after.points.count != before.points.count) { bad += 1 }
        if hit { print(String(format: "%@ in the way -> %@: %.1f m, %.4f µSv, stops %.1f m from the highest estimate (was %.1f)", o.category, clear ? "goes around" : "STILL CROSSES",
                              after.lengthMeters, after.totalDose, simd_distance(after.objective, after.hottest), simd_distance(before.objective, before.hottest))) }
    }
    print("\(f.objects.count) pretend hazards: \(inTheWay) were in the way, \(noRoute) left no route, \(bad) wrong"); exit(bad == 0 ? 0 : 1)
}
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
check("doorways: count and narrowest", answer(s, "access") == "2 doorways and openings, narrowest 0.8 m. About 100 m² of floor.")
check("dose against the budget", answer(s, "plan").contains("12 of an example limit of 100 µSv (10 mrem)"))
check("half the floor and route far from readings", answer(s, "unknowns").contains("50% of the floor is over 2.0 m") && has(s, "50% of the route"))
check("no photos is said out loud", has(s, "no photos"))
f.tags = [tag("near", "Steel drum", "kept"), tag("route", "Cabinet", "pending"), tag("far", "Unknown object", "kept"), tag("wall", "Sofa", "rejected")]
let t = RoomFacts.build(f)
check("only a person's real name counts as confirmed", answer(t, "objects").hasPrefix("1 of 4"))
check("confirming an ordinary name takes it off the list", { var x = f; x.tags[0].label = "Cabinet"; return !RoomFacts.build(x).checks.contains { $0.objectId == "near" } }())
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
// Hazards: `f` has near = kept "Steel drum", route = pending "Cabinet", far + wall not confirmed
check("hazard words match whole words", Hazards.advice(for: "Steel drums") != nil && Hazards.advice(for: "Propane cylinder") != nil && Hazards.advice(for: "Gasket shelf") == nil && Hazards.advice(for: "Cabinet") == nil)
check("a named hazard is on the check list, once", t.checks.filter { $0.objectId == "near" }.map(\.text) == ["Steel drum"])
check("a confirmed ordinary name beats an old suggestion", { var x = f; x.tags = [tag("near", "Drum", "pending"), tag("near", "Laundry bin", "kept")]; return Hazards.find(x).isEmpty }())
check("a rejected hazard isn't used", { var x = f; x.tags = [tag("near", "Drum", "rejected")]; return Hazards.find(x).isEmpty }())
var spill = TagStore.newTag(at: [6, 0, 9.3], anchorObjectId: nil); spill.blocksRoute = true; spill.note = "Leak on the floor"

// Marking hazards red by itself
func marks(_ t: [Tag]) -> [Bool] { Hazards.marked(t, objects: f.objects).map(\.blocksRoute) }
let drum = Hazards.marked([tag("near", "Steel drum", "kept")], objects: f.objects)
check("a hazard is marked by itself, around the whole object", drum[0].blocksRoute && drum[0].avoidSetBy == "app" && drum[0].avoidSpot == [3, 2] && drum[0].avoidSize == 1)
check("marking twice changes nothing", Hazards.marked(drum, objects: f.objects) == drum)
check("a suggested hazard is marked too; ordinary and rejected ones aren't", marks([tag("near", "Drum", "pending"), tag("route", "Cabinet", "kept"), tag("far", "Drum", "rejected")]) == [true, false, false])
check("renamed to something ordinary: unmarked", { var x = drum; x[0].label = "Laundry bin"; return marks(x) == [false] }())
check("a person's off stays off, their on stays on", { var off = drum; off[0].blocksRoute = false; off[0].avoidSetBy = "person"
    var on = [tag("route", "Cabinet", "kept")]; on[0].blocksRoute = true; return marks(off) == [false] && marks(on) == [true] }())
check("one mark per object", marks([tag("near", "Drum", "pending"), tag("near", "Steel drum", "kept")]) == [false, true])
check("a turned object is covered corner to corner", { var o = box("t", 5, 5); o = ScannedObject(id: "t", category: "", lowConfidence: false,
    transform: o.transform * simd_float4x4(simd_quatf(angle: .pi / 4, axis: [0, 1, 0])), size: [2, 1, 1]); return abs(Hazards.marked([tag("t", "Drum", "kept")], objects: [o])[0].avoidSize - 3 / Float(2).squareRoot()) < 0.01 }())
check("marks save and load", { let u = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); try? TagStore.save(drum, to: u); defer { try? FileManager.default.removeItem(at: u) }; return TagStore.load(from: u) == drum }())
let floorDrum = Hazards.marked([{ var t = TagStore.newTag(at: [5, 0, 7], anchorObjectId: nil); t.label = "Leaking drum"; return t }()], objects: [])
let openGrid = RouteGrid(heat: f.heat!, room: RoomLayout()), drumGrid = RouteGrid(heat: f.heat!, room: RoomLayout().avoiding(floorDrum))
let line: [SIMD2<Float>] = [[1.05, 7.05], [5.05, 7.05], [9.05, 7.05]]                      // drawn straight through where the drum is
let old = openGrid.planThrough(anchors: line, objectiveAnchor: 1, followStraight: true)!, stuck = drumGrid.planThrough(anchors: line, objectiveAnchor: 1, followStraight: true)!
let moved = drumGrid.planThrough(anchors: Hazards.moveOut(line, of: floorDrum, grid: drumGrid), objectiveAnchor: 1, followStraight: true)!
check("a drawn route through a new hazard is moved around it", Hazards.crossed(by: old.points, floorDrum).count == 1 && Hazards.crossed(by: stuck.points, floorDrum).count == 1 && Hazards.crossed(by: moved.points, floorDrum).isEmpty)

// What the team agrees to when it finishes a plan
let deal = RoomFacts.agreement(f, equipment: 1)
check("agreement: path, SIMULATED dose, counts", deal.hasPrefix("Path: 6.0 m in and out, walking 2 min\nSIMULATED dose: 12 µSv per person, example limit 100 µSv (10 mrem)\nSIMULATED radiation: highest estimate 8.0 µSv/h (low)\n1 named hazard, 3 tags, 1 piece of equipment"))
func deal(_ tags: [Tag]) -> String { var d = fresh0(); d.tags = tags; return RoomFacts.agreement(d, equipment: 0) }
check("agreement: an ordinary name nobody confirmed is no warning", !deal([tag("near", "Chair", "pending")]).contains("⚠︎"))
check("agreement: warns about an unchecked possible hazard", deal(Hazards.marked([tag("near", "Drum", "pending")], objects: f.objects)).contains("1 possible hazard hasn't been checked"))
check("agreement: warns about what nobody could make out", deal([tag("near", "Unknown object", "pending")]).contains("1 thing nobody could make out"))
var bare = f; bare.route = nil
check("agreement: works without a route", RoomFacts.agreement(bare, equipment: 0).hasPrefix("No route in this plan.\nSIMULATED radiation: highest estimate 8.0 µSv/h (low)\n1 named hazard, 3 tags") && !RoomFacts.agreement(bare, equipment: 0).contains("dose") && RoomFacts.agreement(bare, equipment: 0, job: "A job").contains("\nA job\n"))
var through = f; through.tags = [spill]; through.tags[0].position.z = 9; through.route = try route(dose: 150)
check("agreement: warns about a red area on the path and the budget", RoomFacts.agreement(through, equipment: 0).contains("goes through a red area") && RoomFacts.agreement(through, equipment: 0).contains("over the dose budget"))
func fresh0() -> FactInputs { var x = f; x.tags = []; return x }

// The rundown
let rooms = { (r: [RundownStep]) in r.filter { $0.part == .room } }, plans = { (r: [RundownStep]) in r.filter { $0.part == .plan } }
var fresh = room(); fresh.route = try route(dose: 12)
let r1 = Rundown.steps(fresh)
check("room first, then the plan", r1.map(\.part) == [.room, .room, .room, .plan, .plan] && r1.map(\.asksAbout) == [nil, "near", nil, nil, "route"] && r1[3].target == .route)
check("starts by saying what it's for", r1[0].text.hasPrefix("Here's what to watch out for before anyone goes in."))
check("rundown points at the highest cell", { if case .spot(let p) = r1[0].target { return simd_distance(p, [2.05, 2.05]) < 0.01 }; return false }())
check("unknowns light up what wasn't asked about in the room", r1[2].target == .objects(["wall", "route", "far"]) && r1[2].text.hasPrefix("3 other objects aren't confirmed") && !r1[2].text.contains("plan a route"))
check("the robot has a move for each kind of point", r1.map(\.act) == [.keepAway, .unidentified, .dontKnow, .walk, .unidentified])
let r2 = Rundown.steps(f)
check("a hazard has its own move", r2[1].act == .hazard)
check("a confirmed hazard: watch out, no question", r2[1].text.hasPrefix("Watch out: Steel drum.") && r2[1].asksAbout == nil && r2[1].target == .objects(["near"]))
var maybe = f; maybe.tags = [tag("near", "Drum", "pending")]
let r5 = Rundown.steps(maybe)
check("a suggested hazard still warns, and asks once", r5[1].text.contains("may be Drum, but nobody has confirmed") && r5.compactMap(\.asksAbout) == ["near", "route"])
var marked = fresh; marked.tags = [spill]
let r6 = Rundown.steps(marked)
check("an area marked to avoid is a hazard, with the person's note", r6[1].text == "Watch out: Area marked to avoid. Someone marked this area to avoid. Note: Leak on the floor" && r6[1].target == .spot([6, 9.3]))
check("the plan says what it passes", plans(r6)[1].text.hasPrefix("Watch out on the way: the route passes 0.3 m from Area marked"))
var many = f; many.tags = fresh.objects.map { tag($0.id, "Steel drum", "kept") }
let r3 = Rundown.steps(many)
check("many hazards: two are told, the rest are counted", rooms(r3).count == 4 && r3[2].text.contains("There are 2 more to watch out for") && r3[3].target == .none)
var calm = f; calm.tags = fresh.objects.map { tag($0.id, "Cabinet", "kept") }
let r7 = Rundown.steps(calm)
check("nothing to watch: names the closest, doesn't call it the source", r7[1].text.contains("Cabinet, 0.5") && r7[1].text.contains("doesn't make it the source"))
let r4 = Rundown.steps(FactInputs())
check("empty scan: unknown radiation, no plan part, next step is a route", r4.count == 2 && r4[0].text.contains("unknown") && r4[1].text.hasSuffix("Next, plan a route.") && plans(r4).isEmpty)
let all = [r1, r2, r3, r4, r5, r6, r7]
check("short: at most 5 about the room, 3 about the plan", all.allSatisfy { rooms($0).count <= 5 && plans($0).count <= 3 })
check("written for a voice", r1[0].spoken.contains("8.0 microsieverts per hour, low, simulated") && r1[1].spoken.contains("0.5 meters") && !r1.contains { $0.spoken.contains("µ") })
check("rundown never says safe", !all.joined().contains { $0.text.range(of: #"\bsafe\b"#, options: .regularExpression) != nil })

// Questions about the room
func ask(_ q: RoomQuestion, _ f: FactInputs) -> [RundownStep] { RoomAnswers.answer(q, f) }
let rooms7 = [fresh, f, maybe, marked, many, calm, FactInputs()]
check("every question gets an answer in every room, also an empty one", rooms7.allSatisfy { r in RoomQuestion.allCases.allSatisfy { !ask($0, r).isEmpty && ask($0, r).allSatisfy { !$0.text.isEmpty } } })
check("answers only point at objects that exist, and only ask about ones nobody confirmed", rooms7.allSatisfy { r in
    RoomQuestion.allCases.flatMap { ask($0, r) }.allSatisfy { s in
        if case .objects(let ids) = s.target, !ids.allSatisfy({ id in r.objects.contains { $0.id == id } }) { return false }
        return s.asksAbout.map { id in !RoomFacts.identity(of: r.objects.first { $0.id == id }!, tags: r.tags).confirmed } ?? true } })
let said = rooms7.flatMap { r in RoomQuestion.allCases.flatMap { ask($0, r) } }.map(\.text)
check("a radiation number is always called SIMULATED, nothing is called safe", said.allSatisfy { (!$0.contains("µSv") || $0.contains("SIMULATED")) && $0.range(of: #"\bsafe\b"#, options: .regularExpression) == nil })
check("highest: the spot, then the closest object, which isn't called the source", ask(.highest, fresh)[0].target == .spot(RoomFacts.highestEstimate(fresh)!.spot) && ask(.highest, fresh)[1].text.contains("doesn't make it the source"))
// Asked in your own words
func told(_ tool: String, _ thing: String?, _ f: FactInputs) -> RundownStep { RoomAnswers.answer(MacChoice(tool: tool, thing: thing), pointingAt: nil, f)[0] }
func told(_ tool: String, at id: String? = nil, _ f: FactInputs) -> RundownStep { RoomAnswers.answer(MacChoice(tool: tool, thing: nil), pointingAt: id, f)[0] }
check("every tool the Mac can pick has an answer here", { () -> Bool in
    let list = try! String(contentsOfFile: "tools/identify/qwen_ask.txt", encoding: .utf8).split(separator: "\n").filter { $0.hasPrefix("- ") }.map { String($0.dropFirst(2).prefix { $0 != ":" }) }
    return list.count > 10 && list.allSatisfy { ["whatIsThis", "nothing"].contains($0) || RoomQuestion(rawValue: $0) != nil } && RoomQuestion.allCases.allSatisfy { list.contains($0.rawValue) } }())
check("find: words that mean the same", RoomAnswers.isCalled("Refrigerator", "fridge") && RoomAnswers.isCalled("Dining table", "tables") && RoomAnswers.isCalled("Glovebox", "glove box") && RoomAnswers.isCalled("Steel drum", "barrels") && !RoomAnswers.isCalled("Table", "dining table") && !RoomAnswers.isCalled("Chair", "?"))
var things = fresh; things.tags = [tag("near", "Drum", "pending"), tag("wall", "Chair", "kept"), tag("route", "Chair", "pending")]
check("find: a suggested drum is only maybe one, and asks", told("findThing", "barrel", things).asksAbout == "near" && told("findThing", "barrel", things).text.contains("Nobody has confirmed it. Don't move or open it"))
check("find: two chairs, one confirmed", told("findThing", "chairs", things).target == .objects(["wall", "route"]) && told("findThing", "chairs", things).text.contains("has 2") && told("findThing", "chairs", things).text.contains("confirmed 1 of them"))
check("find: not found isn't the same as not there", told("findThing", "ladder", things).text.contains("doesn't mean it isn't there") && told("findThing", "ladder", things).act == .dontKnow)
check("find: lights up what still has no name", told("findThing", "ladder", fresh).target == .objects(fresh.objects.map(\.id)))
check("what's this: confirmed, suggested, unknown, nothing there", told("whatIsThis", at: "wall", things).text == "This is Chair. A person confirmed it." && told("whatIsThis", at: "near", things).asksAbout == "near"
    && told("whatIsThis", at: "near", fresh).text.contains("don't know what this is") && told("whatIsThis", things).text.contains("middle of the screen"))
check("no tool fits, or one this app doesn't have: it says it doesn't know", told("nothing", fresh).text.hasPrefix("I don't know") && told("openDoor", fresh).text.hasPrefix("I don't know") && told("findThing", fresh).text.hasPrefix("I don't know"))
check("nearest hazard: says from where, and that nobody confirmed it", told("nearestHazard", maybe).text.contains("nobody has confirmed it") && told("nearestHazard", maybe).text.contains("straight line"))
check("nearest hazard, none named: never says there are none", told("nearestHazard", fresh).text.contains("doesn't mean there isn't one"))
// Exits and entrances. Doors on three sides, and one in the middle that goes nowhere
var ways = fresh; ways.route = nil
ways.layout.passages = [Segment2D(a: [0, 4.6], b: [0, 5.4]), Segment2D(a: [10, 4.6], b: [10, 5.6]), Segment2D(a: [4.6, 10], b: [5.5, 10]), Segment2D(a: [5, 2.5], b: [5.8, 2.5])]
func leave(_ q: String, at id: String? = nil, _ f: FactInputs) -> [RundownStep] { RoomAnswers.answer(MacChoice(tool: "wayOut", thing: nil), to: q, pointingAt: id, f) }
func place(_ q: String, at id: String? = nil) -> RoomAnswers.From { RoomAnswers.from(q, pointingAt: id, ways)! }
let allOut = ask(.exits, ways)
check("exits: all 3 that go out, counted and lit up, not the one inside", allOut[0].text.contains("found 3 ways in or out") && { if case .spots(let p) = allOut[0].target { return p.count == 3 }; return false }())
check("exits: none is said plainly", ask(.exits, FactInputs())[0].text.contains("no door that goes out"))
ways.tags = [tag("near", "Drum", "pending"), tag("wall", "Dining chair", "kept"), tag("route", "Chair", "pending")]
let spotOf = { (id: String) -> SIMD2<Float> in let o = ways.objects.first { $0.id == id }!; return SIMD2(o.center.x, o.center.z) }
check("way out: nobody said from where, so it says what it used", place("nearest way out").words.contains("highest radiation estimate") && leave("nearest way out", ways)[0].text.contains("Starting from the highest radiation estimate"))
check("way out: from the thing you name, also in other words", place("closest exit to the barrel").spots == [spotOf("near")] && place("if I'm at the drum what's the fastest way out").words == "the Drum")
check("way out: the longest name wins, and more than one is counted", place("exit near the dining chair").spots == [spotOf("wall")] && place("nearest exit from a chair").spots.count == 2 && place("nearest exit from a chair").words.contains("has 2"))
check("way out: from here = what you point at", place("how do I get out of here", at: "wall").words.contains("pointing at, the Dining chair") && place("how do I get out of here").note.contains("can't tell where you're standing"))
check("way out: a place that isn't in the scan is said, not skipped", place("nearest exit from the ladder").note.contains("didn't find \"ladder\"") && place("what's the best exit to use and why").note.isEmpty)
check("way out: explains why, with the other distances", { let s = leave("plan a way out and explain why", ways); return s.count == 2 && s[1].text.contains("shortest walk of the 3 I found. The next closest is") && s[1].text.contains("radiation") && s[0].way.count > 2 }())
check("way out: shortest first", { let w = RoomAnswers.waysOut(ways, from: place("exit from the drum")); return w.count == 3 && zip(w, w.dropFirst()).allSatisfy { $0.meters <= $1.meters } }())
// The least radiation on the way out: a hot patch right on the shortest way
func way(_ q: String, _ f: FactInputs) -> [RundownStep] { way(q, "wayOut", after: nil, f) }
func way(_ q: String, _ tool: String, _ f: FactInputs) -> [RundownStep] { way(q, tool, after: nil, f) }
func way(_ q: String, _ tool: String = "wayOut", after: String?, _ f: FactInputs) -> [RundownStep] { RoomAnswers.answer(MacChoice(tool: tool, thing: nil), to: q, after: after, pointingAt: nil, f) }
let lows = RoomAnswers.waysOut(ways, from: place("exit from the drum"), leastDose: true), shorts = RoomAnswers.waysOut(ways, from: place("exit from the drum"))
check("least radiation: never more than any other way out, short ones included", !lows.isEmpty && (lows + shorts).allSatisfy { RoomAnswers.dose(along: lows[0].way, ways) <= RoomAnswers.dose(along: $0.way, ways) * 1.02 + 0.0001 })
check("least radiation: understood from the words, whichever tool the Mac picks", [way("best way out from the drum with the least amount of radiation", ways), way("lowest dose exit from the drum", "lowDoseOut", ways), way("best path from the drum to undergo the least amount of radiation", "bestRoute", ways)].allSatisfy { $0[0].text.contains("Starting from the Drum: go out here for the least radiation") })
check("closest exit to the radiation is about the distance", !RoomAnswers.asksForLeastRadiation("which exit is closest to the radiation") && place("which exit is closest to the radiation").words.contains("highest"))
check("a follow-up stays at the same place", way("could you tell me the best path to take to undergo the least amount of radiation", "bestRoute", after: "nearest path out from the drum", ways)[0].text.contains("the Drum, like before: go out here for the least"))
check("a follow-up can name a new place", way("and from the dining chair", after: "nearest path out from the drum", ways)[0].text.contains("Starting from the Dining chair"))
check("the way in stays the way in", way("best way in with the least radiation", "bestRoute", after: "exit from the drum", ways)[0].act == .walk || way("best way in with the least radiation", "bestRoute", after: "exit from the drum", ways)[0].act == .dontKnow)
var unread = ways; unread.heat = nil
check("least radiation without readings: says it can't tell", way("least radiation way out from the drum", "lowDoseOut", unread)[0].text.contains("no readings"))
check("no readings: it says so, no number", ask(.highest, FactInputs())[0].text.hasPrefix("The scan doesn't tell us"))
let u0 = ask(.unidentified, fresh)
check("unidentified: counts all 4, tells the closest 3 in order", u0[0].text.hasPrefix("4 of 4") && u0.dropFirst().map(\.asksAbout) == ["near", "wall", "route"])
check("naming one takes it off the list", !ask(.unidentified, f).contains { $0.asksAbout == "near" } && ask(.unidentified, f)[0].text.hasPrefix("3 of 4"))
check("check first: the unidentified one by the highest estimate", ask(.checkFirst, fresh)[0].asksAbout == "near")
check("a possible hazard comes before it", ask(.checkFirst, maybe)[0].text.contains("may be Drum"))
check("once it's confirmed, the next one comes up", ask(.checkFirst, f)[0].asksAbout == "route")
check("all named: nothing left to name", ask(.checkFirst, calm)[0].asksAbout == nil && ask(.checkFirst, calm)[0].text.contains("Every scanned object"))
check("nothing named as a hazard isn't the same as no hazard", ask(.watchOut, fresh)[0].text.contains("doesn't mean there isn't one"))
check("doors: the narrowest, then the widest", ask(.doorWidths, fresh).count == 2 && ask(.doorWidths, fresh)[0].text.contains("0.80 m") && ask(.doorWidths, fresh)[1].text.contains("1.20 m"))
var routed = fresh; let entry = SIMD2<Float>(6, 9), best = RouteGrid(heat: routed.heat!, room: routed.layout).planMission(entry: entry)!
func mine(_ dose: Double, stay: Double?) throws -> RouteFile {
    var j: [String: Any] = ["points": best.points.map { [$0.x, 0, $0.y] }, "total_dose_uSv": dose, "walk_time_min": 2.0, "dose_limit_uSv": 100.0, "entry": [entry.x, entry.y],
                            "objective": [best.objective.x, best.objective.y], "avoided_tags": [String](), "anchors": [[6, 9]], "objective_anchor": 0, "edited": false, "simulated": true]
    j["stay_limit_min"] = stay
    return try JSONDecoder().decode(RouteFile.self, from: JSONSerialization.data(withJSONObject: j))
}
routed.route = try mine(best.totalDose, stay: 30)
check("best way: the app's own route has nothing better", ask(.bestRoute, routed)[0].text.contains("found none with clearly less") && ask(.bestRoute, routed)[0].act == .walk)
check("how long: from the plan's own stay limit, and only about dose", ask(.howLong, routed)[0].text.contains("about 30 min") && ask(.howLong, routed)[0].text.contains("only about dose"))
routed.route = try mine(best.totalDose * 2, stay: 0)
check("best way: a worse route is told what the better one costs", ask(.bestRoute, routed)[0].text.contains("finds one with less: \(RoomFacts.number(Float(best.totalDose))) µSv"))
check("how long: no time left is said plainly", ask(.howLong, routed)[0].text.hasPrefix("No time at all"))
var unplanned = fresh; unplanned.start = entry; unplanned.route = nil
check("no route yet: it suggests one, says so, and shows it", ask(.bestRoute, unplanned)[0].text.contains("tap Plan, then Route") && ask(.bestRoute, unplanned)[0].way.count > 5)
check("no route yet: how long is told for the closest you can stand", ask(.howLong, unplanned)[0].text.hasPrefix("As close to the highest estimate"))
check("no readings at all: it says so", [.bestRoute, .howLong].allSatisfy { ask($0, FactInputs())[0].text.hasPrefix("The scan doesn't tell us") })
// A machine parked on the route: the next route goes around it
let half = best.points[best.objectiveIndex / 2], lift = EquipmentPlacement.new(spec: EquipmentCatalog.all[0], at: half)
check("machine on the route: it's noticed", RoomLayout.machines(on: best.points, [lift]).count == 1)
check("machine far from the route: nothing to say", RoomLayout.machines(on: best.points, [EquipmentPlacement.new(spec: EquipmentCatalog.all[0], at: half + SIMD2(50, 50))]).isEmpty)
let around = RouteGrid(heat: routed.heat!, room: routed.layout.avoiding([lift])).planMission(entry: entry, objective: best.objective)
check("machine on the route: the new route goes around", around.map { RoomLayout.machines(on: $0.points, [lift]).isEmpty && $0.points.count > 2 } ?? false)
print(failed == 0 ? "ALL PASS" : "\(failed) FAILED"); exit(failed == 0 ? 0 : 1)
