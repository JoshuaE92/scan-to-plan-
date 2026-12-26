// Mac test for the live workspace. Run: tools/tests/run_live_selftest.sh
// If "gets the room" fails: the Mac's firewall may be asking whether this program may accept connections. Allow it and run again.
// Part 1: tag changes and the room package. Part 2: a real host and two real guests, connected over this Mac's network.
import Foundation
import Network
import simd

setvbuf(stdout, nil, _IONBF, 0)       // so a crash doesn't swallow the lines before it
var failed = 0
func check(_ name: String, _ ok: Bool) { print(ok ? "PASS" : "FAIL", name); if !ok { failed += 1 } }
let fm = FileManager.default
let temp = fm.temporaryDirectory.appendingPathComponent("live_\(UUID().uuidString)", isDirectory: true)
func folder(_ name: String) -> URL { let u = temp.appendingPathComponent(name, isDirectory: true); try! fm.createDirectory(at: u, withIntermediateDirectories: true); return u }
func tag(_ id: String, _ label: String) -> Tag { var t = TagStore.newTag(at: [1, 2, 3], anchorObjectId: nil); t.id = id; t.label = label; return t }

// 1. Changes
let a = tag("a", "Drum"), b = tag("b", "Door"), c = tag("c", "Leak")
var a2 = a; a2.label = "Blue drum"
let change = TagChanges.between([a, b], [a2, c])
check("a change says what's new, changed and gone", change.changed.map(\.id) == ["a", "c"] && change.deleted == ["b"])
check("applying it gives the same list", change.applied(to: [a, b]) == [a2, c])
check("nothing changed = nothing sent", TagChanges.between([a, b], [a, b]).isEmpty)
check("someone else's tag stays", change.applied(to: [a, b, tag("z", "Mine")]).contains { $0.id == "z" })

// 1a. Notes: two people write on the same tag at the same moment
func note(_ id: String, _ who: String, _ at: String) -> TagNote { TagNote(id: id, author: who, text: "from \(who)", at: at) }
var byMaria = a, bySam = a
byMaria.notes = [note("n1", "Maria", "2026-12-24T10:00:01Z")]
bySam.notes = [note("n2", "Sam", "2026-12-24T10:00:02Z")]
let one = TagChanges(changed: [byMaria]), two = TagChanges(changed: [bySam])
check("two notes at once: both stay, same order everywhere", one.applied(to: two.applied(to: [a])) == two.applied(to: one.applied(to: [a])) && two.applied(to: [byMaria])[0].shownNotes.map(\.author) == ["Maria", "Sam"])
var back = byMaria; back.notes[0].text = ""
check("a note taken back stays gone", TagChanges(changed: [back]).applied(to: [byMaria])[0].shownNotes.isEmpty && TagChanges(changed: [bySam]).applied(to: [back])[0].shownNotes.map(\.id) == ["n2"])
let oldFile = Data("[{\"id\":\"t1\",\"label\":\"Old\",\"note\":\"Leaks\",\"pos\":[1,2,3],\"source\":\"human\",\"status\":\"kept\",\"author\":\"Ana\",\"updatedAt\":\"2026-12-16T00:00:00Z\"}]".utf8)
let oldTag = try JSONDecoder().decode([Tag].self, from: oldFile)[0]
check("a note from an old file belongs to the tag's author", oldTag.note == "Leaks" && oldTag.shownNotes.map(\.author) == ["Ana"])
check("and it's the same after saving again", try JSONDecoder().decode(Tag.self, from: JSONEncoder().encode(oldTag)) == oldTag)

// 1c. Who did what, in words
check("words: note, rename, new, gone", LiveWords.tags([a, b], [byMaria, c]) == ["wrote on Drum: from Maria", "added the tag Leak", "removed the tag Door"])
let genie = EquipmentPlacement.new(spec: EquipmentCatalog.all[0], at: [1, 2])
var moved = genie; moved.x = 3
check("words: equipment", LiveWords.equipment([], [genie]) == ["placed the \(genie.name)"] && LiveWords.equipment([genie], [moved]) == ["moved the \(genie.name)"] && LiveWords.equipment([genie], []) == ["removed the \(genie.name)"])
var team = Team()
for name in ["Josh", "Maria", "Sam", "Ana", "Li", "Bo"] { Team.giveColor(to: name, in: &team.colors) }
check("six people, six colors", Set(team.colors.values).count == 6)
team.log("Josh", "turned the Genie"); team.log("Josh", "turned the Genie"); team.log("Maria", "turned the Genie")
check("the same thing again right away is one line", team.activity.count == 2)

// 1b. The package
let hostRooms = folder("host"), scan = folder("host/scan_20261215_210354")
try Data("{\"room\":1}".utf8).write(to: scan.appendingPathComponent("room.json"))
try Data("answer key".utf8).write(to: scan.appendingPathComponent("sources.json"))
try TagStore.save([a, b], to: scan.appendingPathComponent("tags.json"))
_ = folder("host/scan_20261215_210354/keyframes")
let photo = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
for i in 0..<12 { try photo.write(to: scan.appendingPathComponent(String(format: "keyframes/%03d.jpg", i))) }
let packed = try RoomPackage.pack(scan, name: "scan_20261215_210354", title: "House")
let package = try RoomPackage.unpack(packed)
check("package: the plan, not the photos, not the answer key", Set(package.files.keys) == ["room.json", "tags.json"])
func refused(_ p: RoomPackage) -> Bool { let e = PropertyListEncoder(); return (try? RoomPackage.unpack(e.encode(p))) == nil }
check("package: refuses files and folders that lead somewhere else", refused(RoomPackage(folder: "x", title: "", files: ["room.json": Data(), "../../evil": Data()]))
      && refused(RoomPackage(folder: "../x", title: "", files: ["room.json": Data()])) && refused(RoomPackage(folder: "x", title: "", files: [:])))
check("photo names can't lead somewhere else", RoomPackage.isPhoto("001.jpg") && !RoomPackage.isPhoto("../001.jpg") && !RoomPackage.isPhoto("room.json"))
let mine = folder("own"), own = folder("own/scan_20261215_210354")
try Data("my own".utf8).write(to: own.appendingPathComponent("room.json"))
let name = try RoomPackage.save(package, in: mine, from: "Josh"), copy = mine.appendingPathComponent(name)
check("it's saved next to your own copy, not on top of it", name == "scan_20261215_210354_live" && (try? Data(contentsOf: own.appendingPathComponent("room.json"))) == Data("my own".utf8) && RoomInfo.title(of: copy) == "House (with Josh)")
try TagStore.save([c], to: copy.appendingPathComponent("tags.json"))
try photo.write(to: copy.appendingPathComponent("keyframes/001.jpg"))
_ = try RoomPackage.save(package, in: mine, from: "Josh")
check("joining again: the host's plan, photos stay, your changes kept as a draft", TagStore.load(from: copy.appendingPathComponent("tags.json")) == [a, b]
      && fm.fileExists(atPath: copy.appendingPathComponent("keyframes/001.jpg").path) && PlanVersions.drafts(in: copy).first.map { TagStore.load(from: $0.url.appendingPathComponent("tags.json")) == [c] } == true)

// 2. For real
/// One person: their connection, their tags, and what the app's screen does with both
final class Device {
    let live = LiveSession()
    let name: String
    var tags: [Tag] = []
    var equipment: [EquipmentPlacement] = []
    var route: RouteFile?
    var by: [String] = []                   // who the changes that came in were from
    var ended: String?
    var breaks = 0                          // how often the line broke. Counted, because being back can take less than one look
    var room: String?
    init(_ name: String) { self.name = name }
    func open() {
        live.currentPlan = { [unowned self] in LivePlan(tags: tags, equipment: equipment, route: route, team: Team()) }
        live.onChange = { [unowned self] change, who in
            by.append(who)
            switch change {
            case .tags(let c): tags = c.applied(to: tags)
            case .equipment(let c): equipment = c.applied(to: equipment)
            case .route(let r): route = r.file
            case .plan(let p): tags = p.tags; equipment = p.equipment; route = p.route
            }
        }
        live.onPeople = { [unowned self] in if live.isReconnecting { breaks += 1 } }
        live.onEnd = { [unowned self] in ended = $0 }
        live.opened()
    }
    func edit(_ how: (inout [Tag]) -> Void) { let old = tags; how(&tags); live.send(.tags(.between(old, tags))) }
    func place(_ how: (inout [EquipmentPlacement]) -> Void) { let old = equipment; how(&equipment); live.send(.equipment(.between(old, equipment))) }
    func draw(_ x: Float) { route = way(x, by: live.myName); live.send(.route(LiveRoute(file: route))) }
}
/// A short route. `x` tells them apart.
func way(_ x: Float, by who: String) -> RouteFile {
    let p: [SIMD2<Float>] = [[0, 0], [x, 1], [0, 0]]
    let plan = RoutePlan(points: p, objectiveIndex: 1, entry: p[0], objective: p[1], hottest: p[1], doseIn: 1, doseOut: 1, doseAtObjective: 1, walkSeconds: 1,
                         lengthMeters: 1, rateAtObjective: 1, stayLimitMinutes: 1, anchors: p, anchorPointIndex: [0, 1, 2], objectiveAnchor: 1)
    var file = RouteFile(plan: plan, settings: RouterSettings(), floorY: 0, avoidedTags: [])
    file.by = who
    return file
}
func wait(_ seconds: Double, _ done: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { if done() { return true }; RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    return done()
}
// Its own name, so the guests never knock on a real room that happens to be live on this Wi-Fi
let hostName = "Test host \(ProcessInfo.processInfo.processIdentifier)"
let josh = Device(hostName), maria = Device("Maria"), sam = Device("Sam"), eve = Device("Eve")
josh.tags = [a, b]
josh.equipment = [genie]
josh.route = way(1, by: hostName)
josh.live.start(folder: "scan_20261215_210354", home: scan, title: "House", name: josh.name)
josh.open()
var codes: [String: String] = [:], shown: [String: String] = [:]          // what the host sees, what the guest sees
josh.live.onAsk = { name, code, answer in codes[name] = code; for d in [maria, sam, eve] where d.name == name { shown[name] = d.live.joinCode }; answer(name != "Eve") }
func join(_ d: Device) {
    d.live.look(name: d.name, rooms: folder(d.name))
    d.live.onRoom = { d.room = $0; d.open() }
    d.live.onEnd = { d.ended = $0 }
    if wait(15, { d.live.nearby.contains { $0.name == hostName } }) { d.live.join(d.live.nearby.first { $0.name == hostName }!) }
}
join(maria)
let found = wait(1) { maria.live.role == .guest }
if !found {
    print("SKIP the live part: this Mac's Terminal may not be allowed on the local network (Settings, Privacy, Local Network)")
    failed += 1
} else {
    check("guest: sees the room's name before joining", maria.live.nearby.first { $0.name == hostName }?.title == "House")
    let began = Date()
    check("guest: gets the room and the tags", wait(20) { maria.room != nil && maria.tags == [a, b] })
    print(String(format: "     (%.1f s after asking)", Date().timeIntervalSince(began)))
    join(sam)
    check("a second guest gets in too", wait(20) { sam.room != nil && sam.tags == [a, b] && josh.live.people.count == 2 })
    check("a guest gets the equipment and the route too", maria.equipment == [genie] && maria.route?.objective == [1, 1])
    check("both screens show the same join code, another one for each guest", codes["Maria"]?.count == 7 && codes["Maria"] == shown["Maria"] && codes["Sam"] == shown["Sam"] && codes["Maria"] != codes["Sam"])
    var forged = genie; forged.id = "forged"; forged.author = "Sam"
    maria.place { $0.append(forged) }
    check("nobody can sign with someone else's name", wait(5) { josh.equipment.last?.id == "forged" && sam.equipment.last?.id == "forged" } && josh.equipment.last?.author == "Maria" && sam.equipment.last?.author == "Maria")
    maria.place { $0.removeAll { $0.id == "forged" } }
    _ = wait(5) { [josh, sam, maria].allSatisfy { $0.equipment.count == 1 } }
    check("everyone has a different color, the same on every device", Set(josh.live.colors.values).count == 3 && maria.live.colors == josh.live.colors && wait(5) { sam.live.colors == josh.live.colors })
    var brokk = EquipmentPlacement.new(spec: EquipmentCatalog.all[1], at: [2, 2])
    brokk.author = "Maria"
    maria.place { $0.append(brokk) }
    check("a machine a guest places shows up for all, with who did it", wait(5) { josh.equipment.count == 2 && sam.equipment.count == 2 } && josh.by.last == "Maria" && sam.by.last == "Maria" && sam.equipment.last?.author == "Maria")
    josh.place { $0[0].x = 7 }
    sam.place { $0.removeAll { $0.id == brokk.id } }
    check("moving one and removing another at once: both happen everywhere", wait(5) { [josh, maria, sam].allSatisfy { $0.equipment.count == 1 && $0.equipment[0].x == 7 } })
    maria.draw(5)
    check("a route a guest changes shows up for all", wait(5) { josh.route?.objective == [5, 1] && sam.route?.objective == [5, 1] && sam.route?.by == "Maria" })
    for i in 0..<20 {                                   // three fingers on the route at the same moment
        for (k, d) in [josh, maria, sam].enumerated() { d.draw(Float(100 * k + i)) }
        _ = wait(0.01) { false }
    }
    _ = wait(1.5) { false }
    check("everyone changing the route: all end up with the same one", Set([josh, maria, sam].map { $0.route!.objective[0] }).count == 1)
    maria.live.send(LiveMark(doing: "measuring", measure: [[0, 0, 0], [1, 0, 0]]))
    maria.live.send(LiveMark(doing: "drawing a route", draw: [[0, 0], [1, 1]]))
    check("people see what the others are busy with, the last thing too", wait(5) { [josh, sam].allSatisfy { $0.live.people.values.contains { $0.name == "Maria" && $0.mark.doing == "drawing a route" && $0.mark.draw.count == 2 } } })
    let twin = Device(hostName)
    join(twin)
    check("a second person with the same name gets a number", wait(20) { twin.room != nil && twin.live.myName == hostName + " 2" } && josh.live.people.values.contains { $0.name == hostName + " 2" })
    twin.live.stop()
    _ = wait(5) { josh.live.people.count == 2 && maria.live.people.count == 2 }
    maria.edit { $0.append(c) }
    check("a tag from one guest reaches the host and the other guest", wait(5) { josh.tags.count == 3 && sam.tags.count == 3 })
    josh.edit { $0.removeAll { $0.id == "b" } }
    check("a tag the host deletes is gone everywhere", wait(5) { [josh, maria, sam].allSatisfy { !$0.tags.contains { $0.id == "b" } } })
    for i in 0..<20 {                                   // everyone renames the same tag at the same moment
        for d in [josh, maria, sam] { d.edit { tags in if let k = tags.firstIndex(where: { $0.id == "a" }) { tags[k].label = "\(d.name) \(i)" } } }
        _ = wait(0.01) { false }
    }
    _ = wait(2) { false }
    let labels = [josh, maria, sam].map { $0.tags.first { $0.id == "a" }?.label ?? "\($0.name) doesn't have it" }
    check("everyone changing the same tag: all lists end up the same (\(labels[0]))", Set(labels).count == 1)
    let pose = LivePose(eye: [1, 1.6, 2], look: [0, 0, -1], looksAt: [3, 0, 4], isInside: true)
    check("people see where the others are", wait(5) { maria.live.send(pose); return josh.live.people.values.contains { $0.name == "Maria" && $0.pose == pose } && sam.live.people.values.contains { $0.pose == pose } })
    let got = temp.appendingPathComponent("Maria/\(maria.room ?? "")/keyframes")
    check("all photos arrive, complete", wait(20) { (try? fm.contentsOfDirectory(atPath: got.path).count) == 12 } && (try? Data(contentsOf: got.appendingPathComponent("011.jpg"))) == photo)
    // The line breaks. `asks`: how often the host was asked to let someone in
    var asks = 0
    josh.live.onAsk = { name, code, answer in asks += 1; answer(name != "Eve") }
    func pick(_ d: Device, _ id: String) -> Tag? { d.tags.first { $0.id == id } }
    func tag(_ id: String, _ label: String) -> Tag { var t = a; t.id = id; t.label = label; return t }
    let everyone = [josh, maria, sam]
    maria.live.line?.cut()
    check("line cut: the guest notices, and the room stays live", maria.live.isReconnecting && maria.live.isLive && maria.ended == nil)
    maria.edit { $0.append(tag("off1", "Made offline")) }
    maria.place { $0[0].x = 9 }
    maria.draw(41); maria.draw(42)
    josh.edit { $0.append(tag("host1", "Host, meanwhile")) }
    let cutAt = Date()
    check("she's back by herself, nobody had to let her in", wait(20) { !maria.live.isReconnecting && maria.live.people.count == 2 } && asks == 0)
    print(String(format: "     (%.1f s)", Date().timeIntervalSince(cutAt)))
    check("what she did offline reaches everyone", wait(5) { everyone.allSatisfy { pick($0, "off1") != nil && $0.equipment[0].x == 9 && $0.route?.objective == [42, 1] } })
    check("and she gets what she missed", wait(5) { pick(maria, "host1") != nil })
    check("still Maria, with her own color, once in the list", maria.live.myName == "Maria" && josh.live.people.count == 2 && sam.live.people.count == 2 && maria.live.colors == josh.live.colors)

    // Worse: nobody is told. She goes on working and everything she sends disappears.
    let before = maria.breaks
    maria.live.line?.isMuted = true
    maria.edit { $0.append(tag("lost1", "Sent into nothing")) }
    let mutedAt = Date()
    check("a line that just goes silent is noticed", wait(12) { maria.breaks == before + 1 })
    print(String(format: "     (%.1f s)", Date().timeIntervalSince(mutedAt)))
    check("and the change that disappeared still arrives", wait(20) { everyone.allSatisfy { pick($0, "lost1") != nil } } && asks == 0)

    // Cut right after a change: the host may have it already. It must count once, or it would undo what came after.
    for i in 0..<6 {
        maria.edit { tags in tags[tags.firstIndex { $0.id == "a" }!].label = "Maria \(i)" }
        _ = wait(Double(i) * 0.002) { false }
        maria.live.line?.cut()
        _ = wait(0.1) { false }                       // the host may or may not have it
        if pick(josh, "a")?.label == "Maria \(i)" { josh.edit { tags in tags[tags.firstIndex { $0.id == "a" }!].label = "Josh \(i)" } }
        _ = wait(10) { !maria.live.isReconnecting }
        _ = wait(0.5) { false }
        let labels = everyone.map { pick($0, "a")!.label }
        if Set(labels).count != 1 || (josh.by.isEmpty) { failed += 1; print("FAIL cut \(i): \(labels)") }
        if josh.tags.contains(where: { $0.label == "Josh \(i)" }) == false, labels[0] != "Maria \(i)" { failed += 1; print("FAIL cut \(i), wrong winner: \(labels)") }
    }
    check("cut in the middle of a change, 6 times: everyone still has the same", Set(everyone.map { $0.tags.map(\.label).sorted() }).count == 1)

    // Someone without the key, calling as if they were coming back
    let thief = LiveLink(NWConnection(to: maria.live.nearbyHost!, using: LiveLink.parameters), isHost: false)
    var told: [String] = []
    thief.onMessage = { if case .refused = $0 { told.append("refused") } else { told.append("something else") } }
    thief.onOpen = { [unowned thief] in thief.send(.back(seat: maria.live.seatId!, proof: thief.proof(of: Data(count: 32)), got: 0)) }
    thief.start()
    check("without the right key you don't get back in", wait(8) { !told.isEmpty } && told == ["refused"] && josh.live.people.count == 2)

    join(eve)
    check("someone the host refuses gets nothing", wait(20) { eve.ended != nil } && eve.room == nil && ((try? fm.contentsOfDirectory(atPath: temp.appendingPathComponent("Eve").path)) ?? []).isEmpty)
    sam.live.stop()
    check("when someone leaves, the others see it", wait(5) { josh.live.people.count == 1 && maria.live.people.count == 1 })
    if josh.live.people.count != 1 { print("     still there: \(josh.live.people.values.map(\.name))") }
    josh.live.stop(why: "finished")
    check("when the host stops, guests are told and keep their copy", wait(15) { maria.ended == "finished" } && fm.fileExists(atPath: temp.appendingPathComponent("Maria/\(maria.room ?? "")/room.json").path))
}

// Smooth movement: someone walks 1 m/s, their positions come 20 times a second but up to 80 ms late, on another clock
do {
    var track = LiveTrack(), arrivals: [(Double, LivePose)] = [], shown: [Float] = []
    for i in 0..<100 {
        let t = Double(i) * 0.05
        var p = LivePose(eye: [Float(t), 1.6, 0], look: [0, 0, -1], looksAt: nil, isInside: true)
        p.at = 5000 + t
        arrivals.append((t + 0.01 + Double((i * 37) % 80) / 1000, p))
    }
    arrivals.sort { $0.0 < $1.0 }
    for frame in 0..<300 {
        let now = Double(frame) / 60
        while let next = arrivals.first, next.0 <= now { track.add(next.1, now: next.0); arrivals.removeFirst() }
        if now > 1, let p = track.pose(now: now) { shown.append(p.eye.x) }
    }
    let steps = zip(shown.dropFirst(), shown).map { ($0 - $1) * 60 }        // meters per second, should stay near 1
    check(String(format: "movement is smooth: %.2f to %.2f m/s for a steady 1", steps.min()!, steps.max()!), steps.min()! > 0.8 && steps.max()! < 1.2)
    check("shown a moment late, not more", abs(shown.last! - Float(299.0 / 60 - 0.17)) < 0.06)
}
try? fm.removeItem(at: temp)
print(failed == 0 ? "ALL PASS" : "\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
