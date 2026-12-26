/*
Scan-to-Plan addition: the alarm and the "how long can you stay" clock in Walkthrough. Plain math, no UI, so it can be tested on the Mac.

It works like the dosimeter a worker wears: it goes off when the floor you step on is too hot, and when you've taken your limit.
SIMULATED, like all radiation in the app: never "safe", only how long until the limit in this simulation.
*/

struct DoseAlarm {
    enum Level: Int { case quiet, close, hot, over }                        // close = 80% of the limit taken

    private(set) var level = Level.quiet
    private var sinceBuzz = 0.0, buzzes = 0

    static func level(taken: Double, limit: Double, onHotFloor: Bool) -> Level {
        taken >= limit ? .over : onHotFloor ? .hot : taken >= limit * 0.8 ? .close : .quiet
    }

    /// Call it every frame. true = buzz now: when it gets worse, then again every 2.5 s while you stay, but at most 4 times, so it's an alarm and not a nuisance
    mutating func update(taken: Double, limit: Double, onHotFloor: Bool, seconds: Double) -> Bool {
        let new = Self.level(taken: taken, limit: limit, onHotFloor: onHotFloor), worse = new.rawValue > level.rawValue
        if new != level { buzzes = 0; sinceBuzz = 0 }
        level = new
        sinceBuzz += seconds
        guard new != .quiet, worse || (new != .close && buzzes > 0 && buzzes < 4 && sinceBuzz >= 2.5) else { return false }
        buzzes += 1; sinceBuzz = 0
        return true
    }

    /// Seconds until the limit if you stay right here. nil = nothing measurable here
    static func secondsLeft(taken: Double, limit: Double, rate: Double) -> Double? { rate > 0.001 ? max(limit - taken, 0) / rate * 3600 : nil }

    static func words(_ seconds: Double) -> String {
        if seconds < 60 { return "\(Int(seconds)) s" }
        if seconds < 5400 { return "\(Int(seconds / 60)) min" }
        return seconds < 36_000 ? "\(Int(seconds / 3600)) h" : "over 10 h"
    }
}
