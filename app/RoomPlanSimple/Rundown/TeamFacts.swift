/*
Scan-to-Plan addition: what the team knows right now, in plain sentences, for the AI that talks for them (LeadPlayer).

Only what they could really know: where everyone is, their dose, what Enrico measured, and a map of the room in words.
The map goes along every time, so the AI can work out "the far corner" or "all the cabinets but one" itself. Never where the source is.
Our code works out every number here, like how long someone can stay. The AI only repeats them.
*/

import Foundation
import simd

enum TeamFacts {
    struct Member { let name: String, at: SIMD2<Float>, doing: String, dose: Double, isOut: Bool }

    /// Where Enrico stopped to read the meter, and for which things. One spot can count for several
    struct Stop { let names: [String], at: SIMD2<Float>, rate: Double }

    /// Layer 1: Static room map built once when the room loads, held in RAM.
    struct Blueprint {
        struct Item {
            let name: String
            let spot: SIMD2<Float>
            let deep, side, fromDoor: Float
            let beside: [String]          // within 2 m with no wall between them
            let acrossWall: [String]      // within 2.5 m with a wall between them
            let blocked: Bool             // true if nobody can walk up to it
            let sizeNote: String?         // optional short size label (e.g. "large")
        }

        let door, ahead, right: SIMD2<Float>
        let maxLeft, maxRight, maxDeep: Float
        let room: RoomLayout
        let places: [CrewPlace]
        let items: [Item]

        init(places: [CrewPlace], room: RoomLayout = RoomLayout(), blocked: Set<String> = [], sizes: [String: String] = [:]) {
            self.room = room
            self.places = places
            let things = places.filter { !["Door", "Container"].contains($0.kind) }
            let doorSpot = places.first(where: { $0.kind == "Door" })?.spot ?? SIMD2<Float>(0, 0)
            self.door = doorSpot
            let ahead = TeamFacts.inward(from: doorSpot, things: things.map(\.spot), walls: room.walls)
            let right = SIMD2(-ahead.y, ahead.x)
            self.ahead = ahead
            self.right = right

            let coords = things.map { (deep: simd_dot($0.spot - doorSpot, ahead), side: simd_dot($0.spot - doorSpot, right)) }
            self.maxLeft = max(0, -(coords.map(\.side).min() ?? 0))
            self.maxRight = max(0, coords.map(\.side).max() ?? 0)
            self.maxDeep = max(0, coords.map(\.deep).max() ?? 0)

            var built: [Item] = []
            for (t, at) in zip(things, coords) {
                let others = things.filter { $0.name != t.name }.sorted { simd_distance($0.spot, t.spot) < simd_distance($1.spot, t.spot) }
                let beside = others.filter { simd_distance($0.spot, t.spot) < 2 && !TeamFacts.wallBetween(room, t.spot, $0.spot) }.prefix(6).map(\.name)
                let acrossWall = room.walls.isEmpty ? [] : others.filter { simd_distance($0.spot, t.spot) < 2.5 && TeamFacts.wallBetween(room, t.spot, $0.spot) }.prefix(3).map(\.name)
                built.append(Item(name: t.name, spot: t.spot, deep: at.deep, side: at.side, fromDoor: simd_distance(t.spot, doorSpot),
                                  beside: Array(beside), acrossWall: Array(acrossWall), blocked: blocked.contains(t.name), sizeNote: sizes[t.name]))
            }
            self.items = built
        }

        func mapLines(from enrico: SIMD2<Float>?, runtimeBlocked: Set<String> = [], read: (String) -> String) -> [String] {
            guard !items.isEmpty, places.contains(where: { $0.kind == "Door" }) else { return [] }
            func meters(_ v: Float) -> String { String(format: "%.1f", v) }
            var lines = ["MAP, seen from the door looking in, in meters. Left side goes to \(meters(maxLeft)), right side to \(meters(maxRight)), the far end is \(meters(maxDeep)) in."]
            for item in items {
                var parts = [
                    "\(meters(abs(item.side))) \(item.side < 0 ? "left" : "right")",
                    item.deep < 0 ? "\(meters(-item.deep)) behind the door" : "\(meters(item.deep)) in",
                    "\(meters(item.fromDoor)) from door"
                ]
                if let enrico { parts.append("\(meters(simd_distance(item.spot, enrico))) from Enrico") }
                if let size = item.sizeNote { parts.append(size) }
                if item.blocked || runtimeBlocked.contains(item.name) { parts.append("can't walk up to it") }
                if let enrico, TeamFacts.wallBetween(room, enrico, item.spot) { parts.append("behind wall from Enrico") }
                parts.append(read(item.name))
                var line = "\(item.name): \(parts.joined(separator: ", ")). Beside it: \(item.beside.isEmpty ? "nothing" : item.beside.joined(separator: ", "))"
                if !item.acrossWall.isEmpty { line += ". Across a wall: \(item.acrossWall.joined(separator: ", "))" }
                lines.append(line)
            }
            return lines
        }
    }

    /// Layer 2: Live round state bundled in one snapshot before formatting for the AI.
    struct RoundState {
        var team: [Member]
        var places: [CrewPlace]? = nil      // live places (includes moved container); nil falls back to blueprint.places
        var readings: [LeadSession.Reading] = []
        var stops: [Stop] = []
        var empty: [String] = []            // places Leona checked and found nothing
        var noWay: [String] = []            // places nobody could walk up to at runtime
        var path: [SIMD2<Float>] = []       // path drawn on the floor by the leader
        var containerNear: String?          // e.g. "the door"
        var containerShut = false
        var meterDead = false
        var spokenTo: String?
        var habits: [String] = []           // Layer 3: standing leader habits from earlier rounds
        var recentRounds: [String] = []     // Layer 3: recent round outcome summaries
        var limit: Double
    }

    static let sameSpot: Float = 0.3                        // closer than this he'd read the same number again, m
    private static let near: Float = 1.5                    // a reading this close to a thing is "near" it, m

    /// Full 3-layer snapshot formatter (Blueprint + Live RoundState + Cross-round Memory).
    static func lines(blueprint: Blueprint, state: RoundState) -> [String] {
        let places = state.places ?? blueprint.places
        let things = places.filter { !["Door", "Container"].contains($0.kind) }
        let team = state.team, readings = state.readings, stops = state.stops, limit = state.limit
        var facts = team.map { m in "\(m.name): \(m.isOut ? "out of the room" : "by \(closest(m.at, places)?.said ?? "the door")"), \(m.doing). Dose \(micro(m.dose)) of \(DoseWords.whole(limit)) µSv." }
        func times(_ rate: Double) -> String { team.map { "\($0.name) \(time(left: limit - $0.dose, at: rate))" }.joined(separator: ", ") }
        func said(_ names: [String]) -> String { names.isEmpty ? "the open floor" : names.map { n in places.first { $0.name == n }?.said ?? n }.joined(separator: " and ") }
        if let last = stops.last, let top = stops.max(by: { $0.rate < $1.rate }) {
            facts.append("Enrico's newest reading: \(micro(last.rate)) µSv/h at \(said(last.names)), \(DoseWords.level(last.rate)). Time until the limit when standing there: \(times(last.rate)).")
            if stops.count > 1 { facts.append("The HIGHEST place he stopped at so far: \(said(top.names)), \(micro(top.rate)) µSv/h. Time until the limit there: \(times(top.rate)).") }
            else { facts.append("That is the only reading so far: nothing to compare it with yet.") }
        }
        if readings.isEmpty { facts.append("No readings yet.") }
        // Enrico measures all the way while he walks. The highest near each thing is enough
        var passed: [String: Double] = [:]
        for r in readings {
            guard let place = closest(r.at, things), simd_distance(place.spot, r.at) < near else { continue }
            passed[place.name] = max(passed[place.name] ?? 0, r.rate)
        }
        let enricoAt = team.first(where: { $0.name == "Enrico" })?.at ?? team.first?.at
        let runtimeBlocked = Set(state.noWay)
        facts += blueprint.mapLines(from: enricoAt, runtimeBlocked: runtimeBlocked) { name in
            if let stop = stops.last(where: { $0.names.contains(name) }) {
                let extra = stop.rate >= DoseWords.medium ? ", time until the limit there: \(times(stop.rate))" : ""
                return "read \(micro(stop.rate)), \(DoseWords.level(stop.rate))\(extra)"
            }
            if let rate = passed[name] {
                let extra = rate >= DoseWords.high ? ", time until the limit there: \(times(rate))" : ""
                return "only walked past, highest \(micro(rate)), \(DoseWords.level(rate))\(extra)"
            }
            return "not read"
        }
        // Otherwise he offers "a bit closer to the wall", and can only measure the same spot again
        if let at = enricoAt, !things.isEmpty, !state.meterDead {
            facts.append("Enrico can only stop beside things on the MAP, never at a wall, a corner or a few steps over."
                         + (stops.last.map { simd_distance($0.at, at) < sameSpot } == true ? " Where he stands now is measured already: measuring here again gives the same number." : ""))
            let left = blueprint.items.filter { i in !i.blocked && !runtimeBlocked.contains(i.name) && !stops.contains { $0.names.contains(i.name) } }
                .sorted { simd_distance($0.spot, at) < simd_distance($1.spot, at) }
            facts.append(left.isEmpty ? "He has read every place he can get to." : "Closest to him that he hasn't stopped at yet: \(left.prefix(4).map(\.name).joined(separator: ", ")).")
        }
        if let near = state.containerNear {
            facts.append("The container is by \(near)." + (state.containerShut ? " The source is inside, with the lid on." : ""))
        }
        if !state.empty.isEmpty { facts.append("Leona looked for the source here and it was not there: \(state.empty.joined(separator: ", ")).") }
        let blockedList = Array(Set(blueprint.items.filter(\.blocked).map(\.name)).union(runtimeBlocked)).sorted()
        if !blockedList.isEmpty { facts.append("No room to walk up to: \(blockedList.joined(separator: ", ")).") }
        if state.meterDead { facts.append("Enrico's meter is dead. Its last reading may be wrong.") }
        if let pathLine = describePath(state.path, places: places, readings: readings) { facts.append(pathLine) }
        if let spoken = state.spokenTo { facts.append("The leader was last talking to \(spoken).") }
        for habit in state.habits { facts.append("Remembered habit from earlier rounds: \(habit).") }
        for round in state.recentRounds { facts.append("Earlier round: \(round).") }
        return facts
    }

    /// Backwards-compatible entry point (builds a one-off Blueprint).
    static func lines(_ team: [Member], readings: [LeadSession.Reading], stops: [Stop] = [], places: [CrewPlace], walls: [Segment2D] = [], limit: Double) -> [String] {
        var room = RoomLayout(); room.walls = walls
        let bp = Blueprint(places: places, room: room)
        return lines(blueprint: bp, state: RoundState(team: team, readings: readings, stops: stops, limit: limit))
    }

    /// The room in words: one line per thing, seen from the door. AI is bad at working with coordinates, so the distances and neighbors are worked out here
    static func map(_ places: [CrewPlace], from enrico: SIMD2<Float>?, walls: [Segment2D] = [], read: (String) -> String) -> [String] {
        var room = RoomLayout(); room.walls = walls
        return Blueprint(places: places, room: room).mapLines(from: enrico, read: read)
    }

    /// Describe where the leader's drawn path goes, using nearby places and any known hot zone along it.
    static func describePath(_ path: [SIMD2<Float>], places: [CrewPlace], readings: [LeadSession.Reading]) -> String? {
        guard !path.isEmpty else { return nil }
        var stops: [String] = []
        for p in path {
            if let label = closest(p, places)?.said, stops.last != label { stops.append(label) }
        }
        let route: String
        switch stops.count {
        case 0: route = "The leader drew a path on the floor."
        case 1: route = "The leader drew a path by \(stops[0])."
        case 2: route = "The leader drew a path from \(stops[0]) to \(stops[1])."
        default:
            let mid = stops.dropFirst().dropLast().prefix(4).joined(separator: ", ")
            route = "The leader drew a path from \(stops.first!), past \(mid), to \(stops.last!)."
        }
        let worst = readings.filter { r in distanceToPolyline(r.at, path) < 1.0 }.map(\.rate).max()
        if let worst, worst >= DoseWords.medium {
            return route + " Passes near a known \(DoseWords.level(worst)) reading (\(micro(worst)) µSv/h)."
        }
        return route
    }

    /// True if a solid wall lies strictly between `a` and `b` (ignoring the last 12 cm so wall-mounted items aren't flagged as behind their own wall).
    static func wallBetween(_ room: RoomLayout, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Bool {
        guard !room.walls.isEmpty else { return false }
        let d = simd_distance(a, b)
        guard d > 0.25 else { return false }
        let inset = (b - a) * (0.12 / d)
        return room.wallsCrossed(from: a + inset, to: b - inset) > 0
    }

    /// Shortest distance from `p` to a polyline of segments (or single point).
    private static func distanceToPolyline(_ p: SIMD2<Float>, _ path: [SIMD2<Float>]) -> Float {
        guard let first = path.first else { return .infinity }
        if path.count == 1 { return simd_distance(p, first) }
        var best: Float = .infinity
        for i in 0..<(path.count - 1) {
            let a = path[i], b = path[i + 1], ab = b - a
            let denom = simd_length_squared(ab)
            let t = denom > 1e-6 ? min(1, max(0, simd_dot(p - a, ab) / denom)) : 0
            best = min(best, simd_distance(p, a + ab * t))
        }
        return best
    }

    /// Which way you look when you walk in: straight out of the wall the door is in. Without walls, toward the middle of the things
    static func inward(from door: SIMD2<Float>, things: [SIMD2<Float>], walls: [Segment2D]) -> SIMD2<Float> {
        let middle = things.reduce(SIMD2<Float>(0, 0), +) / Float(max(things.count, 1)) - door
        let fallback = simd_length(middle) > 0.01 ? simd_normalize(middle) : SIMD2<Float>(1, 0)
        func off(_ w: Segment2D) -> Float {
            let along = w.b - w.a, k = simd_dot(door - w.a, along) / max(simd_length_squared(along), 0.0001)
            return simd_distance(door, w.a + along * min(1, max(0, k)))
        }
        guard let wall = walls.filter({ simd_distance($0.a, $0.b) > 0.1 }).min(by: { off($0) < off($1) }), off(wall) < 1 else { return fallback }
        let along = simd_normalize(wall.b - wall.a), out = SIMD2(-along.y, along.x)
        return simd_dot(out, middle) < 0 ? -out : out
    }

    /// How long until the limit, in real time: a dose is the reading times how long you stay
    static func time(left: Double, at rate: Double) -> String {
        guard left > 0 else { return "none" }
        let minutes = left / max(rate, 0.001) * 60
        if minutes >= 120 { return "hours" }
        return minutes < 1 ? "\(Int(minutes * 60)) seconds" : minutes < 1.75 ? "about a minute" : "about \(Int(minutes.rounded())) minutes"
    }

    private static func micro(_ v: Double) -> String { v == 0 ? "0" : v < 10 ? String(format: "%.1f", v) : DoseWords.whole(v) }

    private static func closest(_ p: SIMD2<Float>, _ places: [CrewPlace]) -> CrewPlace? { places.min { simd_distance($0.spot, p) < simd_distance($1.spot, p) } }
}
