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

    private static let near: Float = 1.5                    // a reading this close to a thing is "near" it, m

    static func lines(_ team: [Member], readings: [LeadSession.Reading], stops: [Stop] = [], places: [CrewPlace], walls: [Segment2D] = [], limit: Double) -> [String] {
        let things = places.filter { !["Door", "Container"].contains($0.kind) }
        var facts = team.map { m in "\(m.name): \(m.isOut ? "out of the room" : "by \(closest(m.at, places)?.said ?? "the door")"), \(m.doing). Dose \(micro(m.dose)) of \(DoseWords.whole(limit)) µSv." }
        func times(_ rate: Double) -> String { team.map { "\($0.name) \(time(left: limit - $0.dose, at: rate))" }.joined(separator: ", ") }
        func said(_ names: [String]) -> String { names.isEmpty ? "the open floor" : names.map { n in places.first { $0.name == n }?.said ?? n }.joined(separator: " and ") }
        if let last = stops.last, let top = stops.max(by: { $0.rate < $1.rate }) {
            facts.append("Enrico's newest reading: \(micro(last.rate)) µSv/h at \(said(last.names)), \(DoseWords.level(last.rate)). Time until the limit when standing there: \(times(last.rate)).")
            facts.append("The HIGHEST place he stopped at so far: \(said(top.names)), \(micro(top.rate)) µSv/h.")
        }
        if readings.isEmpty { facts.append("No readings yet.") }
        // Enrico measures all the way while he walks. The highest near each thing is enough
        var passed: [String: Double] = [:]
        for r in readings {
            guard let place = closest(r.at, things), simd_distance(place.spot, r.at) < near else { continue }
            passed[place.name] = max(passed[place.name] ?? 0, r.rate)
        }
        facts += map(places, from: team.first?.at, walls: walls) { name in
            if let stop = stops.last(where: { $0.names.contains(name) }) { return "read \(micro(stop.rate)), \(DoseWords.level(stop.rate)), time until the limit there: \(times(stop.rate))" }
            if let rate = passed[name] { return "only walked past, highest \(micro(rate)), \(DoseWords.level(rate)), time until the limit there: \(times(rate))" }
            return "not read"
        }
        return facts
    }

    /// The room in words: one line per thing, seen from the door. AI is bad at working with coordinates, so the distances and neighbors are worked out here
    static func map(_ places: [CrewPlace], from enrico: SIMD2<Float>?, walls: [Segment2D] = [], read: (String) -> String) -> [String] {
        let things = places.filter { !["Door", "Container"].contains($0.kind) }
        guard let door = places.first(where: { $0.kind == "Door" })?.spot, !things.isEmpty else { return [] }
        let ahead = inward(from: door, things: things.map(\.spot), walls: walls), right = SIMD2(-ahead.y, ahead.x)
        func meters(_ v: Float) -> String { String(format: "%.1f", v) }
        let all = things.map { (deep: simd_dot($0.spot - door, ahead), side: simd_dot($0.spot - door, right)) }
        var lines = ["MAP, seen from the door looking in, in meters. Left side goes to \(meters(max(0, -all.map(\.side).min()!))), right side to \(meters(max(0, all.map(\.side).max()!))), the far end is \(meters(max(0, all.map(\.deep).max()!))) in."]
        for (t, at) in zip(things, all) {
            let beside = things.filter { $0.name != t.name && simd_distance($0.spot, t.spot) < 2 }.sorted { simd_distance($0.spot, t.spot) < simd_distance($1.spot, t.spot) }.prefix(6).map(\.name)
            lines.append("\(t.name): \(meters(abs(at.side))) \(at.side < 0 ? "left" : "right"), \(at.deep < 0 ? meters(-at.deep) + " behind the door" : meters(at.deep) + " in"), \(meters(simd_distance(t.spot, door))) from door"
                + (enrico.map { ", \(meters(simd_distance(t.spot, $0))) from Enrico" } ?? "") + ", \(read(t.name)). Beside it: \(beside.isEmpty ? "nothing" : beside.joined(separator: ", "))")
        }
        return lines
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
