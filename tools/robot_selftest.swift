// Mac self-test for the robot survey: tools/run_robot_selftest.sh
import Foundation
import simd

var failed = 0
func check(_ what: String, _ ok: Bool, _ detail: String = "") { print(ok ? "PASS" : "FAIL", what, detail); if !ok { failed += 1 } }

let survey = try RobotSurvey(folder: URL(fileURLWithPath: "RoomPlanExampleApp/RoomPlanSimple/RobotSurveys/LUNL"))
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
let seconds = open.map { i in flat.filter { simd_distance($0, flight.center(i)) <= 0.5 }.count }
let atStart = flight.knowledge(at: 0), atEnd = flight.knowledge(at: flight.duration)
check("unknown: never / quick look / well match the readings", zip(open, seconds).allSatisfy { i, n in atStart[i] == (n == 0 ? .never : n < 10 ? .quickLook : .well) },
      [NextFlight.Knowledge.never, .quickLook, .well].map { String(format: "%.0f%%", NextFlight.share(atStart, $0) * 100) }.joined(separator: " / "))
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
              f.stopsDone(at: 0) == 0 && f.stopsDone(at: f.duration) == f.stops.count]
    check("flight on \(minutes) min", ok.allSatisfy { $0 }, "\(f.stops.count) stops, \(f.later.count) left, well \(Int(NextFlight.share(a, .well) * 100))% -> \(Int(NextFlight.share(c, .well) * 100))% \(ok.allSatisfy { $0 } ? "" : "\(ok)")")
}
check("flight: hovering gives every stop its 10 seconds", flight.stops.allSatisfy { s in open.filter { simd_distance(flight.center($0), s.position) < 0.05 }.allSatisfy { atEnd[$0] == .well } })
let second = NextFlight(survey: survey, readings: survey.readings, battery: sameBattery, after: flight)!
check("second flight starts from what the first would know, and takes no second photo", second.knowledge(at: 0) == atEnd
      && !(second.stops + second.later).contains { if case .photo = $0.reason { return true } else { return false } })
check("no battery: no stops, no crash", NextFlight(survey: survey, readings: survey.readings, battery: 0)!.stops.isEmpty)
check("no readings: no plan", NextFlight(survey: survey, readings: [], battery: 300) == nil)
print(failed == 0 ? "ALL PASS" : "\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
