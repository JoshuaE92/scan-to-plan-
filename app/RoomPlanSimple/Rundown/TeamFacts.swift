/*
Scan-to-Plan addition: what the team knows right now, in plain sentences, for the AI that talks for them (LeadPlayer).

Only what they could really know: where everyone is, their dose, what Enrico measured, what stands next to what. Never where the source is.
Our code works out every number here, like how long someone can stay. The AI only repeats them.
*/

import Foundation
import simd

enum TeamFacts {
    struct Member { let name: String, at: SIMD2<Float>, doing: String, dose: Double, isOut: Bool }

    private static let near: Float = 1.5                    // a reading this close to a thing is "near" it, m

    static func lines(_ team: [Member], readings: [LeadSession.Reading], places: [CrewPlace], limit: Double) -> [String] {
        let things = places.filter { !["Door", "Container"].contains($0.kind) }
        var facts = team.map { m in "\(m.name): \(m.isOut ? "out of the room" : "by \(closest(m.at, places)?.said ?? "the door")"), \(m.doing). Dose \(micro(m.dose)) of \(DoseWords.whole(limit)) µSv." }
        // Enrico measures all the way while he walks. The highest near each thing is enough
        var highest: [(place: CrewPlace, rate: Double)] = []
        for r in readings {
            guard let place = closest(r.at, things), simd_distance(place.spot, r.at) < near else { continue }
            if let k = highest.firstIndex(where: { $0.place.name == place.name }) { highest[k].rate = max(highest[k].rate, r.rate) } else { highest.append((place, r.rate)) }
        }
        if readings.isEmpty { facts.append("No readings yet.") }
        for h in highest.sorted(by: { $0.rate > $1.rate }).prefix(12) {
            let times = team.map { "\($0.name) \(time(left: limit - $0.dose, at: h.rate))" }.joined(separator: ", ")
            facts.append("Reading near \(h.place.said): \(micro(h.rate)) µSv/h, \(DoseWords.level(h.rate)). Time until the limit when standing there: \(times).")
        }
        let unmeasured = things.filter { t in !readings.contains { simd_distance($0.at, t.spot) < near } }.map(\.name)
        if !unmeasured.isEmpty { facts.append("Not measured yet: \(unmeasured.prefix(20).joined(separator: ", ")).") }
        var pairs: [(String, Float)] = []
        for (i, a) in things.enumerated() { for b in things.dropFirst(i + 1) {
            let d = simd_distance(a.spot, b.spot)
            if d < near { pairs.append(("\(a.name) and \(b.name)", d)) }
        } }
        if !pairs.isEmpty { facts.append("Next to each other: \(pairs.sorted { $0.1 < $1.1 }.prefix(12).map(\.0).joined(separator: "; ")).") }
        return facts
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
