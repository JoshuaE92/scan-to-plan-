/*
Scan-to-Plan addition (not part of the original sample).

Play the plan, step 2: the job planner. The team says what the job is, how long it takes and what they have;
this tries every way to do it with those materials, plays each one, and puts them in order.
No AI and no hidden guesses: it is distance, time and shielding, and every number it uses is in `assumptions`,
marked as a fact (with its source), from the plan, or an estimate. Pure Foundation + simd (tools/tests/run_job_selftest.sh).

First version: ONE worker, two materials (a lead sheet, a long tool), so up to four ways.

How each way is played:
 1. Walk in along the least-dose path.
 2. If there is lead: stand at normal reach and place it first. Lead isn't free, the person placing it takes dose.
 3. Stand at the least-dose spot the tool can reach from (never through a wall), and work.
 4. Walk out. The worker always leaves while there is enough of the limit left to do that.

Simplification, on the careful side: lead only helps at the work spot. All walking counts as unshielded.
Everything is SIMULATED; numbers are illustrative, not operational. The best way here is the best of the ways
that were tried, never "the safe way".
*/

import Foundation
import simd

// MARK: - What the team has

struct JobMaterials: Equatable {
    var leadSheet = false
    var longTool = false
}

struct JobSettings {
    var jobSeconds = 600.0                 // ESTIMATE, from the team: the job with normal tools
    var normalReach: Float = 1.4           // ESTIMATE: m from the worker to the source with normal tools
    var longReach: Float = 2.8             // ESTIMATE: m with the long tool
    var longToolSlowdown = 1.5             // ESTIMATE: the same job takes this many times longer with the long tool
    var leadThickness = 0.014              // m, what the team brings
    var leadPlacingSeconds = 60.0          // ESTIMATE: time to put the lead sheet up
}

/// Lead and cesium-137. Half-value layer = the thickness that stops half the radiation. OSHA: 0.7 cm (docs/SOURCES.md)
enum LeadShield {
    static let halfValueLayer = 0.007      // m
    static func transmission(thickness: Double) -> Double { pow(0.5, max(thickness, 0) / halfValueLayer) }
}

struct JobAssumption {
    enum Kind: String { case fact, plan, estimate }
    let kind: Kind
    let name: String
    let value: String
    let source: String
}

// MARK: - One way to do the job

enum JobActivity: String { case walkingIn, placingLead, working, walkingOut, out }

struct JobKeyframe {
    let time: Double                       // seconds since Play
    let position: SIMD2<Float>             // (x, z)
    let dose: Double                       // uSv so far
    let activity: JobActivity              // what they do FROM this moment on
}

struct JobWay {
    let uses: JobMaterials
    let name: String
    let standAt: SIMD2<Float>              // where they do the work
    let leadPlacedFrom: SIMD2<Float>?      // where they stood to place the lead
    let keyframes: [JobKeyframe]
    let fullDose: Double                   // uSv if they did the whole job, ignoring the limit
    let workSeconds: Double                // how long the work takes this way
    let done: Double                       // 0...1: how much of the job gets done under the limit
    let longestJobFactor: Double           // the job can take this many times longer than estimated and still fit. .infinity = no dose
    var fits: Bool { done >= 1 - 1e-9 }
    var dose: Double { keyframes.last?.dose ?? 0 }
    var duration: Double { keyframes.last?.time ?? 0 }
}

struct JobPlan {
    let ways: [JobWay]                     // best first
    let assumptions: [JobAssumption]
    /// nil = none of the ways tried stays under the limit
    var best: JobWay? { ways.first.flatMap { $0.fits ? $0 : nil } }
}

// MARK: - The planner

enum JobPlanner {

    /// `source` = where the radiation comes from, as marked by the team. nil if the room can't be walked from `entry`.
    static func plan(grid: RouteGrid, room: RoomLayout, entry: SIMD2<Float>, source: SIMD2<Float>, have: JobMaterials,
                     settings s: JobSettings = JobSettings()) -> JobPlan? {
        guard let door = grid.nearestFreeCell(to: entry),
              let near = standingSpot(grid: grid, room: room, door: door, source: source, reach: s.normalReach) else { return nil }
        let far = have.longTool ? standingSpot(grid: grid, room: room, door: door, source: source, reach: s.longReach) : nil

        var ways: [JobWay] = []
        for lead in have.leadSheet ? [false, true] : [false] {
            ways.append(play(grid: grid, door: door, placeFrom: lead ? near : nil, standAt: near, uses: JobMaterials(leadSheet: lead, longTool: false), s))
            if let far {
                ways.append(play(grid: grid, door: door, placeFrom: lead ? near : nil, standAt: far, uses: JobMaterials(leadSheet: lead, longTool: true), s))
            }
        }
        // Best first: finishes under the limit, then least dose, then fastest. Ways that don't fit: the most done first.
        ways.sort { a, b in
            if a.fits != b.fits { return a.fits }
            if !a.fits, abs(a.done - b.done) > 1e-9 { return a.done > b.done }
            if abs(a.dose - b.dose) > 1e-6 { return a.dose < b.dose }
            return a.duration < b.duration
        }
        return JobPlan(ways: ways, assumptions: assumptions(grid: grid, have: have, s))
    }

    typealias Cell = (col: Int, row: Int)

    /// The spot to work from: as far from the source as the tool allows, nothing solid in between, reachable, least dose rate.
    private static func standingSpot(grid: RouteGrid, room: RoomLayout, door: Cell, source: SIMD2<Float>, reach: Float) -> Cell? {
        let walls = room.wallSegmentsWithDoorways()
        var spots: [(cell: Cell, rate: Double)] = []
        for row in 0..<grid.height {
            for col in 0..<grid.width where grid.isFree(col, row) {
                let p = grid.heat.cellCenter(col: col, row: row)
                let d = simd_distance(p, source)
                guard d <= reach, d > reach - 2 * grid.heat.resolution,
                      !walls.contains(where: { RoomLayout.intersection(p, source, $0.a, $0.b) != nil }) else { continue }
                spots.append(((col, row), Double(grid.heat.values[row * grid.width + col])))
            }
        }
        // Many spots are nearly equal (same distance): among those within 2% of the lowest rate, take the shortest walk's worth of dose
        guard let lowest = spots.map(\.rate).min() else { return nil }
        var best: (cell: Cell, dose: Double)?
        for spot in spots where spot.rate <= lowest * 1.02 + 1e-9 {
            guard let path = grid.findPath(from: door, to: spot.cell) else { continue }
            let walkDose = walk(path, grid: grid).last!.dose
            if walkDose < best?.dose ?? .infinity { best = (spot.cell, walkDose) }
        }
        return best?.cell
    }

    private static func play(grid: RouteGrid, door: Cell, placeFrom: Cell?, standAt: Cell, uses: JobMaterials, _ s: JobSettings) -> JobWay {
        let limit = grid.settings.doseLimitMicroSv
        let rateAt = { (c: Cell) in max(Double(grid.heat.values[c.row * grid.width + c.col]), 0) / 3600 }      // uSv per second
        let spot = { (c: Cell) in grid.heat.cellCenter(col: c.col, row: c.row) }
        let path = { (a: Cell, b: Cell) in walk(grid.findPath(from: a, to: b) ?? [a, b], grid: grid) }

        let first = placeFrom ?? standAt
        let walkIn = path(door, first), across = path(first, standAt), walkOut = path(standAt, door)
        let placing = placeFrom == nil ? 0 : s.leadPlacingSeconds
        let placingDose = placing * rateAt(first)
        let workRate = rateAt(standAt) * (uses.leadSheet ? LeadShield.transmission(thickness: s.leadThickness) : 1)
        let work = s.jobSeconds * (uses.longTool ? s.longToolSlowdown : 1)
        let fixed = walkIn.last!.dose + placingDose + across.last!.dose + walkOut.last!.dose      // everything except the work itself
        let budget = limit - fixed

        var frames: [JobKeyframe] = []
        var t = 0.0, dose = 0.0
        func add(_ leg: [Step], _ activity: JobActivity) {
            frames += leg.dropLast().map { JobKeyframe(time: t + $0.time, position: $0.position, dose: dose + $0.dose, activity: activity) }
            t += leg.last!.time; dose += leg.last!.dose
        }
        let worked: Double
        if budget > 0 {
            add(walkIn, .walkingIn)
            if placing > 0 {
                frames.append(JobKeyframe(time: t, position: spot(first), dose: dose, activity: .placingLead))
                t += placing; dose += placingDose
                add(across, .walkingIn)
            }
            worked = min(work, workRate > 0 ? budget / workRate : .infinity)
            frames.append(JobKeyframe(time: t, position: spot(standAt), dose: dose, activity: .working))
            t += worked; dose += worked * workRate
            add(walkOut, .walkingOut)
            frames.append(JobKeyframe(time: t, position: spot(door), dose: dose, activity: .out))
        } else {
            worked = 0                                                       // setting up and walking alone is over the limit: nobody goes in
            frames.append(JobKeyframe(time: 0, position: spot(door), dose: 0, activity: .out))
        }
        let name: String
        switch (uses.leadSheet, uses.longTool) {
        case (false, false): name = "Normal tools"
        case (true, false): name = "Lead first"
        case (false, true): name = "Long tool"
        case (true, true): name = "Lead first, then long tool"
        }
        return JobWay(uses: uses, name: name, standAt: spot(standAt), leadPlacedFrom: placeFrom.map(spot), keyframes: frames,
                      fullDose: fixed + work * workRate, workSeconds: work, done: work > 0 ? worked / work : (budget > 0 ? 1 : 0),
                      longestJobFactor: workRate * work > 0 ? max(budget, 0) / (workRate * work) : .infinity)
    }

    private typealias Step = (time: Double, position: SIMD2<Float>, dose: Double)

    /// Time and dose along a walk, starting at 0. Same sum as the router (average rate of the two ends x time).
    private static func walk(_ cells: [Cell], grid: RouteGrid) -> [Step] {
        let points = cells.map { grid.heat.cellCenter(col: $0.col, row: $0.row) }
        var out: [Step] = [(0, points[0], 0)]
        for (a, b) in zip(points, points.dropFirst()) where a != b {
            let seconds = Double(simd_distance(a, b)) / grid.settings.walkingSpeed, last = out[out.count - 1]
            out.append((last.time + seconds, b, last.dose + 0.5 * (max(grid.rate(at: a), 0) + max(grid.rate(at: b), 0)) * seconds / 3600))
        }
        return out
    }

    private static func assumptions(grid: RouteGrid, have: JobMaterials, _ s: JobSettings) -> [JobAssumption] {
        func n(_ v: Double, _ places: Int = 1) -> String { String(format: "%.\(places)f", v).replacingOccurrences(of: ".0", with: "") }
        var list = [
            JobAssumption(kind: .plan, name: "Dose limit per person", value: "\(n(grid.settings.doseLimitMicroSv)) uSv", source: "set by the team"),
            JobAssumption(kind: .plan, name: "Radiation", value: "heat map", source: "simulated survey"),
            JobAssumption(kind: .estimate, name: "Walking speed", value: "\(n(grid.settings.walkingSpeed)) m/s", source: "app setting"),
            JobAssumption(kind: .estimate, name: "Job with normal tools", value: "\(n(s.jobSeconds / 60)) min", source: "the team"),
            JobAssumption(kind: .estimate, name: "Normal reach", value: "\(n(Double(s.normalReach))) m from the source", source: "the team"),
        ]
        if have.longTool {
            list.append(JobAssumption(kind: .estimate, name: "Long tool reach", value: "\(n(Double(s.longReach))) m from the source", source: "the team"))
            list.append(JobAssumption(kind: .estimate, name: "Long tool is slower", value: "\(n(s.longToolSlowdown))x the time", source: "the team"))
        }
        if have.leadSheet {
            list.append(JobAssumption(kind: .fact, name: "Lead that stops half of cesium-137", value: "\(n(LeadShield.halfValueLayer * 100)) cm", source: "OSHA"))
            list.append(JobAssumption(kind: .plan, name: "Lead sheet", value: "\(n(s.leadThickness * 100)) cm thick, lets \(n(LeadShield.transmission(thickness: s.leadThickness) * 100, 0))% through", source: "the team"))
            list.append(JobAssumption(kind: .estimate, name: "Placing the lead", value: "\(n(s.leadPlacingSeconds / 60)) min", source: "the team"))
        }
        return list
    }
}
