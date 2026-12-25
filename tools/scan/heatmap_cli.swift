// Builds heatmap.json for a scan folder from the Mac (same code as the app).
//   tools/scan/run_heatmap.sh <scan_folder>
// Needs room.json, readings.csv and detector.json in the folder (run_survey.sh makes the last two).
import Foundation
import simd

guard CommandLine.arguments.count >= 2 else { print("usage: run_heatmap.sh <scan_folder>"); exit(2) }
let folder = URL(fileURLWithPath: CommandLine.arguments[1])

do {
    let readings = try SurveyFiles.loadReadings(from: folder.appendingPathComponent("readings.csv"))
    let detector = try SurveyFiles.readJSON(DetectorModel.self, from: folder.appendingPathComponent("detector.json"))

    // room.json (a CapturedRoom) -> floor outlines. RoomPlan itself isn't on the Mac, so read the JSON directly.
    let json = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("room.json"))) as! [String: Any]
    var footprint: [[SIMD2<Float>]] = []
    for floor in json["floors"] as? [[String: Any]] ?? [] {
        let m = (floor["transform"] as! [NSNumber]).map { $0.floatValue }
        let transform = simd_float4x4(columns: (SIMD4(m[0], m[1], m[2], m[3]), SIMD4(m[4], m[5], m[6], m[7]),
                                                SIMD4(m[8], m[9], m[10], m[11]), SIMD4(m[12], m[13], m[14], m[15])))
        let corners = (floor["polygonCorners"] as! [[NSNumber]]).map { SIMD3<Float>($0[0].floatValue, $0[1].floatValue, $0[2].floatValue) }
        footprint.append(HeatMapBuilder.footprint(corners: corners, transform: transform))
    }
    guard let grid = HeatMapBuilder.build(readings: readings, detector: detector, footprint: footprint) else {
        print("no heat map (no readings or no floor outline)"); exit(1)
    }
    try SurveyFiles.writeJSON(grid, to: folder.appendingPathComponent("heatmap.json"))
    let insideCount = grid.inside.filter { $0 }.count
    let vals = zip(grid.values, grid.inside).filter { $0.1 }.map { $0.0 }
    print("wrote heatmap.json: \(grid.width) x \(grid.height) cells, \(insideCount) inside the room, values \(vals.min()!) to \(vals.max()!) uSv/h")
} catch {
    print("error: \(error)")
    exit(1)
}
