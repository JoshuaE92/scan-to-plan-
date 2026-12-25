/*
Scan-to-Plan addition.

After the first scan: what don't we know yet, and what should the next drone do about it on one battery?
Pure Foundation + simd, so tools/run_robot_selftest.sh tests the same code the app runs.

REAL: where the first robot drove and how long it measured, so also what it missed.
SIMULATED: the drone, its battery and the flight. It shows what WOULD be measured, never what the reading would be.

Three things we don't know, on the heat map's own 10 cm squares:
- never measured: no reading within RobotSurvey.reach
- quick look: fewer than `enoughSeconds` of readings that close. The count could be luck
- unidentified: a big object with no photo

The plan:
1. Places to hover: take the spot that fixes the most, cross that floor off, repeat. Plus one photo stop per object.
2. Try every combination of those places (Held-Karp: the fastest order for each set). Keep the set that is worth the
   most and still gets home before the reserve. Simple rules and exact math, not AI.
*/

import Foundation
import simd

struct NextFlight {

    // MARK: Assumed. Change these and the plan changes
    /// Same speed as the first robot when it was moving (its middle value). A detector needs time, so slow is the point
    static let speed: Float = 0.09                  // m/s
    static let hoverSeconds: Float = 10
    static let photoSeconds: Float = 20
    /// Seconds of readings nearby to call a place measured well. At this room's quiet 1 count/s that is about 10 counts, give or take 3
    static let enoughSeconds: Float = 10
    /// Never planned to be used: the way home must fit before this
    static let reserveShare: Float = 0.2
    /// Room the drone needs around its middle
    static let clearance: Float = 0.25
    static let smallestStop: Float = 0.10           // m2: less than this isn't worth a hover
    static let mostStops = 12                       // every extra one doubles the combinations
    /// A quick look is worth half of never measured
    static let quickLookWorth: Float = 0.5
    /// "Hot" = the heat map's top two colors. Unknown floor beside it counts double
    static let hotBand = 3

    enum Knowledge: Int { case never, quickLook, well }

    enum Reason { case floor(never: Double, quickLook: Double), photo }

    struct Stop {
        let position: SIMD2<Float>                  // (x, z)
        let reason: Reason
        let nearby: Double?                         // counts per second: hottest measured floor within 1 m. nil = none measured
        let isBesideHot: Bool
        fileprivate let cell: Int
        fileprivate let worth: Float
        var seconds: Float { if case .photo = reason { return NextFlight.photoSeconds } else { return NextFlight.hoverSeconds } }
    }

    private struct Leg { let start: Float, end: Float, from: SIMD2<Float>, to: SIMD2<Float> }

    let grid: HeatMapGrid
    let floor: [Bool]                               // open floor: in the room, not under an object
    let secondsBefore: [Float]                      // seconds measured nearby before this flight
    let battery: Float                              // seconds
    let stops: [Stop]                               // in flying order
    let later: [Stop]                               // useful, but this battery isn't enough
    let duration: Float                             // seconds, home to home
    let path: [SIMD2<Float>]
    private let legs: [Leg]
    private let arrivals: [Float]                   // when it gets to each stop
    private let measured: [[Float]]                 // per square: the moments (every `tick`) it was close enough, in order
    private static let tick: Float = 0.5

    var reserve: Float { battery * Self.reserveShare }
    func center(_ i: Int) -> SIMD2<Float> { grid.cellCenter(col: i % grid.width, row: i / grid.width) }

    // MARK: - What do we know?

    /// Seconds the survey measured within reach of each square (it made one reading a second)
    static func secondsMeasured(_ readings: [Reading], on g: HeatMapGrid) -> [Float] {
        (0..<g.width * g.height).map { i in
            guard g.inside[i] else { return 0 }
            let c = g.cellCenter(col: i % g.width, row: i / g.width)
            return Float(readings.filter { simd_distance(SIMD2($0.position.x, $0.position.z), c) <= RobotSurvey.reach }.count)
        }
    }

    static func knowledge(_ seconds: Float) -> Knowledge { seconds <= 0 ? .never : seconds < enoughSeconds ? .quickLook : .well }

    func secondsMeasured(_ i: Int, at time: Float) -> Float {
        let m = measured[i]
        guard !m.isEmpty else { return secondsBefore[i] }
        var lo = 0, hi = m.count
        while lo < hi { let mid = (lo + hi) / 2; if m[mid] <= time { lo = mid + 1 } else { hi = mid } }
        return secondsBefore[i] + Float(lo) * Self.tick
    }

    /// What would be known about each square at this moment of the flight. nil = not floor
    func knowledge(at time: Float) -> [Knowledge?] {
        floor.indices.map { floor[$0] ? Self.knowledge(secondsMeasured($0, at: time)) : nil }
    }

    static func share(_ k: [Knowledge?], _ what: Knowledge) -> Double {
        let all = k.compactMap { $0 }
        return Double(all.filter { $0 == what }.count) / Double(max(all.count, 1))
    }

    // MARK: - The flight

    func place(at time: Float) -> (position: SIMD2<Float>, heading: SIMD2<Float>?) {
        var heading: SIMD2<Float>?
        for l in legs {
            if l.from != l.to { heading = simd_normalize(l.to - l.from) }
            if time <= l.end { return (l.from + (l.to - l.from) * min(1, max(0, (time - l.start) / max(l.end - l.start, 1e-6))), heading) }
        }
        return (legs.last?.to ?? path.first ?? .zero, heading)
    }

    /// How many stops are finished by then
    func stopsDone(at time: Float) -> Int { zip(arrivals, stops).filter { $0 + $1.seconds <= time + 0.01 }.count }

    /// - after: the flight before this one, to plan another. nil = right after the first scan
    init?(survey: RobotSurvey, readings: [Reading], battery: Float, after previous: NextFlight? = nil) {
        guard let last = readings.last, let g = survey.heatMap(from: readings, reach: nil) else { return nil }
        let n = g.width * g.height, reach = RobotSurvey.reach
        let centers = (0..<n).map { g.cellCenter(col: $0 % g.width, row: $0 / g.width) }
        let before = previous.map { p in (0..<n).map { p.secondsMeasured($0, at: p.duration) } } ?? Self.secondsMeasured(readings, on: g)
        let walls = survey.layout.wallSegmentsWithDoorways(), objects = survey.layout.objects

        // Where it fits, and can get to from the way in (where the first robot came out). It doesn't fly over objects: nobody knows how tall they are
        let fits = (0..<n).map { i in
            g.inside[i] && !walls.contains { Self.distance(centers[i], $0.a, $0.b) < Self.clearance }
                && !objects.contains { Self.distance(centers[i], to: $0) < Self.clearance }
        }
        let door = SIMD2(last.position.x, last.position.z)
        guard let home = (0..<n).filter({ fits[$0] }).min(by: { simd_distance(centers[$0], door) < simd_distance(centers[$1], door) }) else { return nil }
        let fromHome = Self.search(from: home, fits: fits, width: g.width)
        let places = (0..<n).filter { fromHome[$0].isFinite }
        let reachable = fromHome.map(\.isFinite)

        func nearby(_ p: Int) -> Double? {
            (0..<n).filter { g.inside[$0] && g.uncertainty[$0] <= reach && simd_distance(centers[$0], centers[p]) <= 1 }.map { Double(g.values[$0]) }.max()
        }
        func isHot(_ v: Double?) -> Bool { v.map { RadiationBands.band(forFractionOfPeak: $0 / survey.peak) >= Self.hotBand } ?? false }

        // 1. Places worth a hover
        let square = g.resolution * g.resolution
        let need = (0..<n).filter { g.inside[$0] && Self.knowledge(before[$0]) != .well }
        var fixes = [Int: Set<Int>]()
        for p in places {
            let s = Set(need.filter { Self.measures(from: centers[p], centers[$0], walls, objects) })
            if !s.isEmpty { fixes[p] = s }
        }
        func worth(_ cells: Set<Int>) -> Float { cells.reduce(0) { $0 + (Self.knowledge(before[$1]) == .never ? 1 : Self.quickLookWorth) } * square }
        var found: [Stop] = []
        // A big object with no photo. One is enough to start: the last flight's photo counts
        let photographed = previous.map { $0.hasPhoto } ?? false
        if !photographed, let o = objects.max(by: { $0.halfWidth * $0.halfDepth < $1.halfWidth * $1.halfDepth }),
           let p = places.filter({ (0.5...1.0).contains(Self.distance(centers[$0], to: o)) && Self.sees(centers[$0], o, walls) }).min(by: { (fromHome[$0], $0) < (fromHome[$1], $1) }) {
            let hot = (0..<n).contains { g.inside[$0] && g.uncertainty[$0] <= reach && Self.distance(centers[$0], to: o) <= 0.5 && isHot(Double(g.values[$0])) }
            found.append(Stop(position: centers[p], reason: .photo, nearby: nearby(p), isBesideHot: hot, cell: p, worth: hot ? 2 : 1))
        }
        while found.count < Self.mostStops {
            var best: (place: Int, worth: Float)?
            for p in places { if let f = fixes[p] { let w = worth(f); if w > (best?.worth ?? 0) { best = (p, w) } } }
            guard let best, let cells = fixes[best.place], Float(cells.count) * square >= Self.smallestStop - 0.0001 else { break }
            let never = Double(Float(cells.filter { Self.knowledge(before[$0]) == .never }.count) * square), v = nearby(best.place), hot = isHot(v)
            found.append(Stop(position: centers[best.place], reason: .floor(never: never, quickLook: Double(Float(cells.count) * square) - never),
                              nearby: v, isBesideHot: hot, cell: best.place, worth: best.worth * (hot ? 2 : 1)))
            for p in fixes.keys { fixes[p]?.subtract(cells) }
        }

        // 2. The best set that fits in the battery, and its fastest order
        let k = found.count
        let time = found.map { a -> [Float] in
            let cost = Self.search(from: a.cell, fits: reachable, width: g.width)
            return found.map { cost[$0.cell] * g.resolution / Self.speed } + [cost[home] * g.resolution / Self.speed]
        }
        let budget = battery * (1 - Self.reserveShare)
        var quickest = [Float](repeating: .infinity, count: (1 << k) * max(k, 1)), cameFrom = [Int](repeating: -1, count: (1 << k) * max(k, 1))
        for i in 0..<k { quickest[(1 << i) * k + i] = time[i][k] + found[i].seconds }
        var choice: (set: Int, last: Int, worth: Float, time: Float)?
        for set in 1..<max(1 << k, 1) {
            let value = (0..<k).reduce(Float(0)) { set & (1 << $1) != 0 ? $0 + found[$1].worth : $0 }
            for i in 0..<k where set & (1 << i) != 0 && quickest[set * k + i] <= budget {
                let t = quickest[set * k + i]
                if t + time[i][k] <= budget, choice == nil || (value, -(t + time[i][k])) > (choice!.worth, -choice!.time) { choice = (set, i, value, t + time[i][k]) }
                for j in 0..<k where set & (1 << j) == 0 {
                    let next = set | (1 << j), u = t + time[i][j] + found[j].seconds
                    if u < quickest[next * k + j] { quickest[next * k + j] = u; cameFrom[next * k + j] = i }
                }
            }
        }
        var order: [Int] = []
        if var set = choice?.set, var i = choice?.last {
            while i >= 0 { order.insert(i, at: 0); let b = cameFrom[set * k + i]; set &= ~(1 << i); i = b }
        }

        // 3. Fly it
        var legs: [Leg] = [], arrivals: [Float] = [], clock: Float = 0, at = home, path = [centers[home]]
        func fly(to cell: Int) {
            let route = Self.route(from: at, to: cell, fits: reachable, centers: centers, width: g.width)
            for (a, b) in zip(route, route.dropFirst()) {
                let t = simd_distance(a, b) / Self.speed
                legs.append(Leg(start: clock, end: clock + t, from: a, to: b))
                clock += t
            }
            path += route.dropFirst()
            at = cell
        }
        for i in order {
            fly(to: found[i].cell)
            arrivals.append(clock)
            legs.append(Leg(start: clock, end: clock + found[i].seconds, from: centers[at], to: centers[at]))
            clock += found[i].seconds
        }
        if !order.isEmpty { fly(to: home) }

        grid = g
        floor = g.inside
        secondsBefore = before
        self.battery = battery
        stops = order.map { found[$0] }
        later = found.indices.filter { !order.contains($0) }.map { found[$0] }
        duration = clock
        self.path = path
        self.legs = legs
        self.arrivals = arrivals
        hasPhoto = photographed || order.contains { if case .photo = found[$0].reason { return true } else { return false } }

        var measured = [[Float]](repeating: [], count: n), l = 0, t = Self.tick
        while t <= clock {
            while l < legs.count - 1, legs[l].end < t { l += 1 }
            let q = legs[l], p = q.from + (q.to - q.from) * min(1, max(0, (t - q.start) / max(q.end - q.start, 1e-6)))
            for i in need where Self.measures(from: p, centers[i], walls, objects) { measured[i].append(t) }
            t += Self.tick
        }
        self.measured = measured
    }

    let hasPhoto: Bool

    /// Same drone, same battery, again and again: how many flights until nothing useful is left? nil = it never gets there
    static func flightsNeeded(survey: RobotSurvey, first: NextFlight, limit: Int = 8) -> Int? {
        var flight = first, count = 0
        while count < limit {
            if flight.stops.isEmpty { return flight.later.isEmpty ? count : nil }
            count += 1
            guard let next = NextFlight(survey: survey, readings: survey.readings, battery: first.battery, after: flight) else { return nil }
            flight = next
        }
        return nil
    }

    // MARK: - Geometry

    /// Would hovering at `p` measure the floor at `q`? Close enough, and no wall or object in between
    private static func measures(from p: SIMD2<Float>, _ q: SIMD2<Float>, _ walls: [Segment2D], _ objects: [Footprint2D]) -> Bool {
        simd_distance(p, q) <= RobotSurvey.reach
            && !walls.contains { RoomLayout.intersection(p, q, $0.a, $0.b) != nil }
            && !(1..<5).contains { k in objects.contains { $0.contains(p + (q - p) * Float(k) / 5) } }
    }

    private static func sees(_ p: SIMD2<Float>, _ o: Footprint2D, _ walls: [Segment2D]) -> Bool {
        !walls.contains { RoomLayout.intersection(p, o.center, $0.a, $0.b) != nil }
    }

    /// Shortest way from one square to every other, in squares (Dijkstra)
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

    private static func route(from a: Int, to b: Int, fits: [Bool], centers: [SIMD2<Float>], width: Int) -> [SIMD2<Float>] {
        let cost = search(from: b, fits: fits, width: width)
        guard cost[a].isFinite else { return [centers[a]] }
        var cells = [a]
        while let i = cells.last, i != b, let next = neighbors(of: i, fits: fits, width: width).min(by: { cost[$0.0] + $0.1 < cost[$1.0] + $1.1 }) { cells.append(next.0) }
        // Straighten it: skip ahead as long as the straight line stays on squares where the drone fits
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
