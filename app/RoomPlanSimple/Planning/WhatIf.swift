/*
Scan-to-Plan addition: "What if...?" for Get the source out (PRD S8).

You pick ONE change, the same engine works out the plan again, and you see it next to your own. Nothing is random: the same question
about the same plan always gives the same answer. Like RoomQuestions.swift, the list is fixed, so typed or spoken words can be matched to it later.
SIMULATED. "Under the limit" is never a clearance to go in.
Pure Foundation + simd, so the Mac self-test runs it.
*/

import Foundation
import simd

enum WhatIf: String, CaseIterable, Codable {
    case strongerSource, thinWalls, slowPickUp, slowWalking, morePeople, fewerPeople, longerPole

    /// true = something the team can choose; false = something that can go wrong
    var isChoice: Bool { [.morePeople, .fewerPeople, .longerPole].contains(self) }

    func words(_ plan: RetrievalPlan) -> String {
        switch self {
        case .strongerSource: return "The source is twice as strong"
        case .thinWalls: return "The walls are thin, not concrete"
        case .slowPickUp: return "Picking it up takes twice as long"
        case .slowWalking: return "They walk half as fast"
        case .morePeople: return "One more person"
        case .fewerPeople: return "One person fewer"
        case .longerPole: return "A pole 1 m longer"
        }
    }

    /// The same plan with only this changed. `people` = how many it uses now. nil = it can't be asked about this plan
    func change(_ plan: RetrievalPlan, speed: Double, people: Int? = nil) -> (plan: RetrievalPlan, speed: Double)? {
        var p = plan, s = speed
        let now = people ?? plan.crew
        switch self {
        case .strongerSource: p.sourceRateAt1m *= 2
        case .thinWalls: guard p.thinWalls != true else { return nil }; p.thinWalls = true
        case .slowPickUp: p.pickUpSeconds *= 2
        case .slowWalking: s /= 2
        case .morePeople: guard now < 4 else { return nil }; p.crew = now + 1; p.useEveryone = true      // really share it, or the app would use the fewest who fit
        case .fewerPeople: guard now > 1 else { return nil }; p.crew = now - 1; p.useEveryone = nil
        case .longerPole: guard p.poleLength <= 3 else { return nil }; p.poleLength += 1
        }
        return (p, s)
    }

    /// What the change does, in one sentence
    static func verdict(_ now: RetrievalRun, _ then: RetrievalRun) -> String {
        if now.problem == nil, then.problem != nil { return "Then the plan breaks: someone would go over the limit." }
        if now.problem != nil, then.problem == nil { return "Then everyone stays under the limit in this simulation." }
        if then.problem == nil, abs(then.mostAnyone - now.mostAnyone) < max(1, now.mostAnyone * 0.01) {
            if now.highestDose - then.highestDose > max(1, now.highestDose * 0.01) { return "The crew gets less each, but whoever places the container still gets the most." }
            return "It makes no clear difference to the most anyone gets."
        }
        if then.problem != nil { return "The plan still breaks." }
        if then.mostAnyone > now.mostAnyone { return "More dose, but still under the limit in this simulation." }
        return "Less dose for the person who gets the most." + (then.totalDose > now.totalDose * 1.01 ? " Everyone together gets more." : "")
    }
}
