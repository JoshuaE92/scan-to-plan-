// Tests DoseAlarm.swift (Walkthrough's alarm and stay time)
import Foundation
var bad = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "pass  \(what)" : "FAIL  \(what)"); if !ok { bad += 1 } }
func buzzes(_ a: inout DoseAlarm, taken: Double, hot: Bool, seconds: Double) -> Int { (0..<Int(seconds * 60)).reduce(0) { n, _ in n + (a.update(taken: taken, limit: 100, onHotFloor: hot, seconds: 1.0 / 60) ? 1 : 0) } }
var a = DoseAlarm()
check(buzzes(&a, taken: 10, hot: false, seconds: 20) == 0, "quiet on cool floor")
check(a.update(taken: 10, limit: 100, onHotFloor: true, seconds: 0.016), "buzzes the moment you step on hot floor")
check(buzzes(&a, taken: 10, hot: true, seconds: 60) == 3, "4 buzzes in all if you stay, then it stops")
_ = buzzes(&a, taken: 10, hot: false, seconds: 1)
check(a.update(taken: 10, limit: 100, onHotFloor: true, seconds: 0.016), "buzzes again when you come back")
a = DoseAlarm()
check(a.update(taken: 80, limit: 100, onHotFloor: false, seconds: 0.016) && a.level == .close, "one warning at 80%")
check(buzzes(&a, taken: 90, hot: false, seconds: 30) == 0, "and only one")
check(a.update(taken: 100, limit: 100, onHotFloor: false, seconds: 0.016) && a.level == .over, "buzzes at the limit")
a = DoseAlarm(); _ = a.update(taken: 100, limit: 100, onHotFloor: false, seconds: 0.016)
check(!a.update(taken: 100, limit: 100, onHotFloor: true, seconds: 0.016) && a.level == .over, "hot floor doesn't hide that you're over")
check(DoseAlarm.secondsLeft(taken: 40, limit: 100, rate: 60) == 3600, "60 left at 60 an hour is one hour")
check(DoseAlarm.secondsLeft(taken: 120, limit: 100, rate: 60) == 0, "over the limit is 0, not negative")
check(DoseAlarm.secondsLeft(taken: 0, limit: 100, rate: 0) == nil, "no radiation, no time")
check(DoseAlarm.words(59) == "59 s" && DoseAlarm.words(3600) == "60 min" && DoseAlarm.words(7300) == "2 h" && DoseAlarm.words(1e9) == "over 10 h", "times in words, rounded down")
print(bad == 0 ? "ALL PASS" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
