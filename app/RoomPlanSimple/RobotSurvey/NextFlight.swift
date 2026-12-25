/*
Scan-to-Plan addition.

After the first scan: what don't we know yet, and what should the next drone do about it on one battery?
Pure Foundation + simd, so tools/tests/run_robot_selftest.sh tests the same code the app runs.

REAL: where the first robot drove and how long it measured, so also what it missed.
SIMULATED: the drone, its battery and the flight. It shows what WOULD be measured, never what the reading would be.

Three things we don't know, on the heat map's own 10 cm squares:
- never measured: no reading within RobotSurvey.reach
- quick look: fewer than `enoughSeconds` of readings that close. The count could be luck
- unidentified: a big object with no photo

The plan:
1. Places to hover: take the spot that fixes the most, cross that floor off, repeat. Plus one photo stop per object.
2. For the 12 best places, try every combination (Held-Karp: the fastest order for each set) and keep the one with the
   highest score that still gets home before the reserve. If there's battery left, fit in more places where they cost the
   least extra time. The score is simple: floor fixed at the stops, not on the way. Plain rules and math, not AI.
*/

import Foundation
import simd

struct NextFlight {

    // MARK: Assumed. Change these and the plan changes
    /// Same speed as the first robot when it was moving (its middle value). A detector needs time, so slow is the point
    static let speed: Float = 0.09                  // m/s
    static let hoverSeconds: Float = 10
    static let photoSeconds: Float = 20
    /// Seconds of readings nearby to call it enough. Enough to trust the count a bit, NOT a sign that a place is clean or safe. At this room's quiet 1 count/s that is about 10 counts, give or take 3
    static let enoughSeconds: Float = 10
    /// Never planned to be used: the way home must fit before this
    static let reserveShare: Float = 0.2
    /// Room the drone needs around its middle. Cutting a corner between two 10 cm squares can get a few cm closer
    static let clearance: Float = 0.25
    static let smallestStop: Float = 0.10           // m2: less than this isn't worth a hover
    static let mostTogether = 12                    // tried in every combination: one more doubles the work
    static let mostPlaces = 40
    /// A quick look is worth half of never measured
    static let quickLookWorth: Float = 0.5
    /// "Hot" = the heat map's top two colors. Unknown floor beside it counts double
    static let hotBand = 3

    enum Knowledge: Int { case never, quickLook, enough }

    enum Reason { case floor(never: Double, quickLook: Double), photo(object: Int) }

    struct Stop {
        let position: SIMD2<Float>                  // (x, z)
        let reason: Reason
        let nearby: Double?                         // counts per second: hottest measured floor within 1 m. nil = none measured
        let isBesideHot: Bool
        fileprivate let cell: Int
        let worth: Float                            // m2, with the doubling and halving above
        var seconds: Float { if case .photo = reason { return NextFlight.photoSeconds } else { return NextFlight.hoverSeconds } }
    }

    private struct Leg { let start: Float, end: Float, from: SIMD2<Float>, to: SIMD2<Float> }

    let grid: HeatMapGrid
    let floor: [Bool]                               // open floor: in the room, not under an object
    let secondsBefore: [Float]                      // seconds measured nearby before this flight
    let battery: Float                              // seconds
    let stops: [Stop]                               // in flying order
    let later: [Stop]                               // useful, but this battery isn't enough
    let cannotMeasure: Double                       // m2 of unknown floor this drone can't get close enough to at all
    let duration: Float                             // seconds, home to home
    let path: [SIMD2<Float>]
    private let legs: [Leg]
    private let arrivals: [Float]                   // when it gets to each stop
    private let measured: [[Float]]                 // per square: the moments (every `tick`) it was close enough, in order
    private static let tick: Float = 0.5

    var reserve: Float { battery * Self.reserveShare }
    func center(_ i: Int) -> SIMD2<Float> { grid.cellCenter(col: i % grid.width, row: i / grid.width) }

    // MARK: - What do we know?

    /// Seconds the survey measured within reach of each square. Uses the clock, not the number of readings, so a detector that
    /// reports ten times a second doesn't look ten times as thorough. A gap over 2 s counts as 2: nobody was measuring
    static func secondsMeasured(_ readings: [Reading], on g: HeatMapGrid, layout: RoomLayout) -> [Float] {
        let walls = layout.wallSegmentsWithDoorways()          // the same rule as for the drone: a wall or object in between doesn't count
        let gaps = zip(readings, readings.dropFirst()).map { Float(min(max($1.timestamp - $0.timestamp, 0.001), 2)) }
        let lengths = [min(gaps.first ?? 1, 1)] + gaps
        let spots = readings.map { SIMD2($0.position.x, $0.position.z) }
        var out = [Float](repeating: 0, count: g.width * g.height)
        for (p, length) in zip(spots, lengths) {
            for i in around(p, g) where g.inside[i] && measures(from: p, g.cellCenter(col: i % g.width, row: i / g.width), walls, layout.objects) { out[i] += length }
        }
        return out
    }

    /// The squares that could be within reach of a place, so nothing has to look through the whole building
    private static func around(_ p: SIMD2<Float>, _ g: HeatMapGrid, _ reach: Float = RobotSurvey.reach) -> [Int] {
        guard p.x.isFinite, p.y.isFinite, abs(p.x) < 1e5, abs(p.y) < 1e5 else { return [] }
        let c0 = max(0, Int(((p.x - reach - g.originX) / g.resolution).rounded(.down))), c1 = min(g.width - 1, Int(((p.x + reach - g.originX) / g.resolution).rounded(.up)))
        let r0 = max(0, Int(((p.y - reach - g.originZ) / g.resolution).rounded(.down))), r1 = min(g.height - 1, Int(((p.y + reach - g.originZ) / g.resolution).rounded(.up)))
        guard c0 <= c1, r0 <= r1 else { return [] }
        return (r0...r1).flatMap { r in (c0...c1).map { r * g.width + $0 } }
    }

    static func knowledge(_ seconds: Float) -> Knowledge { seconds <= 0 ? .never : seconds.rounded() < enoughSeconds ? .quickLook : .enough }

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
        let before = previous.map { p in (0..<n).map { p.secondsMeasured($0, at: p.duration) } } ?? Self.secondsMeasured(readings, on: g, layout: survey.layout)
        let walls = survey.layout.wallSegmentsWithDoorways(), objects = survey.layout.objects

        // Where it fits, and can get to from the way in (where the first robot came out). It doesn't fly over objects: nobody knows how tall they are
        let fits = (0..<n).map { i in
            g.inside[i] && !walls.contains { Self.distance(centers[i], $0.a, $0.b) < Self.clearance }
                && !objects.contains { Self.distance(centers[i], to: $0) < Self.clearance }
        }
        let door = SIMD2(last.position.x, last.position.z)
        // Never the other side of a wall: that would be a room the robot wasn't in
        guard let home = (0..<n).filter({ i in fits[i] && !walls.contains { RoomLayout.intersection(door, centers[i], $0.a, $0.b) != nil } }).min(by: { simd_distance(centers[$0], door) < simd_distance(centers[$1], door) }) else { return nil }
        let fromHome = Self.search(from: home, fits: fits, width: g.width)
        let places = (0..<n).filter { fromHome[$0].isFinite }
        let reachable = fromHome.map(\.isFinite)

        func nearby(_ p: Int) -> Double? {
            Self.around(centers[p], g, 1).filter { g.inside[$0] && g.uncertainty[$0] <= reach && simd_distance(centers[$0], centers[p]) <= 1 }.map { Double(g.values[$0]) }.max()
        }
        func isHot(_ v: Double?) -> Bool { v.map { RadiationBands.band(forFractionOfPeak: $0 / survey.peak) >= Self.hotBand } ?? false }

        // 1. Places worth a hover
        let square = g.resolution * g.resolution
        let need = (0..<n).filter { g.inside[$0] && Self.knowledge(before[$0]) != .enough }, isNeeded = Set(need)
        let value = before.map { Self.knowledge($0) == .never ? square : square * Self.quickLookWorth }
        var fixes = [Int: Set<Int>](), score = [Int: Float]()
        for p in places {
            let f = Set(Self.around(centers[p], g).filter { isNeeded.contains($0) && Self.measures(from: centers[p], centers[$0], walls, objects) })
            if !f.isEmpty { fixes[p] = f; score[p] = f.reduce(0) { $0 + value[$1] } }
        }
        cannotMeasure = Double(Float(isNeeded.subtracting(fixes.values.reduce(into: Set<Int>()) { $0.formUnion($1) }).count) * square)

        var found: [Stop] = []
        // One photo of every object without one, on the side with the highest readings and not the side nearest the door
        var photographed = previous?.photographed ?? []
        for (index, o) in objects.enumerated() where !photographed.contains(index) {
            let beside = (0..<n).filter { g.inside[$0] && g.uncertainty[$0] <= reach && Self.distance(centers[$0], to: o) <= 0.5 }
            let highest = beside.max { g.values[$0] < g.values[$1] }
            let views = places.filter { (0.4...1.0).contains(Self.distance(centers[$0], to: o)) && Self.sees(centers[$0], o, walls) }
            guard let p = views.min(by: { a, b in highest.map { simd_distance(centers[a], centers[$0]) < simd_distance(centers[b], centers[$0]) } ?? (fromHome[a] < fromHome[b]) }) else { continue }
            let hot = isHot(highest.map { Double(g.values[$0]) })
            found.append(Stop(position: centers[p], reason: .photo(object: index), nearby: nearby(p), isBesideHot: hot, cell: p, worth: hot ? 2 : 1))
        }
        for _ in 0..<Self.mostPlaces {
            guard let best = score.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key, let cells = fixes[best],
                  Float(cells.count) * square >= Self.smallestStop - 0.0001 else { break }
            let never = Double(Float(cells.filter { Self.knowledge(before[$0]) == .never }.count) * square), v = nearby(best), hot = isHot(v)
            found.append(Stop(position: centers[best], reason: .floor(never: never, quickLook: Double(Float(cells.count) * square) - never),
                              nearby: v, isBesideHot: hot, cell: best, worth: score[best]! * (hot ? 2 : 1)))
            for p in Self.around(centers[best], g, 2 * reach) {                       // only these can share floor with it
                guard let f = fixes[p] else { continue }
                let rest = f.subtracting(cells)
                fixes[p] = rest.isEmpty ? nil : rest
                score[p] = rest.isEmpty ? nil : rest.reduce(0) { $0 + value[$1] }
            }
        }
        found.sort { ($0.worth, $1.cell) > ($1.worth, $0.cell) }

        // 2. The best set that fits in the battery. Times are for the lines it really flies
        let ends = found.map(\.cell) + [home], all = found.count
        let costs = ends.map { Self.search(from: $0, fits: reachable, width: g.width) }
        var routes = [[Int]: [SIMD2<Float>]](), time = [[Float]](repeating: [Float](repeating: 0, count: all + 1), count: all + 1)
        for a in 0...all {
            for b in 0..<a {
                let r = Self.route(from: ends[a], to: ends[b], cost: costs[b], fits: reachable, centers: centers, width: g.width)
                routes[[a, b]] = r
                routes[[b, a]] = r.reversed()
                time[a][b] = zip(r, r.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) } / Self.speed
                time[b][a] = time[a][b]
            }
        }
        let k = min(all, Self.mostTogether), budget = battery * (1 - Self.reserveShare)
        var quickest = [Float](repeating: .infinity, count: (1 << k) * max(k, 1)), cameFrom = [Int](repeating: -1, count: (1 << k) * max(k, 1))
        for i in 0..<k { quickest[(1 << i) * k + i] = time[i][all] + found[i].seconds }
        var choice: (set: Int, last: Int, worth: Float, time: Float)?
        for set in 1..<max(1 << k, 1) {
            let worth = (0..<k).reduce(Float(0)) { set & (1 << $1) != 0 ? $0 + found[$1].worth : $0 }
            for i in 0..<k where set & (1 << i) != 0 && quickest[set * k + i] <= budget {
                let t = quickest[set * k + i], total = t + time[i][all]
                if total <= budget, choice.map({ (worth, -total) > ($0.worth, -$0.time) }) ?? true { choice = (set, i, worth, total) }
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
        // Battery left? Fit in the others, best value for the extra time first
        var total = choice?.time ?? 0
        while true {
            var best: (stop: Int, at: Int, extra: Float)?
            for i in 0..<all where !order.contains(i) {
                for at in 0...order.count {
                    let a = at == 0 ? all : order[at - 1], b = at == order.count ? all : order[at]
                    let extra = time[a][i] + time[i][b] - time[a][b] + found[i].seconds
                    if total + extra <= budget, best.map({ found[i].worth / extra > found[$0.stop].worth / $0.extra }) ?? true { best = (i, at, extra) }
                }
            }
            guard let best else { break }
            order.insert(best.stop, at: best.at)
            total += best.extra
        }

        // 3. Fly it
        var legs: [Leg] = [], arrivals: [Float] = [], clock: Float = 0, at = all, path = [centers[home]]
        func fly(to next: Int) {
            let route = routes[[at, next]] ?? []
            for (a, b) in zip(route, route.dropFirst()) {
                let t = simd_distance(a, b) / Self.speed
                legs.append(Leg(start: clock, end: clock + t, from: a, to: b))
                clock += t
            }
            path += route.dropFirst()
            at = next
        }
        for i in order {
            fly(to: i)
            arrivals.append(clock)
            legs.append(Leg(start: clock, end: clock + found[i].seconds, from: found[i].position, to: found[i].position))
            clock += found[i].seconds
            if case .photo(let object) = found[i].reason { photographed.insert(object) }
        }
        if !order.isEmpty { fly(to: all) }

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
        self.photographed = photographed

        var measured = [[Float]](repeating: [], count: n), l = 0, t = Self.tick
        while t <= clock {
            while l < legs.count - 1, legs[l].end < t { l += 1 }
            let q = legs[l], p = q.from + (q.to - q.from) * min(1, max(0, (t - q.start) / max(q.end - q.start, 1e-6)))
            for i in Self.around(p, g) where isNeeded.contains(i) && Self.measures(from: p, centers[i], walls, objects) { measured[i].append(t) }
            t += Self.tick
        }
        self.measured = measured
    }

    private let photographed: Set<Int>              // objects with a photo, this flight and the ones before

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

    /// Shortest way from one square to every other, in squares (Dijkstra with a binary heap)
    private static func search(from start: Int, fits: [Bool], width: Int) -> [Float] {
        var cost = [Float](repeating: .infinity, count: fits.count), heap: [(cost: Float, cell: Int)] = [(0, start)]
        cost[start] = 0
        while let top = heap.first {
            let last = heap.removeLast()
            if !heap.isEmpty {                                                      // put the last one on top and let it sink
                var i = 0
                while true {
                    var child = 2 * i + 1
                    guard child < heap.count else { break }
                    if child + 1 < heap.count, heap[child + 1].cost < heap[child].cost { child += 1 }
                    guard heap[child].cost < last.cost else { break }
                    heap[i] = heap[child]
                    i = child
                }
                heap[i] = last
            }
            guard top.cost <= cost[top.cell] else { continue }                      // an older, longer way
            for (j, step) in neighbors(of: top.cell, fits: fits, width: width) where top.cost + step < cost[j] {
                cost[j] = top.cost + step
                var i = heap.count                                                  // add it at the bottom and let it rise
                heap.append((cost[j], j))
                while i > 0, heap[(i - 1) / 2].cost > cost[j] { heap[i] = heap[(i - 1) / 2]; i = (i - 1) / 2 }
                heap[i] = (cost[j], j)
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

    private static func route(from a: Int, to b: Int, cost: [Float], fits: [Bool], centers: [SIMD2<Float>], width: Int) -> [SIMD2<Float>] {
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
