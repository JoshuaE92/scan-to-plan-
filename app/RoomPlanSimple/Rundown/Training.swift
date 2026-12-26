/*
Scan-to-Plan addition: practice one job in the scanned room (PRD S7, part 2). The robot is the trainer.

    brief with the survey map  ->  go in with only a meter  ->  reach the object, get out  ->  review

What's practiced is NOT finding the hot spot. It's doing a job with a low dose, from what the briefing showed you.
Like DOE's practical test for radiation workers: understand the survey, keep your dose low.
Plain code from the scan, no AI. SIMULATED, and practice only: never a qualification or a clearance.
This file is the job, the count and the review; TrainingPlayer.swift is the screen. Checked in made-up rooms: tools/tests/run_rooms_selftest.sh
*/

import Foundation
import simd

struct TrainingJob {
    let start: SIMD2<Float>                 // the way in, and out again
    let object: ScannedObject, name: String
    let way: [SIMD2<Float>]                 // the app's own way in and out
    let wayDose: Double                     // µSv, at your walking speed
    let hottest: SIMD2<Float>
    let scale: Double                       // the practice source against the scan's own estimate
    private let layout: RoomLayout

    /// Most scans are simulated with a weak source: the meter would hardly move. Practice makes the same map stronger, never weaker
    static let practicePeak = 2000.0        // µSv/h at the hottest floor
    static let arm: Float = 0.9             // close enough to check something
    static let atDoor: Float = 0.8

    /// nil = there's no map, or nothing you can walk to
    static func make(_ f: FactInputs, room: RoomLayout, speed: Float) -> TrainingJob? {
        guard let heat = f.heat, let peak = RoomFacts.highestEstimate(f), peak.rate > 0, let from = f.start else { return nil }
        var settings = RouterSettings()
        settings.walkingSpeed = Double(speed)
        let grid = RouteGrid(heat: heat, room: room, settings: settings)
        guard let first = grid.nearestFreeCell(to: grid.doorIn(room, near: from) ?? from) else { return nil }
        let start = heat.cellCenter(col: first.col, row: first.row), meters = grid.walkingMeters(from: first), scale = max(practicePeak / Double(peak.rate), 1)

        // What the Rundown says to check first, then whatever is closest to the hottest floor: there your way matters most
        let urgent = RoomFacts.urgentObjects(f).filter(\.nearEstimate).map(\.object), known = Set(urgent.map(\.id))
        let order = urgent + f.objects.filter { !known.contains($0.id) }.sorted { ($0.distance(to: peak.spot), $0.id) < ($1.distance(to: peak.spot), $1.id) }
        var short: TrainingJob?
        for o in order {
            let cells = meters.indices.filter { meters[$0].isFinite && canCheck(o, from: heat.cellCenter(col: $0 % grid.width, row: $0 / grid.width), f.layout) }
            guard let near = cells.map({ meters[$0] }).min(), near > 1.5 else { continue }
            // A few places to check it from. The one with the lowest dose is the way you're compared with
            let tries = stride(from: 0, to: cells.count, by: max(cells.count / 12, 1)).compactMap { k -> RoutePlan? in
                grid.planMission(entry: start, objective: heat.cellCenter(col: cells[k] % grid.width, row: cells[k] / grid.width))
            }
            guard let best = tries.min(by: { $0.doseIn + $0.doseOut < $1.doseIn + $1.doseOut }) else { continue }
            let job = TrainingJob(start: start, object: o, name: RoomFacts.identity(of: o, tags: f.tags).name ?? (o.category == "storage" ? "storage unit" : o.category), way: best.points,
                                  wayDose: (best.doseIn + best.doseOut) * scale, hottest: peak.spot, scale: scale, layout: f.layout)
            if near >= 3 { return job }
            if short == nil { short = job }
        }
        return short
    }

    private static func canCheck(_ o: ScannedObject, from p: SIMD2<Float>, _ room: RoomLayout) -> Bool {
        o.distance(to: p) <= arm && room.wallsCrossed(from: p, to: SIMD2(o.center.x, o.center.z)) == 0
    }
    func canCheck(from p: SIMD2<Float>) -> Bool { Self.canCheck(object, from: p, layout) }
}

/// One try. The clock and the dose start with your first step
struct TrainingRun {
    enum Phase { case goingIn, gettingOut, out }
    private(set) var phase = Phase.goingIn
    private(set) var path: [SIMD2<Float>] = []
    private(set) var dose = 0.0, doseStanding = 0.0, seconds = 0.0, secondsHigh = 0.0
    private var last: SIMD2<Float>?

    /// Every frame. true = the phase changed
    mutating func step(at p: SIMD2<Float>, rate: Double, seconds dt: Double, job: TrainingJob) -> Bool {
        guard phase != .out else { return false }
        let moved = last.map { simd_distance($0, p) } ?? 0
        last = p
        if path.isEmpty { guard moved > 0 else { return false } }
        if path.isEmpty || simd_distance(path[path.count - 1], p) > 0.08 { path.append(p) }
        seconds += dt
        dose += rate * dt / 3600
        if Double(moved) < 0.1 * dt { doseStanding += rate * dt / 3600 }
        if rate > DoseWords.high { secondsHigh += dt }
        if phase == .goingIn, job.canCheck(from: p) { phase = .gettingOut; return true }
        if phase == .gettingOut, simd_distance(p, job.start) < TrainingJob.atDoor { phase = .out; return true }
        return false
    }

    static func number(_ v: Double) -> String { v >= 10 ? DoseWords.whole(v) : String(format: "%.1f", v) }

    /// What the trainer says. The dose first, then the one thing to change, then your guess. Never "passed", never "safe"
    func review(_ job: TrainingJob, guess: SIMD2<Float>?, before: Double?) -> String {
        var text = "Job done. You got \(Self.number(dose)) µSv, SIMULATED. The app's way gives \(Self.number(job.wayDose)). "
        let extra = dose - job.wayDose
        if dose <= job.wayDose * 1.2 { text += "That's about as low as it gets here." }
        else if doseStanding > extra * 0.5 { text += "\(Self.number(doseStanding)) of yours came while you stood still. Think in a low spot, then move." }
        else { text += "Your way took in more radiation. Compare the two lines on the map." }
        if secondsHigh >= 1 { text += " You spent \(Int(secondsHigh.rounded())) s in high radiation." }
        if let guess {
            let off = simd_distance(guess, job.hottest)
            text += off <= 1.5 ? " And you knew where it was highest." : " The highest spot was \(String(format: "%.1f m", off)) from your guess."
        }
        if let before { text += dose < before * 0.95 ? " Better than last time: that was \(Self.number(before))." : " Last time it was \(Self.number(before))." }
        return text
    }
}

/// How often a meter clicks. Twice the radiation = twice the clicks, until it's one long rattle
enum MeterClicks {
    static func perSecond(_ rate: Double) -> Double { min(max(rate, 0) / 50, 30) }
}
