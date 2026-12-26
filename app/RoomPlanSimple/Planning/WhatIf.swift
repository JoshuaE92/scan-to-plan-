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
    case strongerSource, slowPickUp, slowWalking, morePeople, fewerPeople, longerPole

    /// true = something the team can choose; false = something that can go wrong
    var isChoice: Bool { [.morePeople, .fewerPeople, .longerPole].contains(self) }

    func words(_ plan: RetrievalPlan) -> String {
        switch self {
        case .strongerSource: return "The source is twice as strong"
        case .slowPickUp: return "Picking it up takes twice as long"
        case .slowWalking: return "They walk half as fast"
        case .morePeople: return "One more person"
        case .fewerPeople: return "One person fewer"
        case .longerPole: return "A pole 1 m longer"
        }
    }

    /// The same plan with only this changed. nil = it can't be asked about this plan
    func change(_ plan: RetrievalPlan, speed: Double) -> (plan: RetrievalPlan, speed: Double)? {
        var p = plan, s = speed
        switch self {
        case .strongerSource: p.sourceRateAt1m *= 2
        case .slowPickUp: p.pickUpSeconds *= 2
        case .slowWalking: s /= 2
        case .morePeople: guard p.crew < 4 else { return nil }; p.crew += 1
        case .fewerPeople: guard p.crew > 1 else { return nil }; p.crew -= 1
        case .longerPole: guard p.poleLength <= 3 else { return nil }; p.poleLength += 1
        }
        return (p, s)
    }

    /// What the change does, in one sentence
    static func verdict(_ now: RetrievalRun, _ then: RetrievalRun) -> String {
        if now.problem == nil, then.problem != nil { return "Then the plan breaks: someone would go over the limit." }
        if now.problem != nil, then.problem == nil { return "Then everyone stays under the limit in this simulation." }
        if abs(then.highestDose - now.highestDose) < max(1, now.highestDose * 0.01), now.people.count == then.people.count {
            return "It makes no clear difference" + (now.people.count == 1 ? ": one person does the whole job." : ".")
        }
        if then.problem != nil { return "The plan still breaks." }
        return then.highestDose > now.highestDose ? "More dose, but still under the limit in this simulation." : "Less dose for the person who gets the most."
    }
}
