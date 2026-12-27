/*
Scan-to-Plan addition: "Plan it yourself" (Training, PRD S7).

Someone with experience plans the job, taps Save plan, and finishes the room. The team's plan (the first in job.json) is the lesson: a new person gets the
same source, the same limit and the same step times, makes the choices again without seeing the saved ones, and then the two plans are compared.

The saved plan is a comparison, not the answer key: a different plan can be better. Both are played through the same engine in the same room.
Which choice mattered most is worked out, not guessed: put ONE choice of the better plan into the other one, play it, and see how much it helps.
SIMULATED. "Under the limit" is never a clearance to go in.
Pure Foundation + simd, so the Mac self-test runs it (tools/tests/run_retrieval_selftest.sh).
*/

import Foundation
import simd

struct Lesson {
    let saved: RetrievalFile

    /// What the new person starts with: the facts of the job, none of the choices
    func start(door: SIMD2<Float>) -> RetrievalPlan {
        var p = saved.plan
        p.door = door
        p.container = p.source                                              // = not chosen yet
        p.crew = 1; p.waitingSpot = nil; p.useEveryone = nil
        p.poleLength = 2
        return p
    }

    /// The things the new person decides
    enum Choice: CaseIterable {
        case container, people, pole, door, waiting

        var words: String {
            switch self {
            case .container: return "where the container goes"
            case .people: return "how many people share the work"
            case .pole: return "the length of the pole"
            case .door: return "the way in"
            case .waiting: return "where the others wait"
            }
        }

        /// `plan` with this one choice taken from `other`. nil = they chose the same
        func swap(into plan: RetrievalPlan, from other: RetrievalPlan) -> RetrievalPlan? {
            var p = plan
            switch self {
            case .container: guard simd_distance(p.container, other.container) > 0.3 else { return nil }; p.container = other.container
            case .people: p.crew = other.crew; p.useEveryone = other.useEveryone
            case .pole: p.poleLength = other.poleLength
            case .door: guard simd_distance(p.door, other.door) > 0.5 else { return nil }; p.door = other.door
            case .waiting: p.waitingSpot = other.waitingSpot
            }
            return p == plan ? nil : p
        }
    }

    struct Difference {
        let choice: Choice
        let mineIsBetter: Bool                                              // whose choice it was that helps
        let before: Double, after: Double                                   // the most anyone gets in the other plan, without and with it
    }

    /// The one choice that explains most of the gap between the two plans. nil = they're about equal, or no single choice explains it
    static func biggestDifference(mine: (plan: RetrievalPlan, run: RetrievalRun), theirs: (plan: RetrievalPlan, run: RetrievalRun),
                                  play: (RetrievalPlan) throws -> RetrievalRun) -> Difference? {
        guard !same(mine.run.mostAnyone, theirs.run.mostAnyone) else { return nil }
        let mineIsBetter = mine.run.mostAnyone < theirs.run.mostAnyone
        let better = mineIsBetter ? mine : theirs, other = mineIsBetter ? theirs : mine
        let before = other.run.mostAnyone
        return Choice.allCases.compactMap { c -> Difference? in
            guard let p = c.swap(into: other.plan, from: better.plan), let run = try? play(p), run.mostAnyone < before * 0.95 else { return nil }
            return Difference(choice: c, mineIsBetter: mineIsBetter, before: before, after: run.mostAnyone)
        }.min { $0.after < $1.after }
    }

    /// Closer than 5% is no difference: the numbers aren't that exact
    static func same(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= 0.05 * max(a, b) }

    static func verdict(mine: RetrievalRun, theirs: RetrievalRun) -> String {
        if mine.problem != nil { return "Your plan goes over the limit. The saved plan stays under it." }
        let more = mine.totalDose > theirs.totalDose * 1.05, less = mine.totalDose < theirs.totalDose * 0.95
        if same(mine.mostAnyone, theirs.mostAnyone) {
            return more ? "The highest dose is about the same, but everyone together gets more with yours."
                : less ? "The highest dose is about the same, and everyone together gets less with yours." : "Your plan does about as well as the saved one."
        }
        if mine.mostAnyone < theirs.mostAnyone {
            return more ? "Your highest dose is lower, but everyone together gets more." : "Your plan gives less dose than the saved one. Show your team."
        }
        return less ? "Your highest dose is higher, but everyone together gets less." : "Your plan stays under the limit, but the saved one gives less dose."
    }
}
