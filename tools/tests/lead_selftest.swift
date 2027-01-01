// Tests Lead the team (TeamStatus, CrewOrders, Mission, LeadSession) on the Mac.
// Usage: tools/tests/run_lead_selftest.sh
import Foundation
import simd

var failed = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    print((ok ? "PASS  " : "FAIL  ") + name + (detail.isEmpty ? "" : "   [\(detail)]"))
    if !ok { failed += 1 }
}
func near(_ a: Double, _ b: Double, _ tolerance: Double = 1e-6) -> Bool { abs(a - b) <= tolerance }
func near(_ a: Float, _ b: Float, _ tolerance: Float = 1e-5) -> Bool { abs(a - b) <= tolerance }
func near(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ tolerance: Float = 1e-5) -> Bool { simd_distance(a, b) <= tolerance }
func near(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ tolerance: Float = 1e-5) -> Bool { simd_distance(a, b) <= tolerance }
func f(_ v: Double) -> String { String(format: "%.4f", v) }

func same(_ a: CrewUnderstood, _ b: CrewUnderstood) -> Bool {
    switch (a, b) {
    case (.orders(let x), .orders(let y)): return x == y
    case (.noSuchPlace(let x), .noSuchPlace(let y)): return x == y
    case (.noPlace, .noPlace): return true
    case (.which(let x), .which(let y)): return x == y
    case (.nothing, .nothing): return true
    default: return false
    }
}

func show(_ u: CrewUnderstood) -> String {
    switch u {
    case .orders(let list): return "orders(\(list))"
    case .noSuchPlace(let p): return "noSuchPlace(\(p))"
    case .noPlace: return "noPlace"
    case .which(let k): return "which(\(k))"
    case .nothing: return "nothing"
    }
}

// ---- 1. TeamStatus: SIMULATED dose limits and meter thresholds

check("dose: below 50% of limit is fine", TeamStatus.dose(0, of: 50) == .fine && TeamStatus.dose(24.99, of: 50) == .fine)
check("dose: exactly 50% of limit is careful", TeamStatus.dose(25, of: 50) == .careful)
check("dose: just under 80% of limit is careful", TeamStatus.dose(39.99, of: 50) == .careful)
check("dose: exactly 80% of limit is danger", TeamStatus.dose(40, of: 50) == .danger)
check("dose: over the limit is danger", TeamStatus.dose(55, of: 50) == .danger && TeamStatus.dose(150, of: 50) == .danger)

let shares: [(Double, TeamStatus)] = [
    (0.0, .fine), (0.499, .fine), (0.5, .careful), (0.799, .careful), (0.8, .danger), (1.0, .danger), (1.5, .danger)
]
let limits = [30.0, 50.0, 100.0]
var shareMismatch = ""
for (share, expected) in shares {
    for limit in limits {
        let got = TeamStatus.dose(share * limit, of: limit)
        if got != expected {
            shareMismatch = "share \(share) of \(limit): expected \(expected), got \(got)"
            break
        }
    }
    if !shareMismatch.isEmpty { break }
}
check("dose: same share gives the same answer for limits 30, 50 and 100", shareMismatch.isEmpty, shareMismatch)

check("used: stays in 0...1 across negative, partial, full and over-limit doses",
      near(TeamStatus.used(-5, of: 50), 0) &&
      near(TeamStatus.used(0, of: 50), 0) &&
      near(TeamStatus.used(25, of: 50), 0.5) &&
      near(TeamStatus.used(50, of: 50), 1) &&
      near(TeamStatus.used(80, of: 50), 1))
check("used: limit 0 gives 1", near(TeamStatus.used(0, of: 0), 1) && near(TeamStatus.used(10, of: 0), 1))

// DOE 10 CFR 835.2 thresholds in DoseWords: > 50 uSv/h medium (careful), > 1000 uSv/h high (danger)
check("meter: 0 and 50 uSv/h are fine", TeamStatus.meter(0) == .fine && TeamStatus.meter(50) == .fine)
check("meter: just over 50 uSv/h is careful", TeamStatus.meter(50.01) == .careful)
check("meter: 1000 uSv/h is careful", TeamStatus.meter(1000) == .careful)
check("meter: just over 1000 uSv/h is danger", TeamStatus.meter(1000.01) == .danger)

// ---- 2. CrewOrders: plain word matching and splitting

let places = [
    CrewPlace(kind: "Sofa", number: nil, spot: SIMD2(1, 0)),
    CrewPlace(kind: "Sink", number: nil, spot: SIMD2(2, 0)),
    CrewPlace(kind: "Chair", number: 1, spot: SIMD2(0, 1)),
    CrewPlace(kind: "Chair", number: 2, spot: SIMD2(0, 2)),
    CrewPlace(kind: "Chair", number: 3, spot: SIMD2(0, 3)),
    CrewPlace(kind: "Door", number: nil, spot: SIMD2(0, 0)),
    CrewPlace(kind: "Container", number: nil, spot: SIMD2(3, 0)),
]

func checkOrder(_ label: String, _ said: String, last: String? = nil, expects expected: CrewUnderstood) {
    let got = CrewWords.understand(said, places: places, last: last)
    let ok = same(got, expected)
    check("order (\(label)): \"\(said)\"", ok, ok ? "" : "expected \(show(expected)), got \(show(got))")
}

checkOrder("go", "go to the sofa", expects: .orders([.go("Sofa")]))
checkOrder("go synonym", "walk to the couch", expects: .orders([.go("Sofa")]))
checkOrder("go numbered", "go to chair 2", expects: .orders([.go("Chair 2")]))
checkOrder("go and measure", "go to the sink and measure it", expects: .orders([.go("Sink"), .measure("Sink")]))
checkOrder("measure right here", "measure right here", last: "Sink", expects: .orders([.measure(nil)]))
checkOrder("measure where you are", "take a reading where you are", last: "Sofa", expects: .orders([.measure(nil)]))
checkOrder("stop", "stop", expects: .orders([.stop]))
checkOrder("wait at place", "wait at the door", expects: .orders([.go("Door"), .stop]))
checkOrder("leave", "get out", expects: .orders([.leave]))
checkOrder("leave to door", "come back to the door", expects: .orders([.leave]))
checkOrder("report", "report", expects: .orders([.report]))
checkOrder("report dose", "what is your dose", expects: .orders([.report]))
checkOrder("follow path", "follow the path", expects: .orders([.follow]))
checkOrder("stick to line", "stick to the line I drew", expects: .orders([.follow]))
checkOrder("take source from place", "take the source from the sink", expects: .orders([.take("Sink")]))
checkOrder("take source numbered", "get the source from chair 3", expects: .orders([.take("Chair 3")]))
checkOrder("call out answer", "it's in the sofa", expects: .orders([.call("Sofa")]))
checkOrder("call out numbered", "it's in chair 1", expects: .orders([.call("Chair 1")]))
checkOrder("bring container", "bring the container to the sink", expects: .orders([.bring("Sink")]))
checkOrder("push container numbered", "push the container to chair 2", expects: .orders([.bring("Chair 2")]))
checkOrder("ideas", "what do you think?", expects: .orders([.ideas]))

checkOrder("unknown place", "go to the kitchen", expects: .noSuchPlace("kitchen"))
checkOrder("ambiguous chair", "go to the chair", expects: .which("Chair"))
checkOrder("nonsense", "do the thing", expects: .nothing)
checkOrder("gibberish", "purple bananas dancing", expects: .nothing)
checkOrder("negated order", "don't go to the sofa", expects: .nothing)

// Two people in one sentence through split(), and names in either case
let crew = ["Enrico", "Leona", "Richard"]
let twoParts = CrewWords.split("Enrico go to the sofa and Leona wait", crew: crew)
check("split: two people in one sentence",
      twoParts.count == 2 &&
      twoParts[0].who == ["Enrico"] &&
      same(CrewWords.understand(twoParts[0].words, places: places, last: nil), .orders([.go("Sofa")])) &&
      twoParts[1].who == ["Leona"] &&
      same(CrewWords.understand(twoParts[1].words, places: places, last: nil), .orders([.stop])),
      "\(twoParts)")

let lowerUpper = CrewWords.split("enrico go to the SOFA and LEONA report", crew: crew)
check("split + understand: names in lowercase and UPPERCASE",
      lowerUpper.count == 2 &&
      lowerUpper[0].who == ["Enrico"] &&
      same(CrewWords.understand(lowerUpper[0].words, places: places, last: nil), .orders([.go("Sofa")])) &&
      lowerUpper[1].who == ["Leona"] &&
      same(CrewWords.understand(lowerUpper[1].words, places: places, last: nil), .orders([.report])),
      "\(lowerUpper)")

let mixedCase = CrewWords.split("rIcHaRd bring the container to CHAIR 2", crew: crew)
check("split + understand: mixed-case crew name and uppercase place",
      mixedCase.count == 1 &&
      mixedCase[0].who == ["Richard"] &&
      same(CrewWords.understand(mixedCase[0].words, places: places, last: nil), .orders([.bring("Chair 2")])),
      "\(mixedCase)")

// The way people really talk (Dec 31: an order like this was answered with "Okay, that helps" and nobody moved)
func spoken(_ said: String, _ who: [String], _ expected: CrewUnderstood, order: Bool = true) {
    let parts = CrewWords.split(said, crew: crew)
    let got = parts.map { "\($0.who) \(show(CrewWords.understand($0.words, places: places, last: nil)))" }.joined(separator: "; ")
    check("spoken: \"\(said)\"", CrewWords.hasOrder(said, crew: crew) == order && parts.count == 1 && parts[0].who == who
          && same(CrewWords.understand(parts[0].words, places: places, last: nil), expected), got)
}
spoken("I want Enrico to walk to chair 1 and let me know if the readings are high", ["Enrico"], .orders([.go("Chair 1"), .measure("Chair 1")]))
spoken("Can you have Leona go to the sofa", ["Leona"], .orders([.go("Sofa")]))
spoken("I think Richard should bring the container to the sink", ["Richard"], .orders([.bring("Sink")]))
spoken("I don't want Enrico to go to the sofa", ["Enrico"], .nothing, order: false)
check("spoken: asking for the reading isn't tricky", !CrewWords.isTricky("I want Enrico to walk to chair 1 and let me know if the readings are high"))
check("spoken: a real condition is still tricky", CrewWords.isTricky("Leona go in if it is under 50"))
check("polite order without a name", CrewWords.asksPolitely("I want you to check the sofa") && CrewWords.asksPolitely("Let's go to the sink"))
check("an answer isn't an order", !CrewWords.hasOrder("It means the source is close to the sofa", crew: crew) && !CrewWords.asksPolitely("It means the source is close to the sofa"))
check("explaining the plan isn't an order", !CrewWords.hasOrder("Enrico goes to the sofa first", crew: crew))
check("a question is a question", CrewWords.isQuestion("Hey, what does this really mean") && !CrewWords.isQuestion("It means the source is close"))

// ---- 3. Mission & HiddenSource: SIMULATED inverse-square physics, wall shielding, container

let defaults = Mission()
check("Mission defaults: bringOut goal, surprise hiding (nil), 50 uSv limit",
      defaults.goal == .bringOut && defaults.hiding == nil && near(defaults.limit, 50.0),
      "goal=\(defaults.goal), hiding=\(String(describing: defaults.hiding)), limit=\(defaults.limit)")

// Open room, source at chest height (y = 1.0 m = HiddenSource.chest):
// rateAt1m = 1000 uSv/h, so d = 1 m -> 1000, d = 2 m -> 250, d = 4 m -> 62.5
let openRoom = RoomLayout()
let chestSource = HiddenSource(at: SIMD3(0, 1.0, 0), room: openRoom)
let r1 = chestSource.rate(at: SIMD2(1, 0))
let r2 = chestSource.rate(at: SIMD2(2, 0))
let r4 = chestSource.rate(at: SIMD2(4, 0))
check("HiddenSource: at 1 m chest height gives 1000 uSv/h", near(r1, 1000.0, 1e-4), f(r1))
check("HiddenSource: doubling 3D distance (1 m -> 2 m -> 4 m) gives a quarter each time",
      near(r2, 250.0, 1e-4) && near(r4, 62.5, 1e-4) && near(r2 / r1, 0.25, 1e-6) && near(r4 / r2, 0.25, 1e-6),
      "1m=\(f(r1)), 2m=\(f(r2)), 4m=\(f(r4))")

// Mind the height: source on the floor (y = 0), meter is at y = 1.0 m.
// Directly above at (0, 0): 3D d = 1 m -> 1000 uSv/h.
// At x = 1 m: 3D d = sqrt(2) m -> 500 uSv/h (proving vertical height is included).
// At x = sqrt(3) m: 3D d = sqrt(3 + 1) = 2 m -> 250 uSv/h (a quarter of 1000).
let floorSource = HiddenSource(at: SIMD3(0, 0.0, 0), room: openRoom)
let rfAbove = floorSource.rate(at: SIMD2(0, 0))
let rfHoriz1 = floorSource.rate(at: SIMD2(1, 0))
let rfDouble3D = floorSource.rate(at: SIMD2(Float(sqrt(3.0)), 0))
check("HiddenSource: height counts (floor source -> 1 m above = 1000, 1 m over = 500, 3D d=2 m = 250)",
      near(rfAbove, 1000.0, 1e-4) && near(rfHoriz1, 500.0, 1e-4) && near(rfDouble3D, 250.0, 1e-3),
      "above=\(f(rfAbove)), x=1:\(f(rfHoriz1)), d3D=2:\(f(rfDouble3D))")

// Mind the minimum distance: RadiationPhysics.minDistance = 0.3 m -> max rate = 1000 / 0.09 = 11111.1111 uSv/h
let maxExpected = 1000.0 / (0.3 * 0.3)
let r0 = chestSource.rate(at: SIMD2(0, 0))
let r01 = chestSource.rate(at: SIMD2(0.1, 0))
let r03 = chestSource.rate(at: SIMD2(0.3, 0))
let r06 = chestSource.rate(at: SIMD2(0.6, 0))
check("HiddenSource: closer than minDistance (0.3 m) clamps to 0.3 m; doubling 0.3 m -> 0.6 m gives a quarter",
      near(r0, maxExpected, 1e-3) && near(r01, maxExpected, 1e-3) && near(r03, maxExpected, 1e-3) && near(r06 / r03, 0.25, 1e-5),
      "0m=\(f(r0)), 0.1m=\(f(r01)), 0.3m=\(f(r03)), 0.6m=\(f(r06))")

// Wall between lowers rate by the wall assumption:
// Hand calculation from RoomLayout.swift / NIST ordinary concrete:
// mu = 0.0788 cm^2/g * 2.300 g/cm^3 * 100 cm/m = 18.124 /m; thickness = 0.10 m -> exp(-1.8124)
let expectedWallTransmission = exp(-18.124 * 0.10)
var walledRoom = RoomLayout()
walledRoom.walls = [Segment2D(a: SIMD2(1, -5), b: SIMD2(1, 5))]
let walledSource = HiddenSource(at: SIMD3(0, 1.0, 0), room: walledRoom)
let rSameSide = walledSource.rate(at: SIMD2(-2, 0))      // d = 2 m, 0 walls -> 250
let rAcrossWall = walledSource.rate(at: SIMD2(2, 0))     // d = 2 m, 1 wall  -> 250 * exp(-1.8124)
check("HiddenSource: wall between lowers rate by wall assumption exp(-1.8124)",
      near(rSameSide, 250.0, 1e-4) &&
      near(rAcrossWall, 250.0 * expectedWallTransmission, 1e-4) &&
      near(rAcrossWall / rSameSide, WallAssumption.transmissionPerWall, 1e-6),
      "open=\(f(rSameSide)), walled=\(f(rAcrossWall)), expected=\(f(250.0 * expectedWallTransmission))")

// Shut container gives 0 everywhere
var shutSource = chestSource
shutSource.isShut = true
check("HiddenSource: shut container gives 0",
      shutSource.rate(at: SIMD2(0, 0)) == 0 && shutSource.rate(at: SIMD2(1, 0)) == 0,
      "at 0m=\(shutSource.rate(at: SIMD2(0, 0))), at 1m=\(shutSource.rate(at: SIMD2(1, 0)))")

// ---- 4. LeadSession: frame(at:), cut(at:), save / saved / load

let emptySession = LeadSession()
check("LeadSession: frame(at:) on empty session is nil", emptySession.frame(at: 0) == nil)

func makePerson(at: SIMD2<Float>, walked: Float, dose: Double, reaching: SIMD3<Float>? = nil) -> LeadSession.Person {
    LeadSession.Person(at: at, facing: SIMD2(1, 0), walked: walked, dose: dose, reaching: reaching,
                       isCarrying: false, isPushing: false, isOut: false, isGone: false)
}

var session = LeadSession()
session.date = Date(timeIntervalSince1970: 1_700_000_100)
session.title = "Kitchen drill"
session.limit = 30.0
session.answer = "Sink"
session.goal = .find
session.orders = 5; session.named = 4; session.unclear = 1; session.questions = 2; session.answered = 2
session.meterDied = 2.5
session.frames = [
    LeadSession.Frame(t: 1.0, people: [makePerson(at: SIMD2(0, 0), walked: 0, dose: 1, reaching: SIMD3(0, 1, 0))],
                      source: SIMD3(1, 0, 0), isShut: false, container: SIMD2(5, 0)),
    LeadSession.Frame(t: 2.0, people: [makePerson(at: SIMD2(2, 4), walked: 4, dose: 3, reaching: SIMD3(2, 1, 4))],
                      source: SIMD3(1, 1, 0), isShut: false, container: SIMD2(5, 2)),
    LeadSession.Frame(t: 3.0, people: [makePerson(at: SIMD2(4, 4), walked: 6, dose: 5, reaching: nil)],
                      source: SIMD3(3, 1, 0), isShut: true, container: SIMD2(5, 4)),
]
session.lines = [
    LeadSession.Line(t: 1.0, who: "You", text: "Enrico go to the sink"),
    LeadSession.Line(t: 2.0, who: "Enrico", text: "On my way"),
    LeadSession.Line(t: 3.0, who: "Enrico", text: "Reading is high"),
]
session.readings = [
    LeadSession.Reading(t: 1.5, at: SIMD2(1, 2), rate: 40),
    LeadSession.Reading(t: 2.0, at: SIMD2(2, 4), rate: 120),
    LeadSession.Reading(t: 2.8, at: SIMD2(3.5, 4), rate: 400),
]
session.moments = [
    LeadSession.Moment(t: 1.2, kind: .good, what: "Named Enrico clearly", thinking: "Good habit", note: "Keep it up"),
    LeadSession.Moment(t: 2.0, kind: .app, what: "Dose passed 50%"),
    LeadSession.Moment(t: 2.9, kind: .talk, what: "Sent too close"),
]

// frame(at:) at exact frame times
if let f1 = session.frame(at: 1.0), let f2 = session.frame(at: 2.0), let f3 = session.frame(at: 3.0) {
    check("frame(at:) at exact frames",
          near(f1.people[0].at, SIMD2(0, 0)) && near(f1.people[0].walked, 0) && near(f1.source, SIMD3(1, 0, 0)) && near(f1.container, SIMD2(5, 0)) &&
          near(f2.people[0].at, SIMD2(2, 4)) && near(f2.people[0].walked, 4) && near(f2.source, SIMD3(1, 1, 0)) && near(f2.container, SIMD2(5, 2)) &&
          near(f3.people[0].at, SIMD2(4, 4)) && near(f3.people[0].walked, 6) && near(f3.source, SIMD3(3, 1, 0)) && near(f3.container, SIMD2(5, 4)) && f3.isShut)
} else {
    check("frame(at:) at exact frames", false, "returned nil")
}

// frame(at:) between frames (halfway between t=1 and t=2, and quarter between t=2 and t=3)
if let fMid = session.frame(at: 1.5), let fQtr = session.frame(at: 2.25) {
    check("frame(at:) between frames interpolates position, walked, reaching, source, container",
          near(fMid.people[0].at, SIMD2(1, 2)) &&
          near(fMid.people[0].walked, 2) &&
          fMid.people[0].reaching.map({ near($0, SIMD3(1, 1, 2)) }) == true &&
          near(fMid.source, SIMD3(1, 0.5, 0)) &&
          near(fMid.container, SIMD2(5, 1)) &&
          near(fQtr.people[0].at, SIMD2(2.5, 4)) &&
          near(fQtr.people[0].walked, 4.5) &&
          near(fQtr.source, SIMD3(1.5, 1, 0)) &&
          near(fQtr.container, SIMD2(5, 2.5)),
          "mid=\(fMid.people[0].at), qtr=\(fQtr.people[0].at)")
} else {
    check("frame(at:) between frames", false, "returned nil")
}

// frame(at:) before first frame and after last frame
if let fBefore = session.frame(at: -1.0), let fAfter = session.frame(at: 99.0) {
    check("frame(at:) before first frame holds first frame",
          near(fBefore.people[0].at, SIMD2(0, 0)) && near(fBefore.source, SIMD3(1, 0, 0)) && near(fBefore.container, SIMD2(5, 0)))
    check("frame(at:) after last frame holds last frame",
          near(fAfter.people[0].at, SIMD2(4, 4)) && near(fAfter.source, SIMD3(3, 1, 0)) && near(fAfter.container, SIMD2(5, 4)) && fAfter.isShut)
} else {
    check("frame(at:) before/after frames", false, "returned nil")
}

// cut(at:) keeps everything at or before t and drops everything after
let cutAt2 = session.cut(at: 2.0)
check("cut(at:) keeps only frames, lines, readings, moments at or before t",
      cutAt2.frames.map(\.t) == [1.0, 2.0] &&
      cutAt2.lines.map(\.t) == [1.0, 2.0] &&
      cutAt2.readings.map(\.t) == [1.5, 2.0] &&
      cutAt2.moments.map(\.t) == [1.2, 2.0] &&
      near(cutAt2.length, 2.0),
      "frames=\(cutAt2.frames.map(\.t)), lines=\(cutAt2.lines.map(\.t)), readings=\(cutAt2.readings.map(\.t)), moments=\(cutAt2.moments.map(\.t))")
check("cut(at:) clears meterDied when it happened after t, keeps it when before t",
      cutAt2.meterDied == nil && session.cut(at: 2.6).meterDied == 2.5,
      "at 2.0=\(String(describing: cutAt2.meterDied)), at 2.6=\(String(describing: session.cut(at: 2.6).meterDied))")

// save, saved and load round-trip using a temporary folder that we delete afterwards
let fm = FileManager.default
let tempRoot = fm.temporaryDirectory.appendingPathComponent("lead_selftest_\(UUID().uuidString)")
let tempScan = tempRoot.appendingPathComponent("scan")
let appSupportRoundDir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("LeadRounds/\(tempScan.pathComponents.suffix(2).joined(separator: "_"))")

try? fm.createDirectory(at: tempScan, withIntermediateDirectories: true)
defer {
    try? fm.removeItem(at: tempRoot)
    try? fm.removeItem(at: appSupportRoundDir)
}

var newerSession = session
newerSession.date = Date(timeIntervalSince1970: 1_700_000_200)
newerSession.title = "Second try"

session.save(for: tempScan)
newerSession.save(for: tempScan)

let savedURLs = LeadSession.saved(for: tempScan)
check("save + saved: finds both rounds, newest first",
      savedURLs.count == 2 &&
      savedURLs[0].lastPathComponent == "1700000200.json" &&
      savedURLs[1].lastPathComponent == "1700000100.json",
      savedURLs.map(\.lastPathComponent).joined(separator: ", "))

if let loaded = savedURLs.last.flatMap(LeadSession.load) {
    let sameMeta = loaded.title == session.title &&
        near(loaded.limit, session.limit) &&
        loaded.answer == session.answer &&
        loaded.goal == session.goal &&
        loaded.orders == session.orders &&
        loaded.named == session.named &&
        loaded.unclear == session.unclear &&
        loaded.questions == session.questions &&
        loaded.answered == session.answered &&
        loaded.meterDied == session.meterDied &&
        near(loaded.date.timeIntervalSince1970, session.date.timeIntervalSince1970, 1e-3)
    let sameData = loaded.frames.count == session.frames.count &&
        loaded.lines.count == session.lines.count &&
        loaded.readings.count == session.readings.count &&
        loaded.moments.count == session.moments.count &&
        near(loaded.frames[1].people[0].at, session.frames[1].people[0].at) &&
        near(loaded.frames[1].source, session.frames[1].source) &&
        loaded.frames[2].isShut == session.frames[2].isShut &&
        loaded.lines[0].text == session.lines[0].text &&
        near(loaded.readings[1].rate, session.readings[1].rate) &&
        loaded.moments[0].kind == .good &&
        loaded.moments[0].note == "Keep it up"
    check("load: gives the same round back", sameMeta && sameData)
} else {
    check("load: gives the same round back", false, "load returned nil")
}

// What the AI gets to know
do {
    let places = [CrewPlace(kind: "Door", number: nil, spot: [0, 0]), CrewPlace(kind: "Sofa", number: nil, spot: [4, 0]), CrewPlace(kind: "Table", number: 1, spot: [5, 0]), CrewPlace(kind: "Oven", number: nil, spot: [9, 9]), CrewPlace(kind: "Container", number: nil, spot: [1, 0])]
    let team = [TeamFacts.Member(name: "Enrico", at: [4.2, 0], doing: "waiting", dose: 20, isOut: false), TeamFacts.Member(name: "Leona", at: [0, 0], doing: "waiting", dose: 0, isOut: true)]
    let empty = TeamFacts.lines(team, readings: [], places: places, limit: 50).joined(separator: "\n")
    check("facts: who is where, and their dose", empty.contains("Enrico: by the sofa, waiting. Dose 20 of 50 µSv.") && empty.contains("Leona: out of the room"), empty)
    check("facts: nothing measured yet is said", empty.contains("No readings yet.") && empty.contains("Beside it: Table 1"), empty)
    let read = TeamFacts.lines(team, readings: [.init(t: 0, at: [4, 0.5], rate: 300), .init(t: 1, at: [4, 0.2], rate: 1500)], places: places, limit: 50).joined(separator: "\n")
    check("facts: the highest reading near a thing, with the time each has left", read.contains("only walked past, highest 1,500, high, time until the limit there: Enrico about a minute, Leona about 2 minutes."), read)
    check("facts: only what's far from every reading is unmeasured", read.contains("from Enrico, not read. Beside it: nothing"), read)
    let stops = [TeamFacts.Stop(names: ["Sofa", "Table 1"], at: [4, 0.5], rate: 322), TeamFacts.Stop(names: ["Oven"], at: [8, 8], rate: 159)]
    let two = TeamFacts.lines(team, readings: [.init(t: 0, at: [4, 0.5], rate: 322), .init(t: 1, at: [8.5, 8.5], rate: 159)], stops: stops, places: places, limit: 50).joined(separator: "\n")
    check("facts: the newest reading has its own time, the highest keeps its own place", two.contains("newest reading: 159 µSv/h at the oven, medium. Time until the limit when standing there: Enrico about 11 minutes") && two.contains("HIGHEST place he stopped at so far: the sofa and table 1, 322"), two)
    check("facts: what he stopped for isn't called unmeasured or listed twice", !two.contains("not read") && !two.contains("walked past"), two)
    // The map, in the real room of Dec 31. You come in looking along +x, so +z is on your right
    let real = [("Door", nil, -3.8, -0.5), ("Cabinet", 4, 0.7, -3.2), ("Cabinet", 5, 1.7, 0.6), ("Stool", nil, 2.2, -0.5), ("Table", 3, 1.4, -0.2), ("Storage unit", nil, -4.1, -2.3), ("Container", nil, -3.8, -1.3)].map { CrewPlace(kind: $0.0, number: $0.1, spot: [Float($0.2), Float($0.3)]) }
    let wall = [Segment2D(a: [-3.8, -4], b: [-3.8, 4]), Segment2D(a: [-3.8, 4], b: [3, 4])]
    let map = TeamFacts.map(real, from: [1.1, 0.2], walls: wall) { $0 == "Stool" ? "read 159" : "not read" }.joined(separator: "\n")
    check("map: how far in, which side, how far from the door and Enrico, what's beside it", map.contains("Cabinet 5: 1.1 right, 5.5 in, 5.6 from door, 0.7 from Enrico, not read. Beside it: Table 3, Stool"), map)
    check("map: left of the door, and behind it", map.contains("Cabinet 4: 2.7 left, 4.5 in") && map.contains("Storage unit: 1.8 left, 0.3 behind the door"), map)
    check("map: what was read is marked, door and container aren't things to measure", map.contains("from Enrico, read 159. Beside it") && !map.contains("\nContainer") && !map.contains("\nDoor"), map)
    check("map: the size of the room", map.hasPrefix("MAP, seen from the door looking in, in meters. Left side goes to 2.7, right side to 1.1, the far end is 6.0 in."), map)
    check("map: looks into the room from any wall, also without walls", TeamFacts.inward(from: [0, 0], things: [[1, -5]], walls: [Segment2D(a: [-2, 0], b: [2, 0])]) == [0, -1] && TeamFacts.inward(from: [0, 0], things: [[0, 3]], walls: []) == [0, 1])
    check("time: over the limit, seconds, hours", TeamFacts.time(left: 0, at: 10) == "none" && TeamFacts.time(left: 5, at: 1000) == "18 seconds" && TeamFacts.time(left: 50, at: 1) == "hours")
    check("AI order: the final answer", CrewWords.orders([("call", "sofa")], places: places) == [.call("Sofa")] && CrewWords.orders([("call", nil)], places: places) == nil)

    let single = TeamFacts.lines([], readings: [], stops: [.init(names: ["Sofa"], at: [0, 0], rate: 2.9)], places: places, limit: 50).joined(separator: " ")
    check("facts: one reading is never called the highest", single.contains("only reading so far") && !single.contains("HIGHEST"), single)

    // "Closer to the wall" got the same spot measured twice (Joshua's round, Dec 31)
    func spotFacts(_ at: SIMD2<Float>, _ names: [String]) -> String { TeamFacts.lines([.init(name: "Enrico", at: at, doing: "waiting", dose: 0, isOut: false)], readings: [], stops: [.init(names: names, at: [1.1, 0.2], rate: 52)], places: real, limit: 50).joined(separator: "\n") }
    let same = spotFacts([1.1, 0.2], ["Cabinet 5"]), moved = spotFacts([0.5, -2.5], ["Cabinet 5"]), done = spotFacts([1.1, 0.2], ["Cabinet 4", "Cabinet 5", "Stool", "Table 3", "Storage unit"])
    check("facts: his spot is measured already, and where he can go instead, closest first", same.contains("measuring here again gives the same number") && same.contains("hasn't stopped at yet: Table 3, Stool, Cabinet 4, Storage unit."), same)
    check("facts: somewhere else, a new reading is worth it", !moved.contains("measuring here again") && moved.contains("hasn't stopped at yet: Cabinet 4,"), moved)
    check("facts: everything read is said", done.contains("He has read every place he can get to."), done)

    // 3-layer snapshot: walls (including wall-mounted TV), live moved container, blocked places, segment hot-zone path, size tags, non-first Enrico, and per-line cross-round memory
    var walledRoom = RoomLayout()
    walledRoom.walls = [Segment2D(a: [2, -2], b: [2, 2]), Segment2D(a: [-2, 2], b: [2, 2])]
    let wPlaces = [
        CrewPlace(kind: "Door", number: nil, spot: [0, 0]),
        CrewPlace(kind: "Desk", number: nil, spot: [1.5, 0]),
        CrewPlace(kind: "Television", number: nil, spot: [1.5, 2.0]),       // centered right on the north wall
        CrewPlace(kind: "Shelf", number: nil, spot: [2.5, 0]),              // across the east wall
        CrewPlace(kind: "Cabinet", number: 1, spot: [4, 1]),
        CrewPlace(kind: "Container", number: nil, spot: [0.5, 0])
    ]
    let bp = TeamFacts.Blueprint(places: wPlaces, room: walledRoom, blocked: ["Cabinet 1"], sizes: ["Shelf": "large"])
    var movedPlaces = wPlaces
    movedPlaces[5] = CrewPlace(kind: "Container", number: nil, spot: [3.2, 0])   // Richard pushed the container
    let swappedTeam = [
        TeamFacts.Member(name: "Leona", at: [3.1, 0], doing: "waiting", dose: 0, isOut: false),
        TeamFacts.Member(name: "Enrico", at: [1.2, 0], doing: "waiting", dose: 5, isOut: false)
    ]
    let state = TeamFacts.RoundState(
        team: swappedTeam,
        places: movedPlaces,
        readings: [.init(t: 1, at: [1.5, 0], rate: 250), .init(t: 2, at: [2.0, 0.5], rate: 5000)],
        stops: [.init(names: ["Desk"], at: [1.5, 0], rate: 250)],
        empty: ["Desk"], noWay: ["Cabinet 1"],
        path: [[0, 0], [4, 1]],                                             // 5000 reading is halfway along segment, far from endpoints
        containerNear: "the shelf", containerShut: false, meterDead: false, spokenTo: "Enrico",
        habits: ["Keep Leona by the door until we find it", "Never skip the back wall"],
        recentRounds: ["Round 1 (Find): succeeded"], limit: 50
    )
    let full = TeamFacts.lines(blueprint: bp, state: state).joined(separator: "\n")
    check("blueprint: wall between Enrico and Shelf is flagged, and Shelf is across a wall from Desk",
          full.contains("Shelf:") && full.contains("large") && full.contains("behind wall from Enrico") && full.contains("Across a wall: Desk") && !full.contains("Beside it: Desk"), full)
    check("blueprint: wall-mounted TV is NOT falsely behind its own wall",
          full.contains("Television:") && !full.components(separatedBy: "\n").first(where: { $0.hasPrefix("Television:") })!.contains("behind wall"), full)
    check("live state: moved container position is used for teammate location",
          full.contains("Leona: by the container, waiting."), full)
    check("blueprint: pre-computed blocked spot is marked on map and in blocked list",
          full.contains("Cabinet 1:") && full.contains("can't walk up to it") && full.contains("No room to walk up to: Cabinet 1."), full)
    check("round state: drawn path detects hot reading halfway along segment",
          full.contains("The leader drew a path from the door to cabinet 1. Passes near a known high reading (5,000 µSv/h)."), full)
    check("round state: memory notes are emitted on separate lines and medium stop keeps time-to-limit",
          full.contains("Remembered habit from earlier rounds: Keep Leona by the door until we find it.\nRemembered habit from earlier rounds: Never skip the back wall.\nEarlier round: Round 1 (Find): succeeded.") &&
          full.contains("0.3 from Enrico, read 250, medium, time until the limit there:"), full)

    // Layer 3: TeamMemory JSON persistence, separate habits vs round summaries, dedupe, and cap
    let roomA = URL(fileURLWithPath: "/Scans/scan_A"), roomB = URL(fileURLWithPath: "/Scans/scan_B")
    check("memory: a room's versions and drafts share its file, another room's v1 doesn't",
          TeamMemory.file(for: roomA) == TeamMemory.file(for: roomA.appendingPathComponent("versions/v1")) &&
          TeamMemory.file(for: roomA) == TeamMemory.file(for: roomA.appendingPathComponent("drafts/d1")) &&
          TeamMemory.file(for: roomA.appendingPathComponent("versions/v1")) != TeamMemory.file(for: roomB.appendingPathComponent("versions/v1")))
    let memURL = tempRoot.appendingPathComponent("LeadMemory/room1.json")
    var mem = TeamMemory.load(from: memURL)
    check("memory: missing file starts empty", mem.rounds == 0 && mem.habits.isEmpty && mem.recentRounds.isEmpty)
    mem.remember("Keep Leona by the door")
    mem.remember("empty"); mem.remember("None")                                     // placeholders ignored
    for i in 1...10 { mem.recordRound(goal: "Find & bring out", found: true, ended: false, overLimit: [], highestDose: ("Leona", Double(20 + i)), limit: 50) }
    mem.remember("  keep leona by the door  ")                                      // case-insensitive dedupe
    mem.save(to: memURL)
    let reloaded = TeamMemory.load(from: memURL)
    check("memory: saves/loads JSON, 10 rounds don't evict habits, rounds capped at maxRounds",
          reloaded == mem && reloaded.rounds == 10 && reloaded.habits == ["keep leona by the door"] &&
          reloaded.recentRounds.count == TeamMemory.maxRounds && reloaded.recentRounds.last!.contains("Round 10 (Find & bring out): succeeded, max dose Leona 30/50 µSv"), "\(reloaded)")
}

// Clean up temporary folders before exit
try? fm.removeItem(at: tempRoot)
try? fm.removeItem(at: appSupportRoundDir)
check("cleanup: temporary save folders deleted",
      !fm.fileExists(atPath: tempRoot.path) && !fm.fileExists(atPath: appSupportRoundDir.path))

print(failed == 0 ? "\nALL PASS" : "\n\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
