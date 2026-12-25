// Plans the default mission (survey start -> nearest free floor to the hottest cell -> back) on a scan folder from the Mac.
//   tools/scan/run_route.sh <scan_folder> [entry_x entry_z]     (entry defaults to the survey start)
// Needs room.json, heatmap.json and readings.csv (run_survey.sh + run_heatmap.sh make the last two). Writes route.csv (x,z).
import Foundation
import simd

guard CommandLine.arguments.count >= 2 else { print("usage: run_route.sh <scan_folder>"); exit(2) }
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
do {
    let room = try RoomLayout.load(from: folder.appendingPathComponent("room.json"))
    let heat = try SurveyFiles.readJSON(HeatMapGrid.self, from: folder.appendingPathComponent("heatmap.json"))
    let readings = try SurveyFiles.loadReadings(from: folder.appendingPathComponent("readings.csv"))
    var layout = room
    // Tags with "route avoids this" become obstacles, same as in the app
    for tag in TagStore.load(from: folder.appendingPathComponent("tags.json")) where tag.blocksRoute {
        layout.addBlocker(at: tag.avoidSpot, size: tag.blockedWidth)
        print("blocking tag \"\(tag.label)\" at \(tag.avoidSpot.x), \(tag.avoidSpot.y)")
    }
    let grid = RouteGrid(heat: heat, room: layout)
    var start = SIMD2(readings[0].position.x, readings[0].position.z)
    if CommandLine.arguments.count >= 4, let x = Float(CommandLine.arguments[2]), let z = Float(CommandLine.arguments[3]) { start = SIMD2(x, z) }
    guard let plan = grid.planMission(entry: start) else { print("no route found"); exit(1) }
    let csv = "x,z\n" + plan.points.map { "\($0.x),\($0.y)" }.joined(separator: "\n") + "\n"
    try csv.write(to: folder.appendingPathComponent("route.csv"), atomically: true, encoding: .utf8)
    print(String(format: "route: %d points, %.1f m, %.1f min walking; dose in %.4f + at objective %.4f + out %.4f = %.4f uSv; rate at objective %.2f uSv/h; stay limit %.0f min",
                 plan.points.count, plan.lengthMeters, plan.walkSeconds / 60, plan.doseIn, plan.doseAtObjective, plan.doseOut, plan.totalDose, plan.rateAtObjective, plan.stayLimitMinutes))
    print("entry \(plan.entry) objective \(plan.objective) hottest \(plan.hottest)")
} catch { print("error: \(error)"); exit(1) }
