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

// What we missed. Checked against the readings and walls directly, not against the code's own answers
let gaps = RobotGaps(survey: survey, readings: survey.readings)!
let cellsAll = gaps.floor.indices.filter { gaps.floor[$0] }
check("gaps: missed = open floor with no reading within 0.5 m", cellsAll.allSatisfy { i in gaps.missed[i] == !flat.contains { simd_distance($0, gaps.center(i)) <= 0.5 } })
check("gaps: checked and missed floor add up", abs(gaps.checkedShare - Double(cellsAll.filter { !gaps.missed[$0] }.count) / Double(cellsAll.count)) < 1e-9, String(format: "%.0f%% checked", gaps.checkedShare * 100))
check("gaps: they are the same squares the heat map leaves empty", cellsAll.allSatisfy { gaps.missed[$0] == !g.inside[$0] })
check("gaps: every stop is a real gap away from walls and the object", !gaps.stops.isEmpty && gaps.stops.allSatisfy { s in
    s.area >= 0.249 && blockers.allSatisfy { RobotGaps.distance(s.position, $0.a, $0.b) >= 0.25 } && survey.layout.objects.allSatisfy { RobotGaps.distance(s.position, to: $0) >= 0.25 } }, "\(gaps.stops.count) stops")
let steps = (0...400).map { gaps.place(after: gaps.tripLength * Float($0) / 400).position }
check("trip: starts where the robot ended", simd_distance(steps[0], flat.last!) < 0.001)
check("trip: visits every stop, in order", { var from = 0; return gaps.stops.allSatisfy { s in guard let k = steps[from...].firstIndex(where: { simd_distance($0, s.position) < 0.05 }) else { return false }; from = k; return true } }())
check("trip: never crosses a wall or enters the object", !zip(steps, steps.dropFirst()).contains { a, b in blockers.contains { RoomLayout.intersection(a, b, $0.a, $0.b) != nil } }
    && !steps.contains { p in survey.layout.objects.contains { $0.contains(p) } }, String(format: "%.1f m", gaps.tripLength))
let done = gaps.wouldCheck(after: gaps.tripLength), half = gaps.wouldCheck(after: gaps.tripLength / 2)
check("trip: only ever checks missed floor, and more as it goes", done.indices.allSatisfy { (!done[$0] || gaps.missed[$0]) && (!half[$0] || done[$0]) } && gaps.area(half) < gaps.area(done))
check("trip: ends better than it began", gaps.checkedShareAfterTrip > gaps.checkedShare && gaps.checkedShareAfterTrip <= 1, String(format: "would be %.0f%%", gaps.checkedShareAfterTrip * 100))
let early = RobotGaps(survey: survey, readings: Array(survey.readings.prefix(150)))!
check("gaps: a shorter drive misses more", early.checkedShare < gaps.checkedShare, String(format: "%.0f%% after 150 readings", early.checkedShare * 100))
check("gaps: no readings, no answer", RobotGaps(survey: survey, readings: []) == nil)
print(failed == 0 ? "ALL PASS" : "\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
