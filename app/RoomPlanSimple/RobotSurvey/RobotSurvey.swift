/*
Scan-to-Plan addition.

A survey a REAL robot made: its radiation readings and a room traced from its flat map.
tools/robot/robot_survey_convert.py makes the files (RobotSurveys/<name>/), this file reads them.
Pure Foundation + simd, so the Mac tests and the accuracy test use the same code as the app.

Kept apart from "My rooms" on purpose. Those rooms say SIMULATED and show a dose. Here the readings are real,
and there is NO dose: turning counts into dose needs the calibration of the robot's detector, which we don't have.
So everything here is in counts per second, the number the detector really gave.
*/

import Foundation
import simd

struct RobotSurvey {

    struct Info: Codable {
        let title: String
        let source: String
        let url: String
        let unit: String
        let wallHeight: Float           // ASSUMED: a flat map has no heights
        let objectHeight: Float         // ASSUMED
        enum CodingKeys: String, CodingKey {
            case title, source, url, unit, wallHeight = "wall_height_assumed_m", objectHeight = "object_height_assumed_m"
        }
    }

    let info: Info
    let readings: [Reading]
    let layout: RoomLayout
    let footprint: [[SIMD2<Float>]]     // the floor's outline, (x, z)
    private(set) var peak = 1.0         // counts per second: the hottest spot on the finished map. The colors are fractions of this

    /// "One count per second is one count per second": the heat map code gets the numbers as they are
    static let countsOnly = DetectorModel(dwellSeconds: 1, backgroundCps: 0, cpsPerMicroSvPerHour: 1, name: "robot's detector, not calibrated")

    /// Floor farther than this from every reading so far stays empty. Measured, not picked: tools/robot/run_robot_accuracy.sh
    /// hides everything within 0.5 m of a place, and there the map is hardly better than a flat guess.
    static let reach: Float = 0.5

    var duration: Double { readings.last?.timestamp ?? 0 }

    init(folder: URL) throws {
        info = try SurveyFiles.readJSON(Info.self, from: folder.appendingPathComponent("survey.json"))
        readings = try SurveyFiles.loadReadings(from: folder.appendingPathComponent("readings.csv"))
        guard readings.allSatisfy({ $0.timestamp.isFinite && $0.position.x.isFinite && $0.position.y.isFinite && $0.position.z.isFinite }) else {
            throw SurveyError.badFile("readings.csv has a time or place that isn't a number")       // one of these would blank the whole map
        }
        let room = folder.appendingPathComponent("room.json")
        layout = try RoomLayout.load(from: room)
        footprint = try Self.floors(in: room)
        guard !footprint.isEmpty else { throw SurveyError.badFile("room.json has no floor") }
        // Not the hottest single reading: with counts this low, one second can jump by luck
        if let g = heatMap(from: readings) { peak = max(1, Double(zip(g.values, g.inside).filter(\.1).map(\.0).max() ?? 1)) }
    }

    private static func floors(in url: URL) throws -> [[SIMD2<Float>]] {
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        return (json?["floors"] as? [[String: Any]] ?? []).compactMap { floor in
            guard let m = (floor["transform"] as? [NSNumber])?.map(\.floatValue), m.count == 16,
                  let corners = floor["polygonCorners"] as? [[NSNumber]], corners.allSatisfy({ $0.count == 3 }) else { return nil }
            let t = simd_float4x4(SIMD4(m[0], m[1], m[2], m[3]), SIMD4(m[4], m[5], m[6], m[7]),
                                  SIMD4(m[8], m[9], m[10], m[11]), SIMD4(m[12], m[13], m[14], m[15]))
            return HeatMapBuilder.footprint(corners: corners.map { SIMD3($0[0].floatValue, $0[1].floatValue, $0[2].floatValue) }, transform: t)
        }
    }

    // MARK: - Heat map (the app's own HeatMapBuilder, unchanged)

    /// The heat map from these readings only. `reach` nil = fill the whole floor.
    func heatMap(from some: [Reading], reach: Float? = RobotSurvey.reach) -> HeatMapGrid? {
        guard let g = HeatMapBuilder.build(readings: some, detector: Self.countsOnly, footprint: footprint) else { return nil }
        var inside = g.inside
        for row in 0..<g.height {
            for col in 0..<g.width {
                let i = row * g.width + col
                guard inside[i] else { continue }
                if let reach, g.uncertainty[i] > reach { inside[i] = false }
                else if layout.objects.contains(where: { $0.contains(g.cellCenter(col: col, row: row)) }) { inside[i] = false }
            }
        }
        return HeatMapGrid(originX: g.originX, originZ: g.originZ, resolution: g.resolution, width: g.width, height: g.height,
                           unit: info.unit, values: g.values, uncertainty: g.uncertainty, inside: inside)
    }

    // MARK: - Replay

    /// How many readings the robot had made by then
    func count(at time: Double) -> Int {
        var lo = 0, hi = readings.count                      // binary search: first reading later than `time`
        while lo < hi {
            let mid = (lo + hi) / 2
            if readings[mid].timestamp <= time { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// Where the robot was: on the straight line between the two nearest readings
    func position(at time: Double) -> SIMD3<Float> {
        let n = count(at: time)
        guard n > 0 else { return readings[0].position }
        guard n < readings.count else { return readings[readings.count - 1].position }
        let a = readings[n - 1], b = readings[n]
        let f = Float((time - a.timestamp) / max(b.timestamp - a.timestamp, 1e-6))
        return a.position + (b.position - a.position) * min(max(f, 0), 1)
    }

    /// The way it was driving, (x, z). Looks 1.5 s back and ahead so it doesn't twitch. nil = standing still.
    func heading(at time: Double) -> SIMD2<Float>? {
        let d = position(at: min(time + 1.5, duration)) - position(at: max(time - 1.5, 0))
        let flat = SIMD2(d.x, d.z)
        return simd_length(flat) > 0.05 ? simd_normalize(flat) : nil
    }
}
