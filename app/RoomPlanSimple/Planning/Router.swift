/*
Scan-to-Plan addition (not part of the original sample).

The router: grid A* that finds the walk with the LEAST DOSE, not the shortest walk.
Pure Foundation + simd, so it is tested on the Mac like the heat map.

Grid = the same layout as heatmap.json (0.1 m cells, row-major, origin = lower corner of cell (0,0)).
Blocked cells: outside the floor outline, on a wall (except where a door/opening cuts the wall open),
or inside an object's footprint (objects are obstacles, even though real ones are sometimes low or soft).

Step cost  = dose taken on that step + a tiny distance term
Dose       = dose rate (from the heat map) x time of the step, time = distance / walking speed
Uncertain  = far from any reading the heat map is a guess, so those cells are charged a pessimistic rate.
Everything is SIMULATED; numbers are illustrative, not operational.
*/

import Foundation
import simd

struct RouterSettings {
    var walkingSpeed = 0.5                 // m/s, in protective gear (PRD default)
    var distanceCostPerMeter = 1e-5        // uSv-equivalent per meter: a tie-breaker, so equal-dose routes pick the shorter one
    /// Cells farther than `uncertaintyStart` m from any reading are charged extra rate, up to
    /// `uncertaintyFractionOfPeak` x the hottest cell's rate once they are `uncertaintyStart + uncertaintyRamp` m away.
    var uncertaintyStart: Float = 0.5
    var uncertaintyRamp: Float = 2.0
    var uncertaintyFractionOfPeak: Float = 0.25
    var robotMargin: Float = 0.05          // m of clearance around objects
    var timeAtObjectSeconds = 60.0         // how long the crew works at the objective (planner setting, assumed)
    var doseLimitMicroSv = 1000.0          // 100 mrem per job, an example; a planner sets the real one
}

struct RoutePlan {
    let points: [SIMD2<Float>]             // (x, z) cell centers, entry -> objective -> exit
    let objectiveIndex: Int                // index in `points` where the objective is
    let entry: SIMD2<Float>
    let objective: SIMD2<Float>
    let hottest: SIMD2<Float>
    let doseIn: Double                     // uSv, entry -> objective
    let doseOut: Double                    // uSv, objective -> exit
    let doseAtObjective: Double            // uSv while working there
    let walkSeconds: Double                // in + out
    let lengthMeters: Double
    let rateAtObjective: Double            // uSv/h
    let stayLimitMinutes: Double           // how long you could stay before the budget runs out
    let anchors: [SIMD2<Float>]            // the points the route visits (entry, any dragged points, objective, exit)
    let anchorPointIndex: [Int]            // index in `points` of each anchor
    let objectiveAnchor: Int               // which anchor is the objective
    var totalDose: Double { doseIn + doseAtObjective + doseOut }
}

struct RouteGrid {
    let heat: HeatMapGrid
    let blocked: [Bool]
    let settings: RouterSettings
    let peak: Float

    var width: Int { heat.width }
    var height: Int { heat.height }

    // MARK: - Build the grid

    init(heat: HeatMapGrid, room: RoomLayout, settings: RouterSettings = RouterSettings()) {
        self.heat = heat
        self.settings = settings
        self.peak = zip(heat.values, heat.inside).filter { $0.1 }.map { $0.0 }.max() ?? 0

        var blocked = heat.inside.map { !$0 }
        let res = heat.resolution, walls = room.walls.map { w in (wall: w, doors: room.passages.filter { room.isIn(w, $0) }) }
        for row in 0..<heat.height {
            for col in 0..<heat.width {
                let i = row * heat.width + col
                if blocked[i] { continue }
                let c = heat.cellCenter(col: col, row: row)
                // Wall: the cell center is within 0.75 cells of a wall line (0.75 so a diagonal step can't squeeze through).
                // Doors and openings cut open the wall they're in, not another wall that ends next to them.
                if walls.contains(where: { RouteGrid.distance(from: c, to: $0.wall) < res * 0.75 && !RoomLayout.near(c, in: $0.doors, within: 0.3) }) { blocked[i] = true; continue }
                if room.objects.contains(where: { $0.contains(c, margin: settings.robotMargin) }) { blocked[i] = true }
            }
        }
        self.blocked = blocked
    }

    static func distance(from p: SIMD2<Float>, to s: Segment2D) -> Float {
        let ab = s.b - s.a
        let len2 = simd_dot(ab, ab)
        let t = len2 > 0 ? min(max(simd_dot(p - s.a, ab) / len2, 0), 1) : 0
        return simd_distance(p, s.a + ab * t)
    }

    // MARK: - Cells

    func cell(of p: SIMD2<Float>) -> (col: Int, row: Int)? {
        let col = Int(((p.x - heat.originX) / heat.resolution).rounded(.down))
        let row = Int(((p.y - heat.originZ) / heat.resolution).rounded(.down))
        guard col >= 0, col < width, row >= 0, row < height else { return nil }
        return (col, row)
    }

    func isFree(_ col: Int, _ row: Int) -> Bool {
        col >= 0 && col < width && row >= 0 && row < height && !blocked[row * width + col]
    }

    /// The free cell closest to p (searches outward ring by ring; nil if the grid has no free cell)
    func nearestFreeCell(to p: SIMD2<Float>) -> (col: Int, row: Int)? {
        let start = cell(of: p) ?? (min(max(Int((p.x - heat.originX) / heat.resolution), 0), width - 1),
                                    min(max(Int((p.y - heat.originZ) / heat.resolution), 0), height - 1))
        var best: (col: Int, row: Int)?
        var bestD = Float.greatestFiniteMagnitude
        for radius in 0...max(width, height) {
            if best != nil, Float(radius - 1) * heat.resolution > bestD { break }
            for row in (start.row - radius)...(start.row + radius) {
                for col in (start.col - radius)...(start.col + radius) {
                    guard max(abs(col - start.col), abs(row - start.row)) == radius, isFree(col, row) else { continue }
                    let d = simd_distance(heat.cellCenter(col: col, row: row), p)
                    if d < bestD { bestD = d; best = (col, row) }
                }
            }
        }
        return best
    }

    // MARK: - Cost

    /// Dose rate (uSv/h) the planner assumes for a cell: the estimate plus a penalty where the map is a guess
    func plannedRate(_ index: Int) -> Double {
        let s = settings
        let unc = heat.uncertainty[index]
        let ramp = min(max((unc - s.uncertaintyStart) / s.uncertaintyRamp, 0), 1)
        // Capped at the red level: next to a strong source the peak is huge, and unknown floor would look worse than standing beside it
        return Double(heat.values[index] + s.uncertaintyFractionOfPeak * min(peak, Float(DoseWords.high)) * ramp)
    }

    private func stepCost(from a: Int, to b: Int, distance: Float) -> Double {
        let hours = Double(distance) / settings.walkingSpeed / 3600
        return 0.5 * (plannedRate(a) + plannedRate(b)) * hours + settings.distanceCostPerMeter * Double(distance)
    }

    // MARK: - A*

    private static let moves: [(dc: Int, dr: Int, length: Float)] = {
        var m: [(Int, Int, Float)] = []
        for dr in -1...1 { for dc in -1...1 where dc != 0 || dr != 0 { m.append((dc, dr, (dc != 0 && dr != 0) ? Float(2).squareRoot() : 1)) } }
        return m
    }()

    /// Cheapest-dose path between two free cells (8 directions, no cutting corners). nil if not connected.
    func findPath(from start: (col: Int, row: Int), to goal: (col: Int, row: Int)) -> [(col: Int, row: Int)]? {
        guard isFree(start.col, start.row), isFree(goal.col, goal.row) else { return nil }
        let startI = start.row * width + start.col, goalI = goal.row * width + goal.col
        var g = [Double](repeating: .infinity, count: width * height)
        var cameFrom = [Int](repeating: -1, count: width * height)
        var closed = [Bool](repeating: false, count: width * height)
        var open = MinHeap()
        g[startI] = 0
        open.push(priority: heuristic(startI, goalI), index: startI)

        while let (_, current) = open.pop() {
            if closed[current] { continue }
            closed[current] = true
            if current == goalI { break }
            let col = current % width, row = current / width
            for m in RouteGrid.moves {
                let nc = col + m.dc, nr = row + m.dr
                guard isFree(nc, nr) else { continue }
                if m.dc != 0 && m.dr != 0 && (!isFree(col + m.dc, row) || !isFree(col, row + m.dr)) { continue }   // no squeezing past a corner
                let n = nr * width + nc
                if closed[n] { continue }
                let cost = g[current] + stepCost(from: current, to: n, distance: m.length * heat.resolution)
                if cost < g[n] {
                    g[n] = cost
                    cameFrom[n] = current
                    open.push(priority: cost + heuristic(n, goalI), index: n)
                }
            }
        }
        guard g[goalI] < .infinity else { return nil }
        var path: [(col: Int, row: Int)] = []
        var i = goalI
        while i != -1 { path.append((i % width, i / width)); i = cameFrom[i] }
        return path.reversed()
    }

    /// Straight-line distance x the distance term: never more than the real remaining cost (dose is never negative), so A* stays exact
    private func heuristic(_ a: Int, _ b: Int) -> Double {
        let dc = Double(a % width - b % width), dr = Double(a / width - b / width)
        return (dc * dc + dr * dr).squareRoot() * Double(heat.resolution) * settings.distanceCostPerMeter
    }

    /// Cells you can walk to from `start` (flood fill, same rules as A*)
    func reachable(from start: (col: Int, row: Int)) -> [Bool] {
        var seen = [Bool](repeating: false, count: width * height)
        guard isFree(start.col, start.row) else { return seen }
        var stack = [start.row * width + start.col]
        seen[stack[0]] = true
        while let current = stack.popLast() {
            let col = current % width, row = current / width
            for m in RouteGrid.moves {
                let nc = col + m.dc, nr = row + m.dr
                guard isFree(nc, nr), !seen[nr * width + nc] else { continue }
                if m.dc != 0 && m.dr != 0 && (!isFree(col + m.dc, row) || !isFree(col, row + m.dr)) { continue }
                seen[nr * width + nc] = true
                stack.append(nr * width + nc)
            }
        }
        return seen
    }

    /// Meters to walk from `start` to every cell, by the shortest way (same moves as A*). Infinity = no way
    func walkingMeters(from start: (col: Int, row: Int)) -> [Double] {
        var g = [Double](repeating: .infinity, count: width * height), closed = [Bool](repeating: false, count: width * height), open = MinHeap()
        guard isFree(start.col, start.row) else { return g }
        g[start.row * width + start.col] = 0
        open.push(priority: 0, index: start.row * width + start.col)
        while let (_, current) = open.pop() {
            if closed[current] { continue }
            closed[current] = true
            let col = current % width, row = current / width
            for m in RouteGrid.moves {
                let nc = col + m.dc, nr = row + m.dr
                guard isFree(nc, nr) else { continue }
                if m.dc != 0 && m.dr != 0 && (!isFree(col + m.dc, row) || !isFree(col, row + m.dr)) { continue }
                let n = nr * width + nc, cost = g[current] + Double(m.length * heat.resolution)
                if cost < g[n] { g[n] = cost; open.push(priority: cost, index: n) }
            }
        }
        return g
    }

    // MARK: - The default mission

    /// entry -> objective -> exit (exit = entry).
    /// Objective = the free, reachable cell nearest to the hottest cell (a RULE, not AI: the source usually sits inside an object you can't stand in).
    /// A chosen `objective` (from a tap) replaces the rule; it is snapped to the nearest walkable cell.
    func planMission(entry: SIMD2<Float>, objective chosen: SIMD2<Float>? = nil, exit: SIMD2<Float>? = nil) -> RoutePlan? {
        guard let hotIndex = (0..<heat.values.count).filter({ heat.inside[$0] }).max(by: { heat.values[$0] < heat.values[$1] }),
              let entryCell = nearestFreeCell(to: entry) else { return nil }
        let exitCell = exit.flatMap { nearestFreeCell(to: $0) } ?? entryCell
        let hottest = heat.cellCenter(col: hotIndex % width, row: hotIndex / width)

        let canReach = reachable(from: entryCell)
        var objectiveCell: (col: Int, row: Int)?
        var bestD = Float.greatestFiniteMagnitude
        let pickedCell = chosen.flatMap { nearestFreeCell(to: $0) }
        if let pickedCell { objectiveCell = pickedCell }                                          // the user's pick wins
        for i in 0..<canReach.count where canReach[i] && pickedCell == nil {
            let d = simd_distance(heat.cellCenter(col: i % width, row: i / width), hottest)
            if d < bestD { bestD = d; objectiveCell = (i % width, i / width) }
        }
        guard let objCell = objectiveCell else { return nil }
        let center = { (c: (col: Int, row: Int)) in self.heat.cellCenter(col: c.col, row: c.row) }
        return planThrough(anchors: [center(entryCell), center(objCell), center(exitCell)], objectiveAnchor: 1,
                           hottest: hottest, allowCutThrough: false)
    }

    // MARK: - Routes through chosen points (dragging the path)

    /// A route that visits `anchors` in order (entry first, exit last; `objectiveAnchor` is where the crew works).
    /// Between two anchors it uses the cheapest-dose path (A*). If an anchor sits where the scan says "blocked",
    /// or no path exists, and `allowCutThrough` is true, that stretch is a straight line: the person who is
    /// standing in the room said "we can pass here", and that call is theirs.
    /// `followStraight` = the points came from a drawing the person trusts: between two points, walk the straight line
    /// they drew if it is clear, and only fall back to the cheapest-dose path (A*) where the line would hit a wall or box.
    func planThrough(anchors: [SIMD2<Float>], objectiveAnchor: Int, hottest: SIMD2<Float>? = nil, allowCutThrough: Bool = true,
                     followStraight: Bool = false) -> RoutePlan? {
        guard anchors.count >= 2, objectiveAnchor >= 0, objectiveAnchor < anchors.count else { return nil }
        let cells = anchors.map { clampedCell(of: $0) }
        var all: [(col: Int, row: Int)] = [cells[0]]
        var anchorIndex = [0]
        var walked: [String: [(col: Int, row: Int)]] = [:]
        for k in 0..<(cells.count - 1) {
            let a = cells[k], b = cells[k + 1]
            var segment: [(col: Int, row: Int)]?
            // Walking a stretch you already walked, the other way (a retrace): use exactly the same cells, reversed
            if let earlier = walked["\(b.col),\(b.row)>\(a.col),\(a.row)"] { segment = earlier.reversed() }
            if segment == nil, followStraight, isFree(a.col, a.row), isFree(b.col, b.row) {
                let line = straightLine(from: a, to: b)
                if line.allSatisfy({ isFree($0.col, $0.row) }) { segment = line }          // the drawn line is clear: keep it
            }
            if segment == nil && isFree(a.col, a.row) && isFree(b.col, b.row) { segment = findPath(from: a, to: b) }
            if segment == nil {
                guard allowCutThrough else { return nil }
                segment = straightLine(from: a, to: b)
            }
            walked["\(a.col),\(a.row)>\(b.col),\(b.row)"] = segment!
            all += segment!.dropFirst()
            anchorIndex.append(all.count - 1)
        }
        let objIndex = anchorIndex[objectiveAnchor]
        let (doseIn, lenIn) = dose(of: Array(all[0...objIndex]))
        let (doseOut, lenOut) = dose(of: Array(all[objIndex...]))
        let objCell = cells[objectiveAnchor]
        let rate = Double(heat.values[objCell.row * width + objCell.col])
        let atObjective = rate * settings.timeAtObjectSeconds / 3600
        let remaining = settings.doseLimitMicroSv - doseIn - doseOut
        let stay = rate > 1e-9 ? max(remaining, 0) / rate * 60 : .infinity
        let hot = hottest ?? (0..<heat.values.count).filter({ heat.inside[$0] }).max(by: { heat.values[$0] < heat.values[$1] })
            .map { heat.cellCenter(col: $0 % width, row: $0 / width) } ?? anchors[objectiveAnchor]
        return RoutePlan(points: all.map { heat.cellCenter(col: $0.col, row: $0.row) }, objectiveIndex: objIndex,
                         entry: heat.cellCenter(col: cells[0].col, row: cells[0].row),
                         objective: heat.cellCenter(col: objCell.col, row: objCell.row), hottest: hot,
                         doseIn: doseIn, doseOut: doseOut, doseAtObjective: atObjective,
                         walkSeconds: (lenIn + lenOut) / settings.walkingSpeed, lengthMeters: lenIn + lenOut,
                         rateAtObjective: rate, stayLimitMinutes: stay,
                         anchors: cells.map { heat.cellCenter(col: $0.col, row: $0.row) }, anchorPointIndex: anchorIndex,
                         objectiveAnchor: objectiveAnchor)
    }

    private func clampedCell(of p: SIMD2<Float>) -> (col: Int, row: Int) {
        (min(max(Int(((p.x - heat.originX) / heat.resolution).rounded(.down)), 0), width - 1),
         min(max(Int(((p.y - heat.originZ) / heat.resolution).rounded(.down)), 0), height - 1))
    }

    /// Cells along a straight line from a to b, one step at a time (so neighbours are always adjacent)
    private func straightLine(from a: (col: Int, row: Int), to b: (col: Int, row: Int)) -> [(col: Int, row: Int)] {
        let steps = max(abs(b.col - a.col), abs(b.row - a.row), 1)
        return (0...steps).map { i in
            let f = Float(i) / Float(steps)
            return (a.col + Int((Float(b.col - a.col) * f).rounded()), a.row + Int((Float(b.row - a.row) * f).rounded()))
        }
    }

    /// Dose (uSv) and length (m) of walking a path, using the heat map estimate (not the pessimistic planning rate)
    func dose(of path: [(col: Int, row: Int)]) -> (dose: Double, length: Double) {
        var total = 0.0, length = 0.0
        for k in 1..<max(path.count, 1) {
            let a = path[k - 1], b = path[k]
            let d = Double(heat.resolution) * ((a.col != b.col && a.row != b.row) ? 2.0.squareRoot() : 1)
            let rate = 0.5 * Double(heat.values[a.row * width + a.col] + heat.values[b.row * width + b.col])
            total += rate * d / settings.walkingSpeed / 3600
            length += d
        }
        return (total, length)
    }
}

// MARK: - Drawn routes: clean up a finger sketch

extension RouteGrid {

    /// A finger stroke -> a few key points. Two clean-ups for human error:
    ///  1. simplify: drop wobble (Ramer-Douglas-Peucker: keep a point only if the line bends more than `tolerance` meters there)
    ///  2. snap: a point that landed on a blocked spot moves to the nearest free floor if one is within `snapRadius`
    /// The planner then joins the key points with the cheapest-dose path, which keeps the route out of walls and boxes.
    func cleanSketch(_ stroke: [SIMD2<Float>], tolerance: Float = 0.3, snapRadius: Float = 0.4) -> [SIMD2<Float>] {
        guard stroke.count >= 2 else { return stroke }
        return RouteGrid.simplify(stroke, tolerance: tolerance).map { p in
            if let c = cell(of: p), isFree(c.col, c.row) { return p }
            if let free = nearestFreeCell(to: p) {
                let center = heat.cellCenter(col: free.col, row: free.row)
                if simd_distance(center, p) <= snapRadius { return center }
            }
            return p                                          // can't snap: keep it (the person may mean to cut through)
        }
    }

    static func simplify(_ pts: [SIMD2<Float>], tolerance: Float) -> [SIMD2<Float>] {
        guard pts.count > 2, let a = pts.first, let b = pts.last else { return pts }
        var farthest = 0, farthestD: Float = 0
        for i in 1..<(pts.count - 1) {
            let d = distance(from: pts[i], to: Segment2D(a: a, b: b))
            if d > farthestD { farthestD = d; farthest = i }
        }
        guard farthestD > tolerance else { return [a, b] }
        let left = simplify(Array(pts[0...farthest]), tolerance: tolerance)
        let right = simplify(Array(pts[farthest...]), tolerance: tolerance)
        return left + right.dropFirst()
    }
}

/// A small priority queue (smallest priority first) for A*
struct MinHeap {
    private var items: [(priority: Double, index: Int)] = []

    mutating func push(priority: Double, index: Int) {
        items.append((priority, index))
        var i = items.count - 1
        while i > 0 {
            let parent = (i - 1) / 2
            if items[parent].priority <= items[i].priority { break }
            items.swapAt(parent, i)
            i = parent
        }
    }

    mutating func pop() -> (Double, Int)? {
        guard let top = items.first else { return nil }
        let last = items.removeLast()
        if !items.isEmpty {
            items[0] = last
            var i = 0
            while true {
                let l = 2 * i + 1, r = l + 1
                var smallest = i
                if l < items.count && items[l].priority < items[smallest].priority { smallest = l }
                if r < items.count && items[r].priority < items[smallest].priority { smallest = r }
                if smallest == i { break }
                items.swapAt(smallest, i)
                i = smallest
            }
        }
        return (top.priority, top.index)
    }
}

/// route.json (docs/ARCHITECTURE.md), plus a few extra fields so a saved route can be understood later:
/// where it started, the objective, and which tags it was avoiding. Everything is SIMULATED.
struct RouteFile: Codable {
    let points: [[Float]]                 // [x, y, z] per point, scan frame, y = floor level
    let totalDose: Double                 // uSv, in + time at objective + out
    let walkTimeMin: Double
    let doseLimit: Double
    let stayLimitMin: Double?             // nil = no limit (no dose at the objective)
    let entry: [Float]                    // [x, z]
    let objective: [Float]                // [x, z]
    let avoidedTags: [String]             // ids of tags with "route avoids this" that were in force
    let anchors: [[Float]]                // [x, z] of every point the route visits (entry, dragged points, objective, exit)
    let objectiveAnchor: Int              // which anchor is the objective
    let edited: Bool                      // true = the person dragged the route by hand
    let followsDrawing: Bool?             // true = the route was drawn: it follows the drawn line instead of re-optimizing
    let simulated: Bool
    var by: String?                       // who made or changed it last (nil = no name known)
    var at: String?                       // when, ISO-8601

    enum CodingKeys: String, CodingKey {
        case points, by, at
        case totalDose = "total_dose_uSv"
        case walkTimeMin = "walk_time_min"
        case doseLimit = "dose_limit_uSv"
        case stayLimitMin = "stay_limit_min"
        case entry, objective
        case avoidedTags = "avoided_tags"
        case anchors, objectiveAnchor = "objective_anchor", edited, followsDrawing = "follows_drawing"
        case simulated
    }

    /// Everything that draws or walks a route counts on these, so a damaged file (or a bad one from someone else) has to fail here
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        points = try c.decode([[Float]].self, forKey: .points)
        totalDose = try c.decode(Double.self, forKey: .totalDose)
        walkTimeMin = try c.decode(Double.self, forKey: .walkTimeMin)
        doseLimit = try c.decode(Double.self, forKey: .doseLimit)
        stayLimitMin = try c.decodeIfPresent(Double.self, forKey: .stayLimitMin)
        entry = try c.decode([Float].self, forKey: .entry)
        objective = try c.decode([Float].self, forKey: .objective)
        avoidedTags = try c.decode([String].self, forKey: .avoidedTags)
        anchors = try c.decode([[Float]].self, forKey: .anchors)
        objectiveAnchor = try c.decode(Int.self, forKey: .objectiveAnchor)
        edited = try c.decode(Bool.self, forKey: .edited)
        followsDrawing = try c.decodeIfPresent(Bool.self, forKey: .followsDrawing)
        simulated = try c.decode(Bool.self, forKey: .simulated)
        by = try c.decodeIfPresent(String.self, forKey: .by)
        at = try c.decodeIfPresent(String.self, forKey: .at)
        func fine(_ p: [Float], _ n: Int) -> Bool { p.count == n && p.allSatisfy { $0.isFinite && abs($0) <= SurveyFiles.farthest } }
        guard !points.isEmpty, points.count <= 100_000, points.allSatisfy({ fine($0, 3) }), fine(entry, 2), fine(objective, 2),
              anchors.count <= 1000, anchors.allSatisfy({ fine($0, 2) }), [totalDose, walkTimeMin, doseLimit].allSatisfy({ $0 >= 0 && $0 < 1e12 })
        else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "route: a point is missing or impossible")) }
    }

    var floorPoints: [SIMD2<Float>] { points.filter { $0.count == 3 }.map { SIMD2($0[0], $0[2]) } }

    /// The same way, whoever made it
    func isSameRoute(as other: RouteFile) -> Bool {
        points == other.points && anchors == other.anchors && objective == other.objective && avoidedTags.sorted() == other.avoidedTags.sorted()
            && edited == other.edited && totalDose == other.totalDose
    }

    /// Index in `points` of the objective (for drawing a saved route without planning it again)
    var objectiveIndex: Int {
        guard objective.count == 2 else { return max(points.count - 1, 0) }
        func distance(_ p: [Float]) -> Float { simd_distance(SIMD2(p[0], p[2]), SIMD2(objective[0], objective[1])) }
        return points.indices.min { distance(points[$0]) < distance(points[$1]) } ?? 0
    }

    init(plan: RoutePlan, settings: RouterSettings, floorY: Float, avoidedTags: [String], edited: Bool = false, followsDrawing: Bool = false) {
        points = plan.points.map { [$0.x, floorY, $0.y] }
        totalDose = plan.totalDose
        walkTimeMin = plan.walkSeconds / 60
        doseLimit = settings.doseLimitMicroSv
        stayLimitMin = plan.stayLimitMinutes.isFinite ? plan.stayLimitMinutes : nil
        entry = [plan.entry.x, plan.entry.y]
        objective = [plan.objective.x, plan.objective.y]
        self.avoidedTags = avoidedTags
        anchors = plan.anchors.map { [$0.x, $0.y] }
        objectiveAnchor = plan.objectiveAnchor
        self.edited = edited
        self.followsDrawing = followsDrawing
        simulated = true
    }
}

extension RouteGrid {
    /// Where people come in: just inside the door that goes out of the scanned floor, the closest one to `start` (where the scan began).
    /// nil = no such door, or none you can walk to
    func doorIn(_ room: RoomLayout, near start: SIMD2<Float>) -> SIMD2<Float>? {
        func on(_ p: SIMD2<Float>) -> Bool {
            let c = Int(((p.x - heat.originX) / heat.resolution).rounded(.down)), r = Int(((p.y - heat.originZ) / heat.resolution).rounded(.down))
            return c >= 0 && c < width && r >= 0 && r < height && heat.inside[r * width + c]
        }
        let doors: [SIMD2<Float>] = room.passages.compactMap { d in
            let mid = (d.a + d.b) / 2, along = d.b - d.a
            guard simd_length(along) > 0.01 else { return nil }
            let side = simd_normalize(SIMD2(-along.y, along.x)) * 0.5, a = mid + side, b = mid - side
            return on(a) == on(b) ? nil : on(a) ? a : b
        }.sorted { simd_distance($0, start) < simd_distance($1, start) }
        // First the doors a person fits through all the way (a box beside a door can leave 30 cm), then any door there's a way from
        let walls = room.wallSegmentsWithDoorways(), body = RoomLayout.walkerRadius
        let fits = (0..<(width * height)).map { i -> Bool in
            let c = heat.cellCenter(col: i % width, row: i / width)
            return heat.inside[i] && !walls.contains { RouteGrid.distance(from: c, to: $0) < body } && !room.objects.contains { $0.contains(c, margin: body) }
        }
        func closest(_ p: SIMD2<Float>, in cells: [Int]) -> (cell: Int, far: Float)? {
            cells.map { ($0, simd_distance(heat.cellCenter(col: $0 % width, row: $0 / width), p)) }.min { $0.1 < $1.1 }
        }
        // It has to lead to the work: the highest estimate, seen from where a person can stand
        let peak = heat.values.indices.filter { heat.inside[$0] }.max { heat.values[$0] < heat.values[$1] }.map { heat.cellCenter(col: $0 % width, row: $0 / width) } ?? start
        let inWay = walls + room.objects.filter { !$0.contains(peak, margin: 0) }.flatMap(\.sides)
        let standing = fits.indices.filter { fits[$0] }, seesPeak = standing.filter { i in
            let c = heat.cellCenter(col: i % width, row: i / width)
            return simd_distance(c, peak) < 2 && !inWay.contains { RoomLayout.intersection(c, peak, $0.a, $0.b) != nil }
        }
        // From all of those spots at once: the closest one can be a pocket nobody gets into
        let begin = seesPeak.isEmpty ? closest(peak, in: standing).map { [$0.cell] } ?? [] : seesPeak
        if !begin.isEmpty {
            var seen = Set(begin), next = begin
            while let i = next.popLast() {
                for (dc, dr) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                    let c = i % width + dc, r = i / width + dr, k = r * width + c
                    if c >= 0, r >= 0, c < width, r < height, fits[k], seen.insert(k).inserted { next.append(k) }
                }
            }
            let reached = Array(seen)
            for door in doors {
                if let spot = closest(door, in: reached), spot.far < 0.6, isFree(spot.cell % width, spot.cell / width) { return heat.cellCenter(col: spot.cell % width, row: spot.cell / width) }
            }
        }
        guard let from = nearestFreeCell(to: start) else { return nil }
        for door in doors {
            guard let c = nearestFreeCell(to: door) else { continue }
            let spot = heat.cellCenter(col: c.col, row: c.row)
            if simd_distance(spot, door) < 0.6, (c.col == from.col && c.row == from.row) || findPath(from: from, to: c) != nil { return spot }
        }
        return nil
    }
}
