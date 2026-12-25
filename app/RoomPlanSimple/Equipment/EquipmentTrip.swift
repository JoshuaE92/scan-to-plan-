/*
Scan-to-Plan addition (not part of the original sample).

"Can it get here?": can a machine drive from the entrance to the spot where it was placed?
A door check only compares widths. A long machine can pass that and still not make the turn (a couch around a corner),
so this searches over position AND direction.

How it works: Hybrid A*, the usual method for parking and driving robots. A state is where the machine's turning point is plus which way it
faces. From each state it may drive a little forward, drive a little back, or turn a little. Every state is checked against the walls
(doorways cut open), scanned objects and other placed equipment, with some space to spare on every side.
Getting it OUT is the same trip backwards, because every move can be undone.

When there is no way it says which of these it is: the spot itself, a door that is too narrow or too low, one or more things in the way,
or (only if the empty building fails too) not enough room to turn.

Assumptions: it travels in its smallest pose (the first configuration). It turns around one point: the middle of the tracks for the Brokk,
near the back axle for the Genie (its outside turning radius, 1.80 m, matches a turn of about 0.15 m around that axle).
Objects block at any height. Floor strength, slopes, thresholds and elevators can't be seen in a scan and are NOT checked.
A geometric visualization from approximate scan geometry, not proof of clearance. Pure Foundation + simd (tools/tests/run_trip_selftest.sh).
*/

import Foundation
import simd

struct TripSettings {
    var spare: Float = 0.05                // ASSUMED: m to keep free on every side and above (scans are off by a few cm)
    var speed = 0.5                        // ASSUMED: m/s indoors, for the playback
    var turnSpeed = 0.5                    // ASSUMED: radians per second
}

struct TripPose {
    let x: Float, z: Float, yaw: Float     // the model's origin, like EquipmentPlacement
    let time: Double
}

enum TripBlock: Equatable {
    case spotDoesNotFit
    case taller(height: Float, ceiling: Float)
    case doors(needs: Float, widest: Float, height: Float, tallest: Float)       // no door on the way is big enough; the best one there is
    case otherMachine                      // without the other placed equipment it gets there
    case severalThings                     // the empty building is fine, but moving one thing is not enough
    case object(Int)                       // index in RoomLayout.objects: without this one it gets there
    case noRoomToTurn
}

struct TripResult {
    let path: [TripPose]                   // all the way, or as close as it gets
    let blockedBy: TripBlock?              // nil = it gets there in this simulation
    var unknownDoorHeight = false          // a doorway on the way has no height in the scan: measure it
    var arrives: Bool { blockedBy == nil }
    var duration: Double { path.last?.time ?? 0 }

    var message: String {
        func m(_ v: Float) -> String { String(format: "%.2f m", v) }
        switch blockedBy {
        case nil: return "It gets there, and back out the same way." + (unknownDoorHeight ? " The scan has no height for a door on the way: measure it." : "")
        case .spotDoesNotFit: return "It doesn't fit in that spot."
        case .taller(let h, let c): return "It's \(m(h)) tall and the room is \(m(c)). It needs 5 cm to spare."
        case .doors(let needs, let widest, let height, let tallest):
            // Rounded the safe way, so it never says "needs 0.91, has 0.91"
            return widest < needs ? "The door is too narrow: it needs \(m((needs * 100 - 0.01).rounded(.up) / 100)), the widest one on the way is \(m((widest * 100 + 0.01).rounded(.down) / 100))."
                                  : "The door is too low: the machine is \(m(height)) tall, the door is \(m(tallest)). It needs 5 cm to spare."
        case .object: return "Something is in the way. If you move it, the machine gets there."
        case .otherMachine: return "Another machine is in the way."
        case .severalThings: return "More than one thing is in the way. The empty building would be fine."
        case .noRoomToTurn: return "The doors are wide enough, but we found no way for it to make the turn."
        }
    }

    func pose(at t: Double) -> TripPose? {
        guard let next = path.firstIndex(where: { $0.time > t }) else { return path.last }
        guard next > 0 else { return path.first }
        let a = path[next - 1], b = path[next], f = Float((t - a.time) / (b.time - a.time))
        return TripPose(x: a.x + (b.x - a.x) * f, z: a.z + (b.z - a.z) * f, yaw: a.yaw + remainder(b.yaw - a.yaw, 2 * .pi) * f, time: t)
    }
}

enum EquipmentTrip {

    /// Where the machine turns around, along its own length from the model's origin
    static func turningPoint(_ spec: EquipmentSpec) -> Float { spec.id == "genie-gs1932" ? -0.775 : 0 }

    /// `entrance` = a point near the door it comes in through (the nearest door or opening is used)
    static func check(_ p: EquipmentPlacement, in room: RoomLayout, others: [EquipmentPlacement] = [], entrance: SIMD2<Float>, settings s: TripSettings = TripSettings()) -> TripResult {
        guard let spec = p.spec, let c = spec.configurations.first else { return TripResult(path: [], blockedBy: .spotDoesNotFit) }
        // Quick search first. Only a finer one may say "stuck": the quick one misses tight ways through
        let near = others.filter { $0.id != p.id }, quick = Search(spec: spec, c: c, room: room, others: near, s: s, fine: false)
        let search = Search(spec: spec, c: c, room: room, others: near, s: s, fine: true)
        if let ceiling = room.wallHeight, c.height + s.spare > ceiling { return TripResult(path: [], blockedBy: .taller(height: c.height, ceiling: ceiling)) }
        let goal = search.state(of: p)
        guard search.fits(goal, skip: nil), search.onFloor(goal) else { return TripResult(path: [], blockedBy: .spotDoesNotFit) }
        let needs = c.width + 2 * s.spare, tall = c.height + s.spare
        func empty(objects: Bool, machines: Bool, skip: Int? = nil) -> Bool {
            var r = room; if objects { r.objects = [] }
            for fine in [false, true] {
                let e = Search(spec: spec, c: c, room: r, others: machines ? [] : near, s: s, fine: fine)
                if let from = e.start(near: entrance, skip: skip), e.run(from: from, to: goal, skip: skip).arrived { return true }
            }
            return false
        }
        /// What is in the way, now that the doors are known to be big enough
        func reason(stuckAt p: SIMD2<Float>) -> TripBlock {
            for i in room.objects.indices.sorted(by: { simd_distance(room.objects[$0].center, p) < simd_distance(room.objects[$1].center, p) }).prefix(3)
            where empty(objects: false, machines: false, skip: i) { return .object(i) }
            if !near.isEmpty, empty(objects: false, machines: true) { return .otherMachine }
            return (!room.objects.isEmpty || !near.isEmpty) && empty(objects: true, machines: true) ? .severalThings : .noRoomToTurn
        }
        guard let door = search.entranceDoor(near: entrance) else { return TripResult(path: [], blockedBy: .noRoomToTurn) }
        if door.width < needs || (door.height > 0 && door.height < tall) {
            return TripResult(path: [], blockedBy: .doors(needs: needs, widest: door.width, height: c.height, tallest: door.height))
        }
        guard let start = search.start(near: entrance) else { return TripResult(path: [], blockedBy: reason(stuckAt: entrance)) }

        func arrived(_ found: Search, _ path: [State]) -> TripResult {
            let blind = zip(room.passages, room.passageHeights).contains { gap, h in h <= 0 && path.contains { RouteGrid.distance(from: $0.at, to: gap) < 0.3 } }
            return TripResult(path: found.timed(path), blockedBy: nil, unknownDoorHeight: blind)
        }
        let first = quick.run(from: start, to: goal, skip: nil)
        if first.arrived { return arrived(quick, first.path) }
        let (path, there) = search.run(from: start, to: goal, skip: nil)
        if there { return arrived(search, path) }
        // Why not? First the doors: is there any way through doors that are big enough?
        if !search.connected(start, goal, needs: needs, height: tall) {
            let widest = search.widestWay(start, goal, height: 0), tallest = search.tallestWay(start, goal, needs: needs)
            return TripResult(path: search.timed(path), blockedBy: .doors(needs: needs, widest: widest, height: c.height, tallest: tallest))
        }
        return TripResult(path: search.timed(path), blockedBy: reason(stuckAt: path.last!.at))
    }

    // MARK: - The search

    fileprivate struct State { var at: SIMD2<Float>; var yaw: Float }     // `at` = the turning point

    fileprivate struct Search {
        let cell: Float, step: Float, turns: Int
        var turn: Float { 2 * .pi / Float(turns) }
        let c: EquipmentConfiguration, room: RoomLayout, s: TripSettings
        let pivot: Float
        let walls: [Segment2D]
        let blocks: [Footprint2D]                                         // objects first (same index), then other equipment
        let low: SIMD2<Float>, columns: Int, rows: Int

        init(spec: EquipmentSpec, c: EquipmentConfiguration, room: RoomLayout, others: [EquipmentPlacement], s: TripSettings, fine: Bool) {
            cell = fine ? 0.05 : 0.1; step = fine ? 0.08 : 0.15; turns = fine ? 72 : 32
            self.c = c; self.room = room; self.s = s; pivot = EquipmentTrip.turningPoint(spec)
            // A doorway that is too low is a wall for this machine
            walls = room.wallSegmentsWithDoorways() + zip(room.passages, room.passageHeights).filter { $0.1 > 0 && $0.1 < c.height + s.spare }.map(\.0)
            blocks = room.objects + others.compactMap { o in o.configuration.map(o.footprint) }
            let points = room.walls.flatMap { [$0.a, $0.b] }
            let lo = points.reduce(SIMD2(repeating: Float.infinity)) { simd_min($0, $1) } - 0.5, hi = points.reduce(SIMD2(repeating: -Float.infinity)) { simd_max($0, $1) } + 0.5
            low = lo; columns = Int(((hi.x - lo.x) / cell).rounded(.up)); rows = Int(((hi.y - lo.y) / cell).rounded(.up))
        }

        static func axis(_ yaw: Float) -> SIMD2<Float> { SIMD2(cos(yaw), -sin(yaw)) }
        func state(of p: EquipmentPlacement) -> State { State(at: SIMD2(p.x, p.z) + Self.axis(p.yaw) * pivot, yaw: p.yaw) }

        func footprint(_ q: State) -> Footprint2D {
            let x = Self.axis(q.yaw)
            return Footprint2D(center: q.at + x * ((c.minX + c.maxX) / 2 - pivot), axisX: x, axisZ: SIMD2(-x.y, x.x), halfWidth: c.length / 2 + s.spare, halfDepth: c.width / 2 + s.spare)
        }
        func fits(_ q: State, skip: Int?) -> Bool {
            let f = footprint(q), far = simd_length(SIMD2(f.halfWidth, f.halfDepth))
            for w in walls where RouteGrid.distance(from: f.center, to: w) < far && f.touches(w) { return false }
            for (i, o) in blocks.enumerated() where i != skip && f.overlaps(o) { return false }
            return true
        }
        func onFloor(_ q: State) -> Bool { room.floors.isEmpty || room.floors.contains { $0.contains(q.at, margin: 0.02) } }

        func entranceDoor(near p: SIMD2<Float>) -> (width: Float, height: Float)? {
            zip(room.passages, room.passageHeights).min { RouteGrid.distance(from: p, to: $0.0) < RouteGrid.distance(from: p, to: $1.0) }.map { (simd_length($0.0.b - $0.0.a), $0.1) }
        }

        /// In the doorway, facing in
        func start(near p: SIMD2<Float>, skip: Int? = nil) -> State? {
            guard let door = room.passages.min(by: { RouteGrid.distance(from: p, to: $0) < RouteGrid.distance(from: p, to: $1) }) else { return nil }
            let middle = (door.a + door.b) / 2, along = simd_normalize(door.b - door.a)
            var inward = SIMD2(-along.y, along.x)
            if !room.floors.isEmpty, !room.floors.contains(where: { $0.contains(middle + inward * 0.5) }) { inward = -inward }
            let q = State(at: middle + inward * 0.01, yaw: atan2(-inward.y, inward.x))
            return fits(q, skip: skip) ? q : nil
        }

        func key(_ q: State) -> Int? {
            let col = Int((q.at.x - low.x) / cell), row = Int((q.at.y - low.y) / cell)
            guard col >= 0, col < columns, row >= 0, row < rows else { return nil }
            let t = Int((q.yaw / turn).rounded()), k = ((t % turns) + turns) % turns
            return (row * columns + col) * turns + k
        }

        /// Walking distance to the goal for a round thing as wide as the machine: never longer than the machine's own way, so it guides the search
        func distances(to goal: SIMD2<Float>, radius: Float, extra: [Segment2D] = [], objects: Bool = true, skip: Int? = nil) -> [Float] {
            let all = walls + extra
            let open = (0..<(columns * rows)).map { i -> Bool in
                let p = low + SIMD2(Float(i % columns) + 0.5, Float(i / columns) + 0.5) * cell
                return (room.floors.isEmpty || room.floors.contains { $0.contains(p, margin: 0.1) }) && !all.contains { RouteGrid.distance(from: p, to: $0) < radius }
                    && (!objects || !blocks.enumerated().contains { $0.offset != skip && $0.element.contains(p) })
            }
            var d = [Float](repeating: .infinity, count: columns * rows), heap = MinHeap()
            // Start from every open cell near the goal (the goal itself may stand close to a wall)
            for i in d.indices where open[i] {
                let p = low + SIMD2(Float(i % columns) + 0.5, Float(i / columns) + 0.5) * cell, away = simd_distance(p, goal)
                if away < 0.45, !all.contains(where: { RoomLayout.intersection(p, goal, $0.a, $0.b) != nil }) { d[i] = away; heap.push(priority: Double(away), index: i) }
            }
            while let (v, i) = heap.pop() {
                if Float(v) > d[i] + 1e-4 { continue }
                for dr in -1...1 { for dc in -1...1 where dr != 0 || dc != 0 {
                    let col = i % columns + dc, row = i / columns + dr
                    guard col >= 0, col < columns, row >= 0, row < rows, open[row * columns + col] else { continue }
                    let n = row * columns + col, there = d[i] + cell * (dr != 0 && dc != 0 ? 1.4142 : 1)
                    if there < d[n] - 1e-5 { d[n] = there; heap.push(priority: Double(there), index: n) }
                } }
            }
            return d
        }
        func cellIndex(_ p: SIMD2<Float>) -> Int { min(max(Int((p.y - low.y) / cell), 0), rows - 1) * columns + min(max(Int((p.x - low.x) / cell), 0), columns - 1) }

        // Doors only (furniture ignored): can something this wide and tall get from one place to the other?
        private func way(_ a: State, _ b: State, _ closed: (Float, Float) -> Bool) -> Bool {
            let shut = zip(room.passages, room.passageHeights).filter { closed(simd_length($0.0.b - $0.0.a), $0.1 > 0 ? $0.1 : .infinity) }.map(\.0)
            var open = self; open = Search(walls: room.wallSegmentsWithDoorways(), copy: open)
            let d = open.distances(to: b.at, radius: 0.08, extra: shut, objects: false)
            return (-4...4).contains { i in d[cellIndex(a.at + Self.axis(a.yaw) * Float(i) * 0.1)] < .infinity }
        }
        private init(walls: [Segment2D], copy o: Search) {
            cell = o.cell; step = o.step; turns = o.turns; c = o.c; room = o.room; s = o.s; pivot = o.pivot; self.walls = walls; blocks = o.blocks; low = o.low; columns = o.columns; rows = o.rows
        }
        func connected(_ a: State, _ b: State, needs: Float, height: Float) -> Bool { way(a, b) { $0 < needs || $1 < height } }
        func widestWay(_ a: State, _ b: State, height: Float) -> Float {
            Set(room.passages.map { simd_length($0.b - $0.a) }).sorted(by: >).first { w in way(a, b) { $0 < w - 0.001 || $1 <= height } } ?? 0
        }
        func tallestWay(_ a: State, _ b: State, needs: Float) -> Float {
            Set(room.passageHeights).sorted(by: >).first { h in way(a, b) { $0 < needs || $1 < h - 0.001 } } ?? 0
        }

        func run(from start: State, to goal: State, skip: Int?) -> (path: [State], arrived: Bool) {
            let guide = distances(to: goal.at, radius: min(c.width / 2, 0.3), skip: skip)
            struct Node { var cost: Float; var from: Int; var pose: State; var move: Int8; var closed = false }
            var nodes: [Int: Node] = [:], open = MinHeap()
            func trace(_ k: Int) -> [State] {
                var out: [State] = [], i = k
                while i >= 0, let n = nodes[i] { out.append(n.pose); i = n.from }
                return out.reversed()
            }
            // How the machine faces matters at the end: a rough price for the turning still to do keeps it from arriving backwards
            func still(_ q: State) -> Float { max(guide[cellIndex(q.at)], simd_distance(q.at, goal.at)) }
            guard let first = key(start) else { return ([start], false) }
            nodes[first] = Node(cost: 0, from: -1, pose: start, move: 0)
            open.push(priority: Double(still(start)), index: first)
            var nearest = first, nearestLeft = Float.infinity
            while let (_, k) = open.pop() {
                guard let node = nodes[k], !node.closed else { continue }
                nodes[k]!.closed = true
                let q = node.pose, left = still(q)
                if left < nearestLeft { nearestLeft = left; nearest = k }
                if simd_distance(q.at, goal.at) < cell * 1.4, abs(remainder(q.yaw - goal.yaw, 2 * .pi)) <= turn * 0.75,
                   (1...4).allSatisfy({ i in let f = Float(i) / 5; return fits(State(at: q.at + (goal.at - q.at) * f, yaw: q.yaw + remainder(goal.yaw - q.yaw, 2 * .pi) * f), skip: skip) }) {
                    return (trace(k) + [goal], true)
                }
                for move in 1...4 {
                    var n = q, price: Float
                    switch move {
                    case 1: n.at += Self.axis(q.yaw) * step; price = step
                    case 2: n.at -= Self.axis(q.yaw) * step; price = step * 1.5
                    case 3: n.yaw += turn; price = turn * 0.6
                    default: n.yaw -= turn; price = turn * 0.6
                    }
                    if node.move != 0, node.move != Int8(move) { price += 0.1 }       // fewer, longer moves look (and drive) better
                    guard let nk = key(n) else { continue }
                    if let seen = nodes[nk], seen.closed || node.cost + price >= seen.cost { continue }
                    guard onFloor(n), fits(n, skip: skip) else { continue }
                    nodes[nk] = Node(cost: node.cost + price, from: k, pose: n, move: Int8(move))
                    open.push(priority: Double(node.cost + price + still(n)), index: nk)
                }
            }
            return (trace(nearest), false)
        }
        func timed(_ path: [State]) -> [TripPose] {
            var t = 0.0, out: [TripPose] = []
            for (i, q) in path.enumerated() {
                if i > 0 { t += max(Double(simd_distance(q.at, path[i - 1].at)) / s.speed, Double(abs(remainder(q.yaw - path[i - 1].yaw, 2 * .pi))) / s.turnSpeed, 0.01) }
                let o = q.at - Self.axis(q.yaw) * pivot
                out.append(TripPose(x: o.x, z: o.y, yaw: q.yaw, time: t))
            }
            return out
        }
    }
}
