/*
Scan-to-Plan addition (not part of the original sample).

Play the plan, step 1: the engine. A plan goes in, a timeline comes out: who is where at every moment,
how much dose they have taken, and where the plan breaks. No graphics here. Pure Foundation + simd,
so it is tested on the Mac (tools/tests/run_crew_selftest.sh).

The rules each simulated worker follows:
 1. Wait at the waiting spot until it's your turn (waiting there costs dose too).
 2. Walk in, do your share of the job, walk out.
 3. Leave early if you must: always keep enough of your limit to walk back out.
 4. The next person goes in when you leave the work spot, and picks up what is left of the job.

Each person's story is a list of KEYFRAMES (time, place, dose so far). Between two keyframes everything changes
in a straight line, so any moment can be looked up directly: play, pause and rewind are all the same lookup.
Everything is SIMULATED; numbers are illustrative, not operational.
*/

import Foundation
import simd

// MARK: - The plan going in

struct CrewPlan {
    var crewSize: Int
    var jobSeconds: Double                       // work needed at the objective, for the whole crew together
    var doseLimit: Double                        // uSv per person
    var walkingSpeed: Double                     // m/s
    var pathIn: [SIMD2<Float>]                   // (x, z): waiting spot -> work spot
    var pathOut: [SIMD2<Float>]                  // (x, z): work spot -> exit
    /// The waiting spot is called bad when waiting alone uses more than this part of someone's limit (our assumption)
    var waitingShareOfLimit = 0.1

    var waitingSpot: SIMD2<Float> { pathIn[0] }
    var workSpot: SIMD2<Float> { pathOut[0] }

    init(crewSize: Int, jobSeconds: Double, doseLimit: Double, walkingSpeed: Double, pathIn: [SIMD2<Float>], pathOut: [SIMD2<Float>]) {
        precondition(!pathIn.isEmpty && !pathOut.isEmpty && walkingSpeed > 0)
        self.crewSize = max(crewSize, 1)
        self.jobSeconds = max(jobSeconds, 0)
        self.doseLimit = max(doseLimit, 0)
        self.walkingSpeed = walkingSpeed
        self.pathIn = pathIn
        self.pathOut = pathOut
    }

    /// From the route the team already planned. No waiting spot = the crew waits where the route starts.
    /// nil if there is no way to walk from the waiting spot to the start of the route.
    init?(route: RoutePlan, grid: RouteGrid, crewSize: Int, jobSeconds: Double, waitingSpot: SIMD2<Float>? = nil) {
        guard route.points.indices.contains(route.objectiveIndex) else { return nil }
        var pathIn = Array(route.points[0...route.objectiveIndex])
        if let waitingSpot {
            guard let from = grid.nearestFreeCell(to: waitingSpot), let to = grid.cell(of: route.points[0]),
                  let walk = grid.findPath(from: from, to: to) else { return nil }
            pathIn = walk.dropLast().map { grid.heat.cellCenter(col: $0.col, row: $0.row) } + pathIn
        }
        self.init(crewSize: crewSize, jobSeconds: jobSeconds, doseLimit: grid.settings.doseLimitMicroSv,
                  walkingSpeed: grid.settings.walkingSpeed, pathIn: pathIn, pathOut: Array(route.points[route.objectiveIndex...]))
    }
}

// MARK: - The timeline coming out

enum CrewActivity: String { case waiting, walkingIn, working, walkingOut, out }

struct CrewKeyframe {
    let time: Double                             // seconds since Play
    let position: SIMD2<Float>                   // (x, z)
    let dose: Double                             // uSv taken so far
    let activity: CrewActivity                   // what they do FROM this moment on
}

struct CrewMember {
    let number: Int                              // 1, 2, 3...
    let keyframes: [CrewKeyframe]                // in time order, the last one is .out
    let secondsWorked: Double
    let leftEarly: Bool                          // left to stay under the limit before finishing their share
    var totalDose: Double { keyframes.last?.dose ?? 0 }

    /// Where this person is at a moment. Before the first or after the last keyframe: held there.
    func state(at time: Double) -> CrewKeyframe {
        guard let next = keyframes.firstIndex(where: { $0.time > time }) else { return keyframes[keyframes.count - 1] }
        guard next > 0 else { return keyframes[0] }
        let a = keyframes[next - 1], b = keyframes[next]
        let f = (time - a.time) / (b.time - a.time)
        return CrewKeyframe(time: time, position: a.position + (b.position - a.position) * Float(f),
                            dose: a.dose + (b.dose - a.dose) * f, activity: a.activity)
    }
}

struct CrewProblem {
    enum Kind: String { case outOfTime, badWaitingSpot, walkAloneIsTooMuch }
    let kind: Kind
    let time: Double                             // when playback should pause
    let position: SIMD2<Float>                   // where to show it in red
    let person: Int?                             // nil = the whole crew
    let message: String
}

struct CrewTimeline {
    let members: [CrewMember]
    let problems: [CrewProblem]                  // in time order; empty = the plan holds in this simulation
    let duration: Double                         // seconds, until the last person is out
    let jobSeconds: Double
    let secondsWorked: Double
    var jobFinished: Bool { secondsWorked >= jobSeconds - 1e-6 }
    var crewDose: Double { members.reduce(0) { $0 + $1.totalDose } }
    var highestDose: Double { members.map(\.totalDose).max() ?? 0 }

    /// How much of the job is done at a moment, 0...1
    func progress(at time: Double) -> Double {
        guard jobSeconds > 0 else { return 1 }
        var worked = 0.0
        for m in members {
            for (a, b) in zip(m.keyframes, m.keyframes.dropFirst()) where a.activity == .working && a.time < time {
                worked += min(time, b.time) - a.time
            }
        }
        return min(worked / jobSeconds, 1)
    }
}

// MARK: - The engine

enum CrewSimulator {

    /// `rate` = dose rate (uSv/h) at a spot. It is passed in, so a surprise ("hotter than planned") is just a different `rate`.
    ///
    /// The work is split evenly, because that keeps the highest dose low. If that doesn't finish the job, try again with
    /// everyone working as long as they can: people who wait longer have less time left, so the first ones may need to do more.
    static func run(_ plan: CrewPlan, rate: (SIMD2<Float>) -> Double) -> CrewTimeline {
        let even = attempt(plan, splitEvenly: true, rate: rate)
        if even.jobFinished { return even }
        let longest = attempt(plan, splitEvenly: false, rate: rate)
        return longest.secondsWorked > even.secondsWorked + 1e-6 ? longest : even
    }

    private static func attempt(_ plan: CrewPlan, splitEvenly: Bool, rate: (SIMD2<Float>) -> Double) -> CrewTimeline {
        let waitRate = max(rate(plan.waitingSpot), 0) / 3600                // uSv per second
        let workRate = max(rate(plan.workSpot), 0) / 3600
        let walkIn = walk(plan.pathIn, speed: plan.walkingSpeed, rate: rate)
        let walkOut = walk(plan.pathOut, speed: plan.walkingSpeed, rate: rate)
        let doseIn = walkIn.last!.dose, doseOut = walkOut.last!.dose

        var members: [CrewMember] = []
        var problems: [CrewProblem] = []
        var left = plan.jobSeconds
        var turn = 0.0                                                      // when the next person may start walking in
        var longestWait = 0.0

        for k in 0..<plan.crewSize {
            var frames = [CrewKeyframe(time: 0, position: plan.waitingSpot, dose: 0, activity: .waiting)]
            let waited = waitRate * turn
            let budget = plan.doseLimit - waited - doseIn - doseOut         // what they can spend on the work itself

            // Not needed (job done), or can't go in and out within the limit: they leave from the waiting spot
            guard left > 1e-9, budget > 0 else {
                if left > 1e-9, !problems.contains(where: { $0.kind == .walkAloneIsTooMuch }) {
                    let text = waited > 0 ? "Person \(k + 1) can't go in: waiting plus the walk uses their whole limit."
                                          : "Person \(k + 1) can't go in: the walk alone uses their whole limit."
                    problems.append(CrewProblem(kind: .walkAloneIsTooMuch, time: turn, position: plan.waitingSpot, person: k + 1, message: text))
                }
                // Never let someone stand there past their limit
                let leaves = waitRate > 0 ? min(turn, plan.doseLimit / waitRate) : turn
                frames.append(CrewKeyframe(time: leaves, position: plan.waitingSpot, dose: waitRate * leaves, activity: .out))
                longestWait = max(longestWait, leaves)
                members.append(CrewMember(number: k + 1, keyframes: frames, secondsWorked: 0, leftEarly: left > 1e-9))
                continue
            }
            longestWait = max(longestWait, turn)

            let share = splitEvenly ? left / Double(plan.crewSize - k) : left   // evenly = what is left, over who is left
            let most = workRate > 0 ? budget / workRate : .infinity
            let works = min(share, most)

            let arrive = turn + walkIn.last!.time
            let leave = arrive + works
            frames += walkIn.dropLast().map { CrewKeyframe(time: turn + $0.time, position: $0.position, dose: waited + $0.dose, activity: .walkingIn) }
            frames.append(CrewKeyframe(time: arrive, position: plan.workSpot, dose: waited + doseIn, activity: .working))
            let doseAfterWork = waited + doseIn + works * workRate
            frames += walkOut.dropLast().map { CrewKeyframe(time: leave + $0.time, position: $0.position, dose: doseAfterWork + $0.dose, activity: .walkingOut) }
            frames.append(CrewKeyframe(time: leave + walkOut.last!.time, position: plan.pathOut.last!, dose: doseAfterWork + doseOut, activity: .out))
            members.append(CrewMember(number: k + 1, keyframes: frames, secondsWorked: works, leftEarly: most < share - 1e-9))
            left -= works
            turn = leave
        }

        if left > 1e-6 {
            problems.append(CrewProblem(kind: .outOfTime, time: turn, position: plan.workSpot, person: nil,
                                        message: "Everyone has used their time. \(minutes(left)) of the \(minutes(plan.jobSeconds)) job is left."))
        }
        let waitingAllowance = plan.doseLimit * plan.waitingShareOfLimit
        if waitRate * longestWait > waitingAllowance {
            problems.append(CrewProblem(kind: .badWaitingSpot, time: waitingAllowance / waitRate, position: plan.waitingSpot, person: nil,
                                        message: "Bad waiting spot: waiting here uses up to \(Int((waitRate * longestWait / plan.doseLimit * 100).rounded()))% of someone's limit."))
        }
        problems.sort { $0.time < $1.time }
        return CrewTimeline(members: members, problems: problems, duration: members.compactMap { $0.keyframes.last?.time }.max() ?? 0,
                            jobSeconds: plan.jobSeconds, secondsWorked: plan.jobSeconds - max(left, 0))
    }

    /// The smallest crew that finishes the job with everyone under the limit. nil = more people won't fix this plan.
    static func smallestCrew(for plan: CrewPlan, upTo most: Int = 20, rate: (SIMD2<Float>) -> Double) -> Int? {
        (1...max(most, 1)).first { size in
            var p = plan
            p.crewSize = size
            return run(p, rate: rate).jobFinished
        }
    }

    /// Time and dose at each point of a walk, starting from 0. Same sum as the router (average rate of the two ends x time).
    private static func walk(_ points: [SIMD2<Float>], speed: Double, rate: (SIMD2<Float>) -> Double) -> [(time: Double, position: SIMD2<Float>, dose: Double)] {
        var out = [(time: 0.0, position: points[0], dose: 0.0)]
        var before = max(rate(points[0]), 0)
        for p in points.dropFirst() {
            let last = out[out.count - 1]
            let seconds = Double(simd_distance(last.position, p)) / speed
            guard seconds > 0 else { continue }
            let here = max(rate(p), 0)
            out.append((last.time + seconds, p, last.dose + 0.5 * (before + here) * seconds / 3600))
            before = here
        }
        return out
    }

    private static func minutes(_ seconds: Double) -> String {
        seconds < 59.5 ? "\(max(Int(seconds.rounded()), 1)) s" : String(format: "%.1f min", seconds / 60).replacingOccurrences(of: ".0 ", with: " ")
    }
}

extension RouteGrid {
    /// The heat map's dose rate (uSv/h) at a spot: what the simulation uses when nothing goes wrong
    func rate(at p: SIMD2<Float>) -> Double {
        guard let c = cell(of: p) else { return 0 }
        return Double(heat.values[c.row * width + c.col])
    }
}
