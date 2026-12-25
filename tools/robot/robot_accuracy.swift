// Mac dev tool. How close is the app's heat map to REAL readings it has never seen?
//   tools/robot/run_robot_accuracy.sh
//
// Hide some of the robot's readings, build the heat map from the rest with the app's own code, then compare the map
// with what was hidden. Three ways to hide:
//   random   every reading has a 20% chance. EASY: the readings one second before and after are still there.
//   stretch  the drive is cut into 20 s pieces and whole pieces are hidden. Still easy at the hot spot: the robot
//            stood still there for over 20 s, so readings from the same place are left over.
//   place    everything within 0.5 m of a place is hidden. FAIR: the map has to guess somewhere the robot never was.
// "Flat guess" = no map, always say the average of the readings we kept. The map is only useful if it beats that.
// Luck: a detector's count jumps around by itself (Poisson, about the square root of the count), so even a PERFECT map
// would miss single readings. "luck alone" estimates that part from the hidden counts.
import Foundation
import simd

let folder = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "app/RoomPlanSimple/Resources/RobotSurveys/LUNL")
let survey = try RobotSurvey(folder: folder)
func mean(_ v: [Double]) -> Double { v.isEmpty ? .nan : v.reduce(0, +) / Double(v.count) }

struct Score { var map: [Double] = [], flat: [Double] = [], hotMap: [Double] = [], hotFlat: [Double] = [], counts: [Double] = [] }

/// `only`: check just the hidden readings close to this place (its middle), so each check has a real gap around it
func run(hidden: Set<Int>, only: SIMD2<Float>? = nil, into s: inout Score) {
    let kept = survey.readings.enumerated().filter { !hidden.contains($0.offset) }.map(\.element)
    guard let g = survey.heatMap(from: kept, reach: nil) else { return }
    let average = mean(kept.map { Double($0.counts) })
    for i in hidden {
        let r = survey.readings[i]
        if let only, simd_distance(SIMD2(r.position.x, r.position.z), only) > 0.125 { continue }
        let col = Int(((r.position.x - g.originX) / g.resolution).rounded(.down)), row = Int(((r.position.z - g.originZ) / g.resolution).rounded(.down))
        guard col >= 0, col < g.width, row >= 0, row < g.height, g.inside[row * g.width + col] else { continue }     // outside the room
        let real = Double(r.counts), map = abs(Double(g.values[row * g.width + col]) - real), flat = abs(average - real)
        s.map.append(map); s.flat.append(flat); s.counts.append(real)
        if real >= 5 { s.hotMap.append(map); s.hotFlat.append(flat) }
    }
}

func report(_ name: String, _ s: Score) {
    func f(_ v: Double) -> String { String(format: "%.2f", v) }
    // Average miss of a Poisson count from its own mean, using the hidden count as the mean
    let luck = mean(s.counts.map { m in
        guard m > 0 else { return 0 }
        var p = exp(-m), sum = 0.0
        for k in 0...100 { sum += p * abs(Double(k) - m); p *= m / Double(k + 1) }
        return sum
    })
    print("\(name): \(s.map.count) checks, average miss in counts/s")
    print("   all readings    map \(f(mean(s.map)))   flat guess \(f(mean(s.flat)))   luck alone about \(f(luck))   -> \(String(format: "%.0f", 100 * (1 - mean(s.map) / mean(s.flat))))% better than flat")
    print("   hot (5 or more) map \(f(mean(s.hotMap)))   flat guess \(f(mean(s.hotFlat)))   (\(s.hotMap.count) checks)")
}

var rng = SeededGenerator(seed: 7)
let n = survey.readings.count
var random = Score()
for _ in 0..<20 { run(hidden: Set((0..<n).filter { _ in Double.random(in: 0..<1, using: &rng) < 0.2 }), into: &random) }
report("RANDOM 20% hidden, 20 rounds", random)

var stretch = Score()
let pieces = stride(from: 0, to: n, by: 20).map { Set($0..<min($0 + 20, n)) }
for p in pieces { run(hidden: p, into: &stretch) }                 // every piece hidden once
report("STRETCH 20 s hidden, every stretch once", stretch)

// Every place once: hide everything within half a meter of it. Places are 0.25 m apart or more along the drive.
var places: [SIMD2<Float>] = []
for r in survey.readings { let p = SIMD2(r.position.x, r.position.z); if !places.contains(where: { simd_distance($0, p) < 0.25 }) { places.append(p) } }
var place = Score()
for c in places { run(hidden: Set((0..<n).filter { simd_distance(SIMD2(survey.readings[$0].position.x, survey.readings[$0].position.z), c) < 0.5 }), only: c, into: &place) }
report("PLACE everything within 0.5 m hidden, \(places.count) places  <- the number to quote", place)

// If the robot had never gone within half a meter of the hot spot, where would the map say it is?
func hottest(_ g: HeatMapGrid) -> SIMD2<Float> {
    let i = g.values.indices.filter { g.inside[$0] }.max { g.values[$0] < g.values[$1] }!
    return g.cellCenter(col: i % g.width, row: i / g.width)
}
let full = hottest(survey.heatMap(from: survey.readings, reach: nil)!)
let without = survey.readings.filter { simd_distance(SIMD2($0.position.x, $0.position.z), full) >= 0.5 }
let guess = hottest(survey.heatMap(from: without, reach: nil)!)
print(String(format: "HOT SPOT with every reading within 0.5 m of it hidden: the map puts it %.2f m away", simd_distance(guess, full)))
