// Mac test for PlanVersions. Run: tools/tests/run_versions_selftest.sh
// Makes a small scan folder in the temp folder, finishes it, then runs everything that saves by itself when a scan opens.
import Foundation
import simd

var failed = 0
func check(_ name: String, _ ok: Bool) { print(ok ? "PASS" : "FAIL", name); if !ok { failed += 1 } }
let fm = FileManager.default
let scan = fm.temporaryDirectory.appendingPathComponent("scan_\(UUID().uuidString)", isDirectory: true)
try fm.createDirectory(at: scan.appendingPathComponent("keyframes"), withIntermediateDirectories: true)
defer { try? fm.removeItem(at: scan) }

/// Every file under a folder: path -> contents (`skip` = a folder to leave out)
func contents(_ folder: URL, skip: String? = nil) -> [String: Data] {
    var all: [String: Data] = [:]
    for case let path as String in fm.enumerator(atPath: folder.path)! where skip == nil || !path.hasPrefix(skip!) {
        var isFolder: ObjCBool = false
        let url = folder.appendingPathComponent(path)
        if fm.fileExists(atPath: url.path, isDirectory: &isFolder), !isFolder.boolValue { all[path] = try? Data(contentsOf: url) }
    }
    return all
}

// A 6 x 6 m room with one object that has no tag yet
let identity: [Float] = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0]
let room: [String: Any] = [
    "walls": [], "doors": [], "windows": [], "openings": [],
    "floors": [["transform": identity + [0, 0, 0, 1], "dimensions": [6, 6, 0], "polygonCorners": [[0, 0, 0], [6, 0, 0], [6, 0, 6], [0, 0, 6]]]],
    "objects": [["identifier": "obj1", "category": ["storage": [:]], "confidence": ["high": [:]], "dimensions": [1, 1, 1], "transform": identity + [4, 0.5, 4, 1]]],
]
try JSONSerialization.data(withJSONObject: room).write(to: scan.appendingPathComponent("room.json"))
try Data("photo".utf8).write(to: scan.appendingPathComponent("keyframes/001.jpg"))
let outline: [[SIMD2<Float>]] = [[[0, 0], [6, 0], [6, 6], [0, 6]]]

/// What the app saves by itself around opening a scan and looking at it, plus every edit. `n` makes each run's data different.
/// Returns how many of the saves were refused.
func saveEverything(in folder: URL, n: Int) async -> Int {
    var refused = 0
    func attempt(_ save: () throws -> Void) { do { try save() } catch { refused += 1 } }
    let readings = (0..<20).map { Reading(timestamp: Double($0), position: [Float($0) * 0.25 + 0.5, 0.4, 3], counts: $0 * n) }
    attempt { try SurveyFiles.writeReadings(readings, to: folder.appendingPathComponent("readings.csv")) }
    attempt { try SurveyFiles.writeJSON(DetectorModel(), to: folder.appendingPathComponent("detector.json")) }
    let heat = HeatMapBuilder.build(readings: readings, detector: DetectorModel(), footprint: outline)!
    attempt { try SurveyFiles.writeJSON(heat, to: folder.appendingPathComponent("heatmap.json")) }
    var tags = TagStore.load(from: folder.appendingPathComponent("tags.json"))
    let object = ObjectToLabel(id: "obj1", category: "storage", pinPosition: [4, 1, 4])
    _ = await AutoLabel.run(objects: [object], labeler: StandInLabeler(secondsPerGroup: 0)) { tags += $0 }
    attempt { try TagStore.save(tags, to: folder.appendingPathComponent("tags.json")) }
    let layout = try! RoomLayout.load(from: folder.appendingPathComponent("room.json"))
    let grid = RouteGrid(heat: heat, room: layout), route = grid.planMission(entry: [0.55, 0.55 + Float(n) * 0.2])!
    attempt { try SurveyFiles.writeJSON(RouteFile(plan: route, settings: grid.settings, floorY: 0, avoidedTags: []), to: folder.appendingPathComponent("route.json")) }
    attempt { try EquipmentStore.save([EquipmentPlacement.new(spec: EquipmentCatalog.all[0], at: [Float(n), 1], yaw: 0)], scanFolder: folder) }
    attempt { try SurveyFiles.writeJSON(["layers": n], to: folder.appendingPathComponent("plan.json")) }
    _ = try! RoomFacts.make(from: folder)                    // the Rundown and the fact sheet save facts.json
    return refused
}

// Without a route: a plan can be just what was marked
let noRoute = fm.temporaryDirectory.appendingPathComponent("scan_\(UUID().uuidString)", isDirectory: true)
try fm.copyItem(at: scan, to: noRoute)
defer { try? fm.removeItem(at: noRoute) }
let marked = try PlanVersions.finish(noRoute)
check("no route: finishes anyway", marked.plan.version == 1 && PlanVersions.isClosed(marked.url) && contents(marked.url)["route.json"] == nil && contents(marked.url)["room.json"] != nil)
_ = await saveEverything(in: noRoute, n: 1)
let left = try PlanVersions.finish(noRoute, withRoute: false)
check("a saved route can be left out, and stays in the working copy", contents(left.url)["route.json"] == nil && contents(left.url)["tags.json"] != nil && contents(noRoute, skip: "versions")["route.json"] != nil)
let said = Rundown.steps(try FactInputs.load(from: left.url)).map(\.text).joined()
check("a finished plan without a route doesn't tell you to plan one", !said.contains("plan a route"))
check("a new scan is open", !PlanVersions.isClosed(scan))

// Finish
let refusedOpen = await saveEverything(in: scan, n: 1)
let working = contents(scan)
let v1 = try PlanVersions.finish(scan, now: Date(timeIntervalSince1970: 1_800_000_000))
let agreed = contents(v1.url)
check("an open scan saves everything", refusedOpen == 0 && working["facts.json"] != nil)
check("the version is a complete copy, photos too", agreed.filter { $0.key != "finished.json" } == working.filter { $0.key != "facts.json" })
check("finishing doesn't touch the working files", contents(scan, skip: "versions") == working)
check("version 1, closed, the scan itself is not", v1.plan.version == 1 && PlanVersions.isClosed(v1.url) && !PlanVersions.isClosed(scan))

// Reopen: a fresh look at the disk, like after an app restart
let found = PlanVersions.all(in: scan)
check("found again after a restart", found.count == 1 && found[0].plan == v1.plan && found[0].plan.label.hasPrefix("Version 1 · finished "))

// THE check: opening a finished plan changes none of its files
let refused = await saveEverything(in: v1.url, n: 2)
check("every save into a finished plan is refused", refused == 7)
check("opening a finished plan changes none of its files", contents(v1.url) == agreed)
_ = await saveEverything(in: scan, n: 2)
check("(the same saves do change an open scan)", contents(scan, skip: "versions") != working)
check("changing the working files doesn't change the finished plan", contents(v1.url) == agreed)
check("a finished plan can't be finished again", (try? PlanVersions.finish(v1.url)) == nil)

// The saved route can be drawn without planning it again
let route = try SurveyFiles.readJSON(RouteFile.self, from: v1.url.appendingPathComponent("route.json"))
let spot = route.points[route.objectiveIndex]
check("the saved route knows where its objective is", simd_distance(SIMD2(spot[0], spot[2]), SIMD2(route.objective[0], route.objective[1])) < 0.15 && route.objectiveIndex > 0 && route.objectiveIndex < route.points.count - 1)

// A Finish that was cut off halfway
let half = scan.appendingPathComponent("versions/.building", isDirectory: true)
try fm.createDirectory(at: half, withIntermediateDirectories: true)
try Data("half".utf8).write(to: half.appendingPathComponent("route.json"))
check("half a version isn't a version", PlanVersions.all(in: scan).count == 1)
let v2 = try PlanVersions.finish(scan)
check("the next one is version 2, and version 1 is still the same", v2.plan.version == 2 && PlanVersions.all(in: scan).map(\.plan.version) == [1, 2] && contents(v1.url) == agreed)
check("nothing left over from the cut-off one", !fm.fileExists(atPath: half.path) && contents(v2.url)["route.json"] == contents(scan, skip: "versions")["route.json"])


// Edit, then finish again
check("after Finish the room opens finished, not in editing", !PlanVersions.isEditing(scan))
try PlanVersions.startEditing(scan)
check("Edit opens the working copy again", PlanVersions.isEditing(scan) && !PlanVersions.isClosed(scan))
_ = await saveEverything(in: scan, n: 3)
let v3 = try PlanVersions.finish(scan)
check("Edit then Finish = the next version, editing is over", v3.plan.version == 3 && !PlanVersions.isEditing(scan) && contents(v1.url) == agreed)

// Restore: go back to version 1 while there's unfinished work
func plan(_ folder: URL) -> [String: Data] {        // the files that are the plan
    contents(folder).filter { !$0.key.hasPrefix("versions") && !$0.key.hasPrefix("drafts") && !["editing", "info.json", "finished.json", "facts.json"].contains($0.key) }
}
try RoomInfo(name: "House").save(to: scan)
try PlanVersions.startEditing(scan)
_ = await saveEverything(in: scan, n: 4)
try Data("new".utf8).write(to: scan.appendingPathComponent("extra.json"))
let unfinished = plan(scan)
let draft = try PlanVersions.restore(v1.url, in: scan)
check("restore: the room is version 1 again, ready to edit", plan(scan) == plan(v1.url) && PlanVersions.isEditing(scan))
check("restore: the unfinished work is kept, complete", draft.map { plan($0.url) == unfinished && $0.plan.isDraft && $0.plan.label.hasPrefix("Unfinished work") } == true)
check("restore: a draft isn't a version", PlanVersions.all(in: scan).map(\.plan.version) == [1, 2, 3] && PlanVersions.drafts(in: scan).count == 1)
check("restore: no draft when that work is already a version", try PlanVersions.restore(v3.url, in: scan) == nil && PlanVersions.drafts(in: scan).count == 1)
try PlanVersions.restore(draft!.url, in: scan)
check("a draft can be brought back too", plan(scan) == unfinished)
let refusedDraft = await saveEverything(in: draft!.url, n: 5)
check("nothing can write into a draft", refusedDraft == 7 && plan(draft!.url) == unfinished)
check("the room's name survives all of it", RoomInfo.title(of: scan) == "House")
check("every version is still what it was", contents(v1.url) == agreed)

// Make a copy
let copied = fm.temporaryDirectory.appendingPathComponent("copy_\(UUID().uuidString)", isDirectory: true)
defer { try? fm.removeItem(at: copied) }
let original = contents(scan)
try PlanVersions.copy(v1.url, of: scan, to: copied, name: PlanVersions.copyName(of: "House", taken: ["House"]))
check("copy: the same plan, its own name, no versions, open", plan(copied) == plan(v1.url) && RoomInfo.title(of: copied) == "House copy" && PlanVersions.all(in: copied).isEmpty && PlanVersions.isEditing(copied) && !PlanVersions.isClosed(copied))
_ = await saveEverything(in: copied, n: 6)
check("copy: changing it doesn't change the original", contents(scan) == original)
check("copy names don't repeat", PlanVersions.copyName(of: "House", taken: ["House", "House copy", "House copy 2"]) == "House copy 3")
check("a room without a name gets one from its date", RoomInfo.title(of: URL(fileURLWithPath: "/x/scan_20261215_210354")).hasPrefix("Room, Dec 15"))

// Trainings: made from one finished version, and never touch the room
do {
    let home = fm.temporaryDirectory.appendingPathComponent("trainings_\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: home) }
    let library = TrainingLibrary(root: home.appendingPathComponent("Trainings"), scans: home.appendingPathComponent("Scans"))
    let room = library.scans.appendingPathComponent("scan_a", isDirectory: true)
    try fm.createDirectory(at: room, withIntermediateDirectories: true)
    try Data("{}".utf8).write(to: room.appendingPathComponent("room.json"))
    check("training: no trainings at first", library.list().isEmpty)
    let plain = try PlanVersions.finish(room)
    check("training: a version without a job can't be one", !TrainingLibrary.canTrain(plain.url))
    try PlanVersions.startEditing(room)
    try Data("first".utf8).write(to: room.appendingPathComponent("job.json"))
    check("training: an unfinished room can't be one", !TrainingLibrary.canTrain(room))
    let done = try PlanVersions.finish(room), before = contents(room)
    check("training: a finished version with a job can", TrainingLibrary.canTrain(done.url))
    let t = Training(scan: "scan_a", version: done.plan.version, title: "Get the source out", by: "Sam", made: "2026-12-26T10:00:00Z")
    try library.save(t)
    check("training: comes back the same, and is found again", library.list() == [t] && library.existing(scan: "scan_a", version: done.plan.version) == t && library.existing(scan: "scan_a", version: plain.plan.version) == nil)
    check("training: making one changes nothing in the room", contents(room) == before)
    try PlanVersions.startEditing(room)
    try Data("second".utf8).write(to: room.appendingPathComponent("job.json"))
    _ = try PlanVersions.finish(room)
    check("training: a newer version doesn't change it", library.source(of: t).flatMap { try? Data(contentsOf: $0.url.appendingPathComponent("job.json")) } == Data("first".utf8))
    try Data("broken".utf8).write(to: library.root.appendingPathComponent("x.json"))
    check("training: a damaged file is skipped", library.list() == [t])
    let all = contents(room)
    try library.delete(t)
    check("training: deleting it leaves the room alone", library.list().isEmpty && contents(room) == all)
    try library.save(t)
    try fm.removeItem(at: room)
    check("training: gone from the list when its room is gone", library.list().isEmpty)
}

print(failed == 0 ? "ALL PASS" : "\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
