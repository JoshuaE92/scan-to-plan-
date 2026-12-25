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
print(failed == 0 ? "ALL PASS" : "\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
