// Runs the survey simulator on a scan folder from the Mac (same code as the app).
//   tools/scan/run_survey.sh <scan_folder> <x> <y> <z> <activity_Ci> [seed]
// Reads <scan_folder>/scan_path.csv, writes readings.csv, sources.json and detector.json next to it.
import Foundation
import simd

let args = CommandLine.arguments
guard args.count >= 6, let x = Float(args[2]), let y = Float(args[3]), let z = Float(args[4]), let activity = Double(args[5]) else {
    print("usage: run_survey.sh <scan_folder> <x> <y> <z> <activity_Ci> [seed]")
    exit(2)
}
let seed = args.count >= 7 ? UInt64(args[6]) ?? 1 : 1
let folder = URL(fileURLWithPath: args[1])

do {
    let path = try SurveyFiles.loadPath(from: folder.appendingPathComponent("scan_path.csv"))
    let source = RadiationSource(id: "s1", isotope: .cs137, activityCi: activity, position: SIMD3(x, y, z))
    let detector = DetectorModel()
    // Walls shield the source (assumed concrete, see RoomLayout.swift). No room.json = open air.
    let geometry = try? RoomLayout.load(from: folder.appendingPathComponent("room.json"))
    let readings = SurveySimulator.simulate(path: path, sources: [source], detector: detector, seed: seed,
                                            transmission: { geometry?.transmission(from: $0, to: $1) ?? 1 })
    try SurveyFiles.writeReadings(readings, to: folder.appendingPathComponent("readings.csv"))
    try SurveyFiles.writeJSON([source], to: folder.appendingPathComponent("sources.json"))
    try SurveyFiles.writeJSON(detector, to: folder.appendingPathComponent("detector.json"))
    let counts = readings.map { $0.counts }
    print("wrote \(readings.count) readings; counts min \(counts.min()!) max \(counts.max()!) mean \(Double(counts.reduce(0, +)) / Double(counts.count))")
} catch {
    print("error: \(error.localizedDescription)")
    exit(1)
}
