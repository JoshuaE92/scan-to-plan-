/*
Scan-to-Plan addition (not part of the original sample).

Play the plan: "get the source into the container". The question it answers:
can this crew pick up an exposed source, carry it to a lead container and get out with nobody over their limit?

The job, in order:
 1. pick it up  standing a pole's length away
 2. carry it    the shortest way to the container. The source moves WITH the person, a pole's length away the whole time,
                so every extra meter costs the same: this is why a far-away container breaks a plan
 3. put it away in the container. After that the lead stops nearly all of it

One person does all of it, or a crew splits it like a relay:
 - Only one person works at a time. The others wait, and waiting costs dose too.
 - They wait at the way in, or at a waiting spot you choose. Then the crew walks there together first, the job starts from there, and
   that walk counts too: a spot far from the source is no help if the way to it is hot. One person alone never waits, so they go straight in.
 - While it is still being picked up, the next person just takes over the work.
 - While it is being carried, it is set down on open floor, and the next person grabs it where the last one stood.
 - The next person walks in when the last one leaves the source.
 - Putting it away is not split.
More people = less each, but more for the crew together, because everyone walks in and out.

People are the LAST fix, not the first. DOE-STD-1098-2017, article 311: lowering one person's dose should generally not raise the
crew's total. So the fewest people who fit are used, however many are available, and `fixes` tries distance and time first.

Who does how much: the split that keeps the HIGHEST personal dose low, the best one among the hand-off spots it tries
(about every half meter, and every second of picking up).

How they carry it: the person and the pole are planned together, so the pole swings around corners and doorways at a speed a person can manage,
without touching a wall or a shelf (it is lifted over low furniture), and the source never comes closer than the pole's length until it goes into the container.

The way out counts. If the plan goes over the limit, playback pauses at the LAST MOMENT TO TURN BACK: later than that, even
setting the source down and leaving takes them over. What to do then is the team's call.

The container has to be put there first, near a bare source. That is not played, but its dose is estimated (walking in, placing it, walking out),
it counts in "the most anyone gets", and a spot that would take someone over the limit is refused.

Simplifications: one point source; nothing shields a person while they work with it; the pole passes over furniture but never through
a wall; people don't shield each other; only the people handling the source are simulated (a real team also has backup).
Every moment is a KEYFRAME and everything between two keyframes changes in a straight line (like CrewSimulation).
Pure Foundation + simd (tools/tests/run_retrieval_selftest.sh). Everything is SIMULATED; numbers are illustrative, not operational.
*/

import Foundation
import simd

// MARK: - The plan going in

struct RetrievalPlan: Codable, Equatable {
    var door: SIMD2<Float>                  // (x, z): where people start and leave
    var source: SIMD2<Float>
    var sourceRateAt1m: Double              // uSv/h at 1 m, bare
    var container: SIMD2<Float>
    var crew = 1                            // people available. The fewest who fit are used
    var waitingSpot: SIMD2<Float>?          // nil = they wait at the door
    var poleLength: Float = 2.0             // ESTIMATE: m between the person and the source
    var pickUpSeconds = 15.0                // ESTIMATE: getting it loose and onto the pole
    var putAwaySeconds = 10.0               // ESTIMATE: drop it in and close the lid
    var setDownSeconds = 3.0                // ESTIMATE: hand-off, putting it on the floor
    var grabSeconds = 5.0                   // ESTIMATE: hand-off, the next person getting it back on the pole
    var swingSpeed = 1.0                    // ESTIMATE: m/s, how fast the end of the pole can be moved around them
    var containerLead = 0.05                // ESTIMATE: m of lead all around
    var placeContainerSeconds = 120.0       // ESTIMATE: standing where the container goes while it is put in place
    var useEveryone: Bool?                  // true = "what if one more person?": all of `crew` share the work, also when fewer would fit
    var thinWalls: Bool?                    // true = the walls stop nothing, instead of the assumed concrete (WallAssumption)
}

/// job.json: the plans you saved (the team's plan, and the others inside it), next to the scan's own files (docs/ARCHITECTURE.md). It holds what goes IN; it's played through the
/// engine again when it opens, so it can't show an old answer for a room that has changed since.
struct RetrievalFile: Codable {
    static let name = "job.json"
    var note = "Scan-to-Plan: get the source out. SIMULATED, with a made-up source. Not a clearance to enter. Scan frame, meters, uSv."
    var plan: RetrievalPlan
    var limit: Double                       // uSv for each person
    var walkingSpeed: Double                // m/s
    var people: Int                         // what the simulation said when it was kept
    var highestDose: Double
    var saved: String                       // ISO-8601
    var id: String? = nil                   // nil = saved before a room could have more than one
    var name: String? = nil
    var most: Double? = nil                 // uSv, the most anyone gets, also whoever puts the container there
    var others: [RetrievalFile]? = nil      // only in the first one, see SavedPlans

    var isOver: Bool { highestDose > limit + 1e-6 }
    var mostAnyone: Double { most ?? highestDose }

    /// The room (an avoided area, equipment) or the app changed enough that the kept answer isn't true anymore
    func differs(from run: RetrievalRun) -> Bool {
        run.people.count != people || abs(run.highestDose - highestDose) > max(1, highestDose * 0.01)
    }
}

/// All the plans of a room, for the same job done in different ways. The first one is the team's plan: Finish and trainings use that one.
/// It's also what is written as job.json, with the others inside it. So one file holds them all, and copies, versions and shared rooms have them too.
struct SavedPlans {
    private(set) var all: [RetrievalFile] = []

    init(_ file: RetrievalFile?) {
        guard var first = file else { return }
        let rest = first.others ?? []
        first.others = nil
        for var p in [first] + rest {
            p.id = p.id ?? "first"
            p.name = p.name ?? Self.name(for: p, among: all)
            all.append(p)
        }
    }

    /// What goes into job.json. nil = no plans left
    var file: RetrievalFile? {
        guard var first = all.first else { return nil }
        if all.count > 1 { first.others = Array(all.dropFirst()) }
        return first
    }

    /// The saved plan that is exactly this one
    func match(_ plan: RetrievalPlan, limit: Double, speed: Double) -> RetrievalFile? {
        all.first { $0.plan == plan && $0.limit == limit && $0.walkingSpeed == speed }
    }

    /// A plan over the limit doesn't stay the team's plan once there's one that works
    mutating func add(_ new: RetrievalFile) {
        var new = new
        new.id = UUID().uuidString; new.others = nil
        new.name = Self.name(for: new, among: all)
        if let first = all.first, first.isOver, !new.isOver { all.insert(new, at: 0) } else { all.append(new) }
    }

    /// The same plan with new numbers, because the room changed
    mutating func update(_ id: String?, _ new: RetrievalFile) {
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        var new = new
        new.id = id; new.name = all[i].name; new.others = nil
        all[i] = new
        putWorkingFirst()
    }

    mutating func rename(_ id: String?, _ name: String) {
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard !name.isEmpty, let i = all.firstIndex(where: { $0.id == id }) else { return }
        all[i].name = name
    }

    mutating func makeTeams(_ id: String?) {
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        all.insert(all.remove(at: i), at: 0)
    }

    mutating func remove(_ id: String?) { all.removeAll { $0.id == id }; putWorkingFirst() }

    private mutating func putWorkingFirst() {
        if all.first?.isOver == true, let works = all.first(where: { !$0.isOver }) { makeTeams(works.id) }
    }

    /// "2 people". If that's taken, with what makes it different: "2 people, 3 m pole"
    static func name(for p: RetrievalFile, among others: [RetrievalFile]) -> String {
        let taken = Set(others.compactMap(\.name)), base = p.people == 1 ? "1 person" : "\(p.people) people"
        guard taken.contains(base), let same = others.first(where: { $0.name == base }) else { return base }
        var better = base
        if p.plan.poleLength != same.plan.poleLength { better = "\(base), \(String(format: "%g", p.plan.poleLength)) m pole" }
        else if simd_distance(p.plan.container, same.plan.container) > 0.3 { better = "\(base), container moved" }
        return taken.contains(better) ? (2...).lazy.map { "\(better) (\($0))" }.first { !taken.contains($0) }! : better
    }
}

// MARK: - The playback coming out

enum RetrievalStep: String, CaseIterable {
    case waiting, walkingIn, pickingUp, grabbing, carrying, settingDown, puttingAway, walkingOut, out, gathering
    var inWords: String {
        switch self {
        case .waiting: return "waiting"
        case .walkingIn: return "walking in"
        case .pickingUp: return "picking it up"
        case .grabbing: return "taking over"
        case .carrying: return "carrying it"
        case .settingDown: return "setting it down"
        case .puttingAway: return "putting it in the container"
        case .walkingOut: return "walking out"
        case .out: return "out"
        case .gathering: return "walking to the waiting spot"
        }
    }
}

struct RetrievalKeyframe {
    let time: Double                        // seconds since Play
    let position: SIMD2<Float>
    let dose: Double                        // uSv so far
    let step: RetrievalStep                 // what they do FROM this moment on
    var carryIndex: Int? = nil              // where on the carry path, while carrying
}

struct RetrievalPerson {
    let number: Int                         // 1, 2, 3...
    let keyframes: [RetrievalKeyframe]
    let doseByStep: [RetrievalStep: Double]
    var totalDose: Double { keyframes.last?.dose ?? 0 }
}

struct SourceKeyframe {
    let time: Double
    let position: SIMD2<Float>
    let inContainer: Bool
}

struct RetrievalProblem {
    let time: Double                        // playback pauses here: the last moment to turn back (0 = they should not go in at all)
    let position: SIMD2<Float>
    let person: Int
    let shareOfLimit: Double                // how much of the limit is used at that moment, 0...1
    let overTime: Double                    // when they would go over if they kept going...
    let overStep: RetrievalStep             // ...and what they would be doing
    let biggestPart: RetrievalStep          // the step that costs this person the most
    let metersLeftToCarry: Double?          // to the container when they go over, only if that is while carrying
    let message: String
}

/// One change that makes the plan fit, already played through the engine
struct RetrievalFix {
    let title: String
    let plan: RetrievalPlan
    let highestDose: Double                 // the most anyone gets, also whoever puts the container there
    let crewDose: Double
    let totalDose: Double                   // the crew and whoever puts the container there
}

struct RetrievalRun {
    let people: [RetrievalPerson]           // only the ones who are needed
    let source: [SourceKeyframe]
    let limit: Double
    let carryMeters: Double
    /// ONE person only: about how far they could carry it and still make it. 0 = no container spot fixes this plan
    let longestCarryMeters: Double
    let placingDose: Double                 // uSv, estimate for whoever puts the container there, walking in and out included. Not in crewDose
    let problem: RetrievalProblem?          // the first one. nil = everyone under the limit in this simulation. Never a clearance to enter
    var highestDose: Double { people.map(\.totalDose).max() ?? 0 }
    var crewDose: Double { people.reduce(0) { $0 + $1.totalDose } }
    /// Everyone who gets dose from this plan, also whoever puts the container there
    var totalDose: Double { crewDose + placingDose }
    /// Could one of these people also have put the container there?
    var needsSomeoneElseToPlace: Bool { highestDose + placingDose > limit }
    /// How much stronger the source could be before this exact plan goes over: 0.1 = 10%. Every dose here grows in step with the source
    var margin: Double { mostAnyone > 0 ? limit / mostAnyone - 1 : .infinity }
    /// The highest dose of everybody the plan needs, also whoever puts the container there. This is the number to judge a plan by
    var mostAnyone: Double { max(highestDose, placingDose) }
    var duration: Double { people.compactMap { $0.keyframes.last?.time }.max() ?? 0 }
}

enum RetrievalError: String, Error {
    case cantReachSource = "There is no way to get to the source."
    case cantReachWaitingSpot = "There is no way to walk to that waiting spot."
    case cantReachContainer = "There is no way to carry it to the container with this pole."
    case containerDoesNotFit = "The container doesn't fit there: a wall or furniture is in the way."
    case containerSpotTooHot = "Too close to the source: whoever puts the container there would go over the limit, walking in and out included."
}

extension RoomLayout {
    static let hands: Float = 1             // ESTIMATE: how high they hold the pole
    static let liftOver: Float = 0.92       // the tallest thing they can still lift the pole over, a little under their hands
    static let carryLow: Float = 0.35       // the source's height over open floor

    /// How high the source has to be so the pole (from the hands of the person at `p` to the source at `tip`) clears the low furniture under it
    func carryHeight(from p: SIMD2<Float>, to tip: SIMD2<Float>) -> Float {
        var need = Self.carryLow
        for o in objects where o.top <= Self.liftOver {
            for k in 1...40 {
                let f = Float(k) / 40
                if o.contains(p + (tip - p) * f, margin: 0.05) { need = max(need, (o.top + 0.06 - Self.hands * (1 - f)) / f) }
            }
        }
        return need
    }
}

extension RetrievalRun {
    /// The source's height while someone carries it, for drawing. It starts to rise before the furniture and comes down after it, without a jump.
    /// `positions` = where that person and the source are at a time
    static func carryHeight(at t: Double, in room: RoomLayout, positions: (Double) -> (person: SIMD2<Float>, source: SIMD2<Float>)) -> Float {
        (-12...12).reduce(RoomLayout.carryLow) { most, k in
            let u = Double(k) / 10, q = positions(t + u), x = Float(min(max((abs(u) - 0.2) / 1, 0), 1)), fade = 1 - x * x * (3 - 2 * x)
            return max(most, RoomLayout.carryLow + (room.carryHeight(from: q.person, to: q.source) - RoomLayout.carryLow) * fade)
        }
    }
}

// MARK: - The engine

/// The walks and distances for one container spot. Worked out once, then any crew size or step time is quick to play.
struct RetrievalSimulator {
    private typealias Cell = (col: Int, row: Int)
    private typealias Leg = [(time: Double, position: SIMD2<Float>, dose: Double)]      // a walk, starting at time 0 and dose 0

    /// A place where one person can leave the job and the next can start
    private struct HandOff {
        let carryIndex: Int                 // where on the carry path (0 = still where it was found)
        let source: SIMD2<Float>
        var walkIn: Leg
        let walkOut: Leg
        let waitRate: Double                // uSv per second at the waiting spot while the source lies here
    }

    private var plan: RetrievalPlan
    private let speed: Double, limit: Double
    private let wait: SIMD2<Float>
    private let carryPath: [SIMD2<Float>], tips: [SIMD2<Float>]          // the person, and the source on the pole behind them
    private let carryTime: [Double], carryWaitDose: [Double]             // running totals along the carry path
    private var gather: Leg                                              // everyone, from the way in to the waiting spot, before the job starts
    private let straightIn: Leg                                          // one person alone: from the way in to the source, no waiting spot
    private var handOffs: [HandOff]                                      // [0] = where the source was found
    private let lastWalkOut: Leg
    private let placingDose: Double
    private let pickUpRate: Double                                       // uSv per second
    private let carryRate: Double                                        // the same all the way: always a pole's length
    private let carryMeters: [Double]                                    // walked so far, along the carry path
    /// Dose rate for each piece of putting it away. Around a corner they may have to stand closer than a pole's length, and that costs more
    private let putAwayRates: [Double]
    private func putAwayDose(_ piece: Int) -> Double { putAwayRates[piece] * plan.putAwaySeconds / Double(putAwayRates.count) }
    private let swingPoints: [SIMD2<Float>]                              // where the source is at the end of each piece
    private static let pieces = 24

    /// `grid` gives the floor, the walking speed and the dose limit. Its heat map is not used: the radiation moves here, so it is worked out from the source.
    /// `openWalk` = choose the walk in, and with it where they stand to pick up, as if the walls stopped nothing. See `best`
    init(_ plan: RetrievalPlan, grid: RouteGrid, room: RoomLayout, openWalk: Bool = false) throws {
        var room = room
        room.wallsStop = plan.thinWalls != true
        room.addBlocker(at: plan.container, size: 0.6)                      // nobody walks through the container
        let speed = grid.settings.walkingSpeed, reach = plan.poleLength, h = grid.heat, n = h.width * h.height
        let walls = room.wallSegmentsWithDoorways()
        // First what takes no time to know: the app may try dozens of spots around a tap
        guard !walls.contains(where: { RouteGrid.distance(from: plan.container, to: $0) < 0.3 }),
              !room.objects.dropLast().contains(where: { $0.contains(plan.container, margin: 0.3) }) else { throw RetrievalError.containerDoesNotFit }
        let perSecond = { (from: SIMD2<Float>, at: SIMD2<Float>, strength: Double) -> Double in
            let r = max(Double(simd_distance(from, at)), RadiationPhysics.minDistance)
            return strength * room.transmission(from: SIMD3(from.x, 1, from.y), to: SIMD3(at.x, 1, at.y)) / (r * r) / 3600
        }
        let whereFound = { (p: SIMD2<Float>) in perSecond(plan.source, p, plan.sourceRateAt1m) }
        let standing = whereFound(plan.container) * plan.placeContainerSeconds
        if standing > grid.settings.doseLimitMicroSv { throw RetrievalError.containerSpotTooHot }
        // The pole can't go through furniture either. Tall things (shelves) block it; over low ones (a bed) they lift it, see `carryHeight`.
        // Picking up and setting down happen at the floor, so there everything blocks it. What the source lies on (a table) doesn't count
        let things = room.objects.dropLast().filter { !$0.contains(plan.source, margin: 0) }
        let tall = walls + things.filter { $0.top > RoomLayout.liftOver }.flatMap(\.sides), all = walls + things.flatMap(\.sides)
        // A person is about 0.5 m wide: keep the middle of them that far from walls and furniture
        let body = RoomLayout.walkerRadius
        let standable = (0..<n).map { i -> Bool in
            let c = h.cellCenter(col: i % h.width, row: i / h.width)
            return h.inside[i] && !walls.contains { RouteGrid.distance(from: c, to: $0) < body } && !room.objects.contains { $0.contains(c, margin: body) }
        }
        // The same floor with a different radiation map each time the source is somewhere else
        func floor(_ rate: (SIMD2<Float>) -> Double) -> RouteGrid {
            let values = (0..<n).map { standable[$0] ? Float(rate(h.cellCenter(col: $0 % h.width, row: $0 / h.width)) * 3600) : 0 }
            return RouteGrid(heat: HeatMapGrid(originX: h.originX, originZ: h.originZ, resolution: h.resolution, width: h.width, height: h.height, unit: h.unit,
                                               values: values, uncertainty: [Float](repeating: 0, count: n), inside: standable), room: room, settings: grid.settings)
        }
        let center = { (c: Cell) in h.cellCenter(col: c.col, row: c.row) }
        /// Time and dose along a walk: average rate of the two ends x time
        func leg(_ cells: [Cell], _ rate: (SIMD2<Float>) -> Double) -> Leg {
            let p = cells.map(center)
            var out: Leg = [(0, p[0], 0)], before = rate(p[0])
            for q in p.dropFirst() {
                let last = out[out.count - 1], seconds = Double(simd_distance(last.position, q)) / speed, here = rate(q)
                out.append((last.time + seconds, q, last.dose + 0.5 * (before + here) * seconds))
                before = here
            }
            return out
        }

        let lying = floor(whereFound)
        guard let door = lying.nearestFreeCell(to: plan.door), let straight = RetrievalSimulator.approach(plan.source, from: door, on: openWalk ? floor({ p in 1 / pow(max(Double(simd_distance(plan.source, p)), RadiationPhysics.minDistance), 2) }) : lying, walls: all, reach: reach) else { throw RetrievalError.cantReachSource }
        let stand = straight.last!
        // Whoever puts the container there also walks in and out past the bare source
        let bring = lying.nearestFreeCell(to: plan.container).flatMap { lying.findPath(from: door, to: $0) }.map { leg($0, whereFound).last!.dose } ?? 0
        let placingDose = standing + 2 * bring
        guard let waitCell = plan.waitingSpot == nil ? door : lying.nearestFreeCell(to: plan.waitingSpot!), let toWait = lying.findPath(from: door, to: waitCell),
              let walkIn = plan.waitingSpot == nil ? straight : lying.findPath(from: waitCell, to: stand) else { throw RetrievalError.cantReachWaitingSpot }
        if placingDose > grid.settings.doseLimitMicroSv { throw RetrievalError.containerSpotTooHot }
        guard let trip = RetrievalSimulator.carry(plan, from: stand, on: floor { _ in 0 }, walls: tall, speed: speed) else { throw RetrievalError.cantReachContainer }
        let carry = trip.cells
        let leftover = { (p: SIMD2<Float>) in perSecond(plan.container, p, plan.sourceRateAt1m * LeadShield.transmission(thickness: plan.containerLead)) }
        guard let home = floor(leftover).findPath(from: carry.last!, to: door), let firstOut = lying.findPath(from: stand, to: door) else { throw RetrievalError.cantReachContainer }

        let path = carry.map(center), wait = center(waitCell), tips = trip.tips, times = trip.times
        var waits = [0.0], meters = [0.0]
        for i in path.indices.dropFirst() {
            waits.append(waits[i - 1] + 0.5 * (perSecond(tips[i - 1], wait, plan.sourceRateAt1m) + perSecond(tips[i], wait, plan.sourceRateAt1m)) * (times[i] - times[i - 1]))
            meters.append(meters[i - 1] + Double(simd_distance(path[i - 1], path[i])))
        }

        // Places to hand over: where it was found, then about every half meter where it would lie on open floor in plain sight
        var spots = [HandOff(carryIndex: 0, source: plan.source, walkIn: leg(walkIn, whereFound), walkOut: leg(firstOut, whereFound), waitRate: whereFound(wait))]
        do {
            var last = 0.0
            for i in path.indices.dropFirst() where meters[i] - last >= 0.5 || i == path.count - 1 {
                guard let c = grid.cell(of: tips[i]), lying.isFree(c.col, c.row),
                      !all.contains(where: { RoomLayout.intersection(path[i], tips[i], $0.a, $0.b) != nil }) else { continue }
                last = meters[i]
                let rate = { (p: SIMD2<Float>) in perSecond(tips[i], p, plan.sourceRateAt1m) }
                let map = floor(rate)
                guard let come = map.findPath(from: waitCell, to: carry[i]), let go = map.findPath(from: carry[i], to: door) else { continue }
                spots.append(HandOff(carryIndex: i, source: tips[i], walkIn: leg(come, rate), walkOut: leg(go, rate), waitRate: rate(wait)))
            }
        }
        self.plan = plan; self.speed = speed; self.limit = grid.settings.doseLimitMicroSv; self.wait = wait
        self.carryPath = path; self.tips = tips; self.carryTime = times; self.carryWaitDose = waits
        self.straightIn = leg(straight, whereFound); self.gather = leg(toWait, whereFound)
        self.handOffs = spots; self.lastWalkOut = leg(home, leftover)
        self.placingDose = placingDose
        self.carryMeters = meters
        // Into the container in a straight line, while they stand still. In small pieces, because closer costs much more
        let n0 = Float(RetrievalSimulator.pieces), last = tips.last!
        self.swingPoints = (1...RetrievalSimulator.pieces).map { $0 == RetrievalSimulator.pieces ? plan.container : last + (plan.container - last) * (Float($0) / n0) }
        self.putAwayRates = zip([last] + swingPoints, swingPoints).map { a, b in
            plan.sourceRateAt1m / pow(max(Double(simd_distance(path.last!, (a + b) / 2)), RadiationPhysics.minDistance), 2) / 3600
        }
        self.pickUpRate = whereFound(path[0]); self.carryRate = plan.sourceRateAt1m / Double(trip.reach * trip.reach) / 3600
    }

    static func run(_ plan: RetrievalPlan, grid: RouteGrid, room: RoomLayout) throws -> RetrievalRun {
        try best(plan, grid: grid, room: room).run()
    }

    /// The walk in with the least dose isn't always the best start for the whole job: it can end on the far side of the source, with a longer carry.
    /// So a second place to stand is tried too, and the plan where the most anyone gets is lower wins. (Without this, thinner walls could look better.)
    static func best(_ plan: RetrievalPlan, grid: RouteGrid, room: RoomLayout) throws -> RetrievalSimulator {
        let one = Result { try RetrievalSimulator(plan, grid: grid, room: room) }
        guard plan.thinWalls != true else { return try one.get() }
        // These two don't depend on where they stand to pick up, so the second try would fail the same way
        if case .failure(let e as RetrievalError) = one, e == .containerDoesNotFit || e == .containerSpotTooHot { throw e }
        guard let other = try? RetrievalSimulator(plan, grid: grid, room: room, openWalk: true) else { return try one.get() }
        guard let first = try? one.get() else { return other }
        if first.carryPath[0] == other.carryPath[0] { return first }
        let a = first.run(), b = other.run()
        if (a.problem == nil) != (b.problem == nil) { return a.problem == nil ? first : other }
        return b.mostAnyone < a.mostAnyone ? other : first
    }

    // MARK: - Who does how much

    /// Where one person's turn ends. `spot` = index in handOffs, nil = the job is done
    private struct Mark { var spot: Int?; var pickedSeconds: Double }
    private struct Turn { let from: Mark, to: Mark; let start: Double; let waited: Double }

    /// Dose for one turn without the waiting, how long until they leave the source, and what someone waiting gets meanwhile
    private func cost(_ a: Mark, _ b: Mark) -> (dose: Double, seconds: Double, waitDose: Double) {
        let from = handOffs[a.spot!], arrive = from.walkIn.last!
        var dose = arrive.dose, seconds = arrive.time, waiting = arrive.time * from.waitRate
        func work(_ s: Double, _ rate: Double, _ waitRate: Double) { dose += s * rate; seconds += s; waiting += s * waitRate }
        let picks = (b.spot == 0 ? b.pickedSeconds : plan.pickUpSeconds) - a.pickedSeconds
        if a.spot == 0 { work(picks, pickUpRate, from.waitRate) } else { work(plan.grabSeconds, carryRate, from.waitRate) }
        if b.spot == 0 { return (dose + from.walkOut.last!.dose, seconds, waiting) }
        let end = b.spot.map { handOffs[$0].carryIndex } ?? carryPath.count - 1
        let carried = carryTime[end] - carryTime[from.carryIndex]
        dose += carried * carryRate; seconds += carried; waiting += carryWaitDose[end] - carryWaitDose[from.carryIndex]
        if let spot = b.spot {
            work(plan.setDownSeconds, carryRate, handOffs[spot].waitRate)
            return (dose + handOffs[spot].walkOut.last!.dose, seconds, waiting)
        }
        dose += putAwayRates.indices.reduce(0) { $0 + putAwayDose($1) }; seconds += plan.putAwaySeconds
        return (dose + lastWalkOut.last!.dose, seconds, waiting)
    }

    /// The split where nobody passes `cap`, if there is one with up to `people` people. Goes through the marks in order and keeps, for
    /// "this many people have been, and the job is here", the way there with the least waiting: nothing else about the past matters.
    private func turns(cap: Double, people: Int, marks: [Mark], costs: [[(dose: Double, seconds: Double, waitDose: Double)?]]) -> [Turn]? {
        let done = marks.count - 1
        var waited = [Double](repeating: .infinity, count: marks.count), cameFrom: [[Int]] = []
        waited[0] = gather.last!.dose
        for _ in 0..<people {
            var next = [Double](repeating: .infinity, count: marks.count), from = [Int](repeating: -1, count: marks.count)
            for a in 0..<done where waited[a] < .infinity {
                for b in (a + 1)...done {
                    guard let c = costs[a][b], waited[a] + c.dose <= cap, waited[a] + c.waitDose < next[b] else { continue }
                    next[b] = waited[a] + c.waitDose; from[b] = a
                }
            }
            cameFrom.append(from)
            if from[done] >= 0 {
                var stops = [done]
                for layer in cameFrom.reversed() { stops.append(layer[stops.last!]) }
                stops.reverse()
                var out: [Turn] = [], start = 0.0, sofar = 0.0
                for (a, b) in zip(stops, stops.dropFirst()) {
                    out.append(Turn(from: marks[a], to: marks[b], start: start, waited: sofar))
                    start += costs[a][b]!.seconds; sofar += costs[a][b]!.waitDose
                }
                return out
            }
            waited = next
        }
        return nil
    }

    /// Up to `crew` people, with the highest personal dose as low as it gets
    private func bestSplit(crew: Int) -> [Turn] {
        let alone = Mark(spot: nil, pickedSeconds: plan.pickUpSeconds), start = Mark(spot: 0, pickedSeconds: 0)
        var best = [Turn(from: start, to: alone, start: 0, waited: 0)]
        guard crew > 1 else { return best }
        var marks = stride(from: 0, to: plan.pickUpSeconds, by: 1).map { Mark(spot: 0, pickedSeconds: $0) }
        marks += handOffs.indices.dropFirst().map { Mark(spot: $0, pickedSeconds: plan.pickUpSeconds) } + [alone]
        let costs = marks.indices.map { a in marks.indices.map { b in b > a && marks[a].spot != nil ? cost(marks[a], marks[b]) : nil } }
        var low = 0.0, high = gather.last!.dose + cost(start, alone).dose
        for _ in 0..<30 {                                                    // halve the range each time
            let middle = (low + high) / 2
            if let t = turns(cap: middle, people: crew, marks: marks, costs: costs) { best = t; high = middle } else { low = middle }
        }
        return best
    }

    // MARK: - Play it

    /// The fewest people who fit, up to the plan's crew. If no number fits: the whole crew, with the highest dose as low as it gets
    func run() -> RetrievalRun {
        var solo = self
        solo.handOffs[0].walkIn = straightIn; solo.gather = [straightIn[0]]
        var last = solo.play(bestSplit(crew: 1))
        for n in stride(from: 2, through: plan.crew, by: 1) where last.problem != nil || plan.useEveryone == true {
            let split = bestSplit(crew: n)
            if split.count > 1 { last = play(split) }                       // a hot waiting spot: splitting it is worse than one person alone
        }
        return last
    }

    private func play(_ best: [Turn]) -> RetrievalRun {
        let alone = Mark(spot: nil, pickedSeconds: plan.pickUpSeconds), start = Mark(spot: 0, pickedSeconds: 0)
        var people: [RetrievalPerson] = [], source = [SourceKeyframe(time: 0, position: plan.source, inContainer: false)]
        for (k, turn) in best.enumerated() {
            var frames: [RetrievalKeyframe] = [], byStep: [RetrievalStep: Double] = [:], t = 0.0, dose = 0.0
            func stay(_ seconds: Double, dose d: Double, at p: SIMD2<Float>, _ step: RetrievalStep, _ index: Int? = nil) {
                guard seconds > 0 else { return }
                frames.append(RetrievalKeyframe(time: t, position: p, dose: dose, step: step, carryIndex: index))
                t += seconds; dose += d; byStep[step, default: 0] += d
            }
            func walk(_ leg: Leg, _ step: RetrievalStep) {
                for (a, b) in zip(leg, leg.dropFirst()) { stay(b.time - a.time, dose: b.dose - a.dose, at: a.position, step) }
            }
            func sourceIs(_ p: SIMD2<Float>, inContainer: Bool = false) { source.append(SourceKeyframe(time: t, position: p, inContainer: inContainer)) }

            // Waiting: one keyframe each time someone before them did something, so the dose follows what the source was doing
            walk(gather, .gathering)
            for before in best[0..<k] {
                for piece in waitingPieces(before) { stay(piece.seconds, dose: piece.dose, at: wait, .waiting) }
            }
            let from = handOffs[turn.from.spot!]
            walk(from.walkIn, .walkingIn)
            let spot = carryPath[from.carryIndex]
            if turn.from.spot == 0 {
                let s = (turn.to.spot == 0 ? turn.to.pickedSeconds : plan.pickUpSeconds) - turn.from.pickedSeconds
                stay(s, dose: s * pickUpRate, at: spot, .pickingUp)
            } else {
                stay(plan.grabSeconds, dose: plan.grabSeconds * carryRate, at: spot, .grabbing)
            }
            var leaving = from.walkOut
            if turn.to.spot != 0 {
                sourceIs(from.source)
                let end = turn.to.spot.map { handOffs[$0].carryIndex } ?? carryPath.count - 1
                for i in from.carryIndex..<max(end, from.carryIndex) {
                    let s = carryTime[i + 1] - carryTime[i]
                    stay(s, dose: s * carryRate, at: carryPath[i], .carrying, i)
                    sourceIs(tips[i + 1])
                }
                let here = carryPath[end]
                if let to = turn.to.spot {
                    stay(plan.setDownSeconds, dose: plan.setDownSeconds * carryRate, at: here, .settingDown, end)
                    leaving = handOffs[to].walkOut
                } else {
                    // The pole swings round to the container
                    for (i, p) in swingPoints.enumerated() {
                        stay(plan.putAwaySeconds / Double(swingPoints.count), dose: putAwayDose(i), at: here, .puttingAway, end)
                        sourceIs(p, inContainer: i == swingPoints.count - 1)
                    }
                    leaving = lastWalkOut
                }
            }
            walk(leaving, .walkingOut)
            frames.append(RetrievalKeyframe(time: t, position: leaving.last!.position, dose: dose, step: .out))
            people.append(RetrievalPerson(number: k + 1, keyframes: frames, doseByStep: byStep))
        }

        let alonePerson = cost(start, alone).dose, carrySeconds = carryTime.last!
        let leftForCarrying = limit - (alonePerson - carrySeconds * carryRate)
        return RetrievalRun(people: people, source: source, limit: limit, carryMeters: carryMeters.last!,
                            longestCarryMeters: max(leftForCarrying, 0) / carryRate * speed, placingDose: placingDose,
                            problem: firstProblem(people, turns: best))
    }

    // MARK: - What would fix it

    /// Single changes that make a broken plan fit, each one played through the engine. In the order to consider them:
    /// distance, then time, then more people. Empty = no single change tried here is enough.
    static func fixes(_ plan: RetrievalPlan, grid: RouteGrid, room: RoomLayout, mostPeople: Int = 4) -> [RetrievalFix] {
        guard let now = try? Self.best(plan, grid: grid, room: room), now.run().problem != nil else { return [] }
        var out: [RetrievalFix] = []
        func works(_ title: String, _ p: RetrievalPlan, _ sim: RetrievalSimulator?) -> Bool {
            guard let x = sim?.run(), x.problem == nil, x.limit / max(x.highestDose, 1e-9) >= 1.05 else { return false }
            out.append(RetrievalFix(title: title, plan: p, highestDose: x.mostAnyone, crewDose: x.crewDose, totalDose: x.totalDose))
            return true
        }
        // Closer container: near the way they already carry it, on open floor with room around it. The farthest from the source that leaves
        // 10% to spare, or else the farthest that fits at all
        if let better = coolerWaitingSpot(plan, grid: grid, room: room) { _ = works("Wait in a better spot", better.plan, better.sim) }
        let walls = room.wallSegmentsWithDoorways(), h = grid.heat
        var close: [(plan: RetrievalPlan, sim: RetrievalSimulator)] = []
        let spare = { (x: RetrievalRun) in x.limit / max(x.highestDose, 1e-9) - 1 }
        for source in now.handOffs.dropFirst().reversed().map(\.source) {
            let spots = (0..<(h.width * h.height)).lazy.map { h.cellCenter(col: $0 % h.width, row: $0 / h.width) }.filter { simd_distance($0, source) < 1 }
            let open = spots.filter { c in
                grid.cell(of: c).map { grid.isFree($0.col, $0.row) } == true && !walls.contains { RouteGrid.distance(from: c, to: $0) < 0.5 }
                    && !room.objects.contains { $0.contains(c, margin: 0.5) } && !room.passages.contains { RouteGrid.distance(from: c, to: $0) < 0.9 }
            }
            guard let spot = open.min(by: { simd_distance($0, source) < simd_distance($1, source) }) else { continue }
            var p = plan; p.container = spot
            guard let sim = try? Self.best(p, grid: grid, room: room), case let x = sim.run(), x.problem == nil else { continue }
            close.append((p, sim))
            if spare(x) >= 0.1 { break }
        }
        if let pick = close.last(where: { spare($0.sim.run()) >= 0.1 }) ?? close.first { _ = works("Move the container closer", pick.plan, pick.sim) }
        for length in stride(from: (plan.poleLength * 2).rounded(.down) / 2 + 0.5, through: 4, by: 0.5) {
            var p = plan; p.poleLength = length
            if works("Use a \(String(format: "%g", length)) m pole", p, try? Self.best(p, grid: grid, room: room)) { break }
        }
        func quicker(_ seconds: Double, _ title: String, _ change: (inout RetrievalPlan, Double) -> Void) {
            for s in stride(from: (seconds / 5).rounded(.up) * 5 - 5, through: 5, by: -5) {
                var p = plan; change(&p, s)
                if works("\(title) in \(Int(s)) s", p, try? Self.best(p, grid: grid, room: room)) { return }
            }
        }
        quicker(plan.pickUpSeconds, "Practice: pick it up") { $0.pickUpSeconds = $1 }
        quicker(plan.putAwaySeconds, "Practice: put it away") { $0.putAwaySeconds = $1 }
        for n in stride(from: plan.crew + 1, through: mostPeople, by: 1) {
            var p = plan; p.crew = n
            if works("Use \(n) people", p, try? Self.best(p, grid: grid, room: room)) { break }
        }
        return out
    }

    /// A spot to wait where the person with the highest dose gets clearly less (at least 2%), played through the engine. nil = nobody waits, or there's none
    static func betterWaitingSpot(_ plan: RetrievalPlan, grid: RouteGrid, room: RoomLayout) -> RetrievalPlan? { coolerWaitingSpot(plan, grid: grid, room: room)?.plan }

    private static func coolerWaitingSpot(_ plan: RetrievalPlan, grid: RouteGrid, room: RoomLayout) -> (plan: RetrievalPlan, sim: RetrievalSimulator)? {
        var room = room
        room.wallsStop = plan.thinWalls != true
        guard plan.crew > 1, let now = try? Self.best(plan, grid: grid, room: room), let door = grid.nearestFreeCell(to: plan.door) else { return nil }
        let today = now.run(), h = grid.heat, canReach = grid.reachable(from: door)
        guard today.people.count > 1 || today.problem != nil else { return nil }
        // How much someone standing there gets while the source lies there and while it moves by, walls included
        let lies = now.straightIn.last!.time + plan.pickUpSeconds, last = now.tips.count - 1
        let moments = [(plan.source, lies)] + stride(from: 0, to: last, by: max(last / 8, 1)).map { (now.tips[$0], now.carryTime[last] / 8) }
        func waiting(_ c: SIMD2<Float>) -> Double {
            moments.reduce(0) { sum, m in
                sum + m.1 * room.transmission(from: SIMD3(m.0.x, 1, m.0.y), to: SIMD3(c.x, 1, c.y)) / max(Double(simd_distance_squared(m.0, c)), 0.09)
            }
        }
        // The best one close to the way in, the best one a bit farther...: farther is cooler to stand but longer to walk, so the engine decides
        let bands: [Float] = [1.5, 3, 5, 8, 100]
        var best = [(spot: SIMD2<Float>, dose: Double)?](repeating: nil, count: bands.count)
        for row in stride(from: 0, to: h.height, by: 3) { for col in stride(from: 0, to: h.width, by: 3) where canReach[row * grid.width + col] {
            let c = h.cellCenter(col: col, row: row), band = bands.firstIndex { simd_distance(c, plan.door) < $0 }!, dose = waiting(c)
            if dose < best[band]?.dose ?? .infinity { best[band] = (c, dose) }
        } }
        var pick: (plan: RetrievalPlan, sim: RetrievalSimulator)?, lowest = today.highestDose * 0.98
        for b in best.compactMap({ $0 }) {
            var p = plan; p.waitingSpot = b.spot
            guard let sim = try? Self.best(p, grid: grid, room: room), case let x = sim.run(), x.highestDose < lowest else { continue }
            pick = (p, sim); lowest = x.highestDose
        }
        return pick
    }

    private func waitingPieces(_ turn: Turn) -> [(seconds: Double, dose: Double)] {
        let from = handOffs[turn.from.spot!]
        let still = from.walkIn.last!.time + (turn.from.spot == 0 ? (turn.to.spot == 0 ? turn.to.pickedSeconds : plan.pickUpSeconds) - turn.from.pickedSeconds : plan.grabSeconds)
        var out = [(seconds: still, dose: still * from.waitRate)]
        guard let to = turn.to.spot, to != 0 else { return out }
        for i in from.carryIndex..<handOffs[to].carryIndex { out.append((carryTime[i + 1] - carryTime[i], carryWaitDose[i + 1] - carryWaitDose[i])) }
        out.append((plan.setDownSeconds, plan.setDownSeconds * handOffs[to].waitRate))
        return out
    }

    // MARK: - Pieces

    /// From where it was picked up to the container, with the least dose. Every state is where the person stands plus which way the pole points
    /// (Dijkstra over both): they can walk, swing the pole, or do both at once. The pole may never cross a wall or tall furniture (`walls` has both).
    /// Walking with the source in front counts as slightly longer, so it trails behind until the end. In front it would lie between them
    /// and the way out: nobody could set it down and leave, or take over, without passing it.
    private static func carry(_ plan: RetrievalPlan, from start: Cell, on grid: RouteGrid, walls: [Segment2D], speed: Double)
        -> (cells: [Cell], tips: [SIMD2<Float>], times: [Double], reach: Float)? {
        let turns = 24, hop = 2, turn = 2 * Float.pi / Float(turns), width = (grid.width + hop - 1) / hop, height = (grid.height + hop - 1) / hop
        let cell = { (i: Int) -> Cell in (i % width * hop + start.col % hop, i / width * hop + start.row % hop) }
        let center = { (i: Int) -> SIMD2<Float> in let c = cell(i); return grid.heat.cellCenter(col: c.col, row: c.row) }
        let first = start.row / hop * width + start.col / hop, from = center(first), toSource = plan.source - from, a0 = atan2(toSource.y, toSource.x)
        // Wall ends count as 8 cm longer: the pole can't graze a door frame between two states
        let walls = walls.map { w -> Segment2D in let u = simd_normalize(w.b - w.a) * 0.08; return Segment2D(a: w.a - u, b: w.b + u) }
        func crosses(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Bool {
            let lo = simd_min(a, b), hi = simd_max(a, b)
            return walls.contains { w in max(w.a.x, w.b.x) >= lo.x && min(w.a.x, w.b.x) <= hi.x && max(w.a.y, w.b.y) >= lo.y && min(w.a.y, w.b.y) <= hi.y
                && RoomLayout.intersection(a, b, w.a, w.b) != nil }
        }
        func way(_ k: Float) -> SIMD2<Float> { SIMD2(cos(a0 + k * turn), sin(a0 + k * turn)) }
        // No room behind the source for the whole pole: they hold it as short as they stood
        let reach = crosses(from, from + way(0) * plan.poleLength) ? max(simd_length(toSource), 0.5) : plan.poleLength
        let ways = (0..<turns).map { way(Float($0)) }, swingTime = Double(turn * reach) / plan.swingSpeed
        let rate = plan.sourceRateAt1m / Double(reach * reach) / 3600

        // What putting it away costs from each spot that can reach the container. Not from closer than a meter
        func finish(_ i: Int, _ k: Int) -> Double? {
            let p = center(i), to = plan.container - p, d = simd_length(to)
            guard d <= reach, d >= min(1, reach * 0.9), simd_dot(to / d, ways[k]) > cos(turn * 0.51), !crosses(p, plan.container) else { return nil }
            let tip = p + ways[k] * reach
            if (1..<pieces).contains(where: { crosses(p, tip + (plan.container - tip) * (Float($0) / Float(pieces))) }) { return nil }
            return (0..<8).reduce(0.0) { sum, j in
                sum + plan.sourceRateAt1m / Double(simd_distance_squared(p, tip + (plan.container - tip) * ((Float(j) + 0.5) / 8))) / 3600 * plan.putAwaySeconds / 8
            }
        }
        let size = width * height * turns
        var cost = [Double](repeating: .infinity, count: size), time = [Double](repeating: 0, count: size), back = [Int32](repeating: -1, count: size), open = MinHeap()
        cost[first * turns] = 0
        open.push(priority: 0, index: first * turns)
        var best = Double.infinity, end: Int?
        while let (d, s) = open.pop() {
            if d >= best { break }
            if d > cost[s] { continue }
            let i = s / turns, k = s % turns, c = cell(i), p = center(i)
            if let last = finish(i, k), d + last < best { best = d + last; end = s }
            for dr in -1...1 { for dc in -1...1 {
                let col = c.col + dc * hop, row = c.row + dr * hop, still = dr == 0 && dc == 0
                if !still {
                    guard grid.isFree(col, row), grid.isFree(c.col + dc, c.row + dr) else { continue }
                    if dc != 0, dr != 0 { guard grid.isFree(col, c.row), grid.isFree(c.col, row) else { continue } }
                }
                let n = (i / width + dr) * width + i % width + dc
                let q = still ? p : center(n), walk = Double(simd_distance(p, q)) / speed
                for dk in -1...1 where !still || dk != 0 {
                    let nk = (k + dk + turns) % turns, seconds = max(walk, dk == 0 ? 0 : swingTime)
                    let ahead = !still && simd_dot(q - p, ways[nk]) > 0.2 * simd_distance(p, q)
                    let there = d + seconds * rate * (ahead ? 1.05 : 1), t = n * turns + nk
                    guard there < cost[t] - 1e-9, !crosses(q, q + ways[nk] * reach) else { continue }
                    // On the way there too, about every 7 cm the end of the pole moves, so a corner can't slip through
                    let checks = Int((simd_distance(p + ways[k] * reach, q + ways[nk] * reach) / 0.07).rounded(.up))
                    if checks > 1, (1..<checks).contains(where: { j in let f = Float(j) / Float(checks), m = p + (q - p) * f; return crosses(m, m + way(Float(k) + Float(dk) * f) * reach) }) { continue }
                    cost[t] = there; time[t] = time[s] + seconds; back[t] = Int32(s)
                    open.push(priority: there, index: t)
                }
            } }
        }
        guard var s = end else { return nil }
        var states = [s]
        while back[s] >= 0 { s = Int(back[s]); states.append(s) }
        states.reverse()
        return (states.map { cell($0 / turns) }, states.map { center($0 / turns) + ways[$0 % turns] * reach }, states.map { time[$0] }, reach)
    }

    /// The walk towards `target`, stopped as soon as the pole reaches it with no wall in between. nil = can't get there.
    private static func approach(_ target: SIMD2<Float>, from start: Cell, on grid: RouteGrid, walls: [Segment2D], reach: Float) -> [Cell]? {
        let center = { (c: Cell) in grid.heat.cellCenter(col: c.col, row: c.row) }
        let clear = { (p: SIMD2<Float>) in !walls.contains { RoomLayout.intersection(p, target, $0.a, $0.b) != nil } }
        let canReach = grid.reachable(from: start)
        var goal: Cell?, nearest = reach
        for i in canReach.indices where canReach[i] {
            let c = (i % grid.width, i / grid.width), d = simd_distance(center(c), target)
            if d <= nearest, clear(center(c)) { nearest = d; goal = c }
        }
        guard let goal, let path = grid.findPath(from: start, to: goal),
              let stop = path.firstIndex(where: { simd_distance(center($0), target) <= reach && clear(center($0)) }) else { return nil }
        return Array(path[0...stop])
    }

    /// The latest moment this person can still put it down and be out under the limit. nil = there is none, they should not go in
    private func turnBack(_ p: RetrievalPerson, _ turn: Turn) -> RetrievalKeyframe? {
        let from = handOffs[turn.from.spot!], frames = p.keyframes
        if turn.from.spot == 0 || turn.to.spot != 0 {
            for spot in handOffs.indices.reversed() where spot > turn.from.spot! {                   // while carrying: only where it can be set down
                if let k = frames.first(where: { $0.carryIndex == handOffs[spot].carryIndex }),
                   k.dose + plan.setDownSeconds * carryRate + handOffs[spot].walkOut.last!.dose <= limit { return k }
            }
        }
        // Still at the place where they start working: any moment is possible
        guard let n = frames.firstIndex(where: { $0.step == .pickingUp || $0.step == .grabbing }), n + 1 < frames.count else { return nil }
        let a = frames[n], b = frames[n + 1], most = limit - from.walkOut.last!.dose
        guard a.dose <= most else { return nil }
        let f = b.dose > a.dose ? min((most - a.dose) / (b.dose - a.dose), 1) : 1
        return RetrievalKeyframe(time: a.time + (b.time - a.time) * f, position: a.position, dose: a.dose + (b.dose - a.dose) * f, step: a.step)
    }

    private func firstProblem(_ people: [RetrievalPerson], turns: [Turn]) -> RetrievalProblem? {
        var first: RetrievalProblem?
        for (p, turn) in zip(people, turns) {
            guard let next = p.keyframes.firstIndex(where: { $0.dose > limit + 1e-6 }), next > 0 else { continue }
            let a = p.keyframes[next - 1], b = p.keyframes[next], over = a.time + (b.time - a.time) * (limit - a.dose) / (b.dose - a.dose)
            // Over before they even start working: they shouldn't be waiting there at all
            let tooHotToWait = a.step == .waiting || a.step == .gathering
            let stop = tooHotToWait ? nil : turnBack(p, turn), pause = tooHotToWait ? 0 : stop?.time ?? p.keyframes.first { $0.step == .walkingIn }!.time
            if let first, first.time <= pause { continue }
            let biggest = p.doseByStep.max { $0.value < $1.value }!.key
            var left: Double?
            if a.step == .carrying { left = carryMeters.last! - carryMeters[a.carryIndex!] - (over - a.time) / (b.time - a.time) * (carryMeters[a.carryIndex! + 1] - carryMeters[a.carryIndex!]) }
            let who = people.count == 1 ? "" : "Person \(p.number): "
            var text = stop.map { who + "last moment to turn back, with \(Int(($0.dose / limit * 100).rounded()))% of the limit used. " } ?? who + "don't go in. "
            text += "Going on means going over the limit while \(a.step.inWords)"
            if let left { text += ", \(String(format: "%.0f", max(left, 1))) m from the container" }
            text += biggest == a.step ? "." : ". The biggest part is \(biggest.inWords)."
            first = RetrievalProblem(time: pause, position: stop?.position ?? wait, person: p.number, shareOfLimit: (stop?.dose ?? 0) / limit, overTime: over, overStep: a.step,
                                     biggestPart: biggest, metersLeftToCarry: left, message: text)
        }
        return first
    }
}
