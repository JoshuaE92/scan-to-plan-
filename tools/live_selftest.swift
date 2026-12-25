// Mac test for the live workspace. Run: tools/run_live_selftest.sh
// If "gets the room" fails: the Mac's firewall may be asking whether this program may accept connections. Allow it and run again.
// Part 1: tag changes and the room package. Part 2: a real host and two real guests, connected over this Mac's network.
import Foundation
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
    var ended: String?
    var room: String?
    init(_ name: String) { self.name = name }
    func open() {
        live.currentTags = { [unowned self] in tags }
        live.onTags = { [unowned self] in tags = $0(tags) }
        live.onEnd = { [unowned self] in ended = $0 }
        live.opened()
    }
    func edit(_ how: (inout [Tag]) -> Void) { let old = tags; how(&tags); live.send(TagChanges.between(old, tags)) }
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
josh.live.start(folder: "scan_20261215_210354", home: scan, title: "House", name: josh.name)
josh.open()
josh.live.onAsk = { name, answer in answer(name != "Eve") }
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
    join(eve)
    check("someone the host refuses gets nothing", wait(20) { eve.ended != nil } && eve.room == nil && ((try? fm.contentsOfDirectory(atPath: temp.appendingPathComponent("Eve").path)) ?? []).isEmpty)
    sam.live.stop()
    check("when someone leaves, the others see it", wait(5) { josh.live.people.count == 1 && maria.live.people.count == 1 })
    if josh.live.people.count != 1 { print("     still there: \(josh.live.people.values.map(\.name))") }
    josh.live.stop()
    check("when the host stops, guests are told and keep their copy", wait(15) { maria.ended != nil } && fm.fileExists(atPath: temp.appendingPathComponent("Maria/\(maria.room ?? "")/room.json").path))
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
