/*
Scan-to-Plan addition: when the numbers in the corner of "Lead the team" turn yellow and red (the panel itself: TeamStatusPanel.swift).

A person's dose is held against the limit the trainer picked. Red comes BEFORE the limit, while there's still time to bring them out.
Enrico's meter has no limit, so it uses the app's own words: low, raised (yellow), high (red).

Pure Foundation, so the Mac can check it. SIMULATED
*/

import Foundation

enum TeamStatus: Equatable {
    case fine, careful, danger

    static let carefulAt = 0.5, dangerAt = 0.8              // how much of the limit is used up

    /// 0...1, how full the bar is
    static func used(_ dose: Double, of limit: Double) -> Double { limit > 0 ? min(max(dose / limit, 0), 1) : 1 }

    static func dose(_ dose: Double, of limit: Double) -> TeamStatus {
        let used = used(dose, of: limit)
        return used >= dangerAt ? .danger : used >= carefulAt ? .careful : .fine
    }

    /// `rate` in µSv/h
    static func meter(_ rate: Double) -> TeamStatus { rate > DoseWords.high ? .danger : rate > DoseWords.raised ? .careful : .fine }
}
