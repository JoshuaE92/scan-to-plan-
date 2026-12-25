// Mac self-test for the robot survey: tools/tests/run_robot_selftest.sh
import Foundation
import simd

var failed = 0
func check(_ what: String, _ ok: Bool, _ detail: String = "") { print(ok ? "PASS" : "FAIL", what, detail); if !ok { failed += 1 } }

let survey = try RobotSurvey(folder: URL(fileURLWithPath: "app/RoomPlanSimple/Resources/RobotSurveys/LUNL"))
// The original file, read here a second time so the converter is checked against the source and not against itself
let raw = try String(contentsOfFile: "data/manchester/lunl/LUNL_radiation_data.txt", encoding: .utf8).split(whereSeparator: \.isNewline).dropFirst()
    .map { $0.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces))! } }

check("every reading is there", raw.count == 403 && survey.readings.count == raw.count)
check("counts are untouched", zip(raw, survey.readings).allSatisfy { Int($0[4]) == $1.counts })
check("(x, y, z) became (x, z, -y)", zip(raw, survey.readings).allSatisfy { simd_distance($1.position, SIMD3(Float($0[1]), Float($0[3]), Float(-$0[2]))) < 0.001 })
check("time starts at 0, in seconds", survey.readings[0].timestamp == 0 && abs(survey.duration - 403.4) < 0.1, "\(survey.duration)")

let flat = survey.readings.map { SIMD2($0.position.x, $0.position.z) }
let blockers = survey.layout.wallSegmentsWithDoorways()
check("the drive never crosses a wall (the doorway is open)", !zip(flat, flat.dropFirst()).contains { a, b in blockers.contains { RoomLayout.intersection(a, b, $0.a, $0.b) != nil } })
check("the drive never enters the object", !flat.contains { p in survey.layout.objects.contains { $0.contains(p) } })
check("one doorway, one object", survey.layout.passages.count == 1 && survey.layout.objects.count == 1)

let g = survey.heatMap(from: survey.readings)!
let top = g.values.indices.filter { g.inside[$0] }.max { g.values[$0] < g.values[$1] }!
let hot = survey.readings.max { $0.counts < $1.counts }!
let spot = g.cellCenter(col: top % g.width, row: top / g.width)
check("the map is hottest where the robot read the most", simd_distance(spot, SIMD2(hot.position.x, hot.position.z)) < 0.3, "\(spot)")
check("the unit is counts, not dose", g.unit == "counts per second")
check("no color inside the object", !g.inside.indices.contains { i in g.inside[i] && survey.layout.objects.contains { $0.contains(g.cellCenter(col: i % g.width, row: i / g.width)) } })
let cells = { (n: Int) in survey.heatMap(from: Array(survey.readings.prefix(n)))!.inside.filter { $0 }.count }
check("the replay fills in as it goes", cells(20) < cells(150) && cells(150) < cells(403), "\(cells(20)), \(cells(150)), \(cells(403)) cells")

check("replay: count at the start, middle and end", survey.count(at: 0) == 1 && survey.count(at: 200) == raw.firstIndex { ($0[0] - raw.first![0]) / 1e9 > 200 }! && survey.count(at: 9999) == 403)
check("replay: the robot is where it was at each reading", survey.readings.allSatisfy { simd_distance(survey.position(at: $0.timestamp), $0.position) < 0.001 })
check("replay: before and after the drive it stays at the ends", survey.position(at: -5) == survey.readings[0].position && survey.position(at: 9999) == survey.readings[402].position)

// The next drone. Checked against the readings and walls directly, not against the code's own answers
let sameBattery = Float(survey.duration)
let flight = NextFlight(survey: survey, readings: survey.readings, battery: sameBattery)!
let open = flight.floor.indices.filter { flight.floor[$0] }
/// Written again here on purpose: close enough, and no wall or object in between
func canMeasure(_ p: SIMD2<Float>, _ c: SIMD2<Float>, _ s: RobotSurvey, _ walls: [Segment2D]) -> Bool {
    simd_distance(p, c) <= 0.5 && !walls.contains { RoomLayout.intersection(p, c, $0.a, $0.b) != nil }
        && !(1..<5).contains { k in s.layout.objects.contains { $0.contains(p + (c - p) * Float(k) / 5) } }
}
let seconds = open.map { i in flat.filter { canMeasure($0, flight.center(i), survey, blockers) }.count }      // one reading a second
let atStart = flight.knowledge(at: 0), atEnd = flight.knowledge(at: flight.duration)
check("unknown: never / quick look / well match the readings", zip(open, seconds).allSatisfy { i, n in atStart[i] == (n == 0 ? .never : n < 10 ? .quickLook : .enough) },
      [NextFlight.Knowledge.never, .quickLook, .enough].map { String(format: "%.0f%%", NextFlight.share(atStart, $0) * 100) }.joined(separator: " / "))
check("unknown: never measured = what the heat map leaves empty", open.allSatisfy { (atStart[$0] == .never) == !g.inside[$0] })
for minutes in [1, 2, 3, 5, 6.72, 10, 15] as [Float] {
    let f = NextFlight(survey: survey, readings: survey.readings, battery: minutes * 60)!
    let track = (0...3000).map { f.place(at: f.duration * Float($0) / 3000).position }
    let a = f.knowledge(at: 0), b = f.knowledge(at: f.duration / 2), c = f.knowledge(at: f.duration)
    let distance = zip(track, track.dropFirst()).reduce(Float(0)) { $0 + simd_distance($1.0, $1.1) }
    let ok = [f.duration <= f.battery * 0.8 + 0.01,                                                        // home before the reserve
              simd_distance(track[0], track[3000]) < 0.01,                                                 // back where it started
              !zip(track, track.dropFirst()).contains { p, q in blockers.contains { RoomLayout.intersection(p, q, $0.a, $0.b) != nil } },
              !track.contains { p in survey.layout.objects.contains { $0.contains(p) } },
              f.stops.allSatisfy { s in track.contains { simd_distance($0, s.position) < 0.02 } },         // goes to every stop
              abs(distance / 0.09 + f.stops.reduce(0) { $0 + $1.seconds } - f.duration) < 2,               // the clock adds up
              open.allSatisfy { a[$0]!.rawValue <= b[$0]!.rawValue && b[$0]!.rawValue <= c[$0]!.rawValue },  // never knows less
              f.stopsDone(at: 0) == 0 && f.stopsDone(at: f.duration) == f.stops.count,
              track.allSatisfy { p in blockers.allSatisfy { NextFlight.distance(p, $0.a, $0.b) >= 0.2 } && survey.layout.objects.allSatisfy { NextFlight.distance(p, to: $0) >= 0.2 } },   // keeps its distance
              {   // what it says it measured, recounted from where it flew
                  let every = f.duration / 3000
                  let wrong = open.filter { i in
                      let extra = Float(track.filter { canMeasure($0, f.center(i), survey, blockers) }.count) * every, total = Float(seconds[open.firstIndex(of: i)!]) + extra
                      return abs(total - 10) > 1.2 && total > 0.6 && (total >= 10) != (c[i] == .enough)
                  }
                  return wrong.isEmpty
              }()]
    check("flight on \(minutes) min", ok.allSatisfy { $0 }, "\(f.stops.count) stops, \(f.later.count) left, enough \(Int(NextFlight.share(a, .enough) * 100))% -> \(Int(NextFlight.share(c, .enough) * 100))% \(ok.allSatisfy { $0 } ? "" : "\(ok)")")
}
check("flight: hovering gives every stop its 10 seconds", flight.stops.allSatisfy { s in open.filter { simd_distance(flight.center($0), s.position) < 0.05 }.allSatisfy { atEnd[$0] == .enough } })
let second = NextFlight(survey: survey, readings: survey.readings, battery: sameBattery, after: flight)!
check("second flight starts from what the first would know, and takes no second photo", second.knowledge(at: 0) == atEnd
      && !(second.stops + second.later).contains { if case .photo = $0.reason { return true } else { return false } })
let photo = (flight.stops + flight.later).first { if case .photo = $0.reason { return true } else { return false } }!
check("the photo is taken on the side with the highest readings", simd_distance(photo.position, spot) < 0.6 && photo.isBesideHot, "\(photo.position)")
check("no battery: no stops, no crash", NextFlight(survey: survey, readings: survey.readings, battery: 0)!.stops.isEmpty)
check("no readings: no plan", NextFlight(survey: survey, readings: [], battery: 300) == nil)

// Made-up rooms, for what the real one can't show
func room(_ name: String, _ w: Float, _ d: Float, walls extra: [(SIMD2<Float>, SIMD2<Float>)] = [], objects: [(SIMD2<Float>, SIMD2<Float>)] = [], readings: [(Double, Float, Float, Int)]) throws -> RobotSurvey {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("robot-test-\(ProcessInfo.processInfo.processIdentifier)-\(name)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let outer: [(SIMD2<Float>, SIMD2<Float>)] = [([0, 0], [w, 0]), ([w, 0], [w, d]), ([w, d], [0, d]), ([0, d], [0, 0])]
    func box(_ c: SIMD2<Float>, _ along: SIMD2<Float>, _ size: [Float]) -> [String: Any] {
        ["transform": [along.x, 0, along.y, 0, 0, 1, 0, 0, -along.y, 0, along.x, 0, c.x, 1, c.y, 1], "dimensions": size]
    }
    let json: [String: Any] = ["walls": (outer + extra).map { box(($0.0 + $0.1) / 2, simd_normalize($0.1 - $0.0), [simd_distance($0.0, $0.1), 2.5, 0]) },
                               "objects": objects.map { box($0.0, [1, 0], [$0.1.x, 1, $0.1.y]) },
                               "floors": [["transform": [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1], "dimensions": [w, d, 0], "polygonCorners": [[0, 0, 0], [w, 0, 0], [w, 0, d], [0, 0, d]]]]]
    try JSONSerialization.data(withJSONObject: json).write(to: folder.appendingPathComponent("room.json"))
    try #"{"title":"t","source":"t","url":"t","unit":"counts per second","wall_height_assumed_m":2.5,"object_height_assumed_m":1}"#.write(to: folder.appendingPathComponent("survey.json"), atomically: true, encoding: .utf8)
    try (["timestamp,x,y,z,counts"] + readings.map { "\($0.0),\($0.1),0.39,\($0.2),\($0.3)" }).joined(separator: "\n").write(to: folder.appendingPathComponent("readings.csv"), atomically: true, encoding: .utf8)
    return try RobotSurvey(folder: folder)
}

// 1. An empty room: every way is a straight line, so the best plan can be found here by trying everything
let corner = (0..<5).map { (Double($0), Float(0.5), Float(0.5), 1) }
let empty = try room("empty", 3, 2, readings: corner)
var matched = true, compared = 0
for battery in [40, 60, 80, 100, 120, 150] as [Float] {
    let f = NextFlight(survey: empty, readings: empty.readings, battery: battery)!, options = f.stops + f.later, home = f.path[0]
    guard options.count <= 12 else { matched = false; break }
    var best: Float = 0
    func go(_ at: SIMD2<Float>, _ used: Set<Int>, _ t: Float, _ worth: Float) {
        if t + simd_distance(at, home) / 0.09 > battery * 0.8 + 0.001 { return }
        best = max(best, worth)
        for i in options.indices where !used.contains(i) { go(options[i].position, used.union([i]), t + simd_distance(at, options[i].position) / 0.09 + 10, worth + options[i].worth) }
    }
    go(home, [], 0, 0)
    compared += 1
    if abs(best - f.stops.reduce(0) { $0 + $1.worth }) > 0.001 { matched = false; print("   ", battery, best, f.stops.reduce(0) { $0 + $1.worth }) }
}
check("plan: as good as trying every order of every set", matched && compared == 6)
do {
    let f = NextFlight(survey: empty, readings: empty.readings, battery: 600)!, unknown = f.floor.indices.filter { f.floor[$0] && f.knowledge(at: 0)[$0] == .never }
    let most = f.floor.indices.filter { let c = f.center($0); return min(c.x, 3 - c.x, c.y, 2 - c.y) >= 0.25 }.map { p in unknown.filter { simd_distance(f.center(p), f.center($0)) <= 0.5 }.count }.max()!
    let first = (f.stops + f.later).map { if case let .floor(never, _) = $0.reason { return never } else { return 0 } }.max()!
    check("plan: the biggest stop fixes as much as any place could", abs(first - Double(most) * 0.01) < 0.011, "\(first) m2 of \(Double(most) * 0.01)")
    check("plan: a long battery gets used", f.later.isEmpty && NextFlight(survey: empty, readings: empty.readings, battery: 600, after: f)!.stops.isEmpty)
}

// 2. Two rooms with a closed wall between them. The robot ends against that wall, behind an object
let along = (0..<60).map { (Double($0), Float(2.85), Float(0.3) + Float($0) * 0.03, 1) } + [(60, Float(2.85), Float(2.05), 1)]
let split = try room("split", 6, 4, walls: [([3, 0], [3, 4])], objects: [([2.5, 2], [0.4, 1])], readings: along)
let near = NextFlight(survey: split, readings: split.readings, battery: 900)!
let otherRoom = near.floor.indices.filter { near.floor[$0] && near.center($0).x > 3 }
check("two rooms: the drone starts in the robot's room and stays there", (near.path + near.stops.map(\.position)).allSatisfy { $0.x < 3 }, "home \(near.path[0])")
check("two rooms: nothing counts as measured through the wall", otherRoom.allSatisfy { near.knowledge(at: near.duration)[$0] == .never })
check("two rooms: it says how much it can't measure", near.cannotMeasure >= Double(otherRoom.count) * 0.01 - 0.01, String(format: "%.1f m2", near.cannotMeasure))

// 3. Three objects, one with high readings beside it
let loop = (0..<200).map { i -> (Double, Float, Float, Int) in
    let t = Float(i) / 200 * 4, p: SIMD2<Float> = t < 1 ? [0.6 + 4.8 * t, 0.6] : t < 2 ? [5.4, 0.6 + 2.8 * (t - 1)] : t < 3 ? [5.4 - 4.8 * (t - 2), 3.4] : [0.6, 3.4 - 2.8 * (t - 3)]
    return (Double(i), p.x, p.y, simd_distance(p, [5.4, 2]) < 0.6 ? 30 : 1)
}
let three = try room("three", 6, 4, objects: [([1.5, 2], [0.6, 0.6]), ([3, 2], [0.6, 0.6]), ([4.6, 2], [0.6, 0.6])], readings: loop)
let photos = NextFlight(survey: three, readings: three.readings, battery: 1200)!
var taken: [Int: Bool] = [:]
for s in photos.stops { if case .photo(let o) = s.reason { taken[o] = s.isBesideHot } }
check("three objects: a photo of each, and only the one by the high readings is marked", taken == [0: false, 1: false, 2: true], "\(taken)")

// 4. Time, not number of readings
let fast = try room("fast", 3, 2, readings: (0..<50).map { (Double($0) / 10, Float(1.5), Float(1), 1) })          // 5 seconds, ten a second
let slow = try room("slow", 3, 2, readings: (0..<13).map { (Double($0), Float(1.5), Float(1), 1) })               // 13 seconds, one a second
func middle(_ s: RobotSurvey) -> NextFlight.Knowledge? { let f = NextFlight(survey: s, readings: s.readings, battery: 100)!; return f.knowledge(at: 0)[f.floor.indices.min { simd_distance(f.center($0), [1.5, 1]) < simd_distance(f.center($1), [1.5, 1]) }!] }
check("50 readings in 5 s is a quick look, 13 in 13 s is enough", middle(fast) == .quickLook && middle(slow) == .enough)
check("a place that isn't a number is refused", (try? room("nan", 3, 2, readings: [(0, 1, 1, 1), (1, .nan, 1, 1)])) == nil)
print(failed == 0 ? "ALL PASS" : "\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
