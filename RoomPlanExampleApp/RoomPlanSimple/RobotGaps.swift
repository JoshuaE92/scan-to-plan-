/*
Scan-to-Plan addition.

"What did we miss?" for a robot's survey: the floor no reading was close enough to, and where to send the robot back.
Everything here comes from where the robot drove. No radiation is guessed or made up: a missed spot is unknown, not safe.
Pure Foundation + simd, so tools/run_robot_selftest.sh tests the same code the app runs.

How it works, on the heat map's own 10 cm squares:
1. Missed = farther than RobotSurvey.reach from every reading (the same rule that leaves the heat map empty there).
2. Can the robot get there? It must fit (clearance) and be able to drive there from where it stopped.
3. Stops: take the place that would check the most missed floor, cross that floor off, repeat.
4. Order: stops beside hot floor first, then the most missed floor.
*/

import Foundation
import simd

struct RobotGaps {

    struct Stop {
        let position: SIMD2<Float>      // (x, z), where the robot would stand
        let area: Double                // m2 of missed floor it would check that no other stop checks first
        let nearby: Double              // counts per second: the hottest measured floor within 1 m
        let legFromPrevious: [SIMD2<Float>]     // the drive from the stop before (from where the robot ended, for the first)
    }

    let grid: HeatMapGrid               // which floor is which. Its values are the heat map's
    let floor: [Bool]                   // open floor: in the room, not under an object
    let missed: [Bool]
    let outOfReach: [Bool]              // missed, and no place the robot can stand is close enough
    let stops: [Stop]
    let trip: [SIMD2<Float>]            // the whole drive back: from where the robot ended, through every stop
    private let walls: [Segment2D], objects: [Footprint2D]

    /// ASSUMED: room the robot needs around its middle. On the real drive it got closer than this, so it's on the careful side
    static let clearance: Float = 0.25
    /// A stop has to check at least this much new floor. Slivers stay marked as missed, but aren't worth a stop of their own
    static let smallestStop: Float = 0.25        // m2
    /// "Hot" = the heat map's top two colors. Below that, differences are mostly the detector's luck
    static let hotBand = 3

    func area(_ cells: [Bool]) -> Double { Double(cells.filter { $0 }.count) * Double(grid.resolution * grid.resolution) }
    /// How much of the open floor had a reading close enough, 0...1
    var checkedShare: Double { 1 - area(missed) / max(area(floor), 0.0001) }

    func center(_ i: Int) -> SIMD2<Float> { grid.cellCenter(col: i % grid.width, row: i / grid.width) }

    init?(survey: RobotSurvey, readings: [Reading]) {
        guard let last = readings.last, let g = survey.heatMap(from: readings, reach: nil) else { return nil }
        let reach = RobotSurvey.reach, n = g.width * g.height
        let centers = (0..<n).map { g.cellCenter(col: $0 % g.width, row: $0 / g.width) }
        let missed = (0..<n).map { g.inside[$0] && g.uncertainty[$0] > reach }

        // Where the robot fits, and can drive to from where it stopped
        let walls = survey.layout.wallSegmentsWithDoorways()
        let fits = (0..<n).map { i in
            g.inside[i]
                && !walls.contains { Self.distance(centers[i], $0.a, $0.b) < Self.clearance }
                && !survey.layout.objects.contains { Self.distance(centers[i], to: $0) < Self.clearance }
        }
        let home = SIMD2(last.position.x, last.position.z)
        guard let start = (0..<n).filter({ fits[$0] }).min(by: { simd_distance(centers[$0], home) < simd_distance(centers[$1], home) }) else { return nil }
        let canStand = Self.search(from: start, fits: fits, width: g.width).map { $0.isFinite }

        let missedCells = (0..<n).filter { missed[$0] }, places = (0..<n).filter { canStand[$0] }
        var checks = [Int: Set<Int>]()                                  // place -> missed floor it would check
        for p in places {
            let s = Set(missedCells.filter { Self.checks(centers[p], centers[$0], walls, survey.layout.objects) })
            if !s.isEmpty { checks[p] = s }
        }
        let reachable = checks.values.reduce(into: Set<Int>()) { $0.formUnion($1) }

        var left = reachable, picked: [(cell: Int, area: Double, nearby: Double)] = []
        let square = g.resolution * g.resolution
        while let best = places.compactMap({ p in checks[p].map { (p, $0.intersection(left).count) } }).max(by: { ($0.1, $1.0) < ($1.1, $0.0) }),
              Float(best.1) * square >= Self.smallestStop - 0.0001 {
            left.subtract(checks[best.0]!)
            let nearby = (0..<n).filter { g.inside[$0] && !missed[$0] && simd_distance(centers[$0], centers[best.0]) <= 1 }.map { Double(g.values[$0]) }.max() ?? 0
            picked.append((best.0, Double(Float(best.1) * square), nearby))
        }
        func hot(_ v: Double) -> Int { RadiationBands.band(forFractionOfPeak: v / survey.peak) >= Self.hotBand ? 1 : 0 }
        picked.sort { (hot($0.nearby), $0.area, $1.cell) > (hot($1.nearby), $1.area, $0.cell) }

        var from = start, first = [home], stops: [Stop] = []
        for p in picked {
            stops.append(Stop(position: centers[p.cell], area: p.area, nearby: p.nearby,
                              legFromPrevious: first + Self.drive(from: from, to: p.cell, fits: canStand, centers: centers, width: g.width)))
            from = p.cell
            first = []
        }
        grid = g
        floor = g.inside
        self.missed = missed
        outOfReach = (0..<n).map { missed[$0] && !reachable.contains($0) }
        self.stops = stops
        trip = stops.flatMap(\.legFromPrevious)
        self.walls = walls
        objects = survey.layout.objects
    }

    /// Would standing at `p` check the floor at `q`? Close enough, and no wall or object in between
    private static func checks(_ p: SIMD2<Float>, _ q: SIMD2<Float>, _ walls: [Segment2D], _ objects: [Footprint2D]) -> Bool {
        simd_distance(p, q) <= RobotSurvey.reach
            && !walls.contains { RoomLayout.intersection(p, q, $0.a, $0.b) != nil }
            && !(1..<5).contains { k in objects.contains { $0.contains(p + (q - p) * Float(k) / 5) } }
    }

    // MARK: - The trip back (simulated: it says which floor WOULD be checked, never what the reading would be)

    var tripLength: Float { zip(trip, trip.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) } }

    /// Where the robot is after driving this far, and the way it faces
    func place(after meters: Float) -> (position: SIMD2<Float>, heading: SIMD2<Float>?) {
        var left = max(0, meters), heading: SIMD2<Float>?
        for (a, b) in zip(trip, trip.dropFirst()) {
            let d = simd_distance(a, b)
            guard d > 0.0001 else { continue }
            heading = (b - a) / d
            if left <= d { return (a + (b - a) * (left / d), heading) }
            left -= d
        }
        return (trip.last ?? .zero, heading)
    }

    /// Missed floor that would be checked by then. The robot reads as it drives, not only at the stops
    func wouldCheck(after meters: Float) -> [Bool] {
        var out = [Bool](repeating: false, count: missed.count)
        guard !trip.isEmpty else { return out }
        let end = min(max(0, meters), tripLength), steps = max(1, Int((end / 0.1).rounded(.up)))
        let spots = (0...steps).map { place(after: end * Float($0) / Float(steps)).position }
        for i in missed.indices where missed[i] {
            let c = center(i)
            out[i] = spots.contains { Self.checks($0, c, walls, objects) }
        }
        return out
    }

    /// Share of the open floor checked once the trip is done
    var checkedShareAfterTrip: Double { checkedShare + area(wouldCheck(after: tripLength)) / max(area(floor), 0.0001) }

    // MARK: - Driving there

    /// Shortest drive from one square to every other (Dijkstra; the room is small, so a plain array is fast enough)
    private static func search(from start: Int, fits: [Bool], width: Int) -> [Float] {
        var cost = [Float](repeating: .infinity, count: fits.count), open: Set<Int> = [start]
        cost[start] = 0
        while let i = open.min(by: { (cost[$0], $0) < (cost[$1], $1) }) {
            open.remove(i)
            for (j, step) in neighbors(of: i, fits: fits, width: width) where cost[i] + step < cost[j] {
                cost[j] = cost[i] + step
                open.insert(j)
            }
        }
        return cost
    }

    private static func neighbors(of i: Int, fits: [Bool], width: Int) -> [(Int, Float)] {
        let col = i % width, row = i / width, height = fits.count / width
        func ok(_ c: Int, _ r: Int) -> Bool { c >= 0 && c < width && r >= 0 && r < height && fits[r * width + c] }
        var out: [(Int, Float)] = []
        for (dc, dr) in [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1)] where ok(col + dc, row + dr) {
            if dc != 0, dr != 0, !(ok(col + dc, row) && ok(col, row + dr)) { continue }      // no cutting corners
            out.append(((row + dr) * width + col + dc, dc != 0 && dr != 0 ? 1.41421 : 1))
        }
        return out
    }

    private static func drive(from a: Int, to b: Int, fits: [Bool], centers: [SIMD2<Float>], width: Int) -> [SIMD2<Float>] {
        let cost = search(from: b, fits: fits, width: width)
        guard cost[a].isFinite else { return [centers[b]] }
        var cells = [a]
        while let i = cells.last, i != b, let next = neighbors(of: i, fits: fits, width: width).min(by: { cost[$0.0] + $0.1 < cost[$1.0] + $1.1 }) { cells.append(next.0) }
        // Straighten it: skip ahead as long as the straight line stays on squares where the robot fits
        func clear(_ p: Int, _ q: Int) -> Bool {
            let steps = max(1, max(abs(p % width - q % width), abs(p / width - q / width)) * 4)
            return (0...steps).allSatisfy { k in
                let f = Float(k) / Float(steps)
                let c = Float(p % width) + (Float(q % width) - Float(p % width)) * f, r = Float(p / width) + (Float(q / width) - Float(p / width)) * f
                return fits[Int(r.rounded()) * width + Int(c.rounded())]
            }
        }
        var path = [centers[a]], i = 0
        while i < cells.count - 1 {
            let j = (i + 1..<cells.count).last { clear(cells[i], cells[$0]) } ?? i + 1
            path.append(centers[cells[j]])
            i = j
        }
        return path
    }

    static func distance(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
        let d = b - a, t = min(1, max(0, simd_dot(p - a, d) / max(simd_dot(d, d), 1e-9)))
        return simd_distance(p, a + d * t)
    }

    static func distance(_ p: SIMD2<Float>, to o: Footprint2D) -> Float {
        let d = p - o.center
        let x: Float = max(abs(simd_dot(d, o.axisX)) - o.halfWidth, 0)
        let z: Float = max(abs(simd_dot(d, o.axisZ)) - o.halfDepth, 0)
        return simd_length(SIMD2<Float>(x, z))
    }
}
